//! Lets people into voice channels. The media server does the rest: this server
//! never sees audio, video or the keys that encrypt them.

use std::{
    collections::{HashMap, HashSet},
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
    },
    time::{Duration, Instant},
};

use futures_util::{StreamExt, stream};
use jsonwebtoken::get_current_timestamp;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use tokio::sync::Mutex as AsyncMutex;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    boards,
    cameras::{Holder, Room},
    channels::Kind,
    config::CallConfig,
    direct,
    error::{Error, Result},
    extract::{Json, Path, Query},
    guests::{self, GuestCaller},
    incidents,
    media::{self, Device, Media, Rooms},
    permissions::Permissions,
    rounds,
    servers::ScreenLimits,
    stand_ins,
    temporary::{self, Guest},
};

type State = axum::extract::State<App>;

/// Long enough to connect. Being in a call does not depend on it.
const SECONDS: u64 = 5 * 60;
/// The same for a sound check, which is over in a minute.
const CHECK_SECONDS: u64 = 60;

#[derive(Serialize)]
pub struct Call {
    url: String,
    room: String,
    token: String,
    /// What the app must keep to when sharing a screen. A guest never does.
    #[serde(skip_serializing_if = "Option::is_none")]
    screen_limits: Option<ScreenLimits>,
    /// Whether this server knows raised hands and breaks. Older ones leave it out, and so do the
    /// calls of guests, who have neither.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    has_signs: bool,
    /// The kinds of rounds that this server knows. Left out in the same cases.
    #[serde(skip_serializing_if = "<[_]>::is_empty")]
    rounds: &'static [&'static str],
    /// Whether this server knows the line on a voice channel. Missing in the same cases.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    has_line: bool,
    /// Whether people here can step aside. Missing in the same cases.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    has_aside: bool,
    /// Whether this server can split a call into teams. Missing in the same cases.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    has_teams: bool,
    /// The same for a timer.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    has_timer: bool,
}

/// What LiveKit reads from the token, in the names it uses.
#[derive(Serialize)]
struct Grant {
    iss: String,
    sub: String,
    nbf: u64,
    exp: u64,
    name: String,
    video: Video,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Video {
    room: String,
    room_join: bool,
    can_subscribe: bool,
    can_publish: bool,
    can_publish_data: bool,
    can_publish_sources: Vec<&'static str>,
}

pub async fn join(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<Json<Call>> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let (kind, name, allows_visitors): (Kind, String, bool) = sqlx::query_as(
        "SELECT c.kind, u.display_name, c.allows_visitors FROM channels c, users u WHERE c.id = $1 AND u.id = $2",
    )
    .bind(channel_id)
    .bind(caller.user_id)
    .fetch_one(&mut *db)
    .await?;
    let is_let_in = allows_visitors && app.knocks.is_visitor(channel_id, caller.user_id);
    if !access.may_be_in_call(channel_id, is_let_in) {
        access.require_in(channel_id, Permissions::CONNECT)?;
    }
    if kind != Kind::Voice {
        return Err(Error::Forbidden("Text channels do not hold calls."));
    }
    let screen_limits = screen_limits(&mut db, &access).await?;
    let Some(config) = &app.config.calls else {
        return Err(Error::Unavailable("Calls are not set up on this server."));
    };
    temporary::require_seat(&app, &mut db, &access, channel_id).await?;
    temporary::note_joining(&mut db, channel_id).await?;
    incidents::note_joining(&mut db, channel_id).await?;

    drop(db);
    stand_ins::owner_is_here(&app.db, caller.user_id).await?;
    if let Some(media) = &app.media {
        let device = (caller.user_id, caller.session_id);
        let heard = app.keys.is_heard_in(device, channel_id);
        let identity = format!("{}:{}", caller.user_id, caller.session_id);
        if let Some(turn) = app.old_whispers.find(channel_id, &identity, heard) {
            let _alone = turn.lock().await;
            if let Err(error) = media.end_whisper(channel_id, &identity).await {
                // The app can't connect either while the media server is away.
                tracing::debug!(?error, "could not look for an old whisper connection");
            }
        }
    }

    let device = (caller.user_id, caller.session_id);
    // Its room closes with the next look around.
    app.sound_checks.end(caller.session_id);
    let permissions = access.channel(channel_id);
    let permissions = app.rounds.limit(channel_id, caller.user_id, permissions);
    let mut call = let_in(config, channel_id, device, name, permissions)?;
    call.screen_limits = Some(screen_limits);
    call.has_signs = true;
    call.rounds = rounds::KINDS;
    call.has_line = true;
    call.has_aside = true;
    call.has_teams = true;
    call.has_timer = true;
    Ok(Json(call))
}

/// A token for the call of a channel, for a device that may be in it.
pub fn let_in(
    config: &CallConfig,
    channel_id: Uuid,
    (user, session): (Uuid, Uuid),
    name: String,
    permissions: Permissions,
) -> Result<Call> {
    let sources = media::sources(permissions);
    let room = channel_id.to_string();
    let now = get_current_timestamp();
    let grant = Grant {
        iss: config.api_key.clone(),
        sub: format!("{user}:{session}"),
        nbf: now,
        exp: now + SECONDS,
        name,
        video: Video {
            room: room.clone(),
            room_join: true,
            can_subscribe: true,
            // An empty list of sources would mean "any source" to LiveKit.
            can_publish: !sources.is_empty(),
            // The call key design does not trust these messages, so nobody may send them.
            can_publish_data: false,
            can_publish_sources: sources,
        },
    };
    let token = media::sign(config, &grant)?;
    Ok(Call {
        url: config.public_url.clone(),
        room,
        token,
        screen_limits: None,
        has_signs: false,
        rounds: &[],
        has_line: false,
        has_aside: false,
        has_teams: false,
        has_timer: false,
    })
}

/// The same for a guest, for the only call that they may be in.
pub async fn join_as_guest(app: State, guest: GuestCaller) -> Result<Json<Call>> {
    let channel_id = guest.channel_id;
    let Some(config) = &app.config.calls else {
        return Err(Error::Unavailable("Calls are not set up on this server."));
    };
    let mut db = app.db.acquire().await?;
    let permissions = guest.permissions;
    temporary::require_seat_for(&app, &mut db, guest.id, permissions, channel_id).await?;
    temporary::note_joining(&mut db, channel_id).await?;
    incidents::note_joining(&mut db, channel_id).await?;
    // The media server doesn't have to know what they typed. Apps don't look there.
    let_in(config, channel_id, (guest.id, guest.session_id), String::new(), permissions).map(Json)
}

/// What this person's app has to keep to.
async fn screen_limits(db: &mut PgConnection, access: &Access) -> Result<ScreenLimits> {
    let limits: ScreenLimits = sqlx::query_as(
        "SELECT screen_max_height, screen_max_fps, screen_max_kbps FROM servers WHERE id = $1",
    )
    .bind(access.server_id)
    .fetch_one(db)
    .await?;
    Ok(limits.for_person(&access.limits))
}

/// The way in for an extra connection of a device.
#[derive(Serialize)]
pub struct Extra {
    url: String,
    room: String,
    token: String,
    /// Only for a share: what the app must keep to.
    #[serde(skip_serializing_if = "Option::is_none")]
    screen_limits: Option<ScreenLimits>,
}

/// A token for a connection that sends one thing and hears nothing. Without anything to
/// send, it is for one that only receives.
pub fn extra(
    config: &CallConfig,
    channel_id: Uuid,
    identity: String,
    sources: &[&'static str],
) -> Result<Json<Extra>> {
    let room = channel_id.to_string();
    let now = get_current_timestamp();
    let grant = Grant {
        iss: config.api_key.clone(),
        sub: identity,
        nbf: now,
        exp: now + SECONDS,
        // Apps don't show this connection, so it needs no name.
        name: String::new(),
        video: Video {
            room: room.clone(),
            room_join: true,
            // This is also how the server tells it from someone in the call.
            can_subscribe: sources.is_empty(),
            can_publish: !sources.is_empty(),
            can_publish_data: false,
            can_publish_sources: sources.to_vec(),
        },
    };
    let token = media::sign(config, &grant)?;
    Ok(Json(Extra { url: config.public_url.clone(), room, token, screen_limits: None }))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Wanted {
    /// Only for a share that has some, because losing `speak` or `share_sound` ends such a
    /// connection.
    #[serde(default)]
    pub sound: bool,
}

/// Lets a device send its screen over a connection of its own, which can send a screen, its
/// sound if the person may send that, and nothing else, and hears nothing. The device has to be in
/// the call, or have started a stream that does not need the call.
pub async fn share(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Query(wanted): Query<Wanted>,
) -> Result<Json<Extra>> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let permissions = access.channel(channel_id);
    let permissions = app.rounds.limit(channel_id, caller.user_id, permissions);
    if !permissions.contains(Permissions::SHARE_IN_CALL) {
        return Err(Error::Forbidden("You may not share your screen in that channel."));
    }
    let Some(config) = &app.config.calls else {
        return Err(Error::Unavailable("Calls are not set up on this server."));
    };
    let device = (caller.user_id, caller.session_id);
    if !app.keys.is_member(device, channel_id) && !app.keys.streams(device, channel_id) {
        return Err(Error::Conflict("This device is not in that channel's call."));
    }
    let limits = screen_limits(&mut db, &access).await?;
    let suffix = media::SHARE_SUFFIX;
    let identity = format!("{}:{}{suffix}", caller.user_id, caller.session_id);
    let sources: &[_] = if wanted.sound && permissions.contains(Permissions::SEND_SHARE_SOUND) {
        &media::SHARE_WITH_SOUND
    } else {
        &media::SHARE_SOURCES
    };
    let mut made = extra(config, channel_id, identity, sources)?;
    made.0.screen_limits = Some(limits);
    Ok(made)
}

/// Lets a device send the voice of its owner to those who watch what it shares, over a
/// connection of its own that sends nothing else and hears nothing.
pub async fn share_voice(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Extra>> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let permissions = access.channel(channel_id);
    let permissions = app.rounds.limit(channel_id, caller.user_id, permissions);
    if !permissions.contains(Permissions::SHARE_IN_CALL)
        || !permissions.contains(Permissions::SPEAK)
    {
        return Err(Error::Forbidden("You may not speak while you share in that channel."));
    }
    let Some(config) = &app.config.calls else {
        return Err(Error::Unavailable("Calls are not set up on this server."));
    };
    if !app.keys.is_sharer((caller.user_id, caller.session_id), channel_id) {
        return Err(Error::Conflict("This device shares nothing in that channel."));
    }
    let suffix = media::SHARE_VOICE_SUFFIX;
    let identity = format!("{}:{}{suffix}", caller.user_id, caller.session_id);
    extra(config, channel_id, identity, &media::SHARE_VOICE_SOURCES)
}

/// Lets a device that is in the watch group of a share receive it without being in the
/// call. It can't send anything.
pub async fn watch(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Extra>> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::CONNECT)?;
    let Some(config) = &app.config.calls else {
        return Err(Error::Unavailable("Calls are not set up on this server."));
    };
    if !app.keys.is_viewer((caller.user_id, caller.session_id), channel_id) {
        return Err(Error::Conflict("This device watches nothing in that channel."));
    }
    let suffix = media::WATCH_SUFFIX;
    let identity = format!("{}:{}{suffix}", caller.user_id, caller.session_id);
    extra(config, channel_id, identity, &[])
}

/// Gives the speaker of a whisper group a way to send it into another channel. The
/// connection can send sound and nothing else, and hears nothing.
pub async fn whisper(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Extra>> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    if !access.may_whisper_to(channel_id)
        || app.rounds.mutes_anywhere(caller.user_id, Instant::now())
    {
        return Err(Error::Forbidden("You may not whisper to that channel."));
    }
    let Some(config) = &app.config.calls else {
        return Err(Error::Unavailable("Calls are not set up on this server."));
    };
    let device = (caller.user_id, caller.session_id);
    if app.keys.is_in_call(device, channel_id) {
        // LiveKit would drop the connection to the call.
        return Err(Error::Conflict("This device is in that channel's call already."));
    }
    if !app.keys.is_heard_in(device, channel_id) {
        // Its people could see the connection, so there is none without a reason.
        return Err(Error::Conflict("Nobody listens to your whispers there yet."));
    }
    let identity = format!("{}:{}", caller.user_id, caller.session_id);
    app.old_whispers.note(channel_id, &identity);
    extra(config, channel_id, identity, &media::WHISPER_SOURCES)
}

/// Which devices may have a whisper connection to a channel, as far as this server knows.
/// Joining a call has to end that connection first, and nobody else should wait for that.
#[derive(Default)]
pub struct OldWhispers {
    known: Mutex<HashMap<(Uuid, String), Known>>,
    /// Whether the media server has told who whispers since this server started.
    is_complete: AtomicBool,
}

struct Known {
    last: Instant,
    /// Held while ending the connection, so that it can't hit the connection to a call that
    /// the same device opens next.
    turn: Arc<AsyncMutex<()>>,
}

impl OldWhispers {
    /// Longer than a token works, also with a clock that is a minute off.
    const KEPT: Duration = Duration::from_secs(2 * SECONDS);

    /// This device has such a connection, or can open one from now on.
    fn note(&self, channel_id: Uuid, identity: &str) -> Arc<AsyncMutex<()>> {
        let mut known = self.known.lock().unwrap_or_else(|e| e.into_inner());
        let last = Instant::now();
        let entry = known.entry((channel_id, identity.to_owned()));
        let entry = entry.or_insert_with(|| Known { last, turn: Arc::default() });
        entry.last = last;
        entry.turn.clone()
    }

    /// The lock to hold while ending the connection. `None` if there can't be one.
    fn find(&self, channel_id: Uuid, identity: &str, heard: bool) -> Option<Arc<AsyncMutex<()>>> {
        if heard || !self.is_complete.load(Ordering::Acquire) {
            return Some(self.note(channel_id, identity));
        }
        let known = self.known.lock().unwrap_or_else(|e| e.into_inner());
        known.get(&(channel_id, identity.to_owned())).map(|known| known.turn.clone())
    }

    /// Takes in every whisper connection that the media server knows of.
    fn update(&self, devices: &[Device]) {
        for device in devices {
            self.note(device.channel_id, &device.identity);
        }
        let mut known = self.known.lock().unwrap_or_else(|e| e.into_inner());
        // Not one whose lock is in use, or two could hold a lock for the same device.
        known.retain(|_, k| k.last.elapsed() < Self::KEPT || Arc::strong_count(&k.turn) > 1);
        self.is_complete.store(true, Ordering::Release);
    }
}

/// A call that has been empty for this long is over. Shorter than that, and people may
/// only have lost their connection.
pub const OVER_AFTER: Duration = Duration::from_secs(30);

/// Longer than anyone asks about in `Seen::is_over`.
const REMEMBER: Duration = boards::EMPTY_FOR;

/// Remembers which calls had people in them, to know when one is over.
#[derive(Default)]
pub struct Seen {
    /// Since when the media server has answered without a gap. Before that, a call may
    /// have been going on unseen.
    since: Option<Instant>,
    occupied: HashMap<Uuid, Instant>,
}

impl Seen {
    /// The media server did not answer.
    pub fn lost(&mut self) {
        *self = Self::default();
    }

    pub fn update(&mut self, now: Instant, occupied: impl IntoIterator<Item = Uuid>) {
        self.since.get_or_insert(now);
        self.occupied.retain(|_, last| now.duration_since(*last) < REMEMBER);
        self.occupied.extend(occupied.into_iter().map(|id| (id, now)));
    }

    /// Whether a call has been empty for this long, which can be up to `REMEMBER`.
    pub fn is_over(&self, now: Instant, channel_id: Uuid, wait: Duration) -> bool {
        let waited = |start: &Instant| now.duration_since(*start) >= wait;
        self.since.as_ref().is_some_and(waited) && self.occupied.get(&channel_id).is_none_or(waited)
    }
}

/// Lets people whom a moderator took out come back once that call is over.
pub async fn end_removals(
    app: &App,
    seen: &mut Seen,
    devices: &[Device],
    now: Instant,
) -> Result<()> {
    let removed: HashSet<(Uuid, Uuid)> =
        sqlx::query_as("SELECT channel_id, user_id FROM call_limits WHERE kind = 'removed'")
            .fetch_all(&app.db)
            .await?
            .into_iter()
            .collect();
    // Someone who was taken out and has yet to go does not keep the call going.
    let present = devices.iter().filter_map(|d| Some((d.channel_id, d.owner()?.0)));
    // Someone who streams from outside the call uses the channel too.
    let streaming = app.keys.running_streams().into_iter().map(|s| (s.0, s.2));
    // So does someone who watches a video there with others.
    let streaming = streaming.chain(app.videos.viewers());
    let used = present.chain(streaming).filter(|p| !removed.contains(p)).map(|p| p.0);
    // The call of a channel that is split goes on in its teams, and comes back from there.
    let teams: Vec<(Uuid, Uuid)> =
        sqlx::query_as("SELECT channel_id, split_from FROM teams").fetch_all(&app.db).await?;
    seen.update(now, used.chain(teams.iter().map(|team| team.1)));
    // The channel of a team may be empty for a while, and people come back to it.
    let teams: HashSet<Uuid> = teams.into_iter().map(|team| team.0).collect();
    let over: Vec<Uuid> = removed
        .iter()
        .map(|r| r.0)
        .filter(|id| !teams.contains(id) && seen.is_over(now, *id, OVER_AFTER))
        .collect();
    if !over.is_empty() {
        // Not a new one: its call may have been too short to be seen.
        sqlx::query(
            "DELETE FROM call_limits WHERE kind = 'removed' AND channel_id = ANY($1)
             AND created_at < now() - make_interval(secs => $2)",
        )
        .bind(over)
        .bind(OVER_AFTER.as_secs_f64())
        .execute(&app.db)
        .await?;
    }
    Ok(())
}

/// What has to happen to a device so that it matches what its owner may do now.
pub enum Fix {
    Remove,
    /// Only a share, and its owner may still be in the call.
    EndShare,
    Limit(Vec<&'static str>),
    /// Only a share. Its picture goes on.
    SilenceShare,
}

pub type Fixes<'a> = Vec<(&'a Device, Fix)>;

/// The channel and user of everyone with a device that has to go.
pub fn being_removed(fixes: &Fixes) -> HashSet<(Uuid, Uuid)> {
    let removed = fixes.iter().filter(|(_, fix)| matches!(fix, Fix::Remove));
    removed.filter_map(|(device, _)| Some((device.channel_id, device.owner()?.0))).collect()
}

/// Brings every call in line with what people may do at this moment.
pub async fn enforce(media: &Media, fixes: Fixes<'_>) -> Result<()> {
    // A list first: the compiler cannot follow the lifetimes through a mapped stream.
    let work: Vec<_> = fixes.into_iter().map(|(device, fix)| apply(media, device, fix)).collect();
    let results: Vec<Result<()>> = stream::iter(work).buffer_unordered(8).collect().await;
    // Try all of them, even when one fails. The next round tries again.
    results.into_iter().collect()
}

async fn apply(media: &Media, device: &Device, fix: Fix) -> Result<()> {
    match fix {
        Fix::Remove | Fix::EndShare => media.remove(device).await,
        Fix::Limit(sources) => media.limit(device, &sources).await,
        Fix::SilenceShare => media.silence_share(device).await,
    }
}

/// Finds what is not in line with what people may do at this moment. This is how being
/// kicked, banned, signed out or limited reaches a call. It compares everything instead
/// of following changes, so nothing is lost when either server restarts, and someone who
/// comes back with an old token is taken out again.
pub async fn find_fixes<'a>(app: &App, rooms: &'a Rooms) -> Result<Fixes<'a>> {
    let devices: Vec<&Device> = rooms.in_calls.iter().chain(&rooms.sharing).collect();
    if devices.is_empty() {
        app.seats.assign(&[]);
        app.cameras.assign(&[]);
        return Ok(Vec::new());
    }
    let mut db = app.db.acquire().await?;
    let session_ids: Vec<Uuid> = devices.iter().filter_map(|d| d.owner()).map(|o| o.1).collect();
    let sessions: HashSet<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT user_id, id FROM sessions WHERE id = ANY($1) AND expires_at > now()",
    )
    .bind(session_ids)
    .fetch_all(&mut *db)
    .await?
    .into_iter()
    .collect();
    let channel_ids: Vec<Uuid> = devices.iter().map(|d| d.channel_id).collect();
    let channels: HashMap<Uuid, (Uuid, i32, Option<i32>, bool)> = sqlx::query_as(
        "SELECT c.id, c.server_id, s.max_cameras, t.max_people, c.allows_visitors FROM channels c
         JOIN servers s ON s.id = c.server_id
         LEFT JOIN temporary_channels t ON t.channel_id = c.id
         WHERE c.id = ANY($1) AND c.kind = 'voice'",
    )
    .bind(channel_ids)
    .fetch_all(&mut *db)
    .await?
    .into_iter()
    .map(|(id, server, max_cameras, max_people, allows_visitors)| {
        (id, (server, max_cameras, max_people, allows_visitors))
    })
    .collect();

    let private = in_private_calls(&mut db, &devices).await?;
    let continuing = continuing_streams(app, &mut db).await?;
    let in_calls: HashSet<_> = rooms.in_calls.iter().map(|d| (d.channel_id, d.owner())).collect();

    let others: Vec<Uuid> = devices
        .iter()
        .filter_map(|device| device.owner())
        .filter(|owner| !sessions.contains(owner))
        .map(|owner| owner.1)
        .collect();
    let without_account = guests::rights(app, &mut db, &others).await?;

    // Everyone's permissions, by server. They are only for this round.
    let mut people = HashMap::<Uuid, Vec<Uuid>>::new();
    for device in &devices {
        if let Some(owner) = device.owner().filter(|owner| sessions.contains(owner))
            && let Some((server, ..)) = channels.get(&device.channel_id)
        {
            people.entry(*server).or_default().push(owner.0);
        }
    }
    let mut known = HashMap::<Uuid, HashMap<Uuid, Access>>::new();
    for (server, people) in people {
        known.insert(server, Access::find_all(&mut db, server, &people).await?);
    }
    let mut fixes = Vec::new();
    // The devices that may be in their call, if there is room for the person.
    let mut allowed = Vec::new();
    let mut guests = Vec::new();
    let mut cameras = Vec::new();
    // They take no place of their own.
    let mut sharing = Vec::new();
    for device in devices {
        let private_owner = device.owner().filter(|o| private.contains(&(device.channel_id, *o)));
        if let Some(owner) = private_owner {
            // Everyone there may do the same, and nothing is full.
            if device.is_of_share() {
                sharing.push((device, owner, direct::CALL_RIGHTS));
            } else {
                allowed.push(device);
                cameras.push(Holder {
                    channel_id: device.channel_id,
                    identity: &device.identity,
                    is_on: device.has_camera_on,
                    max_cameras: i32::MAX,
                });
                guests.push(Guest {
                    channel_id: device.channel_id,
                    user_id: owner.0,
                    is_let_in: false,
                    max_people: None,
                    permissions: direct::CALL_RIGHTS,
                });
            }
            continue;
        }
        let owner = device
            .owner()
            .filter(|owner| sessions.contains(owner) || without_account.contains_key(owner));
        let channel = channels.get(&device.channel_id);
        let (Some((user, session)), Some(&(server, max_cameras, max_people, allows_visitors))) =
            (owner, channel)
        else {
            // Signed out, the channel is gone, or this server never let them in.
            fixes.push((device, Fix::Remove));
            continue;
        };
        let access = known.get(&server).and_then(|people| people.get(&user));
        let guest = without_account.get(&(user, session));
        let permissions = match guest {
            Some(guest) => guest.in_channel(device.channel_id),
            None => access.map_or(Permissions::NONE, |access| access.channel(device.channel_id)),
        };
        // A guest has only their pass, and can't be let in to anything else.
        let is_let_in = guest.is_none() && app.knocks.is_visitor(device.channel_id, user);
        // A visit is only for the call itself.
        let visits = allows_visitors && is_let_in && !device.is_of_share();
        let may_be_in = match guest {
            Some(_) => permissions.contains(Permissions::CONNECT),
            None => access.is_some_and(|access| access.may_be_in_call(device.channel_id, visits)),
        };
        if !may_be_in {
            fixes.push((device, Fix::Remove));
            continue;
        }
        if device.is_of_share() {
            sharing.push((device, (user, session), permissions));
            continue;
        }
        let permissions = app.rounds.limit(device.channel_id, user, permissions);
        allowed.push(device);
        cameras.push(Holder {
            channel_id: device.channel_id,
            identity: &device.identity,
            is_on: device.has_camera_on,
            max_cameras,
        });
        guests.push(Guest {
            channel_id: device.channel_id,
            user_id: user,
            max_people,
            permissions,
            is_let_in,
        });
    }
    let too_many = app.seats.assign(&guests);
    let rooms = app.cameras.assign(&cameras);
    for ((device, guest), room) in allowed.into_iter().zip(guests).zip(rooms) {
        let mut sources = media::sources(guest.permissions);
        // What someone says into a sound check is not for the call.
        if device.owner().is_some_and(|(_, session)| app.sound_checks.is_running(session)) {
            sources.retain(|source| *source != "microphone");
        }
        if too_many.contains(&(guest.channel_id, guest.user_id)) {
            fixes.push((device, Fix::Remove));
            continue;
        }
        let mut no_camera = sources.clone();
        no_camera.retain(|source| *source != "camera");
        // Someone who was too late gets the right back once there is room. While there is none,
        // it does not matter who else has it.
        let is_right = match room {
            Room::Free => device.may_send(&sources),
            Room::Full => device.may_send(&sources) || device.may_send(&no_camera),
            Room::TooMany => device.may_send(&no_camera),
        };
        if !is_right {
            let right = if room == Room::Free { sources } else { no_camera };
            fixes.push((device, Fix::Limit(right)));
        }
    }
    for (device, owner, permissions) in sharing {
        // Never changed to fit, or it could end up with the rights of its device.
        let is_in_call = in_calls.contains(&(device.channel_id, Some(owner)))
            && !app.keys.is_no_member(owner, device.channel_id);
        let is_alone = !is_in_call
            && !app.keys.streams(owner, device.channel_id)
            && !continuing.contains(&(device.channel_id, owner.1));
        if too_many.contains(&(device.channel_id, owner.0)) {
            fixes.push((device, Fix::Remove));
        } else if is_alone
            || !permissions.contains(Permissions::SHARE_IN_CALL)
            || !device.has_share_rights(permissions)
            // Without a group, nobody could be meant to hear the voice.
            || device.is_share_voice()
                && (!app.keys.is_sharer(owner, device.channel_id)
                    || app.sound_checks.is_running(owner.1))
        {
            fixes.push((device, Fix::EndShare));
        } else {
            let limited = app.rounds.limit(device.channel_id, owner.0, permissions);
            if !device.has_share_rights(limited) {
                // Only for as long as a game mutes them, so the picture may stay.
                let fix = if device.is_share_voice() { Fix::EndShare } else { Fix::SilenceShare };
                fixes.push((device, fix));
            }
        }
    }
    Ok(fixes)
}

/// The conversation and owner of each of these devices that may be in the call of a private
/// conversation.
async fn in_private_calls(
    db: &mut PgConnection,
    devices: &[&Device],
) -> Result<HashSet<(Uuid, (Uuid, Uuid))>> {
    let asked: Vec<(Uuid, Uuid)> =
        devices.iter().filter_map(|d| Some((d.channel_id, d.owner()?.1))).collect();
    let found = direct::may_call(db, &asked).await?;
    Ok(found.into_iter().map(|(id, user, session)| (id, (user, session))).collect())
}

/// Takes the microphone of a device out of every call at once. [`find_fixes`] keeps it so while
/// a sound check runs, and gives it back afterwards.
pub async fn close_microphone(media: &Media, owner: (Uuid, Uuid)) -> Result<()> {
    let rooms = media.rooms().await?;
    for device in rooms.in_calls.iter().chain(&rooms.sharing) {
        if device.owner() != Some(owner) {
            continue;
        }
        if device.is_share_voice() {
            media.remove(device).await?;
        } else if let Some(others) = device.sources_without("MICROPHONE") {
            media.limit(device, &others).await?;
        }
    }
    Ok(())
}

/// A token for one of the two connections of a sound check. One sends and the other hears.
pub fn check_token(
    config: &CallConfig,
    room: &str,
    (user, session): (Uuid, Uuid),
    sends: bool,
) -> Result<String> {
    let now = get_current_timestamp();
    let sources = if sends { vec!["microphone"] } else { Vec::new() };
    let ending = if sends { "send" } else { "hear" };
    let grant = Grant {
        iss: config.api_key.clone(),
        sub: format!("{user}:{session}:check:{ending}"),
        nbf: now,
        exp: now + CHECK_SECONDS,
        name: String::new(),
        video: Video {
            room: room.to_owned(),
            room_join: true,
            can_subscribe: !sends,
            can_publish: sends,
            can_publish_data: false,
            can_publish_sources: sources,
        },
    };
    media::sign(config, &grant)
}

/// How long a stream may go on after a restart of this server before its app has started a
/// new group.
const START_AGAIN: Duration = Duration::from_secs(30);

/// The channel and session of the streams that were running when this server started a moment
/// ago. It has forgotten their groups. This never lets anyone in: a token needs a group.
async fn continuing_streams(app: &App, db: &mut PgConnection) -> Result<HashSet<(Uuid, Uuid)>> {
    let running_for = app.started.elapsed();
    if running_for >= START_AGAIN {
        return Ok(HashSet::new());
    }
    let found: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT s.channel_id, s.session_id FROM streams s JOIN messages m ON m.id = s.message_id
         WHERE s.ended_at IS NULL AND s.session_id IS NOT NULL
             AND m.created_at < now() - make_interval(secs => $1)",
    )
    .bind(running_for.as_secs_f64())
    .fetch_all(db)
    .await?;
    Ok(found.into_iter().collect())
}

/// Disconnects every whisper connection that has no group any more, or whose owner may not
/// whisper there. This is what stops a changed app with an old token.
pub async fn end_whispers(app: &App, media: &Media, devices: &[Device]) -> Result<()> {
    app.old_whispers.update(devices);
    if devices.is_empty() {
        return Ok(());
    }
    let mut db = app.db.acquire().await?;
    let mut ending = Vec::new();
    for device in devices {
        let mut may = false;
        if let Some(owner) = device.owner()
            && app.keys.whispers_to(owner, device.channel_id)
            && device.may_send(&media::WHISPER_SOURCES)
        {
            let access = find_access(&mut db, owner, device.channel_id).await?;
            may = access.is_some_and(|access| access.may_whisper_to(device.channel_id))
                && !app.rounds.mutes_anywhere(owner.0, Instant::now());
        }
        if !may {
            ending.push(device);
        }
    }
    drop(db);
    let mut done = Ok(());
    for device in ending {
        // Try all of them, even when one fails.
        let turn = app.old_whispers.note(device.channel_id, &device.identity);
        let _alone = turn.lock().await;
        done = done.and(media.end_whisper(device.channel_id, &device.identity).await);
    }
    done
}

/// Disconnects everyone who only watches, but is in no group of a share there, may not
/// connect, or has any other right. The rights are never changed to fit.
pub async fn end_watching(app: &App, media: &Media, devices: &[Device]) -> Result<()> {
    if devices.is_empty() {
        return Ok(());
    }
    let mut db = app.db.acquire().await?;
    let private = in_private_calls(&mut db, &devices.iter().collect::<Vec<_>>()).await?;
    let mut ending = Vec::new();
    for device in devices {
        let mut may = false;
        if let Some(owner) = device.owner()
            && app.keys.is_viewer(owner, device.channel_id)
            && device.only_receives()
        {
            if private.contains(&(device.channel_id, owner)) {
                continue;
            }
            let access = find_access(&mut db, owner, device.channel_id).await?;
            may = access.is_some_and(|access| {
                access.channel(device.channel_id).contains(Permissions::CONNECT)
            });
        }
        if !may {
            ending.push(device);
        }
    }
    drop(db);
    let work: Vec<_> = ending.into_iter().map(|device| media.remove(device)).collect();
    let results: Vec<Result<()>> = stream::iter(work).buffer_unordered(8).collect().await;
    // Try all of them, even when one fails.
    results.into_iter().collect()
}

/// What a device's owner may do in the server of a voice channel. `None` if the device is
/// signed out, they are no member, or there is no such channel.
async fn find_access(
    db: &mut PgConnection,
    (user, session): (Uuid, Uuid),
    channel_id: Uuid,
) -> Result<Option<Access>> {
    let server_id: Option<Uuid> = sqlx::query_scalar(
        "SELECT c.server_id FROM channels c, sessions s
         WHERE c.id = $1 AND c.kind = 'voice'
             AND s.id = $2 AND s.user_id = $3 AND s.expires_at > now()",
    )
    .bind(channel_id)
    .bind(session)
    .bind(user)
    .fetch_optional(&mut *db)
    .await?;
    let Some(server_id) = server_id else { return Ok(None) };
    Access::find(db, server_id, user).await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_call_is_over_only_after_it_was_seen_empty_for_a_while() {
        let (id, start) = (Uuid::nil(), Instant::now());
        let at = |seconds| start + Duration::from_secs(seconds);
        let mut seen = Seen::default();
        // Nobody there, but this server has only just started looking.
        seen.update(at(0), []);
        assert!(!seen.is_over(at(0), id, OVER_AFTER));
        seen.update(at(20), [id]);
        seen.update(at(49), []);
        assert!(!seen.is_over(at(49), id, OVER_AFTER));
        seen.update(at(50), []);
        assert!(seen.is_over(at(50), id, OVER_AFTER));
        // While the media server is away, a call may go on unseen.
        seen.lost();
        seen.update(at(90), []);
        assert!(!seen.is_over(at(90), id, OVER_AFTER));
        seen.update(at(120), []);
        assert!(seen.is_over(at(120), id, OVER_AFTER));
    }
}
