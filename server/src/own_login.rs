//! Signing in with the login service of whoever runs this server. `docs/own-login.md` has the
//! design, and why each step is there.
//!
//! The browser takes a ticket to the app on the person's own device, and nothing counts before
//! that app hands it in together with a secret that only it has.

use std::{
    collections::HashMap,
    sync::{Mutex, MutexGuard},
    time::Instant,
};

use axum::{
    Form,
    extract::{Query, rejection::FormRejection},
    http::{
        HeaderMap, HeaderValue, StatusCode,
        header::{AUTHORIZATION, COOKIE, LOCATION, REFERRER_POLICY, SET_COOKIE},
    },
    response::{IntoResponse, Response},
};
use base64::{Engine, prelude::BASE64_URL_SAFE_NO_PAD};
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgExecutor};
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    accounts::{self, Account, SignedIn},
    auth::{self, Caller, ClientAddress},
    challenges::Purpose,
    deletion,
    error::{Error, Result, invalid},
    events,
    extract::Json,
    invites, lockdown, setup, stand_ins, text,
    two_factor::{self, Change, Proof, Step},
};

mod attempts;
mod page;
pub mod renewals;
pub mod service;
pub mod test_run;
pub mod ties;

use attempts::{Asked, Attempts, Back, Held};
use service::{Secrets, Service, Settings};

type State = axum::extract::State<App>;

/// So many logout messages are remembered, until each has expired.
const MOST_MESSAGES: usize = 10_000;
/// How much older than the attempt a fresh sign-in may be: 30 seconds for what the login
/// service was asked for, and 30 for clocks that differ.
const FRESH_SECS: i64 = 60;

pub const NOT_ON: Error = Error::Refused(
    StatusCode::NOT_FOUND,
    "no_login_service",
    "This server has no login service of its own.",
);
const NO_ANSWER: Error = Error::Refused(
    StatusCode::SERVICE_UNAVAILABLE,
    "login_service_down",
    "The login service doesn't answer right now. Try again later.",
);
const START_AGAIN: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "sign_in_over",
    "That sign-in is over. Start again in the browser.",
);
const TIED_ALREADY: Error = Error::Conflict("This account is tied to the login service already.");
pub const LAST_HOST: Error = Error::Refused(
    StatusCode::CONFLICT,
    "last_host",
    "This is the last account that can host and has a password of its own. It keeps that, so \
     that someone gets in when the login service is down.",
);

pub struct OwnLogin {
    pub service: Option<Service>,
    attempts: Attempts,
    /// The logout messages that were already taken, and when each expires.
    messages: Mutex<HashMap<String, i64>>,
}

impl OwnLogin {
    pub fn new(settings: Option<Settings>) -> Self {
        Self {
            service: settings.map(Service::new),
            attempts: Attempts::default(),
            messages: Mutex::default(),
        }
    }

    fn messages(&self) -> MutexGuard<'_, HashMap<String, i64>> {
        self.messages.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// False if this message came before, or nobody could remember it.
    fn is_new(&self, id: &str, expires_at: i64) -> bool {
        let now = OffsetDateTime::now_utc().unix_timestamp();
        let mut messages = self.messages();
        // Longer than the leeway for clocks.
        messages.retain(|_, expires_at| *expires_at > now - 120);
        messages.len() < MOST_MESSAGES && messages.insert(id.to_owned(), expires_at).is_none()
    }
}

/// The login service, if there is one that went through the test on the command line.
///
/// Whoever holds a connection already has to hand it over as `db`. If many held one and waited
/// for a second, none would be left.
pub async fn on<'a>(app: &'a App, db: impl PgExecutor<'_>) -> Result<Option<&'a Service>> {
    let Some(service) = &app.own_login.service else { return Ok(None) };
    let query = "SELECT EXISTS (SELECT FROM login_services WHERE issuer = $1 AND client_id = $2)";
    let is_on: bool = sqlx::query_scalar(query)
        .bind(service.settings.issuer())
        .bind(service.settings.client_id())
        .fetch_one(db)
        .await?;
    Ok(is_on.then_some(service))
}

/// What strangers can read about it.
#[derive(Serialize)]
pub struct Shown {
    host: String,
    is_open: bool,
}

pub async fn show_strangers(app: &App) -> Result<Option<Shown>> {
    Ok(on(app, &app.db).await?.map(|service| Shown {
        host: service.settings.host().into(),
        is_open: service.settings.is_open,
    }))
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
enum Way {
    /// The app listens on this port of the person's device.
    Port(u16),
    /// The app's own link on Android.
    Android,
}

/// What someone without an account wants to have. Nothing of it is kept: the app sends it again
/// with the ticket.
#[derive(Deserialize)]
struct Newcomer {
    invite: Option<String>,
    username: String,
    display_name: Option<String>,
    /// As for `/invites/accept`.
    #[serde(default)]
    knows_checks: bool,
}

#[derive(Deserialize)]
pub struct Start {
    /// The SHA-256 hash of a secret that the app keeps.
    secret_hash: String,
    back: Way,
    #[serde(default)]
    device_name: String,
    newcomer: Option<Newcomer>,
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
enum Aim {
    Tie,
    DeleteAccount,
    ChangeSecondStep,
    UpdateServer,
    StartOver,
    /// With the id of that server, as all of the next ones.
    GiveServer(Uuid),
    DeleteServer(Uuid),
    PickStandIn(Uuid),
    AcceptStandIn(Uuid),
    StepIn(Uuid),
    TakeBack(Uuid),
}

impl Aim {
    fn purpose(self, session: Uuid) -> Purpose {
        match self {
            Aim::Tie => Purpose::Tie(session),
            Aim::DeleteAccount => Purpose::Delete(session),
            Aim::ChangeSecondStep => Purpose::Change(session),
            Aim::UpdateServer => Purpose::Update(session),
            Aim::StartOver => Purpose::StartOver(session),
            Aim::GiveServer(server_id) => Purpose::GiveServer { session_id: session, server_id },
            Aim::DeleteServer(server_id) => {
                Purpose::DeleteServer { session_id: session, server_id }
            }
            Aim::PickStandIn(server_id) => Purpose::PickStandIn { session_id: session, server_id },
            Aim::AcceptStandIn(server_id) => {
                Purpose::AcceptStandIn { session_id: session, server_id }
            }
            Aim::StepIn(server_id) => Purpose::StepIn { session_id: session, server_id },
            Aim::TakeBack(server_id) => Purpose::TakeBack { session_id: session, server_id },
        }
    }
}

#[derive(Deserialize)]
pub struct StartSignedIn {
    aim: Aim,
    #[serde(flatten)]
    start: Start,
}

#[derive(Serialize)]
pub struct Started {
    attempt: Uuid,
    /// For the browser of the system.
    url: String,
}

/// What an app hands in after the browser came back to it.
#[derive(Deserialize)]
pub struct HandedIn {
    attempt: Uuid,
    secret: String,
    /// Only the first time.
    ticket: Option<String>,
}

async fn start(
    app: &App,
    service: &Service,
    purpose: Purpose,
    username: Option<String>,
    body: Start,
) -> Result<Json<Started>> {
    let secret_hash = BASE64_URL_SAFE_NO_PAD.decode(&body.secret_hash).ok();
    let secret_hash = secret_hash.and_then(|hash| hash.try_into().ok());
    let secret_hash = secret_hash
        .ok_or_else(|| Error::Invalid("The hash of the secret must be SHA-256.".into()))?;
    let back = match body.back {
        // Below that, programs of the system listen.
        Way::Port(port) if port < 1024 => return invalid("The port must be 1024 or higher."),
        Way::Port(port) => Back::Port(port),
        Way::Android => Back::Android,
    };
    let device_name = device_name(&body.device_name)?;
    let asked = Asked { purpose, username, device_name, back, secret_hash };
    let secrets = Secrets::new();
    let url = service.start(&secrets, is_fresh(purpose)).await.map_err(|problem| {
        tracing::warn!(%problem, "could not start a sign-in at the login service");
        NO_ANSWER
    })?;
    let attempt = app.own_login.attempts.start(asked, secrets, Instant::now());
    let attempt = attempt.ok_or(Error::Unavailable("Too many sign-ins are waiting. Try later."))?;
    Ok(Json(Started { attempt, url: url.into() }))
}

/// A page shows it, so it is shorter there than elsewhere.
fn device_name(name: &str) -> Result<String> {
    let name: String = name.trim().chars().take(40).collect();
    text::line("The device name", &name, 40)
}

/// Whether it stands in for a password.
fn is_fresh(purpose: Purpose) -> bool {
    !matches!(purpose, Purpose::SignIn | Purpose::Tie(_))
}

pub async fn start_sign_in(
    app: State,
    ClientAddress(address): ClientAddress,
    Json(body): Json<Start>,
) -> Result<Json<Started>> {
    app.limits.own_login(address)?;
    let service = on(&app, &app.db).await?.ok_or(NOT_ON)?;
    if setup::has_no_accounts(&app.db).await? {
        return Err(NOT_ON);
    }
    if let Some(newcomer) = &body.newcomer {
        check_newcomer(&app, service, newcomer).await?;
    }
    start(&app, service, Purpose::SignIn, None, body).await
}

const USERNAME_TAKEN: Error =
    Error::Refused(StatusCode::CONFLICT, "username_taken", "That username is taken.");

/// Says before the browser opens what would fail after it. Whether a username is taken is only
/// for someone who may make an account.
async fn check_newcomer(app: &App, service: &Service, newcomer: &Newcomer) -> Result<()> {
    let (username, _) = names(newcomer)?;
    let mut db = app.db.acquire().await?;
    match &newcomer.invite {
        Some(invite) => {
            let server_id = invites::check(&mut db, invite).await?;
            lockdown::require_open(&mut db, server_id).await?;
        }
        None if service.settings.is_open => {}
        None => return Err(NEEDS_INVITE),
    }
    let query = "SELECT EXISTS (SELECT FROM users WHERE username = $1)";
    let is_taken: bool = sqlx::query_scalar(query).bind(username).fetch_one(&mut *db).await?;
    if is_taken { Err(USERNAME_TAKEN) } else { Ok(()) }
}

const NEEDS_INVITE: Error = Error::Forbidden("You need an invite to make an account here.");

fn names(newcomer: &Newcomer) -> Result<(String, String)> {
    let username = text::username(&newcomer.username)?;
    let display_name = newcomer.display_name.as_deref().unwrap_or(&username);
    let display_name = text::name("The display name", display_name, 40)?;
    Ok((username, display_name))
}

pub async fn start_signed_in(
    app: State,
    caller: Caller,
    ClientAddress(address): ClientAddress,
    Json(body): Json<StartSignedIn>,
) -> Result<Json<Started>> {
    app.limits.own_login(address)?;
    let service = on(&app, &app.db).await?.ok_or(NOT_ON)?;
    let purpose = body.aim.purpose(caller.session_id);
    let mut db = app.db.acquire().await?;
    let is_tied = ties::person_of(&mut db, caller.user_id).await?.is_some();
    if matches!(purpose, Purpose::Tie(_)) {
        if is_tied {
            return Err(TIED_ALREADY);
        }
        if ties::is_last_host(&mut db, caller.user_id).await? {
            return Err(LAST_HOST);
        }
    } else if !is_tied {
        return Err(Error::Conflict("This account has a password. Use that."));
    }
    let username = accounts::load(&mut db, caller.user_id).await?.username;
    drop(db);
    start(&app, service, purpose, Some(username), body.start).await
}

#[derive(Deserialize)]
pub struct CameBack {
    state: Option<String>,
    code: Option<String>,
}

/// Where the login service sends the browser.
pub async fn came_back(
    app: State,
    came: std::result::Result<Query<CameBack>, axum::extract::rejection::QueryRejection>,
) -> Response {
    let Ok(Query(CameBack { state: Some(state), code })) = came else { return page::over() };
    let Some(service) = &app.own_login.service else { return page::over() };
    if let Some(found) = app.own_login.attempts.came_back(&state, code.clone(), Instant::now()) {
        return page::ask(&found.asked, &found.value, &service.settings.own_host());
    }
    match test_run::pass_on(&app.db, &state, code).await {
        Ok(true) => page::test_goes_on(),
        Ok(false) => page::over(),
        Err(error) => {
            tracing::warn!(?error, "could not look for a test of the login service");
            page::over()
        }
    }
}

#[derive(Deserialize)]
pub struct Press {
    value: String,
}

/// The button on the page.
pub async fn press(
    app: State,
    headers: HeaderMap,
    body: std::result::Result<Form<Press>, FormRejection>,
) -> Response {
    let Ok(Form(Press { value })) = body else { return page::over() };
    let cookie = cookie(&headers).unwrap_or_default();
    let attempts = &app.own_login.attempts;
    let Some(pressed) = attempts.press(&value, cookie, Instant::now()) else {
        return page::over();
    };
    let ticket = match finish(&app, pressed).await {
        Ok(ticket) => ticket,
        Err(id) => {
            attempts.forget(id);
            None
        }
    };
    let Some(way_on) = ticket.and_then(|way_on| HeaderValue::try_from(way_on).ok()) else {
        return page::over();
    };
    let gone = format!("{}=; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=0", page::COOKIE);
    let mut response = StatusCode::SEE_OTHER.into_response();
    let headers = response.headers_mut();
    headers.insert(LOCATION, way_on);
    headers.insert(REFERRER_POLICY, HeaderValue::from_static("no-referrer"));
    headers.insert(SET_COOKIE, HeaderValue::try_from(gone).expect("made of plain letters"));
    response
}

fn cookie(headers: &HeaderMap) -> Option<&str> {
    let all = headers.get_all(COOKIE).iter().filter_map(|value| value.to_str().ok());
    let mut pairs = all.flat_map(|value| value.split(';')).filter_map(|p| p.trim().split_once('='));
    pairs.find(|(name, _)| *name == page::COOKIE).map(|(_, value)| value)
}

/// Fetches and checks the tokens. Returns the address that takes the ticket to the app, or else
/// which attempt is over.
async fn finish(
    app: &App,
    pressed: attempts::Pressed,
) -> std::result::Result<Option<String>, Uuid> {
    let id = pressed.id;
    let service = app.own_login.service.as_ref().ok_or(id)?;
    let mut sign_in = service.finish(pressed.code, pressed.secrets).await.map_err(|problem| {
        tracing::warn!(%problem, "could not finish a sign-in at the login service");
        id
    })?;
    if is_fresh(pressed.purpose) {
        if !is_recent(sign_in.proved_at, pressed.started_at) {
            tracing::warn!("the login service didn't ask anew who someone is");
            return Err(id);
        }
        // Nothing gets renewed with this one.
        sign_in.renewal = None;
    }
    let ticket = app.own_login.attempts.finish(id, sign_in, Instant::now()).ok_or(id)?;
    Ok(Some(match pressed.back {
        Back::Port(port) => format!("http://127.0.0.1:{port}/?ticket={ticket}"),
        Back::Android => format!("null9://{}/signed-in#{ticket}", service.settings.own_host()),
    }))
}

/// Some login services leave the person signed in and don't ask. Others don't say.
pub fn is_recent(proved_at: Option<i64>, started_at: OffsetDateTime) -> bool {
    proved_at.is_some_and(|at| at >= started_at.unix_timestamp() - FRESH_SECS)
}

fn take(app: &App, handed: HandedIn, purpose: Purpose) -> Result<Held<'_>> {
    let HandedIn { attempt, secret, ticket } = handed;
    let attempts = &app.own_login.attempts;
    attempts.take(attempt, &secret, ticket.as_deref(), purpose, Instant::now()).ok_or(START_AGAIN)
}

#[derive(Deserialize)]
pub struct SignIn {
    #[serde(flatten)]
    handed: HandedIn,
    #[serde(flatten)]
    proof: Proof,
    newcomer: Option<Newcomer>,
    /// From the host, after a change of the login service.
    tie_code: Option<String>,
}

const NO_ACCOUNT: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "no_account",
    "No account here is tied to this login. If you have one, sign in to it with your password \
     and tie it there.",
);
const WRONG_CODE: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "wrong_code",
    "That code is not right, or it doesn't work any more. Ask the person who runs this server.",
);

/// Gives the app its session. If something from the person is missing, the app sends all of it
/// again, without the ticket.
pub async fn sign_in(
    app: State,
    ClientAddress(address): ClientAddress,
    headers: HeaderMap,
    Json(body): Json<SignIn>,
) -> Result<Json<SignedIn>> {
    on(&app, &app.db).await?.ok_or(NOT_ON)?;
    app.limits.own_login_finish(address)?;
    let held = take(&app, body.handed, Purpose::SignIn)?;
    // A paused device proves with this that it is the same one, and goes on.
    let before = headers.get(AUTHORIZATION).and_then(|value| value.to_str().ok());
    let before = before.and_then(|value| value.strip_prefix("Bearer ")).map(auth::hash_token);

    let mut tx = app.db.begin().await?;
    let found = ties::account_of(&mut tx, &held.sign_in().person).await?;
    let account = match (found, body.newcomer, body.tie_code) {
        (Some(_), None, Some(_)) => return Err(ties::HAS_ONE),
        (Some(user_id), ..) => {
            two_factor::hold(&mut tx, user_id).await?;
            // It may have been untied while this waited.
            if ties::account_of(&mut tx, &held.sign_in().person).await? != Some(user_id) {
                return Err(NO_ACCOUNT);
            }
            second_step(&app, &mut tx, user_id, body.proof).await?;
            accounts::load(&mut tx, user_id).await?
        }
        (None, _, Some(code)) => {
            let user_id = ties::owner_of_code(&mut tx, &code).await?.ok_or(WRONG_CODE)?;
            two_factor::hold(&mut tx, user_id).await?;
            if ties::owner_of_code(&mut tx, &code).await? != Some(user_id) {
                return Err(WRONG_CODE);
            }
            second_step(&app, &mut tx, user_id, body.proof).await?;
            ties::tie(&mut tx, user_id, &held.sign_in().person).await?;
            accounts::load(&mut tx, user_id).await?
        }
        (None, Some(newcomer), None) => new_account(&app, &mut tx, newcomer, &held).await?,
        (None, None, None) => return Err(NO_ACCOUNT),
    };
    let (user_id, name) = (account.id, held.device_name.clone());
    let sign_in = held.sign_in();
    let token = ties::start_session(&app, &mut tx, user_id, &name, before, sign_in).await?;
    tx.commit().await?;
    held.use_up();
    app.limits.own_login_finished(address);
    stand_ins::owner_is_here(&app.db, user_id).await?;
    Ok(Json(SignedIn { account, token }))
}

async fn second_step(app: &App, db: &mut PgConnection, user_id: Uuid, proof: Proof) -> Result<()> {
    if !two_factor::is_on(db, user_id).await? {
        return Ok(());
    }
    match Step::read(proof) {
        Some(step) => two_factor::check(app, db, user_id, Purpose::SignIn, step).await,
        None => Err(two_factor::needed(app, db, user_id, Purpose::SignIn).await?),
    }
}

async fn new_account(
    app: &App,
    db: &mut PgConnection,
    newcomer: Newcomer,
    held: &Held<'_>,
) -> Result<Account> {
    let is_open = app.own_login.service.as_ref().is_some_and(|service| service.settings.is_open);
    // The first account is only for whoever has the setup code.
    if setup::has_no_accounts(&mut *db).await? {
        return Err(NOT_ON);
    }
    let (username, display_name) = names(&newcomer)?;
    match &newcomer.invite {
        Some(invite) => {
            invites::check(db, invite).await?;
        }
        None if is_open => {}
        None => return Err(NEEDS_INVITE),
    }
    let account = accounts::insert(db, &username, &display_name, "", false).await;
    let account = account.map_err(|error| match error {
        Error::Conflict(_) => USERNAME_TAKEN,
        other => other,
    })?;
    ties::tie(db, account.id, &held.sign_in().person).await?;
    if let Some(invite) = &newcomer.invite {
        invites::redeem(db, invite, account.id, newcomer.knows_checks).await?;
    }
    Ok(account)
}

#[derive(Deserialize)]
pub struct Tie {
    #[serde(flatten)]
    handed: HandedIn,
    password: String,
    #[serde(flatten)]
    proof: Proof,
}

#[derive(Serialize)]
pub struct NewToken {
    token: String,
}

/// Ties the caller's account. Their password ends, and so do all other sessions.
pub async fn tie(app: State, caller: Caller, Json(body): Json<Tie>) -> Result<Json<NewToken>> {
    on(&app, &app.db).await?.ok_or(NOT_ON)?;
    let purpose = Purpose::Tie(caller.session_id);
    let held = take(&app, body.handed, purpose)?;
    let change = Change { password: Some(body.password), fresh_sign_in: None, proof: body.proof };
    let (mut tx, _) = two_factor::with_proof(&app, caller, change, purpose).await?;
    // Or the last two who can host could both go.
    if !deletion::try_alone(&mut tx).await? {
        return Err(Error::Conflict("Someone else's account is just being changed. Try again."));
    }
    if ties::is_last_host(&mut tx, caller.user_id).await? {
        return Err(LAST_HOST);
    }
    ties::tie(&mut tx, caller.user_id, &held.sign_in().person).await?;
    let but = Some(caller.session_id);
    ties::end_sessions(&mut tx, caller.user_id, but, ties::Reason::Tied).await?;
    // The session itself goes on: this device's private messages are bound to it. But whoever
    // may have its old token is out.
    let token = auth::new_token(&mut tx, caller.session_id).await?;
    ties::keep_renewal(&app, &mut tx, caller.session_id, held.sign_in()).await?;
    events::wake_user(&mut tx, caller.user_id).await?;
    tx.commit().await?;
    held.use_up();
    Ok(Json(NewToken { token }))
}

const NEEDS_FRESH: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "fresh_sign_in_needed",
    "Your account is tied to a login service, which has to confirm that it is you.",
);
const SOMEONE_ELSE: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "someone_else",
    "That was another login than the one that this account is tied to.",
);

/// Checks a fresh sign-in that stands in for the password of a tied account. It counts for this
/// one step, once the caller uses it up.
pub async fn check_fresh<'a>(
    app: &'a App,
    db: &mut PgConnection,
    caller: Caller,
    handed: Option<HandedIn>,
    purpose: Purpose,
) -> Result<Held<'a>> {
    on(app, &mut *db).await?.ok_or(NO_ANSWER)?;
    let held = take(app, handed.ok_or(NEEDS_FRESH)?, purpose)?;
    if ties::person_of(db, caller.user_id).await?.as_ref() != Some(&held.sign_in().person) {
        held.use_up();
        return Err(SOMEONE_ELSE);
    }
    ties::goes_on_with(db, caller.session_id, held.sign_in()).await?;
    Ok(held)
}

#[derive(Deserialize)]
pub struct Confirm {
    aim: Aim,
    #[serde(flatten)]
    handed: HandedIn,
}

/// Takes the ticket of a fresh sign-in as soon as the browser brought it, because the person
/// still has to press the last button. That has 5 minutes, and needs all of it but the ticket.
pub async fn confirm(app: State, caller: Caller, Json(body): Json<Confirm>) -> Result<StatusCode> {
    let purpose = body.aim.purpose(caller.session_id);
    if !is_fresh(purpose) {
        return invalid("This is only for steps that need a fresh sign-in.");
    }
    let mut tx = app.db.begin().await?;
    let held = check_fresh(&app, &mut tx, caller, Some(body.handed), purpose).await?;
    tx.commit().await?;
    drop(held);
    stand_ins::owner_is_here(&app.db, caller.user_id).await?;
    Ok(StatusCode::NO_CONTENT)
}

/// How the caller's own sign-in stands.
#[derive(Serialize)]
pub struct Own {
    #[serde(with = "time::serde::rfc3339::option")]
    tied_at: Option<OffsetDateTime>,
    /// Why the account can't be tied, or deleted.
    is_last_host: bool,
    /// Set in the last hour before this session rests.
    #[serde(with = "time::serde::rfc3339::option")]
    rests_at: Option<OffsetDateTime>,
}

pub async fn show_own(app: State, caller: Caller) -> Result<Json<Own>> {
    let mut db = app.db.acquire().await?;
    let is_last_host = ties::is_last_host(&mut db, caller.user_id).await?;
    let query = "SELECT tied_at FROM login_ties WHERE user_id = $1";
    let tied_at = sqlx::query_scalar(query).bind(caller.user_id).fetch_optional(&mut *db).await?;
    let rests_at = rests_at(&mut db, caller.session_id).await?;
    Ok(Json(Own { tied_at, is_last_host, rests_at }))
}

/// Never says why, because that could be about the person.
async fn rests_at(db: &mut PgConnection, session_id: Uuid) -> Result<Option<OffsetDateTime>> {
    let found = sqlx::query_scalar(
        "SELECT confirmed_at + make_interval(hours => $2) FROM login_renewals
         WHERE session_id = $1 AND confirmed_at < now() - make_interval(hours => $2 - 1)",
    );
    let found = found.bind(session_id).bind(ties::HOURS_WITHOUT);
    Ok(found.fetch_optional(db).await?)
}

/// Whose accounts depend on the login service. Only for those who run this server.
pub async fn list(app: State, caller: Caller) -> Result<Json<Vec<ties::Tied>>> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    Ok(Json(ties::list(&app.db).await?))
}

#[derive(Deserialize)]
pub struct LogoutMessage {
    logout_token: String,
}

/// The login service says that someone signed out there. Anyone can reach this address, so
/// whatever isn't right gets the same answer.
pub async fn log_out(
    app: State,
    ClientAddress(address): ClientAddress,
    body: std::result::Result<Form<LogoutMessage>, FormRejection>,
) -> Result<StatusCode> {
    app.limits.logout_message(address)?;
    const NO: Error = Error::Invalid(String::new());
    let service = on(&app, &app.db).await?.ok_or(NO)?;
    let Form(LogoutMessage { logout_token }) = body.map_err(|_| NO)?;
    let message = service.read_logout(&logout_token).await.ok_or(NO)?;
    if !app.own_login.is_new(&message.id, message.expires_at) {
        return Err(NO);
    }
    let is_about_one = message.session.is_some();
    let sessions: Vec<Uuid> = sqlx::query_scalar(
        "SELECT r.session_id FROM login_renewals r JOIN sessions s ON s.id = r.session_id
         JOIN login_ties t ON t.user_id = s.user_id
         WHERE t.issuer = $1 AND ($2::text IS NULL OR t.subject = $2)
             AND ($3::text IS NULL OR r.service_session = $3)",
    )
    .bind(service.settings.issuer())
    .bind(&message.subject)
    .bind(message.session)
    .fetch_all(&app.db)
    .await?;
    // Authentik ends the sign-in from before when the person proves anew who they are.
    let (soon, now) = sessions.into_iter().partition::<Vec<_>, _>(|session| {
        is_about_one && app.own_login.attempts.is_waiting(*session, Instant::now())
    });
    ties::end_these(&app.db, &now).await?;
    ties::end_soon(&app.db, &soon).await?;
    if let (true, Some(subject)) = (is_about_one, message.subject) {
        ties::ask_soon(&app.db, service.settings.issuer(), &subject).await?;
    }
    Ok(StatusCode::OK)
}
