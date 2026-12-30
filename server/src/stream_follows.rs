//! Who wants to hear when someone starts to stream. It gives nobody new access, and the person
//! who is followed is never told of it.

use axum::http::StatusCode;
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    deletion,
    error::{Error, Result, invalid},
    events::{self, Personal},
    extract::Path,
    notifications::{self, Level},
};

type State = axum::extract::State<App>;

const MOST: i64 = 1000;

/// A stream that has just started.
pub struct Started {
    pub streamer: Uuid,
    pub server_id: Uuid,
    pub channel_id: Uuid,
    pub message_id: Uuid,
}

pub async fn add(app: State, caller: Caller, Path(user_id): Path<Uuid>) -> Result<StatusCode> {
    let me = caller.user_id;
    if user_id == me {
        return invalid("You can't follow yourself.");
    }
    app.limits.friend_change(me)?;
    let mut tx = app.db.begin().await?;
    deletion::hold_off(&mut tx, me).await?;
    // Finds nobody, and so fails with "not found", for an account that is gone or that
    // shares no server with the caller.
    sqlx::query_scalar::<_, i32>(
        "SELECT 1 FROM users WHERE id = $1 AND NOT being_deleted AND EXISTS (
             SELECT FROM members a JOIN members b USING (server_id)
             WHERE a.user_id = $1 AND b.user_id = $2)
         FOR KEY SHARE",
    )
    .bind(user_id)
    .bind(me)
    .fetch_one(&mut *tx)
    .await?;
    // It says nothing about a block, because nobody is told that they are blocked.
    let added = sqlx::query(
        "INSERT INTO stream_follows (follower_id, followed_id) VALUES ($1, $2)
         ON CONFLICT DO NOTHING",
    )
    .bind(me)
    .bind(user_id)
    .execute(&mut *tx)
    .await?;
    if added.rows_affected() == 0 {
        return Ok(StatusCode::NO_CONTENT);
    }
    let count: i64 =
        sqlx::query_scalar("SELECT count(*) FROM stream_follows WHERE follower_id = $1")
            .bind(me)
            .fetch_one(&mut *tx)
            .await?;
    if count > MOST {
        return Err(Error::Conflict("You follow as many people as this server allows."));
    }
    events::tell_person(&mut tx, me, Personal::NotificationsChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Works for anyone, so that it can always be undone.
pub async fn remove(app: State, caller: Caller, Path(user_id): Path<Uuid>) -> Result<StatusCode> {
    app.limits.friend_change(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let removed =
        sqlx::query("DELETE FROM stream_follows WHERE follower_id = $1 AND followed_id = $2")
            .bind(caller.user_id)
            .bind(user_id)
            .execute(&mut *tx)
            .await?;
    if removed.rows_affected() > 0 {
        events::tell_person(&mut tx, caller.user_id, Personal::NotificationsChanged).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Everyone whom this person follows.
pub async fn of(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<Uuid>> {
    let query = "SELECT followed_id FROM stream_follows WHERE follower_id = $1 ORDER BY 1";
    Ok(sqlx::query_scalar(query).bind(user_id).fetch_all(db).await?)
}

/// Tells followers in the background, so that nobody waits for it and no fault stops a stream.
pub fn tell(app: &App, stream: Started) {
    let app = app.clone();
    tokio::spawn(async move {
        if let Err(error) = tell_all(&app, &stream).await {
            tracing::warn!(?error, "could not tell followers about a stream");
        }
    });
}

async fn tell_all(app: &App, stream: &Started) -> Result<()> {
    let mut tx = app.db.begin().await?;
    let followers: Vec<Uuid> = sqlx::query_scalar(
        "SELECT follower_id FROM stream_follows WHERE followed_id = $1
             AND (told_at IS NULL OR told_at <= now() - interval '10 minutes')",
    )
    .bind(stream.streamer)
    .fetch_all(&mut *tx)
    .await?;
    if followers.is_empty() {
        return Ok(());
    }
    let mut wanting = Vec::new();
    for (id, access) in Access::find_all(&mut tx, stream.server_id, &followers).await? {
        if !access.can_view(stream.channel_id) {
            continue;
        }
        let settings = notifications::load(&mut tx, id).await?;
        let level = settings.level(stream.server_id, stream.channel_id);
        if !settings.silences() && level != Level::Nothing {
            wanting.push(id);
        }
    }
    // The time is checked again, for two streams that start at the same moment.
    let told: Vec<Uuid> = sqlx::query_scalar(
        "UPDATE stream_follows f SET told_at = now(), told_of = $2
         WHERE followed_id = $1 AND follower_id = ANY($3)
             AND (told_at IS NULL OR told_at <= now() - interval '10 minutes')
             AND NOT EXISTS (SELECT FROM whisper_blocks b
                 WHERE (b.user_id, b.blocked_id) = (f.follower_id, f.followed_id)
                     OR (b.user_id, b.blocked_id) = (f.followed_id, f.follower_id))
             AND EXISTS (SELECT FROM streams WHERE message_id = $2 AND ended_at IS NULL)
         RETURNING follower_id",
    )
    .bind(stream.streamer)
    .bind(stream.message_id)
    .bind(wanting)
    .fetch_all(&mut *tx)
    .await?;
    let &Started { server_id, channel_id, message_id, .. } = stream;
    for follower in told {
        let news = Personal::StreamStarted { server_id, channel_id, message_id };
        events::tell_person(&mut tx, follower, news).await?;
    }
    tx.commit().await?;
    Ok(())
}
