//! Who records a call on their own device, and who has seen that. This server cannot hear a
//! call, so it only passes on the sign. An honest app starts once this server has told the
//! others, and leaves out everyone whose app has not answered.

use std::{
    collections::{BTreeSet, HashMap, HashSet},
    sync::{Mutex, MutexGuard},
    time::{Duration, Instant},
};

use uuid::Uuid;

use super::{
    Calls, Line,
    call::Device,
    find_rights, lock,
    whisper::Place,
    wire::{Code, Room, Say, Sign},
};
use crate::{App, error::Result, permissions::Permissions};

/// The app that records says so every few seconds. Without that, the sign would stay for
/// long after its connection broke.
const SILENCE_LIMIT: Duration = Duration::from_secs(15);

struct Recording {
    id: Uuid,
    room: Room,
    by: Device,
    line: u64,
    heard: Instant,
    /// The devices that showed the sign since they joined.
    seen: BTreeSet<Device>,
    /// The connections that were told.
    told: BTreeSet<u64>,
}

/// Nothing is stored. After a restart nobody has a connection, so every app has stopped.
#[derive(Default)]
pub struct Recordings(Mutex<Vec<Recording>>);

impl Recordings {
    fn all(&self) -> MutexGuard<'_, Vec<Recording>> {
        lock(&self.0)
    }

    /// The channel and user of everyone who records.
    pub fn people(&self) -> HashSet<(Uuid, Uuid)> {
        self.all().iter().map(|one| (one.room.id(), one.by.user)).collect()
    }

    /// Which devices record in each channel.
    fn devices(&self) -> HashMap<Room, Vec<Device>> {
        let mut found = HashMap::<_, Vec<_>>::new();
        for one in self.all().iter() {
            found.entry(one.room).or_default().push(one.by);
        }
        found
    }
}

/// Holding `all` while sending keeps the messages in the order of the changes.
impl Calls {
    fn places(&self, room: Room) -> HashMap<Device, Place> {
        self.whispers.as_ref().map(|all| lock(all).places(room.id())).unwrap_or_default()
    }

    fn signs(all: &[Recording], room: Room) -> Say {
        let here = all.iter().filter(|one| one.room == room);
        let recordings = here.map(|one| Sign {
            recording_id: one.id,
            user_id: one.by.user,
            session_id: one.by.session,
        });
        Say::CallRecordings { recordings: recordings.collect() }
    }

    fn tell(&self, all: &mut [Recording], room: Room, line: u64) {
        self.send(line, room, Self::signs(all, room));
        for one in all.iter_mut().filter(|one| one.room == room) {
            one.told.insert(line);
        }
    }

    fn tell_everyone(&self, all: &mut [Recording], room: Room) {
        for line in self.places(room).values().filter_map(|place| place.line) {
            self.tell(all, room, line);
        }
    }

    fn tell_who_saw(&self, one: &Recording) {
        let seen = one.seen.iter().map(ToString::to_string).collect();
        self.send(one.line, one.room, Say::CallRecordSeen { recording_id: one.id, seen });
    }

    /// Starts a recording, or says that it still goes on.
    pub(super) fn record(&self, line: &Line, room: Room, id: Uuid) -> Result<(), Code> {
        let mut all = self.recordings.all();
        if let Some(one) = all.iter_mut().find(|one| one.id == id) {
            if (one.line, one.room) != (line.id, room) {
                return Err(Code::Invalid);
            }
            one.heard = Instant::now();
            self.tell_who_saw(one);
            return Ok(());
        }
        let place = self.places(room).get(&line.device).copied();
        if !place.is_some_and(|place| place.member && place.line == Some(line.id)) {
            return Err(Code::NotInCall);
        }
        all.retain(|one| (one.room, one.by) != (room, line.device));
        all.push(Recording {
            id,
            room,
            by: line.device,
            line: line.id,
            heard: Instant::now(),
            seen: BTreeSet::new(),
            told: BTreeSet::new(),
        });
        self.tell_everyone(&mut all, room);
        if let Some(one) = all.last() {
            self.tell_who_saw(one);
        }
        Ok(())
    }

    pub(super) fn is_recording(&self, id: Uuid) -> bool {
        self.recordings.all().iter().any(|one| one.id == id)
    }

    pub(super) fn stop_recording(&self, line: &Line, room: Room, id: Uuid) {
        self.end_recordings(|one| (one.id, one.line, one.room) == (id, line.id, room));
    }

    pub(super) fn saw_recording(&self, line: &Line, room: Room, id: Uuid) -> Result<(), Code> {
        let mut all = self.recordings.all();
        let place = self.places(room).get(&line.device).copied();
        if place.is_none_or(|place| place.line != Some(line.id)) {
            return Err(Code::NotInCall);
        }
        // One that is over by now needs no answer.
        let one = all.iter_mut().find(|one| (one.id, one.room) == (id, room));
        if let Some(one) = one.filter(|one| one.by != line.device)
            && one.seen.insert(line.device)
        {
            self.tell_who_saw(one);
        }
        Ok(())
    }

    /// Tells a device that joins, before it gets any keys. An app that was closed has to show
    /// the sign again. Gives what it was told, for `correct_recordings`.
    pub(super) fn show_recordings(&self, line: &Line, room: Room, is_joining: bool) -> Vec<Uuid> {
        let mut all = self.recordings.all();
        if is_joining {
            for one in all.iter_mut().filter(|one| one.room == room) {
                if one.seen.remove(&line.device) {
                    self.tell_who_saw(one);
                }
            }
            if all.iter().all(|one| one.room != room) {
                return Vec::new();
            }
        }
        self.tell(&mut all, room, line.id);
        all.iter().filter(|one| one.room == room).map(|one| one.id).collect()
    }

    /// Tells a device again if one of these ended before it was in the call, because only
    /// those in the call hear of that.
    pub(super) fn correct_recordings(&self, line: &Line, room: Room, shown: &[Uuid]) {
        let mut all = self.recordings.all();
        if shown.iter().any(|id| all.iter().all(|one| one.id != *id)) {
            self.tell(&mut all, room, line.id);
        }
    }

    fn end_recordings(&self, is_over: impl Fn(&Recording) -> bool) {
        let mut all = self.recordings.all();
        let ended: HashSet<Room> =
            all.iter().filter(|one| is_over(one)).map(|one| one.room).collect();
        all.retain(|one| !is_over(one));
        for room in ended {
            self.tell_everyone(&mut all, room);
        }
    }

    pub(super) fn end_recordings_on(&self, line: u64) {
        self.end_recordings(|one| one.line == line);
    }

    /// Call this after each change to who is in a call.
    pub(super) fn follow_call(&self, room: Room) {
        let places = self.places(room);
        self.end_recordings(|one| {
            one.room == room && places.get(&one.by).is_none_or(|place| place.line != Some(one.line))
        });
        let mut all = self.recordings.all();
        // A recording can start just while someone joins.
        for line in places.values().filter_map(|place| place.line) {
            let mut here = all.iter().filter(|one| one.room == room);
            if here.any(|one| !one.told.contains(&line)) {
                self.tell(&mut all, room, line);
            }
        }
        for one in all.iter_mut().filter(|one| one.room == room) {
            let before = one.seen.len();
            one.seen.retain(|device| places.contains_key(device));
            if one.seen.len() != before {
                self.tell_who_saw(one);
            }
        }
    }
}

/// Whether this device may record.
pub async fn is_allowed(app: &App, room: Room, device: Device) -> Result<bool> {
    Ok(allowed(app, room, &[device]).await?.contains(&device))
}

/// Those that may record: the server lets people do it, and they have the permission.
async fn allowed(app: &App, room: Room, devices: &[Device]) -> Result<HashSet<Device>> {
    if !is_on(app, room).await? {
        return Ok(HashSet::new());
    }
    let Some(rights) = find_rights(app, room, devices).await? else {
        return Ok(HashSet::new());
    };
    let may = |device: &Device| {
        rights.of(*device).is_some_and(|own| own.contains(Permissions::RECORD_CALLS))
    };
    Ok(devices.iter().copied().filter(may).collect())
}

/// Whether the server lets people record at all. Nobody decides that for a private call.
async fn is_on(app: &App, room: Room) -> Result<bool> {
    let Room::Channel(channel_id) = room else { return Ok(true) };
    let allowed = sqlx::query_scalar(
        "SELECT s.recording_allowed FROM servers s JOIN channels c ON c.server_id = s.id
         WHERE c.id = $1",
    )
    .bind(channel_id)
    .fetch_optional(&app.db)
    .await?;
    Ok(allowed.unwrap_or(false))
}

/// Ends what is not allowed any more, or whose app has gone quiet.
pub async fn check(app: &App) -> Result<()> {
    app.keys.end_recordings(|one| one.heard.elapsed() > SILENCE_LIMIT);
    for (room, devices) in app.keys.recordings.devices() {
        let allowed = allowed(app, room, &devices).await?;
        // One that started since then is looked at the next time.
        app.keys.end_recordings(|one| {
            one.room == room && devices.contains(&one.by) && !allowed.contains(&one.by)
        });
    }
    Ok(())
}
