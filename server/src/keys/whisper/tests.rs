//! Whole whispers, with real MLS clients that follow `docs/call-key-messages.md`, and a
//! clock that the test moves.

use std::time::Duration;

use openmls::prelude::{OpenMlsProvider, ProtocolVersion};
use openmls_rust_crypto::OpenMlsRustCrypto;

use super::{super::group::clients::App, *};

struct World {
    server: Arc<ServerKey>,
    whispers: Whispers,
    now: Instant,
    calls: HashMap<Uuid, HashMap<Device, Place>>,
    /// What each device knows of each group.
    apps: HashMap<(Device, Uuid), App>,
    lines: HashMap<Device, u64>,
    heard: Vec<(Device, Uuid, WhisperSay)>,
    unwilling: HashSet<Uuid>,
    refused: HashMap<Uuid, WhisperEnd>,
    next_line: u64,
    /// The app starts groups by itself.
    again: bool,
    /// The names of the key packages that are on offer.
    offered: HashMap<(Device, Uuid), Bytes>,
}

fn someone() -> Device {
    Device { user: Uuid::now_v7(), session: Uuid::now_v7() }
}

impl World {
    fn new() -> Self {
        let server = Arc::new(ServerKey::new(rand::random()));
        Self {
            whispers: Whispers::new(Arc::clone(&server)),
            server,
            now: Instant::now(),
            calls: HashMap::new(),
            apps: HashMap::new(),
            lines: HashMap::new(),
            heard: Vec::new(),
            unwilling: HashSet::new(),
            refused: HashMap::new(),
            next_line: 0,
            again: false,
            offered: HashMap::new(),
        }
    }

    /// Some people who are in the call of a channel.
    fn call(&mut self, channel: Uuid, people: usize) -> Vec<Device> {
        (0..people).map(|_| self.enter(channel, someone())).collect()
    }

    fn enter(&mut self, channel: Uuid, device: Device) -> Device {
        self.next_line += 1;
        let line = *self.lines.entry(device).or_insert(self.next_line);
        let place = Place { line: Some(line), member: true, guest: false };
        self.calls.entry(channel).or_default().insert(device, place);
        self.set_call(channel);
        device
    }

    fn exit(&mut self, channel: Uuid, device: Device) {
        self.calls.get_mut(&channel).unwrap().remove(&device);
        self.set_call(channel);
    }

    fn set_call(&mut self, channel: Uuid) {
        self.whispers.set_call(channel, self.calls[&channel].clone(), self.now);
        self.deliver();
    }

    fn deliver(&mut self) {
        for (line, group, say) in self.whispers.take_outbox() {
            if let Some((device, _)) = self.lines.iter().find(|(_, own)| **own == line) {
                self.heard.push((*device, group, say));
            }
        }
    }

    /// What this device was sent since the last look.
    fn hear(&mut self, device: Device) -> Vec<WhisperSay> {
        let (own, others) = self.heard.drain(..).partition(|(to, ..)| *to == device);
        self.heard = others;
        let own: Vec<(Device, Uuid, WhisperSay)> = own;
        own.into_iter().map(|(_, _, say)| say).collect()
    }

    /// The server looks up what people may do, as it does each second.
    fn check(&mut self) {
        self.whispers.tick(self.now);
        let mut answers = Answers::default();
        for question in self.whispers.questions(None) {
            let refused = self.refused.get(&question.speaker.user).copied();
            answers.groups.insert(question.group_id, refused);
            let willing = question.people.iter().filter(|p| !self.unwilling.contains(p));
            answers.accepts.extend(willing.map(|p| (*p, question.speaker.user)));
        }
        self.whispers.apply(&answers, self.now);
        self.deliver();
    }

    fn wait(&mut self, seconds: u64) {
        for _ in 0..seconds {
            self.now += Duration::from_secs(1);
            self.check();
        }
    }

    fn try_start(&mut self, speaker: Device, channel: Uuid, to: To) -> Result<Uuid, Code> {
        let id = Uuid::new_v4();
        let mut app = App::new(&speaker.to_string());
        let info = app.create(id, self.server.call(id).settings().unwrap()).into();
        let line = self.lines[&speaker];
        self.whispers.start(line, speaker, id, (channel, to, self.again), &info, self.now)?;
        self.apps.insert((speaker, id), app);
        self.deliver();
        Ok(id)
    }

    fn start(&mut self, speaker: Device, channel: Uuid, to: To) -> Uuid {
        let id = self.try_start(speaker, channel, to).unwrap();
        assert_eq!(self.hear(speaker), [WhisperSay::WhisperStarted]);
        self.check();
        id
    }

    /// Everyone who was just invited accepts.
    fn accept_all(&mut self) -> Vec<Device> {
        let mut invited = Vec::new();
        self.heard.retain(|(device, group, say)| {
            let is_invite = matches!(say, WhisperSay::WhisperInvite { .. });
            if is_invite {
                invited.push((*device, *group));
            }
            !is_invite
        });
        for &(device, group) in &invited {
            let app = App::new(&device.to_string());
            let package: Bytes = app.package().into();
            self.offered.insert((device, group), reference(&package));
            self.apps.insert((device, group), app);
            self.whispers.accept(self.lines[&device], device, group, package).unwrap();
        }
        self.deliver();
        invited.into_iter().map(|(device, _)| device).collect()
    }

    fn let_in(&mut self, speaker: Device, group: Uuid, devices: &[Device]) {
        let names = devices.iter().filter_map(|d| self.offered.get(&(*d, group)).cloned());
        let names: Vec<Bytes> = names.collect();
        self.whispers.let_in(self.lines[&speaker], speaker, group, &names, self.now).unwrap();
        self.deliver();
    }

    /// The speaker makes the change that the server last asked for.
    fn commit(&mut self, speaker: Device, group: Uuid) {
        self.send_commit(speaker, group);
        let accepted = self.hear(speaker);
        let accepted = accepted.iter().filter(|s| matches!(s, WhisperSay::WhisperCommit { .. }));
        assert_eq!(accepted.count(), 1);
        self.app(speaker, group).use_own();
    }

    fn send_commit(&mut self, speaker: Device, group: Uuid) {
        let mut asked = None;
        for say in self.hear(speaker) {
            if let WhisperSay::WhisperProposals { epoch, proposals, commit_now } = say {
                asked = commit_now.then_some((epoch, proposals));
            }
        }
        let (epoch, proposals) = asked.expect("nothing to commit");
        let list: Vec<Vec<u8>> = proposals.iter().map(|p| p.0.to_vec()).collect();
        let app = self.app(speaker, group);
        app.take(&list);
        let (commit, welcome) = app.commit(None);
        let (commit, welcome) = (commit.into(), welcome.map(Into::into));
        let (line, now) = (self.lines[&speaker], self.now);
        self.whispers.commit(line, speaker, (group, epoch), commit, welcome, now).unwrap();
        self.deliver();
    }

    fn app(&mut self, device: Device, group: Uuid) -> &mut App {
        self.apps.get_mut(&(device, group)).unwrap()
    }

    /// Each listener uses the commits and welcomes that it was sent.
    fn follow(&mut self, group: Uuid) {
        for (device, about, say) in std::mem::take(&mut self.heard) {
            if about != group {
                continue;
            }
            match say {
                WhisperSay::WhisperCommit { commit, proposals, .. } => {
                    let list: Vec<Vec<u8>> = proposals.iter().map(|p| p.0.to_vec()).collect();
                    self.app(device, group).take(&list);
                    self.app(device, group).follow(&commit.0);
                }
                WhisperSay::WhisperWelcome { welcome, confirmation_tag, .. } => {
                    self.app(device, group).join(&welcome.0);
                    assert_eq!(confirmation_tag, self.app(device, group).tag().into());
                }
                _ => {}
            }
        }
    }

    /// A group that is up and running, with everyone in it who is chosen.
    fn whisper(&mut self, speaker: Device, channel: Uuid, to: To) -> Uuid {
        let group = self.start(speaker, channel, to);
        let devices = self.accept_all();
        self.let_in(speaker, group, &devices);
        self.commit(speaker, group);
        self.follow(group);
        group
    }

    fn assert_together(&mut self, group: Uuid, devices: &[Device]) {
        let tags: HashSet<Vec<u8>> = devices.iter().map(|d| self.app(*d, group).tag()).collect();
        assert_eq!(tags.len(), 1);
        let members: HashSet<Device> =
            self.whispers.groups[&group].group.members().into_iter().collect();
        assert_eq!(members, devices.iter().copied().collect());
    }

    fn reject(&mut self, device: Device, group: Uuid, epoch: u64, what: What) {
        let (line, now) = (self.lines[&device], self.now);
        self.whispers.rejected(line, device, (group, epoch), what, now).unwrap();
        self.deliver();
    }

    /// The device comes back on a new connection.
    fn reconnect(&mut self, channel: Uuid, device: Device) {
        self.whispers.disconnected(self.lines[&device], self.now);
        self.deliver();
        self.lines.remove(&device);
        self.enter(channel, device);
    }

    fn resume(&mut self, device: Device, group: Uuid) -> Vec<WhisperSay> {
        let app = self.app(device, group);
        let (epoch, tag) = (app.epoch(), app.tag().into());
        self.whispers.resume(self.lines[&device], device, (group, epoch), &tag, self.now);
        self.deliver();
        self.hear(device)
    }
}

fn people(devices: &[Device]) -> To {
    To::People(devices.iter().map(|device| device.user).collect())
}

/// As an app works it out.
fn reference(package: &Bytes) -> Bytes {
    let crypto = OpenMlsRustCrypto::default();
    let package = null9_call_keys::rules::read_key_package(&package.0).unwrap();
    let package = package.validate(crypto.crypto(), ProtocolVersion::Mls10).unwrap();
    package.hash_ref(crypto.crypto()).unwrap().as_slice().to_vec().into()
}

fn ended(reason: WhisperEnd) -> WhisperSay {
    WhisperSay::WhisperEnded { reason }
}

#[test]
fn only_those_whom_the_speaker_let_in_get_the_keys() {
    let mut world = World::new();
    let channel = Uuid::new_v4();
    let all = world.call(channel, 4);
    let [speaker, bob, cas, dee] = all[..] else { unreachable!() };
    let group = world.start(speaker, channel, people(&[bob, cas]));
    assert_eq!(world.hear(dee), []);
    assert_eq!(world.accept_all().len(), 2);
    let offers = world.hear(speaker);
    assert!(offers.iter().all(|say| matches!(say, WhisperSay::WhisperOffer { .. })));
    assert_eq!(offers.len(), 2);

    // Someone who was never on offer is ignored.
    world.let_in(speaker, group, &[bob, dee]);
    world.commit(speaker, group);
    world.follow(group);
    world.assert_together(group, &[speaker, bob]);

    // One who still waits for the speaker does not hold up a removal.
    world.exit(channel, bob);
    assert_eq!(world.hear(bob), [ended(WhisperEnd::Over)]);
    world.commit(speaker, group);
    world.assert_together(group, &[speaker]);
    assert_eq!((world.hear(bob), world.hear(cas)), (vec![], vec![]));
    world.wait(2);
    world.let_in(speaker, group, &[cas]);
    world.commit(speaker, group);
    world.follow(group);
    world.assert_together(group, &[speaker, cas]);
}

#[test]
fn everyone_means_newcomers_too_but_never_the_unwilling() {
    let mut world = World::new();
    let channel = Uuid::new_v4();
    let all = world.call(channel, 3);
    let [speaker, bob, cas] = all[..] else { unreachable!() };
    // Another device of the speaker is no listener.
    let own = world.enter(channel, Device { session: Uuid::now_v7(), ..speaker });
    world.unwilling.insert(cas.user);
    let group = world.whisper(speaker, channel, To::Everyone);
    world.assert_together(group, &[speaker, bob]);
    assert_eq!((world.hear(cas), world.hear(own)), (vec![], vec![]));

    let dee = world.enter(channel, someone());
    world.wait(3);
    assert_eq!(world.accept_all(), [dee]);
    world.let_in(speaker, group, &[dee]);
    world.commit(speaker, group);
    world.follow(group);
    world.assert_together(group, &[speaker, bob, dee]);

    // Someone who changes their mind goes at once, and can come back.
    world.unwilling = HashSet::from([bob.user]);
    world.check();
    assert_eq!(world.accept_all(), [cas]);
    world.commit(speaker, group);
    world.follow(group);
    world.assert_together(group, &[speaker, dee]);
    world.unwilling.clear();
    world.check();
    assert_eq!(world.accept_all(), [bob]);
}

#[test]
fn nobody_but_the_speaker_can_change_the_group() {
    let mut world = World::new();
    let channel = Uuid::new_v4();
    let all = world.call(channel, 3);
    let [speaker, bob, cas] = all[..] else { unreachable!() };
    let group = world.whisper(speaker, channel, To::Everyone);
    world.wait(3);
    world.exit(channel, cas);
    let (line, now) = (world.lines[&bob], world.now);
    // Both under his own name and as the speaker's words from his connection.
    world.app(bob, group).group.as_mut().unwrap();
    let (commit, _) = world.app(bob, group).commit(None);
    let commit: Bytes = commit.into();
    let about = (group, 1);
    for name in [bob, speaker] {
        let sent = world.whispers.commit(line, name, about, commit.clone(), None, now);
        assert_eq!(sent, Err(Code::Stale));
    }
    let own_line = world.lines[&speaker];
    let sent = world.whispers.commit(own_line, speaker, about, commit, None, now);
    assert_eq!(sent, Err(Code::Stale), "it lacks the removal");
    assert_eq!(world.whispers.choose(line, bob, group, To::Everyone, now).err(), Some(Code::Stale));
    world.commit(speaker, group);
    world.follow(group);
    world.assert_together(group, &[speaker, bob]);
    // Without anything to change, not even the speaker may.
    let (commit, _) = world.app(speaker, group).commit(None);
    let sent = world.whispers.commit(own_line, speaker, (group, 2), commit.into(), None, now);
    assert_eq!(sent, Err(Code::Stale));
}

#[test]
fn a_group_ends_with_the_speaker_and_only_the_speaker_hears_why() {
    for case in 0..3 {
        let mut world = World::new();
        let channel = Uuid::new_v4();
        let all = world.call(channel, 2);
        let [speaker, bob] = all[..] else { unreachable!() };
        world.whisper(speaker, channel, To::Everyone);
        let reason = match case {
            0 => {
                world.exit(channel, speaker);
                world.wait(9);
                assert_eq!(world.hear(bob), []);
                world.wait(1);
                WhisperEnd::NotInCall
            }
            1 => {
                world.refused.insert(speaker.user, WhisperEnd::Removed);
                world.check();
                WhisperEnd::Removed
            }
            _ => {
                world.exit(channel, bob);
                world.enter(channel, bob);
                // Never commits the removal.
                world.wait(10);
                WhisperEnd::TimedOut
            }
        };
        assert_eq!(world.hear(speaker).last(), Some(&ended(reason)));
        if case < 2 {
            assert_eq!(world.hear(bob), [ended(WhisperEnd::Over)]);
        }
        assert!(world.whispers.groups.is_empty());
    }
}

#[test]
fn what_does_not_work_is_tried_again_once() {
    let mut world = World::new();
    let channel = Uuid::new_v4();
    let all = world.call(channel, 2);
    let [speaker, bob] = all[..] else { unreachable!() };
    let group = world.start(speaker, channel, To::Everyone);
    for round in 0..2 {
        assert_eq!(world.accept_all(), [bob]);
        world.let_in(speaker, group, &[bob]);
        world.commit(speaker, group);
        let epoch = world.app(speaker, group).epoch();
        world.reject(bob, group, epoch, What::Welcome);
        world.commit(speaker, group);
        world.assert_together(group, &[speaker]);
        world.hear(bob);
        world.wait(3);
        assert_eq!(world.heard.len(), 1 - round, "{:?}", world.heard);
    }
    // Until the speaker chooses again.
    let line = world.lines[&speaker];
    world.whispers.choose(line, speaker, group, To::Everyone, world.now).unwrap();
    world.check();
    assert_eq!(world.accept_all(), [bob]);
}

#[test]
fn a_commit_that_fails_for_half_ends_the_group() {
    let mut world = World::new();
    let channel = Uuid::new_v4();
    let all = world.call(channel, 5);
    let speaker = all[0];
    let group = world.whisper(speaker, channel, To::Everyone);
    world.wait(3);
    world.exit(channel, all[4]);
    world.commit(speaker, group);
    world.heard.clear();
    // One of three has to go, and comes back.
    world.reject(all[1], group, 1, What::Commit);
    assert!(!world.whispers.groups[&group].has_part(all[1]));
    // Saying it twice counts once.
    let (line, now) = (world.lines[&all[1]], world.now);
    let again = world.whispers.rejected(line, all[1], (group, 1), What::Commit, now);
    assert_eq!(again, Err(Code::Stale));
    world.reject(all[2], group, 1, What::Commit);
    assert_eq!(world.hear(speaker).last(), Some(&ended(WhisperEnd::Rejected)));
    assert_eq!(world.hear(all[3]), [ended(WhisperEnd::Over)]);
}

#[test]
fn a_device_that_leaves_is_not_asked_again() {
    let mut world = World::new();
    let channel = Uuid::new_v4();
    let all = world.call(channel, 3);
    let [speaker, bob, cas] = all[..] else { unreachable!() };
    let group = world.whisper(speaker, channel, To::Everyone);
    let (line, now) = (world.lines[&bob], world.now);
    world.whispers.leave(line, bob, group, now).unwrap();
    world.deliver();
    world.commit(speaker, group);
    world.follow(group);
    world.wait(5);
    assert_eq!(world.hear(bob), []);
    world.assert_together(group, &[speaker, cas]);

    let line = world.lines[&speaker];
    world.whispers.leave(line, speaker, group, world.now).unwrap();
    world.deliver();
    assert_eq!((world.hear(cas), world.hear(speaker)), (vec![ended(WhisperEnd::Over)], vec![]));
}

#[test]
fn both_sides_can_come_back_after_a_lost_connection() {
    let mut world = World::new();
    let channel = Uuid::new_v4();
    let all = world.call(channel, 4);
    let [speaker, bob, cas, dee] = all[..] else { unreachable!() };
    let group = world.whisper(speaker, channel, To::Everyone);
    world.wait(3);

    // The speaker does not hear that a commit was accepted, and Bob misses it.
    world.whispers.disconnected(world.lines[&bob], world.now);
    world.exit(channel, dee);
    world.send_commit(speaker, group);
    world.hear(speaker);
    world.follow(group);
    world.reconnect(channel, speaker);
    world.exit(channel, cas);
    let says = world.resume(speaker, group);
    assert!(
        matches!(
            says[..],
            [
                WhisperSay::WhisperResumed { epoch: 2 },
                WhisperSay::WhisperCommit { epoch: 1, .. },
                WhisperSay::WhisperProposals { epoch: 2, commit_now: true, .. },
            ]
        ),
        "{says:?}"
    );
    world.app(speaker, group).use_own();
    world.reconnect(channel, bob);
    let says = world.resume(bob, group);
    let [
        WhisperSay::WhisperResumed { epoch: 2 },
        WhisperSay::WhisperCommit { commit, proposals, .. },
    ] = &says[..]
    else {
        panic!("{says:?}");
    };
    let list: Vec<Vec<u8>> = proposals.iter().map(|p| p.0.to_vec()).collect();
    world.app(bob, group).take(&list);
    world.app(bob, group).follow(&commit.0);
    let tag = world.app(speaker, group).tag();
    assert_eq!(world.app(bob, group).tag(), tag);

    // After more than one, he has to be invited again.
    world.whispers.disconnected(world.lines[&bob], world.now);
    let says = world.whispers.groups[&group].say_proposals();
    world.heard.push((speaker, group, says));
    world.commit(speaker, group);
    for _ in 0..2 {
        let cas = world.enter(channel, cas);
        world.wait(3);
        world.accept_all();
        world.let_in(speaker, group, &[cas]);
        world.commit(speaker, group);
        world.exit(channel, cas);
        world.commit(speaker, group);
    }
    world.reconnect(channel, bob);
    assert_eq!(world.resume(bob, group), [ended(WhisperEnd::Over)]);
    world.commit(speaker, group);
    world.wait(3);
    assert_eq!(world.accept_all(), [bob]);

    // A stranger learns nothing, and a speaker who stays away ends it.
    let eve = world.enter(channel, someone());
    let tag: Bytes = world.app(speaker, group).tag().into();
    world.whispers.resume(world.lines[&eve], eve, (group, 1), &tag, world.now);
    world.deliver();
    assert_eq!(world.hear(eve).last(), Some(&ended(WhisperEnd::Over)));
    world.whispers.disconnected(world.lines[&speaker], world.now);
    world.wait(29);
    assert!(!world.whispers.groups.is_empty());
    world.wait(1);
    assert!(world.whispers.groups.is_empty());
}

#[test]
fn listeners_stay_while_their_call_starts_over() {
    let mut world = World::new();
    let channel = Uuid::new_v4();
    let all = world.call(channel, 2);
    let group = world.whisper(all[0], channel, To::Everyone);
    for place in world.calls.get_mut(&channel).unwrap().values_mut() {
        place.member = false;
    }
    world.set_call(channel);
    world.wait(5);
    world.assert_together(group, &all);
    assert_eq!(world.hear(all[1]), []);
}

#[test]
fn keys_change_every_hour() {
    let mut world = World::new();
    let channel = Uuid::new_v4();
    let all = world.call(channel, 2);
    let group = world.whisper(all[0], channel, To::Everyone);
    world.now += Duration::from_secs(60 * 60);
    world.check();
    let empty = WhisperSay::WhisperProposals { epoch: 1, proposals: vec![], commit_now: true };
    assert_eq!(world.heard, [(all[0], group, empty)]);
    world.commit(all[0], group);
    world.follow(group);
    world.assert_together(group, &all);
    assert_eq!(world.app(all[1], group).epoch(), 2);
}

#[test]
fn there_are_limits() {
    let mut world = World::new();
    let own = Uuid::new_v4();
    let speaker = world.call(own, 1)[0];
    let nobody = || To::People(HashSet::new());
    for _ in 0..CHANNELS {
        world.start(speaker, Uuid::new_v4(), nobody());
    }
    assert_eq!(world.try_start(speaker, Uuid::new_v4(), nobody()), Err(Code::Full));
    for _ in CHANNELS..GROUPS {
        world.start(speaker, own, nobody());
    }
    assert_eq!(world.try_start(speaker, own, nobody()), Err(Code::Full));
    let many = To::People((0..=DEVICES).map(|_| Uuid::new_v4()).collect());
    let other = world.enter(own, someone());
    assert_eq!(world.try_start(other, own, many), Err(Code::Invalid));

    // An id that is in use, also by someone else.
    let id = *world.whispers.groups.keys().next().unwrap();
    let info =
        App::new(&other.to_string()).create(id, world.server.call(id).settings().unwrap()).into();
    let (line, now) = (world.lines[&other], world.now);
    let again = world.whispers.start(line, other, id, (own, nobody(), false), &info, now);
    assert_eq!(again, Err(Code::Invalid));

    // Nobody can fill up someone's life with invites, or a group with devices.
    let busy = Uuid::new_v4();
    let target = world.call(busy, 1)[0];
    for _ in 0..GROUPS_HEARD + 1 {
        let speaker = world.enter(busy, someone());
        world.start(speaker, busy, people(&[target]));
    }
    assert_eq!(world.hear(target).len(), GROUPS_HEARD);
    let crowded = Uuid::new_v4();
    let speaker = world.call(crowded, DEVICES + 1)[0];
    let group = world.start(speaker, crowded, To::Everyone);
    assert_eq!(world.whispers.groups[&group].seats.len(), DEVICES - 1);
}

#[test]
fn a_full_group_works() {
    let mut world = World::new();
    let channel = Uuid::new_v4();
    let all = world.call(channel, DEVICES);
    let group = world.whisper(all[0], channel, To::Everyone);
    world.assert_together(group, &all);
}

#[test]
fn strikes_count_on_in_a_group_that_the_app_starts_by_itself() {
    let mut world = World::new();
    let channel = Uuid::new_v4();
    let all = world.call(channel, 3);
    let [speaker, bob, cas] = all[..] else { unreachable!() };
    for round in 0..2 {
        let group = world.whisper(speaker, channel, people(&[bob]));
        world.now += NEW_KEYS;
        world.check();
        world.commit(speaker, group);
        world.reject(bob, group, 1, What::Commit);
        assert_eq!(world.hear(speaker), [ended(WhisperEnd::Rejected)], "{round}");
        world.again = true;
    }
    world.heard.clear();
    world.start(speaker, channel, To::Everyone);
    assert_eq!(world.accept_all(), [cas]);
    world.heard.clear();
    // The person chooses, so he gets another chance.
    world.again = false;
    world.start(speaker, channel, people(&[bob]));
    assert_eq!(world.accept_all(), [bob, bob]);
}

#[test]
fn letting_in_counts_for_one_key_package() {
    let mut world = World::new();
    let channel = Uuid::new_v4();
    let all = world.call(channel, 2);
    let [speaker, bob] = all[..] else { unreachable!() };
    let group = world.start(speaker, channel, To::Everyone);
    world.accept_all();
    let first = world.offered[&(bob, group)].clone();
    // He leaves the call and comes back, so there is a new offer.
    world.exit(channel, bob);
    world.enter(channel, bob);
    world.check();
    world.accept_all();
    let second = world.offered.insert((bob, group), first).unwrap();
    world.hear(speaker);
    world.let_in(speaker, group, &[bob]);
    assert_eq!(world.hear(speaker), []);
    world.offered.insert((bob, group), second);
    world.let_in(speaker, group, &[bob]);
    world.commit(speaker, group);
    world.follow(group);
    world.assert_together(group, &all);
    // Once he is out, it counts no more.
    world.exit(channel, bob);
    world.commit(speaker, group);
    world.enter(channel, bob);
    world.wait(3);
    world.let_in(speaker, group, &[bob]);
    assert_eq!(world.hear(speaker), []);
}

#[test]
fn a_speaker_can_move_to_another_channel() {
    let mut world = World::new();
    let (channel, other) = (Uuid::new_v4(), Uuid::new_v4());
    let all = world.call(channel, 2);
    let group = world.whisper(all[0], channel, To::Everyone);
    world.exit(channel, all[0]);
    world.wait(5);
    world.enter(other, all[0]);
    world.wait(20);
    world.assert_together(group, &all);
    assert_eq!((world.hear(all[0]), world.hear(all[1])), (vec![], vec![]));
}

#[test]
fn a_speaker_who_comes_back_always_gets_the_list() {
    let mut world = World::new();
    let channel = Uuid::new_v4();
    let all = world.call(channel, 2);
    let group = world.whisper(all[0], channel, To::Everyone);
    world.reconnect(channel, all[0]);
    let nothing = WhisperSay::WhisperProposals { epoch: 1, proposals: vec![], commit_now: false };
    assert_eq!(world.resume(all[0], group), [WhisperSay::WhisperResumed { epoch: 1 }, nothing]);
}
