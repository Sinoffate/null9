use std::collections::HashMap;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::{self, Caller},
    deletion,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    lockdown,
    log::Entry,
    permissions::Permissions,
    role_limits::Limit,
    roles,
};

type State = axum::extract::State<App>;

const INVITES_PER_SERVER: i64 = 200;
pub const MAX_HOURS: i64 = 24 * 30;
pub const MAX_USES: i64 = 1000;

#[derive(Serialize, sqlx::FromRow)]
pub struct Invite {
    id: Uuid,
    /// Left out when the invite gives a role that the reader could not give.
    code: Option<String>,
    /// The role that new members get.
    role_id: Option<Uuid>,
    created_by: Option<Uuid>,
    #[serde(with = "time::serde::rfc3339")]
    expires_at: OffsetDateTime,
    max_uses: i32,
    uses: i32,
}

#[derive(Deserialize)]
#[serde(default)]
pub struct Create {
    expires_in_hours: i64,
    max_uses: i64,
    role_id: Option<Uuid>,
}

impl Default for Create {
    fn default() -> Self {
        Self { expires_in_hours: 24 * 7, max_uses: 1, role_id: None }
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
    deletion::hold_off(db, user_id).await?;
    let banned: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM bans WHERE server_id = $1 AND user_id = $2
             AND (until IS NULL OR until > now()))",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_one(&mut *db)
    .await?;
    if banned {
        return Err(INVALID);
    }
    lockdown::require_open(db, server_id).await?;
    let used: Option<(Uuid, Option<Uuid>, Option<Uuid>)> = sqlx::query_as(
        "UPDATE invites SET uses = uses + 1
         WHERE code = $1 AND expires_at > now() AND uses < max_uses
         RETURNING id, created_by, role_id",
    )
    .bind(code)
    .fetch_optional(&mut *db)
    .await?;
    let (invite_id, made_by, role_id) = used.ok_or(INVALID)?;
    let maker = match made_by {
        Some(id) => Access::find(db, server_id, id).await?,
        None => None,
    };
    let seq = events::emit(db, server_id, Event::MemberJoined(user_id)).await?;
    sqlx::query(
        "INSERT INTO members (server_id, user_id, joined_seq, welcome_due)
         VALUES ($1, $2, $3, EXISTS (SELECT FROM welcome WHERE server_id = $1 AND is_on))",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(seq)
    .execute(&mut *db)
    .await?;
    let entry = Entry::new("member_joined").person(made_by).detail("invite_id", invite_id);
    entry.add_by(db, server_id, Some(user_id)).await?;
    if let Some(role_id) = role_id {
        let maker = maker.as_ref();
        roles::give_by_invite(db, server_id, maker, role_id, user_id, invite_id).await?;
    }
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
    if !(1..=MAX_USES).contains(&body.max_uses) {
        return invalid(format!("An invite can be used 1 to {MAX_USES} times."));
    }
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::CREATE_INVITES)?;
    if let Some(role_id) = body.role_id {
        let role = roles::require_handing_out(&mut tx, &access, role_id, None).await?;
        roles::require_for_newcomers(&mut tx, &access, &role).await?;
    }
    let refusal = "That is longer than your roles let an invite of yours last.";
    access.limits.require(Limit::InviteHours, body.expires_in_hours, refusal)?;
    let refusal = "That is more uses than your roles let an invite of yours have.";
    access.limits.require(Limit::InviteUses, body.max_uses, refusal)?;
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
        "INSERT INTO invites (id, code, server_id, created_by, expires_at, max_uses, role_id)
         VALUES ($1, $2, $3, $4, now() + make_interval(hours => $5::int), $6::int, $7)
         RETURNING id, code, created_by, expires_at, max_uses, uses, role_id",
    )
    .bind(Uuid::now_v7())
    .bind(auth::secret::<16>())
    .bind(server_id)
    .bind(caller.user_id)
    .bind(body.expires_in_hours)
    .bind(body.max_uses)
    .bind(body.role_id)
    .fetch_one(&mut *tx)
    .await?;
    Entry::new("invite_created")
        .role(body.role_id)
        .detail("invite_id", invite.id)
        .detail("expires_in_hours", body.expires_in_hours)
        .detail("max_uses", body.max_uses)
        .add(&mut tx, &access)
        .await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(invite)))
}

/// Codes let people in, so only those who manage invites see everyone's.
pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Vec<Invite>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::CREATE_INVITES)?;
    let mut invites: Vec<Invite> = sqlx::query_as(
        "SELECT id, code, created_by, expires_at, max_uses, uses, role_id FROM invites
         WHERE server_id = $1 AND expires_at > now() AND ($2 OR created_by = $3) ORDER BY id",
    )
    .bind(server_id)
    .bind(access.server.contains(Permissions::MANAGE_INVITES))
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    // Whoever has the code gets the role, so seeing it takes as much as giving the role.
    let roles = roles::all(&mut db, server_id).await?;
    let mut given_by_reader = HashMap::new();
    for invite in &mut invites {
        let Some(role_id) = invite.role_id else { continue };
        let may_give = match given_by_reader.get(&role_id) {
            Some(known) => *known,
            None => match roles.iter().find(|role| role.id == role_id) {
                Some(role) => roles::can_give(&mut db, &access, role).await?,
                None => false,
            },
        };
        given_by_reader.insert(role_id, may_give);
        if !may_give {
            invite.code = None;
        }
    }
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
    let gone: Invite = sqlx::query_as(
        "DELETE FROM invites WHERE id = $1 AND server_id = $2 AND ($3 OR created_by = $4)
         RETURNING id, code, created_by, expires_at, max_uses, uses, role_id",
    )
    .bind(invite_id)
    .bind(server_id)
    .bind(access.server.contains(Permissions::MANAGE_INVITES))
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    Entry::new("invite_deleted")
        .person(gone.created_by)
        .role(gone.role_id)
        .detail("invite_id", invite_id)
        .detail("uses", gone.uses)
        .detail("max_uses", gone.max_uses)
        .moment("expires_at", gone.expires_at)
        .add(&mut tx, &access)
        .await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}
