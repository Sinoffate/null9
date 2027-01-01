//! Who is in the voice channels that a person put on the home screen of their phone. The
//! phone asks over its quiet connection, and nothing about it is stored or logged.

use std::{
    collections::{BTreeMap, HashMap, hash_map::Entry},
    time::Duration,
};

use serde::{Deserialize, Serialize};
use tokio::time::Instant;
use uuid::Uuid;

use crate::{App, access::Access, error::Result};

/// The least time between two answers on one connection.
const PAUSE: Duration = Duration::from_secs(60);
/// The most channels to look at. The rest of a longer list is left out.
const MOST_CHANNELS: usize = 20;
/// The most people to name in a channel. A home screen has no room for more.
const MOST_NAMES: usize = 3;

#[derive(Deserialize)]
struct FromPhone {
    calls: Question,
}

#[derive(Deserialize)]
pub struct Question {
    channels: Vec<Uuid>,
    /// Whether to say who it is, and not only how many.
    #[serde(default)]
    names: bool,
}

/// The newest question that has no answer yet. Each gets at most one.
#[derive(Default)]
pub struct Questions {
    waiting: Option<Question>,
    /// When the next answer may go out. Null before the first.
    next: Option<Instant>,
}

impl Questions {
    /// Leaves out anything that is not a question.
    pub fn hear(&mut self, text: &str) {
        if let Ok(FromPhone { calls }) = serde_json::from_str(text) {
            self.waiting = Some(calls);
        }
    }

    /// When to answer, or `None` if the phone did not ask.
    pub fn due(&self, now: Instant) -> Option<Instant> {
        self.waiting.as_ref().map(|_| self.next.map_or(now, |next| next.max(now)))
    }

    pub fn take(&mut self, now: Instant) -> Option<Question> {
        let question = self.waiting.take()?;
        self.next = Some(now + PAUSE);
        Some(question)
    }
}

/// Holds only channels with someone in them that the person can see. So one that is hidden or
/// deleted looks the same as an empty one.
#[derive(Serialize)]
pub struct Answer {
    calls: BTreeMap<Uuid, InChannel>,
}

#[derive(Serialize)]
struct InChannel {
    count: usize,
    /// The first few, by name.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    people: Vec<Person>,
}

#[derive(Clone, Serialize)]
struct Person {
    user_id: Uuid,
    name: String,
    /// They have no account, and typed the name themselves.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    is_guest: bool,
}

pub async fn answer(app: &App, user_id: Uuid, mut question: Question) -> Result<Answer> {
    question.channels.truncate(MOST_CHANNELS);
    let mut db = app.db.acquire().await?;
    // Also because the rules of a deleted channel are gone, so nothing would hide it.
    let channels: Vec<(Uuid, Uuid)> =
        sqlx::query_as("SELECT id, server_id FROM channels WHERE id = ANY($1)")
            .bind(&question.channels)
            .fetch_all(&mut *db)
            .await?;
    let present = app.presence.borrow().clone();
    let mut servers: HashMap<Uuid, Option<Access>> = HashMap::new();
    let mut found: Vec<(Uuid, Vec<Uuid>)> = Vec::new();
    for (channel, server) in channels {
        let people: Vec<Uuid> =
            present.get(&server).into_iter().flat_map(|one| one.people_in_call(channel)).collect();
        if people.is_empty() {
            continue;
        }
        if let Entry::Vacant(unknown) = servers.entry(server) {
            unknown.insert(Access::find(&mut db, server, user_id).await?);
        }
        if servers[&server].as_ref().is_some_and(|access| access.can_view(channel)) {
            found.push((channel, people));
        }
    }
    let mut names: Vec<Person> = Vec::new();
    if question.names && !found.is_empty() {
        let all: Vec<Uuid> = found.iter().flat_map(|(_, people)| people).copied().collect();
        let members: Vec<(Uuid, String)> =
            sqlx::query_as("SELECT id, display_name FROM users WHERE id = ANY($1)")
                .bind(all)
                .fetch_all(&mut *db)
                .await?;
        let member = |(user_id, name)| Person { user_id, name, is_guest: false };
        names.extend(members.into_iter().map(member));
        for (channel, _) in &found {
            let guests = present.values().filter_map(|one| one.guests_in(*channel)).flatten();
            names.extend(guests.map(|(user_id, guest)| Person {
                user_id: *user_id,
                name: guest.name.clone(),
                is_guest: true,
            }));
        }
        names.sort_by_cached_key(|person| (person.name.to_lowercase(), person.user_id));
    }
    let calls = found.into_iter().map(|(channel, in_call)| {
        let people = names.iter().filter(|person| in_call.contains(&person.user_id));
        let people = people.take(MOST_NAMES).cloned().collect();
        (channel, InChannel { count: in_call.len(), people })
    });
    Ok(Answer { calls: calls.collect() })
}

#[cfg(test)]
mod tests {
    use super::*;

    const ASKS: &str = r#"{"calls":{"channels":["8c5b2f0e-6a53-4c0b-9d0f-2f3f6d1c7a11"]}}"#;

    #[test]
    fn each_question_gets_one_answer_and_no_more_than_one_a_minute() {
        let start = Instant::now();
        let mut questions = Questions::default();
        assert_eq!(questions.due(start), None);
        assert!(questions.take(start).is_none());

        questions.hear(ASKS);
        assert_eq!(questions.due(start), Some(start));
        assert_eq!(questions.take(start).unwrap().channels.len(), 1);
        // Nothing goes out by itself.
        assert_eq!(questions.due(start + PAUSE * 9), None);

        // Those that come too early get one answer together, once the minute is over.
        questions.hear(ASKS);
        questions.hear(r#"{"calls":{"channels":[],"names":true}}"#);
        let soon = start + Duration::from_secs(10);
        assert_eq!(questions.due(soon), Some(start + PAUSE));
        assert!(questions.take(start + PAUSE).unwrap().names);
        assert_eq!(questions.due(start + PAUSE), None);

        questions.hear(ASKS);
        let later = start + PAUSE * 5;
        assert_eq!(questions.due(later), Some(later));
    }

    #[test]
    fn anything_else_is_no_question() {
        let mut questions = Questions::default();
        for text in ["", "hello", "{}", r#"{"calls":{}}"#, r#"{"calls":{"channels":["x"]}}"#] {
            questions.hear(text);
            assert_eq!(questions.due(Instant::now()), None, "{text}");
        }
    }
}
