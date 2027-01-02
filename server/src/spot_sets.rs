//! Sets of spots that people saved for a game, so that nobody types them twice. Everyone who may
//! ask for players in the server sees, saves and deletes them.

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::types::Json as Stored;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events,
    extract::{Json, Path},
    players,
    spots::{self, Wanted},
    text,
};

type State = axum::extract::State<App>;

const NAME_CHARS: usize = 30;
const MOST_FOR_A_GAME: i64 = 5;
/// Those of one server.
const MOST: i64 = 500;

#[derive(Serialize, sqlx::FromRow)]
pub struct Set {
    id: Uuid,
    game: String,
    name: String,
    spots: Stored<Vec<Wanted>>,
}

#[derive(Deserialize)]
pub struct Save {
    game: String,
    name: String,
    spots: Vec<Wanted>,
}

pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Vec<Set>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    players::require_asking(&app, &mut db, &access).await?;
    let sets = sqlx::query_as(
        "SELECT id, game, name, spots FROM spot_sets WHERE server_id = $1
         ORDER BY lower(game), lower(name)",
    )
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(sets))
}

/// Saves one, or replaces the one with the same name for the same game.
pub async fn save(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Save>,
) -> Result<(StatusCode, Json<Set>)> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    Access::load(&mut tx, server_id, caller.user_id).await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    players::require_asking(&app, &mut tx, &access).await?;
    let game = text::name("The game", &body.game, players::GAME_CHARS)?;
    let name = text::name("The name", &body.name, NAME_CHARS)?;
    let spots = spots::checked(body.spots)?;
    if spots.is_empty() {
        return invalid("Add a spot first.");
    }
    let (all, for_game, is_there): (i64, i64, bool) = sqlx::query_as(
        "SELECT count(*), count(*) FILTER (WHERE lower(game) = lower($2)),
             coalesce(bool_or(lower(game) = lower($2) AND lower(name) = lower($3)), false)
         FROM spot_sets WHERE server_id = $1",
    )
    .bind(server_id)
    .bind(&game)
    .bind(&name)
    .fetch_one(&mut *tx)
    .await?;
    if !is_there && for_game >= MOST_FOR_A_GAME {
        return Err(Error::Conflict("There are 5 sets for this game. Delete one first."));
    }
    if !is_there && all >= MOST {
        return Err(Error::Conflict("This server has too many saved sets."));
    }
    let saved = sqlx::query_as(
        "INSERT INTO spot_sets (id, server_id, game, name, spots, made_by)
         VALUES ($1, $2, $3, $4, $5, $6)
         ON CONFLICT (server_id, lower(game), lower(name)) DO UPDATE SET game = excluded.game,
             name = excluded.name, spots = excluded.spots, made_by = excluded.made_by
         RETURNING id, game, name, spots",
    )
    .bind(Uuid::now_v7())
    .bind(server_id)
    .bind(game)
    .bind(name)
    .bind(Stored(spots))
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok((if is_there { StatusCode::OK } else { StatusCode::CREATED }, Json(saved)))
}

pub async fn delete(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let server_id: Uuid = sqlx::query_scalar("SELECT server_id FROM spot_sets WHERE id = $1")
        .bind(id)
        .fetch_one(&mut *tx)
        .await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    players::require_asking(&app, &mut tx, &access).await?;
    sqlx::query("DELETE FROM spot_sets WHERE id = $1").bind(id).execute(&mut *tx).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}
