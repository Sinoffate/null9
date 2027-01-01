//! Which accounts are tied to the login service, and the sessions that depend on it.

use axum::http::StatusCode;
use sqlx::{PgConnection, PgPool, types::time::OffsetDateTime};
use uuid::Uuid;

use super::service::{Person, SignIn};
use crate::{
    App, auth,
    error::{Error, Result, is_duplicate},
    events,
    two_factor::Seal,
};

/// How long a session goes on without a yes from the login service.
pub const HOURS_WITHOUT: i32 = 24;
const CODES_LAST_DAYS: i32 = 7;

/// Why a session is over, for the app that had it.
#[derive(Clone, Copy)]
pub enum Reason {
    ServiceSaidNo,
    /// The account was tied, on another device.
    Tied,
    /// The host tied everyone off, for a new login service.
    ServiceChanged,
}

impl Reason {
    fn name(self) -> &'static str {
        match self {
            Self::ServiceSaidNo => "login_service_ended",
            Self::Tied => "account_tied",
            Self::ServiceChanged => "login_service_changed",
        }
    }
}

/// What to tell an app whose session is no good.
pub async fn why_not(db: &PgPool, token_hash: &[u8]) -> Result<Error> {
    const NO: StatusCode = StatusCode::UNAUTHORIZED;
    let (is_resting, reason): (bool, Option<String>) = sqlx::query_as(
        "SELECT EXISTS (SELECT FROM sessions WHERE token_hash = $1 AND resting_until > now()),
             (SELECT reason FROM ended_sessions WHERE token_hash = $1)",
    )
    .bind(token_hash)
    .fetch_one(db)
    .await?;
    if is_resting {
        return Ok(Error::Refused(
            NO,
            "session_resting",
            "Your login service can't confirm your sign-in right now.",
        ));
    }
    Ok(match reason.as_deref() {
        Some("login_service_ended") => {
            Error::Refused(NO, "login_service_ended", "Your login service ended this sign-in.")
        }
        Some("account_tied") => Error::Refused(
            NO,
            "account_tied",
            "This account was tied to the login service. Sign in with that.",
        ),
        Some("login_service_changed") => Error::Refused(
            NO,
            "login_service_changed",
            "This server has a new login service. Ask the person who runs it for a code.",
        ),
        _ => Error::Unauthorized("Your session has ended. Sign in again."),
    })
}

pub fn purpose(session_id: Uuid) -> Vec<u8> {
    [b"null9 renewal token v1", session_id.as_bytes().as_slice()].concat()
}

pub fn seal(app: &App, session_id: Uuid, token: &str) -> Result<Vec<u8>> {
    Seal::of(app)?.close(&purpose(session_id), token.as_bytes())
}

/// `None` if the key was changed, or the row is not from this session.
pub fn open(app: &App, session_id: Uuid, sealed: &[u8]) -> Result<Option<String>> {
    let opened = Seal::of(app)?.try_open(&purpose(session_id), sealed);
    Ok(opened.and_then(|token| String::from_utf8(token).ok()))
}

/// Seals every renewal token with another key. Returns how many.
pub async fn reseal(db: &mut PgConnection, old: &Seal, new: &Seal) -> Result<usize> {
    let rows: Vec<(Uuid, Vec<u8>)> =
        sqlx::query_as("SELECT session_id, sealed_token FROM login_renewals FOR UPDATE")
            .fetch_all(&mut *db)
            .await?;
    let mut count = 0;
    for (session_id, sealed) in rows {
        let purpose = purpose(session_id);
        if new.try_open(&purpose, &sealed).is_some() {
            continue;
        }
        let Some(token) = old.try_open(&purpose, &sealed) else { continue };
        sqlx::query("UPDATE login_renewals SET sealed_token = $2 WHERE session_id = $1")
            .bind(session_id)
            .bind(new.close(&purpose, &token)?)
            .execute(&mut *db)
            .await?;
        count += 1;
    }
    Ok(count)
}

/// Whose account this person has here.
pub async fn account_of(db: &mut PgConnection, person: &Person) -> Result<Option<Uuid>> {
    let query = "SELECT user_id FROM login_ties WHERE issuer = $1 AND subject = $2";
    let found = sqlx::query_scalar(query).bind(&person.issuer).bind(&person.subject);
    Ok(found.fetch_optional(db).await?)
}

/// Whom this account is tied to.
pub async fn person_of(db: &mut PgConnection, user_id: Uuid) -> Result<Option<Person>> {
    let query = "SELECT issuer, subject FROM login_ties WHERE user_id = $1";
    let found: Option<(String, String)> =
        sqlx::query_as(query).bind(user_id).fetch_optional(db).await?;
    Ok(found.map(|(issuer, subject)| Person { issuer, subject }))
}

pub const HAS_ONE: Error = Error::Refused(
    StatusCode::CONFLICT,
    "login_has_account",
    "Another account here is tied to this login.",
);

/// From here on, only the login service lets this person in.
pub async fn tie(db: &mut PgConnection, user_id: Uuid, person: &Person) -> Result<()> {
    let tied = sqlx::query("INSERT INTO login_ties (user_id, issuer, subject) VALUES ($1, $2, $3)")
        .bind(user_id)
        .bind(&person.issuer)
        .bind(&person.subject)
        .execute(&mut *db)
        .await;
    match tied {
        Err(error) if is_duplicate(&error) => return Err(HAS_ONE),
        other => other?,
    };
    // An empty one fits no password.
    sqlx::query("UPDATE users SET password_hash = '' WHERE id = $1")
        .bind(user_id)
        .execute(&mut *db)
        .await?;
    forget_code(db, user_id).await
}

pub async fn forget_code(db: &mut PgConnection, user_id: Uuid) -> Result<()> {
    sqlx::query("DELETE FROM tie_codes WHERE user_id = $1").bind(user_id).execute(db).await?;
    Ok(())
}

/// Returns whether there was a tie.
pub async fn untie(db: &mut PgConnection, user_id: Uuid) -> Result<bool> {
    let query = "DELETE FROM login_ties WHERE user_id = $1";
    Ok(sqlx::query(query).bind(user_id).execute(db).await?.rows_affected() == 1)
}

/// Ends all sessions of someone, or all but one.
pub async fn end_sessions(
    db: &mut PgConnection,
    user_id: Uuid,
    but: Option<Uuid>,
    reason: Reason,
) -> Result<()> {
    sqlx::query(
        "WITH ended AS (
             DELETE FROM sessions WHERE user_id = $1 AND id IS DISTINCT FROM $2
             RETURNING token_hash)
         INSERT INTO ended_sessions (token_hash, reason) SELECT token_hash, $3 FROM ended",
    )
    .bind(user_id)
    .bind(but)
    .bind(reason.name())
    .execute(&mut *db)
    .await?;
    events::wake_user(db, user_id).await
}

/// Ends the sessions that the login service said no to.
pub async fn end_these(db: &PgPool, sessions: &[Uuid]) -> Result<()> {
    let mut tx = db.begin().await?;
    let people: Vec<Uuid> = sqlx::query_scalar(
        "WITH ended AS (
             DELETE FROM sessions WHERE id = ANY($1) RETURNING token_hash, user_id),
         kept AS (
             INSERT INTO ended_sessions (token_hash, reason) SELECT token_hash, $2 FROM ended)
         SELECT DISTINCT user_id FROM ended",
    )
    .bind(sessions)
    .bind(Reason::ServiceSaidNo.name())
    .fetch_all(&mut *tx)
    .await?;
    for user_id in &people {
        events::wake_user(&mut tx, *user_id).await?;
    }
    tx.commit().await?;
    if !people.is_empty() {
        tracing::info!("a sign-in ended because the login service said so");
    }
    Ok(())
}

/// For sessions whose person is just proving anew who they are. The next renewal comes at once
/// and ends them if the person was removed. Without the proof they end in 10 minutes, and
/// starting again puts nothing off.
pub async fn end_soon(db: &PgPool, sessions: &[Uuid]) -> Result<()> {
    sqlx::query(
        // One that is under way has at most a minute left there, and nothing may use its token.
        "UPDATE login_renewals
         SET next_at = CASE WHEN next_at > now() + interval '1 minute' THEN now() ELSE next_at END,
             ends_at = coalesce(ends_at, now() + interval '10 minutes')
         WHERE session_id = ANY($1)",
    )
    .bind(sessions)
    .execute(db)
    .await?;
    Ok(())
}

/// One sign-in of this person ended, and the login service never named the ones of these
/// sessions. It may be another device's, so they are renewed at once and not ended.
pub async fn ask_soon(db: &PgPool, issuer: &str, subject: &str) -> Result<()> {
    sqlx::query(
        // As in `end_soon`, one that is under way stays alone.
        "UPDATE login_renewals r SET next_at = now()
         FROM sessions s JOIN login_ties t ON t.user_id = s.user_id
         WHERE s.id = r.session_id AND t.issuer = $1 AND t.subject = $2
             AND r.service_session IS NULL AND r.next_at > now() + interval '1 minute'",
    )
    .bind(issuer)
    .bind(subject)
    .execute(db)
    .await?;
    Ok(())
}

/// The session belongs to this newer sign-in of the same person from now on.
pub async fn goes_on_with(db: &mut PgConnection, session_id: Uuid, sign_in: &SignIn) -> Result<()> {
    sqlx::query(
        "UPDATE login_renewals SET ends_at = NULL,
             service_session = coalesce($2, service_session)
         WHERE session_id = $1",
    )
    .bind(session_id)
    .bind(&sign_in.session)
    .execute(db)
    .await?;
    Ok(())
}

const NOTHING_TO_RENEW: Error = Error::Unavailable(
    "The login service gives nothing to renew this sign-in with. Ask the person who runs this \
     server.",
);

/// Starts a session that has to be renewed at the login service. `before` is the token of a
/// session of the same account that goes on instead: a device for private messages is bound to
/// its session.
pub async fn start_session(
    app: &App,
    db: &mut PgConnection,
    user_id: Uuid,
    device_name: &str,
    before: Option<[u8; 32]>,
    sign_in: &SignIn,
) -> Result<String> {
    let before: Option<Uuid> = sqlx::query_scalar(
        "SELECT id FROM sessions
         WHERE token_hash = $1 AND user_id = $2 AND lasts_until > now() FOR UPDATE",
    )
    .bind(before)
    .bind(user_id)
    .fetch_optional(&mut *db)
    .await?;
    let (session_id, token) = match before {
        Some(id) => (id, auth::new_token(db, id).await?),
        None => auth::start_session_as(db, user_id, device_name).await?,
    };
    // Live connections with the old token end.
    events::wake_user(db, user_id).await?;
    keep_renewal(app, db, session_id, sign_in).await?;
    Ok(token)
}

/// Sessions of tied accounts never go without this.
pub async fn keep_renewal(
    app: &App,
    db: &mut PgConnection,
    session_id: Uuid,
    sign_in: &SignIn,
) -> Result<()> {
    let token = sign_in.renewal.as_deref().ok_or(NOTHING_TO_RENEW)?;
    sqlx::query("DELETE FROM login_renewals WHERE session_id = $1")
        .bind(session_id)
        .execute(&mut *db)
        .await?;
    sqlx::query(
        "INSERT INTO login_renewals (session_id, sealed_token, service_session, next_at)
         VALUES ($1, $2, $3, now() + make_interval(secs => $4))",
    )
    .bind(session_id)
    .bind(seal(app, session_id, token)?)
    .bind(&sign_in.session)
    .bind(super::renewals::next_in())
    .execute(db)
    .await?;
    Ok(())
}

/// Whether nobody else who can host has a password of their own.
pub async fn is_last_host(db: &mut PgConnection, user_id: Uuid) -> Result<bool> {
    let query = "SELECT EXISTS (SELECT FROM users
                 WHERE id = $1 AND is_admin AND password_hash <> '')
             AND NOT EXISTS (SELECT FROM users
                 WHERE id <> $1 AND is_admin AND password_hash <> '')";
    Ok(sqlx::query_scalar(query).bind(user_id).fetch_one(db).await?)
}

/// Whose code this is, if it still works.
pub async fn owner_of_code(db: &mut PgConnection, code: &str) -> Result<Option<Uuid>> {
    let found = sqlx::query_scalar(
        "SELECT user_id FROM tie_codes WHERE code_hash = $1 AND expires_at > now()",
    );
    Ok(found.bind(auth::hash_token(&simplify(code))).fetch_optional(db).await?)
}

/// Capitals, spaces and dashes make no difference.
fn simplify(code: &str) -> String {
    let ignored = |c: char| c.is_whitespace() || c == '-';
    code.chars().filter(|c| !ignored(*c)).collect::<String>().to_ascii_lowercase()
}

/// For the command line, before another login service comes. Everyone who was tied is signed
/// out, and gets a code to tie their account with. Returns the usernames and the codes, which
/// are not kept.
pub async fn untie_all(db: &PgPool) -> Result<Vec<(String, String)>> {
    let mut tx = db.begin().await?;
    let tied: Vec<(Uuid, String)> = sqlx::query_as(
        "SELECT u.id, u.username FROM users u JOIN login_ties t ON t.user_id = u.id
         ORDER BY u.username FOR UPDATE OF u",
    )
    .fetch_all(&mut *tx)
    .await?;
    let mut codes = Vec::new();
    for (user_id, username) in tied {
        untie(&mut tx, user_id).await?;
        end_sessions(&mut tx, user_id, None, Reason::ServiceChanged).await?;
        let code = format!("{:032x}", rand::random::<u128>());
        sqlx::query(
            "INSERT INTO tie_codes (user_id, code_hash, expires_at)
             VALUES ($1, $2, now() + make_interval(days => $3))
             ON CONFLICT (user_id) DO UPDATE
             SET code_hash = EXCLUDED.code_hash, expires_at = EXCLUDED.expires_at",
        )
        .bind(user_id)
        .bind(auth::hash_token(&code))
        .bind(CODES_LAST_DAYS)
        .execute(&mut *tx)
        .await?;
        let parts: Vec<&str> = (0..32).step_by(4).filter_map(|at| code.get(at..at + 4)).collect();
        codes.push((username, parts.join("-")));
    }
    tx.commit().await?;
    Ok(codes)
}

/// An account that depends on the login service, for whoever runs this server.
#[derive(serde::Serialize, sqlx::FromRow)]
pub struct Tied {
    user_id: Uuid,
    username: String,
    #[serde(with = "time::serde::rfc3339")]
    tied_at: OffsetDateTime,
    /// Whether a device of theirs waits for the login service right now.
    is_resting: bool,
}

pub async fn list(db: &PgPool) -> Result<Vec<Tied>> {
    let query = "SELECT t.user_id, u.username, t.tied_at, EXISTS (SELECT FROM sessions s
             WHERE s.user_id = u.id AND s.resting_until > now()) AS is_resting
         FROM login_ties t JOIN users u ON u.id = t.user_id ORDER BY u.username";
    Ok(sqlx::query_as(query).fetch_all(db).await?)
}
