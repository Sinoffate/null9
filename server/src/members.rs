use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    celebrations::{self, Which},
    costs,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path, Query},
    game_votes, incidents, later,
    log::Entry,
    looks::{Frame, NameEffect},
    newcomers, overrides,
    permissions::Permissions,
    planned, players,
    protection::{self, Act},
    quotes,
    role_limits::Limit,
    stand_ins::{self, Going},
    stats,
    statuses::Status,
    tasks, text,
};

type State = axum::extract::State<App>;

const PAGE: i64 = 200;
/// Ten years.
pub const MAX_BAN_MINUTES: i64 = 10 * 365 * 24 * 60;

#[derive(Serialize, sqlx::FromRow)]
pub struct Member {
    id: Uuid,
    username: String,
    display_name: String,
    picture: Option<Uuid>,
    name_effect: Option<NameEffect>,
    frame: Option<Frame>,
    /// None too while a moderator has turned it off.
    banner: Option<Uuid>,
    /// Only told to the person and to those who could change it.
    banner_off: bool,
    /// None too while a moderator has turned it off.
    join_sound: Option<Uuid>,
    /// Only told to the person and to those who could change it.
    join_sound_off: bool,
    status: Option<sqlx::types::Json<Status>>,
    #[serde(with = "time::serde::rfc3339")]
    joined_at: OffsetDateTime,
    /// Whether others may save quotes of them here.
    quotable: bool,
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
    /// When it ends by itself. Empty means never.
    #[serde(with = "time::serde::rfc3339::option")]
    until: Option<OffsetDateTime>,
}

#[derive(Deserialize)]
pub struct CreateBan {
    #[serde(default)]
    reason: String,
    /// How long it lasts. Left out: until someone undoes it.
    minutes: Option<i64>,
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
             u.name_effect, u.frame, CASE WHEN NOT m.banner_off THEN b.id END AS banner,
             m.banner_off AND ($6 OR m.user_id = $5) AS banner_off,
             CASE WHEN s.id IS NOT NULL AND NOT m.join_sound_off AND may_use_join_sound(m)
                 THEN s.id END AS join_sound,
             m.join_sound_off AND ($4 OR m.user_id = $5) AS join_sound_off, st.status,
             m.quotable,
             ARRAY(SELECT role_id FROM member_roles mr
                   WHERE mr.server_id = m.server_id AND mr.user_id = m.user_id) AS role_ids
         FROM members m JOIN users u ON u.id = m.user_id
         LEFT JOIN pictures p ON p.user_id = m.user_id
         LEFT JOIN banners b ON b.user_id = m.user_id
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
    .bind(access.require(Permissions::TURN_OFF_BANNERS).is_ok())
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
        protection::require(&mut tx, &access, user_id, Act::Remove, None).await?;
    }
    let (action, why) = match user_id == caller.user_id {
        true => ("member_left", Going::Leaves),
        false => ("member_kicked", Going::Removed),
    };
    let had = remove_member(&mut tx, server_id, user_id, why).await?.ok_or(Error::NotFound)?;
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
        "SELECT b.user_id, u.username, b.reason, b.banned_by, b.created_at, b.until
         FROM bans b JOIN users u ON u.id = b.user_id
         WHERE b.server_id = $1 AND (b.until IS NULL OR b.until > now())
         ORDER BY b.created_at DESC",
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
    if body.minutes.is_some_and(|minutes| !(1..=MAX_BAN_MINUTES).contains(&minutes)) {
        return invalid("A ban lasts from 1 minute to 10 years, or for good.");
    }
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::BAN_MEMBERS)?;
    if user_id == caller.user_id {
        return Err(Error::Conflict("You cannot ban yourself."));
    }
    let refusal = "That is longer than your roles let you ban someone. Choose when the ban ends.";
    // One without an end is longer than any limit.
    access.limits.require(Limit::BanMinutes, body.minutes.unwrap_or(i64::MAX), refusal)?;
    access.require_above_member(&mut tx, user_id).await?;
    protection::require(&mut tx, &access, user_id, Act::Remove, None).await?;
    let old: Option<(String, Option<OffsetDateTime>)> = sqlx::query_as(
        "SELECT reason, until FROM bans WHERE server_id = $1 AND user_id = $2
             AND (until IS NULL OR until > now())",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_optional(&mut *tx)
    .await?;
    let until: Option<Option<OffsetDateTime>> = sqlx::query_scalar(
        "INSERT INTO bans (server_id, user_id, banned_by, reason, until)
         SELECT $1, id, $3, $4, now() + make_interval(mins => $5::int) FROM users WHERE id = $2
         ON CONFLICT (server_id, user_id) DO UPDATE
             SET reason = excluded.reason, banned_by = excluded.banned_by, until = excluded.until,
                 created_at = CASE WHEN bans.until <= now() THEN excluded.created_at
                     ELSE bans.created_at END
         RETURNING until",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(caller.user_id)
    .bind(&reason)
    .bind(body.minutes)
    .fetch_optional(&mut *tx)
    .await?;
    let until = until.ok_or(Error::NotFound)?;
    let (old_reason, old_until) = old.unzip();
    let ends_sooner = match (old_until, until) {
        (Some(None), Some(_)) => true,
        (Some(Some(old)), Some(new)) => new < old,
        _ => false,
    };
    if ends_sooner {
        // Otherwise a ban of a minute would be a way to undo one for good.
        access.require(Permissions::UNDO_BANS)?;
    }
    let had = remove_member(&mut tx, server_id, user_id, Going::Removed).await?;
    let was_waiting = newcomers::banned(&mut tx, server_id, user_id).await?;
    let mut entry = Entry::new("member_banned")
        .person(user_id)
        .detail("reason", reason)
        .detail_if("minutes", body.minutes)
        .moment("until", until)
        .moment("old_until", old_until.flatten())
        .detail("was_member", had.is_some())
        .detail_if("was_waiting", was_waiting.then_some(true))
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
    // `NotFound` when there is none, or it is over.
    let (reason, banned_at, until): (String, OffsetDateTime, Option<_>) = sqlx::query_as(
        "DELETE FROM bans WHERE server_id = $1 AND user_id = $2
             AND (until IS NULL OR until > now()) RETURNING reason, created_at, until",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_one(&mut *tx)
    .await?;
    Entry::new("member_unbanned")
        .person(user_id)
        .detail("reason", reason)
        .moment("banned_at", banned_at)
        .moment("until", until)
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
    /// The role that says how high they ranked. Roles that people pick themselves don't count, so
    /// it is everyone's for someone who had only those.
    highest_role: Option<Uuid>,
    /// How many roles they held in one channel or group. Not which, because the place may be
    /// hidden from whoever reads the log.
    held_in_places: i64,
    invites: u64,
}

impl Had {
    fn note(self, entry: Entry) -> Entry {
        entry
            .rank(self.highest_role)
            .moment("joined_at", self.joined_at)
            .detail("roles", self.roles)
            .detail_if("held_in_places", (self.held_in_places > 0).then_some(self.held_in_places))
            .detail("invites_deleted", self.invites)
    }
}

/// Returns nothing if they were not a member. Their invites go too, so that they
/// cannot use one to come straight back. Every way to remove someone ends here, and it refuses
/// to remove an old owner who can still take the server back.
pub async fn remove_member(
    db: &mut PgConnection,
    server_id: Uuid,
    user_id: Uuid,
    why: Going,
) -> Result<Option<Had>> {
    stand_ins::member_goes(db, server_id, user_id, why).await?;
    let roles = sqlx::query_scalar(
        "SELECT r.name FROM member_roles m JOIN roles r ON r.id = m.role_id
         WHERE m.server_id = $1 AND m.user_id = $2 ORDER BY r.position DESC",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    let highest_role = sqlx::query_scalar(
        "SELECT r.id FROM roles r WHERE r.server_id = $1 AND (r.position = 0 OR NOT r.self_pick
             AND r.id IN (SELECT role_id FROM member_roles WHERE server_id = $1 AND user_id = $2))
         ORDER BY r.position DESC LIMIT 1",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_optional(&mut *db)
    .await?;
    // While they are still among those who are in.
    players::forget_member(db, server_id, user_id).await?;
    planned::forget_member(db, server_id, user_id).await?;
    game_votes::forget_member(db, server_id, user_id).await?;
    // Before the days go, because the messages about them have to change.
    celebrations::take_out(db, server_id, user_id, Which::Everything).await?;
    let held_in_places = sqlx::query_scalar(
        "SELECT count(*) FROM place_roles WHERE server_id = $1 AND user_id = $2",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_one(&mut *db)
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
    newcomers::maker_left(db, server_id, user_id).await?;
    tasks::forget_member(db, server_id, user_id).await?;
    later::forget_member(db, server_id, user_id).await?;
    costs::forget_member(db, server_id, user_id).await?;
    quotes::forget_member(db, server_id, user_id).await?;
    incidents::forget_member(db, server_id, user_id).await?;
    overrides::forget_allowed(db, server_id, user_id).await?;
    stats::forget_person(db, server_id, user_id).await?;
    events::emit(db, server_id, Event::MemberLeft(user_id)).await?;
    let invites = invites.rows_affected();
    Ok(Some(Had { joined_at, roles, highest_role, held_in_places, invites }))
}
