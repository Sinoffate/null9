//! Messages with something that a channel wants to finish together by a day: one number that
//! everyone adds to, or a goal that each person reaches alone.
//!
//! People say by themselves how far they are, and nobody can say it for them. Nothing here tells
//! who has said nothing or who added how much to a number, and nobody is reminded. When a goal
//! is over, the server writes one message with what the group reached, which names nobody.

use std::{collections::HashMap, sync::Arc};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgPool, postgres::PgQueryResult, types::JsonValue};
use time::{Duration, OffsetDateTime};
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    log::Entry,
    messages::{self, Message},
    overrides::Place,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

const TITLE_CHARS: usize = 100;
/// Those of one channel that are not over.
const MOST: i64 = 3;
const HIGHEST: i32 = 999_999;
/// A goal is small and over soon.
const FURTHEST: Duration = Duration::days(31);
/// How long it stays known who said what after the last day. `events::clean_up_once` says the
/// same.
const KEPT: Duration = Duration::days(7);
/// How many people a message names. `show` names all of them.
const PEOPLE_SHOWN: i32 = 10;
/// The most that `list` returns, with those that were over in the last days.
const LISTED: i64 = 20;
/// How often to look for goals whose last day is over.
const EVERY: std::time::Duration = std::time::Duration::from_secs(5);

const OVER: Error = Error::Conflict("That goal is over.");
const GOAL_CHANGED: Error = Error::Refused(
    StatusCode::CONFLICT,
    "goal_changed",
    "This goal was just changed. Look at it again.",
);
const SET_AGAIN: Error =
    Error::Refused(StatusCode::CONFLICT, "goal_set_again", "Someone already set that goal again.");

#[derive(Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
enum Progress {
    OnTheWay,
    Done,
}

impl Progress {
    fn of(is_done: bool) -> Self {
        if is_done { Self::Done } else { Self::OnTheWay }
    }
}

#[derive(Clone, Serialize)]
pub struct Goal {
    /// The body of the message as it was written.
    title: String,
    #[serde(with = "time::serde::rfc3339")]
    ends_at: OffsetDateTime,
    is_over: bool,
    /// Null for a goal that each person reaches alone.
    target: Option<i32>,
    /// How far everyone together is, for a goal with a target.
    number: Option<i32>,
    /// Send it along with a change.
    version: i32,
    /// How many people said so.
    done: usize,
    on_the_way: usize,
    /// Those who said how far they are. Whoever did so first comes first.
    people: Vec<Person>,
    /// What the person who gets this said. See `Goal::seen_by`.
    mine: Option<Progress>,
    /// How much of the number this person added. Null for a goal without one.
    my_part: Option<i32>,
    people_deleted: bool,
    changed: Option<Change>,
    /// The number, or how many people were done, once the server wrote its message about it.
    reached: Option<i32>,
    /// The message in which the same goal was set again.
    next: Option<Uuid>,
    /// Everyone who said something or added to the number.
    #[serde(skip)]
    said: Arc<[Own]>,
}

/// What one person said or added. Nobody else gets a `part`.
struct Own {
    user_id: Uuid,
    is_done: Option<bool>,
    part: Option<i32>,
}

/// The last change of a goal.
#[derive(Clone, Serialize)]
struct Change {
    /// The nil id if they deleted their account.
    by: Uuid,
    by_name: String,
    #[serde(with = "time::serde::rfc3339")]
    at: OffsetDateTime,
    /// Null if that change was about something else.
    old_target: Option<i32>,
    #[serde(with = "time::serde::rfc3339::option")]
    old_ends_at: Option<OffsetDateTime>,
}

#[derive(Clone, Serialize)]
struct Person {
    user_id: Uuid,
    name: String,
    state: Progress,
}

/// What the server wrote when a goal was over, as it is stored and sent.
#[derive(Clone, Serialize, Deserialize)]
pub struct Outcome {
    /// The message with the goal.
    goal_id: Uuid,
    title: String,
    target: Option<i32>,
    reached: i32,
}

impl Goal {
    /// Sets `mine` and `my_part` for one person, without the database. See `reactions::seen_by`.
    pub fn seen_by(&mut self, viewer: Uuid) {
        let own = self.said.iter().find(|own| own.user_id == viewer);
        self.mine = own.and_then(|own| own.is_done).map(Progress::of);
        self.my_part = self.number.map(|_| own.and_then(|own| own.part).unwrap_or(0));
    }

    /// Everything that whoever set it wrote.
    pub fn written(&self) -> String {
        self.title.clone()
    }

    /// What an app without this feature shows, because it only knows the text of a message.
    fn as_text(&self) -> String {
        let at = self.ends_at;
        let (day, month, year) = (at.day(), at.month(), at.year());
        let until = format!("until {day} {month} {year}, {:02}:{:02} UTC", at.hour(), at.minute());
        let how = match self.number.zip(self.target) {
            Some((number, target)) => format!("All of us together, {number} of {target}"),
            None => "Each of us alone".into(),
        };
        let update = if self.is_over { "" } else { " Update Null9 to join in." };
        format!("Goal: {}\n\n{how}, {until}.{update}", self.title)
    }
}

impl Outcome {
    fn as_text(&self) -> String {
        // Only the goal itself mentions people.
        let text = format!("The goal is over: {}", self.title.replace("<@", "< @"));
        let result = match (self.target, self.reached) {
            // Nobody has to read that nobody did it.
            (_, 0) => return text,
            (Some(target), number) if number >= target => {
                format!("You reached it together: {number}.")
            }
            (Some(_), number) => format!("Together you got to {number}."),
            (None, 1) => "1 person did it.".into(),
            (None, people) => format!("{people} people did it."),
        };
        format!("{text}\n\n{result}")
    }
}

/// A goal as an app sends it. What to finish is the body of the message.
#[derive(Deserialize)]
pub struct Create {
    /// The end of the last day, where whoever sets it is.
    #[serde(with = "time::serde::rfc3339")]
    ends_at: OffsetDateTime,
    /// Left out for a goal that each person reaches alone.
    target: Option<i32>,
    /// The message with the goal that this one goes on with.
    again_of: Option<Uuid>,
}

/// A goal that keeps to the rules.
pub struct New {
    pub title: String,
    ends_at: OffsetDateTime,
    target: Option<i32>,
    again_of: Option<Uuid>,
}

impl Create {
    pub fn check(self, title: &str, now: OffsetDateTime) -> Result<New> {
        Ok(New {
            title: title_of(title)?,
            ends_at: last_day(self.ends_at, now)?,
            target: self.target.map(target_of).transpose()?,
            again_of: self.again_of,
        })
    }
}

fn title_of(title: &str) -> Result<String> {
    text::name("The goal", title, TITLE_CHARS)
}

fn target_of(target: i32) -> Result<i32> {
    if (1..=HIGHEST).contains(&target) {
        Ok(target)
    } else {
        invalid("The target is a number from 1 to 999,999.")
    }
}

fn last_day(at: OffsetDateTime, now: OffsetDateTime) -> Result<OffsetDateTime> {
    if now < at && at <= now + FURTHEST {
        // The database is less exact, and would then take the same time for another one.
        Ok(at.replace_nanosecond(0).unwrap_or(at))
    } else {
        invalid("The last day has to be to come, and within 31 days.")
    }
}

impl New {
    /// Adds the goal to a new message. The server has to be locked.
    pub async fn add(
        &self,
        db: &mut PgConnection,
        server_id: Uuid,
        channel_id: Uuid,
        message_id: Uuid,
    ) -> Result<()> {
        let running: i64 = sqlx::query_scalar(
            "SELECT count(*) FROM goals g JOIN messages m ON m.id = g.message_id
             WHERE m.channel_id = $1 AND g.reached IS NULL AND g.ends_at > clock_timestamp()",
        )
        .bind(channel_id)
        .fetch_one(&mut *db)
        .await?;
        if running >= MOST {
            return Err(Error::Conflict("This channel has 3 goals, which is the most at once."));
        }
        sqlx::query(
            "INSERT INTO goals (message_id, target, number, ends_at)
             VALUES ($1, $2, CASE WHEN $2 IS NULL THEN NULL ELSE 0 END, $3)",
        )
        .bind(message_id)
        .bind(self.target)
        .bind(self.ends_at)
        .execute(&mut *db)
        .await?;
        if let Some(old) = self.again_of {
            go_on(db, server_id, channel_id, old, message_id).await?;
        }
        Ok(())
    }
}

/// Ties a goal to the one before it, which has to be over, so that two people who press at once
/// don't both set it again.
async fn go_on(
    db: &mut PgConnection,
    server_id: Uuid,
    channel_id: Uuid,
    old: Uuid,
    new: Uuid,
) -> Result<()> {
    let found: Option<(bool, bool)> = sqlx::query_as(
        "SELECT g.reached IS NOT NULL OR g.ends_at <= clock_timestamp(), g.next_id IS NOT NULL
         FROM goals g JOIN messages m ON m.id = g.message_id
         WHERE g.message_id = $1 AND m.channel_id = $2",
    )
    .bind(old)
    .bind(channel_id)
    .fetch_optional(&mut *db)
    .await?;
    match found {
        None => return invalid("There is no such goal in this channel."),
        Some((_, true)) => return Err(SET_AGAIN),
        Some((false, _)) => return Err(Error::Conflict("That goal is not over yet.")),
        Some((true, false)) => {}
    }
    sqlx::query("UPDATE goals SET next_id = $2 WHERE message_id = $1")
        .bind(old)
        .bind(new)
        .execute(&mut *db)
        .await?;
    events::emit(db, server_id, Event::MessageUpdated { channel: channel_id, message: old })
        .await?;
    Ok(())
}

#[derive(Serialize)]
pub struct Goals {
    /// Those that run first, and the next to end before the others. Then those that were over in
    /// the last days, the newest first.
    goals: Vec<Message>,
}

pub async fn list(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<Json<Goals>> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let ids: Vec<Uuid> = sqlx::query_scalar(
        "SELECT g.message_id FROM goals g JOIN messages m ON m.id = g.message_id
         WHERE m.channel_id = $1 AND g.ends_at > $2
         ORDER BY g.reached IS NOT NULL, CASE WHEN g.reached IS NULL THEN g.ends_at END,
             g.ends_at DESC, g.message_id
         LIMIT $3",
    )
    .bind(channel_id)
    .bind(OffsetDateTime::now_utc() - KEPT)
    .bind(LISTED)
    .fetch_all(&mut *db)
    .await?;
    let mut goals = messages::by_ids(&mut db, &ids, Some(caller.user_id)).await?;
    goals.sort_by_key(|message| ids.iter().position(|id| *id == message.id));
    Ok(Json(Goals { goals }))
}

/// The goal of a message, with everyone who said how far they are.
pub async fn show(app: State, caller: Caller, Path(message_id): Path<Uuid>) -> Result<Json<Goal>> {
    let mut db = app.db.acquire().await?;
    let message = messages::find_visible(&mut db, message_id, caller.user_id).await?.0;
    let title = message.goal.ok_or(Error::NotFound)?.title;
    let mut found = load(&mut db, &[message_id], i32::MAX).await?;
    let mut goal = found.remove(&message_id).ok_or(Error::NotFound)?;
    goal.title = title;
    goal.seen_by(caller.user_id);
    Ok(Json(goal))
}

/// Finds a goal and holds everything still.
async fn lock(
    db: &mut PgConnection,
    message_id: Uuid,
    user_id: Uuid,
) -> Result<(Message, Goal, Access)> {
    messages::lock_message(db, message_id, user_id).await?;
    // Read again now that nothing can change.
    let (mut message, access) = messages::find_visible(db, message_id, user_id).await?;
    let goal = message.goal.take().ok_or(Error::NotFound)?;
    Ok((message, goal, access))
}

/// Tells everyone, and answers with the message as it is now.
async fn tell(db: &mut PgConnection, access: &Access, message: &Message) -> Result<Json<Message>> {
    let event = Event::MessageUpdated { channel: message.channel_id, message: message.id };
    events::emit(db, access.server_id, event).await?;
    messages::by_id(db, message.id, access.user_id).await.map(Json)
}

#[derive(Deserialize)]
pub struct Said {
    /// Null takes back what the caller said, or all that they added to the number.
    state: Option<Progress>,
    /// The one that the person was looking at. Only taking back needs none.
    version: Option<i32>,
}

/// Says how far the caller is with a goal that each person reaches alone.
pub async fn say(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Said>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (message, goal, access) = lock(&mut tx, message_id, caller.user_id).await?;
    let changed = if let Some(state) = body.state {
        access.require_in(message.channel_id, Permissions::SEND_MESSAGES)?;
        if goal.target.is_some() {
            return invalid("Everyone adds to this goal together.");
        }
        if goal.is_over {
            return Err(OVER);
        }
        // They may have pressed while other words stood there.
        if body.version != Some(goal.version) {
            return Err(GOAL_CHANGED);
        }
        sqlx::query(
            "INSERT INTO goal_people (message_id, server_id, user_id, is_done)
             VALUES ($1, $2, $3, $4)
             ON CONFLICT (message_id, user_id) DO UPDATE SET is_done = excluded.is_done
                 WHERE goal_people.is_done <> excluded.is_done",
        )
        .bind(message_id)
        .bind(access.server_id)
        .bind(caller.user_id)
        .bind(state == Progress::Done)
        .execute(&mut *tx)
        .await?
    } else {
        // What was reached stays once the goal is over.
        if let Some(part) = goal.my_part.filter(|_| !goal.is_over) {
            sqlx::query("UPDATE goals SET number = number - $2 WHERE message_id = $1")
                .bind(message_id)
                .bind(part)
                .execute(&mut *tx)
                .await?;
        }
        forget(&mut tx, message_id, caller.user_id).await?
    };
    let now = if changed.rows_affected() > 0 {
        tell(&mut tx, &access, &message).await?
    } else {
        Json(messages::by_id(&mut tx, message_id, caller.user_id).await?)
    };
    tx.commit().await?;
    Ok(now)
}

/// Returns how many rows went: one, or none for someone who said and added nothing.
async fn forget(db: &mut PgConnection, message_id: Uuid, user_id: Uuid) -> Result<PgQueryResult> {
    let gone = sqlx::query("DELETE FROM goal_people WHERE message_id = $1 AND user_id = $2")
        .bind(message_id)
        .bind(user_id)
        .execute(db)
        .await?;
    Ok(gone)
}

/// Never the new number, so that two people who press at once both count.
#[derive(Deserialize)]
pub struct Count {
    by: i32,
}

/// Adds to the number of a goal with a target, or takes off what the caller added before.
pub async fn count(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Count>,
) -> Result<Json<Message>> {
    app.limits.count(caller.user_id)?;
    if body.by == 0 || !(-HIGHEST..=HIGHEST).contains(&body.by) {
        return invalid("Add or take off a number from 1 to 999,999.");
    }
    let mut tx = app.db.begin().await?;
    let (message, goal, access) = lock(&mut tx, message_id, caller.user_id).await?;
    access.require_in(message.channel_id, Permissions::SEND_MESSAGES)?;
    let Some((number, part)) = goal.number.zip(goal.my_part) else {
        return invalid("Each person reaches this goal alone.");
    };
    if goal.is_over {
        return Err(OVER);
    }
    let (number, part) = (number + body.by, part + body.by);
    if part < 0 {
        return Err(Error::Conflict("You can only take off what you added yourself."));
    }
    if number > HIGHEST {
        return Err(Error::Conflict("The number stops at 999,999."));
    }
    sqlx::query("UPDATE goals SET number = $2 WHERE message_id = $1")
        .bind(message_id)
        .bind(number)
        .execute(&mut *tx)
        .await?;
    if part == 0 {
        forget(&mut tx, message_id, caller.user_id).await?;
    } else {
        sqlx::query(
            "INSERT INTO goal_people (message_id, server_id, user_id, part)
             VALUES ($1, $2, $3, $4)
             ON CONFLICT (message_id, user_id) DO UPDATE SET part = excluded.part",
        )
        .bind(message_id)
        .bind(access.server_id)
        .bind(caller.user_id)
        .bind(part)
        .execute(&mut *tx)
        .await?;
    }
    let now = tell(&mut tx, &access, &message).await?;
    tx.commit().await?;
    Ok(now)
}

/// Only what should be different.
#[derive(Deserialize)]
pub struct Update {
    /// The one that the person was looking at.
    version: i32,
    title: Option<String>,
    target: Option<i32>,
    #[serde(default, with = "time::serde::rfc3339::option")]
    ends_at: Option<OffsetDateTime>,
}

/// Other words also take away who is on the way or done, because people said so about the old
/// ones. What they added to a number stays.
pub async fn update(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Update>,
) -> Result<Json<Message>> {
    app.limits.message(caller.user_id)?;
    let title = body.title.as_deref().map(title_of).transpose()?;
    let target = body.target.map(target_of).transpose()?;
    let mut tx = app.db.begin().await?;
    let (message, goal, access) = lock(&mut tx, message_id, caller.user_id).await?;
    let is_own = message.author_id == caller.user_id;
    access.require_in(
        message.channel_id,
        if is_own { Permissions::SEND_MESSAGES } else { Permissions::MANAGE_MESSAGES },
    )?;
    let title = title.filter(|title| *title != goal.title);
    if title.is_some() && !is_own {
        return Err(Error::Forbidden("Only whoever set a goal can change what it says."));
    }
    if goal.is_over {
        return Err(OVER);
    }
    if body.version != goal.version {
        return Err(GOAL_CHANGED);
    }
    if target.is_some() && goal.target.is_none() {
        return invalid("Each person reaches this goal alone.");
    }
    let target = target.or(goal.target);
    let ends_at = match body.ends_at {
        Some(at) if at != goal.ends_at => last_day(at, OffsetDateTime::now_utc())?,
        _ => goal.ends_at,
    };
    if title.is_none() && target == goal.target && ends_at == goal.ends_at {
        return Ok(Json(messages::by_id(&mut tx, message_id, caller.user_id).await?));
    }
    sqlx::query(
        "UPDATE goals SET target = $2, ends_at = $3, version = version + 1, changed_by = $4,
             changed_at = clock_timestamp(), old_target = nullif(target, $2),
             old_ends_at = nullif(ends_at, $3)
         WHERE message_id = $1",
    )
    .bind(message_id)
    .bind(target)
    .bind(ends_at)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    if let Some(title) = title {
        sqlx::query("DELETE FROM goal_people WHERE message_id = $1 AND part IS NULL")
            .bind(message_id)
            .execute(&mut *tx)
            .await?;
        messages::set_body(&mut tx, access.server_id, &message, &title).await?;
    }
    note(&mut tx, "goal_changed", &access, &message).await?;
    let now = tell(&mut tx, &access, &message).await?;
    tx.commit().await?;
    Ok(now)
}

/// Ends a goal before its last day. The server then writes what was reached at once.
pub async fn end(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (message, goal, access) = lock(&mut tx, message_id, caller.user_id).await?;
    if message.author_id != caller.user_id {
        access.require_in(message.channel_id, Permissions::MANAGE_MESSAGES)?;
    }
    if goal.is_over {
        return Err(OVER);
    }
    finish(&mut tx, access.server_id, message_id, true).await?;
    note(&mut tx, "goal_ended", &access, &message).await?;
    let now = messages::by_id(&mut tx, message_id, caller.user_id).await?;
    tx.commit().await?;
    Ok(Json(now))
}

/// Puts a change to someone else's goal in the log, never with what it says.
async fn note(
    db: &mut PgConnection,
    action: &'static str,
    access: &Access,
    message: &Message,
) -> Result<()> {
    if message.author_id == access.user_id {
        return Ok(());
    }
    Entry::new(action)
        .person(message.author_id)
        .place(Place::Channel(message.channel_id))
        .detail("message_id", message.id)
        .add(db, access)
        .await
}

/// Writes what was reached for every goal whose last day is over, for ever.
pub async fn watch(app: App) {
    let mut often = tokio::time::interval(EVERY);
    loop {
        often.tick().await;
        if let Err(error) = finish_due(&app.db).await {
            tracing::warn!(?error, "could not look for goals that are over, trying again");
        }
    }
}

/// Harmless to repeat, or to run twice at once: each goal gets one message.
pub async fn finish_due(db: &PgPool) -> Result<()> {
    let due: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT g.message_id, c.server_id FROM goals g JOIN messages m ON m.id = g.message_id
         JOIN channels c ON c.id = m.channel_id
         WHERE g.reached IS NULL AND g.ends_at <= now() ORDER BY g.ends_at",
    )
    .fetch_all(db)
    .await?;
    for (message_id, server_id) in due {
        // One that keeps failing must not hold up the others.
        if let Err(error) = finish_one(db, server_id, message_id).await {
            tracing::warn!(%message_id, ?error, "could not finish a goal, trying again");
        }
    }
    Ok(())
}

async fn finish_one(db: &PgPool, server_id: Uuid, message_id: Uuid) -> Result<()> {
    let mut tx = db.begin().await?;
    match events::lock_server(&mut tx, server_id).await {
        // Deleted just now, with everything in it.
        Err(Error::NotFound) => return Ok(()),
        other => other?,
    }
    finish(&mut tx, server_id, message_id, false).await?;
    tx.commit().await?;
    Ok(())
}

/// Counts what was reached and writes the message about it, both in one transaction, so that it
/// comes once. Does nothing if that happened already, or if the goal is gone or, unless it ends
/// `early`, goes on. The server has to be locked.
async fn finish(
    db: &mut PgConnection,
    server_id: Uuid,
    message_id: Uuid,
    early: bool,
) -> Result<()> {
    type Row = (Uuid, Option<Uuid>, String, Option<JsonValue>, Option<i32>, i32);
    let found: Option<Row> = sqlx::query_as(
        "UPDATE goals g SET ends_at = least(g.ends_at, clock_timestamp()),
             reached = coalesce(g.number, (
                 SELECT count(*) FROM goal_people p WHERE p.message_id = g.message_id AND p.is_done))
         FROM messages m
         WHERE g.message_id = $1 AND m.id = g.message_id AND g.reached IS NULL
             AND ($2 OR g.ends_at <= clock_timestamp())
         RETURNING m.channel_id, m.author_id, m.body, m.emoji, g.target, g.reached",
    )
    .bind(message_id)
    .bind(early)
    .fetch_optional(&mut *db)
    .await?;
    let Some((channel, author_id, title, emoji, target, reached)) = found else { return Ok(()) };
    events::emit(db, server_id, Event::MessageUpdated { channel, message: message_id }).await?;
    let outcome = Outcome { goal_id: message_id, title, target, reached };
    let id = Uuid::now_v7();
    let seq = events::emit(db, server_id, Event::MessageCreated { channel, message: id }).await?;
    // From whoever set the goal, so that it goes with their account like the goal itself.
    sqlx::query(
        "INSERT INTO messages (id, channel_id, seq, author_id, body, emoji, nonce, goal_result)
         VALUES ($1, $2, $3, $4, $5, $6, $1, $7)",
    )
    .bind(id)
    .bind(channel)
    .bind(seq)
    .bind(author_id)
    .bind(outcome.as_text())
    .bind(emoji)
    .bind(sqlx::types::Json(outcome))
    .execute(db)
    .await?;
    Ok(())
}

/// Fails for a message with a goal, which has its own way to change it, and for what the server
/// wrote about one.
pub fn refuse_edit(message: &Message) -> Result<()> {
    if message.goal.is_some() {
        return Err(Error::Conflict("Change the goal itself instead. That may need an update."));
    }
    if message.goal_result.is_some() {
        return Err(Error::Forbidden("Nobody can change what was reached."));
    }
    Ok(())
}

/// Takes the goal away from a message, with what everyone said.
pub async fn remove(db: &mut PgConnection, message_id: Uuid) -> Result<()> {
    sqlx::query("DELETE FROM goals WHERE message_id = $1").bind(message_id).execute(db).await?;
    Ok(())
}

/// What it takes to bring a goal back after `remove`, without what people said and who changed
/// it. None for a message without a goal.
pub async fn put_away(db: &mut PgConnection, message_id: Uuid) -> Result<Option<JsonValue>> {
    let goal = sqlx::query_scalar(
        "SELECT to_jsonb(g) - ARRAY['changed_by', 'changed_at', 'old_target', 'old_ends_at']
         FROM goals g WHERE message_id = $1",
    );
    Ok(goal.bind(message_id).fetch_optional(db).await?)
}

/// Takes what `put_away` returned. If the last day passed meanwhile, the goal is over without a
/// message about it: what people said is gone, so that would be wrong.
pub async fn bring_back(db: &mut PgConnection, message_id: Uuid, goal: JsonValue) -> Result<()> {
    sqlx::query(
        "INSERT INTO goals (message_id, target, number, ends_at, version, reached, next_id)
         SELECT $1, g.target, g.number, g.ends_at, g.version,
             CASE WHEN g.ends_at <= now() THEN coalesce(g.reached, g.number, 0)
                 ELSE g.reached END,
             (SELECT message_id FROM goals WHERE message_id = g.next_id)
         FROM jsonb_populate_record(NULL::goals, $2) g",
    )
    .bind(message_id)
    .bind(goal)
    .execute(db)
    .await?;
    Ok(())
}

/// Adds the goals to the messages that have one, as `viewer` sees them. See `reactions::fill`
/// for None.
pub async fn fill(
    db: &mut PgConnection,
    messages: &mut [Message],
    viewer: Option<Uuid>,
) -> Result<()> {
    let ids: Vec<Uuid> = messages.iter().filter(|m| m.has_goal).map(|m| m.id).collect();
    if ids.is_empty() {
        return Ok(());
    }
    let mut found = load(db, &ids, PEOPLE_SHOWN).await?;
    for message in messages {
        let Some(mut goal) = found.remove(&message.id) else { continue };
        goal.title = std::mem::take(&mut message.body);
        message.body = goal.as_text();
        if let Some(viewer) = viewer {
            goal.seen_by(viewer);
        }
        message.goal = Some(goal);
    }
    Ok(())
}

#[derive(sqlx::FromRow)]
struct Stored {
    message_id: Uuid,
    target: Option<i32>,
    number: Option<i32>,
    ends_at: OffsetDateTime,
    version: i32,
    reached: Option<i32>,
    next_id: Option<Uuid>,
    changed_at: Option<OffsetDateTime>,
    changed_by: Uuid,
    changed_by_name: String,
    old_target: Option<i32>,
    old_ends_at: Option<OffsetDateTime>,
    user_ids: Vec<Uuid>,
    are_done: Vec<Option<bool>>,
    parts: Vec<Option<i32>>,
    names: Vec<String>,
}

/// Goals by the id of their message, still without the title.
async fn load(
    db: &mut PgConnection,
    message_ids: &[Uuid],
    people: i32,
) -> Result<HashMap<Uuid, Goal>> {
    let rows: Vec<Stored> = sqlx::query_as(
        "SELECT g.message_id, g.target, g.number, g.ends_at, g.version, g.reached, g.next_id,
             g.changed_at, g.old_target, g.old_ends_at,
             coalesce(g.changed_by, '00000000-0000-0000-0000-000000000000') AS changed_by,
             coalesce(c.display_name, 'Deleted account') AS changed_by_name,
             p.user_ids, p.are_done, p.parts, p.names
         FROM goals g LEFT JOIN users c ON c.id = g.changed_by
         CROSS JOIN LATERAL (
             SELECT coalesce(array_agg(u.id ORDER BY p.said_at, u.id), '{}') AS user_ids,
                 coalesce(array_agg(p.is_done ORDER BY p.said_at, u.id), '{}') AS are_done,
                 coalesce(array_agg(p.part ORDER BY p.said_at, u.id), '{}') AS parts,
                 coalesce((array_agg(u.display_name ORDER BY p.said_at, u.id))[1:$2], '{}')
                     AS names
             FROM goal_people p JOIN users u ON u.id = p.user_id
             WHERE p.message_id = g.message_id) p
         WHERE g.message_id = ANY($1)",
    )
    .bind(message_ids)
    .bind(people)
    .fetch_all(db)
    .await?;
    let now = OffsetDateTime::now_utc();
    Ok(rows.into_iter().map(|row| (row.message_id, row.shown(now))).collect())
}

impl Stored {
    fn shown(mut self, now: OffsetDateTime) -> Goal {
        let people_deleted = self.ends_at + KEPT <= now;
        if people_deleted {
            // The clean-up is only about to come.
            self.user_ids.clear();
        }
        let said = self.user_ids.into_iter().zip(self.are_done).zip(self.parts);
        let said: Vec<Own> =
            said.map(|((user_id, is_done), part)| Own { user_id, is_done, part }).collect();
        let count = |state| said.iter().filter(|own| own.is_done == Some(state)).count();
        // As many as there are names. Never those who added to a number.
        let people = said.iter().zip(self.names).filter_map(|(own, name)| {
            Some(Person { user_id: own.user_id, name, state: Progress::of(own.is_done?) })
        });
        let changed = self.changed_at.filter(|_| !people_deleted).map(|at| Change {
            by: self.changed_by,
            by_name: self.changed_by_name,
            at,
            old_target: self.old_target,
            old_ends_at: self.old_ends_at,
        });
        Goal {
            title: String::new(),
            ends_at: self.ends_at,
            is_over: self.reached.is_some() || self.ends_at <= now,
            target: self.target,
            number: self.number,
            version: self.version,
            done: count(true),
            on_the_way: count(false),
            people: people.collect(),
            mine: None,
            my_part: None,
            people_deleted,
            changed,
            reached: self.reached,
            next: self.next_id,
            said: said.into(),
        }
    }
}
