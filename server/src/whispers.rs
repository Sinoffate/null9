//! Whose whispers each person accepts, and whom they have blocked: for whispers, pokes and
//! private messages alike. The whispers themselves are in `keys`.

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    auth::Caller,
    deletion,
    direct::{self, News},
    error::{Error, Result},
    events::{self, Personal},
    extract::{Json, Path},
    friends,
};

type State = axum::extract::State<App>;

#[derive(Serialize)]
pub struct Settings {
    on: bool,
    blocked: Vec<Uuid>,
}

#[derive(Deserialize)]
pub struct Set {
    on: bool,
}

pub async fn get(app: State, caller: Caller) -> Result<Json<Settings>> {
    let (on, blocked) = sqlx::query_as(
        "SELECT accepts_whispers, ARRAY(SELECT blocked_id FROM whisper_blocks
             WHERE user_id = users.id ORDER BY blocked_id)
         FROM users WHERE id = $1",
    )
    .bind(caller.user_id)
    .fetch_one(&app.db)
    .await?;
    Ok(Json(Settings { on, blocked }))
}

pub async fn set(app: State, caller: Caller, Json(body): Json<Set>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    sqlx::query("UPDATE users SET accepts_whispers = $2 WHERE id = $1")
        .bind(caller.user_id)
        .bind(body.on)
        .execute(&mut *tx)
        .await?;
    tell(&mut tx, caller).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Everyone that the caller has blocked.
#[derive(Serialize)]
pub struct Blocks {
    blocked: Vec<Uuid>,
}

pub async fn blocks(app: State, caller: Caller) -> Result<Json<Blocks>> {
    let blocked = sqlx::query_scalar(
        "SELECT blocked_id FROM whisper_blocks WHERE user_id = $1 ORDER BY blocked_id",
    )
    .bind(caller.user_id)
    .fetch_all(&app.db)
    .await?;
    Ok(Json(Blocks { blocked }))
}

/// The other person is not told. It works for anyone, so that it still holds when the two
/// meet in another server. An id that is not in use gets the same answer: otherwise someone who
/// can't write to a person could find out that the account is gone, or that it is not.
pub async fn block(app: State, caller: Caller, Path(user_id): Path<Uuid>) -> Result<StatusCode> {
    if user_id == caller.user_id {
        return Err(Error::Invalid("You can't block yourself.".into()));
    }
    let mut tx = app.db.begin().await?;
    friends::lock(&mut tx, caller.user_id, user_id).await?;
    deletion::hold_off(&mut tx, caller.user_id).await?;
    sqlx::query(
        "INSERT INTO whisper_blocks (user_id, blocked_id)
         SELECT $1, id FROM users WHERE id = $2 AND NOT being_deleted FOR KEY SHARE
         ON CONFLICT DO NOTHING",
    )
    .bind(caller.user_id)
    .bind(user_id)
    .execute(&mut *tx)
    .await?;
    // The same for an id that is not in use, or the answer would tell.
    friends::end(&mut tx, caller.user_id, user_id).await?;
    tell_of_blocks(&mut tx, caller).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn unblock(app: State, caller: Caller, Path(user_id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    sqlx::query("DELETE FROM whisper_blocks WHERE user_id = $1 AND blocked_id = $2")
        .bind(caller.user_id)
        .bind(user_id)
        .execute(&mut *tx)
        .await?;
    tell_of_blocks(&mut tx, caller).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

async fn tell(db: &mut PgConnection, caller: Caller) -> Result<()> {
    events::tell_person(db, caller.user_id, Personal::WhispersChanged).await
}

/// Also says so in the way that apps from before the one list know.
async fn tell_of_blocks(db: &mut PgConnection, caller: Caller) -> Result<()> {
    tell(db, caller).await?;
    direct::tell(db, caller.user_id, News::Blocks).await
}
