//! Lets people without an account into one call for one evening, as `docs/guests.md`
//! describes.
//!
//! A guest is no member with fewer rights. They stand in tables of their own, and their token
//! is of another kind, so everything is closed to them unless it takes a `GuestCaller`. What
//! they may do is worked out from the rights of whoever made the pass, at each moment.

use std::{
    collections::{HashMap, HashSet},
    sync::{
        Mutex, MutexGuard,
        atomic::{AtomicBool, Ordering},
    },
};

use axum::{
    extract::FromRequestParts,
    http::{StatusCode, request::Parts},
    response::Response,
};
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    about::About,
    access::{self, Access},
    auth::{self, Caller, ClientAddress},
    channels::Kind,
    error::{Error, Result, invalid},
    events,
    extract::{Json, Path},
    live::Connections,
    lockdown,
    log::Entry,
    media::Device,
    names::name_shapes,
    overrides::Place,
    permissions::Permissions,
    profiles, text,
};

pub mod live;

type State = axum::extract::State<App>;

const PASSES_PER_SERVER: i64 = 50;
const GUESTS_PER_CALL: i64 = 10;
const LONGEST_MINUTES: i64 = 24 * 60;
const MOST_USES: i64 = 10;
const NAME_CHARS: usize = 40;

/// What a pass needs to go on. Each check asks for it, so a pass is over at its time also when
/// nobody has cleaned up yet. Guests may be without a member for 60 seconds.
macro_rules! lasts {
    () => {
        "(p.expires_at > now() AND p.made_by IS NOT NULL
          AND (p.alone_since IS NULL OR p.alone_since > now() - interval '60 seconds'))"
    };
}

/// The same for a code that was never right and for one that is over.
const INVALID: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "guest_pass_not_valid",
    "That guest pass is not valid. It may have ended.",
);
const TURNED_OFF: Error =
    Error::Refused(StatusCode::FORBIDDEN, "guests_off", "This server does not take guests.");
const ENDED: Error = Error::Unauthorized("Your guest pass has ended.");

/// What this server remembers about guests while it runs.
#[derive(Default)]
pub struct Guests {
    pub connections: Connections,
    /// False once there was no pass to look after.
    none: AtomicBool,
    /// Everyone without an account in a call. Others have to see who it is until they are
    /// really gone, which is a moment after the database has forgotten them.
    seen: Mutex<HashMap<Uuid, (Shown, bool)>>,
    /// The sessions of members whose app can show guests, with the number of connections.
    apps: Mutex<HashMap<Uuid, usize>>,
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|e| e.into_inner())
}

/// Lasts as long as the live connection of an app that can show guests.
pub struct KnowsGuests(App, Uuid);

impl App {
    pub fn knows_guests(&self, session: Uuid) -> KnowsGuests {
        *lock(&self.guests.apps).entry(session).or_default() += 1;
        KnowsGuests(self.clone(), session)
    }
}

impl Drop for KnowsGuests {
    fn drop(&mut self) {
        let mut apps = lock(&self.0.guests.apps);
        if let Some(count) = apps.get_mut(&self.1) {
            *count -= 1;
            if *count == 0 {
                apps.remove(&self.1);
            }
        }
    }
}

/// What people in the call see of a guest.
#[derive(Clone, PartialEq, Serialize)]
pub struct Shown {
    /// What they typed.
    pub name: String,
    /// Whoever made the pass.
    pub guest_of: Option<Uuid>,
    /// Whether the pass lets them speak at all.
    pub may_speak: bool,
    /// When the pass ends at the latest.
    #[serde(with = "time::serde::rfc3339")]
    pub expires_at: OffsetDateTime,
}

/// What a guest may do now, in the only channel where they may do anything.
#[derive(Clone, Copy)]
pub struct Rights {
    channel_id: Uuid,
    permissions: Permissions,
}

impl Rights {
    pub fn in_channel(self, channel_id: Uuid) -> Permissions {
        if channel_id == self.channel_id { self.permissions } else { Permissions::NONE }
    }
}

/// What a pass allows at most. `None` if whoever made it may not do this any more. A pass is
/// never worth more than its maker, so nobody can speak on as their own guest.
fn allowed_by(maker: &Access, channel_id: Uuid, may_speak: bool) -> Option<Permissions> {
    let own = maker.channel(channel_id);
    if !own.contains(Permissions::INVITE_GUESTS | Permissions::CONNECT) {
        return None;
    }
    let guest = Permissions::VIEW_CHANNEL | Permissions::CONNECT;
    let speaks = may_speak && own.contains(Permissions::SPEAK);
    Some(if speaks { guest | Permissions::SPEAK } else { guest })
}

/// What the guests with these sessions may do, by guest and session. Whoever is missing may do
/// nothing. Everything that lets a guest in or keeps them in a call asks this.
pub async fn rights(
    app: &App,
    db: &mut PgConnection,
    sessions: &[Uuid],
) -> Result<HashMap<(Uuid, Uuid), Rights>> {
    #[derive(sqlx::FromRow)]
    struct Row {
        id: Uuid,
        session_id: Uuid,
        server_id: Uuid,
        channel_id: Uuid,
        made_by: Uuid,
        may_speak: bool,
    }
    if sessions.is_empty() || !app.config.guests {
        return Ok(HashMap::new());
    }
    let rows: Vec<Row> = sqlx::query_as(concat!(
        "SELECT g.id, g.session_id, p.server_id, p.channel_id, p.made_by,
             p.may_speak AND NOT g.muted AS may_speak
         FROM guests g JOIN guest_passes p ON p.id = g.pass_id
         WHERE g.session_id = ANY($1) AND ",
        lasts!()
    ))
    .bind(sessions)
    .fetch_all(&mut *db)
    .await?;
    let makers = find_makers(db, rows.iter().map(|row| (row.server_id, row.made_by))).await?;
    let allowed = rows.into_iter().filter_map(|row| {
        let maker = makers.get(&(row.server_id, row.made_by))?;
        let permissions = allowed_by(maker, row.channel_id, row.may_speak)?;
        let rights = Rights { channel_id: row.channel_id, permissions };
        Some(((row.id, row.session_id), rights))
    });
    Ok(allowed.collect())
}

/// What these people may do, by server and person.
async fn find_makers(
    db: &mut PgConnection,
    people: impl Iterator<Item = (Uuid, Uuid)>,
) -> Result<HashMap<(Uuid, Uuid), Access>> {
    let mut servers = HashMap::<Uuid, Vec<Uuid>>::new();
    for (server_id, user_id) in people {
        servers.entry(server_id).or_default().push(user_id);
    }
    let mut found = HashMap::new();
    for (server_id, people) in servers {
        let all = Access::find_all(db, server_id, &people).await?;
        found.extend(all.into_iter().map(|(user_id, access)| ((server_id, user_id), access)));
    }
    Ok(found)
}

/// The guest behind a request. `Caller` never accepts their token, and this one never accepts
/// that of a member.
pub struct GuestCaller {
    pub id: Uuid,
    pub session_id: Uuid,
    pub channel_id: Uuid,
    pub permissions: Permissions,
}

impl FromRequestParts<App> for GuestCaller {
    type Rejection = Error;

    async fn from_request_parts(parts: &mut Parts, app: &App) -> Result<Self> {
        let token = auth::token(parts).ok_or(ENDED)?;
        let mut db = app.db.acquire().await?;
        let found: Option<(Uuid, Uuid)> =
            sqlx::query_as("SELECT id, session_id FROM guests WHERE token_hash = $1")
                .bind(auth::hash_token(token))
                .fetch_optional(&mut *db)
                .await?;
        let (id, session_id) = found.ok_or(ENDED)?;
        app.limits.request(id)?;
        let mut rights = rights(app, &mut db, &[session_id]).await?;
        let rights = rights.remove(&(id, session_id)).ok_or(ENDED)?;
        let Rights { channel_id, permissions } = rights;
        Ok(Self { id, session_id, channel_id, permissions })
    }
}

// What members do.

#[derive(Deserialize)]
#[serde(default)]
pub struct Create {
    expires_in_minutes: i64,
    max_uses: i64,
    may_speak: bool,
}

impl Default for Create {
    fn default() -> Self {
        Self { expires_in_minutes: 4 * 60, max_uses: 1, may_speak: true }
    }
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Pass {
    id: Uuid,
    made_by: Option<Uuid>,
    #[serde(with = "time::serde::rfc3339")]
    expires_at: OffsetDateTime,
    max_uses: i32,
    uses: i32,
    may_speak: bool,
    #[sqlx(skip)]
    guests: Vec<Inside>,
}

/// A guest who has not left, whether they are in the call at this moment or not.
#[derive(Serialize)]
pub struct Inside {
    user_id: Uuid,
    name: String,
}

#[derive(Serialize)]
pub struct Made {
    #[serde(flatten)]
    pass: Pass,
    /// Only told here. The server keeps no copy.
    code: String,
    /// The people in the call whose app shows a guest as "Someone".
    older_apps: Vec<Uuid>,
}

pub async fn create(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Made>)> {
    if !(1..=LONGEST_MINUTES).contains(&body.expires_in_minutes) {
        return invalid(format!("A guest pass lasts 1 to {LONGEST_MINUTES} minutes."));
    }
    if !(1..=MOST_USES).contains(&body.max_uses) {
        return invalid(format!("A guest pass can be used 1 to {MOST_USES} times."));
    }
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::INVITE_GUESTS)?;
    access.require_in(channel_id, Permissions::CONNECT)?;
    if !app.config.guests {
        return Err(TURNED_OFF);
    }
    if app.config.calls.is_none() {
        return Err(Error::Unavailable("Calls are not set up on this server."));
    }
    let kind: Kind = sqlx::query_scalar("SELECT kind FROM channels WHERE id = $1")
        .bind(channel_id)
        .fetch_one(&mut *tx)
        .await?;
    if kind != Kind::Voice {
        return Err(Error::Forbidden("Text channels do not hold calls."));
    }
    let open: i64 = sqlx::query_scalar(concat!(
        "SELECT count(*) FROM guest_passes p WHERE p.server_id = $1 AND ",
        lasts!()
    ))
    .bind(access.server_id)
    .fetch_one(&mut *tx)
    .await?;
    if open >= PASSES_PER_SERVER {
        return Err(Error::Conflict("This server has too many guest passes. End some first."));
    }
    let code = auth::secret::<16>();
    let pass: Pass = sqlx::query_as(
        "INSERT INTO guest_passes
             (id, code_hash, server_id, channel_id, made_by, may_speak, max_uses, expires_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7::int, now() + make_interval(mins => $8::int))
         RETURNING id, made_by, expires_at, max_uses, uses, may_speak",
    )
    .bind(Uuid::now_v7())
    .bind(auth::hash_token(&code))
    .bind(access.server_id)
    .bind(channel_id)
    .bind(caller.user_id)
    .bind(body.may_speak)
    .bind(body.max_uses)
    .bind(body.expires_in_minutes)
    .fetch_one(&mut *tx)
    .await?;
    Entry::new("guest_pass_created")
        .place(Place::Channel(channel_id))
        .detail("pass_id", pass.id)
        .detail("expires_in_minutes", body.expires_in_minutes)
        .detail("max_uses", body.max_uses)
        .detail("may_speak", body.may_speak)
        .add(&mut tx, &access)
        .await?;
    let older_apps = older_apps(&app, &mut tx, channel_id).await?;
    tx.commit().await?;
    app.guests.none.store(false, Ordering::Release);
    Ok((StatusCode::CREATED, Json(Made { pass, code, older_apps })))
}

/// The members in this call with a device that does not know guests.
async fn older_apps(app: &App, db: &mut PgConnection, channel_id: Uuid) -> Result<Vec<Uuid>> {
    let mut older = Vec::new();
    {
        let apps = lock(&app.guests.apps);
        for (channel, user, session) in app.talking.devices() {
            if channel == channel_id && !apps.contains_key(&session) {
                older.push(user);
            }
        }
    }
    // Leaves out the guests.
    let people = sqlx::query_scalar("SELECT id FROM users WHERE id = ANY($1) ORDER BY id")
        .bind(older)
        .fetch_all(db)
        .await?;
    Ok(people)
}

/// The open passes for a channel: the caller's own, and everyone's for those who manage
/// invites.
pub async fn list(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Vec<Pass>>> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let sees_all = access.server.contains(Permissions::MANAGE_INVITES);
    if !sees_all {
        access.require_in(channel_id, Permissions::INVITE_GUESTS)?;
    }
    let mut passes: Vec<Pass> = sqlx::query_as(concat!(
        "SELECT p.id, p.made_by, p.expires_at, p.max_uses, p.uses, p.may_speak
         FROM guest_passes p WHERE p.channel_id = $1 AND ($2 OR p.made_by = $3) AND ",
        lasts!(),
        " ORDER BY p.id"
    ))
    .bind(channel_id)
    .bind(sees_all)
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    let guests: Vec<(Uuid, Uuid, String)> = sqlx::query_as(
        "SELECT pass_id, id, name FROM guests WHERE pass_id = ANY($1) ORDER BY joined_at, id",
    )
    .bind(passes.iter().map(|pass| pass.id).collect::<Vec<_>>())
    .fetch_all(&mut *db)
    .await?;
    for (pass_id, user_id, name) in guests {
        if let Some(pass) = passes.iter_mut().find(|pass| pass.id == pass_id) {
            pass.guests.push(Inside { user_id, name });
        }
    }
    Ok(Json(passes))
}

/// Ends a pass, and with it the calls of its guests.
pub async fn delete(
    app: State,
    caller: Caller,
    Path((channel_id, pass_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = access::for_channel(&mut tx, channel_id, caller.user_id).await?;
    let made_by: Option<Uuid> =
        sqlx::query_scalar("SELECT made_by FROM guest_passes WHERE id = $1 AND channel_id = $2")
            .bind(pass_id)
            .bind(channel_id)
            .fetch_one(&mut *tx)
            .await?;
    let may =
        made_by == Some(caller.user_id) || access.server.contains(Permissions::MANAGE_INVITES);
    if !may || !end(&mut tx, pass_id, "ended", Some(caller.user_id)).await? {
        return Err(Error::NotFound);
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Whether this is a guest with a pass for that channel.
pub async fn is_in(db: &mut PgConnection, channel_id: Uuid, guest_id: Uuid) -> Result<bool> {
    let found = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM guests g JOIN guest_passes p ON p.id = g.pass_id
             WHERE g.id = $1 AND p.channel_id = $2)",
    )
    .bind(guest_id)
    .bind(channel_id)
    .fetch_one(db)
    .await?;
    Ok(found)
}

/// Mutes a guest, or allows them to speak again. The caller has checked the permission.
pub async fn mute(
    db: &mut PgConnection,
    moderator: &Access,
    channel_id: Uuid,
    guest_id: Uuid,
    muted: bool,
) -> Result<()> {
    let pass_id: Option<Uuid> = sqlx::query_scalar(
        "UPDATE guests SET muted = $2 WHERE id = $1 AND muted <> $2 RETURNING pass_id",
    )
    .bind(guest_id)
    .bind(muted)
    .fetch_optional(&mut *db)
    .await?;
    let Some(pass_id) = pass_id else {
        // As for a member who is muted already, or who was not muted.
        return if muted { Ok(()) } else { Err(Error::NotFound) };
    };
    Entry::new(if muted { "guest_muted" } else { "guest_unmuted" })
        .place(Place::Channel(channel_id))
        .detail("pass_id", pass_id)
        .add(db, moderator)
        .await
}

/// Ends the pass, with every use that is left. Otherwise the same person would be back with
/// the same link.
pub async fn take_out(db: &mut PgConnection, moderator: &Access, guest_id: Uuid) -> Result<()> {
    let pass_id: Uuid = sqlx::query_scalar("SELECT pass_id FROM guests WHERE id = $1")
        .bind(guest_id)
        .fetch_one(&mut *db)
        .await?;
    end(db, pass_id, "taken_out", Some(moderator.user_id)).await?;
    Ok(())
}

// How a pass ends.

/// Forgets a pass and its guests, and says why in the log. That is all: whatever keeps calls in
/// line with permissions then finds nobody behind their devices. False if it was gone.
async fn end(
    db: &mut PgConnection,
    pass_id: Uuid,
    reason: &'static str,
    by: Option<Uuid>,
) -> Result<bool> {
    let gone: Option<(Uuid, Uuid, Option<Uuid>, i32, i32)> = sqlx::query_as(
        "DELETE FROM guest_passes WHERE id = $1
         RETURNING server_id, channel_id,
             (SELECT id FROM users WHERE id = made_by AND NOT being_deleted), uses, max_uses",
    )
    .bind(pass_id)
    .fetch_optional(&mut *db)
    .await?;
    let Some((server_id, channel_id, made_by, uses, max_uses)) = gone else {
        return Ok(false);
    };
    Entry::new("guest_pass_ended")
        .person(made_by)
        .place(Place::Channel(channel_id))
        .detail("pass_id", pass_id)
        .detail("reason", reason)
        .detail("uses", uses)
        .detail("max_uses", max_uses)
        .add_by(db, server_id, by)
        .await?;
    Ok(true)
}

/// Call before deleting a channel.
pub async fn end_in_channel(
    db: &mut PgConnection,
    channel_id: Uuid,
    by: Option<Uuid>,
) -> Result<()> {
    let passes: Vec<Uuid> =
        sqlx::query_scalar("SELECT id FROM guest_passes WHERE channel_id = $1 ORDER BY id")
            .bind(channel_id)
            .fetch_all(&mut *db)
            .await?;
    for pass_id in passes {
        end(db, pass_id, "channel_deleted", by).await?;
    }
    Ok(())
}

/// Ends the passes that are over. Runs once a second, with the devices in calls as the media
/// server told a moment ago, or without them when it did not answer.
pub async fn keep_in_line(app: &App, devices: Option<&Vec<Device>>) {
    // A pass that is made from now on sets it back.
    if app.guests.none.swap(true, Ordering::AcqRel) {
        return;
    }
    let left = match end_passes(app, devices).await {
        Ok(left) => left,
        Err(error) => {
            tracing::warn!(?error, "could not look for guest passes that are over");
            true
        }
    };
    if left {
        app.guests.none.store(false, Ordering::Release);
    }
}

/// True if there are passes left to look after.
async fn end_passes(app: &App, devices: Option<&Vec<Device>>) -> Result<bool> {
    #[derive(sqlx::FromRow)]
    struct Row {
        id: Uuid,
        server_id: Uuid,
        channel_id: Uuid,
        made_by: Option<Uuid>,
        is_expired: bool,
        is_used_up: bool,
        is_alone: bool,
    }
    let mut db = app.db.acquire().await?;
    if let Some(devices) = devices {
        let devices: Vec<(Uuid, Uuid, Uuid)> = devices
            .iter()
            .filter_map(|device| {
                let (user, session) = device.owner()?;
                Some((device.channel_id, user, session))
            })
            .collect();
        let sessions: Vec<Uuid> = devices.iter().map(|device| device.2).collect();
        let channels = with_members(&mut db, devices.into_iter()).await?;
        let channels: Vec<Uuid> = channels.into_iter().collect();
        // It starts with a guest in the call and no member. It goes on if that guest drops out,
        // or a changed app could start it again and again. It stops when a member is there, or
        // when the last guest has left for good.
        sqlx::query(
            "UPDATE guest_passes p SET alone_since = NULL
             WHERE alone_since IS NOT NULL
                 AND (channel_id = ANY($1) OR NOT EXISTS (SELECT FROM guests WHERE pass_id = p.id))",
        )
        .bind(&channels)
        .execute(&mut *db)
        .await?;
        sqlx::query(
            "UPDATE guest_passes p SET alone_since = now()
             WHERE alone_since IS NULL AND channel_id <> ALL($1)
                 AND EXISTS (SELECT FROM guests WHERE pass_id = p.id AND session_id = ANY($2))",
        )
        .bind(&channels)
        .bind(sessions)
        .execute(&mut *db)
        .await?;
    } else {
        // Nobody knows who is there, so the minute starts again once the media server answers.
        sqlx::query("UPDATE guest_passes SET alone_since = NULL WHERE alone_since IS NOT NULL")
            .execute(&mut *db)
            .await?;
    }
    let passes: Vec<Row> = sqlx::query_as(
        "SELECT id, server_id, channel_id, made_by, expires_at <= now() AS is_expired,
             uses >= max_uses AND NOT EXISTS (SELECT FROM guests WHERE pass_id = p.id)
                 AS is_used_up,
             coalesce(alone_since <= now() - interval '60 seconds', false) AS is_alone
         FROM guest_passes p ORDER BY id",
    )
    .fetch_all(&mut *db)
    .await?;
    let makers = passes.iter().filter_map(|pass| Some((pass.server_id, pass.made_by?)));
    let makers = find_makers(&mut db, makers).await?;
    let mut left = false;
    for pass in passes {
        let maker = pass.made_by.and_then(|id| makers.get(&(pass.server_id, id)));
        let reason = if !app.config.guests {
            "turned_off"
        } else if pass.is_expired {
            "expired"
        } else if pass.is_used_up {
            "used_up"
        } else if let Some(maker) = maker {
            if allowed_by(maker, pass.channel_id, false).is_none() {
                "maker_lost_permission"
            } else if pass.is_alone {
                "nobody_there"
            } else {
                left = true;
                continue;
            }
        } else {
            "maker_left"
        };
        let mut tx = app.db.begin().await?;
        end(&mut tx, pass.id, reason, None).await?;
        tx.commit().await?;
    }
    Ok(left)
}

/// The channels with a member of their server in the call. Each device is a channel, a person
/// and a session.
async fn with_members(
    db: &mut PgConnection,
    devices: impl Iterator<Item = (Uuid, Uuid, Uuid)>,
) -> Result<HashSet<Uuid>> {
    let (mut channels, mut people, mut sessions) = (Vec::new(), Vec::new(), Vec::new());
    for (channel, user, session) in devices {
        channels.push(channel);
        people.push(user);
        sessions.push(session);
    }
    if channels.is_empty() {
        return Ok(HashSet::new());
    }
    let found: Vec<Uuid> = sqlx::query_scalar(
        "SELECT DISTINCT d.channel_id
         FROM unnest($1::uuid[], $2::uuid[], $3::uuid[]) AS d (channel_id, user_id, session_id)
         JOIN sessions s ON s.id = d.session_id AND s.user_id = d.user_id AND s.expires_at > now()
         JOIN channels c ON c.id = d.channel_id
         JOIN members m ON m.server_id = c.server_id AND m.user_id = d.user_id",
    )
    .bind(channels)
    .bind(people)
    .bind(sessions)
    .fetch_all(db)
    .await?;
    Ok(found.into_iter().collect())
}

/// Those of these people in calls who are guests, and whether they were muted there.
pub async fn find(
    app: &App,
    in_calls: impl Iterator<Item = Uuid>,
) -> Result<HashMap<Uuid, (Shown, bool)>> {
    let in_calls: HashSet<Uuid> = in_calls.collect();
    let mut db = app.db.acquire().await?;
    let found: Vec<(Uuid, Uuid, String, Option<Uuid>, bool, OffsetDateTime)> = sqlx::query_as(
        "SELECT g.id, g.session_id, g.name, p.made_by, p.may_speak, p.expires_at
         FROM guests g JOIN guest_passes p ON p.id = g.pass_id WHERE g.id = ANY($1)",
    )
    .bind(in_calls.iter().copied().collect::<Vec<_>>())
    .fetch_all(&mut *db)
    .await?;
    let sessions: Vec<Uuid> = found.iter().map(|guest| guest.1).collect();
    let rights = rights(app, &mut db, &sessions).await?;
    let mut seen = lock(&app.guests.seen);
    seen.retain(|id, _| in_calls.contains(id));
    for (id, session, name, guest_of, may_speak, expires_at) in found {
        let speaks = rights
            .get(&(id, session))
            .is_some_and(|own| own.permissions.contains(Permissions::SPEAK));
        seen.insert(id, (Shown { name, guest_of, may_speak, expires_at }, may_speak && !speaks));
    }
    Ok(seen.clone())
}

// What the guests do.

#[derive(Deserialize)]
pub struct Look {
    code: String,
}

/// What someone sees before they give a name.
#[derive(Serialize)]
pub struct Offer {
    server_name: String,
    channel_name: String,
    /// The display name of whoever made the pass.
    made_by: String,
    #[serde(with = "time::serde::rfc3339")]
    expires_at: OffsetDateTime,
    may_speak: bool,
    /// Whether someone in the call records it at this moment.
    is_recorded: bool,
    /// Whether a member is in the call. Nobody can join before that.
    is_someone_there: bool,
    #[serde(flatten)]
    about: About,
}

#[derive(sqlx::FromRow)]
struct Open {
    id: Uuid,
    server_id: Uuid,
    channel_id: Uuid,
    made_by: Uuid,
    may_speak: bool,
    expires_at: OffsetDateTime,
}

/// Finds the pass that a code is for, if it can still be used.
async fn find_open(app: &App, db: &mut PgConnection, code: &str) -> Result<Open> {
    if !app.config.guests {
        return Err(INVALID);
    }
    let pass: Option<Open> = sqlx::query_as(concat!(
        "SELECT p.id, p.server_id, p.channel_id, p.made_by, p.may_speak, p.expires_at
         FROM guest_passes p WHERE p.code_hash = $1 AND p.uses < p.max_uses AND ",
        lasts!()
    ))
    .bind(auth::hash_token(code))
    .fetch_optional(&mut *db)
    .await?;
    let pass = pass.ok_or(INVALID)?;
    let maker = Access::find(db, pass.server_id, pass.made_by).await?.ok_or(INVALID)?;
    allowed_by(&maker, pass.channel_id, false).ok_or(INVALID)?;
    Ok(pass)
}

pub async fn look(
    app: State,
    ClientAddress(address): ClientAddress,
    Json(body): Json<Look>,
) -> Result<Json<Offer>> {
    app.limits.stranger(address)?;
    app.limits.register(address)?;
    let mut db = app.db.acquire().await?;
    let pass = find_open(&app, &mut db, &body.code).await?;
    app.limits.code_was_right(address);
    let (server_name, channel_name, made_by) = sqlx::query_as(
        "SELECT s.name, c.name, u.display_name FROM servers s, channels c, users u
         WHERE s.id = $1 AND c.id = $2 AND u.id = $3",
    )
    .bind(pass.server_id)
    .bind(pass.channel_id)
    .bind(pass.made_by)
    .fetch_optional(&mut *db)
    .await?
    .ok_or(INVALID)?;
    let is_someone_there = is_someone_there(&app, &mut db, pass.channel_id).await?;
    let recording = app.keys.recordings.people();
    Ok(Json(Offer {
        server_name,
        channel_name,
        made_by,
        expires_at: pass.expires_at,
        may_speak: pass.may_speak,
        is_someone_there,
        is_recorded: recording.iter().any(|(channel_id, _)| *channel_id == pass.channel_id),
        about: app.config.about.clone(),
    }))
}

/// Whether a member is in the call of a channel.
async fn is_someone_there(app: &App, db: &mut PgConnection, channel_id: Uuid) -> Result<bool> {
    let here = app.talking.devices().into_iter().filter(|device| device.0 == channel_id);
    Ok(!with_members(db, here).await?.is_empty())
}

#[derive(Deserialize)]
pub struct Join {
    code: String,
    name: String,
}

#[derive(Serialize)]
pub struct Joined {
    token: String,
    /// Stands for the guest wherever a member has the id of their account.
    user_id: Uuid,
    session_id: Uuid,
    channel_id: Uuid,
    #[serde(with = "time::serde::rfc3339")]
    expires_at: OffsetDateTime,
}

/// Uses a pass once. Counts towards the limit for new accounts, whatever comes of it.
pub async fn join(
    app: State,
    ClientAddress(address): ClientAddress,
    Json(body): Json<Join>,
) -> Result<(StatusCode, Json<Joined>)> {
    app.limits.register(address)?;
    let mut tx = app.db.begin().await?;
    let server_id = find_open(&app, &mut tx, &body.code).await?.server_id;
    // One at a time, and not while someone is kicked. Then everything is looked at again.
    match events::lock_server(&mut tx, server_id).await {
        Err(Error::NotFound) => return Err(INVALID),
        done => done?,
    }
    let pass = find_open(&app, &mut tx, &body.code).await?;
    lockdown::require_open(&mut tx, server_id).await?;
    let name = text::name("The name", &body.name, NAME_CHARS)?;
    require_new_name(&mut tx, server_id, &name).await?;
    if !is_someone_there(&app, &mut tx, pass.channel_id).await? {
        return Err(Error::Refused(
            StatusCode::CONFLICT,
            "nobody_there",
            "Nobody is in that call yet. Try again when someone is.",
        ));
    }
    let inside: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM guests g JOIN guest_passes p ON p.id = g.pass_id
         WHERE p.channel_id = $1",
    )
    .bind(pass.channel_id)
    .fetch_one(&mut *tx)
    .await?;
    if inside >= GUESTS_PER_CALL {
        return Err(Error::Refused(
            StatusCode::CONFLICT,
            "too_many_guests",
            "There are too many guests in that call.",
        ));
    }
    let uses: Option<i32> = sqlx::query_scalar(
        "UPDATE guest_passes SET uses = uses + 1 WHERE id = $1 AND uses < max_uses RETURNING uses",
    )
    .bind(pass.id)
    .fetch_optional(&mut *tx)
    .await?;
    let uses = uses.ok_or(INVALID)?;
    let token = auth::secret::<32>();
    // Random, unlike the ids of members: they say nothing, not even when the guest came.
    let (user_id, session_id) = (Uuid::new_v4(), Uuid::new_v4());
    sqlx::query(
        "INSERT INTO guests (id, session_id, pass_id, token_hash, name)
         VALUES ($1, $2, $3, $4, $5)",
    )
    .bind(user_id)
    .bind(session_id)
    .bind(pass.id)
    .bind(auth::hash_token(&token))
    .bind(name)
    .execute(&mut *tx)
    .await?;
    Entry::new("guest_joined")
        .person(pass.made_by)
        .place(Place::Channel(pass.channel_id))
        .detail("pass_id", pass.id)
        .detail("uses", uses)
        .add_by(&mut tx, server_id, None)
        .await?;
    tx.commit().await?;
    let (channel_id, expires_at) = (pass.channel_id, pass.expires_at);
    Ok((StatusCode::CREATED, Json(Joined { token, user_id, session_id, channel_id, expires_at })))
}

/// Refuses a name that people could take for a member's.
async fn require_new_name(db: &mut PgConnection, server_id: Uuid, name: &str) -> Result<()> {
    let shapes = name_shapes(name);
    if shapes.is_empty() {
        return invalid("The name shows nothing.");
    }
    let members: Vec<(String, String)> = sqlx::query_as(
        "SELECT u.username, u.display_name FROM members m JOIN users u ON u.id = m.user_id
         WHERE m.server_id = $1",
    )
    .bind(server_id)
    .fetch_all(db)
    .await?;
    let looks_like = |other: &str| name_shapes(other).iter().any(|shape| shapes.contains(shape));
    if members.iter().any(|(username, shown)| looks_like(username) || looks_like(shown)) {
        return Err(Error::Refused(
            StatusCode::CONFLICT,
            "name_in_use",
            "Someone there has a name that looks like that. Choose another one.",
        ));
    }
    Ok(())
}

/// Uses up the guest's use of the pass. Everything about them goes at once.
pub async fn leave(app: State, guest: GuestCaller) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let pass_id: Option<Uuid> =
        sqlx::query_scalar("DELETE FROM guests WHERE id = $1 RETURNING pass_id")
            .bind(guest.id)
            .fetch_optional(&mut *tx)
            .await?;
    let is_over: Option<bool> = sqlx::query_scalar(
        "SELECT uses >= max_uses AND NOT EXISTS (SELECT FROM guests WHERE pass_id = p.id)
         FROM guest_passes p WHERE id = $1",
    )
    .bind(pass_id)
    .fetch_optional(&mut *tx)
    .await?;
    if let (Some(pass_id), Some(true)) = (pass_id, is_over) {
        end(&mut tx, pass_id, "used_up", None).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// The picture of someone in the call, while both are in it.
pub async fn picture(
    app: State,
    guest: GuestCaller,
    Path(picture_id): Path<Uuid>,
) -> Result<Response> {
    let people = live::people_with(&app, &guest);
    let image: Vec<u8> =
        sqlx::query_scalar("SELECT image FROM pictures WHERE id = $1 AND user_id = ANY($2)")
            .bind(picture_id)
            .bind(people)
            .fetch_one(&app.db)
            .await?;
    Ok(profiles::show_picture(image))
}
