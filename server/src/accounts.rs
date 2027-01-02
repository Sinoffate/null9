use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgExecutor, PgPool};
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    auth::{self, Caller, ClientAddress},
    challenges::Purpose,
    error::{Error, Result, is_duplicate},
    events,
    extract::{Json, Path},
    invites, lockdown,
    looks::{Frame, NameEffect},
    own_login::ties,
    stand_ins,
    statuses::Status,
    text,
    two_factor::{self, Proof, Step},
};

type State = axum::extract::State<App>;

#[derive(Serialize, sqlx::FromRow)]
pub struct Account {
    pub id: Uuid,
    pub username: String,
    pub display_name: String,
    /// May create servers on this installation.
    pub is_admin: bool,
    /// What the person says about themselves.
    pub about: String,
    pub picture: Option<Uuid>,
    pub name_effect: Option<NameEffect>,
    pub frame: Option<Frame>,
    pub banner: Option<Uuid>,
    pub join_sound: Option<Uuid>,
    pub status: Option<sqlx::types::Json<Status>>,
    /// Whether they let others compare their games. Only they are told.
    pub shares_games: bool,
    /// Always true. An older server says nothing, and would take no notice of `move_in`.
    pub moves_in: bool,
    /// The same for groups in groups.
    pub moves_in_inner_groups: bool,
    /// The same for the ready-made channels and roles of the app.
    pub moves_in_ready_made: bool,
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
    /// As for `/invites/accept`.
    #[serde(default)]
    knows_checks: bool,
    #[serde(default)]
    device_name: String,
}

#[derive(Deserialize)]
pub struct SignIn {
    username: String,
    password: String,
    #[serde(flatten)]
    proof: Proof,
    #[serde(default)]
    device_name: String,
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
    /// Whether its app ever said that someone uses it. An older one can't.
    says_here: bool,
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
        about: String::new(),
        picture: None,
        name_effect: None,
        frame: None,
        banner: None,
        join_sound: None,
        status: None,
        shares_games: false,
        moves_in: true,
        moves_in_inner_groups: true,
        moves_in_ready_made: true,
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
    // Refuse a bad invite before doing the slow password hash. `redeem` checks it all again.
    {
        let mut db = app.db.acquire().await?;
        let server_id = invites::check(&mut db, &body.invite).await?;
        lockdown::require_open(&mut db, server_id).await?;
    }
    let password_hash = auth::hash_password(&app, body.password).await?;

    let mut tx = app.db.begin().await?;
    let account = insert(&mut tx, &username, &display_name, &password_hash, false).await?;
    invites::redeem(&mut tx, &body.invite, account.id, body.knows_checks).await?;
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

    let mut tx = app.db.begin().await?;
    // The password may have been changed while we were checking the old one.
    let unchanged: Option<bool> =
        sqlx::query_scalar("SELECT true FROM users WHERE id = $1 AND password_hash = $2 FOR SHARE")
            .bind(id)
            .bind(stored)
            .fetch_optional(&mut *tx)
            .await?;
    unchanged.ok_or(WRONG)?;
    if two_factor::is_on(&mut tx, id).await? {
        let Some(step) = Step::read(body.proof) else {
            app.limits.sign_in_succeeded(address, &username);
            return Err(two_factor::needed(&app, &mut tx, id, Purpose::SignIn).await?);
        };
        two_factor::check(&app, &mut tx, id, Purpose::SignIn, step).await?;
    }
    app.limits.sign_in_succeeded(address, &username);
    let account = load(&mut tx, id).await?;
    let token = auth::start_session(&mut tx, id, &device_name).await?;
    tx.commit().await?;
    stand_ins::owner_is_here(&app.db, id).await?;
    Ok(Json(SignedIn { account, token }))
}

pub async fn sign_out(app: State, caller: Caller) -> Result<StatusCode> {
    end_session(&app, caller.user_id, caller.session_id).await
}

pub async fn me(app: State, caller: Caller) -> Result<Json<Account>> {
    Ok(Json(load(&mut *app.db.acquire().await?, caller.user_id).await?))
}

pub async fn load(db: &mut PgConnection, user_id: Uuid) -> Result<Account> {
    let account = sqlx::query_as(
        "SELECT u.id, u.username, u.display_name, u.is_admin, u.about, p.id AS picture,
             u.name_effect, u.frame, b.id AS banner, s.id AS join_sound, st.status,
             TRUE AS moves_in, TRUE AS moves_in_inner_groups,
             TRUE AS moves_in_ready_made,
             EXISTS (SELECT FROM shared_games g WHERE g.user_id = u.id) AS shares_games
         FROM users u LEFT JOIN pictures p ON p.user_id = u.id
         LEFT JOIN shown_statuses st ON st.user_id = u.id
         LEFT JOIN banners b ON b.user_id = u.id
         LEFT JOIN join_sounds s ON s.user_id = u.id WHERE u.id = $1",
    )
    .bind(user_id)
    .fetch_one(db)
    .await?;
    Ok(account)
}

pub const NOT_ADMIN: Error = Error::Forbidden("Only the people who run this server can do this.");

/// Whether this person runs the installation.
pub async fn is_admin(db: impl PgExecutor<'_>, user_id: Uuid) -> Result<bool> {
    let query = "SELECT is_admin FROM users WHERE id = $1";
    Ok(sqlx::query_scalar(query).bind(user_id).fetch_one(db).await?)
}

pub async fn require_admin(db: &PgPool, user_id: Uuid) -> Result<()> {
    if is_admin(db, user_id).await? { Ok(()) } else { Err(NOT_ADMIN) }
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
    if stored.is_empty() {
        return Err(Error::Conflict(
            "This account has no password. It is tied to a login service.",
        ));
    }
    if !auth::verify_password(&app, body.current, Some(stored.clone())).await? {
        return Err(Error::Forbidden("The current password is wrong."));
    }
    stand_ins::owner_is_here(&app.db, caller.user_id).await?;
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

/// Sets a new password from the command line and signs out every device. Returns whose it is,
/// and whether the account was tied to a login service until now.
pub async fn reset_password(
    db: &sqlx::PgPool,
    username: &str,
    password_hash: &str,
) -> Result<(Uuid, bool)> {
    let mut tx = db.begin().await?;
    let id: Uuid =
        sqlx::query_scalar("UPDATE users SET password_hash = $2 WHERE username = $1 RETURNING id")
            .bind(username)
            .bind(password_hash)
            .fetch_one(&mut *tx)
            .await?;
    let was_tied = ties::untie(&mut tx, id).await?;
    // A code for tying the account must not get anyone in past the new password.
    ties::forget_code(&mut tx, id).await?;
    sqlx::query("DELETE FROM sessions WHERE user_id = $1").bind(id).execute(&mut *tx).await?;
    events::wake_user(&mut tx, id).await?;
    tx.commit().await?;
    Ok((id, was_tied))
}

pub async fn sessions(app: State, caller: Caller) -> Result<Json<Vec<Session>>> {
    let sessions = sqlx::query_as(
        "SELECT id, device_name, created_at, last_used_at, id = $2 AS current, says_here
         FROM sessions WHERE user_id = $1 AND lasts_until > now() ORDER BY last_used_at DESC",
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
