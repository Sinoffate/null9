//! The stats of a group: hours together in calls, the games played most and the longest calls.
//!
//! Only people who joined in are counted, and only while at least two of them are in a call
//! together. What someone could use to work out another person's hours never leaves the server:
//! hours of others go out rounded, and only when at least three people are behind them. Nothing
//! here goes into the log or an event, because those would tell who joined in.

use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgPool};
use time::{Date, OffsetDateTime, format_description::well_known::Iso8601};
use tokio::time::{self as clock, MissedTickBehavior};
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events,
    extract::{Json, Path, Query},
    overrides, presence,
};

type State = axum::extract::State<App>;

/// What the app tells people before they join in. Raise it when more is counted than before,
/// and stop counting everyone who agreed to less.
const TERMS: u32 = 1;
/// How many have to be behind a number that others see.
const ENOUGH_PEOPLE: i64 = 3;
const GAMES_SHOWN: usize = 5;
const CALLS_SHOWN: usize = 10;
const TEN_HOURS: i64 = 10 * 60 * 60;

const EVERY: Duration = Duration::from_secs(10);
/// After a longer time between two looks, nobody can tell what happened in between.
const LONGEST_STEP: Duration = Duration::from_secs(30);
/// How long a call may have fewer than two people who joined in, and still go on. A lost
/// connection takes a moment to come back.
const LONGEST_BREAK: Duration = Duration::from_secs(120);
/// Any app can claim any game, so this keeps someone from filling the database with names.
const GAMES_PER_MONTH: i64 = 500;
/// So that one person can't use up all of those.
const GAMES_PER_PERSON: i64 = 50;

#[derive(Deserialize)]
pub struct Agreed {
    terms: u32,
}

#[derive(Deserialize)]
pub struct Which {
    /// Such as 2026-12.
    month: Option<String>,
}

#[derive(Serialize)]
pub struct Page {
    /// Without this there is nothing else.
    joined: bool,
    #[serde(flatten)]
    stats: Option<Stats>,
}

#[derive(Serialize)]
struct Stats {
    month: String,
    /// Those that have a number for the caller, and the current one. The newest first.
    months: Vec<String>,
    own_minutes: i64,
    /// Of everyone together, rounded to tens. 0 is under 10. Nothing if too few people were
    /// counted.
    hours: Option<i64>,
    games: Vec<Game>,
    calls: Vec<Call>,
}

#[derive(Serialize)]
struct Game {
    name: String,
    hours: i64,
}

#[derive(Serialize)]
struct Call {
    channel_id: Uuid,
    month: String,
    minutes: i64,
    people: Vec<Uuid>,
}

pub async fn show(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Query(which): Query<Which>,
) -> Result<Json<Page>> {
    let month = which.month.as_deref().map(parse).transpose()?;
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let person: Option<Uuid> =
        sqlx::query_scalar("SELECT id FROM stats_people WHERE server_id = $1 AND user_id = $2")
            .bind(server_id)
            .bind(caller.user_id)
            .fetch_optional(&mut *db)
            .await?;
    let Some(person) = person else { return Ok(Json(Page { joined: false, stats: None })) };
    let month = month.unwrap_or_else(this_month);
    let own: Option<i64> =
        sqlx::query_scalar("SELECT seconds FROM stats_own WHERE person_id = $1 AND month = $2")
            .bind(person)
            .bind(month)
            .fetch_optional(&mut *db)
            .await?;
    let everyone: Option<i64> = sqlx::query_scalar(
        "SELECT sum(o.seconds)::bigint FROM stats_own o JOIN stats_people p ON p.id = o.person_id
         WHERE p.server_id = $1 AND o.month = $2 HAVING count(*) >= $3",
    )
    .bind(server_id)
    .bind(month)
    .bind(ENOUGH_PEOPLE)
    .fetch_optional(&mut *db)
    .await?;
    let stats = Stats {
        month: written(month),
        months: months(&mut db, server_id, person).await?,
        own_minutes: own.unwrap_or(0) / 60,
        hours: everyone.map(rounded),
        games: games(&mut db, server_id, month).await?,
        calls: longest_calls(&mut db, &access).await?,
    };
    Ok(Json(Page { joined: true, stats: Some(stats) }))
}

/// Leaves out a month that would only tell that others were in a call.
async fn months(db: &mut PgConnection, server_id: Uuid, person: Uuid) -> Result<Vec<String>> {
    let mut months: BTreeSet<Date> = sqlx::query_scalar(
        "SELECT month FROM stats_own WHERE person_id = $2
         UNION SELECT o.month FROM stats_own o JOIN stats_people p ON p.id = o.person_id
             WHERE p.server_id = $1 GROUP BY o.month HAVING count(*) >= $3
         UNION SELECT month FROM stats_games WHERE server_id = $1 AND players >= $3",
    )
    .bind(server_id)
    .bind(person)
    .bind(ENOUGH_PEOPLE)
    .fetch_all(db)
    .await?
    .into_iter()
    .collect();
    months.insert(this_month());
    Ok(months.into_iter().rev().map(written).collect())
}

/// Those played most. Their order follows the rounded hours, so that it tells no more than they do.
async fn games(db: &mut PgConnection, server_id: Uuid, month: Date) -> Result<Vec<Game>> {
    let found: Vec<(String, i64)> = sqlx::query_as(
        "SELECT name, seconds FROM stats_games
         WHERE server_id = $1 AND month = $2 AND players >= $3",
    )
    .bind(server_id)
    .bind(month)
    .bind(ENOUGH_PEOPLE)
    .fetch_all(db)
    .await?;
    let mut games: Vec<Game> =
        found.into_iter().map(|(name, seconds)| Game { name, hours: rounded(seconds) }).collect();
    games.sort_by_cached_key(|game| (-game.hours, game.name.to_lowercase(), game.name.clone()));
    games.truncate(GAMES_SHOWN);
    Ok(games)
}

async fn longest_calls(db: &mut PgConnection, access: &Access) -> Result<Vec<Call>> {
    let found: Vec<(Uuid, Date, i64, Vec<Uuid>)> = sqlx::query_as(
        "SELECT c.channel_id, c.month, c.seconds, array_agg(p.user_id ORDER BY p.user_id)
         FROM stats_calls c JOIN channels h ON h.id = c.channel_id
         JOIN stats_call_people n ON n.call_id = c.id JOIN stats_people p ON p.id = n.person_id
         WHERE h.server_id = $1 AND c.seconds >= 60
         GROUP BY c.id HAVING count(*) >= 2 ORDER BY c.seconds DESC, c.id",
    )
    .bind(access.server_id)
    .fetch_all(db)
    .await?;
    let seen = found.into_iter().filter(|(channel, ..)| access.can_view(*channel));
    let calls = seen.take(CALLS_SHOWN).map(|(channel_id, month, seconds, people)| Call {
        channel_id,
        month: written(month),
        minutes: seconds / 60,
        people,
    });
    Ok(calls.collect())
}

pub async fn join(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Agreed>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    overrides::lock(&mut tx, server_id, caller).await?;
    if body.terms != TERMS {
        return Err(Error::Conflict(
            "What the stats count has changed. Update Null9 to read about it first.",
        ));
    }
    sqlx::query(
        "INSERT INTO stats_people (id, server_id, user_id) VALUES ($1, $2, $3)
         ON CONFLICT (server_id, user_id) DO NOTHING",
    )
    // Without the time that the usual ids hold.
    .bind(Uuid::new_v4())
    .bind(server_id)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn leave(app: State, caller: Caller, Path(server_id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    overrides::lock(&mut tx, server_id, caller).await?;
    forget_person(&mut tx, server_id, caller.user_id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Deletes everything that names someone. Also call it after they left the server, for the calls
/// that then have fewer than two names.
pub async fn forget_person(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    sqlx::query("DELETE FROM stats_people WHERE server_id = $1 AND user_id = $2")
        .bind(server_id)
        .bind(user_id)
        .execute(&mut *db)
        .await?;
    sqlx::query(
        "DELETE FROM stats_calls c USING channels h
         WHERE h.id = c.channel_id AND h.server_id = $1
             AND (SELECT count(*) FROM stats_call_people WHERE call_id = c.id) < 2",
    )
    .bind(server_id)
    .execute(db)
    .await?;
    Ok(())
}

/// To tens, and 0 for less than that.
fn rounded(seconds: i64) -> i64 {
    if seconds < TEN_HOURS { 0 } else { (seconds + TEN_HOURS / 2) / TEN_HOURS * 10 }
}

/// Months go by UTC, like the clock of a server usually does.
fn this_month() -> Date {
    first_day(OffsetDateTime::now_utc().date())
}

fn first_day(date: Date) -> Date {
    date.replace_day(1).unwrap_or(date)
}

fn written(month: Date) -> String {
    format!("{:04}-{:02}", month.year(), u8::from(month.month()))
}

fn parse(value: &str) -> Result<Date> {
    match Date::parse(&format!("{value}-01"), &Iso8601::DATE) {
        Ok(month) if written(month) == value => Ok(month),
        _ => invalid("A month looks like 2026-12."),
    }
}

/// Counts for as long as the server runs, and deletes what is too old.
pub async fn watch(app: App) {
    let mut ticks = clock::interval(EVERY);
    ticks.set_missed_tick_behavior(MissedTickBehavior::Delay);
    let mut counter = Counter::default();
    let mut tidied = None;
    let mut failed = false;
    loop {
        ticks.tick().await;
        let month = this_month();
        let sample = look(&app.presence.borrow());
        let mut done = counter.count(&app.db, sample, Instant::now(), month).await;
        if tidied != Some(month) {
            let tidy = tidy(&app.db, month).await;
            if tidy.is_ok() {
                tidied = Some(month);
            }
            done = done.and(tidy);
        }
        if let Err(error) = &done
            && !failed
        {
            tracing::warn!(?error, "could not keep the stats");
        }
        failed = done.is_err();
    }
}

/// Deletes who played what in the months that are over, and everything once its month was over
/// for a year.
async fn tidy(db: &PgPool, month: Date) -> Result<()> {
    let oldest = month.replace_year(month.year() - 1).unwrap_or(month);
    let servers: Vec<Uuid> = sqlx::query_scalar(
        "SELECT server_id FROM stats_people UNION SELECT server_id FROM stats_games",
    )
    .fetch_all(db)
    .await?;
    for server in servers {
        let mut tx = db.begin().await?;
        // Leaving takes the same lock, or the two could wait for each other.
        match events::lock_server(&mut tx, server).await {
            // Deleted just now, with everything in it.
            Err(Error::NotFound) => continue,
            other => other?,
        }
        for (query, before) in [
            ("DELETE FROM stats_players WHERE server_id = $1 AND month < $2", month),
            // Nobody can get to see these any more.
            ("DELETE FROM stats_games WHERE server_id = $1 AND month < $2 AND players < 3", month),
            ("DELETE FROM stats_games WHERE server_id = $1 AND month < $2", oldest),
            (
                "DELETE FROM stats_own o USING stats_people p
                 WHERE p.id = o.person_id AND p.server_id = $1 AND o.month < $2",
                oldest,
            ),
            (
                "DELETE FROM stats_calls c USING channels h
                 WHERE h.id = c.channel_id AND h.server_id = $1 AND c.month < $2",
                oldest,
            ),
        ] {
            sqlx::query(query).bind(server).bind(before).execute(&mut *tx).await?;
        }
        tx.commit().await?;
    }
    Ok(())
}

/// By voice channel and user, with the game that each of them shows.
type Sample = BTreeMap<Uuid, HashMap<Uuid, Option<String>>>;

fn look(everywhere: &presence::Everywhere) -> Sample {
    let mut sample = Sample::new();
    for present in everywhere.values() {
        for (channel, people) in &present.calls {
            let here =
                people.iter().filter(|(_, person)| !person.being_removed).map(|(user, _)| {
                    (*user, present.activities.get(user).map(|activity| activity.name.clone()))
                });
            sample.insert(*channel, here.collect());
        }
    }
    sample
}

/// Those in one call who joined in, by their id in `stats_people`, with their games. Someone who
/// leaves the stats and joins in again has another id, so nothing in memory can follow them.
type People = HashMap<Uuid, Option<String>>;

/// Adds up the time between two looks at the calls.
#[derive(Default)]
struct Counter {
    looked_at: Option<Instant>,
    /// What the last look found, by server and channel.
    before: BTreeMap<(Uuid, Uuid), People>,
    /// The calls that go on, by channel.
    calls: HashMap<Uuid, Running>,
}

/// A call since at least two people who joined in are there.
struct Running {
    id: Uuid,
    month: Date,
    seconds: i64,
    people: HashSet<Uuid>,
    /// Everyone in the stats of the server when it began.
    joined_before: HashSet<Uuid>,
    counted_at: Instant,
}

impl Running {
    /// Whether `people` can be named on all of it. Someone who joined in since then can't, and
    /// once fewer than two of those who were in it are left, its hours are nobody's any more.
    fn goes_on_with(&self, people: &People, joined: &HashSet<Uuid>) -> bool {
        people.keys().all(|person| self.joined_before.contains(person))
            && self.people.intersection(joined).count() >= 2
    }
}

impl Counter {
    async fn count(
        &mut self,
        db: &PgPool,
        sample: Sample,
        now: Instant,
        month: Date,
    ) -> Result<()> {
        let step = self.looked_at.replace(now).map(|before| now - before);
        let before = std::mem::take(&mut self.before);
        self.calls.retain(|_, call| now - call.counted_at <= LONGEST_BREAK);
        self.before = joined_in(db, sample).await?;
        let Some(step) = step.filter(|step| *step <= LONGEST_STEP) else { return Ok(()) };

        // Only what was the same at both looks, or time from before someone joined in could
        // count.
        let mut servers = BTreeMap::<Uuid, Vec<(Uuid, People)>>::new();
        for ((server, channel), here) in &self.before {
            let Some(then) = before.get(&(*server, *channel)) else { continue };
            let stayed = here.iter().filter_map(|(person, game)| {
                let same = then.get(person)? == game;
                Some((*person, game.clone().filter(|_| same)))
            });
            servers.entry(*server).or_default().push((*channel, stayed.collect()));
        }
        let seconds = step.as_secs_f64().round() as i64;
        for (server, mut calls) in servers {
            calls.retain(|(_, people)| people.len() >= 2);
            if !calls.is_empty() {
                self.add(db, server, calls, seconds, now, month).await?;
            }
        }
        Ok(())
    }

    /// For one server at a time, so that this never waits for someone who is deleting their
    /// account while they wait for this.
    async fn add(
        &mut self,
        db: &PgPool,
        server: Uuid,
        mut calls: Vec<(Uuid, People)>,
        seconds: i64,
        now: Instant,
        month: Date,
    ) -> Result<()> {
        let mut tx = db.begin().await?;
        // Keeps the server from being deleted until this is done, and then these people.
        sqlx::query("SELECT FROM servers WHERE id = $1 FOR KEY SHARE")
            .bind(server)
            .execute(&mut *tx)
            .await?;
        let everyone: Vec<Uuid> =
            calls.iter().flat_map(|(_, people)| people.keys().copied()).collect();
        let still: HashSet<Uuid> = sqlx::query_scalar(
            "SELECT id FROM stats_people WHERE id = ANY($1) ORDER BY id FOR KEY SHARE",
        )
        .bind(everyone)
        .fetch_all(&mut *tx)
        .await?
        .into_iter()
        .collect();
        for (_, people) in &mut calls {
            people.retain(|person, _| still.contains(person));
        }
        calls.retain(|(_, people)| people.len() >= 2);

        // Someone in two calls at once is counted once.
        let mut everyone = People::new();
        for (_, people) in &calls {
            everyone.extend(people.iter().map(|(person, game)| (*person, game.clone())));
        }
        sqlx::query(
            "INSERT INTO stats_own AS o (person_id, month, seconds)
             SELECT id, $2, $3 FROM unnest($1) id
             ON CONFLICT (person_id, month) DO UPDATE SET seconds = o.seconds + $3",
        )
        .bind(everyone.keys().copied().collect::<Vec<_>>())
        .bind(month)
        .bind(seconds)
        .execute(&mut *tx)
        .await?;
        let mut games = BTreeMap::<String, Vec<Uuid>>::new();
        for (person, game) in everyone {
            if let Some(game) = game {
                games.entry(game).or_default().push(person);
            }
        }
        for (name, players) in games {
            add_game(&mut tx, server, month, &name, &players, seconds).await?;
        }
        let joined: HashSet<Uuid> =
            sqlx::query_scalar("SELECT id FROM stats_people WHERE server_id = $1")
                .bind(server)
                .fetch_all(&mut *tx)
                .await?
                .into_iter()
                .collect();
        for (channel, people) in calls {
            if self.calls.get(&channel).is_some_and(|call| !call.goes_on_with(&people, &joined)) {
                self.calls.remove(&channel);
            }
            let call = self.calls.entry(channel).or_insert_with(|| Running {
                id: Uuid::new_v4(),
                month,
                seconds: 0,
                people: HashSet::new(),
                joined_before: joined.clone(),
                counted_at: now,
            });
            call.seconds += seconds;
            call.people.extend(people.into_keys());
            call.counted_at = now;
            keep_if_long(&mut tx, channel, call).await?;
        }
        tx.commit().await?;
        Ok(())
    }
}

/// Those of the sample who joined in the stats of the channel's server, by server and channel.
async fn joined_in(db: &PgPool, sample: Sample) -> Result<BTreeMap<(Uuid, Uuid), People>> {
    let mut found = BTreeMap::<(Uuid, Uuid), People>::new();
    let calls = sample.iter().filter(|(_, people)| people.len() >= 2);
    let (channels, users): (Vec<Uuid>, Vec<Uuid>) =
        calls.flat_map(|(channel, people)| people.keys().map(|user| (*channel, *user))).unzip();
    if channels.is_empty() {
        // Nobody to count, so leave the database alone.
        return Ok(found);
    }
    // People in the channel for those who are away are not together.
    let people: Vec<(Uuid, Uuid, Uuid, Uuid)> = sqlx::query_as(
        "SELECT s.id, c.id, p.id, p.user_id
         FROM unnest($1::uuid[], $2::uuid[]) AS here (channel_id, user_id)
         JOIN channels c ON c.id = here.channel_id JOIN servers s ON s.id = c.server_id
         JOIN stats_people p ON p.server_id = s.id AND p.user_id = here.user_id
         WHERE s.away_channel_id IS DISTINCT FROM c.id",
    )
    .bind(channels)
    .bind(users)
    .fetch_all(db)
    .await?;
    for (server, channel, person, user) in people {
        let game = sample.get(&channel).and_then(|people| people.get(&user)).cloned().flatten();
        found.entry((server, channel)).or_default().insert(person, game);
    }
    Ok(found)
}

/// Adds the time of all its players to the one total of a game.
async fn add_game(
    db: &mut PgConnection,
    server: Uuid,
    month: Date,
    name: &str,
    players: &[Uuid],
    seconds: i64,
) -> Result<()> {
    let players: Vec<Uuid> = sqlx::query_scalar(
        "SELECT id FROM unnest($4) id
         WHERE EXISTS (SELECT FROM stats_players WHERE server_id = $1 AND month = $2
                 AND name = $3 AND person_id = id)
             OR (SELECT count(*) FROM stats_players WHERE server_id = $1 AND month = $2
                 AND person_id = id) < $5",
    )
    .bind(server)
    .bind(month)
    .bind(name)
    .bind(players)
    .bind(GAMES_PER_PERSON)
    .fetch_all(&mut *db)
    .await?;
    if players.is_empty() {
        return Ok(());
    }
    let added = sqlx::query(
        "INSERT INTO stats_games AS g (server_id, month, name, seconds)
         SELECT $1, $2, $3, $4
         WHERE EXISTS (SELECT FROM stats_games WHERE server_id = $1 AND month = $2 AND name = $3)
             OR (SELECT count(*) FROM stats_games WHERE server_id = $1 AND month = $2) < $5
         ON CONFLICT (server_id, month, name) DO UPDATE SET seconds = g.seconds + $4",
    )
    .bind(server)
    .bind(month)
    .bind(name)
    .bind(seconds * players.len() as i64)
    .bind(GAMES_PER_MONTH)
    .execute(&mut *db)
    .await?;
    if added.rows_affected() == 0 {
        return Ok(());
    }
    sqlx::query(
        "INSERT INTO stats_players (server_id, month, name, person_id)
         SELECT $1, $2, $3, id FROM unnest($4) id ON CONFLICT DO NOTHING",
    )
    .bind(server)
    .bind(month)
    .bind(name)
    .bind(players)
    .execute(&mut *db)
    .await?;
    // Never fewer than before, because those who left did play it.
    sqlx::query(
        "UPDATE stats_games g SET players = p.count
         FROM (SELECT count(*)::int FROM stats_players
               WHERE server_id = $1 AND month = $2 AND name = $3) p
         WHERE g.server_id = $1 AND g.month = $2 AND g.name = $3 AND g.players < p.count",
    )
    .bind(server)
    .bind(month)
    .bind(name)
    .execute(db)
    .await?;
    Ok(())
}

/// Saves a call if it is among the longest of its channel. Each channel has a list of its own, so
/// that nobody can tell from a short list that there was a long call in a channel closed to them.
async fn keep_if_long(db: &mut PgConnection, channel: Uuid, call: &Running) -> Result<()> {
    let saved = sqlx::query(
        "INSERT INTO stats_calls (id, channel_id, month, seconds)
         SELECT $1, id, $3, $4 FROM channels WHERE id = $2
             AND (SELECT count(*) FROM stats_calls
                  WHERE channel_id = $2 AND id <> $1 AND seconds >= $4) < $5
         ON CONFLICT (id) DO UPDATE SET seconds = $4",
    )
    .bind(call.id)
    .bind(channel)
    .bind(call.month)
    .bind(call.seconds)
    .bind(CALLS_SHOWN as i64)
    .execute(&mut *db)
    .await?;
    if saved.rows_affected() == 0 {
        return Ok(());
    }
    sqlx::query(
        "INSERT INTO stats_call_people (call_id, person_id)
         SELECT $1, id FROM stats_people WHERE id = ANY($2) ON CONFLICT DO NOTHING",
    )
    .bind(call.id)
    .bind(call.people.iter().copied().collect::<Vec<_>>())
    .execute(&mut *db)
    .await?;
    sqlx::query(
        "DELETE FROM stats_calls WHERE id IN (
             SELECT id FROM stats_calls WHERE channel_id = $1
             ORDER BY seconds DESC, id = $2 OFFSET $3)",
    )
    .bind(channel)
    .bind(call.id)
    .bind(CALLS_SHOWN as i64)
    .execute(db)
    .await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use time::Month;

    use super::*;
    use crate::activity::Activity;

    const STEP: u64 = 10;
    const NOW: Date = month(2026, Month::December);

    const fn month(year: i32, month: Month) -> Date {
        match Date::from_calendar_date(year, month, 1) {
            Ok(day) => day,
            Err(_) => panic!("no such day"),
        }
    }

    struct World {
        db: PgPool,
        server: Uuid,
        /// Three voice channels, of which the last is for people who are away.
        channels: [Uuid; 3],
        people: [Uuid; 4],
        counter: Counter,
        now: Instant,
    }

    impl World {
        /// Four members, none of whom joined in.
        async fn new(db: PgPool) -> Self {
            let server = Uuid::now_v7();
            let people: [Uuid; 4] = std::array::from_fn(|_| Uuid::now_v7());
            let channels: [Uuid; 3] = std::array::from_fn(|_| Uuid::now_v7());
            sqlx::query(
                "INSERT INTO users (id, username, display_name, password_hash)
                 SELECT id, id::text, 'x', '' FROM unnest($1) id",
            )
            .bind(people)
            .execute(&db)
            .await
            .unwrap();
            sqlx::query("INSERT INTO servers (id, name, owner_id) VALUES ($1, 's', $2)")
                .bind(server)
                .bind(people[0])
                .execute(&db)
                .await
                .unwrap();
            for query in [
                "INSERT INTO members (server_id, user_id, joined_seq) SELECT $1, id, 1 FROM unnest($2) id",
                "INSERT INTO channels (id, server_id, name, topic, position, kind)
                 SELECT id, $1, 'c', '', 0, 'voice' FROM unnest($2) id",
            ] {
                let ids = if query.contains("members") { &people[..] } else { &channels[..] };
                sqlx::query(query).bind(server).bind(ids).execute(&db).await.unwrap();
            }
            sqlx::query("UPDATE servers SET away_channel_id = $2, away_minutes = 5 WHERE id = $1")
                .bind(server)
                .bind(channels[2])
                .execute(&db)
                .await
                .unwrap();
            Self { db, server, channels, people, counter: Counter::default(), now: Instant::now() }
        }

        async fn join(&self, person: usize) {
            sqlx::query("INSERT INTO stats_people VALUES (gen_random_uuid(), $1, $2)")
                .bind(self.server)
                .bind(self.people[person])
                .execute(&self.db)
                .await
                .unwrap();
        }

        async fn leave(&self, person: usize) {
            let mut db = self.db.acquire().await.unwrap();
            forget_person(&mut db, self.server, self.people[person]).await.unwrap();
        }

        fn sample(&self, calls: &[(usize, usize, &str)]) -> Sample {
            let mut sample = Sample::new();
            for &(channel, person, game) in calls {
                let game = (!game.is_empty()).then(|| game.to_owned());
                let people = sample.entry(self.channels[channel]).or_default();
                people.insert(self.people[person], game);
            }
            sample
        }

        /// Looks at the calls this many seconds after the last time. Each has its channel, a
        /// person and the game that they show.
        async fn after(&mut self, seconds: u64, calls: &[(usize, usize, &str)]) {
            self.in_month(NOW, seconds, calls).await;
        }

        async fn in_month(&mut self, month: Date, seconds: u64, calls: &[(usize, usize, &str)]) {
            self.now += Duration::from_secs(seconds);
            let sample = self.sample(calls);
            self.counter.count(&self.db, sample, self.now, month).await.unwrap();
        }

        /// The seconds of each person who has any.
        async fn own(&self) -> Vec<(usize, i64)> {
            let rows: Vec<(Uuid, i64)> = sqlx::query_as(
                "SELECT p.user_id, sum(o.seconds)::bigint
                 FROM stats_own o JOIN stats_people p ON p.id = o.person_id
                 GROUP BY 1 ORDER BY 1",
            )
            .fetch_all(&self.db)
            .await
            .unwrap();
            let place = |id| self.people.iter().position(|person| *person == id).unwrap();
            rows.into_iter().map(|(id, seconds)| (place(id), seconds)).collect()
        }

        /// The name, seconds and number of players of each game.
        async fn games(&self) -> Vec<(String, i64, i32)> {
            sqlx::query_as("SELECT name, seconds, players FROM stats_games ORDER BY name")
                .fetch_all(&self.db)
                .await
                .unwrap()
        }

        /// The seconds of each call, and how many names it has. The longest first.
        async fn calls(&self) -> Vec<(i64, i64)> {
            sqlx::query_as(
                "SELECT seconds, (SELECT count(*) FROM stats_call_people WHERE call_id = c.id)
                 FROM stats_calls c ORDER BY seconds DESC",
            )
            .fetch_all(&self.db)
            .await
            .unwrap()
        }

        async fn rows(&self, table: &str) -> i64 {
            let query = sqlx::AssertSqlSafe(format!("SELECT count(*) FROM {table}"));
            sqlx::query_scalar(query).fetch_one(&self.db).await.unwrap()
        }
    }

    #[sqlx::test]
    async fn only_time_with_two_people_who_joined_in_counts(db: PgPool) {
        let mut world = World::new(db).await;
        world.join(0).await;
        let all = [(0, 0, "a"), (0, 1, "a"), (0, 2, "a")];
        for _ in 0..3 {
            world.after(STEP, &all).await;
        }
        for table in ["stats_own", "stats_games", "stats_players", "stats_calls"] {
            assert_eq!(world.rows(table).await, 0, "{table}");
        }

        // What was before does not count, also not the part of a step.
        world.join(1).await;
        world.after(STEP, &all).await;
        assert_eq!(world.own().await, []);
        world.after(STEP, &all).await;
        assert_eq!(world.own().await, [(0, 10), (1, 10)]);
        assert_eq!(world.games().await, [("a".to_owned(), 20, 2)]);
        assert_eq!(world.calls().await, [(10, 2)]);

        // Not together: in two channels, and in the one for people who are away.
        for apart in [[(0, 0, ""), (1, 1, "")], [(2, 0, ""), (2, 1, "")]] {
            for _ in 0..2 {
                world.after(STEP, &apart).await;
            }
        }
        assert_eq!(world.own().await, [(0, 10), (1, 10)]);
    }

    #[sqlx::test]
    async fn someone_in_two_calls_is_counted_once(db: PgPool) {
        let mut world = World::new(db).await;
        for person in 0..3 {
            world.join(person).await;
        }
        for _ in 0..2 {
            world.after(STEP, &[(0, 0, "a"), (0, 1, ""), (1, 0, "a"), (1, 2, "")]).await;
        }
        assert_eq!(world.own().await, [(0, 10), (1, 10), (2, 10)]);
        assert_eq!(world.games().await, [("a".to_owned(), 10, 1)]);
        assert_eq!(world.calls().await, [(10, 2), (10, 2)]);
    }

    #[sqlx::test]
    async fn a_game_counts_while_it_is_shown(db: PgPool) {
        let mut world = World::new(db).await;
        for person in 0..2 {
            world.join(person).await;
        }
        world.after(STEP, &[(0, 0, "a"), (0, 1, "")]).await;
        world.after(STEP, &[(0, 0, "a"), (0, 1, "a")]).await;
        // Changed in between, so nobody knows how long either was played.
        world.after(STEP, &[(0, 0, "b"), (0, 1, "")]).await;
        assert_eq!(world.games().await, [("a".to_owned(), 10, 1)]);
        assert_eq!(world.own().await, [(0, 20), (1, 20)]);
    }

    /// Otherwise two people could make a game look as if three had played it.
    #[sqlx::test]
    async fn leaving_and_joining_in_again_makes_no_second_player(db: PgPool) {
        let mut world = World::new(db).await;
        for person in 0..2 {
            world.join(person).await;
        }
        let both = [(0, 0, "a"), (0, 1, "a")];
        for _ in 0..3 {
            for _ in 0..2 {
                world.after(STEP, &both).await;
            }
            world.leave(1).await;
            assert_eq!(world.rows("stats_players").await, 1);
            world.join(1).await;
        }
        assert_eq!(world.games().await, [("a".to_owned(), 60, 2)]);
        // Three at once are three people, also after one of them left.
        world.join(2).await;
        for _ in 0..2 {
            world.after(STEP, &[(0, 0, "a"), (0, 1, "a"), (0, 2, "a")]).await;
        }
        world.leave(2).await;
        assert_eq!(world.games().await[0].2, 3);
    }

    #[sqlx::test]
    async fn nothing_from_before_leaving_comes_back(db: PgPool) {
        let mut world = World::new(db).await;
        for person in 0..3 {
            world.join(person).await;
        }
        let all = [(0, 0, ""), (0, 1, ""), (0, 2, "")];
        for _ in 0..3 {
            world.after(STEP, &all).await;
        }
        assert_eq!(world.calls().await, [(20, 3)]);
        // Between two looks.
        world.leave(2).await;
        world.join(2).await;
        world.after(STEP, &all).await;
        assert_eq!(world.own().await, [(0, 30), (1, 30)]);
        assert_eq!(world.calls().await, [(30, 2)]);
        world.after(STEP, &all).await;
        assert_eq!(world.own().await, [(0, 40), (1, 40), (2, 10)]);
        // They were in the first call too, but the new start must not put them there.
        assert_eq!(world.calls().await, [(30, 2), (10, 3)]);

        for person in 0..2 {
            world.leave(person).await;
        }
        // One name is left, so the call goes. It does not come back with that name either.
        assert_eq!(world.calls().await, []);
        world.after(STEP, &all).await;
        world.after(STEP, &all).await;
        assert_eq!((world.calls().await, world.own().await), (vec![], vec![(2, 10)]));
    }

    /// The saved call is deleted when one name is left, and must not come back from memory.
    #[sqlx::test]
    async fn a_call_deleted_by_leaving_starts_from_zero(db: PgPool) {
        let mut world = World::new(db).await;
        for person in 0..3 {
            world.join(person).await;
        }
        let both = [(0, 0, ""), (0, 1, "")];
        for _ in 0..4 {
            world.after(STEP, &both).await;
        }
        assert_eq!(world.calls().await, [(30, 2)]);
        world.leave(1).await;
        assert_eq!(world.calls().await, []);
        // Someone else, who joined in long ago, for hours that were not theirs.
        for _ in 0..2 {
            world.after(STEP, &[(0, 0, ""), (0, 2, "")]).await;
        }
        assert_eq!(world.calls().await, [(10, 2)]);

        // The same person again.
        world.leave(2).await;
        world.join(1).await;
        for _ in 0..2 {
            world.after(STEP, &both).await;
        }
        assert_eq!(world.calls().await, [(10, 2)]);
    }

    #[sqlx::test]
    async fn joining_in_during_a_call_names_nobody_on_what_was_before(db: PgPool) {
        let mut world = World::new(db).await;
        for person in 0..2 {
            world.join(person).await;
        }
        let all = [(0, 0, ""), (0, 1, ""), (0, 2, "")];
        for _ in 0..4 {
            world.after(STEP, &all).await;
        }
        world.join(2).await;
        for _ in 0..3 {
            world.after(STEP, &all).await;
        }
        // The look right after still counts for the two.
        assert_eq!(world.calls().await, [(40, 2), (20, 3)]);
    }

    #[sqlx::test]
    async fn a_short_break_does_not_end_a_call(db: PgPool) {
        let mut world = World::new(db).await;
        for person in 0..2 {
            world.join(person).await;
        }
        let both = [(0, 0, ""), (0, 1, "")];
        for _ in 0..2 {
            world.after(STEP, &both).await;
        }
        world.after(STEP, &[(0, 0, "")]).await;
        for _ in 0..2 {
            world.after(STEP, &both).await;
        }
        assert_eq!(world.calls().await, [(20, 2)]);

        for _ in 0..13 {
            world.after(STEP, &[]).await;
        }
        for _ in 0..2 {
            world.after(STEP, &both).await;
        }
        assert_eq!(world.calls().await, [(20, 2), (10, 2)]);
        // Such as after the machine slept.
        world.after(3600, &both).await;
        assert_eq!(world.own().await, [(0, 30), (1, 30)]);
    }

    #[sqlx::test]
    async fn only_the_longest_calls_of_a_channel_are_kept(db: PgPool) {
        let mut world = World::new(db).await;
        for person in 0..2 {
            world.join(person).await;
        }
        let seconds = async |world: &World| -> Vec<i64> {
            world.calls().await.into_iter().map(|(seconds, _)| seconds).collect()
        };
        for length in 1..=11 {
            let channel = if length == 11 { 1 } else { 0 };
            for _ in 0..=length {
                world.after(STEP, &[(channel, 0, ""), (channel, 1, "")]).await;
            }
            for _ in 0..13 {
                world.after(STEP, &[]).await;
            }
        }
        // Another channel has a list of its own.
        assert_eq!(seconds(&world).await, [110, 100, 90, 80, 70, 60, 50, 40, 30, 20, 10]);
        for _ in 0..3 {
            world.after(STEP, &[(0, 0, ""), (0, 1, "")]).await;
        }
        assert_eq!(seconds(&world).await, [110, 100, 90, 80, 70, 60, 50, 40, 30, 20, 20]);
    }

    #[sqlx::test]
    async fn old_months_lose_their_players_and_after_a_year_everything(db: PgPool) {
        let (over, oldest) = (month(2025, Month::November), month(2025, Month::December));
        let mut world = World::new(db).await;
        for person in 0..3 {
            world.join(person).await;
        }
        let calls = [(0, 0, "a"), (0, 1, "a"), (0, 2, "a"), (0, 3, "b")];
        world.join(3).await;
        for month in [over, oldest, NOW] {
            for _ in 0..13 {
                world.after(STEP, &[]).await;
            }
            for _ in 0..2 {
                world.in_month(month, STEP, &calls).await;
            }
        }
        assert_eq!(world.rows("stats_players").await, 12);
        tidy(&world.db, NOW).await.unwrap();
        // The current month, and a full year before it.
        let months: Vec<(Date, String, i32)> =
            sqlx::query_as("SELECT month, name, players FROM stats_games ORDER BY 1, 2")
                .fetch_all(&world.db)
                .await
                .unwrap();
        // One that never showed never will.
        let game = |month, name: &str, players| (month, name.to_owned(), players);
        let wanted = [game(oldest, "a", 3), game(NOW, "a", 3), game(NOW, "b", 1)];
        assert_eq!(months, wanted);
        assert_eq!(world.rows("stats_players").await, 4);
        assert_eq!((world.rows("stats_own").await, world.rows("stats_calls").await), (8, 2));
    }

    #[sqlx::test]
    async fn made_up_games_cannot_fill_the_database(db: PgPool) {
        let mut world = World::new(db).await;
        for person in 0..2 {
            world.join(person).await;
        }
        sqlx::query(
            "INSERT INTO stats_games SELECT $1, $2, 'game ' || n, 1, 1
             FROM generate_series(1, 500) n",
        )
        .bind(world.server)
        .bind(NOW)
        .execute(&world.db)
        .await
        .unwrap();
        for _ in 0..2 {
            world.after(STEP, &[(0, 0, "one more"), (0, 1, "game 7")]).await;
        }
        assert_eq!(world.rows("stats_games").await, 500);
        let seven: i64 =
            sqlx::query_scalar("SELECT seconds FROM stats_games WHERE name = 'game 7'")
                .fetch_one(&world.db)
                .await
                .unwrap();
        assert_eq!(seven, 11);
        assert_eq!(world.own().await, [(0, 10), (1, 10)]);
    }

    #[sqlx::test]
    async fn one_person_cannot_use_up_the_games_of_everyone(db: PgPool) {
        let mut world = World::new(db).await;
        for person in 0..2 {
            world.join(person).await;
        }
        for number in 0..52 {
            let game = format!("game {number}");
            for _ in 0..2 {
                world.after(STEP, &[(0, 0, &game), (0, 1, "")]).await;
            }
        }
        assert_eq!(world.rows("stats_games").await, 50);
        // One that they played before goes on, and others can still add one.
        for _ in 0..2 {
            world.after(STEP, &[(0, 0, "game 0"), (0, 1, "game 51")]).await;
        }
        let games = world.games().await;
        assert!(games.contains(&("game 0".to_owned(), 20, 1)), "{games:?}");
        assert!(games.contains(&("game 51".to_owned(), 10, 1)), "{games:?}");
    }

    /// Leaving the stats holds this lock. Without waiting for it, the two could block each other.
    #[sqlx::test]
    async fn tidying_waits_for_changes_to_the_server(db: PgPool) {
        let world = World::new(db).await;
        world.join(0).await;
        let mut held = world.db.begin().await.unwrap();
        events::lock_server(&mut held, world.server).await.unwrap();
        let wait = Duration::from_millis(300);
        assert!(clock::timeout(wait, tidy(&world.db, NOW)).await.is_err());
        held.commit().await.unwrap();
        tidy(&world.db, NOW).await.unwrap();
    }

    #[test]
    fn someone_who_has_to_go_is_not_in_the_call() {
        let [server, channel, ann, bob] = std::array::from_fn(|_| Uuid::new_v4());
        let mut present = presence::Present::default();
        let mut removed = presence::InCall::default();
        removed.being_removed = true;
        let people = [(ann, presence::InCall::default()), (bob, removed)];
        present.calls.insert(channel, people.into());
        let game: Activity =
            serde_json::from_value(serde_json::json!({ "name": "Trains", "since": 1 })).unwrap();
        present.activities.insert(ann, Arc::new(game));
        let sample = look(&[(server, Arc::new(present))].into());
        assert_eq!(sample[&channel], [(ann, Some("Trains".to_owned()))].into());
    }

    #[test]
    fn hours_are_rounded_to_tens() {
        let hours = |tenths: i64| rounded(tenths * 360);
        assert_eq!([0, 99, 100, 149, 150, 249, 1000].map(hours), [0, 0, 10, 10, 20, 20, 100]);
    }
}
