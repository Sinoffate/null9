//! Answers one question after the other. The database decides whether one may still be asked,
//! and whether its answer may still be shown: both are checked while the server is locked.

use std::{collections::HashMap, fmt::Write, time::Instant};

use serde_json::{Value, json};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use super::{FOR_OLDER_APPS, Question, may_ask, model::Problem};
use crate::{
    App,
    error::Result,
    events::{self, Event},
    text, threads,
};

/// Of the question and the messages before it, with "Person 1: " in front of each.
const MOST_GIVEN: usize = 8_000;
const MOST_KEPT: usize = 4_000;

/// Helps the answers. It protects nothing, because what people write can talk a model out of it.
const INTRODUCTION: &str = "You answer questions in a group chat. The people in it are called \
    Person 1, Person 2 and so on. The last message is the question. The messages before it are \
    from the same conversation. Answer in the language of the question, briefly, and in plain \
    text without formatting. You can't look anything up or do anything but answer. Say so when \
    you don't know something.";

/// For ever.
pub async fn watch(app: App) {
    if !super::is_on(&app) {
        return;
    }
    loop {
        let (question, stop) = app.ai.line.next().await;
        let result = tokio::select! {
            result = answer(&app, &question) => result,
            () = stop.notified() => continue,
        };
        if let Err(error) = result {
            // Never holds what someone wrote. See `Error::from`.
            tracing::error!(?error, "could not answer a question to the AI");
            if let Err(error) = finish(&app, &question, "no_answer").await {
                tracing::error!(?error, "could not say that no answer came");
            }
        }
    }
}

async fn answer(app: &App, question: &Question) -> Result<()> {
    let Some(given) = gather(app, question).await? else { return Ok(()) };
    let asked = ask(app, given.prompt).await;
    let Ok(said) = asked else { return finish(app, question, "no_answer").await };
    let (text, cut_off) = text::plain(&said, MOST_KEPT);
    if text.is_empty() {
        return finish(app, question, "nothing_said").await;
    }
    save(app, question, &given.messages, &text, cut_off).await
}

/// Asks the model, once it is free.
pub async fn ask(app: &App, prompt: Vec<Value>) -> Result<String, Problem> {
    let Some(setup) = &app.config.ai else { return Err(Problem::NoAnswer) };
    let _turn = app.ai.turn.lock().await;
    let started = Instant::now();
    let said = setup.ask(prompt).await;
    if let Err(problem) = said {
        tracing::warn!(?problem, "the AI did not answer");
    }
    app.ai.line.note(said.as_ref().map(|_| started.elapsed()).map_err(|problem| *problem));
    said
}

/// A message that the model is given, and when it had been changed last.
type Given = (Uuid, Option<OffsetDateTime>);

struct Gathered {
    prompt: Vec<Value>,
    messages: Vec<Given>,
}

#[derive(sqlx::FromRow)]
struct Row {
    id: Uuid,
    /// Empty for an answer.
    author_id: Option<Uuid>,
    body: String,
    edited_at: Option<OffsetDateTime>,
    files: i64,
}

/// Reads what the model may be given. Nothing, if the question should not be asked any more.
async fn gather(app: &App, question: &Question) -> Result<Option<Gathered>> {
    let mut tx = app.db.begin().await?;
    let rows = match may_go_on(&mut tx, question).await? {
        Some((seq, since)) => messages_for(&mut tx, question, seq, since).await?,
        None => vec![],
    };
    // The question itself comes first.
    if rows.first().is_none_or(|row| row.id != question.id) {
        end(&mut tx, question, "dropped").await?;
        tx.commit().await?;
        return Ok(None);
    }
    Ok(Some(Gathered {
        messages: rows.iter().map(|row| (row.id, row.edited_at)).collect(),
        prompt: prompt(rows),
    }))
}

/// Locks the server, and returns the number of the question and since when the AI is allowed in
/// its channel. Empty if the question is not waiting any more, its thread is gone, whoever asked
/// may not write there now, or the AI is not allowed there now.
async fn may_go_on(db: &mut PgConnection, question: &Question) -> Result<Option<(i64, i64)>> {
    match events::lock_server(db, question.server_id).await {
        Err(crate::error::Error::NotFound) => return Ok(None),
        other => other?,
    }
    let found: Option<(i64, i64)> = sqlx::query_as(
        "SELECT m.seq, c.ai_since_seq FROM ai_questions q
         JOIN messages m ON m.id = q.message_id
         JOIN channels c ON c.id = m.channel_id
         JOIN messages root ON root.id = coalesce(m.thread_root_id, m.id)
         WHERE q.message_id = $1 AND q.state = 'waiting' AND m.seq > c.ai_since_seq
             AND m.deleted_at IS NULL AND root.deleted_at IS NULL",
    )
    .bind(question.id)
    .fetch_optional(&mut *db)
    .await?;
    Ok(if may_ask(db, question).await? { found } else { None })
}

/// Newest first, starting with the question.
async fn messages_for(
    db: &mut PgConnection,
    question: &Question,
    seq: i64,
    since: i64,
) -> Result<Vec<Row>> {
    let rows: Vec<Row> = sqlx::query_as(
        "SELECT m.id, m.author_id, coalesce(a.text, m.body) AS body, m.edited_at,
             (SELECT count(*) FROM files f WHERE f.message_id = m.id
                 AND f.replaced_at IS NULL) AS files
         FROM messages m LEFT JOIN ai_answers a ON a.message_id = m.id
         WHERE m.channel_id = $1 AND (m.id = $2 OR m.thread_root_id = $2)
             AND m.seq > $3 AND m.seq <= $4 AND m.deleted_at IS NULL
             -- It has the name of a file, and the AI is given none.
             AND m.new_version IS NULL
             AND (m.kind = 'message' AND m.author_id IS NOT NULL OR a.text IS NOT NULL)
         ORDER BY m.seq DESC LIMIT 1000",
    )
    .bind(question.channel_id)
    .bind(question.root_id)
    .bind(since)
    .bind(seq)
    .fetch_all(db)
    .await?;
    let mut left = MOST_GIVEN;
    let mut count = 0;
    for row in &rows {
        // With numbers of three digits, so that it is never more than allowed.
        let size = render(row, &mut |_| 100).1.chars().count();
        if count > 0 && size > left {
            break;
        }
        left = left.saturating_sub(size);
        count += 1;
    }
    Ok(rows.into_iter().take(count).collect())
}

fn prompt(rows: Vec<Row>) -> Vec<Value> {
    let mut numbers = HashMap::new();
    let mut number = |person: Uuid| {
        let next = numbers.len() + 1;
        *numbers.entry(person).or_insert(next)
    };
    let mut prompt = vec![json!({ "role": "system", "content": INTRODUCTION })];
    prompt.extend(rows.iter().rev().map(|row| {
        let (role, content) = render(row, &mut number);
        json!({ "role": role, "content": content })
    }));
    prompt
}

/// A message as the model gets it: with a number for each person instead of anything about them.
fn render(row: &Row, number: &mut impl FnMut(Uuid) -> usize) -> (&'static str, String) {
    let (role, mut content) = match row.author_id {
        Some(author) => ("user", format!("Person {}: ", number(author))),
        None => ("assistant", String::new()),
    };
    let mut rest = row.body.as_str();
    while let Some((before, after)) = rest.split_once("<@") {
        content += before;
        let mention = after.split_once('>').and_then(|(id, after)| Some((id.parse().ok()?, after)));
        rest = match mention {
            Some((person, after)) => {
                let _ = write!(content, "Person {}", number(person));
                after
            }
            None => {
                content += "<@";
                after
            }
        };
    }
    content += rest;
    for n in 0..row.files {
        if n > 0 || !row.body.is_empty() {
            content.push('\n');
        }
        content += "[a file]";
    }
    (role, content)
}

/// Says what became of a question. Lock the server first.
pub async fn end(db: &mut PgConnection, question: &Question, state: &str) -> Result<()> {
    let changed = sqlx::query(
        "UPDATE ai_questions SET state = $2
         WHERE message_id = $1 AND (state = 'waiting') <> ($2 = 'waiting')",
    )
    .bind(question.id)
    .bind(state)
    .execute(&mut *db)
    .await?;
    if changed.rows_affected() > 0 {
        let event = Event::MessageUpdated { channel: question.channel_id, message: question.id };
        events::emit(db, question.server_id, event).await?;
    }
    Ok(())
}

async fn finish(app: &App, question: &Question, state: &str) -> Result<()> {
    let mut tx = app.db.begin().await?;
    match events::lock_server(&mut tx, question.server_id).await {
        Err(crate::error::Error::NotFound) => return Ok(()),
        other => other?,
    }
    end(&mut tx, question, state).await?;
    Ok(tx.commit().await?)
}

/// Writes the answer, unless something that it was given is gone by now or it should not have
/// been asked any more.
async fn save(
    app: &App,
    question: &Question,
    given: &[Given],
    text: &str,
    cut_off: bool,
) -> Result<()> {
    let mut tx = app.db.begin().await?;
    let may = may_go_on(&mut tx, question).await?.is_some();
    let (ids, edited): (Vec<Uuid>, Vec<Option<OffsetDateTime>>) = given.iter().copied().unzip();
    let left: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM messages WHERE id = ANY($1) AND deleted_at IS NULL
             AND channel_id = $2 AND $3 IN (id, thread_root_id)",
    )
    .bind(&ids)
    .bind(question.channel_id)
    .bind(question.root_id)
    .fetch_one(&mut *tx)
    .await?;
    if !may || left != ids.len() as i64 {
        end(&mut tx, question, "dropped").await?;
        tx.commit().await?;
        return Ok(());
    }
    let id = Uuid::now_v7();
    let event = Event::MessageCreated { channel: question.channel_id, message: id };
    let seq = events::emit(&mut tx, question.server_id, event).await?;
    sqlx::query(
        "INSERT INTO messages (id, channel_id, seq, thread_root_id, kind, by_id, body, nonce)
         VALUES ($1, $2, $3, $4, 'ai_answer', $5, $6, $1)",
    )
    .bind(id)
    .bind(question.channel_id)
    .bind(seq)
    .bind(question.root_id)
    .bind(question.asker)
    .bind(FOR_OLDER_APPS)
    .execute(&mut *tx)
    .await?;
    sqlx::query(
        "INSERT INTO ai_answers (message_id, question_id, text, cut_off) VALUES ($1, $2, $3, $4)",
    )
    .bind(id)
    .bind(question.id)
    .bind(text)
    .bind(cut_off)
    .execute(&mut *tx)
    .await?;
    sqlx::query(
        "INSERT INTO ai_given (answer_id, message_id, edited_at)
         SELECT $1, * FROM unnest($2::uuid[], $3::timestamptz[])",
    )
    .bind(id)
    .bind(&ids)
    .bind(&edited)
    .execute(&mut *tx)
    .await?;
    end(&mut tx, question, "answered").await?;
    let reply = threads::Reply { root_id: question.root_id, channel_id: question.channel_id, seq };
    threads::follow_after_answer(&mut tx, reply, question.asker).await?;
    Ok(tx.commit().await?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mentions_become_numbers_and_nothing_else_changes() {
        let (ann, bob) = (Uuid::from_u128(1), Uuid::from_u128(2));
        let row = |body: String, files| Row {
            id: Uuid::nil(),
            author_id: Some(ann),
            body,
            edited_at: None,
            files,
        };
        let rows =
            vec![row(String::new(), 2), row(format!("<@{bob}><@{ann}> <@x> <@ a > b <@{bob}"), 0)];
        let got: Vec<Value> = prompt(rows)[1..].iter().map(|m| m["content"].clone()).collect();
        let wanted = format!("Person 1: Person 2Person 1 <@x> <@ a > b <@{bob}");
        assert_eq!(got, [json!(wanted), json!("Person 1: [a file]\n[a file]")]);
    }
}
