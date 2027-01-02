//! What a conversation looks like on this device: messages with their corrections and
//! reactions, what happened in between, and search.

mod common;

use common::{ANN, App, BO, NOW, PAIR, Server, TESS, approve, person, talk};
use null9_call_keys::direct::Kind;
use null9_messages::{
    Content, Entry, EntryKind, Error, File, Found, Message, News, NewsKind, Next, Shown, Text,
};
use serde_json::json;
use uuid::Uuid;

fn pair() -> (Server, Uuid, App, App) {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let mut tess = person(&mut server, TESS, 1).1.remove(0);
    let id = talk(&mut server, PAIR, &mut ann, &[&tess]);
    tess.run(&mut server, id);
    (server, id, ann, tess)
}

fn all(app: &App, id: Uuid) -> Vec<Shown> {
    app.messages.entries(id, None, 1_000).unwrap().entries
}

fn messages(app: &App, id: Uuid) -> Vec<Message> {
    let message = |shown| match shown {
        Shown::Message(message) => Some(message),
        Shown::News(_) => None,
    };
    all(app, id).into_iter().filter_map(message).collect()
}

fn texts(app: &App, id: Uuid) -> Vec<String> {
    messages(app, id).into_iter().map(|message| message.text.body.unwrap_or_default()).collect()
}

fn news(app: &App, id: Uuid) -> Vec<News> {
    let news = |shown| match shown {
        Shown::News(news) => Some(news),
        Shown::Message(_) => None,
    };
    all(app, id).into_iter().filter_map(news).collect()
}

fn kinds(app: &App, id: Uuid) -> Vec<NewsKind> {
    news(app, id).into_iter().map(|news| news.kind).collect()
}

fn found(app: &App, words: &str) -> Vec<String> {
    let found = app.messages.search(words, 50).unwrap();
    found.into_iter().map(|one| one.message.text.body.unwrap_or_default()).collect()
}

fn write(app: &mut App, server: &mut Server, id: Uuid, content: Content) -> Uuid {
    let message = app.messages.write(id, &content, app.now).unwrap();
    app.run(server, id);
    message
}

fn file_holds(app: &App, text: &str) -> bool {
    app.messages.holds(text)
}

#[test]
fn both_see_the_same_conversation_in_order() {
    let (mut server, id, mut ann, mut tess) = pair();
    let first = write(&mut ann, &mut server, id, Content::text("one"));
    let answer = Text { body: Some("two".into()), reply_to: Some(first), ..Text::default() };
    write(&mut tess, &mut server, id, Content::Text(answer));
    ann.run(&mut server, id);
    for app in [&ann, &tess] {
        let shown = messages(app, id);
        assert_eq!(texts(app, id), ["one", "two"]);
        assert_eq!((shown[0].id, shown[1].text.reply_to), (Some(first), Some(first)));
        assert_eq!((shown[0].from.identity, shown[1].from.identity), (ann.identity, tess.identity));
        assert_eq!(shown[0].said_at.as_deref(), Some("2026-12-30T08:00:00Z"));
        assert!(!shown[0].is_edited);
        // The conversation was made with both of them, so nobody was added to it.
        assert!(news(app, id).is_empty());
    }
}

#[test]
fn older_entries_come_page_by_page() {
    let (mut server, id, mut ann, _) = pair();
    for number in 0..7 {
        ann.say(&mut server, id, &number.to_string());
    }
    let mut before = None;
    let mut pages = vec![];
    loop {
        let page = ann.messages.entries(id, before, 3).unwrap();
        before = page.entries.first().map(Shown::number);
        pages.push(page.entries.len());
        if !page.has_older {
            break;
        }
    }
    assert_eq!(pages, [3, 3, 1]);
}

#[test]
fn only_the_author_can_correct_or_delete() {
    let (mut server, id, mut ann, mut tess) = pair();
    let of = write(&mut ann, &mut server, id, Content::text("diner at eight"));
    tess.run(&mut server, id);
    write(&mut tess, &mut server, id, Content::Edit { of, body: "never".into() });
    write(&mut tess, &mut server, id, Content::Delete { of });
    ann.run(&mut server, id);
    assert_eq!(
        (texts(&ann, id), texts(&tess, id)),
        (vec!["diner at eight".into()], texts(&ann, id))
    );

    write(&mut ann, &mut server, id, Content::Edit { of, body: "dinner at nine".into() });
    write(&mut ann, &mut server, id, Content::Edit { of, body: "dinner at eight".into() });
    tess.run(&mut server, id);
    for app in [&ann, &tess] {
        assert_eq!(texts(app, id), ["dinner at eight"]);
        assert!(messages(app, id)[0].is_edited);
        assert_eq!(found(app, "dinner"), ["dinner at eight"]);
        assert!(found(app, "diner").is_empty() && found(app, "nine").is_empty());
    }

    write(&mut ann, &mut server, id, Content::Delete { of });
    tess.run(&mut server, id);
    for app in [&ann, &tess] {
        assert!(all(app, id).is_empty());
        assert!(found(app, "dinner").is_empty());
        assert!(app.messages.message(id, of).unwrap().is_none());
        assert!(!file_holds(app, "eight") && !file_holds(app, "nine"));
    }
}

#[test]
fn what_is_about_a_message_can_come_before_it() {
    let (mut server, id, mut ann, mut tess) = pair();
    let ids = [Uuid::new_v4(), Uuid::new_v4()];
    let raw = |app: &mut App, kind: &str, body| {
        app.messages.write_raw(id, kind, body, true, NOW).unwrap();
    };
    raw(&mut ann, "edit", json!({ "of": ids[0], "body": "right" }));
    raw(&mut ann, "react", json!({ "of": ids[0], "emoji": "👍", "on": true }));
    raw(&mut ann, "delete", json!({ "of": ids[1] }));
    raw(&mut ann, "text", json!({ "id": ids[0], "body": "wrong" }));
    raw(&mut ann, "text", json!({ "id": ids[1], "body": "secret" }));
    raw(&mut ann, "edit", json!({ "of": ids[1], "body": "secret too" }));
    ann.run(&mut server, id);
    tess.run(&mut server, id);
    assert_eq!(texts(&tess, id), ["right"]);
    assert_eq!(messages(&tess, id)[0].reactions.len(), 1);
    assert_eq!(found(&tess, "right"), ["right"]);
    assert!(found(&tess, "secret").is_empty() && !file_holds(&tess, "secret"));
}

#[test]
fn each_person_has_a_reaction_once_and_can_take_it_back() {
    let (mut server, id, mut ann, mut tess) = pair();
    let of = write(&mut ann, &mut server, id, Content::text("cake?"));
    tess.run(&mut server, id);
    let react = |emoji: &str, on| Content::React { of, emoji: emoji.into(), on };
    write(&mut tess, &mut server, id, react("🎂", true));
    write(&mut tess, &mut server, id, react("🎂", true));
    write(&mut tess, &mut server, id, react("👍", true));
    ann.run(&mut server, id);
    write(&mut ann, &mut server, id, react("👍", true));
    write(&mut ann, &mut server, id, react("🎂", true));
    tess.run(&mut server, id);
    write(&mut tess, &mut server, id, react("👍", false));
    ann.run(&mut server, id);
    for app in [&ann, &tess] {
        let shown = messages(app, id).remove(0);
        let shown: Vec<_> =
            shown.reactions.iter().map(|one| (one.emoji.as_str(), one.users.clone())).collect();
        assert_eq!(shown, [("🎂", vec![TESS, ANN]), ("👍", vec![ANN])]);
    }
}

#[test]
fn search_finds_whole_words_on_this_device() {
    let (mut server, id, mut ann, mut tess) = pair();
    ann.say(&mut server, id, "The boat leaves at noon");
    ann.say(&mut server, id, "Two boats, one captain");
    tess.run(&mut server, id);
    tess.say(&mut server, id, "Which BOAT?");
    let tess = tess.restart();
    assert_eq!(found(&tess, "boat"), ["Which BOAT?", "The boat leaves at noon"]);
    assert_eq!(found(&tess, "noon boat"), ["The boat leaves at noon"]);
    assert_eq!(found(&tess, "\"leaves noon\""), Vec::<String>::new());
    assert_eq!(found(&tess, "\"leaves at noon"), ["The boat leaves at noon"]);
    // Nothing that someone types is a question of its own to the database.
    for odd in ["", "  ", "?", "\"", "body:boat*", "NEAR(", "' OR 1=1", "-", "boat AND"] {
        assert!(tess.messages.search(odd, 50).is_ok(), "{odd}");
    }
    assert_eq!(tess.messages.search("boat", 1).unwrap().len(), 1);
}

#[test]
fn a_group_has_a_name_and_tells_who_came_and_went() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let mut tess = person(&mut server, TESS, 1).1.remove(0);
    let mut bo = person(&mut server, BO, 1).1.remove(0);
    let id = talk(&mut server, Kind::Group, &mut ann, &[&tess]);
    tess.run(&mut server, id);
    write(&mut tess, &mut server, id, Content::Name { name: "Boat".into() });
    ann.run(&mut server, id);
    ann.add(&mut server, id, &[bo.identity]).unwrap();
    ann.run(&mut server, id);
    bo.run(&mut server, id);
    tess.run(&mut server, id);
    ann.messages.take_out(id, BO).unwrap();
    ann.run(&mut server, id);
    tess.run(&mut server, id);
    bo.run(&mut server, id);
    tess.messages.leave(id).unwrap();
    tess.run(&mut server, id);
    ann.read(&server, id).unwrap();
    let Next::Post(tidy) = ann.messages.next(id, NOW, true).unwrap() else { panic!() };
    server.post(id, ann.identity, &tidy).unwrap();
    ann.run(&mut server, id);
    tess.read(&server, id).unwrap();

    let told = |app: &App| -> Vec<_> {
        news(app, id).into_iter().map(|news| (news.kind, news.by, news.about)).collect()
    };
    let shared = [
        (NewsKind::Renamed, Some(TESS), vec![]),
        (NewsKind::Added, Some(ANN), vec![BO]),
        (NewsKind::TakenOut, Some(ANN), vec![BO]),
        (NewsKind::Left, Some(TESS), vec![]),
    ];
    assert_eq!(told(&ann), shared);
    assert_eq!(told(&tess), shared);
    assert_eq!(told(&bo), [(NewsKind::NoOlder, None, vec![]), shared[2].clone()]);
    assert_eq!(news(&ann, id)[0].name, "Boat");
    assert_eq!(ann.messages.summary(id).unwrap().name, "Boat");
    // Bo came later, and nobody said the name since.
    assert_eq!(bo.messages.summary(id).unwrap().name, "");
}

#[test]
fn a_pair_has_no_name() {
    let (mut server, id, mut ann, mut tess) = pair();
    write(&mut ann, &mut server, id, Content::Name { name: "Mine".into() });
    tess.run(&mut server, id);
    assert!(all(&tess, id).is_empty());
    assert_eq!(tess.messages.summary(id).unwrap().name, "");
}

#[test]
fn a_new_device_says_who_confirmed_it() {
    let mut server = Server::new();
    let (own, mut tess) = person(&mut server, TESS, 1);
    let mut phone = tess.remove(0);
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let id = talk(&mut server, PAIR, &mut ann, &[&phone]);
    phone.run(&mut server, id);
    let mut laptop = App::new(TESS);
    server.stock(&mut laptop);
    approve(&mut server, own, &mut phone, &mut laptop);
    phone.add(&mut server, id, &[laptop.identity]).unwrap();
    phone.run(&mut server, id);
    ann.run(&mut server, id);
    let told = news(&ann, id).remove(0);
    assert_eq!((told.kind, told.by), (NewsKind::DeviceConfirmed, Some(TESS)));

    // This one has only the server's word.
    let mut stranger = App::new(TESS);
    server.stock(&mut stranger);
    ann.add(&mut server, id, &[stranger.identity]).unwrap();
    ann.run(&mut server, id);
    assert_eq!(kinds(&ann, id), [NewsKind::DeviceConfirmed, NewsKind::StartedOver]);

    // When the server ends a sign-in, the app never says that Tess left.
    server.remove(id, laptop.identity);
    ann.read(&server, id).unwrap();
    let Next::Post(tidy) = ann.messages.next(id, NOW, true).unwrap() else { panic!() };
    server.post(id, ann.identity, &tidy).unwrap();
    ann.run(&mut server, id);
    let told = news(&ann, id).pop().unwrap();
    assert_eq!((told.kind, told.by, told.about), (NewsKind::DeviceEnded, None, vec![TESS]));
}

#[test]
fn a_device_that_nobody_confirmed_changes_nothing_older() {
    let (mut server, id, mut ann, mut tess) = pair();
    let kept = write(&mut tess, &mut server, id, Content::text("kept"));
    let gone = write(&mut tess, &mut server, id, Content::text("gone"));
    ann.run(&mut server, id);
    let mut stranger = App::new(TESS);
    server.stock(&mut stranger);
    ann.add(&mut server, id, &[stranger.identity]).unwrap();
    ann.run(&mut server, id);
    stranger.read(&server, id).unwrap();
    stranger.messages.trust_without_asking(TESS, &tess.device_key);
    stranger.messages.trust_without_asking(TESS, &stranger.device_key.clone());
    write(&mut stranger, &mut server, id, Content::Edit { of: kept, body: "changed".into() });
    write(&mut stranger, &mut server, id, Content::Delete { of: gone });
    ann.run(&mut server, id);
    assert_eq!(texts(&ann, id), ["kept", "gone"]);
    assert_eq!(found(&ann, "gone"), ["gone"]);

    // Once Ann compared codes, it was Tess all along.
    ann.messages.compared(id, stranger.identity, &stranger.device_key).unwrap();
    assert_eq!(texts(&ann, id), ["changed"]);
    assert!(!file_holds(&ann, "gone"));
}

#[test]
fn what_is_missing_has_a_place() {
    let (mut server, id, mut ann, mut tess) = pair();
    ann.say(&mut server, id, "one");
    tess.run(&mut server, id);
    ann.messages.write_raw(id, "sparkle", json!({}), false, NOW).unwrap();
    ann.messages.write_raw(id, "glitter", json!({}), true, NOW).unwrap();
    ann.run(&mut server, id);
    tess.run(&mut server, id);
    assert_eq!(kinds(&tess, id), [NewsKind::NewerApp]);

    ann.say(&mut server, id, "two");
    let line = server.lines.get_mut(&id).unwrap();
    let entry = line.entries.last_mut().unwrap();
    let number = entry.number;
    *entry =
        Entry { kind: EntryKind::Erased, from: None, nonce: None, data: vec![], ..entry.clone() };
    tess.run(&mut server, id);
    let told = news(&tess, id).pop().unwrap();
    assert_eq!((told.kind, told.by, told.number), (NewsKind::Erased, None, number));

    // A server that holds something back can't hide it once the next message is there.
    ann.read(&server, id).unwrap();
    ann.messages.write(id, &Content::text("held back"), NOW).unwrap();
    ann.run(&mut server, id);
    ann.say(&mut server, id, "after");
    let line = server.lines.get_mut(&id).unwrap();
    let mut after = line.entries.pop().unwrap();
    let held = line.entries.pop().unwrap();
    after.number = held.number;
    line.entries.push(after);
    tess.run(&mut server, id);
    let shown = all(&tess, id);
    let [.., Shown::News(missing), Shown::Message(message)] = shown.as_slice() else { panic!() };
    assert_eq!((missing.kind, missing.by), (NewsKind::Missing, Some(ANN)));
    assert_eq!(missing.number, message.number);
}

#[test]
fn a_time_without_keys_is_a_gap() {
    let (mut server, id, mut ann, mut tess) = pair();
    ann.say(&mut server, id, "one");
    tess.run(&mut server, id);
    ann.say(&mut server, id, "broken");
    server.lines.get_mut(&id).unwrap().entries.last_mut().unwrap().data[40] ^= 1;
    tess.read(&server, id).unwrap();
    server.remove(id, tess.identity);
    ann.read(&server, id).unwrap();
    ann.add(&mut server, id, &[tess.identity]).unwrap();
    ann.run(&mut server, id);
    tess.now = NOW + 60_000;
    tess.run(&mut server, id);
    let told = news(&tess, id);
    assert_eq!(told.len(), 1);
    assert_eq!((told[0].kind, told[0].sent_at), (NewsKind::Gap, NOW));
    assert_eq!(told[0].until, Some(NOW + 60_000));
    // The device that everyone knew came back, so nobody else sees anything.
    assert!(news(&ann, id).is_empty());
    ann.say(&mut server, id, "two");
    tess.run(&mut server, id);
    assert_eq!(texts(&tess, id), ["one", "two"]);
}

#[test]
fn the_list_knows_what_is_unread() {
    let (mut server, id, mut ann, mut tess) = pair();
    let before = tess.messages.summary(id).unwrap();
    assert_eq!((before.unread, before.last_at, before.kind), (0, None, PAIR));
    let of = write(&mut ann, &mut server, id, Content::text("one"));
    write(&mut ann, &mut server, id, Content::text("two"));
    tess.run(&mut server, id);
    write(&mut tess, &mut server, id, Content::React { of, emoji: "👍".into(), on: true });
    let there = tess.messages.summary(id).unwrap();
    assert_eq!((there.unread, there.last_at), (2, Some(NOW)));
    assert_eq!(there.number, server.last(id));
    tess.messages.set_read(id, messages(&tess, id)[0].number).unwrap();
    assert_eq!(tess.messages.summary(id).unwrap().unread, 1);
    tess.messages.set_read(id, there.number).unwrap();
    // Another device that is behind takes nothing back.
    tess.messages.set_read(id, 1).unwrap();
    assert_eq!(tess.messages.summary(id).unwrap().unread, 0);
    ann.run(&mut server, id);
    assert_eq!(ann.messages.summary(id).unwrap().unread, 0);
    let tess = tess.restart();
    let all: Vec<_> = tess.messages.summaries().unwrap().into_iter().map(|one| one.id).collect();
    assert!(all.contains(&id));
}

#[test]
fn what_waits_is_listed_and_can_be_dropped_or_tried_again() {
    let (mut server, id, mut ann, mut tess) = pair();
    let first = ann.messages.write(id, &Content::text("one"), NOW).unwrap();
    let second = ann.messages.write(id, &Content::text("two"), NOW).unwrap();
    let waiting = ann.messages.outgoing(id).unwrap();
    assert_eq!(waiting.iter().map(|one| one.id).collect::<Vec<_>>(), [first, second]);
    assert_eq!(waiting[0].text.body.as_deref(), Some("one"));
    assert!(!waiting[0].is_refused);
    ann.messages.discard(id, second).unwrap();

    // The server may have this one already.
    let Next::Post(post) = ann.messages.next(id, NOW, false).unwrap() else { panic!() };
    assert_eq!(ann.messages.discard(id, first).err(), Some(Error::OnItsWay));
    ann.messages.refused(id, post.nonce).unwrap();
    assert!(ann.messages.outgoing(id).unwrap()[0].is_refused);
    assert_eq!(ann.messages.next(id, NOW, false).unwrap(), Next::Nothing);
    ann.messages.retry(id, first).unwrap();
    ann.run(&mut server, id);
    tess.run(&mut server, id);
    assert!(ann.messages.outgoing(id).unwrap().is_empty());
    assert_eq!((texts(&ann, id), texts(&tess, id)), (vec!["one".into()], vec!["one".into()]));

    ann.messages.write(id, &Content::text("three"), NOW).unwrap();
    let Next::Post(post) = ann.messages.next(id, NOW, false).unwrap() else { panic!() };
    ann.messages.refused(id, post.nonce).unwrap();
    let third = ann.messages.outgoing(id).unwrap()[0].id;
    ann.messages.discard(id, third).unwrap();
    assert!(ann.messages.outgoing(id).unwrap().is_empty());
    ann.say(&mut server, id, "four");
    tess.run(&mut server, id);
    assert!(news(&tess, id).is_empty());
}

#[test]
fn a_message_dropped_at_the_last_moment_does_not_look_held_back() {
    let (mut server, id, mut ann, mut tess) = pair();
    let dropped = ann.messages.write(id, &Content::text("secret"), NOW).unwrap();
    ann.messages.next(id, NOW, false).unwrap();
    // It never arrived, and has its place in the count already.
    ann.messages.stale(id).unwrap();
    ann.messages.discard(id, dropped).unwrap();
    assert!(ann.messages.outgoing(id).unwrap().is_empty());
    assert!(!file_holds(&ann, "secret"));
    ann.say(&mut server, id, "next");
    tess.run(&mut server, id);
    assert_eq!(texts(&tess, id), ["next"]);
    assert!(news(&tess, id).is_empty());
}

#[test]
fn emptying_takes_the_messages_and_leaves_the_conversation() {
    let (mut server, id, mut ann, mut tess) = pair();
    ann.say(&mut server, id, "secret");
    tess.run(&mut server, id);
    tess.messages.empty(id).unwrap();
    assert!(all(&tess, id).is_empty() && found(&tess, "secret").is_empty());
    assert!(!file_holds(&tess, "secret"));
    let there = tess.messages.summary(id).unwrap();
    assert_eq!((there.unread, there.number), (0, server.last(id)));
    ann.say(&mut server, id, "next");
    tess.run(&mut server, id);
    assert_eq!(texts(&tess, id), ["next"]);
    assert!(news(&tess, id).is_empty());
    assert_eq!(texts(&ann, id), ["secret", "next"]);

    tess.messages.forget(id).unwrap();
    assert!(!file_holds(&tess, "next"));
    assert_eq!(tess.messages.number(id).unwrap(), None);
    // Declining and joining at the same time both do it.
    tess.messages.forget(id).unwrap();
}

#[test]
fn the_files_of_a_conversation_come_newest_first_and_in_pages() {
    let (mut server, id, mut ann, mut tess) = pair();
    let with_file = |name: &str, voice: bool| {
        let media_type = "application/octet-stream".into();
        let (name, key) = (name.to_owned(), vec![7; 32]);
        let files = vec![File { id: Uuid::new_v4(), name, size: 1, media_type, key, words: None }];
        Content::Text(Text { files, voice, ..Text::default() })
    };
    let names = |app: &App, before, most| -> Vec<String> {
        let found = app.messages.with_files(id, before, most).unwrap();
        found.into_iter().map(|one| one.text.files[0].name.clone()).collect()
    };
    let old = write(&mut ann, &mut server, id, with_file("old", false));
    ann.say(&mut server, id, "I sent some \"files\"");
    write(&mut ann, &mut server, id, with_file("voice", true));
    write(&mut ann, &mut server, id, with_file("middle", false));
    write(&mut ann, &mut server, id, with_file("new", false));
    tess.run(&mut server, id);
    for app in [&ann, &tess] {
        assert_eq!(names(app, None, 50), ["new", "middle", "old"]);
        assert_eq!(names(app, None, 2), ["new", "middle"]);
        let last = app.messages.with_files(id, None, 2).unwrap()[1].number;
        assert_eq!(names(app, Some(last), 2), ["old"]);
        let last = app.messages.with_files(id, Some(last), 2).unwrap()[0].number;
        assert!(names(app, Some(last), 2).is_empty());
    }

    write(&mut ann, &mut server, id, Content::Delete { of: old });
    tess.run(&mut server, id);
    assert_eq!(names(&tess, None, 50), ["new", "middle"]);
    tess.messages.empty(id).unwrap();
    assert!(names(&tess, None, 50).is_empty());
}

#[test]
fn the_app_can_keep_notes_and_news_of_its_own() {
    let (_, id, mut ann, _) = pair();
    ann.messages.set_note("chats", Some("[1]")).unwrap();
    ann.messages.add_news(id, NewsKind::RunsGroup, None, &[TESS], NOW).unwrap();
    let mut ann = ann.restart();
    assert_eq!(ann.messages.note("chats").unwrap().as_deref(), Some("[1]"));
    let told = news(&ann, id).remove(0);
    assert_eq!((told.kind, told.about), (NewsKind::RunsGroup, vec![TESS]));
    ann.messages.set_note("chats", None).unwrap();
    assert_eq!(ann.messages.note("chats").unwrap(), None);
}

#[test]
fn files_are_known_until_their_message_is_deleted() {
    let (mut server, id, mut ann, mut tess) = pair();
    let known = |app: &App| {
        let all = app.messages.files().unwrap().into_iter();
        all.map(|one| (one.conversation, one.from, one.file.name)).collect::<Vec<_>>()
    };
    let with_file = |name: &str| {
        let file = File {
            id: Uuid::new_v4(),
            name: name.into(),
            size: 1,
            media_type: "text/plain".into(),
            key: vec![7; 32],
            words: None,
        };
        Content::Text(Text { files: vec![file], ..Text::default() })
    };
    // A text that only looks like it has some.
    write(&mut ann, &mut server, id, Content::text("\"files\": []"));
    let of = write(&mut ann, &mut server, id, with_file("map"));
    tess.run(&mut server, id);
    for app in [&ann, &tess] {
        assert_eq!(known(app), [(id, Some(ann.identity), "map".into())]);
    }
    // One that waits is needed too.
    ann.messages.write(id, &with_file("later"), NOW).unwrap();
    assert_eq!(known(&ann)[1], (id, None, "later".into()));

    ann.run(&mut server, id);
    write(&mut ann, &mut server, id, Content::Delete { of });
    tess.run(&mut server, id);
    for app in [&ann, &tess] {
        assert_eq!(known(app), [(id, Some(ann.identity), "later".into())]);
    }
}

fn picture(body: &str, words: &[&str]) -> Content {
    let file = |words: &&str| File {
        id: Uuid::new_v4(),
        name: "a.png".into(),
        size: 1,
        media_type: "application/octet-stream".into(),
        key: vec![7; 32],
        words: Some((*words).into()),
    };
    let body = Some(body.to_owned()).filter(|body| !body.is_empty());
    Content::Text(Text { body, files: words.iter().map(file).collect(), ..Text::default() })
}

/// The places of the pictures in which a search found the words, for each message.
fn found_in(app: &App, words: &str) -> Vec<Vec<usize>> {
    let place = |one: Found| {
        let files = &one.message.text.files;
        let find = |id: &Uuid| files.iter().position(|file| file.id == *id).unwrap();
        one.in_pictures.iter().map(find).collect()
    };
    app.messages.search(words, 50).unwrap().into_iter().map(place).collect()
}

fn words_of(app: &App, id: Uuid) -> Vec<Option<String>> {
    let all = messages(app, id).pop().unwrap().text.files.into_iter();
    all.map(|file| file.words).collect()
}

#[test]
fn search_finds_the_words_in_pictures_and_says_in_which() {
    let (mut server, id, mut ann, mut tess) = pair();
    let content = picture("Look at the boat", &["Route test\nRetry", "a boat, and a route"]);
    write(&mut ann, &mut server, id, content);
    ann.say(&mut server, id, "Which route?");
    tess.run(&mut server, id);
    for app in [&ann, &tess.restart()] {
        assert_eq!(found_in(app, "retry"), [[0]]);
        assert_eq!(found_in(app, "route"), [vec![], vec![0, 1]]);
        assert_eq!(found_in(app, "boat"), [[1]]);
        assert_eq!(found_in(app, "look"), [Vec::<usize>::new()]);
        // The text and each picture are searched on their own.
        assert!(found_in(app, "look retry").is_empty());
        assert!(found_in(app, "retry boat").is_empty());
    }
}

#[test]
fn a_correction_keeps_the_words_in_pictures_and_a_deletion_takes_them() {
    let (mut server, id, mut ann, mut tess) = pair();
    let of = write(&mut ann, &mut server, id, picture("old", &["zanzibar"]));
    write(&mut ann, &mut server, id, Content::Edit { of, body: "new".into() });
    write(&mut ann, &mut server, id, picture("", &["timbuktu"]));
    tess.run(&mut server, id);
    assert_eq!(found_in(&tess, "zanzibar"), [[0]]);
    assert!(file_holds(&tess, "zanzibar"));

    write(&mut ann, &mut server, id, Content::Delete { of });
    tess.run(&mut server, id);
    for app in [&ann, &tess] {
        assert!(found_in(app, "zanzibar").is_empty());
        assert!(!file_holds(app, "zanzibar"));
        assert_eq!(found_in(app, "timbuktu"), [[0]]);
    }
    tess.messages.empty(id).unwrap();
    ann.messages.forget(id).unwrap();
    for app in [&ann, &tess] {
        assert!(!file_holds(app, "timbuktu"));
    }
}

#[test]
fn words_that_do_not_fit_are_left_out_and_the_message_goes() {
    let (mut server, id, mut ann, mut tess) = pair();
    let (long, short) = ("wörd ".repeat(1_500), "small one");
    write(&mut ann, &mut server, id, picture(&"\u{1F6A2}".repeat(8_000), &[&long, short, &long]));
    tess.run(&mut server, id);
    let words = words_of(&tess, id);
    assert_eq!(words[1].as_deref(), Some(short));
    for one in [&words[0], &words[2]] {
        let one = one.as_deref().unwrap();
        // Some of both, and only whole words.
        assert!(one.len() > 1_000 && one.split(' ').all(|word| word == "wörd"), "{one}");
    }

    // If not even one fits, it goes without any.
    write(&mut ann, &mut server, id, picture("text", &["\u{1}", &"x".repeat(8_000)]));
    tess.run(&mut server, id);
    let words = words_of(&tess, id);
    assert_eq!((&words[0], words[1].as_ref().map(String::len)), (&None, Some(8_000)));
}

#[test]
fn signs_that_nobody_can_see_are_not_in_the_words() {
    let (mut server, id, mut ann, mut tess) = pair();
    let hidden = "\u{202E}pass\u{200B}word\t1\u{0}\n2 ";
    write(&mut ann, &mut server, id, picture("", &[hidden]));
    // Nor if a changed app sends them.
    let body = json!({ "files": [{
        "id": Uuid::new_v4(), "name": "a.png", "size": 1, "type": "", "words": hidden,
        "key": null9_messages::base64(&[7; 32]),
    }] });
    ann.messages.write_raw(id, "text", body, false, NOW).unwrap();
    ann.run(&mut server, id);
    tess.run(&mut server, id);
    assert_eq!(found_in(&tess, "password"), [[0], [0]]);
    for message in messages(&tess, id) {
        assert_eq!(message.text.files[0].words.as_deref(), Some("password 1\n2"));
    }
}

#[test]
fn a_file_from_before_learns_the_words_that_it_has() {
    let (mut server, id, mut ann, mut tess) = pair();
    let of = write(&mut ann, &mut server, id, picture("boat", &["zanzibar"]));
    write(&mut ann, &mut server, id, picture("boat", &["timbuktu"]));
    tess.run(&mut server, id);
    tess.messages.make_older();
    let mut tess = tess.restart();
    assert_eq!(found_in(&tess, "zanzibar"), [[0]]);
    assert_eq!(found(&tess, "boat").len(), 2);
    write(&mut ann, &mut server, id, Content::Delete { of });
    tess.run(&mut server, id);
    assert!(!file_holds(&tess, "zanzibar"));
    assert_eq!(found_in(&tess.restart(), "timbuktu"), [[0]]);
}
