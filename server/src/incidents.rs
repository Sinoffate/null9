//! "Something broke": a text channel and a voice channel for the people who sort it out, with a
//! timeline of what happened. While it is over, nobody can write in the text channel: see
//! `Access::require_not_over`.

use std::{
    collections::{HashMap, HashSet},
    time::Instant,
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::{Duration, OffsetDateTime};
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    calls::{OVER_AFTER, Seen},
    channels::{self, Kind, New},
    error::{Error, Result, invalid, is_duplicate},
    events::{self, Event, Personal},
    extract::{Json, Path},
    log::Entry as LogEntry,
    messages::{self, Message},
    order,
    overrides::{self, Place},
    permissions::Permissions,
    sound::Sound,
    tasks::which_visible,
    text,
};

type State = axum::extract::State<App>;

const OPEN_PER_SERVER: usize = 5;
const LINE_CHARS: usize = 200;
const NAME_CHARS: usize = 60;
const ENTRIES: i64 = 500;
/// How long before the beginning something in the timeline can have happened.
const EARLIEST: Duration = Duration::days(7);
/// How far ahead the clock of a device may be.
const AHEAD: Duration = Duration::MINUTE;
/// The most to notify a phone about.
const MOST_NOTICES: usize = 20;

const IS_OVER: Error = Error::Conflict("This is over. Open it again first.");

#[derive(Serialize, sqlx::FromRow)]
pub struct Incident {
    pub id: Uuid,
    channel_id: Uuid,
    /// Empty once it is over and nobody is left in there, or if someone deleted it.
    voice_channel_id: Option<Uuid>,
    #[serde(with = "time::serde::rfc3339")]
    began_at: OffsetDateTime,
    /// Nobody can write in the text channel while this is set.
    #[serde(with = "time::serde::rfc3339::option")]
    ended_at: Option<OffsetDateTime>,
    in_charge: Option<Uuid>,
    in_charge_name: Option<String>,
    /// The caller was told of it and has not seen it yet.
    is_new: bool,
}

/// Selects `Incident`. `$1` is the person who gets to see them, and the argument completes the
/// query.
macro_rules! select_incidents {
    ($rest:literal) => {
        concat!(
            "SELECT i.id, i.channel_id, v.channel_id AS voice_channel_id, i.began_at, i.ended_at,
                 i.in_charge, u.display_name AS in_charge_name,
                 EXISTS (SELECT FROM incident_told t
                     WHERE t.user_id = $1 AND t.incident_id = i.id) AS is_new
             FROM incidents i LEFT JOIN incident_calls v ON v.incident_id = i.id
             LEFT JOIN users u ON u.id = i.in_charge ",
            $rest
        )
    };
}

#[derive(Serialize)]
pub struct WithTimeline {
    #[serde(flatten)]
    incident: Incident,
    /// In the order in which things happened.
    entries: Vec<Entry>,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Entry {
    id: Uuid,
    kind: String,
    #[serde(with = "time::serde::rfc3339")]
    at: OffsetDateTime,
    /// Empty if they deleted their account.
    added_by: Option<Uuid>,
    added_by_name: Option<String>,
    /// Who was put in charge when it began.
    #[serde(skip_serializing_if = "Option::is_none")]
    person_id: Option<Uuid>,
    #[serde(skip_serializing_if = "Option::is_none")]
    person_name: Option<String>,
    /// What someone typed. Empty text once their account is deleted.
    #[serde(skip_serializing_if = "Option::is_none")]
    words: Option<String>,
    #[serde(skip)]
    message_id: Option<Uuid>,
    /// As it is now, so only an empty record once it is deleted.
    #[sqlx(skip)]
    #[serde(skip_serializing_if = "Option::is_none")]
    message: Option<Message>,
}

/// What a message shows that says how something was sorted out.
#[derive(Clone, Serialize, Deserialize)]
pub struct WriteUp {
    #[serde(with = "time::serde::rfc3339")]
    began_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339")]
    ended_at: OffsetDateTime,
    /// Only for someone who can see its channel. `show_to` fills it in.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    incident_id: Option<Uuid>,
    /// Never sent to an app. Empty once the channel is gone.
    #[serde(default, skip_serializing)]
    place: Option<Whereabouts>,
}

#[derive(Clone, Copy, Deserialize)]
struct Whereabouts {
    incident: Uuid,
    channel: Uuid,
    server: Uuid,
}

impl WriteUp {
    pub fn channel_id(&self) -> Option<Uuid> {
        self.place.map(|place| place.channel)
    }

    /// `can_view` has to say no for a channel that is gone.
    pub fn show_to(&mut self, can_view: impl Fn(Uuid) -> bool) {
        let seen = self.place.filter(|place| can_view(place.channel));
        self.incident_id = seen.map(|place| place.incident);
    }
}

#[derive(Deserialize)]
pub struct Open {
    /// What is wrong.
    line: String,
    /// Who should know.
    role_id: Uuid,
    in_charge: Uuid,
    nonce: Uuid,
}

/// Either a message, or words with a time.
#[derive(Deserialize)]
pub struct NewEntry {
    message_id: Option<Uuid>,
    words: Option<String>,
    /// Left out: now.
    #[serde(default, with = "time::serde::rfc3339::option")]
    at: Option<OffsetDateTime>,
}

#[derive(Deserialize)]
pub struct TakeOver {
    /// Who was in charge when the person decided to.
    instead_of: Option<Uuid>,
}

#[derive(Deserialize)]
pub struct End {
    /// The message of the caller that says how it went.
    write_up_id: Option<Uuid>,
}

/// Makes both channels, or nothing. Asking again with the same nonce answers with the first one.
pub async fn open(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Open>,
) -> Result<(StatusCode, Json<Incident>)> {
    const USED: Error = Error::Conflict("This nonce was already used in another server.");
    let line = text::name("What is wrong", &body.line, LINE_CHARS)?;
    let mut tx = app.db.begin().await?;
    // Checked before the lock as well, so that outsiders cannot make members wait.
    Access::load(&mut tx, server_id, caller.user_id).await?.require(Permissions::OPEN_INCIDENTS)?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::OPEN_INCIDENTS)?;
    let made: Option<(Uuid, Uuid)> =
        sqlx::query_as("SELECT id, server_id FROM incidents WHERE opened_by = $1 AND nonce = $2")
            .bind(caller.user_id)
            .bind(body.nonce)
            .fetch_optional(&mut *tx)
            .await?;
    if let Some((id, made_in)) = made {
        if made_in != server_id {
            return Err(USED);
        }
        let incident = by_id(&mut tx, id, &access).await?;
        access.require_in(incident.channel_id, Permissions::VIEW_CHANNEL)?;
        return Ok((StatusCode::OK, Json(incident)));
    }

    let position: Option<i32> =
        sqlx::query_scalar("SELECT position FROM roles WHERE id = $1 AND server_id = $2")
            .bind(body.role_id)
            .bind(server_id)
            .fetch_optional(&mut *tx)
            .await?;
    let Some(position) = position else {
        return invalid("There is no such role.");
    };
    if Access::find(&mut tx, server_id, body.in_charge).await?.is_none() {
        return invalid("Whoever is in charge has to be a member.");
    }
    require_calls(&app)?;
    require_few_open(&mut tx, &access).await?;
    channels::require_room(&mut tx, server_id, 2).await?;
    // Last, so that a refusal does not count.
    app.limits.incident(caller.user_id)?;

    let name = short(&line);
    let channel_id = make_channel(&mut tx, server_id, &name, &line, Kind::Text).await?;
    // The usual rules on rank would refuse some of these. They only ever let someone see the
    // channel, so nobody gets any other right this way.
    let view = Permissions::VIEW_CHANNEL;
    sqlx::query(
        "INSERT INTO overrides (server_id, channel_id, role_id, user_id, allow, deny)
         SELECT $1, $2, id, NULL::uuid, 0, $6 FROM roles
             WHERE server_id = $1 AND position = 0 AND id <> $3
         UNION ALL SELECT $1, $2, $3, NULL, $6, 0
         UNION SELECT $1, $2, NULL, person, $6, 0 FROM unnest(ARRAY[$4, $5]::uuid[]) person",
    )
    .bind(server_id)
    .bind(channel_id)
    .bind(body.role_id)
    .bind(caller.user_id)
    .bind(body.in_charge)
    .bind(view)
    .execute(&mut *tx)
    .await?;
    let id = Uuid::now_v7();
    let now = moment(&mut tx).await?;
    let inserted = sqlx::query(
        "INSERT INTO incidents (id, server_id, channel_id, opened_by, nonce, in_charge, began_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7)",
    )
    .bind(id)
    .bind(server_id)
    .bind(channel_id)
    .bind(caller.user_id)
    .bind(body.nonce)
    .bind(body.in_charge)
    .bind(now)
    .execute(&mut *tx)
    .await;
    match inserted {
        // Used in another server at this very moment.
        Err(e) if is_duplicate(&e) => return Err(USED),
        other => other?,
    };
    make_call(&mut tx, server_id, id, channel_id).await?;
    remember(&mut tx, id, "opened", caller.user_id, Some(body.in_charge), now).await?;
    LogEntry::new("incident_opened")
        .place(Place::Channel(channel_id))
        .role(body.role_id)
        .person(body.in_charge)
        .add(&mut tx, &access)
        .await?;
    events::emit(&mut tx, server_id, Event::ChannelsChanged).await?;

    // What someone writes for a whole role reaches them as any message does. Being put in charge
    // by someone they blocked does not.
    let told: Vec<Uuid> = sqlx::query_scalar(
        "INSERT INTO incident_told (incident_id, user_id)
         SELECT $1, m.user_id FROM members m
         WHERE m.server_id = $2 AND m.user_id <> $3 AND (
             $4 OR EXISTS (SELECT FROM member_roles r WHERE r.server_id = $2
                 AND r.user_id = m.user_id AND r.role_id = $5)
             OR m.user_id = $6 AND NOT EXISTS (SELECT FROM whisper_blocks b
                 WHERE b.user_id = m.user_id AND b.blocked_id = $3))
         RETURNING user_id",
    )
    .bind(id)
    .bind(server_id)
    .bind(caller.user_id)
    .bind(position == 0)
    .bind(body.role_id)
    .bind(body.in_charge)
    .fetch_all(&mut *tx)
    .await?;
    let news = Personal::IncidentOpened { server_id, channel_id, incident_id: id };
    events::tell_people(&mut tx, &told, news).await?;
    // With what was just made.
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    let incident = by_id(&mut tx, id, &access).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(incident)))
}

pub async fn show(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<WithTimeline>> {
    let mut db = app.db.acquire().await?;
    let channel_id = channel_of(&mut db, id).await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let incident = by_id(&mut db, id, &access).await?;
    let entries = entries(&mut db, id, None, caller.user_id).await?;
    Ok(Json(WithTimeline { incident, entries }))
}

/// The caller has seen that something broke. Says nothing about whether there is any such thing.
pub async fn mark_seen(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    forget_told(&mut tx, id, Some(caller.user_id)).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Adding a message twice is the same as adding it once.
pub async fn add_entry(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<NewEntry>,
) -> Result<(StatusCode, Json<Entry>)> {
    app.limits.incident_change(caller.user_id)?;
    let words = match (&body.words, body.message_id, body.at) {
        (Some(words), None, _) => Some(text::name("The entry", words, LINE_CHARS)?),
        (None, Some(_), None) => None,
        _ => return invalid("Add either a message, or words with a time."),
    };
    let mut tx = app.db.begin().await?;
    let (incident, access) = lock(&mut tx, id, caller.user_id).await?;
    let channel_id = incident.channel_id;
    access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    if let Some(message_id) = body.message_id {
        let there: Option<Uuid> = sqlx::query_scalar(
            "SELECT id FROM incident_entries WHERE incident_id = $1 AND message_id = $2",
        )
        .bind(id)
        .bind(message_id)
        .fetch_optional(&mut *tx)
        .await?;
        if let Some(entry) = there {
            return Ok((StatusCode::OK, Json(one_entry(&mut tx, id, entry, caller).await?)));
        }
    }
    let count: i64 =
        sqlx::query_scalar("SELECT count(*) FROM incident_entries WHERE incident_id = $1")
            .bind(id)
            .fetch_one(&mut *tx)
            .await?;
    if count >= ENTRIES {
        return Err(Error::Conflict("This timeline has 500 entries, which is the most."));
    }
    let at = match body.message_id {
        Some(message_id) => {
            let sent_at: Option<OffsetDateTime> = sqlx::query_scalar(
                "SELECT created_at FROM messages
                 WHERE id = $1 AND channel_id = $2 AND deleted_at IS NULL",
            )
            .bind(message_id)
            .bind(channel_id)
            .fetch_optional(&mut *tx)
            .await?;
            sent_at.ok_or(Error::Conflict("That message is not in this channel any more."))?
        }
        None => {
            let now = moment(&mut tx).await?;
            let at = body.at.unwrap_or(now);
            if at > now + AHEAD {
                return invalid("That time is still to come.");
            }
            if at < incident.began_at - EARLIEST {
                return invalid("That is more than 7 days before it began.");
            }
            at.min(now)
        }
    };
    let entry = Uuid::now_v7();
    sqlx::query(
        "INSERT INTO incident_entries (id, incident_id, kind, at, added_by, message_id, words)
         VALUES ($1, $2, CASE WHEN $5::uuid IS NULL THEN 'words' ELSE 'message' END,
             $3, $4, $5, $6)",
    )
    .bind(entry)
    .bind(id)
    .bind(at)
    .bind(caller.user_id)
    .bind(body.message_id)
    .bind(words)
    .execute(&mut *tx)
    .await?;
    changed(&mut tx, &access, channel_id, id, body.message_id).await?;
    let entry = one_entry(&mut tx, id, entry, caller).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(entry)))
}

/// Like deleting a message, this also works once the thing is over.
pub async fn remove_entry(
    app: State,
    caller: Caller,
    Path((id, entry)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    app.limits.incident_change(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (incident, access) = lock(&mut tx, id, caller.user_id).await?;
    let channel_id = incident.channel_id;
    let (is_by_server, added_by, message_id): (bool, Option<Uuid>, Option<Uuid>) = sqlx::query_as(
        "SELECT kind NOT IN ('message', 'words'), added_by, message_id
         FROM incident_entries WHERE id = $1 AND incident_id = $2",
    )
    .bind(entry)
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    if is_by_server {
        return Err(Error::Forbidden("Nobody can change what the server wrote."));
    }
    let is_own = added_by == Some(caller.user_id);
    if !is_own {
        access.require_in(channel_id, Permissions::MANAGE_MESSAGES)?;
    }
    sqlx::query("DELETE FROM incident_entries WHERE id = $1").bind(entry).execute(&mut *tx).await?;
    changed(&mut tx, &access, channel_id, id, message_id).await?;
    if !is_own {
        // Never what it said.
        let removed = LogEntry::new("timeline_entry_removed").place(Place::Channel(channel_id));
        removed.person(added_by).add(&mut tx, &access).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn take_over(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<TakeOver>,
) -> Result<Json<Incident>> {
    app.limits.incident_change(caller.user_id)?;
    let me = caller.user_id;
    let mut tx = app.db.begin().await?;
    let (incident, access) = lock(&mut tx, id, me).await?;
    access.require(Permissions::OPEN_INCIDENTS)?;
    if incident.ended_at.is_some() {
        return Err(IS_OVER);
    }
    if incident.in_charge == Some(me) {
        return Ok(Json(incident));
    }
    if incident.in_charge != body.instead_of {
        return Err(Error::Conflict("Someone else has just taken over."));
    }
    sqlx::query("UPDATE incidents SET in_charge = $2 WHERE id = $1")
        .bind(id)
        .bind(me)
        .execute(&mut *tx)
        .await?;
    let now = moment(&mut tx).await?;
    remember(&mut tx, id, "taken_over", me, None, now).await?;
    forget_told(&mut tx, id, Some(me)).await?;
    let channel_id = incident.channel_id;
    LogEntry::new("incident_taken_over")
        .place(Place::Channel(channel_id))
        .person(incident.in_charge)
        .add(&mut tx, &access)
        .await?;
    changed(&mut tx, &access, channel_id, id, None).await?;
    let incident = by_id(&mut tx, id, &access).await?;
    tx.commit().await?;
    Ok(Json(incident))
}

/// Closes the text channel for writing. `delete_empty` takes the voice channel away.
pub async fn end(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<End>,
) -> Result<Json<Incident>> {
    app.limits.incident_change(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (incident, access) = lock(&mut tx, id, caller.user_id).await?;
    require_leading(&incident, &access)?;
    if incident.ended_at.is_some() {
        return Err(Error::Conflict("This is over already."));
    }
    let now = moment(&mut tx).await?;
    sqlx::query("UPDATE incidents SET ended_at = $2 WHERE id = $1")
        .bind(id)
        .bind(now)
        .execute(&mut *tx)
        .await?;
    remember(&mut tx, id, "ended", caller.user_id, None, now).await?;
    if let Some(message_id) = body.write_up_id {
        attach(&mut tx, &access, id, message_id).await?;
    }
    forget_told(&mut tx, id, None).await?;
    if app.media.is_none()
        && let Some(call) = call_of(&mut tx, id).await?
    {
        // Calls were turned off since, so nobody is in there, and nothing else would look.
        channels::remove(&mut tx, access.server_id, call, None).await?;
    }
    finish(tx, "incident_ended", incident.channel_id, id, &access).await
}

/// Keeps the voice channel if it is still there, because people may be in it.
pub async fn open_again(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
) -> Result<Json<Incident>> {
    app.limits.incident_change(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (incident, access) = lock(&mut tx, id, caller.user_id).await?;
    require_leading(&incident, &access)?;
    if incident.ended_at.is_none() {
        return Err(Error::Conflict("This is open already."));
    }
    require_few_open(&mut tx, &access).await?;
    if call_of(&mut tx, id).await?.is_none() {
        require_calls(&app)?;
        channels::require_room(&mut tx, access.server_id, 1).await?;
        make_call(&mut tx, access.server_id, id, incident.channel_id).await?;
    }
    sqlx::query("UPDATE incidents SET ended_at = NULL WHERE id = $1")
        .bind(id)
        .execute(&mut *tx)
        .await?;
    let now = moment(&mut tx).await?;
    remember(&mut tx, id, "opened_again", caller.user_id, None, now).await?;
    finish(tx, "incident_reopened", incident.channel_id, id, &access).await
}

/// Tells everyone what ending or opening again changed, and saves it.
async fn finish(
    mut tx: sqlx::Transaction<'_, sqlx::Postgres>,
    action: &'static str,
    channel_id: Uuid,
    id: Uuid,
    access: &Access,
) -> Result<Json<Incident>> {
    LogEntry::new(action).place(Place::Channel(channel_id)).add(&mut tx, access).await?;
    changed(&mut tx, access, channel_id, id, None).await?;
    events::emit(&mut tx, access.server_id, Event::ChannelsChanged).await?;
    let access = Access::load(&mut tx, access.server_id, access.user_id).await?;
    let incident = by_id(&mut tx, id, &access).await?;
    tx.commit().await?;
    Ok(Json(incident))
}

/// Whoever is in charge, and people who may open one. Seeing its channel is checked already.
fn require_leading(incident: &Incident, access: &Access) -> Result<()> {
    if incident.in_charge == Some(access.user_id) && access.timed_out_until.is_none() {
        return Ok(());
    }
    access.require(Permissions::OPEN_INCIDENTS)
}

fn require_calls(app: &App) -> Result<()> {
    if app.media.is_none() {
        return Err(Error::Unavailable("Calls are not set up on this server."));
    }
    Ok(())
}

/// Counts only those that the person sees, because the answer would give hidden ones away.
async fn require_few_open(db: &mut PgConnection, access: &Access) -> Result<()> {
    let open: Vec<Uuid> = sqlx::query_scalar(
        "SELECT channel_id FROM incidents WHERE server_id = $1 AND ended_at IS NULL",
    )
    .bind(access.server_id)
    .fetch_all(db)
    .await?;
    if open.into_iter().filter(|id| access.can_view(*id)).count() >= OPEN_PER_SERVER {
        return Err(Error::Conflict("Five of these are open already. End one first."));
    }
    Ok(())
}

/// The start of the line, as long as the name of a channel can be.
fn short(line: &str) -> String {
    if line.chars().count() <= NAME_CHARS {
        return line.to_owned();
    }
    let mut start: String = line.chars().take(NAME_CHARS - 1).collect();
    if let Some(at) = start.rfind(char::is_whitespace).filter(|at| *at > start.len() / 2) {
        start.truncate(at);
    }
    // An emoji that was cut in two can leave signs that nobody sees.
    while text::name("The name", &start, NAME_CHARS).is_err() && start.pop().is_some() {}
    format!("{}…", start.trim_end())
}

/// Outside every group, and open to whoever can see channels until it gets overrides.
async fn make_channel(
    db: &mut PgConnection,
    server_id: Uuid,
    name: &str,
    topic: &str,
    kind: Kind,
) -> Result<Uuid> {
    let position = order::last_channel(&mut *db, server_id, None).await?;
    let channel = New { group_id: None, name, topic, position, kind, sound: Sound::default() };
    channel.insert(db, server_id).await
}

/// Makes the voice channel, for whoever can see the text channel at this moment. Copies nothing
/// else that people are allowed there.
async fn make_call(
    db: &mut PgConnection,
    server_id: Uuid,
    id: Uuid,
    channel_id: Uuid,
) -> Result<()> {
    let name = channels::name(&mut *db, channel_id).await?;
    let group_id = overrides::followed_group(&mut *db, channel_id).await?;
    let call = make_channel(&mut *db, server_id, &name, "", Kind::Voice).await?;
    sqlx::query(
        "INSERT INTO overrides (server_id, channel_id, role_id, user_id, allow, deny)
         SELECT o.server_id, $2, o.role_id, o.user_id,
             CASE WHEN o.allow & $3 <> 0 THEN $3 | $4 ELSE 0 END, o.deny & $3
         FROM overrides o
         WHERE (o.group_id = $5 OR $5 IS NULL AND o.channel_id = $1) AND (o.allow | o.deny) & $3 <> 0",
    )
    .bind(channel_id)
    .bind(call)
    .bind(Permissions::VIEW_CHANNEL)
    .bind(Permissions::CONNECT)
    .bind(group_id)
    .execute(&mut *db)
    .await?;
    sqlx::query("INSERT INTO incident_calls (channel_id, incident_id) VALUES ($1, $2)")
        .bind(call)
        .bind(id)
        .execute(db)
        .await?;
    Ok(())
}

async fn call_of(db: &mut PgConnection, id: Uuid) -> Result<Option<Uuid>> {
    let query = "SELECT channel_id FROM incident_calls WHERE incident_id = $1";
    Ok(sqlx::query_scalar(query).bind(id).fetch_optional(db).await?)
}

/// Whether this is the voice channel of one, which goes away by itself.
pub async fn has_call_in(db: &mut PgConnection, channel_id: Uuid) -> Result<bool> {
    let query = "SELECT EXISTS (SELECT FROM incident_calls WHERE channel_id = $1)";
    Ok(sqlx::query_scalar(query).bind(channel_id).fetch_one(db).await?)
}

/// Keeps the voice channel while someone who was just let in connects.
pub async fn note_joining(db: &mut PgConnection, channel_id: Uuid) -> Result<()> {
    sqlx::query("UPDATE incident_calls SET last_joined_at = now() WHERE channel_id = $1")
        .bind(channel_id)
        .execute(db)
        .await?;
    Ok(())
}

/// Deletes the voice channels of what is over, as soon as their call is.
pub async fn delete_empty(app: &App, seen: &Seen, now: Instant) -> Result<()> {
    const UNUSED: &str = "SELECT c.server_id, c.id FROM incident_calls v
         JOIN channels c ON c.id = v.channel_id
         WHERE v.last_joined_at < now() - make_interval(secs => $1)
             AND NOT EXISTS (SELECT FROM incidents i
                 WHERE i.id = v.incident_id AND i.ended_at IS NULL)
             AND ($2::uuid IS NULL OR c.id = $2)";
    let unused: Vec<(Uuid, Uuid)> = sqlx::query_as(UNUSED)
        .bind(OVER_AFTER.as_secs_f64())
        .bind(None::<Uuid>)
        .fetch_all(&app.db)
        .await?;
    for (server_id, channel_id) in unused {
        if !seen.is_over(now, channel_id, OVER_AFTER) {
            continue;
        }
        let mut tx = app.db.begin().await?;
        events::lock_server(&mut tx, server_id).await?;
        // It may have been opened again, or someone let in, since.
        let still: Option<(Uuid, Uuid)> = sqlx::query_as(UNUSED)
            .bind(OVER_AFTER.as_secs_f64())
            .bind(channel_id)
            .fetch_optional(&mut *tx)
            .await?;
        if still.is_some() {
            channels::remove(&mut tx, server_id, channel_id, None).await?;
            tx.commit().await?;
        }
    }
    Ok(())
}

/// Marks a message of the caller as the one that says how it went.
async fn attach(db: &mut PgConnection, access: &Access, id: Uuid, message_id: Uuid) -> Result<()> {
    const NOT_THEIRS: Error = Error::Conflict("The write-up has to be a message of yours here.");
    let channel: Option<Uuid> = sqlx::query_scalar(
        "SELECT m.channel_id FROM messages m JOIN channels c ON c.id = m.channel_id
         WHERE m.id = $1 AND m.author_id = $2 AND m.deleted_at IS NULL AND c.server_id = $3",
    )
    .bind(message_id)
    .bind(access.user_id)
    .bind(access.server_id)
    .fetch_optional(&mut *db)
    .await?;
    let channel = channel.filter(|id| access.can_view(*id)).ok_or(NOT_THEIRS)?;
    let added = sqlx::query(
        "INSERT INTO incident_write_ups (message_id, incident_id, began_at, ended_at)
         SELECT $1, id, began_at, ended_at FROM incidents WHERE id = $2
         ON CONFLICT DO NOTHING",
    )
    .bind(message_id)
    .bind(id)
    .execute(&mut *db)
    .await?;
    if added.rows_affected() == 0 {
        return Err(Error::Conflict("That message already is a write-up."));
    }
    let event = Event::MessageUpdated { channel, message: message_id };
    events::emit(db, access.server_id, event).await?;
    Ok(())
}

/// For messages that are deleted for good. One that a report hid may come back, and is a write-up
/// again then.
pub async fn forget_write_ups(db: &mut PgConnection, messages: &[Uuid]) -> Result<()> {
    sqlx::query("DELETE FROM incident_write_ups WHERE message_id = ANY($1)")
        .bind(messages)
        .execute(db)
        .await?;
    Ok(())
}

/// Leads each write-up to the timeline, for a viewer who can see that. All of them are in
/// servers that the viewer is in.
pub async fn fill_write_ups(
    db: &mut PgConnection,
    messages: &mut [Message],
    viewer: Uuid,
) -> Result<()> {
    let places: Vec<Whereabouts> =
        messages.iter().filter_map(|m| m.write_up.as_ref()?.place).collect();
    if places.is_empty() {
        return Ok(());
    }
    let channels: Vec<_> = places.iter().map(|place| (place.server, place.channel)).collect();
    let visible = which_visible(&mut *db, viewer, &channels).await?;
    // The rules for who sees a channel go with it, so this has to be asked after that.
    let there: Vec<Uuid> = sqlx::query_scalar("SELECT id FROM channels WHERE id = ANY($1)")
        .bind(channels.iter().map(|(_, id)| *id).collect::<Vec<_>>())
        .fetch_all(db)
        .await?;
    let seen: HashSet<Uuid> = channels
        .into_iter()
        .zip(visible)
        .filter(|((_, id), visible)| *visible && there.contains(id))
        .map(|((_, id), _)| id)
        .collect();
    for message in messages {
        if let Some(write_up) = &mut message.write_up {
            write_up.show_to(|id| seen.contains(&id));
        }
    }
    Ok(())
}

/// Call when a message is emptied or shown again. In a timeline, its record stays.
pub async fn message_changed(db: &mut PgConnection, server_id: Uuid, id: Uuid) -> Result<()> {
    for (channel, incident) in with_messages(db, &[id]).await? {
        events::emit(db, server_id, Event::IncidentChanged { channel, incident }).await?;
    }
    Ok(())
}

/// The channel and id of each incident with one of these messages in its timeline.
pub async fn with_messages(db: &mut PgConnection, messages: &[Uuid]) -> Result<Vec<(Uuid, Uuid)>> {
    let found = sqlx::query_as(
        "SELECT DISTINCT i.channel_id, i.id
         FROM incident_entries e JOIN incidents i ON i.id = e.incident_id
         WHERE e.message_id = ANY($1)",
    )
    .bind(messages)
    .fetch_all(db)
    .await?;
    Ok(found)
}

/// Nobody is in charge of what someone led who leaves the server.
pub async fn forget_member(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    sqlx::query(
        "DELETE FROM incident_told t USING incidents i
         WHERE t.user_id = $2 AND i.id = t.incident_id AND i.server_id = $1",
    )
    .bind(server_id)
    .bind(user_id)
    .execute(&mut *db)
    .await?;
    let led: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "UPDATE incidents SET in_charge = NULL WHERE server_id = $1 AND in_charge = $2
         RETURNING channel_id, id",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    for (channel, incident) in led {
        events::emit(&mut *db, server_id, Event::IncidentChanged { channel, incident }).await?;
    }
    Ok(())
}

/// Something that broke, for the notifications of a phone.
#[derive(PartialEq, Serialize, sqlx::FromRow)]
pub struct Notice {
    pub incident_id: Uuid,
    server_id: Uuid,
    server_name: String,
    channel_id: Uuid,
    channel_name: String,
    opened_by_name: String,
    /// What is wrong.
    line: String,
}

/// What someone was told of in the last day and has not seen, where they want to be notified and
/// in channels that they can see at this moment. The newest is first.
pub async fn notices(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<Notice>> {
    let mut notices: Vec<Notice> = sqlx::query_as(
        "SELECT i.id AS incident_id, i.server_id, s.name AS server_name, i.channel_id,
             c.name AS channel_name, coalesce(o.display_name, 'Deleted account') AS opened_by_name,
             coalesce(nullif(c.topic, ''), c.name) AS line
         FROM incident_told t JOIN incidents i ON i.id = t.incident_id
         JOIN servers s ON s.id = i.server_id JOIN channels c ON c.id = i.channel_id
         JOIN members m ON m.server_id = i.server_id AND m.user_id = t.user_id
         JOIN users u ON u.id = t.user_id AND NOT u.do_not_disturb
         LEFT JOIN channel_notify n ON n.user_id = t.user_id AND n.channel_id = i.channel_id
         LEFT JOIN users o ON o.id = i.opened_by
         WHERE t.user_id = $1 AND i.began_at > now() - interval '1 day'
             AND coalesce(n.level, m.notify) <> 'nothing'
             AND NOT m.notify_muted AND n.muted IS NOT TRUE
         ORDER BY i.began_at DESC, i.id",
    )
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    let places: Vec<_> = notices.iter().map(|n| (n.server_id, n.channel_id)).collect();
    let mut visible = which_visible(db, user_id, &places).await?.into_iter();
    notices.retain(|_| visible.next() == Some(true));
    notices.truncate(MOST_NOTICES);
    Ok(notices)
}

/// It is not new any more to one person, or to everyone.
async fn forget_told(db: &mut PgConnection, id: Uuid, only: Option<Uuid>) -> Result<()> {
    let seen: Vec<Uuid> = sqlx::query_scalar(
        "DELETE FROM incident_told WHERE incident_id = $1 AND ($2::uuid IS NULL OR user_id = $2)
         RETURNING user_id",
    )
    .bind(id)
    .bind(only)
    .fetch_all(&mut *db)
    .await?;
    events::tell_people(db, &seen, Personal::IncidentSeen { incident_id: id }).await
}

/// Those of the channels, by the id of the text channel.
pub async fn among(
    db: &mut PgConnection,
    access: &Access,
    channels: &[Uuid],
) -> Result<HashMap<Uuid, Incident>> {
    let found: Vec<Incident> =
        sqlx::query_as(select_incidents!("WHERE i.server_id = $2 AND i.channel_id = ANY($3)"))
            .bind(access.user_id)
            .bind(access.server_id)
            .bind(channels)
            .fetch_all(db)
            .await?;
    Ok(found.into_iter().map(|i| (i.channel_id, seen_by(i, access))).collect())
}

/// Whoever deals with channels can give each of the two rules of its own.
fn seen_by(mut incident: Incident, access: &Access) -> Incident {
    incident.voice_channel_id = incident.voice_channel_id.filter(|id| access.can_view(*id));
    incident
}

async fn by_id(db: &mut PgConnection, id: Uuid, access: &Access) -> Result<Incident> {
    let found = sqlx::query_as(select_incidents!("WHERE i.id = $2"));
    Ok(seen_by(found.bind(access.user_id).bind(id).fetch_one(db).await?, access))
}

async fn channel_of(db: &mut PgConnection, id: Uuid) -> Result<Uuid> {
    let query = "SELECT channel_id FROM incidents WHERE id = $1";
    Ok(sqlx::query_scalar(query).bind(id).fetch_one(db).await?)
}

/// Finds one that the person can see. Nothing in its server changes until the transaction ends.
async fn lock(db: &mut PgConnection, id: Uuid, user_id: Uuid) -> Result<(Incident, Access)> {
    let channel_id = channel_of(db, id).await?;
    let access = access::lock_for_channel(db, channel_id, user_id).await?;
    Ok((by_id(db, id, &access).await?, access))
}

/// This moment. `now()` is when the transaction began, and it may have waited since.
async fn moment(db: &mut PgConnection) -> Result<OffsetDateTime> {
    Ok(sqlx::query_scalar("SELECT clock_timestamp()").fetch_one(db).await?)
}

/// Adds what the server itself has to say to the timeline. Always fits.
async fn remember(
    db: &mut PgConnection,
    id: Uuid,
    kind: &str,
    by: Uuid,
    person: Option<Uuid>,
    at: OffsetDateTime,
) -> Result<()> {
    sqlx::query(
        "INSERT INTO incident_entries (id, incident_id, kind, at, added_by, person_id)
         VALUES ($1, $2, $3, $4, $5, $6)",
    )
    .bind(Uuid::now_v7())
    .bind(id)
    .bind(kind)
    .bind(at)
    .bind(by)
    .bind(person)
    .execute(db)
    .await?;
    Ok(())
}

/// Tells everyone who can see the channel. `message` was added or taken out, and says so.
async fn changed(
    db: &mut PgConnection,
    access: &Access,
    channel: Uuid,
    incident: Uuid,
    message: Option<Uuid>,
) -> Result<()> {
    if let Some(message) = message {
        let event = Event::MessageUpdated { channel, message };
        events::emit(&mut *db, access.server_id, event).await?;
    }
    events::emit(db, access.server_id, Event::IncidentChanged { channel, incident }).await?;
    Ok(())
}

/// The whole timeline, or only one entry.
async fn entries(
    db: &mut PgConnection,
    id: Uuid,
    only: Option<Uuid>,
    viewer: Uuid,
) -> Result<Vec<Entry>> {
    let mut entries: Vec<Entry> = sqlx::query_as(
        "SELECT e.id, e.kind, e.at, e.added_by, a.display_name AS added_by_name, e.person_id,
             p.display_name AS person_name, e.words, e.message_id
         FROM incident_entries e LEFT JOIN users a ON a.id = e.added_by
         LEFT JOIN users p ON p.id = e.person_id
         WHERE e.incident_id = $1 AND ($2::uuid IS NULL OR e.id = $2) ORDER BY e.at, e.id",
    )
    .bind(id)
    .bind(only)
    .fetch_all(&mut *db)
    .await?;
    let ids: Vec<Uuid> = entries.iter().filter_map(|entry| entry.message_id).collect();
    if !ids.is_empty() {
        let loaded = messages::by_ids(db, &ids, Some(viewer)).await?;
        let mut loaded: HashMap<Uuid, Message> = loaded.into_iter().map(|m| (m.id, m)).collect();
        for entry in &mut entries {
            entry.message = entry.message_id.and_then(|id| loaded.remove(&id));
        }
    }
    Ok(entries)
}

async fn one_entry(db: &mut PgConnection, id: Uuid, entry: Uuid, caller: Caller) -> Result<Entry> {
    entries(db, id, Some(entry), caller.user_id).await?.pop().ok_or(Error::NotFound)
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use sqlx::PgPool;

    use super::{Uuid, *};
    use crate::temporary::tests::app_with_calls;

    #[sqlx::test]
    async fn only_empty_calls_of_what_is_over_are_deleted(db: PgPool) {
        let (server, user) = (Uuid::now_v7(), Uuid::now_v7());
        // Of `orphan`, the text channel is gone.
        let calls: [Uuid; 5] = std::array::from_fn(|_| Uuid::now_v7());
        let [open, used, joining, empty, orphan] = calls;
        sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
            "INSERT INTO users (id, username, display_name, password_hash)
                 VALUES ('{user}', 'ann', 'ann', '');
             INSERT INTO servers (id, name, owner_id) VALUES ('{server}', 's', '{user}');
             INSERT INTO roles (id, server_id, name, position, permissions)
                 VALUES (gen_random_uuid(), '{server}', 'everyone', 0, 0);
             INSERT INTO channels (id, server_id, name, topic, position, kind)
                 SELECT id::uuid, '{server}', 'c', '', 0, 'voice' FROM unnest(
                     ARRAY['{open}', '{used}', '{joining}', '{empty}', '{orphan}']) id;
             INSERT INTO incidents (id, server_id, channel_id, nonce, ended_at)
                 SELECT id, server_id, id, id, CASE WHEN id <> '{open}' THEN now() END
                 FROM channels WHERE id <> '{orphan}';
             INSERT INTO incident_calls (channel_id, incident_id, last_joined_at)
                 SELECT c.id, i.id, now() - CASE WHEN c.id = '{joining}'
                     THEN interval '0' ELSE interval '31 seconds' END
                 FROM channels c LEFT JOIN incidents i ON i.id = c.id"
        )))
        .execute(&db)
        .await
        .unwrap();
        let app = app_with_calls(db.clone());
        let left = async || -> Vec<Uuid> {
            sqlx::query_scalar("SELECT id FROM channels ORDER BY id").fetch_all(&db).await.unwrap()
        };

        // After a restart, any of them may have been in use until a moment ago.
        let start = Instant::now();
        let at = |seconds| start + Duration::from_secs(seconds);
        let mut seen = Seen::default();
        seen.update(at(0), []);
        seen.update(at(20), [used]);
        delete_empty(&app, &seen, at(29)).await.unwrap();
        assert_eq!(left().await.len(), 5);
        delete_empty(&app, &seen, at(30)).await.unwrap();
        assert_eq!(left().await, [open, used, joining]);
        delete_empty(&app, &seen, at(50)).await.unwrap();
        assert_eq!(left().await, [open, joining]);
    }

    #[test]
    fn a_long_line_is_cut_between_words() {
        assert_eq!(short("The game server is down"), "The game server is down");
        let long = "The game server is down since the update of last night, and nobody can join";
        assert_eq!(short(long), "The game server is down since the update of last night,…");
        assert_eq!(short(&"x".repeat(61)), format!("{}…", "x".repeat(59)));
        // Cut in the middle of an emoji that is made of several.
        let family = format!("{}👨‍👩‍👧 broke the server again today", "x".repeat(57));
        for name in [short(long), short(&family)] {
            assert!(text::name("The name", &name, NAME_CHARS).is_ok(), "{name}");
        }
    }
}
