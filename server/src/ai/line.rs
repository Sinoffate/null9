//! Who waits for an answer. Only in memory: a restart forgets it.

use std::{
    collections::{BTreeSet, HashMap, HashSet, VecDeque},
    sync::{Arc, Mutex, MutexGuard},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::Serialize;
use time::OffsetDateTime;
use tokio::sync::{Notify, broadcast};
use uuid::Uuid;

use super::model::Problem;
use crate::{
    App,
    error::{Error, Result},
};

const MOST_WAITING: usize = 20;
const MOST_IN_AN_HOUR: usize = 20;
const HOUR: Duration = Duration::from_secs(3600);
const DAY: Duration = Duration::from_secs(24 * 3600);

// These have codes of their own, because apps send again by themselves after
// `too_many_requests`.
pub const ALREADY_WAITING: Error = Error::Refused(
    StatusCode::TOO_MANY_REQUESTS,
    "ai_waiting",
    "Your last question is still waiting. You can ask the next one once it is answered.",
);
const TOO_MANY_PEOPLE: Error = Error::Refused(
    StatusCode::TOO_MANY_REQUESTS,
    "ai_busy",
    "Too many people are asking right now. Try again in a few minutes.",
);

#[derive(Clone, Copy, Debug)]
pub struct Question {
    pub id: Uuid,
    /// The question itself, if it stands in the channel.
    pub root_id: Uuid,
    pub channel_id: Uuid,
    pub server_id: Uuid,
    pub asker: Uuid,
}

/// What everyone in the channel may know about a question.
#[derive(Clone, Debug, Serialize)]
pub struct Waiting {
    question_id: Uuid,
    root_id: Uuid,
    asked_by: Uuid,
    /// How many come before it, also from other channels and servers.
    ahead: usize,
    /// Whether the model works on it now.
    answering: bool,
}

/// All questions of a channel that wait, for live connections.
#[derive(Clone, Debug)]
pub struct News {
    pub server_id: Uuid,
    pub channel_id: Uuid,
    pub questions: Arc<Vec<Waiting>>,
}

/// How it went lately, for the people who run this machine.
#[derive(Clone, Default, Serialize)]
pub struct Report {
    last_answer: Option<LastAnswer>,
    /// The last one, until the model answers again.
    pub problem: Option<Since>,
    asked_in_a_day: usize,
    test: Option<Test>,
}

#[derive(Clone, Serialize)]
struct LastAnswer {
    #[serde(with = "time::serde::rfc3339")]
    at: OffsetDateTime,
    milliseconds: u64,
}

#[derive(Clone, Serialize)]
pub struct Since {
    kind: Problem,
    #[serde(with = "time::serde::rfc3339")]
    since: OffsetDateTime,
}

#[derive(Clone, Serialize)]
struct Test {
    is_running: bool,
    text: Option<String>,
    problem: Option<Problem>,
}

impl Report {
    pub fn note(&mut self, kind: Problem) {
        if self.problem.as_ref().is_none_or(|p| p.kind != kind) {
            self.problem = Some(Since { kind, since: OffsetDateTime::now_utc() });
        }
    }
}

pub struct Line {
    state: Mutex<State>,
    /// Woken when a question was added.
    added: Notify,
    pub news: broadcast::Sender<News>,
}

#[derive(Default)]
struct State {
    waiting: VecDeque<Question>,
    /// The one that the model works on, and what stops that.
    now: Option<(Question, Arc<Notify>)>,
    /// People whose question is being saved.
    reserved: HashSet<Uuid>,
    /// When each person asked in the last hour, and everyone in the last day.
    asked: HashMap<Uuid, VecDeque<Instant>>,
    asked_by_all: VecDeque<Instant>,
    report: Report,
}

impl Default for Line {
    fn default() -> Self {
        Self { state: Mutex::default(), added: Notify::new(), news: broadcast::Sender::new(256) }
    }
}

/// A place in the line for a message that is being saved.
pub struct Reservation {
    app: App,
    asker: Uuid,
}

pub fn reserve(app: &App, asker: Uuid) -> Result<Reservation> {
    app.ai.line.state().reserve(asker)?;
    Ok(Reservation { app: app.clone(), asker })
}

impl Reservation {
    /// Call once the message is saved.
    pub fn fill(self, question: Question) {
        let line = &self.app.ai.line;
        line.change(|state| {
            state.reserved.remove(&self.asker);
            state.count(self.asker, Instant::now());
            state.waiting.push_back(question);
        });
        line.added.notify_one();
    }
}

impl Drop for Reservation {
    fn drop(&mut self) {
        self.app.ai.line.state().reserved.remove(&self.asker);
    }
}

impl State {
    fn all(&self) -> impl Iterator<Item = &Question> {
        self.now.iter().map(|(question, _)| question).chain(&self.waiting)
    }

    fn reserve(&mut self, asker: Uuid) -> Result<()> {
        if self.reserved.contains(&asker) || self.all().any(|q| q.asker == asker) {
            return Err(ALREADY_WAITING);
        }
        if let Some(wait) = self.wait(asker, Instant::now()) {
            return Err(Error::AskedTooMuch(wait));
        }
        if self.waiting.len() + self.reserved.len() >= MOST_WAITING {
            return Err(TOO_MANY_PEOPLE);
        }
        self.reserved.insert(asker);
        Ok(())
    }

    /// How many seconds until this person can ask again, if they asked too much.
    fn wait(&mut self, asker: Uuid, now: Instant) -> Option<i32> {
        self.asked.retain(|_, times| {
            drop_older(times, HOUR, now);
            !times.is_empty()
        });
        let times = self.asked.get(&asker).filter(|times| times.len() >= MOST_IN_AN_HOUR)?;
        let left = HOUR.saturating_sub(now.duration_since(*times.front()?));
        Some(left.as_secs() as i32 + 1)
    }

    fn count(&mut self, asker: Uuid, now: Instant) {
        self.asked.entry(asker).or_default().push_back(now);
        self.asked_by_all.push_back(now);
        drop_older(&mut self.asked_by_all, DAY, now);
    }

    fn in_channel(&self, channel_id: Uuid) -> Vec<Waiting> {
        let all = self.all().enumerate().filter(|(_, q)| q.channel_id == channel_id);
        all.map(|(ahead, q)| Waiting {
            question_id: q.id,
            root_id: q.root_id,
            asked_by: q.asker,
            ahead,
            answering: ahead == 0 && self.now.is_some(),
        })
        .collect()
    }

    fn channels(&self) -> BTreeSet<(Uuid, Uuid)> {
        self.all().map(|q| (q.server_id, q.channel_id)).collect()
    }
}

fn drop_older(times: &mut VecDeque<Instant>, than: Duration, now: Instant) {
    while times.front().is_some_and(|at| now.duration_since(*at) >= than) {
        times.pop_front();
    }
}

impl Line {
    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Changes who waits, and tells every channel with a question in the line before or after.
    fn change<T>(&self, change: impl FnOnce(&mut State) -> T) -> T {
        let mut state = self.state();
        let mut channels = state.channels();
        let changed = change(&mut state);
        channels.extend(state.channels());
        for (server_id, channel_id) in channels {
            let questions = Arc::new(state.in_channel(channel_id));
            // Fails only when nobody is connected.
            let _ = self.news.send(News { server_id, channel_id, questions });
        }
        changed
    }

    pub fn in_channel(&self, channel_id: Uuid) -> Vec<Waiting> {
        self.state().in_channel(channel_id)
    }

    /// Drops questions that nobody wants answered any more, also the one that the model works
    /// on. The database decides what becomes of them: this only keeps nobody waiting for it.
    pub fn forget(&self, is_gone: impl Fn(&Question) -> bool) {
        if !self.state().all().any(&is_gone) {
            return;
        }
        self.change(|state| {
            state.waiting.retain(|question| !is_gone(question));
            if let Some((_, stop)) = state.now.take_if(|(question, _)| is_gone(question)) {
                stop.notify_one();
            }
        });
    }

    /// Waits for the next question. The one before it is done.
    pub async fn next(&self) -> (Question, Arc<Notify>) {
        loop {
            let is_idle = {
                let state = self.state();
                state.now.is_none() && state.waiting.is_empty()
            };
            if !is_idle {
                let next = self.change(|state| {
                    state.now = state.waiting.pop_front().map(|q| (q, Arc::default()));
                    state.now.clone()
                });
                if let Some(next) = next {
                    return next;
                }
            }
            self.added.notified().await;
        }
    }

    pub fn note(&self, result: Result<Duration, Problem>) {
        let mut state = self.state();
        match result {
            Ok(took) => {
                let at = OffsetDateTime::now_utc();
                let milliseconds = took.as_millis() as u64;
                state.report.last_answer = Some(LastAnswer { at, milliseconds });
                state.report.problem = None;
            }
            Err(problem) => state.report.note(problem),
        }
    }

    pub fn report(&self) -> Report {
        let mut state = self.state();
        drop_older(&mut state.asked_by_all, DAY, Instant::now());
        Report { asked_in_a_day: state.asked_by_all.len(), ..state.report.clone() }
    }

    /// False if one is running.
    pub fn start_test(&self) -> bool {
        let test = &mut self.state().report.test;
        if test.as_ref().is_some_and(|test| test.is_running) {
            return false;
        }
        *test = Some(Test { is_running: true, text: None, problem: None });
        true
    }

    pub fn end_test(&self, result: Result<String, Problem>) {
        let problem = result.as_ref().err().copied();
        let test = Test { is_running: false, text: result.ok(), problem };
        self.state().report.test = Some(test);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn twenty_questions_in_any_hour() {
        let mut state = State::default();
        let (ann, bob) = (Uuid::from_u128(1), Uuid::from_u128(2));
        let start = Instant::now();
        let minute = |n: u64| start + Duration::from_secs(n * 60);
        for n in 0..20 {
            assert_eq!(state.wait(ann, minute(n)), None);
            state.count(ann, minute(n));
        }
        assert_eq!(state.wait(ann, minute(20)), Some(40 * 60 + 1));
        assert_eq!(state.wait(bob, minute(20)), None);
        // The first one is an hour old, but not yet the second.
        assert_eq!(state.wait(ann, minute(60)), None);
        state.count(ann, minute(60));
        assert_eq!(state.wait(ann, minute(60)), Some(61));
        assert_eq!(state.wait(bob, minute(500)), None);
        assert!(state.asked.is_empty());
    }
}
