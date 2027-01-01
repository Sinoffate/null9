//! A timeout leaves someone able to read but nothing else, until it ends by itself. What
//! that takes away is decided in `access`.

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    log::Entry,
    overrides,
    permissions::Permissions,
    protection::{self, Act},
    role_limits::Limit,
    text,
};

type State = axum::extract::State<App>;

/// 28 days.
pub const MAX_MINUTES: i64 = 28 * 24 * 60;

#[derive(Serialize, sqlx::FromRow)]
pub struct Timeout {
    user_id: Uuid,
    given_by: Option<Uuid>,
    reason: String,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339")]
    until: OffsetDateTime,
}

#[derive(Deserialize)]
pub struct Give {
    minutes: i64,
    #[serde(default)]
    reason: String,
}

/// Those that have not ended yet, including for people who have left.
pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Vec<Timeout>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::TIME_OUT_MEMBERS)?;
    let timeouts = sqlx::query_as(
        "SELECT user_id, given_by, reason, created_at, until FROM timeouts
         WHERE server_id = $1 AND until > now() ORDER BY until",
    )
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(timeouts))
}

/// Starts a timeout from now, or replaces the one they have. Ranks count at this moment:
/// it stays in force if whoever gave it leaves or loses their role.
pub async fn give(
    app: State,
    caller: Caller,
    Path((server_id, user_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<Give>,
) -> Result<Json<Timeout>> {
    if !(1..=MAX_MINUTES).contains(&body.minutes) {
        return invalid("A timeout lasts from 1 minute to 28 days.");
    }
    let reason = text::line("The reason", &body.reason, 200)?;
    let mut tx = app.db.begin().await?;
    let access = require_control(&mut tx, server_id, caller, user_id).await?;
    let refusal = "That is longer than your roles let you time someone out.";
    access.limits.require(Limit::TimeoutMinutes, body.minutes, refusal)?;
    Access::load(&mut tx, server_id, user_id).await?;
    let replaced: Option<(OffsetDateTime, String)> = sqlx::query_as(
        "SELECT until, reason FROM timeouts
         WHERE server_id = $1 AND user_id = $2 AND until > now()",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_optional(&mut *tx)
    .await?;
    let (old_until, old_reason) = replaced.unzip();
    let timeout: Timeout = sqlx::query_as(
        "INSERT INTO timeouts (server_id, user_id, given_by, reason, until)
         VALUES ($1, $2, $3, $4, now() + make_interval(mins => $5::int))
         ON CONFLICT (server_id, user_id) DO UPDATE
             SET given_by = excluded.given_by, reason = excluded.reason,
                 created_at = excluded.created_at, until = excluded.until
         RETURNING user_id, given_by, reason, created_at, until",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(caller.user_id)
    .bind(reason)
    .bind(body.minutes)
    .fetch_one(&mut *tx)
    .await?;
    Entry::new("timeout_given")
        .person(user_id)
        .detail("minutes", body.minutes)
        .detail("reason", &timeout.reason)
        .moment("until", timeout.until)
        .moment("old_until", old_until)
        .detail_if("old_reason", old_reason)
        .add(&mut tx, &access)
        .await?;
    events::emit(&mut tx, server_id, Event::AccessChanged).await?;
    tx.commit().await?;
    Ok(Json(timeout))
}

/// Ends a timeout early.
pub async fn end(
    app: State,
    caller: Caller,
    Path((server_id, user_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = require_control(&mut tx, server_id, caller, user_id).await?;
    // `NotFound` when none is running.
    let (until, reason): (OffsetDateTime, String) = sqlx::query_as(
        "DELETE FROM timeouts WHERE server_id = $1 AND user_id = $2 AND until > now()
         RETURNING until, reason",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_one(&mut *tx)
    .await?;
    Entry::new("timeout_ended")
        .person(user_id)
        .moment("until", until)
        .detail("reason", reason)
        .add(&mut tx, &access)
        .await?;
    events::emit(&mut tx, server_id, Event::AccessChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Locks the server and checks that the caller may time this person out. Ending a timeout
/// takes the same right as giving it.
async fn require_control(
    db: &mut PgConnection,
    server_id: Uuid,
    caller: Caller,
    user_id: Uuid,
) -> Result<Access> {
    let access = overrides::lock(db, server_id, caller).await?;
    access.require(Permissions::TIME_OUT_MEMBERS)?;
    access.require_above_member(db, user_id).await?;
    protection::require(db, &access, user_id, Act::TimeOut, None).await?;
    Ok(access)
}
