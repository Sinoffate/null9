//! Keeps track of who is online and who is in each voice channel. Nothing is stored:
//! once a second it looks at the open connections and asks the media server, so the
//! answer is right again soon after either server restarts.

use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    sync::Arc,
    time::{Duration, Instant},
};

use serde::Serialize;
use tokio::time::{self, MissedTickBehavior};
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    activity::Activities,
    boards::{self, OpenBoards},
    call_lines::Line,
    calls,
    error::Result,
    guests, incidents, keys,
    media::{Media, Rooms},
    pets, priority, sound_check,
    talking::Talkers,
    teams::{self, Shown, SplitNow},
    temporary,
    timers::{self, Timer},
    voice_state,
};

const EVERY: Duration = Duration::from_secs(1);
/// For how many seconds in a row the media server may fail before its calls are taken
/// to have ended.
const FAILURES_ALLOWED: u32 = 10;

/// Every server that has someone online or in a call.
pub type Everywhere = HashMap<Uuid, Arc<Present>>;
pub type Calls = BTreeMap<Uuid, BTreeMap<Uuid, InCall>>;
/// By channel and stream.
pub type Streams = BTreeMap<Uuid, BTreeMap<Uuid, Streaming>>;
type Guests = BTreeMap<Uuid, BTreeMap<Uuid, guests::Shown>>;

/// One person in a call, whichever device they use.
#[derive(Clone, Default, PartialEq, Serialize)]
pub struct InCall {
    pub sharing_screen: bool,
    #[serde(skip_serializing_if = "is_false")]
    pub has_camera_on: bool,
    /// By a moderator.
    #[serde(skip_serializing_if = "is_false")]
    pub camera_stopped: bool,
    /// By a moderator.
    pub muted: bool,
    /// By a game with secret roles, until its night ends.
    #[serde(skip_serializing_if = "is_false")]
    pub muted_by_game: bool,
    /// By themselves, on every device that they are in the call with. Their apps say so.
    #[serde(skip_serializing_if = "is_false")]
    pub self_muted: bool,
    /// The same for hearing nothing of the call.
    #[serde(skip_serializing_if = "is_false")]
    pub deafened: bool,
    /// One of their devices changes their voice, as its app says, but not how.
    #[serde(skip_serializing_if = "is_false")]
    pub voice_effect: bool,
    /// They may not be in the call any more, but may still hear it.
    pub being_removed: bool,
    /// They turned on "priority speaker", and may.
    pub priority: bool,
    /// They record the call on their own device, as their app says.
    pub recording: bool,
    /// Their place among the raised hands, from 1.
    #[serde(skip_serializing_if = "Option::is_none")]
    raised_hand: Option<usize>,
    /// Who let them in, for this visit only.
    #[serde(skip_serializing_if = "Option::is_none")]
    let_in_by: Option<Uuid>,
    /// For how many full minutes they have been on a break. Only while they are muted.
    #[serde(skip_serializing_if = "Option::is_none")]
    break_minutes: Option<u64>,
    /// They talk with a few others, and the rest of the call does not hear them.
    #[serde(skip_serializing_if = "is_false")]
    aside: bool,
    /// The groups of the shares that others can ask to watch, one for each device.
    #[serde(skip_serializing_if = "BTreeSet::is_empty")]
    pub watch_groups: BTreeSet<Uuid>,
    /// The same for the terminals they share. Apart, because an app from before would take
    /// them for screens.
    #[serde(skip_serializing_if = "BTreeSet::is_empty")]
    pub terminals: BTreeSet<Uuid>,
}

fn is_false(value: &bool) -> bool {
    !value
}

/// What an app needs to ask to watch a stream.
#[derive(Clone, PartialEq, Serialize)]
pub struct Streaming {
    user_id: Uuid,
    watch_group: Uuid,
}

/// Who is present in one server.
#[derive(Clone, Default, PartialEq, Serialize)]
pub struct Present {
    online: BTreeSet<Uuid>,
    /// The people in each voice channel.
    pub calls: Calls,
    /// What the people in these calls say that they are doing.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    lines: BTreeMap<Uuid, Line>,
    /// The streams that can be watched now, in the call or not.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    streams: Streams,
    /// The whiteboards that are open, by channel.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    boards: OpenBoards,
    /// What people play, if they want others to know. Only of those who are online.
    #[serde(skip_serializing_if = "Activities::is_empty")]
    pub activities: Activities,
    /// Those online who use none of their devices, if they want others to know.
    #[serde(skip_serializing_if = "BTreeSet::is_empty")]
    idle: BTreeSet<Uuid>,
    /// The voice channels that are split into teams.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    splits: BTreeMap<Uuid, SplitNow>,
    /// Teams that someone shows without moving anyone. Only to those in the same call.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    shown_teams: BTreeMap<Uuid, Shown>,
    /// By channel, and again for each team. Only to those in the same call.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    timers: BTreeMap<Uuid, Timer>,
    /// Those in `calls` who have no account, by channel. An app from before doesn't read this,
    /// and shows them as "Someone".
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    guests: Guests,
}

impl Present {
    /// Without the channels that this person cannot see.
    pub fn seen_by(&self, access: &Access) -> Self {
        let splits = self.splits.iter().filter(|(id, _)| access.can_view(**id));
        let is_in_call =
            |id: &Uuid| self.calls.get(id).is_some_and(|c| c.contains_key(&access.user_id));
        let mut shown_teams = visible(&self.shown_teams, access);
        shown_teams.retain(|id, _| is_in_call(id));
        let mut timers = visible(&self.timers, access);
        timers.retain(|id, _| is_in_call(id));
        Self {
            splits: splits.map(|(id, split)| (*id, split.seen_by(*id, access))).collect(),
            shown_teams,
            timers,
            online: self.online.clone(),
            calls: visible(&self.calls, access),
            lines: visible(&self.lines, access),
            streams: visible(&self.streams, access),
            boards: visible(&self.boards, access),
            activities: self.activities.clone(),
            idle: self.idle.clone(),
            guests: visible(&self.guests, access),
        }
    }

    /// The people in the call of one channel.
    pub fn call(&self, channel_id: Uuid) -> Option<&BTreeMap<Uuid, InCall>> {
        self.calls.get(&channel_id)
    }

    pub fn guests_in(&self, channel_id: Uuid) -> Option<&BTreeMap<Uuid, guests::Shown>> {
        self.guests.get(&channel_id)
    }

    pub fn channels_with_calls(&self) -> impl Iterator<Item = &Uuid> {
        self.calls.keys()
    }

    pub fn people_in_call(&self, channel: Uuid) -> impl Iterator<Item = Uuid> {
        self.calls.get(&channel).into_iter().flat_map(|people| people.keys().copied())
    }

    /// How many are in calls, and how many screens and streams they send.
    pub fn count_in_calls(&self) -> (usize, usize) {
        let mut sending = HashSet::new();
        for (channel, people) in &self.calls {
            let sharing = people.iter().filter(|(_, person)| person.sharing_screen);
            sending.extend(sharing.map(|(user, _)| (channel, user)));
        }
        for (channel, streams) in &self.streams {
            sending.extend(streams.values().map(|stream| (channel, &stream.user_id)));
        }
        (self.calls.values().map(BTreeMap::len).sum(), sending.len())
    }

    /// Those in `talking`, by channel and user, whom the others in a call can hear.
    pub fn talkers(&self, talking: &HashSet<(Uuid, Uuid)>) -> Talkers {
        let mut talkers = Talkers::new();
        for (channel, user) in talking {
            let person = self.calls.get(channel).and_then(|people| people.get(user));
            // A guest whose pass is only for listening can't be heard, whatever their app says.
            let listens = self.guests_in(*channel).and_then(|guests| guests.get(user));
            if listens.is_some_and(|guest| !guest.may_speak) {
                continue;
            }
            if person.is_some_and(|person| {
                !person.muted && !person.muted_by_game && !person.being_removed
            }) {
                talkers.entry(*channel).or_default().insert(*user);
            }
        }
        talkers
    }
}

fn visible<T: Clone>(channels: &BTreeMap<Uuid, T>, access: &Access) -> BTreeMap<Uuid, T> {
    let seen = channels.iter().filter(|(id, _)| access.can_view(**id));
    seen.map(|(id, what)| (*id, what.clone())).collect()
}

/// Keeps `app.presence` up to date, and calls in line with permissions, for ever.
pub async fn watch(app: App) {
    let mut ticks = time::interval(EVERY);
    ticks.set_missed_tick_behavior(MissedTickBehavior::Delay);
    // As the media server last told.
    let mut rooms = Rooms::default();
    let mut removing = HashSet::new();
    let mut seen = calls::Seen::default();
    let mut in_calls = calls::Seen::default();
    let mut nights = pets::Nights::default();
    let mut failures = 0;
    let mut database_failed = false;
    let mut enforcing_failed = false;
    loop {
        ticks.tick().await;
        if let Some(media) = &app.media {
            let answer = media.rooms().await;
            let answered = answer.is_ok();
            match answer {
                Ok(now) => {
                    if failures >= FAILURES_ALLOWED {
                        tracing::info!("the media server answers again");
                    }
                    failures = 0;
                    rooms = now;
                }
                Err(error) => {
                    seen.lost();
                    in_calls.lost();
                    failures = failures.saturating_add(1);
                    if failures == FAILURES_ALLOWED {
                        tracing::warn!(?error, "the media server does not answer");
                    }
                }
            }
            // First, so that a pass that ends now also ends the part in the call.
            guests::keep_in_line(&app, answered.then_some(&rooms.in_calls)).await;
            // Also without an answer, because moderators have to know who may still be
            // in a call.
            let media = answered.then_some(media);
            let done =
                correct(&app, media, &rooms, &mut seen, &mut in_calls, &mut nights, &mut removing)
                    .await;
            match done {
                Ok(()) if enforcing_failed && answered => {
                    tracing::info!("calls are in line with permissions again");
                    enforcing_failed = false;
                }
                Ok(()) => {}
                Err(error) => {
                    if !enforcing_failed {
                        tracing::warn!(?error, "could not bring calls in line with permissions");
                    }
                    enforcing_failed = true;
                }
            }
        }
        if app.media.is_none() {
            guests::keep_in_line(&app, None).await;
        }
        app.talking.set_devices(&rooms.in_calls);
        let calls = list(&rooms, &removing, &app.keys, &app.voice_states, failures);
        tell_private_calls(&app, &calls);
        let online = app.connections.people();
        if online.is_empty() && app.guests.connections.people().is_empty() && calls.is_empty() {
            // Nothing to tell, so leave the database alone.
            app.presence.send_replace(Arc::default());
            continue;
        }
        let mut streams = Streams::new();
        for (channel, stream, user_id, watch_group) in app.keys.running_streams() {
            let running = streams.entry(channel).or_default();
            running.insert(stream, Streaming { user_id, watch_group });
        }
        match find(&app, &online, &calls, &streams).await {
            Ok(now) => {
                database_failed = false;
                publish(&app, now);
            }
            Err(error) => {
                if !database_failed {
                    tracing::warn!(?error, "could not work out who is present");
                }
                database_failed = true;
            }
        }
    }
}

/// Tells the people in each private call what the others do in it. Someone whose call goes
/// directly to the other device is not on the media server, so their keys say who is in it.
fn tell_private_calls(app: &App, calls: &Calls) {
    let conversations = app.rings.conversations();
    if conversations.is_empty() {
        return;
    }
    let recording = app.keys.recordings.people();
    let shares = app.keys.shares();
    for id in conversations {
        let mut people = BTreeMap::<Uuid, InCall>::new();
        for (user, session) in app.keys.devices_in(id) {
            let on_server = calls.get(&id).and_then(|people| people.get(&user));
            let person = people.entry(user).or_insert_with(|| InCall {
                sharing_screen: on_server.is_some_and(|there| there.sharing_screen),
                has_camera_on: on_server.is_some_and(|there| there.has_camera_on),
                being_removed: on_server.is_some_and(|there| there.being_removed),
                self_muted: true,
                deafened: true,
                recording: recording.contains(&(id, user)),
                ..InCall::default()
            });
            let closed = app.voice_states.of(session, id);
            person.self_muted &= closed.muted;
            person.deafened &= closed.deafened;
            person.voice_effect |= closed.voice_effect;
        }
        for (_, user, group) in shares.iter().filter(|share| share.0 == id) {
            if let Some(person) = people.get_mut(user) {
                person.sharing_screen = true;
                person.watch_groups.insert(*group);
            }
        }
        app.rings.set_people(id, people);
    }
}

/// Corrects what people may do in calls, unless the media server is away, and finds who
/// has to go. Then deletes the temporary channels that nobody uses any more, and the voice
/// channels of what is over, closes such whiteboards, and counts game nights.
async fn correct(
    app: &App,
    media: Option<&Media>,
    rooms: &Rooms,
    seen: &mut calls::Seen,
    in_calls: &mut calls::Seen,
    nights: &mut pets::Nights,
    removing: &mut HashSet<(Uuid, Uuid)>,
) -> Result<()> {
    let devices = &rooms.in_calls;
    let fixes = calls::find_fixes(app, rooms).await;
    if let Ok(fixes) = &fixes {
        *removing = calls::being_removed(fixes);
    }
    let Some(media) = media else {
        app.seats.forget();
        return fixes.map(|_| ());
    };
    let enforced = match fixes {
        Ok(fixes) => calls::enforce(media, fixes).await,
        Err(error) => Err(error),
    };
    let whispers = calls::end_whispers(app, media, &rooms.whispering).await;
    let watching = calls::end_watching(app, media, &rooms.watching).await;
    let checks = sound_check::tidy(app, media, &rooms.sound_checks).await;
    let tidied = async {
        let now = Instant::now();
        calls::end_removals(app, seen, devices, now).await?;
        temporary::delete_empty(app, seen, now).await?;
        // `seen` counts a channel that is split as used, also when nobody is there.
        in_calls.update(now, devices.iter().map(|device| device.channel_id));
        timers::delete_old(app, in_calls, now).await?;
        incidents::delete_empty(app, seen, now).await?;
        boards::close_unused(app, seen, now).await
    };
    let tidied = tidied.await;
    let in_calls = devices.iter().filter_map(|d| Some((d.channel_id, d.owner()?.0)));
    let staying = in_calls.filter(|person| !removing.contains(person));
    pets::count_nights(app, nights, Instant::now(), staying).await;
    enforced.and(whispers).and(watching).and(checks).and(tidied)
}

/// Everyone in a call. Those in `removing` have to go and are still on the media server.
fn list(
    rooms: &Rooms,
    removing: &HashSet<(Uuid, Uuid)>,
    keys: &keys::Calls,
    voice_states: &voice_state::Said,
    failures: u32,
) -> Calls {
    let mut calls = Calls::new();
    for device in &rooms.in_calls {
        let Some((user, session)) = device.owner() else { continue };
        // After a while without news, only those who have to go still matter.
        if failures < FAILURES_ALLOWED || removing.contains(&(device.channel_id, user)) {
            let people = calls.entry(device.channel_id).or_default();
            let closed = voice_states.of(session, device.channel_id);
            let person = people.entry(user).or_insert(InCall {
                self_muted: true,
                deafened: true,
                ..InCall::default()
            });
            person.sharing_screen |= device.sharing_screen;
            person.has_camera_on |= device.has_camera_on;
            person.self_muted &= closed.muted;
            person.deafened &= closed.deafened;
            person.voice_effect |= closed.voice_effect;
        }
    }
    for share in &rooms.sharing {
        // Not someone in the call by itself.
        if let Some((user, _)) = share.owner()
            && let Some(person) = calls.get_mut(&share.channel_id).and_then(|c| c.get_mut(&user))
        {
            person.sharing_screen |= share.sharing_screen;
        }
    }
    for (channel, user, group) in keys.shares() {
        // Also while nobody watches, when the sharer sends nothing.
        if let Some(person) = calls.get_mut(&channel).and_then(|people| people.get_mut(&user)) {
            person.sharing_screen = true;
            person.watch_groups.insert(group);
        }
    }
    for (channel, user, group) in keys.terminals() {
        if let Some(person) = calls.get_mut(&channel).and_then(|people| people.get_mut(&user)) {
            person.terminals.insert(group);
        }
    }
    // The second part still has a call's keys.
    for (channel, user) in removing.iter().copied().chain(keys.being_removed()) {
        calls.entry(channel).or_default().entry(user).or_default().being_removed = true;
    }
    calls
}

async fn find(
    app: &App,
    online: &HashMap<Uuid, usize>,
    calls: &Calls,
    streams: &Streams,
) -> Result<HashMap<Uuid, Present>> {
    let mut found = HashMap::<Uuid, Present>::new();
    let activities = app.activities.now();
    let idle = app.idle.people(online);
    let members: Vec<(Uuid, Uuid)> =
        sqlx::query_as("SELECT server_id, user_id FROM members WHERE user_id = ANY($1)")
            .bind(online.keys().copied().collect::<Vec<_>>())
            .fetch_all(&app.db)
            .await?;
    for (server, user) in members {
        let present = found.entry(server).or_default();
        present.online.insert(user);
        if let Some(activity) = activities.get(&user) {
            present.activities.insert(user, Arc::clone(activity));
        }
        if idle.contains(&user) {
            present.idle.insert(user);
        }
    }
    for (server, open) in boards::all_open(app).await? {
        found.entry(server).or_default().boards = open;
    }
    let mut db = app.db.acquire().await?;
    for (server, channel, split) in teams::find(&mut db).await? {
        found.entry(server).or_default().splits.insert(channel, split);
    }
    for (server, channel, timer) in timers::find(&mut db).await? {
        found.entry(server).or_default().timers.insert(channel, timer);
    }
    drop(db);
    let mut shown_teams = app
        .shown_teams
        .now(|channel, user| calls.get(&channel).is_some_and(|people| people.contains_key(&user)));
    if !calls.is_empty() || !streams.is_empty() {
        let channels: Vec<(Uuid, Uuid)> =
            sqlx::query_as("SELECT server_id, id FROM channels WHERE id = ANY($1)")
                .bind(calls.keys().chain(streams.keys()).copied().collect::<Vec<_>>())
                .fetch_all(&app.db)
                .await?;
        let limits: HashSet<(String, Uuid, Uuid)> = sqlx::query_as(
            "SELECT kind, channel_id, user_id FROM call_limits
             WHERE kind IN ('muted', 'camera_stopped') AND channel_id = ANY($1)",
        )
        .bind(channels.iter().map(|(_, channel)| *channel).collect::<Vec<_>>())
        .fetch_all(&app.db)
        .await?
        .into_iter()
        .collect();
        let priority = priority::find(app).await?;
        let recording = app.keys.recordings.people();
        let everyone = calls.values().flat_map(|people| people.keys().copied());
        let without_account = guests::find(app, everyone).await?;
        for (server, channel) in channels {
            let present = found.entry(server).or_default();
            if let Some(running) = streams.get(&channel) {
                present.streams.insert(channel, running.clone());
            }
            let Some(mut people) = calls.get(&channel).cloned() else { continue };
            for (user, in_call) in &mut people {
                let has = |kind: &str| limits.contains(&(kind.to_owned(), channel, *user));
                in_call.muted = has("muted");
                in_call.muted_by_game = app.rounds.mutes(channel, *user, Instant::now());
                in_call.camera_stopped = has("camera_stopped");
                in_call.priority = priority.contains(&(channel, *user));
                in_call.let_in_by = app.knocks.let_in_by(channel, *user);
                in_call.recording = recording.contains(&(channel, *user));
                if let Some((guest, muted)) = without_account.get(user) {
                    in_call.muted |= *muted;
                    present.guests.entry(channel).or_default().insert(*user, guest.clone());
                }
            }
            let signs = app.signs.show(channel, Instant::now(), |user| {
                people.get(&user).is_some_and(|person| person.self_muted)
            });
            for user in app.asides.people_aside(channel) {
                if let Some(in_call) = people.get_mut(&user) {
                    in_call.aside = true;
                }
            }
            let mut place = 0;
            for user in signs.hands {
                if let Some(in_call) = people.get_mut(&user) {
                    place += 1;
                    in_call.raised_hand = Some(place);
                }
            }
            for (user, minutes) in signs.breaks {
                if let Some(in_call) = people.get_mut(&user) {
                    in_call.break_minutes = Some(minutes);
                }
            }
            if let Some(line) = app.lines.of(channel) {
                present.lines.insert(channel, line);
            }
            if let Some(mut shown) = shown_teams.remove(&channel) {
                shown.keep_only(|user| people.contains_key(&user));
                present.shown_teams.insert(channel, shown);
            }
            present.calls.insert(channel, people);
        }
    }
    Ok(found)
}

/// Keeps the same `Arc` for a server where nothing changed, so that connections can
/// tell at a glance.
fn publish(app: &App, now: HashMap<Uuid, Present>) {
    app.presence.send_if_modified(|before| {
        let next: Everywhere = now
            .into_iter()
            .map(|(id, present)| match before.get(&id) {
                Some(same) if **same == present => (id, Arc::clone(same)),
                _ => (id, Arc::new(present)),
            })
            .collect();
        let changed = next.len() != before.len()
            || next.iter().any(|(id, p)| !before.get(id).is_some_and(|b| Arc::ptr_eq(b, p)));
        if changed {
            *before = Arc::new(next);
        }
        changed
    });
}
