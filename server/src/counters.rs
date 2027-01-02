//! Numbers that people in a channel count together, such as deaths or wins.
//!
//! The database holds a name, a number and who changed it last. What taking back the last
//! change needs stays in memory, so that nothing here is a history of who did what.

use std::{
    collections::HashMap,
    sync::{Arc, Mutex, MutexGuard},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use tokio::sync::broadcast::error::RecvError;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event, Wake},
    extract::{Json, Path},
    log::Entry,
    messages::{self, Message},
    overrides::Place,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

const COUNTERS_PER_CHANNEL: i64 = 20;
const NAME_CHARS: usize = 40;
const HIGHEST: i32 = 999_999;
/// How many changes can be remembered. Far more than are of use to anyone.
const MOST_UNDOS: usize = 10_000;

#[derive(Clone, Debug, Serialize, sqlx::FromRow)]
pub struct Counter {
    id: Uuid,
    name: String,
    number: i32,
    /// Empty if they deleted their account.
    changed_by: Option<Uuid>,
    changed_by_name: Option<String>,
    /// Whether the person in `changed_by` can take that change back.
    #[sqlx(skip)]
    can_undo: bool,
}

#[derive(Serialize)]
pub struct Counters {
    /// In the order in which they were added.
    counters: Vec<Counter>,
}

/// All counters of a channel, for live connections.
#[derive(Clone, Debug)]
pub struct News {
    pub server_id: Uuid,
    pub channel_id: Uuid,
    pub counters: Arc<Vec<Counter>>,
}

#[derive(Deserialize)]
pub struct Create {
    name: String,
    #[serde(default)]
    number: i32,
}

#[derive(Deserialize)]
pub struct Update {
    name: Option<String>,
    number: Option<i32>,
}

/// Never a number, so that two people who press at once both count.
#[derive(Clone, Copy, Deserialize)]
#[serde(rename_all = "snake_case")]
enum Step {
    More,
    Less,
    Undo,
}

#[derive(Deserialize)]
pub struct Count {
    step: Step,
}

/// Where apps draw a counter over the picture of a stream.
#[derive(Clone, Copy, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
enum Corner {
    TopLeft,
    TopRight,
    BottomLeft,
    BottomRight,
}

#[derive(Clone, Copy, Serialize, Deserialize)]
pub struct OnStream {
    counter_id: Uuid,
    corner: Corner,
}

/// What the database has about one.
#[derive(Clone, PartialEq, sqlx::FromRow)]
struct Stored {
    channel_id: Uuid,
    name: String,
    number: i32,
    changed_by: Option<Uuid>,
}

/// The last change of a counter.
struct Change {
    by: Uuid,
    /// The number that it led to.
    to: i32,
    /// Empty if the counter was added.
    from: Option<Stored>,
}

/// The last change of each counter, by its id. A restart forgets them.
///
/// They are saved while the server's row is locked and before the change is committed, so they
/// are in the same order as in the database. Should the commit fail, the change does not fit
/// the counter, and nobody can take it back.
#[derive(Default)]
pub struct Undos(Mutex<HashMap<Uuid, Change>>);

impl Undos {
    fn all(&self) -> MutexGuard<'_, HashMap<Uuid, Change>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn remember(&self, id: Uuid, change: Change) {
        let mut all = self.all();
        if all.len() >= MOST_UNDOS {
            all.clear();
        }
        all.insert(id, change);
    }

    fn forget(&self, id: Uuid) {
        self.all().remove(&id);
    }

    fn fits(&self, id: Uuid, number: i32, changed_by: Option<Uuid>) -> bool {
        self.all().get(&id).is_some_and(|c| c.to == number && Some(c.by) == changed_by)
    }

    /// Takes out the last change, if it is by this person.
    fn take(&self, id: Uuid, now: &Stored, user_id: Uuid) -> Option<Change> {
        if now.changed_by != Some(user_id) || !self.fits(id, now.number, now.changed_by) {
            return None;
        }
        self.all().remove(&id)
    }
}

pub async fn list(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Counters>> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    Ok(Json(Counters { counters: of_channel(&app, &mut db, channel_id).await? }))
}

pub async fn create(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Counter>)> {
    app.limits.count(caller.user_id)?;
    let name = name(&body.name)?;
    let number = number(body.number)?;
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM counters WHERE channel_id = $1")
        .bind(channel_id)
        .fetch_one(&mut *tx)
        .await?;
    if count >= COUNTERS_PER_CHANNEL {
        return Err(Error::Conflict("This channel has 20 counters, which is the most."));
    }
    let id = Uuid::now_v7();
    sqlx::query(
        "INSERT INTO counters (id, channel_id, name, number, changed_by)
         VALUES ($1, $2, $3, $4, $5)",
    )
    .bind(id)
    .bind(channel_id)
    .bind(name)
    .bind(number)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    app.undos.remember(id, Change { by: caller.user_id, to: number, from: None });
    let counter = one(&app, &mut tx, channel_id, id).await?;
    events::counters_changed(&mut tx, access.server_id, channel_id).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(counter)))
}

/// Counts one up or down, or takes back the caller's own last change. Answers with the
/// counter, or with nothing if taking back the change removed it.
pub async fn count(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Count>,
) -> Result<Json<Option<Counter>>> {
    app.limits.count(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (old, access) = lock(&mut tx, id, caller.user_id).await?;
    access.require_in(old.channel_id, Permissions::SEND_MESSAGES)?;
    let channel_id = old.channel_id;
    let is_there = match body.step {
        Step::More if old.number >= HIGHEST => {
            return Err(Error::Conflict("A counter stops at 999,999."));
        }
        Step::Less if old.number <= 0 => return Err(Error::Conflict("A counter stops at 0.")),
        Step::More | Step::Less => {
            let by = if matches!(body.step, Step::More) { 1 } else { -1 };
            let new = Stored { number: old.number + by, ..old.clone() };
            change(&app, &mut tx, id, old, new, caller.user_id).await?;
            true
        }
        Step::Undo => {
            let last = app.undos.take(id, &old, caller.user_id);
            let last = last.ok_or(Error::Conflict("That can't be taken back any more."))?;
            match &last.from {
                Some(before) => save(&mut tx, id, before).await?,
                None => remove(&mut tx, id).await?,
            }
            last.from.is_some()
        }
    };
    let counter = if is_there { Some(one(&app, &mut tx, channel_id, id).await?) } else { None };
    events::counters_changed(&mut tx, access.server_id, channel_id).await?;
    tx.commit().await?;
    Ok(Json(counter))
}

/// Gives it another name or number, which counts as a change by the caller.
pub async fn update(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Update>,
) -> Result<Json<Counter>> {
    app.limits.count(caller.user_id)?;
    let name = body.name.as_deref().map(name).transpose()?;
    let number = body.number.map(number).transpose()?;
    let mut tx = app.db.begin().await?;
    let (old, access) = lock(&mut tx, id, caller.user_id).await?;
    let channel_id = old.channel_id;
    access.require_in(channel_id, Permissions::MANAGE_MESSAGES)?;
    access.require_open(channel_id)?;
    let new = Stored {
        name: name.unwrap_or_else(|| old.name.clone()),
        number: number.unwrap_or(old.number),
        ..old.clone()
    };
    if new != old {
        change(&app, &mut tx, id, old, new, caller.user_id).await?;
        log("counter_changed", channel_id).add(&mut tx, &access).await?;
        events::counters_changed(&mut tx, access.server_id, channel_id).await?;
    }
    let counter = one(&app, &mut tx, channel_id, id).await?;
    tx.commit().await?;
    Ok(Json(counter))
}

pub async fn delete(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    app.limits.count(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (old, access) = lock(&mut tx, id, caller.user_id).await?;
    access.require_in(old.channel_id, Permissions::MANAGE_MESSAGES)?;
    remove(&mut tx, id).await?;
    log("counter_removed", old.channel_id).add(&mut tx, &access).await?;
    events::counters_changed(&mut tx, access.server_id, old.channel_id).await?;
    tx.commit().await?;
    app.undos.forget(id);
    Ok(StatusCode::NO_CONTENT)
}

/// Shows a counter over the caller's running stream, in place of one before.
pub async fn show_on_stream(
    app: State,
    caller: Caller,
    Path(stream): Path<Uuid>,
    Json(body): Json<OnStream>,
) -> Result<Json<Message>> {
    app.limits.count(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (channel_id, access) = lock_stream(&mut tx, stream, caller.user_id).await?;
    // Everyone who can watch sees the counters of the stream's own channel anyway. One from
    // elsewhere could give away a channel that is closed to them.
    let is_here: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM counters WHERE id = $1 AND channel_id = $2)",
    )
    .bind(body.counter_id)
    .bind(channel_id)
    .fetch_one(&mut *tx)
    .await?;
    if !is_here {
        return invalid("That counter is not in the channel of the stream.");
    }
    sqlx::query(
        "INSERT INTO stream_counters (message_id, counter_id, corner) VALUES ($1, $2, $3)
         ON CONFLICT (message_id) DO UPDATE SET counter_id = $2, corner = $3",
    )
    .bind(stream)
    .bind(body.counter_id)
    .bind(body.corner)
    .execute(&mut *tx)
    .await?;
    let message = stream_changed(&mut tx, stream, channel_id, &access).await?;
    tx.commit().await?;
    Ok(Json(message))
}

pub async fn hide_on_stream(
    app: State,
    caller: Caller,
    Path(stream): Path<Uuid>,
) -> Result<Json<Message>> {
    app.limits.count(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (channel_id, access) = lock_stream(&mut tx, stream, caller.user_id).await?;
    take_off_stream(&mut tx, stream).await?;
    let message = stream_changed(&mut tx, stream, channel_id, &access).await?;
    tx.commit().await?;
    Ok(Json(message))
}

/// Call when a stream ends.
pub async fn take_off_stream(db: &mut PgConnection, stream: Uuid) -> Result<()> {
    let query = "DELETE FROM stream_counters WHERE message_id = $1";
    sqlx::query(query).bind(stream).execute(db).await?;
    Ok(())
}

/// For an account that is being deleted: nothing says any more what they changed last.
pub async fn forget_person(db: &mut PgConnection, user_id: Uuid) -> Result<()> {
    let mut places: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "UPDATE counters o SET changed_by = NULL FROM channels c
         WHERE o.changed_by = $1 AND c.id = o.channel_id RETURNING c.server_id, c.id",
    )
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    places.sort_unstable();
    places.dedup();
    for (server_id, channel_id) in places {
        events::counters_changed(db, server_id, channel_id).await?;
    }
    Ok(())
}

/// Passes changed counters on to live connections, for ever. One reader for all of them, so
/// that the newest numbers always arrive last.
pub async fn watch(app: App) {
    let mut wakes = app.wakes.subscribe();
    loop {
        let done = match wakes.recv().await {
            Ok(Wake::Counters(server_id, channel_id)) => {
                match pass_on(&app, server_id, channel_id).await {
                    // Such as a connection that was just lost. The next one is a new one.
                    Err(_) => pass_on(&app, server_id, channel_id).await,
                    done => done,
                }
            }
            Ok(_) => continue,
            Err(RecvError::Lagged(_)) => Err(Error::Internal("too many changes".into())),
            Err(RecvError::Closed) => return,
        };
        if let Err(error) = done {
            tracing::warn!(?error, "could not pass on counters");
            // Has every app load what it shows again.
            let _ = app.wakes.send(Wake::Missed);
        }
    }
}

async fn pass_on(app: &App, server_id: Uuid, channel_id: Uuid) -> Result<()> {
    let mut db = app.db.acquire().await?;
    let counters = Arc::new(of_channel(app, &mut db, channel_id).await?);
    // Fails only when nobody is connected.
    let _ = app.counters.send(News { server_id, channel_id, counters });
    Ok(())
}

async fn of_channel(app: &App, db: &mut PgConnection, channel_id: Uuid) -> Result<Vec<Counter>> {
    let mut counters: Vec<Counter> = sqlx::query_as(
        "SELECT o.id, o.name, o.number, u.id AS changed_by, u.display_name AS changed_by_name
         FROM counters o LEFT JOIN users u ON u.id = o.changed_by AND NOT u.being_deleted
         WHERE o.channel_id = $1 ORDER BY o.id",
    )
    .bind(channel_id)
    .fetch_all(db)
    .await?;
    for counter in &mut counters {
        counter.can_undo = app.undos.fits(counter.id, counter.number, counter.changed_by);
    }
    Ok(counters)
}

async fn one(app: &App, db: &mut PgConnection, channel_id: Uuid, id: Uuid) -> Result<Counter> {
    let all = of_channel(app, db, channel_id).await?;
    all.into_iter().find(|counter| counter.id == id).ok_or(Error::NotFound)
}

/// Finds a counter in a channel that the person can see, and keeps it from changing until the
/// transaction ends. See `access::lock_for_channel`.
async fn lock(db: &mut PgConnection, id: Uuid, user_id: Uuid) -> Result<(Stored, Access)> {
    let channel_id: Uuid = sqlx::query_scalar("SELECT channel_id FROM counters WHERE id = $1")
        .bind(id)
        .fetch_one(&mut *db)
        .await?;
    let access = access::lock_for_channel(db, channel_id, user_id).await?;
    // Read now that nobody else can count.
    let stored =
        sqlx::query_as("SELECT channel_id, name, number, changed_by FROM counters WHERE id = $1")
            .bind(id)
            .fetch_one(db)
            .await?;
    Ok((stored, access))
}

async fn change(
    app: &App,
    db: &mut PgConnection,
    id: Uuid,
    old: Stored,
    new: Stored,
    by: Uuid,
) -> Result<()> {
    save(db, id, &Stored { changed_by: Some(by), ..new.clone() }).await?;
    app.undos.remember(id, Change { by, to: new.number, from: Some(old) });
    Ok(())
}

/// Leaves out who changed it if they have deleted their account since.
async fn save(db: &mut PgConnection, id: Uuid, new: &Stored) -> Result<()> {
    sqlx::query(
        "UPDATE counters SET name = $2, number = $3,
             changed_by = (SELECT id FROM users WHERE id = $4 AND NOT being_deleted)
         WHERE id = $1",
    )
    .bind(id)
    .bind(&new.name)
    .bind(new.number)
    .bind(new.changed_by)
    .execute(db)
    .await?;
    Ok(())
}

async fn remove(db: &mut PgConnection, id: Uuid) -> Result<()> {
    sqlx::query("DELETE FROM counters WHERE id = $1").bind(id).execute(db).await?;
    Ok(())
}

/// Finds the channel of a running stream, for the person who streams.
async fn lock_stream(db: &mut PgConnection, id: Uuid, user_id: Uuid) -> Result<(Uuid, Access)> {
    let (stream, access) = messages::lock_message(db, id, user_id).await?;
    if !stream.is_stream {
        return Err(Error::NotFound);
    }
    if stream.author_id != user_id {
        return Err(Error::Forbidden("Only the person who streams can do that."));
    }
    // YouTube allows nothing in front of its player.
    if stream.video_from.is_some() {
        return Err(Error::Conflict("A video that people watch together shows no counter."));
    }
    // Read again now that nothing can change, because it may have just ended.
    let is_running: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM streams WHERE message_id = $1 AND ended_at IS NULL)",
    )
    .bind(id)
    .fetch_one(&mut *db)
    .await?;
    if !is_running {
        return Err(Error::Conflict("The stream has ended."));
    }
    Ok((stream.channel_id, access))
}

async fn stream_changed(
    db: &mut PgConnection,
    id: Uuid,
    channel: Uuid,
    access: &Access,
) -> Result<Message> {
    let event = Event::MessageUpdated { channel, message: id };
    events::emit(db, access.server_id, event).await?;
    messages::by_id(db, id, access.user_id).await
}

/// Without the name and the number, which the server keeps nowhere but in the counter.
fn log(action: &'static str, channel_id: Uuid) -> Entry {
    Entry::new(action).place(Place::Channel(channel_id))
}

fn name(value: &str) -> Result<String> {
    text::name("The name", value, NAME_CHARS)
}

fn number(value: i32) -> Result<i32> {
    if !(0..=HIGHEST).contains(&value) {
        return invalid("A counter goes from 0 to 999,999.");
    }
    Ok(value)
}
