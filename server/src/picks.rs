//! Who picks the next game or film in a voice channel: whoever has waited longest.
//!
//! The database holds the list, with the day of each person's last turn and what they chose then.
//! Who passed is only in memory, and counts for one evening. People put themselves on the list, so
//! that whoever took themselves off stays off without us having to remember that.

use std::{
    collections::{HashMap, HashSet},
    sync::{Mutex, MutexGuard},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::{Date, OffsetDateTime};
use uuid::Uuid;

use crate::{
    App, access,
    auth::Caller,
    channels::Kind,
    error::{Error, Result, invalid},
    events::{self, Wake},
    extract::{Json, Path},
    log::Entry,
    overrides::Place,
    permissions::Permissions,
    tasks::day,
    text,
};

type State = axum::extract::State<App>;

const PEOPLE_PER_CHANNEL: i64 = 100;
const CHOICE_CHARS: usize = 100;
/// How long a call can be empty before the evening is over.
const ALL_AWAY: Duration = Duration::from_secs(10 * 60);
/// In some calls there is always someone, so a pass also ends by itself.
const LONGEST_PASS: Duration = Duration::from_secs(12 * 60 * 60);
const LOOK_EVERY: Duration = Duration::from_secs(10);
const NOT_ON_IT: Error = Error::Conflict("You are not on this list.");

#[derive(Serialize)]
pub struct Picks {
    /// Whoever waited longest comes first, whether they are in the call or not.
    people: Vec<Picker>,
}

#[derive(Serialize, sqlx::FromRow)]
struct Picker {
    user_id: Uuid,
    name: String,
    /// Such as 2026-12-31. Empty before their first turn.
    last_turn: Option<String>,
    choice: Option<String>,
    /// They let the others go first this evening.
    #[sqlx(skip)]
    passed: bool,
}

#[derive(Deserialize)]
pub struct Chosen {
    /// What they chose. May be left out.
    choice: Option<String>,
    /// Today, where they live.
    day: String,
}

/// Who passed, by channel. A restart forgets it.
#[derive(Default)]
pub struct Passes(Mutex<HashMap<Uuid, Evening>>);

struct Evening {
    server_id: Uuid,
    /// Since when.
    passed: HashMap<Uuid, Instant>,
    /// Since when nobody has been in the call.
    all_left: Option<Instant>,
}

impl Passes {
    fn all(&self) -> MutexGuard<'_, HashMap<Uuid, Evening>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn add(&self, server_id: Uuid, channel_id: Uuid, user_id: Uuid, now: Instant) {
        let new = || Evening { server_id, passed: HashMap::new(), all_left: None };
        self.all().entry(channel_id).or_insert_with(new).passed.insert(user_id, now);
    }

    /// Answers whether they had passed.
    fn end(&self, channel_id: Uuid, user_id: Uuid) -> bool {
        let mut all = self.all();
        all.get_mut(&channel_id).is_some_and(|e| e.passed.remove(&user_id).is_some())
    }

    fn of(&self, channel_id: Uuid) -> HashSet<Uuid> {
        let all = self.all();
        all.get(&channel_id).map(|e| e.passed.keys().copied().collect()).unwrap_or_default()
    }

    /// For an account that was deleted.
    pub fn forget(&self, user_id: Uuid) {
        for evening in self.all().values_mut() {
            evening.passed.remove(&user_id);
        }
    }

    /// Ends what is over, and returns the servers and channels where that made a difference.
    fn look(&self, people_in: impl Fn(Uuid) -> HashSet<Uuid>, now: Instant) -> Vec<(Uuid, Uuid)> {
        let mut changed = Vec::new();
        self.all().retain(|channel_id, evening| {
            let is_empty = people_in(*channel_id).is_empty();
            evening.all_left = is_empty.then(|| evening.all_left.unwrap_or(now));
            let is_over = evening.all_left.is_some_and(|since| now - since >= ALL_AWAY);
            let before = evening.passed.len();
            evening.passed.retain(|_, since| !is_over && now - *since < LONGEST_PASS);
            if evening.passed.len() != before {
                changed.push((evening.server_id, *channel_id));
            }
            !evening.passed.is_empty()
        });
        changed
    }
}

/// Ends each evening, for ever.
pub async fn watch(app: App) {
    let mut often = tokio::time::interval(LOOK_EVERY);
    loop {
        often.tick().await;
        for (server, channel) in
            app.passes.look(|channel| app.keys.people_in(channel), Instant::now())
        {
            let _ = app.wakes.send(Wake::Picks(server, channel));
        }
    }
}

pub async fn list(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<Json<Picks>> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    Ok(Json(of_channel(&app, &mut db, channel_id).await?))
}

/// Puts the caller at the end of the list. Changes nothing if they are on it.
pub async fn join(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<Json<Picks>> {
    app.limits.count(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    let (kind, count): (Kind, i64) = sqlx::query_as(
        "SELECT kind, (SELECT count(*) FROM picks WHERE channel_id = $1 AND user_id <> $2)
         FROM channels WHERE id = $1",
    )
    .bind(channel_id)
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    if kind != Kind::Voice {
        return Err(Error::Conflict("Only voice channels have this list."));
    }
    if count >= PEOPLE_PER_CHANNEL {
        return Err(Error::Conflict("This list has 100 people, which is the most."));
    }
    let joined = sqlx::query(
        "INSERT INTO picks (channel_id, user_id, server_id, place)
         SELECT $1, $2, $3, coalesce(max(place), 0) + 1 FROM picks WHERE channel_id = $1
         ON CONFLICT (channel_id, user_id) DO NOTHING",
    )
    .bind(channel_id)
    .bind(caller.user_id)
    .bind(access.server_id)
    .execute(&mut *tx)
    .await?;
    if joined.rows_affected() > 0 {
        // From before they left the server and came back.
        app.passes.end(channel_id, caller.user_id);
        events::picks_changed(&mut tx, access.server_id, channel_id).await?;
    }
    let picks = of_channel(&app, &mut tx, channel_id).await?;
    tx.commit().await?;
    Ok(Json(picks))
}

/// The caller had their turn, and goes to the end. They need not have been next, because groups
/// swap turns, and can say so later from anywhere.
pub async fn chosen(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Chosen>,
) -> Result<Json<Picks>> {
    app.limits.count(caller.user_id)?;
    let choice = body.choice.map(|c| text::line("What you chose", &c, CHOICE_CHARS)).transpose()?;
    let choice = choice.filter(|choice| !choice.is_empty());
    let day = today(&body.day, OffsetDateTime::now_utc().date())?;
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    let moved = sqlx::query(
        "UPDATE picks SET last_turn = $3, choice = $4,
             place = (SELECT max(place) + 1 FROM picks WHERE channel_id = $1)
         WHERE channel_id = $1 AND user_id = $2",
    )
    .bind(channel_id)
    .bind(caller.user_id)
    .bind(day)
    .bind(choice)
    .execute(&mut *tx)
    .await?;
    if moved.rows_affected() == 0 {
        return Err(NOT_ON_IT);
    }
    // Before others hear of it, so that they don't still see the pass.
    app.passes.end(channel_id, caller.user_id);
    events::picks_changed(&mut tx, access.server_id, channel_id).await?;
    let picks = of_channel(&app, &mut tx, channel_id).await?;
    tx.commit().await?;
    Ok(Json(picks))
}

/// Lets the others go first this evening. The caller keeps their place.
pub async fn pass(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<Json<Picks>> {
    app.limits.count(caller.user_id)?;
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    let is_on_it: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM picks WHERE channel_id = $1 AND user_id = $2)",
    )
    .bind(channel_id)
    .bind(caller.user_id)
    .fetch_one(&mut *db)
    .await?;
    if !is_on_it {
        return Err(NOT_ON_IT);
    }
    if !app.keys.people_in(channel_id).contains(&caller.user_id) {
        return Err(Error::Conflict("You are not in that channel's call."));
    }
    app.passes.add(access.server_id, channel_id, caller.user_id, Instant::now());
    let _ = app.wakes.send(Wake::Picks(access.server_id, channel_id));
    Ok(Json(of_channel(&app, &mut db, channel_id).await?))
}

pub async fn take_back_pass(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Picks>> {
    app.limits.count(caller.user_id)?;
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    if app.passes.end(channel_id, caller.user_id) {
        let _ = app.wakes.send(Wake::Picks(access.server_id, channel_id));
    }
    Ok(Json(of_channel(&app, &mut db, channel_id).await?))
}

/// Takes the caller off, with everything the list says about them. Works during a timeout and
/// where they can't see the channel any more. So the answer is always the same, and tells them
/// nothing about a channel.
pub async fn leave(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    remove(&app, &mut tx, channel_id, caller.user_id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Takes someone else off, such as for what they wrote.
pub async fn take_off(
    app: State,
    caller: Caller,
    Path((channel_id, user_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::MANAGE_MESSAGES)?;
    if !remove(&app, &mut tx, channel_id, user_id).await? {
        return Err(Error::NotFound);
    }
    if user_id != caller.user_id {
        Entry::new("picker_removed")
            .place(Place::Channel(channel_id))
            .person(user_id)
            .add(&mut tx, &access)
            .await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

async fn remove(app: &App, db: &mut PgConnection, channel_id: Uuid, user_id: Uuid) -> Result<bool> {
    let server_id: Option<Uuid> = sqlx::query_scalar(
        "DELETE FROM picks WHERE channel_id = $1 AND user_id = $2 RETURNING server_id",
    )
    .bind(channel_id)
    .bind(user_id)
    .fetch_optional(&mut *db)
    .await?;
    app.passes.end(channel_id, user_id);
    if let Some(server_id) = server_id {
        events::picks_changed(db, server_id, channel_id).await?;
    }
    Ok(server_id.is_some())
}

async fn of_channel(app: &App, db: &mut PgConnection, channel_id: Uuid) -> Result<Picks> {
    let mut people: Vec<Picker> = sqlx::query_as(
        "SELECT p.user_id, u.display_name AS name, to_char(p.last_turn, 'YYYY-MM-DD') AS last_turn,
             p.choice
         FROM picks p JOIN users u ON u.id = p.user_id WHERE p.channel_id = $1 ORDER BY p.place",
    )
    .bind(channel_id)
    .fetch_all(db)
    .await?;
    let passed = app.passes.of(channel_id);
    for person in &mut people {
        person.passed = passed.contains(&person.user_id);
    }
    Ok(Picks { people })
}

/// Today is up to a day off from ours where someone lives.
fn today(value: &str, ours: Date) -> Result<Date> {
    let day = day(value)?;
    if (day - ours).whole_days().abs() > 1 {
        return invalid("That day is not today.");
    }
    Ok(day)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_pass_counts_for_one_evening() {
        let (server, here, ann, bob) =
            (Uuid::new_v4(), Uuid::new_v4(), Uuid::new_v4(), Uuid::new_v4());
        let passes = Passes::default();
        let start = Instant::now();
        let at = |minutes: u64| start + Duration::from_secs(minutes * 60);
        let nobody = |_| HashSet::new();
        let someone = |_| HashSet::from([bob]);

        passes.add(server, here, ann, at(0));
        // A lost connection does not end it, and the time starts anew after it.
        assert!(passes.look(nobody, at(1)).is_empty());
        assert!(passes.look(someone, at(10)).is_empty());
        assert!(passes.look(nobody, at(15)).is_empty());
        assert!(passes.look(nobody, at(24)).is_empty());
        assert_eq!(passes.of(here), [ann].into());
        assert_eq!(passes.look(nobody, at(25)), [(server, here)]);
        assert!(passes.of(here).is_empty() && passes.all().is_empty());

        // In a call that never ends.
        passes.add(server, here, ann, at(100));
        passes.add(server, here, bob, at(200));
        assert!(passes.look(someone, at(819)).is_empty());
        assert_eq!(passes.look(someone, at(820)), [(server, here)]);
        assert_eq!(passes.of(here), [bob].into());

        passes.forget(bob);
        assert!(passes.look(someone, at(821)).is_empty());
        assert!(passes.all().is_empty());
    }

    #[test]
    fn today_can_be_a_day_off() {
        let ours = day("2026-12-31").unwrap();
        for good in ["2026-12-30", "2026-12-31", "2027-01-01"] {
            assert_eq!(today(good, ours).unwrap().to_string(), good);
        }
        for bad in ["2026-12-29", "2027-01-02", "tomorrow", ""] {
            assert!(today(bad, ours).is_err(), "{bad}");
        }
    }
}
