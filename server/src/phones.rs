//! A quiet connection for phones, open all day. It carries only what to show as
//! notifications, because everything that arrives wakes the phone. While its home screen
//! shows voice channels, the phone also asks who is in them.

use std::{
    collections::{HashMap, hash_map::Entry},
    sync::Arc,
    time::Duration,
};

use axum::{
    extract::{
        WebSocketUpgrade,
        ws::{Message as Frame, WebSocket, rejection::WebSocketUpgradeRejection},
    },
    response::Response,
};
use futures_util::StreamExt;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use tokio::{sync::broadcast::error::RecvError, time};
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    clubs, costs,
    direct::{self, News},
    error::Result,
    events::{self, Personal, Wake},
    extract::Query,
    game_news, game_votes,
    health::{self, Warning},
    home_screen::{self, Questions},
    incidents,
    live::{self, End, LEFT, RESTARTING, SILENT, Wire},
    messages::Message,
    newcomers,
    notifications::{self, Level, Settings},
    planned, players, shelf, spoilers, spots, stand_ins, tasks,
};

type State = axum::extract::State<App>;

/// Changes wait this long, so that a run of messages wakes the phone once, and one
/// that is read at once on another device never does.
const GATHER: Duration = Duration::from_secs(3);
/// The most conversations to notify about.
const MOST: usize = 20;
/// In characters.
const LONGEST_TEXT: usize = 500;
/// In bytes. The phone has little to say.
const LARGEST_MESSAGE: usize = 1024;

#[derive(Deserialize)]
pub struct Pace {
    /// How often to check that the phone is still there.
    ping_seconds: Option<u64>,
    /// Whether the app knows what to do with a stream.
    #[serde(default)]
    streams: bool,
}

impl Pace {
    fn ping_every(&self) -> Duration {
        Duration::from_secs(self.ping_seconds.unwrap_or(240).clamp(30, 900))
    }
}

/// What the phone is told: everything to show now, in place of what it had before.
#[derive(Default, PartialEq, Serialize)]
struct Notices {
    notices: Vec<Notice>,
    /// Private messages, by the name of their author alone. This server has no text.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    direct: Vec<direct::Notice>,
    /// Private calls that ring now or were missed. Left out without any.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    calls: Vec<direct::CallNotice>,
    /// About events that the person comes to. Left out without any.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    events: Vec<planned::Notice>,
    /// About games that the person is in for. Left out without any.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    players: Vec<players::Notice>,
    /// Open spots that the person stands by for. Left out without any.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    spots: Vec<spots::Notice>,
    /// About votes on game nights. Left out without any.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    game_votes: Vec<game_votes::Notice>,
    /// Tasks that others gave the person. Left out without any.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    tasks: Vec<tasks::Notice>,
    /// Lists of shared costs that others asked the person to join. Left out without any.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    costs: Vec<costs::Notice>,
    /// What broke, where the person should know. Left out without any.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    incidents: Vec<incidents::Notice>,
    /// About a server that gets another owner. Left out without any.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    stand_ins: Vec<stand_ins::Notice>,
    /// Servers where people wait to be let in, for someone who may do that. Left out without any.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    newcomers: Vec<newcomers::Notice>,
    /// Servers that a moderator just let the person into. Left out without any.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    let_in: Vec<newcomers::LetIn>,
    /// About worlds that the person has or had. Left out without any.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    worlds: Vec<shelf::WorldNotice>,
    /// Only for people who run this machine.
    #[serde(skip_serializing_if = "none")]
    warnings: Arc<Vec<Warning>>,
}

fn none(warnings: &Arc<Vec<Warning>>) -> bool {
    warnings.is_empty()
}

/// Goes out with every ping.
#[derive(Serialize)]
struct StillHere {}

/// The newest message to notify about in one channel or thread.
#[derive(PartialEq, Serialize, sqlx::FromRow)]
struct Notice {
    message_id: Uuid,
    server_id: Uuid,
    server_name: String,
    channel_id: Uuid,
    channel_name: String,
    thread_root_id: Option<Uuid>,
    seq: i64,
    author_name: String,
    /// The start of the text.
    body: String,
    /// Display names of the people it mentions.
    #[sqlx(json)]
    names: HashMap<Uuid, String>,
    /// A stream that the person was told of, and that still runs. Its title is the text.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    is_stream: bool,
    /// The answer of the AI to a question of this person. The text only says that.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    is_ai_answer: bool,
    /// News of a game. The text only says that.
    #[serde(skip_serializing_if = "Option::is_none")]
    game_news: Option<sqlx::types::Json<game_news::Post>>,
    /// The message is in a talk of this game club that is closed for the person. The text says
    /// only that.
    #[serde(skip_serializing_if = "Option::is_none")]
    closed_in: Option<sqlx::types::Json<ClosedIn>>,
}

#[derive(PartialEq, Serialize, Deserialize)]
struct ClosedIn {
    club_id: Uuid,
    title: String,
}

pub async fn connect(
    app: State,
    caller: Caller,
    Query(pace): Query<Pace>,
    upgrade: Result<WebSocketUpgrade, WebSocketUpgradeRejection>,
) -> Result<Response> {
    let app = app.0;
    // Counted apart: a phone in a pocket does not make its owner online.
    let slot = app.phones.open(caller.user_id)?;
    live::accept(upgrade, slot, LARGEST_MESSAGE, move |socket| run(app, caller, pace, socket))
}

async fn run(app: App, caller: Caller, pace: Pace, socket: WebSocket) {
    let ping_every = pace.ping_every();
    let opened = time::Instant::now();
    // Listen before looking at anything, so that no change falls in between.
    let mut wakes = app.wakes.subscribe();
    let mut warnings = app.health.warnings.subscribe();
    let mut rings = app.rings.told.subscribe();
    let (sink, mut incoming) = socket.split();
    let mut phone = Phone {
        wire: Wire { db: app.db.clone(), caller, sink },
        app,
        streams: pace.streams,
        settings: Settings::default(),
        cursors: HashMap::new(),
        shown: Notices::default(),
    };
    let work = async {
        phone.wire.require_session().await?;
        phone.reload().await?;
        phone.shown = phone.find().await?;
        phone.wire.send(&phone.shown).await?;

        let mut ping = time::interval_at(time::Instant::now() + ping_every, ping_every);
        let mut heard = time::Instant::now();
        let mut due: Option<time::Instant> = None;
        let mut questions = Questions::default();
        loop {
            let now = time::Instant::now();
            let answer_at = questions.due(now);
            let changed = tokio::select! {
                wake = wakes.recv() => match wake {
                    Ok(Wake::Server(id, seq)) => phone.concerns(id, seq).await?,
                    Ok(Wake::Personal(id, change)) => {
                        id == caller.user_id && phone.changes(change).await?
                    }
                    Ok(Wake::Counters(..) | Wake::Picks(..)) => false,
                    Ok(Wake::Direct(id, news)) => {
                        id == caller.user_id && matches!(
                            news,
                            News::Entry { .. } | News::Changed { .. } | News::Read { .. }
                                | News::Blocks
                        )
                    }
                    Ok(Wake::Board(_)) => false,
                    Ok(Wake::User(id)) if id != caller.user_id => false,
                    Ok(Wake::Stopping) | Err(RecvError::Closed) => {
                        return Err(End::Close(RESTARTING));
                    }
                    Ok(Wake::User(_) | Wake::Everyone | Wake::Missed)
                    | Err(RecvError::Lagged(_)) => {
                        phone.wire.require_session().await?;
                        phone.reload().await?;
                        true
                    }
                },
                Ok(()) = warnings.changed() => true,
                told = rings.recv() => {
                    // At once, because someone is waiting.
                    if told.map_or(true, |told| direct::concerns_phone(&told, caller.user_id)) {
                        phone.update().await?;
                    }
                    false
                }
                () = time::sleep_until(due.unwrap_or_else(time::Instant::now)), if due.is_some() => {
                    due = None;
                    phone.update().await?;
                    false
                }
                () = time::sleep_until(answer_at.unwrap_or(now)), if answer_at.is_some() => {
                    if let Some(question) = questions.take(time::Instant::now()) {
                        phone.wire.require_session().await?;
                        let user_id = caller.user_id;
                        let answer = home_screen::answer(&phone.app, user_id, question).await?;
                        phone.wire.send(&answer).await?;
                    }
                    false
                }
                frame = incoming.next() => match frame {
                    Some(Ok(Frame::Close(_)) | Err(_)) | None => return Err(LEFT),
                    Some(Ok(frame)) => {
                        heard = time::Instant::now();
                        if let Frame::Text(text) = frame {
                            questions.hear(&text);
                        }
                        false
                    }
                },
                _ = ping.tick() => {
                    if heard.elapsed() > ping_every * 5 / 2 {
                        return Err(SILENT);
                    }
                    phone.wire.require_session().await?;
                    // Not every app gets to see a ping, so it could not tell a quiet
                    // connection from a dead one.
                    phone.wire.send(&StillHere {}).await?;
                    phone.wire.send_frame(Frame::Ping(Default::default())).await?;
                    false
                }
            };
            if changed && due.is_none() {
                due = Some(time::Instant::now() + GATHER);
            }
        }
    };
    let ended: Result<(), End> = work.await;
    if let Err(end) = &ended {
        end.log("phone", opened);
    }
    if let Err(End::Close(reason)) = ended {
        phone.wire.close(reason).await;
    }
}

struct Phone {
    app: App,
    wire: Wire,
    streams: bool,
    settings: Settings,
    /// The last event looked at, for each server the person is in.
    cursors: HashMap<Uuid, i64>,
    shown: Notices,
}

impl Phone {
    async fn reload(&mut self) -> Result<(), End> {
        let user_id = self.wire.caller.user_id;
        let mut db = self.app.db.acquire().await?;
        self.settings = notifications::load(&mut db, user_id).await?;
        let servers: Vec<(Uuid, i64)> = sqlx::query_as(
            "SELECT s.id, s.last_event FROM servers s
             JOIN members m ON m.server_id = s.id WHERE m.user_id = $1",
        )
        .bind(user_id)
        .fetch_all(&mut *db)
        .await?;
        self.cursors = servers.into_iter().collect();
        Ok(())
    }

    /// Whether what happened in a server could change the notifications. Finding out
    /// what they are takes more work, so most messages must not get that far.
    async fn concerns(&mut self, server_id: Uuid, newest: i64) -> Result<bool, End> {
        // Someone who joins gets a wake of their own.
        let Some(cursor) = self.cursors.get_mut(&server_id) else { return Ok(false) };
        if *cursor >= newest {
            return Ok(false);
        }
        let cursor = std::mem::replace(cursor, newest);
        let batch = self.app.batches.get(&self.app.db, server_id, cursor, newest).await?;
        Ok(batch.is_full()
            || !batch.only_in_channels_up_to(newest)
            || batch.rows.iter().any(|row| {
                row.kind == events::TASK_CHANGED
                    && row.subject_id.is_some_and(|id| self.shows_task(id))
            })
            || batch.rows.iter().any(|row| {
                row.kind == events::PLANS_CHANGED
                    && self.shown.spots.iter().any(|spot| spot.is_in_event_of(row.channel_id))
            })
            // The person may come now, or the event was called off.
            || (!self.shown.game_votes.is_empty()
                && batch.rows.iter().any(|row| row.kind == events::PLANS_CHANGED))
            || batch.messages.values().any(|message| self.concerns_message(server_id, message)))
    }

    fn shows_task(&self, id: Uuid) -> bool {
        self.shown.tasks.iter().any(|notice| notice.task_id == id)
    }

    fn concerns_message(&self, server_id: Uuid, message: &Message) -> bool {
        let shown = &self.shown;
        if shown.notices.iter().any(|notice| notice.message_id == message.id)
            || shown.events.iter().any(|notice| notice.is_of_stream(message.id))
            || shown.players.iter().any(|notice| notice.message_id == message.id)
            || shown.spots.iter().any(|notice| notice.message_id == Some(message.id))
            || shown.game_votes.iter().any(|notice| notice.message_id == message.id)
        {
            return true;
        }
        let me = self.wire.caller.user_id;
        !message.deleted
            && message.author_id != me
            // Nobody is told of one.
            && message.celebration.is_none()
            && message.ai_answer.as_ref().is_none_or(|answer| answer.asked_by == Some(me))
            && !self.settings.silences()
            && match self.settings.level(server_id, message.channel_id) {
                Level::All => true,
                // It may be in a thread that the person follows.
                Level::Mentions => {
                    message.thread_root_id.is_some() || message.body.contains(&format!("<@{me}>"))
                }
                Level::Nothing => false,
            }
    }

    /// The same for something that the person did on another device.
    async fn changes(&mut self, change: Personal) -> Result<bool, End> {
        Ok(match change {
            Personal::ChannelRead { channel_id, .. } => {
                let shown = &self.shown;
                shown
                    .notices
                    .iter()
                    .any(|n| n.channel_id == channel_id && n.thread_root_id.is_none())
                    || shown.events.iter().any(|n| n.is_of_stream_in(channel_id))
            }
            Personal::ThreadRead { root_id, .. } => {
                self.shown.notices.iter().any(|n| n.thread_root_id == Some(root_id))
            }
            Personal::ThreadFollowed { .. }
            | Personal::EventNews
            | Personal::TaskGiven { .. }
            | Personal::JoiningChanged { .. }
            | Personal::NewcomersChanged { .. }
            | Personal::CostListAsked { .. }
            | Personal::StandInsChanged { .. }
            | Personal::WorldNoticesChanged
            | Personal::IncidentOpened { .. } => true,
            Personal::IncidentSeen { incident_id } => {
                self.shown.incidents.iter().any(|notice| notice.incident_id == incident_id)
            }
            Personal::TaskSeen { task_id } => self.shows_task(task_id),
            Personal::CostsChanged { list_id, .. } => {
                self.shown.costs.iter().any(|notice| notice.list_id == list_id)
            }
            // For the calls of a device that is on `/live`.
            Personal::CallMuted { .. }
            | Personal::CallUnmuted { .. }
            | Personal::CallCameraStopped { .. }
            | Personal::CallCameraAllowed { .. }
            | Personal::CallRemoved { .. }
            | Personal::HandLowered { .. }
            | Personal::CallLetIn { .. }
            | Personal::CallMoved { .. }
            | Personal::WhispersChanged
            | Personal::FriendsChanged
            | Personal::WelcomeSeen { .. }
            | Personal::Quoted { .. }
            | Personal::QuoteQuestion { .. }
            | Personal::QuotesChanged { .. }
            | Personal::ShelfChanged { .. }
            | Personal::CatchUpChanged
            | Personal::WallNews
            | Personal::ReportsChanged { .. }
            | Personal::ReportHandled { .. }
            | Personal::MatchReady { .. }
            | Personal::EventReminderChanged { .. }
            | Personal::EventNotice { .. }
            | Personal::PlayersNotice { .. }
            | Personal::SpotNotice { .. }
            | Personal::GameVoteNotice { .. }
            | Personal::BadgesChanged { .. }
            | Personal::SettingsChanged
            // What is on the screen already stays. The next one is as it should be.
            | Personal::ClubMarked { .. } => false,
            Personal::StreamStarted { .. } => self.streams,
            Personal::NotificationsChanged => {
                self.reload().await?;
                true
            }
        })
    }

    async fn update(&mut self) -> Result<(), End> {
        self.wire.require_session().await?;
        let found = self.find().await?;
        if found != self.shown {
            self.shown = found;
            self.wire.send(&self.shown).await?;
        }
        Ok(())
    }

    async fn wanted_warnings(&self) -> Result<Arc<Vec<Warning>>, End> {
        if self.settings.silences() {
            return Ok(Arc::default());
        }
        Ok(health::warnings_for(&self.app, self.wire.caller.user_id).await?)
    }

    async fn find(&self) -> Result<Notices, End> {
        let user_id = self.wire.caller.user_id;
        let warnings = self.wanted_warnings().await?;
        let mut db = self.app.db.acquire().await?;
        Ok(Notices {
            warnings,
            notices: find(&mut db, user_id, self.streams).await?,
            direct: direct::notices(&mut db, self.wire.caller).await?,
            calls: direct::call_notices(&self.app, &mut db, self.wire.caller).await?,
            tasks: tasks::notices(&mut db, user_id).await?,
            costs: costs::notices(&mut db, user_id).await?,
            incidents: incidents::notices(&mut db, user_id).await?,
            stand_ins: stand_ins::notices(&mut db, user_id).await?,
            newcomers: match self.settings.silences() {
                true => vec![],
                false => newcomers::notices(&mut db, user_id).await?,
            },
            let_in: match self.settings.silences() {
                true => vec![],
                false => newcomers::let_in_lately(&mut db, user_id).await?,
            },
            worlds: shelf::world_notices_for_phone(&mut db, user_id).await?,
            events: match self.settings.silences() {
                true => vec![],
                false => planned::notices(&mut db, user_id, None).await?,
            },
            players: match self.settings.silences() {
                true => vec![],
                false => players::notices(&mut db, user_id, None).await?,
            },
            spots: match self.settings.silences() {
                true => vec![],
                false => spots::notices(&mut db, user_id, None).await?,
            },
            game_votes: match self.settings.silences() {
                true => vec![],
                false => game_votes::notices(&mut db, user_id, None).await?,
            },
        })
    }
}

/// What a person should be notified about now: unread, from the last day, wanted, and
/// in channels that they can see at this moment. The newest is first.
async fn find(db: &mut PgConnection, user_id: Uuid, streams: bool) -> Result<Vec<Notice>> {
    let mut notices: Vec<Notice> = sqlx::query_as(
        "WITH wanted AS (
             SELECT s.id AS server_id, s.name AS server_name, c.id AS channel_id,
                 c.name AS channel_name, c.kind, coalesce(n.level, m.notify) AS level,
                 coalesce(r.seq, 0) AS read_seq
             FROM members m
             JOIN users u ON u.id = m.user_id AND NOT u.do_not_disturb
             JOIN servers s ON s.id = m.server_id
             JOIN channels c ON c.server_id = m.server_id
             LEFT JOIN channel_notify n ON n.user_id = m.user_id AND n.channel_id = c.id
             LEFT JOIN read_markers r ON r.user_id = m.user_id AND r.channel_id = c.id
             WHERE m.user_id = $1 AND coalesce(n.level, m.notify) <> 'nothing'
                 AND NOT m.notify_muted AND n.muted IS NOT TRUE),
         newest AS (
             SELECT w.*, found.id FROM wanted w CROSS JOIN LATERAL (
                 SELECT msg.id FROM messages msg
                 WHERE msg.channel_id = w.channel_id AND msg.thread_root_id IS NULL
                     AND msg.seq > w.read_seq AND msg.deleted_at IS NULL
                     AND (msg.author_id <> $1 OR msg.kind = 'game_news')
                 ORDER BY msg.seq DESC LIMIT 1) found
             -- What a voice channel holds outside of threads are streams. They come last here.
             WHERE w.level = 'all' AND w.kind = 'text'
             UNION ALL
             SELECT w.*, found.id FROM wanted w CROSS JOIN LATERAL (
                 SELECT msg.id FROM mentions x JOIN messages msg ON msg.id = x.message_id
                 WHERE x.user_id = $1 AND x.channel_id = w.channel_id AND x.seq > w.read_seq
                     AND msg.thread_root_id IS NULL AND msg.author_id <> $1
                 ORDER BY x.seq DESC LIMIT 1) found
             WHERE w.level = 'mentions'
             UNION ALL
             SELECT w.*, found.id FROM thread_follows f
             JOIN messages root ON root.id = f.root_id
             JOIN wanted w ON w.channel_id = root.channel_id
             CROSS JOIN LATERAL (
                 SELECT msg.id FROM messages msg
                 WHERE msg.thread_root_id = f.root_id AND msg.seq > f.seq
                     AND msg.deleted_at IS NULL
                     AND (msg.author_id <> $1 OR msg.kind = 'ai_answer' AND msg.by_id = $1)
                 ORDER BY msg.seq DESC LIMIT 1) found
             WHERE f.user_id = $1
             UNION ALL
             SELECT w.*, msg.id FROM stream_follows f
             JOIN streams st ON st.message_id = f.told_of AND st.ended_at IS NULL
             JOIN messages msg ON msg.id = st.message_id
             JOIN wanted w ON w.channel_id = st.channel_id AND msg.seq > w.read_seq
             WHERE $2 AND f.follower_id = $1 AND NOT EXISTS (
                 SELECT FROM whisper_blocks b
                 WHERE (b.user_id, b.blocked_id) = (f.follower_id, f.followed_id)
                     OR (b.user_id, b.blocked_id) = (f.followed_id, f.follower_id)))
         SELECT msg.id AS message_id, w.server_id, w.server_name, w.channel_id,
             w.channel_name, msg.thread_root_id, msg.seq,
             coalesce(author.display_name,
                 CASE msg.kind WHEN 'game_news' THEN 'Game news' ELSE 'AI' END) AS author_name,
             CASE WHEN EXISTS (SELECT FROM player_asks a WHERE a.message_id = msg.id)
                 THEN 'Who''s up for ' || msg.body || '?'
                 WHEN EXISTS (SELECT FROM game_votes v WHERE v.message_id = msg.id)
                 THEN 'Game night vote: ' || left(msg.body, 480)
                 -- Whole when it can hold a spoiler, whose end may come later.
                 WHEN msg.body LIKE '%||%' THEN msg.body
                 ELSE left(msg.body, 500) END AS body,
             (SELECT coalesce(jsonb_object_agg(p.id, p.display_name), '{}')
              FROM mentions x JOIN users p ON p.id = x.user_id
              WHERE x.message_id = msg.id) AS names,
             w.kind = 'voice' AND msg.thread_root_id IS NULL AS is_stream,
             msg.kind = 'ai_answer' AS is_ai_answer,
             (SELECT json_build_object('app_id', g.app_id, 'name', g.name, 'title', g.title,
                  'link', g.link)
              FROM game_posts g WHERE g.message_id = msg.id) AS game_news,
             (SELECT json_build_object('club_id', club.id, 'title', club.title)
              FROM club_parts part JOIN clubs club ON club.id = part.club_id
              WHERE part.root_id = msg.thread_root_id
                  AND NOT EXISTS (SELECT FROM club_marks
                      WHERE part_id = part.id AND user_id = $1)
                  AND NOT EXISTS (SELECT FROM club_opens
                      WHERE part_id = part.id AND user_id = $1)) AS closed_in
         FROM newest w JOIN messages msg ON msg.id = w.id
         LEFT JOIN users author ON author.id = msg.author_id
         WHERE msg.created_at > now() - interval '1 day'
         ORDER BY msg.created_at DESC, msg.id",
    )
    .bind(user_id)
    .bind(streams)
    .fetch_all(&mut *db)
    .await?;
    for notice in &mut notices {
        if let Some(closed_in) = &notice.closed_in {
            notice.body = clubs::closed_text(&closed_in.title);
            notice.names.clear();
        }
    }
    let mut servers: HashMap<Uuid, Option<Access>> = HashMap::new();
    for notice in &notices {
        if let Entry::Vacant(unknown) = servers.entry(notice.server_id) {
            unknown.insert(Access::find(db, notice.server_id, user_id).await?);
        }
    }
    notices.retain(|notice| {
        servers[&notice.server_id].as_ref().is_some_and(|a| a.can_view(notice.channel_id))
    });
    notices.truncate(MOST);
    for notice in &mut notices {
        if notice.body.contains("||") {
            notice.body = spoilers::hide(&notice.body).chars().take(LONGEST_TEXT).collect();
        }
    }
    Ok(notices)
}
