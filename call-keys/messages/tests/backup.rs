//! The locked backup, which only a code opens.

mod common;

use std::{
    collections::HashMap,
    path::{Path, PathBuf},
};

use common::{ANN, App, BO, NOW, PAIR, Server, TESS, approve, person, talk};
use null9_call_keys::direct::Kind;
use null9_messages::{
    BackupCode, Content, EntryKind, Error, NewsKind, Next, Shown, Standing, Wait, base64,
};
use serde_json::{Value, json};
use uuid::Uuid;

/// Where the server keeps the sealed parts of one person, and the index.
struct Vault {
    index: Option<Vec<u8>>,
    parts: HashMap<Uuid, PathBuf>,
    folder: PathBuf,
}

impl Vault {
    fn new() -> Self {
        let folder = PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join(Uuid::new_v4().to_string());
        std::fs::create_dir(&folder).unwrap();
        Self { index: None, parts: HashMap::new(), folder }
    }

    fn index(&self) -> &[u8] {
        self.index.as_deref().unwrap()
    }

    /// Everything that the server can look into.
    fn bytes(&self) -> Vec<u8> {
        let mut all = self.index().to_vec();
        for path in self.parts.values() {
            all.extend(std::fs::read(path).unwrap());
        }
        all
    }
}

/// What the app does once an hour. Returns how many parts it sent.
fn back_up(app: &App, own: Uuid, vault: &mut Vault) -> Result<usize, Error> {
    let plan = app.messages.plan_backup(own, vault.index.as_deref())?;
    if !plan.is_needed() {
        return Ok(0);
    }
    let old: Vec<_> = plan.again.iter().map(|id| (*id, vault.parts[id].clone())).collect();
    let draft = app.messages.pack_backup(own, vault.index.as_deref(), &old, &vault.folder)?;
    let mut ids = Vec::new();
    for part in draft.parts() {
        assert_eq!(std::fs::metadata(&part.path).unwrap().len(), part.size);
        let id = Uuid::new_v4();
        vault.parts.insert(id, part.path.clone());
        ids.push(id);
    }
    let sealed = app.messages.seal_backup_index(own, draft, &ids)?;
    vault.parts.retain(|id, _| sealed.parts.contains(id));
    assert_eq!(vault.parts.len(), sealed.parts.len());
    vault.index = Some(sealed.index);
    Ok(ids.len())
}

/// Turns it on, and makes the first one.
fn turn_on(server: &mut Server, app: &mut App, own: Uuid, vault: &mut Vault) -> BackupCode {
    let code = BackupCode::new().unwrap();
    app.messages.turn_on_backup(own, &code, NOW).unwrap();
    app.run(server, own);
    vault.index = None;
    back_up(app, own, vault).unwrap();
    code
}

/// Takes everything back in, and returns how many messages are new.
fn take_back(app: &mut App, own: Uuid, vault: &Vault, code: &BackupCode) -> Result<u64, Error> {
    let mut new = 0;
    for part in app.messages.backup_parts(own, Some(code), vault.index())? {
        let path = &vault.parts[&part.id];
        assert_eq!(std::fs::metadata(path).unwrap().len(), part.size);
        new += app.messages.take_backup(own, Some(code), vault.index(), part.id, path)?.new;
    }
    Ok(new)
}

fn typed(code: &BackupCode) -> BackupCode {
    BackupCode::read(&code.text()).unwrap()
}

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

struct Setting {
    server: Server,
    own: Uuid,
    id: Uuid,
    ann: App,
    phone: App,
}

/// Ann and Tess wrote to each other.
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
    ann.run(&mut server, id);
    Setting { server, own, id, ann, phone }
}

/// Tess lost everything, and starts over with a device that nobody vouches for.
fn start_over(server: &mut Server) -> (Uuid, App) {
    let (own, mut apps) = person(server, TESS, 1);
    (own, apps.remove(0))
}

fn new_device(server: &mut Server, own: Uuid, old: &mut App) -> App {
    let mut new = App::new(TESS);
    server.stock(&mut new);
    approve(server, own, old, &mut new);
    new
}

fn let_in(server: &mut Server, id: Uuid, by: &mut App, new: &mut App) {
    by.read(server, id).unwrap();
    by.add(server, id, &[new.identity]).unwrap();
    by.run(server, id);
    new.run(server, id);
}

#[test]
fn the_code_brings_everything_back_after_losing_the_only_device() {
    let Setting { mut server, own, id, mut ann, mut phone } = setting();
    let of = write(&mut ann, &mut server, id, Content::text("diner"));
    write(&mut ann, &mut server, id, Content::Edit { of, body: "dinner".into() });
    phone.run(&mut server, id);
    write(&mut phone, &mut server, id, Content::React { of, emoji: "👍".into(), on: true });
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    drop(phone);

    let (own, mut laptop) = start_over(&mut server);
    assert_eq!(take_back(&mut laptop, own, &vault, &typed(&code)).unwrap(), 5);
    let mut laptop = laptop.restart();
    laptop.read(&server, own).unwrap();
    assert_eq!(texts(&laptop, id), ["one", "two", "dinner"]);
    let message = laptop.messages.message(id, of).unwrap().unwrap();
    assert!(message.is_edited);
    assert_eq!(message.from.identity, ann.identity);
    assert_eq!(message.reactions[0].users, [TESS]);
    assert_eq!(laptop.messages.search("dinner", 5).unwrap().len(), 1);
    assert!(news(&laptop, id).is_empty());

    // Others still see a device that nobody vouched for, and what they write comes behind.
    ann.add(&mut server, id, &[laptop.identity]).unwrap();
    ann.run(&mut server, id);
    laptop.run(&mut server, id);
    assert_eq!(ann.messages.next(id, NOW, false).unwrap(), Next::Nothing);
    ann.messages.write(id, &Content::text("is it you?"), NOW).unwrap();
    assert_eq!(ann.run(&mut server, id), Next::Wait(Wait::Held));
    // Taking it in once more changes nothing.
    assert_eq!(take_back(&mut laptop, own, &vault, &code).unwrap(), 0);
    assert_eq!(texts(&laptop, id), ["one", "two", "dinner"]);
}

#[test]
fn the_newest_message_that_came_back_is_known() {
    let Setting { mut server, own, mut phone, .. } = setting();
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    let (own, mut laptop) = start_over(&mut server);
    let part = laptop.messages.backup_parts(own, Some(&code), vault.index()).unwrap()[0].id;
    let path = &vault.parts[&part];
    let taken = laptop.messages.take_backup(own, Some(&code), vault.index(), part, path).unwrap();
    assert_eq!((taken.new, taken.newest), (2, Some(NOW)));
}

#[test]
fn a_wrong_code_opens_nothing_and_changes_nothing() {
    let Setting { mut server, own, id, mut ann, mut phone } = setting();
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    let (own, mut laptop) = start_over(&mut server);
    let part = laptop.messages.backup_parts(own, Some(&code), vault.index()).unwrap()[0].id;
    let wrong = BackupCode::new().unwrap();
    let refused = laptop.messages.backup_parts(own, Some(&wrong), vault.index()).err();
    assert_eq!(refused, Some(Error::WrongKey));
    let path = &vault.parts[&part];
    let refused = laptop.messages.take_backup(own, Some(&wrong), vault.index(), part, path).err();
    assert_eq!(refused, Some(Error::WrongKey));
    assert_eq!(laptop.messages.number(id).unwrap(), None);

    // The right code of somebody else.
    let own = own_of(&ann);
    let refused = ann.messages.backup_parts(own, Some(&code), vault.index()).err();
    assert_eq!(refused, Some(Error::WrongKey));

    // Nor does a device replace what it can't open.
    let code = BackupCode::new().unwrap();
    ann.messages.turn_on_backup(own, &code, NOW).unwrap();
    let refused = ann.messages.plan_backup(own, Some(vault.index())).err();
    assert_eq!(refused, Some(Error::WrongKey));
    let folder = &vault.folder;
    let refused = ann.messages.pack_backup(own, Some(vault.index()), &[], folder).err();
    assert_eq!(refused, Some(Error::WrongKey));
}

#[test]
fn the_server_can_read_nothing() {
    let Setting { mut server, own, id, mut ann, mut phone } = setting();
    let mut vault = Vault::new();
    ann.say(&mut server, id, "the quick brown fox");
    phone.run(&mut server, id);
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    let bytes = vault.bytes();
    let has = |what: &[u8]| bytes.windows(what.len()).any(|part| part == what);
    let raw = code.text().replace('-', "");
    for readable in ["fox", "body", "number", &id.to_string(), &ann.identity.user.to_string()] {
        assert!(!has(readable.as_bytes()), "{readable}");
    }
    assert!(!has(raw.as_bytes()) && !has(id.as_bytes()));
    // Sizes say only roughly how much there is.
    for path in vault.parts.values() {
        assert_eq!(std::fs::metadata(path).unwrap().len(), 33 + 16_384 + 16);
    }
    assert_eq!(vault.index().len(), 33 + 16_384 + 16);
    // Nor is the code on the device.
    assert!(!phone.messages.holds(&raw) && !phone.messages.holds(&code.text()));
}

#[test]
fn every_device_adds_only_what_is_missing() {
    let Setting { mut server, own, id, mut ann, mut phone } = setting();
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    let mut laptop = new_device(&mut server, own, &mut phone);
    let_in(&mut server, id, &mut phone, &mut laptop);
    // It got the key when it was approved, and has nothing to add yet.
    assert!(laptop.messages.has_backup(own).unwrap());
    assert_eq!(back_up(&laptop, own, &mut vault).unwrap(), 0);

    ann.run(&mut server, id);
    ann.say(&mut server, id, "three");
    laptop.run(&mut server, id);
    assert_eq!(back_up(&laptop, own, &mut vault).unwrap(), 1);
    phone.run(&mut server, id);
    assert_eq!(back_up(&phone, own, &mut vault).unwrap(), 0);
    phone.say(&mut server, id, "four");
    assert_eq!(back_up(&phone, own, &mut vault).unwrap(), 1);
    assert_eq!(vault.parts.len(), 3);

    let (own, mut tablet) = start_over(&mut server);
    assert_eq!(take_back(&mut tablet, own, &vault, &code).unwrap(), 4);
    assert_eq!(texts(&tablet, id), ["one", "two", "three", "four"]);
    assert!(news(&tablet, id).is_empty());
}

#[test]
fn what_no_device_added_shows_as_missing() {
    let Setting { mut server, own, id, mut phone, .. } = setting();
    let mut laptop = new_device(&mut server, own, &mut phone);
    let_in(&mut server, id, &mut phone, &mut laptop);
    laptop.say(&mut server, id, "three");
    // The laptop has no copy of what was before it, and the phone is lost.
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut laptop, own, &mut vault);
    let (own, mut tablet) = start_over(&mut server);
    take_back(&mut tablet, own, &vault, &code).unwrap();
    assert_eq!(texts(&tablet, id), ["three"]);
    assert_eq!(news(&tablet, id)[0].0, NewsKind::NoOlder);

    // The phone was found, and adds the rest.
    let phones = own_of(&phone);
    phone.run(&mut server, phones);
    phone.run(&mut server, id);
    assert_eq!(back_up(&phone, phones, &mut vault).unwrap(), 1);
    assert_eq!(take_back(&mut tablet, own, &vault, &code).unwrap(), 2);
    assert_eq!(texts(&tablet, id), ["one", "two", "three"]);
    assert!(news(&tablet, id).is_empty());
}

fn own_of(app: &App) -> Uuid {
    let is_own = |kind| matches!(kind, Kind::Own(_));
    app.messages.summaries().unwrap().into_iter().find(|one| is_own(one.kind)).unwrap().id
}

#[test]
fn what_the_person_emptied_here_is_not_said_to_be_there() {
    let Setting { mut server, own, id, mut phone, .. } = setting();
    phone.messages.empty(id).unwrap();
    phone.say(&mut server, id, "three");
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    let (own, mut laptop) = start_over(&mut server);
    take_back(&mut laptop, own, &vault, &code).unwrap();
    assert_eq!(texts(&laptop, id), ["three"]);
    assert_eq!(news(&laptop, id)[0].0, NewsKind::NoOlder);
}

#[test]
fn emptying_also_covers_what_only_came_back() {
    let Setting { mut server, own, id, mut phone, .. } = setting();
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    let (own, mut laptop) = start_over(&mut server);
    take_back(&mut laptop, own, &vault, &code).unwrap();
    laptop.messages.empty(id).unwrap();
    assert_eq!(take_back(&mut laptop, own, &vault, &code).unwrap(), 0);
    assert!(texts(&laptop, id).is_empty());
}

#[test]
fn a_deleted_message_leaves_the_backup() {
    let Setting { mut server, own, id, mut ann, mut phone } = setting();
    let gone = write(&mut ann, &mut server, id, Content::text("secret"));
    write(&mut ann, &mut server, id, Content::Edit { of: gone, body: "still secret".into() });
    ann.say(&mut server, id, "three");
    phone.run(&mut server, id);
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    let first = vault.parts.keys().copied().next().unwrap();
    let before = part_text(&phone, own, &vault, first);
    assert!(before.contains("secret") && before.contains("three"));

    write(&mut ann, &mut server, id, Content::Delete { of: gone });
    phone.run(&mut server, id);
    let plan = phone.messages.plan_backup(own, vault.index.as_deref()).unwrap();
    assert_eq!(plan.again, [first]);
    assert_eq!(back_up(&phone, own, &mut vault).unwrap(), 2);
    assert!(!vault.parts.contains_key(&first));
    let after: String = vault.parts.keys().map(|id| part_text(&phone, own, &vault, *id)).collect();
    assert!(!after.contains("secret") && after.contains("three"));
    // Once is enough, also for a device that sees it later.
    assert_eq!(back_up(&phone, own, &mut vault).unwrap(), 0);

    let (own, mut laptop) = start_over(&mut server);
    take_back(&mut laptop, own, &vault, &code).unwrap();
    assert_eq!(texts(&laptop, id), ["one", "two", "three"]);
    assert!(news(&laptop, id).is_empty());
}

#[test]
fn a_deletion_counts_even_if_the_part_still_has_the_message() {
    let Setting { mut server, own, id, mut ann, mut phone } = setting();
    let gone = write(&mut ann, &mut server, id, Content::text("secret"));
    phone.run(&mut server, id);
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    write(&mut ann, &mut server, id, Content::Delete { of: gone });
    phone.run(&mut server, id);
    // The app could not load the old part, and adds what is new all the same.
    let old = vault.index.clone();
    let draft = phone.messages.pack_backup(own, old.as_deref(), &[], &vault.folder).unwrap();
    let part = Uuid::new_v4();
    vault.parts.insert(part, draft.parts()[0].path.clone());
    assert_eq!(draft.parts().len(), 1);
    vault.index = Some(phone.messages.seal_backup_index(own, draft, &[part]).unwrap().index);
    let (own, mut laptop) = start_over(&mut server);
    take_back(&mut laptop, own, &vault, &code).unwrap();
    assert_eq!(texts(&laptop, id), ["one", "two"]);
    assert!(!laptop.messages.holds("secret"));
}

#[test]
fn many_small_parts_become_one() {
    let Setting { mut server, own, id, mut phone, .. } = setting();
    let (other, _) = group(&mut server, &mut phone, id);
    phone.say(&mut server, other, "hello group");
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    for count in 0..100 {
        assert_eq!(vault.parts.len(), count + 1);
        let id = if count % 3 == 0 { other } else { id };
        phone.say(&mut server, id, &format!("number {count}"));
        assert_eq!(back_up(&phone, own, &mut vault).unwrap(), 1);
    }
    phone.say(&mut server, id, "the last");
    assert_eq!(back_up(&phone, own, &mut vault).unwrap(), 2);
    assert_eq!(vault.parts.len(), 2);
    let (own, mut laptop) = start_over(&mut server);
    assert_eq!(take_back(&mut laptop, own, &vault, &code).unwrap(), 104);
    for id in [id, other] {
        assert_eq!(texts(&laptop, id), texts(&phone, id));
    }
    assert!(news(&laptop, id).is_empty());
}

/// A group of Tess and Bo, that comes behind another conversation in every list.
fn group(server: &mut Server, phone: &mut App, before: Uuid) -> (Uuid, App) {
    let mut bo = person(server, BO, 1).1.remove(0);
    loop {
        let id = talk(server, Kind::Group, phone, &[&bo]);
        if id > before {
            bo.run(server, id);
            return (id, bo);
        }
    }
}

/// Sends everything that waits, however much it is.
fn send_all(app: &mut App, server: &mut Server, id: Uuid) {
    app.read(server, id).unwrap();
    while let Next::Post(post) = app.messages.next(id, NOW, false).unwrap() {
        let number = server.post(id, app.identity, &post).unwrap();
        app.messages.accepted(id, post.nonce, number, NOW).unwrap();
        let entry = server.lines[&id].entries.last().unwrap().clone();
        app.messages.receive(id, &[entry], NOW).unwrap();
        app.messages.caught_up(id, number).unwrap();
    }
}

#[test]
fn a_long_history_makes_several_parts() {
    let Setting { mut server, own, id, mut phone, .. } = setting();
    let (other, _) = group(&mut server, &mut phone, id);
    phone.say(&mut server, other, "hello group");
    phone.messages.turn_on_backup(own, &BackupCode::new().unwrap(), NOW).unwrap();
    let mut vault = Vault::new();
    let mut count = 2;
    // Until the first part ends just with the last message of the first conversation.
    let mut has_two_parts = false;
    while !has_two_parts {
        let more = if count == 2 { 250 } else { 1 };
        for _ in 0..more {
            phone.messages.write(id, &Content::text(&"😀".repeat(8_000)), NOW).unwrap();
        }
        send_all(&mut phone, &mut server, id);
        count += more;
        assert!(count < 300);
        let draft = phone.messages.pack_backup(own, None, &[], &vault.folder).unwrap();
        has_two_parts = draft.parts().len() == 2;
    }

    // Then also in the middle of it.
    let phones = own;
    for more in [0, 3] {
        for _ in 0..more {
            phone.say(&mut server, id, "one more");
        }
        count += more;
        let code = turn_on(&mut server, &mut phone, phones, &mut vault);
        assert_eq!(vault.parts.len(), 2);
        assert_eq!(back_up(&phone, phones, &mut vault).unwrap(), 0);
        let (own, mut laptop) = start_over(&mut server);
        let mut parts = laptop.messages.backup_parts(own, Some(&code), vault.index()).unwrap();
        parts.reverse();
        // With one part, the app says that the rest is missing.
        for (at, part) in parts.iter().enumerate() {
            let path = &vault.parts[&part.id];
            laptop.messages.take_backup(own, Some(&code), vault.index(), part.id, path).unwrap();
            if at == 0 && more > 0 {
                assert!(!news(&laptop, id).is_empty());
            }
        }
        assert!(news(&laptop, id).is_empty());
        let all = laptop.messages.entries(id, None, 2_000).unwrap().entries;
        assert_eq!(all.len(), count);
        assert_eq!(texts(&laptop, other), ["hello group"]);
    }
}

#[test]
fn a_part_can_have_news_of_only_one_conversation() {
    let Setting { mut server, own, id, mut ann, mut phone } = setting();
    let (other, mut bo) = group(&mut server, &mut phone, id);
    phone.say(&mut server, other, "hello group");
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    ann.say(&mut server, id, "three");
    phone.run(&mut server, id);
    assert_eq!(back_up(&phone, own, &mut vault).unwrap(), 1);
    bo.run(&mut server, other);
    bo.say(&mut server, other, "hello Tess");
    phone.run(&mut server, other);
    assert_eq!(back_up(&phone, own, &mut vault).unwrap(), 1);
    let (own, mut laptop) = start_over(&mut server);
    assert_eq!(take_back(&mut laptop, own, &vault, &code).unwrap(), 5);
    assert_eq!(texts(&laptop, id), ["one", "two", "three"]);
    assert_eq!(texts(&laptop, other), ["hello group", "hello Tess"]);
    assert!(
        news(&laptop, id).is_empty() && news(&laptop, other).len() == news(&phone, other).len()
    );
}

#[test]
fn a_backup_says_who_left() {
    let Setting { mut server, own, id, mut phone, .. } = setting();
    let (group, _) = group(&mut server, &mut phone, id);
    phone.say(&mut server, group, "hello group");
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    phone.messages.take_out(group, BO).unwrap();
    phone.run(&mut server, group);
    // That alone counts as something new.
    assert_eq!(back_up(&phone, own, &mut vault).unwrap(), 1);
    assert_eq!(back_up(&phone, own, &mut vault).unwrap(), 0);
    let (own, mut laptop) = start_over(&mut server);
    take_back(&mut laptop, own, &vault, &code).unwrap();
    take_back(&mut laptop, own, &vault, &code).unwrap();
    assert!(laptop.messages.has_left(group, BO).unwrap());
    assert_eq!(news(&laptop, group), news(&phone, group));
}

#[test]
fn someone_who_was_added_again_may_stay_in_whatever_order_the_parts_come() {
    for is_turned in [false, true] {
        let Setting { mut server, own, id, mut phone, .. } = setting();
        let (group, mut bo) = group(&mut server, &mut phone, id);
        phone.say(&mut server, group, "hello group");
        let mut vault = Vault::new();
        let code = turn_on(&mut server, &mut phone, own, &mut vault);
        phone.messages.take_out(group, BO).unwrap();
        phone.run(&mut server, group);
        back_up(&phone, own, &mut vault).unwrap();
        phone.add(&mut server, group, &[bo.identity]).unwrap();
        phone.run(&mut server, group);
        back_up(&phone, own, &mut vault).unwrap();
        bo.run(&mut server, group);

        let (own, mut laptop) = start_over(&mut server);
        let_in(&mut server, group, &mut bo, &mut laptop);
        let mut parts = laptop.messages.backup_parts(own, Some(&code), vault.index()).unwrap();
        assert_eq!(parts.len(), 3);
        if is_turned {
            parts.reverse();
        }
        for part in parts {
            let path = &vault.parts[&part.id];
            laptop.messages.take_backup(own, Some(&code), vault.index(), part.id, path).unwrap();
        }
        assert!(!laptop.messages.has_left(group, BO).unwrap());
        let there = laptop.messages.members(group).unwrap();
        assert!(there.iter().all(|(_, standing)| *standing != Standing::Returned));
    }
}

#[test]
fn a_changed_or_swapped_part_is_refused() {
    let Setting { mut server, own, id, mut phone, .. } = setting();
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    let old = (vault.index().to_vec(), vault.parts.clone());
    phone.say(&mut server, id, "three");
    back_up(&phone, own, &mut vault).unwrap();
    let first = *old.1.keys().next().unwrap();
    let second = *vault.parts.keys().find(|id| **id != first).unwrap();

    let (own, mut laptop) = start_over(&mut server);
    let mut take = |index: &[u8], part, path: &Path| {
        let taken = laptop.messages.take_backup(own, Some(&code), index, part, path);
        let taken = taken.map(|taken| taken.new);
        assert!(taken.is_ok() || laptop.messages.number(id).unwrap().is_none());
        taken
    };
    // One part in the place of another, and one that the index doesn't name.
    let damaged = Err(Error::Damaged);
    assert_eq!(take(vault.index(), first, &vault.parts[&second]), damaged);
    assert_eq!(take(&old.0, second, &vault.parts[&second]), damaged);
    let path = vault.folder.join("changed");
    let whole = std::fs::read(&vault.parts[&first]).unwrap();
    for at in [0, 5, 40, whole.len() - 1] {
        let mut changed = whole.clone();
        changed[at] ^= 1;
        std::fs::write(&path, changed).unwrap();
        assert_eq!(take(vault.index(), first, &path), damaged, "{at}");
    }
    std::fs::write(&path, &whole[..whole.len() - 1]).unwrap();
    assert_eq!(take(vault.index(), first, &path), damaged);
    for at in [0, 5, 40, vault.index().len() - 1] {
        let mut changed = vault.index().to_vec();
        changed[at] ^= 1;
        assert!(take(&changed, first, &vault.parts[&first]).is_err(), "{at}");
    }
    for size in [0, 1, 33, 48, 49] {
        assert!(take(&vault.index()[..size], first, &vault.parts[&first]).is_err(), "{size}");
    }
    // A part can't pass for the index either.
    assert_eq!(take(&whole, first, &vault.parts[&first]), Err(Error::WrongKey));
    assert_eq!(take(vault.index(), first, &vault.parts[&first]), Ok(2));

    // Nor is a changed one packed again, once something in it was deleted.
    let two = shown(&phone, id).into_iter().find_map(|shown| match shown {
        Shown::Message(message) if message.text.body.as_deref() == Some("two") => message.id,
        _ => None,
    });
    write(&mut phone, &mut server, id, Content::Delete { of: two.unwrap() });
    std::fs::write(&path, &whole[..whole.len() - 1]).unwrap();
    let given = [(first, path)];
    let count = || std::fs::read_dir(&vault.folder).unwrap().count();
    let before = count();
    let own = own_of(&phone);
    let refused = phone.messages.pack_backup(own, Some(vault.index()), &given, &vault.folder);
    assert_eq!(refused.err(), Some(Error::Damaged));
    assert_eq!(count(), before);
}

fn part_text(app: &App, own: Uuid, vault: &Vault, part: Uuid) -> String {
    let sealed = std::fs::read(&vault.parts[&part]).unwrap();
    app.messages.open_backup_raw(own, false, &sealed)
}

/// An index and one part from someone who has the key.
fn forge(app: &App, own: Uuid, vault: &Vault, numbers: Value, lines: &[Value]) -> (Vec<u8>, Uuid) {
    let text: String = lines.iter().map(|line| format!("{line}\n")).collect();
    let (id, part) = (Uuid::new_v4(), app.messages.seal_backup_raw(own, false, &text));
    std::fs::write(vault.folder.join("forged"), &part).unwrap();
    let sha256 = base64(&app.messages.sha256(&part));
    let size = part.len();
    let part = json!({ "id": id, "sha256": sha256, "size": size, "numbers": numbers });
    let index = json!({ "v": 1, "parts": [part] });
    (app.messages.seal_backup_raw(own, true, &index.to_string()), id)
}

#[test]
fn a_part_has_to_fit_its_index() {
    let Setting { mut server, own, id, mut ann, mut phone } = setting();
    let vault = Vault::new();
    phone.messages.turn_on_backup(own, &BackupCode::new().unwrap(), NOW).unwrap();
    phone.run(&mut server, own);
    let mut laptop = new_device(&mut server, own, &mut phone);
    let about = |id: Uuid, people: [Uuid; 2]| {
        json!({ "conversation_id": id, "kind": "pair", "people": people, "number": 9,
            "seen_at": NOW, "read": 0, "missing": [] })
    };
    let line = |number: u64| {
        json!({ "conversation_id": id, "number": number, "sent_at": NOW,
            "from": { "user_id": ANN, "session_id": ann.identity.session },
            "device_key": base64(&ann.device_key),
            "message": json!({ "v": 1, "id": Uuid::new_v4(), "count": 1, "sent_at": "",
                "kind": "text", "body": "hello" }).to_string() })
    };
    let ranges = |from: u64, to: u64| json!({ id.to_string(): [[from, to]] });
    let head = json!({ "v": 1 });
    let pair = about(id, [ANN, TESS]);
    let mut check = |numbers: Value, lines: &[Value]| {
        let (index, part) = forge(&phone, own, &vault, numbers, lines);
        let path = vault.folder.join("forged");
        let taken = laptop.messages.take_backup(own, None, &index, part, &path);
        taken.map(|taken| taken.new)
    };
    let damaged = Err(Error::Damaged);
    // No line outside what the index says, before the start, or of a stranger's conversation.
    assert_eq!(check(ranges(2, 5), &[head.clone(), pair.clone(), line(6)]), damaged);
    assert_eq!(check(ranges(2, 5), &[head.clone(), pair.clone(), line(1)]), damaged);
    assert_eq!(check(ranges(2, 5), &[head.clone(), line(2), pair.clone()]), damaged);
    assert_eq!(check(json!({}), &[head.clone(), pair.clone(), line(2)]), damaged);
    assert_eq!(check(ranges(2, 5), &[head.clone(), about(id, [ANN, BO]), line(2)]), damaged);
    assert_eq!(check(ranges(2, 5), &[pair.clone(), line(2)]), damaged);
    assert_eq!(check(ranges(2, 5), &[]), damaged);
    let newer = Err(Error::NewerApp);
    assert_eq!(check(ranges(2, 5), &[json!({ "v": 2 }), pair.clone(), line(2)]), newer);
    // Broken lists of numbers.
    for numbers in [(5, 2), (0, 5), (2, u64::MAX)] {
        let lines = [head.clone(), pair.clone(), line(2)];
        assert_eq!(check(ranges(numbers.0, numbers.1), &lines), damaged);
    }
    // The same conversation may come twice, as in a part that was made of several.
    let both = [head.clone(), pair.clone(), line(2), pair.clone(), line(3)];
    assert_eq!(check(ranges(2, 5), &both), Ok(2));
    let index = phone.messages.seal_backup_raw(own, true, &json!({ "v": 2 }).to_string());
    assert_eq!(phone.messages.plan_backup(own, Some(&index)).err(), Some(Error::NewerApp));
    // The same text in a part that the index doesn't mean, and one part named twice.
    let (index, part) = forge(&phone, own, &vault, ranges(2, 5), &both);
    let path = vault.folder.join("forged");
    let text = phone.messages.open_backup_raw(own, false, &std::fs::read(&path).unwrap());
    std::fs::write(&path, phone.messages.seal_backup_raw(own, false, &text)).unwrap();
    let taken = phone.messages.take_backup(own, None, &index, part, &path);
    assert_eq!(taken.err(), Some(Error::Damaged));
    let text = phone.messages.open_backup_raw(own, true, &index);
    let mut twice: Value = serde_json::from_str(&text).unwrap();
    let parts = twice["parts"].as_array_mut().unwrap();
    parts.push(parts[0].clone());
    let index = phone.messages.seal_backup_raw(own, true, &twice.to_string());
    assert_eq!(phone.messages.plan_backup(own, Some(&index)).err(), Some(Error::Damaged));
    let index = phone.messages.seal_backup_raw(own, true, "[]");
    assert_eq!(phone.messages.plan_backup(own, Some(&index)).err(), Some(Error::Damaged));
    ann.run(&mut server, id);
}

#[test]
fn a_device_that_is_not_approved_gets_no_key() {
    let Setting { mut server, own, mut phone, .. } = setting();
    let mut stranger = App::new(TESS);
    server.stock(&mut stranger);
    phone.add(&mut server, own, &[stranger.identity]).unwrap();
    phone.run(&mut server, own);
    let code = BackupCode::new().unwrap();
    phone.messages.turn_on_backup(own, &code, NOW).unwrap();
    // It works here, but the key does not go out.
    assert!(phone.messages.has_backup(own).unwrap());
    assert_eq!(phone.run(&mut server, own), Next::Wait(Wait::Held));
    stranger.run(&mut server, own);
    assert!(!stranger.messages.has_backup(own).unwrap());

    let mut vault = Vault::new();
    back_up(&phone, own, &mut vault).unwrap();
    let not_approved = Some(Error::NotApproved);
    let messages = &mut stranger.messages;
    assert_eq!(messages.plan_backup(own, vault.index.as_deref()).err(), not_approved);
    assert_eq!(messages.pack_backup(own, None, &[], &vault.folder).err(), not_approved);
    assert_eq!(messages.backup_parts(own, Some(&code), vault.index()).err(), not_approved);
    assert_eq!(messages.turn_on_backup(own, &code, NOW).err(), not_approved);
    assert_eq!(messages.turn_off_backup(own, NOW).err(), not_approved);
    let (part, path) = vault.parts.iter().next().unwrap();
    let taken = messages.take_backup(own, Some(&code), vault.index(), *part, path);
    assert_eq!(taken.err(), not_approved);
}

#[test]
fn a_device_that_is_not_trusted_any_more_changes_no_key() {
    let Setting { mut server, own, mut phone, .. } = setting();
    let mut laptop = new_device(&mut server, own, &mut phone);
    let mut tablet = new_device(&mut server, own, &mut phone);
    turn_on(&mut server, &mut phone, own, &mut Vault::new());
    // It makes its own keys with its first message, which it could not do later.
    write(&mut laptop, &mut server, own, Content::Nothing);
    phone.run(&mut server, own);
    // It is still in the group, because the server has not taken it out.
    phone.messages.revoke(own, &laptop.device_key, NOW, false).unwrap();
    // Giving the key up tells nobody anything, so that does not wait for it.
    phone.run(&mut server, own);
    tablet.run(&mut server, own);
    assert!(!tablet.messages.has_backup(own).unwrap());
    laptop.read(&server, own).unwrap();
    let key = laptop.device_key.clone();
    laptop.messages.trust_without_asking(TESS, &key);
    let body = json!({ "key": base64(&[9; 32]) });
    laptop.messages.write_raw(own, "backup", body, true, NOW).unwrap();
    let before = server.last(own);
    laptop.run(&mut server, own);
    assert!(server.last(own) > before);
    phone.run(&mut server, own);
    tablet.run(&mut server, own);
    for app in [&phone, &tablet] {
        assert!(!app.messages.has_backup(own).unwrap());
    }
    assert_eq!(phone.messages.number(own).unwrap(), Some(server.last(own)));
}

#[test]
fn the_key_of_a_lost_device_does_not_count_from_another_one() {
    let Setting { mut server, own, mut phone, .. } = setting();
    let mut laptop = new_device(&mut server, own, &mut phone);
    let mut tablet = new_device(&mut server, own, &mut phone);
    laptop.run(&mut server, own);
    // The laptop chose the key.
    let body = json!({ "key": base64(&[9; 32]) });
    laptop.messages.write_raw(own, "backup", body.clone(), true, NOW).unwrap();
    laptop.run(&mut server, own);
    phone.run(&mut server, own);
    assert!(phone.messages.has_backup(own).unwrap());
    server.remove(own, laptop.identity);
    phone.run(&mut server, own);
    phone.messages.revoke(own, &laptop.device_key, NOW, false).unwrap();
    phone.run(&mut server, own);
    tablet.run(&mut server, own);
    tablet.messages.write_raw(own, "backup", body, true, NOW).unwrap();
    tablet.run(&mut server, own);
    phone.run(&mut server, own);
    for app in [&phone, &tablet] {
        assert!(!app.messages.has_backup(own).unwrap());
    }
}

#[test]
fn a_device_adds_what_the_server_erased_before_others_got_it() {
    let Setting { mut server, own, id, mut ann, mut phone } = setting();
    let mut laptop = new_device(&mut server, own, &mut phone);
    let_in(&mut server, id, &mut phone, &mut laptop);
    ann.run(&mut server, id);
    ann.say(&mut server, id, "three");
    laptop.run(&mut server, id);
    let entry = server.lines.get_mut(&id).unwrap().entries.last_mut().unwrap();
    let whole = entry.clone();
    (entry.kind, entry.data) = (EntryKind::Erased, vec![]);
    phone.run(&mut server, id);
    *server.lines.get_mut(&id).unwrap().entries.last_mut().unwrap() = whole;

    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    laptop.run(&mut server, own);
    assert_eq!(back_up(&laptop, own, &mut vault).unwrap(), 1);
    let (own, mut tablet) = start_over(&mut server);
    take_back(&mut tablet, own, &vault, &code).unwrap();
    assert_eq!(texts(&tablet, id), ["one", "two", "three"]);
    assert!(news(&tablet, id).is_empty());
}

#[test]
fn a_deletion_also_counts_for_what_this_device_never_had() {
    let Setting { mut server, own, id, mut ann, mut phone } = setting();
    let gone = write(&mut ann, &mut server, id, Content::text("secret"));
    phone.run(&mut server, id);
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    let old = *vault.parts.keys().next().unwrap();
    // The laptop has none of the older messages, but sees that this one was deleted.
    let mut laptop = new_device(&mut server, own, &mut phone);
    let_in(&mut server, id, &mut phone, &mut laptop);
    ann.run(&mut server, id);
    let mine = write(&mut ann, &mut server, id, Content::text("oops"));
    laptop.run(&mut server, id);
    back_up(&laptop, own, &mut vault).unwrap();
    for of in [gone, mine] {
        write(&mut ann, &mut server, id, Content::Delete { of });
    }
    laptop.run(&mut server, id);
    for count in 0..120 {
        laptop.say(&mut server, id, &format!("number {count}"));
        back_up(&laptop, own, &mut vault).unwrap();
    }
    assert!(vault.parts.len() < 100 && !vault.parts.contains_key(&old));
    let all: String = vault.parts.keys().map(|id| part_text(&laptop, own, &vault, *id)).collect();
    assert!(!all.contains("secret") && !all.contains("oops") && all.contains("number 7"));
    let (own, mut tablet) = start_over(&mut server);
    take_back(&mut tablet, own, &vault, &code).unwrap();
    assert_eq!(texts(&tablet, id).len(), 122);
    assert!(news(&tablet, id).is_empty());
}

#[test]
fn someone_else_cannot_turn_it_on_or_off() {
    let Setting { mut server, own, id, mut ann, mut phone } = setting();
    let mut vault = Vault::new();
    turn_on(&mut server, &mut phone, own, &mut vault);
    for key in [json!(base64(&[9; 32])), Value::Null] {
        ann.messages.write_raw(id, "backup", json!({ "key": key }), true, NOW).unwrap();
        ann.run(&mut server, id);
    }
    phone.run(&mut server, id);
    assert!(phone.messages.has_backup(own).unwrap());
    assert!(phone.messages.has_backup(id).is_err());
    assert!(phone.messages.turn_on_backup(id, &BackupCode::new().unwrap(), NOW).is_err());
    let content = Content::Backup { key: None };
    let with_key = json!({ "kind": "backup", "key": base64(&[9; 32]) });
    for content in [content, serde_json::from_value(with_key).unwrap()] {
        assert!(phone.messages.write(own, &content, NOW).is_err());
        assert!(phone.messages.write_as(own, Uuid::new_v4(), &content, NOW).is_err());
    }
    // It shows nowhere, and makes nothing new to back up again and again.
    back_up(&phone, own, &mut vault).unwrap();
    assert_eq!(back_up(&phone, own, &mut vault).unwrap(), 0);
}

#[test]
fn turning_it_off_reaches_every_device() {
    let Setting { mut server, own, mut phone, .. } = setting();
    let mut laptop = new_device(&mut server, own, &mut phone);
    assert!(!laptop.messages.has_backup(own).unwrap());
    let mut vault = Vault::new();
    turn_on(&mut server, &mut phone, own, &mut vault);
    laptop.run(&mut server, own);
    assert!(laptop.messages.has_backup(own).unwrap());
    laptop.messages.turn_off_backup(own, NOW).unwrap();
    assert!(!laptop.messages.has_backup(own).unwrap());
    laptop.run(&mut server, own);
    phone.run(&mut server, own);
    assert!(!phone.messages.has_backup(own).unwrap());
    assert_eq!(back_up(&phone, own, &mut vault).err(), Some(Error::WrongKey));
    // A device that is approved later hears nothing of the old key.
    let tablet = new_device(&mut server, own, &mut phone);
    assert!(!tablet.messages.has_backup(own).unwrap());
}

#[test]
fn a_new_code_makes_the_old_one_useless() {
    let Setting { mut server, own, id, mut phone, .. } = setting();
    let mut vault = Vault::new();
    let old = turn_on(&mut server, &mut phone, own, &mut vault);
    let new = turn_on(&mut server, &mut phone, own, &mut vault);
    let (own, mut laptop) = start_over(&mut server);
    assert_eq!(take_back(&mut laptop, own, &vault, &old).err(), Some(Error::WrongKey));
    assert_eq!(take_back(&mut laptop, own, &vault, &new).unwrap(), 2);
    assert_eq!(texts(&laptop, id), ["one", "two"]);
}

#[test]
fn a_code_that_was_typed_only_opens() {
    let Setting { mut server, own, mut phone, .. } = setting();
    let mut vault = Vault::new();
    let code = turn_on(&mut server, &mut phone, own, &mut vault);
    // A thief may have the key that this one makes.
    let (own, mut laptop) = start_over(&mut server);
    assert!(laptop.messages.turn_on_backup(own, &typed(&code), NOW).is_err());
    assert!(!laptop.messages.has_backup(own).unwrap());
}

#[test]
fn after_a_lost_device_nothing_is_added_until_there_is_a_new_code() {
    let Setting { mut server, own, id, mut phone, .. } = setting();
    let mut laptop = new_device(&mut server, own, &mut phone);
    let mut tablet = new_device(&mut server, own, &mut phone);
    laptop.run(&mut server, own);
    let mut vault = Vault::new();
    turn_on(&mut server, &mut phone, own, &mut vault);
    for app in [&mut laptop, &mut tablet] {
        app.run(&mut server, own);
        assert!(app.messages.has_backup(own).unwrap());
    }
    server.remove(own, laptop.identity);
    phone.run(&mut server, own);
    phone.messages.revoke(own, &laptop.device_key, NOW, false).unwrap();
    assert!(!phone.messages.has_backup(own).unwrap());
    phone.run(&mut server, own);
    tablet.run(&mut server, own);
    assert!(!tablet.messages.has_backup(own).unwrap());
    phone.say(&mut server, id, "three");
    assert_eq!(back_up(&phone, own, &mut vault).err(), Some(Error::WrongKey));

    turn_on(&mut server, &mut phone, own, &mut vault);
    tablet.run(&mut server, own);
    assert!(tablet.messages.has_backup(own).unwrap());
    assert_eq!(back_up(&tablet, own, &mut vault).unwrap(), 0);
}

#[test]
fn a_key_that_was_given_up_never_comes_back() {
    let Setting { mut server, own, mut phone, .. } = setting();
    let mut laptop = new_device(&mut server, own, &mut phone);
    let mut vault = Vault::new();
    turn_on(&mut server, &mut phone, own, &mut vault);
    laptop.run(&mut server, own);
    // The laptop approves a new device, and tells it the key, just when the phone gives that
    // key up. The laptop's word comes behind that of the phone.
    let mut tablet = App::new(TESS);
    server.stock(&mut tablet);
    laptop.add(&mut server, own, &[tablet.identity]).unwrap();
    laptop.run(&mut server, own);
    phone.run(&mut server, own);
    tablet.run(&mut server, own);
    tablet.messages.compared(own, laptop.identity, &laptop.device_key).unwrap();
    laptop.messages.compared(own, tablet.identity, &tablet.device_key).unwrap();
    phone.messages.compared(own, tablet.identity, &tablet.device_key).unwrap();
    laptop.messages.approve(own, tablet.identity, NOW).unwrap();
    let mut posts = 0;
    while let Next::Post(post) = laptop.messages.next(own, NOW, false).unwrap() {
        posts += 1;
        let is_last = laptop.messages.backup_is_on_its_way(own);
        if is_last {
            phone.run(&mut server, own);
            phone.messages.turn_off_backup(own, NOW).unwrap();
            phone.run(&mut server, own);
        }
        let number = server.post(own, laptop.identity, &post).unwrap();
        laptop.messages.accepted(own, post.nonce, number, NOW).unwrap();
        laptop.read(&server, own).unwrap();
        assert!(posts < 20);
        if is_last {
            break;
        }
    }
    assert!(!laptop.messages.has_backup(own).unwrap());
    laptop.run(&mut server, own);
    for app in [&mut phone, &mut tablet] {
        app.run(&mut server, own);
        assert!(!app.messages.has_backup(own).unwrap());
    }
}

#[test]
fn the_key_survives_a_restart_before_it_was_sent() {
    let Setting { server, own, mut phone, .. } = setting();
    let code = BackupCode::new().unwrap();
    phone.messages.turn_on_backup(own, &code, NOW).unwrap();
    let mut phone = phone.restart();
    phone.read(&server, own).unwrap();
    assert!(phone.messages.has_backup(own).unwrap());
    let mut vault = Vault::new();
    back_up(&phone, own, &mut vault).unwrap();
    assert_eq!(phone.messages.backup_parts(own, Some(&code), vault.index()).unwrap().len(), 1);
    // A second thought before anything went out.
    phone.messages.turn_off_backup(own, NOW).unwrap();
    assert!(!phone.messages.has_backup(own).unwrap());
    assert!(!phone.messages.holds("\"key\":\""));
}

#[test]
fn a_draft_is_not_used_after_the_code_changed() {
    let Setting { own, mut phone, .. } = setting();
    phone.messages.turn_on_backup(own, &BackupCode::new().unwrap(), NOW).unwrap();
    let vault = Vault::new();
    let draft = phone.messages.pack_backup(own, None, &[], &vault.folder).unwrap();
    phone.messages.turn_on_backup(own, &BackupCode::new().unwrap(), NOW).unwrap();
    let refused = phone.messages.seal_backup_index(own, draft, &[Uuid::new_v4()]).err();
    assert_eq!(refused, Some(Error::WrongKey));
}

#[test]
fn a_code_is_read_as_people_type_it() {
    let code = BackupCode::new().unwrap();
    let text = code.text();
    let groups: Vec<_> = text.split('-').collect();
    assert_eq!(groups.len(), 8);
    assert!(groups.iter().all(|group| group.len() == 4));
    assert!(!text.contains(['I', 'L', 'O', 'U']));
    assert_ne!(*text, *BackupCode::new().unwrap().text());
    for same in [
        text.to_lowercase(),
        text.replace('-', ""),
        text.replace('-', " \n"),
        text.replace('0', "o").replace('1', "l"),
    ] {
        assert_eq!(*BackupCode::read(&same).unwrap().text(), *text);
    }
    let many = format!("{}0", *text);
    for wrong in ["", &text[..text.len() - 1], &many, &text.replace(&text[..1], "U"), "ä"] {
        assert!(BackupCode::read(wrong).is_none(), "{}", wrong.len());
    }
    // The person types one of the groups again, before it is turned on.
    assert!(code.is_group(3, &groups[3].to_lowercase()));
    let other = if groups[3] == "0000" { "0001" } else { "0000" };
    assert!(!code.is_group(3, other));
    assert!(!code.is_group(3, ""));
    assert!(!code.is_group(8, groups[7]));
}
