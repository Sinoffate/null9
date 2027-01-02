//! Videos that people watch together. Each viewer's app plays its own copy, and this keeps the
//! moment that they all follow. The rules are in `docs/watch-together.md`. The video never comes
//! past here, and this server never contacts the service that has it.

use std::{
    collections::{BTreeSet, HashMap, HashSet},
    mem,
    sync::{Arc, Mutex, MutexGuard},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use tokio::{
    sync::{Notify, mpsc},
    time::{self as clock, MissedTickBehavior},
};
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    error::{Error, Result, invalid},
    extract::{Json, Path},
    messages::{self, Message},
    permissions::Permissions,
    streams,
};

type State = axum::extract::State<App>;

const YOUTUBE: &str = "youtube";
const LATEST_MS: i64 = 24 * 60 * 60 * 1000;

const EVERY: Duration = Duration::from_secs(5);
/// How long one goes on while nobody watches. Long enough to come back after a restart of this
/// server.
const ALONE_FOR: Duration = Duration::from_secs(60);

/// Longer than any message from an app about videos.
const MOST_BYTES: usize = 256;
/// How many messages may wait for one connection.
const QUEUE: usize = 32;

const TO_WATCH: Permissions = Permissions::VIEW_CHANNEL.and(Permissions::CONNECT);

const STALE: Error =
    Error::Refused(StatusCode::CONFLICT, "stale", "Someone else was faster. Try again.");

#[derive(Deserialize)]
pub struct Create {
    /// Empty when the person gave none.
    #[serde(default)]
    title: String,
    /// As for a message.
    nonce: Uuid,
    /// Never an address, so that nobody can make others open another page.
    youtube_id: String,
    /// Where it starts.
    #[serde(default)]
    position_ms: i64,
    #[serde(default = "yes")]
    viewers_control: bool,
}

fn yes() -> bool {
    true
}

#[derive(Deserialize)]
pub struct Playback {
    /// The one of the state that this was made from.
    revision: i64,
    playing: bool,
    position_ms: i64,
}

#[derive(Deserialize)]
pub struct Control {
    viewers_control: bool,
}

/// A running video, as the apps of those who watch it get it.
#[derive(Serialize)]
pub struct Video {
    #[serde(flatten)]
    row: Row,
    /// Everyone who watches now.
    viewers: BTreeSet<Uuid>,
}

#[derive(Serialize, sqlx::FromRow)]
struct Row {
    video_id: Uuid,
    channel_id: Uuid,
    /// Empty once that person has deleted their account. The video then ends.
    started_by: Option<Uuid>,
    youtube_id: String,
    viewers_control: bool,
    playing: bool,
    /// Where it was at `moved_at`.
    position_ms: i64,
    #[serde(serialize_with = "as_ms")]
    moved_at: OffsetDateTime,
    revision: i64,
    changed_by: Option<Uuid>,
}

fn as_ms<S: serde::Serializer>(at: &OffsetDateTime, to: S) -> Result<S::Ok, S::Error> {
    to.serialize_i64(ms(*at))
}

/// Milliseconds since 1970, on this server's clock.
fn ms(at: OffsetDateTime) -> i64 {
    (at.unix_timestamp_nanos() / 1_000_000) as i64
}

#[derive(Deserialize)]
#[serde(tag = "type")]
enum FromApp {
    #[serde(rename = "video_watch")]
    Watch { video_id: Uuid },
    #[serde(rename = "video_leave")]
    Leave { video_id: Uuid },
    /// `sent` is whatever helps the app to know its message again, such as its own time.
    #[serde(rename = "video_clock")]
    Clock { sent: i64 },
}

#[derive(Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
enum ToApp<'a> {
    /// Replaces what was sent before.
    Video(&'a Video),
    /// This device does not watch it, or not any more.
    VideoClosed {
        video_id: Uuid,
        reason: Reason,
    },
    VideoClock {
        sent: i64,
        now: i64,
    },
}

#[derive(Clone, Copy, Serialize)]
#[serde(rename_all = "snake_case")]
enum Reason {
    /// It has ended.
    Over,
    /// The person may not watch it, or there is no such video.
    NotAllowed,
    /// Something failed, or the app asked too often.
    TryAgain,
}

/// Who watches what. Only in memory: after a restart, the apps ask to watch again.
#[derive(Default)]
pub struct Videos {
    lines: Mutex<HashMap<Uuid, Line>>,
    /// Those whose viewers have to be told.
    changed: Mutex<HashSet<Uuid>>,
    news: Notify,
}

/// One live connection.
struct Line {
    user: Uuid,
    session: Uuid,
    to_app: mpsc::Sender<Arc<str>>,
    /// The video, and its channel. One at a time, as the app plays only one.
    watching: Option<(Uuid, Uuid)>,
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|e| e.into_inner())
}

impl Videos {
    /// Gives the messages to send. It ends when the app is too slow, and then the connection
    /// has to be closed.
    pub fn connect(&self, caller: &Caller, connection: Uuid) -> mpsc::Receiver<Arc<str>> {
        let (to_app, messages) = mpsc::channel(QUEUE);
        let (user, session) = (caller.user_id, caller.session_id);
        lock(&self.lines).insert(connection, Line { user, session, to_app, watching: None });
        messages
    }

    pub fn disconnect(&self, connection: Uuid) {
        let line = lock(&self.lines).remove(&connection);
        self.tell(line.and_then(|line| line.watching).map(|watching| watching.0));
    }

    /// The channel and user of everyone who watches.
    pub fn viewers(&self) -> Vec<(Uuid, Uuid)> {
        let lines = lock(&self.lines);
        lines.values().filter_map(|line| Some((line.watching?.1, line.user))).collect()
    }

    /// Call after committing a change to these, or their end.
    pub fn tell(&self, ids: impl IntoIterator<Item = Uuid>) {
        let mut changed = lock(&self.changed);
        changed.extend(ids);
        if !changed.is_empty() {
            self.news.notify_one();
        }
    }

    /// Sets what a connection watches, and tells the viewers of both videos.
    fn set(&self, connection: Uuid, watching: Option<(Uuid, Uuid)>) {
        let mut lines = lock(&self.lines);
        let Some(line) = lines.get_mut(&connection) else { return };
        let before = mem::replace(&mut line.watching, watching);
        drop(lines);
        if before != watching {
            self.tell(before.map(|before| before.0));
        }
        self.tell(watching.map(|watching| watching.0));
    }

    fn is_watching(&self, session: Uuid, id: Uuid) -> bool {
        lock(&self.lines).values().any(|line| line.session == session && line.watches(id))
    }

    fn viewers_of(&self, id: Uuid) -> BTreeSet<Uuid> {
        lock(&self.lines).values().filter(|line| line.watches(id)).map(|line| line.user).collect()
    }

    fn send(&self, connection: Uuid, message: &ToApp) {
        self.send_to(&mut lock(&self.lines), &[connection], message);
    }

    /// Whoever is too slow loses the connection, and does not watch any more.
    fn send_to(&self, lines: &mut HashMap<Uuid, Line>, connections: &[Uuid], message: &ToApp) {
        let text: Arc<str> = match serde_json::to_string(message) {
            Ok(text) => text.into(),
            Err(error) => return tracing::error!(%error, "could not write about a video"),
        };
        for connection in connections {
            let is_sent =
                lines.get(connection).is_none_or(|l| l.to_app.try_send(Arc::clone(&text)).is_ok());
            if !is_sent {
                let line = lines.remove(connection);
                self.tell(line.and_then(|line| line.watching).map(|watching| watching.0));
            }
        }
    }

    /// Tells everyone who watches it how it is now. `None` if it has ended.
    fn show(&self, id: Uuid, row: Option<Row>) {
        let mut lines = lock(&self.lines);
        let watching = lines.iter().filter(|(_, line)| line.watches(id));
        let connections: Vec<Uuid> = watching.map(|(connection, _)| *connection).collect();
        let message = match row {
            Some(row) => {
                let viewers = connections.iter().map(|connection| lines[connection].user);
                &ToApp::Video(&Video { row, viewers: viewers.collect() })
            }
            None => {
                lines.values_mut().filter(|l| l.watches(id)).for_each(|l| l.watching = None);
                &ToApp::VideoClosed { video_id: id, reason: Reason::Over }
            }
        };
        self.send_to(&mut lines, &connections, message);
    }

    /// Stops these people from watching it.
    fn close(&self, id: Uuid, users: &HashSet<Uuid>) {
        let mut lines = lock(&self.lines);
        let closed = lines.iter().filter(|(_, l)| l.watches(id) && users.contains(&l.user));
        let connections: Vec<Uuid> = closed.map(|(connection, _)| *connection).collect();
        for connection in &connections {
            lines.entry(*connection).and_modify(|line| line.watching = None);
        }
        let message = ToApp::VideoClosed { video_id: id, reason: Reason::NotAllowed };
        self.send_to(&mut lines, &connections, &message);
        drop(lines);
        self.tell((!connections.is_empty()).then_some(id));
    }
}

impl Line {
    fn watches(&self, id: Uuid) -> bool {
        self.watching.is_some_and(|watching| watching.0 == id)
    }
}

/// `None` once it has ended.
async fn find(db: &mut PgConnection, id: Uuid) -> Result<Option<Row>> {
    let row = sqlx::query_as(
        "SELECT v.message_id AS video_id, m.channel_id, m.author_id AS started_by, v.youtube_id,
             v.viewers_control, v.playing, v.position_ms, v.moved_at, v.revision, v.changed_by
         FROM videos v JOIN messages m ON m.id = v.message_id WHERE v.message_id = $1",
    )
    .bind(id)
    .fetch_optional(db)
    .await?;
    Ok(row)
}

fn check_position(position_ms: i64) -> Result<()> {
    if !(0..=LATEST_MS).contains(&position_ms) {
        return invalid(format!("position_ms must be from 0 to {LATEST_MS}."));
    }
    Ok(())
}

fn check_youtube_id(id: &str) -> Result<()> {
    let is_known = |c: u8| c.is_ascii_alphanumeric() || c == b'_' || c == b'-';
    if id.len() != 11 || !id.bytes().all(is_known) {
        return invalid("youtube_id must be the 11 characters of a video's id.");
    }
    Ok(())
}

/// Starts one, paused. Another one that the person has running ends.
pub async fn create(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Message>)> {
    app.limits.message(caller.user_id)?;
    let title = streams::title(&body.title)?;
    check_youtube_id(&body.youtube_id)?;
    check_position(body.position_ms)?;
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    let needed = Permissions::STREAM.and(Permissions::SEND_SHARE_SOUND);
    if !access.channel(channel_id).contains(needed) {
        return Err(Error::Forbidden("You may not start a video in that channel."));
    }
    let new = streams::New {
        channel_id,
        title,
        nonce: body.nonce,
        video_from: Some(YOUTUBE),
        may_be_planned: false,
    };
    let begun = streams::begin(&mut tx, &access, caller, new).await?;
    if begun.is_new {
        sqlx::query(
            "INSERT INTO videos (message_id, youtube_id, viewers_control, position_ms, moved_at,
                 changed_by)
             VALUES ($1, $2, $3, $4, $5, $6)",
        )
        .bind(begun.id)
        .bind(&body.youtube_id)
        .bind(body.viewers_control)
        .bind(body.position_ms)
        .bind(OffsetDateTime::now_utc())
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    }
    let message = messages::by_id(&mut tx, begun.id, caller.user_id).await?;
    tx.commit().await?;
    app.videos.tell(begun.ended);
    let status = if begun.is_new { StatusCode::CREATED } else { StatusCode::OK };
    Ok((status, Json(message)))
}

/// For everyone who can see the channel, also without watching.
pub async fn show(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Video>> {
    let mut db = app.db.acquire().await?;
    let row = find(&mut db, id).await?.ok_or(Error::NotFound)?;
    access::for_channel(&mut db, row.channel_id, caller.user_id).await?;
    Ok(Json(Video { row, viewers: app.videos.viewers_of(id) }))
}

/// Locks its server, and checks that the person may watch it.
async fn lock_video(db: &mut PgConnection, id: Uuid, user_id: Uuid) -> Result<Row> {
    let row = find(db, id).await?.ok_or(Error::NotFound)?;
    let access = access::lock_for_channel(db, row.channel_id, user_id).await?;
    access.require_in(row.channel_id, Permissions::CONNECT)?;
    // It may have changed while this waited.
    find(db, id).await?.ok_or(Error::NotFound)
}

/// Plays, pauses or skips for everyone.
pub async fn set_playback(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Playback>,
) -> Result<Json<Video>> {
    app.limits.video_change(caller.user_id)?;
    check_position(body.position_ms)?;
    let mut tx = app.db.begin().await?;
    let row = lock_video(&mut tx, id, caller.user_id).await?;
    if !row.viewers_control && row.started_by != Some(caller.user_id) {
        return Err(Error::Forbidden("Only the person who started this video can control it."));
    }
    if !app.videos.is_watching(caller.session_id, id) {
        return Err(Error::Conflict("This device does not watch that video."));
    }
    if row.revision != body.revision {
        return Err(STALE);
    }
    sqlx::query(
        "UPDATE videos SET playing = $2, position_ms = $3, moved_at = $4, changed_by = $5,
             revision = revision + 1
         WHERE message_id = $1",
    )
    .bind(id)
    .bind(body.playing)
    .bind(body.position_ms)
    .bind(OffsetDateTime::now_utc())
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    let row = find(&mut tx, id).await?.ok_or(Error::NotFound)?;
    tx.commit().await?;
    app.videos.tell([id]);
    Ok(Json(Video { row, viewers: app.videos.viewers_of(id) }))
}

/// Whether viewers may pause and skip. Only for the person who started it.
pub async fn set_control(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Control>,
) -> Result<StatusCode> {
    app.limits.video_change(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let row = lock_video(&mut tx, id, caller.user_id).await?;
    if row.started_by != Some(caller.user_id) {
        return Err(Error::Forbidden("Only the person who started this video can change that."));
    }
    // `changed_by` stays, because it says who paused or skipped.
    sqlx::query(
        "UPDATE videos SET viewers_control = $2, revision = revision + 1 WHERE message_id = $1",
    )
    .bind(id)
    .bind(body.viewers_control)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    app.videos.tell([id]);
    Ok(StatusCode::NO_CONTENT)
}

/// Handles a message, if it is about videos, and answers whether it was.
pub async fn receive(app: &App, caller: &Caller, connection: Uuid, text: &str) -> bool {
    if text.len() > MOST_BYTES {
        return false;
    }
    let Ok(message) = serde_json::from_str(text) else { return false };
    let is_allowed = app.limits.video_message(caller.session_id).is_ok();
    match message {
        FromApp::Watch { video_id } => {
            let watched = if is_allowed {
                find_to_watch(app, caller, video_id).await
            } else {
                Err(Error::TooManyRequests)
            };
            let reason = match watched {
                Ok(Some(channel_id)) => {
                    app.videos.set(connection, Some((video_id, channel_id)));
                    return true;
                }
                Ok(None) => Reason::Over,
                Err(Error::TooManyRequests) => Reason::TryAgain,
                Err(Error::Internal(detail)) => {
                    tracing::error!(detail, "could not let someone watch a video");
                    Reason::TryAgain
                }
                Err(_) => Reason::NotAllowed,
            };
            app.videos.set(connection, None);
            app.videos.send(connection, &ToApp::VideoClosed { video_id, reason });
        }
        // Always works, so that nobody is shown as watching against their will.
        FromApp::Leave { video_id } => {
            if lock(&app.videos.lines).get(&connection).is_some_and(|line| line.watches(video_id)) {
                app.videos.set(connection, None);
            }
        }
        FromApp::Clock { sent } => {
            if is_allowed {
                let now = ms(OffsetDateTime::now_utc());
                app.videos.send(connection, &ToApp::VideoClock { sent, now });
            }
        }
    }
    true
}

/// The channel of a video that the person may watch. `None` if it has ended.
async fn find_to_watch(app: &App, caller: &Caller, id: Uuid) -> Result<Option<Uuid>> {
    let mut db = app.db.acquire().await?;
    let (message, access) = messages::find_visible(&mut db, id, caller.user_id).await?;
    if message.video_from.is_none() {
        return Err(Error::NotFound);
    }
    access.require_in(message.channel_id, Permissions::CONNECT)?;
    Ok(message.stream_ended_at.is_none().then_some(message.channel_id))
}

/// Tells viewers of each change, for ever. Only this does, one after another, so that nobody
/// gets an older state after a newer one.
pub async fn tell(app: App) {
    loop {
        app.videos.news.notified().await;
        let changed = mem::take(&mut *lock(&app.videos.changed));
        for id in changed {
            match look_up(&app, id).await {
                Ok(row) => app.videos.show(id, row),
                Err(error) => {
                    tracing::warn!(?error, "could not tell people about a video");
                    clock::sleep(Duration::from_secs(1)).await;
                    app.videos.tell([id]);
                }
            }
        }
    }
}

async fn look_up(app: &App, id: Uuid) -> Result<Option<Row>> {
    find(&mut *app.db.acquire().await?, id).await
}

/// Ends the videos that nobody watches, and keeps the others in line with what people may do,
/// for ever.
pub async fn watch(app: App) {
    let mut ticks = clock::interval(EVERY);
    ticks.set_missed_tick_behavior(MissedTickBehavior::Delay);
    let mut seen = Seen::default();
    loop {
        ticks.tick().await;
        if let Err(error) = seen.check(&app, Instant::now()).await {
            tracing::warn!(?error, "could not look after the videos that people watch");
        }
    }
}

/// When each running video was last known to have a viewer.
#[derive(Default)]
struct Seen(HashMap<Uuid, Instant>);

#[derive(sqlx::FromRow)]
struct Running {
    id: Uuid,
    channel_id: Uuid,
    server_id: Uuid,
    started_by: Option<Uuid>,
}

impl Seen {
    async fn check(&mut self, app: &App, now: Instant) -> Result<()> {
        let running: Vec<Running> = sqlx::query_as(
            "SELECT v.message_id AS id, m.channel_id, c.server_id, m.author_id AS started_by
             FROM videos v JOIN messages m ON m.id = v.message_id
             JOIN channels c ON c.id = m.channel_id",
        )
        .fetch_all(&app.db)
        .await?;
        self.0.retain(|id, _| running.iter().any(|video| video.id == *id));
        let watched = lock(&app.videos.lines)
            .values()
            .filter_map(|line| Some(line.watching?.0))
            .collect::<HashSet<_>>();
        // Those whose channel was deleted.
        app.videos
            .tell(watched.into_iter().filter(|id| !running.iter().any(|video| video.id == *id)));
        for video in running {
            let viewers = app.videos.viewers_of(video.id);
            let last = self.0.entry(video.id).or_insert(now);
            if !viewers.is_empty() {
                *last = now;
            }
            let is_alone = now.duration_since(*last) >= ALONE_FOR;
            let people: Vec<Uuid> = viewers.iter().copied().chain(video.started_by).collect();
            let mut tx = app.db.begin().await?;
            let known = Access::find_all(&mut tx, video.server_id, &people).await?;
            let may = |user: &Uuid, needed| {
                known.get(user).is_some_and(|own| own.channel(video.channel_id).contains(needed))
            };
            // Whoever is taken out, timed out or banned should not go on showing something.
            // Being muted is only about their voice.
            let goes_on = video
                .started_by
                .is_some_and(|user| may(&user, Permissions::VIEW_CHANNEL.and(Permissions::STREAM)));
            if is_alone || !goes_on {
                streams::end_one(&mut tx, video.id).await?;
                tx.commit().await?;
                app.videos.tell([video.id]);
                continue;
            }
            let refused = viewers.into_iter().filter(|user| !may(user, TO_WATCH)).collect();
            app.videos.close(video.id, &refused);
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use sqlx::PgPool;

    use super::*;
    use crate::{calls, config::Config};

    #[test]
    fn only_the_id_of_a_video_is_taken() {
        for id in ["dQw4w9WgXcQ", "-_-_-_-_-_-"] {
            assert!(check_youtube_id(id).is_ok(), "{id}");
        }
        for id in ["", "dQw4w9WgXc", "dQw4w9WgXcQQ", "dQw4w9WgX/Q", "dQw4w9WgX?Q", "dQw4w9WgXé"] {
            assert!(check_youtube_id(id).is_err(), "{id}");
        }
        for (position, is_right) in
            [(0, true), (LATEST_MS, true), (-1, false), (LATEST_MS + 1, false)]
        {
            assert_eq!(check_position(position).is_ok(), is_right, "{position}");
        }
    }

    #[sqlx::test]
    async fn a_video_ends_once_nobody_watches_or_its_starter_is_gone(db: PgPool) {
        let [server, ann, bob, channel, watched, alone, lost] =
            std::array::from_fn(|_| Uuid::now_v7());
        sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
            "INSERT INTO users (id, username, display_name, password_hash)
                 VALUES ('{ann}', 'ann', 'ann', ''), ('{bob}', 'bob', 'bob', '');
             INSERT INTO servers (id, name, owner_id) VALUES ('{server}', 's', '{ann}');
             INSERT INTO members (server_id, user_id, joined_seq) VALUES ('{server}', '{ann}', 0);
             INSERT INTO channels (id, server_id, name, topic, position, kind)
                 VALUES ('{channel}', '{server}', 'c', '', 0, 'voice');
             INSERT INTO messages (id, channel_id, seq, author_id, body, nonce) VALUES
                 ('{watched}', '{channel}', 0, '{ann}', '', gen_random_uuid()),
                 ('{alone}', '{channel}', 0, '{ann}', '', gen_random_uuid()),
                 ('{lost}', '{channel}', 0, '{bob}', '', gen_random_uuid());
             INSERT INTO streams (message_id, channel_id, video_from)
                 SELECT id, channel_id, 'youtube' FROM messages;
             INSERT INTO videos (message_id, youtube_id, viewers_control, position_ms, moved_at)
                 SELECT id, 'dQw4w9WgXcQ', true, 0, now() FROM messages"
        )))
        .execute(&db)
        .await
        .unwrap();
        let config = Config {
            listen: ([127, 0, 0, 1], 0).into(),
            trusted_proxies: Vec::new(),
            calls: None,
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
        let left = async || -> Vec<Uuid> {
            let running = "SELECT s.message_id FROM streams s JOIN videos USING (message_id)
                 WHERE s.ended_at IS NULL ORDER BY 1";
            sqlx::query_scalar(running).fetch_all(&db).await.unwrap()
        };
        let caller = Caller { user_id: ann, session_id: Uuid::now_v7(), token_hash: [0; 32] };
        let connection = Uuid::now_v7();
        let mut heard = app.videos.connect(&caller, connection);
        app.videos.set(connection, Some((watched, channel)));

        // Watching counts as using the channel, so that a temporary one stays.
        let mut calls = calls::Seen::default();
        let wait = Duration::from_millis(50);
        let now = Instant::now();
        calls::end_removals(&app, &mut calls, &[], now).await.unwrap();
        let now = now + wait;
        calls::end_removals(&app, &mut calls, &[], now).await.unwrap();
        assert!(!calls.is_over(now, channel, wait));
        assert!(calls.is_over(now, server, wait), "nobody is there");

        let start = Instant::now();
        let at = |seconds| start + Duration::from_secs(seconds);
        let mut seen = Seen::default();
        // Bob is not in the server any more. After a restart, others get time to come back.
        seen.check(&app, at(0)).await.unwrap();
        assert_eq!(left().await, [watched, alone]);
        seen.check(&app, at(59)).await.unwrap();
        assert_eq!(left().await, [watched, alone]);
        seen.check(&app, at(60)).await.unwrap();
        assert_eq!(left().await, [watched]);
        app.videos.disconnect(connection);
        seen.check(&app, at(118)).await.unwrap();
        assert_eq!(left().await, [watched]);
        seen.check(&app, at(120)).await.unwrap();
        assert_eq!(left().await, [] as [Uuid; 0]);
        assert!(heard.recv().await.is_none(), "only `tell` says how a video is");
    }

    /// Fails if ending one changes its rows before it has locked the server.
    #[sqlx::test]
    async fn ending_waits_for_someone_who_pauses(db: PgPool) {
        let [server, ann, channel, video] = std::array::from_fn(|_| Uuid::now_v7());
        sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
            "INSERT INTO users (id, username, display_name, password_hash)
                 VALUES ('{ann}', 'ann', 'ann', '');
             INSERT INTO servers (id, name, owner_id) VALUES ('{server}', 's', '{ann}');
             INSERT INTO channels (id, server_id, name, topic, position, kind)
                 VALUES ('{channel}', '{server}', 'c', '', 0, 'voice');
             INSERT INTO messages (id, channel_id, seq, author_id, body, nonce)
                 VALUES ('{video}', '{channel}', 0, '{ann}', '', gen_random_uuid());
             INSERT INTO streams (message_id, channel_id, video_from)
                 VALUES ('{video}', '{channel}', 'youtube');
             INSERT INTO videos (message_id, youtube_id, viewers_control, position_ms, moved_at)
                 VALUES ('{video}', 'dQw4w9WgXcQ', true, 0, now())"
        )))
        .execute(&db)
        .await
        .unwrap();
        let mut pausing = db.begin().await.unwrap();
        crate::events::lock_server(&mut pausing, server).await.unwrap();
        let ending = tokio::spawn({
            let db = db.clone();
            async move {
                let mut tx = db.begin().await.unwrap();
                let has_ended = streams::end_one(&mut tx, video).await.unwrap();
                tx.commit().await.unwrap();
                has_ended
            }
        });
        // Until it waits for the lock.
        let waits = "SELECT EXISTS (SELECT FROM pg_stat_activity
             WHERE datname = current_database() AND wait_event_type = 'Lock')";
        while !sqlx::query_scalar::<_, bool>(waits).fetch_one(&db).await.unwrap() {
            clock::sleep(Duration::from_millis(10)).await;
        }
        sqlx::query("UPDATE videos SET playing = false").execute(&mut *pausing).await.unwrap();
        pausing.commit().await.unwrap();
        assert!(ending.await.unwrap());
    }

    #[tokio::test]
    async fn an_app_that_is_too_slow_loses_its_connection() {
        let videos = Videos::default();
        let caller =
            Caller { user_id: Uuid::now_v7(), session_id: Uuid::now_v7(), token_hash: [0; 32] };
        let connection = Uuid::now_v7();
        let mut heard = videos.connect(&caller, connection);
        let video = Uuid::now_v7();
        videos.set(connection, Some((video, Uuid::now_v7())));
        lock(&videos.changed).clear();
        for sent in 0..QUEUE as i64 {
            videos.send(connection, &ToApp::VideoClock { sent, now: 0 });
        }
        assert_eq!(videos.viewers_of(video).len(), 1);
        assert!(lock(&videos.changed).is_empty());
        videos.send(connection, &ToApp::VideoClock { sent: 0, now: 0 });
        // The others hear that this person does not watch any more.
        assert!(videos.viewers_of(video).is_empty());
        assert_eq!(*lock(&videos.changed), [video].into());
        for _ in 0..QUEUE {
            assert!(heard.recv().await.is_some());
        }
        assert!(heard.recv().await.is_none());
    }
}
