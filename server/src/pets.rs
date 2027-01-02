//! A creature that lives in a voice channel and grows with every game night, which is a call
//! with a few people for a while. The database holds how many there were and when the last one
//! counted, and never who was there. Apps draw the rest from who is in the call.

use std::{
    collections::{HashMap, HashSet},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    channels::Kind,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    log::Entry,
    overrides::Place,
    permissions::Permissions,
    temporary, text,
};

type State = axum::extract::State<App>;

const NAME_CHARS: usize = 30;
const KIND_CHARS: usize = 20;

/// What makes a call a game night.
const PEOPLE: usize = 3;
const LONG_ENOUGH: Duration = Duration::from_secs(30 * 60);

/// With too few people for this long, the time starts again. Less than that, and someone may
/// only have restarted their computer.
const BREAK: Duration = Duration::from_secs(5 * 60);

/// Time between two looks at a call only counts up to this, because nobody knows who was there
/// while the media server was away.
const LOOK: Duration = Duration::from_secs(5);

/// How long to wait before asking the database again about a call that goes on.
const ASK_AGAIN: Duration = Duration::from_secs(60);

/// The server doesn't know where people live, so it can't tell when their day ends. This
/// counts an evening once, also around midnight, and the next evening again, even if that one
/// starts earlier.
const ONCE_IN: Duration = Duration::from_secs(20 * 60 * 60);

/// What an app shows about one.
#[derive(Clone, Serialize, sqlx::FromRow)]
pub struct Pet {
    name: String,
    /// Which drawing. Apps choose from their own, so an older one can meet a kind that it
    /// does not know.
    kind: String,
    game_nights: i32,
}

#[derive(Deserialize)]
pub struct Set {
    name: String,
    kind: String,
}

fn check_kind(kind: &str) -> Result<()> {
    let is_word = !kind.is_empty() && kind.bytes().all(|b| b.is_ascii_lowercase() || b == b'_');
    if !is_word || kind.len() > KIND_CHARS {
        return invalid(format!(
            "The kind must be up to {KIND_CHARS} lower-case letters or underscores."
        ));
    }
    Ok(())
}

async fn find(db: &mut PgConnection, channel_id: Uuid) -> Result<Option<Pet>> {
    let found =
        sqlx::query_as("SELECT name, kind, game_nights FROM channel_pets WHERE channel_id = $1")
            .bind(channel_id)
            .fetch_optional(db)
            .await?;
    Ok(found)
}

/// Those in these channels, by channel.
pub async fn among(db: &mut PgConnection, channels: &[Uuid]) -> Result<HashMap<Uuid, Pet>> {
    #[derive(sqlx::FromRow)]
    struct Row {
        channel_id: Uuid,
        #[sqlx(flatten)]
        pet: Pet,
    }
    let rows: Vec<Row> = sqlx::query_as(
        "SELECT channel_id, name, kind, game_nights FROM channel_pets WHERE channel_id = ANY($1)",
    )
    .bind(channels)
    .fetch_all(db)
    .await?;
    Ok(rows.into_iter().map(|row| (row.channel_id, row.pet)).collect())
}

async fn lock(db: &mut PgConnection, channel_id: Uuid, caller: Caller) -> Result<Access> {
    let access = access::lock_for_channel(db, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::MANAGE_CHANNELS)?;
    Ok(access)
}

/// Adds a pet, or changes the name of the one that is there.
pub async fn set(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Set>,
) -> Result<StatusCode> {
    let name = text::name("The pet's name", &body.name, NAME_CHARS)?;
    let kind = body.kind;
    check_kind(&kind)?;
    let mut tx = app.db.begin().await?;
    let access = lock(&mut tx, channel_id, caller).await?;
    let (channel_kind, is_away): (Kind, bool) = sqlx::query_as(
        "SELECT c.kind, s.away_channel_id IS NOT DISTINCT FROM c.id
         FROM channels c JOIN servers s ON s.id = c.server_id WHERE c.id = $1",
    )
    .bind(channel_id)
    .fetch_one(&mut *tx)
    .await?;
    if channel_kind != Kind::Voice {
        return invalid("Only voice channels can have a pet.");
    }
    if temporary::find(&mut tx, channel_id).await?.is_some() {
        return Err(Error::Conflict("A temporary channel cannot have a pet."));
    }
    let entry = match find(&mut tx, channel_id).await? {
        Some(old) if old.kind != kind => {
            return Err(Error::Conflict("The kind of a pet cannot be changed."));
        }
        Some(old) if old.name == name => return Ok(StatusCode::NO_CONTENT),
        Some(old) => Entry::new("pet_updated").change("name", old.name, &name),
        None if is_away => {
            return Err(Error::Conflict("The away channel cannot have a pet."));
        }
        None => Entry::new("pet_added").detail("name", &name).detail("kind", &kind),
    };
    sqlx::query(
        "INSERT INTO channel_pets (channel_id, name, kind) VALUES ($1, $2, $3)
         ON CONFLICT (channel_id) DO UPDATE SET name = $2",
    )
    .bind(channel_id)
    .bind(name)
    .bind(kind)
    .execute(&mut *tx)
    .await?;
    entry.place(Place::Channel(channel_id)).add(&mut tx, &access).await?;
    events::emit(&mut tx, access.server_id, Event::PetChanged(channel_id)).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Its game nights go with it.
pub async fn remove(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = lock(&mut tx, channel_id, caller).await?;
    let pet = find(&mut tx, channel_id).await?.ok_or(Error::NotFound)?;
    sqlx::query("DELETE FROM channel_pets WHERE channel_id = $1")
        .bind(channel_id)
        .execute(&mut *tx)
        .await?;
    Entry::new("pet_removed")
        .place(Place::Channel(channel_id))
        .detail("name", pet.name)
        .detail("kind", pet.kind)
        .detail("game_nights", pet.game_nights)
        .add(&mut tx, &access)
        .await?;
    events::emit(&mut tx, access.server_id, Event::PetChanged(channel_id)).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// How long each call has had enough people. Only in memory, so the time starts again when
/// this server does.
#[derive(Default)]
pub struct Nights {
    calls: HashMap<Uuid, Night>,
}

struct Night {
    together: Duration,
    /// When it last had enough people.
    last: Instant,
    asked: Option<Instant>,
}

impl Nights {
    /// Takes in who is in each call now, by channel and user. Returns the calls that are game
    /// nights, each at most once in `ASK_AGAIN`.
    fn update(
        &mut self,
        now: Instant,
        people: impl IntoIterator<Item = (Uuid, Uuid)>,
    ) -> Vec<Uuid> {
        let mut calls = HashMap::<Uuid, HashSet<Uuid>>::new();
        for (channel, user) in people {
            calls.entry(channel).or_default().insert(user);
        }
        self.calls.retain(|_, night| now.duration_since(night.last) < BREAK);
        let mut found = Vec::new();
        for (channel, people) in calls {
            if people.len() < PEOPLE {
                continue;
            }
            let night = self.calls.entry(channel).or_insert(Night {
                together: Duration::ZERO,
                last: now,
                asked: None,
            });
            let since = now.duration_since(night.last);
            if since <= LOOK {
                night.together += since;
            }
            night.last = now;
            let is_due = night.asked.is_none_or(|asked| now.duration_since(asked) >= ASK_AGAIN);
            if night.together >= LONG_ENOUGH && is_due {
                night.asked = Some(now);
                found.push(channel);
            }
        }
        found
    }
}

/// Counts the calls that have become a game night, where a pet lives.
pub async fn count_nights(
    app: &App,
    nights: &mut Nights,
    now: Instant,
    people: impl IntoIterator<Item = (Uuid, Uuid)>,
) {
    // It tries again after `ASK_AGAIN`.
    if let Err(error) = try_count(app, nights, now, people).await {
        tracing::warn!(?error, "could not count a game night");
    }
}

async fn try_count(
    app: &App,
    nights: &mut Nights,
    now: Instant,
    people: impl IntoIterator<Item = (Uuid, Uuid)>,
) -> Result<()> {
    let found = nights.update(now, people);
    if found.is_empty() {
        return Ok(());
    }
    // Nobody plays in the channel for people who are away.
    const READY: &str = "SELECT s.id, p.channel_id FROM channel_pets p
         JOIN channels c ON c.id = p.channel_id JOIN servers s ON s.id = c.server_id
         WHERE p.channel_id = ANY($1) AND s.away_channel_id IS DISTINCT FROM p.channel_id
             AND (p.last_counted_at IS NULL
                 OR p.last_counted_at < now() - make_interval(secs => $2))";
    let ready: Vec<(Uuid, Uuid)> =
        sqlx::query_as(READY).bind(found).bind(ONCE_IN.as_secs_f64()).fetch_all(&app.db).await?;
    for (server_id, channel_id) in ready {
        let mut tx = app.db.begin().await?;
        events::lock_server(&mut tx, server_id).await?;
        let grown = sqlx::query(
            "UPDATE channel_pets SET game_nights = game_nights + 1, last_counted_at = now()
             WHERE channel_id = $1",
        )
        .bind(channel_id)
        .execute(&mut *tx)
        .await?;
        // It may have been removed since. No log entry, which would tell when people meet.
        if grown.rows_affected() > 0 {
            events::emit(&mut tx, server_id, Event::PetChanged(channel_id)).await?;
            tx.commit().await?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use sqlx::PgPool;

    use super::*;
    use crate::config::Config;

    fn people(channel: Uuid, count: u128) -> Vec<(Uuid, Uuid)> {
        (1..=count).map(|user| (channel, Uuid::from_u128(user))).collect()
    }

    /// Looks once a second, from one second to another.
    fn look(
        nights: &mut Nights,
        start: Instant,
        seconds: std::ops::Range<u64>,
        who: &[(Uuid, Uuid)],
    ) -> usize {
        let at = |second| start + Duration::from_secs(second);
        seconds.map(|second| nights.update(at(second), who.iter().copied()).len()).sum()
    }

    #[test]
    fn a_game_night_takes_three_people_and_half_an_hour() {
        let (id, start) = (Uuid::nil(), Instant::now());
        let mut nights = Nights::default();
        // One person with several devices is still one.
        let mut two = people(id, 2);
        two.extend(people(id, 2));
        assert_eq!(look(&mut nights, start, 0..4000, &two), 0);
        let three = people(id, 3);
        assert_eq!(look(&mut nights, start, 4000..5800, &three), 0);
        assert_eq!(look(&mut nights, start, 5800..5801, &three), 1);
        // The database is not asked every second for the rest of the evening.
        assert_eq!(look(&mut nights, start, 5801..5860, &three), 0);
        assert_eq!(look(&mut nights, start, 5860..5861, &three), 1);
        // People in different channels are not together.
        let apart = [people(Uuid::from_u128(1), 2), people(Uuid::from_u128(2), 1)].concat();
        assert_eq!(look(&mut Nights::default(), start, 0..4000, &apart), 0);
    }

    #[test]
    fn a_short_break_does_not_start_it_again_and_counts_for_nothing() {
        let (id, start) = (Uuid::nil(), Instant::now());
        let (two, three) = (people(id, 2), people(id, 3));
        let mut nights = Nights::default();
        look(&mut nights, start, 0..1000, &three);
        look(&mut nights, start, 1000..1298, &two);
        // 999 seconds are done, and the first look after the break adds none.
        assert_eq!(look(&mut nights, start, 1298..2099, &three), 0);
        assert_eq!(look(&mut nights, start, 2099..2100, &three), 1);

        let mut nights = Nights::default();
        look(&mut nights, start, 0..1000, &three);
        look(&mut nights, start, 1000..1300, &two);
        assert_eq!(look(&mut nights, start, 1300..3100, &three), 0);
        assert_eq!(look(&mut nights, start, 3100..3101, &three), 1);

        // Nobody looked while the media server was away.
        let mut nights = Nights::default();
        look(&mut nights, start, 0..1700, &three);
        assert_eq!(look(&mut nights, start, 1900..1901, &three), 0);
    }

    #[sqlx::test]
    async fn each_pet_grows_once_a_day(db: PgPool) {
        let (server, user) = (Uuid::now_v7(), Uuid::now_v7());
        let [new, yesterday, today, away, none] = std::array::from_fn(|_| Uuid::now_v7());
        sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
            "INSERT INTO users (id, username, display_name, password_hash)
                 VALUES ('{user}', 'ann', 'ann', '');
             INSERT INTO servers (id, name, owner_id) VALUES ('{server}', 's', '{user}');
             INSERT INTO channels (id, server_id, name, topic, position, kind)
                 SELECT id::uuid, '{server}', 'c', '', 0, 'voice'
                 FROM unnest(ARRAY['{new}', '{yesterday}', '{today}', '{away}', '{none}']) id;
             UPDATE servers SET away_channel_id = '{away}', away_minutes = 5;
             INSERT INTO channel_pets (channel_id, name, kind, game_nights, last_counted_at) VALUES
                 ('{new}', 'a', 'fox', 0, NULL),
                 ('{yesterday}', 'b', 'fox', 4, now() - interval '20 hours 1 second'),
                 ('{today}', 'c', 'fox', 4, now() - interval '19 hours'),
                 ('{away}', 'd', 'fox', 0, NULL)"
        )))
        .execute(&db)
        .await
        .unwrap();
        let config = Config {
            listen: ([127, 0, 0, 1], 0).into(),
            trusted_proxies: Vec::new(),
            calls: None,
            files: None,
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
            max_emoji_bytes: 0,
            max_gif_bytes: 0,
        };
        let app = App::new(db.clone(), config);
        let who: Vec<_> =
            [new, yesterday, today, away, none].iter().flat_map(|id| people(*id, 3)).collect();
        let start = Instant::now();
        let mut nights = Nights::default();
        look(&mut nights, start, 0..1800, &who);
        for second in 1800..1920 {
            let now = start + Duration::from_secs(second);
            count_nights(&app, &mut nights, now, who.iter().copied()).await;
        }

        let grown: Vec<(String, i32)> =
            sqlx::query_as("SELECT name, game_nights FROM channel_pets ORDER BY name")
                .fetch_all(&db)
                .await
                .unwrap();
        // Nobody is playing in the channel for people who are away.
        let wanted = [("a", 1), ("b", 5), ("c", 4), ("d", 0)];
        assert_eq!(grown, wanted.map(|(name, count)| (name.to_owned(), count)));
        let events: Vec<String> =
            sqlx::query_scalar("SELECT kind FROM events").fetch_all(&db).await.unwrap();
        assert_eq!(events, ["channels_changed", "channels_changed"]);
        // The log would tell when people meet.
        let logged: i64 =
            sqlx::query_scalar("SELECT count(*) FROM log").fetch_one(&db).await.unwrap();
        assert_eq!(logged, 0);
    }
}
