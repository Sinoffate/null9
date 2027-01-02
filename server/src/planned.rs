//! Events that people plan: a title, a time, a voice channel and who comes. Whoever can't see
//! that channel gets nothing of the event. `events` is about something else: what changed.
//!
//! People who come are told 15 minutes before, and when an event moves or is called off. What to
//! tell them is stored, so that it survives a restart and waits for their first device.
//!
//! An event with a streamer is a stream that this person plans. They need no right to make events
//! for that. It is over as soon as they start to stream, and those who come are told.

use std::{
    collections::{HashMap, hash_map::Entry},
    time::Duration,
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgPool};
use time::OffsetDateTime;
use tokio::sync::broadcast;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    channels::Kind,
    error::{Error, Result, invalid, is_duplicate},
    events::{self, Event, Personal, Wake},
    extract::{Json, Path, present},
    free_times, game_votes, log,
    overrides::Place,
    permissions::Permissions,
    slow_mode,
    spots::{self, StandBy, Wanted},
    text,
};

type State = axum::extract::State<App>;

const TITLE_CHARS: usize = 100;
/// Those of one server that are not over.
const MOST: i64 = 100;
/// Planned streams of one person in one server.
const MOST_STREAMS: i64 = 5;
pub const FURTHEST: time::Duration = time::Duration::days(366);
const LONGEST: time::Duration = time::Duration::days(7);
/// How often to look for people to remind.
const EVERY: Duration = Duration::from_secs(5);

/// For an event `e`. A planned stream is over once it started, or if it did not within an hour.
macro_rules! is_over {
    () => {
        "(e.stream_id IS NOT NULL OR coalesce(e.ends_at, e.starts_at
             + CASE WHEN e.streamer_id IS NULL THEN interval '4 hours' ELSE interval '1 hour' END)
             <= now())"
    };
}
pub(crate) use is_over;

/// Whether there is still a point in telling someone `n` about event `e`.
macro_rules! is_news {
    () => {
        "(CASE n.kind WHEN 'called_off' THEN e.called_off_at > now() - interval '1 day'
             -- While it runs, until they have opened it.
             WHEN 'started' THEN EXISTS (
                 SELECT FROM streams s JOIN messages m ON m.id = s.message_id
                 WHERE s.message_id = e.stream_id AND s.ended_at IS NULL AND NOT EXISTS (
                     SELECT FROM read_markers r WHERE r.user_id = n.user_id
                         AND r.channel_id = s.channel_id AND r.seq >= m.seq))
             ELSE e.called_off_at IS NULL AND e.stream_id IS NULL AND e.starts_at > now()
                 -- After a reminder it may have moved further away.
                 AND (n.kind = 'moved' OR e.starts_at <= now() + interval '15 minutes') END)"
    };
}

#[derive(Deserialize)]
pub struct Plan {
    title: String,
    #[serde(default)]
    words: String,
    #[serde(with = "time::serde::rfc3339")]
    starts_at: OffsetDateTime,
    #[serde(default, with = "time::serde::rfc3339::option")]
    ends_at: Option<OffsetDateTime>,
    channel_id: Uuid,
    /// Left out in a change: the same as before.
    spots: Option<Vec<Wanted>>,
    /// The text channel to post it in. Null: none. Left out: no change.
    #[serde(default, deserialize_with = "present")]
    post_in: Option<Option<Uuid>>,
}

#[derive(Deserialize)]
pub struct Create {
    #[serde(flatten)]
    plan: Plan,
    /// As for a message.
    nonce: Uuid,
    /// Whether the caller plans to stream. It can't be changed later.
    #[serde(default)]
    is_stream: bool,
    /// The message that asked when people are free. Whoever is comes to the event.
    from_message: Option<Uuid>,
}

#[derive(Deserialize)]
pub struct Answer {
    coming: bool,
    /// The spot to take, or null for none. Left out: the one that they have.
    #[serde(default, deserialize_with = "present")]
    spot_id: Option<Option<Uuid>>,
}

#[derive(Deserialize)]
pub struct Set {
    on: bool,
}

#[derive(sqlx::FromRow)]
struct Stored {
    id: Uuid,
    server_id: Uuid,
    channel_id: Uuid,
    made_by: Option<Uuid>,
    title: String,
    words: String,
    starts_at: OffsetDateTime,
    ends_at: Option<OffsetDateTime>,
    old_starts_at: Option<OffsetDateTime>,
    called_off_at: Option<OffsetDateTime>,
    called_off_by: Option<Uuid>,
    posted_in: Option<Uuid>,
    posted_seq: Option<i64>,
    /// Only for a planned stream.
    streamer_id: Option<Uuid>,
}

/// Where an event stands among the messages of a text channel. It is not a message, so no
/// search, pin or notification can give it to someone who may not see the event.
#[derive(Serialize)]
struct Post {
    channel_id: Uuid,
    seq: i64,
    /// Whether this person may take it away there.
    may_remove: bool,
}

/// An event as one person sees it.
#[derive(Serialize)]
pub struct Shown {
    id: Uuid,
    channel_id: Uuid,
    /// Null once that person has deleted their account.
    made_by: Option<Uuid>,
    title: String,
    words: String,
    #[serde(with = "time::serde::rfc3339")]
    starts_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339::option")]
    ends_at: Option<OffsetDateTime>,
    /// When it was to start before, if that changed.
    #[serde(with = "time::serde::rfc3339::option")]
    old_starts_at: Option<OffsetDateTime>,
    called_off: bool,
    called_off_by: Option<Uuid>,
    /// Who comes, in the order in which they said so.
    people: Vec<Uuid>,
    /// Who plays what. Some people can come without a spot.
    #[serde(flatten)]
    spots: spots::Spots,
    /// Whether this person wants a reminder of it. Null if they don't come.
    reminder: Option<bool>,
    /// Whether this person may change it or call it off.
    may_change: bool,
    /// Null also for someone who can't see the text channel.
    post: Option<Post>,
    /// Whether `made_by` plans to stream then.
    is_stream: bool,
}

impl Plan {
    /// The same with tidy text, unless something in it is not allowed. `before` is when the
    /// event was to start until now, which may have passed.
    fn checked(self, now: OffsetDateTime, before: Option<OffsetDateTime>) -> Result<Self> {
        let title = text::name("The title", &self.title, TITLE_CHARS)?;
        let words = text::lines("The text about the event", &self.words, 1_000, 20)?;
        // The database is less exact, and would then take the same time for another one.
        let whole = |at: OffsetDateTime| at.replace_nanosecond(0).unwrap_or(at);
        let starts_at = whole(self.starts_at);
        let ends_at = self.ends_at.map(whole);
        if before != Some(starts_at) && !(now < starts_at && starts_at <= now + FURTHEST) {
            return invalid("An event has to start later than now, and within a year.");
        }
        if ends_at.is_some_and(|end| end <= starts_at.max(now) || end > starts_at + LONGEST) {
            return invalid("An event has to end after it starts, and within a week.");
        }
        let spots = self.spots.map(spots::checked).transpose()?;
        Ok(Self { title, words, starts_at, ends_at, spots, ..self })
    }

    /// Nobody knows how long a stream will go on.
    fn check_stream(&self) -> Result<()> {
        if self.ends_at.is_some() {
            return invalid("A planned stream has no end.");
        }
        if self.spots.as_ref().is_some_and(|spots| !spots.is_empty()) {
            return invalid("A planned stream has no spots.");
        }
        Ok(())
    }
}

impl Stored {
    fn may_be_changed_by(&self, access: &Access) -> bool {
        access.timed_out_until.is_none()
            && (self.made_by == Some(access.user_id)
                || access.server.contains(Permissions::MAKE_EVENTS))
    }

    fn post_for(&self, access: &Access) -> Option<Post> {
        let (channel_id, seq) = self.posted_in.zip(self.posted_seq)?;
        access.can_view(channel_id).then(|| Post {
            channel_id,
            seq,
            may_remove: self.may_be_changed_by(access)
                || access.require_in(channel_id, Permissions::MANAGE_MESSAGES).is_ok(),
        })
    }
}

/// Those that are not over, in channels that the person can see. The next one is first.
pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Vec<Shown>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let channels = access.visible_channels(&mut db).await?;
    let found: Vec<Stored> = sqlx::query_as(concat!(
        "SELECT * FROM planned_events e WHERE channel_id = ANY($1) AND NOT ",
        is_over!(),
        " AND coalesce(called_off_at > now() - interval '1 day', true) ORDER BY starts_at, id",
    ))
    .bind(channels)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(show(&mut db, &access, found).await?))
}

async fn show(db: &mut PgConnection, access: &Access, found: Vec<Stored>) -> Result<Vec<Shown>> {
    let ids: Vec<Uuid> = found.iter().map(|event| event.id).collect();
    let answers: Vec<(Uuid, Uuid, bool)> = sqlx::query_as(
        "SELECT event_id, user_id, wants_reminder FROM event_people
         WHERE event_id = ANY($1) ORDER BY said_at, user_id",
    )
    .bind(&ids)
    .fetch_all(&mut *db)
    .await?;
    let mut spots = spots::load(db, &ids).await?;
    let mut people = HashMap::<Uuid, Vec<(Uuid, bool)>>::new();
    for (event, user, reminder) in answers {
        people.entry(event).or_default().push((user, reminder));
    }
    let shown = found.into_iter().map(|event| {
        let people = people.remove(&event.id).unwrap_or_default();
        Shown {
            post: event.post_for(access),
            may_change: event.may_be_changed_by(access),
            is_stream: event.streamer_id.is_some(),
            reminder: people.iter().find(|p| p.0 == access.user_id).map(|p| p.1),
            people: people.into_iter().map(|p| p.0).collect(),
            spots: spots.remove(&event.id).unwrap_or_default(),
            id: event.id,
            channel_id: event.channel_id,
            made_by: event.made_by,
            title: event.title,
            words: event.words,
            starts_at: event.starts_at,
            ends_at: event.ends_at,
            old_starts_at: event.old_starts_at,
            called_off: event.called_off_at.is_some(),
            called_off_by: event.called_off_by,
        }
    });
    Ok(shown.collect())
}

async fn show_one(db: &mut PgConnection, access: &Access, id: Uuid) -> Result<Json<Shown>> {
    let found = by_id(db, id).await?;
    show(db, access, vec![found]).await?.pop().map(Json).ok_or(Error::NotFound)
}

async fn by_id(db: &mut PgConnection, id: Uuid) -> Result<Stored> {
    Ok(sqlx::query_as("SELECT * FROM planned_events WHERE id = $1").bind(id).fetch_one(db).await?)
}

/// Fails with `NotFound` for someone who can't see the event's channel.
async fn seen(db: &mut PgConnection, id: Uuid, user_id: Uuid) -> Result<(Stored, Access)> {
    let event = by_id(db, id).await?;
    let access = Access::load(db, event.server_id, user_id).await?;
    access.require_in(event.channel_id, Permissions::VIEW_CHANNEL)?;
    Ok((event, access))
}

/// Finds an event that goes on or is still to come, and keeps the server from changing until
/// the transaction ends.
async fn lock(db: &mut PgConnection, id: Uuid, user_id: Uuid) -> Result<(Stored, Access)> {
    // Checked before the lock as well, so that outsiders cannot make members wait.
    let (event, _) = seen(db, id, user_id).await?;
    events::lock_server(db, event.server_id).await?;
    let (event, access) = seen(db, id, user_id).await?;
    if event.called_off_at.is_some() {
        return Err(Error::Conflict("That event was called off."));
    }
    let is_over: bool =
        sqlx::query_scalar(concat!("SELECT ", is_over!(), " FROM planned_events e WHERE id = $1"))
            .bind(id)
            .fetch_one(db)
            .await?;
    if is_over {
        return Err(Error::Conflict("That event is over."));
    }
    Ok((event, access))
}

/// An event needs a voice channel that stays, and that the person can see.
async fn check_channel(db: &mut PgConnection, access: &Access, channel_id: Uuid) -> Result<()> {
    let found: Option<(Kind, bool)> = sqlx::query_as(
        "SELECT kind, EXISTS (SELECT FROM temporary_channels WHERE channel_id = id)
             OR EXISTS (SELECT FROM incident_calls WHERE channel_id = id)
         FROM channels WHERE id = $1 AND server_id = $2",
    )
    .bind(channel_id)
    .bind(access.server_id)
    .fetch_optional(db)
    .await?;
    let (kind, is_temporary) = found.ok_or(Error::NotFound)?;
    access.require_in(channel_id, Permissions::VIEW_CHANNEL)?;
    if kind != Kind::Voice || is_temporary {
        return invalid("Choose a voice channel that stays.");
    }
    Ok(())
}

/// Whoever posts an event in a channel must be able to write there.
async fn check_post(db: &mut PgConnection, access: &Access, channel_id: Uuid) -> Result<()> {
    let found: Option<(Kind, i32)> = sqlx::query_as(
        "SELECT kind, slow_mode_seconds FROM channels WHERE id = $1 AND server_id = $2",
    )
    .bind(channel_id)
    .bind(access.server_id)
    .fetch_optional(&mut *db)
    .await?;
    let (kind, seconds) = found.ok_or(Error::NotFound)?;
    access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    if kind != Kind::Text {
        return invalid("Choose a text channel to post the event in.");
    }
    slow_mode::write(db, access, channel_id, seconds).await
}

/// `seq` is that of the change which posts it, so it stands after everything before.
async fn set_post(
    db: &mut PgConnection,
    id: Uuid,
    channel_id: Option<Uuid>,
    seq: i64,
) -> Result<()> {
    sqlx::query(
        "UPDATE planned_events SET posted_in = $2, posted_seq = CASE WHEN $2 IS NOT NULL THEN $3 END
         WHERE id = $1",
    )
    .bind(id)
    .bind(channel_id)
    .bind(seq)
    .execute(db)
    .await?;
    Ok(())
}

pub async fn create(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Shown>)> {
    const USED: Error = Error::Conflict("This nonce was already used for another event.");
    app.limits.plan(caller.user_id)?;
    // That puts others down as coming, which only people who make events may do.
    if body.is_stream && body.from_message.is_some() {
        return invalid("A stream can't be planned from a message.");
    }
    let mut tx = app.db.begin().await?;
    Access::load(&mut tx, server_id, caller.user_id).await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    if body.is_stream {
        access.require_in(body.plan.channel_id, Permissions::STREAM)?;
    } else {
        access.require(Permissions::MAKE_EVENTS)?;
    }
    let made: Option<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT id, server_id FROM planned_events WHERE made_by = $1 AND nonce = $2",
    )
    .bind(caller.user_id)
    .bind(body.nonce)
    .fetch_optional(&mut *tx)
    .await?;
    if let Some((id, made_in)) = made {
        if made_in != server_id {
            return Err(USED);
        }
        seen(&mut tx, id, caller.user_id).await?;
        return Ok((StatusCode::OK, show_one(&mut tx, &access, id).await?));
    }
    // After the check for one sent twice: its time may have passed meanwhile.
    let plan = body.plan.checked(OffsetDateTime::now_utc(), None)?;
    check_channel(&mut tx, &access, plan.channel_id).await?;
    let post_in = plan.post_in.flatten();
    if let Some(channel_id) = post_in {
        check_post(&mut tx, &access, channel_id).await?;
    }
    let streamer = body.is_stream.then_some(caller.user_id);
    if streamer.is_some() {
        access.require_open(plan.channel_id)?;
        plan.check_stream()?;
    }
    // Says nothing about whether there are hidden ones, because it counts only what they see.
    let channels = access.visible_channels(&mut tx).await?;
    // Streams are counted apart, or people who may only stream could keep others from planning.
    let (count, own): (i64, i64) = sqlx::query_as(concat!(
        "SELECT count(*), count(*) FILTER (WHERE streamer_id = $2) FROM planned_events e
         WHERE channel_id = ANY($1) AND called_off_at IS NULL
             AND (streamer_id IS NULL) = ($2::uuid IS NULL) AND NOT ",
        is_over!(),
    ))
    .bind(channels)
    .bind(streamer)
    .fetch_one(&mut *tx)
    .await?;
    if own >= MOST_STREAMS {
        return Err(Error::Conflict("You have five planned streams here already."));
    }
    if count >= MOST {
        return Err(Error::Conflict("This server has too many events."));
    }
    let id = Uuid::now_v7();
    let inserted = sqlx::query(
        "INSERT INTO planned_events
             (id, server_id, channel_id, made_by, nonce, title, words, starts_at, ends_at,
              streamer_id)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)",
    )
    .bind(id)
    .bind(server_id)
    .bind(plan.channel_id)
    .bind(caller.user_id)
    .bind(body.nonce)
    .bind(plan.title)
    .bind(plan.words)
    .bind(plan.starts_at)
    .bind(plan.ends_at)
    .bind(streamer)
    .execute(&mut *tx)
    .await;
    match inserted {
        // Used in another server at this very moment.
        Err(e) if is_duplicate(&e) => return Err(USED),
        other => other?,
    };
    spots::add(&mut tx, spots::Plan::Event(id), &plan.spots.unwrap_or_default()).await?;
    if let Some(message) = body.from_message {
        let times = (plan.starts_at, plan.ends_at);
        free_times::plan(&mut tx, &access, message, id, plan.channel_id, times).await?;
        no_late_reminder(&mut tx, id, None).await?;
    }
    let change = Event::PlansChanged { channel: plan.channel_id };
    let seq = events::emit(&mut tx, server_id, change).await?;
    set_post(&mut tx, id, post_in, seq).await?;
    let shown = show_one(&mut tx, &access, id).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, shown))
}

async fn require_room(db: &mut PgConnection, access: &Access) -> Result<()> {
    // Says nothing about whether there are hidden ones, because it counts only what they see.
    let channels = access.visible_channels(db).await?;
    let count: i64 = sqlx::query_scalar(concat!(
        "SELECT count(*) FROM planned_events e
         WHERE channel_id = ANY($1) AND called_off_at IS NULL AND streamer_id IS NULL
             AND NOT ",
        is_over!(),
    ))
    .bind(channels)
    .fetch_one(db)
    .await?;
    if count >= MOST {
        return Err(Error::Conflict("This server has too many events."));
    }
    Ok(())
}

/// Whether someone could plan an event in this channel now.
pub async fn check_may_plan(
    db: &mut PgConnection,
    access: &Access,
    channel_id: Uuid,
) -> Result<()> {
    access.require(Permissions::MAKE_EVENTS)?;
    check_channel(db, access, channel_id).await
}

/// Plans what won a vote, for whoever made the vote. Nobody comes yet. The time has to be later
/// than now. Lock the server first. Everything that can be refused is, before anything is written.
pub async fn from_vote(
    db: &mut PgConnection,
    access: &Access,
    channel_id: Uuid,
    title: &str,
    starts_at: OffsetDateTime,
) -> Result<Uuid> {
    check_may_plan(db, access, channel_id).await?;
    require_room(db, access).await?;
    let id = Uuid::now_v7();
    sqlx::query(
        "INSERT INTO planned_events
             (id, server_id, channel_id, made_by, nonce, title, words, starts_at)
         VALUES ($1, $2, $3, $4, $5, $6, '', $7)",
    )
    .bind(id)
    .bind(access.server_id)
    .bind(channel_id)
    .bind(access.user_id)
    .bind(Uuid::new_v4())
    .bind(title)
    .bind(starts_at)
    .execute(&mut *db)
    .await?;
    events::emit(db, access.server_id, Event::PlansChanged { channel: channel_id }).await?;
    Ok(id)
}

/// Replaces everything that was planned.
pub async fn update(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Plan>,
) -> Result<Json<Shown>> {
    app.limits.plan(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (old, access) = lock(&mut tx, id, caller.user_id).await?;
    if !old.may_be_changed_by(&access) {
        return Err(Error::Forbidden("You do not have permission to do that."));
    }
    let plan = body.checked(OffsetDateTime::now_utc(), Some(old.starts_at))?;
    if plan.channel_id != old.channel_id {
        check_channel(&mut tx, &access, plan.channel_id).await?;
    }
    if let Some(streamer) = old.streamer_id {
        plan.check_stream()?;
        if streamer == caller.user_id {
            access.require_in(plan.channel_id, Permissions::STREAM)?;
            access.require_open(plan.channel_id)?;
        } else if plan.channel_id != old.channel_id {
            let theirs = Access::load(&mut tx, old.server_id, streamer).await?;
            if !theirs.channel(plan.channel_id).contains(Permissions::STREAM) {
                return Err(Error::Forbidden("They may not stream in that channel."));
            }
        }
    }
    // Not posted again where it is already.
    let new_post = plan.post_in.filter(|&channel| channel != old.posted_in);
    if let Some(Some(channel_id)) = new_post {
        check_post(&mut tx, &access, channel_id).await?;
    }
    let has_moved = plan.starts_at != old.starts_at;
    let of_event = spots::Plan::Event(id);
    let open = spots::open(&mut tx, of_event).await?;
    let has_new_spots = match &plan.spots {
        Some(wanted) => spots::replace(&mut tx, of_event, wanted).await?,
        None => false,
    };
    let has_changed = has_moved
        || has_new_spots
        || new_post.is_some()
        || (&plan.title, &plan.words, plan.ends_at, plan.channel_id)
            != (&old.title, &old.words, old.ends_at, old.channel_id);
    if !has_changed {
        return show_one(&mut tx, &access, id).await;
    }
    sqlx::query(
        "UPDATE planned_events SET title = $2, words = $3, ends_at = $4, channel_id = $5,
             old_starts_at = CASE WHEN starts_at = $6 THEN old_starts_at ELSE starts_at END,
             starts_at = $6
         WHERE id = $1",
    )
    .bind(id)
    .bind(&plan.title)
    .bind(&plan.words)
    .bind(plan.ends_at)
    .bind(plan.channel_id)
    .bind(plan.starts_at)
    .execute(&mut *tx)
    .await?;
    spots::tell_opened(&mut tx, of_event, &open, None).await?;
    if has_moved {
        no_late_reminder(&mut tx, id, None).await?;
        tell_everyone(&mut tx, id, caller.user_id, "moved", Some(old.starts_at)).await?;
        free_times::event_changed(&mut tx, old.server_id, id).await?;
    }
    note(&mut tx, "event_changed", &access, &old).await?;
    // People who see only one of the two channels have to hear of it as well.
    let change = Event::PlansChanged { channel: old.channel_id };
    let seq = events::emit(&mut tx, old.server_id, change).await?;
    if let Some(channel_id) = new_post {
        set_post(&mut tx, id, channel_id, seq).await?;
    }
    if plan.channel_id != old.channel_id {
        let there = Event::PlansChanged { channel: plan.channel_id };
        events::emit(&mut tx, old.server_id, there).await?;
        game_votes::event_moved(&mut tx, old.server_id, id).await?;
    }
    let shown = show_one(&mut tx, &access, id).await?;
    tx.commit().await?;
    Ok(shown)
}

pub async fn call_off(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (event, access) = lock(&mut tx, id, caller.user_id).await?;
    if !event.may_be_changed_by(&access) {
        return Err(Error::Forbidden("You do not have permission to do that."));
    }
    sqlx::query(
        "UPDATE planned_events SET called_off_at = now(), called_off_by = $2 WHERE id = $1",
    )
    .bind(id)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    tell_everyone(&mut tx, id, caller.user_id, "called_off", None).await?;
    note(&mut tx, "event_called_off", &access, &event).await?;
    free_times::event_changed(&mut tx, event.server_id, id).await?;
    events::emit(&mut tx, event.server_id, Event::PlansChanged { channel: event.channel_id })
        .await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Takes an event out of the text channel that it was posted in. The event stays.
pub async fn remove_post(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (event, _) = seen(&mut tx, id, caller.user_id).await?;
    events::lock_server(&mut tx, event.server_id).await?;
    let (event, access) = seen(&mut tx, id, caller.user_id).await?;
    let post = event.post_for(&access).ok_or(Error::NotFound)?;
    if !post.may_remove {
        return Err(Error::Forbidden("You do not have permission to do that."));
    }
    let change = Event::PlansChanged { channel: event.channel_id };
    let seq = events::emit(&mut tx, event.server_id, change).await?;
    set_post(&mut tx, id, None, seq).await?;
    note(&mut tx, "event_post_removed", &access, &event).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Puts a change to someone else's event in the log. What people do with their own is not
/// moderation. Never says what the event is called, because people write that.
async fn note(
    db: &mut PgConnection,
    action: &'static str,
    access: &Access,
    event: &Stored,
) -> Result<()> {
    if event.made_by == Some(access.user_id) {
        return Ok(());
    }
    log::Entry::new(action)
        .person(event.made_by)
        .place(Place::Channel(event.channel_id))
        .moment("starts_at", event.starts_at)
        .add(db, access)
        .await
}

/// Says that the caller comes, or takes that back.
pub async fn answer(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Answer>,
) -> Result<Json<Shown>> {
    app.limits.plan_answer(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (event, access) = lock(&mut tx, id, caller.user_id).await?;
    if body.coming && access.timed_out_until.is_some() {
        return Err(Error::Forbidden("You can't do that during a timeout."));
    }
    let of_event = spots::Plan::Event(id);
    let open = spots::open(&mut tx, of_event).await?;
    let answered = if body.coming {
        sqlx::query(
            "INSERT INTO event_people (event_id, server_id, user_id) VALUES ($1, $2, $3)
             ON CONFLICT (event_id, user_id) DO NOTHING",
        )
        .bind(id)
        .bind(event.server_id)
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?
    } else {
        sqlx::query("DELETE FROM event_people WHERE event_id = $1 AND user_id = $2")
            .bind(id)
            .bind(caller.user_id)
            .execute(&mut *tx)
            .await?
    };
    let mut has_changed = answered.rows_affected() > 0;
    if has_changed {
        no_late_reminder(&mut tx, id, Some(caller.user_id)).await?;
    }
    if !body.coming {
        has_changed |= spots::stop_waiting(&mut tx, of_event, caller.user_id).await?;
    } else if let Some(spot) = body.spot_id {
        has_changed |= spots::take(&mut tx, of_event, caller.user_id, spot).await?;
    }
    if has_changed {
        spots::tell_opened(&mut tx, of_event, &open, Some(caller.user_id)).await?;
        let change = Event::PlansChanged { channel: event.channel_id };
        events::emit(&mut tx, event.server_id, change).await?;
    }
    let shown = show_one(&mut tx, &access, id).await?;
    tx.commit().await?;
    Ok(shown)
}

/// Says that the caller wants to hear when a spot opens, or takes that back. They need not come.
pub async fn stand_by(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<StandBy>,
) -> Result<Json<Shown>> {
    app.limits.plan_answer(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (event, access) = lock(&mut tx, id, caller.user_id).await?;
    if spots::stand_by(&mut tx, spots::Plan::Event(id), &access, &body).await? {
        let change = Event::PlansChanged { channel: event.channel_id };
        events::emit(&mut tx, event.server_id, change).await?;
    }
    let shown = show_one(&mut tx, &access, id).await?;
    tx.commit().await?;
    Ok(shown)
}

/// For someone who is leaving a server, before their membership goes: they give back their
/// spots. Lock the server first. Apps load the events again when someone leaves.
pub async fn forget_member(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    let events: Vec<Uuid> = sqlx::query_scalar(
        "SELECT event_id FROM event_people
         WHERE server_id = $1 AND user_id = $2 AND spot_id IS NOT NULL ORDER BY event_id",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    for id in events {
        let of_event = spots::Plan::Event(id);
        spots::stop_waiting(db, of_event, user_id).await?;
        let open = spots::open(db, of_event).await?;
        spots::take(db, of_event, user_id, None).await?;
        spots::tell_opened(db, of_event, &open, Some(user_id)).await?;
    }
    Ok(())
}

/// Whoever hears of an event, or of its new time, within its last 15 minutes needs no
/// reminder on top.
async fn no_late_reminder(db: &mut PgConnection, id: Uuid, only: Option<Uuid>) -> Result<()> {
    sqlx::query(
        "UPDATE event_people p SET reminded_for = e.starts_at FROM planned_events e
         WHERE e.id = $1 AND p.event_id = $1 AND ($2::uuid IS NULL OR p.user_id = $2)
             AND e.starts_at <= now() + interval '15 minutes'",
    )
    .bind(id)
    .bind(only)
    .execute(db)
    .await?;
    Ok(())
}

/// Turns the reminder of one event on or off, for someone who comes.
pub async fn set_reminder(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Set>,
) -> Result<Json<Shown>> {
    app.limits.plan_answer(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (_, access) = lock(&mut tx, id, caller.user_id).await?;
    let changed = sqlx::query(
        "UPDATE event_people SET wants_reminder = $3 WHERE event_id = $1 AND user_id = $2",
    )
    .bind(id)
    .bind(caller.user_id)
    .bind(body.on)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() == 0 {
        return Err(Error::Conflict("Only people who come get a reminder."));
    }
    // Nobody else needs to hear of it.
    events::tell_person(&mut tx, caller.user_id, Personal::EventReminderChanged { event_id: id })
        .await?;
    let shown = show_one(&mut tx, &access, id).await?;
    tx.commit().await?;
    Ok(shown)
}

/// Turns the reminders of all events on or off.
pub async fn set_reminders(
    app: State,
    caller: Caller,
    Json(body): Json<Set>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    sqlx::query("UPDATE users SET event_reminders = $2 WHERE id = $1")
        .bind(caller.user_id)
        .bind(body.on)
        .execute(&mut *tx)
        .await?;
    events::tell_person(&mut tx, caller.user_id, Personal::NotificationsChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Leaves something to tell everyone who comes, apart from whoever did it. It takes the place
/// of what they have not heard yet.
async fn tell_everyone(
    db: &mut PgConnection,
    id: Uuid,
    but: Uuid,
    kind: &str,
    old_starts_at: Option<OffsetDateTime>,
) -> Result<()> {
    let people: Vec<Uuid> = sqlx::query_scalar(
        "INSERT INTO event_notices AS n (event_id, user_id, id, kind, old_starts_at)
         SELECT event_id, user_id, gen_random_uuid(), $3, $4 FROM event_people
         WHERE event_id = $1 AND user_id <> $2
         ON CONFLICT (event_id, user_id) DO UPDATE SET id = excluded.id, kind = excluded.kind,
             -- For one that moved again, the time that they know. Not when it is back at that
             -- time: a phone may have shown the one in between, and has to hear of it.
             old_starts_at = CASE WHEN excluded.kind = 'moved' AND n.kind = 'moved' AND NOT n.told
                     AND n.old_starts_at <> (SELECT starts_at FROM planned_events WHERE id = $1)
                 THEN n.old_starts_at ELSE excluded.old_starts_at END,
             told = false
         RETURNING user_id",
    )
    .bind(id)
    .bind(but)
    .bind(kind)
    .bind(old_starts_at)
    .fetch_all(&mut *db)
    .await?;
    for user_id in people {
        events::tell_person(db, user_id, Personal::EventNews).await?;
    }
    Ok(())
}

/// A stream that was planned has started, or goes on when its time comes. Tells those who come,
/// apart from people who heard of this very stream before. The server has to be locked.
async fn begin(db: &mut PgConnection, id: Uuid, stream_id: Uuid) -> Result<()> {
    let begun: Option<(Uuid, Uuid, Uuid)> = sqlx::query_as(
        "UPDATE planned_events SET stream_id = $2
         WHERE id = $1 AND stream_id IS NULL AND called_off_at IS NULL
         RETURNING server_id, channel_id, streamer_id",
    )
    .bind(id)
    .bind(stream_id)
    .fetch_optional(&mut *db)
    .await?;
    let Some((server_id, channel_id, streamer)) = begun else { return Ok(()) };
    let people: Vec<Uuid> = sqlx::query_scalar(
        "INSERT INTO event_notices (event_id, user_id, id, kind)
         SELECT p.event_id, p.user_id, gen_random_uuid(), 'started'
         FROM event_people p JOIN users u ON u.id = p.user_id
         WHERE p.event_id = $1 AND p.user_id <> $2 AND p.wants_reminder AND u.event_reminders
             AND NOT EXISTS (SELECT FROM stream_follows f WHERE f.follower_id = p.user_id
                 AND f.followed_id = $2 AND f.told_of = $3)
             AND NOT EXISTS (SELECT FROM event_notices n JOIN planned_events e ON e.id = n.event_id
                 WHERE n.user_id = p.user_id AND n.kind = 'started' AND e.stream_id = $3)
         ON CONFLICT (event_id, user_id) DO UPDATE
             SET id = excluded.id, kind = 'started', old_starts_at = NULL, told = false
         RETURNING user_id",
    )
    .bind(id)
    .bind(streamer)
    .bind(stream_id)
    .fetch_all(&mut *db)
    .await?;
    // So that `stream_follows` does not tell them as well. `told_of` stays, because a phone
    // would then show the stream twice.
    sqlx::query(
        "UPDATE stream_follows SET told_at = now()
         WHERE followed_id = $1 AND follower_id = ANY($2)",
    )
    .bind(streamer)
    .bind(&people)
    .execute(&mut *db)
    .await?;
    for user_id in people {
        events::tell_person(db, user_id, Personal::EventNews).await?;
    }
    events::emit(db, server_id, Event::PlansChanged { channel: channel_id }).await?;
    Ok(())
}

/// Finds what this person planned to stream in that channel about now, for a stream that they
/// have just started. The server has to be locked.
pub async fn stream_started(
    db: &mut PgConnection,
    streamer: Uuid,
    channel_id: Uuid,
    stream_id: Uuid,
) -> Result<()> {
    let planned: Option<Uuid> = sqlx::query_scalar(
        "SELECT id FROM planned_events
         WHERE streamer_id = $1 AND channel_id = $2 AND stream_id IS NULL
             AND called_off_at IS NULL AND starts_at > now() - interval '1 hour'
             AND starts_at <= now() + interval '1 hour'
         ORDER BY greatest(starts_at - now(), now() - starts_at), id LIMIT 1",
    )
    .bind(streamer)
    .bind(channel_id)
    .fetch_optional(&mut *db)
    .await?;
    match planned {
        Some(id) => begin(db, id, stream_id).await,
        None => Ok(()),
    }
}

/// Planned streams whose time has come while that person streams there already.
async fn begin_running(db: &PgPool) -> Result<()> {
    const DUE: &str = "SELECT DISTINCT ON (e.id) e.id, e.server_id, s.message_id
         FROM planned_events e JOIN streams s ON s.channel_id = e.channel_id
         JOIN messages m ON m.id = s.message_id AND m.author_id = e.streamer_id
         WHERE s.ended_at IS NULL AND s.may_be_planned AND e.stream_id IS NULL AND e.called_off_at IS NULL
             AND e.starts_at <= now() AND e.starts_at > now() - interval '1 hour'
             AND ($1::uuid IS NULL OR e.id = $1)
         ORDER BY e.id, m.seq DESC";
    let due: Vec<(Uuid, Uuid, Uuid)> = sqlx::query_as(DUE).bind(None::<Uuid>).fetch_all(db).await?;
    for (id, server_id, _) in due {
        let mut tx = db.begin().await?;
        match events::lock_server(&mut tx, server_id).await {
            Err(Error::NotFound) => continue,
            other => other?,
        }
        // It may have changed before the lock.
        let still: Option<(Uuid, Uuid, Uuid)> =
            sqlx::query_as(DUE).bind(id).fetch_optional(&mut *tx).await?;
        if let Some((_, _, stream_id)) = still {
            begin(&mut tx, id, stream_id).await?;
            tx.commit().await?;
        }
    }
    Ok(())
}

/// Reminds people for ever.
pub async fn watch(app: App) {
    let mut has_failed = false;
    loop {
        let result = remind(&app.db).await.and(begin_running(&app.db).await);
        if let (Err(error), false) = (&result, has_failed) {
            tracing::warn!(?error, "could not remind people of events, trying again");
        }
        has_failed = result.is_err();
        tokio::time::sleep(EVERY).await;
    }
}

/// After a stop, it still reminds people of events that have not started.
///
/// Whatever is being changed at this moment waits for the next time. Without the lock on the
/// event, a reminder could take the place of the news that it moved or was called off.
async fn remind(db: &PgPool) -> Result<()> {
    let mut tx = db.begin().await?;
    let people: Vec<Uuid> = sqlx::query_scalar(
        "WITH due AS (
             SELECT p.event_id, p.user_id, e.starts_at
             FROM event_people p JOIN planned_events e ON e.id = p.event_id
             JOIN users u ON u.id = p.user_id
             WHERE e.starts_at > now() AND e.starts_at <= now() + interval '15 minutes'
                 AND e.called_off_at IS NULL AND e.stream_id IS NULL
                 AND p.wants_reminder AND u.event_reminders
                 AND p.reminded_for IS DISTINCT FROM e.starts_at
             FOR SHARE OF e SKIP LOCKED FOR NO KEY UPDATE OF p SKIP LOCKED),
         reminded AS (
             UPDATE event_people p SET reminded_for = due.starts_at FROM due
             WHERE p.event_id = due.event_id AND p.user_id = due.user_id
             RETURNING p.event_id, p.user_id)
         INSERT INTO event_notices (event_id, user_id, id, kind)
         SELECT event_id, user_id, gen_random_uuid(), 'reminder' FROM reminded
         ON CONFLICT (event_id, user_id) DO UPDATE
             SET id = excluded.id, kind = 'reminder', old_starts_at = NULL, told = false
         RETURNING user_id",
    )
    .fetch_all(&mut *tx)
    .await?;
    for user_id in people {
        events::tell_person(&mut tx, user_id, Personal::EventNews).await?;
    }
    tx.commit().await?;
    Ok(())
}

/// Something to tell a person about an event they come to.
#[derive(PartialEq, Serialize, sqlx::FromRow)]
pub struct Notice {
    /// So that a device shows it once.
    id: Uuid,
    server_id: Uuid,
    server_name: String,
    event_id: Uuid,
    channel_id: Uuid,
    channel_name: String,
    title: String,
    /// Who streams. Only for a planned stream.
    #[serde(skip_serializing_if = "Option::is_none")]
    streamer_name: Option<String>,
    /// `reminder`, `moved` or `called_off`, and `started` for a planned stream.
    kind: String,
    #[serde(with = "time::serde::rfc3339")]
    starts_at: OffsetDateTime,
    /// Only for `moved`.
    #[serde(with = "time::serde::rfc3339::option")]
    old_starts_at: Option<OffsetDateTime>,
    /// The spot that they have, if any.
    spot_name: Option<String>,
    /// Only for `started`.
    #[serde(skip_serializing_if = "Option::is_none")]
    stream_id: Option<Uuid>,
}

impl Notice {
    /// Whether it is about a stream that runs in that channel.
    pub fn is_of_stream_in(&self, channel_id: Uuid) -> bool {
        self.stream_id.is_some() && self.channel_id == channel_id
    }

    pub fn is_of_stream(&self, message_id: Uuid) -> bool {
        self.stream_id == Some(message_id)
    }
}

/// Gives all of a person's devices what they have not been told, if they may see it. Call it
/// for one that listens to `wakes` already. When several do so at once, only the first finds
/// something.
///
/// It goes straight to `wakes`. PostgreSQL would lose it while `events::listen` is not
/// connected, and nobody would hear of it again.
pub async fn tell_devices(
    db: &PgPool,
    wakes: &broadcast::Sender<Wake>,
    user_id: Uuid,
) -> Result<()> {
    let mut db = db.acquire().await?;
    let waiting: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM event_notices WHERE user_id = $1 AND NOT told)",
    )
    .bind(user_id)
    .fetch_one(&mut *db)
    .await?;
    if !waiting {
        return Ok(());
    }
    let seen: Vec<Uuid> = notices(&mut db, user_id, None).await?.iter().map(|n| n.id).collect();
    let new: Vec<Uuid> = sqlx::query_scalar(
        "UPDATE event_notices SET told = true WHERE id = ANY($1) AND NOT told RETURNING id",
    )
    .bind(seen)
    .fetch_all(&mut *db)
    .await?;
    for notice_id in new {
        let _ = wakes.send(Wake::Personal(user_id, Personal::EventNotice { notice_id }));
    }
    Ok(())
}

/// What a person should be told now, or only the notice `only`. Nothing about an event whose
/// channel they can't see at this moment.
pub async fn notices(
    db: &mut PgConnection,
    user_id: Uuid,
    only: Option<Uuid>,
) -> Result<Vec<Notice>> {
    let mut found: Vec<Notice> = sqlx::query_as(concat!(
        "SELECT n.id, e.server_id, s.name AS server_name, e.id AS event_id, e.channel_id,
             c.name AS channel_name, e.title, u.display_name AS streamer_name, n.kind,
             e.starts_at, n.old_starts_at,
             CASE n.kind WHEN 'started' THEN e.stream_id END AS stream_id,
             (SELECT t.name FROM event_people p JOIN spots t ON t.id = p.spot_id
              WHERE p.event_id = e.id AND p.user_id = n.user_id) AS spot_name
         FROM event_notices n JOIN planned_events e ON e.id = n.event_id
         JOIN servers s ON s.id = e.server_id JOIN channels c ON c.id = e.channel_id
         LEFT JOIN users u ON u.id = e.streamer_id
         WHERE n.user_id = $1 AND ($2::uuid IS NULL OR n.id = $2) AND ",
        is_news!(),
        " ORDER BY e.starts_at, e.id",
    ))
    .bind(user_id)
    .bind(only)
    .fetch_all(&mut *db)
    .await?;
    let mut servers = HashMap::new();
    for notice in &found {
        if let Entry::Vacant(unknown) = servers.entry(notice.server_id) {
            unknown.insert(Access::find(db, notice.server_id, user_id).await?);
        }
    }
    found.retain(|notice| {
        servers[&notice.server_id].as_ref().is_some_and(|a| a.can_view(notice.channel_id))
    });
    Ok(found)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Someone who comes to an event in 10 minutes, in a server of their own. Everything has
    /// the same id.
    const COMES: &str = "
        INSERT INTO users (id, username, display_name, password_hash) VALUES ($id, 'ann', '', '');
        INSERT INTO servers (id, name, owner_id) VALUES ($id, '', $id);
        INSERT INTO members (server_id, user_id, joined_seq) VALUES ($id, $id, 0);
        INSERT INTO channels (id, server_id, name, topic, position, kind)
            VALUES ($id, $id, '', '', 0, 'voice');
        INSERT INTO planned_events (id, server_id, channel_id, nonce, title, words, starts_at)
            VALUES ($id, $id, $id, $id, '', '', now() + interval '10 minutes');
        INSERT INTO event_people (event_id, server_id, user_id) VALUES ($id, $id, $id);";

    /// Nothing listens to PostgreSQL here, as for a moment after a start.
    #[sqlx::test]
    async fn devices_are_told_without_the_help_of_postgresql(db: PgPool) {
        let user_id = Uuid::from_u128(1);
        let comes = COMES.replace("$id", &format!("'{user_id}'"));
        sqlx::raw_sql(sqlx::AssertSqlSafe(comes)).execute(&db).await.unwrap();
        let wakes = broadcast::Sender::new(4);
        let mut device = wakes.subscribe();
        remind(&db).await.unwrap();
        tell_devices(&db, &wakes, user_id).await.unwrap();
        let heard = device.try_recv().unwrap();
        assert!(
            matches!(heard, Wake::Personal(id, Personal::EventNotice { .. }) if id == user_id),
            "{heard:?}"
        );
        tell_devices(&db, &wakes, user_id).await.unwrap();
        assert!(device.try_recv().is_err());
    }

    #[test]
    fn keeps_only_times_that_make_sense() {
        let now = OffsetDateTime::UNIX_EPOCH + time::Duration::DAY;
        let hour = time::Duration::HOUR;
        let plan = |starts_at, ends_at| {
            let (title, words) = (" Raid ".into(), "Bring food.\r\nAnd axes. ".into());
            let channel_id = Uuid::nil();
            Plan { title, words, starts_at, ends_at, channel_id, post_in: None, spots: None }
        };
        let tidy = plan(now + hour + time::Duration::MILLISECOND, None).checked(now, None).unwrap();
        assert_eq!((&*tidy.title, &*tidy.words), ("Raid", "Bring food.\nAnd axes."));
        assert_eq!(tidy.starts_at, now + hour);

        for (start, end) in [
            (now, None),
            (now + FURTHEST + hour, None),
            (now + hour, Some(now + hour)),
            (now + hour, Some(now + hour + LONGEST + hour)),
        ] {
            assert!(plan(start, end).checked(now, None).is_err(), "{start} {end:?}");
        }
        // One that goes on keeps its start, and can still get another end.
        let begun = Some(now - hour);
        assert!(plan(now - hour, Some(now + hour)).checked(now, begun).is_ok());
        assert!(plan(now - hour, Some(now - hour / 2)).checked(now, begun).is_err());
        assert!(plan(now - hour * 2, None).checked(now, begun).is_err());
    }
}
