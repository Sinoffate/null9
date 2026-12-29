//! The optional second step at sign-in: a code from any authenticator app (TOTP, RFC 6238),
//! or one of the recovery codes for when that app is gone.

use std::time::{SystemTime, UNIX_EPOCH};

use axum::http::StatusCode;
use chacha20poly1305::{
    KeyInit, XChaCha20Poly1305,
    aead::{Aead, Payload},
};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use sqlx::{PgConnection, PgPool, Postgres, Transaction};
use totp_rs::{Algorithm, Builder, Secret, Totp};
use uuid::Uuid;

use crate::{
    App,
    auth::{self, Caller},
    error::{Error, Result},
    events,
    extract::Json,
};

type State = axum::extract::State<App>;

const RECOVERY_CODES: usize = 8;
const NOT_ON: Error = Error::Conflict("Two-factor sign-in is not on.");
const ALREADY_ON: Error = Error::Conflict("Two-factor sign-in is already on.");

#[derive(Serialize)]
pub struct Status {
    /// False on a server without a key to protect those of authenticator apps with.
    is_available: bool,
    is_on: bool,
    recovery_codes_left: i64,
}

#[derive(Deserialize)]
pub struct Start {
    password: String,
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

#[derive(Deserialize)]
pub struct Change {
    password: String,
    code: String,
}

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

/// Encrypts the keys of authenticator apps, so that a copy of the database alone is not
/// enough to make codes.
struct Seal(XChaCha20Poly1305);

impl Seal {
    fn of(app: &App) -> Result<Self> {
        let key = app.config.two_factor_key;
        let key = key.ok_or(Error::Unavailable(
            "This server is not set up for authenticator apps. Ask the person who runs it.",
        ))?;
        Ok(Self(XChaCha20Poly1305::new(&key.into())))
    }

    /// Bound to the account, so that a key can't be moved to someone else's.
    fn purpose(user_id: Uuid) -> Vec<u8> {
        [b"null9 authenticator key v1", user_id.as_bytes().as_slice()].concat()
    }

    fn close(&self, user_id: Uuid, key: &[u8]) -> Result<Vec<u8>> {
        let mut nonce = [0u8; NONCE_BYTES];
        rand::fill(&mut nonce);
        let aad = Self::purpose(user_id);
        let sealed = self.0.encrypt(&nonce.into(), Payload { msg: key, aad: &aad });
        let sealed = sealed.map_err(|_| Error::Internal("could not encrypt a key".into()))?;
        Ok([&nonce[..], &sealed].concat())
    }

    fn open(&self, user_id: Uuid, sealed: &[u8]) -> Result<Vec<u8>> {
        let aad = Self::purpose(user_id);
        let opened = sealed.split_first_chunk::<NONCE_BYTES>().and_then(|(nonce, sealed)| {
            self.0.decrypt(&(*nonce).into(), Payload { msg: sealed, aad: &aad }).ok()
        });
        opened.ok_or_else(|| {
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

pub async fn is_on(db: &mut PgConnection, user_id: Uuid) -> Result<bool> {
    let query = "SELECT EXISTS (SELECT FROM two_factor WHERE user_id = $1 AND is_on)";
    Ok(sqlx::query_scalar(query).bind(user_id).fetch_one(db).await?)
}

/// Checks the second step and uses the code up, which holds once `db` commits. Fails with
/// `TwoFactorWrong` if it is not right, or was used before.
pub async fn check(app: &App, db: &mut PgConnection, user_id: Uuid, typed: Typed) -> Result<()> {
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
    let key = Seal::of(app)?.open(user_id, &sealed)?;
    let step = authenticator(key)?.check(code, now()?).and_then(|step| i64::try_from(step).ok());
    let Some(step) = step.filter(|step| *step > last_step) else { return Ok(false) };
    sqlx::query("UPDATE two_factor SET last_step = $2 WHERE user_id = $1")
        .bind(user_id)
        .bind(step)
        .execute(db)
        .await?;
    Ok(true)
}

/// Starts a change that needs the caller's password. The account can't change until it is
/// done.
async fn with_password(
    app: &App,
    caller: Caller,
    password: String,
) -> Result<Transaction<'static, Postgres>> {
    app.limits.password_change(caller.user_id)?;
    let stored: String = sqlx::query_scalar("SELECT password_hash FROM users WHERE id = $1")
        .bind(caller.user_id)
        .fetch_one(&app.db)
        .await?;
    // A longer password cannot be the right one, and would only take time.
    let matches = password.len() <= 1_000
        && auth::verify_password(app, password, Some(stored.clone())).await?;
    if !matches {
        return Err(Error::Forbidden("That is not your password."));
    }
    let mut tx = app.db.begin().await?;
    let unchanged: Option<bool> = sqlx::query_scalar(
        "SELECT true FROM users WHERE id = $1 AND password_hash = $2 AND NOT being_deleted
         FOR SHARE",
    )
    .bind(caller.user_id)
    .bind(stored)
    .fetch_optional(&mut *tx)
    .await?;
    unchanged.ok_or(Error::Conflict("Your account was just changed. Try again."))?;
    Ok(tx)
}

/// The same, for a change that also needs a code.
async fn with_both(
    app: &App,
    caller: Caller,
    body: Change,
) -> Result<Transaction<'static, Postgres>> {
    let mut tx = with_password(app, caller, body.password).await?;
    if !is_on(&mut tx, caller.user_id).await? {
        return Err(NOT_ON);
    }
    let typed = Typed::read(&body.code).ok_or(Error::TwoFactorNeeded)?;
    check(app, &mut tx, caller.user_id, typed).await?;
    Ok(tx)
}

/// Makes sure that the caller is who they were at sign-in, before something that a stolen
/// session must not do. People without two-factor sign-in need no code.
pub async fn confirm_person(app: &App, caller: Caller, password: String, code: &str) -> Result<()> {
    let mut tx = with_password(app, caller, password).await?;
    if is_on(&mut tx, caller.user_id).await? {
        let typed = Typed::read(code).ok_or(Error::TwoFactorNeeded)?;
        check(app, &mut tx, caller.user_id, typed).await?;
    }
    tx.commit().await?;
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
    let (is_on, recovery_codes_left) = sqlx::query_as(
        "SELECT EXISTS (SELECT FROM two_factor WHERE user_id = $1 AND is_on),
             (SELECT count(*) FROM recovery_codes WHERE user_id = $1)",
    )
    .bind(caller.user_id)
    .fetch_one(&app.db)
    .await?;
    Ok(Json(Status {
        is_available: app.config.two_factor_key.is_some(),
        is_on,
        recovery_codes_left,
    }))
}

/// Makes a key for the person's authenticator app. Nothing changes at sign-in until
/// `confirm`, and starting again replaces the key.
pub async fn start(app: State, caller: Caller, Json(body): Json<Start>) -> Result<Json<Key>> {
    let seal = Seal::of(&app)?;
    let mut tx = with_password(&app, caller, body.password).await?;
    let mut key = [0u8; 20];
    rand::fill(&mut key);
    let saved = sqlx::query(
        "INSERT INTO two_factor (user_id, sealed_key) VALUES ($1, $2)
         ON CONFLICT (user_id) DO UPDATE SET sealed_key = EXCLUDED.sealed_key, last_step = 0
             WHERE NOT two_factor.is_on",
    )
    .bind(caller.user_id)
    .bind(seal.close(caller.user_id, &key)?)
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
    if is_on(&mut tx, caller.user_id).await? {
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
    if body.sign_out_others {
        sqlx::query("DELETE FROM sessions WHERE user_id = $1 AND id <> $2")
            .bind(caller.user_id)
            .bind(caller.session_id)
            .execute(&mut *tx)
            .await?;
        events::wake_user(&mut tx, caller.user_id).await?;
    }
    let codes = new_recovery_codes(&mut tx, caller.user_id).await?;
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

pub async fn turn_off(app: State, caller: Caller, Json(body): Json<Change>) -> Result<StatusCode> {
    let mut tx = with_both(&app, caller, body).await?;
    sqlx::query("DELETE FROM two_factor WHERE user_id = $1")
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// For the command line, when someone has lost their authenticator app and their recovery
/// codes. Returns whether it was on. Fails with `NotFound` if there is no such account.
pub async fn turn_off_for(db: &PgPool, username: &str) -> Result<bool> {
    let user_id: Uuid = sqlx::query_scalar("SELECT id FROM users WHERE username = $1")
        .bind(username)
        .fetch_one(db)
        .await?;
    let was_on: Option<bool> =
        sqlx::query_scalar("DELETE FROM two_factor WHERE user_id = $1 RETURNING is_on")
            .bind(user_id)
            .fetch_optional(db)
            .await?;
    Ok(was_on.unwrap_or(false))
}

#[cfg(test)]
mod tests {
    use super::*;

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
        let seal = |secret: u8| Seal(XChaCha20Poly1305::new(&[secret; 32].into()));
        let (ann, bob) = (Uuid::from_u128(1), Uuid::from_u128(2));
        let sealed = seal(1).close(ann, b"the key").unwrap();
        assert_ne!(sealed, seal(1).close(ann, b"the key").unwrap());
        assert!(!sealed.windows(7).any(|part| part == b"the key"));
        assert_eq!(seal(1).open(ann, &sealed).unwrap(), b"the key");
        assert!(seal(1).open(bob, &sealed).is_err());
        assert!(seal(2).open(ann, &sealed).is_err());
        assert!(seal(1).open(ann, &sealed[1..]).is_err());
        assert!(seal(1).open(ann, b"short").is_err());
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
