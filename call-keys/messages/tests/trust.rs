//! Whose device is whose: what a dishonest server, or someone with a stolen password, tries,
//! and that nothing is sent then.

mod common;

use common::{ANN, App, BO, NOW, PAIR, Server, TESS, approve, person, talk};
use null9_call_keys::{Call, Error as Rule, direct::Kind};
use null9_messages::{Content, Error, Event, Joining, Next, Standing, Wait};

/// How one app sees a device in a conversation.
fn seen(app: &App, id: uuid::Uuid, other: &App) -> Standing {
    let members = app.messages.members(id).unwrap();
    members.into_iter().find(|(member, _)| member.identity == other.identity).unwrap().1
}

/// Ann and Tess with one device each, in a conversation.
fn pair() -> (Server, uuid::Uuid, uuid::Uuid, App, App) {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let (own, mut tess) = person(&mut server, TESS, 1);
    let mut tess = tess.remove(0);
    let id = talk(&mut server, PAIR, &mut ann, &[&tess]);
    tess.run(&mut server, id);
    (server, id, own, ann, tess)
}

#[test]
fn a_device_that_its_person_added_is_confirmed_and_quiet() {
    let (mut server, id, own, mut ann, mut tess) = pair();
    let mut laptop = App::new(TESS);
    server.stock(&mut laptop);
    approve(&mut server, own, &mut tess, &mut laptop);
    tess.add(&mut server, id, &[laptop.identity]).unwrap();
    tess.run(&mut server, id);
    assert_eq!(ann.say(&mut server, id, "hello"), Next::Nothing);
    assert_eq!(seen(&ann, id, &laptop), Standing::Confirmed);
    assert_eq!(seen(&ann, id, &tess), Standing::NotCompared);
    laptop.run(&mut server, id);
    assert_eq!(laptop.heard(), ["hello"]);
    assert_eq!(seen(&laptop, id, &tess), Standing::Own);
}

#[test]
fn a_device_that_someone_else_added_stops_sending_on_every_app() {
    let (mut server, id, _, mut ann, mut tess) = pair();
    let mut bad = App::new(TESS);
    server.stock(&mut bad);
    ann.add(&mut server, id, &[bad.identity]).unwrap();
    ann.run(&mut server, id);
    assert_eq!(ann.say(&mut server, id, "secret"), Next::Wait(Wait::Held));
    assert_eq!(seen(&ann, id, &bad), Standing::Unvouched { only_codes: false });
    // Tess's own app doesn't know it, and there is no "send anyway" there.
    assert_eq!(tess.say(&mut server, id, "secret"), Next::Wait(Wait::Held));
    assert_eq!(seen(&tess, id, &bad), Standing::OwnUnknown);
    let anyway = tess.messages.send_anyway(id, bad.identity, &bad.device_key);
    assert_eq!(anyway, Err(Error::OnlyCodes));
    bad.run(&mut server, id);
    assert!(bad.heard().is_empty());

    // Ann decides to go on, and Tess takes it out.
    ann.messages.send_anyway(id, bad.identity, &bad.device_key).unwrap();
    assert_eq!(ann.run(&mut server, id), Next::Nothing);
    tess.messages.remove_own(id, &[bad.identity.session]).unwrap();
    assert_eq!(tess.run(&mut server, id), Next::Nothing);
    assert!(bad.messages.state(id).is_ok());
    ann.run(&mut server, id);
    assert_eq!(ann.heard(), ["secret"]);
}

#[test]
fn if_the_person_was_verified_only_codes_open_it() {
    let (mut server, id, _, mut ann, mut tess) = pair();
    tess.run(&mut server, id);
    assert_eq!(
        ann.messages.code(id, tess.identity).unwrap(),
        tess.messages.code(id, ann.identity).unwrap()
    );
    ann.messages.compared(id, tess.identity, &tess.device_key).unwrap();
    assert_eq!(seen(&ann, id, &tess), Standing::Verified);
    let mut new = App::new(TESS);
    server.stock(&mut new);
    ann.add(&mut server, id, &[new.identity]).unwrap();
    ann.run(&mut server, id);
    assert_eq!(seen(&ann, id, &new), Standing::Unvouched { only_codes: true });
    let anyway = ann.messages.send_anyway(id, new.identity, &new.device_key);
    assert_eq!(anyway, Err(Error::OnlyCodes));
    new.run(&mut server, id);
    ann.messages.compared(id, new.identity, &new.device_key).unwrap();
    assert_eq!(ann.say(&mut server, id, "hello"), Next::Nothing);
}

#[test]
fn a_device_never_seen_of_someone_verified_holds_the_first_message() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let (_, mut tess) = person(&mut server, TESS, 2);
    let mut laptop = tess.remove(1);
    let mut phone = tess.remove(0);
    ann.messages.set_verified(&[(TESS, phone.device_key.clone())]).unwrap();
    let id = talk(&mut server, PAIR, &mut ann, &[&phone, &laptop]);
    assert_eq!(ann.say(&mut server, id, "hello"), Next::Wait(Wait::Held));
    // The laptop vouching for itself, or being vouched for by nobody that counts, is nothing.
    laptop.run(&mut server, id);
    assert_eq!(ann.run(&mut server, id), Next::Wait(Wait::Held));
    // The verified phone says that the laptop is Tess's, without anyone comparing again.
    phone.run(&mut server, id);
    assert_eq!(ann.run(&mut server, id), Next::Nothing);
    assert_eq!(seen(&ann, id, &laptop), Standing::Confirmed);
}

#[test]
fn an_unvouched_device_vouches_for_nobody() {
    let (mut server, id, _, mut ann, tess) = pair();
    let mut bad = App::new(TESS);
    server.stock(&mut bad);
    let (_, mut worse) = person(&mut server, TESS, 1);
    let mut worse = worse.remove(0);
    ann.add(&mut server, id, &[bad.identity]).unwrap();
    ann.run(&mut server, id);
    bad.run(&mut server, id);
    // A changed app would not ask its person first.
    bad.messages.trust_without_asking(TESS, &tess.device_key);
    bad.messages.trust_without_asking(TESS, &worse.device_key);
    bad.add(&mut server, id, &[worse.identity]).unwrap();
    bad.run(&mut server, id);
    ann.run(&mut server, id);
    worse.run(&mut server, id);
    assert_eq!(seen(&ann, id, &worse), Standing::Unvouched { only_codes: false });
}

#[test]
fn being_put_back_hides_no_device_that_came_meanwhile() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let tess = person(&mut server, TESS, 1).1.remove(0);
    let mut bo = person(&mut server, BO, 1).1.remove(0);
    let id = talk(&mut server, Kind::Group, &mut ann, &[&tess, &bo]);
    bo.run(&mut server, id);
    server.remove(id, ann.identity);
    let mut bad = App::new(TESS);
    server.stock(&mut bad);
    bo.read(&server, id).unwrap();
    bo.add(&mut server, id, &[bad.identity]).unwrap();
    bo.run(&mut server, id);
    bo.add(&mut server, id, &[ann.identity]).unwrap();
    bo.run(&mut server, id);
    assert_eq!(ann.say(&mut server, id, "secret"), Next::Wait(Wait::Held));
    assert_eq!(seen(&ann, id, &bad), Standing::Unvouched { only_codes: false });
    assert_eq!(seen(&ann, id, &bo), Standing::NotCompared);
}

#[test]
fn nobody_adds_their_devices_while_sending_is_held_back() {
    let (mut server, id, own, mut ann, _) = pair();
    let mut bad = App::new(TESS);
    server.stock(&mut bad);
    ann.add(&mut server, id, &[bad.identity]).unwrap();
    ann.run(&mut server, id);
    let mut laptop = App::new(ANN);
    server.stock(&mut laptop);
    ann.messages.trust_without_asking(ANN, &laptop.device_key);
    assert_eq!(ann.add(&mut server, id, &[laptop.identity]), Err(Error::Held));
    let _ = own;
}

#[test]
fn an_app_adds_only_devices_that_its_person_approved() {
    let (mut server, id, _, mut ann, tess) = pair();
    let mut bad = App::new(ANN);
    server.stock(&mut bad);
    assert_eq!(ann.add(&mut server, id, &[bad.identity]), Err(Error::NotApproved));
    let offered = [server.offer(tess.identity), server.offer(bad.identity)];
    let new = ann.messages.start(PAIR, &offered, server.key());
    assert_eq!(new.err(), Some(Error::NotApproved));
}

#[test]
fn the_codes_differ_if_the_server_swaps_the_device() {
    let mut server = Server::new();
    let (own, mut ann) = person(&mut server, ANN, 1);
    let mut phone = ann.remove(0);
    let mut laptop = App::new(ANN);
    server.stock(&mut laptop);
    // The server puts a device of its own between them, with the same name on each side.
    let mut false_laptop = App::new(ANN);
    server.stock(&mut false_laptop);
    phone.add(&mut server, own, &[false_laptop.identity]).unwrap();
    phone.run(&mut server, own);
    let shown = phone.messages.code(own, false_laptop.identity).unwrap();

    let mut false_phone = App::new(ANN);
    server.stock(&mut false_phone);
    let new = false_phone.messages.start(Kind::Own(ANN), &[], server.key()).unwrap();
    let false_own = server.create(false_phone.identity, Kind::Own(ANN), &new);
    false_phone.messages.started(new.nonce, false_own, new.group_id, 0, NOW).unwrap();
    false_phone.read(&server, false_own).unwrap();
    false_phone.add(&mut server, false_own, &[laptop.identity]).unwrap();
    false_phone.run(&mut server, false_own);
    laptop.run(&mut server, false_own);
    assert_ne!(laptop.messages.code(false_own, false_phone.identity).unwrap(), shown);
}

#[test]
fn a_waiting_device_changes_nothing_in_the_own_group() {
    let mut server = Server::new();
    let (own, mut apps) = person(&mut server, ANN, 2);
    let mut waiting = App::new(ANN);
    server.stock(&mut waiting);
    apps[0].add(&mut server, own, &[waiting.identity]).unwrap();
    apps[0].run(&mut server, own);
    waiting.run(&mut server, own);
    let laptop = apps[1].identity.session;
    assert_eq!(waiting.messages.remove_own(own, &[laptop]), Err(Error::NotApproved));
    // A changed app does it anyway, and a dishonest server passes it on.
    waiting.messages.trust_without_asking(ANN, &waiting.device_key.clone());
    waiting.messages.remove_own(own, &[laptop]).unwrap();
    waiting.run(&mut server, own);
    assert_eq!(apps[0].run(&mut server, own), Next::Wait(Wait::NotPrivate));
}

#[test]
fn a_new_device_learns_of_the_others_only_once_its_person_compared() {
    let mut server = Server::new();
    let (own, mut apps) = person(&mut server, ANN, 2);
    let mut new = App::new(ANN);
    server.stock(&mut new);
    apps[0].add(&mut server, own, &[new.identity]).unwrap();
    apps[0].run(&mut server, own);
    apps[0].messages.compared(own, new.identity, &new.device_key).unwrap();
    apps[0].messages.approve(own, new.identity, NOW).unwrap();
    apps[0].run(&mut server, own);
    new.run(&mut server, own);
    assert_eq!(seen(&new, own, &apps[1]), Standing::OwnUnknown);
    assert_eq!(seen(&new, own, &apps[0]), Standing::OwnUnknown);
    new.messages.compared(own, apps[0].identity, &apps[0].device_key).unwrap();
    assert_eq!(seen(&new, own, &apps[1]), Standing::Own);
    apps[1].run(&mut server, own);
    assert_eq!(seen(&apps[1], own, &new), Standing::Own);
}

#[test]
fn a_revoked_device_that_comes_back_counts_as_nobodys() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let (own, mut tess) = person(&mut server, TESS, 2);
    let mut lost = tess.remove(1);
    let mut phone = tess.remove(0);
    let id = talk(&mut server, PAIR, &mut ann, &[&phone, &lost]);
    phone.run(&mut server, id);
    lost.run(&mut server, id);
    ann.run(&mut server, id);
    ann.messages.compared(id, lost.identity, &lost.device_key).unwrap();

    phone.messages.revoke(own, &lost.device_key, NOW, false).unwrap();
    phone.messages.remove_own(own, &[lost.identity.session]).unwrap();
    phone.run(&mut server, own);
    phone.messages.remove_own(id, &[lost.identity.session]).unwrap();
    phone.run(&mut server, id);
    ann.run(&mut server, id);
    let revoked = |event: &Event| matches!(event, Event::Revoked { user, .. } if *user == TESS);
    assert!(ann.events.iter().any(revoked));
    assert_eq!(ann.say(&mut server, id, "fine"), Next::Nothing);

    server.stock(&mut lost);
    ann.add(&mut server, id, &[lost.identity]).unwrap();
    ann.run(&mut server, id);
    assert!(matches!(seen(&ann, id, &lost), Standing::Unvouched { .. }));
    assert_eq!(ann.say(&mut server, id, "secret"), Next::Wait(Wait::Held));
    phone.run(&mut server, id);
    assert_eq!(seen(&phone, id, &lost), Standing::OwnUnknown);
}

#[test]
fn a_server_that_ends_a_sign_in_revokes_nothing() {
    let (mut server, id, _, mut ann, mut tess) = pair();
    server.remove(id, tess.identity);
    ann.read(&server, id).unwrap();
    ann.add(&mut server, id, &[tess.identity]).unwrap();
    assert_eq!(ann.say(&mut server, id, "hello"), Next::Nothing);
    tess.run(&mut server, id);
    assert_eq!(tess.heard(), ["hello"]);
}

#[test]
fn the_same_device_in_a_new_sign_in_needs_no_code() {
    let (mut server, id, _, mut ann, tess) = pair();
    let App { messages, identity, device_key, path, saved, now, .. } = tess;
    drop(messages);
    server.remove(id, identity);
    let identity = null9_call_keys::Identity { session: uuid::Uuid::new_v4(), ..identity };
    let messages =
        null9_messages::Messages::open(&path, &common::FILE_KEY, identity, &saved).unwrap();
    let mut tess = App { messages, identity, device_key, path, saved, events: vec![], now };
    server.stock(&mut tess);
    ann.read(&server, id).unwrap();
    ann.add(&mut server, id, &[tess.identity]).unwrap();
    assert_eq!(ann.say(&mut server, id, "hello"), Next::Nothing);
    assert_eq!(tess.say(&mut server, id, "back"), Next::Nothing);
    assert_eq!(tess.heard(), ["hello"]);
}

#[test]
fn a_kind_for_the_own_group_means_nothing_from_someone_else() {
    let (mut server, id, _, mut ann, mut tess) = pair();
    let mut bad = App::new(ANN);
    server.stock(&mut bad);
    let content = serde_json::json!({
        "user_id": ANN, "session_id": bad.identity.session,
        "device_key": null9_messages::base64(&bad.device_key),
    });
    tess.messages.write_raw(id, "device_approved", content, true, NOW).unwrap();
    tess.run(&mut server, id);
    ann.run(&mut server, id);
    assert_eq!(ann.add(&mut server, id, &[bad.identity]), Err(Error::NotApproved));
    // Nor can Tess say that a device is Ann's.
    let content = serde_json::json!({ "device_keys": [null9_messages::base64(&bad.device_key)] });
    tess.messages.write_raw(id, "my_devices", content, true, NOW).unwrap();
    tess.run(&mut server, id);
    ann.run(&mut server, id);
    assert_eq!(ann.add(&mut server, id, &[bad.identity]), Err(Error::NotApproved));
    assert!(ann.messages.write(id, &Content::Nothing, NOW).is_ok());
}

#[test]
fn a_device_in_a_new_own_group_waits_like_a_new_one() {
    let mut server = Server::new();
    let (own, mut apps) = person(&mut server, ANN, 2);
    let mut laptop = apps.remove(1);
    let mut lost = apps.remove(0);
    // Ann starts over on a new phone, which has never seen the laptop.
    let mut phone = App::new(ANN);
    server.stock(&mut phone);
    let new = phone.messages.start(Kind::Own(ANN), &[], server.key()).unwrap();
    let again = server.create(phone.identity, Kind::Own(ANN), &new);
    phone.messages.started(new.nonce, again, new.group_id, 0, NOW).unwrap();
    phone.run(&mut server, again);
    phone.add(&mut server, again, &[laptop.identity]).unwrap();
    phone.run(&mut server, again);
    laptop.run(&mut server, again);
    laptop.messages.compared(again, phone.identity, &phone.device_key).unwrap();
    // The word of the lost phone from the old group is worth nothing here.
    let session = phone.identity.session;
    assert_eq!(laptop.messages.remove_own(again, &[session]), Err(Error::NotApproved));
    phone.messages.compared(again, laptop.identity, &laptop.device_key).unwrap();
    phone.messages.approve(again, laptop.identity, NOW).unwrap();
    phone.run(&mut server, again);
    laptop.run(&mut server, again);
    assert_eq!(laptop.messages.remove_own(again, &[session]), Ok(()));
    lost.run(&mut server, own);
}

#[test]
fn a_revoked_device_did_no_wrong_before_that() {
    let mut server = Server::new();
    let (own, mut tess) = person(&mut server, TESS, 3);
    let mut tablet = tess.remove(2);
    let mut lost = tess.remove(1);
    let mut phone = tess.remove(0);
    let id = talk(&mut server, PAIR, &mut phone, &[&tablet, &lost]);
    // The device that is lost later adds one more, as it may.
    let mut watch = App::new(TESS);
    server.stock(&mut watch);
    lost.add(&mut server, own, &[watch.identity]).unwrap();
    lost.run(&mut server, own);
    let _ = phone.messages.caught_up(own, server.last(own));
    let revoked = phone.messages.revoke(own, &lost.device_key, NOW, false);
    assert_eq!(revoked, Err(Error::NotCaughtUp));
    phone.run(&mut server, own);
    phone.messages.revoke(own, &lost.device_key, NOW, false).unwrap();
    phone.messages.remove_own(own, &[lost.identity.session]).unwrap();
    phone.run(&mut server, own);
    phone.run(&mut server, id);
    // The tablet hears of it in the other conversation first.
    tablet.run(&mut server, id);
    assert_eq!(tablet.run(&mut server, own), Next::Nothing);
    assert_eq!(tablet.messages.state(own).unwrap(), null9_messages::State::Open);
    assert_eq!(seen(&tablet, id, &lost), Standing::OwnUnknown);
}

#[test]
fn whose_device_it_is_does_not_depend_on_the_order_of_a_pair() {
    let (mut server, id, _, mut ann, mut tess) = pair();
    server.lines.get_mut(&id).unwrap().kind = Kind::Pair(TESS, ANN);
    server.remove(id, tess.identity);
    ann.read(&server, id).unwrap();
    ann.add(&mut server, id, &[tess.identity]).unwrap();
    ann.run(&mut server, id);
    assert_eq!(tess.say(&mut server, id, "back"), Next::Nothing);
}

#[test]
fn a_welcome_leads_only_where_the_server_says() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let mut tess = person(&mut server, TESS, 1).1.remove(0);
    let id = talk(&mut server, PAIR, &mut ann, &[&tess]);
    let call = Call { group_id: server.lines[&id].group_id, server_key: server.key() };
    let (message, confirmation_tag, epoch, number) =
        server.lines[&id].welcomes[&tess.identity].clone();
    let right = || {
        let (message, confirmation_tag) = (message.clone(), confirmation_tag.clone());
        Joining { call, epoch, confirmation_tag, message, number }
    };
    let mut tag = confirmation_tag.clone();
    tag[5] ^= 1;
    let elsewhere = Call { group_id: uuid::Uuid::new_v4(), ..call };
    let other_server = Call { server_key: [1; 32], ..call };
    for (joining, why) in [
        (Joining { confirmation_tag: tag, ..right() }, Rule::WrongGroup),
        (Joining { epoch: epoch + 1, ..right() }, Rule::WrongGroup),
        (Joining { call: elsewhere, ..right() }, Rule::WrongGroup),
        (Joining { call: other_server, ..right() }, Rule::WrongSettings),
    ] {
        assert_eq!(tess.messages.join(id, PAIR, &joining, NOW), Err(Error::Rule(why)));
    }
    // Ann stands in a conversation that is said to be with Bo.
    let with_bo = tess.messages.join(id, Kind::Pair(TESS, BO), &right(), NOW);
    assert_eq!(with_bo, Err(Error::Rule(Rule::NotAllowed)));
    // None of that used up the key package.
    assert!(tess.messages.join(id, PAIR, &right(), NOW).is_ok());
}

#[test]
fn a_code_counts_only_for_the_key_that_it_was_shown_with() {
    let (_, id, _, mut ann, tess) = pair();
    let other = ann.device_key.clone();
    let compared = ann.messages.compared(id, tess.identity, &other);
    assert_eq!(compared, Err(Error::Rule(Rule::NotInGroup)));
    let anyway = ann.messages.send_anyway(id, tess.identity, &other);
    assert_eq!(anyway, Err(Error::Rule(Rule::NotInGroup)));
    assert_eq!(seen(&ann, id, &tess), Standing::NotCompared);
}

#[test]
fn approving_needs_the_code() {
    let mut server = Server::new();
    let (own, mut apps) = person(&mut server, ANN, 1);
    let mut waiting = App::new(ANN);
    server.stock(&mut waiting);
    apps[0].add(&mut server, own, &[waiting.identity]).unwrap();
    apps[0].run(&mut server, own);
    let approved = apps[0].messages.approve(own, waiting.identity, NOW);
    assert_eq!(approved, Err(Error::NotApproved));
}

#[test]
fn once_someone_is_verified_only_that_devices_word_counts() {
    let (mut server, id, own, mut ann, mut tess) = pair();
    let mut laptop = App::new(TESS);
    server.stock(&mut laptop);
    approve(&mut server, own, &mut tess, &mut laptop);
    tess.add(&mut server, id, &[laptop.identity]).unwrap();
    tess.run(&mut server, id);
    ann.run(&mut server, id);
    assert_eq!(seen(&ann, id, &laptop), Standing::Confirmed);
    // Ann verified another device of Tess's in a call. The one that vouched is not it.
    ann.messages.set_verified(&[(TESS, vec![9; 32])]).unwrap();
    assert_eq!(seen(&ann, id, &laptop), Standing::Unvouched { only_codes: true });
    ann.messages.set_verified(&[(TESS, tess.device_key.clone())]).unwrap();
    assert_eq!(seen(&ann, id, &tess), Standing::Verified);
    assert_eq!(seen(&ann, id, &laptop), Standing::Confirmed);
}

#[test]
fn a_revoked_key_counts_for_nothing_in_a_new_conversation() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let (own, mut tess) = person(&mut server, TESS, 2);
    let mut lost = tess.remove(1);
    let mut phone = tess.remove(0);
    let id = talk(&mut server, PAIR, &mut ann, &[&phone, &lost]);
    phone.run(&mut server, own);
    phone.messages.revoke(own, &lost.device_key, NOW, false).unwrap();
    // The phone comes into the conversation only now, and still says so there.
    phone.run(&mut server, id);
    ann.run(&mut server, id);
    server.stock(&mut lost);
    let group = talk(&mut server, Kind::Group, &mut ann, &[&lost]);
    assert_eq!(seen(&ann, group, &lost), Standing::Unvouched { only_codes: false });
    assert_eq!(ann.say(&mut server, group, "secret"), Next::Wait(Wait::Held));
    // Its person may have it back and compare the code there. Then their other device says so.
    let keys = serde_json::json!({ "device_keys": [null9_messages::base64(&lost.device_key)] });
    phone.messages.write_raw(id, "my_devices", keys, true, NOW).unwrap();
    phone.run(&mut server, id);
    ann.run(&mut server, id);
    assert_eq!(seen(&ann, id, &lost), Standing::Confirmed);
}

#[test]
fn a_revoked_device_may_have_approved_others() {
    let mut server = Server::new();
    let (own, mut tess) = person(&mut server, TESS, 2);
    let mut lost = tess.remove(1);
    let mut phone = tess.remove(0);
    let mut thief = App::new(TESS);
    server.stock(&mut thief);
    approve(&mut server, own, &mut lost, &mut thief);
    // The server shows no end of the line, and that must not stop it.
    let revoked = phone.messages.revoke(own, &lost.device_key, NOW, true);
    assert_eq!(revoked, Ok(vec![]));
    phone.run(&mut server, own);

    let (own, mut tess) = person(&mut server, BO, 2);
    let mut lost = tess.remove(1);
    let mut phone = tess.remove(0);
    let mut thief = App::new(BO);
    server.stock(&mut thief);
    approve(&mut server, own, &mut lost, &mut thief);
    phone.run(&mut server, own);
    assert_eq!(seen(&phone, own, &thief), Standing::Own);
    let revoked = phone.messages.revoke(own, &lost.device_key, NOW, false);
    assert_eq!(revoked, Ok(vec![thief.device_key.clone()]));
}

#[test]
fn a_device_that_was_approved_before_is_known_again() {
    let mut server = Server::new();
    let (own, mut apps) = person(&mut server, ANN, 2);
    let old = server.offer(apps[1].identity);
    assert!(apps[0].messages.is_known(&old).unwrap());
    // One that nobody approved.
    let mut new = App::new(ANN);
    server.stock(&mut new);
    let offered = server.offer(new.identity);
    assert!(!apps[0].messages.is_known(&offered).unwrap());
    // And one that was lost.
    let key = apps[1].messages.device_key();
    apps[0].messages.revoke(own, &key, NOW, false).unwrap();
    assert!(!apps[0].messages.is_known(&old).unwrap());
}

#[test]
fn a_new_device_learns_who_let_it_in() {
    let mut server = Server::new();
    let (own, mut apps) = person(&mut server, ANN, 2);
    let mut new = App::new(ANN);
    server.stock(&mut new);
    apps[1].add(&mut server, own, &[new.identity]).unwrap();
    apps[1].run(&mut server, own);
    let line = &server.lines[&own];
    let (message, tag, epoch, number) = line.welcomes[&new.identity].clone();
    let call = Call { group_id: line.group_id, server_key: server.key() };
    let joining = Joining { call, epoch, confirmation_tag: tag, message, number };
    let by = new.messages.join(own, line.kind, &joining, NOW).unwrap();
    assert_eq!(by, apps[1].identity);
}
