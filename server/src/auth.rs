//! Passwords, sessions and the check that runs on every signed-in request.

use std::{
    net::{IpAddr, SocketAddr},
    sync::{Arc, LazyLock},
};

use argon2::{
    Argon2,
    password_hash::{PasswordHasher, PasswordVerifier, phc::PasswordHash},
};
use axum::{
    extract::{ConnectInfo, FromRequestParts},
    http::{header::AUTHORIZATION, request::Parts},
};
use base64::{Engine, prelude::BASE64_URL_SAFE_NO_PAD};
use sha2::{Digest, Sha256};
use sqlx::PgConnection;
use tokio::{sync::Semaphore, task::spawn_blocking};
use uuid::Uuid;

use crate::{
    App,
    error::{Error, Result},
};

/// A random value that cannot be guessed.
pub fn secret<const BYTES: usize>() -> String {
    let mut bytes = [0u8; BYTES];
    rand::fill(&mut bytes);
    BASE64_URL_SAFE_NO_PAD.encode(bytes)
}

/// Tokens are random, so a fast hash is enough to make a stolen database useless
/// for signing in.
pub fn hash_token(token: &str) -> Vec<u8> {
    Sha256::digest(token.as_bytes()).to_vec()
}

/// Takes a while: request handlers use `hash_password` instead.
pub fn hash_password_now(password: &str) -> Result<String> {
    // The defaults are Argon2id with 19 MiB and 2 passes.
    Argon2::default()
        .hash_password(password.as_bytes())
        .map(|hash| hash.to_string())
        .map_err(|e| Error::Internal(format!("password hashing failed: {e}")))
}

/// Runs `work` away from the async threads, a few at a time, because each
/// password hash uses 19 MiB and a noticeable slice of CPU.
async fn slowly<T: Send + 'static>(
    slots: &Arc<Semaphore>,
    work: impl FnOnce() -> T + Send + 'static,
) -> Result<T> {
    let permit = Arc::clone(slots)
        .acquire_owned()
        .await
        .map_err(|_| Error::Unavailable("The server is stopping."))?;
    // The work keeps the permit, because it runs on even if the client goes away.
    spawn_blocking(move || {
        let _permit = permit;
        work()
    })
    .await
    .map_err(|e| Error::Internal(e.to_string()))
}

pub async fn hash_password(app: &App, password: String) -> Result<String> {
    slowly(&app.password_slots, move || hash_password_now(&password)).await?
}

/// Checks a password. Takes as long when there is no such account, so that the
/// delay does not show which usernames exist.
pub async fn verify_password(app: &App, password: String, stored: Option<String>) -> Result<bool> {
    static NOBODY: LazyLock<String> =
        LazyLock::new(|| hash_password_now("no such account").unwrap_or_default());
    slowly(&app.password_slots, move || {
        let exists = stored.is_some();
        let stored = stored.unwrap_or_else(|| NOBODY.clone());
        let matches = PasswordHash::new(&stored)
            .is_ok_and(|h| Argon2::default().verify_password(password.as_bytes(), &h).is_ok());
        exists && matches
    })
    .await
}

/// Creates a session and returns its token, which is not stored anywhere.
pub async fn start_session(
    db: &mut PgConnection,
    user_id: Uuid,
    device_name: &str,
) -> Result<String> {
    let token = secret::<32>();
    sqlx::query(
        "INSERT INTO sessions (id, user_id, token_hash, device_name, expires_at)
         VALUES ($1, $2, $3, $4, now() + interval '30 days')",
    )
    .bind(Uuid::now_v7())
    .bind(user_id)
    .bind(hash_token(&token))
    .bind(device_name)
    .execute(db)
    .await?;
    Ok(token)
}

/// The person and device behind a request.
#[derive(Clone, Copy)]
pub struct Caller {
    pub user_id: Uuid,
    pub session_id: Uuid,
}

/// The token that came with a request.
pub fn token(parts: &Parts) -> Option<&str> {
    parts.headers.get(AUTHORIZATION)?.to_str().ok()?.strip_prefix("Bearer ")
}

/// Knows only people with an account. Guests have a `GuestCaller`, so nothing is open to
/// them unless it asks for that one.
impl FromRequestParts<App> for Caller {
    type Rejection = Error;

    async fn from_request_parts(parts: &mut Parts, app: &App) -> Result<Self> {
        let token = token(parts).ok_or(Error::Unauthorized("Sign in first."))?;
        let row: Option<(Uuid, Uuid, bool)> = sqlx::query_as(
            "SELECT id, user_id, last_used_at < now() - interval '1 hour'
             FROM sessions WHERE token_hash = $1 AND expires_at > now()",
        )
        .bind(hash_token(token))
        .fetch_optional(&app.db)
        .await?;
        let (session_id, user_id, stale) =
            row.ok_or(Error::Unauthorized("Your session has ended. Sign in again."))?;
        app.limits.request(user_id)?;
        if stale {
            sqlx::query(
                "UPDATE sessions SET last_used_at = now(), expires_at = now() + interval '30 days'
                 WHERE id = $1",
            )
            .bind(session_id)
            .execute(&app.db)
            .await?;
        }
        Ok(Self { user_id, session_id })
    }
}

/// The address a request came from, looking past our own proxy.
pub struct ClientAddress(pub IpAddr);

impl FromRequestParts<App> for ClientAddress {
    type Rejection = Error;

    async fn from_request_parts(parts: &mut Parts, app: &App) -> Result<Self> {
        let ConnectInfo(peer) = ConnectInfo::<SocketAddr>::from_request_parts(parts, app)
            .await
            .map_err(|_| Error::Internal("no peer address".into()))?;
        let forwarded = parts
            .headers
            .get_all("x-forwarded-for")
            .iter()
            .filter_map(|value| value.to_str().ok())
            .flat_map(|value| value.split(','))
            .map(|part| part.trim().parse().ok());
        Ok(Self(client_address(peer.ip(), forwarded, &app.config.trusted_proxies)))
    }
}

/// Only believes the header as far as our own proxies vouch for it, because a
/// client can send any header it likes.
fn client_address(
    peer: IpAddr,
    forwarded: impl DoubleEndedIterator<Item = Option<IpAddr>>,
    trusted: &[IpAddr],
) -> IpAddr {
    let mut address = peer.to_canonical();
    for next in forwarded.rev() {
        match next {
            Some(next) if trusted.contains(&address) => address = next.to_canonical(),
            _ => break,
        }
    }
    address
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_trusted_proxies_can_name_another_address() {
        let ip = |s: &str| s.parse::<IpAddr>().unwrap();
        let header = [Some(ip("1.1.1.1")), Some(ip("2.2.2.2"))];
        let proxy = [ip("127.0.0.1")];
        assert_eq!(client_address(ip("9.9.9.9"), header.into_iter(), &proxy), ip("9.9.9.9"));
        assert_eq!(client_address(ip("127.0.0.1"), header.into_iter(), &proxy), ip("2.2.2.2"));
        assert_eq!(client_address(ip("127.0.0.1"), [None].into_iter(), &proxy), ip("127.0.0.1"));
    }

    #[tokio::test]
    async fn a_dropped_request_keeps_its_slot_until_the_work_is_done() {
        let slots = Arc::new(Semaphore::new(1));
        let (finish, finished) = std::sync::mpsc::channel::<()>();
        let (started, mut starts) = tokio::sync::mpsc::unbounded_channel();
        let request = tokio::spawn({
            let slots = slots.clone();
            async move {
                slowly(&slots, move || {
                    started.send(()).unwrap();
                    let _ = finished.recv();
                })
                .await
            }
        });
        starts.recv().await.unwrap();
        request.abort();
        assert!(request.await.unwrap_err().is_cancelled());
        assert_eq!(slots.available_permits(), 0);
        finish.send(()).unwrap();
        assert!(slowly(&slots, || true).await.unwrap());
    }

    #[test]
    fn passwords_are_stored_as_salted_argon2id() {
        let hash = || hash_password_now("correct horse").unwrap();
        let (a, b) = (hash(), hash());
        assert!(a.starts_with("$argon2id$v=19$m=19456,t=2,p=1$"), "{a}");
        assert_ne!(a, b);
    }
}
