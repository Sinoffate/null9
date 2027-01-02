//! The optional second step at sign-in: a code from any authenticator app (TOTP, RFC 6238),
//! a security key (see `security_keys.rs`), a certificate on a smart card (see
//! `certificates.rs`), or one of the recovery codes for when those are gone.

use std::{
    sync::Mutex,
    time::{SystemTime, UNIX_EPOCH},
};

use axum::http::StatusCode;
use chacha20poly1305::{
    KeyInit, XChaCha20Poly1305,
    aead::{Aead, Payload},
};
use serde::{Deserialize, Serialize};
use serde_json::json;
use sha2::{Digest, Sha256};
use sqlx::{PgConnection, PgPool, Postgres, Transaction};
use totp_rs::{Algorithm, Builder, Secret, Totp};
use uuid::Uuid;

use crate::{
    App,
    auth::{self, Caller},
    certificates,
    challenges::{Purpose, START_AGAIN},
    error::{Error, Result, invalid},
    events,
    extract::Json,
    own_login::{self, ties},
    security_keys, stand_ins, text,
};

type State = axum::extract::State<App>;

const RECOVERY_CODES: usize = 8;
const NOT_ON: Error = Error::Conflict("Two-factor sign-in is not on.");
const CHANGED: Error = Error::Conflict("Your account was just changed. Try again.");
const ALREADY_ON: Error = Error::Conflict("Two-factor sign-in is already on.");

#[derive(Serialize)]
pub struct Status {
    /// False on a server without a key to protect those of authenticator apps with.
    is_available: bool,
    /// With any kind of second step.
    is_on: bool,
    has_app: bool,
    /// False on a server that does not know its own domain name.
    are_security_keys_available: bool,
    security_keys: Vec<security_keys::Key>,
    /// The same goes for these.
    are_certificates_available: bool,
    certificates: Vec<certificates::Certificate>,
    recovery_codes_left: i64,
}

#[derive(Serialize)]
pub struct Key {
    /// In base32, as authenticator apps take it.
    key: String,
}

#[derive(Deserialize)]
pub struct Confirm {
    code: String,
    /// For someone who fears that another person is signed in too.
    #[serde(default)]
    sign_out_others: bool,
}

/// The second step in a request, in one of these ways. Without any, an account that has a
/// second step is asked for it.
#[derive(Deserialize)]
pub struct Proof {
    code: Option<String>,
    security_key: Option<security_keys::Answer>,
    certificate: Option<certificates::Answer>,
}

/// What a change to the second step takes.
#[derive(Deserialize)]
pub struct Change {
    pub password: Option<String>,
    /// In place of the password, for an account that is tied to a login service.
    pub fresh_sign_in: Option<own_login::HandedIn>,
    #[serde(flatten)]
    pub proof: Proof,
}

/// Empty if the account already had some, from another kind of second step.
#[derive(Serialize)]
pub struct RecoveryCodes {
    recovery_codes: Vec<String>,
}

/// What someone typed as the second step.
pub enum Typed {
    FromApp(String),
    Recovery(String),
}

impl Typed {
    /// Capitals, spaces and dashes make no difference. `None` if nothing was typed.
    pub fn read(typed: &str) -> Option<Self> {
        let ignored = |c: char| c.is_whitespace() || c == '-';
        let code: String =
            typed.chars().filter(|c| !ignored(*c)).collect::<String>().to_ascii_lowercase();
        match code.len() {
            0 => None,
            // Too short for a recovery code, so it counts as a guess at the other kind.
            1..=8 => Some(Self::FromApp(code)),
            _ => Some(Self::Recovery(code)),
        }
    }
}

/// The second step as someone gave it.
pub enum Step {
    Typed(Typed),
    Key(Box<security_keys::Answer>),
    Certificate(certificates::Answer),
}

impl Step {
    /// `None` if there was nothing.
    pub fn read(proof: Proof) -> Option<Self> {
        let Proof { code, security_key, certificate } = proof;
        security_key
            .map(|key| Self::Key(Box::new(key)))
            .or_else(|| certificate.map(Self::Certificate))
            .or_else(|| code.as_deref().and_then(Typed::read).map(Self::Typed))
    }
}

/// These settings are the only ones that every authenticator app supports.
fn authenticator(key: Vec<u8>) -> Result<Totp> {
    Builder::new()
        .with_algorithm(Algorithm::SHA1)
        .with_digits(6)
        .with_step_duration(30)
        // Also takes the code before and after, for clocks that are a little off.
        .with_skew(1)
        .with_secret(key)
        .build()
        .map_err(|_| Error::Internal("a stored authenticator key is not valid".into()))
}

const NONCE_BYTES: usize = 24;

/// Encrypts the keys of authenticator apps, and what sign-ins are renewed with at a login
/// service, so that a copy of the database alone is not enough to use them.
///
/// Each kind has a purpose of its own that also names whose it is, so that nothing opens in the
/// place of something else.
pub struct Seal(XChaCha20Poly1305);

fn authenticator_purpose(user_id: Uuid) -> Vec<u8> {
    [b"null9 authenticator key v1", user_id.as_bytes().as_slice()].concat()
}

impl Seal {
    pub fn of(app: &App) -> Result<Self> {
        let key = app.config.two_factor_key;
        let key = key.ok_or(Error::Unavailable(
            "This server is not set up for authenticator apps. Ask the person who runs it.",
        ))?;
        Ok(Self::with(key))
    }

    fn with(key: [u8; 32]) -> Self {
        Self(XChaCha20Poly1305::new(&key.into()))
    }

    pub fn close(&self, purpose: &[u8], secret: &[u8]) -> Result<Vec<u8>> {
        let mut nonce = [0u8; NONCE_BYTES];
        rand::fill(&mut nonce);
        let sealed = self.0.encrypt(&nonce.into(), Payload { msg: secret, aad: purpose });
        let sealed = sealed.map_err(|_| Error::Internal("could not encrypt a key".into()))?;
        Ok([&nonce[..], &sealed].concat())
    }

    /// `None` if it was sealed with another key, or for another purpose.
    pub fn try_open(&self, purpose: &[u8], sealed: &[u8]) -> Option<Vec<u8>> {
        let (nonce, sealed) = sealed.split_first_chunk::<NONCE_BYTES>()?;
        self.0.decrypt(&(*nonce).into(), Payload { msg: sealed, aad: purpose }).ok()
    }

    fn open_authenticator(&self, user_id: Uuid, sealed: &[u8]) -> Result<Vec<u8>> {
        self.try_open(&authenticator_purpose(user_id), sealed).ok_or_else(|| {
            tracing::error!("cannot read an authenticator key: was NULL9_TWO_FACTOR_KEY changed?");
            Error::Unavailable(
                "The server can no longer check codes from your app. Use a recovery code, or \
                 ask the person who runs it.",
            )
        })
    }
}

fn now() -> Result<u64> {
    let since = SystemTime::now().duration_since(UNIX_EPOCH);
    since.map(|t| t.as_secs()).map_err(|_| Error::Internal("the clock is before 1970".into()))
}

fn hash(recovery_code: &str) -> Vec<u8> {
    Sha256::digest(recovery_code).to_vec()
}

async fn has_app(db: &mut PgConnection, user_id: Uuid) -> Result<bool> {
    let query = "SELECT EXISTS (SELECT FROM two_factor WHERE user_id = $1 AND is_on)";
    Ok(sqlx::query_scalar(query).bind(user_id).fetch_one(db).await?)
}

/// Whether the account has any kind of second step.
pub async fn is_on(db: &mut PgConnection, user_id: Uuid) -> Result<bool> {
    let query = "SELECT EXISTS (SELECT FROM two_factor WHERE user_id = $1 AND is_on)
         OR EXISTS (SELECT FROM security_keys WHERE user_id = $1)
         OR EXISTS (SELECT FROM certificates WHERE user_id = $1)";
    Ok(sqlx::query_scalar(query).bind(user_id).fetch_one(db).await?)
}

/// What to answer when the second step is missing: which kinds there are, and what a
/// security key or a smart card has to sign. Only for someone who gave the right password.
pub async fn needed(
    app: &App,
    db: &mut PgConnection,
    user_id: Uuid,
    purpose: Purpose,
) -> Result<Error> {
    let has_app = has_app(db, user_id).await?;
    let security_key = security_keys::ask(app, db, user_id, purpose).await?;
    let certificate = certificates::ask(app, db, user_id, purpose).await?;
    Ok(Error::TwoFactorNeeded(json!({
        "has_app": has_app, "security_key": security_key, "certificate": certificate,
    })))
}

/// Checks the second step and uses it up, which holds once `db` commits. Fails with
/// `TwoFactorWrong`, `SecurityKeyWrong` or `CertificateWrong` if it is not right, or was used
/// before.
pub async fn check(
    app: &App,
    db: &mut PgConnection,
    user_id: Uuid,
    purpose: Purpose,
    step: Step,
) -> Result<()> {
    let typed = match step {
        Step::Typed(typed) => typed,
        // Nobody can guess a signature, so this has no limit for the account.
        Step::Key(answer) => {
            let is_right = security_keys::check(app, db, user_id, purpose, *answer).await?;
            return if is_right { Ok(()) } else { Err(Error::SecurityKeyWrong) };
        }
        Step::Certificate(answer) => {
            let is_right = certificates::check(app, db, user_id, purpose, answer).await?;
            return if is_right { Ok(()) } else { Err(Error::CertificateWrong) };
        }
    };
    let is_right = match &typed {
        Typed::FromApp(code) => {
            app.limits.two_factor(user_id)?;
            let is_right = use_app_code(app, db, user_id, code, true).await?;
            if is_right {
                app.limits.two_factor_succeeded(user_id);
            }
            is_right
        }
        // Far too long to guess, so only the limits for each address and session count. One
        // for the account would let someone who has the password lock the owner out.
        Typed::Recovery(code) => {
            let query = "DELETE FROM recovery_codes WHERE user_id = $1 AND code_hash = $2";
            let used = sqlx::query(query).bind(user_id).bind(hash(code)).execute(db).await?;
            used.rows_affected() == 1
        }
    };
    if is_right { Ok(()) } else { Err(Error::TwoFactorWrong) }
}

async fn use_app_code(
    app: &App,
    db: &mut PgConnection,
    user_id: Uuid,
    code: &str,
    is_on: bool,
) -> Result<bool> {
    // The lock makes two sign-ins with one code wait for each other.
    let found: Option<(Vec<u8>, i64)> = sqlx::query_as(
        "SELECT sealed_key, last_step FROM two_factor WHERE user_id = $1 AND is_on = $2 FOR UPDATE",
    )
    .bind(user_id)
    .bind(is_on)
    .fetch_optional(&mut *db)
    .await?;
    let Some((sealed, last_step)) = found else { return Ok(false) };
    let step = new_step(app, user_id, &sealed, last_step, code)?;
    let Some(step) = step else { return Ok(false) };
    sqlx::query("UPDATE two_factor SET last_step = $2 WHERE user_id = $1")
        .bind(user_id)
        .bind(step)
        .execute(db)
        .await?;
    Ok(true)
}

/// A second step that a spare server accepted. Its database takes no changes while it waits,
/// so this is noted once it does.
#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Used {
    AppCode { user_id: Uuid, step: i64 },
    Recovery { user_id: Uuid, code_hash: Vec<u8> },
    SecurityKey { user_id: Uuid, credential: Vec<u8>, counter: i64 },
}

/// Like `check`, for a spare server. `before` is what it accepted already, and nothing of that
/// counts twice.
pub async fn check_on_copy(
    app: &App,
    db: &mut PgConnection,
    user_id: Uuid,
    step: Step,
    before: &Mutex<Vec<Used>>,
) -> Result<()> {
    let (used, wrong) = match step {
        Step::Certificate(answer) => {
            let is_right = certificates::check_on_copy(app, db, user_id, answer).await?;
            return if is_right { Ok(()) } else { Err(Error::CertificateWrong) };
        }
        Step::Key(answer) => {
            let used = security_keys::check_on_copy(app, db, user_id, *answer).await?;
            let used = used.map(|(credential, counter)| Used::SecurityKey {
                user_id,
                credential,
                counter,
            });
            (used, Error::SecurityKeyWrong)
        }
        Step::Typed(Typed::FromApp(code)) => {
            app.limits.two_factor(user_id)?;
            let found = find_app_step(app, db, user_id, &code).await?;
            (found.map(|step| Used::AppCode { user_id, step }), Error::TwoFactorWrong)
        }
        Step::Typed(Typed::Recovery(code)) => {
            let code_hash = hash(&code);
            let query = "SELECT EXISTS (
                SELECT FROM recovery_codes WHERE user_id = $1 AND code_hash = $2)";
            let is_right: bool =
                sqlx::query_scalar(query).bind(user_id).bind(&code_hash).fetch_one(db).await?;
            (is_right.then_some(Used::Recovery { user_id, code_hash }), Error::TwoFactorWrong)
        }
    };
    let Some(used) = used else { return Err(wrong) };
    let mut before = before.lock().unwrap_or_else(|e| e.into_inner());
    // Keys without a counter say 0 each time. There, that a challenge works once has to do.
    let is_old = before.iter().any(|old| match (old, &used) {
        (Used::AppCode { user_id: a, step: old }, Used::AppCode { user_id: b, step }) => {
            a == b && step <= old
        }
        (
            Used::SecurityKey { credential: a, counter: old, .. },
            Used::SecurityKey { credential: b, counter, .. },
        ) => a == b && *counter > 0 && counter <= old,
        (old, new) => old == new,
    });
    if is_old {
        return Err(wrong);
    }
    before.push(used);
    Ok(())
}

async fn find_app_step(
    app: &App,
    db: &mut PgConnection,
    user_id: Uuid,
    code: &str,
) -> Result<Option<i64>> {
    let query = "SELECT sealed_key, last_step FROM two_factor WHERE user_id = $1 AND is_on";
    let found: Option<(Vec<u8>, i64)> =
        sqlx::query_as(query).bind(user_id).fetch_optional(db).await?;
    let Some((sealed, last_step)) = found else { return Ok(None) };
    new_step(app, user_id, &sealed, last_step, code)
}

/// The step that a code belongs to, if it is right and none from then or later was used.
fn new_step(
    app: &App,
    user_id: Uuid,
    sealed: &[u8],
    last_step: i64,
    code: &str,
) -> Result<Option<i64>> {
    let key = Seal::of(app)?.open_authenticator(user_id, sealed)?;
    let step = authenticator(key)?.check(code, now()?).and_then(|step| i64::try_from(step).ok());
    Ok(step.filter(|step| *step > last_step))
}

/// Notes what a spare server accepted while it could not.
pub async fn note_used(db: &mut PgConnection, used: &[Used]) -> Result<()> {
    for used in used {
        match used {
            Used::AppCode { user_id, step } => {
                let query =
                    "UPDATE two_factor SET last_step = greatest(last_step, $2) WHERE user_id = $1";
                sqlx::query(query).bind(user_id).bind(step).execute(&mut *db).await?;
            }
            Used::Recovery { user_id, code_hash } => {
                let query = "DELETE FROM recovery_codes WHERE user_id = $1 AND code_hash = $2";
                sqlx::query(query).bind(user_id).bind(code_hash).execute(&mut *db).await?;
            }
            Used::SecurityKey { user_id, credential, counter } => {
                security_keys::note_use(db, *user_id, credential, *counter).await?;
            }
        }
    }
    Ok(())
}

/// Makes other changes to this account, and sign-ins to it, wait until the transaction ends.
pub async fn hold(db: &mut PgConnection, user_id: Uuid) -> Result<()> {
    let exists: Option<bool> = sqlx::query_scalar(
        "SELECT true FROM users WHERE id = $1 AND NOT being_deleted FOR NO KEY UPDATE",
    )
    .bind(user_id)
    .fetch_optional(db)
    .await?;
    exists.map(|_| ()).ok_or(Error::Unauthorized("This account was deleted."))
}

/// The same, to finish adding a key. Returns whether the account has a second step. `was_on`
/// says whether it had one, and so whether it was given, when this was started.
pub async fn hold_to_add(db: &mut PgConnection, user_id: Uuid, was_on: bool) -> Result<bool> {
    hold(db, user_id).await?;
    let is_on = is_on(db, user_id).await?;
    // Turned on since, perhaps to keep out whoever started this with only the password.
    if is_on && !was_on { Err(START_AGAIN) } else { Ok(is_on) }
}

/// What someone calls a key of theirs.
pub fn name_of_kind(name: &str) -> Result<String> {
    let name = text::line("The name", name, 60)?;
    if name.is_empty() { Err(Error::Invalid("Give it a name.".into())) } else { Ok(name) }
}

const NOT_YOUR_PASSWORD: Error = Error::Forbidden("That is not your password.");

/// The one answer to "is this really them?", for every serious step. Starts a change that needs
/// the caller's password or, if their account is tied to a login service, a fresh sign-in there
/// for just this step. The account can't change until the transaction ends.
///
/// Also takes the second step of an account that has one. Returns whether it does.
pub async fn with_proof(
    app: &App,
    caller: Caller,
    body: Change,
    purpose: Purpose,
) -> Result<(Transaction<'static, Postgres>, bool)> {
    app.limits.password_change(caller.user_id)?;
    let query = "SELECT password_hash FROM users WHERE id = $1";
    let stored: String = sqlx::query_scalar(query).bind(caller.user_id).fetch_one(&app.db).await?;
    // Tied accounts have no password.
    let is_tied = stored.is_empty();
    let fresh = if is_tied {
        let mut db = app.db.acquire().await?;
        let checked =
            own_login::check_fresh(app, &mut db, caller, body.fresh_sign_in, purpose).await;
        // Nobody can guess these. What is wrong about them is no reason to wait.
        checked.inspect_err(|_| app.limits.password_change_unfinished(caller.user_id)).map(Some)?
    } else {
        let Some(password) = body.password else { return invalid("Send the password too.") };
        // A longer password cannot be the right one, and would only take time.
        let matches = password.len() <= 1_000
            && auth::verify_password(app, password, Some(stored.clone())).await?;
        if !matches {
            return Err(NOT_YOUR_PASSWORD);
        }
        None
    };
    // It was them. This locks servers, so it can't wait until the account is locked.
    stand_ins::owner_is_here(&app.db, caller.user_id).await?;
    let mut tx = app.db.begin().await?;
    // Before the account, as everywhere, or two changes could wait for each other.
    if let Some(server_id) = purpose.server() {
        events::lock_server(&mut tx, server_id).await?;
    }
    let unchanged: Option<bool> = sqlx::query_scalar(
        "SELECT true FROM users WHERE id = $1 AND password_hash = $2 AND NOT being_deleted
         FOR NO KEY UPDATE",
    )
    .bind(caller.user_id)
    .bind(stored)
    .fetch_optional(&mut *tx)
    .await?;
    unchanged.ok_or(CHANGED)?;
    let is_same = match &fresh {
        Some(held) => {
            let person = ties::person_of(&mut tx, caller.user_id).await?;
            person.as_ref() == Some(&held.sign_in().person)
        }
        None => true,
    };
    if !is_same {
        return Err(CHANGED);
    }
    let is_on = is_on(&mut tx, caller.user_id).await?;
    // With the password, deleting an account has never asked for the second step, and apps from
    // before could not send it.
    let is_asked = is_on && (is_tied || !matches!(purpose, Purpose::Delete(_)));
    if is_asked {
        let Some(step) = Step::read(body.proof) else {
            // The rest was right, and they will send it again.
            app.limits.password_change_unfinished(caller.user_id);
            return Err(needed(app, &mut tx, caller.user_id, purpose).await?);
        };
        check(app, &mut tx, caller.user_id, purpose, step).await?;
    }
    if let Some(held) = fresh {
        held.use_up();
    }
    Ok((tx, is_on))
}

/// The same, for a change to the second step itself.
pub async fn with_change_proof(
    app: &App,
    caller: Caller,
    body: Change,
) -> Result<(Transaction<'static, Postgres>, bool)> {
    with_proof(app, caller, body, Purpose::Change(caller.session_id)).await
}

/// The same, for a change that makes no sense without a second step.
async fn with_both(
    app: &App,
    caller: Caller,
    body: Change,
) -> Result<Transaction<'static, Postgres>> {
    let (tx, is_on) = with_change_proof(app, caller, body).await?;
    if is_on { Ok(tx) } else { Err(NOT_ON) }
}

/// Finishes adding a kind of second step. The first one gives the account recovery codes.
pub async fn turned_on(
    db: &mut PgConnection,
    caller: Caller,
    was_on: bool,
    sign_out_others: bool,
) -> Result<Json<RecoveryCodes>> {
    if sign_out_others {
        sqlx::query("DELETE FROM sessions WHERE user_id = $1 AND id <> $2")
            .bind(caller.user_id)
            .bind(caller.session_id)
            .execute(&mut *db)
            .await?;
        events::wake_user(&mut *db, caller.user_id).await?;
    }
    if was_on {
        return Ok(Json(RecoveryCodes { recovery_codes: Vec::new() }));
    }
    // One that was only started took no second step, so it must not be finished now.
    sqlx::query("DELETE FROM two_factor WHERE user_id = $1 AND NOT is_on")
        .bind(caller.user_id)
        .execute(&mut *db)
        .await?;
    new_recovery_codes(db, caller.user_id).await
}

pub async fn forget_recovery_codes_if_off(db: &mut PgConnection, user_id: Uuid) -> Result<()> {
    if !is_on(db, user_id).await? {
        sqlx::query("DELETE FROM recovery_codes WHERE user_id = $1")
            .bind(user_id)
            .execute(db)
            .await?;
    }
    Ok(())
}

/// Replaces the recovery codes, and returns the new ones. They cannot be shown again.
async fn new_recovery_codes(db: &mut PgConnection, user_id: Uuid) -> Result<Json<RecoveryCodes>> {
    let codes: Vec<String> = (0..RECOVERY_CODES)
        .map(|_| {
            let mut bytes = [0u8; 10];
            rand::fill(&mut bytes);
            Secret::from(bytes.to_vec()).to_base32().to_ascii_lowercase()
        })
        .collect();
    sqlx::query("DELETE FROM recovery_codes WHERE user_id = $1")
        .bind(user_id)
        .execute(&mut *db)
        .await?;
    sqlx::query("INSERT INTO recovery_codes (user_id, code_hash) SELECT $1, unnest($2)")
        .bind(user_id)
        .bind(codes.iter().map(|code| hash(code)).collect::<Vec<_>>())
        .execute(db)
        .await?;
    let in_parts = |code: &String| {
        let parts: Vec<&str> =
            (0..code.len()).step_by(4).filter_map(|at| code.get(at..at + 4)).collect();
        parts.join("-")
    };
    Ok(Json(RecoveryCodes { recovery_codes: codes.iter().map(in_parts).collect() }))
}

pub async fn show(app: State, caller: Caller) -> Result<Json<Status>> {
    let mut db = app.db.acquire().await?;
    let has_app = has_app(&mut db, caller.user_id).await?;
    let security_keys = security_keys::list(&mut db, caller.user_id).await?;
    let certificates = certificates::list(&mut db, caller.user_id).await?;
    let recovery_codes_left =
        sqlx::query_scalar("SELECT count(*) FROM recovery_codes WHERE user_id = $1")
            .bind(caller.user_id)
            .fetch_one(&mut *db)
            .await?;
    Ok(Json(Status {
        is_available: app.config.two_factor_key.is_some(),
        is_on: has_app || !security_keys.is_empty() || !certificates.is_empty(),
        has_app,
        are_security_keys_available: app.security_keys.are_available(),
        security_keys,
        are_certificates_available: app.certificates.are_available(),
        certificates,
        recovery_codes_left,
    }))
}

/// Makes a key for the person's authenticator app. Nothing changes at sign-in until
/// `confirm`, and starting again replaces the key.
pub async fn start(app: State, caller: Caller, Json(body): Json<Change>) -> Result<Json<Key>> {
    let seal = Seal::of(&app)?;
    let (mut tx, _) = with_change_proof(&app, caller, body).await?;
    let mut key = [0u8; 20];
    rand::fill(&mut key);
    let saved = sqlx::query(
        "INSERT INTO two_factor (user_id, sealed_key) VALUES ($1, $2)
         ON CONFLICT (user_id) DO UPDATE SET sealed_key = EXCLUDED.sealed_key, last_step = 0
             WHERE NOT two_factor.is_on",
    )
    .bind(caller.user_id)
    .bind(seal.close(&authenticator_purpose(caller.user_id), &key)?)
    .execute(&mut *tx)
    .await?;
    if saved.rows_affected() == 0 {
        return Err(ALREADY_ON);
    }
    tx.commit().await?;
    Ok(Json(Key { key: Secret::from(key).to_base32() }))
}

/// Turns it on, once a code shows that the authenticator app has the key.
pub async fn confirm(
    app: State,
    caller: Caller,
    Json(body): Json<Confirm>,
) -> Result<Json<RecoveryCodes>> {
    app.limits.two_factor_setup(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    hold(&mut tx, caller.user_id).await?;
    let was_on = is_on(&mut tx, caller.user_id).await?;
    if has_app(&mut tx, caller.user_id).await? {
        return Err(ALREADY_ON);
    }
    let Some(Typed::FromApp(code)) = Typed::read(&body.code) else {
        return Err(Error::TwoFactorWrong);
    };
    if !use_app_code(&app, &mut tx, caller.user_id, &code, false).await? {
        return Err(Error::TwoFactorWrong);
    }
    sqlx::query("UPDATE two_factor SET is_on = true WHERE user_id = $1")
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    let codes = turned_on(&mut tx, caller, was_on, body.sign_out_others).await?;
    tx.commit().await?;
    Ok(codes)
}

pub async fn replace_recovery_codes(
    app: State,
    caller: Caller,
    Json(body): Json<Change>,
) -> Result<Json<RecoveryCodes>> {
    let mut tx = with_both(&app, caller, body).await?;
    let codes = new_recovery_codes(&mut tx, caller.user_id).await?;
    tx.commit().await?;
    Ok(codes)
}

/// Removes every kind of second step.
pub async fn turn_off(app: State, caller: Caller, Json(body): Json<Change>) -> Result<StatusCode> {
    let mut tx = with_both(&app, caller, body).await?;
    remove_all(&mut tx, caller.user_id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Removes only the authenticator app.
pub async fn remove_app(
    app: State,
    caller: Caller,
    Json(body): Json<Change>,
) -> Result<StatusCode> {
    let mut tx = with_both(&app, caller, body).await?;
    let removed = sqlx::query("DELETE FROM two_factor WHERE user_id = $1 AND is_on")
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    if removed.rows_affected() == 0 {
        return Err(Error::Conflict("You have no authenticator app here."));
    }
    forget_recovery_codes_if_off(&mut tx, caller.user_id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn remove_all(db: &mut PgConnection, user_id: Uuid) -> Result<()> {
    for query in [
        "DELETE FROM two_factor WHERE user_id = $1",
        "DELETE FROM security_keys WHERE user_id = $1",
        "DELETE FROM certificates WHERE user_id = $1",
        "DELETE FROM recovery_codes WHERE user_id = $1",
    ] {
        sqlx::query(query).bind(user_id).execute(&mut *db).await?;
    }
    Ok(())
}

/// For the command line, when someone has lost their second step and their recovery codes.
/// Returns whether it was on. Fails with `NotFound` if there is no such account.
pub async fn turn_off_for(db: &PgPool, username: &str) -> Result<bool> {
    let mut tx = db.begin().await?;
    let user_id: Uuid =
        sqlx::query_scalar("SELECT id FROM users WHERE username = $1 FOR NO KEY UPDATE")
            .bind(username)
            .fetch_one(&mut *tx)
            .await?;
    let was_on = is_on(&mut tx, user_id).await?;
    remove_all(&mut tx, user_id).await?;
    tx.commit().await?;
    Ok(was_on)
}

/// For the command line, when `NULL9_TWO_FACTOR_KEY` is replaced. Seals every key again and
/// everything to renew sign-ins with, all or none, and returns how many of each. No server may run meanwhile, because it has the old key.
/// Doing it twice does no harm: what is sealed with the new key already stays.
///
/// Leaves alone what neither key opens. Those people need a recovery code either way.
pub async fn reseal(db: &PgPool, old: [u8; 32], new: [u8; 32]) -> Result<(usize, usize)> {
    let (old, new) = (Seal::with(old), Seal::with(new));
    let mut tx = db.begin().await?;
    let rows: Vec<(Uuid, Vec<u8>)> =
        sqlx::query_as("SELECT user_id, sealed_key FROM two_factor FOR UPDATE")
            .fetch_all(&mut *tx)
            .await?;
    let mut count = 0;
    for (user_id, sealed) in rows {
        let purpose = authenticator_purpose(user_id);
        if new.try_open(&purpose, &sealed).is_some() {
            continue;
        }
        let Some(key) = old.try_open(&purpose, &sealed) else { continue };
        sqlx::query("UPDATE two_factor SET sealed_key = $2 WHERE user_id = $1")
            .bind(user_id)
            .bind(new.close(&purpose, &key)?)
            .execute(&mut *tx)
            .await?;
        count += 1;
    }
    let renewals = ties::reseal(&mut tx, &old, &new).await?;
    tx.commit().await?;
    Ok((count, renewals))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Also when both rows have the same id.
    #[test]
    fn a_renewal_token_is_no_authenticator_key() {
        let (seal, id) = (Seal::with([7; 32]), Uuid::new_v4());
        let renewal = seal.close(&ties::purpose(id), b"secret").unwrap();
        assert!(seal.try_open(&ties::purpose(id), &renewal).is_some());
        assert!(seal.try_open(&ties::purpose(Uuid::new_v4()), &renewal).is_none());
        assert!(seal.open_authenticator(id, &renewal).is_err());
        let key = seal.close(&authenticator_purpose(id), b"secret").unwrap();
        assert!(seal.try_open(&ties::purpose(id), &key).is_none());
    }

    #[test]
    fn codes_are_the_ones_from_the_standard() {
        // RFC 6238, appendix B, with the last 6 of its 8 digits.
        let app = authenticator(b"12345678901234567890".to_vec()).unwrap();
        for (time, code) in [(59, "287082"), (1_111_111_109, "081804"), (20_000_000_000, "353130")]
        {
            assert_eq!(app.generate(time).to_string(), code);
            let step = Some(time / 30);
            assert_eq!(app.check(code, time), step);
            assert_eq!(app.check(code, time + 30), step);
            assert_eq!(app.check(code, time - 30), step);
            assert_eq!(app.check(code, time + 60), None);
        }
    }

    #[test]
    fn a_sealed_key_opens_only_for_its_own_account_and_with_the_same_secret() {
        let seal = |secret: u8| Seal::with([secret; 32]);
        let (ann, bob) = (Uuid::from_u128(1), Uuid::from_u128(2));
        let close = || seal(1).close(&authenticator_purpose(ann), b"the key").unwrap();
        let sealed = close();
        assert_ne!(sealed, close());
        assert!(!sealed.windows(7).any(|part| part == b"the key"));
        assert_eq!(seal(1).open_authenticator(ann, &sealed).unwrap(), b"the key");
        assert!(seal(1).open_authenticator(bob, &sealed).is_err());
        assert!(seal(2).open_authenticator(ann, &sealed).is_err());
        assert!(seal(1).open_authenticator(ann, &sealed[1..]).is_err());
        assert!(seal(1).open_authenticator(ann, b"short").is_err());
    }

    #[test]
    fn a_code_can_be_typed_by_hand() {
        for same in ["123456", " 123 456 ", "123-456"] {
            assert!(matches!(Typed::read(same), Some(Typed::FromApp(c)) if c == "123456"));
        }
        for same in ["abcd-efgh-2345-mnop", "ABCD EFGH 2345 MNOP\n"] {
            assert!(
                matches!(Typed::read(same), Some(Typed::Recovery(c)) if c == "abcdefgh2345mnop")
            );
        }
        assert!(Typed::read(" - ").is_none());
    }
}
