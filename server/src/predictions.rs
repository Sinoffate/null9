//! Friendly predictions: someone asks who wins, and people put points on an answer. They are for
//! the people in a call, for those who watch a stream, or for both. All of it is in memory only,
//! and the points are gone the next morning. The rules are in `rules`.
//!
//! These are no rounds, because one can go on for an hour. Meanwhile people want a ready check,
//! and a stream can have something else beside it.

mod rules;

use std::{
    collections::{HashMap, HashSet},
    sync::{Arc, Mutex, MutexGuard},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::Deserialize;
use sqlx::PgPool;
use time::OffsetDateTime;
use tokio::{sync::broadcast, time::MissedTickBehavior};
use uuid::Uuid;

use self::rules::{Evening, Guessed, Prediction, START, Why};
use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    error::{Error, Result},
    extract::{Json, Path},
    permissions::Permissions,
    places::Place,
    streams,
};

pub use self::rules::Shown;

type State = axum::extract::State<App>;

const LOOK_EVERY: Duration = Duration::from_secs(1);
const OVER: Error = Error::Conflict("That is over already.");
const NOT_HERE: Error =
    Error::Conflict("This device is not in that channel's call, and does not watch the stream.");

pub struct Predictions {
    all: Mutex<All>,
    news: broadcast::Sender<News>,
}

#[derive(Default)]
struct All {
    running: Vec<Prediction>,
    evening: Evening,
    /// When everyone has the same points again. `None` while nobody has asked anything.
    evening_ends: Option<OffsetDateTime>,
}

/// On its way to the devices that a prediction is for.
#[derive(Clone)]
pub struct News {
    prediction: Arc<Prediction>,
    points: Arc<HashMap<Uuid, u64>>,
    /// Set when nobody else may notice that something changed.
    only: Option<Uuid>,
}

impl News {
    pub fn server_id(&self) -> Uuid {
        self.prediction.place.server_id
    }

    pub fn channel_id(&self) -> Uuid {
        self.prediction.place.channel_id
    }

    /// The only way to what is in it. `None` if this device is not to be told.
    pub fn seen_by(&self, app: &App, caller: &Caller) -> Option<Shown> {
        if self.only.is_some_and(|only| only != caller.user_id)
            || !self.prediction.place.has(app, caller)
        {
            return None;
        }
        let points = self.points.get(&caller.user_id).copied().unwrap_or(START);
        Some(self.prediction.seen_by(caller.user_id, points, Instant::now()))
    }
}

impl Default for Predictions {
    fn default() -> Self {
        Self { all: Mutex::default(), news: broadcast::Sender::new(256) }
    }
}

impl Predictions {
    pub fn subscribe(&self) -> broadcast::Receiver<News> {
        self.news.subscribe()
    }

    fn lock(&self) -> MutexGuard<'_, All> {
        self.all.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Call this while everything is locked, so that apps hear of changes in their order.
    fn tell(&self, prediction: &Prediction, evening: &Evening, only: Option<Uuid>) {
        let points = Arc::new(evening.all(prediction.place.server_id));
        // Fails only when nobody is connected.
        let _ = self.news.send(News { prediction: Arc::new(prediction.clone()), points, only });
    }

    /// `evening_ends` counts only for the first one of an evening.
    fn start(&self, new: Prediction, evening_ends: OffsetDateTime) -> Result<()> {
        let mut all = self.lock();
        if all.running.iter().any(|old| old.place.meets(&new.place)) {
            return Err(Error::Conflict("Another prediction is still going on."));
        }
        all.evening_ends.get_or_insert(evening_ends);
        self.tell(&new, &all.evening, None);
        all.running.push(new);
        Ok(())
    }

    /// Changes one. If `change` answers that something is different, everyone it is for is
    /// told. A refusal has to leave it as it was.
    fn change(
        &self,
        (channel_id, id): (Uuid, Uuid),
        now: Instant,
        change: impl FnOnce(&mut Prediction, &mut Evening) -> Result<Change>,
    ) -> Result<()> {
        let mut all = self.lock();
        let All { running, evening, .. } = &mut *all;
        let is_it = |one: &&mut Prediction| one.id == id && one.place.channel_id == channel_id;
        let prediction = running.iter_mut().find(is_it).ok_or(OVER)?;
        // Before anything else, so that no guess comes too late.
        let closed = prediction.close_in_time(now);
        let done = change(prediction, evening);
        match &done {
            _ if closed => self.tell(prediction, evening, None),
            Ok(Change::All) => self.tell(prediction, evening, None),
            Ok(Change::Only(user_id)) => self.tell(prediction, evening, Some(*user_id)),
            Ok(Change::None) | Err(_) => {}
        }
        running.retain(|one| !one.is_over());
        done.map(|_| ())
    }

    /// Those that have a prediction.
    fn streams(&self) -> Vec<Uuid> {
        self.lock().running.iter().filter_map(|one| one.place.stream_id).collect()
    }

    fn place_of(&self, (channel_id, id): (Uuid, Uuid)) -> Result<Place> {
        let all = self.lock();
        let found = all.running.iter().find(|one| one.id == id).map(|one| one.place);
        found.filter(|place| place.channel_id == channel_id).ok_or(OVER)
    }

    /// Closes and ends what is due.
    fn look(&self, around: &impl Around, now: Instant, clock: OffsetDateTime) {
        let mut all = self.lock();
        let All { running, evening, evening_ends } = &mut *all;
        let is_new_day = evening_ends.is_some_and(|ends| clock >= ends);
        for one in running.iter_mut() {
            let closed = one.close_in_time(now);
            let (asker_is_here, over) = around.at(&one.place, one.started_by);
            let moved = one.notice_asker(asker_is_here, now);
            let gone = one.is_abandoned(now).then_some(Why::AskerGone);
            let why = is_new_day.then_some(Why::NewDay).or(over).or(gone);
            if let Some(why) = why {
                one.call_off(why, None, evening);
            }
            if closed || moved || why.is_some() {
                self.tell(one, evening, None);
            }
        }
        running.retain(|one| !one.is_over());
        if is_new_day || running.is_empty() && evening.is_unused() {
            (*evening, *evening_ends) = Default::default();
        }
    }

    /// Takes out everything about someone whose account was deleted.
    pub fn forget(&self, user_id: Uuid) {
        let mut all = self.lock();
        let All { running, evening, .. } = &mut *all;
        for one in running.iter_mut() {
            let is_theirs = one.started_by == user_id;
            let guessed = one.forget(user_id);
            if is_theirs {
                one.call_off(Why::AskerGone, None, evening);
            }
            if is_theirs || guessed {
                self.tell(one, evening, None);
            }
        }
        running.retain(|one| !one.is_over());
        evening.forget(user_id);
    }
}

/// Who has to hear of a change.
enum Change {
    None,
    Only(Uuid),
    All,
}

/// What `look` has to know about calls and streams.
trait Around {
    /// Whether this person is there, and why it is over if the call or the stream is.
    fn at(&self, place: &Place, person: Uuid) -> (bool, Option<Why>);
}

struct Real<'a> {
    app: &'a App,
    streams: HashSet<Uuid>,
}

impl Around for Real<'_> {
    fn at(&self, place: &Place, person: Uuid) -> (bool, Option<Why>) {
        if let Some(stream_id) = place.stream_id {
            // Whoever streams is there for as long as the stream goes on.
            let goes_on = self.streams.contains(&stream_id);
            return (goes_on, (!goes_on).then_some(Why::StreamEnded));
        }
        let here = self.app.keys.accounts_in(place.channel_id);
        (here.contains(&person), here.is_empty().then_some(Why::CallEnded))
    }
}

/// Closes and ends predictions, for ever.
pub async fn watch(app: App) {
    let mut often = tokio::time::interval(LOOK_EVERY);
    often.set_missed_tick_behavior(MissedTickBehavior::Delay);
    loop {
        often.tick().await;
        if app.predictions.lock().evening_ends.is_none() {
            continue;
        }
        let asked = app.predictions.streams();
        let running = match streams::still_running(&app.db, &asked).await {
            Ok(running) => running,
            Err(error) => {
                tracing::warn!(?error, "could not look for streams with a prediction");
                // Until that is known, they go on.
                asked.iter().copied().collect()
            }
        };
        // One that was asked meanwhile is not in the list yet.
        let new = app.predictions.streams().into_iter().filter(|id| !asked.contains(id));
        let streams = new.chain(running).collect();
        let around = Real { app: &app, streams };
        app.predictions.look(&around, Instant::now(), OffsetDateTime::now_utc());
    }
}

/// When the next day begins: at 6 in the morning, so that a long evening is one evening.
async fn evening_ends(db: &PgPool, time_zone: &str) -> Result<OffsetDateTime> {
    let ask = |zone: String| {
        sqlx::query_scalar(
            "SELECT (date_trunc('day', now() AT TIME ZONE $1 - interval '6 hours')
                 + interval '1 day 6 hours') AT TIME ZONE $1",
        )
        .bind(zone)
        .fetch_one(db)
    };
    match ask(time_zone.to_owned()).await {
        // PostgreSQL's code for a value that it can't use.
        Err(sqlx::Error::Database(error)) if error.code().as_deref() == Some("22023") => {
            tracing::error!("NULL9_TIME_ZONE is not a known time zone, so this server uses UTC");
            Ok(ask("UTC".into()).await?)
        }
        other => Ok(other?),
    }
}

async fn find_access(app: &App, caller: &Caller, channel_id: Uuid) -> Result<Access> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await
}

/// All that this device may see. For apps that just joined or lost their connection.
pub async fn list(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Vec<Shown>>> {
    find_access(&app, &caller, channel_id).await?;
    let now = Instant::now();
    let all = app.predictions.lock();
    let here = all.running.iter().filter(|one| one.place.channel_id == channel_id);
    // Whoever asked can end it from any device, so they see it there.
    let here = here.filter(|one| one.started_by == caller.user_id || one.place.has(&app, &caller));
    let shown = here.map(|one| {
        let points = all.evening.all(one.place.server_id).get(&caller.user_id).copied();
        one.seen_by(caller.user_id, points.unwrap_or(START), now)
    });
    Ok(Json(shown.collect()))
}

#[derive(Deserialize)]
pub struct Ask {
    question: String,
    answers: Vec<String>,
    /// Left out if it closes only when whoever asked says so.
    seconds: Option<u64>,
    /// The person's own stream, if those who watch it can guess too.
    stream_id: Option<Uuid>,
}

/// For the call that this device is in, for its stream, or for both.
pub async fn ask(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Ask>,
) -> Result<(StatusCode, Json<Shown>)> {
    let access = find_access(&app, &caller, channel_id).await?;
    let asked = rules::check(&body.question, &body.answers, body.seconds)?;
    app.limits.round(caller.user_id)?;
    access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    let device = (caller.user_id, caller.session_id);
    if let Some(stream_id) = body.stream_id
        && !streams::is_running(&app.db, stream_id, device, channel_id).await?
    {
        return Err(Error::Conflict("This device does not stream that here."));
    }
    let evening_ends = evening_ends(&app.db, &app.config.time_zone).await?;
    let in_call = app.keys.is_in_call(device, channel_id);
    if !in_call && body.stream_id.is_none() {
        return Err(Error::Conflict("This device is not in that channel's call."));
    }
    let server_id = access.server_id;
    let place = Place { server_id, channel_id, in_call, stream_id: body.stream_id };
    let now = Instant::now();
    let new = Prediction::new(asked, place, caller.user_id, now);
    // They can't guess, so what they have left does not matter here.
    let shown = new.seen_by(caller.user_id, START, now);
    app.predictions.start(new, evening_ends)?;
    Ok((StatusCode::CREATED, Json(shown)))
}

#[derive(Deserialize)]
pub struct NewGuess {
    /// Where it stands in the list, from 0.
    answer: usize,
    points: u64,
}

/// Also changes an earlier guess. For everyone it is for who may write in the channel.
pub async fn guess(
    app: State,
    caller: Caller,
    Path(which): Path<(Uuid, Uuid)>,
    Json(NewGuess { answer, points }): Json<NewGuess>,
) -> Result<StatusCode> {
    let access = find_access(&app, &caller, which.0).await?;
    if !app.predictions.place_of(which)?.has(&app, &caller) {
        return Err(NOT_HERE);
    }
    access.require_in(which.0, Permissions::SEND_MESSAGES)?;
    app.limits.round_answer(caller.user_id)?;
    app.predictions.change(which, Instant::now(), |prediction, evening| {
        Ok(match prediction.guess(caller.user_id, answer, points, evening)? {
            Guessed::First => Change::All,
            // When others hear of nothing new, they would know that someone changed their mind.
            Guessed::Changed => Change::Only(caller.user_id),
            Guessed::Same => Change::None,
        })
    })?;
    Ok(StatusCode::NO_CONTENT)
}

/// What only the person who asked may do, on any of their devices.
async fn as_asker(
    app: &App,
    caller: &Caller,
    which: (Uuid, Uuid),
    change: impl FnOnce(&mut Prediction, &mut Evening) -> Result<Change>,
) -> Result<StatusCode> {
    find_access(app, caller, which.0).await?;
    app.limits.round_answer(caller.user_id)?;
    app.predictions.change(which, Instant::now(), |prediction, evening| {
        if prediction.started_by != caller.user_id {
            return Err(Error::Forbidden("Only the person who asked can do that."));
        }
        change(prediction, evening)
    })?;
    Ok(StatusCode::NO_CONTENT)
}

/// Nobody can guess any more. Closing what is closed is fine.
pub async fn close(app: State, caller: Caller, path: Path<(Uuid, Uuid)>) -> Result<StatusCode> {
    let close = |prediction: &mut Prediction, _: &mut Evening| {
        Ok(if prediction.close() { Change::All } else { Change::None })
    };
    as_asker(&app, &caller, path.0, close).await
}

#[derive(Deserialize)]
pub struct Happened {
    answer: usize,
}

/// Says what happened, and shares out the points.
pub async fn settle(
    app: State,
    caller: Caller,
    path: Path<(Uuid, Uuid)>,
    Json(Happened { answer }): Json<Happened>,
) -> Result<StatusCode> {
    let settle = |prediction: &mut Prediction, evening: &mut Evening| {
        prediction.settle(answer, evening).map(|()| Change::All)
    };
    as_asker(&app, &caller, path.0, settle).await
}

/// For whoever asked, on any device, and for whoever may move people.
pub async fn call_off(
    app: State,
    caller: Caller,
    Path(which): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let access = find_access(&app, &caller, which.0).await?;
    let done = app.predictions.change(which, Instant::now(), |prediction, evening| {
        if prediction.started_by != caller.user_id {
            access.require_in(which.0, Permissions::MOVE_MEMBERS)?;
        }
        prediction.call_off(Why::CalledOff, Some(caller.user_id), evening);
        Ok(Change::All)
    });
    match done {
        // Ending what has ended is fine.
        Ok(()) | Err(Error::Conflict(_)) => Ok(StatusCode::NO_CONTENT),
        Err(error) => Err(error),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Who is there, and whether the call or stream is over.
    struct Fake(HashSet<Uuid>, Option<Why>);

    impl Around for Fake {
        fn at(&self, _: &Place, person: Uuid) -> (bool, Option<Why>) {
            (self.0.contains(&person), self.1)
        }
    }

    struct Scene {
        predictions: Predictions,
        news: broadcast::Receiver<News>,
        place: Place,
        id: Uuid,
        ann: Uuid,
        bob: Uuid,
        start: Instant,
        clock: OffsetDateTime,
    }

    fn new(place: Place, user_id: Uuid, now: Instant) -> Prediction {
        let asked = rules::check("Who?", &["Red".into(), "Blue".into()], Some(60)).unwrap();
        Prediction::new(asked, place, user_id, now)
    }

    /// Ann asks, and Bob puts 30 points on "Red". The evening ends in 1000 seconds.
    fn scene() -> Scene {
        let predictions = Predictions::default();
        let [server_id, channel_id, ann, bob] = std::array::from_fn(|_| Uuid::new_v4());
        let place = Place { server_id, channel_id, in_call: true, stream_id: None };
        let (start, clock) = (Instant::now(), OffsetDateTime::now_utc());
        let first = new(place, ann, start);
        let id = first.id;
        predictions.start(first, clock + Duration::from_secs(1000)).unwrap();
        let guess = |one: &mut Prediction, evening: &mut Evening| {
            one.guess(bob, 0, 30, evening).map(|_| Change::All)
        };
        predictions.change((channel_id, id), start, guess).unwrap();
        let news = predictions.subscribe();
        Scene { predictions, news, place, id, ann, bob, start, clock }
    }

    impl Scene {
        fn look(&self, around: &Fake, second: u64) {
            let later = Duration::from_secs(second);
            self.predictions.look(around, self.start + later, self.clock + later);
        }

        /// What the next news says about its end and Bob's points.
        fn hear(&mut self) -> Option<(serde_json::Value, u64)> {
            let news = self.news.try_recv().ok()?;
            let points = news.points.get(&self.bob).copied().unwrap_or(START);
            let shown = news.prediction.seen_by(self.bob, points, self.start);
            Some((serde_json::to_value(shown).unwrap()["ended"]["why"].take(), points))
        }

        fn is_empty(&self) -> bool {
            self.predictions.lock().running.is_empty()
        }
    }

    #[test]
    fn the_points_come_back_when_the_call_or_the_stream_ends() {
        for (why, name) in [(Why::CallEnded, "call_ended"), (Why::StreamEnded, "stream_ended")] {
            let mut s = scene();
            s.look(&Fake([s.ann].into(), None), 1);
            assert_eq!(s.hear(), None);
            s.look(&Fake(HashSet::new(), Some(why)), 2);
            assert_eq!(s.hear(), Some((name.into(), 100)));
            assert!(s.is_empty());
        }
    }

    #[test]
    fn the_points_come_back_when_whoever_asked_stays_away() {
        let mut s = scene();
        let nobody = Fake(HashSet::new(), None);
        s.look(&nobody, 59);
        assert_eq!(s.hear(), None);
        // It closes, and from then on she is missed.
        s.look(&nobody, 60);
        assert_eq!(s.hear(), Some((serde_json::Value::Null, 70)));
        s.look(&nobody, 659);
        assert_eq!(s.hear(), None);
        s.look(&nobody, 660);
        assert_eq!(s.hear(), Some(("asker_gone".into(), 100)));
        assert!(s.is_empty());
    }

    #[test]
    fn a_new_day_keeps_nothing() {
        let mut s = scene();
        let here = Fake([s.ann].into(), None);
        s.look(&here, 60);
        s.hear();
        let which = (s.place.channel_id, s.id);
        let settle = |one: &mut Prediction, evening: &mut Evening| {
            one.settle(1, evening).map(|()| Change::All)
        };
        s.predictions.change(which, s.start, settle).unwrap();
        assert_eq!(s.hear(), Some(("settled".into(), 100)));
        s.predictions.start(new(s.place, s.ann, s.start), s.clock).unwrap();
        s.hear();
        s.look(&here, 999);
        s.hear();
        assert!(!s.predictions.lock().evening.is_unused());
        s.look(&here, 1000);
        assert_eq!(s.hear().unwrap().0, "new_day");
        let all = s.predictions.lock();
        assert!(all.running.is_empty() && all.evening.is_unused() && all.evening_ends.is_none());
    }

    #[test]
    fn a_guess_after_the_time_is_refused_and_everyone_hears_that_it_closed() {
        let mut s = scene();
        let late = s.start + Duration::from_secs(60);
        let bob = s.bob;
        let guess = |one: &mut Prediction, evening: &mut Evening| {
            one.guess(bob, 1, 90, evening).map(|_| Change::All)
        };
        assert!(s.predictions.change((s.place.channel_id, s.id), late, guess).is_err());
        let news = s.news.try_recv().unwrap();
        assert!(news.only.is_none() && news.points[&bob] == 70);
        // Neither another channel nor another id leads to it.
        let any = |_: &mut Prediction, _: &mut Evening| Ok(Change::All);
        assert!(s.predictions.change((Uuid::new_v4(), s.id), late, any).is_err());
        assert!(s.predictions.change((s.place.channel_id, Uuid::new_v4()), late, any).is_err());
    }

    #[test]
    fn there_is_one_in_a_call_and_one_beside_a_stream() {
        let s = scene();
        let stream = |in_call, id| Place { in_call, stream_id: Some(id), ..s.place };
        let start = |place| s.predictions.start(new(place, s.bob, s.start), s.clock).is_ok();
        let [one, two] = [(); 2].map(|()| Uuid::new_v4());
        assert!(!start(s.place));
        assert!(!start(stream(true, one)));
        assert!(start(stream(false, one)));
        assert!(!start(stream(false, one)));
        assert!(start(stream(false, two)));
        assert!(start(Place { channel_id: Uuid::new_v4(), ..s.place }));
    }

    #[test]
    fn a_deleted_account_takes_its_question_and_guess_along() {
        let mut s = scene();
        s.predictions.forget(s.bob);
        assert_eq!(s.news.try_recv().unwrap().prediction.seen_by(s.ann, 0, s.start).guessed(), 0);
        assert!(!s.is_empty());
        s.predictions.forget(s.ann);
        assert_eq!(s.hear().unwrap().0, "asker_gone");
        assert!(s.is_empty());
    }

    #[sqlx::test]
    async fn a_day_begins_at_six_by_the_clock_of_the_server(db: PgPool) {
        for zone in ["UTC", "Asia/Tokyo", "America/Los_Angeles"] {
            let ends = evening_ends(&db, zone).await.unwrap();
            let (hour, minutes_left): (i32, i32) = sqlx::query_as(
                "SELECT extract(hour FROM $1 AT TIME ZONE $2)::int,
                     (extract(epoch FROM $1 - now()) / 60)::int",
            )
            .bind(ends)
            .bind(zone)
            .fetch_one(&db)
            .await
            .unwrap();
            assert_eq!(hour, 6, "{zone}");
            // A day has 25 hours when the clocks are set back.
            assert!((0..=25 * 60).contains(&minutes_left), "{zone}: {minutes_left}");
        }
        let utc = evening_ends(&db, "UTC").await.unwrap();
        assert_eq!(evening_ends(&db, "Middle/Earth").await.unwrap(), utc);
    }
}
