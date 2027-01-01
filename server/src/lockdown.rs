//! A lockdown keeps new people out of a server for a while, against a raid. It can also leave
//! writing to moderators. No permission changes: `access` takes writing away while it lasts,
//! so that nothing has to be put back. It ends by itself.

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path, Query},
    log::Entry,
    newcomers, overrides,
    permissions::Permissions,
};

type State = axum::extract::State<App>;

/// 3 days.
const MAX_MINUTES: i64 = 3 * 24 * 60;
/// A week.
const MAX_HOURS: i64 = 7 * 24;
const PAGE: i64 = 50;

/// Doesn't say why or until when, because that would help whoever caused it.
const PAUSED: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "joining_paused",
    "This server is not taking new people right now. Your invite was not used up, so try again \
     later.",
);

#[derive(Serialize, sqlx::FromRow)]
pub struct Lockdown {
    #[serde(with = "time::serde::rfc3339")]
    until: OffsetDateTime,
    /// Whether only moderators can write.
    read_only: bool,
    /// Left out for people who can't end it.
    started_by: Option<Uuid>,
}

#[derive(Deserialize)]
pub struct Start {
    minutes: i64,
    #[serde(default)]
    read_only: bool,
}

#[derive(Deserialize)]
pub struct Change {
    /// From now on.
    minutes: Option<i64>,
    read_only: Option<bool>,
}

/// The one that is on now.
async fn find(db: &mut PgConnection, server_id: Uuid) -> Result<Option<Lockdown>> {
    let found = sqlx::query_as(
        "SELECT until, read_only, started_by FROM lockdowns
         WHERE server_id = $1 AND until > clock_timestamp()",
    )
    .bind(server_id)
    .fetch_optional(db)
    .await?;
    Ok(found)
}

/// What a member sees of it.
pub async fn seen_by(db: &mut PgConnection, access: &Access) -> Result<Option<Lockdown>> {
    let mut found = find(db, access.server_id).await?;
    if let Some(lockdown) = &mut found
        && access.require(Permissions::LOCK_DOWN).is_err()
    {
        lockdown.started_by = None;
    }
    Ok(found)
}

/// Refuses someone new while it is on. Only counts if the server is locked.
pub async fn require_open(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    if is_on(db, server_id).await? { Err(PAUSED) } else { Ok(()) }
}

pub async fn is_on(db: &mut PgConnection, server_id: Uuid) -> Result<bool> {
    Ok(find(db, server_id).await?.is_some())
}

/// The same for people whose invite is used up already.
pub async fn require_open_for_newcomers(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    if is_on(db, server_id).await? {
        return Err(Error::Refused(
            StatusCode::FORBIDDEN,
            "joining_paused",
            "This server is not taking new people right now. Try again later.",
        ));
    }
    Ok(())
}

pub async fn start(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Start>,
) -> Result<(StatusCode, Json<Lockdown>)> {
    check(body.minutes)?;
    let mut tx = app.db.begin().await?;
    let access = require_control(&mut tx, server_id, caller).await?;
    if find(&mut tx, server_id).await?.is_some() {
        return Err(Error::Conflict("Someone else has just started a lockdown."));
    }
    let lockdown: Lockdown = sqlx::query_as(
        "INSERT INTO lockdowns (server_id, started_by, until, read_only)
         VALUES ($1, $2, clock_timestamp() + make_interval(mins => $3::int), $4)
         ON CONFLICT (server_id) DO UPDATE SET started_by = excluded.started_by,
             until = excluded.until, read_only = excluded.read_only
         RETURNING until, read_only, started_by",
    )
    .bind(server_id)
    .bind(caller.user_id)
    .bind(body.minutes)
    .bind(body.read_only)
    .fetch_one(&mut *tx)
    .await?;
    newcomers::lockdown_lasts(&mut tx, server_id, lockdown.until - OffsetDateTime::now_utc())
        .await?;
    Entry::new("lockdown_started")
        .moment("until", lockdown.until)
        .detail("read_only", lockdown.read_only)
        .add(&mut tx, &access)
        .await?;
    announce(&mut tx, server_id).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(lockdown)))
}

/// `NotFound` when none is on.
pub async fn change(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Change>,
) -> Result<Json<Lockdown>> {
    body.minutes.map(check).transpose()?;
    let mut tx = app.db.begin().await?;
    let access = require_control(&mut tx, server_id, caller).await?;
    let old = find(&mut tx, server_id).await?.ok_or(Error::NotFound)?;
    let new: Lockdown = sqlx::query_as(
        "UPDATE lockdowns SET read_only = coalesce($3, read_only),
             until = coalesce(clock_timestamp() + make_interval(mins => $2::int), until)
         WHERE server_id = $1 RETURNING until, read_only, started_by",
    )
    .bind(server_id)
    .bind(body.minutes)
    .bind(body.read_only)
    .fetch_one(&mut *tx)
    .await?;
    newcomers::lockdown_lasts(&mut tx, server_id, new.until - old.until).await?;
    Entry::new("lockdown_changed")
        .change("until", Moment(old.until), Moment(new.until))
        .change("read_only", old.read_only, new.read_only)
        .add_if_changed(&mut tx, &access)
        .await?;
    announce(&mut tx, server_id).await?;
    tx.commit().await?;
    Ok(Json(new))
}

/// Ends it early. `NotFound` when none is on.
pub async fn end(app: State, caller: Caller, Path(server_id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = require_control(&mut tx, server_id, caller).await?;
    let old = find(&mut tx, server_id).await?.ok_or(Error::NotFound)?;
    sqlx::query("DELETE FROM lockdowns WHERE server_id = $1")
        .bind(server_id)
        .execute(&mut *tx)
        .await?;
    newcomers::lockdown_lasts(&mut tx, server_id, OffsetDateTime::now_utc() - old.until).await?;
    Entry::new("lockdown_ended")
        .moment("until", old.until)
        .detail("read_only", old.read_only)
        .add(&mut tx, &access)
        .await?;
    announce(&mut tx, server_id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Serialize)]
struct Moment(#[serde(with = "time::serde::rfc3339")] OffsetDateTime);

fn check(minutes: i64) -> Result<()> {
    if (1..=MAX_MINUTES).contains(&minutes) {
        Ok(())
    } else {
        invalid("A lockdown lasts from 1 minute to 3 days.")
    }
}

/// Locks the server, so that nobody joins or writes while this changes.
async fn require_control(db: &mut PgConnection, server_id: Uuid, caller: Caller) -> Result<Access> {
    let access = overrides::lock(db, server_id, caller).await?;
    access.require(Permissions::LOCK_DOWN)?;
    Ok(access)
}

async fn announce(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    events::emit(db, server_id, Event::ServerUpdated).await?;
    events::emit(db, server_id, Event::AccessChanged).await?;
    Ok(())
}

#[derive(Deserialize)]
pub struct Wanted {
    hours: Option<i64>,
    /// The `seq` of the last one on the page before.
    before: Option<i64>,
}

#[derive(Serialize)]
pub struct JoinedPage {
    joined: Vec<Joined>,
    has_more: bool,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Joined {
    user_id: Uuid,
    username: String,
    display_name: String,
    #[serde(with = "time::serde::rfc3339")]
    joined_at: OffsetDateTime,
    seq: i64,
    /// Empty for whoever made the server.
    invite_id: Option<Uuid>,
    /// Who made that invite. Empty once their account is gone.
    invited_by: Option<Uuid>,
}

/// Members who joined lately, the newest first, with the invite each one used. That comes from
/// the log, so whoever may read this needs no permission for the log itself.
pub async fn joined_lately(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Query(wanted): Query<Wanted>,
) -> Result<Json<JoinedPage>> {
    let hours = wanted.hours.unwrap_or(MAX_HOURS);
    if !(1..=MAX_HOURS).contains(&hours) {
        return invalid(format!("hours must be from 1 to {MAX_HOURS}."));
    }
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::LOCK_DOWN)?;
    let mut joined: Vec<Joined> = sqlx::query_as(
        "SELECT m.user_id, u.username, u.display_name, m.joined_at, m.joined_seq AS seq,
             (l.details ->> 'invite_id')::uuid AS invite_id, l.user_id AS invited_by
         FROM members m JOIN users u ON u.id = m.user_id
         LEFT JOIN LATERAL (
             SELECT details, user_id FROM log
             WHERE server_id = m.server_id AND actor_id = m.user_id AND action = 'member_joined'
             ORDER BY id DESC LIMIT 1) l ON true
         WHERE m.server_id = $1 AND m.joined_at > now() - make_interval(hours => $2::int)
             AND ($3::bigint IS NULL OR m.joined_seq < $3)
         ORDER BY m.joined_seq DESC LIMIT $4",
    )
    .bind(server_id)
    .bind(hours)
    .bind(wanted.before)
    .bind(PAGE + 1)
    .fetch_all(&mut *db)
    .await?;
    let has_more = joined.len() as i64 > PAGE;
    joined.truncate(PAGE as usize);
    Ok(Json(JoinedPage { joined, has_more }))
}
