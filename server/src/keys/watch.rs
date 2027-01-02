//! Runs the watch groups: who may see a shared screen, when a viewer has to go, and when a
//! group ends. The rules are in `docs/watch-keys.md`. Like `call`, this only decides.
//! Nothing here is stored, so a restart ends every watch group.

use std::{
    collections::{BTreeMap, HashMap, HashSet},
    sync::Arc,
    time::Instant,
};

use axum::body::Bytes as Sealed;
use null9_call_keys::MAX_POINTING;
use tokio::sync::mpsc;
use uuid::Uuid;

use super::{
    call::{Device, GATHER, LOST, NEW_KEYS, PATIENCE, code},
    group::{DEVICES, Group, Refusal, ServerKey},
    whisper::Place,
    wire::{Bytes, Code, Formats, Room, WatchEnd, WatchSay},
};

/// How many shares one device can watch.
const WATCHED: usize = 15;
/// How many people a sharer can take out of one share.
const TAKEN_OUT: usize = 1000;
/// How many messages of a terminal may wait for one slow viewer. What comes on top is left
/// out, and the next whole screen makes up for it.
const WAITING: usize = 8;

pub struct Watching {
    server: Arc<ServerKey>,
    groups: BTreeMap<Uuid, Share>,
    /// The devices in each voice channel's call.
    calls: HashMap<Uuid, HashMap<Device, Place>>,
    outbox: Vec<(u64, Uuid, WatchSay)>,
}

/// A new share.
pub struct Start<'a> {
    pub group_id: Uuid,
    pub room: Room,
    pub info: &'a Bytes,
    pub taken_out: HashSet<Uuid>,
    pub stream_id: Option<Uuid>,
    /// It goes on whether its sharer is in the call or not.
    pub outside: bool,
    /// A terminal as text, and no picture.
    pub is_terminal: bool,
}

/// Which end of a terminal a device is.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Part {
    Sharer,
    Viewer,
}

struct Share {
    room: Room,
    stream_id: Option<Uuid>,
    /// The sharer does not have to be in the call.
    outside: bool,
    /// Its messages go through this server, and only to devices in the call. It never counts
    /// as a picture.
    is_terminal: bool,
    /// The connection that the sharer sends a terminal over. Dropping it ends that.
    feed: Option<mpsc::Sender<Sealed>>,
    sharer: Device,
    line: Option<u64>,
    lost: Option<Instant>,
    group: Group,
    /// Everyone who watches or asks to. A member of the group without a seat, or who asks
    /// again, has to go.
    seats: BTreeMap<Device, Seat>,
    /// How many devices outside the call may have a seat.
    limit: usize,
    /// The people whom the sharer does not want.
    taken_out: HashSet<Uuid>,
    /// The members who have to go because they may not watch any more.
    urgent: HashSet<Device>,
    last: Option<Past>,
    /// The changes that the sharer was last asked for, and whether they were urgent.
    asked: (Vec<Bytes>, bool),
    /// Since when a change has been waiting for the sharer's commit.
    waiting: Option<Instant>,
    keys_due: bool,
    keys_since: Instant,
    /// Those who watched before the last commit, and can't use it yet as far as we know.
    unready: HashSet<Device>,
    /// The sharer knows that nobody is left in `unready`.
    told_ready: bool,
    /// The only viewer whose dots are passed on.
    pointer: Option<Device>,
}

struct Seat {
    line: Option<u64>,
    lost: Option<Instant>,
    /// Counts for the limit, because the device is not in the call.
    outside: bool,
    /// The connection that gets the messages of a terminal. Dropping it ends that.
    feed: Option<mpsc::Sender<Sealed>>,
    step: Step,
}

enum Step {
    /// The sharer's app has to check this key package.
    Offered(Offer),
    /// The sharer's app did, so it can be proposed.
    LetIn(Bytes),
    /// In the group. Holds the epoch it began with, until the picture uses it.
    Watching(Option<u64>),
}

struct Offer {
    reference: Bytes,
    key_package: Bytes,
    formats: Formats,
    points: bool,
    /// Whether the sharer's app got it on this connection.
    told: bool,
}

/// The newest commit that was accepted.
struct Past {
    /// The epoch that it ended, and the tag of that epoch.
    epoch: u64,
    tag: Bytes,
    commit: Bytes,
    proposals: Vec<Bytes>,
}

/// The sessions that have the keys of a stream.
pub struct Audience {
    pub channel_id: Uuid,
    pub sharer: Uuid,
    pub viewers: HashSet<Uuid>,
    /// All of them as people.
    pub people: HashSet<Uuid>,
}

/// A group whose rights have to be looked up.
pub struct Question {
    pub group_id: Uuid,
    pub room: Room,
    pub sharer: Device,
    /// Whether it is a stream, which takes a permission of its own.
    pub is_stream: bool,
    pub viewers: Vec<Device>,
}

/// What was found out about one.
pub struct Answer {
    /// How many devices outside the call may watch.
    pub limit: usize,
    /// Those who may not watch, or not share.
    pub refused: HashSet<Device>,
}

impl Share {
    fn has_part(&self, device: Device) -> bool {
        self.sharer == device || self.is_watching(device)
    }

    fn is_watching(&self, device: Device) -> bool {
        self.seats.get(&device).is_some_and(|seat| matches!(seat.step, Step::Watching(_)))
    }

    /// The changes that the group needs, and whether they are urgent.
    fn wanted(&self) -> (Vec<Bytes>, bool) {
        let list: Vec<Bytes> = self.group.proposals().map(|p| p.to_vec().into()).collect();
        let urgent = self.group.members().iter().any(|m| self.has_to_go(*m));
        (list, urgent)
    }

    fn has_to_go(&self, member: Device) -> bool {
        self.urgent.contains(&member) && !self.has_part(member)
    }

    fn say_proposals(&self) -> WatchSay {
        let (epoch, (proposals, taken_out)) = (self.group.epoch(), self.wanted());
        let commit_now = self.waiting.is_some();
        WatchSay::WatchProposals { epoch, proposals, commit_now, taken_out }
    }

    fn has_place(&self) -> bool {
        self.seats.values().filter(|seat| seat.outside).count() < self.limit
    }
}

impl Watching {
    pub fn new(server: Arc<ServerKey>) -> Self {
        Self { server, groups: BTreeMap::new(), calls: HashMap::new(), outbox: Vec::new() }
    }

    /// Messages to send, each to one connection and about one group.
    pub fn take_outbox(&mut self) -> Vec<(u64, Uuid, WatchSay)> {
        std::mem::take(&mut self.outbox)
    }

    /// True while this device is in the group of a share in this channel, as a viewer.
    pub fn is_viewer(&self, device: Device, channel_id: Uuid) -> bool {
        self.pictures().any(|(_, s)| s.room.id() == channel_id && s.is_watching(device))
    }

    /// True while this device has a group of its own in this channel, as the sharer.
    pub fn is_sharer(&self, device: Device, channel_id: Uuid) -> bool {
        self.pictures().any(|(_, s)| s.room.id() == channel_id && s.sharer == device)
    }

    /// True while this device has a group for a share that does not need the call.
    pub fn streams(&self, device: Device, channel_id: Uuid) -> bool {
        let mut own = self.groups.values().filter(|s| s.sharer == device);
        own.any(|s| s.room.id() == channel_id && s.outside)
    }

    /// The channel, stream, user and group of every share that is a stream.
    pub fn running(&self) -> Vec<(Uuid, Uuid, Uuid, Uuid)> {
        let of = |(id, s): (&Uuid, &Share)| Some((s.room.id(), s.stream_id?, s.sharer.user, *id));
        self.groups.iter().filter_map(of).collect()
    }

    /// Who sees the picture of a stream in a channel now. `None` while nothing of it is shared.
    pub fn audience(&self, stream_id: Uuid) -> Option<Audience> {
        let share = self.groups.values().find(|share| share.stream_id == Some(stream_id))?;
        let Room::Channel(channel_id) = share.room else { return None };
        let watches = |device: &&Device| share.is_watching(**device);
        let viewers = || share.seats.keys().filter(watches);
        Some(Audience {
            channel_id,
            sharer: share.sharer.session,
            viewers: viewers().map(|device| device.session).collect(),
            people: viewers().chain([&share.sharer]).map(|device| device.user).collect(),
        })
    }

    /// These have ended for the server, whatever their apps still send.
    pub fn end_streams(&mut self, ids: &[Uuid]) {
        let ended = |share: &Share| share.stream_id.is_some_and(|id| ids.contains(&id));
        let groups: Vec<Uuid> =
            self.groups.iter().filter(|(_, share)| ended(share)).map(|(id, _)| *id).collect();
        for group_id in groups {
            self.end(group_id, WatchEnd::Over, WatchEnd::Over);
        }
    }

    /// The channel, user and group of everyone who shares a screen.
    pub fn shares(&self) -> Vec<(Uuid, Uuid, Uuid)> {
        self.pictures().map(|(id, s)| (s.room.id(), s.sharer.user, *id)).collect()
    }

    /// The same for terminals.
    pub fn terminals(&self) -> Vec<(Uuid, Uuid, Uuid)> {
        let terminals = self.groups.iter().filter(|(_, s)| s.is_terminal);
        terminals.map(|(id, s)| (s.room.id(), s.sharer.user, *id)).collect()
    }

    /// Everything but terminals.
    fn pictures(&self) -> impl Iterator<Item = (&Uuid, &Share)> {
        self.groups.iter().filter(|(_, share)| !share.is_terminal)
    }

    /// Opens the way for the messages of a terminal, in place of the one that this device had.
    /// It is over once the other half gives nothing more. A viewer who still waits to be let
    /// in gets nothing before they are.
    pub fn open_terminal(
        &mut self,
        device: Device,
        group_id: Uuid,
    ) -> Option<(Part, mpsc::Receiver<Sealed>)> {
        let share = self.groups.get_mut(&group_id).filter(|share| share.is_terminal)?;
        let (part, feed) = if share.sharer == device {
            (Part::Sharer, &mut share.feed)
        } else {
            (Part::Viewer, &mut share.seats.get_mut(&device)?.feed)
        };
        let (sender, receiver) = mpsc::channel(WAITING);
        *feed = Some(sender);
        Some((part, receiver))
    }

    /// Passes a message of the sharer on to everyone who watches now, and forgets it. One
    /// from before the last change of the group is of no use to them any more.
    pub fn pass_on(&self, device: Device, group_id: Uuid, epoch: u64, message: &Sealed) {
        let Some(share) = self.groups.get(&group_id) else { return };
        if !share.is_terminal || share.sharer != device || share.group.epoch() != epoch {
            return;
        }
        let watching = share.seats.values().filter(|s| matches!(s.step, Step::Watching(_)));
        for feed in watching.filter_map(|seat| seat.feed.as_ref()) {
            // Someone too slow for it misses this one, and holds up nobody.
            let _ = feed.try_send(message.clone());
        }
    }

    pub fn room_of(&self, group_id: Uuid) -> Option<Room> {
        self.groups.get(&group_id).map(|share| share.room)
    }

    /// What has to be looked up about each group.
    pub fn questions(&self) -> Vec<Question> {
        let question = |(id, s): (&Uuid, &Share)| Question {
            group_id: *id,
            room: s.room,
            sharer: s.sharer,
            is_stream: s.stream_id.is_some(),
            viewers: s.seats.keys().copied().collect(),
        };
        self.groups.iter().map(question).collect()
    }

    // What apps ask for. The caller has checked who they are, for `start` that they may
    // share there, and for `ask` that they may watch there.

    /// Also ends the group of the same kind that this device had before.
    pub fn start(
        &mut self,
        line: u64,
        sharer: Device,
        new: Start,
        now: Instant,
    ) -> Result<(), Code> {
        let Start { group_id, room, info, taken_out, stream_id, outside, is_terminal } = new;
        let place = self.calls.get(&room.id()).and_then(|call| call.get(&sharer));
        if !outside && place.is_none_or(|place| !place.member || place.line != Some(line)) {
            return Err(Code::NotInCall);
        }
        if self.groups.contains_key(&group_id) {
            return Err(Code::Invalid);
        }
        if taken_out.len() > TAKEN_OUT {
            return Err(Code::TooLarge);
        }
        let group = Group::start(&self.server, group_id, sharer, &info.0).map_err(code)?;
        let mut old =
            self.groups.iter().filter(|(_, s)| s.sharer == sharer && s.is_terminal == is_terminal);
        if let Some(old) = old.next().map(|(id, _)| *id) {
            self.end_for_viewers(old, WatchEnd::Gone);
        }
        let share = Share {
            room,
            stream_id,
            outside,
            is_terminal,
            feed: None,
            sharer,
            line: Some(line),
            lost: None,
            group,
            seats: BTreeMap::new(),
            limit: 0,
            taken_out,
            urgent: HashSet::new(),
            last: None,
            asked: (Vec::new(), false),
            waiting: None,
            keys_due: false,
            keys_since: now,
            unready: HashSet::new(),
            told_ready: true,
            pointer: None,
        };
        self.groups.insert(group_id, share);
        self.outbox.push((line, group_id, WatchSay::WatchStarted));
        Ok(())
    }

    /// Someone wants to watch, or can't follow the group any more and begins again.
    pub fn ask(
        &mut self,
        line: u64,
        device: Device,
        group_id: Uuid,
        (key_package, formats, points): (Bytes, Formats, bool),
        limit: usize,
        now: Instant,
    ) -> Result<(), Code> {
        let others = self.groups.iter().filter(|(id, _)| **id != group_id);
        let watched = others.filter(|(_, s)| s.seats.contains_key(&device)).count();
        let share = self.groups.get_mut(&group_id).ok_or(Code::Stale)?;
        if share.sharer == device {
            return Err(Code::Invalid);
        }
        if watched >= WATCHED {
            return Err(Code::Full);
        }
        let reference = share.group.reference(device, &key_package.0).map_err(code)?;
        share.limit = limit;
        self.unseat(group_id, device, None);
        let place = self.place(device, group_id);
        let in_call = place.is_some();
        let Some(share) = self.groups.get_mut(&group_id) else { return Err(Code::Stale) };
        let refused = if share.taken_out.contains(&device.user) {
            Some(WatchEnd::TakenOut)
        } else if share.is_terminal && !place.is_some_and(|place| place.member) {
            Some(WatchEnd::NotInCall)
        } else if share.seats.len() + 1 >= DEVICES || !(in_call || share.has_place()) {
            Some(WatchEnd::Full)
        } else {
            None
        };
        if let Some(reason) = refused {
            self.outbox.push((line, group_id, WatchSay::WatchEnded { reason }));
        } else {
            let reference = reference.into();
            let step =
                Step::Offered(Offer { reference, key_package, formats, points, told: false });
            let (line, outside) = (Some(line), !in_call);
            let seat = Seat { line, lost: None, outside, feed: None, step };
            share.seats.insert(device, seat);
        }
        self.refresh(group_id, now);
        Ok(())
    }

    pub fn let_in(
        &mut self,
        line: u64,
        device: Device,
        group_id: Uuid,
        packages: &[Bytes],
        now: Instant,
    ) -> Result<(), Code> {
        let share = self.shared(line, device, group_id)?;
        for seat in share.seats.values_mut() {
            if let Step::Offered(offer) = &seat.step
                && packages.contains(&offer.reference)
            {
                seat.step = Step::LetIn(offer.key_package.clone());
            }
        }
        self.refresh(group_id, now);
        Ok(())
    }

    /// Someone may not watch this share any more, with any of their devices.
    pub fn take_out(
        &mut self,
        line: u64,
        device: Device,
        group_id: Uuid,
        user: Uuid,
        now: Instant,
    ) -> Result<(), Code> {
        let share = self.shared(line, device, group_id)?;
        if share.taken_out.len() >= TAKEN_OUT {
            return Err(Code::Full);
        }
        share.taken_out.insert(user);
        // Also those who left by themselves and are not out yet.
        let members = share.group.members().into_iter().chain(share.seats.keys().copied());
        let devices = members.filter(|member| member.user == user && *member != device);
        for member in devices.collect::<Vec<_>>() {
            self.throw_out(group_id, member, WatchEnd::TakenOut);
        }
        self.refresh(group_id, now);
        Ok(())
    }

    pub fn commit(
        &mut self,
        line: u64,
        device: Device,
        (group_id, epoch): (Uuid, u64),
        commit: Bytes,
        welcome: Option<Bytes>,
        now: Instant,
    ) -> Result<(), Code> {
        let server_key: Bytes = self.server.public().to_vec().into();
        let share = self.shared(line, device, group_id)?;
        if share.waiting.is_none() {
            return Err(Code::Stale);
        }
        let welcome_bytes = welcome.as_ref().map(|welcome| &*welcome.0);
        let checked =
            share.group.check(epoch, &commit.0, welcome_bytes, share.keys_due).map_err(code)?;
        if checked.sender != device {
            return Err(Code::Invalid);
        }
        let before: HashSet<Device> = share.group.members().into_iter().collect();
        let (tag, (proposals, _)) = (share.group.confirmation_tag().into(), share.wanted());
        if let Err(refusal) = share.group.accept(checked) {
            // This server has no way back.
            self.end(group_id, WatchEnd::Gone, WatchEnd::Gone);
            return Err(code(refusal));
        }
        let after: HashSet<Device> = share.group.members().into_iter().collect();
        share.last =
            Some(Past { epoch, tag, commit: commit.clone(), proposals: proposals.clone() });
        (share.waiting, share.keys_due, share.keys_since) = (None, false, now);
        share.asked = (Vec::new(), false);
        share.urgent.retain(|member| after.contains(member));
        share.unready.clear();
        share.told_ready = false;

        let accepted = WatchSay::WatchCommit { epoch, commit, proposals };
        let mut says = vec![(line, accepted.clone())];
        let epoch = share.group.epoch();
        let confirmation_tag: Bytes = share.group.confirmation_tag().into();
        for (viewer, seat) in &mut share.seats {
            let is_new = after.contains(viewer) && !before.contains(viewer);
            let say = if let (true, Some(welcome)) = (is_new, &welcome) {
                seat.step = Step::Watching(Some(epoch));
                WatchSay::WatchWelcome {
                    epoch,
                    confirmation_tag: confirmation_tag.clone(),
                    welcome: welcome.clone(),
                    sharer: device.to_string(),
                    server_key: server_key.clone(),
                }
            } else if matches!(seat.step, Step::Watching(_)) {
                share.unready.insert(*viewer);
                accepted.clone()
            } else {
                continue;
            };
            says.extend(seat.line.map(|line| (line, say)));
        }
        self.outbox.extend(says.into_iter().map(|(line, say)| (line, group_id, say)));
        self.refresh(group_id, now);
        Ok(())
    }

    pub fn ready(
        &mut self,
        line: u64,
        device: Device,
        (group_id, epoch): (Uuid, u64),
    ) -> Result<(), Code> {
        let share = self.watched(line, device, group_id)?;
        if share.group.epoch() != epoch {
            return Err(Code::Stale);
        }
        share.unready.remove(&device);
        self.tell_ready(group_id);
        Ok(())
    }

    /// The sharer's picture uses the key of this epoch from now on.
    pub fn sending(
        &mut self,
        line: u64,
        device: Device,
        (group_id, epoch): (Uuid, u64),
    ) -> Result<(), Code> {
        let share = self.shared(line, device, group_id)?;
        if epoch > share.group.epoch() {
            return Err(Code::Stale);
        }
        let mut lines = Vec::new();
        for seat in share.seats.values_mut() {
            if let Step::Watching(since) = &mut seat.step
                && since.is_some_and(|since| since <= epoch)
            {
                *since = None;
                lines.extend(seat.line);
            }
        }
        let say = WatchSay::WatchSending { epoch };
        self.outbox.extend(lines.into_iter().map(|line| (line, group_id, say.clone())));
        Ok(())
    }

    /// Only `pointer` may point at the picture from now on, or nobody.
    pub fn let_point(
        &mut self,
        line: u64,
        device: Device,
        group_id: Uuid,
        pointer: Option<&str>,
        message: Option<Bytes>,
    ) -> Result<(), Code> {
        let share = self.shared(line, device, group_id)?;
        if share.is_terminal {
            return Err(Code::Stale);
        }
        // Whatever is wrong with the new one, the one before is over.
        share.pointer = None;
        if let Some(wanted) = pointer {
            let mut viewers = share.seats.keys().filter(|viewer| share.is_watching(**viewer));
            let viewer = viewers.find(|viewer| viewer.to_string() == wanted);
            share.pointer = Some(*viewer.ok_or(Code::Stale)?);
        }
        if let Some(message) = message {
            self.pass_on_pointing(group_id, device, message)?;
        }
        Ok(())
    }

    /// A dot. One that comes a moment too late is no mistake of the app.
    pub fn point(
        &mut self,
        line: u64,
        device: Device,
        group_id: Uuid,
        message: Bytes,
    ) -> Result<(), Code> {
        match self.watched(line, device, group_id) {
            Ok(share) if share.pointer == Some(device) => {
                self.pass_on_pointing(group_id, device, message)
            }
            _ => Ok(()),
        }
    }

    /// Gives a message about pointing to everyone else in the group.
    fn pass_on_pointing(
        &mut self,
        group_id: Uuid,
        from: Device,
        message: Bytes,
    ) -> Result<(), Code> {
        if message.0.len() > MAX_POINTING {
            return Err(Code::TooLarge);
        }
        let Some(share) = self.groups.get(&group_id) else { return Err(Code::Stale) };
        let sharer = share.line.filter(|_| share.sharer != from);
        let viewers = share.seats.iter().filter(|(viewer, _)| **viewer != from);
        let viewers = viewers.filter(|(_, seat)| matches!(seat.step, Step::Watching(_)));
        let lines = viewers.filter_map(|(_, seat)| seat.line).chain(sharer);
        let say = WatchSay::WatchPointing { message };
        self.outbox.extend(lines.map(|line| (line, group_id, say.clone())));
        Ok(())
    }

    pub fn leave(
        &mut self,
        line: u64,
        device: Device,
        group_id: Uuid,
        now: Instant,
    ) -> Result<(), Code> {
        if self.shared(line, device, group_id).is_ok() {
            self.end_for_viewers(group_id, WatchEnd::Over);
            return Ok(());
        }
        self.watched(line, device, group_id)?;
        self.unseat(group_id, device, None);
        self.refresh(group_id, now);
        Ok(())
    }

    /// An app that lost its connection.
    pub fn resume(
        &mut self,
        line: u64,
        device: Device,
        (group_id, epoch): (Uuid, u64),
        tag: &Bytes,
        now: Instant,
    ) {
        let gone = WatchSay::WatchEnded { reason: WatchEnd::Gone };
        let share = self.groups.get_mut(&group_id).filter(|share| share.has_part(device));
        let Some(share) = share else {
            self.outbox.push((line, group_id, gone));
            return;
        };
        let group_tag: Bytes = share.group.confirmation_tag().into();
        let missed = if (epoch, tag) == (share.group.epoch(), &group_tag) {
            None
        } else if let Some(last) = &share.last
            && (last.epoch, &last.tag) == (epoch, tag)
        {
            let (commit, proposals) = (last.commit.clone(), last.proposals.clone());
            Some(WatchSay::WatchCommit { epoch, commit, proposals })
        } else {
            // It cannot catch up.
            self.outbox.push((line, group_id, gone));
            if share.sharer == device {
                self.end_for_viewers(group_id, WatchEnd::Gone);
            } else {
                self.unseat(group_id, device, None);
                self.refresh(group_id, now);
            }
            return;
        };
        let mut says = vec![WatchSay::WatchResumed { epoch: share.group.epoch() }];
        says.extend(missed);
        if share.sharer == device {
            (share.line, share.lost) = (Some(line), None);
            share.waiting = share.waiting.map(|_| now);
            // It may have missed this.
            share.told_ready = false;
            for seat in share.seats.values_mut() {
                if let Step::Offered(offer) = &mut seat.step {
                    offer.told = false;
                }
            }
        } else if let Some(seat) = share.seats.get_mut(&device) {
            (seat.line, seat.lost) = (Some(line), None);
        }
        let is_sharer = share.sharer == device;
        self.outbox.extend(says.into_iter().map(|say| (line, group_id, say)));
        if is_sharer {
            self.pass_on_offers(group_id);
            // Always, because the app sends nothing before it knows of every removal.
            let say = self.groups.get(&group_id).map(Share::say_proposals);
            self.outbox.extend(say.map(|say| (line, group_id, say)));
        }
        self.refresh(group_id, now);
    }

    // What happens to them.

    /// Takes over who is in a call. A share ends when its sharer leaves, unless it is one
    /// that goes on outside.
    pub fn set_call(&mut self, channel_id: Uuid, call: HashMap<Device, Place>, now: Instant) {
        if call.is_empty() {
            self.calls.remove(&channel_id);
        } else {
            self.calls.insert(channel_id, call);
        }
        let here = self.groups.iter().filter(|(_, share)| share.room.id() == channel_id);
        for group_id in here.map(|(id, _)| *id).collect::<Vec<_>>() {
            self.refresh(group_id, now);
        }
    }

    pub fn disconnected(&mut self, line: u64, now: Instant) {
        for group_id in self.groups.keys().copied().collect::<Vec<_>>() {
            let Some(share) = self.groups.get_mut(&group_id) else { continue };
            if share.line == Some(line) {
                (share.line, share.lost) = (None, Some(now));
            }
            let seats = share.seats.iter_mut().filter(|(_, seat)| seat.line == Some(line));
            let mut asking = Vec::new();
            for (device, seat) in seats {
                (seat.line, seat.lost) = (None, Some(now));
                if !matches!(seat.step, Step::Watching(_)) {
                    asking.push(*device);
                }
            }
            for device in &asking {
                self.unseat(group_id, *device, None);
            }
            if !asking.is_empty() {
                self.refresh(group_id, now);
            }
        }
    }

    /// Brings a group in line with what people may do at this moment. Without an answer the
    /// channel is gone.
    pub fn apply(&mut self, group_id: Uuid, answer: Option<&Answer>, now: Instant) {
        let Some(share) = self.groups.get_mut(&group_id) else { return };
        let Some(answer) = answer.filter(|answer| !answer.refused.contains(&share.sharer)) else {
            return self.end(group_id, WatchEnd::Removed, WatchEnd::Over);
        };
        share.limit = answer.limit;
        for device in &answer.refused {
            self.throw_out(group_id, *device, WatchEnd::Removed);
        }
        self.refresh(group_id, now);
    }

    /// Does whatever is due. Runs once a second.
    pub fn tick(&mut self, now: Instant) {
        for group_id in self.groups.keys().copied().collect::<Vec<_>>() {
            self.refresh(group_id, now);
        }
    }

    /// Takes away the seats of those who are gone, and asks the sharer for the changes that
    /// are needed.
    fn refresh(&mut self, group_id: Uuid, now: Instant) {
        let Some(share) = self.groups.get_mut(&group_id) else { return };
        let nobody = HashMap::new();
        let call = self.calls.get(&share.room.id()).unwrap_or(&nobody);
        if !share.outside && !call.contains_key(&share.sharer) {
            return self.end(group_id, WatchEnd::NotInCall, WatchEnd::Over);
        }
        let is_late = |lost: Option<Instant>| lost.is_some_and(|lost| now >= lost + LOST);
        if is_late(share.lost) {
            return self.end(group_id, WatchEnd::Gone, WatchEnd::Gone);
        }
        let (mut leaving, mut shut_out) = (Vec::new(), Vec::new());
        let mut outside = share.seats.values().filter(|seat| seat.outside).count();
        for (device, seat) in &mut share.seats {
            if is_late(seat.lost) {
                leaving.push((*device, WatchEnd::Gone));
            } else if call.contains_key(device) {
                outside -= usize::from(seat.outside);
                seat.outside = false;
            } else if share.is_terminal {
                shut_out.push(*device);
            } else if !seat.outside && outside < share.limit {
                outside += 1;
                seat.outside = true;
            } else if !seat.outside {
                leaving.push((*device, WatchEnd::Full));
            }
        }
        for (device, reason) in leaving {
            self.unseat(group_id, device, Some(reason));
        }
        for device in shut_out {
            self.throw_out(group_id, device, WatchEnd::NotInCall);
        }

        self.tell_ready(group_id);
        self.pass_on_offers(group_id);
        let failed = self.propose(group_id, now);
        let Some(share) = self.groups.get(&group_id) else { return };
        if failed || share.waiting.is_some_and(|since| now >= since + PATIENCE) {
            self.end(group_id, WatchEnd::Gone, WatchEnd::Gone);
        }
    }

    /// True if the group can't go on.
    fn propose(&mut self, group_id: Uuid, now: Instant) -> bool {
        let Some(share) = self.groups.get_mut(&group_id) else { return false };
        let members = share.group.members();
        share.urgent.retain(|device| members.contains(device));
        let mut failed = false;
        for joining in share.group.joining() {
            let seat = share.seats.get(&joining);
            if seat.is_none_or(|seat| !matches!(seat.step, Step::LetIn(_))) {
                // It is not wanted any more, or not with this key package.
                failed |= share.group.propose_remove(&self.server, joining).is_err();
            }
        }
        for &member in &members {
            if share.has_to_go(member) {
                failed |= share.group.propose_remove(&self.server, member).is_err();
            }
        }
        // Everything else waits, so that people who come and go can't make the keys change
        // all the time. It goes along with a removal, because that changes them anyway.
        let list = share.wanted().0;
        let gathered = share.last.is_none() || now >= share.keys_since + GATHER;
        let mut unusable = Vec::new();
        if (share.asked.0.is_empty() && gathered) || (list != share.asked.0 && !list.is_empty()) {
            for &member in &members {
                if !share.has_part(member) {
                    failed |= share.group.propose_remove(&self.server, member).is_err();
                }
            }
            let joining = share.group.joining();
            for (&device, seat) in &share.seats {
                let Step::LetIn(package) = &seat.step else { continue };
                if joining.contains(&device) || members.contains(&device) {
                    continue;
                }
                match share.group.propose_add(&self.server, device, &package.0) {
                    Ok(()) => {}
                    Err(Refusal::Full) => break,
                    // It clashes with a device that came in between.
                    Err(_) => unusable.push(device),
                }
            }
        }
        share.keys_due |= now >= share.keys_since + NEW_KEYS;
        let wanted = share.wanted();
        let due = share.keys_due || !wanted.0.is_empty();
        let news = wanted != share.asked || (due && share.waiting.is_none());
        share.asked = wanted;
        share.waiting = if due { share.waiting.or(Some(now)) } else { None };
        if share.line.is_none() {
            // The sharer has some time to be back.
            share.waiting = share.waiting.map(|_| now);
        }
        if news && let Some(line) = share.line {
            self.outbox.push((line, group_id, share.say_proposals()));
        }
        for device in unusable {
            self.unseat(group_id, device, Some(WatchEnd::Gone));
        }
        failed
    }

    /// Passes on each key package once. Someone who asks again while still in the group has
    /// to wait until they are out, because the sharer's app then forgets everything that it
    /// was offered by them.
    fn pass_on_offers(&mut self, group_id: Uuid) {
        let Some(share) = self.groups.get_mut(&group_id) else { return };
        let Some(line) = share.line else { return };
        let members = share.group.members();
        for (device, seat) in &mut share.seats {
            let Step::Offered(offer) = &mut seat.step else { continue };
            if offer.told || members.contains(device) {
                continue;
            }
            offer.told = true;
            let (device, key_package) = (device.to_string(), offer.key_package.clone());
            let formats = offer.formats.clone();
            let say = WatchSay::WatchOffer { device, key_package, formats, points: offer.points };
            self.outbox.push((line, group_id, say));
        }
    }

    /// Tells the sharer, once, that everyone who watched before can use the newest key.
    fn tell_ready(&mut self, group_id: Uuid) {
        let Some(share) = self.groups.get_mut(&group_id) else { return };
        if let (false, true, Some(line)) = (share.told_ready, share.unready.is_empty(), share.line)
        {
            share.told_ready = true;
            let say = WatchSay::WatchEveryoneReady { epoch: share.group.epoch() };
            self.outbox.push((line, group_id, say));
        }
    }

    /// Takes away the seat of someone who may not watch any more. They have to be out of the
    /// group at once.
    fn throw_out(&mut self, group_id: Uuid, device: Device, reason: WatchEnd) {
        self.unseat(group_id, device, Some(reason));
        if let Some(share) = self.groups.get_mut(&group_id)
            && share.group.members().contains(&device)
        {
            share.urgent.insert(device);
        }
    }

    /// Takes away a viewer's seat. If it was in the group, `refresh` has it removed.
    fn unseat(&mut self, group_id: Uuid, device: Device, reason: Option<WatchEnd>) {
        let Some(share) = self.groups.get_mut(&group_id) else { return };
        let Some(seat) = share.seats.remove(&device) else { return };
        share.unready.remove(&device);
        share.pointer = share.pointer.filter(|pointer| *pointer != device);
        if let (Some(reason), Some(line)) = (reason, seat.line) {
            self.outbox.push((line, group_id, WatchSay::WatchEnded { reason }));
        }
        if let (Step::Offered(Offer { told: true, .. }), Some(line)) = (seat.step, share.line) {
            let ended = WatchSay::WatchOfferEnded { device: device.to_string() };
            self.outbox.push((line, group_id, ended));
        }
    }

    fn end(&mut self, group_id: Uuid, for_sharer: WatchEnd, for_viewers: WatchEnd) {
        if let Some(line) = self.groups.get(&group_id).and_then(|share| share.line) {
            self.outbox.push((line, group_id, WatchSay::WatchEnded { reason: for_sharer }));
        }
        self.end_for_viewers(group_id, for_viewers);
    }

    /// Ends a group without telling the sharer.
    fn end_for_viewers(&mut self, group_id: Uuid, reason: WatchEnd) {
        let Some(share) = self.groups.remove(&group_id) else { return };
        for line in share.seats.values().filter_map(|seat| seat.line) {
            self.outbox.push((line, group_id, WatchSay::WatchEnded { reason }));
        }
    }

    // Small things.

    /// Where a device stands in the call that a group belongs to.
    fn place(&self, device: Device, group_id: Uuid) -> Option<Place> {
        self.calls.get(&self.room_of(group_id)?.id())?.get(&device).copied()
    }

    /// The group, if this connection speaks for its sharer.
    fn shared(&mut self, line: u64, device: Device, id: Uuid) -> Result<&mut Share, Code> {
        let share = self.groups.get_mut(&id).ok_or(Code::Stale)?;
        if share.sharer == device && share.line == Some(line) {
            Ok(share)
        } else {
            Err(Code::Stale)
        }
    }

    /// The group, if this connection speaks for a device that watches or asks to.
    fn watched(&mut self, line: u64, device: Device, id: Uuid) -> Result<&mut Share, Code> {
        let share = self.groups.get_mut(&id).ok_or(Code::Stale)?;
        if share.seats.get(&device).is_some_and(|seat| seat.line == Some(line)) {
            Ok(share)
        } else {
            Err(Code::Stale)
        }
    }
}

#[cfg(test)]
mod tests;
