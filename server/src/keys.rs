//! Passes the messages that private calls need between apps, and keeps a copy of each
//! call's group so that a restart does not end it. This server can follow who is in a
//! group, but it never holds a key that decrypts a call.

mod call;
pub mod group;
mod recording;
mod watch;
mod whisper;
mod wire;

use std::{
    collections::{HashMap, HashSet, hash_map::Entry},
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, AtomicU64, Ordering},
    },
    time::{Duration, Instant},
};

use axum::body::Bytes as Sealed;
use serde::Serialize;
use serde_json::Value;
use sqlx::{PgConnection, PgPool};
use tokio::{sync::mpsc, time};
use uuid::Uuid;

use self::{
    call::{Call, Device, Saved},
    recording::Recordings,
    watch::{Answer, Audience, Start, Watching},
    whisper::{Answers, Question, Whispers},
    wire::{
        Ask, Code, Formats, FromApp, Reason, Say, ToApp, WatchAsk, WatchEnd, WatchFromApp,
        WatchSay, WatchToApp, WhisperAsk, WhisperEnd, WhisperFromApp, WhisperSay, WhisperToApp,
    },
};
use crate::{
    App,
    access::Access,
    direct,
    error::{Error, Result},
    guests, knocks,
    limits::Limits,
    permissions::Permissions,
    protection, rounds, streams,
};

pub use self::{
    group::{ServerKey, sealed_epoch},
    watch::Part,
    wire::{Bytes, Room},
};

/// Messages that may wait for one slow app before it has to connect again.
const QUEUE: usize = 256;

/// `None` until it has been read from the database.
type Loaded = Arc<tokio::sync::Mutex<Option<Call>>>;

#[derive(Default)]
pub struct Calls {
    pub server: Option<Arc<ServerKey>>,
    calls: Mutex<HashMap<Room, Loaded>>,
    lines: Mutex<HashMap<u64, Outgoing>>,
    /// The people in each call who have to go, but who still have its keys.
    removing: Mutex<HashMap<Uuid, HashSet<Uuid>>>,
    whispers: Option<Mutex<Whispers>>,
    pub recordings: Recordings,
    watching: Option<Mutex<Watching>>,
    /// Only one at a time looks up who may whisper to whom. Otherwise an older answer
    /// could be used after a newer one.
    looking_up: tokio::sync::Mutex<()>,
    next_line: AtomicU64,
    /// Whether every call from before the last restart has been read.
    is_complete: AtomicBool,
}

/// Where the messages for one live connection go.
struct Outgoing {
    sender: mpsc::Sender<String>,
    is_guest: bool,
}

/// One live connection, as the calls see it.
pub struct Line {
    id: u64,
    device: Device,
    is_guest: bool,
    /// The calls it has said something about.
    calls: HashSet<Room>,
}

impl Calls {
    pub fn new(key: Option<[u8; 32]>) -> Self {
        let server = key.map(|key| Arc::new(ServerKey::new(key)));
        let whispers = server.clone().map(|server| Mutex::new(Whispers::new(server)));
        let watching = server.clone().map(|server| Mutex::new(Watching::new(server)));
        Self { server, whispers, watching, ..Self::default() }
    }

    /// The other half gives the messages to send. It ends when the app is too slow, and
    /// then the connection has to be closed.
    pub fn connect(&self, user: Uuid, session: Uuid) -> (Line, mpsc::Receiver<String>) {
        self.open_line(Device { user, session }, false)
    }

    /// The same for a guest, who hears nothing of whispers.
    pub fn connect_guest(&self, user: Uuid, session: Uuid) -> (Line, mpsc::Receiver<String>) {
        self.open_line(Device { user, session }, true)
    }

    fn open_line(&self, device: Device, is_guest: bool) -> (Line, mpsc::Receiver<String>) {
        let id = self.next_line.fetch_add(1, Ordering::Relaxed);
        let (sender, receiver) = mpsc::channel(QUEUE);
        lock(&self.lines).insert(id, Outgoing { sender, is_guest });
        (Line { id, device, is_guest, calls: HashSet::new() }, receiver)
    }

    /// The channel and user of everyone who has to go, but who still has a call's keys.
    pub fn being_removed(&self) -> HashSet<(Uuid, Uuid)> {
        let removing = lock(&self.removing);
        removing.iter().flat_map(|(id, users)| users.iter().map(|user| (*id, *user))).collect()
    }

    /// True while this device is the speaker of a whisper group for this channel.
    pub fn whispers_to(&self, (user, session): (Uuid, Uuid), channel_id: Uuid) -> bool {
        let device = Device { user, session };
        self.whispers.as_ref().is_some_and(|all| lock(all).whispers_to(device, channel_id))
    }

    /// True once somebody listens to one of them.
    pub fn is_heard_in(&self, (user, session): (Uuid, Uuid), channel_id: Uuid) -> bool {
        let device = Device { user, session };
        self.whispers.as_ref().is_some_and(|all| lock(all).is_heard_in(device, channel_id))
    }

    pub fn is_in_call(&self, (user, session): (Uuid, Uuid), channel_id: Uuid) -> bool {
        let device = Device { user, session };
        self.whispers.as_ref().is_some_and(|all| lock(all).is_in_call(device, channel_id))
    }

    /// The user and session of every device in that call.
    pub fn devices_in(&self, channel_id: Uuid) -> Vec<(Uuid, Uuid)> {
        let places = self.whispers.as_ref().map(|all| lock(all).places(channel_id));
        places.unwrap_or_default().keys().map(|device| (device.user, device.session)).collect()
    }

    /// Everyone with a device in that call.
    pub fn people_in(&self, channel_id: Uuid) -> HashSet<Uuid> {
        let places = self.whispers.as_ref().map(|all| lock(all).places(channel_id));
        places.unwrap_or_default().keys().map(|device| device.user).collect()
    }

    /// The same without the guests, for what only people with an account do together.
    pub fn accounts_in(&self, channel_id: Uuid) -> HashSet<Uuid> {
        let places = self.whispers.as_ref().map(|all| lock(all).places(channel_id));
        let places = places.unwrap_or_default().into_iter();
        places.filter(|(_, place)| !place.guest).map(|(device, _)| device.user).collect()
    }

    /// Only those who have a device there whose app is connected at this moment. A lost
    /// connection keeps its place in the call for a while.
    pub fn connected_in(&self, channel_id: Uuid) -> HashSet<Uuid> {
        let places = self.whispers.as_ref().map(|all| lock(all).places(channel_id));
        let places = places.unwrap_or_default().into_iter();
        places.filter(|(_, place)| place.line.is_some()).map(|(device, _)| device.user).collect()
    }

    /// True if this device is in the group of that call, and not only on its way in.
    pub fn is_member(&self, (user, session): (Uuid, Uuid), channel_id: Uuid) -> bool {
        let device = Device { user, session };
        self.whispers.as_ref().is_some_and(|all| lock(all).is_member(device, channel_id))
    }

    /// True while this device may see a share in this channel, by its keys.
    pub fn is_viewer(&self, (user, session): (Uuid, Uuid), channel_id: Uuid) -> bool {
        let device = Device { user, session };
        self.watching.as_ref().is_some_and(|all| lock(all).is_viewer(device, channel_id))
    }

    /// True while this device shares its screen in this channel, by its keys.
    pub fn is_sharer(&self, (user, session): (Uuid, Uuid), channel_id: Uuid) -> bool {
        let device = Device { user, session };
        self.watching.as_ref().is_some_and(|all| lock(all).is_sharer(device, channel_id))
    }

    /// True while this device shares a stream here that does not need the call.
    pub fn streams(&self, (user, session): (Uuid, Uuid), channel_id: Uuid) -> bool {
        let device = Device { user, session };
        self.watching.as_ref().is_some_and(|all| lock(all).streams(device, channel_id))
    }

    /// The channel, stream, user and watch group of every stream.
    pub fn running_streams(&self) -> Vec<(Uuid, Uuid, Uuid, Uuid)> {
        self.watching.as_ref().map(|all| lock(all).running()).unwrap_or_default()
    }

    /// Who sees the picture of this stream now. `None` while nothing of it is shared.
    pub fn audience(&self, stream_id: Uuid) -> Option<Audience> {
        lock(self.watching.as_ref()?).audience(stream_id)
    }

    /// Ends what is shared of these streams.
    pub fn end_streams(&self, ids: &[Uuid]) {
        self.watch(|all| all.end_streams(ids));
    }

    /// What apps check the server's signatures with.
    pub fn server_key(&self) -> Option<Bytes> {
        self.server.as_ref().map(|server| server.public().to_vec().into())
    }

    /// The channel, user and watch group of everyone who shares a screen.
    pub fn shares(&self) -> Vec<(Uuid, Uuid, Uuid)> {
        self.watching.as_ref().map(|all| lock(all).shares()).unwrap_or_default()
    }

    /// The same for terminals.
    pub fn terminals(&self) -> Vec<(Uuid, Uuid, Uuid)> {
        self.watching.as_ref().map(|all| lock(all).terminals()).unwrap_or_default()
    }

    /// `None` unless this device shares or watches that terminal. The other half gives its
    /// messages, and ends when the device has no part in it any more.
    pub fn open_terminal(
        &self,
        (user, session): (Uuid, Uuid),
        group_id: Uuid,
    ) -> Option<(Part, mpsc::Receiver<Sealed>)> {
        let device = Device { user, session };
        self.watching.as_ref().and_then(|all| lock(all).open_terminal(device, group_id))
    }

    /// Passes on a message that this device sealed for `epoch` of its terminal.
    pub fn pass_on(
        &self,
        (user, session): (Uuid, Uuid),
        group_id: Uuid,
        epoch: u64,
        message: &Sealed,
    ) {
        let device = Device { user, session };
        if let Some(all) = &self.watching {
            lock(all).pass_on(device, group_id, epoch, message);
        }
    }

    /// True if this device is not a member of that call. False while that is not known,
    /// because this server has only just started.
    pub fn is_no_member(&self, device: (Uuid, Uuid), channel_id: Uuid) -> bool {
        // In this order, or a call that is read in between would be missed.
        self.is_complete.load(Ordering::Acquire) && !self.is_member(device, channel_id)
    }

    /// Changes something about the whispers, and sends what follows from it. The messages
    /// go out before anyone else can change something, so they stay in order.
    fn whisper<T>(&self, change: impl FnOnce(&mut Whispers) -> T) -> Option<T> {
        let mut whispers = lock(self.whispers.as_ref()?);
        let done = change(&mut whispers);
        for (line, group_id, say) in whispers.take_outbox() {
            if !self.is_guest(line) {
                self.send_any(line, &WhisperToApp { group_id, say });
            }
        }
        Some(done)
    }

    /// The same for the watch groups.
    fn watch<T>(&self, change: impl FnOnce(&mut Watching) -> T) -> Option<T> {
        let mut watching = lock(self.watching.as_ref()?);
        let done = change(&mut watching);
        for (line, group_id, say) in watching.take_outbox() {
            if matches!(say, WatchSay::WatchPointing { .. }) && self.is_behind(line) {
                continue;
            }
            if say.is_for_guests() || !self.is_guest(line) {
                self.send_any(line, &WatchToApp { group_id, say });
            }
        }
        Some(done)
    }

    fn send(&self, line: u64, room: Room, say: Say) {
        if say.is_for_guests() || !self.is_guest(line) {
            self.send_any(line, &ToApp { room, say });
        }
    }

    fn is_guest(&self, line: u64) -> bool {
        lock(&self.lines).get(&line).is_some_and(|to| to.is_guest)
    }

    /// Whether an app is so slow that it gets only what it can't do without.
    fn is_behind(&self, line: u64) -> bool {
        lock(&self.lines).get(&line).is_some_and(|to| to.sender.capacity() < QUEUE / 2)
    }

    fn send_any(&self, line: u64, message: &impl Serialize) {
        let Ok(text) = serde_json::to_string(message) else { return };
        let mut lines = lock(&self.lines);
        if lines.get(&line).is_some_and(|to| to.sender.try_send(text).is_err()) {
            lines.remove(&line);
        }
    }

    fn call(&self, room: Room) -> Loaded {
        Arc::clone(lock(&self.calls).entry(room).or_default())
    }

    /// Does something while nobody joins or leaves that call.
    pub async fn hold<T>(&self, room: Room, work: impl Future<Output = T>) -> T {
        let call = self.call(room);
        let _held = call.lock().await;
        work.await
    }

    /// Forgets calls that are over, unless someone is just using them.
    fn tidy(&self) {
        lock(&self.calls).retain(|_, call| {
            Arc::strong_count(call) > 1
                || !call.try_lock().is_ok_and(|call| call.as_ref().is_some_and(Call::is_over))
        });
    }
}

fn lock<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|e| e.into_inner())
}

/// Handles a message, if it is about a call. Anything unknown is ignored.
pub async fn receive(app: &App, line: &mut Line, text: &str) {
    let message: FromApp = match serde_json::from_str(text) {
        Ok(message) => message,
        Err(_) => return receive_whisper(app, line, text).await,
    };
    let (room, about) = (message.room, message.ask.name());
    if let Err(code) = handle(app, line, message).await {
        app.keys.send(line.id, room, Say::CallRefused { about, code });
    }
}

/// The same for a guest, who may say only some of it. Everything else is ignored, as if this
/// server did not know it.
pub async fn receive_from_guest(app: &App, line: &mut Line, text: &str) {
    if let Ok(message) = serde_json::from_str::<FromApp>(text) {
        let (room, about) = (message.room, message.ask.name());
        if message.ask.is_for_guests()
            && let Err(code) = handle(app, line, message).await
        {
            app.keys.send(line.id, room, Say::CallRefused { about, code });
        }
    } else if let Ok(message) = serde_json::from_str::<WatchFromApp>(text) {
        let (group_id, about) = (message.group_id, message.ask.name());
        if message.ask.is_for_guests()
            && let Err(code) = handle_watch(app, line, message).await
        {
            let say = WatchSay::WatchRefused { about, code };
            app.keys.send_any(line.id, &WatchToApp { group_id, say });
        }
    }
}

async fn receive_whisper(app: &App, line: &Line, text: &str) {
    let message: WhisperFromApp = match serde_json::from_str(text) {
        Ok(message) => message,
        Err(_) => return receive_watch(app, line, text).await,
    };
    let (group_id, about) = (message.group_id, message.ask.name());
    if let Err(code) = handle_whisper(app, line, message).await {
        let say = WhisperSay::WhisperRefused { about, code };
        app.keys.send_any(line.id, &WhisperToApp { group_id, say });
    }
}

async fn receive_watch(app: &App, line: &Line, text: &str) {
    let message: WatchFromApp = match serde_json::from_str(text) {
        Ok(message) => message,
        Err(_) => return refuse_broken(app, line, text),
    };
    let (group_id, about) = (message.group_id, message.ask.name());
    if let Err(code) = handle_watch(app, line, message).await {
        let say = WatchSay::WatchRefused { about, code };
        app.keys.send_any(line.id, &WatchToApp { group_id, say });
    }
}

fn refuse_broken(app: &App, line: &Line, text: &str) {
    let message: Value = serde_json::from_str(text).unwrap_or_default();
    let group_id = message["group_id"].as_str().and_then(|id| id.parse().ok());
    let about = WatchAsk::TYPES.into_iter().find(|name| message["type"] == *name);
    if let (Some(about), Some(group_id)) = (about, group_id) {
        let say = WatchSay::WatchRefused { about, code: Code::Invalid };
        return app.keys.send_any(line.id, &WatchToApp { group_id, say });
    }
    let about = WhisperAsk::TYPES.into_iter().find(|name| message["type"] == *name);
    if let (Some(about), Some(group_id)) = (about, group_id) {
        let say = WhisperSay::WhisperRefused { about, code: Code::Invalid };
        return app.keys.send_any(line.id, &WhisperToApp { group_id, say });
    }
    let about = Ask::TYPES.into_iter().find(|name| message["type"] == *name);
    let id = |field: &str| message[field].as_str().and_then(|id| id.parse().ok());
    let room = id("channel_id").map(Room::Channel);
    let room = room.or_else(|| id("conversation_id").map(Room::Conversation));
    if let (Some(about), Some(room)) = (about, room) {
        app.keys.send(line.id, room, Say::CallRefused { about, code: Code::Invalid });
    }
}

async fn handle(app: &App, line: &mut Line, message: FromApp) -> Result<(), Code> {
    let FromApp { room, ask } = message;
    let (from, device) = (line.id, line.device);
    check_pace(&app.limits, device.session, &ask)?;
    let Some(server) = &app.keys.server else { return Err(Code::Unavailable) };

    if let Ask::CallRecordStop { recording_id } = ask {
        app.keys.stop_recording(line, room, recording_id);
        return Ok(());
    }

    // Leaving is always allowed. For anything else, look at the permissions of this moment.
    if let Ask::CallLeave = ask {
        // Not for a call that this connection never used. Otherwise made-up ids would give
        // the server ever more calls to look after.
        if !line.calls.contains(&room) {
            return Err(Code::NotInCall);
        }
    } else {
        let allowed = permitted(app, room, &[device]).await.map_err(unavailable)?;
        if !allowed.is_some_and(|allowed| allowed.contains(&device)) {
            if let Ask::CallResume { .. } = ask {
                let ended = Say::CallEnded { group_id: None, reason: Reason::Removed };
                app.keys.send(from, room, ended);
                return Ok(());
            }
            return Err(Code::Forbidden);
        }
    }

    let mut shown = Vec::new();
    match ask {
        Ask::CallRecord { recording_id } => {
            let allowed = recording::is_allowed(app, room, device).await.map_err(unavailable)?;
            if !allowed {
                app.keys.stop_recording(line, room, recording_id);
                return Err(Code::Forbidden);
            }
            if !app.keys.is_recording(recording_id) {
                // Everyone in the call hears a sound.
                app.limits.call_change(device.session).map_err(|_| Code::SlowDown)?;
            }
            return app.keys.record(line, room, recording_id);
        }
        Ask::CallRecordSeen { recording_id } => {
            return app.keys.saw_recording(line, room, recording_id);
        }
        Ask::CallJoin { .. } => shown = app.keys.show_recordings(line, room, true),
        Ask::CallResume { .. } => shown = app.keys.show_recordings(line, room, false),
        _ => {}
    }

    let call = app.keys.call(room);
    let mut call = call.lock().await;
    let now = Instant::now();
    let current = open(&app.db, &mut call, room, server, now).await.map_err(unavailable)?;
    match ask {
        Ask::CallLeave => line.calls.remove(&room),
        _ => line.calls.insert(room),
    };
    if line.is_guest {
        current.note_guest(device.user);
    }
    let is_joining = matches!(ask, Ask::CallJoin { .. });
    if let (Room::Conversation(id), true) = (room, is_joining) {
        direct::check_pace(app, device.user, id).map_err(|_| Code::SlowDown)?;
    }
    let done = match ask {
        Ask::CallJoin { key_package } => current.join(from, device, key_package, now),
        Ask::CallLeave => current.leave(from, device, now),
        Ask::CallGroupCreated { group_id, group_info } => {
            current.group_created(from, device, group_id, &group_info, now)
        }
        Ask::CallCommit { group_id, epoch, commit, welcome } => {
            current.commit(from, device, (group_id, epoch), commit, welcome, now)
        }
        Ask::CallReady { group_id, epoch } => current.ready(from, device, (group_id, epoch)),
        Ask::CallRejected { group_id, epoch, what } => {
            current.rejected(from, device, (group_id, epoch), what, now)
        }
        Ask::CallOutOfStep { group_id } => current.out_of_step(from, device, group_id, now),
        Ask::CallResume { group_id, epoch, confirmation_tag } => {
            current.resume(from, device, (group_id, epoch), &confirmation_tag, now);
            Ok(())
        }
        // Handled above.
        Ask::CallRecord { .. } | Ask::CallRecordStop { .. } | Ask::CallRecordSeen { .. } => Ok(()),
    };
    if let (Room::Conversation(id), true, true) = (room, is_joining, done.is_ok()) {
        direct::start_ringing(app, id, device.user).await;
    }
    finish(app, &mut call, room).await;
    app.keys.correct_recordings(line, room, &shown);
    done
}

async fn handle_whisper(app: &App, line: &Line, message: WhisperFromApp) -> Result<(), Code> {
    let WhisperFromApp { group_id, ask } = message;
    let (from, device, now) = (line.id, line.device, Instant::now());
    app.limits.whisper_message(device.session).map_err(|_| Code::SlowDown)?;
    if matches!(
        ask,
        WhisperAsk::WhisperStart { .. }
            | WhisperAsk::WhisperChoose { .. }
            | WhisperAsk::WhisperRejected { .. }
            | WhisperAsk::WhisperOutOfStep
    ) {
        // These make others do work.
        app.limits.whisper_change(device.session).map_err(|_| Code::SlowDown)?;
    }
    let keys = &app.keys;
    let in_call = keys.whisper(|all| (all.require_call(from, device), all.calls_of(device)));
    let (in_call, speaker_in) = in_call.ok_or(Code::Unavailable)?;
    in_call?;

    let mut asks_people = false;
    let done = match ask {
        WhisperAsk::WhisperStart { channel_id, to, group_info, again } => {
            let people = HashSet::new();
            let question = Question { group_id, channel_id, speaker: device, speaker_in, people };
            let answers = look_up(app, &[question]).await.map_err(unavailable)?;
            if answers.groups.get(&group_id) != Some(&None) {
                return Err(Code::Forbidden);
            }
            asks_people = true;
            let target = (channel_id, to, again);
            keys.whisper(|all| all.start(from, device, group_id, target, &group_info, now))
        }
        WhisperAsk::WhisperChoose { to } => {
            asks_people = true;
            keys.whisper(|all| all.choose(from, device, group_id, to, now))
        }
        WhisperAsk::WhisperLetIn { packages } => {
            keys.whisper(|all| all.let_in(from, device, group_id, &packages, now))
        }
        WhisperAsk::WhisperCommit { epoch, commit, welcome } => {
            let about = (group_id, epoch);
            keys.whisper(|all| all.commit(from, device, about, commit, welcome, now))
        }
        WhisperAsk::WhisperAccept { key_package } => {
            keys.whisper(|all| all.accept(from, device, group_id, key_package))
        }
        WhisperAsk::WhisperLeave => keys.whisper(|all| all.leave(from, device, group_id, now)),
        WhisperAsk::WhisperRejected { epoch, what } => {
            keys.whisper(|all| all.rejected(from, device, (group_id, epoch), what, now))
        }
        WhisperAsk::WhisperOutOfStep => {
            keys.whisper(|all| all.out_of_step(from, device, group_id, now))
        }
        WhisperAsk::WhisperResume { epoch, confirmation_tag } => keys.whisper(|all| {
            all.resume(from, device, (group_id, epoch), &confirmation_tag, now);
            Ok(())
        }),
    };
    done.unwrap_or(Err(Code::Unavailable))?;
    if asks_people && let Err(error) = check_whispers(app, Some(group_id)).await {
        // The next round, within a second, tries again.
        tracing::warn!(?error, "could not look up who accepts a whisper");
    }
    Ok(())
}

async fn handle_watch(app: &App, line: &Line, message: WatchFromApp) -> Result<(), Code> {
    let WatchFromApp { group_id, ask } = message;
    let (from, device, now) = (line.id, line.device, Instant::now());
    if let WatchAsk::WatchPoint { message } = ask {
        // There are many, and the next one makes up for any that is lost.
        if app.limits.watch_point(device.session).is_err() {
            return Ok(());
        }
        let done = app.keys.watch(|all| all.point(from, device, group_id, message));
        return done.unwrap_or(Ok(()));
    }
    app.limits.watch_message(device.session).map_err(|_| Code::SlowDown)?;
    if matches!(
        ask,
        WatchAsk::WatchStart { .. }
            | WatchAsk::WatchStartTerminal { .. }
            | WatchAsk::WatchAsk { .. }
    ) {
        // These make others do work.
        app.limits.watch_change(device.session).map_err(|_| Code::SlowDown)?;
    }
    let keys = &app.keys;
    let done = match ask {
        WatchAsk::WatchStart { room, group_info, without, stream_id, outside } => {
            require_sharing(app, room, device, stream_id.is_some()).await?;
            if outside && stream_id.is_none() {
                return Err(Code::Invalid);
            }
            if let Some(id) = stream_id
                && !streams::is_running(&app.db, id, (device.user, device.session), room.id())
                    .await
                    .map_err(unavailable)?
            {
                return Err(Code::Forbidden);
            }
            let info = &group_info;
            let taken_out = without;
            let is_terminal = false;
            let new = Start { group_id, room, info, taken_out, stream_id, outside, is_terminal };
            keys.watch(|all| all.start(from, device, new, now))
        }
        WatchAsk::WatchStartTerminal { channel_id, group_info, without } => {
            let room = Room::Channel(channel_id);
            require_sharing(app, room, device, false).await?;
            let new = Start {
                group_id,
                room,
                info: &group_info,
                taken_out: without,
                stream_id: None,
                outside: false,
                is_terminal: true,
            };
            keys.watch(|all| all.start(from, device, new, now))
        }
        WatchAsk::WatchAsk { key_package, formats, points } => {
            return ask_to_watch(app, line, group_id, (key_package, formats, points)).await;
        }
        WatchAsk::WatchLetIn { packages } => {
            keys.watch(|all| all.let_in(from, device, group_id, &packages, now))
        }
        WatchAsk::WatchTakeOut { user_id } => {
            keys.watch(|all| all.take_out(from, device, group_id, user_id, now))
        }
        WatchAsk::WatchCommit { epoch, commit, welcome } => {
            let about = (group_id, epoch);
            keys.watch(|all| all.commit(from, device, about, commit, welcome, now))
        }
        WatchAsk::WatchReady { epoch } => {
            keys.watch(|all| all.ready(from, device, (group_id, epoch)))
        }
        WatchAsk::WatchSending { epoch } => {
            keys.watch(|all| all.sending(from, device, (group_id, epoch)))
        }
        WatchAsk::WatchLetPoint { device: pointer, message } => {
            let pointer = pointer.as_deref();
            keys.watch(|all| all.let_point(from, device, group_id, pointer, message))
        }
        WatchAsk::WatchPoint { .. } => return Ok(()),
        WatchAsk::WatchLeave => keys.watch(|all| all.leave(from, device, group_id, now)),
        WatchAsk::WatchResume { epoch, confirmation_tag } => keys.watch(|all| {
            all.resume(from, device, (group_id, epoch), &confirmation_tag, now);
            Ok(())
        }),
    };
    done.unwrap_or(Err(Code::Unavailable))
}

async fn ask_to_watch(
    app: &App,
    line: &Line,
    group_id: Uuid,
    package: (Bytes, Formats, bool),
) -> Result<(), Code> {
    let device = line.device;
    let room = app.keys.watch(|all| all.room_of(group_id)).ok_or(Code::Unavailable)?;
    let mut rights = None;
    if line.is_guest
        && !room.is_some_and(|room| app.keys.is_in_call((device.user, device.session), room.id()))
    {
        // They may watch only as someone in the call, whom everyone sees there.
        return Err(Code::NotInCall);
    }
    if let Some(room) = room {
        rights = find_rights(app, room, &[device]).await.map_err(unavailable)?;
    }
    let own = rights.as_ref().and_then(|rights| rights.of(device));
    let own = own.filter(|own| own.contains(Permissions::VIEW_CHANNEL));
    let reason = match (rights, own) {
        (Some(rights), Some(own)) if own.contains(Permissions::CONNECT) => {
            let (from, limit, now) = (line.id, rights.max_viewers, Instant::now());
            let ask = |all: &mut Watching| {
                all.room_of(group_id)?;
                Some(all.ask(from, device, group_id, package, limit, now))
            };
            match app.keys.watch(ask).flatten() {
                Some(done) => return done,
                // It ended just now.
                None => WatchEnd::Gone,
            }
        }
        (_, Some(_)) => WatchEnd::Removed,
        // The same for a share that is not there and one that this person can't see.
        _ => WatchEnd::Gone,
    };
    let say = WatchSay::WatchEnded { reason };
    app.keys.send_any(line.id, &WatchToApp { group_id, say });
    Ok(())
}

async fn require_sharing(
    app: &App,
    room: Room,
    device: Device,
    is_stream: bool,
) -> Result<(), Code> {
    let rights = find_rights(app, room, &[device]).await.map_err(unavailable)?;
    let own = rights.and_then(|rights| rights.of(device));
    if own.is_some_and(|own| own.contains(to_share(is_stream))) {
        Ok(())
    } else {
        Err(Code::Forbidden)
    }
}

fn to_share(is_stream: bool) -> Permissions {
    if is_stream { Permissions::STREAM } else { Permissions::SHARE_IN_CALL }
}

/// Brings every watch group in line with what people may do at this moment.
async fn check_watching(app: &App) -> Result<()> {
    let questions = app.keys.watch(|all| all.questions()).unwrap_or_default();
    let mut done = Ok(());
    for question in questions {
        let mut devices = question.viewers;
        devices.push(question.sharer);
        let rights = match find_rights(app, question.room, &devices).await {
            Ok(rights) => rights,
            Err(error) => {
                // Try all of them, even when one fails.
                done = Err(error);
                continue;
            }
        };
        let answer = rights.map(|rights| {
            let refused = devices.into_iter().filter(|device| {
                let needed = if *device == question.sharer {
                    to_share(question.is_stream)
                } else {
                    Permissions::CONNECT
                };
                !rights.of(*device).is_some_and(|own| own.contains(needed))
            });
            Answer { refused: refused.collect(), limit: rights.max_viewers }
        });
        let group_id = question.group_id;
        app.keys.watch(|all| all.apply(group_id, answer.as_ref(), Instant::now()));
    }
    done
}

/// Brings one whisper group, or all of them, in line with what people may do and want.
async fn check_whispers(app: &App, only: Option<Uuid>) -> Result<()> {
    let _alone = app.keys.looking_up.lock().await;
    let questions = app.keys.whisper(|all| all.questions(only)).unwrap_or_default();
    if !questions.is_empty() {
        let answers = look_up(app, &questions).await?;
        app.keys.whisper(|all| all.apply(&answers, Instant::now()));
    }
    Ok(())
}

async fn look_up(app: &App, questions: &[Question]) -> Result<Answers> {
    let mut db = app.db.acquire().await?;
    let sessions: HashSet<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT user_id, id FROM sessions WHERE id = ANY($1) AND expires_at > now()",
    )
    .bind(questions.iter().map(|q| q.speaker.session).collect::<Vec<_>>())
    .fetch_all(&mut *db)
    .await?
    .into_iter()
    .collect();
    let channels = questions.iter().flat_map(|q| q.speaker_in.iter().chain([&q.channel_id]));
    let servers: HashMap<Uuid, Uuid> = sqlx::query_as::<_, (Uuid, Uuid)>(
        "SELECT id, server_id FROM channels WHERE id = ANY($1) AND kind = 'voice'",
    )
    .bind(channels.copied().collect::<Vec<_>>())
    .fetch_all(&mut *db)
    .await?
    .into_iter()
    .collect();

    let mut answers = Answers::default();
    let mut known = HashMap::new();
    for question in questions {
        let speaker = question.speaker;
        let server = servers.get(&question.channel_id);
        // Someone who moves is in no call for a moment.
        let mut calls = question.speaker_in.iter().map(|id| servers.get(id));
        let refused = if let Some(&server) = server
            && sessions.contains(&(speaker.user, speaker.session))
            && (question.speaker_in.is_empty() || calls.any(|call| call == Some(&server)))
        {
            let access = match known.entry((server, speaker.user)) {
                Entry::Occupied(found) => found.into_mut(),
                Entry::Vacant(empty) => {
                    empty.insert(Access::find(&mut db, server, speaker.user).await?)
                }
            };
            let may = access.as_ref().is_some_and(|a| a.may_whisper_to(question.channel_id))
                && !app.rounds.mutes_anywhere(speaker.user, Instant::now());
            (!may).then_some(WhisperEnd::Removed)
        } else {
            Some(WhisperEnd::Removed)
        };
        answers.groups.insert(question.group_id, refused);
    }
    find_willing(&mut db, questions, &mut answers).await?;
    for question in questions {
        let Some(server) = servers.get(&question.channel_id) else { continue };
        let Some(Some(speaker)) = known.get(&(*server, question.speaker.user)) else { continue };
        // Like those who don't accept it, so that the speaker is not told who they are.
        let people: Vec<Uuid> = question.people.iter().copied().collect();
        let out = protection::out_of_reach(
            &mut db,
            speaker,
            &people,
            protection::Act::Whisper,
            question.channel_id,
        )
        .await?;
        for listener in out {
            answers.accepts.remove(&(question.group_id, listener));
        }
    }
    Ok(answers)
}

/// Finds who accepts whispers from whom.
async fn find_willing(
    db: &mut PgConnection,
    questions: &[Question],
    answers: &mut Answers,
) -> Result<()> {
    let listeners: HashSet<Uuid> = questions.iter().flat_map(|q| &q.people).copied().collect();
    if listeners.is_empty() {
        return Ok(());
    }
    let listeners: Vec<Uuid> = listeners.into_iter().collect();
    let willing: HashSet<Uuid> =
        sqlx::query_scalar("SELECT id FROM users WHERE id = ANY($1) AND accepts_whispers")
            .bind(&listeners)
            .fetch_all(&mut *db)
            .await?
            .into_iter()
            .collect();
    let blocked: HashSet<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT user_id, blocked_id FROM whisper_blocks
         WHERE user_id = ANY($1) AND blocked_id = ANY($2)",
    )
    .bind(&listeners)
    .bind(questions.iter().map(|q| q.speaker.user).collect::<Vec<_>>())
    .fetch_all(db)
    .await?
    .into_iter()
    .collect();
    for question in questions {
        let pairs = question.people.iter().map(|listener| (*listener, question.speaker.user));
        let accepts = pairs.filter(|pair| willing.contains(&pair.0) && !blocked.contains(pair));
        let accepts = accepts.map(|(listener, _)| (question.group_id, listener));
        answers.accepts.extend(accepts);
    }
    Ok(())
}

/// Those that can make everyone else do work get a limit of their own.
fn check_pace(limits: &Limits, session: Uuid, ask: &Ask) -> Result<(), Code> {
    limits.call_message(session).map_err(|_| Code::SlowDown)?;
    match ask {
        Ask::CallJoin { .. } | Ask::CallOutOfStep { .. } | Ask::CallRejected { .. } => {
            limits.call_change(session).map_err(|_| Code::SlowDown)
        }
        _ => Ok(()),
    }
}

fn unavailable(error: Error) -> Code {
    tracing::warn!(?error, "could not handle a call key message");
    Code::Unavailable
}

/// Reads the saved copy of a call, the first time that someone needs it.
async fn open<'a>(
    db: &PgPool,
    call: &'a mut Option<Call>,
    room: Room,
    server: &Arc<ServerKey>,
    now: Instant,
) -> Result<&'a mut Call> {
    if call.is_none() {
        let query = match room {
            Room::Channel(_) => "SELECT state FROM call_groups WHERE channel_id = $1",
            Room::Conversation(_) => {
                "SELECT state FROM direct_call_groups WHERE conversation_id = $1"
            }
        };
        let saved: Option<Vec<u8>> =
            sqlx::query_scalar(query).bind(room.id()).fetch_optional(db).await?;
        let server = Arc::clone(server);
        *call = Some(match saved.map(|saved| serde_json::from_slice::<Saved>(&saved)) {
            None => Call::new(server),
            Some(Ok(saved)) => Call::load(server, saved, now),
            Some(Err(_)) => {
                tracing::warn!("a saved call was damaged");
                Call::new(server)
            }
        });
    }
    // Always there: filled in just above.
    Ok(call.get_or_insert_with(|| Call::new(Arc::clone(server))))
}

/// Stores what changed, and only then tells the apps. Otherwise a restart could bring
/// back a group that everyone else has already left behind.
async fn finish(app: &App, call: &mut Option<Call>, room: Room) {
    let Some(current) = call else { return };
    let saved = match current.take_unsaved() {
        None => Ok(()),
        Some(state) => save(&app.db, room, state).await,
    };
    let outbox = current.take_outbox();
    if let Err(error) = saved {
        tracing::warn!(?error, "could not save a call, going back to the last saved copy");
        // Everyone connects again, and carries on from the saved copy.
        let mut lines = lock(&app.keys.lines);
        for line in current.connections().chain(outbox.iter().map(|(line, _)| *line)) {
            lines.remove(&line);
        }
        *call = None;
        return;
    }
    for (line, say) in outbox {
        app.keys.send(line, room, say);
    }
    let id = room.id();
    app.keys.whisper(|all| all.set_call(id, current.places(), Instant::now()));
    app.keys.follow_call(room);
    let people = app.keys.people_in(id);
    app.priority.keep_only(id, |device| app.keys.is_in_call(device, id));
    rounds::follow(app, id, &HashSet::new());
    app.tables.follow(id, &people, Instant::now());
    app.waiting_lists.follow(id, &people, Instant::now());
    app.signs.keep_only(id, &people);
    app.lines.keep_only(id, &people);
    knocks::update(app, id, &people);
    if let Room::Conversation(id) = room {
        direct::follow_call(app, id, &people).await;
    }
    app.keys.watch(|all| all.set_call(id, current.places(), Instant::now()));
    let removing = current.being_removed();
    if removing.is_empty() {
        lock(&app.keys.removing).remove(&id);
    } else {
        lock(&app.keys.removing).insert(id, removing);
    }
}

async fn save(db: &PgPool, room: Room, state: Option<Saved>) -> Result<()> {
    let (delete, insert) = match room {
        Room::Channel(_) => (
            "DELETE FROM call_groups WHERE channel_id = $1",
            "INSERT INTO call_groups (channel_id, state) VALUES ($1, $2)
             ON CONFLICT (channel_id) DO UPDATE SET state = $2",
        ),
        Room::Conversation(_) => (
            "DELETE FROM direct_call_groups WHERE conversation_id = $1",
            "INSERT INTO direct_call_groups (conversation_id, state) VALUES ($1, $2)
             ON CONFLICT (conversation_id) DO UPDATE SET state = $2",
        ),
    };
    let query = match state {
        None => sqlx::query(delete).bind(room.id()),
        Some(state) => sqlx::query(insert)
            .bind(room.id())
            .bind(serde_json::to_vec(&state).map_err(|e| Error::Internal(e.to_string()))?),
    };
    query.execute(db).await?;
    Ok(())
}

/// Every call that was saved.
async fn saved(db: &PgPool) -> Result<Vec<Room>> {
    let channels: Vec<Uuid> =
        sqlx::query_scalar("SELECT channel_id FROM call_groups").fetch_all(db).await?;
    let conversations: Vec<Uuid> =
        sqlx::query_scalar("SELECT conversation_id FROM direct_call_groups").fetch_all(db).await?;
    let channels = channels.into_iter().map(Room::Channel);
    Ok(channels.chain(conversations.into_iter().map(Room::Conversation)).collect())
}

pub async fn disconnect(app: &App, line: Line) {
    lock(&app.keys.lines).remove(&line.id);
    app.keys.end_recordings_on(line.id);
    for room in line.calls {
        // One that is gone from the list is over.
        let Some(call) = lock(&app.keys.calls).get(&room).cloned() else { continue };
        let mut call = call.lock().await;
        if let Some(current) = call.as_mut() {
            current.disconnected(line.id, Instant::now());
        }
        finish(app, &mut call, room).await;
    }
    app.keys.whisper(|all| all.disconnected(line.id, Instant::now()));
    app.keys.watch(|all| all.disconnected(line.id, Instant::now()));
}

/// Keeps calls going, and in line with what people may do, for ever.
pub async fn watch(app: App) {
    let Some(server) = app.keys.server.clone() else { return };
    let mut ticks = time::interval(Duration::from_secs(1));
    ticks.set_missed_tick_behavior(time::MissedTickBehavior::Delay);
    let mut looked = false;
    loop {
        ticks.tick().await;
        if !looked {
            // Calls from before the restart.
            let found = async {
                direct::stop_all_ringing(&app.db).await?;
                saved(&app.db).await
            };
            match found.await {
                Ok(rooms) => {
                    looked = true;
                    for room in rooms {
                        app.keys.call(room);
                    }
                }
                Err(error) => tracing::warn!(?error, "could not look for saved calls"),
            }
        }
        let calls: Vec<(Room, Loaded)> =
            lock(&app.keys.calls).iter().map(|(room, call)| (*room, Arc::clone(call))).collect();
        let mut all_read = looked;
        for (room, call) in calls {
            let mut call = call.lock().await;
            if let Err(error) = tick(&app, &server, &mut call, room).await {
                all_read = false;
                tracing::warn!(?error, "could not check a call, trying again");
            }
        }
        if all_read {
            app.keys.is_complete.store(true, Ordering::Release);
        }
        app.keys.tidy();
        app.keys.whisper(|all| all.tick(Instant::now()));
        if let Err(error) = recording::check(&app).await {
            tracing::warn!(?error, "could not check who may record, trying again");
        }
        if let Err(error) = check_whispers(&app, None).await {
            tracing::warn!(?error, "could not check the whispers, trying again");
        }
        app.keys.watch(|all| all.tick(Instant::now()));
        if let Err(error) = check_watching(&app).await {
            tracing::warn!(?error, "could not check who watches, trying again");
        }
    }
}

async fn tick(
    app: &App,
    server: &Arc<ServerKey>,
    call: &mut Option<Call>,
    room: Room,
) -> Result<()> {
    let now = Instant::now();
    let current = open(&app.db, call, room, server, now).await?;
    knocks::end_refused(app, room.id()).await?;
    let mut rights = find_rights(app, room, &current.devices()).await?;
    if let Some(rights) = &mut rights {
        let has_host = current.connected().any(|device| rights.is_host(*device));
        if app.knocks.end_without_host(room.id(), has_host, now) {
            rights.visitors.clear();
        }
    }
    match rights {
        Some(rights) => current.keep_only(&rights.in_call(), now),
        None => current.end(Reason::ChannelDeleted),
    }
    if let Room::Conversation(id) = room {
        direct::check_ringing(app, id).await?;
    }
    finish(app, call, room).await;
    Ok(())
}

/// Which of these devices may be in the call at this moment. `None` if there is no such
/// voice channel or conversation.
async fn permitted(app: &App, room: Room, devices: &[Device]) -> Result<Option<HashSet<Device>>> {
    let rights = find_rights(app, room, devices).await?;
    Ok(rights.map(|rights| rights.in_call()))
}

/// What some devices may do in one call at this moment.
struct Rights {
    /// Those that are signed in, and whose owner is a member of the server. Those of guests too,
    /// while their pass lasts.
    devices: HashMap<Device, Permissions>,
    /// Those that may be in the call only because someone let them in. This counts for the
    /// call and nothing else.
    visitors: HashSet<Device>,
    /// Those with a guest pass, who are no hosts to a visitor.
    guests: HashSet<Device>,
    max_viewers: usize,
}

impl Rights {
    fn of(&self, device: Device) -> Option<Permissions> {
        self.devices.get(&device).copied()
    }

    /// Whether its owner belongs in the call without anyone's help.
    fn is_host(&self, device: Device) -> bool {
        !self.guests.contains(&device) && self.may_connect(device)
    }

    fn may_connect(&self, device: Device) -> bool {
        self.of(device).is_some_and(|own| own.contains(Permissions::CONNECT))
    }

    /// Those that may be in the call.
    fn in_call(&self) -> HashSet<Device> {
        let own = self.devices.keys().copied().filter(|device| self.may_connect(*device));
        own.chain(self.visitors.iter().copied()).collect()
    }
}

/// `None` if there is no such voice channel or conversation.
async fn find_rights(app: &App, room: Room, devices: &[Device]) -> Result<Option<Rights>> {
    let mut db = app.db.acquire().await?;
    let channel_id = match room {
        Room::Channel(id) => id,
        Room::Conversation(id) => return find_private_rights(&mut db, id, devices).await,
    };
    let found: Option<(Uuid, i32, bool)> = sqlx::query_as(
        "SELECT s.id, s.max_viewers, c.allows_visitors FROM channels c
         JOIN servers s ON s.id = c.server_id
         WHERE c.id = $1 AND c.kind = 'voice'",
    )
    .bind(channel_id)
    .fetch_optional(&mut *db)
    .await?;
    let Some((server_id, max_viewers, allows_visitors)) = found else { return Ok(None) };
    let sessions: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT user_id, id FROM sessions WHERE id = ANY($1) AND expires_at > now()",
    )
    .bind(devices.iter().map(|device| device.session).collect::<Vec<_>>())
    .fetch_all(&mut *db)
    .await?;
    let mut people = HashMap::new();
    let known: HashSet<Uuid> = sessions.iter().map(|(_, session)| *session).collect();
    let others: Vec<Uuid> =
        devices.iter().map(|d| d.session).filter(|session| !known.contains(session)).collect();
    let mut devices = HashMap::new();
    let mut visitors = HashSet::new();
    let mut with_pass = HashSet::new();
    for ((user, session), guest) in guests::rights(app, &mut db, &others).await? {
        let device = Device { user, session };
        devices.insert(device, guest.in_channel(channel_id));
        with_pass.insert(device);
    }
    for (user, session) in sessions {
        if let Entry::Vacant(empty) = people.entry(user) {
            let access = Access::find(&mut db, server_id, user).await?;
            let is_let_in = allows_visitors && app.knocks.is_visitor(channel_id, user);
            empty.insert(access.map(|access| {
                (access.channel(channel_id), access.may_be_in_call(channel_id, is_let_in))
            }));
        }
        if let Some((own, may_be_in_call)) = people[&user] {
            let device = Device { user, session };
            devices.insert(device, own);
            if may_be_in_call && !own.contains(Permissions::CONNECT) {
                visitors.insert(device);
            }
        }
    }
    let max_viewers = max_viewers.try_into().unwrap_or(0);
    Ok(Some(Rights { devices, visitors, guests: with_pass, max_viewers }))
}

/// The same in a private conversation, where everyone may do the same.
async fn find_private_rights(
    db: &mut PgConnection,
    id: Uuid,
    devices: &[Device],
) -> Result<Option<Rights>> {
    if !direct::is_there(db, id).await? {
        return Ok(None);
    }
    let asked: Vec<_> = devices.iter().map(|device| (id, device.session)).collect();
    let members = direct::may_call(db, &asked).await?;
    let may = |device: &&Device| members.contains(&(id, device.user, device.session));
    let devices = devices.iter().filter(may).map(|d| (*d, direct::CALL_RIGHTS)).collect();
    // Nobody knocks there, and nobody comes with a pass.
    let (visitors, guests) = (HashSet::new(), HashSet::new());
    Ok(Some(Rights { devices, visitors, guests, max_viewers: direct::MOST_DEVICES }))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::config::{CallConfig, Config};

    /// Otherwise one person could keep the server busy with calls that do not exist, while
    /// others wait to be taken out of real ones.
    #[sqlx::test]
    async fn leaving_made_up_calls_leaves_nothing_behind(db: PgPool) {
        let calls = CallConfig {
            public_url: String::new(),
            url: "http://127.0.0.1:9".into(),
            api_key: String::new(),
            api_secret: String::new(),
            signing_key: Some(rand::random()),
        };
        let listen = ([127, 0, 0, 1], 0).into();
        let config = Config {
            listen,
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
        let app = App::new(db, config);
        let (mut line, mut answers) = app.keys.connect(Uuid::now_v7(), Uuid::now_v7());
        for _ in 0..20 {
            let text = format!(r#"{{"type":"call_leave","channel_id":"{}"}}"#, Uuid::new_v4());
            receive(&app, &mut line, &text).await;
            let answer = answers.recv().await.unwrap();
            assert!(answer.contains("not_in_call"), "{answer}");
        }
        assert!(line.calls.is_empty() && lock(&app.keys.calls).is_empty());
        // Nor does one that has been forgotten since come back.
        line.calls.insert(Room::Channel(Uuid::new_v4()));
        disconnect(&app, line).await;
        assert!(lock(&app.keys.calls).is_empty());
    }
}
