use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::{self, Caller},
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    log::Entry,
    permissions::Permissions,
};

type State = axum::extract::State<App>;

const INVITES_PER_SERVER: i64 = 200;
const MAX_HOURS: i32 = 24 * 30;

#[derive(Serialize, sqlx::FromRow)]
pub struct Invite {
    id: Uuid,
    code: String,
    created_by: Option<Uuid>,
    #[serde(with = "time::serde::rfc3339")]
    expires_at: OffsetDateTime,
    max_uses: i32,
    uses: i32,
}

#[derive(Deserialize)]
#[serde(default)]
pub struct Create {
    expires_in_hours: i32,
    max_uses: i32,
}

impl Default for Create {
    fn default() -> Self {
        Self { expires_in_hours: 24 * 7, max_uses: 1 }
    }
}

#[derive(Deserialize)]
pub struct Accept {
    code: String,
}

#[derive(Serialize)]
pub struct Joined {
    server_id: Uuid,
}

const INVALID: Error = Error::Forbidden("That invite is not valid. It may have expired.");

/// Finds the server an invite leads to, if it can still be used.
pub async fn check(db: &mut PgConnection, code: &str) -> Result<Uuid> {
    sqlx::query_scalar(
        "SELECT server_id FROM invites WHERE code = $1 AND expires_at > now() AND uses < max_uses",
    )
    .bind(code)
    .fetch_optional(db)
    .await?
    .ok_or(INVALID)
}

/// Makes someone a member, using up one use of the invite.
pub async fn redeem(db: &mut PgConnection, code: &str, user_id: Uuid) -> Result<Uuid> {
    let server_id = check(db, code).await?;
    events::lock_server(db, server_id).await?;
    if Access::find(db, server_id, user_id).await?.is_some() {
        return Ok(server_id);
    }
    let banned: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM bans WHERE server_id = $1 AND user_id = $2)",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_one(&mut *db)
    .await?;
    if banned {
        return Err(INVALID);
    }
    let used = sqlx::query(
        "UPDATE invites SET uses = uses + 1
         WHERE code = $1 AND expires_at > now() AND uses < max_uses",
    )
    .bind(code)
    .execute(&mut *db)
    .await?;
    if used.rows_affected() == 0 {
        return Err(INVALID);
    }
    let seq = events::emit(db, server_id, Event::MemberJoined(user_id)).await?;
    sqlx::query("INSERT INTO members (server_id, user_id, joined_seq) VALUES ($1, $2, $3)")
        .bind(server_id)
        .bind(user_id)
        .bind(seq)
        .execute(&mut *db)
        .await?;
    events::wake_user(db, user_id).await?;
    Ok(server_id)
}

pub async fn accept(app: State, caller: Caller, Json(body): Json<Accept>) -> Result<Json<Joined>> {
    let mut tx = app.db.begin().await?;
    let server_id = redeem(&mut tx, &body.code, caller.user_id).await?;
    tx.commit().await?;
    Ok(Json(Joined { server_id }))
}

pub async fn create(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Invite>)> {
    if !(1..=MAX_HOURS).contains(&body.expires_in_hours) {
        return invalid(format!("An invite lasts 1 to {MAX_HOURS} hours."));
    }
    if !(1..=1000).contains(&body.max_uses) {
        return invalid("An invite can be used 1 to 1000 times.");
    }
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::CREATE_INVITES)?;
    let count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM invites WHERE server_id = $1 AND expires_at > now()",
    )
    .bind(server_id)
    .fetch_one(&mut *tx)
    .await?;
    if count >= INVITES_PER_SERVER {
        return Err(Error::Conflict("This server has too many invites. Delete some first."));
    }
    let invite: Invite = sqlx::query_as(
        "INSERT INTO invites (id, code, server_id, created_by, expires_at, max_uses)
         VALUES ($1, $2, $3, $4, now() + make_interval(hours => $5), $6)
         RETURNING id, code, created_by, expires_at, max_uses, uses",
    )
    .bind(Uuid::now_v7())
    .bind(auth::secret::<16>())
    .bind(server_id)
    .bind(caller.user_id)
    .bind(body.expires_in_hours)
    .bind(body.max_uses)
    .fetch_one(&mut *tx)
    .await?;
    Entry::new("invite_created")
        .detail("invite_id", invite.id)
        .detail("expires_in_hours", body.expires_in_hours)
        .detail("max_uses", body.max_uses)
        .add(&mut tx, &access)
        .await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(invite)))
}

/// Codes let people in, so only those who manage the server see everyone's.
pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Vec<Invite>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::CREATE_INVITES)?;
    let invites = sqlx::query_as(
        "SELECT id, code, created_by, expires_at, max_uses, uses FROM invites
         WHERE server_id = $1 AND expires_at > now() AND ($2 OR created_by = $3) ORDER BY id",
    )
    .bind(server_id)
    .bind(access.server.contains(Permissions::MANAGE_SERVER))
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(invites))
}

pub async fn delete(
    app: State,
    caller: Caller,
    Path((server_id, invite_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    // `NotFound` when there is no such invite, or it is not theirs to delete.
    let made_by: Option<Uuid> = sqlx::query_scalar(
        "DELETE FROM invites WHERE id = $1 AND server_id = $2 AND ($3 OR created_by = $4)
         RETURNING created_by",
    )
    .bind(invite_id)
    .bind(server_id)
    .bind(access.server.contains(Permissions::MANAGE_SERVER))
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    let entry = Entry::new("invite_deleted").person(made_by).detail("invite_id", invite_id);
    entry.add(&mut tx, &access).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}
