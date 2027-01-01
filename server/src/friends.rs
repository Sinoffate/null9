//! Who is friends with whom, and who asked. Only the two people of a pair are told. Someone
//! whose request was deleted, or who is blocked, sees it as sent like any other.

use axum::http::StatusCode;
use serde::Serialize;
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    auth::Caller,
    deletion, direct,
    error::{Error, Result, invalid},
    events::{self, Personal},
    extract::{Json, Path},
};

type State = axum::extract::State<App>;

const MOST_FRIENDS: i64 = 1000;
const MOST_SENT: i64 = 100;

#[derive(Serialize, sqlx::FromRow)]
pub struct Person {
    id: Uuid,
    username: String,
    display_name: String,
    /// Only while the two share a server, as everywhere else.
    picture: Option<Uuid>,
    /// Those that both are in.
    server_ids: Vec<Uuid>,
    /// When they became friends, or when one asked.
    #[serde(with = "time::serde::rfc3339")]
    since: OffsetDateTime,
}

#[derive(Serialize)]
pub struct Friends {
    friends: Vec<Person>,
    /// Requests that wait for the caller's answer.
    received: Vec<Person>,
    sent: Vec<Person>,
}

pub async fn list(app: State, caller: Caller) -> Result<Json<Friends>> {
    // One look at the database for all three, so that nobody is in two of them, or in none.
    let mut rows: Vec<Row> = sqlx::query_as(
        "SELECT o.list, u.id, u.username, u.display_name, o.since, s.server_ids,
             CASE WHEN s.server_ids <> '{}' THEN p.id END AS picture
         FROM (
             SELECT 'friends' AS list, high AS id, since FROM friends WHERE low = $1
             UNION ALL SELECT 'friends', low, since FROM friends WHERE high = $1
             UNION ALL SELECT 'received', from_id, created_at FROM friend_requests
                 WHERE to_id = $1 AND NOT declined
             UNION ALL SELECT 'sent', to_id, created_at FROM friend_requests
                 WHERE from_id = $1 AND NOT withdrawn) o
         JOIN users u ON u.id = o.id
         LEFT JOIN pictures p ON p.user_id = u.id
         CROSS JOIN LATERAL (SELECT ARRAY(
             SELECT a.server_id FROM members a JOIN members b USING (server_id)
             WHERE a.user_id = $1 AND b.user_id = u.id ORDER BY 1) AS server_ids) s
         ORDER BY o.since DESC, u.id",
    )
    .bind(caller.user_id)
    .fetch_all(&app.db)
    .await?;
    let mut take = |list: &str| rows.extract_if(.., |r| r.list == list).map(|r| r.person).collect();
    Ok(Json(Friends { friends: take("friends"), received: take("received"), sent: take("sent") }))
}

#[derive(sqlx::FromRow)]
struct Row {
    list: String,
    #[sqlx(flatten)]
    person: Person,
}

/// Asks someone, or says yes to someone who asked. Also succeeds if that was done before.
pub async fn add(app: State, caller: Caller, Path(user_id): Path<Uuid>) -> Result<StatusCode> {
    let me = caller.user_id;
    if user_id == me {
        return invalid("You can't be your own friend.");
    }
    app.limits.friend_change(me)?;
    let mut tx = app.db.begin().await?;
    lock(&mut tx, me, user_id).await?;
    deletion::hold_off(&mut tx, me).await?;
    // Finds nobody, and so fails with "not found", for an account that is gone.
    sqlx::query_scalar::<_, i32>(
        "SELECT 1 FROM users WHERE id = $1 AND NOT being_deleted FOR KEY SHARE",
    )
    .bind(user_id)
    .fetch_one(&mut *tx)
    .await?;
    let now: Standing = sqlx::query_as(
        "SELECT EXISTS (SELECT FROM friends WHERE low = least($1, $2) AND high = greatest($1, $2))
                 AS are_friends,
             EXISTS (SELECT FROM friend_requests WHERE from_id = $2 AND to_id = $1 AND NOT withdrawn)
                 AS was_asked,
             EXISTS (SELECT FROM friend_requests WHERE from_id = $1 AND to_id = $2) AS has_asked,
             EXISTS (SELECT FROM members a JOIN members b USING (server_id)
                 WHERE a.user_id = $1 AND b.user_id = $2) AS shares_a_server,
             EXISTS (SELECT FROM whisper_blocks WHERE user_id = $1 AND blocked_id = $2)
                 AS has_blocked,
             EXISTS (SELECT FROM whisper_blocks WHERE user_id = $2 AND blocked_id = $1)
                 AS is_blocked,
             (SELECT count(*) FROM friends WHERE low = $1 OR high = $1) AS friends,
             (SELECT count(*) FROM friend_requests WHERE from_id = $1 AND NOT withdrawn) AS sent",
    )
    .bind(me)
    .bind(user_id)
    .fetch_one(&mut *tx)
    .await?;
    if now.are_friends {
        return Ok(StatusCode::NO_CONTENT);
    }
    if !now.shares_a_server && !now.was_asked {
        return Err(Error::NotFound);
    }
    if now.has_blocked {
        return Err(Error::Conflict("You blocked them. Undo that first."));
    }
    if now.friends >= MOST_FRIENDS {
        return Err(Error::Conflict("You have as many friends as this server allows."));
    }
    // Blocking takes back one's own request, so nobody becomes the friend of someone who
    // blocked them.
    if now.was_asked {
        sqlx::query("INSERT INTO friends (low, high) VALUES (least($1, $2), greatest($1, $2))")
            .bind(me)
            .bind(user_id)
            .execute(&mut *tx)
            .await?;
        forget_requests(&mut tx, me, user_id).await?;
        direct::open_for_friends(&app, &mut tx, me, user_id).await?;
    } else {
        if !now.has_asked && now.sent >= MOST_SENT {
            return Err(Error::Conflict("Too many of your requests wait for an answer."));
        }
        // One that was deleted stays deleted.
        sqlx::query(
            "INSERT INTO friend_requests (from_id, to_id, declined) VALUES ($1, $2, $3)
             ON CONFLICT (from_id, to_id) DO UPDATE SET withdrawn = false,
                 created_at = CASE WHEN friend_requests.withdrawn THEN now()
                     ELSE friend_requests.created_at END",
        )
        .bind(me)
        .bind(user_id)
        .bind(now.is_blocked)
        .execute(&mut *tx)
        .await?;
    }
    tell(&mut tx, me).await?;
    if now.was_asked || !now.is_blocked && !now.has_asked {
        tell(&mut tx, user_id).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(sqlx::FromRow)]
struct Standing {
    are_friends: bool,
    was_asked: bool,
    /// Also a request that was deleted or taken back.
    has_asked: bool,
    shares_a_server: bool,
    has_blocked: bool,
    is_blocked: bool,
    friends: i64,
    sent: i64,
}

/// Ends a friendship, deletes a request, or takes one back, whichever there is.
pub async fn remove(app: State, caller: Caller, Path(user_id): Path<Uuid>) -> Result<StatusCode> {
    app.limits.friend_change(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    lock(&mut tx, caller.user_id, user_id).await?;
    end(&mut tx, caller.user_id, user_id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Undoes what there is between the two, on behalf of `me`: also after they blocked the other.
/// Each is told only if something changed that they could see. So someone whose request is
/// deleted here hears nothing.
pub async fn end(db: &mut PgConnection, me: Uuid, other: Uuid) -> Result<()> {
    let mut changed = async |query: &'static str| {
        let done = sqlx::query(query).bind(me).bind(other).execute(&mut *db).await?;
        Ok::<_, Error>(done.rows_affected() > 0)
    };
    let ended =
        changed("DELETE FROM friends WHERE low = least($1, $2) AND high = greatest($1, $2)")
            .await?;
    let deleted = changed(
        "UPDATE friend_requests SET declined = true
         WHERE from_id = $2 AND to_id = $1 AND NOT declined",
    )
    .await?;
    let taken_back =
        changed("DELETE FROM friend_requests WHERE from_id = $1 AND to_id = $2 AND NOT declined")
            .await?;
    let hidden = changed(
        "UPDATE friend_requests SET withdrawn = true
         WHERE from_id = $1 AND to_id = $2 AND NOT withdrawn",
    )
    .await?;
    if ended || deleted || taken_back || hidden {
        tell(db, me).await?;
    }
    if ended || taken_back {
        tell(db, other).await?;
    }
    Ok(())
}

/// Makes everything else about these two wait until the transaction ends. Take it before any
/// account is locked.
pub async fn lock(db: &mut PgConnection, one: Uuid, other: Uuid) -> Result<()> {
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))")
        .bind(format!("null9 friends {} {}", one.min(other), one.max(other)))
        .execute(db)
        .await?;
    Ok(())
}

async fn forget_requests(db: &mut PgConnection, one: Uuid, other: Uuid) -> Result<()> {
    sqlx::query(
        "DELETE FROM friend_requests
         WHERE (from_id, to_id) = ($1, $2) OR (from_id, to_id) = ($2, $1)",
    )
    .bind(one)
    .bind(other)
    .execute(db)
    .await?;
    Ok(())
}

/// Forgets everything about an account that is being deleted.
pub async fn erase(db: &mut PgConnection, user_id: Uuid) -> Result<()> {
    let others: Vec<Uuid> = sqlx::query_scalar(
        "WITH ended AS (DELETE FROM friends WHERE low = $1 OR high = $1 RETURNING low, high),
             gone AS (DELETE FROM friend_requests WHERE from_id = $1 OR to_id = $1
                 RETURNING from_id, to_id, declined)
         SELECT CASE low WHEN $1 THEN high ELSE low END FROM ended
         UNION SELECT to_id FROM gone WHERE from_id = $1 AND NOT declined
         UNION SELECT from_id FROM gone WHERE to_id = $1",
    )
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    for other in others {
        tell(db, other).await?;
    }
    Ok(())
}

async fn tell(db: &mut PgConnection, user_id: Uuid) -> Result<()> {
    events::tell_person(db, user_id, Personal::FriendsChanged).await
}
