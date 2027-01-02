//! Runs the whisper groups: who is asked to listen, when a listener has to go, and when a
//! group ends. The rules are in `docs/whisper-keys.md`. Like `call`, this only decides.
//! Nothing here is stored, so a restart ends every whisper group.

use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    sync::Arc,
    time::{Duration, Instant},
};

use uuid::Uuid;

use super::{
    call::{Device, GATHER, LOST, NEW_KEYS, PATIENCE, code},
    group::{DEVICES, Group, Refusal, ServerKey},
    wire::{Bytes, Code, To, What, WhisperEnd, WhisperSay},
};

/// Ten that the person set up, and one for stepping aside.
const GROUPS: usize = 11;
/// Besides those that the speaker is in.
const CHANNELS: usize = 4;
const GROUPS_HEARD: usize = 50;
const STRIKES: u32 = 2;
/// How long a speaker may take to move from one call to another.
const MOVING: Duration = Duration::from_secs(10);

pub struct Whispers {
    server: Arc<ServerKey>,
    groups: BTreeMap<Uuid, Whisper>,
    /// The devices in each voice channel's call.
    calls: HashMap<Uuid, HashMap<Device, Place>>,
    /// How often something did not work, by speaker and then listener. A listener with
    /// `STRIKES` of them is not invited until the speaker chooses again.
    strikes: HashMap<(Device, Device), u32>,
    outbox: Vec<(u64, Uuid, WhisperSay)>,
}

/// Where a device stands in a call.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Place {
    /// The connection that speaks for it.
    pub line: Option<u64>,
    /// It is in the call's group, and not only on its way in.
    pub member: bool,
    /// Someone without an account.
    pub guest: bool,
}

struct Whisper {
    channel_id: Uuid,
    speaker: Device,
    line: Option<u64>,
    lost: Option<Instant>,
    /// Since when the speaker is in no call.
    out_of_calls: Option<Instant>,
    to: To,
    group: Group,
    /// Everyone who listens, or has been asked to. A member of the group without one of
    /// these has to go.
    seats: BTreeMap<Device, Seat>,
    last: Option<Past>,
    /// Since when a change has been waiting for the speaker's commit.
    waiting: Option<Instant>,
    keys_due: bool,
    keys_since: Instant,
    let_in: Option<Instant>,
}

struct Seat {
    line: Option<u64>,
    lost: Option<Instant>,
    step: Step,
}

enum Step {
    Invited,
    /// The speaker's app has to check this key package. The first part is its reference.
    Offered(Bytes, Bytes),
    /// The speaker's app did, so it can be proposed.
    LetIn(Bytes),
    Listening,
}

/// The newest commit that was accepted.
struct Past {
    /// The epoch that it ended, and the tag of that epoch.
    epoch: u64,
    tag: Bytes,
    commit: Bytes,
    proposals: Vec<Bytes>,
    added: HashSet<Device>,
    /// The people who listened before it and after it, and those who could not use it.
    listeners: BTreeSet<Uuid>,
    against: BTreeSet<Uuid>,
}

/// A group whose rights have to be looked up.
pub struct Question {
    pub group_id: Uuid,
    pub channel_id: Uuid,
    pub speaker: Device,
    /// The channels whose calls the speaker is in.
    pub speaker_in: Vec<Uuid>,
    /// Everyone in the call of the channel.
    pub people: HashSet<Uuid>,
}

/// What was found out. Groups that are not in here stay as they are.
#[derive(Default)]
pub struct Answers {
    /// Why the speaker may not whisper, if so.
    pub groups: HashMap<Uuid, Option<WhisperEnd>>,
    /// Who may be reached by a group and accepts it: the group, then the listener.
    pub accepts: HashSet<(Uuid, Uuid)>,
}

impl Whisper {
    fn has_part(&self, device: Device) -> bool {
        self.speaker == device || self.is_listening(device)
    }

    fn is_listening(&self, device: Device) -> bool {
        self.seats.get(&device).is_some_and(|seat| matches!(seat.step, Step::Listening))
    }

    fn proposals(&self) -> Vec<Bytes> {
        self.group.proposals().map(|p| p.to_vec().into()).collect()
    }

    fn say_proposals(&self) -> WhisperSay {
        let commit_now = self.waiting.is_some();
        let (epoch, proposals) = (self.group.epoch(), self.proposals());
        WhisperSay::WhisperProposals { epoch, proposals, commit_now }
    }
}

impl Whispers {
    pub fn new(server: Arc<ServerKey>) -> Self {
        Self {
            server,
            groups: BTreeMap::new(),
            calls: HashMap::new(),
            strikes: HashMap::new(),
            outbox: Vec::new(),
        }
    }

    /// Messages to send, each to one connection and about one group.
    pub fn take_outbox(&mut self) -> Vec<(u64, Uuid, WhisperSay)> {
        std::mem::take(&mut self.outbox)
    }

    /// True while this device is the speaker of a group for this channel.
    pub fn whispers_to(&self, device: Device, channel_id: Uuid) -> bool {
        self.groups.values().any(|w| w.speaker == device && w.channel_id == channel_id)
    }

    /// True once somebody listens to one of them.
    pub fn is_heard_in(&self, device: Device, channel_id: Uuid) -> bool {
        let listens = |seat: &Seat| matches!(seat.step, Step::Listening);
        let groups = self.groups.values();
        let mut own = groups.filter(|w| w.speaker == device && w.channel_id == channel_id);
        own.any(|w| w.seats.values().any(listens))
    }

    pub fn is_in_call(&self, device: Device, channel_id: Uuid) -> bool {
        self.calls.get(&channel_id).is_some_and(|call| call.contains_key(&device))
    }

    pub fn is_member(&self, device: Device, channel_id: Uuid) -> bool {
        let call = self.calls.get(&channel_id);
        call.and_then(|call| call.get(&device)).is_some_and(|place| place.member)
    }

    pub fn places(&self, channel_id: Uuid) -> HashMap<Device, Place> {
        self.calls.get(&channel_id).cloned().unwrap_or_default()
    }

    /// Checks that this connection speaks for the device in a call.
    pub fn require_call(&self, line: u64, device: Device) -> Result<(), Code> {
        let speaks = |call: &HashMap<Device, Place>| {
            call.get(&device).is_some_and(|place| place.line == Some(line))
        };
        if self.calls.values().any(speaks) { Ok(()) } else { Err(Code::NotInCall) }
    }

    /// The channels whose calls a device is in.
    pub fn calls_of(&self, device: Device) -> Vec<Uuid> {
        let calls = self.calls.iter().filter(|(_, call)| call.contains_key(&device));
        calls.map(|(id, _)| *id).collect()
    }

    /// What has to be looked up about one group, or about all of them.
    pub fn questions(&self, only: Option<Uuid>) -> Vec<Question> {
        let groups = self.groups.iter().filter(|(id, _)| only.is_none_or(|only| **id == only));
        let question = |(id, w): (&Uuid, &Whisper)| Question {
            group_id: *id,
            channel_id: w.channel_id,
            speaker: w.speaker,
            speaker_in: self.calls_of(w.speaker),
            people: self
                .calls
                .get(&w.channel_id)
                .map(|call| call.keys().map(|device| device.user).collect())
                .unwrap_or_default(),
        };
        groups.map(question).collect()
    }

    // What apps ask for. The caller has checked who they are, that `require_call` holds,
    // and for `start` that they may whisper there.

    pub fn start(
        &mut self,
        line: u64,
        speaker: Device,
        group_id: Uuid,
        (channel_id, to, again): (Uuid, To, bool),
        info: &Bytes,
        now: Instant,
    ) -> Result<(), Code> {
        if self.groups.contains_key(&group_id) {
            return Err(Code::Invalid);
        }
        let own = self.calls_of(speaker);
        let groups = self.groups.values().filter(|w| w.speaker == speaker);
        let channels: HashSet<Uuid> = groups
            .clone()
            .map(|w| w.channel_id)
            .chain([channel_id])
            .filter(|id| !own.contains(id))
            .collect();
        if groups.count() >= GROUPS || channels.len() > CHANNELS {
            return Err(Code::Full);
        }
        check_size(&to)?;
        let group = Group::start(&self.server, group_id, speaker, &info.0).map_err(code)?;
        if !again {
            self.forgive(speaker, &to);
        }
        let whisper = Whisper {
            channel_id,
            speaker,
            line: Some(line),
            lost: None,
            out_of_calls: None,
            to,
            group,
            seats: BTreeMap::new(),
            last: None,
            waiting: None,
            keys_due: false,
            keys_since: now,
            let_in: None,
        };
        self.groups.insert(group_id, whisper);
        self.outbox.push((line, group_id, WhisperSay::WhisperStarted));
        Ok(())
    }

    pub fn choose(
        &mut self,
        line: u64,
        device: Device,
        group_id: Uuid,
        to: To,
        now: Instant,
    ) -> Result<(), Code> {
        check_size(&to)?;
        self.spoken(line, device, group_id)?;
        self.forgive(device, &to);
        self.spoken(line, device, group_id)?.to = to;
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
        let whisper = self.spoken(line, device, group_id)?;
        for seat in whisper.seats.values_mut() {
            if let Step::Offered(reference, package) = &seat.step
                && packages.contains(reference)
            {
                seat.step = Step::LetIn(package.clone());
            }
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
        let whisper = self.spoken(line, device, group_id)?;
        if whisper.waiting.is_none() {
            return Err(Code::Stale);
        }
        let welcome_bytes = welcome.as_ref().map(|welcome| &*welcome.0);
        let checked =
            whisper.group.check(epoch, &commit.0, welcome_bytes, whisper.keys_due).map_err(code)?;
        if checked.sender != device {
            return Err(Code::Invalid);
        }
        let before: HashSet<Device> = whisper.group.members().into_iter().collect();
        let (tag, proposals) = (whisper.group.confirmation_tag().into(), whisper.proposals());
        if let Err(refusal) = whisper.group.accept(checked) {
            // This server has no way back.
            self.end(group_id, WhisperEnd::Rejected);
            return Err(code(refusal));
        }
        let after: HashSet<Device> = whisper.group.members().into_iter().collect();
        let added: HashSet<Device> = after.difference(&before).copied().collect();
        let stayed = after.intersection(&before).filter(|member| **member != device);
        whisper.last = Some(Past {
            epoch,
            tag,
            commit: commit.clone(),
            proposals: proposals.clone(),
            added: added.clone(),
            listeners: stayed.map(|member| member.user).collect(),
            against: BTreeSet::new(),
        });
        (whisper.waiting, whisper.keys_due, whisper.keys_since) = (None, false, now);
        if !added.is_empty() {
            whisper.let_in = Some(now);
        }

        let accepted = WhisperSay::WhisperCommit { epoch, commit, proposals };
        let mut says = vec![(line, accepted.clone())];
        let epoch = whisper.group.epoch();
        let confirmation_tag: Bytes = whisper.group.confirmation_tag().into();
        for (listener, seat) in &mut whisper.seats {
            let say = if let (true, Some(welcome)) = (added.contains(listener), &welcome) {
                seat.step = Step::Listening;
                let (confirmation_tag, welcome) = (confirmation_tag.clone(), welcome.clone());
                WhisperSay::WhisperWelcome { epoch, confirmation_tag, welcome }
            } else if matches!(seat.step, Step::Listening) {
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

    pub fn accept(
        &mut self,
        line: u64,
        device: Device,
        group_id: Uuid,
        key_package: Bytes,
    ) -> Result<(), Code> {
        let whisper = self.groups.get_mut(&group_id).ok_or(Code::Stale)?;
        let seat = whisper.seats.get_mut(&device).filter(|seat| seat.line == Some(line));
        let seat = seat.filter(|seat| matches!(seat.step, Step::Invited)).ok_or(Code::Stale)?;
        let reference = whisper.group.reference(device, &key_package.0).map_err(code)?;
        seat.step = Step::Offered(reference.into(), key_package.clone());
        if let Some(line) = whisper.line {
            let offer = WhisperSay::WhisperOffer { device: device.to_string(), key_package };
            self.outbox.push((line, group_id, offer));
        }
        Ok(())
    }

    pub fn leave(
        &mut self,
        line: u64,
        device: Device,
        group_id: Uuid,
        now: Instant,
    ) -> Result<(), Code> {
        if self.spoken(line, device, group_id).is_ok() {
            self.end_quietly(group_id);
            return Ok(());
        }
        let speaker = self.heard(line, device, group_id)?.speaker;
        self.strikes.insert((speaker, device), STRIKES);
        self.unseat(group_id, device, false);
        self.refresh(group_id, now);
        Ok(())
    }

    pub fn rejected(
        &mut self,
        line: u64,
        device: Device,
        (group_id, epoch): (Uuid, u64),
        what: What,
        now: Instant,
    ) -> Result<(), Code> {
        let whisper = self.heard(line, device, group_id)?;
        if !whisper.is_listening(device) {
            return Err(Code::Stale);
        }
        // A welcome names the epoch it leads into, and a commit the one it ends.
        let ended = if what == What::Welcome { epoch.checked_sub(1) } else { Some(epoch) };
        let last = whisper.last.as_mut().filter(|last| Some(last.epoch) == ended);
        if let Some(last) = last
            && last.added.contains(&device) == (what == What::Welcome)
        {
            if what == What::Commit {
                last.against.insert(device.user);
            }
            let ends = what == What::Commit && last.against.len() * 2 >= last.listeners.len();
            let speaker = whisper.speaker;
            whisper.seats.remove(&device);
            *self.strikes.entry((speaker, device)).or_default() += 1;
            if ends {
                self.end(group_id, WhisperEnd::Rejected);
            }
        } else {
            whisper.seats.remove(&device);
        }
        self.refresh(group_id, now);
        Ok(())
    }

    pub fn out_of_step(
        &mut self,
        line: u64,
        device: Device,
        group_id: Uuid,
        now: Instant,
    ) -> Result<(), Code> {
        let whisper = self.heard(line, device, group_id)?;
        if !whisper.is_listening(device) {
            return Err(Code::Stale);
        }
        whisper.seats.remove(&device);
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
        let over = WhisperSay::WhisperEnded { reason: WhisperEnd::Over };
        let whisper = self.groups.get_mut(&group_id).filter(|w| w.has_part(device));
        let Some(whisper) = whisper else {
            self.outbox.push((line, group_id, over));
            return;
        };
        let group_tag: Bytes = whisper.group.confirmation_tag().into();
        let missed = if (epoch, tag) == (whisper.group.epoch(), &group_tag) {
            None
        } else if let Some(last) = &whisper.last
            && (last.epoch, &last.tag) == (epoch, tag)
        {
            Some(WhisperSay::WhisperCommit {
                epoch,
                commit: last.commit.clone(),
                proposals: last.proposals.clone(),
            })
        } else {
            // It cannot catch up.
            self.outbox.push((line, group_id, over));
            if whisper.speaker == device {
                whisper.line = None;
                self.end(group_id, WhisperEnd::Over);
            } else {
                whisper.seats.remove(&device);
                self.refresh(group_id, now);
            }
            return;
        };
        let resumed = WhisperSay::WhisperResumed { epoch: whisper.group.epoch() };
        let mut says = vec![resumed];
        says.extend(missed);
        if whisper.speaker == device {
            (whisper.line, whisper.lost) = (Some(line), None);
            whisper.waiting = whisper.waiting.map(|_| now);
            for (device, seat) in &whisper.seats {
                if let Step::Offered(_, key_package) = &seat.step {
                    let (device, key_package) = (device.to_string(), key_package.clone());
                    says.push(WhisperSay::WhisperOffer { device, key_package });
                }
            }
            // Always, because the app sends nothing before it knows of every removal.
            says.push(whisper.say_proposals());
        } else if let Some(seat) = whisper.seats.get_mut(&device) {
            (seat.line, seat.lost) = (Some(line), None);
        }
        self.outbox.extend(says.into_iter().map(|say| (line, group_id, say)));
        self.refresh(group_id, now);
    }

    // What happens to them.

    /// Takes over who is in a call. Whoever left it stops listening at once.
    pub fn set_call(&mut self, channel_id: Uuid, call: HashMap<Device, Place>, now: Instant) {
        let same = match self.calls.get(&channel_id) {
            Some(before) => *before == call,
            None => call.is_empty(),
        };
        if same {
            return;
        }
        if call.is_empty() {
            self.calls.remove(&channel_id);
        } else {
            self.calls.insert(channel_id, call);
        }
        self.refresh_all(now);
        // The strikes against anyone go with the speaker.
        let mut strikes = std::mem::take(&mut self.strikes);
        strikes.retain(|(speaker, _), _| {
            !self.calls_of(*speaker).is_empty()
                || self.groups.values().any(|w| w.speaker == *speaker)
        });
        self.strikes = strikes;
    }

    pub fn disconnected(&mut self, line: u64, now: Instant) {
        for whisper in self.groups.values_mut() {
            if whisper.line == Some(line) {
                (whisper.line, whisper.lost) = (None, Some(now));
            }
        }
        for (group_id, device) in self.seats_where(|_, seat| seat.line == Some(line)) {
            let Some(whisper) = self.groups.get_mut(&group_id) else { continue };
            if whisper.is_listening(device) {
                if let Some(seat) = whisper.seats.get_mut(&device) {
                    (seat.line, seat.lost) = (None, Some(now));
                }
            } else {
                self.unseat(group_id, device, false);
                self.refresh(group_id, now);
            }
        }
    }

    /// Brings every group in line with what people may do and want at this moment.
    pub fn apply(&mut self, answers: &Answers, now: Instant) {
        for (&group_id, refused) in &answers.groups {
            if let Some(reason) = refused {
                self.end(group_id, *reason);
                continue;
            }
            let Some(whisper) = self.groups.get(&group_id) else { continue };
            let unwilling: Vec<Device> = whisper
                .seats
                .keys()
                .filter(|device| !answers.accepts.contains(&(group_id, device.user)))
                .copied()
                .collect();
            for device in unwilling {
                self.unseat(group_id, device, true);
            }
            self.refresh(group_id, now);
            self.invite(group_id, answers);
        }
    }

    /// Does whatever is due. Runs once a second.
    pub fn tick(&mut self, now: Instant) {
        self.refresh_all(now);
    }

    /// Asks everyone to listen who is chosen, there, and willing.
    fn invite(&mut self, group_id: Uuid, answers: &Answers) {
        let Some(whisper) = self.groups.get(&group_id) else { return };
        let Some(call) = self.calls.get(&whisper.channel_id) else { return };
        let (channel_id, speaker) = (whisper.channel_id, whisper.speaker);
        let members = whisper.group.members();
        let mut wanted: Vec<(Device, u64)> = call
            .iter()
            .filter(|(device, place)| {
                place.member
                    && device.user != speaker.user
                    && whisper.to.contains(device.user)
                    && answers.accepts.contains(&(group_id, device.user))
                    && self.strikes.get(&(speaker, **device)).is_none_or(|n| *n < STRIKES)
                    && !whisper.seats.contains_key(device)
                    // It has to be out before it can come back in.
                    && !members.contains(device)
            })
            .filter_map(|(device, place)| Some((*device, place.line?)))
            .collect();
        wanted.sort_unstable();
        for (device, line) in wanted {
            let heard = self.groups.values().filter(|w| w.seats.contains_key(&device)).count();
            if heard >= GROUPS_HEARD {
                continue;
            }
            let server_key = self.server.public().to_vec().into();
            let Some(whisper) = self.groups.get_mut(&group_id) else { return };
            if whisper.seats.len() + 1 >= DEVICES {
                return;
            }
            let seat = Seat { line: Some(line), lost: None, step: Step::Invited };
            whisper.seats.insert(device, seat);
            let speaker = speaker.to_string();
            let invite = WhisperSay::WhisperInvite { channel_id, speaker, server_key };
            self.outbox.push((line, group_id, invite));
        }
    }

    fn refresh_all(&mut self, now: Instant) {
        for group_id in self.groups.keys().copied().collect::<Vec<_>>() {
            self.refresh(group_id, now);
        }
    }

    /// Takes out whoever is not in the call any more, or not chosen, and asks the speaker
    /// for the changes that are needed.
    fn refresh(&mut self, group_id: Uuid, now: Instant) {
        let Some(whisper) = self.groups.get(&group_id) else { return };
        let out = self.calls_of(whisper.speaker).is_empty();
        let out = out.then(|| whisper.out_of_calls.unwrap_or(now));
        if out.is_some_and(|since| now >= since + MOVING) {
            return self.end(group_id, WhisperEnd::NotInCall);
        }
        let is_late = |lost: Option<Instant>| lost.is_some_and(|lost| now >= lost + LOST);
        if is_late(whisper.lost) {
            return self.end(group_id, WhisperEnd::Over);
        }
        let gone = |(device, seat): &(&Device, &Seat)| {
            !self.is_in_call(**device, whisper.channel_id)
                || !whisper.to.contains(device.user)
                || is_late(seat.lost)
        };
        let gone: Vec<Device> = whisper.seats.iter().filter(gone).map(|(d, _)| *d).collect();
        for device in gone {
            self.unseat(group_id, device, true);
        }

        let server = Arc::clone(&self.server);
        let Some(whisper) = self.groups.get_mut(&group_id) else { return };
        whisper.out_of_calls = out;
        let before = whisper.proposals();
        let members = whisper.group.members();
        let mut failed = false;
        for member in members {
            if !whisper.has_part(member) {
                failed |= whisper.group.propose_remove(&server, member).is_err();
            }
        }
        for joining in whisper.group.joining() {
            // Without a seat it is not wanted any more.
            if !whisper.seats.contains_key(&joining) {
                failed |= whisper.group.propose_remove(&server, joining).is_err();
            }
        }
        // As in a call, nobody new is added to a list that is already out.
        let gathered = whisper.let_in.is_none_or(|last| now >= last + GATHER);
        let removing = whisper.group.proposals().next().is_some();
        let mut unusable = Vec::new();
        if before.is_empty() && (gathered || removing) {
            for (&device, seat) in &whisper.seats {
                let Step::LetIn(package) = &seat.step else { continue };
                match whisper.group.propose_add(&server, device, &package.0) {
                    Ok(()) => {}
                    Err(Refusal::Full) => break,
                    Err(_) => unusable.push(device),
                }
            }
        }
        for device in unusable {
            // It clashes with a device that came in between.
            whisper.seats.remove(&device);
            *self.strikes.entry((whisper.speaker, device)).or_default() += 1;
        }
        whisper.keys_due |= now >= whisper.keys_since + NEW_KEYS;
        let list = whisper.proposals();
        let due = whisper.keys_due || !list.is_empty();
        let news = list != before || (due && whisper.waiting.is_none());
        whisper.waiting = if due { whisper.waiting.or(Some(now)) } else { None };
        // Without a connection or a call the speaker sends no whisper, and has some time to
        // be back.
        if whisper.line.is_none() || out.is_some() {
            whisper.waiting = whisper.waiting.map(|_| now);
        }
        let stuck = whisper.waiting.is_some_and(|since| now >= since + PATIENCE);
        if failed {
            self.end(group_id, WhisperEnd::Over);
        } else if stuck {
            self.end(group_id, WhisperEnd::TimedOut);
        } else if news && let Some(line) = whisper.line {
            self.outbox.push((line, group_id, whisper.say_proposals()));
        }
    }

    /// Takes away a listener's seat. If it was in the group, `refresh` has it removed.
    fn unseat(&mut self, group_id: Uuid, device: Device, tell: bool) {
        let Some(whisper) = self.groups.get_mut(&group_id) else { return };
        let Some(seat) = whisper.seats.remove(&device) else { return };
        if let (true, Some(line)) = (tell, seat.line) {
            let over = WhisperSay::WhisperEnded { reason: WhisperEnd::Over };
            self.outbox.push((line, group_id, over));
        }
        if let (Step::Offered(..), Some(line)) = (seat.step, whisper.line) {
            let ended = WhisperSay::WhisperOfferEnded { device: device.to_string() };
            self.outbox.push((line, group_id, ended));
        }
    }

    /// Ends a group. Listeners never hear why.
    fn end(&mut self, group_id: Uuid, reason: WhisperEnd) {
        let line = self.groups.get(&group_id).and_then(|whisper| whisper.line);
        if let Some(line) = line {
            self.outbox.push((line, group_id, WhisperSay::WhisperEnded { reason }));
        }
        self.end_quietly(group_id);
    }

    /// The same, without telling the speaker.
    fn end_quietly(&mut self, group_id: Uuid) {
        let Some(whisper) = self.groups.remove(&group_id) else { return };
        for line in whisper.seats.values().filter_map(|seat| seat.line) {
            let over = WhisperSay::WhisperEnded { reason: WhisperEnd::Over };
            self.outbox.push((line, group_id, over));
        }
    }

    // Small things.

    /// The speaker chose these people anew, so what went wrong before does not count.
    fn forgive(&mut self, speaker: Device, to: &To) {
        self.strikes.retain(|(by, listener), _| *by != speaker || !to.contains(listener.user));
    }

    fn seats_where(&self, wanted: impl Fn(&Device, &Seat) -> bool) -> Vec<(Uuid, Device)> {
        let mut found = Vec::new();
        for (id, whisper) in &self.groups {
            let seats = whisper.seats.iter().filter(|(device, seat)| wanted(device, seat));
            found.extend(seats.map(|(device, _)| (*id, *device)));
        }
        found
    }

    /// The group, if this connection speaks for its speaker.
    fn spoken(&mut self, line: u64, device: Device, id: Uuid) -> Result<&mut Whisper, Code> {
        let whisper = self.groups.get_mut(&id).ok_or(Code::Stale)?;
        if whisper.speaker == device && whisper.line == Some(line) {
            Ok(whisper)
        } else {
            Err(Code::Stale)
        }
    }

    /// The group, if this connection speaks for a device that listens or is asked to.
    fn heard(&mut self, line: u64, device: Device, id: Uuid) -> Result<&mut Whisper, Code> {
        let whisper = self.groups.get_mut(&id).ok_or(Code::Stale)?;
        if whisper.seats.get(&device).is_some_and(|seat| seat.line == Some(line)) {
            Ok(whisper)
        } else {
            Err(Code::Stale)
        }
    }
}

fn check_size(to: &To) -> Result<(), Code> {
    match to {
        To::People(people) if people.len() > DEVICES => Err(Code::Invalid),
        _ => Ok(()),
    }
}

#[cfg(test)]
mod tests;
