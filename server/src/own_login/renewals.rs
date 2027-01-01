//! Asks the login service once an hour, for each session of a tied account, whether that
//! person may still be here.

use std::time::Duration;

use futures_util::{FutureExt, future::join_all};
use tokio::time::{MissedTickBehavior, interval};
use uuid::Uuid;

use super::{
    service::{Person, Problem, Renewed, Service},
    ties::{self, HOURS_WITHOUT},
};
use crate::{App, error::Result, events};

const AT_ONCE: i64 = 20;
/// After a renewal that failed.
const AGAIN_SECS: f64 = 5.0 * 60.0;
/// Longer than one takes, in case the server stops in the middle.
const HANDS_OFF_SECS: f64 = 60.0;
const ERRORS_TO_REST: i32 = 3;
const WITHIN_MINUTES: i32 = 15;

/// Within the hour, but at a random time, so that the login service gets them spread out.
pub fn next_in() -> f64 {
    rand::random_range(50.0 * 60.0..60.0 * 60.0)
}

pub async fn watch(app: App) {
    let every = app.own_login.service.as_ref().map(|service| service.settings.look_every);
    let mut looks = interval(every.unwrap_or(Duration::from_secs(60)));
    looks.set_missed_tick_behavior(MissedTickBehavior::Delay);
    loop {
        looks.tick().await;
        if let Err(error) = look(&app).await {
            tracing::warn!(?error, "could not renew sign-ins, trying again");
        }
    }
}

async fn look(app: &App) -> Result<()> {
    // Without a login service too: nobody can confirm those sign-ins then.
    rest_unconfirmed(app).await?;
    let query = "SELECT session_id FROM login_renewals WHERE ends_at <= now()";
    let over: Vec<Uuid> = sqlx::query_scalar(query).fetch_all(&app.db).await?;
    if !over.is_empty() {
        ties::end_these(&app.db, &over).await?;
    }
    let Some(service) = super::on(app, &app.db).await? else { return Ok(()) };
    loop {
        let due = due(app, service).await?;
        let is_all = (due.len() as i64) < AT_ONCE;
        for renewed in join_all(due.into_iter().map(|one| renew(app, service, one).boxed())).await {
            if let Err(error) = renewed {
                tracing::warn!(?error, "could not renew a sign-in, trying again");
            }
        }
        if is_all {
            return Ok(());
        }
    }
}

async fn rest_unconfirmed(app: &App) -> Result<()> {
    let sessions: Vec<Uuid> = sqlx::query_scalar(
        "SELECT r.session_id FROM login_renewals r JOIN sessions s ON s.id = r.session_id
         WHERE r.confirmed_at < now() - make_interval(hours => $1) AND s.expires_at > now()",
    )
    .bind(HOURS_WITHOUT)
    .fetch_all(&app.db)
    .await?;
    rest(app, &sessions).await
}

/// Until the login service says yes again, nothing takes these sessions.
async fn rest(app: &App, sessions: &[Uuid]) -> Result<()> {
    if sessions.is_empty() {
        return Ok(());
    }
    let mut tx = app.db.begin().await?;
    let people: Vec<Uuid> = sqlx::query_scalar(
        "UPDATE sessions SET resting_until = expires_at, expires_at = '-infinity'
         WHERE id = ANY($1) AND expires_at > now() RETURNING user_id",
    )
    .bind(sessions)
    .fetch_all(&mut *tx)
    .await?;
    for user_id in people {
        events::wake_user(&mut tx, user_id).await?;
    }
    tx.commit().await?;
    Ok(())
}

#[derive(sqlx::FromRow)]
struct Due {
    session_id: Uuid,
    user_id: Uuid,
    sealed_token: Vec<u8>,
    issuer: String,
    subject: String,
}

/// Those whose time has come. Nobody else gets them for a minute, because a token that is used
/// twice can end the whole sign-in.
async fn due(app: &App, service: &Service) -> Result<Vec<Due>> {
    Ok(sqlx::query_as(
        "WITH due AS (
             SELECT r.session_id, s.user_id, t.issuer, t.subject
             FROM login_renewals r JOIN sessions s ON s.id = r.session_id
             JOIN login_ties t ON t.user_id = s.user_id
             WHERE r.next_at <= now() AND s.lasts_until > now() AND t.issuer = $1
             ORDER BY r.next_at LIMIT $2 FOR UPDATE OF r SKIP LOCKED)
         UPDATE login_renewals r SET next_at = now() + make_interval(secs => $3)
         FROM due WHERE r.session_id = due.session_id
         RETURNING r.session_id, due.user_id, r.sealed_token, due.issuer, due.subject",
    )
    .bind(service.settings.issuer())
    .bind(AT_ONCE)
    .bind(HANDS_OFF_SECS)
    .fetch_all(&app.db)
    .await?)
}

async fn renew(app: &App, service: &Service, due: Due) -> Result<()> {
    let Some(token) = ties::open(app, due.session_id, &due.sealed_token)? else {
        tracing::error!("cannot read a renewal token: was NULL9_TWO_FACTOR_KEY changed?");
        return again(app, &due, false).await;
    };
    let person = Person { issuer: due.issuer.clone(), subject: due.subject.clone() };
    match service.renew(token, &person).await {
        Renewed::Yes { token, is_right } => {
            let sealed = match token {
                Some(token) => ties::seal(app, due.session_id, &token)?,
                None => due.sealed_token.clone(),
            };
            // First of all, because the old one may be worth nothing now.
            save(app, &due, &sealed).await?;
            let due = Due { sealed_token: sealed, ..due };
            if is_right {
                confirm(app, &due).await
            } else {
                tracing::warn!("the login service renewed a sign-in with an answer that is wrong");
                again(app, &due, false).await
            }
        }
        Renewed::No => {
            // Unless the person signed in again meanwhile.
            let query = "SELECT EXISTS (SELECT FROM login_renewals
                 WHERE session_id = $1 AND sealed_token = $2)";
            let is_same: bool = sqlx::query_scalar(query)
                .bind(due.session_id)
                .bind(&due.sealed_token)
                .fetch_one(&app.db)
                .await?;
            if is_same { ties::end_these(&app.db, &[due.session_id]).await } else { Ok(()) }
        }
        Renewed::Failed(problem) => {
            tracing::warn!(%problem, "could not renew a sign-in");
            let is_server_error = problem == Problem::ServerError;
            again(app, &due, is_server_error).await?;
            if is_server_error { rest_if_only_theirs(app, service, &due).await } else { Ok(()) }
        }
    }
}

/// Tries for a while, because nothing else has the new token.
async fn save(app: &App, due: &Due, sealed: &[u8]) -> Result<()> {
    let mut tries = 0;
    loop {
        let saved = sqlx::query(
            "UPDATE login_renewals SET sealed_token = $3
             WHERE session_id = $1 AND sealed_token = $2",
        )
        .bind(due.session_id)
        .bind(&due.sealed_token)
        .bind(sealed)
        .execute(&app.db)
        .await;
        match saved {
            Ok(_) => return Ok(()),
            Err(error) if tries == 5 => return Err(error.into()),
            Err(_) => tries += 1,
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
}

/// The login service said yes. A session that rested goes on.
async fn confirm(app: &App, due: &Due) -> Result<()> {
    let mut tx = app.db.begin().await?;
    let confirmed = sqlx::query(
        "UPDATE login_renewals SET confirmed_at = now(), renewed_at = now(), server_errors = '{}',
             next_at = now() + make_interval(secs => $3)
         WHERE session_id = $1 AND sealed_token = $2",
    )
    .bind(due.session_id)
    .bind(&due.sealed_token)
    .bind(next_in())
    .execute(&mut *tx)
    .await?;
    if confirmed.rows_affected() == 1 {
        sqlx::query(
            "UPDATE sessions SET expires_at = resting_until, resting_until = NULL
             WHERE id = $1 AND resting_until IS NOT NULL",
        )
        .bind(due.session_id)
        .execute(&mut *tx)
        .await?;
    }
    tx.commit().await?;
    Ok(())
}

async fn again(app: &App, due: &Due, is_server_error: bool) -> Result<()> {
    sqlx::query(
        "UPDATE login_renewals SET next_at = now() + make_interval(secs => $3),
             server_errors = ARRAY(SELECT at FROM unnest(
                     CASE WHEN $4 THEN server_errors || now() ELSE server_errors END) AS at
                 WHERE at > now() - make_interval(mins => $5))
         WHERE session_id = $1 AND sealed_token = $2",
    )
    .bind(due.session_id)
    .bind(&due.sealed_token)
    .bind(AGAIN_SECS)
    .bind(is_server_error)
    .bind(WITHIN_MINUTES)
    .execute(&app.db)
    .await?;
    Ok(())
}

/// Some login services answer with an error of their own for someone who was removed. If it
/// works for others meanwhile, this session doesn't wait for the 24 hours.
async fn rest_if_only_theirs(app: &App, service: &Service, due: &Due) -> Result<()> {
    let is_theirs: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM login_renewals
                 WHERE session_id = $1 AND cardinality(server_errors) >= $3)
             AND EXISTS (SELECT FROM login_renewals r JOIN sessions s ON s.id = r.session_id
                 WHERE s.user_id <> $2 AND r.renewed_at > now() - make_interval(mins => $4))",
    )
    .bind(due.session_id)
    .bind(due.user_id)
    .bind(ERRORS_TO_REST)
    .bind(WITHIN_MINUTES)
    .fetch_one(&app.db)
    .await?;
    if is_theirs && service.fetch_keys().await.is_ok() {
        rest(app, &[due.session_id]).await?;
    }
    Ok(())
}
