//! Whole calls, with real MLS clients that follow `docs/call-key-messages.md`, and a
//! clock that the test moves.

use super::{super::group::clients::App, *};

#[derive(Clone, Copy, Default, PartialEq)]
enum Mood {
    #[default]
    Honest,
    /// Gets everything, and never makes a group or a commit.
    Idle,
    /// Makes groups, and never a commit.
    NeverCommits,
    /// Says that no commit works.
    Rejects,
    /// Makes commits with a broken membership tag.
    Breaks,
}

struct Phone {
    app: App,
    device: Device,
    line: u64,
    online: bool,
    mood: Mood,
    group: Option<Uuid>,
    /// Set while the app sends and plays nothing.
    stopped: bool,
    list: Vec<Vec<u8>>,
    turn: Option<Instant>,
    pending: Option<Vec<u8>>,
    ended: Option<Reason>,
    /// Could not use a commit, and ignores everything until it is told what to do.
    lost_track: bool,
    /// How often it had to join again, and why.
    rejoined: Vec<Reason>,
    everyone_ready: Option<u64>,
}

struct Room {
    server: Arc<ServerKey>,
    call: Call,
    now: Instant,
    phones: Vec<Phone>,
    lines: u64,
    saved: Option<Vec<u8>>,
    refused: Vec<Code>,
    /// The largest message sent to an app.
    largest: usize,
}

impl Room {
    fn new(people: usize) -> Self {
        let server = Arc::new(ServerKey::new(rand::random()));
        let mut room = Self {
            call: Call::new(Arc::clone(&server)),
            server,
            now: Instant::now(),
            phones: Vec::new(),
            lines: 0,
            saved: None,
            refused: Vec::new(),
            largest: 0,
        };
        for _ in 0..people {
            room.enter();
        }
        room.wait(5);
        room
    }

    /// Someone new joins. Returns who.
    fn enter(&mut self) -> usize {
        self.enter_as(Device { user: Uuid::now_v7(), session: Uuid::now_v7() })
    }

    fn enter_as(&mut self, device: Device) -> usize {
        self.enter_with(device, Mood::Honest)
    }

    /// Someone new, who is like this from the start.
    fn enter_in(&mut self, mood: Mood) -> usize {
        self.enter_with(Device { user: Uuid::now_v7(), session: Uuid::now_v7() }, mood)
    }

    fn enter_with(&mut self, device: Device, mood: Mood) -> usize {
        self.lines += 1;
        self.phones.push(Phone {
            app: App::new(&device.to_string()),
            device,
            line: self.lines,
            online: true,
            mood,
            group: None,
            stopped: true,
            list: Vec::new(),
            turn: None,
            pending: None,
            ended: None,
            lost_track: false,
            rejoined: Vec::new(),
            everyone_ready: None,
        });
        let who = self.phones.len() - 1;
        self.join(who);
        who
    }

    fn join(&mut self, who: usize) {
        self.ask_in(who);
        self.settle();
    }

    fn ask_in(&mut self, who: usize) {
        let phone = &self.phones[who];
        let package = phone.app.package().into();
        let result = self.call.join(phone.line, phone.device, package, self.now);
        self.note(result);
    }

    fn note(&mut self, result: Result<(), Code>) {
        self.refused.extend(result.err());
    }

    /// Delivers everything that is on its way.
    fn settle(&mut self) {
        loop {
            // Saved before anything is sent, as the real server does.
            match self.call.take_unsaved() {
                None => {}
                Some(None) => self.saved = None,
                Some(Some(saved)) => self.saved = Some(serde_json::to_vec(&saved).unwrap()),
            }
            let outbox = self.call.take_outbox();
            if outbox.is_empty() {
                return;
            }
            for (line, say) in outbox {
                self.largest = self.largest.max(serde_json::to_string(&say).unwrap().len());
                let phone = self.phones.iter().position(|phone| phone.line == line);
                if let Some(who) = phone.filter(|who| self.phones[*who].online) {
                    self.hear(who, say);
                }
            }
        }
    }

    fn hear(&mut self, who: usize, say: Say) {
        let now = self.now;
        let phone = &mut self.phones[who];
        let (line, device) = (phone.line, phone.device);
        match say {
            Say::CallRejoin { .. } | Say::CallCreateGroup { .. } => phone.lost_track = false,
            _ if phone.lost_track => return,
            _ => {}
        }
        let result = match say {
            Say::CallCreateGroup { group_id, .. } => {
                (phone.group, phone.stopped, phone.turn) = (Some(group_id), true, None);
                if phone.mood == Mood::Idle {
                    return;
                }
                let info =
                    phone.app.create(group_id, self.server.call(group_id).settings().unwrap());
                phone.stopped = false;
                self.call.group_created(line, device, group_id, &info.into(), now)
            }
            Say::CallWait { group_id, .. } => {
                (phone.group, phone.stopped, phone.turn) = (Some(group_id), true, None);
                Ok(())
            }
            Say::CallProposals { group_id, epoch, proposals, commit_after_ms } => {
                assert_eq!((phone.group, phone.app.epoch()), (Some(group_id), epoch));
                phone.list = proposals.iter().map(|p| p.0.to_vec()).collect();
                phone.turn = commit_after_ms.map(|ms| now + Duration::from_millis(ms));
                Ok(())
            }
            Say::CallCommit { group_id, epoch, commit, proposals } => {
                assert_eq!((phone.group, phone.app.epoch()), (Some(group_id), epoch));
                phone.turn = None;
                let own = phone.pending.take().is_some_and(|own| own == *commit.0);
                if phone.mood == Mood::Rejects {
                    (phone.stopped, phone.lost_track) = (true, true);
                    let about = (group_id, epoch);
                    let result = self.call.rejected(line, device, about, What::Commit, now);
                    return self.note(result);
                }
                if own {
                    phone.app.use_own();
                } else {
                    if let Some(proposals) = proposals {
                        phone.list = proposals.iter().map(|p| p.0.to_vec()).collect();
                    }
                    phone.app.drop_own();
                    phone.app.take(&phone.list);
                    if !phone.app.try_follow(&commit.0) {
                        (phone.stopped, phone.lost_track) = (true, true);
                        let about = (group_id, epoch);
                        let result = self.call.rejected(line, device, about, What::Commit, now);
                        return self.note(result);
                    }
                }
                phone.list.clear();
                self.call.ready(line, device, (group_id, epoch + 1))
            }
            Say::CallWelcome { group_id, epoch, confirmation_tag, welcome } => {
                assert_eq!(phone.group, Some(group_id));
                phone.app.join(&welcome.0);
                assert_eq!(phone.app.epoch(), epoch);
                assert_eq!(phone.app.tag(), *confirmation_tag.0);
                (phone.stopped, phone.turn) = (false, None);
                self.call.ready(line, device, (group_id, epoch))
            }
            Say::CallEveryoneReady { epoch, .. } => {
                phone.everyone_ready = Some(epoch);
                Ok(())
            }
            Say::CallResumed { group_id, .. } => {
                assert_eq!(phone.group, Some(group_id));
                Ok(())
            }
            Say::CallRejoin { group_id, reason } => {
                (phone.group, phone.stopped, phone.turn) = (group_id, true, None);
                phone.pending = None;
                phone.rejoined.push(reason);
                // The answer comes after what is already on its way.
                self.ask_in(who);
                Ok(())
            }
            Say::CallEnded { reason, .. } => {
                (phone.ended, phone.stopped, phone.turn) = (Some(reason), true, None);
                Ok(())
            }
            Say::CallRecordings { .. } | Say::CallRecordSeen { .. } | Say::CallRefused { .. } => {
                unreachable!("only the caller of `Call` says this")
            }
        };
        self.note(result);
    }

    /// Lets time pass.
    fn wait(&mut self, seconds: u64) {
        for step in 1..=seconds * 10 {
            self.now += Duration::from_millis(100);
            for who in 0..self.phones.len() {
                let phone = &self.phones[who];
                if phone.online
                    && !matches!(phone.mood, Mood::Idle | Mood::NeverCommits)
                    && phone.turn.is_some_and(|turn| self.now >= turn)
                {
                    self.commit(who);
                }
            }
            if step % 10 == 0 {
                self.call.tick(self.now);
                self.settle();
            }
        }
    }

    fn commit(&mut self, who: usize) {
        let phone = &mut self.phones[who];
        phone.turn = None;
        phone.app.drop_own();
        phone.app.take(&phone.list);
        let (mut commit, welcome) = phone.app.commit(None);
        if phone.mood == Mood::Breaks {
            *commit.last_mut().unwrap() ^= 1;
        }
        phone.pending = Some(commit.clone());
        let about = (phone.group.unwrap(), phone.app.epoch());
        let (line, device) = (phone.line, phone.device);
        let welcome = welcome.map(Bytes::from);
        let result = self.call.commit(line, device, about, commit.into(), welcome, self.now);
        self.note(result);
        self.settle();
    }

    fn disconnect(&mut self, who: usize) {
        self.phones[who].online = false;
        self.phones[who].turn = None;
        self.call.disconnected(self.phones[who].line, self.now);
        self.settle();
    }

    fn reconnect(&mut self, who: usize) {
        self.lines += 1;
        let phone = &mut self.phones[who];
        (phone.online, phone.line) = (true, self.lines);
        let about = (phone.group.unwrap(), phone.app.epoch());
        let tag = phone.app.tag().into();
        self.call.resume(phone.line, phone.device, about, &tag, self.now);
        self.settle();
    }

    /// A moderator removes these people.
    fn kick(&mut self, people: &[usize]) {
        let gone: Vec<Device> = people.iter().map(|who| self.phones[*who].device).collect();
        let allowed = self.call.devices().into_iter().filter(|d| !gone.contains(d)).collect();
        self.call.keep_only(&allowed, self.now);
        self.settle();
    }

    fn restart(&mut self) {
        let saved = self.saved.as_ref().map(|saved| serde_json::from_slice(saved).unwrap());
        for phone in &mut self.phones {
            phone.online = false;
            phone.turn = None;
        }
        let server = Arc::clone(&self.server);
        self.call = match saved {
            Some(saved) => Call::load(server, saved, self.now),
            None => Call::new(server),
        };
    }

    /// Exactly these people share one working group, and all of them know it.
    #[track_caller]
    fn assert_together(&self, people: &[usize]) {
        let Phase::Open(open) = &self.call.phase else { panic!("there is no group") };
        let mut wanted: Vec<Device> = people.iter().map(|who| self.phones[*who].device).collect();
        let mut members = open.members();
        wanted.sort();
        members.sort();
        assert_eq!(members, wanted);
        for who in people {
            let phone = &self.phones[*who];
            assert_eq!(phone.app.tag(), *open.tag().0, "person {who}");
            assert_eq!(phone.group, Some(open.id));
            assert!(!phone.stopped, "person {who} is silent");
            assert_eq!(phone.everyone_ready, Some(open.group.epoch()), "person {who}");
        }
        assert!(open.waiting.is_none() && open.group.proposals().next().is_none());
    }

    fn group_id(&self) -> Uuid {
        self.call.group_id().unwrap()
    }
}

#[test]
fn people_come_and_go() {
    let mut room = Room::new(1);
    room.assert_together(&[0]);
    let group = room.group_id();
    for _ in 1..5 {
        room.enter();
    }
    room.wait(5);
    room.assert_together(&[0, 1, 2, 3, 4]);
    // Those who came close together were let in with few changes.
    assert!(room.phones[0].app.epoch() <= 2);

    let (line, device) = (room.phones[0].line, room.phones[0].device);
    room.call.leave(line, device, room.now).unwrap();
    room.settle();
    room.wait(2);
    room.assert_together(&[1, 2, 3, 4]);
    room.kick(&[2, 3]);
    assert_eq!(room.phones[2].ended, Some(Reason::Removed));
    room.wait(2);
    room.assert_together(&[1, 4]);
    assert_eq!(room.group_id(), group);
    assert!(room.phones.iter().all(|phone| phone.rejoined.is_empty()));
    assert!(room.refused.is_empty(), "{:?}", room.refused);

    room.kick(&[1, 4]);
    assert!(room.call.is_over());
    assert!(room.saved.is_none(), "nothing about a call is kept once it is over");
}

#[test]
fn keys_change_every_hour_without_anyone_coming_or_going() {
    let mut room = Room::new(2);
    let epoch = room.phones[0].app.epoch();
    room.wait(60 * 60 - 10);
    assert_eq!(room.phones[0].app.epoch(), epoch);
    room.wait(15);
    room.assert_together(&[0, 1]);
    assert_eq!(room.phones[0].app.epoch(), epoch + 1);
}

#[test]
fn an_unresponsive_person_only_delays_a_removal() {
    let mut room = Room::new(4);
    room.phones[0].mood = Mood::Idle;
    room.phones[1].mood = Mood::Idle;
    let group = room.group_id();
    room.kick(&[3]);
    room.wait(2);
    room.assert_together(&[0, 1, 2]);
    assert_eq!(room.group_id(), group);

    // With nobody left to do it, everyone else moves to a new group.
    room.phones[2].mood = Mood::Idle;
    room.kick(&[1]);
    room.wait(9);
    assert_eq!(room.group_id(), group);
    room.wait(3);
    assert_ne!(room.group_id(), group);
    room.phones[2].mood = Mood::Honest;
    room.wait(20);
    room.assert_together(&[0, 2]);
    assert_ne!(room.group_id(), group);
}

#[test]
fn joining_and_leaving_over_and_over_cannot_hold_up_a_removal() {
    let mut room = Room::new(3);
    room.phones[0].mood = Mood::Idle;
    room.kick(&[2]);
    let mut out_after = None;
    for tenth in 0..30 {
        let device = Device { user: Uuid::now_v7(), session: Uuid::now_v7() };
        let package = App::new(&device.to_string()).package().into();
        let _ = room.call.join(1000 + tenth, device, package, room.now);
        let _ = room.call.leave(1000 + tenth, device, room.now);
        room.settle();
        room.now += Duration::from_millis(100);
        if room.phones[1].turn.is_some_and(|turn| room.now >= turn) {
            room.commit(1);
            out_after.get_or_insert(tenth);
        }
    }
    assert!(out_after.is_some_and(|tenth| tenth <= 6), "{out_after:?}");
}

#[test]
fn a_commit_that_nobody_can_use_leads_to_a_group_by_someone_else() {
    let mut room = Room::new(4);
    let group = room.group_id();
    let first = room.call.turns()[0];
    let bad = room.phones.iter().position(|phone| phone.device == first).unwrap();
    room.phones[bad].mood = Mood::Breaks;
    let new = room.enter();
    room.wait(6);
    assert_ne!(room.group_id(), group);
    let everyone = [0, 1, 2, 3, new];
    room.assert_together(&everyone);
    // Its maker is first in the member list, and that is not the one who broke it.
    let Phase::Open(open) = &room.call.phase else { panic!() };
    assert_ne!(open.members()[0], first);
    // It makes no more commits, but stays in the call.
    assert!(!room.call.turns().contains(&first));
    assert_eq!(room.call.turns().len(), 4);
    assert!(room.phones.iter().all(|phone| phone.rejoined.len() <= 1));
}

#[test]
fn a_friend_cannot_keep_someone_in_by_rejecting_their_removal() {
    let mut room = Room::new(3);
    let maker = room.call.turns()[0];
    let maker = room.phones.iter().position(|phone| phone.device == maker).unwrap();
    let (friend, removed) = ((maker + 1) % 3, (maker + 2) % 3);
    room.phones[friend].mood = Mood::Rejects;
    let group = room.group_id();
    room.kick(&[removed]);
    room.wait(1);
    room.phones[friend].mood = Mood::Honest;
    room.wait(12);
    assert_ne!(room.group_id(), group);
    room.assert_together(&[maker, friend]);
}

#[test]
fn a_few_rejections_only_affect_those_who_reject() {
    let mut room = Room::new(6);
    let group = room.group_id();
    let turns = room.call.turns();
    let liar = room.phones.iter().position(|phone| phone.device == turns[5]).unwrap();
    room.phones[liar].mood = Mood::Rejects;
    let new = room.enter();
    room.wait(2);
    room.phones[liar].mood = Mood::Honest;
    room.wait(10);
    assert_eq!(room.group_id(), group);
    room.assert_together(&[0, 1, 2, 3, 4, 5, new]);
    assert_eq!(room.phones[liar].rejoined, [Reason::Rejected]);
    assert_eq!(room.call.strikes.len(), 1);

    // In a larger call, the same person cannot take the job away alone.
    let sender = turns[0];
    room.call.strike(sender.user, (group, 99), Some(turns[5].user), false);
    assert!(room.call.turns().contains(&sender));
    room.call.strike(sender.user, (group, 100), Some(turns[4].user), false);
    assert!(!room.call.turns().contains(&sender));
    // What a removed person said no longer counts.
    room.kick(&[liar]);
    assert_eq!(room.call.strikes.len(), 1);
    assert!(room.call.turns().contains(&sender));
}

#[test]
fn someone_who_missed_changes_catches_up() {
    let mut room = Room::new(3);
    let group = room.group_id();
    room.disconnect(1);
    let new = room.enter();
    room.wait(3);
    room.kick(&[2]);
    room.wait(3);
    room.reconnect(1);
    room.wait(1);
    room.assert_together(&[0, 1, new]);
    assert_eq!(room.group_id(), group);
    assert!(room.phones[1].rejoined.is_empty());
    assert!(room.call.strikes.is_empty());

    // After 30 seconds they are out, and join again.
    room.disconnect(1);
    room.wait(29);
    room.assert_not_changed(3);
    room.wait(3);
    room.assert_together(&[0, new]);
    room.reconnect(1);
    room.wait(5);
    room.assert_together(&[0, 1, new]);
}

impl Room {
    #[track_caller]
    fn assert_not_changed(&self, members: usize) {
        let Phase::Open(open) = &self.call.phase else { panic!("there is no group") };
        assert_eq!(open.members().len(), members);
        assert!(open.group.proposals().next().is_none());
    }
}

#[test]
fn a_changed_tag_or_a_missing_message_means_joining_again() {
    let mut room = Room::new(3);
    let group = room.group_id();
    let phone = &room.phones[1];
    let (line, device, epoch) = (phone.line, phone.device, phone.app.epoch());
    room.call.resume(line, device, (group, epoch), &vec![0; 33].into(), room.now);
    room.settle();
    room.wait(5);
    room.assert_together(&[0, 1, 2]);
    assert_eq!(room.phones[1].rejoined, [Reason::OutOfStep]);
    room.phones[2].stopped = true;
    let (line, device) = (room.phones[2].line, room.phones[2].device);
    room.call.out_of_step(line, device, group, room.now).unwrap();
    room.settle();
    room.wait(5);
    room.assert_together(&[0, 1, 2]);
    assert_eq!(room.group_id(), group);
}

#[test]
fn someone_who_crashes_while_alone_gets_back_in() {
    let mut room = Room::new(1);
    let device = room.phones[0].device;
    room.disconnect(0);
    // The app starts again and has forgotten everything, but it is still signed in.
    let again = room.enter_as(device);
    room.wait(1);
    room.assert_together(&[again]);
    // The same with others there, who only see it leave and come back.
    let friend = room.enter();
    room.wait(4);
    let group = room.group_id();
    room.disconnect(again);
    let third = room.enter_as(device);
    room.wait(5);
    room.assert_together(&[friend, third]);
    assert_eq!(room.group_id(), group);
}

#[test]
fn only_one_connection_speaks_for_a_device() {
    let mut room = Room::new(2);
    let (group, now) = (room.group_id(), room.now);
    let (line, device) = (room.phones[0].line, room.phones[0].device);
    let other = room.phones[1].line;
    assert_eq!(room.call.leave(other, device, now), Err(Code::NotInCall));
    assert_eq!(room.call.ready(line + 50, device, (group, 1)), Err(Code::NotInCall));
    assert_eq!(room.call.ready(line, device, (Uuid::nil(), 1)), Err(Code::Stale));
    let info =
        room.phones[0].app.create(Uuid::nil(), room.server.call(Uuid::nil()).settings().unwrap());
    let created = room.call.group_created(line, device, Uuid::nil(), &info.into(), now);
    assert_eq!(created, Err(Code::Stale));
}

#[test]
fn a_restart_does_not_end_the_call() {
    let mut room = Room::new(3);
    let group = room.group_id();
    // The last commit went out, but one person never got it.
    room.disconnect(2);
    let new = room.enter();
    room.wait(3);
    assert!(room.phones[2].app.epoch() < room.phones[0].app.epoch());
    room.restart();
    room.wait(1);
    for who in [0, 1, 2, new] {
        room.reconnect(who);
    }
    // Nothing changes for 10 seconds, even though someone wants to join.
    let late = room.enter();
    room.wait(7);
    room.assert_not_changed(4);
    room.wait(8);
    room.assert_together(&[0, 1, 2, new, late]);
    assert_eq!(room.group_id(), group);
    assert!(room.phones.iter().all(|phone| phone.rejoined.is_empty()));
}

#[test]
fn a_removal_outlives_a_restart() {
    let mut room = Room::new(3);
    let group = room.group_id();
    let allowed: HashSet<Device> =
        [room.phones[0].device, room.phones[2].device].into_iter().collect();
    room.phones.iter_mut().for_each(|phone| phone.mood = Mood::Idle);
    room.kick(&[1]);
    room.restart();
    room.phones.iter_mut().for_each(|phone| phone.mood = Mood::Honest);
    room.reconnect(0);
    // Its permission is looked at before anything else, as on every tick.
    room.call.keep_only(&allowed, room.now);
    room.wait(20);
    room.reconnect(2);
    room.wait(5);
    room.assert_together(&[0, 2]);
    assert_eq!(room.group_id(), group);
}

#[test]
fn a_copy_that_is_too_old_ends_the_call() {
    let mut room = Room::new(3);
    let old = room.saved.clone();
    room.kick(&[2]);
    room.wait(2);
    room.assert_together(&[0, 1]);
    room.saved = old;
    room.restart();
    room.reconnect(0);
    assert_eq!(room.phones[0].ended, Some(Reason::ServerProblem));
    assert!(room.call.is_over() && room.saved.is_none());
}

#[test]
fn a_damaged_copy_means_a_new_group() {
    let mut room = Room::new(2);
    let group = room.group_id();
    let mut saved: Saved = serde_json::from_slice(room.saved.as_ref().unwrap()).unwrap();
    saved.open.as_mut().unwrap().state = vec![1, 2, 3].into();
    room.saved = Some(serde_json::to_vec(&saved).unwrap());
    room.restart();
    room.reconnect(0);
    room.reconnect(1);
    room.wait(5);
    room.assert_together(&[0, 1]);
    assert_ne!(room.group_id(), group);
}

#[test]
fn whoever_does_not_create_the_group_loses_a_turn() {
    let mut room = Room::new(0);
    let first = room.enter_as(Device { user: Uuid::now_v7(), session: Uuid::now_v7() });
    let line = room.phones[first].line;
    room.disconnect(first);
    room.phones[first].online = true;
    room.phones[first].line = line;
    // Joins again, and then does nothing with it.
    room.phones[first].mood = Mood::Idle;
    room.join(first);
    let second = room.enter();
    room.wait(9);
    assert!(matches!(room.call.phase, Phase::Creating { .. }));
    room.wait(6);
    room.assert_together(&[first, second]);
    assert_eq!(room.phones[first].rejoined, [Reason::TimedOut]);
}

#[test]
fn a_call_can_be_full() {
    let mut room = Room::new(1);
    for _ in 1..DEVICES {
        room.enter();
    }
    room.wait(5);
    let everyone: Vec<usize> = (0..DEVICES).collect();
    room.assert_together(&everyone);
    room.enter();
    assert_eq!(room.refused, [Code::Full]);
    // Also when all of it has to be sent again.
    let Phase::Open(open) = &room.call.phase else { panic!() };
    let (epoch, tag) = (open.past[0].epoch, open.past[0].tag.clone());
    let again = room.call.missed(room.phones[0].device, (room.group_id(), epoch), &tag);
    let again = again.unwrap().iter().map(|say| serde_json::to_string(say).unwrap().len()).max();
    let largest = room.largest.max(again.unwrap());
    assert!(largest < 256 * 1024, "{largest}");
}

#[test]
fn someone_who_never_commits_cannot_keep_a_call_from_starting() {
    for others in [1, 4] {
        let mut room = Room::new(0);
        room.enter_in(Mood::NeverCommits);
        for _ in 0..others {
            room.enter();
        }
        room.wait(15);
        let everyone: Vec<usize> = (0..=others).collect();
        room.assert_together(&everyone);
        let Phase::Open(open) = &room.call.phase else { panic!() };
        assert_ne!(open.members()[0], room.phones[0].device);
    }
}

#[test]
fn people_who_do_nothing_cannot_take_turns_for_ever() {
    for mood in [Mood::Idle, Mood::NeverCommits] {
        let mut room = Room::new(0);
        for mood in [mood, mood, Mood::Honest, Mood::Honest, Mood::Honest] {
            room.enter_in(mood);
        }
        room.wait(30);
        room.assert_together(&[0, 1, 2, 3, 4]);
    }

    // What the server saw twice needs no second witness, and reports leave room for it.
    let mut room = Room::new(5);
    let (group, first) = (room.group_id(), room.call.turns()[0]);
    let liar = room.call.turns()[1];
    for epoch in 100..120 {
        room.call.strike(first.user, (group, epoch), Some(liar.user), false);
    }
    assert!(room.call.turns().contains(&first));
    for epoch in 200..202 {
        room.call.strike(first.user, (group, epoch), None, false);
    }
    assert!(!room.call.turns().contains(&first));
}

#[test]
fn someone_alone_who_lost_the_job_does_not_keep_others_out() {
    let mut room = Room::new(1);
    let (group, alone) = (room.group_id(), room.phones[0].device);
    for epoch in 100..102 {
        room.call.strike(alone.user, (group, epoch), None, false);
    }
    room.wait(2);
    // With nobody else there, the group stays.
    assert_eq!(room.group_id(), group);
    let new = room.enter();
    room.wait(3);
    room.assert_together(&[0, new]);
    let Phase::Open(open) = &room.call.phase else { panic!() };
    assert_eq!(open.members()[0], room.phones[new].device);
}

#[test]
fn a_rejection_by_someone_who_is_then_removed_does_not_count() {
    let mut room = Room::new(6);
    let last = *room.call.turns().last().unwrap();
    let liar = room.phones.iter().position(|phone| phone.device == last).unwrap();
    room.phones[liar].mood = Mood::Rejects;
    room.enter();
    room.wait(2);
    let Phase::Open(open) = &room.call.phase else { panic!() };
    assert!(open.past.iter().any(|past| past.rejected.contains(&last)));
    room.kick(&[liar]);
    room.wait(10);
    assert!(room.call.strikes.is_empty());
}

#[test]
fn a_late_rejection_only_affects_whoever_sent_it() {
    let mut room = Room::new(3);
    let group = room.group_id();
    let Phase::Open(open) = &room.call.phase else { panic!() };
    let past = open.past.back().unwrap();
    let (epoch, added) = (past.epoch, past.added.clone());
    // The one who got in with that commit has no say about it, however soon.
    let new = *added.iter().next().unwrap();
    let late = room.enter();
    room.wait(1);
    for device in [new, room.phones[late].device] {
        let line = room.phones.iter().find(|phone| phone.device == device).unwrap().line;
        room.call.rejected(line, device, (group, epoch), What::Commit, room.now).unwrap();
        room.settle();
        room.wait(5);
        assert!(room.call.strikes.is_empty());
        assert_eq!(room.group_id(), group);
    }
    room.assert_together(&[0, 1, 2, late]);

    let mut room = Room::new(2);
    let third = room.enter();
    room.wait(1);
    let Phase::Open(open) = &room.call.phase else { panic!() };
    let past = open.past.back().unwrap();
    let (group, epoch) = (room.group_id(), past.epoch);
    let who = (0..third).find(|who| room.phones[*who].device != past.sender).unwrap();
    let maker = past.sender;
    room.wait(40);
    let (line, device) = (room.phones[who].line, room.phones[who].device);
    room.phones[who].stopped = true;
    room.call.rejected(line, device, (group, epoch), What::Commit, room.now).unwrap();
    room.settle();
    room.wait(5);
    room.assert_together(&[0, 1, third]);
    assert_eq!(room.group_id(), group);
    assert!(room.call.turns().contains(&maker));
    assert_eq!(room.phones[who].rejoined, [Reason::Rejected]);
}

/// A device of a guest. Its ids sort before those of everyone else.
fn guest(number: u128) -> Device {
    Device { user: Uuid::from_u128(number), session: Uuid::from_u128(number) }
}

impl Room {
    fn enter_as_guest(&mut self, number: u128, mood: Mood) -> usize {
        let device = guest(number);
        self.call.note_guest(device.user);
        self.enter_with(device, mood)
    }
}

#[test]
fn a_guest_who_is_first_in_the_group_does_not_slow_down_a_change() {
    let mut room = Room::new(0);
    // The guest makes the first group, because nobody else is there yet.
    let idle = room.enter_as_guest(1, Mood::Honest);
    let (ann, bob) = (room.enter(), room.enter());
    room.wait(5);
    room.assert_together(&[idle, ann, bob]);
    let Phase::Open(open) = &room.call.phase else { panic!() };
    assert_eq!(open.members()[0], room.phones[idle].device);
    let turns = room.call.turns();
    assert_eq!(turns.last(), Some(&room.phones[idle].device), "{turns:?}");

    room.phones[idle].mood = Mood::Idle;
    let epoch = open.group.epoch();
    room.kick(&[bob]);
    let Phase::Open(open) = &room.call.phase else { panic!() };
    // At once, and not after the guest had a turn.
    assert_eq!(room.phones[ann].turn, Some(room.now));
    assert_eq!(open.group.epoch(), epoch);
    room.wait(1);
    room.assert_together(&[idle, ann]);
}

#[test]
fn a_member_makes_the_new_group_also_when_a_guest_comes_first() {
    let mut room = Room::new(0);
    let someone = room.enter_as_guest(1, Mood::Honest);
    let (ann, bob) = (room.enter(), room.enter());
    room.wait(5);
    let group = room.group_id();
    let first = room.call.turns()[0];
    let bad = room.phones.iter().position(|phone| phone.device == first).unwrap();
    room.phones[bad].mood = Mood::Breaks;
    let new = room.enter();
    room.wait(10);
    assert_ne!(room.group_id(), group);
    room.assert_together(&[ann, bob, someone, new]);
    let Phase::Open(open) = &room.call.phase else { panic!() };
    assert_ne!(open.members()[0], room.phones[someone].device);
}

#[test]
fn a_guest_who_rejects_everything_only_holds_up_themselves() {
    let mut room = Room::new(1);
    let bad = room.enter_as_guest(1, Mood::Honest);
    room.wait(5);
    let group = room.group_id();
    room.phones[bad].mood = Mood::Rejects;
    let bob = room.enter();
    room.wait(1);
    // Bob is in at once, in the same group, and nobody lost the job because of it.
    assert_eq!(room.group_id(), group);
    assert!(!room.phones[bob].stopped && !room.phones[0].stopped);
    room.wait(12);
    assert_eq!(room.group_id(), group);
    assert!(room.call.strikes.is_empty());
}

#[test]
fn someone_alone_who_lost_the_job_is_not_disturbed_by_a_guest() {
    let mut room = Room::new(1);
    let ann = room.phones[0].device.user;
    let group = room.group_id();
    for epoch in [98, 99] {
        room.call.strike(ann, (group, epoch), None, false);
    }
    assert!(room.call.has_lost_the_job(ann));
    let someone = room.enter_as_guest(1, Mood::Honest);
    room.wait(5);
    assert_eq!(room.group_id(), group);
    room.assert_together(&[0, someone]);
}

#[test]
fn guests_are_still_known_after_a_restart_and_forgotten_once_they_are_gone() {
    let mut room = Room::new(0);
    let someone = room.enter_as_guest(1, Mood::Honest);
    let (ann, bob) = (room.enter(), room.enter());
    room.wait(5);
    room.restart();
    for who in 0..3 {
        room.reconnect(who);
    }
    room.wait(12);
    let device = room.phones[someone].device;
    assert_eq!(room.call.turns().last(), Some(&device));
    room.kick(&[someone]);
    room.wait(3);
    room.assert_together(&[ann, bob]);
    assert!(room.call.guests.is_empty());
}
