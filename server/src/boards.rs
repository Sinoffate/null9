//! Whiteboards in voice channels. The server puts what everyone does into one order and
//! sends it back to everyone, so that all apps end up with the same board. Whoever runs
//! the server can read a board, and the app says so. What is on one never reaches a log.

use std::{
    collections::{BTreeMap, HashMap, HashSet},
    sync::{Arc, Mutex, Weak},
    time::{Duration, Instant},
};

use axum::{
    extract::{
        WebSocketUpgrade,
        ws::{Message as Frame, Utf8Bytes, WebSocket, rejection::WebSocketUpgradeRejection},
    },
    http::StatusCode,
    response::Response,
};
use futures_util::StreamExt;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, types::Json as Stored};
use time::OffsetDateTime;
use tokio::{
    sync::{
        Mutex as AsyncMutex,
        broadcast::{self, error::RecvError},
    },
    time as clock,
};
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    calls::Seen,
    channels::Kind as ChannelKind,
    error::{Error, Result, invalid},
    events::{self, Personal, Wake},
    extract::{Json, Path},
    files,
    limits::Limits,
    live::{self, End, LEFT, PING_EVERY, RESTARTING, SILENCE_LIMIT, SILENT, TRY_AGAIN, Wire},
    log::Entry,
    overrides::Place,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

/// Places on a board are whole numbers up to these. Apps count on these numbers too.
const WIDTH: i32 = 16_000;
const HEIGHT: i32 = 9_000;
const MOST_SHAPES: i64 = 3_000;
/// In points and characters together.
const LARGEST_BOARD: i64 = 100_000;
const STROKE_POINTS: usize = 1_000;
/// Counted as apps count them, in UTF-16.
const TEXT_UNITS: usize = 200;

const NAME_CHARS: usize = 60;
const KEPT_PER_CHANNEL: i64 = 50;
/// What a board is called once the account of whoever named it is deleted.
pub const PLAIN_NAME: &str = "Board";

/// How long a board stays open while nobody is in the call.
pub const EMPTY_FOR: Duration = Duration::from_secs(10 * 60);

/// Room for the ids of everything on a full board.
const MESSAGE_BYTES: usize = 192 * 1024;
/// In what `weight` counts. So that no single message is too large for a slow connection.
const SENT_AT_ONCE: usize = 5_000;
/// A change counts once more for each of these that everyone is sent. The largest that there
/// can be still fits into the limit of someone who did nothing before.
const WEIGHT_OF_A_CHANGE: usize = 2_000;
/// Whoever falls further behind than this gets the whole board again.
const NEWS_KEPT: usize = 512;

const DRAW: Permissions = Permissions::SEND_MESSAGES.and(Permissions::CONNECT);

const CLOSED: Error = Error::Conflict("That board is closed.");
const TAKEN: Error = Error::Conflict("Another board is open in this channel.");
const NOT_YOURS: Error =
    Error::Forbidden("Only whoever opened the board and moderators can do that.");

#[derive(Clone, PartialEq, Serialize, sqlx::FromRow)]
pub struct Board {
    id: Uuid,
    channel_id: Uuid,
    name: String,
    /// Empty once that person has deleted their account.
    opened_by: Option<Uuid>,
    grid: bool,
    kept: bool,
    is_open: bool,
    /// The file that lies under it.
    background: Option<Uuid>,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
}

/// Selects `Board`.
macro_rules! select_board {
    () => {
        "SELECT b.id, b.channel_id, b.name, b.opened_by, b.grid, b.kept, b.is_open, b.created_at,
             (SELECT f.id FROM files f WHERE f.board_id = b.id) AS background
         FROM boards b "
    };
}

#[derive(Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
enum Kind {
    Stroke,
    Line,
    Arrow,
    Rectangle,
    Ellipse,
    Text,
}

#[derive(Clone, Copy, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
enum Color {
    White,
    Yellow,
    Red,
    Blue,
    Green,
    Purple,
}

#[derive(Clone, Copy, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
enum Width {
    Thin,
    Medium,
    Thick,
}

/// What something on a board looks like.
#[derive(Clone, Serialize, Deserialize)]
struct Look {
    kind: Kind,
    color: Color,
    width: Width,
    /// Pairs of x and y. A stroke has any number, a text one, and everything else two.
    points: Vec<i32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    words: Option<String>,
}

impl Look {
    /// `None` if apps could not show it.
    fn checked(mut self) -> Option<Self> {
        let count = self.points.len() / 2;
        let is_right_number = match self.kind {
            Kind::Stroke => (1..=STROKE_POINTS).contains(&count),
            Kind::Text => count == 1,
            _ => count == 2,
        };
        let is_on_board = self.points.chunks(2).all(
            |place| matches!(place, [x, y] if (0..=WIDTH).contains(x) && (0..=HEIGHT).contains(y)),
        );
        if self.kind == Kind::Text {
            let words = text::name("The text", self.words.as_deref()?, TEXT_UNITS).ok()?;
            if words.encode_utf16().count() > TEXT_UNITS {
                return None;
            }
            self.words = Some(words);
        }
        let has_right_words = self.words.is_some() == (self.kind == Kind::Text);
        (is_right_number && is_on_board && has_right_words).then_some(self)
    }

    /// What it counts towards `LARGEST_BOARD`.
    fn size(&self) -> usize {
        match &self.words {
            Some(words) => words.encode_utf16().count(),
            None => self.points.len() / 2,
        }
    }
}

/// How much there is to send, in points: this many shapes, with this size together. The rest
/// of a shape takes about as much as 20 points.
fn weight(shapes: usize, size: usize) -> usize {
    size + shapes * 20
}

/// Something that an app wants to put on the board.
#[derive(Clone, Deserialize)]
struct Drawn {
    id: Uuid,
    #[serde(flatten)]
    look: Look,
}

/// Something on the board.
#[derive(Serialize)]
struct Shape {
    id: Uuid,
    /// Who drew it.
    user_id: Uuid,
    #[serde(flatten)]
    look: Look,
}

#[derive(sqlx::FromRow)]
struct Row {
    id: Uuid,
    author_id: Uuid,
    shape: Stored<Look>,
}

impl From<Row> for Shape {
    fn from(row: Row) -> Self {
        Self { id: row.id, user_id: row.author_id, look: row.shape.0 }
    }
}

/// A step that changes the board. The app chooses its `id`, and knows the answer by it.
#[derive(Deserialize)]
struct Change {
    id: Uuid,
    #[serde(flatten)]
    step: Step,
}

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
enum Step {
    Add {
        shapes: Vec<Drawn>,
    },
    Remove {
        shape_ids: Vec<Uuid>,
    },
    /// Undoes `Remove`.
    Restore {
        shape_ids: Vec<Uuid>,
    },
    Clear,
}

/// What others see at once, and nobody stores.
#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
enum Passing {
    /// What the person is drawing at this moment, from point number `from` on. Without a
    /// shape, they stopped.
    Draft {
        shape: Option<Drawn>,
        #[serde(default)]
        from: usize,
    },
    Pointer {
        x: i32,
        y: i32,
    },
}

#[derive(Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
enum ToApp<'a> {
    /// The whole board follows, in place of what was sent before.
    Reset {
        board: &'a Board,
    },
    Shapes {
        shapes: &'a [Shape],
    },
    /// That was all of it.
    Ready,
    /// A new name or picture, or something else about the board.
    Details {
        board: &'a Board,
    },
    Added {
        id: Uuid,
        user_id: Uuid,
        shapes: Vec<Shape>,
    },
    Removed {
        id: Uuid,
        user_id: Uuid,
        shape_ids: Vec<Uuid>,
    },
    Restored {
        id: Uuid,
        user_id: Uuid,
        shapes: Vec<Shape>,
    },
    Cleared {
        id: Uuid,
        user_id: Uuid,
    },
    /// This was done earlier. The board that the app got already shows it.
    Taken {
        id: Uuid,
    },
    Refused {
        id: Uuid,
        reason: Refusal,
    },
    Draft {
        user_id: Uuid,
        shape: Option<Shape>,
        from: usize,
    },
    Pointer {
        user_id: Uuid,
        x: i32,
        y: i32,
    },
    /// Someone's app does not have the board open any more.
    Left {
        user_id: Uuid,
    },
    /// The board was closed or deleted, or this person can't see it any more.
    Closed,
}

impl ToApp<'_> {
    fn text(&self) -> Result<Utf8Bytes> {
        Ok(serde_json::to_string(self).map_err(|e| Error::Internal(e.to_string()))?.into())
    }
}

#[derive(Clone, Copy, Serialize)]
#[serde(rename_all = "snake_case")]
enum Refusal {
    TooMuch,
    Full,
    NotAllowed,
    /// What should come back is not there any more.
    Gone,
    Invalid,
}

/// Why a change did not happen.
enum Not {
    Taken,
    Refused(Refusal),
    Failed(Error),
}

impl From<Error> for Not {
    fn from(error: Error) -> Self {
        match error {
            Error::NotFound | Error::Forbidden(_) => Not::Refused(Refusal::NotAllowed),
            Error::TooManyRequests => Not::Refused(Refusal::TooMuch),
            other => Not::Failed(other),
        }
    }
}

impl From<sqlx::Error> for Not {
    fn from(error: sqlx::Error) -> Self {
        Error::from(error).into()
    }
}

/// Boards that someone has open, by id.
#[derive(Default)]
pub struct Rooms(Mutex<HashMap<Uuid, Weak<Room>>>);

struct Room {
    /// Held from before a change is made until everyone was sent it, so that all hear of
    /// changes in the order in which they were made.
    order: AsyncMutex<()>,
    news: broadcast::Sender<News>,
}

#[derive(Clone)]
struct News {
    text: Utf8Bytes,
    /// The connection that it came from, unless that one needs to hear it too.
    not_to: Option<Uuid>,
}

impl Rooms {
    fn enter(&self, board: Uuid) -> Arc<Room> {
        let mut rooms = self.0.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(room) = rooms.get(&board).and_then(Weak::upgrade) {
            return room;
        }
        rooms.retain(|_, room| room.strong_count() > 0);
        let news = broadcast::Sender::new(NEWS_KEPT);
        let room = Arc::new(Room { order: AsyncMutex::default(), news });
        rooms.insert(board, Arc::downgrade(&room));
        room
    }
}

impl Room {
    fn tell(&self, message: &ToApp, not_to: Option<Uuid>) -> Result<()> {
        // Fails only when nobody is there.
        let _ = self.news.send(News { text: message.text()?, not_to });
        Ok(())
    }

    /// A large undo goes out in parts, as a whole board does. `order` is held meanwhile, so
    /// no other change comes in between.
    fn tell_change(&self, done: ToApp) -> Result<()> {
        let ToApp::Restored { id, user_id, mut shapes } = done else {
            return self.tell(&done, None);
        };
        loop {
            let rest = shapes.split_off(part(&shapes).min(shapes.len()));
            self.tell(&ToApp::Restored { id, user_id, shapes }, None)?;
            if rest.is_empty() {
                return Ok(());
            }
            shapes = rest;
        }
    }
}

/// What someone may do with one board.
#[derive(Clone, Copy)]
struct Rights {
    /// Also keep it, and open it again.
    draw: bool,
    /// Take away what others drew, change the name, and close it.
    manage: bool,
}

impl Rights {
    fn of(access: &Access, board: &Board) -> Self {
        let held = access.channel(board.channel_id);
        let draw = held.contains(DRAW);
        let opened_it = board.opened_by == Some(access.user_id);
        Self { draw, manage: held.contains(Permissions::MANAGE_MESSAGES) || draw && opened_it }
    }
}

async fn find(db: &mut PgConnection, id: Uuid) -> Result<Board> {
    let query = concat!(select_board!(), "WHERE b.id = $1");
    Ok(sqlx::query_as(query).bind(id).fetch_one(db).await?)
}

/// Fails with `NotFound` for someone who can't see the channel.
async fn look_up(db: &mut PgConnection, id: Uuid, user_id: Uuid) -> Result<(Board, Access)> {
    let board = find(db, id).await?;
    let access = access::for_channel(db, board.channel_id, user_id).await?;
    Ok((board, access))
}

/// The same, but nothing in the server can change until the transaction ends.
async fn lock(db: &mut PgConnection, id: Uuid, user_id: Uuid) -> Result<(Board, Access, Rights)> {
    let channel_id = find(db, id).await?.channel_id;
    let access = access::lock_for_channel(db, channel_id, user_id).await?;
    let board = find(db, id).await?;
    let rights = Rights::of(&access, &board);
    Ok((board, access, rights))
}

async fn shapes(db: &mut PgConnection, id: Uuid) -> Result<Vec<Shape>> {
    let rows: Vec<Row> = sqlx::query_as(
        "SELECT id, author_id, shape FROM board_shapes
         WHERE board_id = $1 AND removed_at IS NULL ORDER BY position",
    )
    .bind(id)
    .fetch_all(db)
    .await?;
    Ok(rows.into_iter().map(Shape::from).collect())
}

/// The open one first, and then those that were kept, the newest first.
pub async fn list(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Vec<Board>>> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let query =
        concat!(select_board!(), "WHERE b.channel_id = $1 ORDER BY b.is_open DESC, b.id DESC");
    Ok(Json(sqlx::query_as(query).bind(channel_id).fetch_all(&mut *db).await?))
}

#[derive(Deserialize)]
pub struct Create {
    name: String,
    #[serde(default)]
    grid: bool,
}

pub async fn create(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Board>)> {
    let name = board_name(&body.name)?;
    if app.media.is_none() {
        // Nobody could be in the call, and nothing would ever close it.
        return Err(Error::Unavailable("Calls are not set up on this server."));
    }
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, DRAW)?;
    let kind: ChannelKind = sqlx::query_scalar("SELECT kind FROM channels WHERE id = $1")
        .bind(channel_id)
        .fetch_one(&mut *tx)
        .await?;
    if kind != ChannelKind::Voice {
        return invalid("Only voice channels have whiteboards.");
    }
    require_none_open(&mut tx, channel_id).await?;
    let id = Uuid::now_v7();
    sqlx::query(
        "INSERT INTO boards (id, channel_id, name, named_by, opened_by, grid)
         VALUES ($1, $2, $3, $4, $4, $5)",
    )
    .bind(id)
    .bind(channel_id)
    .bind(name)
    .bind(caller.user_id)
    .bind(body.grid)
    .execute(&mut *tx)
    .await?;
    let board = find(&mut tx, id).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(board)))
}

fn board_name(name: &str) -> Result<String> {
    text::name("The name of the board", name, NAME_CHARS)
}

async fn require_none_open(db: &mut PgConnection, channel_id: Uuid) -> Result<()> {
    let is_taken: bool =
        sqlx::query_scalar("SELECT EXISTS (SELECT FROM boards WHERE channel_id = $1 AND is_open)")
            .bind(channel_id)
            .fetch_one(db)
            .await?;
    if is_taken { Err(TAKEN) } else { Ok(()) }
}

#[derive(Serialize)]
pub struct Whole {
    board: Board,
    shapes: Vec<Shape>,
}

/// For looking at one without opening it.
pub async fn show(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Whole>> {
    let mut db = app.db.acquire().await?;
    let (board, _) = look_up(&mut db, id, caller.user_id).await?;
    let shapes = shapes(&mut db, id).await?;
    Ok(Json(Whole { board, shapes }))
}

#[derive(Deserialize)]
pub struct Update {
    name: Option<String>,
    grid: Option<bool>,
    /// Can only be turned on. Deleting the board is the way back.
    kept: Option<bool>,
}

pub async fn update(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Update>,
) -> Result<Json<Board>> {
    let name = body.name.as_deref().map(board_name).transpose()?;
    if body.kept == Some(false) {
        return invalid("Delete the board instead.");
    }
    let mut tx = app.db.begin().await?;
    let (board, _, rights) = lock(&mut tx, id, caller.user_id).await?;
    if (name.is_some() || body.grid.is_some()) && !rights.manage {
        return Err(NOT_YOURS);
    }
    if body.kept.is_some() && !board.kept {
        if !(rights.draw || rights.manage) {
            return Err(Error::Forbidden("You do not have permission to do that."));
        }
        let kept: i64 =
            sqlx::query_scalar("SELECT count(*) FROM boards WHERE channel_id = $1 AND kept")
                .bind(board.channel_id)
                .fetch_one(&mut *tx)
                .await?;
        if kept >= KEPT_PER_CHANNEL {
            return Err(Error::Conflict("This channel keeps 50 boards. Delete one first."));
        }
    }
    sqlx::query(
        "UPDATE boards SET named_by = CASE WHEN $2 IS NULL THEN named_by ELSE $5 END,
             name = coalesce($2, name), grid = coalesce($3, grid), kept = kept OR $4
         WHERE id = $1",
    )
    .bind(id)
    .bind(name)
    .bind(body.grid)
    .bind(body.kept.is_some())
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    let board = find(&mut tx, id).await?;
    events::wake_board(&mut tx, id).await?;
    tx.commit().await?;
    Ok(Json(board))
}

#[derive(Deserialize)]
pub struct Background {
    file_id: Uuid,
}

/// Puts a picture under the board that the caller has uploaded to its channel.
pub async fn set_background(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Background>,
) -> Result<Json<Board>> {
    let (board, access) = look_up(&mut *app.db.acquire().await?, id, caller.user_id).await?;
    if !Rights::of(&access, &board).manage {
        return Err(NOT_YOURS);
    }
    // Before anything is locked, because a disk can be slow.
    files::require_board_picture(&app, body.file_id, caller.user_id).await?;
    let mut tx = app.db.begin().await?;
    let (board, _, rights) = lock(&mut tx, id, caller.user_id).await?;
    if !rights.manage {
        return Err(NOT_YOURS);
    }
    if board.background == Some(body.file_id) {
        // The app did not hear that it had worked, so it tried again.
        return Ok(Json(board));
    }
    remove_file(&mut tx, id).await?;
    files::put_under_board(&mut tx, body.file_id, board.channel_id, caller.user_id, id).await?;
    let board = find(&mut tx, id).await?;
    events::wake_board(&mut tx, id).await?;
    tx.commit().await?;
    app.wake_file_removal();
    Ok(Json(board))
}

pub async fn remove_background(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
) -> Result<Json<Board>> {
    let mut tx = app.db.begin().await?;
    let (_, _, rights) = lock(&mut tx, id, caller.user_id).await?;
    if !rights.manage {
        return Err(NOT_YOURS);
    }
    remove_file(&mut tx, id).await?;
    let board = find(&mut tx, id).await?;
    events::wake_board(&mut tx, id).await?;
    tx.commit().await?;
    app.wake_file_removal();
    Ok(Json(board))
}

async fn remove_file(db: &mut PgConnection, id: Uuid) -> Result<()> {
    sqlx::query("DELETE FROM files WHERE board_id = $1").bind(id).execute(db).await?;
    Ok(())
}

/// Opens a board that was kept. It still belongs to whoever opened it first.
pub async fn reopen(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Board>> {
    let mut tx = app.db.begin().await?;
    let (board, access, _) = lock(&mut tx, id, caller.user_id).await?;
    access.require_in(board.channel_id, DRAW)?;
    if !board.is_open {
        require_none_open(&mut tx, board.channel_id).await?;
        sqlx::query("UPDATE boards SET is_open = true, opened_at = now() WHERE id = $1")
            .bind(id)
            .execute(&mut *tx)
            .await?;
    }
    let board = find(&mut tx, id).await?;
    tx.commit().await?;
    Ok(Json(board))
}

/// Closes a board for everyone. One that nobody kept is gone after that.
pub async fn close(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (board, access, rights) = lock(&mut tx, id, caller.user_id).await?;
    if !rights.manage {
        return Err(NOT_YOURS);
    }
    if board.is_open {
        if !board.kept {
            note(&mut tx, "board_deleted", &board, &access).await?;
        }
        end(&mut tx, id).await?;
    }
    tx.commit().await?;
    app.wake_file_removal();
    Ok(StatusCode::NO_CONTENT)
}

pub async fn delete(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (board, access, rights) = lock(&mut tx, id, caller.user_id).await?;
    if !rights.manage {
        return Err(NOT_YOURS);
    }
    note(&mut tx, "board_deleted", &board, &access).await?;
    sqlx::query("DELETE FROM boards WHERE id = $1").bind(id).execute(&mut *tx).await?;
    events::wake_board(&mut tx, id).await?;
    tx.commit().await?;
    app.wake_file_removal();
    Ok(StatusCode::NO_CONTENT)
}

/// Puts it in the log when a moderator does something to the board of someone else. Says
/// nothing of what the board was called or showed.
async fn note(
    db: &mut PgConnection,
    action: &'static str,
    board: &Board,
    access: &Access,
) -> Result<()> {
    if board.opened_by == Some(access.user_id) {
        return Ok(());
    }
    Entry::new(action)
        .place(Place::Channel(board.channel_id))
        .person(board.opened_by)
        .add(db, access)
        .await
}

/// Closes a board. Lock the server first.
async fn end(db: &mut PgConnection, id: Uuid) -> Result<()> {
    for query in [
        "DELETE FROM boards WHERE id = $1 AND NOT kept",
        "UPDATE boards SET is_open = false WHERE id = $1",
        // Nobody can undo anything now.
        "DELETE FROM board_shapes WHERE board_id = $1 AND removed_at IS NOT NULL",
    ] {
        sqlx::query(query).bind(id).execute(&mut *db).await?;
    }
    events::wake_board(db, id).await
}

/// Closes the boards in calls that have been empty for long enough. After a restart of
/// either server the wait begins again, because people may have been in them unseen.
pub async fn close_unused(app: &App, seen: &Seen, now: Instant) -> Result<()> {
    const UNUSED: &str = "SELECT c.server_id, c.id, b.id FROM boards b
         JOIN channels c ON c.id = b.channel_id
         WHERE b.is_open AND b.opened_at < now() - make_interval(secs => $1)
             AND ($2::uuid IS NULL OR b.id = $2)";
    let unused: Vec<(Uuid, Uuid, Uuid)> = sqlx::query_as(UNUSED)
        .bind(EMPTY_FOR.as_secs_f64())
        .bind(None::<Uuid>)
        .fetch_all(&app.db)
        .await?;
    for (server_id, channel_id, id) in unused {
        if !seen.is_over(now, channel_id, EMPTY_FOR) {
            continue;
        }
        let mut tx = app.db.begin().await?;
        events::lock_server(&mut tx, server_id).await?;
        // Someone may have closed it and opened it again since.
        let still: Option<(Uuid, Uuid, Uuid)> = sqlx::query_as(UNUSED)
            .bind(EMPTY_FOR.as_secs_f64())
            .bind(id)
            .fetch_optional(&mut *tx)
            .await?;
        if still.is_some() {
            end(&mut tx, id).await?;
            tx.commit().await?;
            app.wake_file_removal();
        }
    }
    Ok(())
}

/// The open board of a channel, for people who do not have it open.
#[derive(Clone, PartialEq, Serialize)]
pub struct Open {
    id: Uuid,
    name: String,
}

pub type OpenBoards = BTreeMap<Uuid, Open>;

/// By server and channel.
pub async fn all_open(app: &App) -> Result<HashMap<Uuid, OpenBoards>> {
    let rows: Vec<(Uuid, Uuid, Uuid, String)> = sqlx::query_as(
        "SELECT c.server_id, c.id, b.id, b.name FROM boards b
         JOIN channels c ON c.id = b.channel_id WHERE b.is_open",
    )
    .fetch_all(&app.db)
    .await?;
    let mut open = HashMap::<Uuid, OpenBoards>::new();
    for (server_id, channel_id, id, name) in rows {
        open.entry(server_id).or_default().insert(channel_id, Open { id, name });
    }
    Ok(open)
}

/// Forgets what a deleted account did on boards in one server. Lock the server first, and
/// tell it that an account was deleted: open boards are then sent again.
pub async fn erase(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    for query in [
        "DELETE FROM board_shapes s USING boards b, channels c
         WHERE s.author_id = $1 AND b.id = s.board_id AND c.id = b.channel_id
             AND c.server_id = $2",
        "DELETE FROM files f USING boards b, channels c
         WHERE f.uploader_id = $1 AND b.id = f.board_id AND c.id = b.channel_id
             AND c.server_id = $2",
        "UPDATE boards b SET opened_by = NULL FROM channels c
         WHERE b.opened_by = $1 AND c.id = b.channel_id AND c.server_id = $2",
    ] {
        sqlx::query(query).bind(user_id).bind(server_id).execute(&mut *db).await?;
    }
    sqlx::query(
        "UPDATE boards b SET name = $3, named_by = NULL FROM channels c
         WHERE b.named_by = $1 AND c.id = b.channel_id AND c.server_id = $2",
    )
    .bind(user_id)
    .bind(server_id)
    .bind(PLAIN_NAME)
    .execute(db)
    .await?;
    Ok(())
}

/// Makes a change, and returns what to tell everyone.
async fn make(
    app: &App,
    caller: &Caller,
    board_id: Uuid,
    change: Change,
) -> Result<ToApp<'static>, Not> {
    let Change { id, step } = change;
    let user_id = caller.user_id;
    app.limits.board_changes(user_id, 1)?;
    let mut tx = app.db.begin().await?;
    let (board, access, rights) = lock(&mut tx, board_id, user_id).await?;
    if !board.is_open || !(rights.draw || rights.manage) {
        return Err(Not::Refused(Refusal::NotAllowed));
    }
    let is_new = sqlx::query(
        "INSERT INTO board_changes (board_id, id) VALUES ($1, $2) ON CONFLICT DO NOTHING",
    )
    .bind(board_id)
    .bind(id)
    .execute(&mut *tx)
    .await?;
    if is_new.rows_affected() == 0 {
        return Err(Not::Taken);
    }
    let done = match step {
        Step::Add { shapes } => {
            if !rights.draw {
                return Err(Not::Refused(Refusal::NotAllowed));
            }
            let shapes = add(&mut tx, &app.limits, board_id, user_id, shapes).await?;
            ToApp::Added { id, user_id, shapes }
        }
        Step::Remove { shape_ids } => {
            // Everyone is sent the ids, and each takes about as much as 4 points.
            app.limits.board_changes(user_id, shape_ids.len() * 4 / WEIGHT_OF_A_CHANGE)?;
            let shape_ids = remove(&mut tx, board_id, user_id, rights, shape_ids).await?;
            ToApp::Removed { id, user_id, shape_ids }
        }
        Step::Restore { shape_ids } => {
            let shapes =
                restore(&mut tx, &app.limits, board_id, user_id, rights, shape_ids).await?;
            ToApp::Restored { id, user_id, shapes }
        }
        Step::Clear => {
            if !rights.manage {
                return Err(Not::Refused(Refusal::NotAllowed));
            }
            // Also what was taken away, so that nothing comes back.
            let gone = sqlx::query("DELETE FROM board_shapes WHERE board_id = $1")
                .bind(board_id)
                .execute(&mut *tx)
                .await?;
            if gone.rows_affected() > 0 {
                note(&mut tx, "board_cleared", &board, &access).await?;
            }
            ToApp::Cleared { id, user_id }
        }
    };
    tx.commit().await?;
    Ok(done)
}

async fn add(
    db: &mut PgConnection,
    limits: &Limits,
    board_id: Uuid,
    user_id: Uuid,
    drawn: Vec<Drawn>,
) -> Result<Vec<Shape>, Not> {
    const INVALID: Not = Not::Refused(Refusal::Invalid);
    let shapes: Option<Vec<Shape>> = drawn
        .into_iter()
        .map(|new| Some(Shape { id: new.id, user_id, look: new.look.checked()? }))
        .collect();
    let shapes = shapes.ok_or(INVALID)?;
    let ids: Vec<Uuid> = shapes.iter().map(|shape| shape.id).collect();
    if ids.is_empty() || ids.iter().collect::<HashSet<_>>().len() != ids.len() {
        return Err(INVALID);
    }
    let sizes: Vec<i32> = shapes.iter().map(|shape| shape.look.size() as i32).collect();
    require_room(db, board_id, &sizes).await?;
    limit_size(limits, user_id, &sizes)?;
    // Also what was taken away, or there could be two versions of a shape.
    let is_used: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM board_shapes WHERE board_id = $1 AND id = ANY($2))",
    )
    .bind(board_id)
    .bind(&ids)
    .fetch_one(&mut *db)
    .await?;
    if is_used {
        return Err(INVALID);
    }
    let first = next_positions(db, board_id, ids.len()).await?;
    let looks: Vec<Stored<&Look>> = shapes.iter().map(|shape| Stored(&shape.look)).collect();
    sqlx::query(
        "INSERT INTO board_shapes (board_id, id, position, author_id, size, shape)
         SELECT $1, id, $2 + number - 1, $3, size, shape
         FROM unnest($4, $5, $6) WITH ORDINALITY AS new (id, size, shape, number)",
    )
    .bind(board_id)
    .bind(first)
    .bind(user_id)
    .bind(ids)
    .bind(sizes)
    .bind(looks)
    .execute(db)
    .await?;
    Ok(shapes)
}

async fn require_room(db: &mut PgConnection, board_id: Uuid, sizes: &[i32]) -> Result<(), Not> {
    let (count, size): (i64, i64) = sqlx::query_as(
        "SELECT count(*), coalesce(sum(size), 0)::bigint FROM board_shapes
         WHERE board_id = $1 AND removed_at IS NULL",
    )
    .bind(board_id)
    .fetch_one(db)
    .await?;
    let more: i64 = sizes.iter().map(|&size| i64::from(size)).sum();
    if count + sizes.len() as i64 > MOST_SHAPES || size + more > LARGEST_BOARD {
        return Err(Not::Refused(Refusal::Full));
    }
    Ok(())
}

/// Everyone who has the board open is sent these, so a large change counts as several.
fn limit_size(limits: &Limits, user_id: Uuid, sizes: &[i32]) -> Result<()> {
    let size = sizes.iter().map(|&size| size as usize).sum();
    limits.board_changes(user_id, weight(sizes.len(), size) / WEIGHT_OF_A_CHANGE)
}

/// Reserves this many, and returns the first.
async fn next_positions(db: &mut PgConnection, board_id: Uuid, count: usize) -> Result<i64> {
    let last: i64 = sqlx::query_scalar(
        "UPDATE boards SET last_position = last_position + $2 WHERE id = $1
         RETURNING last_position",
    )
    .bind(board_id)
    .bind(count as i64)
    .fetch_one(db)
    .await?;
    Ok(last - count as i64 + 1)
}

/// Returns those that were still there.
async fn remove(
    db: &mut PgConnection,
    board_id: Uuid,
    user_id: Uuid,
    rights: Rights,
    ids: Vec<Uuid>,
) -> Result<Vec<Uuid>, Not> {
    let found: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT id, author_id FROM board_shapes
         WHERE board_id = $1 AND id = ANY($2) AND removed_at IS NULL ORDER BY position",
    )
    .bind(board_id)
    .bind(ids)
    .fetch_all(&mut *db)
    .await?;
    if !rights.manage && found.iter().any(|(_, author)| *author != user_id) {
        return Err(Not::Refused(Refusal::NotAllowed));
    }
    let ids: Vec<Uuid> = found.into_iter().map(|(id, _)| id).collect();
    if ids.is_empty() {
        return Ok(ids);
    }
    let first = next_positions(db, board_id, ids.len()).await?;
    sqlx::query(
        "UPDATE board_shapes s SET removed_at = $2 + number - 1, removed_by = $3
         FROM unnest($4) WITH ORDINALITY AS gone (id, number)
         WHERE s.board_id = $1 AND s.id = gone.id",
    )
    .bind(board_id)
    .bind(first)
    .bind(user_id)
    .bind(&ids)
    .execute(&mut *db)
    .await?;
    // Only the newest can come back, so that drawing and erasing for hours takes no more
    // space than a full board.
    sqlx::query(
        "DELETE FROM board_shapes s USING (
             SELECT id, row_number() OVER newest AS number, sum(size) OVER newest AS total
             FROM board_shapes WHERE board_id = $1 AND removed_at IS NOT NULL
             WINDOW newest AS (ORDER BY removed_at DESC, id ROWS UNBOUNDED PRECEDING)
         ) old
         WHERE s.board_id = $1 AND s.id = old.id AND (old.number > $2 OR old.total > $3)",
    )
    .bind(board_id)
    .bind(MOST_SHAPES)
    .bind(LARGEST_BOARD)
    .execute(db)
    .await?;
    Ok(ids)
}

/// Brings back what the same person took away. Moderators can bring back anything.
async fn restore(
    db: &mut PgConnection,
    limits: &Limits,
    board_id: Uuid,
    user_id: Uuid,
    rights: Rights,
    ids: Vec<Uuid>,
) -> Result<Vec<Shape>, Not> {
    let wanted: HashSet<Uuid> = ids.iter().copied().collect();
    let found: Vec<(Uuid, bool, Option<Uuid>, i32)> = sqlx::query_as(
        "SELECT id, removed_at IS NOT NULL, removed_by, size FROM board_shapes
         WHERE board_id = $1 AND id = ANY($2)",
    )
    .bind(board_id)
    .bind(&ids)
    .fetch_all(&mut *db)
    .await?;
    if found.len() != wanted.len() {
        return Err(Not::Refused(Refusal::Gone));
    }
    let gone: Vec<_> = found.into_iter().filter(|(_, is_removed, ..)| *is_removed).collect();
    if !rights.manage && gone.iter().any(|(_, _, by, _)| *by != Some(user_id)) {
        return Err(Not::Refused(Refusal::NotAllowed));
    }
    let sizes: Vec<i32> = gone.iter().map(|(.., size)| *size).collect();
    require_room(db, board_id, &sizes).await?;
    limit_size(limits, user_id, &sizes)?;
    // In the order that the app asked for.
    let mut gone: HashSet<Uuid> = gone.into_iter().map(|(id, ..)| id).collect();
    let ids: Vec<Uuid> = ids.into_iter().filter(|id| gone.remove(id)).collect();
    let first = next_positions(db, board_id, ids.len()).await?;
    sqlx::query(
        "UPDATE board_shapes s SET position = $2 + number - 1, removed_at = NULL, removed_by = NULL
         FROM unnest($3) WITH ORDINALITY AS back (id, number)
         WHERE s.board_id = $1 AND s.id = back.id",
    )
    .bind(board_id)
    .bind(first)
    .bind(&ids)
    .execute(&mut *db)
    .await?;
    let rows: Vec<Row> = sqlx::query_as(
        "SELECT id, author_id, shape FROM board_shapes
         WHERE board_id = $1 AND id = ANY($2) ORDER BY position",
    )
    .bind(board_id)
    .bind(ids)
    .fetch_all(db)
    .await?;
    Ok(rows.into_iter().map(Shape::from).collect())
}

/// How many of these go into one message. A single shape always fits.
fn part(shapes: &[Shape]) -> usize {
    let mut size = 0;
    let fits = |shape: &&Shape| {
        size += weight(1, shape.look.size());
        size <= SENT_AT_ONCE
    };
    shapes.iter().take_while(fits).count().max(1)
}

/// Opens a board on one device.
pub async fn connect(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    upgrade: Result<WebSocketUpgrade, WebSocketUpgradeRejection>,
) -> Result<Response> {
    let app = app.0;
    let (board, access) = look_up(&mut *app.db.acquire().await?, id, caller.user_id).await?;
    if !board.is_open {
        return Err(CLOSED);
    }
    let slot = app.board_viewers.open(caller.user_id)?;
    live::accept(upgrade, slot, MESSAGE_BYTES, move |socket| {
        run(app, caller, board, access.server_id, socket)
    })
}

async fn run(app: App, caller: Caller, board: Board, server_id: Uuid, socket: WebSocket) {
    let opened = clock::Instant::now();
    // Listen before looking at anything, so that no change falls in between.
    let mut wakes = app.wakes.subscribe();
    let room = app.boards.enter(board.id);
    let (sink, mut incoming) = socket.split();
    let mut viewer = Viewer {
        wire: Wire { db: app.db.clone(), caller, sink },
        connection: Uuid::new_v4(),
        news: room.news.subscribe(),
        rights: Rights { draw: false, manage: false },
        cursor: 0,
        server_id,
        app,
        room,
        board,
    };
    let work = async {
        viewer.wire.require_session().await?;
        viewer.send_all().await?;
        let mut ping = clock::interval_at(clock::Instant::now() + PING_EVERY, PING_EVERY);
        let mut heard = clock::Instant::now();
        loop {
            tokio::select! {
                wake = wakes.recv() => match wake {
                    Ok(Wake::Board(id)) if id == viewer.board.id => viewer.look_again().await?,
                    Ok(Wake::Server(id, seq)) if id == server_id => viewer.catch_up(seq).await?,
                    Ok(Wake::Personal(id, change)) if id == caller.user_id => {
                        // No event says that someone was taken out of a call.
                        if matches!(change, Personal::CallRemoved { .. } | Personal::CallLetIn { .. }) {
                            viewer.look_again().await?;
                        }
                    }
                    Ok(Wake::User(id)) if id == caller.user_id => {
                        viewer.wire.require_session().await?;
                        viewer.look_again().await?;
                    }
                    Ok(
                        Wake::Board(_)
                        | Wake::Server(..)
                        | Wake::Personal(..)
                        | Wake::Direct(..)
                        | Wake::Counters(..)
                        | Wake::Picks(..)
                        | Wake::User(_),
                    ) => {}
                    Ok(Wake::Stopping) | Err(RecvError::Closed) => {
                        return Err(End::Close(RESTARTING));
                    }
                    Ok(Wake::Everyone | Wake::Missed) | Err(RecvError::Lagged(_)) => {
                        viewer.wire.require_session().await?;
                        viewer.send_all().await?;
                    }
                },
                news = viewer.news.recv() => match news {
                    Ok(news) => {
                        if news.not_to != Some(viewer.connection) {
                            viewer.wire.send_frame(Frame::Text(news.text)).await?;
                        }
                    }
                    Err(RecvError::Lagged(_)) => viewer.send_all().await?,
                    Err(RecvError::Closed) => return Err(End::Close(TRY_AGAIN)),
                },
                frame = incoming.next() => match frame {
                    Some(Ok(Frame::Close(_)) | Err(_)) | None => return Err(LEFT),
                    Some(Ok(frame)) => {
                        heard = clock::Instant::now();
                        if let Frame::Text(text) = frame {
                            viewer.hear(&text).await?;
                        }
                    }
                },
                _ = ping.tick() => {
                    if heard.elapsed() > SILENCE_LIMIT {
                        return Err(SILENT);
                    }
                    viewer.wire.require_session().await?;
                    // A timeout ends without an event.
                    viewer.look_again().await?;
                    viewer.wire.send_frame(Frame::Ping(Default::default())).await?;
                }
            }
        }
    };
    let ended: Result<(), End> = work.await;
    if let Err(end) = &ended {
        end.log("board", opened);
    }
    let left = ToApp::Left { user_id: caller.user_id };
    let _ = viewer.room.tell(&left, Some(viewer.connection));
    if let Err(End::Close(reason)) = ended {
        viewer.wire.close(reason).await;
    }
}

/// One device that has a board open.
struct Viewer {
    app: App,
    wire: Wire,
    room: Arc<Room>,
    news: broadcast::Receiver<News>,
    connection: Uuid,
    server_id: Uuid,
    /// The last event of the server that was looked at.
    cursor: i64,
    /// As the app was last told.
    board: Board,
    /// As of the event in `cursor` or later. Changes look them up again.
    rights: Rights,
}

impl Viewer {
    /// Sends the whole board, in place of what the app had before.
    async fn send_all(&mut self) -> Result<(), End> {
        let room = Arc::clone(&self.room);
        let shapes = {
            let _order = room.order.lock().await;
            // What is in there already is part of what comes now.
            self.news = room.news.subscribe();
            self.look_up().await?;
            shapes(&mut *self.app.db.acquire().await?, self.board.id).await?
        };
        self.wire.send(&ToApp::Reset { board: &self.board }).await?;
        let mut rest = &shapes[..];
        while !rest.is_empty() {
            let (shapes, later) = rest.split_at(part(rest));
            self.wire.send(&ToApp::Shapes { shapes }).await?;
            rest = later;
        }
        self.wire.send(&ToApp::Ready).await
    }

    /// Looks up the board and what the person may do now. Ends the connection when they
    /// have lost it.
    async fn look_up(&mut self) -> Result<(), End> {
        let mut db = self.app.db.acquire().await?;
        // Before the rest, so that nothing later is missed.
        let cursor: Option<i64> =
            sqlx::query_scalar("SELECT last_event FROM servers WHERE id = $1")
                .bind(self.server_id)
                .fetch_optional(&mut *db)
                .await?;
        self.cursor = cursor.unwrap_or(self.cursor);
        let found = look_up(&mut db, self.board.id, self.wire.caller.user_id).await;
        drop(db);
        match found {
            Ok((board, access)) if board.is_open => {
                self.rights = Rights::of(&access, &board);
                self.board = board;
                Ok(())
            }
            Ok(_) | Err(Error::NotFound) => {
                self.wire.send(&ToApp::Closed).await?;
                Err(End::Close((1000, "the board is closed")))
            }
            Err(error) => Err(error.into()),
        }
    }

    async fn look_again(&mut self) -> Result<(), End> {
        let before = self.board.clone();
        self.look_up().await?;
        if self.board != before {
            self.wire.send(&ToApp::Details { board: &self.board }).await?;
        }
        Ok(())
    }

    /// Something happened in the server, up to event `newest`. Messages change nothing here.
    async fn catch_up(&mut self, newest: i64) -> Result<(), End> {
        if self.cursor >= newest {
            return Ok(());
        }
        let batches = &self.app.batches;
        let batch = batches.get(&self.app.db, self.server_id, self.cursor, newest).await?;
        if batch.only_in_channels_up_to(newest) {
            self.cursor = newest;
            return Ok(());
        }
        if batch.is_full() || batch.rows.iter().any(|row| row.kind == events::ACCOUNT_DELETED) {
            // What that person drew is gone.
            return self.send_all().await;
        }
        self.look_again().await
    }

    /// Whatever makes no sense is dropped, unless the app waits for an answer.
    async fn hear(&mut self, text: &str) -> Result<(), End> {
        #[derive(Deserialize)]
        struct Unknown {
            id: Uuid,
        }
        if let Ok(passing) = serde_json::from_str(text) {
            return Ok(self.pass_on(passing)?);
        }
        if let Ok(change) = serde_json::from_str(text) {
            return self.change(change).await;
        }
        if let Ok(Unknown { id }) = serde_json::from_str(text) {
            self.wire.send(&ToApp::Refused { id, reason: Refusal::Invalid }).await?;
        }
        Ok(())
    }

    async fn change(&mut self, change: Change) -> Result<(), End> {
        let id = change.id;
        let made = {
            let _order = self.room.order.lock().await;
            match make(&self.app, &self.wire.caller, self.board.id, change).await {
                Ok(done) => return Ok(self.room.tell_change(done)?),
                Err(not) => not,
            }
        };
        match made {
            Not::Taken => self.wire.send(&ToApp::Taken { id }).await,
            Not::Refused(reason) => self.wire.send(&ToApp::Refused { id, reason }).await,
            // The app connects again and sends it once more.
            Not::Failed(error) => Err(error.into()),
        }
    }

    /// The app never hears that one of these was dropped. The next one is on its way.
    fn pass_on(&self, passing: Passing) -> Result<()> {
        if !self.rights.draw {
            return Ok(());
        }
        let user_id = self.wire.caller.user_id;
        let (message, size) = match passing {
            Passing::Pointer { x, y } => {
                if !(0..=WIDTH).contains(&x) || !(0..=HEIGHT).contains(&y) {
                    return Ok(());
                }
                (ToApp::Pointer { user_id, x, y }, 1)
            }
            Passing::Draft { shape: None, .. } => {
                (ToApp::Draft { user_id, shape: None, from: 0 }, 1)
            }
            Passing::Draft { shape: Some(Drawn { id, look }), from } => {
                let Some(look) = look.checked() else { return Ok(()) };
                let size = look.size();
                if from.saturating_add(size) > STROKE_POINTS {
                    return Ok(());
                }
                (ToApp::Draft { user_id, shape: Some(Shape { id, user_id, look }), from }, size)
            }
        };
        if self.app.limits.board_draft(self.wire.caller.session_id, size).is_err() {
            return Ok(());
        }
        self.room.tell(&message, Some(self.connection))
    }
}

#[cfg(test)]
mod tests {
    use sqlx::PgPool;

    use super::*;
    use crate::config::{CallConfig, Config};

    #[test]
    fn a_large_board_is_sent_in_small_parts() {
        let stroke = |points: usize| Shape {
            id: Uuid::nil(),
            user_id: Uuid::nil(),
            look: Look {
                kind: Kind::Stroke,
                color: Color::Red,
                width: Width::Thin,
                points: vec![16_000; points * 2],
                words: None,
            },
        };
        let parts = |shapes: Vec<Shape>| {
            let mut sizes = Vec::new();
            let mut rest = &shapes[..];
            while !rest.is_empty() {
                let (first, later) = rest.split_at(part(rest));
                let text = ToApp::Shapes { shapes: first }.text().unwrap();
                assert!(text.len() < 100_000, "{}", text.len());
                sizes.push(first.len());
                rest = later;
            }
            sizes
        };
        assert_eq!(parts((0..10).map(|_| stroke(980)).collect()), [5, 5]);
        assert_eq!(parts((0..300).map(|_| stroke(5)).collect()), [200, 100]);
        assert_eq!(parts(vec![stroke(1_000)]), [1]);
    }

    #[sqlx::test]
    async fn boards_close_once_a_call_was_empty_for_long_enough(db: PgPool) {
        let (server, user) = (Uuid::now_v7(), Uuid::now_v7());
        let [plain, kept, used, new] = std::array::from_fn(|_| Uuid::now_v7());
        // Each board has the id of its channel.
        sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
            "INSERT INTO users (id, username, display_name, password_hash)
                 VALUES ('{user}', 'ann', 'ann', '');
             INSERT INTO servers (id, name, owner_id) VALUES ('{server}', 's', '{user}');
             INSERT INTO channels (id, server_id, name, topic, position, kind)
                 SELECT id::uuid, '{server}', 'c', '', 0, 'voice'
                 FROM unnest(ARRAY['{plain}', '{kept}', '{used}', '{new}']) id;
             INSERT INTO boards (id, channel_id, name, grid, kept, opened_at)
                 SELECT id, id, 'x', false, id = '{kept}',
                     now() - make_interval(secs => CASE WHEN id = '{new}' THEN 599 ELSE 601 END)
                 FROM channels;
             INSERT INTO board_shapes (board_id, id, position, author_id, size, shape, removed_at)
                 SELECT b.id, gen_random_uuid(), n, '{user}', 1, '{{}}', nullif(n, 1)
                 FROM boards b, generate_series(1, 2) n;
             INSERT INTO files (id, channel_id, uploader_id, name, size, board_id)
                 SELECT gen_random_uuid(), id, '{user}', 'x', 1, id FROM boards"
        )))
        .execute(&db)
        .await
        .unwrap();
        let calls = CallConfig {
            public_url: String::new(),
            url: "http://127.0.0.1:9".into(),
            api_key: String::new(),
            api_secret: String::new(),
            signing_key: None,
        };
        let config = Config {
            listen: ([127, 0, 0, 1], 0).into(),
            trusted_proxies: Vec::new(),
            calls: Some(calls),
            files: None,
            max_emoji_bytes: 0,
            max_gif_bytes: 0,
            about: Default::default(),
            setup_code: None,
            two_factor_key: None,
            update_dir: None,
            games_dir: None,
            domain: None,
            guests: true,
            own_login: None,
            machine: crate::health::Machine::real(None, None, None, None),
            spare: None,
            time_zone: "UTC".into(),
            ai: None,
            steam: None,
        };
        let app = App::new(db.clone(), config);
        // Those that are left, and whether they are open.
        let left = async || -> Vec<(Uuid, bool)> {
            sqlx::query_as("SELECT id, is_open FROM boards ORDER BY id")
                .fetch_all(&db)
                .await
                .unwrap()
        };

        // After a restart, a call may have been going on until a moment ago.
        let start = Instant::now();
        let at = |seconds| start + Duration::from_secs(seconds);
        let mut seen = Seen::default();
        seen.update(at(0), []);
        seen.update(at(10), [used]);
        // Some time without news from there, during which nothing is forgotten.
        seen.update(at(590), []);
        close_unused(&app, &seen, at(599)).await.unwrap();
        assert_eq!(left().await.len(), 4);
        close_unused(&app, &seen, at(600)).await.unwrap();
        assert_eq!(left().await, [(kept, false), (used, true), (new, true)]);
        close_unused(&app, &seen, at(610)).await.unwrap();
        assert_eq!(left().await, [(kept, false), (new, true)]);

        // The kept one still has its picture and what is on it.
        let count = async |query: &'static str| -> i64 {
            sqlx::query_scalar(query).bind(kept).fetch_one(&db).await.unwrap()
        };
        assert_eq!(count("SELECT count(*) FROM board_shapes WHERE board_id = $1").await, 1);
        assert_eq!(count("SELECT count(*) FROM files WHERE board_id = $1").await, 1);
        assert_eq!(count("SELECT count(*) FROM removed_files WHERE $1 IS NOT NULL").await, 2);
    }
}
