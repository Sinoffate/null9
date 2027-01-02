//! A countdown in a voice channel, which can repeat with breaks. The server only keeps when
//! it began and how long it takes. Each app counts down by itself and plays its own sound.
//!
//! When a call is split into teams, the timer of that channel is the one of every team.

use std::{
    collections::HashSet,
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App, access,
    auth::Caller,
    calls::Seen,
    error::{Error, Result, invalid},
    extract::{Json, Path},
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

const MOST_ROUNDS: i32 = 20;

/// How long apps are told that time is up, or who stopped it.
const SHOWN_AFTER_END: Duration = Duration::from_secs(60);
const SHOWN_AFTER_STOP: Duration = Duration::from_secs(10);

/// How long the channel and its teams are empty before the timer goes. Moving to a team
/// takes a few seconds, in which nobody may be in any of them.
const EMPTY_FOR: Duration = Duration::from_secs(30);

/// This server's clock, so that an app can tell how far off its own is.
#[derive(Serialize)]
pub struct Clock {
    /// In milliseconds since 1970.
    now: i64,
}

pub async fn clock() -> Json<Clock> {
    Json(Clock { now: milliseconds(OffsetDateTime::now_utc()) })
}

fn milliseconds(at: OffsetDateTime) -> i64 {
    (at.unix_timestamp_nanos() / 1_000_000) as i64
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Start {
    #[serde(default)]
    name: String,
    round_seconds: i32,
    #[serde(default)]
    break_seconds: i32,
    #[serde(default = "one")]
    rounds: i32,
}

fn one() -> i32 {
    1
}

impl Start {
    fn check(&mut self) -> Result<()> {
        if !self.name.trim().is_empty() {
            self.name = text::name("The name of the timer", &self.name, 40)?;
        } else {
            self.name.clear();
        }
        if !(60..=4 * 60 * 60).contains(&self.round_seconds) {
            return invalid("round_seconds must be from 60 to 14400.");
        }
        if !(0..=60 * 60).contains(&self.break_seconds) {
            return invalid("break_seconds must be from 0 to 3600.");
        }
        if !(1..=MOST_ROUNDS).contains(&self.rounds) {
            return invalid(format!("rounds must be from 1 to {MOST_ROUNDS}."));
        }
        Ok(())
    }

    /// There is no break after the last round.
    fn takes(&self) -> time::Duration {
        let seconds = self.rounds * self.round_seconds + (self.rounds - 1) * self.break_seconds;
        time::Duration::seconds(seconds.into())
    }
}

/// The channel that has the timer: this one, or the one that it is a team of.
async fn place_of(db: &mut PgConnection, channel_id: Uuid) -> Result<Uuid> {
    let split_from: Option<Uuid> =
        sqlx::query_scalar("SELECT split_from FROM teams WHERE channel_id = $1")
            .bind(channel_id)
            .fetch_optional(db)
            .await?;
    Ok(split_from.unwrap_or(channel_id))
}

/// For everyone in the call.
pub async fn start(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(mut body): Json<Start>,
) -> Result<StatusCode> {
    app.limits.timer(caller.user_id)?;
    body.check()?;
    // Locked, so that the call can't be split at the same moment.
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    // The name is words that others read.
    access.require_open(channel_id)?;
    if !app.keys.is_in_call((caller.user_id, caller.session_id), channel_id) {
        return Err(Error::Conflict("This device is not in that channel's call."));
    }
    let place = place_of(&mut tx, channel_id).await?;
    let now = OffsetDateTime::now_utc();
    let started = sqlx::query(
        "INSERT INTO timers (channel_id, started_by, name, started_at, round_seconds,
             break_seconds, rounds, ends_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
         ON CONFLICT (channel_id) DO UPDATE SET
             started_by = excluded.started_by, name = excluded.name,
             started_at = excluded.started_at, round_seconds = excluded.round_seconds,
             break_seconds = excluded.break_seconds, rounds = excluded.rounds,
             ends_at = excluded.ends_at, stopped_by = NULL, stopped_at = NULL
         WHERE timers.stopped_at IS NOT NULL OR timers.ends_at <= excluded.started_at",
    )
    .bind(place)
    .bind(caller.user_id)
    .bind(&body.name)
    .bind(now)
    .bind(body.round_seconds)
    .bind(body.break_seconds)
    .bind(body.rounds)
    .bind(now + body.takes())
    .execute(&mut *tx)
    .await?;
    if started.rows_affected() == 0 {
        return Err(Error::Conflict("A timer is running there already."));
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// For the person who started it, and for those who may move people there.
pub async fn stop(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    let place = place_of(&mut tx, channel_id).await?;
    let now = OffsetDateTime::now_utc();
    let running: Option<Uuid> = sqlx::query_scalar(
        "SELECT started_by FROM timers
         WHERE channel_id = $1 AND stopped_at IS NULL AND ends_at > $2",
    )
    .bind(place)
    .bind(now)
    .fetch_optional(&mut *tx)
    .await?;
    // It may have ended while the request was on its way.
    let Some(started_by) = running else { return Ok(StatusCode::NO_CONTENT) };
    if started_by != caller.user_id {
        access.require_in(place, Permissions::MOVE_MEMBERS)?;
    }
    sqlx::query("UPDATE timers SET stopped_by = $2, stopped_at = $3 WHERE channel_id = $1")
        .bind(place)
        .bind(caller.user_id)
        .bind(now)
        .execute(&mut *tx)
        .await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// What apps in the call are told.
#[derive(Clone, PartialEq, Serialize)]
pub struct Timer {
    by: Uuid,
    #[serde(skip_serializing_if = "String::is_empty")]
    name: String,
    /// By this server's clock, in milliseconds since 1970.
    started_at: i64,
    round_seconds: i32,
    break_seconds: i32,
    rounds: i32,
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    stopped: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    stopped_by: Option<Uuid>,
}

#[derive(sqlx::FromRow)]
struct Row {
    server_id: Uuid,
    place: Uuid,
    started_by: Uuid,
    name: String,
    started_at: OffsetDateTime,
    round_seconds: i32,
    break_seconds: i32,
    rounds: i32,
    stopped_by: Option<Uuid>,
    stopped_at: Option<OffsetDateTime>,
}

/// Every timer, with its server and channel. It is there once more for each team.
pub async fn find(db: &mut PgConnection) -> Result<Vec<(Uuid, Uuid, Timer)>> {
    let rows: Vec<Row> = sqlx::query_as(
        "SELECT c.server_id, places.id AS place, t.started_by, t.name, t.started_at,
             t.round_seconds, t.break_seconds, t.rounds, t.stopped_by, t.stopped_at
         FROM timers t JOIN channels c ON c.id = t.channel_id
         CROSS JOIN LATERAL (
             SELECT t.channel_id AS id
             UNION ALL SELECT channel_id FROM teams WHERE split_from = t.channel_id
         ) places",
    )
    .fetch_all(db)
    .await?;
    let timer = |row: Row| Timer {
        by: row.started_by,
        name: row.name,
        started_at: milliseconds(row.started_at),
        round_seconds: row.round_seconds,
        break_seconds: row.break_seconds,
        rounds: row.rounds,
        stopped: row.stopped_at.is_some(),
        stopped_by: row.stopped_by,
    };
    Ok(rows.into_iter().map(|row| (row.server_id, row.place, timer(row))).collect())
}

/// Deletes those that are over, and those that nobody is there for any more.
/// `seen` must know only who is in a call.
pub async fn delete_old(app: &App, seen: &Seen, now: Instant) -> Result<()> {
    let clock = OffsetDateTime::now_utc();
    let mut db = app.db.acquire().await?;
    // Someone who just joined and started one may not have been seen yet.
    let places: Vec<(Uuid, Uuid, bool)> = sqlx::query_as(
        "SELECT t.channel_id, places.id, t.started_at < $1
         FROM timers t CROSS JOIN LATERAL (
             SELECT t.channel_id AS id
             UNION ALL SELECT channel_id FROM teams WHERE split_from = t.channel_id
         ) places",
    )
    .bind(clock - EMPTY_FOR)
    .fetch_all(&mut *db)
    .await?;
    if places.is_empty() {
        return Ok(());
    }
    let in_use: HashSet<Uuid> = places
        .iter()
        .filter(|(_, place, is_old)| !is_old || !seen.is_over(now, *place, EMPTY_FOR))
        .map(|(timer, ..)| *timer)
        .collect();
    let empty: Vec<Uuid> =
        places.iter().map(|(timer, ..)| *timer).filter(|id| !in_use.contains(id)).collect();
    // A new one may have been started since, and stays.
    sqlx::query(
        "DELETE FROM timers WHERE ends_at < $1 OR stopped_at < $2
             OR channel_id = ANY($3) AND started_at < $4",
    )
    .bind(clock - SHOWN_AFTER_END)
    .bind(clock - SHOWN_AFTER_STOP)
    .bind(empty)
    .bind(clock - EMPTY_FOR)
    .execute(&mut *db)
    .await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use sqlx::PgPool;

    use super::*;
    use crate::config::Config;

    #[test]
    fn there_is_no_break_after_the_last_round() {
        let start =
            |rounds| Start { name: String::new(), round_seconds: 900, break_seconds: 300, rounds };
        assert_eq!(start(1).takes(), time::Duration::seconds(900));
        assert_eq!(start(4).takes(), time::Duration::seconds(4 * 900 + 3 * 300));
    }

    #[sqlx::test]
    async fn it_ends_when_nobody_is_left_in_the_channel_or_its_teams(db: PgPool) {
        let (server, user) = (Uuid::now_v7(), Uuid::now_v7());
        let [split, team, empty, new] = std::array::from_fn(|_| Uuid::now_v7());
        sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
            "INSERT INTO users (id, username, display_name, password_hash)
                 VALUES ('{user}', 'ann', 'ann', '');
             INSERT INTO servers (id, name, owner_id) VALUES ('{server}', 's', '{user}');
             INSERT INTO channels (id, server_id, name, topic, position, kind)
                 SELECT id::uuid, '{server}', 'c', '', 0, 'voice'
                 FROM unnest(ARRAY['{split}', '{team}', '{empty}', '{new}']) id;
             INSERT INTO teams (channel_id, split_from) VALUES ('{team}', '{split}');
             INSERT INTO timers (channel_id, started_by, name, started_at, round_seconds,
                     break_seconds, rounds, ends_at)
                 SELECT id::uuid, '{user}', '', now() - wait::interval, 900, 0, 1,
                     now() + interval '900 seconds'
                 FROM (VALUES ('{split}', '40 seconds'), ('{empty}', '40 seconds'),
                     ('{new}', '3 seconds')) places (id, wait)"
        )))
        .execute(&db)
        .await
        .unwrap();
        let config = Config {
            listen: ([127, 0, 0, 1], 0).into(),
            trusted_proxies: Vec::new(),
            calls: None,
            files: None,
            max_emoji_bytes: 0,
            max_gif_bytes: 0,
            about: Default::default(),
            setup_code: None,
            two_factor_key: None,
            update_dir: None,
            games_dir: None,
            domain: None,
            guests: true,
            own_login: None,
            machine: crate::health::Machine::real(None, None, None, None),
            spare: None,
            time_zone: "UTC".into(),
            ai: None,
            steam: None,
        };
        let app = App::new(db.clone(), config);
        let left = async || -> Vec<Uuid> {
            let all = sqlx::query_scalar("SELECT channel_id FROM timers ORDER BY channel_id");
            all.fetch_all(&db).await.unwrap()
        };

        let start = Instant::now();
        let at = |seconds| start + Duration::from_secs(seconds);
        let mut seen = Seen::default();
        seen.update(at(0), [empty, split]);
        seen.update(at(10), [team]);
        // Everyone may be on their way to a team, or back.
        delete_old(&app, &seen, at(29)).await.unwrap();
        assert_eq!(left().await, [split, empty, new]);
        delete_old(&app, &seen, at(30)).await.unwrap();
        assert_eq!(left().await, [split, new]);
        // The media server was away, so nobody knows who is there.
        seen.lost();
        seen.update(at(100), []);
        delete_old(&app, &seen, at(110)).await.unwrap();
        assert_eq!(left().await, [split, new]);
        delete_old(&app, &seen, at(130)).await.unwrap();
        assert_eq!(left().await, [new]);
    }
}
