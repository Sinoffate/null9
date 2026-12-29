//! Security keys, such as a YubiKey, as the second step at sign-in (FIDO2). `webauthn-rs`
//! checks what a key signed. The way it is used is in `docs/decisions/0013`.

use std::{
    collections::HashMap,
    sync::{Mutex, MutexGuard},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, types::Json as Stored};
use time::OffsetDateTime;
use uuid::Uuid;
use webauthn_rs::prelude::{
    CreationChallengeResponse, PublicKeyCredential, RegisterPublicKeyCredential,
    RequestChallengeResponse, SecurityKey, SecurityKeyAuthentication, SecurityKeyRegistration, Url,
    Webauthn, WebauthnBuilder,
};

use crate::{
    App,
    auth::Caller,
    error::{Error, Result, is_duplicate},
    extract::{Json, Path},
    text,
    two_factor::{self, Change},
};

type State = axum::extract::State<App>;

const MOST_FOR_ONE_ACCOUNT: i64 = 10;
/// How long someone has to touch their key.
const TIME_TO_ANSWER: Duration = Duration::from_secs(5 * 60);
/// For one account. Asking for more drops the oldest.
const MOST_WAITING: usize = 20;

const NOT_SET_UP: Error =
    Error::Unavailable("This server is not set up for security keys. Ask the person who runs it.");
const START_AGAIN: Error =
    Error::Conflict("That took too long, or something changed. Start again.");

/// What a challenge was given out for. An answer counts for nothing else.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Purpose {
    SignIn,
    /// A change to the second step, from this session.
    Change(Uuid),
    /// Adding a key, from this session.
    Add(Uuid),
    /// An update of the server, from this session.
    Update(Uuid),
}

enum Task {
    Use(Box<SecurityKeyAuthentication>),
    Add {
        state: Box<SecurityKeyRegistration>,
        /// Whether the account had a second step then, which was given too.
        was_on: bool,
    },
}

struct Waiting {
    user_id: Uuid,
    purpose: Purpose,
    since: Instant,
    task: Task,
}

/// The challenges that wait for an answer. Only in memory, so they end with a restart.
#[derive(Default)]
struct Challenges(Mutex<HashMap<Uuid, Waiting>>);

impl Challenges {
    fn lock(&self) -> MutexGuard<'_, HashMap<Uuid, Waiting>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn add(&self, user_id: Uuid, purpose: Purpose, now: Instant, task: Task) -> Uuid {
        let mut all = self.lock();
        all.retain(|_, waiting| now.duration_since(waiting.since) < TIME_TO_ANSWER);
        let theirs = || all.iter().filter(|(_, waiting)| waiting.user_id == user_id);
        if theirs().count() >= MOST_WAITING {
            let oldest = theirs().min_by_key(|(_, waiting)| waiting.since).map(|(id, _)| *id);
            oldest.and_then(|id| all.remove(&id));
        }
        let id = Uuid::new_v4();
        all.insert(id, Waiting { user_id, purpose, since: now, task });
        id
    }

    /// Uses the challenge up, whether or not the answer turns out to be right.
    fn take(&self, id: Uuid, user_id: Uuid, purpose: Purpose, now: Instant) -> Option<Task> {
        let mut all = self.lock();
        let waiting = all.get(&id)?;
        if waiting.user_id != user_id || waiting.purpose != purpose {
            return None;
        }
        let waiting = all.remove(&id)?;
        (now.duration_since(waiting.since) < TIME_TO_ANSWER).then_some(waiting.task)
    }
}

pub struct SecurityKeys {
    /// `None` on a server that does not know its own domain name.
    checker: Option<Webauthn>,
    challenges: Challenges,
}

impl SecurityKeys {
    /// Keys are bound to `domain`. After a change of it, they no longer work.
    pub fn new(domain: Option<&str>) -> Self {
        Self { checker: domain.and_then(checker), challenges: Challenges::default() }
    }

    pub fn are_available(&self) -> bool {
        self.checker.is_some()
    }
}

fn checker(domain: &str) -> Option<Webauthn> {
    let origin = Url::parse(&format!("https://{domain}")).ok()?;
    // An IP address has no domain, and FIDO2 does not allow one.
    let name = origin.domain()?.to_owned();
    // The app writes the origin, so that check stops nobody. What counts is that the key
    // itself signs the hash of `name`.
    let builder = WebauthnBuilder::new(&name, &origin).ok()?;
    builder.rp_name("Null9").allow_any_port(true).build().ok()
}

/// What a security key has to sign, for the app to hand to it.
#[derive(Serialize)]
pub struct Challenge<T> {
    challenge_id: Uuid,
    #[serde(flatten)]
    options: T,
}

#[derive(Deserialize)]
pub struct Answer<T = PublicKeyCredential> {
    challenge_id: Uuid,
    credential: T,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Key {
    id: Uuid,
    name: String,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339::option")]
    last_used_at: Option<OffsetDateTime>,
}

pub async fn list(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<Key>> {
    let query = "SELECT id, name, created_at, last_used_at FROM security_keys
         WHERE user_id = $1 ORDER BY id";
    Ok(sqlx::query_as(query).bind(user_id).fetch_all(db).await?)
}

async fn stored(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<SecurityKey>> {
    let query = "SELECT credential FROM security_keys WHERE user_id = $1 ORDER BY id";
    let keys: Vec<Stored<SecurityKey>> =
        sqlx::query_scalar(query).bind(user_id).fetch_all(db).await?;
    Ok(keys.into_iter().map(|key| key.0).collect())
}

/// Asks for one of the account's keys. `None` if it has none that can be used.
pub async fn ask(
    app: &App,
    db: &mut PgConnection,
    user_id: Uuid,
    purpose: Purpose,
) -> Result<Option<Challenge<RequestChallengeResponse>>> {
    let Some(checker) = &app.security_keys.checker else { return Ok(None) };
    let keys = stored(db, user_id).await?;
    if keys.is_empty() {
        return Ok(None);
    }
    let (options, state) = checker
        .start_securitykey_authentication(&keys)
        .map_err(|e| Error::Internal(format!("cannot ask for a security key: {e}")))?;
    let task = Task::Use(Box::new(state));
    let challenge_id = app.security_keys.challenges.add(user_id, purpose, Instant::now(), task);
    Ok(Some(Challenge { challenge_id, options }))
}

/// Whether one of the account's keys signed the challenge, for this purpose. Holds once `db`
/// commits.
pub async fn check(
    app: &App,
    db: &mut PgConnection,
    user_id: Uuid,
    purpose: Purpose,
    answer: Answer,
) -> Result<bool> {
    let checker = app.security_keys.checker.as_ref().ok_or(NOT_SET_UP)?;
    let challenges = &app.security_keys.challenges;
    let task = challenges.take(answer.challenge_id, user_id, purpose, Instant::now());
    let Some(Task::Use(state)) = task else { return Ok(false) };
    // Checks the domain, the challenge, the signature and that someone touched the key.
    let Ok(used) = checker.finish_securitykey_authentication(&answer.credential, &state) else {
        return Ok(false);
    };
    // `webauthn-rs` compared the counter with the one from when the challenge was made. The
    // key may have been used or removed since.
    let updated = sqlx::query(
        "UPDATE security_keys SET counter = $3, last_used_at = now()
         WHERE user_id = $1 AND credential_id = $2 AND (counter < $3 OR (counter = 0 AND $3 = 0))",
    )
    .bind(user_id)
    .bind(used.cred_id().as_slice())
    .bind(i64::from(used.counter()))
    .execute(db)
    .await?;
    Ok(updated.rows_affected() == 1)
}

/// Starts adding a key. Takes the password, and the second step if there is one.
pub async fn start(
    app: State,
    caller: Caller,
    Json(body): Json<Change>,
) -> Result<Json<Challenge<CreationChallengeResponse>>> {
    let checker = app.security_keys.checker.as_ref().ok_or(NOT_SET_UP)?;
    let (mut tx, was_on) = two_factor::with_change_proof(&app, caller, body).await?;
    let (username, display_name): (String, String) =
        sqlx::query_as("SELECT username, display_name FROM users WHERE id = $1")
            .bind(caller.user_id)
            .fetch_one(&mut *tx)
            .await?;
    let keys = stored(&mut tx, caller.user_id).await?;
    let known = keys.iter().map(|key| key.cred_id().clone()).collect();
    let (options, state) = checker
        .start_securitykey_registration(
            caller.user_id,
            &username,
            &display_name,
            Some(known),
            None,
            None,
        )
        .map_err(|e| Error::Internal(format!("cannot add a security key: {e}")))?;
    tx.commit().await?;
    let task = Task::Add { state: Box::new(state), was_on };
    let purpose = Purpose::Add(caller.session_id);
    let challenges = &app.security_keys.challenges;
    let challenge_id = challenges.add(caller.user_id, purpose, Instant::now(), task);
    Ok(Json(Challenge { challenge_id, options }))
}

#[derive(Deserialize)]
pub struct Confirm {
    name: String,
    #[serde(flatten)]
    answer: Answer<RegisterPublicKeyCredential>,
    #[serde(default)]
    sign_out_others: bool,
}

/// Adds the key, once it has signed. The first second step of an account also gives it
/// recovery codes.
pub async fn confirm(
    app: State,
    caller: Caller,
    Json(body): Json<Confirm>,
) -> Result<Json<two_factor::RecoveryCodes>> {
    let checker = app.security_keys.checker.as_ref().ok_or(NOT_SET_UP)?;
    let name = text::line("The name", &body.name, 60)?;
    if name.is_empty() {
        return Err(Error::Invalid("Give the key a name.".into()));
    }
    let purpose = Purpose::Add(caller.session_id);
    let challenges = &app.security_keys.challenges;
    let task = challenges.take(body.answer.challenge_id, caller.user_id, purpose, Instant::now());
    let Some(Task::Add { state, was_on }) = task else { return Err(START_AGAIN) };
    let key = checker
        .finish_securitykey_registration(&body.answer.credential, &state)
        .map_err(|_| Error::SecurityKeyWrong)?;

    let mut tx = app.db.begin().await?;
    two_factor::hold(&mut tx, caller.user_id).await?;
    let is_on = two_factor::is_on(&mut tx, caller.user_id).await?;
    // Turned on since, perhaps to keep out whoever started this with only the password.
    if is_on && !was_on {
        return Err(START_AGAIN);
    }
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM security_keys WHERE user_id = $1")
        .bind(caller.user_id)
        .fetch_one(&mut *tx)
        .await?;
    if count >= MOST_FOR_ONE_ACCOUNT {
        return Err(Error::Conflict("You have 10 security keys. Remove one first."));
    }
    sqlx::query(
        "INSERT INTO security_keys (id, user_id, credential_id, credential, counter, name)
         VALUES ($1, $2, $3, $4, 0, $5)",
    )
    .bind(Uuid::now_v7())
    .bind(caller.user_id)
    .bind(key.cred_id().as_slice())
    .bind(Stored(&key))
    .bind(name)
    .execute(&mut *tx)
    .await
    .map_err(|e| match is_duplicate(&e) {
        true => Error::Conflict("That key was already added."),
        false => e.into(),
    })?;
    let codes = two_factor::turned_on(&mut tx, caller, is_on, body.sign_out_others).await?;
    tx.commit().await?;
    Ok(codes)
}

pub async fn remove(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Change>,
) -> Result<StatusCode> {
    let (mut tx, _) = two_factor::with_change_proof(&app, caller, body).await?;
    let removed = sqlx::query("DELETE FROM security_keys WHERE id = $1 AND user_id = $2")
        .bind(id)
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    if removed.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    two_factor::forget_recovery_codes_if_off(&mut tx, caller.user_id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_domain_name_will_do() {
        for right in ["voice.example.org", "Voice.Example.org", "localhost"] {
            assert!(SecurityKeys::new(Some(right)).are_available(), "{right}");
        }
        for wrong in [None, Some("192.0.2.1"), Some("not a name"), Some("")] {
            assert!(!SecurityKeys::new(wrong).are_available(), "{wrong:?}");
        }
    }

    #[test]
    fn a_challenge_ends_after_five_minutes_and_only_so_many_wait() {
        let checker = checker("voice.example.org").unwrap();
        let task = || {
            let (_, state) = checker
                .start_securitykey_registration(Uuid::nil(), "ann", "Ann", None, None, None)
                .unwrap();
            Task::Add { state: Box::new(state), was_on: false }
        };
        let (ann, bob) = (Uuid::from_u128(1), Uuid::from_u128(2));
        let all = Challenges::default();
        let start = Instant::now();
        let at = |seconds| start + Duration::from_secs(seconds);
        let take = |id, user, now| all.take(id, user, Purpose::SignIn, now).is_some();

        let id = all.add(ann, Purpose::SignIn, start, task());
        assert!(!take(id, bob, at(1)));
        assert!(all.take(id, ann, Purpose::Change(bob), at(1)).is_none());
        assert!(take(id, ann, at(299)) && !take(id, ann, at(299)));
        let id = all.add(ann, Purpose::SignIn, start, task());
        assert!(!take(id, ann, at(300)));

        let theirs = all.add(bob, Purpose::SignIn, start, task());
        let ids: Vec<Uuid> =
            (0..21).map(|n| all.add(ann, Purpose::SignIn, at(n), task())).collect();
        assert!(!take(ids[0], ann, at(30)) && take(ids[1], ann, at(30)));
        assert!(take(theirs, bob, at(30)));
        // Old ones do not pile up.
        all.add(bob, Purpose::SignIn, at(1_000), task());
        assert_eq!(all.lock().len(), 1);
    }
}
