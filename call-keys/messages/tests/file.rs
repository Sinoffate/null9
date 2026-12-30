//! The sealed file and the key packages in it.

mod common;

use common::{ANN, App, DAY, FILE_KEY, NOW, PAIR, Server, TESS, person, talk};
use null9_messages::{Content, Error, Messages, Next};

#[test]
fn it_opens_only_with_its_key() {
    let app = App::new(ANN);
    let App { messages, identity, path, saved, .. } = app;
    drop(messages);
    let wrong = Messages::open(&path, &[8; 32], identity, &saved);
    assert_eq!(wrong.err(), Some(Error::WrongKey));
    assert!(Messages::open(&path, &FILE_KEY, identity, &saved).is_ok());
}

#[test]
fn it_opens_only_for_its_person() {
    let App { messages, mut identity, path, saved, .. } = App::new(ANN);
    drop(messages);
    identity.user = TESS;
    assert_eq!(Messages::open(&path, &FILE_KEY, identity, &saved).err(), Some(Error::NotYours));
}

#[test]
fn only_one_program_has_it_open() {
    let app = App::new(ANN);
    let second = Messages::open(&app.path, &FILE_KEY, app.identity, &app.saved);
    assert_eq!(second.err(), Some(Error::InUse));
}

#[test]
fn nothing_in_the_folder_can_be_read() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let tess = person(&mut server, TESS, 1).1.remove(0);
    let id = talk(&mut server, PAIR, &mut ann, &[&tess]);
    for _ in 0..20 {
        ann.say(&mut server, id, "strawberries at midnight");
    }
    let folder = ann.path.parent().unwrap();
    let name = ann.path.file_name().unwrap().to_str().unwrap().to_owned();
    let mut files = 0;
    for file in std::fs::read_dir(folder).unwrap() {
        let file = file.unwrap();
        if !file.file_name().to_str().unwrap().starts_with(&name) {
            continue;
        }
        files += 1;
        let bytes = std::fs::read(file.path()).unwrap();
        for word in [&b"strawberries"[..], b"SQLite format", b"openmls"] {
            assert!(!bytes.windows(word.len()).any(|part| part == word));
        }
    }
    assert!(files >= 1);
}

#[cfg(unix)]
#[test]
fn nobody_else_on_the_computer_can_open_it() {
    use std::os::unix::fs::PermissionsExt as _;
    let app = App::new(ANN);
    let mode = std::fs::metadata(&app.path).unwrap().permissions().mode();
    assert_eq!(mode & 0o777, 0o600);
}

#[test]
fn packages_are_filled_up_only_when_few_are_left() {
    let mut app = App::new(ANN);
    let first = app.messages.packages(0, NOW).unwrap();
    assert_eq!(first.packages.len(), 50);
    assert!(first.last_resort.is_some());
    // The answer was lost, so the same ones go again.
    let again = app.messages.packages(0, NOW).unwrap();
    assert!(again.packages == first.packages && again.last_resort == first.last_resort);
    app.messages.packages_kept().unwrap();
    assert!(app.messages.packages(20, NOW).unwrap().packages.is_empty());
    let more = app.messages.packages(19, NOW).unwrap();
    assert_eq!((more.packages.len(), more.last_resort), (31, None));
}

#[test]
fn the_last_resort_is_replaced_each_week_and_then_forgotten() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let mut tess = person(&mut server, TESS, 1).1.remove(0);
    server.packages.get_mut(&tess.identity).unwrap().0.clear();
    let id = talk(&mut server, PAIR, &mut ann, &[&tess]);
    let old = server.offer(tess.identity);
    let new = tess.messages.packages(50, NOW + 7 * DAY).unwrap();
    assert!(new.last_resort.is_some_and(|new| new != old.key_package));
    tess.messages.packages_kept().unwrap();
    // The welcome that used the old one was still on its way.
    tess.read(&server, id).unwrap();
    tess.messages.forget_old_packages(NOW + 7 * DAY).unwrap();
    // Tess makes new keys even though she has nothing to say.
    let Next::Post(post) = tess.messages.next(id, NOW, false).unwrap() else { panic!() };
    assert!(matches!(post.what, null9_messages::What::Commit { .. }));
    // From now on the old one opens nothing.
    let offered =
        [null9_messages::Offered { identity: tess.identity, key_package: old.key_package }];
    let mut bo = person(&mut server, common::BO, 1).1.remove(0);
    let kind = null9_call_keys::direct::Kind::Group;
    let made = bo.messages.start(kind, &offered, server.key()).unwrap();
    let other = server.create(bo.identity, kind, &made);
    assert!(tess.read(&server, other).is_err());
}

#[test]
fn a_package_that_was_used_once_opens_nothing_more() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let mut tess = person(&mut server, TESS, 1).1.remove(0);
    let offered = [server.offer(tess.identity)];
    let mut ids = vec![];
    for _ in 0..2 {
        let new = ann.messages.start(PAIR, &offered, server.key()).unwrap();
        ids.push(server.create(ann.identity, PAIR, &new));
    }
    assert!(tess.read(&server, ids[0]).is_ok());
    assert!(tess.read(&server, ids[1]).is_err());
}

#[test]
fn a_new_group_that_was_not_answered_goes_again() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let tess = person(&mut server, TESS, 1).1.remove(0);
    let offered = [server.offer(tess.identity)];
    let new = ann.messages.start(PAIR, &offered, server.key()).unwrap();
    ann = ann.restart();
    assert_eq!(ann.messages.unanswered().unwrap(), std::slice::from_ref(&new));
    // The server had a conversation with Tess already, and ignored this group.
    let id = uuid::Uuid::new_v4();
    ann.messages.started(new.nonce, id, uuid::Uuid::new_v4(), 0, NOW).unwrap();
    assert!(ann.messages.unanswered().unwrap().is_empty());
    assert_eq!(ann.messages.number(id).unwrap(), None);
}

#[test]
fn a_new_group_that_was_refused_never_goes_again() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let tess = person(&mut server, TESS, 1).1.remove(0);
    let [refused, other] = [0, 1].map(|_| {
        let offered = [server.offer(tess.identity)];
        ann.messages.start(PAIR, &offered, server.key()).unwrap()
    });
    ann.messages.never_started(refused.nonce).unwrap();
    // Once more, as after an answer that came twice.
    ann.messages.never_started(refused.nonce).unwrap();
    ann = ann.restart();
    assert_eq!(ann.messages.unanswered().unwrap(), std::slice::from_ref(&other));
    let id = server.create(ann.identity, PAIR, &other);
    ann.messages.started(other.nonce, id, other.group_id, 0, NOW).unwrap();
    assert_eq!(ann.say(&mut server, id, "hello"), Next::Nothing);
}

#[test]
fn a_text_that_is_too_long_is_refused() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let tess = person(&mut server, TESS, 1).1.remove(0);
    let id = talk(&mut server, PAIR, &mut ann, &[&tess]);
    let long = Content::text(&"ä".repeat(8_001));
    assert_eq!(ann.messages.write(id, &long, NOW).err(), Some(Error::TooLarge));
    assert_eq!(ann.say(&mut server, id, &"ä".repeat(8_000)), Next::Nothing);
}

#[test]
fn signing_out_leaves_nothing() {
    let App { messages, path, .. } = App::new(ANN);
    drop(messages);
    let journal = std::path::PathBuf::from(format!("{}-journal", path.display()));
    std::fs::write(&journal, b"left behind").unwrap();
    Messages::delete(&path).unwrap();
    assert!(!path.exists() && !journal.exists());
    // Also when there is nothing any more.
    Messages::delete(&path).unwrap();
}
