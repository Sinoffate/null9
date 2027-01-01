//! Places in the line for messages whose contents go directly from device to device. This
//! server only knows the size and the hash of such a message, until its sender brings the
//! contents after all, for a device that they did not reach.

use axum::{body::Bytes, http::StatusCode};
use sha2::{Digest, Sha256};
use sqlx::{PgConnection, PgPool};
use uuid::Uuid;

use super::{Locked, NOT_REACHABLE, News, STALE, State, files, group, lock, news, people, upkeep};
use crate::{
    auth::Caller,
    error::{Error, Result, invalid},
    extract::Path,
};

/// Which places to end.
#[derive(Clone, Copy, PartialEq)]
pub enum Which {
    /// Those whose contents should have reached everyone long ago.
    Old,
    All,
}

#[derive(sqlx::FromRow)]
struct Empty {
    number: i64,
    session_id: Option<Uuid>,
    nonce: Option<Uuid>,
    file_ids: Vec<Uuid>,
}

/// Ends places that are still empty, so that nobody waits for them. Their numbers stay. The
/// conversation has to be locked.
pub async fn end(db: &mut PgConnection, id: Uuid, which: Which) -> Result<()> {
    let ended: Vec<Empty> = sqlx::query_as(
        "SELECT number, session_id, nonce, file_ids FROM direct_entries
         WHERE conversation_id = $1 AND kind = 'message' AND data IS NULL
             AND ($2 OR sent_at < now() - interval '30 seconds')
         ORDER BY number",
    )
    .bind(id)
    .bind(which == Which::All)
    .fetch_all(&mut *db)
    .await?;
    for Empty { number, session_id, nonce, file_ids } in ended {
        // Read here, because ending the one before it may have changed that.
        let before: Option<i64> = sqlx::query_scalar(
            "UPDATE direct_entries SET kind = 'ended', sha256 = NULL, size = NULL, file_ids = '{}'
             WHERE conversation_id = $1 AND number = $2 RETURNING message_before",
        )
        .bind(id)
        .bind(number)
        .fetch_one(&mut *db)
        .await?;
        // Its message no longer counts as unread, also once a later one has ended.
        for query in [
            "UPDATE conversations SET last_message = $3 WHERE id = $1 AND last_message = $2",
            "UPDATE direct_entries SET message_before = $3
             WHERE conversation_id = $1 AND message_before = $2",
        ] {
            sqlx::query(query)
                .bind(id)
                .bind(number)
                .bind(before.unwrap_or(0))
                .execute(&mut *db)
                .await?;
        }
        // The app may use the same nonce when it sends the message again.
        sqlx::query("DELETE FROM direct_nonces WHERE session_id = $1 AND nonce = $2")
            .bind(session_id)
            .bind(nonce)
            .execute(&mut *db)
            .await?;
        files::detach(db, &file_ids).await?;
        news::tell_all(db, id, News::Entry { conversation_id: id, number }).await?;
    }
    Ok(())
}

/// Ends old places in conversations in which nothing else happens.
pub async fn end_old(db: &PgPool) -> Result<()> {
    let conversations: Vec<Uuid> = sqlx::query_scalar(
        "SELECT DISTINCT conversation_id FROM direct_entries
         WHERE kind = 'message' AND data IS NULL AND sent_at < now() - interval '30 seconds'",
    )
    .fetch_all(db)
    .await?;
    for id in conversations {
        if let Err(error) = end_one(db, id).await {
            // One that keeps failing must not hold up the others.
            tracing::warn!(?error, "could not end a place in a conversation, trying again");
        }
    }
    Ok(())
}

async fn end_one(db: &PgPool, id: Uuid) -> Result<()> {
    let mut tx = db.begin().await?;
    lock(&mut tx, id).await?;
    end(&mut tx, id, Which::Old).await?;
    tx.commit().await?;
    Ok(())
}

#[derive(sqlx::FromRow)]
struct Place {
    kind: String,
    session_id: Option<Uuid>,
    group_id: Uuid,
    epoch: i64,
    is_empty: bool,
    sha256: Option<Vec<u8>>,
    size: Option<i64>,
}

/// Takes the contents for a place, because a device did not get them directly.
pub async fn fill(
    app: State,
    caller: Caller,
    Path((id, number)): Path<(Uuid, i64)>,
    contents: Bytes,
) -> Result<StatusCode> {
    let server = super::server_key(&app)?;
    let mut tx = app.db.begin().await?;
    Locked::open(&mut tx, caller, id).await?;
    let place: Option<Place> = sqlx::query_as(
        "SELECT kind, session_id, group_id, epoch, data IS NULL AS is_empty, sha256, size
         FROM direct_entries WHERE conversation_id = $1 AND number = $2",
    )
    .bind(id)
    .bind(number)
    .fetch_optional(&mut *tx)
    .await?;
    let Some(place) = place else {
        // Every device has it, unless it ended first: that forgets the nonce.
        let is_done: bool = sqlx::query_scalar(
            "SELECT EXISTS (SELECT FROM direct_nonces
                 WHERE session_id = $1 AND conversation_id = $2 AND number = $3)",
        )
        .bind(caller.session_id)
        .bind(id)
        .bind(number)
        .fetch_one(&mut *tx)
        .await?;
        return if is_done { Ok(StatusCode::NO_CONTENT) } else { Err(STALE) };
    };
    if place.session_id != Some(caller.session_id) {
        return Err(Error::Forbidden("Only the device that sent it can do that."));
    }
    if place.kind == "ended" {
        return Err(STALE);
    }
    let (Some(sha256), Some(size)) = (place.sha256, place.size) else {
        return invalid("That entry has its contents already.");
    };
    if contents.len() as i64 != size || Sha256::digest(&contents)[..] != sha256[..] {
        return invalid("Those are not the contents that this place is for.");
    }
    if !place.is_empty {
        // The app did not hear that it had worked, so it tried again.
        return Ok(StatusCode::NO_CONTENT);
    }
    if people::is_closed(&mut tx, id).await? {
        return Err(NOT_REACHABLE);
    }
    group::check_message(place.group_id, place.epoch as u64, &contents)?;
    sqlx::query("UPDATE direct_entries SET data = $3 WHERE conversation_id = $1 AND number = $2")
        .bind(id)
        .bind(number)
        .bind(&contents[..])
        .execute(&mut *tx)
        .await?;
    news::tell_all(&mut tx, id, News::Entry { conversation_id: id, number }).await?;
    upkeep::make_room(&mut tx, server, id, number).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}
