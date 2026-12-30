use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result},
    events::{self, Event},
    extract::{Json, Path, Query},
    log::Entry,
    overrides,
    permissions::Permissions,
    statuses::Status,
    text,
};

type State = axum::extract::State<App>;

const PAGE: i64 = 200;

#[derive(Serialize, sqlx::FromRow)]
pub struct Member {
    id: Uuid,
    username: String,
    display_name: String,
    picture: Option<Uuid>,
    /// None too while a moderator has turned it off.
    join_sound: Option<Uuid>,
    /// Only told to the person and to those who could change it.
    join_sound_off: bool,
    status: Option<sqlx::types::Json<Status>>,
    #[serde(with = "time::serde::rfc3339")]
    joined_at: OffsetDateTime,
    role_ids: Vec<Uuid>,
}

#[derive(Deserialize)]
pub struct Page {
    after: Option<Uuid>,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Ban {
    user_id: Uuid,
    username: String,
    reason: String,
    banned_by: Option<Uuid>,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
}

#[derive(Deserialize)]
pub struct CreateBan {
    #[serde(default)]
    reason: String,
}

/// Up to 200 members, ordered by id. Ask again with `after` for the next ones.
pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Query(page): Query<Page>,
) -> Result<Json<Vec<Member>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let members = sqlx::query_as(
        "SELECT u.id, u.username, u.display_name, p.id AS picture, m.joined_at,
             CASE WHEN s.id IS NOT NULL AND NOT m.join_sound_off AND may_use_join_sound(m)
                 THEN s.id END AS join_sound,
             m.join_sound_off AND ($4 OR m.user_id = $5) AS join_sound_off, st.status,
             ARRAY(SELECT role_id FROM member_roles mr
                   WHERE mr.server_id = m.server_id AND mr.user_id = m.user_id) AS role_ids
         FROM members m JOIN users u ON u.id = m.user_id
         LEFT JOIN pictures p ON p.user_id = m.user_id
         LEFT JOIN join_sounds s ON s.user_id = m.user_id
         LEFT JOIN shown_statuses st ON st.user_id = m.user_id
         WHERE m.server_id = $1 AND ($2::uuid IS NULL OR m.user_id > $2)
         ORDER BY m.user_id LIMIT $3",
    )
    .bind(server_id)
    .bind(page.after)
    .bind(PAGE)
    .bind(access.require(Permissions::TURN_OFF_JOIN_SOUNDS).is_ok())
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(members))
}

/// Leaves the server, or kicks someone else out of it.
pub async fn remove(
    app: State,
    caller: Caller,
    Path((server_id, user_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    if user_id == caller.user_id {
        if access.is_owner {
            return Err(Error::Conflict("Hand the server to someone else, or delete it, first."));
        }
    } else {
        access.require(Permissions::KICK_MEMBERS)?;
        access.require_above_member(&mut tx, user_id).await?;
    }
    let had = remove_member(&mut tx, server_id, user_id).await?.ok_or(Error::NotFound)?;
    let action = if user_id == caller.user_id { "member_left" } else { "member_kicked" };
    had.note(Entry::new(action).person(user_id)).add(&mut tx, &access).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn bans(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Vec<Ban>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::VIEW_BANS)?;
    let bans = sqlx::query_as(
        "SELECT b.user_id, u.username, b.reason, b.banned_by, b.created_at
         FROM bans b JOIN users u ON u.id = b.user_id
         WHERE b.server_id = $1 ORDER BY b.created_at DESC",
    )
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(bans))
}

pub async fn ban(
    app: State,
    caller: Caller,
    Path((server_id, user_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<CreateBan>,
) -> Result<StatusCode> {
    let reason = text::line("The reason", &body.reason, 200)?;
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::BAN_MEMBERS)?;
    if user_id == caller.user_id {
        return Err(Error::Conflict("You cannot ban yourself."));
    }
    access.require_above_member(&mut tx, user_id).await?;
    let old_reason: Option<String> =
        sqlx::query_scalar("SELECT reason FROM bans WHERE server_id = $1 AND user_id = $2")
            .bind(server_id)
            .bind(user_id)
            .fetch_optional(&mut *tx)
            .await?;
    let banned = sqlx::query(
        "INSERT INTO bans (server_id, user_id, banned_by, reason)
         SELECT $1, id, $3, $4 FROM users WHERE id = $2
         ON CONFLICT (server_id, user_id) DO UPDATE
             SET reason = excluded.reason, banned_by = excluded.banned_by",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(caller.user_id)
    .bind(&reason)
    .execute(&mut *tx)
    .await?;
    if banned.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    let had = remove_member(&mut tx, server_id, user_id).await?;
    let mut entry = Entry::new("member_banned")
        .person(user_id)
        .detail("reason", reason)
        .detail("was_member", had.is_some())
        .detail_if("old_reason", old_reason);
    if let Some(had) = had {
        entry = had.note(entry);
    }
    entry.add(&mut tx, &access).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn unban(
    app: State,
    caller: Caller,
    Path((server_id, user_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    access.require(Permissions::UNDO_BANS)?;
    let (reason, banned_at): (String, OffsetDateTime) = sqlx::query_as(
        "DELETE FROM bans WHERE server_id = $1 AND user_id = $2 RETURNING reason, created_at",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_one(&mut *tx)
    .await?;
    Entry::new("member_unbanned")
        .person(user_id)
        .detail("reason", reason)
        .moment("banned_at", banned_at)
        .add(&mut tx, &access)
        .await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// The servers that someone is in, always in the same order.
pub async fn servers_of(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<Uuid>> {
    let query = "SELECT server_id FROM members WHERE user_id = $1 ORDER BY 1";
    Ok(sqlx::query_scalar(query).bind(user_id).fetch_all(db).await?)
}

/// Locks those servers. Do this before locking the account, as everything else does, or
/// two requests could wait for each other.
pub async fn lock_servers_of(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<Uuid>> {
    let servers = servers_of(db, user_id).await?;
    for server_id in &servers {
        match events::lock_server(db, *server_id).await {
            // It was deleted just now.
            Err(Error::NotFound) => {}
            other => other?,
        }
    }
    Ok(servers)
}

/// What someone lost by leaving, for the log.
pub struct Had {
    joined_at: OffsetDateTime,
    /// Names, the highest first.
    roles: Vec<String>,
    invites: u64,
}

impl Had {
    fn note(self, entry: Entry) -> Entry {
        entry
            .moment("joined_at", self.joined_at)
            .detail("roles", self.roles)
            .detail("invites_deleted", self.invites)
    }
}

/// Returns nothing if they were not a member. Their invites go too, so that they
/// cannot use one to come straight back.
pub async fn remove_member(
    db: &mut PgConnection,
    server_id: Uuid,
    user_id: Uuid,
) -> Result<Option<Had>> {
    let roles = sqlx::query_scalar(
        "SELECT r.name FROM member_roles m JOIN roles r ON r.id = m.role_id
         WHERE m.server_id = $1 AND m.user_id = $2 ORDER BY r.position DESC",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    let joined_at: Option<OffsetDateTime> = sqlx::query_scalar(
        "DELETE FROM members WHERE server_id = $1 AND user_id = $2 RETURNING joined_at",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_optional(&mut *db)
    .await?;
    let Some(joined_at) = joined_at else { return Ok(None) };
    let invites = sqlx::query("DELETE FROM invites WHERE server_id = $1 AND created_by = $2")
        .bind(server_id)
        .bind(user_id)
        .execute(&mut *db)
        .await?;
    overrides::forget_allowed(db, server_id, user_id).await?;
    events::emit(db, server_id, Event::MemberLeft(user_id)).await?;
    Ok(Some(Had { joined_at, roles, invites: invites.rows_affected() }))
}
