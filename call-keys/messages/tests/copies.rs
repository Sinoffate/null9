//! Copying the history from one device of a person to another one of theirs.

mod common;

use std::path::PathBuf;

use common::{ANN, App, BO, FILE_KEY, NOW, PAIR, Server, TESS, approve, person, talk};
use null9_call_keys::{Identity, direct::Kind};
use null9_messages::{
    Content, CopiedFile, Error, File, Messages, NewsKind, Next, Opener, Sealer, Shown, Standing,
    State, Wait, What,
};
use serde_json::{Value, json};
use uuid::Uuid;

fn shown(app: &App, id: Uuid) -> Vec<Shown> {
    app.messages.entries(id, None, 1_000).unwrap().entries
}

fn texts(app: &App, id: Uuid) -> Vec<String> {
    let text = |shown| match shown {
        Shown::Message(message) => message.text.body,
        Shown::News(_) => None,
    };
    shown(app, id).into_iter().filter_map(text).collect()
}

fn news(app: &App, id: Uuid) -> Vec<(NewsKind, u64)> {
    let news = |shown| match shown {
        Shown::News(news) => Some((news.kind, news.number)),
        Shown::Message(_) => None,
    };
    shown(app, id).into_iter().filter_map(news).collect()
}

fn write(app: &mut App, server: &mut Server, id: Uuid, content: Content) -> Uuid {
    let message = app.messages.write(id, &content, app.now).unwrap();
    app.run(server, id);
    message
}

/// A place for a sealed file, as the server would keep it.
fn place() -> PathBuf {
    PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join(format!("{}.sealed", Uuid::new_v4()))
}

fn file(key: &[u8]) -> File {
    let media_type = "application/octet-stream".into();
    File { id: Uuid::new_v4(), name: String::new(), size: 1, media_type, key: key.to_vec() }
}

/// Packs everything on `old`, and says so to `new`.
fn send(server: &mut Server, own: Uuid, old: &mut App, new: &App) -> PathBuf {
    let path = place();
    let packed = old.messages.pack_history(own, new.identity, &path).unwrap();
    assert_eq!(std::fs::metadata(&path).unwrap().len(), null9_messages::sealed_size(packed.size));
    old.messages.send_history(own, new.identity, &file(&packed.key), NOW).unwrap();
    old.run(server, own);
    path
}

fn copy(server: &mut Server, own: Uuid, old: &mut App, new: &mut App) -> u64 {
    let path = send(server, own, old, new);
    new.run(server, own);
    let offered = new.messages.copies(own).unwrap().pop().unwrap();
    assert_eq!(offered.from, old.identity);
    new.messages.take_copy(own, offered.number, &path).unwrap()
}

/// Seals these lines as if a device of the person had packed them.
fn forge(server: &mut Server, own: Uuid, old: &mut App, new: &mut App, lines: &[Value]) -> PathBuf {
    let mut sealer = Sealer::new().unwrap();
    let key = sealer.key().to_vec();
    let text: String = lines.iter().map(|line| format!("{line}\n")).collect();
    let mut sealed = sealer.push(text.as_bytes()).unwrap();
    sealed.extend(sealer.finish().unwrap());
    let path = place();
    std::fs::write(&path, sealed).unwrap();
    old.messages.send_history(own, new.identity, &file(&key), NOW).unwrap();
    old.run(server, own);
    new.run(server, own);
    path
}

struct Setting {
    server: Server,
    own: Uuid,
    id: Uuid,
    ann: App,
    phone: App,
    laptop: App,
}

/// Ann and Tess wrote to each other, and then Tess approved a laptop. It is not in the
/// conversation yet.
fn setting() -> Setting {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let (own, mut tess) = person(&mut server, TESS, 1);
    let mut phone = tess.remove(0);
    let id = talk(&mut server, PAIR, &mut ann, &[&phone]);
    phone.run(&mut server, id);
    ann.say(&mut server, id, "one");
    phone.run(&mut server, id);
    phone.say(&mut server, id, "two");
    let mut laptop = App::new(TESS);
    server.stock(&mut laptop);
    approve(&mut server, own, &mut phone, &mut laptop);
    Setting { server, own, id, ann, phone, laptop }
}

fn let_in(server: &mut Server, id: Uuid, by: &mut App, new: &mut App) {
    by.read(server, id).unwrap();
    by.add(server, id, &[new.identity]).unwrap();
    by.run(server, id);
    new.run(server, id);
}

#[test]
fn a_new_device_gets_what_was_written_before_it() {
    let Setting { mut server, own, id, mut ann, mut phone, mut laptop } = setting();
    ann.run(&mut server, id);
    let of = write(&mut ann, &mut server, id, Content::text("diner"));
    write(&mut ann, &mut server, id, Content::Edit { of, body: "dinner".into() });
    phone.run(&mut server, id);
    write(&mut phone, &mut server, id, Content::React { of, emoji: "👍".into(), on: true });
    let_in(&mut server, id, &mut phone, &mut laptop);
    assert!(texts(&laptop, id).is_empty());
    assert_eq!(news(&laptop, id).len(), 1);

    assert_eq!(copy(&mut server, own, &mut phone, &mut laptop), 5);
    let mut laptop = laptop.restart();
    assert_eq!(texts(&laptop, id), ["one", "two", "dinner"]);
    let message = laptop.messages.message(id, of).unwrap().unwrap();
    assert!(message.is_edited);
    assert_eq!(message.from.identity, ann.identity);
    assert_eq!(message.sent_at, NOW);
    assert_eq!(message.reactions[0].users, [TESS]);
    assert_eq!(laptop.messages.search("dinner", 5).unwrap().len(), 1);
    // Nothing is missing any more, so nothing says so.
    assert!(news(&laptop, id).is_empty());

    ann.run(&mut server, id);
    ann.say(&mut server, id, "three");
    laptop.run(&mut server, id);
    laptop.say(&mut server, id, "four");
    ann.run(&mut server, id);
    assert_eq!(texts(&laptop, id), ["one", "two", "dinner", "three", "four"]);
    assert_eq!(texts(&ann, id), texts(&laptop, id));
    assert!(news(&laptop, id).is_empty());
}

#[test]
fn a_second_copy_changes_nothing() {
    let Setting { mut server, own, id, mut phone, mut laptop, .. } = setting();
    let_in(&mut server, id, &mut phone, &mut laptop);
    assert_eq!(copy(&mut server, own, &mut phone, &mut laptop), 2);
    assert_eq!(copy(&mut server, own, &mut phone, &mut laptop), 0);
    assert_eq!(texts(&laptop, id), ["one", "two"]);
}

#[test]
fn a_device_that_is_not_approved_gets_nothing() {
    let Setting { mut server, own, id, mut phone, laptop, .. } = setting();
    let mut stranger = App::new(TESS);
    server.stock(&mut stranger);
    let path = place();
    let refused = phone.messages.pack_history(own, stranger.identity, &path).err();
    assert!(refused.is_some() && !path.exists());

    // It is in the own group now, but nobody compared the code.
    phone.add(&mut server, own, &[stranger.identity]).unwrap();
    phone.run(&mut server, own);
    let refused = phone.messages.pack_history(own, stranger.identity, &path).err();
    assert_eq!(refused, Some(Error::NotApproved));
    assert!(!path.exists());
    let key = file(&[1; 32]);
    let refused = phone.messages.send_history(own, stranger.identity, &key, NOW).err();
    assert_eq!(refused, Some(Error::NotApproved));

    // It could read along, so nothing goes to the approved laptop either while it is there.
    let packed = phone.messages.pack_history(own, laptop.identity, &path).unwrap();
    phone.messages.send_history(own, laptop.identity, &file(&packed.key), NOW).unwrap();
    assert_eq!(phone.run(&mut server, own), Next::Wait(Wait::Held));
    stranger.run(&mut server, own);
    assert!(stranger.messages.copies(own).unwrap().is_empty());
    assert!(!stranger.messages.holds(&null9_messages::base64(&packed.key)));

    // Nor can such a device hand out anything itself, even to one that it trusts.
    stranger.messages.trust_without_asking(TESS, &phone.device_key);
    let refused = stranger.messages.pack_history(own, phone.identity, &path).err();
    assert_eq!(refused, Some(Error::NotApproved));

    // The own group is the only place for it.
    let refused = phone.messages.pack_history(id, laptop.identity, &path).err();
    assert!(refused.is_some());
    let session_id = laptop.identity.session;
    let content = Content::History { session_id, file: key };
    assert!(phone.messages.write(own, &content, NOW).is_err());
    assert!(phone.messages.write_as(own, Uuid::new_v4(), &content, NOW).is_err());
}

#[test]
fn only_an_approved_device_can_offer_a_copy() {
    let Setting { mut server, own, id, mut phone, mut laptop, mut ann } = setting();
    // Ann's app was changed, and tries to put words into the mouths of others.
    let made = json!({
        "session_id": laptop.identity.session,
        "file": serde_json::to_value(file(&[1; 32])).unwrap(),
    });
    let_in(&mut server, id, &mut phone, &mut laptop);
    ann.run(&mut server, id);
    ann.messages.write_raw(id, "history", made.clone(), true, NOW).unwrap();
    ann.run(&mut server, id);
    laptop.run(&mut server, id);
    assert!(laptop.messages.copies(id).is_err());
    assert!(laptop.messages.copies(own).unwrap().is_empty());

    // A device that is only in the own group, and that nobody approved.
    let mut stranger = App::new(TESS);
    server.stock(&mut stranger);
    phone.add(&mut server, own, &[stranger.identity]).unwrap();
    phone.run(&mut server, own);
    stranger.run(&mut server, own);
    for app in [&phone, &laptop] {
        stranger.messages.trust_without_asking(TESS, &app.device_key);
    }
    stranger.messages.trust_without_asking(TESS, &stranger.device_key.clone());
    stranger.messages.write_raw(own, "history", made, true, NOW).unwrap();
    stranger.run(&mut server, own);
    laptop.run(&mut server, own);
    assert!(laptop.messages.copies(own).unwrap().is_empty());
    let last = laptop.messages.number(own).unwrap().unwrap();
    assert_eq!(laptop.messages.take_copy(own, last, &place()).err(), Some(Error::NotApproved));
}

#[test]
fn a_copy_from_a_lost_device_is_not_taken() {
    let Setting { mut server, own, mut phone, mut laptop, .. } = setting();
    send(&mut server, own, &mut phone, &laptop);
    laptop.run(&mut server, own);
    phone.messages.send_copied_files(own, laptop.identity, &[sent(Uuid::new_v4())], NOW).unwrap();
    phone.run(&mut server, own);
    laptop.run(&mut server, own);
    assert_eq!(laptop.messages.copies(own).unwrap().len(), 1);
    assert_eq!(laptop.messages.copied_files(own).unwrap().len(), 1);
    laptop.messages.revoke(own, &phone.device_key, NOW, false).unwrap();
    assert!(laptop.messages.copies(own).unwrap().is_empty());
    assert!(laptop.messages.copied_files(own).unwrap().is_empty());
}

#[test]
fn a_broken_copy_leaves_nothing_and_can_be_tried_again() {
    let Setting { mut server, own, id, mut phone, mut laptop, .. } = setting();
    // More than one piece, so that the damage comes after some of it was read.
    for _ in 0..30 {
        phone.say(&mut server, id, &"long ".repeat(1_500));
    }
    let_in(&mut server, id, &mut phone, &mut laptop);
    let path = send(&mut server, own, &mut phone, &laptop);
    laptop.run(&mut server, own);
    let number = laptop.messages.copies(own).unwrap()[0].number;
    let whole = std::fs::read(&path).unwrap();
    assert!(whole.len() > 3 * 65_536);

    let mut changed = whole.clone();
    *changed.last_mut().unwrap() ^= 1;
    for broken in [&changed[..], &whole[..whole.len() - 1], &whole[..1 + 65_552], &whole[..0]] {
        std::fs::write(&path, broken).unwrap();
        assert_eq!(laptop.messages.take_copy(own, number, &path).err(), Some(Error::Damaged));
        assert!(texts(&laptop, id).is_empty());
        assert_eq!(news(&laptop, id)[0].0, NewsKind::NoOlder);
        assert!(!laptop.messages.holds("long"));
    }
    std::fs::remove_file(&path).unwrap();
    assert_eq!(laptop.messages.take_copy(own, number, &path).err(), Some(Error::Storage));

    std::fs::write(&path, &whole).unwrap();
    let mut laptop = laptop.restart();
    laptop.read(&server, own).unwrap();
    assert_eq!(laptop.messages.take_copy(own, number, &path).unwrap(), 32);
    assert_eq!(texts(&laptop, id).len(), 32);
}

#[test]
fn a_third_device_does_not_get_the_key() {
    let Setting { mut server, own, mut phone, laptop, .. } = setting();
    let mut tablet = App::new(TESS);
    server.stock(&mut tablet);
    approve(&mut server, own, &mut phone, &mut tablet);
    let packed = phone.messages.pack_history(own, laptop.identity, &place()).unwrap();
    phone.messages.send_history(own, laptop.identity, &file(&packed.key), NOW).unwrap();
    phone.run(&mut server, own);
    tablet.run(&mut server, own);
    assert!(tablet.messages.pack_history(own, laptop.identity, &place()).is_ok());
    assert!(tablet.messages.copies(own).unwrap().is_empty());
    assert!(!tablet.messages.holds(&null9_messages::base64(&packed.key)));
}

#[test]
fn the_key_is_gone_once_it_was_used() {
    let Setting { mut server, own, mut phone, mut laptop, .. } = setting();
    let path = place();
    let packed = phone.messages.pack_history(own, laptop.identity, &path).unwrap();
    let key = null9_messages::base64(&packed.key);
    phone.messages.send_history(own, laptop.identity, &file(&packed.key), NOW).unwrap();
    phone.run(&mut server, own);
    assert!(!phone.messages.holds(&key));
    laptop.run(&mut server, own);
    let number = laptop.messages.copies(own).unwrap()[0].number;
    assert!(laptop.messages.holds(&key));
    laptop.messages.take_copy(own, number, &path).unwrap();
    assert!(!laptop.messages.holds(&key));
    assert!(laptop.messages.copies(own).unwrap().is_empty());

    // The same if the person doesn't want it, or the server has lost it.
    send(&mut server, own, &mut phone, &laptop);
    laptop.run(&mut server, own);
    let number = laptop.messages.copies(own).unwrap()[0].number;
    laptop.messages.drop_copy(own, number).unwrap();
    assert!(laptop.messages.copies(own).unwrap().is_empty());
}

#[test]
fn deleted_messages_do_not_come_back() {
    let Setting { mut server, own, id, mut ann, mut phone, mut laptop } = setting();
    ann.run(&mut server, id);
    let gone = write(&mut ann, &mut server, id, Content::text("secret"));
    phone.run(&mut server, id);
    let_in(&mut server, id, &mut phone, &mut laptop);
    // Packed before the deletion, and used after it.
    let path = send(&mut server, own, &mut phone, &laptop);
    ann.run(&mut server, id);
    write(&mut ann, &mut server, id, Content::Delete { of: gone });
    laptop.run(&mut server, id);
    laptop.run(&mut server, own);
    let number = laptop.messages.copies(own).unwrap()[0].number;
    laptop.messages.take_copy(own, number, &path).unwrap();
    assert_eq!(texts(&laptop, id), ["one", "two"]);
    assert!(!laptop.messages.holds("secret"));

    // Nor what this person emptied here.
    laptop.messages.empty(id).unwrap();
    copy(&mut server, own, &mut phone, &mut laptop);
    assert!(texts(&laptop, id).is_empty());
    assert!(laptop.messages.search("one", 5).unwrap().is_empty());
}

#[test]
fn a_conversation_can_come_before_this_device_is_let_in() {
    let Setting { mut server, own, id, mut ann, mut phone, mut laptop } = setting();
    // What the person read already is read here too.
    let read = phone.messages.number(id).unwrap().unwrap();
    phone.messages.set_read(id, read).unwrap();
    copy(&mut server, own, &mut phone, &mut laptop);
    let there = laptop.messages.summary(id).unwrap();
    assert_eq!((there.kind, there.state, there.unread), (PAIR, State::Out, 0));
    assert_eq!(texts(&laptop, id), ["one", "two"]);

    let_in(&mut server, id, &mut phone, &mut laptop);
    ann.run(&mut server, id);
    ann.say(&mut server, id, "three");
    laptop.run(&mut server, id);
    laptop.say(&mut server, id, "four");
    assert_eq!(texts(&laptop, id), ["one", "two", "three", "four"]);
    assert!(news(&laptop, id).is_empty());
}

#[test]
fn a_lost_group_can_start_again_from_a_device_that_only_has_a_copy() {
    let Setting { mut server, own, id, mut ann, mut phone, mut laptop } = setting();
    copy(&mut server, own, &mut phone, &mut laptop);
    server.stock(&mut ann);
    let before = server.last(id);
    let offered = [server.offer(ann.identity)];
    let new = laptop.messages.start_again(id, &offered, server.key()).unwrap();
    server.put_group(id, laptop.identity, PAIR, &new, before);
    laptop.messages.started(new.nonce, id, new.group_id, before, NOW).unwrap();
    laptop.run(&mut server, id);
    laptop.say(&mut server, id, "three");
    assert_eq!(texts(&laptop, id), ["one", "two", "three"]);
    assert!(news(&laptop, id).is_empty());
}

#[test]
fn a_copy_that_is_ahead_of_the_line_does_not_stop_it() {
    let Setting { mut server, own, id, mut ann, mut phone, mut laptop } = setting();
    // The laptop has a welcome that it has not used, and the copy holds more than that.
    phone.add(&mut server, id, &[laptop.identity]).unwrap();
    phone.run(&mut server, id);
    ann.run(&mut server, id);
    ann.say(&mut server, id, "three");
    phone.run(&mut server, id);
    copy(&mut server, own, &mut phone, &mut laptop);
    assert_eq!(texts(&laptop, id), ["one", "two", "three"]);
    laptop.run(&mut server, id);
    ann.say(&mut server, id, "four");
    laptop.run(&mut server, id);
    assert_eq!(texts(&laptop, id), ["one", "two", "three", "four"]);
    assert_eq!(laptop.messages.state(id).unwrap(), State::Open);
    assert_eq!(laptop.messages.search("three", 5).unwrap().len(), 1);
    assert!(news(&laptop, id).is_empty());
}

#[test]
fn what_the_other_device_does_not_have_is_still_missing_here() {
    let Setting { mut server, own, id, mut ann, mut phone, mut laptop } = setting();
    let_in(&mut server, id, &mut phone, &mut laptop);
    let start = news(&laptop, id);
    phone.say(&mut server, id, "three");
    laptop.run(&mut server, id);
    let mut tablet = App::new(TESS);
    server.stock(&mut tablet);
    approve(&mut server, own, &mut phone, &mut tablet);
    laptop.run(&mut server, own);
    ann.run(&mut server, id);
    ann.say(&mut server, id, "four");
    let_in(&mut server, id, &mut phone, &mut tablet);
    laptop.run(&mut server, id);

    // The laptop itself has nothing from before it came.
    copy(&mut server, own, &mut laptop, &mut tablet);
    assert_eq!(texts(&tablet, id), ["three", "four"]);
    assert_eq!(news(&tablet, id), start);
    // It takes nothing away from the phone, which has all of it.
    copy(&mut server, own, &mut laptop, &mut phone);
    assert!(news(&phone, id).is_empty());
    // The phone fills in the rest.
    copy(&mut server, own, &mut phone, &mut tablet);
    assert_eq!(texts(&tablet, id), ["one", "two", "three", "four"]);
    assert!(news(&tablet, id).is_empty());
}

#[test]
fn a_copy_that_ends_too_early_leaves_a_gap() {
    let Setting { mut server, own, id, mut ann, mut phone, mut laptop } = setting();
    let path = send(&mut server, own, &mut phone, &laptop);
    ann.run(&mut server, id);
    ann.say(&mut server, id, "three");
    let_in(&mut server, id, &mut phone, &mut laptop);
    laptop.run(&mut server, own);
    let number = laptop.messages.copies(own).unwrap()[0].number;
    let came = news(&laptop, id)[0].1;
    laptop.messages.take_copy(own, number, &path).unwrap();
    assert_eq!(texts(&laptop, id), ["one", "two"]);
    assert_eq!(news(&laptop, id), [(NewsKind::Gap, came)]);
    // The next copy fills it.
    copy(&mut server, own, &mut phone, &mut laptop);
    assert_eq!(texts(&laptop, id), ["one", "two", "three"]);
    assert!(news(&laptop, id).is_empty());
}

#[test]
fn the_same_holds_for_a_device_that_is_let_in_after_the_copy() {
    let Setting { mut server, own, id, mut ann, mut phone, mut laptop } = setting();
    copy(&mut server, own, &mut phone, &mut laptop);
    ann.run(&mut server, id);
    ann.say(&mut server, id, "three");
    let_in(&mut server, id, &mut phone, &mut laptop);
    assert_eq!(texts(&laptop, id), ["one", "two"]);
    assert_eq!(news(&laptop, id).iter().map(|one| one.0).collect::<Vec<_>>(), [NewsKind::Gap]);
}

#[test]
fn a_device_that_signs_in_again_gets_what_it_missed() {
    let Setting { mut server, own, id, mut ann, mut phone, mut laptop } = setting();
    let_in(&mut server, id, &mut phone, &mut laptop);
    copy(&mut server, own, &mut phone, &mut laptop);
    let App { messages, identity, device_key, path, saved, now, .. } = laptop;
    drop(messages);
    server.remove(id, identity);
    server.remove(own, identity);
    ann.run(&mut server, id);
    ann.say(&mut server, id, "three");
    let identity = Identity { session: Uuid::new_v4(), ..identity };
    let messages = Messages::open(&path, &FILE_KEY, identity, &saved).unwrap();
    let mut laptop = App { messages, identity, device_key, path, saved, events: vec![], now };
    server.stock(&mut laptop);
    // The phone knows its key, so nobody has to compare a code.
    phone.read(&server, own).unwrap();
    phone.add(&mut server, own, &[identity]).unwrap();
    phone.run(&mut server, own);
    laptop.run(&mut server, own);
    phone.run(&mut server, id);
    copy(&mut server, own, &mut phone, &mut laptop);
    let_in(&mut server, id, &mut phone, &mut laptop);
    assert_eq!(texts(&laptop, id), ["one", "two", "three"]);
    assert!(news(&laptop, id).is_empty());
}

#[test]
fn a_message_of_this_device_that_came_with_a_copy_is_not_sent_again() {
    let Setting { mut server, own, id, mut ann, mut phone, mut laptop } = setting();
    let_in(&mut server, id, &mut phone, &mut laptop);
    laptop.say(&mut server, id, "first");
    laptop.messages.write(id, &Content::text("three"), NOW).unwrap();
    let Next::Post(post) = laptop.messages.next(id, NOW, false).unwrap() else { panic!() };
    // The server has it, but the answer never came, and the laptop had to be put back.
    server.post(id, laptop.identity, &post).unwrap();
    server.remove(id, laptop.identity);
    let_in(&mut server, id, &mut phone, &mut laptop);
    copy(&mut server, own, &mut phone, &mut laptop);
    laptop.run(&mut server, id);
    ann.run(&mut server, id);
    for app in [&ann, &phone, &laptop] {
        assert_eq!(texts(app, id), ["one", "two", "first", "three"]);
    }
    assert!(laptop.messages.outgoing(id).unwrap().is_empty());
}

#[test]
fn what_nobody_vouched_for_still_changes_nothing_older() {
    let Setting { mut server, own, id, mut ann, mut phone, mut laptop } = setting();
    ann.run(&mut server, id);
    let of = write(&mut ann, &mut server, id, Content::text("kept"));
    phone.run(&mut server, id);
    let mut stranger = App::new(ANN);
    server.stock(&mut stranger);
    phone.add(&mut server, id, &[stranger.identity]).unwrap();
    phone.run(&mut server, id);
    stranger.read(&server, id).unwrap();
    stranger.messages.trust_without_asking(ANN, &ann.device_key);
    stranger.messages.trust_without_asking(ANN, &stranger.device_key.clone());
    write(&mut stranger, &mut server, id, Content::Edit { of, body: "changed".into() });
    phone.run(&mut server, id);
    assert_eq!(texts(&phone, id), ["one", "two", "kept"]);

    copy(&mut server, own, &mut phone, &mut laptop);
    assert_eq!(texts(&laptop, id), ["one", "two", "kept"]);
    // Whom the person trusts does not go along.
    phone.messages.compared(id, stranger.identity, &stranger.device_key).unwrap();
    assert_eq!(texts(&phone, id), ["one", "two", "changed"]);
    laptop.messages.set_verified(&[(ANN, stranger.device_key.clone())]).unwrap();
    assert_eq!(texts(&laptop, id), ["one", "two", "changed"]);
}

#[test]
fn only_messages_go_along() {
    let Setting { mut server, own, id, mut ann, mut phone, laptop } = setting();
    let bo = person(&mut server, BO, 1).1.remove(0);
    let group = talk(&mut server, Kind::Group, &mut phone, &[&ann, &bo]);
    ann.run(&mut server, group);
    write(&mut ann, &mut server, group, Content::Name { name: "Boat".into() });
    phone.run(&mut server, group);
    phone.messages.set_note("chats", Some("private note")).unwrap();
    phone.messages.write(id, &Content::text("not sent"), NOW).unwrap();

    let path = place();
    let packed = phone.messages.pack_history(own, laptop.identity, &path).unwrap();
    let mut opener = Opener::new(&packed.key).unwrap();
    let mut text = opener.push(&std::fs::read(&path).unwrap()).unwrap();
    text.extend(opener.finish().unwrap());
    let text = String::from_utf8(text).unwrap();
    assert!(!text.contains("not sent") && !text.contains("private note"));
    assert!(!text.contains(&own.to_string()));

    let lines: Vec<Value> = text.lines().map(|line| serde_json::from_str(line).unwrap()).collect();
    assert_eq!(lines[0], json!({ "v": 1 }));
    let (messages, others): (Vec<_>, Vec<_>) =
        lines[1..].iter().partition(|line| line.get("message").is_some());
    assert_eq!(messages.len(), 3);
    let of_pair = others.iter().find(|line| line["conversation_id"] == json!(id)).unwrap();
    let last = phone.messages.number(id).unwrap().unwrap();
    assert_eq!(
        **of_pair,
        json!({
            "conversation_id": id, "kind": "pair", "people": [ANN, TESS], "number": last,
            "seen_at": NOW, "read": 0, "missing": [],
        })
    );
    let one = messages.iter().find(|line| line["conversation_id"] == json!(id)).unwrap();
    let from = json!({ "user_id": ANN, "session_id": ann.identity.session });
    assert_eq!(one["from"], from);
    assert_eq!(one["device_key"], json!(null9_messages::base64(&ann.device_key)));
    assert_eq!(one["sent_at"], json!(NOW));
    let inside: Value = serde_json::from_str(one["message"].as_str().unwrap()).unwrap();
    assert_eq!(inside["body"], json!("one"));
    assert_eq!(one.as_object().unwrap().len(), 6);
}

#[test]
fn a_file_against_the_rules_is_refused_as_a_whole() {
    let Setting { mut server, own, id, mut phone, mut laptop, .. } = setting();
    let head = json!({ "v": 1 });
    let pair = |people: [Uuid; 2]| {
        json!({
            "conversation_id": id, "kind": "pair", "people": people, "number": 9,
            "seen_at": NOW, "read": 0, "missing": [],
        })
    };
    let message = |number: u64| {
        let inside = json!({
            "v": 1, "id": Uuid::new_v4(), "count": 1, "kind": "text", "body": "made up",
        });
        json!({
            "conversation_id": id, "number": number, "sent_at": NOW,
            "from": { "user_id": ANN, "session_id": ANN },
            "device_key": null9_messages::base64(&[1; 32]), "message": inside.to_string(),
        })
    };
    let good = pair([ANN, TESS]);
    let own_line = json!({
        "conversation_id": own, "kind": "own", "people": [TESS], "number": 9,
        "seen_at": NOW, "read": 0, "missing": [],
    });
    let mut in_own = message(1);
    in_own["conversation_id"] = json!(own);
    let mut group_here = good.clone();
    group_here["conversation_id"] = json!(own);
    for (lines, why) in [
        (vec![], Error::Damaged),
        (vec![good.clone()], Error::Damaged),
        (vec![json!({ "v": 2 })], Error::NewerApp),
        // Not said which conversation it is, or behind the end of it.
        (vec![head.clone(), message(1)], Error::Damaged),
        (vec![head.clone(), good.clone(), message(1), message(10)], Error::Damaged),
        (vec![head.clone(), good.clone(), message(0)], Error::Damaged),
        (vec![head.clone(), pair([ANN, BO])], Error::Damaged),
        (vec![head.clone(), own_line], Error::Damaged),
        (vec![head.clone(), group_here], Error::Damaged),
        (vec![head.clone(), good.clone(), in_own], Error::Damaged),
        (vec![head.clone(), good.clone(), json!({ "message": 5 })], Error::Damaged),
    ] {
        let path = forge(&mut server, own, &mut phone, &mut laptop, &lines);
        let number = laptop.messages.copies(own).unwrap().pop().unwrap().number;
        assert_eq!(laptop.messages.take_copy(own, number, &path).err(), Some(why), "{lines:?}");
        assert_eq!(laptop.messages.number(id).unwrap(), None);
        laptop.messages.drop_copy(own, number).unwrap();
    }
    // What a later version may add is left out.
    let lines = [head, good, json!({ "sparkle": 1 }), message(1), message(1)];
    let path = forge(&mut server, own, &mut phone, &mut laptop, &lines);
    let number = laptop.messages.copies(own).unwrap().pop().unwrap().number;
    assert_eq!(laptop.messages.take_copy(own, number, &path).unwrap(), 1);
    assert_eq!(texts(&laptop, id), ["made up"]);
}

#[test]
fn a_copy_never_says_whose_a_device_is() {
    let Setting { mut server, own, id, mut ann, mut phone, mut laptop } = setting();
    ann.run(&mut server, id);
    let stranger = App::new(ANN);
    let inside = json!({
        "v": 1, "id": Uuid::new_v4(), "count": 1, "kind": "my_devices",
        "device_keys": [null9_messages::base64(&stranger.device_key)],
    });
    let lines = [
        json!({ "v": 1 }),
        json!({
            "conversation_id": id, "kind": "pair", "people": [ANN, TESS], "number": 9,
            "seen_at": NOW, "read": 0, "missing": [],
        }),
        json!({
            "conversation_id": id, "number": 1, "sent_at": NOW,
            "from": { "user_id": ANN, "session_id": ann.identity.session },
            "device_key": null9_messages::base64(&ann.device_key), "message": inside.to_string(),
        }),
    ];
    let path = forge(&mut server, own, &mut phone, &mut laptop, &lines);
    let number = laptop.messages.copies(own).unwrap().pop().unwrap().number;
    assert_eq!(laptop.messages.take_copy(own, number, &path).unwrap(), 0);
    let_in(&mut server, id, &mut phone, &mut laptop);
    let mut stranger = stranger;
    server.stock(&mut stranger);
    phone.add(&mut server, id, &[stranger.identity]).unwrap();
    phone.run(&mut server, id);
    laptop.run(&mut server, id);
    let members = laptop.messages.members(id).unwrap();
    let there = members.iter().find(|(person, _)| person.identity == stranger.identity).unwrap();
    assert!(there.1.holds_back());
}

/// How long a large history takes. Run it by hand, with `--release`.
#[test]
#[ignore = "only measures"]
fn a_large_history() {
    let Setting { mut server, own, id, mut phone, mut laptop, .. } = setting();
    let many: u64 = std::env::var("MANY").map_or(10_000, |many| many.parse().unwrap());
    let head = json!({
        "conversation_id": id, "kind": "pair", "people": [ANN, TESS], "number": many,
        "seen_at": NOW, "read": 0, "missing": [],
    });
    let key = null9_messages::base64(&[1; 32]);
    let line = |number: u64| {
        let body = format!("Shall we meet at {number} for a game this evening, or later?");
        let inside = json!({
            "v": 1, "id": Uuid::new_v4(), "count": number, "kind": "text", "body": body,
            "sent_at": "2026-12-30T08:00:00Z",
        });
        json!({
            "conversation_id": id, "number": number, "sent_at": NOW,
            "from": { "user_id": ANN, "session_id": ANN }, "device_key": key,
            "message": inside.to_string(),
        })
    };
    let lines: Vec<_> = [json!({ "v": 1 }), head].into_iter().chain((1..=many).map(line)).collect();
    let path = forge(&mut server, own, &mut phone, &mut laptop, &lines);
    let number = laptop.messages.copies(own).unwrap()[0].number;
    let start = std::time::Instant::now();
    assert_eq!(laptop.messages.take_copy(own, number, &path).unwrap(), many);
    println!("taking it in: {:?}", start.elapsed());
    let start = std::time::Instant::now();
    let packed = laptop.messages.pack_history(own, phone.identity, &place()).unwrap();
    println!("packing {} bytes: {:?}", packed.size, start.elapsed());
}

/// A group of Tess, Ann and Bo, from which Tess took Bo out. The laptop never was in it.
fn without_bo() -> (Setting, Uuid, App) {
    let mut all = setting();
    let Setting { server, phone, ann, .. } = &mut all;
    let mut bo = person(server, BO, 1).1.remove(0);
    let group = talk(server, Kind::Group, phone, &[ann, &bo]);
    bo.run(server, group);
    phone.messages.take_out(group, BO).unwrap();
    phone.run(server, group);
    (all, group, bo)
}

/// The server lost the group, and Bo's app makes the next one.
fn bo_brings_himself_back(server: &mut Server, group: Uuid, bo: &mut App, others: &[&App]) {
    let offered: Vec<_> = others.iter().map(|app| server.offer(app.identity)).collect();
    let new = bo.messages.start(Kind::Group, &offered, server.key()).unwrap();
    let last = server.last(group) + 1_000_000;
    server.put_group(group, bo.identity, Kind::Group, &new, last);
    bo.messages.started(new.nonce, group, new.group_id, last, NOW).unwrap();
    bo.run(server, group);
}

fn standing_of_bo(app: &App, group: Uuid) -> Option<Standing> {
    let there = app.messages.members(group).unwrap();
    there.iter().find(|(one, _)| one.identity.user == BO).map(|(_, standing)| *standing)
}

#[test]
fn a_copy_says_who_left() {
    let (Setting { mut server, own, ann, mut phone, mut laptop, .. }, group, bo) = without_bo();
    copy(&mut server, own, &mut phone, &mut laptop);
    assert!(laptop.messages.has_left(group, BO).unwrap());
    assert!(!laptop.messages.has_left(group, ANN).unwrap());
    assert_eq!(news(&laptop, group), news(&phone, group));
    // A second copy doesn't say it twice.
    copy(&mut server, own, &mut phone, &mut laptop);
    assert_eq!(news(&laptop, group), news(&phone, group));

    // A server that still has Bo in its list doesn't get him in again.
    let offered = [server.offer(ann.identity), server.offer(bo.identity)];
    let new = laptop.messages.start_again(group, &offered, server.key()).unwrap();
    let last = server.last(group);
    server.put_group(group, laptop.identity, Kind::Group, &new, last);
    assert!(server.members(group).iter().all(|one| one.user != BO));
    assert!(server.members(group).iter().any(|one| one.user == ANN));
}

#[test]
fn a_copy_says_who_was_added_again() {
    let (Setting { mut server, own, mut phone, mut laptop, .. }, group, bo) = without_bo();
    phone.add(&mut server, group, &[bo.identity]).unwrap();
    phone.run(&mut server, group);
    copy(&mut server, own, &mut phone, &mut laptop);
    assert!(!laptop.messages.has_left(group, BO).unwrap());
    let_in(&mut server, group, &mut phone, &mut laptop);
    assert_eq!(laptop.say(&mut server, group, "hello"), Next::Nothing);
}

#[test]
fn someone_who_left_and_is_back_hears_nothing_from_a_device_with_a_copy() {
    for copies_first in [true, false] {
        let (all, group, mut bo) = without_bo();
        let Setting { mut server, own, ann, mut phone, mut laptop, .. } = all;
        if copies_first {
            copy(&mut server, own, &mut phone, &mut laptop);
        }
        bo_brings_himself_back(&mut server, group, &mut bo, &[&ann, &laptop]);
        laptop.run(&mut server, group);
        if !copies_first {
            copy(&mut server, own, &mut phone, &mut laptop);
        }
        assert_eq!(standing_of_bo(&laptop, group), Some(Standing::Returned));
        assert_eq!(laptop.say(&mut server, group, "secret"), Next::Wait(Wait::Held));
        laptop.messages.send_anyway(group, bo.identity, &bo.device_key).unwrap();
        assert_eq!(laptop.run(&mut server, group), Next::Nothing);
    }
}

#[test]
fn who_left_after_this_device_was_let_in_is_said_once() {
    let mut all = setting();
    let Setting { server, own, ann, phone, laptop, .. } = &mut all;
    let mut bo = person(server, BO, 1).1.remove(0);
    let group = talk(server, Kind::Group, phone, &[ann, &bo]);
    bo.run(server, group);
    // The laptop has a welcome that it has not used, and the copy knows what came after it.
    phone.add(server, group, &[laptop.identity]).unwrap();
    phone.run(server, group);
    phone.messages.take_out(group, BO).unwrap();
    phone.run(server, group);
    copy(server, *own, phone, laptop);
    assert!(laptop.messages.has_left(group, BO).unwrap());
    laptop.run(server, group);
    assert!(laptop.messages.has_left(group, BO).unwrap());
    assert_eq!(news(laptop, group), news(phone, group));
    assert_eq!(laptop.say(server, group, "without Bo"), Next::Nothing);
}

#[test]
fn a_copy_changes_nothing_that_this_device_saw_itself() {
    let (Setting { mut server, own, id, mut phone, mut laptop, .. }, group, bo) = without_bo();
    phone.add(&mut server, group, &[bo.identity]).unwrap();
    phone.run(&mut server, group);
    let_in(&mut server, group, &mut phone, &mut laptop);
    phone.messages.take_out(group, BO).unwrap();
    phone.run(&mut server, group);
    laptop.run(&mut server, group);
    let before = news(&laptop, group);
    let number = server.last(group);
    let head = json!({ "v": 1 });
    let about = |id: Uuid, kind: &str, people: &[Uuid]| {
        json!({ "conversation_id": id, "kind": kind, "people": people, "number": number,
            "seen_at": NOW, "read": 0, "missing": [] })
    };
    let line = |id: Uuid, number: u64, news: &str| {
        json!({ "conversation_id": id, "number": number, "sent_at": NOW, "news": news,
            "by": TESS, "about": [BO] })
    };
    let there = about(group, "group", &[]);
    let mut take = |lines: &[Value]| {
        let path = forge(&mut server, own, &mut phone, &mut laptop, lines);
        let copy = laptop.messages.copies(own).unwrap().pop().unwrap().number;
        let taken = laptop.messages.take_copy(own, copy, &path);
        laptop.messages.drop_copy(own, copy).unwrap();
        taken
    };
    let damaged = Err(Error::Damaged);
    assert_eq!(take(&[head.clone(), line(group, 1, "added")]), damaged);
    assert_eq!(take(&[head.clone(), there.clone(), line(group, number + 1, "added")]), damaged);
    assert_eq!(take(&[head.clone(), there.clone(), line(group, 0, "added")]), damaged);
    assert_eq!(take(&[head.clone(), there.clone(), json!({ "news": "added" })]), damaged);
    // Only what a copy may say, and nobody leaves a pair.
    let pair = about(id, "pair", &[ANN, TESS]);
    let lines = [
        head,
        there,
        line(group, number, "added"),
        line(group, 1, "device_confirmed"),
        line(group, 1, "sparkle"),
        pair,
        line(id, 1, "left"),
    ];
    assert_eq!(take(&lines), Ok(0));
    assert!(laptop.messages.has_left(group, BO).unwrap());
    // The start of the group isn't missing any more, and nothing else has changed.
    let is_news = |(kind, _): &(NewsKind, u64)| !matches!(kind, NewsKind::NoOlder);
    let expected: Vec<_> = before.into_iter().filter(is_news).collect();
    assert_eq!(news(&laptop, group), expected);
    assert!(news(&laptop, id).is_empty());
}

fn sent(id: Uuid) -> CopiedFile {
    CopiedFile { id, sent_as: Uuid::new_v4() }
}

#[test]
fn a_new_device_hears_which_file_is_which() {
    let Setting { mut server, own, mut phone, mut laptop, .. } = setting();
    let files = vec![sent(Uuid::new_v4()), sent(Uuid::new_v4())];
    phone.messages.send_copied_files(own, laptop.identity, &files, NOW).unwrap();
    // The server hears only the ids that it made for this.
    let Next::Post(post) = phone.messages.next(own, NOW, false).unwrap() else { panic!("nothing") };
    let What::Message { file_ids, quiet: true, .. } = post.what else { panic!("not quiet") };
    assert!(file_ids.iter().eq(files.iter().map(|file| &file.sent_as)));
    phone.run(&mut server, own);
    laptop.run(&mut server, own);

    let mut laptop = laptop.restart();
    laptop.read(&server, own).unwrap();
    let offered = laptop.messages.copied_files(own).unwrap().pop().unwrap();
    assert_eq!(offered.from, phone.identity);
    assert!(offered.files == files);
    // It is no copy of messages, and nothing that people see.
    assert!(laptop.messages.copies(own).unwrap().is_empty());
    assert!(shown(&laptop, own).is_empty());
    laptop.messages.drop_copy(own, offered.number).unwrap();
    assert!(laptop.messages.copied_files(own).unwrap().is_empty());
}

#[test]
fn copied_files_go_only_to_and_come_only_from_approved_devices() {
    let Setting { mut server, own, id, mut phone, mut laptop, mut ann } = setting();
    let files = [sent(Uuid::new_v4())];
    let content =
        Content::HistoryFiles { session_id: laptop.identity.session, files: files.to_vec() };
    assert!(phone.messages.write(own, &content, NOW).is_err());
    assert!(phone.messages.send_copied_files(id, laptop.identity, &files, NOW).is_err());

    // Someone else, in a conversation with this person.
    let made = json!({ "session_id": laptop.identity.session, "files": files });
    let_in(&mut server, id, &mut phone, &mut laptop);
    ann.run(&mut server, id);
    ann.messages.write_raw(id, "history_files", made.clone(), true, NOW).unwrap();
    ann.run(&mut server, id);
    laptop.run(&mut server, id);
    assert!(laptop.messages.copied_files(id).is_err());

    // Another device of the person does not keep what is for this one.
    let mut tablet = App::new(TESS);
    server.stock(&mut tablet);
    approve(&mut server, own, &mut phone, &mut tablet);
    phone.messages.send_copied_files(own, laptop.identity, &files, NOW).unwrap();
    phone.run(&mut server, own);
    tablet.run(&mut server, own);
    laptop.run(&mut server, own);
    assert!(tablet.messages.copied_files(own).unwrap().is_empty());
    assert!(!tablet.messages.holds(&files[0].sent_as.to_string()));
    assert_eq!(laptop.messages.copied_files(own).unwrap().len(), 1);

    // A device that nobody approved gets nothing, can't ask for anything to be taken, and holds
    // up the rest.
    let mut stranger = App::new(TESS);
    server.stock(&mut stranger);
    phone.add(&mut server, own, &[stranger.identity]).unwrap();
    phone.run(&mut server, own);
    stranger.run(&mut server, own);
    let refused = phone.messages.send_copied_files(own, stranger.identity, &files, NOW).err();
    assert_eq!(refused, Some(Error::NotApproved));
    phone.messages.send_copied_files(own, laptop.identity, &files, NOW).unwrap();
    assert_eq!(phone.run(&mut server, own), Next::Wait(Wait::Held));
    for key in [&phone.device_key, &laptop.device_key, &stranger.device_key.clone()] {
        stranger.messages.trust_without_asking(TESS, key);
    }
    stranger.messages.write_raw(own, "history_files", made, true, NOW).unwrap();
    stranger.run(&mut server, own);
    laptop.run(&mut server, own);
    assert_eq!(laptop.messages.copied_files(own).unwrap().len(), 1);
}

#[test]
fn one_entry_names_only_so_many_files() {
    let Setting { own, mut phone, laptop, .. } = setting();
    let files: Vec<_> = (0..11).map(|_| sent(Uuid::new_v4())).collect();
    let refused = phone.messages.send_copied_files(own, laptop.identity, &files, NOW).err();
    assert_eq!(refused, Some(Error::TooLarge));
    phone.messages.send_copied_files(own, laptop.identity, &files[..10], NOW).unwrap();
}
