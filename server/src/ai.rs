//! The host's own AI: a model on their own network that answers questions in threads.
//! `docs/own-ai.md` says what it may be given, and why.
//!
//! What people write can trick a model into saying anything. So it can only answer, and only
//! people who can read all that it was given can read the answer.

use std::sync::OnceLock;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    accounts,
    auth::Caller,
    channels::Kind,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    log::Entry,
    messages,
    overrides::Place,
    permissions::Permissions,
    text,
};

mod address;
mod answer;
mod line;
mod model;

pub use answer::watch;
pub use line::{Line, News, Question, Reservation, Waiting};
pub use model::Setup;

type State = axum::extract::State<App>;

/// The body of every answer, for whatever doesn't know its kind.
pub const FOR_OLDER_APPS: &str = "An AI answered. Update Null9 to read it.";
/// What `/ai/test` asks.
const TEST_QUESTION: &str = "Say in one short sentence that you can be reached.";

const OFF: Error = Error::Refused(
    StatusCode::CONFLICT,
    "ai_off",
    "The host of this server has turned the AI off.",
);
const NOT_HERE: Error = Error::Refused(
    StatusCode::CONFLICT,
    "ai_not_here",
    "The AI isn't allowed in this channel, or it wasn't yet when this was written.",
);

/// What this server needs to ask questions.
#[derive(Default)]
pub struct Ai {
    pub line: Line,
    /// Changes with the model and its address. Set once `settle` is done.
    setup_id: OnceLock<Uuid>,
    /// Held while the model works, so that it never gets two questions at once.
    turn: tokio::sync::Mutex<()>,
}

/// What everyone in a server may know about the model.
#[derive(Serialize)]
pub struct Seen {
    is_on: bool,
    /// What the host calls it.
    words: String,
    setup_id: Option<Uuid>,
}

/// Empty without a model.
pub fn seen(app: &App) -> Option<Seen> {
    let setup = app.config.ai.as_ref()?;
    let setup_id = app.ai.setup_id.get().copied();
    Some(Seen { is_on: is_on(app), words: setup.words.clone(), setup_id })
}

fn is_on(app: &App) -> bool {
    app.config.ai.as_ref().is_some_and(|setup| setup.is_on)
}

/// Set for a channel where the AI is allowed.
#[derive(Serialize, sqlx::FromRow)]
pub struct Allowed {
    #[sqlx(rename = "id")]
    #[serde(skip)]
    pub channel_id: Uuid,
    /// Empty if they deleted their account.
    allowed_by: Option<Uuid>,
    allowed_by_name: Option<String>,
    #[serde(with = "time::serde::rfc3339")]
    since: OffsetDateTime,
    /// Only messages after this one can be given to it.
    since_seq: i64,
}

pub async fn allowed_in(db: &mut PgConnection, channels: &[Uuid]) -> Result<Vec<Allowed>> {
    let allowed = sqlx::query_as(
        "SELECT c.id, u.id AS allowed_by, u.display_name AS allowed_by_name,
             c.ai_since AS since, c.ai_since_seq AS since_seq
         FROM channels c LEFT JOIN users u ON u.id = c.ai_allowed_by
         WHERE c.id = ANY($1) AND c.ai_since IS NOT NULL",
    )
    .bind(channels)
    .fetch_all(db)
    .await?;
    Ok(allowed)
}

#[derive(Deserialize)]
pub struct Switch {
    allowed: bool,
}

/// Allows the AI in a channel or turns it off there, and says so to everyone in it.
pub async fn switch(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Switch>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require(Permissions::MANAGE_SERVER)?;
    let (kind, was_allowed): (Kind, bool) =
        sqlx::query_as("SELECT kind, ai_since IS NOT NULL FROM channels WHERE id = $1")
            .bind(channel_id)
            .fetch_one(&mut *tx)
            .await?;
    if kind != Kind::Text {
        return invalid("The AI can only be allowed in a text channel.");
    }
    if body.allowed == was_allowed {
        return Ok(StatusCode::NO_CONTENT);
    }
    if body.allowed && !is_on(&app) {
        return Err(OFF);
    }
    let kind = if body.allowed { "ai_allowed" } else { "ai_turned_off" };
    let place = (access.server_id, channel_id);
    let seq = write_line(&mut tx, place, kind, Some(caller.user_id)).await?;
    sqlx::query(
        "UPDATE channels SET ai_since_seq = $2, ai_since = CASE WHEN $3 THEN now() END,
             ai_allowed_by = $4 WHERE id = $1",
    )
    .bind(channel_id)
    .bind(body.allowed.then_some(seq))
    .bind(body.allowed)
    .bind(body.allowed.then_some(caller.user_id))
    .execute(&mut *tx)
    .await?;
    if !body.allowed {
        let waiting: Vec<Uuid> = sqlx::query_scalar(
            "UPDATE ai_questions q SET state = 'dropped' FROM messages m
             WHERE m.id = q.message_id AND m.channel_id = $1 AND q.state = 'waiting'
             RETURNING m.id",
        )
        .bind(channel_id)
        .fetch_all(&mut *tx)
        .await?;
        for message in waiting {
            let event = Event::MessageUpdated { channel: channel_id, message };
            events::emit(&mut tx, access.server_id, event).await?;
        }
    }
    Entry::new("channel_updated")
        .place(Place::Channel(channel_id))
        .change("ai", was_allowed, body.allowed)
        .add(&mut tx, &access)
        .await?;
    events::emit(&mut tx, access.server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    if !body.allowed {
        app.ai.line.forget(|question| question.channel_id == channel_id);
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Writes one of the server's own lines in a channel and returns its number. `place` is the
/// server and the channel.
async fn write_line(
    db: &mut PgConnection,
    (server_id, channel): (Uuid, Uuid),
    kind: &str,
    by: Option<Uuid>,
) -> Result<i64> {
    let message = Uuid::now_v7();
    let seq = events::emit(db, server_id, Event::MessageCreated { channel, message }).await?;
    // Its words are in `messages`, because the name in them can change.
    sqlx::query(
        "INSERT INTO messages (id, channel_id, seq, kind, by_id, body, nonce)
         VALUES ($1, $2, $3, $4, $5, '', $1)",
    )
    .bind(message)
    .bind(channel)
    .bind(seq)
    .bind(kind)
    .bind(by)
    .execute(db)
    .await?;
    Ok(seq)
}

#[derive(Serialize)]
pub struct Now {
    /// Whether the model answered when it was last asked.
    answers: bool,
    questions: Vec<Waiting>,
}

pub async fn show(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<Json<Now>> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let questions = app.ai.line.in_channel(channel_id);
    Ok(Json(Now { answers: app.ai.line.report().problem.is_none(), questions }))
}

/// For a message that asks. Lock the server first. Dropping what this returns gives the place
/// in the line back.
pub async fn reserve(
    app: &App,
    db: &mut PgConnection,
    channel_id: Uuid,
    asker: Uuid,
) -> Result<Reservation> {
    if !is_on(app) {
        return Err(OFF);
    }
    let is_allowed: bool =
        sqlx::query_scalar("SELECT ai_since IS NOT NULL FROM channels WHERE id = $1")
            .bind(channel_id)
            .fetch_one(db)
            .await?;
    if !is_allowed {
        return Err(NOT_HERE);
    }
    line::reserve(app, asker)
}

pub async fn note_question(db: &mut PgConnection, message_id: Uuid) -> Result<()> {
    sqlx::query("INSERT INTO ai_questions (message_id, state) VALUES ($1, 'waiting')")
        .bind(message_id)
        .execute(db)
        .await?;
    Ok(())
}

/// Asks the same question again, after there was no answer.
pub async fn ask_again(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
) -> Result<StatusCode> {
    app.limits.message(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (message, access) = messages::lock_message(&mut tx, message_id, caller.user_id).await?;
    if message.author_id != caller.user_id {
        return Err(Error::Forbidden("Only the person who asked can ask again."));
    }
    access.require_in(message.channel_id, Permissions::SEND_MESSAGES)?;
    // Whether it still waits is for the line to say. One that waits in no line can be asked again.
    if message.ai_question.is_none() {
        return Err(Error::Conflict("That message didn't ask the AI."));
    }
    if !text::asks_ai(&message.body) {
        return Err(Error::Conflict("That message doesn't ask the AI any more."));
    }
    let reservation = reserve(&app, &mut tx, message.channel_id, caller.user_id).await?;
    let is_new: bool = sqlx::query_scalar("SELECT ai_since_seq < $2 FROM channels WHERE id = $1")
        .bind(message.channel_id)
        .bind(message.seq)
        .fetch_one(&mut *tx)
        .await?;
    if !is_new {
        return Err(NOT_HERE);
    }
    let question = Question {
        id: message_id,
        root_id: message.thread_root_id.unwrap_or(message_id),
        channel_id: message.channel_id,
        server_id: access.server_id,
        asker: caller.user_id,
    };
    answer::end(&mut tx, &question, "waiting").await?;
    tx.commit().await?;
    reservation.fill(question);
    Ok(StatusCode::NO_CONTENT)
}

/// Takes a question out of the line, or drops its answer.
pub async fn stop(app: State, caller: Caller, Path(message_id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (message, access) = messages::lock_message(&mut tx, message_id, caller.user_id).await?;
    if message.author_id != caller.user_id {
        access.require_in(message.channel_id, Permissions::MANAGE_MESSAGES)?;
    }
    if message.ai_question.as_deref() == Some("waiting") {
        let question = Question {
            id: message_id,
            root_id: message.thread_root_id.unwrap_or(message_id),
            channel_id: message.channel_id,
            server_id: access.server_id,
            asker: message.author_id,
        };
        answer::end(&mut tx, &question, "stopped").await?;
        tx.commit().await?;
        app.ai.line.forget(|question| question.id == message_id);
    }
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Serialize)]
pub struct Given {
    question_id: Uuid,
    /// Oldest first.
    messages: Vec<GivenMessage>,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct GivenMessage {
    id: Uuid,
    seq: i64,
}

/// Which messages an answer was given. They are all in the thread of the answer, so whoever can
/// read the answer can read them.
pub async fn given(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Given>> {
    let mut db = app.db.acquire().await?;
    let (message, _) = messages::find_visible(&mut db, id, caller.user_id).await?;
    let answer = message.ai_answer.ok_or(Error::NotFound)?;
    let messages = sqlx::query_as(
        "SELECT m.id, m.seq FROM ai_given g JOIN messages m ON m.id = g.message_id
         WHERE g.answer_id = $1 AND m.channel_id = $2 ORDER BY m.seq",
    )
    .bind(id)
    .bind(message.channel_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(Given { question_id: answer.question_id, messages }))
}

#[derive(Deserialize)]
pub struct Messages {
    message_ids: Vec<Uuid>,
}

/// How many answers would go with these messages, other than those among them.
pub async fn count_answers(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Messages>,
) -> Result<Json<Value>> {
    text::at_most("The number of messages", body.message_ids.len(), 100)?;
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let count: i64 = sqlx::query_scalar(
        "WITH RECURSIVE told AS (
             SELECT g.answer_id FROM ai_given g JOIN messages m ON m.id = g.message_id
             WHERE g.message_id = ANY($1) AND m.channel_id = $2
             UNION
             SELECT g.answer_id FROM ai_given g JOIN told ON g.message_id = told.answer_id)
         SELECT count(*) FROM told WHERE answer_id <> ALL($1)",
    )
    .bind(&body.message_ids)
    .bind(channel_id)
    .fetch_one(&mut *db)
    .await?;
    Ok(Json(json!({ "count": count })))
}

/// Tells apps about the answers that were given a message which has just been changed.
pub async fn message_edited(
    db: &mut PgConnection,
    server_id: Uuid,
    message_id: Uuid,
) -> Result<()> {
    let answers: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT m.channel_id, m.id FROM ai_given g JOIN messages m ON m.id = g.answer_id
         WHERE g.message_id = $1 AND m.deleted_at IS NULL ORDER BY m.seq",
    )
    .bind(message_id)
    .fetch_all(&mut *db)
    .await?;
    for (channel, message) in answers {
        events::emit(db, server_id, Event::MessageUpdated { channel, message }).await?;
    }
    Ok(())
}

/// For the people who run this machine. Never a question, an answer or the key.
#[derive(Serialize)]
pub struct Page {
    is_on: bool,
    model: Option<String>,
    words: Option<String>,
    address: Option<String>,
    /// Where that address is now.
    place: Option<address::Where>,
    /// Whether others in the same network could read along.
    others_could_read: bool,
    #[serde(flatten)]
    report: line::Report,
    /// Where it is allowed.
    channels: i64,
    servers: i64,
}

pub async fn page(app: State, caller: Caller) -> Result<Json<Page>> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    let (channels, servers) = sqlx::query_as(
        "SELECT count(*), count(DISTINCT server_id) FROM channels WHERE ai_since IS NOT NULL",
    )
    .fetch_one(&app.db)
    .await?;
    let mut report = app.ai.line.report();
    let setup = app.config.ai.as_ref();
    let mut place = None;
    if let Some(setup) = setup.filter(|setup| setup.is_on) {
        match setup.find().await {
            Ok(found) => place = Some(found),
            Err(problem) => report.note(problem),
        }
    }
    Ok(Json(Page {
        is_on: is_on(&app),
        model: setup.map(|s| s.model.clone()),
        words: setup.map(|s| s.words.clone()),
        address: setup.map(|s| s.url.to_string()),
        place,
        others_could_read: setup.is_some_and(|s| s.url.scheme() == "http")
            && place == Some(address::Where::HomeNetwork),
        report,
        channels,
        servers,
    }))
}

/// Sends the model a fixed sentence. The answer comes with `page`.
pub async fn test(app: State, caller: Caller) -> Result<StatusCode> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    if !is_on(&app) {
        return Err(OFF);
    }
    if !app.ai.line.start_test() {
        return Err(Error::Conflict("A test question is already on its way."));
    }
    let app = app.0.clone();
    tokio::spawn(async move {
        let reply = answer::ask(&app, vec![json!({ "role": "user", "content": TEST_QUESTION })]);
        let reply = reply.await;
        app.ai.line.end_test(reply.map(|text| text::plain(&text, 500).0));
    });
    Ok(StatusCode::ACCEPTED)
}

/// Compares the settings with those of the last start, before anyone is let in. The line of
/// questions was only in memory, so whatever waited is lost.
pub async fn settle(app: &App) -> Result<()> {
    let mut tx = app.db.begin().await?;
    let before: Option<(bool, Vec<u8>, Uuid, String)> =
        sqlx::query_as("SELECT is_on, setup, setup_id, words FROM ai_machine FOR UPDATE")
            .fetch_optional(&mut *tx)
            .await?;
    if before.is_none() && app.config.ai.is_none() {
        return Ok(());
    }
    let (was_on, old_setup, old_id, old_words) = before.unwrap_or_default();
    let is_on = is_on(app);
    // Without a model, what is known of the last one stays, in case it comes back.
    let (setup, words) = match &app.config.ai {
        Some(s) => (Sha256::digest(format!("{}\n{}", s.url, s.model)).to_vec(), s.words.clone()),
        None => (old_setup.clone(), old_words.clone()),
    };
    let setup_id = if setup == old_setup { old_id } else { Uuid::new_v4() };
    sqlx::query(
        "INSERT INTO ai_machine (is_on, setup, setup_id, words) VALUES ($1, $2, $3, $4)
         ON CONFLICT (is_only_row) DO UPDATE SET is_on = $1, setup = $2, setup_id = $3, words = $4",
    )
    .bind(is_on)
    .bind(&setup)
    .bind(setup_id)
    .bind(&words)
    .execute(&mut *tx)
    .await?;

    // In the order in which everything else locks them.
    let servers: Vec<Uuid> =
        sqlx::query_scalar("SELECT id FROM servers ORDER BY id FOR NO KEY UPDATE")
            .fetch_all(&mut *tx)
            .await?;
    let lost: Vec<(Uuid, Uuid, Uuid)> = sqlx::query_as(
        "UPDATE ai_questions q SET state = 'lost' FROM messages m, channels c
         WHERE q.state = 'waiting' AND m.id = q.message_id AND c.id = m.channel_id
         RETURNING c.server_id, c.id, m.id",
    )
    .fetch_all(&mut *tx)
    .await?;
    for (server_id, channel, message) in lost {
        events::emit(&mut tx, server_id, Event::MessageUpdated { channel, message }).await?;
    }
    if is_on != was_on {
        let allowed: Vec<(Uuid, Uuid)> = sqlx::query_as(
            "SELECT server_id, id FROM channels WHERE ai_since IS NOT NULL ORDER BY server_id, id",
        )
        .fetch_all(&mut *tx)
        .await?;
        for place in allowed {
            let kind = if is_on { "ai_host_on" } else { "ai_host_off" };
            let seq = write_line(&mut tx, place, kind, None).await?;
            // The sign was gone in between, so what was written then doesn't count.
            if is_on {
                let query = "UPDATE channels SET ai_since_seq = $2, ai_since = now() WHERE id = $1";
                sqlx::query(query).bind(place.1).bind(seq).execute(&mut *tx).await?;
            }
        }
    }
    if is_on != was_on || setup_id != old_id || words != old_words {
        for server_id in servers {
            events::emit(&mut tx, server_id, Event::ChannelsChanged).await?;
        }
    }
    tx.commit().await?;
    let _ = app.ai.setup_id.set(setup_id);
    Ok(())
}

/// Whether the person may ask here at this moment.
async fn may_ask(db: &mut PgConnection, question: &Question) -> Result<bool> {
    let access = Access::find(db, question.server_id, question.asker).await?;
    let needed = Permissions::VIEW_CHANNEL | Permissions::SEND_MESSAGES;
    Ok(access.is_some_and(|access| access.channel(question.channel_id).contains(needed)))
}
