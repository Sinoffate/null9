//! Badges that a server makes up, and gives to its members.
//!
//! One shows on a profile only after the person agreed. To everyone else, one that they
//! refused, hid or did not answer looks the same, also to whoever gave it. So nothing here may
//! tell those apart: no answer, no event and no entry in the log.

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid, is_duplicate},
    events::{self, Event, Personal},
    extract::{Json, Path},
    log::Entry,
    overrides,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

const BADGES_PER_SERVER: i64 = 50;
const NAME_CHARS: usize = 30;
const REASON_CHARS: usize = 150;

const NOT_AN_EMOJI: &str = "A badge needs a single emoji.";
const NAME_TAKEN: Error = Error::Conflict("There is already a badge with this name.");

#[derive(Clone, Serialize, sqlx::FromRow)]
struct Symbol {
    /// For an emoji of the server, the name between colons that it had.
    emoji: String,
    custom_id: Option<Uuid>,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Badge {
    id: Uuid,
    #[sqlx(flatten)]
    #[serde(flatten)]
    symbol: Symbol,
    name: String,
    /// Whether someone was given it, so that it can't change any more.
    is_given: bool,
}

#[derive(Deserialize)]
pub struct Create {
    emoji: Option<String>,
    /// For an emoji of the server.
    custom_id: Option<Uuid>,
    name: String,
}

#[derive(Deserialize)]
pub struct Update {
    emoji: Option<String>,
    custom_id: Option<Uuid>,
    name: Option<String>,
}

/// Someone who has a badge.
#[derive(Serialize, sqlx::FromRow)]
pub struct Holder {
    user_id: Uuid,
    shown: bool,
    /// Only for one that is shown.
    #[serde(with = "time::serde::rfc3339::option")]
    given_at: Option<OffsetDateTime>,
}

#[derive(Serialize)]
pub struct OfMember {
    badges: Vec<Given>,
    /// Those that can't be given to this person again. Only for people who could give one.
    #[serde(skip_serializing_if = "Option::is_none")]
    given_before: Option<Vec<Uuid>>,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Given {
    id: Uuid,
    #[sqlx(flatten)]
    #[serde(flatten)]
    symbol: Symbol,
    name: String,
    /// Always `shown` for anyone but the person.
    state: String,
    reason: String,
    /// Empty after they deleted their account.
    given_by: Option<Uuid>,
    given_by_name: Option<String>,
    #[serde(with = "time::serde::rfc3339")]
    given_at: OffsetDateTime,
}

#[derive(Deserialize)]
pub struct Give {
    reason: String,
}

#[derive(Deserialize)]
pub struct Answer {
    shown: bool,
}

/// All badges of a server, in the order in which they were made.
pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Vec<Badge>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::GIVE_BADGES)?;
    let badges = sqlx::query_as(
        "SELECT id, emoji, custom_id, name,
             EXISTS (SELECT FROM given_badges WHERE badge_id = b.id) AS is_given
         FROM badges b WHERE server_id = $1 ORDER BY id",
    )
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(badges))
}

pub async fn create(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Badge>)> {
    let name = text::name("The name", &body.name, NAME_CHARS)?;
    let mut tx = app.db.begin().await?;
    let access = lock(&mut tx, server_id, caller).await?;
    app.limits.badge_change(caller.user_id)?;
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM badges WHERE server_id = $1")
        .bind(server_id)
        .fetch_one(&mut *tx)
        .await?;
    if count >= BADGES_PER_SERVER {
        return Err(Error::Conflict("This server has as many badges as it can have."));
    }
    let symbol = symbol(&mut tx, server_id, body.emoji, body.custom_id).await?;
    let symbol = symbol.ok_or_else(|| Error::Invalid(NOT_AN_EMOJI.into()))?;
    let badge = Badge { id: Uuid::now_v7(), symbol, name, is_given: false };
    sqlx::query(
        "INSERT INTO badges (id, server_id, emoji, custom_id, name) VALUES ($1, $2, $3, $4, $5)",
    )
    .bind(badge.id)
    .bind(server_id)
    .bind(&badge.symbol.emoji)
    .bind(badge.symbol.custom_id)
    .bind(&badge.name)
    .execute(&mut *tx)
    .await
    .map_err(name_taken)?;
    entry("badge_created", &badge).add(&mut tx, &access).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(badge)))
}

/// Only while nobody was given it. Otherwise someone who agreed to one badge could end up with
/// another.
pub async fn update(
    app: State,
    caller: Caller,
    Path((server_id, badge_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<Update>,
) -> Result<Json<Badge>> {
    let name = body.name.map(|n| text::name("The name", &n, NAME_CHARS)).transpose()?;
    let mut tx = app.db.begin().await?;
    let access = lock(&mut tx, server_id, caller).await?;
    app.limits.badge_change(caller.user_id)?;
    let old = find(&mut tx, server_id, badge_id).await?;
    if old.is_given {
        return Err(Error::Conflict("Someone was given this badge, so it can't change any more."));
    }
    let symbol = symbol(&mut tx, server_id, body.emoji, body.custom_id).await?;
    let new = Badge {
        id: badge_id,
        symbol: symbol.unwrap_or_else(|| old.symbol.clone()),
        name: name.unwrap_or_else(|| old.name.clone()),
        is_given: false,
    };
    sqlx::query("UPDATE badges SET emoji = $2, custom_id = $3, name = $4 WHERE id = $1")
        .bind(badge_id)
        .bind(&new.symbol.emoji)
        .bind(new.symbol.custom_id)
        .bind(&new.name)
        .execute(&mut *tx)
        .await
        .map_err(name_taken)?;
    Entry::new("badge_updated")
        .change("emoji", old.symbol.emoji, &new.symbol.emoji)
        .change("name", old.name, &new.name)
        .add_if_changed(&mut tx, &access)
        .await?;
    tx.commit().await?;
    Ok(Json(new))
}

/// Also takes it from everyone who has it.
pub async fn delete(
    app: State,
    caller: Caller,
    Path((server_id, badge_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = lock(&mut tx, server_id, caller).await?;
    let badge = find(&mut tx, server_id, badge_id).await?;
    sqlx::query("DELETE FROM badges WHERE id = $1").bind(badge_id).execute(&mut *tx).await?;
    entry("badge_deleted", &badge).add(&mut tx, &access).await?;
    if badge.is_given {
        // For everyone, so that it says nothing about who had it.
        events::emit(&mut tx, server_id, Event::ServerUpdated).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Whoever was given a badge and did not lose it again.
pub async fn holders(
    app: State,
    caller: Caller,
    Path((server_id, badge_id)): Path<(Uuid, Uuid)>,
) -> Result<Json<Vec<Holder>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::GIVE_BADGES)?;
    find(&mut db, server_id, badge_id).await?;
    // One that was given back stays in this list, because its absence would be an answer.
    let holders = sqlx::query_as(
        "SELECT user_id, state = 'shown' AS shown,
             CASE WHEN state = 'shown' THEN given_at END AS given_at
         FROM given_badges WHERE badge_id = $1 AND state <> 'taken' ORDER BY user_id",
    )
    .bind(badge_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(holders))
}

/// What stands on someone's profile in this server. The person also gets those that they hid
/// or did not answer yet.
pub async fn of_member(
    app: State,
    caller: Caller,
    Path((server_id, user_id)): Path<(Uuid, Uuid)>,
) -> Result<Json<OfMember>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    require_member(&mut db, server_id, user_id).await?;
    let badges = sqlx::query_as(
        "SELECT b.id, b.emoji, b.custom_id, b.name, g.state, g.reason, g.given_at,
             u.id AS given_by, u.display_name AS given_by_name
         FROM given_badges g JOIN badges b ON b.id = g.badge_id
         LEFT JOIN users u ON u.id = g.given_by AND NOT u.being_deleted
         WHERE g.server_id = $1 AND g.user_id = $2
             AND (g.state = 'shown' OR $3 AND g.state IN ('waiting', 'hidden'))
         ORDER BY g.given_at, b.id",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(user_id == caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    let given_before = if access.require(Permissions::GIVE_BADGES).is_ok() {
        let all = sqlx::query_scalar(
            "SELECT badge_id FROM given_badges WHERE server_id = $1 AND user_id = $2 ORDER BY 1",
        );
        Some(all.bind(server_id).bind(user_id).fetch_all(&mut *db).await?)
    } else {
        None
    };
    Ok(Json(OfMember { badges, given_before }))
}

pub async fn give(
    app: State,
    caller: Caller,
    Path((server_id, user_id, badge_id)): Path<(Uuid, Uuid, Uuid)>,
    Json(body): Json<Give>,
) -> Result<StatusCode> {
    let reason = text::name("What the badge is for", &body.reason, REASON_CHARS)?;
    let mut tx = app.db.begin().await?;
    let access = lock(&mut tx, server_id, caller).await?;
    app.limits.badge_change(caller.user_id)?;
    require_member(&mut tx, server_id, user_id).await?;
    let badge = find(&mut tx, server_id, badge_id).await?;
    let is_blocked: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM whisper_blocks WHERE user_id = $1 AND blocked_id = $2)",
    )
    .bind(user_id)
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    // From someone they blocked, it counts as refused. Nobody is told that they are blocked.
    let added = sqlx::query(
        "INSERT INTO given_badges (server_id, badge_id, user_id, state, reason, given_by)
         VALUES ($1, $2, $3, CASE WHEN $6 THEN 'returned' ELSE 'waiting' END,
             CASE WHEN $6 THEN '' ELSE $4 END, CASE WHEN NOT $6 THEN $5 END)
         ON CONFLICT DO NOTHING",
    )
    .bind(server_id)
    .bind(badge_id)
    .bind(user_id)
    .bind(reason)
    .bind(caller.user_id)
    .bind(is_blocked)
    .execute(&mut *tx)
    .await?;
    if added.rows_affected() == 0 {
        return Err(Error::Conflict("They were given this badge before."));
    }
    entry("badge_given", &badge).person(user_id).add(&mut tx, &access).await?;
    if !is_blocked {
        tell(&mut tx, server_id, user_id).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Takes a badge away from someone. The answer is the same if they gave it back already.
pub async fn take(
    app: State,
    caller: Caller,
    Path((server_id, user_id, badge_id)): Path<(Uuid, Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = lock(&mut tx, server_id, caller).await?;
    let badge = find(&mut tx, server_id, badge_id).await?;
    let old = held(&mut tx, badge_id, user_id).await?.filter(|held| held.state != "taken");
    let old = old.ok_or(Error::NotFound)?;
    end(&mut tx, &old, user_id, "taken").await?;
    entry("badge_taken", &badge).person(user_id).add(&mut tx, &access).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Shows one of the caller's own badges, or hides it.
pub async fn answer(
    app: State,
    caller: Caller,
    Path(badge_id): Path<Uuid>,
    Json(body): Json<Answer>,
) -> Result<StatusCode> {
    app.limits.badge_change(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let old = lock_own(&mut tx, badge_id, caller.user_id).await?;
    let state = if body.shown { "shown" } else { "hidden" };
    if old.state != state {
        sqlx::query("UPDATE given_badges SET state = $3 WHERE badge_id = $1 AND user_id = $2")
            .bind(badge_id)
            .bind(caller.user_id)
            .bind(state)
            .execute(&mut *tx)
            .await?;
        announce(&mut tx, &old, caller.user_id, body.shown).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Refuses a badge, or gives it back for good.
pub async fn give_back(
    app: State,
    caller: Caller,
    Path(badge_id): Path<Uuid>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let old = lock_own(&mut tx, badge_id, caller.user_id).await?;
    end(&mut tx, &old, caller.user_id, "returned").await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Makes other changes to this server wait, and checks that the caller may give badges.
async fn lock(db: &mut PgConnection, server_id: Uuid, caller: Caller) -> Result<Access> {
    let access = overrides::lock(db, server_id, caller).await?;
    access.require(Permissions::GIVE_BADGES)?;
    Ok(access)
}

#[derive(sqlx::FromRow)]
struct Held {
    badge_id: Uuid,
    server_id: Uuid,
    state: String,
}

async fn held(db: &mut PgConnection, badge_id: Uuid, user_id: Uuid) -> Result<Option<Held>> {
    let held = sqlx::query_as(
        "SELECT badge_id, server_id, state FROM given_badges
         WHERE badge_id = $1 AND user_id = $2",
    );
    Ok(held.bind(badge_id).bind(user_id).fetch_optional(db).await?)
}

/// Finds one that the person still has, and makes other changes to its server wait.
async fn lock_own(db: &mut PgConnection, badge_id: Uuid, user_id: Uuid) -> Result<Held> {
    let found = held(db, badge_id, user_id).await?.ok_or(Error::NotFound)?;
    events::lock_server(db, found.server_id).await?;
    // Read again now that nothing can change.
    let held = held(db, badge_id, user_id).await?;
    let has_it = |held: &Held| !matches!(held.state.as_str(), "returned" | "taken");
    held.filter(has_it).ok_or(Error::NotFound)
}

/// Leaves only that the person was given it once.
async fn end(db: &mut PgConnection, old: &Held, user_id: Uuid, state: &str) -> Result<()> {
    sqlx::query(
        "UPDATE given_badges SET state = $3, reason = '', given_by = NULL
         WHERE badge_id = $1 AND user_id = $2",
    )
    .bind(old.badge_id)
    .bind(user_id)
    .bind(state)
    .execute(&mut *db)
    .await?;
    if old.state == "returned" {
        // Their profile does not change.
        return Ok(());
    }
    announce(db, old, user_id, false).await
}

/// Tells the person's own devices, and others only if they see a difference.
async fn announce(db: &mut PgConnection, old: &Held, user_id: Uuid, shown: bool) -> Result<()> {
    if shown != (old.state == "shown") {
        events::emit(db, old.server_id, Event::MemberUpdated(user_id)).await?;
    }
    tell(db, old.server_id, user_id).await
}

async fn tell(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    events::tell_person(db, user_id, Personal::BadgesChanged { server_id }).await
}

async fn find(db: &mut PgConnection, server_id: Uuid, badge_id: Uuid) -> Result<Badge> {
    let badge = sqlx::query_as(
        "SELECT id, emoji, custom_id, name,
             EXISTS (SELECT FROM given_badges WHERE badge_id = b.id) AS is_given
         FROM badges b WHERE server_id = $1 AND id = $2",
    );
    Ok(badge.bind(server_id).bind(badge_id).fetch_one(db).await?)
}

async fn require_member(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    sqlx::query_scalar::<_, i32>("SELECT 1 FROM members WHERE server_id = $1 AND user_id = $2")
        .bind(server_id)
        .bind(user_id)
        .fetch_one(db)
        .await?;
    Ok(())
}

/// Checks which emoji an app chose for a badge. `None` if it named none.
async fn symbol(
    db: &mut PgConnection,
    server_id: Uuid,
    typed: Option<String>,
    custom_id: Option<Uuid>,
) -> Result<Option<Symbol>> {
    if let Some(id) = custom_id {
        let name: Option<String> = sqlx::query_scalar(
            "SELECT name FROM emoji WHERE id = $1 AND server_id = $2 AND image IS NOT NULL
             FOR KEY SHARE",
        )
        .bind(id)
        .bind(server_id)
        .fetch_optional(db)
        .await?;
        let name = name.ok_or(Error::Conflict("That emoji is no longer on this server."))?;
        return Ok(Some(Symbol { emoji: format!(":{name}:"), custom_id }));
    }
    let Some(typed) = typed else { return Ok(None) };
    match emojis::get(&typed) {
        Some(emoji) => Ok(Some(Symbol { emoji: emoji.as_str().to_owned(), custom_id: None })),
        None => invalid(NOT_AN_EMOJI),
    }
}

fn name_taken(error: sqlx::Error) -> Error {
    if is_duplicate(&error) { NAME_TAKEN } else { error.into() }
}

/// Never says what a badge was given for, nor what the person answered.
fn entry(action: &'static str, badge: &Badge) -> Entry {
    Entry::new(action).detail("emoji", &badge.symbol.emoji).detail("name", &badge.name)
}
