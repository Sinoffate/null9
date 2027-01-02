//! Sends changes to connected apps as they happen, and lets an app that lost its
//! connection continue from the last event it saw.

use std::{
    collections::{BTreeSet, HashMap, HashSet},
    sync::{Arc, Mutex},
    time::Duration,
};

use ::time::OffsetDateTime;
use axum::{
    extract::{
        WebSocketUpgrade,
        ws::{CloseFrame, Message as Frame, WebSocket, rejection::WebSocketUpgradeRejection},
    },
    response::Response,
};
use futures_util::{SinkExt, StreamExt, stream::SplitSink};
use serde::{Deserialize, Serialize};
use sqlx::PgPool;
use tokio::{sync::broadcast::error::RecvError, time};
use tracing::{Instrument, Span};
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    activity, ai,
    auth::Caller,
    batches::Batch,
    counters,
    direct::{self, News},
    error::{Error, Result},
    events::{self, Personal, Wake},
    game_votes, health, keys,
    messages::Message,
    own_login::ties::HOURS_WITHOUT,
    planned, players, pokes, predictions,
    presence::Present,
    quality::{self, Qualities},
    rounds, spots, statuses, stream_reactions, table,
    talking::{self, Talkers},
    typing::{self, Typing},
    videos, voice_state, waiting,
};

type State = axum::extract::State<App>;

const CONNECTIONS_PER_USER: usize = 20;
/// A call's commit and welcome have to fit, in base64.
pub const MESSAGE_BYTES: usize = 192 * 1024;
/// Every open connection holds this much all the time. Apps mostly send a line or two, and
/// longer messages are read in parts.
const READ_BYTES: usize = 4 * 1024;
/// How long an app has to say hello, or to take a message we send it.
const PATIENCE: Duration = Duration::from_secs(10);
pub const PING_EVERY: Duration = Duration::from_secs(30);
pub const SILENCE_LIMIT: Duration = Duration::from_secs(75);

// Close codes from 4000 up are ours to define.
const BAD_HELLO: (u16, &str) = (4000, "expected a resume message");
pub const SESSION_ENDED: (u16, &str) = (4001, "the session has ended");
const ACCOUNT_DELETED: (u16, &str) = (4002, "the account was deleted");
/// Until the login service can confirm the sign-in again.
const SESSION_RESTS: (u16, &str) = (4003, "the login service can't confirm the sign-in");
pub const RESTARTING: (u16, &str) = (1012, "the server is restarting");
pub const TRY_AGAIN: (u16, &str) = (1013, "try again");

/// The first message an app sends: the last event it saw in each server.
#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
enum FromApp {
    Resume {
        #[serde(default)]
        cursors: HashMap<Uuid, i64>,
        /// The app can show whose guest someone is. Apps from before call them "Someone".
        #[serde(default)]
        knows_guests: bool,
        /// Whether it knows the event `messages_deleted`. It gets a `resync` otherwise.
        #[serde(default)]
        knows_messages_deleted: bool,
    },
}

#[derive(Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
enum ToApp {
    /// Live updates have started, from these event numbers.
    Ready { cursors: HashMap<Uuid, i64> },
    /// Too much was missed. Load the server again, then carry on from `seq`.
    Resync { server_id: Uuid, seq: i64 },
    Event {
        server_id: Uuid,
        seq: i64,
        kind: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        user_id: Option<Uuid>,
        /// Set when the decisions of this channel changed.
        #[serde(skip_serializing_if = "Option::is_none", rename = "channel_id")]
        decided_in: Option<Uuid>,
        #[serde(skip_serializing_if = "Option::is_none")]
        message: Option<Arc<Message>>,
        #[serde(flatten)]
        task: Option<ChangedTask>,
        #[serde(flatten)]
        tournament: Option<ChangedTournament>,
        #[serde(flatten)]
        club: Option<ChangedClub>,
        #[serde(flatten)]
        deleted: Option<Deleted>,
        #[serde(flatten)]
        incident: Option<ChangedIncident>,
    },
    /// The person joined this server. Load it, then carry on from `seq`.
    Joined { server_id: Uuid, seq: i64 },
    /// The person is no longer in this server, or it was deleted.
    Removed { server_id: Uuid },
    /// Everyone online and in calls in this server, replacing what was sent before.
    Presence {
        server_id: Uuid,
        #[serde(flatten)]
        present: Arc<Present>,
    },
    /// Everyone talking in the calls of this server, replacing what was sent before.
    Talking { server_id: Uuid, channels: Arc<Talkers> },
    /// How the connections of the people in calls do, replacing what was sent before. Only
    /// for the owner and administrators.
    Connections { server_id: Uuid, channels: Arc<Qualities> },
    /// Someone else is typing, or stopped.
    Typing {
        user_id: Uuid,
        #[serde(flatten)]
        news: typing::News,
    },
    /// Emoji to show over a stream that this device watches, or that it sends.
    StreamReactions {
        #[serde(flatten)]
        news: stream_reactions::News,
    },
    /// All counters of a channel, replacing what was sent before.
    Counters { server_id: Uuid, channel_id: Uuid, counters: Arc<Vec<counters::Counter>> },
    /// The questions of a channel that wait for the AI, replacing what was sent before.
    AiQuestions { server_id: Uuid, channel_id: Uuid, questions: Arc<Vec<ai::Waiting>> },
    /// Who picks next in a channel changed. An app that shows it loads it again.
    PicksChanged { server_id: Uuid, channel_id: Uuid },
    /// What the people who run this machine should know, replacing what was sent before.
    Health { warnings: Arc<Vec<health::Warning>> },
    /// Someone wants this person's attention.
    Poke {
        #[serde(flatten)]
        news: Arc<pokes::News>,
    },
    /// Something that the people in this device's call do together started, changed or ended.
    RoundChanged { channel_id: Uuid, round: Box<rounds::Shown> },
    /// The waiting list of a call changed, or is over.
    WaitingListChanged {
        channel_id: Uuid,
        waiting_list: Option<Arc<waiting::Shown>>,
        /// This device is in the call, and its person just came in and has to say so.
        #[serde(skip_serializing_if = "std::ops::Not::not")]
        your_turn: bool,
    },
    /// A prediction that this device takes part in started, changed or ended.
    PredictionChanged { server_id: Uuid, channel_id: Uuid, prediction: predictions::Shown },
    /// Another device wants to connect directly.
    DirectSignal {
        #[serde(flatten)]
        news: Arc<direct::SignalNews>,
    },
    /// The login service hasn't confirmed this sign-in for almost a day. Without a yes, the
    /// session rests from then on. `None` once it did.
    SignInRests {
        #[serde(with = "::time::serde::rfc3339::option")]
        at: Option<OffsetDateTime>,
    },
    /// Something about an event that this person comes to.
    EventNotice {
        #[serde(flatten)]
        notice: planned::Notice,
    },
    /// Something about a game that this person is in for.
    PlayersNotice {
        #[serde(flatten)]
        notice: players::Notice,
    },
    /// A spot opened that this person stands by for.
    SpotNotice {
        #[serde(flatten)]
        notice: spots::Notice,
    },
    /// The result of a vote on a game night, or a tie that this person has to decide.
    GameVoteNotice {
        #[serde(flatten)]
        notice: game_votes::Notice,
    },
}

/// The app loads it again if it shows it.
#[derive(Serialize)]
struct ChangedTournament {
    channel_id: Uuid,
    tournament_id: Uuid,
}

/// The app loads it again if it shows it.
#[derive(Serialize)]
struct ChangedClub {
    channel_id: Uuid,
    club_id: Uuid,
}

/// The app loads it again if it shows it.
#[derive(Serialize)]
struct ChangedIncident {
    channel_id: Uuid,
    incident_id: Uuid,
}

/// The app loads it again if it shows it.
#[derive(Serialize)]
struct ChangedTask {
    channel_id: Uuid,
    task_id: Uuid,
}

/// Messages of one channel that were deleted together.
#[derive(Serialize)]
struct Deleted {
    channel_id: Uuid,
    message_ids: Vec<Uuid>,
    /// The threads that they were replies in.
    thread_root_ids: BTreeSet<Uuid>,
}

/// Counts open connections, so that one person cannot use them all up.
#[derive(Clone, Default)]
pub struct Connections(Arc<Mutex<HashMap<Uuid, usize>>>);

pub struct Slot(Connections, Uuid);

impl Connections {
    pub fn open(&self, user: Uuid) -> Result<Slot> {
        let mut open = self.0.lock().unwrap_or_else(|e| e.into_inner());
        let count = open.entry(user).or_default();
        if *count >= CONNECTIONS_PER_USER {
            return Err(Error::TooManyRequests);
        }
        *count += 1;
        Ok(Slot(self.clone(), user))
    }

    pub fn has(&self, user: Uuid) -> bool {
        self.0.lock().unwrap_or_else(|e| e.into_inner()).contains_key(&user)
    }

    /// Everyone with at least one open connection, and how many they have.
    pub fn people(&self) -> HashMap<Uuid, usize> {
        self.0.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }
}

impl Drop for Slot {
    fn drop(&mut self) {
        let mut open = self.0.0.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(count) = open.get_mut(&self.1) {
            *count -= 1;
            if *count == 0 {
                open.remove(&self.1);
            }
        }
    }
}

pub async fn connect(
    app: State,
    caller: Caller,
    upgrade: Result<WebSocketUpgrade, WebSocketUpgradeRejection>,
) -> Result<Response> {
    let app = app.0;
    let slot = app.connections.open(caller.user_id)?;
    accept(upgrade, slot, MESSAGE_BYTES, move |socket| run(app, caller, socket))
}

/// Holds `slot` for as long as `run` takes. No message from the app may be larger than
/// `most_bytes`.
pub fn accept<F: Future<Output = ()> + Send + 'static>(
    upgrade: Result<WebSocketUpgrade, WebSocketUpgradeRejection>,
    slot: Slot,
    most_bytes: usize,
    run: impl FnOnce(WebSocket) -> F + Send + 'static,
) -> Result<Response> {
    let upgrade = upgrade.map_err(|e| Error::Invalid(e.body_text()))?;
    let upgrade = upgrade.max_message_size(most_bytes).max_frame_size(most_bytes);
    let request = Span::current();
    Ok(upgrade.read_buffer_size(READ_BYTES).on_upgrade(move |socket| {
        async move {
            let _slot = slot;
            run(socket).await;
        }
        .instrument(request)
    }))
}

/// Why a connection ended.
pub enum End {
    /// There is nobody to tell. Says why, for the log.
    Gone(&'static str),
    Close((u16, &'static str)),
}

/// The app closed the connection, or it broke.
pub const LEFT: End = End::Gone("the app went away");
/// Nothing came from the app for too long.
pub const SILENT: End = End::Gone("the app went silent");
/// The app did not take what we sent it.
const STUCK: End = End::Gone("the app did not take a message");

impl End {
    /// Logs why the connection ended, but not whose it was.
    pub fn log(&self, kind: &'static str, opened: time::Instant) {
        let (code, why) = match self {
            End::Gone(why) => (None, *why),
            End::Close((code, why)) => (Some(*code), *why),
        };
        let seconds = opened.elapsed().as_secs();
        tracing::info!(kind, code, why, seconds, "live connection ended");
    }
}

impl From<Error> for End {
    fn from(error: Error) -> Self {
        if let Error::Internal(detail) = error {
            tracing::error!(detail, "live connection failed");
        }
        End::Close(TRY_AGAIN)
    }
}

impl From<sqlx::Error> for End {
    fn from(error: sqlx::Error) -> Self {
        Error::from(error).into()
    }
}

async fn run(app: App, caller: Caller, mut socket: WebSocket) {
    let opened = time::Instant::now();
    // Listen before looking at anything, so that no change falls in between.
    let mut wakes = app.wakes.subscribe();
    let mut presence = app.presence.subscribe();
    let mut talkers = app.talkers.subscribe();
    let mut qualities = app.qualities.subscribe();
    let mut typing = app.typing.subscribe();
    let mut stream_reactions = app.stream_reactions.news.subscribe();
    let mut pokes = app.pokes.subscribe();
    let mut rings = app.rings.told.subscribe();
    let mut rounds = app.rounds.subscribe();
    let mut predictions = app.predictions.subscribe();
    let mut signals = app.signals.subscribe();
    let mut tables = app.tables.subscribe();
    let mut waiting_lists = app.waiting_lists.subscribe();
    let mut counters = app.counters.subscribe();
    let mut questions = app.ai.line.news.subscribe();
    let mut warnings = app.health.warnings.subscribe();
    let mut knocks = app.knock_news.subscribe();
    let hello = match time::timeout(PATIENCE, socket.recv()).await {
        Ok(Some(Ok(Frame::Text(text)))) => serde_json::from_str(&text).ok(),
        _ => None,
    };
    let (sink, mut incoming) = socket.split();
    let mut feed = Feed {
        wire: Wire { db: app.db.clone(), caller, sink },
        app,
        cursors: HashMap::new(),
        access: HashMap::new(),
        present: HashMap::new(),
        talkers: HashMap::new(),
        qualities: HashMap::new(),
        rests_at: None,
        warnings: Arc::default(),
        knows_messages_deleted: false,
    };
    let Some(FromApp::Resume { cursors, knows_guests, knows_messages_deleted }) = hello else {
        End::Close(BAD_HELLO).log("app", opened);
        feed.wire.close(BAD_HELLO).await;
        return;
    };
    feed.knows_messages_deleted = knows_messages_deleted;

    let _knows = knows_guests.then(|| feed.app.knows_guests(feed.wire.caller.session_id));
    let connection = Uuid::new_v4();
    let device = (feed.wire.caller.user_id, feed.wire.caller.session_id);
    let (mut line, mut calls) = feed.app.keys.connect(device.0, device.1);
    let mut videos = feed.app.videos.connect(&feed.wire.caller, connection);
    let app = feed.app.clone();
    let work = async {
        feed.start(cursors).await?;
        let mut ping = time::interval(PING_EVERY);
        let mut heard = time::Instant::now();
        loop {
            tokio::select! {
                wake = wakes.recv() => match wake {
                    Ok(Wake::Server(id, seq)) => {
                        // Someone who joins gets a wake of their own, so other people's
                        // servers and events already sent need no work.
                        if feed.cursors.get(&id).is_some_and(|sent| *sent < seq) {
                            feed.update(id, Some(seq)).await?;
                        }
                    }
                    Ok(Wake::Personal(id, change)) => {
                        if id == feed.wire.caller.user_id {
                            feed.tell(change).await?;
                        }
                    }
                    Ok(Wake::Direct(id, news)) => {
                        if id == feed.wire.caller.user_id {
                            feed.show_direct(news).await?;
                        }
                    }
                    // Whoever has the board open has another connection for it.
                    Ok(Wake::Board(_)) => {}
                    Ok(Wake::User(id)) if id != feed.wire.caller.user_id => {}
                    // These come by themselves, below.
                    Ok(Wake::Counters(..)) => {}
                    Ok(Wake::Picks(server_id, channel_id)) => {
                        if feed.can_view_now(server_id, channel_id).await? {
                            feed.wire.send(&ToApp::PicksChanged { server_id, channel_id }).await?;
                        }
                    }
                    Ok(Wake::Stopping) | Err(RecvError::Closed) => return Err(End::Close(RESTARTING)),
                    Ok(Wake::User(_)) => feed.update_all().await?,
                    Ok(Wake::Everyone) => {
                        feed.update_all().await?;
                        feed.tell_devices().await?;
                    }
                    // Events are still in the database. What only this person's devices
                    // hear is not, so have the app load that again.
                    Ok(Wake::Missed) | Err(RecvError::Lagged(_)) => {
                        feed.update_all().await?;
                        feed.resync_all().await?;
                        feed.tell_devices().await?;
                        feed.show_standing().await?;
                    }
                },
                Ok(()) = presence.changed() => {
                    feed.update_presence().await?;
                }
                Ok(()) = talkers.changed() => {
                    feed.update_talkers().await?;
                }
                Ok(()) = qualities.changed() => {
                    feed.update_qualities().await?;
                }
                Ok(()) = warnings.changed() => {
                    feed.update_warnings().await?;
                }
                frame = incoming.next() => match frame {
                    Some(Ok(Frame::Close(_)) | Err(_)) | None => return Err(LEFT),
                    Some(Ok(frame)) => {
                        heard = time::Instant::now();
                        if let Frame::Text(text) = frame
                            && !talking::receive(&app, feed.wire.caller.session_id, &text)
                            && !activity::receive(&app, &feed.wire.caller, connection, &text)
                            && !statuses::receive(&app, &feed.wire.caller, connection, &text)
                            && !voice_state::receive(&app, device, connection, &text)
                            && !quality::receive(&app, &feed.wire.caller, connection, &text)
                            && !typing::receive(&app, &feed.wire.caller, &text).await
                            && !videos::receive(&app, &feed.wire.caller, connection, &text).await
                            && !stream_reactions::receive(&app, &feed.wire.caller, &text).await
                        {
                            keys::receive(&app, &mut line, &text).await;
                        }
                    }
                },
                news = counters.recv() => match news {
                    Ok(news) => feed.show_counters(news).await?,
                    Err(RecvError::Lagged(_)) => feed.resync_all().await?,
                    Err(RecvError::Closed) => return Err(End::Close(RESTARTING)),
                },
                news = questions.recv() => match news {
                    Ok(news) => feed.show_questions(news).await?,
                    Err(RecvError::Lagged(_)) => feed.resync_all().await?,
                    Err(RecvError::Closed) => return Err(End::Close(RESTARTING)),
                },
                // Whoever is too slow for some of these misses nothing that lasts.
                Ok(news) = typing.recv() => feed.show_typing(news).await?,
                Ok(news) = stream_reactions.recv() => {
                    if news.is_for(feed.wire.caller.session_id) {
                        feed.wire.send(&ToApp::StreamReactions { news }).await?;
                    }
                }
                Ok(signal) = signals.recv() => {
                    if signal.to == feed.wire.caller.session_id {
                        feed.wire.send(&ToApp::DirectSignal { news: signal.news }).await?;
                    }
                }
                Ok(poke) = pokes.recv() => {
                    if poke.to == feed.wire.caller.user_id {
                        feed.wire.send(&ToApp::Poke { news: poke.news }).await?;
                    }
                }
                Ok(told) = knocks.recv() => {
                    let Caller { user_id, session_id, .. } = feed.wire.caller;
                    let is_inside =
                        || app.keys.is_in_call((user_id, session_id), told.channel_id);
                    if told.to.contains(&user_id) && (!told.only_inside || is_inside()) {
                        feed.wire.send(&*told.news).await?;
                    }
                }
                news = rounds.recv() => {
                    let news = match news {
                        Ok(news) => vec![news],
                        // Whatever was missed, this is how it stands now. An app that missed
                        // the end asks for it, once the time is up.
                        Err(RecvError::Lagged(_)) => app.rounds.running(),
                        Err(RecvError::Closed) => return Err(End::Close(RESTARTING)),
                    };
                    for news in news {
                        let channel_id = news.channel_id;
                        if news.is_for(&app, &feed.wire.caller)
                            && let Some(round) = news.seen_by(feed.wire.caller.user_id)
                        {
                            let round = Box::new(round);
                            feed.wire.send(&ToApp::RoundChanged { channel_id, round }).await?;
                        }
                    }
                }
                news = predictions.recv() => match news {
                    Ok(news) => feed.show_prediction(news).await?,
                    // One of them may have been the end of it.
                    Err(RecvError::Lagged(_)) => feed.resync_all().await?,
                    Err(RecvError::Closed) => return Err(End::Close(RESTARTING)),
                },
                Ok(news) = tables.recv() => feed.show_table(news).await?,
                news = waiting_lists.recv() => match news {
                    Ok(news) => feed.show_waiting_list(news).await?,
                    // One of them may have been the end of it.
                    Err(RecvError::Lagged(_)) => feed.resync_all().await?,
                    Err(RecvError::Closed) => return Err(End::Close(RESTARTING)),
                },
                told = rings.recv() => match told {
                    Ok(told) => if told.to.contains(&feed.wire.caller.user_id) {
                        feed.show_call(&told.call).await?;
                    },
                    // It has to know which calls are over.
                    Err(_) => return Err(End::Close(TRY_AGAIN)),
                },
                message = calls.recv() => match message {
                    Some(text) => feed.wire.send_frame(Frame::Text(text.into())).await?,
                    // Too slow for the call.
                    None => return Err(End::Close(TRY_AGAIN)),
                },
                message = videos.recv() => match message {
                    Some(text) => feed.wire.send_frame(Frame::Text((&*text).into())).await?,
                    // Too slow for the video.
                    None => return Err(End::Close(TRY_AGAIN)),
                },
                _ = ping.tick() => {
                    if heard.elapsed() > SILENCE_LIMIT {
                        return Err(SILENT);
                    }
                    feed.check_session().await?;
                    feed.wire.send_frame(Frame::Ping(Default::default())).await?;
                }
            }
        }
    };
    let ended: Result<(), End> = work.await;
    if let Err(end) = &ended {
        end.log("app", opened);
    }
    app.talking.forget(feed.wire.caller.session_id);
    app.activities.forget(feed.wire.caller.session_id, connection);
    app.idle.forget(connection);
    app.voice_states.forget(feed.wire.caller.session_id, connection);
    app.said_qualities.forget(feed.wire.caller.session_id, connection);
    app.videos.disconnect(connection);
    keys::disconnect(&app, line).await;
    if let Err(End::Close(reason)) = ended {
        feed.wire.close(reason).await;
    }
}

struct Feed {
    app: App,
    wire: Wire,
    /// The last event sent, for each server the person is in.
    cursors: HashMap<Uuid, i64>,
    /// What the person may do in each server, as of the event in `cursors` or later.
    access: HashMap<Uuid, Arc<Access>>,
    present: HashMap<Uuid, Shown>,
    /// Who the app was last told is talking in each server: all of them, and the part
    /// that this person may see.
    talkers: HashMap<Uuid, (Arc<Talkers>, Arc<Talkers>)>,
    /// The same for how the connections of people in calls do.
    qualities: HashMap<Uuid, (Arc<Qualities>, Arc<Qualities>)>,
    /// When the app was last told that the session will rest.
    rests_at: Option<OffsetDateTime>,
    /// Only for people who run this machine.
    warnings: Arc<Vec<health::Warning>>,
    /// What the app said when it connected.
    knows_messages_deleted: bool,
}

/// What an app was last told about who is present in a server.
#[derive(Default)]
struct Shown {
    /// All of it, to notice changes.
    all: Arc<Present>,
    /// The part that this person may see.
    seen: Arc<Present>,
}

impl Feed {
    /// Ends the connection if the session is over, and says if it will rest soon.
    async fn check_session(&mut self) -> Result<(), End> {
        let at = self.wire.require_session().await?;
        if at != self.rests_at {
            self.rests_at = at;
            self.wire.send(&ToApp::SignInRests { at }).await?;
        }
        Ok(())
    }

    async fn start(&mut self, asked: HashMap<Uuid, i64>) -> Result<(), End> {
        self.wire.require_session().await?;
        let servers = self.servers().await?;
        let mut resync = Vec::new();
        for (&server_id, &(newest, oldest)) in &servers {
            let from = match asked.get(&server_id) {
                None => newest,
                // Everything after the cursor must still be there. A cursor from the
                // future means that the database was restored from a backup.
                Some(&from) if from <= newest && from >= oldest - 1 => from,
                Some(_) => {
                    resync.push(ToApp::Resync { server_id, seq: newest });
                    newest
                }
            };
            self.cursors.insert(server_id, from);
        }
        self.wire.send(&ToApp::Ready { cursors: self.cursors.clone() }).await?;
        for message in resync {
            self.wire.send(&message).await?;
        }
        for server_id in asked.into_keys().filter(|id| !servers.contains_key(id)) {
            self.wire.send(&ToApp::Removed { server_id }).await?;
        }
        for server_id in servers.into_keys() {
            self.update(server_id, None).await?;
        }
        self.update_presence().await?;
        self.update_talkers().await?;
        self.update_qualities().await?;
        self.show_standing().await?;
        self.show_calls().await?;
        self.update_warnings().await?;
        self.check_session().await?;
        self.tell_devices().await
    }

    /// Passes on something that is only for this person.
    async fn tell(&mut self, change: Personal) -> Result<(), End> {
        match change {
            Personal::EventNews => self.tell_devices().await,
            Personal::EventNotice { notice_id } => {
                let mut db = self.app.db.acquire().await?;
                let user_id = self.wire.caller.user_id;
                let notices = planned::notices(&mut db, user_id, Some(notice_id)).await?;
                drop(db);
                for notice in notices {
                    self.wire.send(&ToApp::EventNotice { notice }).await?;
                }
                Ok(())
            }
            Personal::PlayersNotice { notice_id } => {
                let mut db = self.app.db.acquire().await?;
                let user_id = self.wire.caller.user_id;
                let notices = players::notices(&mut db, user_id, Some(notice_id)).await?;
                drop(db);
                for notice in notices {
                    self.wire.send(&ToApp::PlayersNotice { notice }).await?;
                }
                Ok(())
            }
            Personal::SpotNotice { notice_id } => {
                let mut db = self.app.db.acquire().await?;
                let user_id = self.wire.caller.user_id;
                let notices = spots::notices(&mut db, user_id, Some(notice_id)).await?;
                drop(db);
                for notice in notices {
                    self.wire.send(&ToApp::SpotNotice { notice }).await?;
                }
                Ok(())
            }
            Personal::GameVoteNotice { notice_id } => {
                let mut db = self.app.db.acquire().await?;
                let user_id = self.wire.caller.user_id;
                let notices = game_votes::notices(&mut db, user_id, Some(notice_id)).await?;
                drop(db);
                for notice in notices {
                    self.wire.send(&ToApp::GameVoteNotice { notice }).await?;
                }
                Ok(())
            }
            change => self.wire.send(&change).await,
        }
    }

    async fn tell_devices(&self) -> Result<(), End> {
        let (app, user_id) = (&self.app, self.wire.caller.user_id);
        planned::tell_devices(&app.db, &app.wakes, user_id).await?;
        players::tell_devices(&app.db, &app.wakes, user_id).await?;
        spots::tell_devices(&app.db, &app.wakes, user_id).await?;
        Ok(game_votes::tell_devices(&app.db, &app.wakes, user_id).await?)
    }

    /// Tells the app how far its private conversations are, if it can take part in any.
    async fn show_standing(&mut self) -> Result<(), End> {
        let mut db = self.app.db.acquire().await?;
        let standing = direct::standing(&mut db, self.wire.caller).await?;
        drop(db);
        match standing {
            Some(standing) => self.wire.send(&standing).await,
            None => Ok(()),
        }
    }

    /// Every private call that this device should know of.
    async fn show_calls(&mut self) -> Result<(), End> {
        let mut db = self.app.db.acquire().await?;
        let calls = direct::standing_calls(&self.app, &mut db, self.wire.caller).await?;
        drop(db);
        for call in calls {
            self.wire.send(&call).await?;
        }
        Ok(())
    }

    async fn show_call(&mut self, call: &direct::ShownCall) -> Result<(), End> {
        let mut db = self.app.db.acquire().await?;
        let call = direct::about_call(&mut db, self.wire.caller, call).await?;
        drop(db);
        match call {
            Some(call) => self.wire.send(&call).await,
            None => Ok(()),
        }
    }

    async fn show_direct(&mut self, news: News) -> Result<(), End> {
        let mut db = self.app.db.acquire().await?;
        let message = direct::about(&mut db, self.wire.caller, news).await?;
        drop(db);
        match message {
            Some(message) => self.wire.send(&message).await,
            None => Ok(()),
        }
    }

    async fn update_warnings(&mut self) -> Result<(), End> {
        let warnings = health::warnings_for(&self.app, self.wire.caller.user_id).await?;
        if warnings != self.warnings {
            self.wire.send(&ToApp::Health { warnings: Arc::clone(&warnings) }).await?;
            self.warnings = warnings;
        }
        Ok(())
    }

    /// Tells the app who is present, in each server where that changed.
    async fn update_presence(&mut self) -> Result<(), End> {
        let everywhere = Arc::clone(&self.app.presence.borrow());
        let servers: Vec<Uuid> = self.cursors.keys().copied().collect();
        for id in servers {
            let all = everywhere.get(&id).cloned().unwrap_or_default();
            if self.present.get(&id).is_some_and(|shown| Arc::ptr_eq(&shown.all, &all)) {
                continue;
            }
            // Someone who just left hears about that from `update`.
            if let Some(access) = self.current_access(id).await? {
                self.show_presence(all, &access).await?;
            }
        }
        Ok(())
    }

    async fn show_presence(&mut self, all: Arc<Present>, access: &Access) -> Result<(), End> {
        let server_id = access.server_id;
        let seen = Arc::new(all.seen_by(access));
        let before = self.present.insert(server_id, Shown { all, seen: Arc::clone(&seen) });
        if before.unwrap_or_default().seen == seen {
            return Ok(());
        }
        self.wire.send(&ToApp::Presence { server_id, present: seen }).await
    }

    /// Tells the app who is talking, in each server where that changed. This happens far
    /// too often to look up each time what the person may see.
    async fn update_talkers(&mut self) -> Result<(), End> {
        let everywhere = Arc::clone(&self.app.talkers.borrow());
        let servers: Vec<Uuid> = self.cursors.keys().copied().collect();
        for id in servers {
            let all = everywhere.get(&id).cloned().unwrap_or_default();
            let is_same = match self.talkers.get(&id) {
                Some((before, _)) => Arc::ptr_eq(before, &all) || before == &all,
                None => all.is_empty(),
            };
            if is_same {
                continue;
            }
            let Some(access) = self.known_access(id).await? else { continue };
            self.show_talkers(all, &access).await?;
        }
        Ok(())
    }

    /// Tells the app of an administrator how connections do, in each server where that changed.
    async fn update_qualities(&mut self) -> Result<(), End> {
        let everywhere = Arc::clone(&self.app.qualities.borrow());
        let servers: Vec<Uuid> = self.cursors.keys().copied().collect();
        for id in servers {
            let all = everywhere.get(&id).cloned().unwrap_or_default();
            let is_same = match self.qualities.get(&id) {
                Some((before, _)) => Arc::ptr_eq(before, &all),
                None => all.is_empty(),
            };
            if is_same {
                continue;
            }
            let Some(access) = self.known_access(id).await? else { continue };
            self.show_qualities(all, &access).await?;
        }
        Ok(())
    }

    async fn show_qualities(&mut self, all: Arc<Qualities>, access: &Access) -> Result<(), End> {
        let server_id = access.server_id;
        let seen = quality::seen_by(&all, access);
        let before = self.qualities.insert(server_id, (all, Arc::clone(&seen)));
        if before.unwrap_or_default().1 == seen {
            return Ok(());
        }
        self.wire.send(&ToApp::Connections { server_id, channels: seen }).await
    }

    /// What the person may do, as of the last event that they heard of. `update` hears of every
    /// later change.
    async fn known_access(&mut self, server_id: Uuid) -> Result<Option<Arc<Access>>, End> {
        if let Some(access) = self.access.get(&server_id) {
            return Ok(Some(Arc::clone(access)));
        }
        // They have just joined.
        let access = self.find_access(server_id).await?.map(Arc::new);
        if let Some(access) = &access {
            self.access.insert(server_id, Arc::clone(access));
        }
        Ok(access)
    }

    async fn show_talkers(&mut self, all: Arc<Talkers>, access: &Access) -> Result<(), End> {
        let server_id = access.server_id;
        let seen = Arc::new(talking::seen_by(&all, access));
        let before = self.talkers.insert(server_id, (all, Arc::clone(&seen)));
        if before.unwrap_or_default().1 == seen {
            return Ok(());
        }
        self.wire.send(&ToApp::Talking { server_id, channels: seen }).await
    }

    /// Only for a device in that call.
    async fn show_table(&mut self, news: table::News) -> Result<(), End> {
        let device = (self.wire.caller.user_id, self.wire.caller.session_id);
        if news.is_for(device.0) && self.app.keys.is_in_call(device, news.channel_id) {
            self.wire.send(&*news.change).await?;
        }
        Ok(())
    }

    async fn show_waiting_list(&mut self, news: waiting::News) -> Result<(), End> {
        let device = (self.wire.caller.user_id, self.wire.caller.session_id);
        let channel_id = news.channel_id;
        if !self.can_view_now(news.server_id, channel_id).await? {
            return Ok(());
        }
        let your_turn = news.is_turn_of(device.0) && self.app.keys.is_in_call(device, channel_id);
        let waiting_list = news.list;
        self.wire.send(&ToApp::WaitingListChanged { channel_id, waiting_list, your_turn }).await
    }

    /// Goes to whoever would get the message, apart from the person's own devices.
    async fn show_typing(&mut self, typing: Typing) -> Result<(), End> {
        let Typing { server_id, user_id, news } = typing;
        let can_view =
            self.access.get(&server_id).is_some_and(|access| access.can_view(typing.channel_id()));
        if user_id == self.wire.caller.user_id || !can_view {
            return Ok(());
        }
        self.wire.send(&ToApp::Typing { user_id, news }).await
    }

    async fn show_prediction(&mut self, news: predictions::News) -> Result<(), End> {
        let Some(prediction) = news.seen_by(&self.app, &self.wire.caller) else { return Ok(()) };
        let (server_id, channel_id) = (news.server_id(), news.channel_id());
        self.wire.send(&ToApp::PredictionChanged { server_id, channel_id, prediction }).await
    }

    async fn show_counters(&mut self, news: counters::News) -> Result<(), End> {
        let counters::News { server_id, channel_id, counters } = news;
        if self.can_view_now(server_id, channel_id).await? {
            self.wire.send(&ToApp::Counters { server_id, channel_id, counters }).await?;
        }
        Ok(())
    }

    async fn show_questions(&mut self, news: ai::News) -> Result<(), End> {
        let ai::News { server_id, channel_id, questions } = news;
        if self.can_view_now(server_id, channel_id).await? {
            self.wire.send(&ToApp::AiQuestions { server_id, channel_id, questions }).await?;
        }
        Ok(())
    }

    /// For news about a channel that is not an event.
    async fn can_view_now(&mut self, server_id: Uuid, channel_id: Uuid) -> Result<bool, End> {
        if !self.cursors.contains_key(&server_id) {
            return Ok(false);
        }
        let Some(access) = self.current_access(server_id).await? else { return Ok(false) };
        if !access.can_view(channel_id) {
            return Ok(false);
        }
        // What closed a channel to someone goes with the channel. So if it is still there now,
        // that counted above.
        let is_there: bool =
            sqlx::query_scalar("SELECT EXISTS (SELECT FROM channels WHERE id = $1)")
                .bind(channel_id)
                .fetch_one(&self.app.db)
                .await?;
        Ok(is_there)
    }

    /// The newest event and the oldest one kept, for each server the person is in.
    async fn servers(&self) -> Result<HashMap<Uuid, (i64, i64)>, End> {
        let rows: Vec<(Uuid, i64, i64)> = sqlx::query_as(
            "SELECT s.id, s.last_event, coalesce(
                 (SELECT min(seq) FROM events e WHERE e.server_id = s.id), s.last_event + 1)
             FROM servers s JOIN members m ON m.server_id = s.id WHERE m.user_id = $1",
        )
        .bind(self.wire.caller.user_id)
        .fetch_all(&self.app.db)
        .await?;
        Ok(rows.into_iter().map(|(id, newest, oldest)| (id, (newest, oldest))).collect())
    }

    async fn update_all(&mut self) -> Result<(), End> {
        self.check_session().await?;
        let mut ids: HashSet<Uuid> = self.servers().await?.into_keys().collect();
        ids.extend(self.cursors.keys());
        for id in ids {
            self.update(id, None).await?;
        }
        Ok(())
    }

    async fn resync_all(&mut self) -> Result<(), End> {
        for (server_id, seq) in self.cursors.clone() {
            self.wire.send(&ToApp::Resync { server_id, seq }).await?;
        }
        Ok(())
    }

    /// Sends everything new in one server. `newest` is the event that this is about, if
    /// it is known.
    ///
    /// Every change to what people can see comes with an event without a channel, in the
    /// same transaction. So what someone may do is only looked up again after such an
    /// event, or when in doubt, and always after reading the events: what is looked up
    /// before could already be out of date for them.
    async fn update(&mut self, server_id: Uuid, newest: Option<i64>) -> Result<(), End> {
        loop {
            let Some(&cursor) = self.cursors.get(&server_id) else {
                return self.join(server_id).await;
            };
            let batch = match newest {
                Some(newest) => {
                    self.app.batches.get(&self.app.db, server_id, cursor, newest).await?
                }
                None => Arc::new(Batch::read(&self.app.db, server_id, cursor).await?),
            };
            let known = self
                .access
                .get(&server_id)
                .filter(|_| newest.is_some_and(|newest| batch.only_in_channels_up_to(newest)));
            let access = match known {
                Some(access) => Arc::clone(access),
                None => {
                    let Some(access) = self.find_access(server_id).await? else {
                        return self.leave(server_id).await;
                    };
                    let access = Arc::new(access);
                    self.access.insert(server_id, Arc::clone(&access));
                    access
                }
            };
            if let Some(last) = batch.rows.last() {
                self.cursors.insert(server_id, last.seq);
            }

            // The rules for who sees a channel go with it. Asked after `access`, so that no
            // channel goes in between. The messages of a deleted channel are gone as well.
            let places: Vec<Uuid> = batch
                .rows
                .iter()
                .filter(|row| !row.is_message())
                .filter_map(|row| row.channel_id)
                // A write-up may lead to a channel that not everyone can see.
                .chain(batch.messages.values().filter_map(|m| m.write_up.as_ref()?.channel_id()))
                .collect();
            let still_there: Vec<Uuid> = if places.is_empty() {
                vec![]
            } else {
                sqlx::query_scalar("SELECT id FROM channels WHERE id = ANY($1)")
                    .bind(places)
                    .fetch_all(&self.app.db)
                    .await?
            };

            // A timeout runs out without an event, so `access` may still know of it.
            let mut newest_access = None;
            if batch.messages.values().any(|m| m.players.as_ref().is_some_and(|p| p.is_going_on()))
            {
                newest_access = self.find_access(server_id).await?;
            }
            let newest_access = newest_access.as_ref().unwrap_or(&access);

            for row in &batch.rows {
                let is_message = row.is_message();
                if row.channel_id.is_some_and(|id| {
                    !access.can_view(id) || !is_message && !still_there.contains(&id)
                }) {
                    continue;
                }
                let deleted = row.channel_id.zip(row.subject_ids.as_ref());
                if row.kind == events::ACCOUNT_DELETED
                    || deleted.is_some() && !self.knows_messages_deleted
                {
                    // Too many messages may have changed to send each of them.
                    self.wire.send(&ToApp::Resync { server_id, seq: row.seq }).await?;
                    continue;
                }
                let task = row
                    .channel_id
                    .zip(row.subject_id)
                    .filter(|_| row.kind == events::TASK_CHANGED)
                    .map(|(channel_id, task_id)| ChangedTask { channel_id, task_id });
                let tournament = row
                    .channel_id
                    .zip(row.subject_id)
                    .filter(|_| row.kind == events::TOURNAMENT_CHANGED)
                    .map(|(channel_id, tournament_id)| ChangedTournament {
                        channel_id,
                        tournament_id,
                    });
                let club = row
                    .channel_id
                    .zip(row.subject_id)
                    .filter(|_| row.kind == events::CLUB_CHANGED)
                    .map(|(channel_id, club_id)| ChangedClub { channel_id, club_id });
                let incident = row
                    .channel_id
                    .zip(row.subject_id)
                    .filter(|_| row.kind == events::INCIDENT_CHANGED)
                    .map(|(channel_id, incident_id)| ChangedIncident { channel_id, incident_id });
                let mut message = row.subject_id.and_then(|id| batch.messages.get(&id)).cloned();
                if let Some(shared) = message.as_mut().filter(|m| m.is_personal()) {
                    Arc::make_mut(shared).seen_by(newest_access);
                }
                let deleted = deleted.map(|(channel_id, ids)| Deleted {
                    channel_id,
                    message_ids: ids.clone(),
                    thread_root_ids: ids
                        .iter()
                        .filter_map(|id| batch.roots.get(id))
                        .copied()
                        .collect(),
                });
                if let Some(shared) = message.as_mut().filter(|m| m.write_up.is_some())
                    && let Some(write_up) = &mut Arc::make_mut(shared).write_up
                {
                    write_up.show_to(|id| access.can_view(id) && still_there.contains(&id));
                }
                if is_message && message.is_none() {
                    // Its channel has been deleted since.
                    continue;
                }
                self.wire
                    .send(&ToApp::Event {
                        server_id,
                        seq: row.seq,
                        kind: row.kind.clone(),
                        user_id: row.subject_id.filter(|_| row.channel_id.is_none()),
                        decided_in: row
                            .channel_id
                            .filter(|_| row.kind == events::DECISIONS_CHANGED),
                        message,
                        task,
                        tournament,
                        club,
                        deleted,
                        incident,
                    })
                    .await?;
            }
            // Any of these may have changed which channels the person can see.
            let recheck = batch.rows.iter().any(|row| row.channel_id.is_none());
            if recheck && let Some(shown) = self.present.get(&server_id) {
                self.show_presence(Arc::clone(&shown.all), &access).await?;
            }
            if recheck && let Some((all, _)) = self.talkers.get(&server_id) {
                self.show_talkers(Arc::clone(all), &access).await?;
            }
            if recheck && let Some((all, _)) = self.qualities.get(&server_id) {
                self.show_qualities(Arc::clone(all), &access).await?;
            }
            if !batch.is_full() {
                return Ok(());
            }
        }
    }

    /// What the person may do at this moment. The one in `access` still counts as long as
    /// nothing has happened since the event in `cursors`: see `update`.
    async fn current_access(&self, server_id: Uuid) -> Result<Option<Arc<Access>>, End> {
        let newest: Option<i64> =
            sqlx::query_scalar("SELECT last_event FROM servers WHERE id = $1")
                .bind(server_id)
                .fetch_optional(&self.app.db)
                .await?;
        if newest.is_some()
            && newest.as_ref() == self.cursors.get(&server_id)
            && let Some(access) = self.access.get(&server_id)
        {
            return Ok(Some(Arc::clone(access)));
        }
        Ok(self.find_access(server_id).await?.map(Arc::new))
    }

    async fn find_access(&self, server_id: Uuid) -> Result<Option<Access>, End> {
        let mut db = self.app.db.acquire().await?;
        Ok(Access::find(&mut db, server_id, self.wire.caller.user_id).await?)
    }

    /// Starts sending what happens in a server that the person was not in before.
    async fn join(&mut self, server_id: Uuid) -> Result<(), End> {
        if self.find_access(server_id).await?.is_none() {
            return Ok(());
        }
        let seq = sqlx::query_scalar("SELECT last_event FROM servers WHERE id = $1")
            .bind(server_id)
            .fetch_one(&self.app.db)
            .await?;
        self.cursors.insert(server_id, seq);
        self.wire.send(&ToApp::Joined { server_id, seq }).await?;
        // It may have been looked at already, before the person had joined.
        self.update_presence().await?;
        self.update_talkers().await?;
        self.update_qualities().await
    }

    async fn leave(&mut self, server_id: Uuid) -> Result<(), End> {
        self.present.remove(&server_id);
        self.talkers.remove(&server_id);
        self.qualities.remove(&server_id);
        self.access.remove(&server_id);
        self.cursors.remove(&server_id);
        self.wire.send(&ToApp::Removed { server_id }).await
    }
}

/// The server's end of a connection to one device.
pub struct Wire {
    pub db: PgPool,
    pub caller: Caller,
    pub sink: SplitSink<WebSocket, Frame>,
}

impl Wire {
    /// Returns when the session will rest, if that is within the hour.
    pub async fn require_session(&self) -> Result<Option<OffsetDateTime>, End> {
        let (is_valid, is_resting, has_account, rests_at): (bool, bool, bool, _) = sqlx::query_as(
            "SELECT EXISTS (SELECT FROM sessions WHERE id = $1 AND token_hash = $3
                     AND expires_at > now()),
                 EXISTS (SELECT FROM sessions WHERE id = $1 AND token_hash = $3
                     AND resting_until > now()),
                 EXISTS (SELECT FROM users WHERE id = $2 AND NOT being_deleted),
                 (SELECT confirmed_at + make_interval(hours => $4) FROM login_renewals
                     WHERE session_id = $1
                         AND confirmed_at < now() - make_interval(hours => $4 - 1))",
        )
        .bind(self.caller.session_id)
        .bind(self.caller.user_id)
        .bind(self.caller.token_hash)
        .bind(HOURS_WITHOUT)
        .fetch_one(&self.db)
        .await?;
        match (is_valid, is_resting, has_account) {
            (true, ..) => Ok(rests_at),
            (_, true, _) => Err(End::Close(SESSION_RESTS)),
            (.., true) => Err(End::Close(SESSION_ENDED)),
            (.., false) => Err(End::Close(ACCOUNT_DELETED)),
        }
    }

    pub async fn send(&mut self, message: &impl Serialize) -> Result<(), End> {
        let text = serde_json::to_string(message).map_err(|e| Error::Internal(e.to_string()))?;
        self.send_frame(Frame::Text(text.into())).await
    }

    pub async fn send_frame(&mut self, frame: Frame) -> Result<(), End> {
        send_frame(&mut self.sink, frame).await
    }

    pub async fn close(&mut self, reason: (u16, &'static str)) {
        close(&mut self.sink, reason).await;
    }
}

pub async fn send_frame(sink: &mut SplitSink<WebSocket, Frame>, frame: Frame) -> Result<(), End> {
    match time::timeout(PATIENCE, sink.send(frame)).await {
        Ok(Ok(())) => Ok(()),
        Ok(Err(_)) => Err(LEFT),
        Err(_) => Err(STUCK),
    }
}

pub async fn close(sink: &mut SplitSink<WebSocket, Frame>, (code, reason): (u16, &'static str)) {
    let frame = Frame::Close(Some(CloseFrame { code, reason: reason.into() }));
    let _ = send_frame(sink, frame).await;
}
