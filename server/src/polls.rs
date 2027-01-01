//! Messages with a question and answers to choose from. Everyone who can read the message
//! sees who chose what.

use std::{
    collections::{BTreeSet, HashMap},
    fmt::Write,
    sync::Arc,
};

use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, types::JsonValue};
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    messages::{self, Message},
    text,
};

type State = axum::extract::State<App>;

const ANSWERS: std::ops::RangeInclusive<usize> = 2..=10;
const QUESTION_CHARS: usize = 300;
const ANSWER_CHARS: usize = 100;
/// From an hour to 14 days.
const MINUTES: std::ops::RangeInclusive<i32> = 60..=14 * 24 * 60;

/// How many people a message names for each answer. `votes` names all of them.
const PEOPLE_SHOWN: i32 = 10;

const NOT_CHANGED: Error = Error::Conflict("A poll can't be changed once it is sent.");

#[derive(Clone, Serialize)]
pub struct Poll {
    /// The body of the message as it was written.
    question: String,
    /// Whether one person can choose more than one answer.
    several: bool,
    #[serde(with = "time::serde::rfc3339")]
    ends_at: OffsetDateTime,
    ended: bool,
    /// How many people voted.
    voters: usize,
    answers: Vec<Answer>,
}

#[derive(Clone, Serialize)]
struct Answer {
    text: String,
    votes: usize,
    /// Whether the person who gets this chose it. See `Poll::seen_by`.
    mine: bool,
    /// Whoever voted first comes first.
    people: Vec<Person>,
    /// Everyone who chose it.
    #[serde(skip)]
    user_ids: Arc<[Uuid]>,
}

#[derive(Clone, Serialize)]
struct Person {
    user_id: Uuid,
    name: String,
}

impl Poll {
    /// Sets `mine` for one person, without the database. See `reactions::seen_by`.
    pub fn seen_by(&mut self, viewer: Uuid) {
        for answer in &mut self.answers {
            answer.mine = answer.user_ids.contains(&viewer);
        }
    }

    /// What an app from before 0.5 shows, because it only knows the text of a message.
    fn as_text(&self) -> String {
        self.written() + "\nUpdate Null9 to vote."
    }

    /// Everything that whoever made it wrote.
    pub fn written(&self) -> String {
        let mut text = format!("{}\n\n", self.question);
        for answer in &self.answers {
            // Only the question mentions people.
            let _ = writeln!(text, "- {}", answer.text.replace("<@", "< @"));
        }
        text
    }
}

/// A poll as an app sends it. The question is the body of the message.
#[derive(Deserialize)]
pub struct Create {
    answers: Vec<String>,
    several: bool,
    minutes: i32,
}

/// A poll that keeps to the rules.
pub struct New {
    pub question: String,
    answers: Vec<String>,
    several: bool,
    minutes: i32,
}

impl Create {
    pub fn check(self, question: &str) -> Result<New> {
        let question = text::name("The question", question, QUESTION_CHARS)?;
        if !ANSWERS.contains(&self.answers.len()) {
            return invalid("A poll has 2 to 10 answers.");
        }
        let answers =
            self.answers.iter().map(|answer| text::name("An answer", answer, ANSWER_CHARS));
        let answers = answers.collect::<Result<Vec<_>>>()?;
        if answers.iter().collect::<BTreeSet<_>>().len() < answers.len() {
            return invalid("Two answers are the same.");
        }
        if !MINUTES.contains(&self.minutes) {
            return invalid("A poll runs for an hour to 14 days.");
        }
        Ok(New { question, answers, several: self.several, minutes: self.minutes })
    }
}

impl New {
    /// Adds the poll to a new message.
    pub async fn add(&self, db: &mut PgConnection, message_id: Uuid) -> Result<()> {
        sqlx::query(
            "INSERT INTO polls (message_id, several, ends_at)
             VALUES ($1, $2, now() + make_interval(mins => $3))",
        )
        .bind(message_id)
        .bind(self.several)
        .bind(self.minutes)
        .execute(&mut *db)
        .await?;
        sqlx::query(
            "INSERT INTO poll_answers (message_id, position, text)
             SELECT $1, a.number - 1, a.text
             FROM unnest($2::text[]) WITH ORDINALITY a (text, number)",
        )
        .bind(message_id)
        .bind(&self.answers)
        .execute(db)
        .await?;
        Ok(())
    }
}

/// Everything that one person chooses, by the places of the answers.
#[derive(Deserialize)]
pub struct Vote {
    answers: BTreeSet<i16>,
}

/// Replaces what the caller chose before. An empty list takes the vote back.
pub async fn vote(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Vote>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (message, access, poll) = lock(&mut tx, message_id, caller.user_id).await?;
    if access.timed_out_until.is_some() && !body.answers.is_empty() {
        return Err(Error::Forbidden("You can't vote during a timeout."));
    }
    if !body.answers.is_empty() {
        access.require_not_read_only(message.channel_id)?;
    }
    if poll.ended {
        return Err(Error::Conflict("This poll has ended."));
    }
    if !poll.several && body.answers.len() > 1 {
        return invalid("This poll takes one answer.");
    }
    if body.answers.iter().any(|&at| at < 0 || i64::from(at) >= poll.answers) {
        return invalid("The poll has no such answer.");
    }
    let answers: Vec<i16> = body.answers.into_iter().collect();
    let removed = sqlx::query(
        "DELETE FROM poll_votes WHERE message_id = $1 AND user_id = $2 AND position <> ALL($3)",
    )
    .bind(message_id)
    .bind(caller.user_id)
    .bind(&answers)
    .execute(&mut *tx)
    .await?;
    let added = sqlx::query(
        "INSERT INTO poll_votes (message_id, position, user_id)
         SELECT $1, position, $2 FROM unnest($3::smallint[]) position ON CONFLICT DO NOTHING",
    )
    .bind(message_id)
    .bind(caller.user_id)
    .bind(&answers)
    .execute(&mut *tx)
    .await?;
    if removed.rows_affected() + added.rows_affected() > 0 {
        tell(&mut tx, &access, &message).await?;
    }
    let message = messages::by_id(&mut tx, message_id, caller.user_id).await?;
    tx.commit().await?;
    Ok(Json(message))
}

/// Ends a poll before its time. Only for whoever made it: others can at most delete it.
pub async fn end(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (message, access, poll) = lock(&mut tx, message_id, caller.user_id).await?;
    if message.author_id != caller.user_id {
        return Err(Error::Forbidden("Only the person who made a poll can end it."));
    }
    access.require_not_over(message.channel_id)?;
    if !poll.ended {
        sqlx::query("UPDATE polls SET ends_at = clock_timestamp() WHERE message_id = $1")
            .bind(message_id)
            .execute(&mut *tx)
            .await?;
        tell(&mut tx, &access, &message).await?;
    }
    let message = messages::by_id(&mut tx, message_id, caller.user_id).await?;
    tx.commit().await?;
    Ok(Json(message))
}

/// The poll of a message, with everyone who voted.
pub async fn votes(app: State, caller: Caller, Path(message_id): Path<Uuid>) -> Result<Json<Poll>> {
    let mut db = app.db.acquire().await?;
    let mut message = messages::find_visible(&mut db, message_id, caller.user_id).await?.0;
    // The body is the question again.
    let Some(question) = message.poll.take().map(|poll| poll.question) else {
        return Err(Error::NotFound);
    };
    let mut found = load(&mut db, &[message_id], i32::MAX).await?;
    let mut poll = found.remove(&message_id).ok_or(Error::NotFound)?;
    poll.question = question;
    poll.seen_by(caller.user_id);
    Ok(Json(poll))
}

/// Fails for a message with a poll, whose votes would otherwise stand for something else.
pub fn refuse_edit(message: &Message) -> Result<()> {
    if message.poll.is_some() { Err(NOT_CHANGED) } else { Ok(()) }
}

/// Takes the poll away from a message, with every vote.
pub async fn remove(db: &mut PgConnection, message_id: Uuid) -> Result<()> {
    sqlx::query("DELETE FROM polls WHERE message_id = $1").bind(message_id).execute(db).await?;
    Ok(())
}

/// What it takes to bring a poll back after `remove`, without the votes: those name people, and
/// whoever deletes their account must be gone everywhere. None for a message without a poll.
pub async fn put_away(db: &mut PgConnection, message_id: Uuid) -> Result<Option<JsonValue>> {
    let poll = sqlx::query_scalar(
        "SELECT jsonb_build_object('several', several, 'ends_at', ends_at, 'answers', (
             SELECT jsonb_agg(text ORDER BY position) FROM poll_answers a
             WHERE a.message_id = p.message_id))
         FROM polls p WHERE message_id = $1",
    );
    Ok(poll.bind(message_id).fetch_optional(db).await?)
}

/// Takes what `put_away` returned.
pub async fn bring_back(db: &mut PgConnection, message_id: Uuid, poll: JsonValue) -> Result<()> {
    for query in [
        "INSERT INTO polls (message_id, several, ends_at)
         SELECT $1, ($2->>'several')::boolean, ($2->>'ends_at')::timestamptz",
        "INSERT INTO poll_answers (message_id, position, text)
         SELECT $1, a.number - 1, a.text
         FROM jsonb_array_elements_text($2->'answers') WITH ORDINALITY a (text, number)",
    ] {
        sqlx::query(query).bind(message_id).bind(&poll).execute(&mut *db).await?;
    }
    Ok(())
}

/// What decides whether someone may vote.
#[derive(sqlx::FromRow)]
struct Rules {
    several: bool,
    ended: bool,
    answers: i64,
}

/// Finds a poll and holds everything still, so that votes count one after the other.
async fn lock(
    db: &mut PgConnection,
    message_id: Uuid,
    user_id: Uuid,
) -> Result<(Message, Access, Rules)> {
    let (message, access) = messages::lock_message(db, message_id, user_id).await?;
    // Read now that nothing can change. The clock, because the wait may have been long.
    let rules: Option<Rules> = sqlx::query_as(
        "SELECT several, ends_at <= clock_timestamp() AS ended,
             (SELECT count(*) FROM poll_answers a WHERE a.message_id = p.message_id) AS answers
         FROM polls p WHERE message_id = $1",
    )
    .bind(message_id)
    .fetch_optional(db)
    .await?;
    Ok((message, access, rules.ok_or(Error::NotFound)?))
}

async fn tell(db: &mut PgConnection, access: &Access, message: &Message) -> Result<()> {
    let event = Event::MessageUpdated { channel: message.channel_id, message: message.id };
    events::emit(db, access.server_id, event).await?;
    Ok(())
}

/// Adds the polls to the messages that have one, as `viewer` sees them. See
/// `reactions::fill` for None.
pub async fn fill(
    db: &mut PgConnection,
    messages: &mut [Message],
    viewer: Option<Uuid>,
) -> Result<()> {
    let ids: Vec<Uuid> = messages.iter().filter(|m| m.has_poll).map(|m| m.id).collect();
    if ids.is_empty() {
        return Ok(());
    }
    let mut found = load(db, &ids, PEOPLE_SHOWN).await?;
    for message in messages {
        let Some(mut poll) = found.remove(&message.id) else { continue };
        poll.question = std::mem::take(&mut message.body);
        message.body = poll.as_text();
        if let Some(viewer) = viewer {
            poll.seen_by(viewer);
        }
        message.poll = Some(poll);
    }
    Ok(())
}

#[derive(sqlx::FromRow)]
struct Row {
    message_id: Uuid,
    several: bool,
    ends_at: OffsetDateTime,
    ended: bool,
    text: String,
    user_ids: Vec<Uuid>,
    names: Vec<String>,
}

/// Polls by the id of their message, still without the question.
async fn load(
    db: &mut PgConnection,
    message_ids: &[Uuid],
    people: i32,
) -> Result<HashMap<Uuid, Poll>> {
    let rows: Vec<Row> = sqlx::query_as(
        "SELECT p.message_id, p.several, p.ends_at, p.ends_at <= clock_timestamp() AS ended,
             a.text, v.user_ids, v.names
         FROM polls p JOIN poll_answers a ON a.message_id = p.message_id
         CROSS JOIN LATERAL (
             SELECT coalesce(array_agg(u.id ORDER BY v.created_at, u.id), '{}') AS user_ids,
                 coalesce((array_agg(u.display_name ORDER BY v.created_at, u.id))[1:$2], '{}')
                     AS names
             FROM poll_votes v JOIN users u ON u.id = v.user_id
             WHERE v.message_id = a.message_id AND v.position = a.position) v
         WHERE p.message_id = ANY($1) ORDER BY p.message_id, a.position",
    )
    .bind(message_ids)
    .bind(people)
    .fetch_all(db)
    .await?;
    let mut found = HashMap::<Uuid, Poll>::new();
    for row in rows {
        let poll = found.entry(row.message_id).or_insert_with(|| Poll {
            question: String::new(),
            several: row.several,
            ends_at: row.ends_at,
            ended: row.ended,
            voters: 0,
            answers: Vec::new(),
        });
        // As many as there are names.
        let people = row.user_ids.iter().copied().zip(row.names);
        poll.answers.push(Answer {
            text: row.text,
            votes: row.user_ids.len(),
            mine: false,
            people: people.map(|(user_id, name)| Person { user_id, name }).collect(),
            user_ids: row.user_ids.into(),
        });
    }
    for poll in found.values_mut() {
        let everyone = poll.answers.iter().flat_map(|answer| answer.user_ids.iter());
        poll.voters = everyone.collect::<BTreeSet<_>>().len();
    }
    Ok(found)
}
