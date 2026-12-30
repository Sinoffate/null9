//! The sound that someone chose for joining a call. Apps load it and play it themselves, so
//! nothing here touches a call.

use axum::{
    extract::Request,
    http::StatusCode,
    response::{IntoResponse, Response},
};
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    accounts::{self, Account},
    auth::Caller,
    error::{Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    files,
    log::Entry,
    overrides,
    permissions::Permissions,
    profiles::{Change, receive},
};

type State = axum::extract::State<App>;

/// 10 seconds of one channel, with 48,000 samples a second of 2 bytes each.
const LARGEST: usize = 10 * 48_000 * 2;

/// Takes the bare samples, so there is no file format to get wrong. Any even number of bytes
/// is a sound.
pub async fn set(app: State, caller: Caller, request: Request) -> Result<Json<Account>> {
    let samples = receive(&app, caller, request, "join sound", LARGEST).await?;
    if samples.is_empty() || samples.len() % 2 != 0 {
        return invalid("That is not a sound this server accepts.");
    }
    let mut change = Change::start(&app, caller.user_id).await?;
    sqlx::query(
        "INSERT INTO join_sounds (id, user_id, samples) VALUES ($1, $2, $3)
         ON CONFLICT (user_id) DO UPDATE SET id = excluded.id, samples = excluded.samples",
    )
    .bind(Uuid::now_v7())
    .bind(caller.user_id)
    .bind(&samples[..])
    .execute(&mut *change.tx)
    .await?;
    let account = accounts::load(&mut change.tx, caller.user_id).await?;
    change.save().await?;
    Ok(Json(account))
}

/// Also succeeds without a sound, so that an app can safely try again.
pub async fn remove(app: State, caller: Caller) -> Result<Json<Account>> {
    let mut change = Change::start(&app, caller.user_id).await?;
    let removed = sqlx::query("DELETE FROM join_sounds WHERE user_id = $1")
        .bind(caller.user_id)
        .execute(&mut *change.tx)
        .await?;
    let account = accounts::load(&mut change.tx, caller.user_id).await?;
    if removed.rows_affected() > 0 {
        change.save().await?;
    }
    Ok(Json(account))
}

/// Only for people who share a server with them where they may use one and no moderator turned it
/// off.
pub async fn show(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Response> {
    let samples: Vec<u8> = sqlx::query_scalar(
        "SELECT s.samples FROM join_sounds s
         WHERE s.id = $1 AND (s.user_id = $2 OR EXISTS (
             SELECT FROM members a JOIN members b USING (server_id)
             WHERE a.user_id = s.user_id AND b.user_id = $2 AND NOT a.join_sound_off
                 AND may_use_join_sound(a)))",
    )
    .bind(id)
    .bind(caller.user_id)
    .fetch_one(&app.db)
    .await?;
    let mut response = samples.into_response();
    files::only_save(response.headers_mut());
    Ok(response)
}

pub async fn turn_off(app: State, caller: Caller, path: Path<(Uuid, Uuid)>) -> Result<StatusCode> {
    switch(app, caller, path, true).await
}

pub async fn allow(app: State, caller: Caller, path: Path<(Uuid, Uuid)>) -> Result<StatusCode> {
    switch(app, caller, path, false).await
}

/// Holds for whatever sound they choose next too, or they could just choose another one.
async fn switch(
    app: State,
    caller: Caller,
    Path((server_id, user_id)): Path<(Uuid, Uuid)>,
    is_off: bool,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    access.require(Permissions::TURN_OFF_JOIN_SOUNDS)?;
    access.require_above_member(&mut tx, user_id).await?;
    Access::load(&mut tx, server_id, user_id).await?;
    let changed = sqlx::query(
        "UPDATE members SET join_sound_off = $3
         WHERE server_id = $1 AND user_id = $2 AND join_sound_off <> $3",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(is_off)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() > 0 {
        let action = if is_off { "join_sound_turned_off" } else { "join_sound_allowed" };
        Entry::new(action).person(user_id).add(&mut tx, &access).await?;
        events::emit(&mut tx, server_id, Event::MemberUpdated(user_id)).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}
