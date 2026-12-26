//! Passes the messages that private calls need between apps, and keeps a copy of each
//! call's group so that a restart does not end it. This server can follow who is in a
//! group, but it never holds a key that decrypts a call.

mod call;
mod group;
mod wire;

use std::{
    collections::{HashMap, HashSet, hash_map::Entry},
    sync::{
        Arc, Mutex,
        atomic::{AtomicU64, Ordering},
    },
    time::{Duration, Instant},
};

use serde_json::Value;
use sqlx::PgPool;
use tokio::{sync::mpsc, time};
use uuid::Uuid;

use self::{
    call::{Call, Device, Saved},
    wire::{Ask, Code, FromApp, Reason, Say, ToApp},
};
use crate::{
    App,
    access::Access,
    error::{Error, Result},
    limits::Limits,
    permissions::Permissions,
};

pub use self::group::ServerKey;

/// Messages that may wait for one slow app before it has to connect again.
const QUEUE: usize = 256;

/// `None` until it has been read from the database.
type Loaded = Arc<tokio::sync::Mutex<Option<Call>>>;

#[derive(Default)]
pub struct Calls {
    server: Option<Arc<ServerKey>>,
    calls: Mutex<HashMap<Uuid, Loaded>>,
    lines: Mutex<HashMap<u64, mpsc::Sender<String>>>,
    /// The people in each call who have to go, but who still have its keys.
    removing: Mutex<HashMap<Uuid, HashSet<Uuid>>>,
    next_line: AtomicU64,
}

/// One live connection, as the calls see it.
pub struct Line {
    id: u64,
    device: Device,
    /// The calls it has said something about.
    calls: HashSet<Uuid>,
}

impl Calls {
    pub fn new(key: Option<[u8; 32]>) -> Self {
        Self { server: key.map(|key| Arc::new(ServerKey::new(key))), ..Self::default() }
    }

    /// The other half gives the messages to send. It ends when the app is too slow, and
    /// then the connection has to be closed.
    pub fn connect(&self, user: Uuid, session: Uuid) -> (Line, mpsc::Receiver<String>) {
        let id = self.next_line.fetch_add(1, Ordering::Relaxed);
        let (sender, receiver) = mpsc::channel(QUEUE);
        lock(&self.lines).insert(id, sender);
        (Line { id, device: Device { user, session }, calls: HashSet::new() }, receiver)
    }

    /// The channel and user of everyone who has to go, but who still has a call's keys.
    pub fn being_removed(&self) -> HashSet<(Uuid, Uuid)> {
        let removing = lock(&self.removing);
        removing.iter().flat_map(|(id, users)| users.iter().map(|user| (*id, *user))).collect()
    }

    fn send(&self, line: u64, channel_id: Uuid, say: Say) {
        let Ok(text) = serde_json::to_string(&ToApp { channel_id, say }) else { return };
        let mut lines = lock(&self.lines);
        if lines.get(&line).is_some_and(|sender| sender.try_send(text).is_err()) {
            lines.remove(&line);
        }
    }

    fn call(&self, channel_id: Uuid) -> Loaded {
        Arc::clone(lock(&self.calls).entry(channel_id).or_default())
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
        Err(_) => return refuse_broken(app, line, text),
    };
    let (channel_id, about) = (message.channel_id, message.ask.name());
    if let Err(code) = handle(app, line, message).await {
        app.keys.send(line.id, channel_id, Say::CallRefused { about, code });
    }
}

fn refuse_broken(app: &App, line: &Line, text: &str) {
    let message: Value = serde_json::from_str(text).unwrap_or_default();
    let about = Ask::TYPES.into_iter().find(|name| message["type"] == *name);
    let channel_id = message["channel_id"].as_str().and_then(|id| id.parse().ok());
    if let (Some(about), Some(channel_id)) = (about, channel_id) {
        app.keys.send(line.id, channel_id, Say::CallRefused { about, code: Code::Invalid });
    }
}

async fn handle(app: &App, line: &mut Line, message: FromApp) -> Result<(), Code> {
    let FromApp { channel_id, ask } = message;
    let (from, device) = (line.id, line.device);
    check_pace(&app.limits, device.session, &ask)?;
    let Some(server) = &app.keys.server else { return Err(Code::Unavailable) };

    // Leaving is always allowed. For anything else, look at the permissions of this moment.
    if let Ask::CallLeave = ask {
        // Not for a call that this connection never used. Otherwise made-up ids would give
        // the server ever more calls to look after.
        if !line.calls.contains(&channel_id) {
            return Err(Code::NotInCall);
        }
    } else {
        let allowed = permitted(app, channel_id, &[device]).await.map_err(unavailable)?;
        if !allowed.is_some_and(|allowed| allowed.contains(&device)) {
            if let Ask::CallResume { .. } = ask {
                let ended = Say::CallEnded { group_id: None, reason: Reason::Removed };
                app.keys.send(from, channel_id, ended);
                return Ok(());
            }
            return Err(Code::Forbidden);
        }
    }

    let call = app.keys.call(channel_id);
    let mut call = call.lock().await;
    let now = Instant::now();
    let current = open(&app.db, &mut call, channel_id, server, now).await.map_err(unavailable)?;
    match ask {
        Ask::CallLeave => line.calls.remove(&channel_id),
        _ => line.calls.insert(channel_id),
    };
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
    };
    finish(app, &mut call, channel_id).await;
    done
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
    channel_id: Uuid,
    server: &Arc<ServerKey>,
    now: Instant,
) -> Result<&'a mut Call> {
    if call.is_none() {
        let saved: Option<Vec<u8>> =
            sqlx::query_scalar("SELECT state FROM call_groups WHERE channel_id = $1")
                .bind(channel_id)
                .fetch_optional(db)
                .await?;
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
async fn finish(app: &App, call: &mut Option<Call>, channel_id: Uuid) {
    let Some(current) = call else { return };
    let saved = match current.take_unsaved() {
        None => Ok(()),
        Some(state) => save(&app.db, channel_id, state).await,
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
        app.keys.send(line, channel_id, say);
    }
    let removing = current.being_removed();
    if removing.is_empty() {
        lock(&app.keys.removing).remove(&channel_id);
    } else {
        lock(&app.keys.removing).insert(channel_id, removing);
    }
}

async fn save(db: &PgPool, channel_id: Uuid, state: Option<Saved>) -> Result<()> {
    let query = match state {
        None => sqlx::query("DELETE FROM call_groups WHERE channel_id = $1").bind(channel_id),
        Some(state) => sqlx::query(
            "INSERT INTO call_groups (channel_id, state) VALUES ($1, $2)
             ON CONFLICT (channel_id) DO UPDATE SET state = $2",
        )
        .bind(channel_id)
        .bind(serde_json::to_vec(&state).map_err(|e| Error::Internal(e.to_string()))?),
    };
    query.execute(db).await?;
    Ok(())
}

pub async fn disconnect(app: &App, line: Line) {
    lock(&app.keys.lines).remove(&line.id);
    for channel_id in line.calls {
        // One that is gone from the list is over.
        let Some(call) = lock(&app.keys.calls).get(&channel_id).cloned() else { continue };
        let mut call = call.lock().await;
        if let Some(current) = call.as_mut() {
            current.disconnected(line.id, Instant::now());
        }
        finish(app, &mut call, channel_id).await;
    }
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
            match sqlx::query_scalar("SELECT channel_id FROM call_groups").fetch_all(&app.db).await
            {
                Ok(ids) => {
                    looked = true;
                    for id in ids {
                        app.keys.call(id);
                    }
                }
                Err(error) => tracing::warn!(%error, "could not look for saved calls"),
            }
        }
        let calls: Vec<(Uuid, Loaded)> =
            lock(&app.keys.calls).iter().map(|(id, call)| (*id, Arc::clone(call))).collect();
        for (channel_id, call) in calls {
            let mut call = call.lock().await;
            if let Err(error) = tick(&app, &server, &mut call, channel_id).await {
                tracing::warn!(?error, "could not check a call, trying again");
            }
        }
        app.keys.tidy();
    }
}

async fn tick(
    app: &App,
    server: &Arc<ServerKey>,
    call: &mut Option<Call>,
    channel_id: Uuid,
) -> Result<()> {
    let now = Instant::now();
    let current = open(&app.db, call, channel_id, server, now).await?;
    match permitted(app, channel_id, &current.devices()).await? {
        Some(allowed) => current.keep_only(&allowed, now),
        None => current.end(Reason::ChannelDeleted),
    }
    finish(app, call, channel_id).await;
    Ok(())
}

/// Which of these devices may be in the call at this moment. `None` if there is no such
/// voice channel.
async fn permitted(
    app: &App,
    channel_id: Uuid,
    devices: &[Device],
) -> Result<Option<HashSet<Device>>> {
    let mut db = app.db.acquire().await?;
    let server_id: Option<Uuid> =
        sqlx::query_scalar("SELECT server_id FROM channels WHERE id = $1 AND kind = 'voice'")
            .bind(channel_id)
            .fetch_optional(&mut *db)
            .await?;
    let Some(server_id) = server_id else { return Ok(None) };
    let sessions: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT user_id, id FROM sessions WHERE id = ANY($1) AND expires_at > now()",
    )
    .bind(devices.iter().map(|device| device.session).collect::<Vec<_>>())
    .fetch_all(&mut *db)
    .await?;
    let mut people = HashMap::new();
    let mut allowed = HashSet::new();
    for (user, session) in sessions {
        if let Entry::Vacant(empty) = people.entry(user) {
            let access = Access::find(&mut db, server_id, user).await?;
            empty.insert(
                access.is_some_and(|a| a.channel(channel_id).contains(Permissions::CONNECT)),
            );
        }
        if people[&user] {
            allowed.insert(Device { user, session });
        }
    }
    Ok(Some(allowed))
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
            about: Default::default(),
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
        line.calls.insert(Uuid::new_v4());
        disconnect(&app, line).await;
        assert!(lock(&app.keys.calls).is_empty());
    }
}
