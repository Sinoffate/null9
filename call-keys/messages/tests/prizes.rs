//! A game key that someone gives away: who gets it, and where it stays.

mod common;

use common::{ANN, App, NOW, PAIR, Server, TESS, approve, person, talk};
use null9_call_keys::direct::Kind;
use null9_messages::{Content, DeviceKey, Error, Event, Next, Prize, Shown, Text, What};
use serde_json::json;
use uuid::Uuid;

/// Not a real one.
const KEY: &str = "MADE-UPKEY-FORTESTS";

/// Ann gives to Tess.
struct Setting {
    server: Server,
    id: Uuid,
    ann: App,
    tess: App,
    /// The own conversation of Tess.
    own: Uuid,
}

fn setting() -> Setting {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let (own, mut all) = person(&mut server, TESS, 1);
    let mut tess = all.remove(0);
    let id = talk(&mut server, PAIR, &mut ann, &[&tess]);
    tess.run(&mut server, id);
    Setting { server, id, ann, tess, own }
}

/// Ann compared codes with this device.
fn verify(ann: &mut App, id: Uuid, other: &App) {
    ann.messages.compared(id, other.identity, &other.device_key).unwrap();
}

fn prize() -> Prize {
    Prize {
        giveaway: Uuid::from_u128(77),
        game: "Tower of Hats".into(),
        channel: "off-topic".into(),
        key: Some(KEY.into()),
    }
}

fn give(app: &mut App, id: Uuid, agreed: &[DeviceKey]) -> Uuid {
    let message = Uuid::new_v4();
    app.messages.give(id, message, &prize(), agreed, NOW).unwrap();
    message
}

fn refused(app: &App, id: Uuid) -> Vec<Uuid> {
    let waiting = app.messages.outgoing(id).unwrap();
    waiting.into_iter().filter(|one| one.is_refused).map(|one| one.id).collect()
}

fn key(app: &App, id: Uuid, message: Uuid) -> Option<String> {
    app.messages.message(id, message).unwrap().unwrap().text.prize.unwrap().key
}

/// Whether the server would get something to keep now.
fn message_of(next: Next) -> Option<Vec<u8>> {
    match next {
        Next::Post(post) => match post.what {
            What::Message { message, .. } => Some(message),
            _ => None,
        },
        _ => None,
    }
}

#[test]
fn a_key_goes_to_a_verified_device_and_is_gone_from_the_giver() {
    let Setting { mut server, id, mut ann, mut tess, .. } = setting();
    verify(&mut ann, id, &tess);
    let message = give(&mut ann, id, &[]);
    // The list of what waits says what it is, and not the key.
    assert!(ann.messages.outgoing(id).unwrap()[0].text.prize.as_ref().unwrap().key.is_none());
    let sealed = message_of(ann.messages.next(id, NOW, false).unwrap()).unwrap();
    assert!(!sealed.windows(KEY.len()).any(|part| part == KEY.as_bytes()));
    ann.run(&mut server, id);
    assert!(ann.messages.outgoing(id).unwrap().is_empty());
    assert!(!ann.messages.holds(KEY));
    assert_eq!(key(&ann, id, message), None);

    tess.run(&mut server, id);
    assert_eq!(key(&tess, id, message).as_deref(), Some(KEY));
    // The card in the channel finds it by the giveaway, as long as the conversation is there.
    let note = format!("won:{}", prize().giveaway);
    assert_eq!(tess.messages.note(&note).unwrap(), Some(format!("{id} {message}")));
    assert_eq!(ann.messages.note(&note).unwrap(), None);
    // The text that older apps, notices and the search use has no key.
    let shown = tess.messages.message(id, message).unwrap().unwrap().text;
    let body = shown.body.unwrap();
    assert_eq!(body, "You won a key for Tower of Hats. Update Null9 to see it.");
    assert!(tess.messages.search(KEY, 5).unwrap().is_empty());
    assert_eq!(tess.messages.search("hats", 5).unwrap().len(), 1);
}

#[test]
fn the_giver_hears_once_that_the_key_arrived() {
    let Setting { mut server, id, mut ann, mut tess, .. } = setting();
    verify(&mut ann, id, &tess);
    let message = give(&mut ann, id, &[]);
    ann.run(&mut server, id);
    assert!(!ann.messages.has_got(id, message).unwrap());

    tess.run(&mut server, id);
    // Reading it says nothing yet: the app decides when.
    ann.run(&mut server, id);
    assert!(!ann.messages.has_got(id, message).unwrap());
    assert_eq!(tess.messages.say_got(id, NOW).unwrap(), 1);
    assert_eq!(tess.messages.say_got(id, NOW).unwrap(), 0);
    tess.run(&mut server, id);
    assert_eq!(tess.messages.say_got(id, NOW).unwrap(), 0);
    ann.run(&mut server, id);
    assert!(ann.messages.has_got(id, message).unwrap());
    // It shows nowhere, makes no notice and counts as nothing new.
    assert_eq!(ann.messages.summary(id).unwrap().unread, 0);
    let page = ann.messages.entries(id, None, 50).unwrap();
    assert_eq!(page.entries.iter().filter(|one| matches!(one, Shown::Message(_))).count(), 1);
    assert!(ann.events.iter().any(|event| matches!(
        event,
        Event::Message { content: Some(Content::Got { of }), quiet: true, .. } if *of == message
    )));
}

#[test]
fn nobody_can_say_it_for_the_winner() {
    let Setting { mut server, id, mut ann, tess, .. } = setting();
    verify(&mut ann, id, &tess);
    let message = give(&mut ann, id, &[]);
    ann.run(&mut server, id);
    ann.messages.write_raw(id, "got", json!({ "of": message }), true, NOW).unwrap();
    ann.run(&mut server, id);
    assert!(!ann.messages.has_got(id, message).unwrap());
    let got = ann.messages.write(id, &Content::Got { of: message }, NOW);
    assert!(matches!(got, Err(Error::Rule(_))));
}

#[test]
fn a_device_that_was_not_compared_holds_back_the_key_and_nothing_else() {
    let Setting { mut server, id, mut ann, mut tess, .. } = setting();
    let message = give(&mut ann, id, &[]);
    ann.say(&mut server, id, "hello");
    assert_eq!(refused(&ann, id), [message]);
    tess.run(&mut server, id);
    assert_eq!(tess.heard(), ["hello"]);
    // Trying again changes nothing.
    ann.messages.retry(id, message).unwrap();
    ann.run(&mut server, id);
    assert_eq!(refused(&ann, id), [message]);

    let agreed = [DeviceKey(tess.device_key.clone())];
    ann.messages.give_anyway(id, message, &agreed).unwrap();
    ann.run(&mut server, id);
    tess.run(&mut server, id);
    assert_eq!(key(&tess, id, message).as_deref(), Some(KEY));
    let missing =
        tess.events.iter().any(|event| matches!(event, Event::Message { missing: 1.., .. }));
    assert!(!missing);
}

#[test]
fn a_device_that_comes_in_between_holds_back_the_key() {
    let Setting { mut server, id, mut ann, mut tess, own } = setting();
    verify(&mut ann, id, &tess);
    let message = give(&mut ann, id, &[]);
    // It is sealed already, when Tess brings her second device.
    assert!(message_of(ann.messages.next(id, NOW, false).unwrap()).is_some());
    let mut second = App::new(TESS);
    server.stock(&mut second);
    approve(&mut server, own, &mut tess, &mut second);
    tess.add(&mut server, id, &[second.identity]).unwrap();
    tess.run(&mut server, id);
    second.run(&mut server, id);

    ann.run(&mut server, id);
    assert_eq!(refused(&ann, id), [message]);
    verify(&mut ann, id, &second);
    ann.messages.retry(id, message).unwrap();
    ann.run(&mut server, id);
    for app in [&mut tess, &mut second] {
        app.run(&mut server, id);
        assert_eq!(key(app, id, message).as_deref(), Some(KEY));
    }
}

#[test]
fn agreeing_to_one_device_is_not_agreeing_to_the_next() {
    let Setting { mut server, id, mut ann, mut tess, own } = setting();
    let message = give(&mut ann, id, &[DeviceKey(tess.device_key.clone())]);
    let mut second = App::new(TESS);
    server.stock(&mut second);
    approve(&mut server, own, &mut tess, &mut second);
    tess.add(&mut server, id, &[second.identity]).unwrap();
    tess.run(&mut server, id);
    ann.run(&mut server, id);
    assert_eq!(refused(&ann, id), [message]);
}

#[test]
fn no_other_device_or_copy_of_the_giver_keeps_the_key() {
    let mut server = Server::new();
    let mut all = person(&mut server, ANN, 2).1;
    let mut tess = person(&mut server, TESS, 1).1.remove(0);
    let (mut ann, mut other) = (all.remove(0), all.remove(0));
    let id = talk(&mut server, PAIR, &mut ann, &[&other, &tess]);
    other.run(&mut server, id);
    tess.run(&mut server, id);
    verify(&mut ann, id, &tess);
    let message = give(&mut ann, id, &[]);
    ann.run(&mut server, id);
    other.run(&mut server, id);
    assert_eq!(key(&other, id, message), None);
    assert!(!other.messages.holds(KEY));
}

#[test]
fn a_key_that_waits_can_be_taken_back() {
    let Setting { mut server, id, mut ann, mut tess, .. } = setting();
    let message = give(&mut ann, id, &[]);
    ann.run(&mut server, id);
    ann.messages.discard(id, message).unwrap();
    assert!(!ann.messages.holds(KEY) && ann.messages.outgoing(id).unwrap().is_empty());
    // Doing it again after the program ended is no second message.
    verify(&mut ann, id, &tess);
    for _ in 0..2 {
        ann.messages.give(id, message, &prize(), &[], NOW).unwrap();
    }
    ann = ann.restart();
    ann.run(&mut server, id);
    ann.messages.give(id, message, &prize(), &[], NOW).unwrap();
    ann.run(&mut server, id);
    tess.run(&mut server, id);
    let page = tess.messages.entries(id, None, 50).unwrap();
    assert_eq!(page.entries.iter().filter(|one| matches!(one, Shown::Message(_))).count(), 1);
}

#[test]
fn a_key_that_the_server_did_not_take_waits_for_its_giver() {
    let Setting { mut server, id, mut ann, mut tess, .. } = setting();
    verify(&mut ann, id, &tess);
    let message = give(&mut ann, id, &[]);
    let Next::Post(post) = ann.messages.next(id, NOW, false).unwrap() else { panic!("it can go") };
    assert!(matches!(ann.messages.discard(id, message), Err(Error::OnItsWay)));
    ann.messages.hold_prize(id, post.nonce).unwrap();
    assert_eq!(refused(&ann, id), [message]);
    assert!(message_of(ann.messages.next(id, NOW, false).unwrap()).is_none());
    ann.messages.discard(id, message).unwrap();
    assert!(!ann.messages.holds(KEY));

    // What else waits stays as it is.
    ann.messages.write(id, &Content::text("Hello"), NOW).unwrap();
    let Next::Post(post) = ann.messages.next(id, NOW, false).unwrap() else { panic!("it can go") };
    ann.messages.hold_prize(id, post.nonce).unwrap();
    assert!(refused(&ann, id).is_empty());
    ann.run(&mut server, id);
    tess.run(&mut server, id);
    assert_eq!(tess.messages.outgoing(id).unwrap().len(), 0);
}

#[test]
fn a_key_goes_only_to_one_person() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let tess = person(&mut server, TESS, 1).1.remove(0);
    let group = talk(&mut server, Kind::Group, &mut ann, &[&tess]);
    let id = Uuid::new_v4();
    let given = ann.messages.give(group, id, &prize(), &[], NOW);
    assert!(matches!(given, Err(Error::Rule(_))));
    // And only with the call that checks the devices.
    let text = Text { prize: Some(prize()), ..Text::default() };
    let written = ann.messages.write(group, &Content::Text(text), NOW);
    assert!(matches!(written, Err(Error::Rule(_))));
}

#[test]
fn nothing_about_a_key_stays_once_the_conversation_is_forgotten() {
    let Setting { mut server, id, mut ann, mut tess, .. } = setting();
    verify(&mut ann, id, &tess);
    give(&mut ann, id, &[]);
    ann.run(&mut server, id);
    tess.run(&mut server, id);
    tess.messages.forget(id).unwrap();
    assert!(!tess.messages.holds(KEY));
    assert_eq!(tess.messages.note(&format!("won:{}", prize().giveaway)).unwrap(), None);
}
