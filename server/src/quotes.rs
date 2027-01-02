//! The quote book of a server: things that people said, from a message or typed by hand.
//!
//! A quote from a message holds no copy of it, and shows only to people who can see its
//! channel. The person quoted is told, and can take it out for good.
//!
//! What someone typed about another person waits for that person's yes in a table of its own,
//! which only `questions` and `answer` read out, and only for them.

use std::time::Duration;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    emoji,
    error::{Error, Result, invalid},
    events::{self, Event, Personal},
    extract::{Json, Path, Query},
    log::Entry,
    messages::{self, page_size},
    overrides::Place,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

/// Also bounds what `list` and `random` have to look through.
const QUOTES_PER_SERVER: i64 = 5_000;
/// From one person to another.
const QUESTIONS_PER_DAY: i64 = 3;
/// How long the app offers to undo it. The person quoted is told only after that. The queries
/// have it too.
const UNDO_SECONDS: u64 = 10;

#[derive(Serialize, sqlx::FromRow)]
pub struct Quote {
    id: Uuid,
    server_id: Uuid,
    /// These two are empty for one that was typed.
    message_id: Option<Uuid>,
    channel_id: Option<Uuid>,
    /// Who said it.
    user_id: Uuid,
    username: String,
    user_name: String,
    body: String,
    /// The same as in the message.
    #[serde(skip_serializing_if = "Option::is_none")]
    emoji: Option<sqlx::types::Json<emoji::Names>>,
    #[serde(with = "time::serde::rfc3339")]
    said_at: OffsetDateTime,
    /// The nil id if they deleted their account.
    saved_by: Uuid,
    saved_by_name: String,
    #[serde(with = "time::serde::rfc3339")]
    saved_at: OffsetDateTime,
    /// It is about the caller, and none of their devices has shown it yet.
    is_new: bool,
}

/// Selects `Quote`. `$1` is the caller, `$2` the server and `$3` the channels they can see.
/// The argument completes the query.
macro_rules! select_quotes {
    ($rest:literal) => {
        concat!(
            "SELECT * FROM (
                 SELECT q.id, q.server_id, q.message_id, m.channel_id, u.id AS user_id, u.username,
                     u.display_name AS user_name, coalesce(m.body, q.body) AS body, m.emoji,
                     coalesce(m.created_at, q.said_at) AS said_at,
                     coalesce(q.saved_by, '00000000-0000-0000-0000-000000000000') AS saved_by,
                     coalesce(s.display_name, 'Deleted account') AS saved_by_name, q.saved_at,
                     u.id = $1 AND NOT q.seen AND q.saved_at <= now() - interval '10 seconds'
                         AS is_new
                 FROM quotes q LEFT JOIN messages m ON m.id = q.message_id
                 JOIN users u ON u.id = coalesce(m.author_id, q.user_id) AND NOT u.being_deleted
                 LEFT JOIN users s ON s.id = q.saved_by
                 WHERE q.server_id = $2 AND (m.id IS NULL OR m.channel_id = ANY($3))) q ",
            $rest
        )
    };
}

#[derive(Serialize)]
pub struct Quotes {
    /// What was said last comes first.
    quotes: Vec<Quote>,
    has_more: bool,
}

/// One of the two is there.
#[derive(Serialize)]
pub struct Created {
    /// What the caller said themselves is in the book at once.
    quote: Option<Quote>,
    /// Someone else has to say yes first.
    question_id: Option<Uuid>,
}

#[derive(Serialize)]
pub struct Questions {
    /// The newest first.
    questions: Vec<Question>,
}

/// Whether something may go into the book that the caller is said to have said.
#[derive(Serialize, sqlx::FromRow)]
struct Question {
    id: Uuid,
    asked_by: Uuid,
    username: String,
    asked_by_name: String,
    body: String,
    #[serde(with = "time::serde::rfc3339")]
    said_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339")]
    asked_at: OffsetDateTime,
}

#[derive(Deserialize)]
pub struct Answer {
    yes: bool,
}

/// Which questions wait for the person `$2` in the server `$1`. Those that can still be undone
/// are left out, and those from people whom they blocked, who learn nothing of that.
macro_rules! waiting {
    () => {
        "q.server_id = $1 AND q.user_id = $2 AND q.body IS NOT NULL
         AND q.asked_at <= now() - interval '10 seconds'
         AND q.asked_at > now() - interval '30 days'
         AND NOT EXISTS (SELECT FROM whisper_blocks b
                         WHERE b.user_id = q.user_id AND b.blocked_id = q.asked_by)"
    };
}

#[derive(Serialize)]
pub struct Picked {
    /// Empty when there is none.
    quote: Option<Quote>,
}

/// What a person's app has to know about the book of a server.
#[derive(Serialize)]
pub struct Summary {
    /// How many are about them and not shown to them yet.
    new: i64,
    /// How many typed ones wait for their yes.
    questions: i64,
    /// Whether there is one that they can see.
    any: bool,
    others_may_quote_me: bool,
}

#[derive(Deserialize)]
pub struct Page {
    /// When the last quote of the page before was said, and its id.
    #[serde(default, with = "time::serde::rfc3339::option")]
    before: Option<OffsetDateTime>,
    before_id: Option<Uuid>,
    limit: Option<i64>,
    /// Only those with `is_new`, which can be anywhere in the book.
    #[serde(default)]
    only_new: bool,
}

#[derive(Deserialize)]
pub struct Wanted {
    /// The one that is showing now.
    except: Option<Uuid>,
}

#[derive(Deserialize)]
pub struct Typed {
    /// Who said it.
    user_id: Uuid,
    body: String,
    /// Left out: just now.
    #[serde(default, with = "time::serde::rfc3339::option")]
    said_at: Option<OffsetDateTime>,
}

#[derive(Deserialize)]
pub struct AboutMe {
    allowed: bool,
}

pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Query(page): Query<Page>,
) -> Result<Json<Quotes>> {
    if page.before.is_some() != page.before_id.is_some() {
        return invalid("Use before and before_id together.");
    }
    page.before.map_or(Ok(()), require_usual)?;
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let limit = page_size(page.limit);
    let mut quotes: Vec<Quote> = sqlx::query_as(select_quotes!(
        "WHERE ($4::timestamptz IS NULL OR (said_at, id) < ($4, $5)) AND (is_new OR NOT $7)
         ORDER BY said_at DESC, id DESC LIMIT $6"
    ))
    .bind(caller.user_id)
    .bind(server_id)
    .bind(access.visible_channels(&mut db).await?)
    .bind(page.before)
    .bind(page.before_id)
    .bind(limit + 1)
    .bind(page.only_new)
    .fetch_all(&mut *db)
    .await?;
    let has_more = quotes.len() as i64 > limit;
    quotes.truncate(limit as usize);
    Ok(Json(Quotes { quotes, has_more }))
}

pub async fn random(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Query(wanted): Query<Wanted>,
) -> Result<Json<Picked>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let quote = sqlx::query_as(select_quotes!(
        "WHERE $4::uuid IS NULL OR id <> $4 ORDER BY random() LIMIT 1"
    ))
    .bind(caller.user_id)
    .bind(server_id)
    .bind(access.visible_channels(&mut db).await?)
    .bind(wanted.except)
    .fetch_optional(&mut *db)
    .await?;
    Ok(Json(Picked { quote }))
}

/// `channels` are those that the person can see.
pub async fn summary(db: &mut PgConnection, access: &Access, channels: &[Uuid]) -> Result<Summary> {
    let new = sqlx::query_scalar(concat!(
        "SELECT count(*) FROM (",
        select_quotes!("WHERE is_new"),
        ") AS counted"
    ))
    .bind(access.user_id)
    .bind(access.server_id)
    .bind(channels)
    .fetch_one(&mut *db)
    .await?;
    let questions =
        sqlx::query_scalar(concat!("SELECT count(*) FROM quote_questions q WHERE ", waiting!()))
            .bind(access.server_id)
            .bind(access.user_id)
            .fetch_one(&mut *db)
            .await?;
    let any = sqlx::query_scalar(concat!("SELECT EXISTS (", select_quotes!(""), ")"))
        .bind(access.user_id)
        .bind(access.server_id)
        .bind(channels)
        .fetch_one(&mut *db)
        .await?;
    let others_may_quote_me = may_be_quoted(db, access.server_id, access.user_id).await?;
    Ok(Summary { new, questions, any, others_may_quote_me: others_may_quote_me.unwrap_or(false) })
}

/// Saves a message as a quote. Doing it twice is the same as doing it once.
pub async fn save(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Quote>> {
    let mut tx = app.db.begin().await?;
    let (_, access) = messages::lock_message(&mut tx, id, caller.user_id).await?;
    // Read again now that nothing can change.
    let message = messages::by_id(&mut tx, id, caller.user_id).await?;
    if message.deleted {
        return Err(Error::NotFound);
    }
    access.require_in(message.channel_id, Permissions::SEND_MESSAGES)?;
    if let Some(quote_id) = message.quote_id {
        return find(&mut tx, &access, quote_id).await.map(Json);
    }
    if !message.quotable {
        return Err(Error::Conflict("This message can't be saved as a quote."));
    }
    if !fits(&message.body) {
        return Err(Error::Conflict("Only a message with 1 to 300 characters can be a quote."));
    }
    const LEFT: Error = Error::Conflict("Only someone who is still in this server can be quoted.");
    // Someone who left could neither be told nor take it out.
    let allowed = may_be_quoted(&mut tx, access.server_id, message.author_id).await?;
    require_quotable(caller, message.author_id, allowed.ok_or(LEFT)?)?;
    app.limits.quote(caller.user_id)?;
    require_room(&mut tx, access.server_id).await?;
    let quote_id = Uuid::now_v7();
    sqlx::query(
        "INSERT INTO quotes (id, server_id, message_id, saved_by, seen)
         VALUES ($1, $2, $3, $4, $5)",
    )
    .bind(quote_id)
    .bind(access.server_id)
    .bind(id)
    .bind(caller.user_id)
    .bind(message.author_id == caller.user_id)
    .execute(&mut *tx)
    .await?;
    let quote = find(&mut tx, &access, quote_id).await?;
    let event = Event::MessageUpdated { channel: message.channel_id, message: id };
    events::emit(&mut tx, access.server_id, event).await?;
    tx.commit().await?;
    if quote.user_id != caller.user_id {
        let news = Personal::Quoted { server_id: quote.server_id, quote_id };
        tell_later(&app, quote.user_id, news);
    }
    Ok(Json(quote))
}

/// Saves something that was said out loud. If someone else said it, asks them first.
pub async fn create(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(typed): Json<Typed>,
) -> Result<(StatusCode, Json<Created>)> {
    let body = text::quote(&typed.body)?;
    let now = OffsetDateTime::now_utc();
    // Clocks differ a little.
    if typed.said_at.is_some_and(|at| at > now + time::Duration::MINUTE) {
        return invalid("Nobody can have said that yet.");
    }
    typed.said_at.map_or(Ok(()), require_usual)?;
    let mut tx = app.db.begin().await?;
    let access = lock(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::SEND_MESSAGES)?;
    // Someone outside the server could not be asked.
    let allowed = may_be_quoted(&mut tx, server_id, typed.user_id).await?;
    require_quotable(caller, typed.user_id, allowed.ok_or(Error::NotFound)?)?;
    app.limits.quote(caller.user_id)?;
    let id = Uuid::now_v7();
    let new = New {
        id,
        server_id,
        user_id: typed.user_id,
        body,
        said_at: typed.said_at.unwrap_or(now),
        by: caller.user_id,
    };
    if typed.user_id == caller.user_id {
        new.put_in_book(&mut tx).await?;
        let quote = find(&mut tx, &access, id).await?;
        tx.commit().await?;
        let created = Created { quote: Some(quote), question_id: None };
        return Ok((StatusCode::CREATED, Json(created)));
    }
    new.ask(&mut tx).await?;
    tx.commit().await?;
    tell_later(&app, typed.user_id, Personal::QuoteQuestion { server_id, question_id: id });
    Ok((StatusCode::CREATED, Json(Created { quote: None, question_id: Some(id) })))
}

/// Something that was typed.
#[derive(sqlx::FromRow)]
struct New {
    id: Uuid,
    server_id: Uuid,
    user_id: Uuid,
    body: String,
    said_at: OffsetDateTime,
    by: Uuid,
}

impl New {
    /// Only for what the person quoted agreed to. Call with the server locked.
    async fn put_in_book(self, db: &mut PgConnection) -> Result<()> {
        require_room(db, self.server_id).await?;
        sqlx::query(
            "INSERT INTO quotes (id, server_id, user_id, body, said_at, saved_by, seen)
             VALUES ($1, $2, $3, $4, $5, $6, true)",
        )
        .bind(self.id)
        .bind(self.server_id)
        .bind(self.user_id)
        .bind(self.body)
        .bind(self.said_at)
        .bind(self.by)
        .execute(&mut *db)
        .await?;
        // Every member can see it.
        events::emit(db, self.server_id, Event::ServerUpdated).await?;
        Ok(())
    }

    /// Call with the server locked.
    async fn ask(self, db: &mut PgConnection) -> Result<()> {
        // So that two servers can't both let the last one through.
        sqlx::query("SELECT FROM users WHERE id = $1 FOR NO KEY UPDATE")
            .bind(self.by)
            .execute(&mut *db)
            .await?;
        // In every server, and whatever became of them. Otherwise it would give a no away.
        let count: i64 = sqlx::query_scalar(
            "SELECT count(*) FROM quote_questions
             WHERE asked_by = $1 AND user_id = $2 AND asked_at > now() - interval '1 day'",
        )
        .bind(self.by)
        .bind(self.user_id)
        .fetch_one(&mut *db)
        .await?;
        if count >= QUESTIONS_PER_DAY {
            return Err(Error::Conflict("You can ask this person again tomorrow."));
        }
        sqlx::query(
            "INSERT INTO quote_questions (id, server_id, user_id, body, said_at, asked_by)
             VALUES ($1, $2, $3, $4, $5, $6)",
        )
        .bind(self.id)
        .bind(self.server_id)
        .bind(self.user_id)
        .bind(self.body)
        .bind(self.said_at)
        .bind(self.by)
        .execute(db)
        .await?;
        Ok(())
    }
}

/// Finds what the person may do, with the server locked.
async fn lock(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<Access> {
    // Checked before the lock as well, so that outsiders cannot make members wait.
    Access::load(db, server_id, user_id).await?;
    events::lock_server(db, server_id).await?;
    Access::load(db, server_id, user_id).await
}

/// Call with the server locked.
async fn require_room(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM quotes WHERE server_id = $1")
        .bind(server_id)
        .fetch_one(db)
        .await?;
    if count >= QUOTES_PER_SERVER {
        return Err(Error::Conflict("This server has 5,000 quotes, which is the most."));
    }
    Ok(())
}

/// What the caller is asked about. Nobody else gets these.
pub async fn questions(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Questions>> {
    let mut db = app.db.acquire().await?;
    Access::load(&mut db, server_id, caller.user_id).await?;
    let questions = sqlx::query_as(concat!(
        "SELECT q.id, q.asked_by, u.username, u.display_name AS asked_by_name, q.body, q.said_at,
             q.asked_at
         FROM quote_questions q JOIN users u ON u.id = q.asked_by
         WHERE ",
        waiting!(),
        " ORDER BY q.asked_at DESC, q.id DESC"
    ))
    .bind(server_id)
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(Questions { questions }))
}

/// A yes puts the quote into the book. Whoever asked is never told about a no.
pub async fn answer(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(answer): Json<Answer>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let server_id: Uuid =
        sqlx::query_scalar("SELECT server_id FROM quote_questions WHERE id = $1 AND user_id = $2")
            .bind(id)
            .bind(caller.user_id)
            .fetch_one(&mut *tx)
            .await?;
    let access = lock(&mut tx, server_id, caller.user_id).await?;
    let new: New = sqlx::query_as(concat!(
        "SELECT q.id, q.server_id, q.user_id, q.body, q.said_at, q.asked_by AS by
         FROM quote_questions q WHERE q.id = $3 AND ",
        waiting!(),
        // Taking it back does not wait for the server's lock.
        " FOR UPDATE"
    ))
    .bind(server_id)
    .bind(caller.user_id)
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    if answer.yes {
        access.require_server_not_read_only()?;
        new.put_in_book(&mut tx).await?;
    }
    sqlx::query("UPDATE quote_questions SET body = NULL WHERE id = $1")
        .bind(id)
        .execute(&mut *tx)
        .await?;
    events::tell_person(&mut tx, caller.user_id, Personal::QuotesChanged { server_id }).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Fails with `NotFound` for one that the person cannot see.
async fn find(db: &mut PgConnection, access: &Access, id: Uuid) -> Result<Quote> {
    let quote = sqlx::query_as(select_quotes!("WHERE id = $4"))
        .bind(access.user_id)
        .bind(access.server_id)
        .bind(access.visible_channels(db).await?)
        .bind(id)
        .fetch_one(db)
        .await?;
    Ok(quote)
}

/// Tells the person quoted, unless it is undone first. If the server stops before that,
/// `summary` still counts it.
fn tell_later(app: &App, user_id: Uuid, news: Personal) {
    let db = app.db.clone();
    tokio::spawn(async move {
        // A little longer, because the queries go by the clock of the database, and an app that
        // hears of it asks for it at once.
        let a_little = Duration::from_millis(500);
        tokio::time::sleep(Duration::from_secs(UNDO_SECONDS) + a_little).await;
        let tell = async {
            let mut db = db.acquire().await?;
            match still_there(&mut db, user_id, news).await {
                Ok(()) => events::tell_person(&mut db, user_id, news).await,
                // Undone, or they left or lost sight of the channel.
                Err(Error::NotFound) => Ok(()),
                Err(error) => Err(error),
            }
        };
        if let Err(error) = tell.await {
            tracing::warn!(?error, "could not tell someone that they were quoted");
        }
    });
}

/// Fails with `NotFound` if there is nothing to tell any more, or if it is from someone whom
/// the person blocked.
async fn still_there(db: &mut PgConnection, user_id: Uuid, news: Personal) -> Result<()> {
    let by: Option<Uuid> = match news {
        Personal::Quoted { server_id, quote_id } => {
            let access = Access::load(db, server_id, user_id).await?;
            Some(find(db, &access, quote_id).await?.saved_by)
        }
        Personal::QuoteQuestion { question_id, .. } => {
            let query = "SELECT asked_by FROM quote_questions WHERE id = $1 AND body IS NOT NULL";
            sqlx::query_scalar(query).bind(question_id).fetch_optional(&mut *db).await?
        }
        _ => None,
    };
    let is_blocked: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM whisper_blocks WHERE user_id = $1 AND blocked_id = $2)",
    )
    .bind(user_id)
    .bind(by.ok_or(Error::NotFound)?)
    .fetch_one(db)
    .await?;
    if is_blocked { Err(Error::NotFound) } else { Ok(()) }
}

/// Takes a quote out, or takes back a question about one. If the person quoted takes it out,
/// nobody can save that message again.
pub async fn remove(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let server_id: Option<Uuid> = sqlx::query_scalar("SELECT server_id FROM quotes WHERE id = $1")
        .bind(id)
        .fetch_optional(&mut *tx)
        .await?;
    let Some(server_id) = server_id else {
        take_back(&mut tx, id, caller.user_id).await?;
        tx.commit().await?;
        return Ok(StatusCode::NO_CONTENT);
    };
    let access = lock(&mut tx, server_id, caller.user_id).await?;
    let quote = find(&mut tx, &access, id).await?;
    let is_about_caller = quote.user_id == caller.user_id;
    let is_moderating = !is_about_caller && quote.saved_by != caller.user_id;
    if is_moderating {
        match quote.channel_id {
            Some(channel) => access.require_in(channel, Permissions::MANAGE_MESSAGES)?,
            None => access.require(Permissions::MANAGE_MESSAGES)?,
        }
    }
    sqlx::query("DELETE FROM quotes WHERE id = $1").bind(id).execute(&mut *tx).await?;
    // The app offers to undo it. A little longer, because that takes a moment.
    let undo_ends = quote.saved_at + 2 * Duration::from_secs(UNDO_SECONDS);
    let is_undo = quote.saved_by == caller.user_id && OffsetDateTime::now_utc() < undo_ends;
    if is_about_caller
        && !is_undo
        && let Some(message_id) = quote.message_id
    {
        sqlx::query("INSERT INTO refused_quotes (message_id) VALUES ($1) ON CONFLICT DO NOTHING")
            .bind(message_id)
            .execute(&mut *tx)
            .await?;
    }
    let event = match (quote.channel_id, quote.message_id) {
        (Some(channel), Some(message)) => Event::MessageUpdated { channel, message },
        // Every member could see it.
        _ => Event::ServerUpdated,
    };
    events::emit(&mut tx, server_id, event).await?;
    if is_moderating {
        Entry::new("quote_removed")
            .person(quote.user_id)
            .place(quote.channel_id.map(Place::Channel))
            .detail_if("message_id", quote.message_id)
            .add(&mut tx, &access)
            .await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Answers the same for a question that was answered already, or else it would give a no away.
async fn take_back(db: &mut PgConnection, id: Uuid, asked_by: Uuid) -> Result<()> {
    // Undone before the person could hear of it, so it does not count for the limit.
    let undone = sqlx::query(
        "DELETE FROM quote_questions WHERE id = $1 AND asked_by = $2
             AND asked_at > now() - interval '10 seconds'",
    )
    .bind(id)
    .bind(asked_by)
    .execute(&mut *db)
    .await?;
    if undone.rows_affected() > 0 {
        return Ok(());
    }
    let (server_id, user_id, was_waiting): (Uuid, Uuid, bool) = sqlx::query_as(
        "UPDATE quote_questions q SET body = NULL
         FROM (SELECT id, body IS NOT NULL AS was_waiting FROM quote_questions
               WHERE id = $1 FOR UPDATE) old
         WHERE q.id = old.id AND q.asked_by = $2 AND q.asked_at > now() - interval '30 days'
         RETURNING q.server_id, q.user_id, old.was_waiting",
    )
    .bind(id)
    .bind(asked_by)
    .fetch_one(&mut *db)
    .await?;
    if was_waiting {
        events::tell_person(db, user_id, Personal::QuotesChanged { server_id }).await?;
    }
    Ok(())
}

/// Marks every quote about the caller that they can see as known to them.
pub async fn mark_seen(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    let marked = sqlx::query(concat!(
        "UPDATE quotes SET seen = true WHERE id IN (SELECT id FROM (",
        select_quotes!("WHERE is_new"),
        ") AS shown)"
    ))
    .bind(caller.user_id)
    .bind(server_id)
    .bind(access.visible_channels(&mut tx).await?)
    .execute(&mut *tx)
    .await?;
    if marked.rows_affected() > 0 {
        events::tell_person(&mut tx, caller.user_id, Personal::QuotesChanged { server_id }).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Whether others may quote the caller in this server from now on. Turning it off also ends the
/// questions that wait, and takes out what others typed about the caller.
pub async fn set_about_me(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<AboutMe>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    // Locked, so that no question comes in between.
    lock(&mut tx, server_id, caller.user_id).await?;
    let changed = sqlx::query(
        "UPDATE members SET quotable = $3
         WHERE server_id = $1 AND user_id = $2 AND quotable <> $3",
    )
    .bind(server_id)
    .bind(caller.user_id)
    .bind(body.allowed)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() == 0 {
        return Ok(StatusCode::NO_CONTENT);
    }
    if !body.allowed {
        end_questions_to(&mut tx, server_id, caller.user_id).await?;
        // Without `saved_by`, someone typed it who has no account any more.
        let typed = sqlx::query(
            "DELETE FROM quotes WHERE server_id = $1 AND user_id = $2
             AND saved_by IS DISTINCT FROM $2",
        )
        .bind(server_id)
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
        if typed.rows_affected() > 0 {
            events::emit(&mut tx, server_id, Event::ServerUpdated).await?;
        }
    }
    events::tell_person(&mut tx, caller.user_id, Personal::QuotesChanged { server_id }).await?;
    // The list of members has it, so that no app offers what `require_quotable` refuses.
    events::emit(&mut tx, server_id, Event::MemberUpdated(caller.user_id)).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Whether a message with this text can be a quote.
pub fn fits(body: &str) -> bool {
    (1..=text::QUOTE_CHARS).contains(&body.trim().chars().count())
}

/// Refuses times that the database keeps but `time` can't work with in every time zone.
fn require_usual(at: OffsetDateTime) -> Result<()> {
    if (1900..9999).contains(&at.year()) { Ok(()) } else { invalid("That day is not possible.") }
}

/// `None` for someone who is not a member.
async fn may_be_quoted(
    db: &mut PgConnection,
    server_id: Uuid,
    user_id: Uuid,
) -> Result<Option<bool>> {
    let query = "SELECT quotable FROM members WHERE server_id = $1 AND user_id = $2";
    Ok(sqlx::query_scalar(query).bind(server_id).bind(user_id).fetch_optional(db).await?)
}

fn require_quotable(caller: Caller, said_by: Uuid, others_may: bool) -> Result<()> {
    if others_may || said_by == caller.user_id {
        Ok(())
    } else {
        Err(Error::Conflict("They don't want to be quoted by others."))
    }
}

/// For a message that is deleted, or lost its words.
pub async fn forget_message(db: &mut PgConnection, message_id: Uuid) -> Result<()> {
    sqlx::query("DELETE FROM quotes WHERE message_id = $1").bind(message_id).execute(db).await?;
    Ok(())
}

/// For someone who leaves: they could not see or take out what others typed about them. What
/// they asked others ends too.
pub async fn forget_member(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    for query in [
        "DELETE FROM quotes WHERE server_id = $1 AND user_id = $2",
        "UPDATE quote_questions SET body = NULL WHERE server_id = $1 AND asked_by = $2",
    ] {
        sqlx::query(query).bind(server_id).bind(user_id).execute(&mut *db).await?;
    }
    end_questions_to(db, server_id, user_id).await
}

async fn end_questions_to(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    sqlx::query("UPDATE quote_questions SET body = NULL WHERE server_id = $1 AND user_id = $2")
        .bind(server_id)
        .bind(user_id)
        .execute(db)
        .await?;
    Ok(())
}
