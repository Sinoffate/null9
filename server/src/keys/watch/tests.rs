//! Whole shares, with real MLS clients that follow `docs/call-key-messages.md`, and a clock
//! that the test moves.

use std::time::Duration;

use openmls::prelude::{OpenMlsProvider, ProtocolVersion};
use openmls_rust_crypto::OpenMlsRustCrypto;

use super::{super::group::clients::App, *};

struct World {
    server: Arc<ServerKey>,
    watching: Watching,
    now: Instant,
    channel: Uuid,
    call: HashMap<Device, Place>,
    /// What each device knows of the newest group it was in.
    apps: HashMap<Device, App>,
    lines: HashMap<Device, u64>,
    heard: Vec<(u64, Uuid, WatchSay)>,
    /// Those who may not watch or share any more.
    refused: HashSet<Device>,
    limit: usize,
    next_line: u64,
}

fn someone() -> Device {
    Device { user: Uuid::now_v7(), session: Uuid::now_v7() }
}

impl World {
    /// Someone who shares, with nobody watching yet.
    fn new() -> (Self, Device, Uuid) {
        let server = Arc::new(ServerKey::new(rand::random()));
        let mut world = Self {
            watching: Watching::new(Arc::clone(&server)),
            server,
            now: Instant::now(),
            channel: Uuid::new_v4(),
            call: HashMap::new(),
            apps: HashMap::new(),
            lines: HashMap::new(),
            heard: Vec::new(),
            refused: HashSet::new(),
            limit: 25,
            next_line: 0,
        };
        let sharer = world.enter(someone());
        let group = world.start(sharer, []).unwrap();
        assert_eq!(world.hear(sharer), [WatchSay::WatchStarted]);
        (world, sharer, group)
    }

    fn line(&mut self, device: Device) -> u64 {
        self.next_line += 1;
        *self.lines.entry(device).or_insert(self.next_line)
    }

    fn enter(&mut self, device: Device) -> Device {
        let line = Some(self.line(device));
        self.call.insert(device, Place { line, member: true, guest: false });
        self.set_call();
        device
    }

    fn exit(&mut self, device: Device) {
        self.call.remove(&device);
        self.set_call();
    }

    fn set_call(&mut self) {
        self.watching.set_call(self.channel, self.call.clone(), self.now);
        self.deliver();
    }

    fn deliver(&mut self) {
        self.heard.extend(self.watching.take_outbox());
    }

    /// What this device was sent since the last look.
    fn hear(&mut self, device: Device) -> Vec<WatchSay> {
        let line = self.lines.get(&device).copied();
        let (own, others) = self.heard.drain(..).partition(|(to, ..)| Some(*to) == line);
        self.heard = others;
        let own: Vec<(u64, Uuid, WatchSay)> = own;
        own.into_iter().map(|(_, _, say)| say).collect()
    }

    /// The server looks up what people may do, as it does each second.
    fn check(&mut self) {
        self.watching.tick(self.now);
        for question in self.watching.questions() {
            let answer = Answer { limit: self.limit, refused: self.refused.clone() };
            self.watching.apply(question.group_id, Some(&answer), self.now);
        }
        self.deliver();
    }

    fn wait(&mut self, seconds: u64) {
        for _ in 0..seconds {
            self.now += Duration::from_secs(1);
            self.check();
        }
    }

    fn start<const N: usize>(&mut self, sharer: Device, without: [Uuid; N]) -> Result<Uuid, Code> {
        self.start_any(sharer, without, None)
    }

    /// Without being in the call, if it is a stream.
    fn start_any<const N: usize>(
        &mut self,
        sharer: Device,
        without: [Uuid; N],
        stream: Option<Uuid>,
    ) -> Result<Uuid, Code> {
        self.start_kind(sharer, without, stream, false)
    }

    fn start_terminal(&mut self, sharer: Device) -> Result<Uuid, Code> {
        self.start_kind(sharer, [], None, true)
    }

    fn start_kind<const N: usize>(
        &mut self,
        sharer: Device,
        without: [Uuid; N],
        stream: Option<Uuid>,
        is_terminal: bool,
    ) -> Result<Uuid, Code> {
        let id = Uuid::new_v4();
        let mut app = App::new(&sharer.to_string());
        let info = app.create(id, self.server.call(id).settings().unwrap()).into();
        let line = self.line(sharer);
        let (stream_id, outside) = (stream, stream.is_some());
        let (group_id, room, taken_out) = (id, Room::Channel(self.channel), without.into());
        let info = &info;
        let new = Start { group_id, room, info, taken_out, stream_id, outside, is_terminal };
        self.watching.start(line, sharer, new, self.now)?;
        self.apps.insert(sharer, app);
        self.deliver();
        Ok(id)
    }

    fn ask(&mut self, device: Device, group: Uuid) -> Bytes {
        self.try_ask(device, group).unwrap()
    }

    fn try_ask(&mut self, device: Device, group: Uuid) -> Result<Bytes, Code> {
        let app = App::new(&device.to_string());
        let package: Bytes = app.package().into();
        let name = reference(&package);
        self.apps.insert(device, app);
        let line = self.line(device);
        let package = (package, Formats::default(), true);
        self.watching.ask(line, device, group, package, self.limit, self.now)?;
        self.deliver();
        Ok(name)
    }

    fn let_in(&mut self, sharer: Device, group: Uuid, names: &[Bytes]) {
        self.watching.let_in(self.lines[&sharer], sharer, group, names, self.now).unwrap();
        self.deliver();
    }

    /// Someone asks, and the sharer's app says yes.
    fn admit(&mut self, sharer: Device, group: Uuid, device: Device) {
        let name = self.ask(device, group);
        self.let_in(sharer, group, &[name]);
    }

    /// The sharer makes the change that the server last asked for. True if someone who may
    /// not watch any more is out with it.
    fn commit(&mut self, sharer: Device, group: Uuid) -> bool {
        let mut asked = None;
        for say in self.hear(sharer) {
            if let WatchSay::WatchProposals { epoch, proposals, commit_now, taken_out } = say {
                asked = commit_now.then_some((epoch, proposals, taken_out));
            }
        }
        let (epoch, proposals, taken_out) = asked.expect("nothing to commit");
        let list: Vec<Vec<u8>> = proposals.iter().map(|p| p.0.to_vec()).collect();
        let app = self.apps.get_mut(&sharer).unwrap();
        app.take(&list);
        let (commit, welcome) = app.commit(None);
        let (commit, welcome) = (commit.into(), welcome.map(Into::into));
        let (line, now) = (self.lines[&sharer], self.now);
        self.watching.commit(line, sharer, (group, epoch), commit, welcome, now).unwrap();
        self.apps.get_mut(&sharer).unwrap().use_own();
        self.deliver();
        taken_out
    }

    /// Each of them uses the commits and welcomes that it was sent, and gives back the rest.
    fn follow(&mut self, device: Device) -> Vec<WatchSay> {
        let mut rest = Vec::new();
        for say in self.hear(device) {
            let app = self.apps.get_mut(&device).unwrap();
            match say {
                WatchSay::WatchCommit { commit, proposals, .. } => {
                    app.take(&proposals.iter().map(|p| p.0.to_vec()).collect::<Vec<_>>());
                    app.follow(&commit.0);
                }
                WatchSay::WatchWelcome { welcome, confirmation_tag, .. } => {
                    app.join(&welcome.0);
                    assert_eq!(confirmation_tag, app.tag().into());
                }
                other => rest.push(other),
            }
        }
        rest
    }

    /// Lets in all of these, together.
    fn watch(&mut self, sharer: Device, group: Uuid, devices: &[Device]) {
        for &device in devices {
            self.admit(sharer, group, device);
        }
        if self.members(group).len() < devices.len() + 1 {
            self.commit(sharer, group);
        }
        self.wait(2);
        if self.members(group).len() < devices.len() + 1 {
            self.commit(sharer, group);
        }
        for &device in devices {
            self.follow(device);
        }
        self.hear(sharer);
        self.wait(2);
    }

    fn members(&self, group: Uuid) -> HashSet<Device> {
        self.watching.groups[&group].group.members().into_iter().collect()
    }

    fn ready(&mut self, device: Device, group: Uuid) {
        let epoch = self.apps[&device].epoch();
        self.watching.ready(self.lines[&device], device, (group, epoch)).unwrap();
        self.deliver();
    }

    fn drop_line(&mut self, device: Device) {
        let line = self.lines.remove(&device).unwrap();
        self.watching.disconnected(line, self.now);
        self.deliver();
    }

    fn resume(&mut self, device: Device, group: Uuid) -> Vec<WatchSay> {
        let (epoch, tag) = (self.apps[&device].epoch(), self.apps[&device].tag().into());
        let line = self.line(device);
        self.watching.resume(line, device, (group, epoch), &tag, self.now);
        self.deliver();
        self.hear(device)
    }
}

/// As an app works it out.
fn reference(package: &Bytes) -> Bytes {
    let crypto = OpenMlsRustCrypto::default();
    let package = null9_call_keys::rules::read_key_package(&package.0).unwrap();
    let package = package.validate(crypto.crypto(), ProtocolVersion::Mls10).unwrap();
    package.hash_ref(crypto.crypto()).unwrap().as_slice().to_vec().into()
}

fn ended(reason: WatchEnd) -> WatchSay {
    WatchSay::WatchEnded { reason }
}

fn offers(heard: &[(u64, Uuid, WatchSay)]) -> bool {
    heard.iter().any(|(_, _, say)| matches!(say, WatchSay::WatchOffer { .. }))
}

fn everyone_ready(epoch: u64) -> WatchSay {
    WatchSay::WatchEveryoneReady { epoch }
}

fn set<const N: usize>(devices: [Device; N]) -> HashSet<Device> {
    devices.into()
}

#[test]
fn someone_outside_the_call_watches_once_the_sharer_lets_them_in() {
    let (mut world, sharer, group) = World::new();
    let bob = someone();
    let name = world.ask(bob, group);
    let offers = world.hear(sharer);
    let [WatchSay::WatchOffer { device, .. }] = &offers[..] else { panic!("{offers:?}") };
    assert_eq!(*device, bob.to_string());
    assert!(!world.watching.is_viewer(bob, world.channel));
    // A key package that was never on offer is ignored.
    world.let_in(sharer, group, &[vec![1, 2, 3].into()]);
    assert_eq!(world.hear(sharer), []);

    world.let_in(sharer, group, &[name]);
    assert!(!world.commit(sharer, group));
    let welcome = world.heard.iter().find_map(|(_, _, say)| match say {
        WatchSay::WatchWelcome { sharer, server_key, .. } => Some((sharer, server_key)),
        _ => None,
    });
    let key: Bytes = world.server.public().to_vec().into();
    assert_eq!(welcome, Some((&sharer.to_string(), &key)));
    world.follow(bob);
    assert_eq!(world.members(group), set([sharer, bob]));
    assert_eq!(world.apps[&bob].tag(), world.apps[&sharer].tag());
    assert!(world.watching.is_viewer(bob, world.channel));
    assert!(!world.watching.is_viewer(bob, Uuid::new_v4()));
    assert!(!world.watching.is_viewer(sharer, world.channel));
}

#[test]
fn a_new_key_is_used_when_the_earlier_viewers_have_it() {
    let (mut world, sharer, group) = World::new();
    let [bob, cas, dee] = [someone(), someone(), someone()];
    world.admit(sharer, group, bob);
    world.commit(sharer, group);
    // Nobody watched before.
    assert_eq!(world.hear(sharer).last(), Some(&everyone_ready(1)));
    world.follow(bob);
    world.watching.sending(world.lines[&sharer], sharer, (group, 1)).unwrap();
    world.deliver();
    assert_eq!(world.hear(bob), [WatchSay::WatchSending { epoch: 1 }]);

    world.wait(2);
    world.admit(sharer, group, cas);
    world.commit(sharer, group);
    world.follow(cas);
    // The new one can't make the others wait, and doesn't count.
    world.ready(cas, group);
    assert!(!world.hear(sharer).contains(&everyone_ready(2)));
    world.follow(bob);
    world.ready(bob, group);
    assert_eq!(world.hear(sharer), [everyone_ready(2)]);
    world.ready(bob, group);
    assert_eq!(world.hear(sharer), []);
    let sent = world.watching.sending(world.lines[&sharer], sharer, (group, 3));
    assert_eq!(sent, Err(Code::Stale));
    world.watching.sending(world.lines[&sharer], sharer, (group, 2)).unwrap();
    world.deliver();
    // Only the one who still waits for the picture has to know.
    assert_eq!(world.hear(cas), [WatchSay::WatchSending { epoch: 2 }]);
    assert_eq!(world.hear(bob), []);

    // Someone who goes is not waited for.
    world.wait(2);
    world.admit(sharer, group, dee);
    world.commit(sharer, group);
    world.follow(bob);
    world.ready(bob, group);
    world.hear(sharer);
    world.watching.leave(world.lines[&cas], cas, group, world.now).unwrap();
    world.deliver();
    assert_eq!(world.hear(sharer), [everyone_ready(3)]);
}

#[test]
fn coming_and_going_is_gathered_but_a_removal_is_not() {
    let (mut world, sharer, group) = World::new();
    let [bob, cas, dee, eve] = [someone(), someone(), someone(), someone()];
    world.watch(sharer, group, &[bob, cas, dee]);
    world.hear(sharer);
    world.admit(sharer, group, eve);
    world.commit(sharer, group);
    world.follow(eve);
    world.hear(sharer);
    // Just after a commit.
    world.watching.leave(world.lines[&bob], bob, group, world.now).unwrap();
    world.deliver();
    assert_eq!(world.hear(sharer), []);
    assert!(!world.watching.is_viewer(bob, world.channel));
    world.wait(1);
    assert_eq!(world.hear(sharer), []);

    // This one goes at once, and takes along whoever waits.
    world.refused = set([cas]);
    world.check();
    assert_eq!(world.hear(cas).last(), Some(&ended(WatchEnd::Removed)));
    assert!(world.commit(sharer, group));
    assert_eq!(world.members(group), set([sharer, dee, eve]));

    // Leaving by oneself is no removal.
    world.hear(sharer);
    world.watching.leave(world.lines[&dee], dee, group, world.now).unwrap();
    world.wait(2);
    assert!(!world.commit(sharer, group));
    assert_eq!(world.members(group), set([sharer, eve]));
}

#[test]
fn a_removal_joins_a_list_that_is_already_out() {
    let (mut world, sharer, group) = World::new();
    let [bob, cas] = [someone(), someone()];
    world.watch(sharer, group, &[bob, cas]);
    world.watching.leave(world.lines[&bob], bob, group, world.now).unwrap();
    world.deliver();
    let before = world.hear(sharer);
    assert!(matches!(before[..], [.., WatchSay::WatchProposals { taken_out: false, .. }]));
    // The one who left by himself is thrown out as well, so now it is urgent.
    world.refused = set([bob]);
    world.watching.take_out(world.lines[&sharer], sharer, group, bob.user, world.now).unwrap();
    world.deliver();
    let after = world.hear(sharer);
    assert!(matches!(after[..], [WatchSay::WatchProposals { taken_out: true, .. }]), "{after:?}");
    world.watching.take_out(world.lines[&sharer], sharer, group, cas.user, world.now).unwrap();
    world.deliver();
    assert!(world.commit(sharer, group));
    assert_eq!(world.members(group), set([sharer]));
}

#[test]
fn whom_the_sharer_takes_out_stays_out_with_every_device() {
    let (mut world, sharer, group) = World::new();
    let (bob, cas) = (someone(), someone());
    let phone = Device { session: Uuid::now_v7(), ..bob };
    world.watch(sharer, group, &[bob, phone, cas]);
    let line = world.lines[&cas];
    let sent = world.watching.take_out(line, cas, group, bob.user, world.now);
    assert_eq!(sent, Err(Code::Stale), "only the sharer may");
    world.watching.take_out(world.lines[&sharer], sharer, group, bob.user, world.now).unwrap();
    world.deliver();
    for device in [bob, phone] {
        assert_eq!(world.hear(device), [ended(WatchEnd::TakenOut)]);
        assert!(!world.watching.is_viewer(device, world.channel));
    }
    assert!(world.commit(sharer, group));
    assert_eq!(world.members(group), set([sharer, cas]));
    world.hear(sharer);
    world.ask(bob, group);
    assert_eq!(world.hear(bob), [ended(WatchEnd::TakenOut)]);

    // Also from a new group for the same share.
    let group = world.start(sharer, [bob.user]).unwrap();
    assert_eq!(world.follow(cas), [ended(WatchEnd::Gone)]);
    world.ask(phone, group);
    assert_eq!(world.hear(phone), [ended(WatchEnd::TakenOut)]);
    assert_eq!(world.hear(sharer), [WatchSay::WatchStarted]);
}

#[test]
fn the_limit_is_for_those_outside_the_call() {
    let (mut world, sharer, group) = World::new();
    world.limit = 1;
    let [bob, cas] = [someone(), someone()];
    let [inside, other] = [world.enter(someone()), world.enter(someone())];
    world.watch(sharer, group, &[bob, inside, other]);
    world.ask(cas, group);
    assert_eq!(world.hear(cas), [ended(WatchEnd::Full)]);

    // Someone who leaves the call needs a free place, and takes nobody else's.
    world.exit(inside);
    assert_eq!(world.follow(inside), [ended(WatchEnd::Full)]);
    world.commit(sharer, group);
    assert_eq!(world.members(group), set([sharer, bob, other]));
    // Someone who joins the call frees theirs, and stays in the group.
    world.enter(bob);
    world.wait(3);
    world.exit(other);
    world.wait(1);
    assert_eq!(world.members(group), set([sharer, bob, other]));
    world.ask(cas, group);
    assert_eq!(world.hear(cas), [ended(WatchEnd::Full)]);

    // A lower limit takes nobody out.
    world.limit = 0;
    world.wait(3);
    assert!(world.watching.is_viewer(other, world.channel));
}

#[test]
fn a_share_ends_with_its_sharer() {
    for case in 0..5 {
        let (mut world, sharer, group) = World::new();
        let bob = someone();
        world.watch(sharer, group, &[bob]);
        let line = world.lines[&sharer];
        let (to_sharer, to_viewer) = match case {
            0 => {
                world.watching.leave(line, sharer, group, world.now).unwrap();
                world.deliver();
                (None, WatchEnd::Over)
            }
            1 => {
                world.exit(sharer);
                (Some(WatchEnd::NotInCall), WatchEnd::Over)
            }
            2 => {
                world.refused = set([sharer]);
                world.check();
                (Some(WatchEnd::Removed), WatchEnd::Over)
            }
            3 => {
                world.watching.leave(world.lines[&bob], bob, group, world.now).unwrap();
                world.deliver();
                world.ask(bob, group);
                // Never commits the removal.
                world.wait(9);
                assert!(!world.watching.groups.is_empty());
                world.wait(1);
                (Some(WatchEnd::Gone), WatchEnd::Gone)
            }
            _ => {
                world.watching.apply(group, None, world.now);
                world.deliver();
                (Some(WatchEnd::Removed), WatchEnd::Over)
            }
        };
        assert_eq!(world.hear(bob), [ended(to_viewer)], "{case}");
        assert_eq!(world.hear(sharer).last(), to_sharer.map(ended).as_ref(), "{case}");
        assert!(world.watching.groups.is_empty());
        assert!(!world.watching.is_viewer(bob, world.channel));
    }
}

#[test]
fn only_someone_in_the_call_can_share() {
    let (mut world, sharer, group) = World::new();
    let bob = someone();
    assert_eq!(world.start(bob, []), Err(Code::NotInCall));
    // On the way in is not enough, and neither is another connection.
    world.enter(bob);
    world.call.get_mut(&bob).unwrap().member = false;
    world.set_call();
    assert_eq!(world.start(bob, []), Err(Code::NotInCall));
    world.enter(bob);
    let line = world.lines.insert(bob, 1000).unwrap();
    assert_eq!(world.start(bob, []), Err(Code::NotInCall));
    world.lines.insert(bob, line);
    let info = Bytes::from(vec![]);
    let (group_id, room, taken_out) = (group, Room::Channel(world.channel), HashSet::new());
    let new = Start {
        group_id,
        room,
        info: &info,
        taken_out,
        stream_id: None,
        outside: false,
        is_terminal: false,
    };
    let taken = world.watching.start(line, bob, new, world.now);
    assert_eq!(taken, Err(Code::Invalid), "an id that is in use");
    let own = world.start(bob, []).unwrap();

    let mut shares = world.watching.shares();
    shares.sort_unstable();
    let mut all = [(world.channel, sharer.user, group), (world.channel, bob.user, own)];
    all.sort_unstable();
    assert_eq!(shares, all);
}

#[test]
fn both_sides_can_come_back_after_a_lost_connection() {
    let (mut world, sharer, group) = World::new();
    let [bob, cas, dee] = [someone(), someone(), someone()];
    world.watch(sharer, group, &[bob, cas]);

    world.drop_line(bob);
    world.watching.leave(world.lines[&cas], cas, group, world.now).unwrap();
    world.deliver();
    world.commit(sharer, group);
    world.wait(2);
    let says = world.resume(bob, group);
    let [WatchSay::WatchResumed { .. }, commit @ WatchSay::WatchCommit { .. }] = &says[..] else {
        panic!("{says:?}");
    };
    world.heard.push((world.lines[&bob], group, commit.clone()));
    world.follow(bob);
    assert_eq!(world.apps[&bob].tag(), world.apps[&sharer].tag());

    // Someone asks while the sharer is away. Nothing times out before the sharer is back.
    world.drop_line(sharer);
    let line = world.line(sharer);
    world.call.insert(sharer, Place { line: Some(line), member: true, guest: false });
    let name = world.ask(dee, group);
    world.wait(15);
    let says = world.resume(sharer, group);
    assert!(
        matches!(
            says[..],
            [
                WatchSay::WatchResumed { .. },
                WatchSay::WatchOffer { .. },
                WatchSay::WatchProposals { commit_now: false, .. },
            ]
        ),
        "{says:?}"
    );
    world.ready(bob, group);
    assert!(matches!(world.hear(sharer)[..], [WatchSay::WatchEveryoneReady { .. }]));
    world.let_in(sharer, group, &[name]);
    world.commit(sharer, group);
    world.follow(dee);

    // A stranger learns nothing, and one who stays away has to go.
    let eve = someone();
    world.apps.insert(eve, App::new("eve"));
    let line = world.line(eve);
    let tag = world.apps[&sharer].tag().into();
    world.watching.resume(line, eve, (group, 1), &tag, world.now);
    world.deliver();
    assert_eq!(world.hear(eve), [ended(WatchEnd::Gone)]);
    world.drop_line(bob);
    world.wait(29);
    assert!(world.watching.is_viewer(bob, world.channel));
    world.wait(1);
    assert!(!world.watching.is_viewer(bob, world.channel));
    world.commit(sharer, group);
    assert_eq!(world.members(group), set([sharer, dee]));
    world.drop_line(sharer);
    world.wait(30);
    assert!(world.watching.groups.is_empty());
}

#[test]
fn asking_again_starts_over() {
    let (mut world, sharer, group) = World::new();
    let bob = someone();
    let first = world.ask(bob, group);
    let second = world.ask(bob, group);
    let gone = WatchSay::WatchOfferEnded { device: bob.to_string() };
    assert_eq!(world.hear(sharer)[1], gone);
    world.let_in(sharer, group, &[first]);
    assert_eq!(world.hear(sharer), []);
    world.let_in(sharer, group, &[second]);
    world.commit(sharer, group);
    world.follow(bob);
    world.wait(3);

    // His app lost its keys. He is out before he comes back in.
    world.drop_line(bob);
    world.hear(sharer);
    let third = world.ask(bob, group);
    assert!(!world.watching.is_viewer(bob, world.channel));
    // The sharer hears of him only then, because its app forgets everything about a device
    // that it takes out.
    assert!(!offers(&world.heard));
    world.commit(sharer, group);
    assert_eq!(world.members(group), set([sharer]));
    assert!(offers(&world.heard));
    world.let_in(sharer, group, &[third]);
    world.wait(2);
    world.commit(sharer, group);
    world.follow(bob);
    assert_eq!(world.members(group), set([sharer, bob]));
    assert_eq!(world.apps[&bob].tag(), world.apps[&sharer].tag());
}

#[test]
fn someone_who_asks_again_before_they_are_out_can_give_up() {
    let (mut world, sharer, group) = World::new();
    let bob = someone();
    world.watch(sharer, group, &[bob]);
    world.wait(3);
    world.drop_line(bob);
    world.hear(sharer);
    world.ask(bob, group);
    // The sharer never heard of the offer, also not after a lost connection.
    world.drop_line(sharer);
    world.enter(sharer);
    let back = world.resume(sharer, group);
    let line = world.lines[&sharer];
    world.heard.extend(back.into_iter().map(|say| (line, group, say)));
    assert!(!offers(&world.heard));
    let line = world.lines[&bob];
    world.watching.leave(line, bob, group, world.now).unwrap();
    world.deliver();
    let ended = WatchSay::WatchOfferEnded { device: bob.to_string() };
    assert!(world.heard.iter().all(|(_, _, say)| *say != ended));
    world.commit(sharer, group);
    assert_eq!(world.members(group), set([sharer]));
    assert!(!offers(&world.heard));
}

#[test]
fn someone_who_stops_asking_is_not_added() {
    let (mut world, sharer, group) = World::new();
    let [bob, cas] = [someone(), someone()];
    world.ask(cas, group);
    world.admit(sharer, group, bob);
    world.watching.leave(world.lines[&bob], bob, group, world.now).unwrap();
    world.drop_line(cas);
    let says = world.hear(sharer);
    let none = WatchSay::WatchProposals {
        epoch: 0,
        proposals: Vec::new(),
        commit_now: false,
        taken_out: false,
    };
    assert!(says.contains(&none), "{says:?}");
    assert_eq!(says.last(), Some(&WatchSay::WatchOfferEnded { device: cas.to_string() }));
    world.wait(20);
    assert_eq!(world.members(group), set([sharer]));
}

#[test]
fn nobody_but_the_sharer_can_change_the_group() {
    let (mut world, sharer, group) = World::new();
    let [bob, cas] = [someone(), someone()];
    world.watch(sharer, group, &[bob]);
    let line = world.lines[&bob];
    let name = world.ask(cas, group);
    let names = [name];
    assert_eq!(world.watching.let_in(line, bob, group, &names, world.now), Err(Code::Stale));
    assert_eq!(world.watching.let_in(line, sharer, group, &names, world.now), Err(Code::Stale));
    assert_eq!(world.watching.sending(line, bob, (group, 1)), Err(Code::Stale));
    let (commit, _) = world.apps.get_mut(&bob).unwrap().commit(None);
    let sent = world.watching.commit(line, bob, (group, 1), commit.into(), None, world.now);
    assert_eq!(sent, Err(Code::Stale));
    // Without anything to change, not even the sharer may.
    let line = world.lines[&sharer];
    let (commit, _) = world.apps.get_mut(&sharer).unwrap().commit(None);
    let sent = world.watching.commit(line, sharer, (group, 1), commit.into(), None, world.now);
    assert_eq!(sent, Err(Code::Stale));
    assert_eq!(world.try_ask(sharer, group), Err(Code::Invalid));
}

#[test]
fn keys_change_every_hour() {
    let (mut world, sharer, group) = World::new();
    let bob = someone();
    world.watch(sharer, group, &[bob]);
    world.now += NEW_KEYS;
    world.check();
    assert!(!world.commit(sharer, group));
    world.follow(bob);
    assert_eq!(world.apps[&bob].epoch(), 2);
    assert_eq!(world.apps[&bob].tag(), world.apps[&sharer].tag());
}

#[test]
fn there_are_limits() {
    let (mut world, _, group) = World::new();
    world.limit = DEVICES;
    let bob = someone();
    let mut groups = vec![group];
    for _ in 0..WATCHED {
        let sharer = world.enter(someone());
        groups.push(world.start(sharer, []).unwrap());
    }
    for group in &groups[..WATCHED] {
        world.ask(bob, *group);
    }
    assert_eq!(world.try_ask(bob, groups[WATCHED]), Err(Code::Full));
    // Asking again for one of them is no new one.
    world.ask(bob, group);
    assert_eq!(world.try_ask(bob, Uuid::new_v4()), Err(Code::Stale));
    for _ in 0..DEVICES - 2 {
        world.ask(someone(), group);
    }
    let last = world.enter(someone());
    world.ask(last, group);
    assert_eq!(world.hear(last), [ended(WatchEnd::Full)]);
}

#[test]
fn a_full_group_works() {
    let (mut world, sharer, group) = World::new();
    world.limit = DEVICES;
    let all: Vec<Device> = (1..DEVICES).map(|_| someone()).collect();
    world.watch(sharer, group, &all);
    assert_eq!(world.members(group).len(), DEVICES);
}

#[test]
fn a_stream_goes_on_whether_its_sharer_is_in_the_call_or_not() {
    let (mut world, sharer, _) = World::new();
    let (ann, stream) = (someone(), Uuid::new_v4());
    let group = world.start_any(ann, [], Some(stream)).unwrap();
    world.wait(3);
    assert!(world.watching.streams(ann, world.channel));
    assert!(!world.watching.streams(sharer, world.channel), "that one needs the call");
    assert!(!world.watching.streams(ann, Uuid::new_v4()));
    assert_eq!(world.watching.running(), [(world.channel, stream, ann.user, group)]);
    world.enter(ann);
    world.wait(1);
    world.exit(ann);
    world.wait(1);
    assert!(world.watching.streams(ann, world.channel));

    world.watching.end_streams(&[Uuid::new_v4()]);
    assert!(world.watching.streams(ann, world.channel));
    world.watching.end_streams(&[stream]);
    assert!(!world.watching.is_sharer(ann, world.channel));
    assert!(world.watching.is_sharer(sharer, world.channel));
}

impl World {
    /// Someone who shares a terminal with these people of the call, and the ends of all their
    /// connections for it.
    fn with_terminal(viewers: usize) -> (Self, Device, Uuid, Vec<(Device, Feed)>) {
        let (mut world, sharer, _) = Self::new();
        let group = world.start_terminal(sharer).unwrap();
        let viewers: Vec<Device> = (0..viewers).map(|_| world.enter(someone())).collect();
        world.watch(sharer, group, &viewers);
        let open = |device| (device, world.watching.open_terminal(device, group).unwrap().1);
        let feeds = viewers.into_iter().map(open).collect();
        (world, sharer, group, feeds)
    }

    fn pass_on(&self, from: Device, group: Uuid, message: &'static str) {
        let epoch = self.watching.groups[&group].group.epoch();
        self.watching.pass_on(from, group, epoch, &Sealed::from(message));
    }
}

type Feed = mpsc::Receiver<Sealed>;

/// Everything that waits there, and whether more can come.
fn drain(feed: &mut Feed) -> (Vec<Sealed>, bool) {
    let mut all = Vec::new();
    loop {
        match feed.try_recv() {
            Ok(message) => all.push(message),
            Err(why) => return (all, why == mpsc::error::TryRecvError::Empty),
        }
    }
}

#[test]
fn a_terminal_goes_on_beside_a_screen_and_never_counts_as_one() {
    let (mut world, sharer, screen) = World::new();
    let channel = world.channel;
    let first = world.start_terminal(sharer).unwrap();
    let terminal = world.start_terminal(sharer).unwrap();
    assert!(!world.watching.groups.contains_key(&first), "one for each device");
    assert_eq!(world.watching.shares(), [(channel, sharer.user, screen)]);
    assert_eq!(world.watching.terminals(), [(channel, sharer.user, terminal)]);
    let bob = world.enter(someone());
    world.watch(sharer, screen, &[]);
    assert!(world.watching.open_terminal(sharer, screen).is_none(), "a screen has no messages");

    let second = world.start(sharer, []).unwrap();
    assert!(world.watching.groups.contains_key(&terminal) && second != screen);
    let line = world.lines[&sharer];
    world.watching.leave(line, sharer, second, world.now).unwrap();
    world.hear(sharer);
    // Neither of them gets a way to send or receive pictures with it.
    world.apps.insert(sharer, App::new(&sharer.to_string()));
    let terminal = world.start_terminal(sharer).unwrap();
    world.watch(sharer, terminal, &[bob]);
    assert_eq!(world.members(terminal), set([sharer, bob]));
    assert!(!world.watching.is_sharer(sharer, channel));
    assert!(!world.watching.is_viewer(bob, channel));
}

#[test]
fn only_devices_in_the_call_get_a_terminal() {
    let (mut world, sharer, group, mut feeds) = World::with_terminal(2);
    // Outside the call, and only on the way in.
    let cas = someone();
    world.ask(cas, group);
    assert_eq!(world.hear(cas), [ended(WatchEnd::NotInCall)]);
    world.enter(cas);
    world.call.get_mut(&cas).unwrap().member = false;
    world.set_call();
    world.ask(cas, group);
    assert_eq!(world.hear(cas), [ended(WatchEnd::NotInCall)]);

    let (bob, _) = feeds[0];
    world.exit(bob);
    world.pass_on(sharer, group, "after he left");
    assert_eq!(world.hear(bob), [ended(WatchEnd::NotInCall)]);
    assert_eq!(drain(&mut feeds[0].1), (vec![], false));
    assert_eq!(drain(&mut feeds[1].1), (vec!["after he left".into()], true));
    // Without gathering, as for anyone who may not watch any more.
    assert!(world.commit(sharer, group));
    assert!(!world.members(group).contains(&bob));

    let (_, mut own) = world.watching.open_terminal(sharer, group).unwrap();
    world.exit(sharer);
    assert_eq!(drain(&mut own), (vec![], false));
    assert_eq!(drain(&mut feeds[1].1), (vec![], false));
}

#[test]
fn a_message_goes_to_those_who_watch_now_and_to_nobody_else() {
    let (mut world, sharer, group, mut feeds) = World::with_terminal(2);
    let cas = world.enter(someone());
    assert!(world.watching.open_terminal(cas, group).is_none());
    // He asks, but nobody let him in yet.
    world.ask(cas, group);
    let (part, mut waiting) = world.watching.open_terminal(cas, group).unwrap();
    assert_eq!(part, Part::Viewer);
    let (part, mut own) = world.watching.open_terminal(sharer, group).unwrap();
    assert_eq!(part, Part::Sharer);
    world.pass_on(sharer, group, "one");
    // From a viewer, and for another epoch.
    world.pass_on(feeds[0].0, group, "a fake");
    let epoch = world.watching.groups[&group].group.epoch();
    for wrong in [epoch - 1, epoch + 1] {
        world.watching.pass_on(sharer, group, wrong, &Sealed::from("late"));
    }
    for (_, feed) in &mut feeds {
        assert_eq!(drain(feed), (vec!["one".into()], true));
    }
    assert_eq!(drain(&mut waiting), (vec![], true));
    assert_eq!(drain(&mut own), (vec![], true));

    // Someone slow misses some, and the others get all of them.
    for _ in 0..WAITING * 3 {
        world.pass_on(sharer, group, "more");
        assert_eq!(drain(&mut feeds[1].1).0.len(), 1);
    }
    assert_eq!(drain(&mut feeds[0].1).0.len(), WAITING);
    // A new connection takes the place of the old one.
    let (_, mut newer) = world.watching.open_terminal(feeds[0].0, group).unwrap();
    world.pass_on(sharer, group, "again");
    assert_eq!(drain(&mut feeds[0].1), (vec![], false));
    assert_eq!(drain(&mut newer), (vec!["again".into()], true));
}

#[test]
fn a_terminal_ends_for_whoever_may_not_watch_or_share_it() {
    for case in 0..4 {
        let (mut world, sharer, group, mut feeds) = World::with_terminal(2);
        let (_, mut own) = world.watching.open_terminal(sharer, group).unwrap();
        let (bob, line) = (feeds[0].0, world.lines[&sharer]);
        let goes_on = match case {
            0 => {
                world.watching.take_out(line, sharer, group, bob.user, world.now).unwrap();
                true
            }
            1 => {
                world.refused = set([bob]);
                world.check();
                true
            }
            2 => {
                world.refused = set([sharer]);
                world.check();
                false
            }
            _ => {
                world.watching.leave(line, sharer, group, world.now).unwrap();
                false
            }
        };
        assert_eq!(drain(&mut feeds[0].1), (vec![], false), "{case}");
        assert_eq!(drain(&mut feeds[1].1), (vec![], goes_on), "{case}");
        assert_eq!(drain(&mut own), (vec![], goes_on), "{case}");
    }
}

fn pointing(message: u8) -> WatchSay {
    WatchSay::WatchPointing { message: vec![message].into() }
}

impl World {
    fn let_point(
        &mut self,
        sharer: Device,
        group: Uuid,
        who: Option<Device>,
        message: u8,
    ) -> Result<(), Code> {
        let (line, who) = (self.lines[&sharer], who.map(|who| who.to_string()));
        let message = Some(vec![message].into());
        let done = self.watching.let_point(line, sharer, group, who.as_deref(), message);
        self.deliver();
        done
    }

    fn point(&mut self, device: Device, group: Uuid, message: Vec<u8>) -> Result<(), Code> {
        let line = self.lines[&device];
        let done = self.watching.point(line, device, group, message.into());
        self.deliver();
        done
    }
}

#[test]
fn only_dots_of_the_chosen_viewer_are_passed_on() {
    let (mut world, sharer, group) = World::new();
    let [bob, cas, dee] = [someone(), someone(), someone()];
    world.watch(sharer, group, &[bob, cas]);
    world.ask(dee, group);
    for device in [sharer, bob, cas] {
        world.hear(device);
    }

    world.point(bob, group, vec![1]).unwrap();
    assert!(world.heard.is_empty(), "nobody may point yet");

    world.let_point(sharer, group, Some(bob), 2).unwrap();
    assert_eq!(world.hear(bob), [pointing(2)]);
    assert_eq!(world.hear(cas), [pointing(2)]);
    assert!(world.heard.is_empty(), "neither the sharer nor someone who waits hears it");

    world.point(bob, group, vec![3]).unwrap();
    world.point(cas, group, vec![4]).unwrap();
    assert_eq!(world.hear(sharer), [pointing(3)]);
    assert_eq!(world.hear(cas), [pointing(3)]);
    assert!(world.heard.is_empty());

    // Passing it on ends it for the first.
    world.let_point(sharer, group, Some(cas), 5).unwrap();
    world.hear(bob);
    world.hear(cas);
    world.point(bob, group, vec![6]).unwrap();
    assert!(world.heard.is_empty());

    world.let_point(sharer, group, None, 7).unwrap();
    world.hear(bob);
    world.hear(cas);
    world.point(cas, group, vec![8]).unwrap();
    assert!(world.heard.is_empty());
}

#[test]
fn only_the_sharer_chooses_and_only_someone_who_watches() {
    let (mut world, sharer, group) = World::new();
    let [bob, dee] = [someone(), someone()];
    world.watch(sharer, group, &[bob]);
    world.ask(dee, group);
    world.hear(sharer);
    world.hear(bob);
    assert_eq!(world.let_point(bob, group, Some(bob), 1), Err(Code::Stale));
    world.let_point(sharer, group, Some(bob), 1).unwrap();
    world.hear(bob);
    for nobody in [sharer, dee, someone()] {
        assert_eq!(world.let_point(sharer, group, Some(nobody), 1), Err(Code::Stale));
        // The one before is over too.
        world.point(bob, group, vec![1]).unwrap();
        assert!(world.heard.is_empty());
    }
}

#[test]
fn pointing_ends_with_watching_and_does_not_come_back() {
    let (mut world, sharer, group) = World::new();
    let bob = someone();
    world.watch(sharer, group, &[bob]);
    world.let_point(sharer, group, Some(bob), 1).unwrap();
    world.watching.leave(world.lines[&bob], bob, group, world.now).unwrap();
    assert_eq!(world.watching.groups[&group].pointer, None);
    world.ask(bob, group);
    world.hear(sharer);
    world.hear(bob);
    world.point(bob, group, vec![1]).unwrap();
    assert!(world.heard.is_empty());
}

#[test]
fn a_message_about_pointing_is_small() {
    let (mut world, sharer, group) = World::new();
    let bob = someone();
    world.watch(sharer, group, &[bob]);
    world.let_point(sharer, group, Some(bob), 1).unwrap();
    world.hear(bob);
    world.hear(sharer);
    assert_eq!(world.point(bob, group, vec![0; MAX_POINTING + 1]), Err(Code::TooLarge));
    assert!(world.heard.is_empty());
}

#[test]
fn nobody_points_at_a_terminal() {
    let (mut world, sharer, group, feeds) = World::with_terminal(1);
    let bob = feeds[0].0;
    world.hear(sharer);
    world.hear(bob);
    assert_eq!(world.let_point(sharer, group, Some(bob), 1), Err(Code::Stale));
    world.point(bob, group, vec![1]).unwrap();
    assert!(world.heard.is_empty());
}
