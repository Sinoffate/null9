//! Conversations between apps of different people, with a real group and a sealed file each.

mod common;

use common::{ANN, App, BO, DAY, NOW, PAIR, Server, TESS, person, talk};
use null9_call_keys::direct::{Kind, WhyRemoved};
use null9_messages::{Content, EntryKind, Error, Event, Next, Standing, State, Wait, What};

fn pair() -> (Server, uuid::Uuid, App, App) {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let mut tess = person(&mut server, TESS, 1).1.remove(0);
    let id = talk(&mut server, PAIR, &mut ann, &[&tess]);
    tess.run(&mut server, id);
    (server, id, ann, tess)
}

fn group() -> (Server, uuid::Uuid, App, App, App) {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let mut tess = person(&mut server, TESS, 1).1.remove(0);
    let mut bo = person(&mut server, BO, 1).1.remove(0);
    let id = talk(&mut server, Kind::Group, &mut ann, &[&tess, &bo]);
    tess.run(&mut server, id);
    bo.run(&mut server, id);
    (server, id, ann, tess, bo)
}

#[test]
fn two_people_with_two_devices_each_while_some_are_offline() {
    let mut server = Server::new();
    let (_, mut ann) = person(&mut server, ANN, 2);
    let (_, mut tess) = person(&mut server, TESS, 2);
    let mut phone = ann.remove(0);
    let mut laptop = ann.remove(0);
    let id = talk(&mut server, PAIR, &mut phone, &[&laptop, &tess[0], &tess[1]]);
    assert_eq!(phone.say(&mut server, id, "one"), Next::Nothing);
    laptop.run(&mut server, id);
    tess[1].run(&mut server, id);
    assert_eq!(tess[1].say(&mut server, id, "two"), Next::Nothing);
    assert_eq!(laptop.say(&mut server, id, "three"), Next::Nothing);
    assert_eq!(phone.say(&mut server, id, "four"), Next::Nothing);
    laptop.run(&mut server, id);
    for device in &mut tess {
        device.run(&mut server, id);
    }
    assert_eq!(tess[0].heard(), ["one", "two", "three", "four"]);
    assert_eq!(tess[1].heard(), ["one", "three", "four"]);
    assert_eq!(phone.heard(), ["two", "three"]);
    assert_eq!(laptop.heard(), ["one", "two", "four"]);
}

#[test]
fn whoever_loses_a_race_sends_the_message_once() {
    let (mut server, id, mut ann, mut tess) = pair();
    ann.messages.write(id, &Content::text("hello"), NOW).unwrap();
    let Next::Post(message) = ann.messages.next(id, NOW, false).unwrap() else { panic!() };
    assert!(matches!(message.what, What::Message { .. }));
    // Tess makes her first keys before that arrives.
    tess.say(&mut server, id, "first");
    assert_eq!(server.post(id, ann.identity, &message), None);
    ann.messages.stale(id).unwrap();
    assert_eq!(ann.messages.next(id, NOW, false).err(), Some(Error::NotCaughtUp));
    assert_eq!(ann.run(&mut server, id), Next::Nothing);
    tess.run(&mut server, id);
    assert_eq!(tess.heard(), ["hello"]);
    assert_eq!(ann.heard(), ["first"]);
}

#[test]
fn two_changes_at_once_end_with_one_and_both_messages() {
    let (mut server, id, mut ann, mut tess) = pair();
    ann.now = NOW + 8 * DAY;
    ann.messages.write(id, &Content::text("a"), NOW).unwrap();
    tess.messages.write(id, &Content::text("t"), NOW).unwrap();
    let Next::Post(by_ann) = ann.messages.next(id, ann.now, false).unwrap() else { panic!() };
    let Next::Post(by_tess) = tess.messages.next(id, NOW, false).unwrap() else { panic!() };
    assert!(matches!(by_ann.what, What::Commit { .. }));
    assert!(matches!(by_tess.what, What::Commit { .. }));
    assert!(server.post(id, tess.identity, &by_tess).is_some());
    assert!(server.post(id, ann.identity, &by_ann).is_none());
    ann.messages.stale(id).unwrap();
    ann.run(&mut server, id);
    tess.run(&mut server, id);
    ann.run(&mut server, id);
    assert_eq!((ann.heard(), tess.heard()), (vec!["t".to_owned()], vec!["a".to_owned()]));
}

#[test]
fn an_app_that_ends_anywhere_loses_and_doubles_nothing() {
    let (mut server, id, mut ann, mut tess) = pair();
    ann.now = NOW + 8 * DAY;
    ann.messages.write(id, &Content::text("hello"), NOW).unwrap();
    ann = ann.restart();
    // Once for the commit and once for the message, and it ends before and after each post.
    for _ in 0..2 {
        ann.read(&server, id).unwrap();
        let Next::Post(post) = ann.messages.next(id, ann.now, false).unwrap() else { panic!() };
        ann = ann.restart();
        ann.read(&server, id).unwrap();
        assert_eq!(ann.messages.next(id, ann.now, false).unwrap(), Next::Post(post.clone()));
        server.post(id, ann.identity, &post).unwrap();
        ann = ann.restart();
        tess = tess.restart();
        tess.read(&server, id).unwrap();
    }
    assert_eq!(ann.run(&mut server, id), Next::Nothing);
    assert_eq!(tess.heard(), ["hello"]);
}

#[test]
fn a_new_member_makes_new_keys_before_writing_and_not_each_time() {
    let (mut server, id, _, mut tess) = pair();
    let commits = |server: &Server| {
        server.lines[&id].entries.iter().filter(|entry| entry.kind == EntryKind::Commit).count()
    };
    assert_eq!(commits(&server), 1);
    tess.say(&mut server, id, "one");
    tess.say(&mut server, id, "two");
    assert_eq!(commits(&server), 2);
    tess.now += 7 * DAY + 1;
    tess.say(&mut server, id, "three");
    assert_eq!(commits(&server), 3);
}

#[test]
fn someone_who_leaves_reads_nothing_more() {
    let (mut server, id, mut ann, mut tess, mut bo) = group();
    bo.messages.leave(id).unwrap();
    assert_eq!(bo.run(&mut server, id), Next::Wait(Wait::Leaving));
    ann.say(&mut server, id, "secret");
    tess.run(&mut server, id);
    bo.run(&mut server, id);
    assert_eq!(tess.heard(), ["secret"]);
    assert!(bo.heard().is_empty());
    assert_eq!(bo.messages.state(id).unwrap(), State::Out);
    let gone = tess.events.iter().find_map(|event| match event {
        Event::Changed { gone, .. } if !gone.is_empty() => Some(gone.clone()),
        _ => None,
    });
    let gone = gone.unwrap();
    assert_eq!((gone[0].0.identity, gone[0].1), (bo.identity, WhyRemoved::Left));
}

#[test]
fn someone_who_is_taken_out_reads_nothing_more() {
    let (mut server, id, mut ann, mut tess, mut bo) = group();
    ann.messages.take_out(id, BO).unwrap();
    ann.run(&mut server, id);
    ann.say(&mut server, id, "secret");
    tess.run(&mut server, id);
    bo.run(&mut server, id);
    assert_eq!((tess.heard().len(), bo.heard().len()), (1, 0));
    assert_eq!(bo.messages.state(id).unwrap(), State::Out);
}

#[test]
fn nobody_can_be_taken_out_of_a_pair_or_brought_in() {
    let (mut server, id, mut ann, _) = pair();
    let bo = person(&mut server, BO, 1).1.remove(0);
    let refused = Err(Error::Rule(null9_call_keys::Error::NotAllowed));
    assert_eq!(ann.messages.take_out(id, TESS), refused);
    assert_eq!(ann.add(&mut server, id, &[bo.identity]), refused);
    // And it goes on as before.
    assert_eq!(ann.say(&mut server, id, "hello"), Next::Nothing);
}

#[test]
fn a_device_that_is_put_back_goes_on_without_any_sign() {
    let (mut server, id, mut ann, mut tess) = pair();
    server.lines.get_mut(&id).unwrap().entries.last_mut().unwrap();
    ann.say(&mut server, id, "lost");
    let bytes = server.lines[&id].entries.last().unwrap().data.clone();
    let line = server.lines.get_mut(&id).unwrap();
    line.entries.last_mut().unwrap().data[60] ^= 1;
    let number = server.last(id);
    let group_id = server.lines[&id].group_id;
    assert_eq!(tess.run(&mut server, id), Next::Wait(Wait::PutBack { group_id, number }));
    server.lines.get_mut(&id).unwrap().entries.last_mut().unwrap().data = bytes;
    assert_eq!(tess.run(&mut server, id), Next::Wait(Wait::PutBack { group_id, number }));
    server.remove(id, tess.identity);
    ann.read(&server, id).unwrap();
    ann.add(&mut server, id, &[tess.identity]).unwrap();
    ann.run(&mut server, id);
    assert_eq!(tess.say(&mut server, id, "back"), Next::Nothing);
    assert_eq!(ann.run(&mut server, id), Next::Nothing);
    assert_eq!(ann.heard(), ["back"]);
    ann.say(&mut server, id, "again");
    tess.run(&mut server, id);
    assert_eq!(tess.heard(), ["again"]);
}

#[test]
fn an_older_copy_of_the_file_sends_nothing() {
    let (mut server, id, mut ann, _) = pair();
    let old = ann.path.with_extension("old");
    ann = ann.restart();
    std::fs::copy(&ann.path, &old).unwrap();
    ann.say(&mut server, id, "one");
    let App { messages, identity, device_key, path, saved, events, now } = ann;
    drop(messages);
    std::fs::copy(&old, &path).unwrap();
    let messages =
        null9_messages::Messages::open(&path, &common::FILE_KEY, identity, &saved).unwrap();
    let mut ann = App { messages, identity, device_key, path, saved, events, now };
    ann.messages.write(id, &Content::text("two"), NOW).unwrap();
    assert_eq!(ann.messages.next(id, NOW, false).err(), Some(Error::NotCaughtUp));
    assert!(matches!(ann.run(&mut server, id), Next::Wait(Wait::PutBack { .. })));
}

#[test]
fn a_message_that_is_held_back_is_noticed() {
    let (mut server, id, mut ann, mut tess, mut bo) = group();
    ann.say(&mut server, id, "one");
    bo.run(&mut server, id);
    ann.say(&mut server, id, "two");
    // The server keeps "one" from Tess and numbers what follows as if nothing were missing.
    let line = server.lines.get_mut(&id).unwrap();
    line.entries.remove(1);
    line.entries[1].number -= 1;
    tess.run(&mut server, id);
    assert_eq!(tess.heard(), ["two"]);
    assert!(tess.events.iter().any(|event| matches!(event, Event::Message { missing: 1, .. })));
    assert!(!bo.events.iter().any(|event| matches!(event, Event::Message { missing: 1.., .. })));
}

#[test]
fn a_gap_in_the_numbers_is_asked_for_again() {
    let (mut server, id, mut ann, mut tess) = pair();
    ann.say(&mut server, id, "one");
    ann.say(&mut server, id, "two");
    let last = server.lines[&id].entries.last().unwrap().clone();
    let next = tess.messages.number(id).unwrap().unwrap() + 1;
    assert_eq!(tess.messages.receive(id, &[last], NOW).err(), Some(Error::Gap(next)));
    // One transaction takes all of it or nothing, so "one" can still be opened afterwards.
    let entries = &server.lines[&id].entries;
    let mut far = common::Line::after(entries.last().unwrap());
    far.number += 1;
    let with_gap: Vec<_> =
        entries.iter().filter(|entry| entry.number >= next).cloned().chain([far]).collect();
    assert!(matches!(tess.messages.receive(id, &with_gap, NOW).err(), Some(Error::Gap(_))));
    assert_eq!(tess.messages.number(id).unwrap(), Some(next - 1));
    tess.run(&mut server, id);
    assert_eq!(tess.heard(), ["one", "two"]);
}

#[test]
fn an_erased_message_leaves_a_sign_and_no_gap() {
    let (mut server, id, mut ann, mut tess) = pair();
    ann.say(&mut server, id, "one");
    ann.say(&mut server, id, "two");
    let entries = &mut server.lines.get_mut(&id).unwrap().entries;
    let at = entries.len() - 2;
    let (from, nonce, data) = (None, None, vec![]);
    entries[at] =
        null9_messages::Entry { kind: EntryKind::Erased, from, nonce, data, ..entries[at].clone() };
    tess.run(&mut server, id);
    assert_eq!(tess.heard(), ["two"]);
    assert!(tess.events.iter().any(|event| matches!(event, Event::Erased { .. })));
    assert!(!tess.events.iter().any(|event| matches!(event, Event::Message { missing: 1.., .. })));
}

#[test]
fn a_group_lives_longer_than_the_key_packages_in_it() {
    // Tess joins and never writes, so her entry keeps the lifetime of her key package. Her
    // package here ran out long ago for whoever joins or reads later.
    let (mut server, id, mut ann, mut tess, _) = group();
    let bytes = server.lines[&id].entries[0].clone();
    assert_eq!(bytes.kind, EntryKind::Commit);
    ann.say(&mut server, id, "hello");
    tess.run(&mut server, id);
    assert_eq!(tess.heard(), ["hello"]);
}

#[test]
fn an_unknown_kind_is_kept_and_harms_nothing() {
    let (mut server, id, mut ann, mut tess) = pair();
    ann.messages.write_raw(id, "sparkle", serde_json::json!({ "glitter": 3 }), true, NOW).unwrap();
    ann.run(&mut server, id);
    ann.say(&mut server, id, "hello");
    tess.run(&mut server, id);
    assert_eq!(tess.heard(), ["hello"]);
    let unknown = |event: &Event| matches!(event, Event::Message { content: None, .. });
    assert!(tess.events.iter().any(unknown));
}

#[test]
fn a_lost_group_is_made_again_with_the_same_people() {
    let (mut server, id, mut ann, mut tess, mut bo) = group();
    ann.say(&mut server, id, "before");
    let offered = [server.offer(tess.identity), server.offer(bo.identity)];
    let new = ann.messages.start_again(id, &offered, server.key()).unwrap();
    let last = server.last(id) + 1_000_000;
    server.put_group(id, ann.identity, Kind::Group, &new, last);
    ann.messages.started(new.nonce, id, new.group_id, last, NOW).unwrap();
    assert_eq!(ann.say(&mut server, id, "after"), Next::Nothing);
    tess.run(&mut server, id);
    bo.run(&mut server, id);
    assert_eq!((tess.heard(), bo.heard()), (vec!["after".to_owned()], vec!["after".to_owned()]));
}

#[test]
fn a_new_group_never_brings_back_someone_who_left() {
    let (mut server, id, mut ann, mut tess, bo) = group();
    ann.messages.take_out(id, BO).unwrap();
    ann.run(&mut server, id);
    // A server that was restored from a backup still has Bo in its list.
    let offered = [server.offer(tess.identity), server.offer(bo.identity)];
    let new = ann.messages.start_again(id, &offered, server.key()).unwrap();
    let last = server.last(id) + 1_000_000;
    server.put_group(id, ann.identity, Kind::Group, &new, last);
    ann.messages.started(new.nonce, id, new.group_id, last, NOW).unwrap();
    tess.run(&mut server, id);
    assert_eq!(ann.say(&mut server, id, "without Bo"), Next::Nothing);
    tess.run(&mut server, id);
    assert_eq!(tess.heard(), ["without Bo"]);
    let there = ann.messages.members(id).unwrap();
    assert!(there.iter().all(|(one, _)| one.identity.user != BO));
}

/// Bo was taken out, and then his app makes the new group after the server lost the old one.
fn brought_back(who: impl Fn(&mut App, &App)) -> (Server, uuid::Uuid, App, App, App) {
    let (mut server, id, mut ann, mut tess, mut bo) = group();
    who(&mut ann, &bo);
    ann.messages.take_out(id, BO).unwrap();
    ann.run(&mut server, id);
    tess.run(&mut server, id);
    let offered = [server.offer(ann.identity), server.offer(tess.identity)];
    let new = bo.messages.start(Kind::Group, &offered, server.key()).unwrap();
    let last = server.last(id) + 1_000_000;
    server.put_group(id, bo.identity, Kind::Group, &new, last);
    bo.messages.started(new.nonce, id, new.group_id, last, NOW).unwrap();
    bo.run(&mut server, id);
    (server, id, ann, tess, bo)
}

fn standing_of_bo(app: &App, id: uuid::Uuid) -> Option<Standing> {
    let there = app.messages.members(id).unwrap();
    there.iter().find(|(one, _)| one.identity.user == BO).map(|(_, standing)| *standing)
}

#[test]
fn whoever_was_taken_out_and_makes_the_new_group_hears_nothing() {
    let (mut server, id, mut ann, mut tess, mut bo) = brought_back(|_, _| {});
    assert_eq!(tess.say(&mut server, id, "secret"), Next::Wait(Wait::Held));
    assert_eq!(ann.say(&mut server, id, "secret"), Next::Wait(Wait::Held));
    assert_eq!(standing_of_bo(&ann, id), Some(Standing::Returned));
    bo.run(&mut server, id);
    assert!(bo.heard().is_empty());
    // Until someone decides, no other device of his comes in either.
    assert!(ann.messages.has_left(id, BO).unwrap());

    ann.messages.take_out(id, BO).unwrap();
    assert_eq!(ann.run(&mut server, id), Next::Nothing);
    assert_eq!(tess.run(&mut server, id), Next::Nothing);
    ann.run(&mut server, id);
    assert_eq!((tess.heard(), ann.heard()), (vec!["secret".to_owned()], vec!["secret".to_owned()]));
    let _ = bo.read(&server, id);
    assert!(bo.heard().is_empty());
}

#[test]
fn a_verified_person_who_was_taken_out_is_held_back_too() {
    let (mut server, id, mut ann, ..) =
        brought_back(|ann, bo| ann.messages.set_verified(&[(BO, bo.device_key.clone())]).unwrap());
    assert_eq!(ann.say(&mut server, id, "secret"), Next::Wait(Wait::Held));
    assert_eq!(standing_of_bo(&ann, id), Some(Standing::Returned));
}

#[test]
fn someone_who_is_back_may_stay_if_the_person_says_so() {
    let (mut server, id, mut ann, _, mut bo) = brought_back(|_, _| {});
    let mut ann = {
        ann.run(&mut server, id);
        ann.restart()
    };
    assert_eq!(ann.say(&mut server, id, "welcome back"), Next::Wait(Wait::Held));
    ann.messages.send_anyway(id, bo.identity, &bo.device_key).unwrap();
    assert_eq!(standing_of_bo(&ann, id), Some(Standing::NotCompared));
    assert_eq!(ann.run(&mut server, id), Next::Nothing);
    bo.run(&mut server, id);
    assert_eq!(bo.heard(), ["welcome back"]);
    assert!(!ann.messages.has_left(id, BO).unwrap());
}

/// The server loses the group once more, and Bo's app makes the next one too.
fn bo_starts_again(server: &mut Server, id: uuid::Uuid, bo: &mut App, others: &[&App]) {
    bo.run(server, id);
    let offered: Vec<_> = others.iter().map(|app| server.offer(app.identity)).collect();
    let new = bo.messages.start_again(id, &offered, server.key()).unwrap();
    let last = server.last(id) + 1_000_000;
    server.put_group(id, bo.identity, Kind::Group, &new, last);
    bo.messages.started(new.nonce, id, new.group_id, last, NOW).unwrap();
    bo.run(server, id);
}

#[test]
fn only_the_person_ends_the_question_about_someone_who_is_back() {
    let (mut server, id, mut ann, mut tess, mut bo) = brought_back(|_, _| {});
    ann.run(&mut server, id);
    tess.run(&mut server, id);
    ann.messages.send_anyway(id, bo.identity, &bo.device_key).unwrap();
    bo_starts_again(&mut server, id, &mut bo, &[&ann, &tess]);
    assert_eq!(tess.say(&mut server, id, "secret"), Next::Wait(Wait::Held));
    assert_eq!(standing_of_bo(&tess, id), Some(Standing::Returned));
    assert_eq!(ann.say(&mut server, id, "to everyone"), Next::Nothing, "Ann has decided");
}

#[test]
fn a_new_group_leaves_out_someone_who_is_back_undecided() {
    let (mut server, id, mut ann, tess, bo) = brought_back(|_, _| {});
    ann.run(&mut server, id);
    let offered = [server.offer(tess.identity), server.offer(bo.identity)];
    let new = ann.messages.start_again(id, &offered, server.key()).unwrap();
    let last = server.last(id) + 1_000_000;
    server.put_group(id, ann.identity, Kind::Group, &new, last);
    ann.messages.started(new.nonce, id, new.group_id, last, NOW).unwrap();
    assert_eq!(ann.say(&mut server, id, "without Bo"), Next::Nothing);
    assert_eq!(standing_of_bo(&ann, id), None);
    assert!(ann.messages.has_left(id, BO).unwrap());
}

#[test]
fn it_is_known_who_left_until_someone_adds_them_again() {
    let (mut server, id, mut ann, mut tess, mut bo) = group();
    assert!(!ann.messages.has_left(id, BO).unwrap());
    bo.messages.leave(id).unwrap();
    bo.run(&mut server, id);
    ann.say(&mut server, id, "Bo is out now");
    tess.run(&mut server, id);
    assert!(ann.messages.has_left(id, BO).unwrap());
    assert!(tess.messages.has_left(id, BO).unwrap());
    ann.add(&mut server, id, &[bo.identity]).unwrap();
    ann.run(&mut server, id);
    tess.run(&mut server, id);
    assert!(!tess.messages.has_left(id, BO).unwrap());
    ann.messages.take_out(id, BO).unwrap();
    ann.run(&mut server, id);
    tess.run(&mut server, id);
    assert!(tess.messages.has_left(id, BO).unwrap());
}

#[test]
fn someone_whose_last_device_the_server_took_out_has_not_left() {
    let (mut server, id, mut ann, _, bo) = group();
    server.remove(id, bo.identity);
    ann.say(&mut server, id, "Bo has no device now");
    assert!(ann.messages.members(id).unwrap().iter().all(|(one, _)| one.identity.user != BO));
    assert!(!ann.messages.has_left(id, BO).unwrap());
}

#[test]
fn a_broken_rule_stops_everything_until_the_person_decides() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let mut tess = person(&mut server, TESS, 1).1.remove(0);
    let bo = person(&mut server, BO, 1).1.remove(0);
    let id = talk(&mut server, PAIR, &mut ann, &[&tess]);
    // Tess's app is changed: it takes the pair for a group, and brings Bo in.
    server.lines.get_mut(&id).unwrap().kind = Kind::Group;
    tess.run(&mut server, id);
    tess.add(&mut server, id, &[bo.identity]).unwrap();
    let Next::Post(post) = tess.messages.next(id, NOW, false).unwrap() else { panic!() };
    let What::Commit { commit, .. } = post.what else { panic!() };
    let mut entry = common::Line::after(server.lines[&id].entries.last().unwrap());
    entry.data = commit;
    entry.epoch = post.epoch;
    entry.from = Some(tess.identity);
    let number = entry.number;
    let events = ann.messages.receive(id, &[entry], NOW).unwrap();
    assert!(matches!(events[..], [Event::NotPrivate { .. }]));
    assert_eq!(ann.say(&mut server, id, "secret"), Next::Wait(Wait::NotPrivate));
    let offered = [server.offer(tess.identity)];
    let again = ann.messages.start_again(id, &offered, server.key());
    assert_eq!(again.err(), Some(Error::NotPrivate));

    ann.messages.try_again(id).unwrap();
    let group_id = server.lines[&id].group_id;
    let next = ann.messages.next(id, NOW, false).unwrap();
    assert_eq!(next, Next::Wait(Wait::PutBack { group_id, number }));
}

#[test]
fn what_the_server_refuses_for_good_blocks_nothing() {
    let (mut server, id, mut ann, mut tess) = pair();
    ann.messages.write(id, &Content::text("never"), NOW).unwrap();
    let Next::Post(post) = ann.messages.next(id, NOW, false).unwrap() else { panic!() };
    ann.messages.refused(id, post.nonce).unwrap();
    assert_eq!(ann.say(&mut server, id, "hello"), Next::Nothing);
    tess.run(&mut server, id);
    assert_eq!(tess.heard(), ["hello"]);
}

#[test]
fn a_message_that_arrived_before_being_put_back_goes_out_once() {
    let (mut server, id, mut ann, mut tess) = pair();
    ann.messages.write(id, &Content::text("once"), NOW).unwrap();
    let Next::Post(post) = ann.messages.next(id, NOW, false).unwrap() else { panic!() };
    server.post(id, ann.identity, &post).unwrap();
    // The answer is lost, and the server takes Ann's device out and Tess puts it back.
    server.remove(id, ann.identity);
    tess.read(&server, id).unwrap();
    tess.add(&mut server, id, &[ann.identity]).unwrap();
    tess.run(&mut server, id);
    assert_eq!(ann.run(&mut server, id), Next::Nothing);
    tess.run(&mut server, id);
    assert_eq!(tess.heard(), ["once"]);
}

#[test]
fn nobody_can_block_a_message_by_using_its_id() {
    let (mut server, id, mut ann, mut tess) = pair();
    let first = ann.messages.write(id, &Content::text("mine"), NOW).unwrap();
    let Next::Post(post) = ann.messages.next(id, NOW, false).unwrap() else { panic!() };
    server.post(id, ann.identity, &post).unwrap();
    server.remove(id, ann.identity);
    tess.read(&server, id).unwrap();
    tess.add(&mut server, id, &[ann.identity]).unwrap();
    // Ann is back and reads Tess's copy before she knows that hers had arrived.
    let body = serde_json::json!({ "body": "not mine", "id": first });
    tess.messages.write_raw(id, "text", body, false, NOW).unwrap();
    assert_eq!(tess.run(&mut server, id), Next::Nothing);
    assert_eq!(ann.run(&mut server, id), Next::Nothing);
    assert_eq!(ann.heard(), ["not mine"]);
    assert_eq!(ann.say(&mut server, id, "more"), Next::Nothing);
}

#[test]
fn a_message_keeps_the_id_that_the_app_chose() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let mut tess = person(&mut server, TESS, 1).1.remove(0);
    let id = talk(&mut server, PAIR, &mut ann, &[&tess]);
    let message = uuid::Uuid::new_v4();
    let write = |ann: &mut App| {
        ann.messages.write_as(id, message, &Content::text("chosen"), NOW).unwrap();
        ann.messages.outgoing(id).unwrap()
    };
    assert_eq!(write(&mut ann)[0].id, message);
    // An app that isn't sure whether it did that before a crash does it again.
    assert_eq!(write(&mut ann).len(), 1);
    ann.run(&mut server, id);
    assert!(write(&mut ann).is_empty());
    tess.run(&mut server, id);
    for app in [&ann, &tess] {
        assert!(app.messages.message(id, message).unwrap().is_some());
    }
}

#[test]
fn a_message_whose_place_ended_comes_once() {
    let mut server = Server::new();
    let (_, mut ann) = person(&mut server, ANN, 1);
    let (_, mut tess) = person(&mut server, TESS, 2);
    let ann = &mut ann[0];
    let id = talk(&mut server, PAIR, ann, &[&tess[0], &tess[1]]);
    ann.say(&mut server, id, "Hello");
    for app in &mut tess {
        app.run(&mut server, id);
    }

    // It takes a place, and the contents reach only one of the two devices.
    ann.messages.write(id, &Content::text("Once"), NOW).unwrap();
    ann.read(&server, id).unwrap();
    let Next::Post(first) = ann.messages.next(id, NOW, false).unwrap() else { panic!() };
    let number = server.post(id, ann.identity, &first).unwrap();
    ann.messages.accepted(id, first.nonce, number, NOW).unwrap();
    let What::Message { message: sealed, .. } = &first.what else { panic!() };
    assert_eq!(ann.messages.sealed(id, first.nonce).unwrap().as_ref(), Some(sealed));
    tess[0].read(&server, id).unwrap();
    assert_eq!(tess[0].heard(), ["Hello", "Once"]);

    let place = server.lines.get_mut(&id).unwrap().entries.last_mut().unwrap();
    (place.kind, place.data) = (EntryKind::Ended, vec![]);
    ann.read(&server, id).unwrap();
    assert_eq!(ann.messages.sealed(id, first.nonce).unwrap(), None);
    // The server forgets the nonce of a place that ended.
    server.lines.get_mut(&id).unwrap().entries.last_mut().unwrap().nonce = None;
    let Next::Post(second) = ann.messages.next(id, NOW, false).unwrap() else { panic!() };
    assert_eq!(second.nonce, first.nonce);
    assert_ne!(second.what, first.what);

    ann.run(&mut server, id);
    ann.say(&mut server, id, "Twice");
    for app in &mut tess {
        app.run(&mut server, id);
        assert_eq!(app.heard(), ["Hello", "Once", "Twice"]);
        let is_missing =
            |event: &Event| matches!(event, Event::Message { missing, .. } if *missing > 0);
        assert!(!app.events.iter().any(is_missing));
    }
    assert!(ann.messages.outgoing(id).unwrap().is_empty());
}
