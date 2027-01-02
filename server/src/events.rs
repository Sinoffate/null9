//! Records changes, so that connected apps hear about them and others can catch up.

use std::time::Duration;

use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgPool, postgres::PgListener};
use tokio::sync::broadcast;
use uuid::Uuid;

use crate::{
    direct::{self, News},
    error::{Error, Result},
    space,
};

const CHANNEL: &str = "null9";
pub const ACCOUNT_DELETED: &str = "account_deleted";
pub const TASK_CHANGED: &str = "task_changed";
pub const INCIDENT_CHANGED: &str = "incident_changed";
pub const DECISIONS_CHANGED: &str = "decisions_changed";
pub const PLANS_CHANGED: &str = "planned_events_changed";
pub const TOURNAMENT_CHANGED: &str = "tournament_changed";
pub const CLUB_CHANGED: &str = "club_changed";
pub const MESSAGES_DELETED: &str = "messages_deleted";

/// Tells live connections that there may be something to do.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Wake {
    /// A server, and the number of its newest event.
    Server(Uuid, i64),
    User(Uuid),
    /// Something that only one person's own devices need to hear.
    Personal(Uuid, Personal),
    /// The counters of a channel changed: its server, and the channel.
    Counters(Uuid, Uuid),
    /// The same for the list of who picks next.
    Picks(Uuid, Uuid),
    /// Something about private messages, for one person's devices that can take part.
    Direct(Uuid, News),
    /// Something about a whiteboard changed, other than what is drawn on it.
    Board(Uuid),
    /// This server now listens for changes. Look for any from just before.
    Everyone,
    /// The database connection was lost, and with it any changes sent meanwhile.
    Missed,
    Stopping,
}

/// Keeps a person's devices in step with each other. These are not numbered or stored:
/// an app that was away gets the current state when it loads the server.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum Personal {
    ChannelRead {
        channel_id: Uuid,
        seq: i64,
    },
    ThreadRead {
        root_id: Uuid,
        seq: i64,
    },
    ThreadFollowed {
        root_id: Uuid,
        following: bool,
    },
    /// A moderator did something to the person in a call. `by` is that moderator.
    CallMuted {
        channel_id: Uuid,
        by: Uuid,
    },
    /// They may speak again. The app must leave the microphone off until they turn it on.
    CallUnmuted {
        channel_id: Uuid,
        by: Uuid,
    },
    CallCameraStopped {
        channel_id: Uuid,
        by: Uuid,
    },
    /// They may turn it on again. The app must leave it off until they do.
    CallCameraAllowed {
        channel_id: Uuid,
        by: Uuid,
    },
    CallRemoved {
        channel_id: Uuid,
        by: Uuid,
    },
    /// Not `call_…`, which apps from before take for news about its keys.
    HandLowered {
        channel_id: Uuid,
        by: Uuid,
    },
    CallLetIn {
        channel_id: Uuid,
        by: Uuid,
    },
    CallMoved {
        channel_id: Uuid,
        to_channel_id: Uuid,
        by: Uuid,
    },
    /// The person changed what they want to be notified about.
    NotificationsChanged,
    /// The person changed whose whispers they accept.
    WhispersChanged,
    /// Only for those who can read the report that this is about.
    ReportsChanged {
        server_id: Uuid,
        is_new: bool,
    },
    /// The person is on their way into a server, and something about that changed.
    JoiningChanged {
        server_id: Uuid,
    },
    /// Only for those who may let people in. `is_new` is true at most once an hour.
    NewcomersChanged {
        server_id: Uuid,
        is_new: bool,
    },
    /// Someone looked at a report that the person sent.
    ReportHandled {
        server_id: Uuid,
    },
    /// Someone became a friend or stopped being one, or a request came, went or was answered.
    FriendsChanged,
    /// The person ticked off something they missed, or took that back.
    CatchUpChanged,
    /// Someone put a picture of theirs on the wall, or they saw that on another device.
    WallNews,
    /// The person changed something in the app that is the same on all of their devices.
    SettingsChanged,
    /// Someone else gave the person a task.
    TaskGiven {
        server_id: Uuid,
        channel_id: Uuid,
        task_id: Uuid,
    },
    /// Such a task is not new to the person any more: they saw it, or it is done or was given
    /// to someone else.
    TaskSeen {
        task_id: Uuid,
    },
    /// Someone asked the person to join a list of shared costs. Never says what is on it.
    CostListAsked {
        server_id: Uuid,
        channel_id: Uuid,
        list_id: Uuid,
    },
    /// Something about a list of shared costs that the person is on, was on, or was asked to
    /// join. This must not become an `Event`: its number would show others that there is one.
    CostsChanged {
        server_id: Uuid,
        channel_id: Uuid,
        list_id: Uuid,
    },
    /// Something broke, and the person should know. Goes to whoever has the role or was put in
    /// charge.
    IncidentOpened {
        server_id: Uuid,
        channel_id: Uuid,
        incident_id: Uuid,
    },
    /// Such news is not new to the person any more: they saw it, or it is over.
    IncidentSeen {
        incident_id: Uuid,
    },
    /// A match of the person's can be played now.
    MatchReady {
        channel_id: Uuid,
        tournament_id: Uuid,
        number: usize,
    },
    /// The person turned the reminder of one event on or off.
    EventReminderChanged {
        event_id: Uuid,
    },
    /// There is something new to tell about events, votes on game nights, games that the person is
    /// in for, or spots. The live connections take it from here, and it never reaches an app: see
    /// `planned::tell_devices`.
    EventNews,
    /// This never goes through PostgreSQL. Each connection sends the notice itself, if the
    /// person may see it.
    EventNotice {
        notice_id: Uuid,
    },
    /// The same for a game that the person is in for.
    PlayersNotice {
        notice_id: Uuid,
    },
    /// The same for a spot that the person stands by for.
    SpotNotice {
        notice_id: Uuid,
    },
    /// The same for a vote on a game night.
    GameVoteNotice {
        notice_id: Uuid,
    },
    /// Something about a stand-in that concerns the person: see `stand_ins::show`.
    StandInsChanged {
        server_id: Uuid,
    },
    /// Someone whom the person follows started to stream.
    StreamStarted {
        server_id: Uuid,
        channel_id: Uuid,
        message_id: Uuid,
    },
    /// The list of messages that the person keeps for later changed.
    LaterChanged,
    /// The person was given a badge, lost one, or answered on another device.
    BadgesChanged {
        server_id: Uuid,
    },
    /// The person joined or left a game club, finished a part, or opened or closed a talk.
    ClubMarked {
        channel_id: Uuid,
        club_id: Uuid,
    },
    /// Someone else saved something that the person said.
    Quoted {
        server_id: Uuid,
        quote_id: Uuid,
    },
    /// Someone typed what the person said, and asks whether it may go into the quote book.
    QuoteQuestion {
        server_id: Uuid,
        question_id: Uuid,
    },
    /// The person saw the message of the day of this server, or is done with its welcome page.
    WelcomeSeen {
        server_id: Uuid,
    },
    /// The person has seen the new quotes about them, answered a question about one, or changed
    /// whether others may quote them.
    QuotesChanged {
        server_id: Uuid,
    },
    /// Something that they can see on the game shelf of this server.
    ShelfChanged {
        server_id: Uuid,
    },
    /// What the person has to hear about worlds that they had: see `shelf::world_notices`.
    WorldNoticesChanged,
}

#[derive(Clone, Copy)]
pub enum Event {
    ServerUpdated,
    /// Roles, or who holds them, or channel permissions changed.
    AccessChanged,
    ChannelsChanged,
    /// Like `ChannelsChanged`, for the pet of one channel. Only those who can see the channel
    /// hear of it, because this can tell when people meet.
    PetChanged(Uuid),
    /// Emoji were added, renamed or removed.
    EmojiChanged,
    /// The welcome page or the message of the day.
    WelcomeChanged,
    MemberJoined(Uuid),
    MemberLeft(Uuid),
    /// A new display name, look, picture, banner, join sound, status, text about themselves
    /// or badge that they show, or what they can help with.
    MemberUpdated(Uuid),
    /// Everything that someone wrote here was erased. Apps get a `resync` instead.
    AccountDeleted,
    MessageCreated {
        channel: Uuid,
        message: Uuid,
    },
    MessageUpdated {
        channel: Uuid,
        message: Uuid,
    },
    /// Made or changed.
    TaskChanged {
        channel: Uuid,
        task: Uuid,
    },
    /// Its timeline, or who is in charge. Beginning and ending also change channels.
    IncidentChanged {
        channel: Uuid,
        incident: Uuid,
    },
    /// What counts as decided in this channel, or something about it. Says no more, so apps
    /// load the list again.
    DecisionsChanged {
        channel: Uuid,
    },
    /// Made, changed or deleted.
    TournamentChanged {
        channel: Uuid,
        tournament: Uuid,
    },
    /// Something about the events that people planned for this channel. Says no more, so apps
    /// load them again.
    PlansChanged {
        channel: Uuid,
    },
    /// Made, changed or ended, or what people see of each other in it.
    ClubChanged {
        channel: Uuid,
        club: Uuid,
    },
}

impl Event {
    fn parts(self) -> (&'static str, Option<Uuid>, Option<Uuid>) {
        match self {
            Event::ServerUpdated => ("server_updated", None, None),
            Event::AccessChanged => ("access_changed", None, None),
            Event::ChannelsChanged => ("channels_changed", None, None),
            Event::PetChanged(channel) => ("channels_changed", Some(channel), None),
            Event::EmojiChanged => ("emoji_changed", None, None),
            Event::WelcomeChanged => ("welcome_changed", None, None),
            Event::MemberJoined(user) => ("member_joined", None, Some(user)),
            Event::MemberLeft(user) => ("member_left", None, Some(user)),
            Event::MemberUpdated(user) => ("member_updated", None, Some(user)),
            Event::AccountDeleted => (ACCOUNT_DELETED, None, None),
            Event::MessageCreated { channel, message } => {
                ("message_created", Some(channel), Some(message))
            }
            Event::MessageUpdated { channel, message } => {
                ("message_updated", Some(channel), Some(message))
            }
            Event::TaskChanged { channel, task } => (TASK_CHANGED, Some(channel), Some(task)),
            Event::IncidentChanged { channel, incident } => {
                (INCIDENT_CHANGED, Some(channel), Some(incident))
            }
            Event::DecisionsChanged { channel } => (DECISIONS_CHANGED, Some(channel), None),
            Event::TournamentChanged { channel, tournament } => {
                (TOURNAMENT_CHANGED, Some(channel), Some(tournament))
            }
            Event::ClubChanged { channel, club } => (CLUB_CHANGED, Some(channel), Some(club)),
            Event::PlansChanged { channel } => (PLANS_CHANGED, Some(channel), None),
        }
    }
}

/// Makes other changes to this server wait until the transaction ends. Take this
/// before checking permissions for a change to roles, members or channels.
pub async fn lock_server(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    sqlx::query_scalar::<_, i32>("SELECT 1 FROM servers WHERE id = $1 FOR NO KEY UPDATE")
        .bind(server_id)
        .fetch_one(db)
        .await?;
    Ok(())
}

/// Records an event and returns its number. Call inside the transaction that makes
/// the change: both then commit together, or not at all.
///
/// Every change to who can see a channel needs an event without a channel, such as
/// `AccessChanged`. Live connections only look up again what someone may see after such
/// an event, so without one they would keep sending messages from channels that are now
/// hidden.
pub async fn emit(db: &mut PgConnection, server_id: Uuid, event: Event) -> Result<i64> {
    record(db, server_id, event.parts(), None).await
}

/// One event for many messages of a channel that were deleted together.
pub async fn emit_deleted(
    db: &mut PgConnection,
    server_id: Uuid,
    channel_id: Uuid,
    messages: &[Uuid],
) -> Result<i64> {
    record(db, server_id, (MESSAGES_DELETED, Some(channel_id), None), Some(messages)).await
}

async fn record(
    db: &mut PgConnection,
    server_id: Uuid,
    (kind, channel_id, subject_id): (&str, Option<Uuid>, Option<Uuid>),
    subject_ids: Option<&[Uuid]>,
) -> Result<i64> {
    let seq: i64 = sqlx::query_scalar(
        "WITH next AS (
             UPDATE servers SET last_event = last_event + 1 WHERE id = $1 RETURNING last_event)
         INSERT INTO events (server_id, seq, kind, channel_id, subject_id, subject_ids)
         SELECT $1, last_event, $2, $3, $4, $5 FROM next RETURNING seq",
    )
    .bind(server_id)
    .bind(kind)
    .bind(channel_id)
    .bind(subject_id)
    .bind(subject_ids)
    .fetch_optional(&mut *db)
    .await?
    .ok_or(Error::NotFound)?;
    notify(db, format!("server:{server_id}:{seq}")).await?;
    Ok(seq)
}

/// The same for many messages at once, each with its channel first.
pub async fn emit_messages_updated(
    db: &mut PgConnection,
    server_id: Uuid,
    messages: impl IntoIterator<Item = (Uuid, Uuid)>,
) -> Result<()> {
    let (channels, messages): (Vec<Uuid>, Vec<Uuid>) = messages.into_iter().unzip();
    let last: Option<i64> = sqlx::query_scalar(
        "WITH next AS (
             UPDATE servers SET last_event = last_event + cardinality($2)
             WHERE id = $1 RETURNING last_event - cardinality($2) AS before),
         added AS (
             INSERT INTO events (server_id, seq, kind, channel_id, subject_id)
             SELECT $1, before + number, 'message_updated', channel, message
             FROM next, unnest($2, $3) WITH ORDINALITY AS m (channel, message, number)
             RETURNING seq)
         SELECT max(seq) FROM added",
    )
    .bind(server_id)
    .bind(channels)
    .bind(messages)
    .fetch_one(&mut *db)
    .await?;
    match last {
        Some(seq) => notify(db, format!("server:{server_id}:{seq}")).await,
        None => Ok(()),
    }
}

/// For a server that was deleted, and so cannot have events of its own.
pub async fn wake_server(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    notify(db, format!("server:{server_id}:{}", i64::MAX)).await
}

pub async fn wake_user(db: &mut PgConnection, user_id: Uuid) -> Result<()> {
    notify(db, format!("user:{user_id}")).await
}

pub async fn tell_person(db: &mut PgConnection, user_id: Uuid, change: Personal) -> Result<()> {
    tell_people(db, &[user_id], change).await
}

pub async fn tell_people(db: &mut PgConnection, people: &[Uuid], change: Personal) -> Result<()> {
    tell_each(db, "personal", people, change).await
}

/// Has connected apps get the counters of this channel. Like `Personal`, this is not stored,
/// because it would be a record of when people counted.
pub async fn counters_changed(
    db: &mut PgConnection,
    server_id: Uuid,
    channel_id: Uuid,
) -> Result<()> {
    notify(db, format!("counters:{server_id}:{channel_id}")).await
}

/// The same for the list of who picks next.
pub async fn picks_changed(db: &mut PgConnection, server_id: Uuid, channel_id: Uuid) -> Result<()> {
    notify(db, format!("picks:{server_id}:{channel_id}")).await
}

pub async fn tell_direct(db: &mut PgConnection, people: &[Uuid], news: News) -> Result<()> {
    tell_each(db, "direct", people, news).await
}

async fn tell_each(
    db: &mut PgConnection,
    kind: &str,
    people: &[Uuid],
    news: impl Serialize,
) -> Result<()> {
    let news = serde_json::to_string(&news).map_err(|e| Error::Internal(e.to_string()))?;
    sqlx::query("SELECT pg_notify($1, $4 || ':' || id || ':' || $3) FROM unnest($2::uuid[]) AS id")
        .bind(CHANNEL)
        .bind(people)
        .bind(news)
        .bind(kind)
        .execute(db)
        .await?;
    Ok(())
}

pub async fn wake_board(db: &mut PgConnection, board_id: Uuid) -> Result<()> {
    notify(db, format!("board:{board_id}")).await
}

/// PostgreSQL sends this only once the transaction commits.
async fn notify(db: &mut PgConnection, payload: String) -> Result<()> {
    sqlx::query("SELECT pg_notify($1, $2)").bind(CHANNEL).bind(payload).execute(db).await?;
    Ok(())
}

fn parse(payload: &str) -> Option<Wake> {
    match payload.splitn(3, ':').collect::<Vec<_>>()[..] {
        ["server", id, seq] => Some(Wake::Server(id.parse().ok()?, seq.parse().ok()?)),
        ["personal", id, change] => {
            Some(Wake::Personal(id.parse().ok()?, serde_json::from_str(change).ok()?))
        }
        ["counters", server, channel] => {
            Some(Wake::Counters(server.parse().ok()?, channel.parse().ok()?))
        }
        ["picks", server, channel] => {
            Some(Wake::Picks(server.parse().ok()?, channel.parse().ok()?))
        }
        ["direct", id, news] => {
            Some(Wake::Direct(id.parse().ok()?, serde_json::from_str(news).ok()?))
        }
        ["board", id] => Some(Wake::Board(id.parse().ok()?)),
        ["user", id] => Some(Wake::User(id.parse().ok()?)),
        _ => None,
    }
}

/// Passes PostgreSQL's notifications on to live connections, for ever.
pub async fn listen(db: PgPool, wakes: broadcast::Sender<Wake>) {
    let mut first = Wake::Everyone;
    loop {
        if let Err(error) = listen_once(&db, &wakes, first).await {
            tracing::warn!(%error, "lost the notification connection, retrying");
        }
        first = Wake::Missed;
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
}

async fn listen_once(
    db: &PgPool,
    wakes: &broadcast::Sender<Wake>,
    mut first: Wake,
) -> sqlx::Result<()> {
    let mut listener = PgListener::connect_with(db).await?;
    listener.listen(CHANNEL).await?;
    loop {
        // Notifications sent while we were not listening are lost, so have every
        // connection check for itself.
        let _ = wakes.send(first);
        first = Wake::Missed;
        while let Some(notification) = listener.try_recv().await? {
            if let Some(wake) = parse(notification.payload()) {
                let _ = wakes.send(wake);
            }
        }
    }
}

/// Removes old events, sessions, invites and unsent files once an hour, for ever.
pub async fn clean_up(db: PgPool) {
    let mut hourly = tokio::time::interval(Duration::from_secs(3600));
    loop {
        hourly.tick().await;
        if let Err(error) = clean_up_once(&db).await {
            tracing::warn!(%error, "clean-up failed");
        }
    }
}

pub async fn clean_up_once(db: &PgPool) -> sqlx::Result<()> {
    // A few at a time: a backlog must not run into the database's time limit, because
    // then every later attempt would too.
    for query in [
        "DELETE FROM events WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM events WHERE created_at < now() - interval '7 days' LIMIT 5000))",
        "DELETE FROM sessions WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM sessions WHERE lasts_until < now() LIMIT 5000))",
        "DELETE FROM ended_sessions WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM ended_sessions WHERE ended_at < now() - interval '90 days'
             LIMIT 5000))",
        "DELETE FROM tie_codes WHERE expires_at < now()",
        "DELETE FROM login_tests WHERE expires_at < now()",
        "DELETE FROM log WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM log WHERE created_at < now() - interval '90 days' LIMIT 5000))",
        "DELETE FROM timeouts WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM timeouts WHERE until < now() LIMIT 5000))",
        "DELETE FROM bans WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM bans WHERE until < now() LIMIT 5000))",
        "DELETE FROM lockdowns WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM lockdowns WHERE until < now() LIMIT 5000))",
        "DELETE FROM newcomers WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM newcomers WHERE expires_at < now() LIMIT 5000))",
        "UPDATE members SET let_in_at = NULL WHERE let_in_at < now() - interval '1 day'",
        // The longest that slow mode can be.
        "DELETE FROM slow_mode_writes WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM slow_mode_writes WHERE at < now() - interval '6 hours' LIMIT 5000))",
        "DELETE FROM quote_questions WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM quote_questions WHERE asked_at < now() - interval '30 days'
             LIMIT 5000))",
        // Longer than `bulk_delete` counts, so that one that goes on keeps its numbers.
        "DELETE FROM deletions WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM deletions WHERE created_at < now() - interval '2 days' LIMIT 5000))",
        "DELETE FROM invites WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM invites WHERE expires_at < now() LIMIT 5000))",
        "DELETE FROM daily_messages WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM daily_messages WHERE ends_at < now() LIMIT 5000))",
        "DELETE FROM caught_up_mentions WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM caught_up_mentions WHERE at < now() - interval '30 days' LIMIT 5000))",
        "DELETE FROM caught_up_polls WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM caught_up_polls WHERE at < now() - interval '30 days' LIMIT 5000))",
        "DELETE FROM caught_up_threads WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM caught_up_threads WHERE at < now() - interval '30 days' LIMIT 5000))",
        "DELETE FROM caught_up_servers WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM caught_up_servers WHERE at < now() - interval '30 days' LIMIT 5000))",
        // Closed ones as long as the log, and those that nobody closed for a year.
        "DELETE FROM reports WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM reports WHERE keep_until < now() OR NOT for_host
                 AND (closed_at < now() - interval '90 days'
                      OR created_at < now() - interval '1 year') LIMIT 5000))",
        // They left the page before, at the latest a day after they were called off. A planned
        // stream did so an hour after its start.
        "DELETE FROM planned_events WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM planned_events
             WHERE coalesce(called_off_at, ends_at, starts_at + CASE
                 WHEN streamer_id IS NULL THEN interval '4 hours' ELSE interval '1 hour' END)
                 < now() - interval '1 day' LIMIT 5000))",
        // A week after the last day that the question was about.
        "DELETE FROM free_time_answers WHERE ctid = ANY(ARRAY(
             SELECT a.ctid FROM free_time_answers a JOIN free_times f USING (message_id)
             WHERE f.ends_at < now() - interval '7 days' LIMIT 5000))",
        // Files that were announced or uploaded, but never sent. Also parts of a backup that no
        // index names. One that is locked is just being used.
        "DELETE FROM files WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM files WHERE message_id IS NULL AND board_id IS NULL
                 AND NOT sent_direct
                 AND section_id IS NULL AND NOT is_save
                 AND in_backup IS NOT TRUE AND created_at < now() - interval '1 day'
             LIMIT 5000 FOR UPDATE SKIP LOCKED))",
        // What was taken off the game shelf, and what it said before. The same 30 days as in
        // `shelf::kept_for`.
        "DELETE FROM shelf_games WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM shelf_games
             WHERE deleted_at < now() - interval '30 days' LIMIT 100))",
        "DELETE FROM shelf_sections WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM shelf_sections
             WHERE deleted_at < now() - interval '30 days' LIMIT 500))",
        "DELETE FROM shelf_versions WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM shelf_versions
             WHERE replaced_at < now() - interval '30 days' LIMIT 5000))",
        // Files that no version has any more.
        "DELETE FROM files WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM files f WHERE section_id IS NOT NULL AND NOT EXISTS (
                 SELECT FROM shelf_versions v
                 WHERE v.section_id = f.section_id AND f.id = ANY(v.file_ids)) LIMIT 500))",
        // An app that was away for longer than this starts over.
        "DELETE FROM board_changes WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM board_changes WHERE created_at < now() - interval '1 day' LIMIT 5000))",
        space::CLEAN_UP[0],
        space::CLEAN_UP[1],
        // Removed ones whose name no reaction needs any more.
        "DELETE FROM emoji WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM emoji e WHERE image IS NULL
                 AND NOT EXISTS (SELECT FROM reactions WHERE custom_id = e.id) LIMIT 5000))",
    ] {
        while sqlx::query(query).execute(db).await?.rows_affected() > 0 {}
    }
    direct::clean_up(db).await
}
