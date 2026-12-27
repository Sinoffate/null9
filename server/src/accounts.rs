use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    auth::{self, Caller, ClientAddress},
    error::{Error, Result, is_duplicate},
    events::{self, Event},
    extract::{Json, Path},
    invites, members, text,
};

type State = axum::extract::State<App>;

#[derive(Serialize, sqlx::FromRow)]
pub struct Account {
    pub id: Uuid,
    pub username: String,
    pub display_name: String,
    /// May create servers on this installation.
    pub is_admin: bool,
}

#[derive(Serialize)]
pub struct SignedIn {
    pub account: Account,
    pub token: String,
}

#[derive(Deserialize)]
pub struct Register {
    invite: String,
    username: String,
    password: String,
    display_name: Option<String>,
    #[serde(default)]
    device_name: String,
}

#[derive(Deserialize)]
pub struct SignIn {
    username: String,
    password: String,
    #[serde(default)]
    device_name: String,
}

#[derive(Deserialize)]
pub struct UpdateAccount {
    display_name: String,
}

#[derive(Deserialize)]
pub struct ChangePassword {
    current: String,
    new: String,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Session {
    id: Uuid,
    device_name: String,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339")]
    last_used_at: OffsetDateTime,
    current: bool,
}

pub async fn insert(
    db: &mut PgConnection,
    username: &str,
    display_name: &str,
    password_hash: &str,
    is_admin: bool,
) -> Result<Account> {
    let account = Account {
        id: Uuid::now_v7(),
        username: username.to_owned(),
        display_name: display_name.to_owned(),
        is_admin,
    };
    let inserted = sqlx::query(
        "INSERT INTO users (id, username, display_name, password_hash, is_admin)
         VALUES ($1, $2, $3, $4, $5)",
    )
    .bind(account.id)
    .bind(username)
    .bind(display_name)
    .bind(password_hash)
    .bind(is_admin)
    .execute(db)
    .await;
    match inserted {
        Err(e) if is_duplicate(&e) => Err(Error::Conflict("That username is taken.")),
        Err(e) => Err(e.into()),
        Ok(_) => Ok(account),
    }
}

/// New people need an invite to a server, so that strangers cannot sign up.
pub async fn register(
    app: State,
    ClientAddress(address): ClientAddress,
    Json(body): Json<Register>,
) -> Result<(StatusCode, Json<SignedIn>)> {
    app.limits.register(address)?;
    let username = text::username(&body.username)?;
    let display_name =
        text::name("The display name", body.display_name.as_deref().unwrap_or(&username), 40)?;
    let device_name = text::line("The device name", &body.device_name, 60)?;
    text::password(&body.password)?;
    // Refuse a bad invite before doing the slow password hash.
    invites::check(&mut *app.db.acquire().await?, &body.invite).await?;
    let password_hash = auth::hash_password(&app, body.password).await?;

    let mut tx = app.db.begin().await?;
    let account = insert(&mut tx, &username, &display_name, &password_hash, false).await?;
    invites::redeem(&mut tx, &body.invite, account.id).await?;
    let token = auth::start_session(&mut tx, account.id, &device_name).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(SignedIn { account, token })))
}

pub async fn sign_in(
    app: State,
    ClientAddress(address): ClientAddress,
    Json(body): Json<SignIn>,
) -> Result<Json<SignedIn>> {
    const WRONG: Error = Error::Unauthorized("Wrong username or password.");
    // A username that could not exist gets the same answer as a wrong one.
    let username = text::username(&body.username).map_err(|_| WRONG)?;
    let device_name = text::line("The device name", &body.device_name, 60)?;
    app.limits.sign_in(address, &username)?;
    if body.password.len() > 1_000 {
        return Err(WRONG);
    }
    let found: Option<(Uuid, String)> =
        sqlx::query_as("SELECT id, password_hash FROM users WHERE username = $1")
            .bind(&username)
            .fetch_optional(&app.db)
            .await?;
    let (id, stored) = found.unzip();
    let matches = auth::verify_password(&app, body.password, stored.clone()).await?;
    let (Some(id), true) = (id, matches) else { return Err(WRONG) };
    app.limits.sign_in_succeeded(address, &username);

    let mut tx = app.db.begin().await?;
    // The password may have been changed while we were checking the old one.
    let account: Account = sqlx::query_as(
        "SELECT id, username, display_name, is_admin FROM users
         WHERE id = $1 AND password_hash = $2 FOR SHARE",
    )
    .bind(id)
    .bind(stored)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or(WRONG)?;
    let token = auth::start_session(&mut tx, id, &device_name).await?;
    tx.commit().await?;
    Ok(Json(SignedIn { account, token }))
}

pub async fn sign_out(app: State, caller: Caller) -> Result<StatusCode> {
    end_session(&app, caller.user_id, caller.session_id).await
}

pub async fn me(app: State, caller: Caller) -> Result<Json<Account>> {
    let account =
        sqlx::query_as("SELECT id, username, display_name, is_admin FROM users WHERE id = $1")
            .bind(caller.user_id)
            .fetch_one(&app.db)
            .await?;
    Ok(Json(account))
}

pub async fn update_me(
    app: State,
    caller: Caller,
    Json(body): Json<UpdateAccount>,
) -> Result<Json<Account>> {
    let display_name = text::name("The display name", &body.display_name, 40)?;
    app.limits.name_change(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let locked = members::lock_servers_of(&mut tx, caller.user_id).await?;
    let changed = sqlx::query(
        "UPDATE users SET display_name = $2
         WHERE id = $1 AND display_name <> $2 AND NOT being_deleted",
    )
    .bind(caller.user_id)
    .bind(display_name)
    .execute(&mut *tx)
    .await?
    .rows_affected()
        > 0;
    if changed {
        let servers = members::servers_of(&mut tx, caller.user_id).await?;
        if servers.iter().any(|id| !locked.contains(id)) {
            return Err(Error::Conflict("Your account was just changed. Try again."));
        }
        for server_id in servers {
            match events::emit(&mut tx, server_id, Event::MemberUpdated(caller.user_id)).await {
                // It was deleted just now.
                Err(Error::NotFound) => {}
                other => drop(other?),
            }
        }
    }
    let account: Option<Account> = sqlx::query_as(
        "SELECT id, username, display_name, is_admin FROM users
         WHERE id = $1 AND NOT being_deleted",
    )
    .bind(caller.user_id)
    .fetch_optional(&mut *tx)
    .await?;
    let account = account.ok_or(Error::Unauthorized("This account was deleted."))?;
    tx.commit().await?;
    Ok(Json(account))
}

/// Signs out every other device, in case the old password was stolen.
pub async fn change_password(
    app: State,
    caller: Caller,
    Json(body): Json<ChangePassword>,
) -> Result<StatusCode> {
    app.limits.password_change(caller.user_id)?;
    text::password(&body.new)?;
    let stored: String = sqlx::query_scalar("SELECT password_hash FROM users WHERE id = $1")
        .bind(caller.user_id)
        .fetch_one(&app.db)
        .await?;
    if !auth::verify_password(&app, body.current, Some(stored.clone())).await? {
        return Err(Error::Forbidden("The current password is wrong."));
    }
    let new = auth::hash_password(&app, body.new).await?;
    let mut tx = app.db.begin().await?;
    let changed =
        sqlx::query("UPDATE users SET password_hash = $2 WHERE id = $1 AND password_hash = $3")
            .bind(caller.user_id)
            .bind(new)
            .bind(stored)
            .execute(&mut *tx)
            .await?;
    if changed.rows_affected() == 0 {
        return Err(Error::Conflict("The password was just changed somewhere else."));
    }
    sqlx::query("DELETE FROM sessions WHERE user_id = $1 AND id <> $2")
        .bind(caller.user_id)
        .bind(caller.session_id)
        .execute(&mut *tx)
        .await?;
    events::wake_user(&mut tx, caller.user_id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Sets a new password from the command line and signs out every device.
pub async fn reset_password(db: &sqlx::PgPool, username: &str, password_hash: &str) -> Result<()> {
    let mut tx = db.begin().await?;
    let id: Uuid =
        sqlx::query_scalar("UPDATE users SET password_hash = $2 WHERE username = $1 RETURNING id")
            .bind(username)
            .bind(password_hash)
            .fetch_one(&mut *tx)
            .await?;
    sqlx::query("DELETE FROM sessions WHERE user_id = $1").bind(id).execute(&mut *tx).await?;
    events::wake_user(&mut tx, id).await?;
    tx.commit().await?;
    Ok(())
}

pub async fn sessions(app: State, caller: Caller) -> Result<Json<Vec<Session>>> {
    let sessions = sqlx::query_as(
        "SELECT id, device_name, created_at, last_used_at, id = $2 AS current
         FROM sessions WHERE user_id = $1 AND expires_at > now() ORDER BY last_used_at DESC",
    )
    .bind(caller.user_id)
    .bind(caller.session_id)
    .fetch_all(&app.db)
    .await?;
    Ok(Json(sessions))
}

pub async fn delete_session(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
) -> Result<StatusCode> {
    end_session(&app, caller.user_id, id).await
}

async fn end_session(app: &App, user_id: Uuid, session_id: Uuid) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let ended = sqlx::query("DELETE FROM sessions WHERE id = $1 AND user_id = $2")
        .bind(session_id)
        .bind(user_id)
        .execute(&mut *tx)
        .await?;
    if ended.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    events::wake_user(&mut tx, user_id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}
