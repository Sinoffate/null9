//! Deletes accounts, in two steps. The first is short: nobody can use the account any
//! more, and it cannot be undone. The second erases what the person wrote and shared, a
//! few messages at a time, so that years of them do not hold up everyone else. It
//! carries on after a restart.

use std::time::Duration;

use axum::http::StatusCode;
use sqlx::{PgConnection, PgPool};
use tokio::time::timeout;
use uuid::Uuid;

use crate::{
    App,
    auth::Caller,
    boards,
    challenges::Purpose,
    clubs, counters, direct,
    error::{Error, Result},
    events::{self, Event},
    extract::Json,
    friends, game_votes, members, messages,
    own_login::ties,
    reports,
    servers::{self, Handover},
    shelf,
    stand_ins::{self, Going},
    two_factor::{self, Change},
};

type State = axum::extract::State<App>;

const OWNS_SERVERS: Error = Error::Conflict("Hand over or delete the servers you own first.");
const BATCH: i64 = 500;
/// How often to look for accounts that were deleted on the command line, or whose
/// messages could not be erased before.
const EVERY: Duration = Duration::from_secs(60);

/// Deletes the caller's own account.
pub async fn delete_me(app: State, caller: Caller, Json(body): Json<Change>) -> Result<StatusCode> {
    let mut db = app.db.acquire().await?;
    // A fresh sign-in counts only once, so say before that this can't work.
    if ties::person_of(&mut db, caller.user_id).await?.is_some()
        && stand_ins::owns_without_way_back(&mut db, caller.user_id).await?
    {
        return Err(OWNS_SERVERS);
    }
    drop(db);
    let purpose = Purpose::Delete(caller.session_id);
    let (mut tx, _) = two_factor::with_proof(&app, caller, body, purpose).await?;
    let query = "SELECT password_hash FROM users WHERE id = $1";
    let stored: String = sqlx::query_scalar(query).bind(caller.user_id).fetch_one(&mut *tx).await?;
    tx.commit().await?;
    close(&app.db, caller.user_id, &stored, None).await?;
    app.erase.notify_one();
    Ok(StatusCode::NO_CONTENT)
}

/// What the command line shows before it deletes an account.
#[derive(sqlx::FromRow)]
pub struct Summary {
    pub id: Uuid,
    pub password_hash: String,
    pub messages: i64,
    pub files: i64,
    pub reactions: i64,
    /// The names of the servers they own, without those in `returns`.
    pub owns: Vec<String>,
    /// Those that go back to the owner from before, who can still take them back.
    pub returns: Vec<String>,
}

/// Fails with `NotFound` if there is no such account.
pub async fn look_up(db: &PgPool, username: &str) -> Result<Summary> {
    let found = sqlx::query_as(
        "SELECT id, password_hash,
             (SELECT count(*) FROM messages WHERE author_id = u.id AND deleted_at IS NULL)
                 AS messages,
             (SELECT count(*) FROM files WHERE uploader_id = u.id AND in_backup IS NULL)
                 AS files,
             (SELECT count(*) FROM reactions WHERE user_id = u.id) AS reactions,
             ARRAY(SELECT name FROM servers s WHERE owner_id = u.id AND NOT EXISTS (
                 SELECT FROM owner_changes c WHERE c.server_id = s.id AND NOT c.by_host)
                 ORDER BY name) AS owns,
             ARRAY(SELECT name FROM servers s JOIN owner_changes c ON c.server_id = s.id
                 WHERE owner_id = u.id AND NOT c.by_host ORDER BY name) AS returns
         FROM users u WHERE username = $1",
    )
    .bind(username)
    .fetch_one(db)
    .await?;
    Ok(found)
}

/// The first step. `password_hash` is the one that was checked: if it has changed since,
/// nothing is deleted. Servers that the person owns go to `heir`, but for those that their old
/// owner can still take back: these go to that one.
pub async fn close(
    db: &PgPool,
    user_id: Uuid,
    password_hash: &str,
    heir: Option<Uuid>,
) -> Result<()> {
    const CHANGED: Error = Error::Conflict("Your account was just changed. Try again.");
    let mut tx = db.begin().await?;
    // One at a time, or the last two administrators could both go.
    sqlx::query("SELECT pg_advisory_xact_lock(hashtext('null9 account deletion'))")
        .execute(&mut *tx)
        .await?;
    // First the servers, always in the same order, and then the account. Everything else
    // locks them in that order too.
    let joined = members::lock_servers_of(&mut tx, user_id).await?;
    let exists: Option<bool> = sqlx::query_scalar(
        "SELECT true FROM users
         WHERE id = $1 AND password_hash = $2 AND NOT being_deleted FOR UPDATE",
    )
    .bind(user_id)
    .bind(password_hash)
    .fetch_optional(&mut *tx)
    .await?;
    exists.ok_or(CHANGED)?;
    // From here on, they cannot join or create a server.
    let servers = members::servers_of(&mut tx, user_id).await?;
    if servers.iter().any(|id| !joined.contains(id)) {
        return Err(CHANGED);
    }
    // Those that are tied to a login service don't count, because that could be down.
    if ties::is_last_host(&mut tx, user_id).await? {
        return Err(Error::Conflict(
            "This is the last account that can create servers and has a password. Create another \
             one on the server first.",
        ));
    }
    let owned: Vec<Uuid> = sqlx::query_scalar("SELECT id FROM servers WHERE owner_id = $1")
        .bind(user_id)
        .fetch_all(&mut *tx)
        .await?;
    for server_id in owned {
        // Otherwise a new owner could neither give the server away nor go.
        let old_owner = stand_ins::way_back(&mut tx, server_id).await?;
        let (new_owner, how) = match (old_owner, heir) {
            (Some(old_owner), _) => (old_owner, Handover::Returned),
            (None, Some(heir)) => (heir, Handover::ByHost),
            (None, None) => return Err(OWNS_SERVERS),
        };
        servers::set_owner(&mut tx, server_id, new_owner, how).await?;
    }

    // Before anything else is announced, so that their devices hear first why this happens.
    events::wake_user(&mut tx, user_id).await?;
    for server_id in servers {
        members::remove_member(&mut tx, server_id, user_id, Going::Leaves).await?;
    }
    // Before the sign-ins go, because a message that is on its way takes them in this order.
    direct::account_closes(&mut tx, user_id).await?;
    friends::erase(&mut tx, user_id).await?;
    counters::forget_person(&mut tx, user_id).await?;
    for query in [
        "DELETE FROM whisper_blocks WHERE user_id = $1 OR blocked_id = $1",
        "DELETE FROM invites WHERE created_by = $1",
        "DELETE FROM newcomers WHERE user_id = $1",
        "DELETE FROM sessions WHERE user_id = $1",
        "DELETE FROM login_ties WHERE user_id = $1",
        "DELETE FROM tie_codes WHERE user_id = $1",
        "DELETE FROM two_factor WHERE user_id = $1",
        "DELETE FROM security_keys WHERE user_id = $1",
        "DELETE FROM certificates WHERE user_id = $1",
        "DELETE FROM recovery_codes WHERE user_id = $1",
        "DELETE FROM pictures WHERE user_id = $1",
        "DELETE FROM banners WHERE user_id = $1",
        "DELETE FROM join_sounds WHERE user_id = $1",
        "DELETE FROM statuses WHERE user_id = $1",
        "DELETE FROM shared_games WHERE user_id = $1",
        "DELETE FROM settings WHERE user_id = $1",
        "DELETE FROM themes WHERE shared_by = $1",
        "DELETE FROM sound_packs WHERE shared_by = $1",
        "DELETE FROM owner_changes WHERE $1 IN (old_owner_id, new_owner_id)",
        "DELETE FROM stream_follows WHERE $1 IN (follower_id, followed_id)",
        // No username can hold a bracket, so nobody can sign in with this or take it.
        "UPDATE users SET being_deleted = true, username = '(' || gen_random_uuid() || ')',
             display_name = 'Deleted account', about = '', password_hash = '', is_admin = false,
             do_not_disturb = false, name_effect = NULL, frame = NULL
         WHERE id = $1",
    ] {
        sqlx::query(query).bind(user_id).execute(&mut *tx).await?;
    }
    tx.commit().await?;
    Ok(())
}

/// Holds off deletions until the transaction ends. False if one goes on right now: whoever has
/// locked an account already must not wait for it.
pub async fn try_alone(db: &mut PgConnection) -> Result<bool> {
    let query = "SELECT pg_try_advisory_xact_lock(hashtext('null9 account deletion'))";
    Ok(sqlx::query_scalar(query).fetch_one(db).await?)
}

/// Keeps an account from being deleted until the transaction ends. Use it before saving
/// something that refers to a person, unless they are known to be in a server that is
/// locked. Fails if the account is already gone.
pub async fn hold_off(db: &mut PgConnection, user_id: Uuid) -> Result<()> {
    let exists: Option<bool> = sqlx::query_scalar(
        "SELECT true FROM users WHERE id = $1 AND NOT being_deleted FOR KEY SHARE",
    )
    .bind(user_id)
    .fetch_optional(db)
    .await?;
    exists.map(|_| ()).ok_or(Error::Unauthorized("This account was deleted."))
}

/// Finishes every deletion that was started, for ever.
pub async fn watch(app: App) {
    loop {
        if let Err(error) = erase_all(&app).await {
            tracing::warn!(?error, "could not look for deleted accounts, trying again");
        }
        let _ = timeout(EVERY, app.erase.notified()).await;
    }
}

async fn erase_all(app: &App) -> Result<()> {
    let accounts: Vec<Uuid> =
        sqlx::query_scalar("SELECT id FROM users WHERE being_deleted").fetch_all(&app.db).await?;
    for user_id in accounts {
        app.tables.forget(user_id);
        app.waiting_lists.forget(user_id);
        app.predictions.forget(user_id);
        app.passes.forget(user_id);
        app.rounds.forget(user_id);
        // One that keeps failing must not hold up the others.
        match erase(&app.db, user_id).await {
            Ok(()) => app.wake_file_removal(),
            Err(error) => {
                tracing::warn!(%user_id, ?error, "could not finish deleting an account, trying again");
            }
        }
    }
    Ok(())
}

/// The second step. Harmless to repeat, or to run twice at once.
pub async fn erase(db: &PgPool, user_id: Uuid) -> Result<()> {
    while let Some(server_id) = next_server(db, user_id).await? {
        while !erase_some(db, server_id, user_id).await? {}
    }
    let mut tx = db.begin().await?;
    lock_all_servers(&mut tx).await?;
    reports::forget(&mut tx, user_id).await?;
    for query in [
        // Moderators may have named the person in it.
        "UPDATE log SET details = details - 'reason' - 'old_reason' WHERE user_id = $1",
        // Those about messages hold the id of the message instead.
        "UPDATE events SET kind = 'account_deleted', subject_id = NULL
         WHERE subject_id = $1 AND channel_id IS NULL",
        // Everything else that refers to them goes with it, or forgets who they were.
        "DELETE FROM users WHERE id = $1 AND being_deleted",
    ] {
        sqlx::query(query).bind(user_id).execute(&mut *tx).await?;
    }
    tx.commit().await?;
    Ok(())
}

/// What is left of a person can be in any server, also in one that they left long ago. Without
/// this, whoever deletes or changes such a server could wait for the erasing and it for them.
/// It takes the servers in the same order as everything else.
async fn lock_all_servers(db: &mut PgConnection) -> Result<()> {
    for query in [
        // While it waits for one that is busy for long, nobody can change the others. So it
        // gives up soon, and `watch` tries again later.
        "SET LOCAL lock_timeout = '2s'",
        "SELECT FROM servers ORDER BY id FOR NO KEY UPDATE",
    ] {
        sqlx::query(query).execute(&mut *db).await?;
    }
    Ok(())
}

/// A server that still holds something the person wrote. They may have left it long ago.
async fn next_server(db: &PgPool, user_id: Uuid) -> Result<Option<Uuid>> {
    for query in [
        "SELECT c.server_id FROM messages m JOIN channels c ON c.id = m.channel_id
         WHERE m.author_id = $1 LIMIT 1",
        "SELECT c.server_id FROM reactions r JOIN messages m ON m.id = r.message_id
         JOIN channels c ON c.id = m.channel_id WHERE r.user_id = $1 LIMIT 1",
        "SELECT c.server_id FROM poll_votes v JOIN messages m ON m.id = v.message_id
         JOIN channels c ON c.id = m.channel_id WHERE v.user_id = $1 LIMIT 1",
        "SELECT c.server_id FROM game_vote_choices v JOIN messages m ON m.id = v.message_id
         JOIN channels c ON c.id = m.channel_id WHERE v.user_id = $1 LIMIT 1",
        "SELECT c.server_id FROM tournaments t JOIN channels c ON c.id = t.channel_id
         WHERE t.made_by = $1 LIMIT 1",
        "SELECT server_id FROM planned_events WHERE made_by = $1 LIMIT 1",
        "SELECT server_id FROM emoji WHERE added_by = $1 LIMIT 1",
        "SELECT server_id FROM daily_messages WHERE author_id = $1 LIMIT 1",
        "SELECT c.server_id FROM boards b JOIN channels c ON c.id = b.channel_id
         WHERE b.opened_by = $1 OR b.named_by = $1
             OR b.id IN (SELECT board_id FROM files WHERE uploader_id = $1)
             OR b.id IN (SELECT board_id FROM board_shapes WHERE author_id = $1) LIMIT 1",
        "SELECT server_id FROM gifs WHERE added_by = $1 LIMIT 1",
        "SELECT server_id FROM tasks WHERE title_by = $1 LIMIT 1",
        "SELECT server_id FROM clubs WHERE title_by = $1 LIMIT 1",
        "SELECT c.server_id FROM club_parts p JOIN clubs c ON c.id = p.club_id
         WHERE p.name_by = $1 LIMIT 1",
        "SELECT c.server_id FROM channel_backgrounds b JOIN channels c ON c.id = b.channel_id
         WHERE b.set_by = $1 LIMIT 1",
        "SELECT i.server_id FROM incident_entries e JOIN incidents i ON i.id = e.incident_id
         WHERE e.added_by = $1 AND e.words <> '' LIMIT 1",
        "SELECT c.server_id FROM decisions d JOIN channels c ON c.id = d.channel_id
         WHERE d.marked_by = $1 LIMIT 1",
        "SELECT server_id FROM cost_lists WHERE name_by = $1 LIMIT 1",
        "SELECT l.server_id FROM cost_entries e JOIN cost_lists l ON l.id = e.list_id
         WHERE e.written_by = $1 LIMIT 1",
        "SELECT g.server_id FROM shelf_versions v JOIN shelf_sections s ON s.id = v.section_id
         JOIN shelf_games g ON g.id = s.game_id WHERE v.author_id = $1 LIMIT 1",
        "SELECT g.server_id FROM shelf_pictures p JOIN shelf_games g ON g.id = p.game_id
         WHERE p.added_by = $1 LIMIT 1",
        "SELECT shelf_of FROM files WHERE uploader_id = $1 AND shelf_of IS NOT NULL LIMIT 1",
        "SELECT g.server_id FROM world_takes t JOIN worlds w ON w.id = t.world_id
         JOIN shelf_games g ON g.id = w.game_id WHERE t.user_id = $1 LIMIT 1",
    ] {
        let found = sqlx::query_scalar(query).bind(user_id).fetch_optional(db).await?;
        if found.is_some() {
            return Ok(found);
        }
    }
    Ok(None)
}

/// Returns true once nothing of theirs is left in the server.
async fn erase_some(db: &PgPool, server_id: Uuid, user_id: Uuid) -> Result<bool> {
    let mut tx = db.begin().await?;
    match events::lock_server(&mut tx, server_id).await {
        // Deleted just now, with everything in it.
        Err(Error::NotFound) => return Ok(true),
        other => other?,
    }
    // Empty records stay, so that threads hold together. Those that were deleted before
    // lose their author too.
    let messages: Vec<Uuid> = sqlx::query_scalar(
        "UPDATE messages SET body = '', emoji = NULL, roll = NULL, form = NULL, new_version = NULL,
             author_id = NULL, edited_at = NULL, deleted_at = coalesce(deleted_at, now())
         WHERE id = ANY(ARRAY(
             SELECT m.id FROM messages m JOIN channels c ON c.id = m.channel_id
             WHERE m.author_id = $1 AND c.server_id = $2 LIMIT $3))
         RETURNING id",
    )
    .bind(user_id)
    .bind(server_id)
    .bind(BATCH)
    .fetch_all(&mut *tx)
    .await?;
    // Nobody can show those again that were hidden because of a report.
    sqlx::query("DELETE FROM hidden_messages WHERE message_id = ANY($1)")
        .bind(&messages)
        .execute(&mut *tx)
        .await?;
    sqlx::query("DELETE FROM incident_write_ups WHERE message_id = ANY($1)")
        .bind(&messages)
        .execute(&mut *tx)
        .await?;
    sqlx::query("DELETE FROM refused_quotes WHERE message_id = ANY($1)")
        .bind(&messages)
        .execute(&mut *tx)
        .await?;
    messages::erase_parts(&mut tx, &messages).await?;
    let is_done = (messages.len() as i64) < BATCH;
    if is_done {
        for query in [
            "DELETE FROM reactions r USING messages m, channels c
             WHERE r.user_id = $1 AND m.id = r.message_id AND c.id = m.channel_id
                 AND c.server_id = $2",
            "DELETE FROM poll_votes v USING messages m, channels c
             WHERE v.user_id = $1 AND m.id = v.message_id AND c.id = m.channel_id
                 AND c.server_id = $2",
            "DELETE FROM tournaments t USING channels c
             WHERE t.made_by = $1 AND c.id = t.channel_id AND c.server_id = $2",
            "DELETE FROM planned_events WHERE made_by = $1 AND server_id = $2",
            // With the reactions that others made with them.
            "DELETE FROM emoji WHERE added_by = $1 AND server_id = $2",
            "DELETE FROM channel_backgrounds b USING channels c
             WHERE b.set_by = $1 AND c.id = b.channel_id AND c.server_id = $2",
            "DELETE FROM daily_messages WHERE author_id = $1 AND server_id = $2",
            // Other people's messages with one still list a file, which has its name.
            "UPDATE files SET name = 'GIF.gif' WHERE gif_id IN (
                 SELECT id FROM gifs WHERE added_by = $1 AND server_id = $2)",
            "DELETE FROM gifs WHERE added_by = $1 AND server_id = $2",
            // The tasks stay, for whoever has them.
            "UPDATE tasks SET version = version + 1, title = '', title_by = NULL,
                 is_copied = false
             WHERE title_by = $1 AND server_id = $2",
            // So do game clubs, for whoever plays along.
            "UPDATE clubs c SET version = version + 1,
                 title = CASE WHEN title_by = $1 THEN '' ELSE title END,
                 title_by = nullif(title_by, $1)
             WHERE server_id = $2 AND (title_by = $1 OR EXISTS (
                 SELECT FROM club_parts p WHERE p.club_id = c.id AND p.name_by = $1))",
            "UPDATE club_parts p SET name = '', name_by = NULL FROM clubs c
             WHERE p.name_by = $1 AND c.id = p.club_id AND c.server_id = $2",
            // The entry stays, so that the timeline shows that something was there.
            "UPDATE incident_entries e SET words = '' FROM incidents i
             WHERE e.added_by = $1 AND e.words <> '' AND i.id = e.incident_id
                 AND i.server_id = $2",
            // So do the decisions, for everyone else.
            "UPDATE decisions d SET line = '', is_copied = false, marked_by = NULL
             FROM channels c
             WHERE d.marked_by = $1 AND c.id = d.channel_id AND c.server_id = $2",
            // And what others share the costs of. `members::remove_member` did the rest.
            "UPDATE cost_lists SET name = '', name_by = NULL
             WHERE name_by = $1 AND server_id = $2",
            "UPDATE cost_entries e SET version = version + 1, what = '', written_by = NULL
             FROM cost_lists l
             WHERE e.written_by = $1 AND l.id = e.list_id AND l.server_id = $2",
        ] {
            sqlx::query(query).bind(user_id).bind(server_id).execute(&mut *tx).await?;
        }
        clubs::tidy(&mut tx, server_id).await?;
        game_votes::forget_votes(&mut tx, server_id, user_id).await?;
        boards::erase(&mut tx, server_id, user_id).await?;
        shelf::erase(&mut tx, server_id, user_id).await?;
        events::emit(&mut tx, server_id, Event::AccountDeleted).await?;
    }
    tx.commit().await?;
    Ok(is_done)
}
