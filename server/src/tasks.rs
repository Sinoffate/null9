//! A short list of tasks for each text channel, often made from a message.

use std::collections::{HashMap, hash_map::Entry};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::{Date, OffsetDateTime, format_description::well_known::Iso8601};
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    channels::Kind,
    clubs,
    error::{Error, Result, invalid},
    events::{self, Event, Personal},
    extract::{Json, Path, Query, present},
    log,
    messages::page_size,
    overrides::Place,
    permissions::Permissions,
    spoilers, text,
};

type State = axum::extract::State<App>;

/// How many tasks can be open in one channel. Also what `list` has to load at once.
const OPEN_PER_CHANNEL: i64 = 200;
const TITLE_CHARS: usize = 200;
/// Older changes of a task are forgotten.
const CHANGES_PER_TASK: i64 = 100;
/// This many letters in a row, without spaces and punctuation, make a title a copy.
const COPIED_LETTERS: usize = 10;
/// The most tasks to notify a phone about.
const MOST_NOTICES: usize = 20;

#[derive(Serialize, sqlx::FromRow)]
pub struct Task {
    id: Uuid,
    server_id: Uuid,
    channel_id: Uuid,
    /// Send it along with a change.
    version: i32,
    /// Empty if it was erased with the message or account that it came from.
    title: String,
    message_id: Option<Uuid>,
    /// It was made from a message that is gone.
    message_deleted: bool,
    /// The nil id if they deleted their account.
    made_by: Uuid,
    made_by_name: String,
    #[serde(with = "time::serde::rfc3339")]
    made_at: OffsetDateTime,
    assigned_to: Option<Uuid>,
    assigned_to_name: Option<String>,
    /// Someone else gave it to the caller, who has not seen it yet.
    is_new: bool,
    /// Such as 2026-12-31.
    due: Option<String>,
    #[serde(with = "time::serde::rfc3339::option")]
    done_at: Option<OffsetDateTime>,
    /// Orders those that are done. Use it to page.
    done_seq: Option<i64>,
}

/// Selects `Task` from `tasks t`. `$1` is the person who gets to see them, and the argument
/// completes the query.
macro_rules! select_tasks {
    ($rest:literal) => {
        concat!(
            "SELECT t.id, t.server_id, t.channel_id, t.version, t.title, t.message_id,
                 t.message_deleted,
                 coalesce(t.made_by, '00000000-0000-0000-0000-000000000000') AS made_by,
                 coalesce(maker.display_name, 'Deleted account') AS made_by_name, t.made_at,
                 t.assigned_to, holder.display_name AS assigned_to_name,
                 coalesce(t.assigned_to = $1 AND t.given_at IS NOT NULL, false) AS is_new,
                 to_char(t.due, 'YYYY-MM-DD') AS due, t.done_at, t.done_seq
             FROM tasks t LEFT JOIN users maker ON maker.id = t.made_by
             LEFT JOIN users holder ON holder.id = t.assigned_to ",
            $rest
        )
    };
}

#[derive(Serialize)]
pub struct Tasks {
    tasks: Vec<Task>,
}

#[derive(Serialize)]
pub struct DoneTasks {
    /// The one that was done last comes first.
    tasks: Vec<Task>,
    has_more: bool,
}

#[derive(Serialize)]
pub struct WithHistory {
    #[serde(flatten)]
    task: Task,
    /// The oldest first.
    history: Vec<Change>,
}

#[derive(Serialize, sqlx::FromRow)]
struct Change {
    what: String,
    /// Null if their account is gone, or nobody did it.
    changed_by: Option<Uuid>,
    changed_by_name: Option<String>,
    person_id: Option<Uuid>,
    person_name: Option<String>,
    #[serde(with = "time::serde::rfc3339")]
    changed_at: OffsetDateTime,
}

#[derive(Deserialize)]
pub struct Page {
    before: Option<i64>,
    limit: Option<i64>,
}

#[derive(Deserialize)]
pub struct Create {
    title: String,
    message_id: Option<Uuid>,
    assigned_to: Option<Uuid>,
    due: Option<String>,
}

#[derive(Deserialize)]
pub struct Update {
    /// The one that the person was looking at.
    version: i32,
    title: Option<String>,
    /// Null for nobody.
    #[serde(default, deserialize_with = "present")]
    assigned_to: Option<Option<Uuid>>,
    /// Null for no day.
    #[serde(default, deserialize_with = "present")]
    due: Option<Option<String>>,
    done: Option<bool>,
}

/// What a change has to know about the task.
#[derive(sqlx::FromRow)]
struct Stored {
    version: i32,
    title: String,
    title_by: Option<Uuid>,
    message_id: Option<Uuid>,
    is_copied: bool,
    assigned_to: Option<Uuid>,
    /// Whoever has it was not told yet, or has not looked.
    is_new: bool,
    due: Option<Date>,
    is_done: bool,
}

/// The open tasks of a channel, the oldest first.
pub async fn list(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<Json<Tasks>> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let tasks = sqlx::query_as(select_tasks!(
        "WHERE t.channel_id = $2 AND t.done_at IS NULL ORDER BY t.id"
    ))
    .bind(caller.user_id)
    .bind(channel_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(Tasks { tasks }))
}

pub async fn list_done(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Query(page): Query<Page>,
) -> Result<Json<DoneTasks>> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let limit = page_size(page.limit);
    let mut tasks: Vec<Task> = sqlx::query_as(select_tasks!(
        "WHERE t.channel_id = $2 AND t.done_at IS NOT NULL AND t.done_seq < $3
         ORDER BY t.done_seq DESC LIMIT $4"
    ))
    .bind(caller.user_id)
    .bind(channel_id)
    .bind(page.before.unwrap_or(i64::MAX))
    .bind(limit + 1)
    .fetch_all(&mut *db)
    .await?;
    let has_more = tasks.len() as i64 > limit;
    tasks.truncate(limit as usize);
    Ok(Json(DoneTasks { tasks, has_more }))
}

/// The caller's open tasks, in every channel that they can see.
pub async fn mine(app: State, caller: Caller) -> Result<Json<Tasks>> {
    let mut db = app.db.acquire().await?;
    let mut tasks: Vec<Task> = sqlx::query_as(select_tasks!(
        "WHERE t.assigned_to = $1 AND t.done_at IS NULL ORDER BY t.id"
    ))
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    let places: Vec<_> = tasks.iter().map(|t| (t.server_id, t.channel_id)).collect();
    let mut visible = which_visible(&mut db, caller.user_id, &places).await?.into_iter();
    tasks.retain(|_| visible.next() == Some(true));
    Ok(Json(Tasks { tasks }))
}

pub async fn show(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<WithHistory>> {
    let mut db = app.db.acquire().await?;
    let task = by_id(&mut db, id, caller.user_id).await?;
    access::for_channel(&mut db, task.channel_id, caller.user_id).await?;
    let history = sqlx::query_as(
        "SELECT c.what, c.changed_by, b.display_name AS changed_by_name, c.person_id,
             p.display_name AS person_name, c.changed_at
         FROM task_changes c LEFT JOIN users b ON b.id = c.changed_by
         LEFT JOIN users p ON p.id = c.person_id
         WHERE c.task_id = $1 ORDER BY c.id",
    )
    .bind(id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(WithHistory { task, history }))
}

pub async fn create(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Task>)> {
    app.limits.task(caller.user_id)?;
    let title = text::name("The title", &body.title, TITLE_CHARS)?;
    let due = body.due.as_deref().map(day).transpose()?;
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    let kind: Kind = sqlx::query_scalar("SELECT kind FROM channels WHERE id = $1")
        .bind(channel_id)
        .fetch_one(&mut *tx)
        .await?;
    if kind != Kind::Text {
        return Err(Error::Conflict("Only text channels have tasks."));
    }
    require_room(&mut tx, channel_id).await?;
    let is_copied = match body.message_id {
        Some(message_id) => {
            let Some(words) = words_of(&mut tx, message_id, channel_id).await? else {
                return Err(Error::Conflict(
                    "That message is not in this channel any more, or no person wrote it.",
                ));
            };
            // Everyone sees a task, and the talk is closed for some of them.
            if clubs::is_in_talk(&mut tx, message_id).await? {
                return Err(Error::Conflict("Tasks can't be made from the talks of a game club."));
            }
            words.iter().any(|words| shares_text(&title, words))
        }
        None => false,
    };
    if let Some(person) = body.assigned_to {
        require_can_see(&mut tx, &access, channel_id, person).await?;
    }
    let id = Uuid::now_v7();
    let given = body.assigned_to.filter(|person| *person != caller.user_id);
    sqlx::query(
        "INSERT INTO tasks (id, server_id, channel_id, title, title_by, message_id, is_copied,
             made_by, assigned_to, given_by, given_at, due)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $5, $8,
             CASE WHEN $9 THEN $5 END, CASE WHEN $9 THEN now() END, $10)",
    )
    .bind(id)
    .bind(access.server_id)
    .bind(channel_id)
    .bind(title)
    .bind(caller.user_id)
    .bind(body.message_id)
    .bind(is_copied)
    .bind(body.assigned_to)
    .bind(given.is_some())
    .bind(due)
    .execute(&mut *tx)
    .await?;
    remember(&mut tx, id, caller.user_id, "made", None).await?;
    if body.assigned_to.is_some() {
        remember(&mut tx, id, caller.user_id, "given", body.assigned_to).await?;
    }
    events::emit(&mut tx, access.server_id, Event::TaskChanged { channel: channel_id, task: id })
        .await?;
    if let Some(person) = given {
        let news = Personal::TaskGiven { server_id: access.server_id, channel_id, task_id: id };
        tell_given(&mut tx, person, caller.user_id, news).await?;
    }
    let task = by_id(&mut tx, id, caller.user_id).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(task)))
}

/// Changes nothing if anyone changed the task since the caller looked at it.
pub async fn update(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Update>,
) -> Result<Json<Task>> {
    app.limits.task(caller.user_id)?;
    let me = caller.user_id;
    let title = body.title.map(|t| text::name("The title", &t, TITLE_CHARS)).transpose()?;
    let due = body.due.map(|due| due.as_deref().map(day).transpose()).transpose()?;

    let mut tx = app.db.begin().await?;
    let channel_id: Uuid = sqlx::query_scalar("SELECT channel_id FROM tasks WHERE id = $1")
        .bind(id)
        .fetch_one(&mut *tx)
        .await?;
    let access = access::lock_for_channel(&mut tx, channel_id, me).await?;
    // Read now that nothing can change.
    let old: Stored = sqlx::query_as(
        "SELECT version, title, title_by, message_id, is_copied, assigned_to,
             given_at IS NOT NULL AS is_new, due, done_at IS NOT NULL AS is_done
         FROM tasks WHERE id = $1",
    )
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    // Whoever was given a task can always hand it back, also where they may only read.
    let only_hands_back = old.assigned_to == Some(me)
        && body.assigned_to == Some(None)
        && title.is_none()
        && due.is_none()
        && body.done.is_none();
    access.require_not_over(channel_id)?;
    if !only_hands_back {
        access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    }
    if old.version != body.version {
        return Err(Error::Conflict("Someone just changed this task. Look at it again first."));
    }

    let is_done = body.done.unwrap_or(old.is_done);
    let new_title = title.filter(|title| *title != old.title);
    let due = due.unwrap_or(old.due);
    let assigned_to = body.assigned_to.unwrap_or(old.assigned_to);
    let mut changes = Vec::new();
    if old.is_done && !is_done {
        require_room(&mut tx, channel_id).await?;
        changes.push(("reopened", None));
    }
    if new_title.is_some() {
        changes.push(("title", None));
    }
    if due != old.due {
        changes.push(("due", None));
    }
    let has_new_holder = assigned_to != old.assigned_to;
    if has_new_holder {
        if let Some(person) = assigned_to {
            require_can_see(&mut tx, &access, channel_id, person).await?;
        }
        changes.push((if assigned_to.is_some() { "given" } else { "freed" }, assigned_to));
    }
    if old.is_done && is_done && !changes.is_empty() {
        return Err(Error::Conflict("This task is done. Open it again first."));
    }
    if is_done && !old.is_done {
        changes.push(("done", None));
    }
    if changes.is_empty() {
        return Ok(Json(by_id(&mut tx, id, me).await?));
    }

    let is_copied = match (&new_title, old.message_id) {
        (None, _) => old.is_copied,
        (Some(_), None) => false,
        // The message may have been edited, so words can also come from it by way of the old
        // title.
        (Some(new), Some(message_id)) => {
            let words = words_of(&mut tx, message_id, channel_id).await?.unwrap_or_default();
            old.is_copied && shares_text(new, &old.title)
                || words.iter().any(|words| shares_text(new, words))
        }
    };
    let title_by = if new_title.is_some() { Some(me) } else { old.title_by };
    // Someone who changes their own task has seen it.
    let stays_new = old.is_new && !has_new_holder && !is_done && assigned_to != Some(me);
    let given = assigned_to.filter(|person| has_new_holder && !is_done && *person != me);

    let event = Event::TaskChanged { channel: channel_id, task: id };
    let seq = events::emit(&mut tx, access.server_id, event).await?;
    sqlx::query(
        "UPDATE tasks SET version = version + 1, title = $2, title_by = $3, is_copied = $4,
             due = $5, assigned_to = $6,
             given_by = CASE WHEN $7 THEN $8 WHEN $9 THEN given_by END,
             given_at = CASE WHEN $7 THEN now() WHEN $9 THEN given_at END,
             done_at = CASE WHEN $10 THEN coalesce(done_at, now()) END,
             done_seq = CASE WHEN $10 THEN coalesce(done_seq, $11) END
         WHERE id = $1",
    )
    .bind(id)
    .bind(new_title.as_ref().unwrap_or(&old.title))
    .bind(title_by)
    .bind(is_copied)
    .bind(due)
    .bind(assigned_to)
    .bind(given.is_some())
    .bind(me)
    .bind(stays_new)
    .bind(is_done)
    .bind(seq)
    .execute(&mut *tx)
    .await?;
    for (what, person) in changes {
        remember(&mut tx, id, me, what, person).await?;
    }
    if let Some(person) = old.assigned_to.filter(|_| old.is_new && !stays_new) {
        events::tell_person(&mut tx, person, Personal::TaskSeen { task_id: id }).await?;
    }
    if let Some(person) = given {
        let news = Personal::TaskGiven { server_id: access.server_id, channel_id, task_id: id };
        tell_given(&mut tx, person, me, news).await?;
    }
    let task = by_id(&mut tx, id, me).await?;
    tx.commit().await?;
    Ok(Json(task))
}

/// Takes a task off the list for good. Only moderators can, and the log says so.
pub async fn remove(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    app.limits.task(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let channel_id: Uuid = sqlx::query_scalar("SELECT channel_id FROM tasks WHERE id = $1")
        .bind(id)
        .fetch_one(&mut *tx)
        .await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::MANAGE_MESSAGES)?;
    let (made_by, new_for): (Option<Uuid>, Option<Uuid>) = sqlx::query_as(
        "DELETE FROM tasks WHERE id = $1
         RETURNING made_by, CASE WHEN given_at IS NOT NULL THEN assigned_to END",
    )
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    events::emit(&mut tx, access.server_id, Event::TaskChanged { channel: channel_id, task: id })
        .await?;
    if let Some(person) = new_for {
        events::tell_person(&mut tx, person, Personal::TaskSeen { task_id: id }).await?;
    }
    log::Entry::new("task_deleted")
        .place(Place::Channel(channel_id))
        .person(made_by)
        .add(&mut tx, &access)
        .await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// The caller has seen that they were given a task. Says nothing about tasks of others.
pub async fn mark_seen(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let seen = sqlx::query(
        "UPDATE tasks SET given_by = NULL, given_at = NULL
         WHERE id = $1 AND assigned_to = $2 AND given_at IS NOT NULL",
    )
    .bind(id)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    if seen.rows_affected() > 0 {
        events::tell_person(&mut tx, caller.user_id, Personal::TaskSeen { task_id: id }).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Takes the link to these messages, and whatever was copied from them, out of all tasks.
/// Returns the channel and id of each. Use it whenever the text of a message is erased.
pub async fn forget_messages(
    db: &mut PgConnection,
    message_ids: &[Uuid],
) -> Result<Vec<(Uuid, Uuid)>> {
    let changed = sqlx::query_as(
        "UPDATE tasks SET version = version + 1, message_id = NULL, message_deleted = true,
             title = CASE WHEN is_copied THEN '' ELSE title END,
             title_by = CASE WHEN is_copied THEN NULL ELSE title_by END, is_copied = false
         WHERE message_id = ANY($1) RETURNING channel_id, id",
    )
    .bind(message_ids)
    .fetch_all(db)
    .await?;
    Ok(changed)
}

/// Takes someone who leaves a server off their open tasks there. Apps hear of it with
/// `member_left`.
pub async fn forget_member(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    sqlx::query(
        "WITH freed AS (
             UPDATE tasks SET version = version + 1, assigned_to = NULL, given_by = NULL,
                 given_at = NULL
             WHERE server_id = $1 AND assigned_to = $2 AND done_at IS NULL RETURNING id)
         INSERT INTO task_changes (task_id, what, person_id) SELECT id, 'left', $2 FROM freed",
    )
    .bind(server_id)
    .bind(user_id)
    .execute(db)
    .await?;
    Ok(())
}

/// A task that someone was given, for the notifications of their phone.
#[derive(PartialEq, Serialize, sqlx::FromRow)]
pub struct Notice {
    pub task_id: Uuid,
    server_id: Uuid,
    server_name: String,
    channel_id: Uuid,
    channel_name: String,
    given_by_name: String,
    title: String,
}

/// What someone was given in the last day and has not seen, where they want to be notified
/// and in channels that they can see at this moment. The newest is first.
pub async fn notices(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<Notice>> {
    let mut notices: Vec<Notice> = sqlx::query_as(
        "SELECT t.id AS task_id, t.server_id, s.name AS server_name, t.channel_id,
             c.name AS channel_name, coalesce(g.display_name, 'Deleted account') AS given_by_name,
             t.title
         FROM tasks t JOIN servers s ON s.id = t.server_id JOIN channels c ON c.id = t.channel_id
         JOIN members m ON m.server_id = t.server_id AND m.user_id = t.assigned_to
         JOIN users u ON u.id = t.assigned_to AND NOT u.do_not_disturb
         LEFT JOIN channel_notify n ON n.user_id = t.assigned_to AND n.channel_id = t.channel_id
         LEFT JOIN users g ON g.id = t.given_by
         WHERE t.assigned_to = $1 AND t.done_at IS NULL AND t.given_at > now() - interval '1 day'
             AND coalesce(n.level, m.notify) <> 'nothing'
             AND NOT m.notify_muted AND n.muted IS NOT TRUE
             AND NOT EXISTS (SELECT FROM whisper_blocks b
                 WHERE (b.user_id, b.blocked_id) = (t.assigned_to, t.given_by))
         ORDER BY t.given_at DESC, t.id",
    )
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    let places: Vec<_> = notices.iter().map(|n| (n.server_id, n.channel_id)).collect();
    let mut visible = which_visible(db, user_id, &places).await?.into_iter();
    notices.retain(|_| visible.next() == Some(true));
    notices.truncate(MOST_NOTICES);
    Ok(notices)
}

/// Whether someone can see each of these channels, given with their servers.
pub async fn which_visible(
    db: &mut PgConnection,
    user_id: Uuid,
    places: &[(Uuid, Uuid)],
) -> Result<Vec<bool>> {
    let mut servers: HashMap<Uuid, Option<Access>> = HashMap::new();
    for &(server_id, _) in places {
        if let Entry::Vacant(unknown) = servers.entry(server_id) {
            unknown.insert(Access::find(db, server_id, user_id).await?);
        }
    }
    let can_view = |(server_id, channel_id): &(Uuid, Uuid)| {
        servers[server_id].as_ref().is_some_and(|access| access.can_view(*channel_id))
    };
    Ok(places.iter().map(can_view).collect())
}

async fn by_id(db: &mut PgConnection, id: Uuid, viewer: Uuid) -> Result<Task> {
    let task = sqlx::query_as(select_tasks!("WHERE t.id = $2"));
    Ok(task.bind(viewer).bind(id).fetch_one(db).await?)
}

/// Tells someone that they were given a task, unless they blocked whoever gave it.
async fn tell_given(db: &mut PgConnection, person: Uuid, by: Uuid, news: Personal) -> Result<()> {
    let is_blocked: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM whisper_blocks WHERE user_id = $1 AND blocked_id = $2)",
    )
    .bind(person)
    .bind(by)
    .fetch_one(&mut *db)
    .await?;
    if is_blocked {
        return Ok(());
    }
    events::tell_person(db, person, news).await
}

/// Adds to the history of a task.
async fn remember(
    db: &mut PgConnection,
    task_id: Uuid,
    by: Uuid,
    what: &str,
    person: Option<Uuid>,
) -> Result<()> {
    sqlx::query(
        "INSERT INTO task_changes (task_id, what, changed_by, person_id) VALUES ($1, $2, $3, $4)",
    )
    .bind(task_id)
    .bind(what)
    .bind(by)
    .bind(person)
    .execute(&mut *db)
    .await?;
    sqlx::query(
        "DELETE FROM task_changes WHERE task_id = $1 AND id <= (
             SELECT id FROM task_changes WHERE task_id = $1 ORDER BY id DESC OFFSET $2 LIMIT 1)",
    )
    .bind(task_id)
    .bind(CHANGES_PER_TASK)
    .execute(db)
    .await?;
    Ok(())
}

/// Checks that one more task can be open. The server has to be locked.
async fn require_room(db: &mut PgConnection, channel_id: Uuid) -> Result<()> {
    let open: i64 =
        sqlx::query_scalar("SELECT count(*) FROM tasks WHERE channel_id = $1 AND done_at IS NULL")
            .bind(channel_id)
            .fetch_one(db)
            .await?;
    if open >= OPEN_PER_CHANNEL {
        return Err(Error::Conflict(
            "This channel has 200 open tasks, which is the most. Finish one first.",
        ));
    }
    Ok(())
}

/// Nobody can be given a task in a channel that they can't see. The server has to be locked.
async fn require_can_see(
    db: &mut PgConnection,
    access: &Access,
    channel_id: Uuid,
    person: Uuid,
) -> Result<()> {
    let theirs = Access::find(db, access.server_id, person).await?;
    if theirs.is_some_and(|theirs| theirs.can_view(channel_id)) {
        Ok(())
    } else {
        Err(Error::Conflict("They can't see this channel."))
    }
}

/// The text of a message, the names of its files and the answers of its poll. `None` if it is
/// deleted or elsewhere, or if no person wrote it: what an AI said is never copied, as it has to
/// go with what it was given.
pub async fn words_of(
    db: &mut PgConnection,
    message_id: Uuid,
    channel_id: Uuid,
) -> Result<Option<Vec<String>>> {
    Ok(sqlx::query_scalar(
        "SELECT ARRAY[m.body] || ARRAY(SELECT name FROM files WHERE message_id = m.id)
             || ARRAY(SELECT text FROM poll_answers WHERE message_id = m.id)
         FROM messages m WHERE m.id = $1 AND m.channel_id = $2 AND m.deleted_at IS NULL
             AND m.kind = 'message'",
    )
    .bind(message_id)
    .bind(channel_id)
    .fetch_optional(db)
    .await?)
}

/// Whether a title repeats part of a message, no matter how that is spaced or written. The
/// app only suggests a title, so nobody has to say what they left of it.
pub fn shares_text(title: &str, message: &str) -> bool {
    // The app suggests it with "[Spoiler]" in place of what the message hides.
    shares_letters(title, message)
        || title.contains(spoilers::HIDDEN) && shares_letters(title, &spoilers::hide(message))
}

fn shares_letters(title: &str, message: &str) -> bool {
    let bare = |text: &str| -> Vec<char> {
        let kept = text.chars().filter(|c| !c.is_whitespace() && !c.is_ascii_punctuation());
        kept.flat_map(char::to_lowercase).collect()
    };
    let (title, message) = (bare(title), bare(message));
    let length = COPIED_LETTERS.min(title.len()).min(message.len());
    if length == 0 {
        return false;
    }
    let message: String = message.into_iter().collect();
    title.windows(length).any(|part| message.contains(&part.iter().collect::<String>()))
}

/// Reads a day such as 2026-12-31.
pub fn day(value: &str) -> Result<Date> {
    let bytes = value.as_bytes();
    let has_shape = bytes.len() == 10 && bytes[4] == b'-' && bytes[7] == b'-';
    match Date::parse(value, &Iso8601::DATE) {
        Ok(day) if has_shape && day.year() >= 2000 => Ok(day),
        _ => invalid("Write the day like 2026-12-31."),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_title_with_words_from_the_message_is_a_copy() {
        let message = "Hey <@id>, the back door of the Base doesn't open!";
        for copied in [
            "The back door",
            "Fix: BACK  DOOR of the base",
            "Look into “door of the base” again",
            message,
        ] {
            assert!(shares_text(copied, message), "{copied}");
        }
        for own in ["Repair the hinges", "Ask Bob", "!!!"] {
            assert!(!shares_text(own, message), "{own}");
        }
        // A short message as a whole, and one without spaces between words.
        assert!(shares_text("Buy the milk", "milk?"));
        assert!(shares_text("ドアを直す", "ドアを直す必要がある"));
        assert!(!shares_text("anything", ""));
        // Without what the message hides.
        let hides = "It ||was|| the ||old|| butler";
        assert!(shares_text("It [Spoiler] the [Spoiler] butler", hides));
        assert!(!shares_text("Tell nobody a spoiler", hides));
        assert!(!shares_text("anything", " ... "));
    }

    #[test]
    fn days_have_one_form() {
        assert_eq!(day("2028-02-29").unwrap().to_string(), "2028-02-29");
        for bad in ["2027-02-29", "20270228", "2027-W01-1", "27-02-28", "0001-01-01", "", "é"] {
            assert!(day(bad).is_err(), "{bad}");
        }
    }
}
