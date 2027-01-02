//! A page for people who have just joined, and the message of the day. The server remembers
//! who has seen them, so that they show once on all of a person's devices together.

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event, Personal},
    extract::{Json, Path},
    log::Entry,
    overrides,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

const MOST_CHANNELS: usize = 10;
const MOST_QUESTIONS: usize = 5;
const MOST_ANSWERS: usize = 10;

#[derive(Serialize)]
pub struct Welcome {
    /// Null without one. One that is off is there only for those who may change it.
    page: Option<Page>,
    /// Whether the caller joined a while ago or just now, and has still to see the page.
    is_due: bool,
    message: Option<Message>,
}

#[derive(Serialize)]
pub struct Page {
    is_on: bool,
    text: String,
    /// In an answer, only those that the caller can see.
    channel_ids: Vec<Uuid>,
    /// Without those that have no answers left.
    questions: Vec<Question>,
}

#[derive(Deserialize, Serialize, PartialEq)]
struct Question {
    text: String,
    answers: Vec<Answer>,
}

#[derive(Deserialize, Serialize, PartialEq)]
struct Answer {
    text: String,
    /// One that people may give themselves, or null.
    role_id: Option<Uuid>,
}

#[derive(Serialize, sqlx::FromRow)]
struct Message {
    id: Uuid,
    heading: String,
    text: String,
    author_id: Uuid,
    author_name: String,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339::option")]
    ends_at: Option<OffsetDateTime>,
    /// Whether the caller has still to see it.
    is_new: bool,
}

#[derive(Deserialize)]
pub struct NewPage {
    is_on: bool,
    text: String,
    channel_ids: Vec<Uuid>,
    questions: Option<Vec<Question>>,
}

#[derive(Deserialize)]
pub struct NewMessage {
    heading: String,
    #[serde(default)]
    text: String,
    /// It stays without one.
    #[serde(default, with = "time::serde::rfc3339::option")]
    ends_at: Option<OffsetDateTime>,
}

#[derive(Deserialize)]
pub struct Seen {
    id: Uuid,
}

pub async fn show(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Welcome>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let page = stored(&mut db, server_id)
        .await?
        .filter(|page| page.is_on || access.server.contains(Permissions::EDIT_WELCOME));
    let page = page.map(|mut page| {
        page.channel_ids.retain(|id| access.can_view(*id));
        page
    });
    let due: bool =
        sqlx::query_scalar("SELECT welcome_due FROM members WHERE server_id = $1 AND user_id = $2")
            .bind(server_id)
            .bind(caller.user_id)
            .fetch_one(&mut *db)
            .await?;
    let message = sqlx::query_as(
        "SELECT d.id, d.heading, d.body AS text, d.author_id, u.display_name AS author_name,
             d.created_at, d.ends_at, m.seen_daily_message IS DISTINCT FROM d.id AS is_new
         FROM daily_messages d JOIN users u ON u.id = d.author_id
         JOIN members m ON m.server_id = d.server_id AND m.user_id = $2
         WHERE d.server_id = $1 AND NOT u.being_deleted
             AND (d.ends_at IS NULL OR d.ends_at > now())",
    )
    .bind(server_id)
    .bind(caller.user_id)
    .fetch_optional(&mut *db)
    .await?;
    let is_due = due && page.as_ref().is_some_and(|page| page.is_on);
    Ok(Json(Welcome { page, is_due, message }))
}

/// Replaces the page. Without questions, it keeps those that it has.
pub async fn set(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<NewPage>,
) -> Result<StatusCode> {
    let words = text::lines("The welcome text", &body.text, 1000, 20)?;
    let mut ids = body.channel_ids;
    text::at_most("The number of channels", ids.len(), MOST_CHANNELS)?;
    let questions = body.questions.map(checked).transpose()?;
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    access.require(Permissions::EDIT_WELCOME)?;
    access.require_server_not_read_only()?;
    let marked: Vec<Uuid> =
        sqlx::query_scalar("SELECT id FROM roles WHERE server_id = $1 AND self_pick")
            .bind(server_id)
            .fetch_all(&mut *tx)
            .await?;
    let mut given = questions.iter().flatten().flat_map(|q| &q.answers).filter_map(|a| a.role_id);
    if !given.all(|id| marked.contains(&id)) {
        return invalid("An answer can only give a role that people may give themselves.");
    }
    let visible = access.visible_channels(&mut tx).await?;
    // One that is hidden from the person gives the same answer as one that is missing.
    if !ids.iter().all(|id| visible.contains(id)) {
        return invalid("There is no such channel.");
    }
    if (1..ids.len()).any(|at| ids[..at].contains(&ids[at])) {
        return invalid("A channel is there twice.");
    }
    let old = stored(&mut tx, server_id).await?;
    let old = old.unwrap_or(Page {
        is_on: false,
        text: String::new(),
        channel_ids: vec![],
        questions: vec![],
    });
    // The person can't know about the others, so those stay.
    ids.extend(old.channel_ids.iter().filter(|id| !visible.contains(id)));

    sqlx::query(
        "INSERT INTO welcome (server_id, is_on, words) VALUES ($1, $2, $3)
         ON CONFLICT (server_id) DO UPDATE SET is_on = excluded.is_on, words = excluded.words",
    )
    .bind(server_id)
    .bind(body.is_on)
    .bind(&words)
    .execute(&mut *tx)
    .await?;
    sqlx::query("DELETE FROM welcome_channels WHERE server_id = $1")
        .bind(server_id)
        .execute(&mut *tx)
        .await?;
    sqlx::query(
        "INSERT INTO welcome_channels (server_id, channel_id, position)
         SELECT $1, id, place FROM unnest($2::uuid[]) WITH ORDINALITY AS chosen (id, place)",
    )
    .bind(server_id)
    .bind(&ids)
    .execute(&mut *tx)
    .await?;
    if let Some(questions) = &questions {
        save_questions(&mut tx, server_id, questions).await?;
    }
    // The log says that these changed, and not how.
    let changed = |is: bool| is.then_some(true);
    Entry::new("welcome_updated")
        .change("is_on", old.is_on, body.is_on)
        .detail_if("text", changed(old.text != words))
        .detail_if("channels", changed(old.channel_ids != ids))
        .detail_if("questions", changed(questions.is_some_and(|new| new != old.questions)))
        .add_if_changed(&mut tx, &access)
        .await?;
    events::emit(&mut tx, server_id, Event::WelcomeChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// The caller skipped the page.
pub async fn done(app: State, caller: Caller, Path(server_id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    Access::load(&mut tx, server_id, caller.user_id).await?;
    finish(&mut tx, server_id, caller).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// The page doesn't open by itself for the caller any more.
pub async fn finish(db: &mut PgConnection, server_id: Uuid, caller: Caller) -> Result<()> {
    let changed = sqlx::query(
        "UPDATE members SET welcome_due = false
         WHERE server_id = $1 AND user_id = $2 AND welcome_due",
    )
    .bind(server_id)
    .bind(caller.user_id)
    .execute(&mut *db)
    .await?;
    tell_if(db, server_id, caller, changed.rows_affected() > 0).await
}

/// Replaces the message of the day. With another heading or text, everyone sees it again.
pub async fn set_message(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<NewMessage>,
) -> Result<StatusCode> {
    let heading = text::name("The heading", &body.heading, 100)?;
    let words = text::lines("The message", &body.text, 2000, 40)?;
    if body.ends_at.is_some_and(|end| end <= OffsetDateTime::now_utc()) {
        return invalid("The message has to end later than now.");
    }
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    access.require(Permissions::EDIT_WELCOME)?;
    access.require_server_not_read_only()?;
    let kept = sqlx::query(
        "UPDATE daily_messages SET ends_at = $4
         WHERE server_id = $1 AND heading = $2 AND body = $3
             AND (ends_at IS NULL OR ends_at > now())",
    )
    .bind(server_id)
    .bind(&heading)
    .bind(&words)
    .bind(body.ends_at)
    .execute(&mut *tx)
    .await?;
    if kept.rows_affected() == 0 {
        let id = Uuid::now_v7();
        sqlx::query(
            "INSERT INTO daily_messages (server_id, id, heading, body, author_id, ends_at)
             VALUES ($1, $2, $3, $4, $5, $6)
             ON CONFLICT (server_id) DO UPDATE SET id = excluded.id, heading = excluded.heading,
                 body = excluded.body, author_id = excluded.author_id,
                 created_at = excluded.created_at, ends_at = excluded.ends_at",
        )
        .bind(server_id)
        .bind(id)
        .bind(&heading)
        .bind(&words)
        .bind(caller.user_id)
        .bind(body.ends_at)
        .execute(&mut *tx)
        .await?;
        // Whoever wrote it knows it.
        see(&mut tx, server_id, caller, id).await?;
    }
    Entry::new("daily_message_set").moment("ends_at", body.ends_at).add(&mut tx, &access).await?;
    events::emit(&mut tx, server_id, Event::WelcomeChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn remove_message(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    access.require(Permissions::EDIT_WELCOME)?;
    let gone = sqlx::query("DELETE FROM daily_messages WHERE server_id = $1")
        .bind(server_id)
        .execute(&mut *tx)
        .await?;
    if gone.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    Entry::new("daily_message_removed").add(&mut tx, &access).await?;
    events::emit(&mut tx, server_id, Event::WelcomeChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Does nothing when there is a newer message, which the caller then has still to see.
pub async fn see_message(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Seen>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    Access::load(&mut tx, server_id, caller.user_id).await?;
    let changed = see(&mut tx, server_id, caller, body.id).await?;
    tell_if(&mut tx, server_id, caller, changed).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Returns whether that changed anything.
async fn see(db: &mut PgConnection, server_id: Uuid, caller: Caller, id: Uuid) -> Result<bool> {
    let changed = sqlx::query(
        "UPDATE members m SET seen_daily_message = d.id FROM daily_messages d
         WHERE m.server_id = $1 AND m.user_id = $2 AND d.server_id = $1 AND d.id = $3
             AND m.seen_daily_message IS DISTINCT FROM d.id",
    )
    .bind(server_id)
    .bind(caller.user_id)
    .bind(id)
    .execute(db)
    .await?;
    Ok(changed.rows_affected() > 0)
}

/// Has the caller's other devices put it away too.
async fn tell_if(
    db: &mut PgConnection,
    server_id: Uuid,
    caller: Caller,
    changed: bool,
) -> Result<()> {
    if changed {
        events::tell_person(db, caller.user_id, Personal::WelcomeSeen { server_id }).await?;
    }
    Ok(())
}

async fn stored(db: &mut PgConnection, server_id: Uuid) -> Result<Option<Page>> {
    let page: Option<(bool, String, Vec<Uuid>)> = sqlx::query_as(
        "SELECT is_on, words, ARRAY(SELECT channel_id FROM welcome_channels c
             WHERE c.server_id = w.server_id ORDER BY position)
         FROM welcome w WHERE server_id = $1",
    )
    .bind(server_id)
    .fetch_optional(&mut *db)
    .await?;
    let Some((is_on, text, channel_ids)) = page else { return Ok(None) };
    let answers: Vec<(i32, String, String, Option<Uuid>)> = sqlx::query_as(
        "SELECT q.position, q.words, a.words, a.role_id FROM welcome_questions q
         JOIN welcome_answers a ON a.server_id = q.server_id AND a.question = q.position
         WHERE q.server_id = $1 ORDER BY q.position, a.position",
    )
    .bind(server_id)
    .fetch_all(db)
    .await?;
    let mut questions = Vec::new();
    for one in answers.chunk_by(|a, b| a.0 == b.0) {
        let answers = one
            .iter()
            .map(|(_, _, text, role_id)| Answer { text: text.clone(), role_id: *role_id });
        questions.push(Question { text: one[0].1.clone(), answers: answers.collect() });
    }
    Ok(Some(Page { is_on, text, channel_ids, questions }))
}

fn checked(questions: Vec<Question>) -> Result<Vec<Question>> {
    text::at_most("The number of questions", questions.len(), MOST_QUESTIONS)?;
    let each = questions.into_iter().map(|question| {
        if question.answers.is_empty() {
            return invalid("A question needs an answer to choose.");
        }
        text::at_most("The number of answers", question.answers.len(), MOST_ANSWERS)?;
        let answers = question.answers.into_iter().map(|answer| {
            Ok(Answer { text: text::name("The answer", &answer.text, 60)?, ..answer })
        });
        Ok(Question {
            text: text::name("The question", &question.text, 100)?,
            answers: answers.collect::<Result<_>>()?,
        })
    });
    each.collect()
}

async fn save_questions(
    db: &mut PgConnection,
    server_id: Uuid,
    questions: &[Question],
) -> Result<()> {
    sqlx::query("DELETE FROM welcome_questions WHERE server_id = $1")
        .bind(server_id)
        .execute(&mut *db)
        .await?;
    for (place, question) in (0i32..).zip(questions) {
        sqlx::query(
            "INSERT INTO welcome_questions (server_id, position, words) VALUES ($1, $2, $3)",
        )
        .bind(server_id)
        .bind(place)
        .bind(&question.text)
        .execute(&mut *db)
        .await?;
        let (words, roles): (Vec<&str>, Vec<Option<Uuid>>) =
            question.answers.iter().map(|a| (a.text.as_str(), a.role_id)).unzip();
        sqlx::query(
            "INSERT INTO welcome_answers (server_id, question, position, words, role_id)
             SELECT $1, $2, place, words, role FROM unnest($3::text[], $4::uuid[])
                 WITH ORDINALITY AS answers (words, role, place)",
        )
        .bind(server_id)
        .bind(place)
        .bind(words)
        .bind(roles)
        .execute(&mut *db)
        .await?;
    }
    Ok(())
}
