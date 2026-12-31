//! Runs the group of one call: who is asked in or out, whose turn it is to make the
//! change, and what happens when that does not work. The rules are in
//! `docs/call-keys.md`. This part only decides. It does not touch the network, the
//! database or the clock.

use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet, VecDeque},
    sync::Arc,
    time::{Duration, Instant},
};

use null9_call_keys::Identity;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::{
    group::{Checked, DEVICES, Group, Refusal, ServerKey},
    whisper::Place,
    wire::{Bytes, Code, Reason, Say, What},
};

/// How long someone has to create a group, or everyone together to make a change.
pub const PATIENCE: Duration = Duration::from_secs(10);
/// How long a device may be without a connection before it is removed.
pub const LOST: Duration = Duration::from_secs(30);
/// How long to wait for others to report that a commit does not work.
const REPORTS: Duration = Duration::from_secs(5);
/// After letting someone in, how long to gather others who want to join.
pub const GATHER: Duration = Duration::from_secs(2);
/// After loading a call, how long to change nothing, so that apps can come back.
const SETTLE: Duration = Duration::from_secs(10);
/// How often the keys change when nobody comes or goes.
pub const NEW_KEYS: Duration = Duration::from_secs(60 * 60);
const TURN_MS: u64 = 500;
/// How long to keep a commit for someone who comes back.
const KEEP: Duration = Duration::from_secs(60);

/// One session of a user.
pub type Device = Identity;

pub struct Call {
    server: Arc<ServerKey>,
    phase: Phase,
    seats: BTreeMap<Device, Seat>,
    strikes: Vec<Strike>,
    /// The people here who are guests. They only do the work that no member can do.
    guests: HashSet<Uuid>,
    /// Those who may not be in the call any more, until the keys have changed.
    taken_out: HashSet<Device>,
    outbox: Vec<(u64, Say)>,
    /// After a restart, waits this long for someone to come back.
    hold: Option<Instant>,
    /// The saved copy is out of date.
    unsaved: bool,
}

/// A device that is in the call, or on its way in.
#[derive(Default)]
struct Seat {
    connection: Option<u64>,
    lost: Option<Instant>,
    /// How to let it in. Used once.
    package: Option<Bytes>,
    /// Its place in the group is of no use to it. It must leave, and come back in.
    stranded: bool,
}

enum Phase {
    Empty,
    Creating { id: Uuid, by: Device, until: Instant },
    Open(Box<Open>),
}

struct Open {
    id: Uuid,
    group: Group,
    past: VecDeque<Past>,
    /// Since when a change has been waiting for a commit.
    waiting: Option<Instant>,
    /// It is time to change the keys, with or without other changes.
    keys_due: bool,
    keys_since: Instant,
    let_in: Option<Instant>,
    ready: HashSet<Device>,
    announced: bool,
    /// Someone whose last welcome did not work goes last.
    goes_last: Option<Uuid>,
}

/// A commit that everyone was sent.
struct Past {
    /// The epoch that it ended, and the tag of that epoch.
    epoch: u64,
    tag: Bytes,
    commit: Bytes,
    proposals: Vec<Bytes>,
    sender: Device,
    added: HashSet<Device>,
    rejected: HashSet<Device>,
    at: Instant,
    decided: bool,
}

/// A commit or a new group that did not work out. It takes away nothing but the job of
/// making them.
#[derive(Clone, Serialize, Deserialize)]
struct Strike {
    user: Uuid,
    group: Uuid,
    epoch: u64,
    /// Who reported it. Empty when this server saw it itself.
    reporters: BTreeSet<Uuid>,
    reported: bool,
    broke_the_group: bool,
}

/// What a restart needs. Holds no call key.
#[derive(Serialize, Deserialize)]
pub struct Saved {
    strikes: Vec<Strike>,
    #[serde(default)]
    guests: HashSet<Uuid>,
    open: Option<SavedGroup>,
}

#[derive(Serialize, Deserialize)]
struct SavedGroup {
    id: Uuid,
    state: Bytes,
    last: Option<SavedCommit>,
}

#[derive(Serialize, Deserialize)]
struct SavedCommit {
    epoch: u64,
    tag: Bytes,
    commit: Bytes,
    proposals: Vec<Bytes>,
    /// The user and the session.
    sender: (Uuid, Uuid),
    added: Vec<(Uuid, Uuid)>,
}

impl Open {
    fn members(&self) -> Vec<Device> {
        self.group.members()
    }

    fn tag(&self) -> Bytes {
        self.group.confirmation_tag().into()
    }

    fn proposals(&self) -> Vec<Bytes> {
        self.group.proposals().map(|p| p.to_vec().into()).collect()
    }
}

impl Call {
    pub fn new(server: Arc<ServerKey>) -> Self {
        Self {
            server,
            phase: Phase::Empty,
            seats: BTreeMap::new(),
            strikes: Vec::new(),
            guests: HashSet::new(),
            taken_out: HashSet::new(),
            outbox: Vec::new(),
            hold: None,
            unsaved: false,
        }
    }

    /// Carries on after a restart. A damaged copy means a new group for everyone.
    pub fn load(server: Arc<ServerKey>, saved: Saved, now: Instant) -> Self {
        let hold = Some(now + SETTLE);
        let (strikes, guests) = (saved.strikes, saved.guests);
        let mut call = Self { strikes, guests, hold, ..Self::new(server) };
        let Some(saved) = saved.open else { return call };
        let Some(group) = Group::load(saved.id, &saved.state.0) else {
            tracing::warn!("a saved call was damaged");
            return call;
        };
        let last = saved.last.map(|last| Past {
            epoch: last.epoch,
            tag: last.tag,
            commit: last.commit,
            proposals: last.proposals,
            sender: Device { user: last.sender.0, session: last.sender.1 },
            added: last.added.into_iter().map(|(user, session)| Device { user, session }).collect(),
            rejected: HashSet::new(),
            at: now,
            decided: false,
        });
        let open = Open {
            id: saved.id,
            group,
            past: last.into_iter().collect(),
            waiting: None,
            keys_due: false,
            keys_since: now,
            let_in: None,
            ready: HashSet::new(),
            announced: false,
            goes_last: None,
        };
        for device in open.members() {
            call.seats.insert(device, Seat { lost: Some(now), ..Seat::default() });
        }
        call.phase = Phase::Open(Box::new(open));
        call
    }

    pub fn is_over(&self) -> bool {
        self.seats.is_empty() && self.hold.is_none() && matches!(self.phase, Phase::Empty)
    }

    pub fn connections(&self) -> impl Iterator<Item = u64> {
        self.seats.values().filter_map(|seat| seat.connection)
    }

    /// The people who may not be in the call any more, but who still have its keys.
    pub fn being_removed(&mut self) -> HashSet<Uuid> {
        if !self.taken_out.is_empty() {
            let members = match &self.phase {
                Phase::Open(open) => open.members(),
                // The old group is no longer in use.
                _ => Vec::new(),
            };
            self.taken_out.retain(|device| members.contains(device));
        }
        self.taken_out.iter().map(|device| device.user).collect()
    }

    pub fn devices(&self) -> Vec<Device> {
        self.seats.keys().copied().collect()
    }

    /// Those with a connection at this moment.
    pub fn connected(&self) -> impl Iterator<Item = &Device> {
        self.seats.iter().filter(|(_, seat)| seat.connection.is_some()).map(|(device, _)| device)
    }

    /// Everyone in the call and on their way in, for the whispers.
    pub fn places(&self) -> HashMap<Device, Place> {
        let members = match &self.phase {
            Phase::Open(open) => open.members(),
            _ => Vec::new(),
        };
        let members: HashSet<Device> = members.into_iter().collect();
        let place = |(device, seat): (&Device, &Seat)| {
            let member = members.contains(device) && !seat.stranded;
            (*device, Place { line: seat.connection, member, guest: self.is_guest(device.user) })
        };
        self.seats.iter().map(place).collect()
    }

    /// What to store before sending anything, if that changed: a new copy, or nothing
    /// when the call is over.
    pub fn take_unsaved(&mut self) -> Option<Option<Saved>> {
        if !std::mem::take(&mut self.unsaved) {
            return None;
        }
        if self.is_over() {
            return Some(None);
        }
        let mut here: HashSet<Uuid> = self.seats.keys().map(|device| device.user).collect();
        if let Phase::Open(open) = &self.phase {
            here.extend(open.members().iter().map(|device| device.user));
        }
        self.guests.retain(|user| here.contains(user));
        let open = match &self.phase {
            Phase::Open(open) => open.group.save().map(|state| SavedGroup {
                id: open.id,
                state: state.into(),
                last: open.past.back().map(|past| SavedCommit {
                    epoch: past.epoch,
                    tag: past.tag.clone(),
                    commit: past.commit.clone(),
                    proposals: past.proposals.clone(),
                    sender: (past.sender.user, past.sender.session),
                    added: past.added.iter().map(|d| (d.user, d.session)).collect(),
                }),
            }),
            _ => None,
        };
        Some(Some(Saved { strikes: self.strikes.clone(), guests: self.guests.clone(), open }))
    }

    /// Messages to send, each to one connection.
    pub fn take_outbox(&mut self) -> Vec<(u64, Say)> {
        std::mem::take(&mut self.outbox)
    }

    /// Call this before anything else that a guest's app asks for.
    pub fn note_guest(&mut self, user: Uuid) {
        self.unsaved |= self.guests.insert(user);
    }

    fn is_guest(&self, user: Uuid) -> bool {
        self.guests.contains(&user)
    }

    // What apps ask for. The caller has checked who they are and that they may be here.

    pub fn join(
        &mut self,
        from: u64,
        device: Device,
        package: Bytes,
        now: Instant,
    ) -> Result<(), Code> {
        if self.seats.len() >= DEVICES && !self.seats.contains_key(&device) {
            return Err(Code::Full);
        }
        let mut stranded = false;
        if let Phase::Open(open) = &self.phase {
            open.group.check_package(device, &package.0).map_err(code)?;
            stranded = open.members().contains(&device);
        }
        let seat = Seat { connection: Some(from), lost: None, package: Some(package), stranded };
        self.seats.insert(device, seat);
        self.taken_out.remove(&device);
        match self.phase {
            Phase::Empty => {}
            Phase::Creating { id, by, .. } if by == device => {
                if let Some(seat) = self.seats.get_mut(&device) {
                    seat.package = None;
                }
                let server_key = self.server_key();
                self.say(device, Say::CallCreateGroup { group_id: id, server_key });
            }
            _ => self.say_wait(device),
        }
        self.tick(now);
        Ok(())
    }

    pub fn leave(&mut self, from: u64, device: Device, now: Instant) -> Result<(), Code> {
        self.require(from, device)?;
        self.seats.remove(&device);
        self.tick(now);
        Ok(())
    }

    pub fn group_created(
        &mut self,
        from: u64,
        device: Device,
        group_id: Uuid,
        info: &Bytes,
        now: Instant,
    ) -> Result<(), Code> {
        self.require(from, device)?;
        match self.phase {
            Phase::Creating { id, by, .. } if (id, by) == (group_id, device) => {}
            _ => return Err(Code::Stale),
        }
        let group = Group::start(&self.server, group_id, device, &info.0).map_err(code)?;
        self.phase = Phase::Open(Box::new(Open {
            id: group_id,
            group,
            past: VecDeque::new(),
            waiting: None,
            keys_due: false,
            keys_since: now,
            let_in: None,
            ready: HashSet::from([device]),
            announced: false,
            goes_last: None,
        }));
        self.unsaved = true;
        self.announce_ready();
        self.tick(now);
        Ok(())
    }

    pub fn commit(
        &mut self,
        from: u64,
        device: Device,
        (group_id, epoch): (Uuid, u64),
        commit: Bytes,
        welcome: Option<Bytes>,
        now: Instant,
    ) -> Result<(), Code> {
        self.require(from, device)?;
        let may_commit = self.turns().contains(&device);
        let held = self.hold.is_some_and(|hold| now < hold);
        let open = self.open(group_id).ok_or(Code::Stale)?;
        if held || !may_commit {
            return Err(Code::Stale);
        }
        let welcome_bytes = welcome.as_ref().map(|welcome| &*welcome.0);
        let checked: Checked =
            open.group.check(epoch, &commit.0, welcome_bytes, open.keys_due).map_err(code)?;
        if checked.sender != device {
            return Err(Code::Invalid);
        }

        let before: HashSet<Device> = open.members().into_iter().collect();
        let (tag, proposals) = (open.tag(), open.proposals());
        if let Err(refusal) = open.group.accept(checked) {
            // Nobody was sent this commit, but this server has no way back.
            self.strike(device.user, (group_id, epoch), None, true);
            self.start_group(Some(device.user), Reason::NewGroup, now);
            return Err(code(refusal));
        }
        let after: HashSet<Device> = open.members().into_iter().collect();
        let added: HashSet<Device> = after.difference(&before).copied().collect();
        open.past.push_back(Past {
            epoch,
            tag,
            commit: commit.clone(),
            proposals,
            sender: device,
            added: added.clone(),
            rejected: HashSet::new(),
            at: now,
            decided: false,
        });
        open.waiting = None;
        open.keys_due = false;
        open.keys_since = now;
        open.goes_last = None;
        open.ready.clear();
        open.announced = false;
        if !added.is_empty() {
            open.let_in = Some(now);
        }
        let (epoch_now, confirmation_tag) = (open.group.epoch(), open.tag());
        self.unsaved = true;

        for seat in before.difference(&after) {
            // Gone from the group, so it can now come back in.
            if let Some(seat) = self.seats.get_mut(seat) {
                seat.stranded = false;
            }
        }
        for member in after {
            let Some(seat) = self.seats.get_mut(&member) else { continue };
            if let (true, Some(welcome)) = (added.contains(&member), &welcome) {
                seat.package = None;
                let say = Say::CallWelcome {
                    group_id,
                    epoch: epoch_now,
                    confirmation_tag: confirmation_tag.clone(),
                    welcome: welcome.clone(),
                };
                self.say(member, say);
            } else if !seat.stranded {
                let commit = commit.clone();
                self.say(member, Say::CallCommit { group_id, epoch, commit, proposals: None });
            }
        }
        self.tick(now);
        Ok(())
    }

    pub fn ready(
        &mut self,
        from: u64,
        device: Device,
        (group_id, epoch): (Uuid, u64),
    ) -> Result<(), Code> {
        self.require(from, device)?;
        let open = self.open(group_id).ok_or(Code::Stale)?;
        // A late answer about an earlier epoch is of no interest any more.
        if epoch == open.group.epoch() && open.members().contains(&device) {
            open.ready.insert(device);
            self.announce_ready();
        }
        Ok(())
    }

    pub fn rejected(
        &mut self,
        from: u64,
        device: Device,
        (group_id, epoch): (Uuid, u64),
        what: What,
        now: Instant,
    ) -> Result<(), Code> {
        self.require(from, device)?;
        let open = self.open(group_id).ok_or(Code::Stale)?;
        // A welcome names the epoch it leads into, and a commit the one it ends.
        let ended = if what == What::Welcome { epoch.checked_sub(1) } else { Some(epoch) };
        // A device has no say about commits up to the one that let it in.
        let joined = open.past.iter().rposition(|past| past.added.contains(&device));
        let past = open.past.iter_mut().enumerate().find(|(_, past)| Some(past.epoch) == ended);
        match past {
            Some((_, past)) if what == What::Welcome && past.added.contains(&device) => {
                let (sender, epoch) = (past.sender.user, past.epoch);
                open.goes_last = Some(sender);
                self.strand(device, Reason::Rejected);
                self.strike(sender, (group_id, epoch), Some(device.user), false);
            }
            Some((place, past))
                if what == What::Commit
                    && past.sender != device
                    && joined.is_none_or(|joined| place > joined) =>
            {
                if past.decided || now >= past.at + REPORTS {
                    // Too late to change what happens to everyone else.
                    let (sender, epoch) = (past.sender.user, past.epoch);
                    self.strike(sender, (group_id, epoch), Some(device.user), false);
                    self.strand(device, Reason::Rejected);
                } else {
                    past.rejected.insert(device);
                }
            }
            _ => self.strand(device, Reason::OutOfStep),
        }
        self.tick(now);
        Ok(())
    }

    pub fn out_of_step(
        &mut self,
        from: u64,
        device: Device,
        group_id: Uuid,
        now: Instant,
    ) -> Result<(), Code> {
        self.require(from, device)?;
        self.open(group_id).ok_or(Code::Stale)?;
        self.strand(device, Reason::OutOfStep);
        self.tick(now);
        Ok(())
    }

    /// An app that lost its connection, or whose server restarted.
    pub fn resume(
        &mut self,
        from: u64,
        device: Device,
        (group_id, epoch): (Uuid, u64),
        tag: &Bytes,
        now: Instant,
    ) {
        let missed = self.missed(device, (group_id, epoch), tag);
        let seat = self.seats.entry(device).or_default();
        (seat.connection, seat.lost) = (Some(from), None);
        let Some(missed) = missed else {
            let open = match &self.phase {
                Phase::Open(open) if open.id == group_id => open,
                _ => return self.strand(device, Reason::NewGroup),
            };
            let member = open.members().contains(&device);
            if self.hold.is_some_and(|hold| now < hold) && member && epoch > open.group.epoch() {
                // This copy is older than the group. It could bring back someone who was
                // removed since.
                return self.end(Reason::ServerProblem);
            }
            self.strand(device, Reason::OutOfStep);
            return self.tick(now);
        };
        self.say(device, Say::CallResumed { group_id, epoch: epoch + missed.len() as u64 });
        for say in missed {
            self.say(device, say);
        }
        if matches!(&self.phase, Phase::Open(open) if open.waiting.is_some()) {
            self.say_proposals(device);
        }
        self.tick(now);
    }

    /// What a device has to be sent to catch up. `None` if it cannot.
    fn missed(
        &self,
        device: Device,
        (group_id, epoch): (Uuid, u64),
        tag: &Bytes,
    ) -> Option<Vec<Say>> {
        let Phase::Open(open) = &self.phase else { return None };
        let usable = self.seats.get(&device).is_some_and(|seat| !seat.stranded);
        if open.id != group_id || !usable || !open.members().contains(&device) {
            return None;
        }
        if epoch == open.group.epoch() {
            return (open.tag() == *tag).then(Vec::new);
        }
        let from = open.past.iter().position(|past| past.epoch == epoch && past.tag == *tag)?;
        let missed = open.past.iter().skip(from).map(|past| Say::CallCommit {
            group_id,
            epoch: past.epoch,
            commit: past.commit.clone(),
            proposals: Some(past.proposals.clone()),
        });
        Some(missed.collect())
    }

    // What happens to them.

    pub fn disconnected(&mut self, connection: u64, now: Instant) {
        let members = match &self.phase {
            Phase::Open(open) => open.members(),
            Phase::Creating { by, .. } => vec![*by],
            Phase::Empty => Vec::new(),
        };
        self.seats.retain(|device, seat| {
            if seat.connection == Some(connection) {
                (seat.connection, seat.lost) = (None, Some(now));
                return members.contains(device);
            }
            true
        });
        self.tick(now);
    }

    /// Takes out everyone who may not be in the call any more.
    pub fn keep_only(&mut self, allowed: &HashSet<Device>, now: Instant) {
        for device in self.devices() {
            if !allowed.contains(&device) {
                let group_id = self.group_id();
                self.say(device, Say::CallEnded { group_id, reason: Reason::Removed });
                self.seats.remove(&device);
                self.taken_out.insert(device);
                if let Phase::Open(open) = &mut self.phase {
                    for past in &mut open.past {
                        past.rejected.remove(&device);
                    }
                }
                self.forgive_reports_by(device.user);
            }
        }
        self.tick(now);
    }

    pub fn end(&mut self, reason: Reason) {
        let group_id = self.group_id();
        for device in self.devices() {
            self.say(device, Say::CallEnded { group_id, reason });
        }
        self.seats.clear();
        self.strikes.clear();
        self.guests.clear();
        self.hold = None;
        self.phase = Phase::Empty;
        self.unsaved = true;
    }

    /// Does whatever is due. Runs after every change, and once a second.
    pub fn tick(&mut self, now: Instant) {
        let held = self.hold.is_some_and(|hold| now < hold);
        if self.seats.is_empty() {
            if !held && !self.is_over() {
                self.end(Reason::NewGroup);
            }
            return;
        }
        match &mut self.phase {
            Phase::Empty => {
                if self.seats.values().any(|seat| seat.package.is_some()) {
                    self.start_group(None, Reason::NewGroup, now);
                }
            }
            Phase::Creating { id, by, until } => {
                let (id, by, late) = (*id, *by, now >= *until);
                if late {
                    self.strike(by.user, (id, 0), None, false);
                }
                if late || !self.seats.contains_key(&by) {
                    self.start_group(Some(by.user), Reason::TimedOut, now);
                }
            }
            Phase::Open(_) => {
                if held {
                    return;
                }
                self.seats.retain(|_, seat| seat.lost.is_none_or(|lost| now < lost + LOST));
                if self.seats.is_empty() {
                    return self.tick(now);
                }
                if !self.judge_commits(now) {
                    self.update_group(now);
                }
            }
        }
    }

    /// Decides about commits that some could not use. True if that led to a new group.
    fn judge_commits(&mut self, now: Instant) -> bool {
        let Phase::Open(open) = &mut self.phase else { return false };
        let group = open.id;
        let members: HashSet<Device> = open.members().into_iter().collect();
        let mut culprits = Vec::new();
        let mut leftovers = Vec::new();
        for past in open.past.iter_mut().filter(|past| !past.decided) {
            // People, not devices, and without the sender and anyone on the way in or out. A
            // guest has no say about a member, or a broken app of theirs could stop the call.
            let counts = |device: &&Device| {
                members.contains(device)
                    && !past.added.contains(device)
                    && device.user != past.sender.user
                    && (!self.guests.contains(&device.user)
                        || self.guests.contains(&past.sender.user))
                    && self.seats.get(device).is_some_and(|seat| !seat.stranded)
            };
            let voters: BTreeSet<Uuid> = members.iter().filter(counts).map(|d| d.user).collect();
            let against: BTreeSet<Uuid> =
                past.rejected.iter().filter(counts).map(|d| d.user).collect();
            if !against.is_empty() && against.len() * 2 >= voters.len() {
                past.decided = true;
                culprits.push((past.sender.user, past.epoch, against));
            } else if now >= past.at + REPORTS {
                past.decided = true;
                if !past.rejected.is_empty() {
                    leftovers.push((
                        past.sender.user,
                        past.epoch,
                        std::mem::take(&mut past.rejected),
                    ));
                }
            }
        }
        while open.past.len() > 1
            && open.past.front().is_some_and(|past| past.decided && now >= past.at + KEEP)
        {
            open.past.pop_front();
        }
        for (sender, epoch, devices) in leftovers {
            for device in devices {
                if device.user != sender {
                    self.strike(sender, (group, epoch), Some(device.user), false);
                }
                self.strand(device, Reason::Rejected);
            }
        }
        let Some((sender, ..)) = culprits.first() else { return false };
        let sender = *sender;
        for (sender, epoch, against) in culprits {
            for user in against {
                self.strike(sender, (group, epoch), Some(user), true);
            }
        }
        self.start_group(Some(sender), Reason::NewGroup, now);
        true
    }

    /// Asks for the changes that are needed, and starts a new group if they don't happen.
    fn update_group(&mut self, now: Instant) {
        let Phase::Open(open) = &mut self.phase else { return };
        let members = open.members();
        let stays = |device: &Device| self.seats.get(device).is_some_and(|seat| !seat.stranded);
        if !members.iter().any(stays) {
            // Nobody is left who could let the others in.
            if self.seats.values().any(|seat| seat.connection.is_some()) {
                self.start_group(None, Reason::NewGroup, now);
            }
            return;
        }
        if self.is_stuck_with_one_person() {
            return self.start_group(None, Reason::NewGroup, now);
        }

        let Phase::Open(open) = &mut self.phase else { return };
        let before = open.proposals();
        let mut failed = false;
        for member in members.iter().filter(|member| !stays(member)) {
            failed |= open.group.propose_remove(&self.server, *member).is_err();
        }
        for joining in open.group.joining() {
            let waits = self.seats.get(&joining);
            if waits.is_none_or(|seat| seat.package.is_none()) {
                failed |= open.group.propose_remove(&self.server, joining).is_err();
            }
        }
        // Nobody new is added to a list that is already out. Otherwise people who keep
        // joining could hold up a removal, because each change starts the turns again.
        let gathered = open.let_in.is_none_or(|last| now >= last + GATHER);
        let removing = open.group.proposals().next().is_some();
        let mut unusable = Vec::new();
        if before.is_empty() && (gathered || removing) {
            for (&device, seat) in &self.seats {
                let Some(package) = &seat.package else { continue };
                if members.contains(&device) {
                    continue;
                }
                match open.group.propose_add(&self.server, device, &package.0) {
                    Ok(()) => {}
                    Err(Refusal::Full) => break,
                    Err(_) => unusable.push(device),
                }
            }
        }
        if now >= open.keys_since + NEW_KEYS {
            open.keys_due = true;
        }
        let list = open.proposals();
        let due = open.keys_due || !list.is_empty();
        let news = list != before || (due && open.waiting.is_none());
        open.waiting = if due { open.waiting.or(Some(now)) } else { None };
        let stuck = open.waiting.is_some_and(|since| now >= since + PATIENCE);
        let about = (open.id, open.group.epoch());

        for device in unusable {
            // It clashes with a device that came in between.
            self.strand(device, Reason::Rejected);
        }
        if failed || stuck {
            // Whoever was asked first did nothing, or could not.
            let idle = self.turns().first().filter(|_| !failed).map(|device| device.user);
            if let Some(idle) = idle {
                self.strike(idle, about, None, false);
            }
            if self.seats.values().any(|seat| seat.connection.is_some()) {
                self.start_group(idle, Reason::NewGroup, now);
            }
        } else if news {
            for member in members {
                self.say_proposals(member);
            }
        }
    }

    /// True if the only person in the group has lost the job of letting others in, and
    /// someone who has not is waiting outside.
    fn is_stuck_with_one_person(&self) -> bool {
        let Phase::Open(open) = &self.phase else { return false };
        let members = open.members();
        let stays = |device: &&Device| self.seats.get(device).is_some_and(|seat| !seat.stranded);
        let people: BTreeSet<Uuid> = members.iter().filter(stays).map(|d| d.user).collect();
        let waits = |(device, seat): (&Device, &Seat)| {
            seat.package.is_some()
                && seat.connection.is_some()
                && !people.contains(&device.user)
                // A member would be asked to start the next group too.
                && (!self.is_guest(device.user) || people.iter().all(|user| self.is_guest(*user)))
                && !self.has_lost_the_job(device.user)
        };
        people.len() == 1
            && people.iter().all(|user| self.has_lost_the_job(*user))
            && self.seats.iter().any(waits)
    }

    /// Leaves the old group behind, and has someone create a new one.
    fn start_group(&mut self, not_by: Option<Uuid>, reason: Reason, now: Instant) {
        self.unsaved = true;
        self.hold = None;
        // Someone without a connection finds out when they are back.
        self.seats.retain(|_, seat| seat.connection.is_some());
        let order = match &self.phase {
            Phase::Open(open) => open.members(),
            _ => Vec::new(),
        };
        let by = self.seats.keys().copied().min_by_key(|device| {
            let place = order.iter().position(|member| member == device);
            let avoid = (
                self.is_guest(device.user),
                Some(device.user) == not_by,
                self.has_lost_the_job(device.user),
                self.seen_failing(device.user),
            );
            (avoid, place.unwrap_or(usize::MAX))
        });
        let Some(by) = by else {
            self.phase = Phase::Empty;
            return;
        };
        let id = Uuid::new_v4();
        self.phase = Phase::Creating { id, by, until: now + PATIENCE };
        for device in self.devices() {
            let Some(seat) = self.seats.get_mut(&device) else { continue };
            seat.stranded = false;
            if device == by {
                seat.package = None;
                let server_key = self.server_key();
                self.say(device, Say::CallCreateGroup { group_id: id, server_key });
            } else if seat.package.is_some() {
                self.say_wait(device);
            } else {
                self.say(device, Say::CallRejoin { group_id: Some(id), reason });
            }
        }
    }

    // Who may make changes, and in which order.

    /// Those who may commit now, the first of them at once.
    fn turns(&self) -> Vec<Device> {
        let Phase::Open(open) = &self.phase else { return Vec::new() };
        let mut able = open.members();
        // Someone who could not use a commit is behind, and waits for a decision.
        let undecided = |past: &&Past| !past.decided;
        let behind: HashSet<Device> =
            open.past.iter().filter(undecided).flat_map(|p| p.rejected.iter().copied()).collect();
        able.retain(|device| {
            !behind.contains(device)
                && self
                    .seats
                    .get(device)
                    .is_some_and(|seat| !seat.stranded && seat.connection.is_some())
        });
        if able.iter().any(|device| !self.has_lost_the_job(device.user)) {
            able.retain(|device| !self.has_lost_the_job(device.user));
        }
        // Guests come after every member who can do it.
        able.sort_by_key(|device| {
            (self.is_guest(device.user), Some(device.user) == open.goes_last)
        });
        able
    }

    fn has_lost_the_job(&self, user: Uuid) -> bool {
        let strikes: Vec<&Strike> = self.strikes.iter().filter(|s| s.user == user).collect();
        if strikes.iter().any(|strike| strike.broke_the_group) {
            return true;
        }
        // What this server saw itself needs nobody to confirm it.
        if self.seen_failing(user) >= 2 {
            return true;
        }
        let people: BTreeSet<Uuid> = self.seats.keys().map(|device| device.user).collect();
        let reporters: BTreeSet<Option<&Uuid>> = strikes
            .iter()
            .flat_map(|strike| {
                let own = (!strike.reported).then_some(None);
                strike.reporters.iter().map(Some).chain(own)
            })
            .collect();
        // In a larger call, one person alone cannot take the job away from another.
        strikes.len() >= 2 && (people.len() < 4 || reporters.len() >= 2)
    }

    /// How many strikes someone has that this server saw itself.
    fn seen_failing(&self, user: Uuid) -> usize {
        self.strikes.iter().filter(|strike| strike.user == user && !strike.reported).count()
    }

    fn strike(
        &mut self,
        user: Uuid,
        (group, epoch): (Uuid, u64),
        reporter: Option<Uuid>,
        broke_the_group: bool,
    ) {
        if reporter == Some(user) {
            return;
        }
        if reporter.is_some_and(|reporter| self.is_guest(reporter)) && !self.is_guest(user) {
            return;
        }
        self.unsaved = true;
        let same = |s: &&mut Strike| (s.user, s.group, s.epoch) == (user, group, epoch);
        // Reports must not use up the room for what this server sees itself.
        let alike = |s: &&Strike| s.user == user && s.reported == reporter.is_some();
        if let Some(strike) = self.strikes.iter_mut().find(same) {
            strike.reporters.extend(reporter);
            strike.reported &= reporter.is_some();
            strike.broke_the_group |= broke_the_group;
        } else if self.strikes.iter().filter(alike).count() < 10 {
            self.strikes.push(Strike {
                user,
                group,
                epoch,
                reporters: reporter.into_iter().collect(),
                reported: reporter.is_some(),
                broke_the_group,
            });
        }
    }

    /// The word of someone who was removed does not count against others.
    fn forgive_reports_by(&mut self, user: Uuid) {
        self.strikes.retain_mut(|strike| {
            let changed = strike.reporters.remove(&user);
            self.unsaved |= changed;
            !(changed && strike.reported && strike.reporters.is_empty())
        });
    }

    // Small things.

    fn open(&mut self, group_id: Uuid) -> Option<&mut Open> {
        match &mut self.phase {
            Phase::Open(open) if open.id == group_id => Some(open),
            _ => None,
        }
    }

    fn group_id(&self) -> Option<Uuid> {
        match &self.phase {
            Phase::Empty => None,
            Phase::Creating { id, .. } => Some(*id),
            Phase::Open(open) => Some(open.id),
        }
    }

    fn server_key(&self) -> Bytes {
        self.server.public().to_vec().into()
    }

    /// Only one connection speaks for a device.
    fn require(&self, from: u64, device: Device) -> Result<(), Code> {
        let seat = self.seats.get(&device).filter(|seat| seat.connection == Some(from));
        seat.map(|_| ()).ok_or(Code::NotInCall)
    }

    /// Has a device leave the group, if it is in it, and join again from the start.
    fn strand(&mut self, device: Device, reason: Reason) {
        let group_id = self.group_id();
        let member = matches!(&self.phase, Phase::Open(open) if open.members().contains(&device));
        if let Some(seat) = self.seats.get_mut(&device) {
            seat.stranded = member;
            seat.package = None;
            self.say(device, Say::CallRejoin { group_id, reason });
        }
    }

    fn announce_ready(&mut self) {
        let Phase::Open(open) = &mut self.phase else { return };
        let members = open.members();
        let waiting_for = |device: &&Device| {
            !open.ready.contains(device)
                && self.seats.get(device).is_some_and(|seat| !seat.stranded)
        };
        if open.announced || members.iter().any(|device| waiting_for(&device)) {
            return;
        }
        open.announced = true;
        let say = Say::CallEveryoneReady { group_id: open.id, epoch: open.group.epoch() };
        for device in members {
            self.say(device, say.clone());
        }
    }

    fn say_wait(&mut self, device: Device) {
        if let Some(group_id) = self.group_id() {
            let server_key = self.server_key();
            self.say(device, Say::CallWait { group_id, server_key });
        }
    }

    /// The changes that are waiting, and when it is this device's turn to make them.
    fn say_proposals(&mut self, device: Device) {
        let turn = self.turns().iter().position(|other| *other == device);
        let Phase::Open(open) = &self.phase else { return };
        if self.seats.get(&device).is_none_or(|seat| seat.stranded) {
            return;
        }
        let commit_after_ms =
            turn.filter(|_| open.waiting.is_some()).map(|place| place as u64 * TURN_MS);
        let say = Say::CallProposals {
            group_id: open.id,
            epoch: open.group.epoch(),
            proposals: open.proposals(),
            commit_after_ms,
        };
        self.say(device, say);
    }

    fn say(&mut self, device: Device, say: Say) {
        if let Some(connection) = self.seats.get(&device).and_then(|seat| seat.connection) {
            self.outbox.push((connection, say));
        }
    }
}

pub fn code(refusal: Refusal) -> Code {
    match refusal {
        Refusal::Invalid(rule) => {
            tracing::debug!(rule, "refused a call key message");
            Code::Invalid
        }
        Refusal::Shared(rule) => {
            tracing::debug!(?rule, "refused a call key message");
            Code::Invalid
        }
        Refusal::TooLarge => Code::TooLarge,
        Refusal::Stale => Code::Stale,
        Refusal::Full => Code::Full,
    }
}

#[cfg(test)]
mod tests;
