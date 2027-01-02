//! Shared save games: who has a world, what they give back, and who hears of it.

use sha2::{Digest, Sha256};

use super::*;
use crate::{common::Live, files::on_disk};

/// A zip file as the app makes it: each file as it is, and the list at the end. The last number
/// says what kind of file it is.
fn zip_of(files: &[(&str, &[u8], u32)]) -> Vec<u8> {
    let (mut zip, mut list) = (Vec::new(), Vec::new());
    for (name, content, kind) in files {
        let start = zip.len() as u32;
        let size = (content.len() as u32).to_le_bytes();
        // The needed version, names in UTF-8, stored, no time, and a checksum that only apps read.
        let mut about = vec![20, 0, 0, 8, 0, 0, 0, 0, 0x21, 0, 0, 0, 0, 0];
        about.extend(size);
        about.extend(size);
        about.extend((name.len() as u16).to_le_bytes());
        about.extend([0, 0]);
        zip.extend(b"PK\x03\x04");
        zip.extend(&about);
        zip.extend(name.as_bytes());
        zip.extend(*content);
        list.extend(b"PK\x01\x02\x14\x00");
        list.extend(&about);
        list.extend([0; 6]);
        list.extend(kind.to_le_bytes());
        list.extend(start.to_le_bytes());
        list.extend(name.as_bytes());
    }
    let (count, start) = ((files.len() as u16).to_le_bytes(), (zip.len() as u32).to_le_bytes());
    zip.extend(&list);
    zip.extend(b"PK\x05\x06\0\0\0\0");
    zip.extend(count);
    zip.extend(count);
    zip.extend((list.len() as u32).to_le_bytes());
    zip.extend(start);
    zip.extend([0, 0]);
    zip
}

fn zip(content: &str) -> Vec<u8> {
    zip_of(&[("world/level.dat", content.as_bytes(), 0), ("world/map/", b"", 0)])
}

fn sha256(content: &[u8]) -> String {
    Sha256::digest(content).iter().map(|byte| format!("{byte:02x}")).collect()
}

fn at(world: &str, rest: &str) -> String {
    format!("/shelf/worlds/{world}{rest}")
}

async fn show(who: &Client, world: &str) -> Value {
    who.get(&at(world, "")).await.ok(200)
}

async fn take(who: &Client, world: &str) -> Value {
    who.post(&at(world, "/take"), Value::Null).await.ok(200)["taken"].clone()
}

/// Uploads a save that is not in a world yet.
async fn send(who: &Client, world: &str, content: Vec<u8>) -> String {
    let body = json!({ "size": content.len(), "sha256": sha256(&content) });
    let file = text(&who.post(&at(world, "/files"), body).await.ok(201)["id"]);
    assert_eq!(who.upload(&file, content).await, 204);
    file
}

/// Takes the world, plays and gives it back. Answers with the new save.
async fn play(who: &Client, world: &str, content: &str) -> Value {
    let taken = take(who, world).await;
    let newest = show(who, world).await["newest"]["id"].clone();
    let file = send(who, world, zip(content)).await;
    let body = json!({ "take": taken["id"], "file_id": file, "builds_on": newest,
        "words": content });
    who.post(&at(world, "/give-back"), body).await.ok(200)["newest"].clone()
}

fn words(saves: &Value) -> Vec<String> {
    saves.as_array().unwrap().iter().map(|save| text(&save["words"])).collect()
}

fn refused(reply: Reply, status: u16, code: &str) {
    assert_eq!((reply.status, &reply.body["error"]["code"]), (status, &json!(code)), "{code}");
}

async fn sql(db: &PgPool, query: &'static str) {
    sqlx::query(query).execute(db).await.unwrap();
}

/// The same as in `shelf.rs`, with dan, who has the role too, a game and its world for the role.
struct Worlds {
    s: Scene,
    dan: Client,
    game: String,
    world: String,
}

impl Worlds {
    async fn start(db: PgPool) -> Self {
        let s = Scene::start(db).await;
        let dan = s.server.join(&s.ann, &s.id, "dan").await;
        let role = format!("/servers/{}/members/{}/roles/{}", s.id, dan.id, s.keys);
        s.ann.put(&role, Value::Null).await.ok(204);
        let game = s.game(json!({ "name": "Valheim" })).await;
        let new = json!({ "name": "The long winter", "role_ids": [s.keys] });
        let world = s.ann.post(&format!("/shelf/games/{game}/worlds"), new).await.ok(201);
        Self { dan, game, world: text(&world["id"]), s }
    }

    async fn notices(&self, who: &Client) -> Value {
        who.get("/me/world-notices").await.ok(200)["notices"].clone()
    }
}

/// Something of theirs in each table, for the test in `deletion.rs`.
pub async fn fill(ann: &Client, zan: &Client, server: &str) {
    let games = format!("/servers/{server}/shelf/games");
    let game = text(&ann.post(&games, json!({ "name": "shared" })).await.ok(201)["id"]);
    let mut worlds = Vec::new();
    for name in ["given back", "taken", "released"] {
        let world = ann.post(&format!("/shelf/games/{game}/worlds"), json!({ "name": name })).await;
        worlds.push(text(&world.ok(201)["id"]));
    }
    play(zan, &worlds[0], "zanzibar").await;
    take(zan, &worlds[1]).await;
    // Each releases it from the other.
    for (holder, editor) in [(zan, ann), (ann, zan)] {
        let taken = take(holder, &worlds[2]).await;
        let release = json!({ "take": taken["id"] });
        editor.post(&at(&worlds[2], "/release"), release).await.ok(200);
    }
}

#[sqlx::test]
async fn a_world_goes_from_one_person_to_the_next(db: PgPool) {
    let w = Worlds::start(db).await;
    let (ann, cat, dan, world) = (&w.s.ann, &w.s.cat, &w.dan, &w.world);
    assert_eq!(ann.get(&format!("/servers/{}", w.s.id)).await.ok(200)["has_shared_worlds"], true);
    let new = show(cat, world).await;
    assert_eq!((&new["name"], &new["game_id"]), (&json!("The long winter"), &json!(w.game)));
    assert_eq!((&new["newest"], &new["taken"]), (&Value::Null, &Value::Null));
    assert_eq!((&new["saves"], &new["copies"]), (&json!([]), &json!([])));
    // Ann, cat and dan, so that they know who gets a save.
    assert_eq!((&new["people"], &new["can_edit"]), (&json!(3), &json!(false)));

    // The first one starts it.
    let taken = take(cat, world).await;
    assert_eq!((&taken["by"], &taken["by_name"]), (&json!(cat.id), &json!("cat")));
    let content = zip("day one");
    let file = send(cat, world, content.clone()).await;
    let give = json!({ "take": taken["id"], "file_id": file, "builds_on": null,
        "words": " We found iron. " });
    let after = cat.post(&at(world, "/give-back"), give).await.ok(200);
    assert_eq!(after["taken"], Value::Null);
    let save = &after["newest"];
    assert_eq!(after["saves"], json!([save]));
    assert_eq!((&save["made_by"], &save["made_by_name"]), (&json!(cat.id), &json!("cat")));
    assert_eq!((&save["size"], &save["sha256"]), (&json!(content.len()), &json!(sha256(&content))));
    assert_eq!((&save["files"], &save["unpacked_size"]), (&json!(1), &json!(7)));
    assert_eq!((&save["words"], &save["builds_on"]), (&json!("We found iron."), &Value::Null));

    // The next one gets exactly that, and everyone with the role sees who has it.
    let taken = take(dan, world).await;
    let load = format!("/files/{}", text(&save["file_id"]));
    let loaded = dan.raw(Method::GET, &load).send().await.unwrap();
    assert_eq!(loaded.headers()["content-type"], "application/octet-stream");
    assert_eq!(loaded.bytes().await.unwrap(), content);
    let seen = show(cat, world).await;
    assert_eq!((&seen["taken"]["id"], &seen["taken"]["by_name"]), (&taken["id"], &json!("dan")));
    // On which device is only for themselves.
    assert!(taken.get("device").is_some() && seen["taken"].get("device").is_none(), "{seen}");
    refused(cat.post(&at(world, "/take"), Value::Null).await, 409, "world_taken");
    refused(dan.post(&at(world, "/take"), Value::Null).await, 409, "world_taken");

    // Who didn't play sends nothing.
    let none = json!({ "take": taken["id"] });
    let after = dan.post(&at(world, "/give-back"), none).await.ok(200);
    assert_eq!((&after["taken"], &after["newest"]), (&Value::Null, save));

    // A new save knows the one before.
    let second = play(dan, world, "day two").await;
    assert_eq!(second["builds_on"], save["id"]);

    // The shelf and the page of the game show worlds without their older saves.
    let page = cat.get(&format!("/shelf/games/{}", w.game)).await.ok(200);
    let listed = &page["worlds"][0];
    assert_eq!((&listed["newest"], listed.get("saves")), (&second, None));
    let list = cat.get(&w.s.at("")).await.ok(200);
    assert_eq!(&list["games"][0]["worlds"][0], listed);
}

#[sqlx::test]
async fn only_who_has_it_gives_back_and_only_on_the_newest(db: PgPool) {
    let w = Worlds::start(db).await;
    let (ann, cat, dan, world) = (&w.s.ann, &w.s.cat, &w.dan, &w.world);
    let give_back = at(world, "/give-back");
    let first = play(cat, world, "one").await;
    let taken = take(cat, world).await;
    let (cats, dans) = (send(cat, world, zip("c")).await, send(dan, world, zip("d")).await);

    // Not someone else, also not with the id that they can see, nor the owner.
    for who in [dan, ann] {
        let body = json!({ "take": taken["id"], "file_id": dans, "builds_on": first["id"] });
        refused(who.post(&give_back, body).await, 409, "world_released");
        refused(who.post(&give_back, json!({ "take": taken["id"] })).await, 409, "world_released");
    }
    // Not on another save than the one that they took.
    for wrong in [Value::Null, json!(Uuid::new_v4())] {
        let body = json!({ "take": taken["id"], "file_id": cats, "builds_on": wrong });
        refused(cat.post(&give_back, body).await, 409, "save_outdated");
    }
    let give =
        |file: &str| json!({ "take": taken["id"], "file_id": file, "builds_on": first["id"] });
    // Not with the file of someone else, or one from elsewhere.
    let other = json!({ "name": "Other" });
    let other = ann.post(&format!("/shelf/games/{}/worlds", w.game), other).await.ok(201);
    let others = send(cat, &text(&other["id"]), zip("x")).await;
    for wrong in [&dans, &others, &w.s.file("a.zip").await, &Uuid::new_v4().to_string()] {
        cat.post(&give_back, give(wrong)).await.ok(400);
    }
    let long = json!({ "take": taken["id"], "file_id": cats, "builds_on": first["id"],
        "words": "é".repeat(101) });
    cat.post(&give_back, long).await.ok(400);
    assert_eq!(show(cat, world).await["saves"], json!([first]));
    assert_eq!(show(cat, world).await["taken"]["by"], json!(cat.id));

    // Of two at once, one works.
    let (a, b) = tokio::join!(cat.post(&give_back, give(&cats)), cat.post(&give_back, give(&cats)));
    let mut statuses = [a.status, b.status];
    statuses.sort();
    assert_eq!(statuses, [200, 409]);
    assert_eq!(show(cat, world).await["saves"].as_array().unwrap().len(), 2);

    // So it is when two take it.
    let take = at(world, "/take");
    let (a, b) = tokio::join!(cat.post(&take, Value::Null), dan.post(&take, Value::Null));
    let mut statuses = [a.status, b.status];
    statuses.sort();
    assert_eq!(statuses, [200, 409]);
}

#[sqlx::test]
async fn what_someone_keeps_beside_it_is_a_copy(db: PgPool) {
    let w = Worlds::start(db).await;
    let (cat, dan, world) = (&w.s.cat, &w.dan, &w.world);
    let first = play(cat, world, "one").await;
    take(cat, world).await;
    let file = send(dan, world, zip("mine")).await;
    let body = json!({ "file_id": file, "builds_on": first["id"], "words": "mine" });
    let after = dan.post(&at(world, "/copies"), body.clone()).await.ok(200);
    let copy = &after["copies"][0];
    assert_eq!((&copy["made_by"], &copy["builds_on"]), (&json!(dan.id), &first["id"]));
    assert_eq!((&after["saves"], &after["taken"]["by"]), (&json!([first]), &json!(cat.id)));
    // The same file can't be there twice.
    dan.post(&at(world, "/copies"), body).await.ok(400);
    // What it builds on can be gone, or never was there.
    let file = send(dan, world, zip("two")).await;
    let body = json!({ "file_id": file, "builds_on": Uuid::new_v4() });
    let after = dan.post(&at(world, "/copies"), body).await.ok(200);
    assert_eq!(after["copies"][0]["builds_on"], Value::Null);

    // While someone plays, the newest stays what it is.
    let newest = format!("/shelf/saves/{}/newest", text(&copy["id"]));
    refused(dan.post(&newest, Value::Null).await, 409, "world_taken");
    let taken = show(cat, world).await["taken"]["id"].clone();
    cat.post(&at(world, "/give-back"), json!({ "take": taken })).await.ok(200);
    let after = dan.post(&newest, Value::Null).await.ok(200);
    assert_eq!((&after["newest"]["id"], &after["newest"]["words"]), (&copy["id"], &json!("mine")));
    assert_eq!(
        (words(&after["saves"]), words(&after["copies"])),
        (vec!["mine".to_owned(), "one".into()], vec![String::new()])
    );
    // An older save works too, and nothing is there twice.
    let back = format!("/shelf/saves/{}/newest", text(&first["id"]));
    let after = cat.post(&back, Value::Null).await.ok(200);
    assert_eq!(words(&after["saves"]), ["one", "mine"]);
    let third = play(cat, world, "three").await;
    assert_eq!(third["builds_on"], first["id"]);
}

#[sqlx::test]
async fn the_last_five_of_each_stay(db: PgPool) {
    let w = Worlds::start(db.clone()).await;
    let (cat, dan, world) = (&w.s.cat, &w.dan, &w.world);
    for round in 0..6 {
        play(if round % 2 == 0 { cat } else { dan }, world, &format!("save {round}")).await;
    }
    let mut last = Value::Null;
    for round in 0..6 {
        let who = if round % 2 == 0 { cat } else { dan };
        let file = send(who, world, zip("copy")).await;
        let body = json!({ "file_id": file, "words": format!("copy {round}") });
        last = who.post(&at(world, "/copies"), body).await.ok(200);
    }
    let names = |what: &str, rounds: [i32; 5]| rounds.map(|round| format!("{what} {round}"));
    assert_eq!(words(&last["saves"]), names("save", [5, 4, 3, 2, 1]));
    assert_eq!(words(&last["copies"]), names("copy", [5, 4, 3, 2, 1]));
    // A copy that becomes the newest pushes the oldest save out, and no copy.
    let oldest = text(&last["saves"][4]["file_id"]);
    let newest = format!("/shelf/saves/{}/newest", text(&last["copies"][4]["id"]));
    let after = cat.post(&newest, Value::Null).await.ok(200);
    assert_eq!(after["saves"].as_array().unwrap().len(), 5);
    assert_eq!(words(&after["saves"])[..2], ["copy 1".to_owned(), "save 5".into()]);
    assert_eq!(after["copies"].as_array().unwrap().len(), 4);
    assert_eq!(status(cat, &format!("/files/{oldest}")).await, 404);

    // The disk holds what the pages show, and nothing else.
    let mut shown: Vec<String> = ["saves", "copies"]
        .iter()
        .flat_map(|kind| after[kind].as_array().unwrap())
        .map(|save| text(&save["file_id"]))
        .collect();
    shown.sort();
    for _ in 0..100 {
        if on_disk(&w.s.server.files).len() == 9 {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    let mut there: Vec<String> = on_disk(&w.s.server.files)
        .iter()
        .map(|path| path.rsplit('/').next().unwrap().to_owned())
        .collect();
    there.sort();
    assert_eq!(there, shown);
}

#[sqlx::test]
async fn nobody_alone_can_push_out_what_the_others_made(db: PgPool) {
    let w = Worlds::start(db).await;
    let (cat, dan, world) = (&w.s.cat, &w.dan, &w.world);
    for round in 0..2 {
        play(dan, world, &format!("good {round}")).await;
    }
    for round in 0..7 {
        play(cat, world, &format!("bad {round}")).await;
    }
    let saves = words(&show(cat, world).await["saves"]);
    assert_eq!(saves, ["bad 6", "bad 5", "bad 4", "bad 3", "bad 2", "good 1"]);
    // With one from someone else among the last five, there is no sixth.
    play(dan, world, "again").await;
    let saves = words(&show(cat, world).await["saves"]);
    assert_eq!(saves, ["again", "bad 6", "bad 5", "bad 4", "bad 3"]);
}

#[sqlx::test]
async fn an_editor_can_release_a_world(db: PgPool) {
    let w = Worlds::start(db).await;
    let (ann, cat, dan, world) = (&w.s.ann, &w.s.cat, &w.dan, &w.world);
    let first = play(dan, world, "one").await;
    let taken = take(cat, world).await;
    let mut live = cat.live(json!({})).await;
    live.next_of("ready").await;
    let release = at(world, "/release");
    let body = json!({ "take": taken["id"] });
    dan.post(&release, body.clone()).await.ok(403);
    w.s.bob.post(&release, body.clone()).await.ok(404);
    // Only the one that the editor saw.
    let wrong = json!({ "take": Uuid::new_v4() });
    refused(ann.post(&release, wrong).await, 409, "world_released");
    assert_eq!(w.notices(cat).await, json!([]));
    let after = ann.post(&release, body.clone()).await.ok(200);
    assert_eq!((&after["taken"], &after["released"]), (&Value::Null, &Value::Null));
    refused(ann.post(&release, body).await, 409, "world_released");

    // Whoever had it hears who did it. Nobody else does.
    live.next_of("world_notices_changed").await;
    let notice = w.notices(cat).await[0].clone();
    assert_eq!((&notice["kind"], &notice["by_name"]), (&json!("released"), &json!("ann")));
    assert_eq!((&notice["world_id"], &notice["game_name"]), (&json!(world), &json!("Valheim")));
    assert_eq!(w.notices(dan).await, json!([]));
    assert_eq!(show(cat, world).await["released"]["by_name"], "ann");
    assert_eq!(show(dan, world).await["released"], Value::Null);
    cat.put(&format!("/me/world-notices/{world}/seen"), Value::Null).await.ok(204);
    assert_eq!(w.notices(cat).await, json!([]));
    // The page still says it, because what they played is nowhere yet.
    assert_eq!(show(cat, world).await["released"]["by_name"], "ann");

    // What they played can only become a copy, also once someone else has it.
    let file = send(cat, world, zip("late")).await;
    let give = json!({ "take": taken["id"], "file_id": file, "builds_on": first["id"] });
    refused(cat.post(&at(world, "/give-back"), give.clone()).await, 409, "world_released");
    take(dan, world).await;
    refused(cat.post(&at(world, "/give-back"), give).await, 409, "world_released");
    let copy = json!({ "file_id": file, "builds_on": first["id"], "words": "late" });
    let after = cat.post(&at(world, "/copies"), copy).await.ok(200);
    assert_eq!(
        (words(&after["saves"]), words(&after["copies"])),
        (vec!["one".to_owned()], vec!["late".to_owned()])
    );
    assert_eq!(after["released"], Value::Null);

    // Taking it again ends it too. The one from before does not count for the new one.
    let dans = show(dan, world).await["taken"]["id"].clone();
    ann.post(&release, json!({ "take": dans })).await.ok(200);
    let again = take(dan, world).await;
    assert_eq!(show(dan, world).await["released"], Value::Null);
    assert_eq!(w.notices(dan).await, json!([]));
    refused(
        dan.post(&at(world, "/give-back"), json!({ "take": dans })).await,
        409,
        "world_released",
    );
    dan.post(&at(world, "/give-back"), json!({ "take": again["id"] })).await.ok(200);

    // Nobody has to be told of what they did themselves.
    let own = take(ann, world).await;
    ann.post(&release, json!({ "take": own["id"] })).await.ok(200);
    assert_eq!(w.notices(ann).await, json!([]));
}

#[sqlx::test]
async fn whoever_forgets_is_reminded_once_after_a_day(db: PgPool) {
    let mut w = Worlds::start(db.clone()).await;
    let world = w.world.clone();
    take(&w.s.cat, &world).await;
    sql(&db, "UPDATE world_takes SET taken_at = now() - interval '23 hours'").await;
    w.s.server.stop().await;
    let server = TestServer::start(db.clone()).await;
    let cat = w.s.cat.on(&server);
    let mut phone = cat.quiet().await;
    assert_eq!(phone.next().await.get("worlds"), None);
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(w.notices(&cat).await, json!([]));

    // The server looks once a minute, and when it starts.
    sql(&db, "UPDATE world_takes SET taken_at = now() - interval '25 hours'").await;
    let another = TestServer::start(db.clone()).await;
    let told = phone.next().await["worlds"][0].clone();
    assert_eq!(
        (&told["kind"], &told["world_name"]),
        (&json!("still_yours"), &json!("The long winter"))
    );
    assert_eq!(w.notices(&cat).await, json!([told]));
    // A phone stays quiet when the person wants that, or when it is long ago.
    for (quiet, over) in [
        ("UPDATE users SET do_not_disturb = true", "UPDATE users SET do_not_disturb = false"),
        ("UPDATE members SET notify_muted = true", "UPDATE members SET notify_muted = false"),
        (
            "UPDATE world_takes SET reminded_at = now() - interval '25 hours'",
            "UPDATE world_takes SET reminded_at = now()",
        ),
    ] {
        sql(&db, quiet).await;
        assert_eq!(cat.quiet().await.next().await.get("worlds"), None, "{quiet}");
        sql(&db, over).await;
        assert!(cat.quiet().await.next().await.get("worlds").is_some(), "{over}");
    }
    cat.put(&format!("/me/world-notices/{world}/seen"), Value::Null).await.ok(204);
    assert_eq!(phone.next().await.get("worlds"), None);
    drop(another);
    let _third = TestServer::start(db.clone()).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(w.notices(&cat).await, json!([]));

    // Giving it back ends it.
    sql(&db, "UPDATE world_takes SET reminder_seen = false").await;
    assert_eq!(w.notices(&cat).await.as_array().unwrap().len(), 1);
    // So does losing the role: then the world is not for them to know of.
    let role = format!("/servers/{}/members/{}/roles/{}", w.s.id, cat.id, w.s.keys);
    let ann = w.s.ann.on(&server);
    ann.delete(&role).await.ok(204);
    assert_eq!(w.notices(&cat).await, json!([]));
    ann.put(&role, Value::Null).await.ok(204);
    let taken = show(&cat, &world).await["taken"]["id"].clone();
    cat.post(&at(&world, "/give-back"), json!({ "take": taken })).await.ok(200);
    assert_eq!(w.notices(&cat).await, json!([]));
}

/// The next thing that they hear of is this message, so nothing came before it.
async fn hears_nothing_until(live: &mut Live, say: impl Future) {
    say.await;
    let mut heard = live.next().await;
    while heard["type"] == "presence" {
        heard = live.next().await;
    }
    assert_eq!(heard["kind"], "message_created", "{heard}");
}

#[sqlx::test]
async fn a_world_leaves_no_trace_for_others(db: PgPool) {
    let w = Worlds::start(db).await;
    let s = &w.s;
    let (ann, bob, cat, world) = (&s.ann, &s.bob, &s.cat, &w.world);
    ann.give_role(&s.id, bob, json!(["view_log"])).await;
    let before = s.all(bob).await;
    assert!(!before.to_string().contains("winter"), "{before}");
    assert_eq!(before[1][0]["worlds"], json!([]));
    let details = bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    let log = format!("/servers/{}/log", s.id);
    let log_before = bob.get(&log).await.ok(200);
    let mut live = bob.live(json!({ (s.id.as_str()): details["seq"] })).await;
    live.next_of("ready").await;
    let mut cats = cat.live(json!({ (s.id.as_str()): details["seq"] })).await;
    cats.next_of("ready").await;

    let save = play(&w.dan, world, "one").await;
    assert_eq!(cats.next().await, json!({ "type": "shelf_changed", "server_id": s.id }));
    let revision = show(ann, world).await["revision"].clone();
    let change = json!({ "revision": revision, "name": "The short summer" });
    let change = ann.patch(&at(world, ""), change).await.ok(200);
    let file = send(&w.dan, world, zip("x")).await;
    let taken = take(cat, world).await;
    ann.post(&at(world, "/release"), json!({ "take": taken["id"] })).await.ok(200);

    assert_eq!(s.all(bob).await, before);
    assert_eq!(bob.get(&log).await.ok(200), log_before);
    assert_eq!(bob.get(&format!("/servers/{}", s.id)).await.ok(200)["seq"], details["seq"]);
    hears_nothing_until(&mut live, ann.say(&s.channel, "hello")).await;

    // What is hidden answers like what never was.
    let nothing = Uuid::new_v4().to_string();
    let missing = bob.get(&at(&nothing, "")).await.ok(404);
    for (number, world) in [world, &nothing].into_iter().enumerate() {
        let who = s.server.join(ann, &s.id, &format!("other{number}")).await;
        let save = if number == 0 { text(&save["id"]) } else { nothing.clone() };
        let loads = if number == 0 { text(&save_file(&save, &w).await) } else { nothing.clone() };
        for (method, path, body) in [
            (Method::GET, at(world, ""), Value::Null),
            (Method::PATCH, at(world, ""), json!({ "revision": change["revision"] })),
            (Method::DELETE, at(world, ""), Value::Null),
            (Method::POST, at(world, "/take"), Value::Null),
            (Method::POST, at(world, "/files"), json!({ "size": 5, "sha256": "00".repeat(32) })),
            (Method::POST, at(world, "/give-back"), json!({ "take": taken["id"] })),
            (
                Method::POST,
                at(world, "/give-back"),
                json!({ "take": taken["id"], "file_id": file }),
            ),
            (Method::POST, at(world, "/copies"), json!({ "file_id": file })),
            (Method::POST, at(world, "/release"), json!({ "take": taken["id"] })),
            (Method::POST, format!("/shelf/saves/{save}/newest"), Value::Null),
            (Method::GET, format!("/files/{loads}"), Value::Null),
            (Method::DELETE, format!("/files/{loads}"), Value::Null),
        ] {
            let answer = who.send(method.clone(), &path, Some(body)).await;
            assert_eq!((answer.status, &answer.body), (404, &missing), "{method} {path}");
        }
        // Saying that one saw a notice tells nothing either.
        who.put(&format!("/me/world-notices/{world}/seen"), Value::Null).await.ok(204);
    }

    // Whoever can take it can't change it.
    let body = json!({ "revision": change["revision"], "name": "x" });
    cat.patch(&at(world, ""), body).await.ok(403);
    cat.delete(&at(world, "")).await.ok(403);
    let worlds = format!("/shelf/games/{}/worlds", w.game);
    cat.post(&worlds, json!({ "name": "x" })).await.ok(403);

    // Someone who loses the role loses the world, with what they made, and can't tell.
    let old = send(cat, world, zip("y")).await;
    let load = format!("/files/{}", text(&save["file_id"]));
    assert_eq!(status(cat, &load).await, 200);
    let taken = take(cat, world).await;
    ann.delete(&format!("/servers/{}/roles/{}", s.id, s.keys)).await.ok(204);
    cat.get(&at(world, "")).await.ok(404);
    assert_eq!(status(cat, &load).await, 404);
    assert_eq!(status(cat, &format!("/files/{old}")).await, 404);
    let give = json!({ "take": taken["id"], "file_id": old });
    cat.post(&at(world, "/give-back"), give).await.ok(404);
    // A role that was deleted opens nothing, and an editor can still free it.
    let seen = show(ann, world).await;
    assert_eq!((&seen["role_ids"], &seen["people"]), (&json!([]), &json!(1)));
    ann.post(&at(world, "/release"), json!({ "take": taken["id"] })).await.ok(200);
    assert_eq!(w.notices(cat).await, json!([]));
}

async fn save_file(save: &str, w: &Worlds) -> Value {
    let page = show(&w.s.ann, &w.world).await;
    let saves = page["saves"].as_array().unwrap();
    saves.iter().find(|found| found["id"] == save).unwrap()["file_id"].clone()
}

#[sqlx::test]
async fn editors_add_change_and_delete_worlds(db: PgPool) {
    let w = Worlds::start(db.clone()).await;
    let (ann, cat, world) = (&w.s.ann, &w.s.cat, &w.world);
    let worlds = format!("/shelf/games/{}/worlds", w.game);
    for wrong in [
        json!({ "name": " " }),
        json!({ "name": "x".repeat(81) }),
        json!({ "name": "x", "role_ids": [Uuid::new_v4()] }),
    ] {
        ann.post(&worlds, wrong).await.ok(400);
    }
    let old = show(ann, world).await;
    let change = json!({ "revision": old["revision"], "name": "Winter", "role_ids": null });
    // Someone who takes it meanwhile is not in the way.
    take(cat, world).await;
    let new = ann.patch(&at(world, ""), change.clone()).await.ok(200);
    assert_eq!((&new["name"], &new["role_ids"]), (&json!("Winter"), &Value::Null));
    assert_eq!((&new["people"], &new["can_edit"]), (&json!(4), &json!(true)));
    ann.patch(&at(world, ""), change).await.ok(409);
    assert_eq!(show(&w.s.bob, world).await["name"], "Winter");

    // All of it goes, also with someone who has it, and can't come back.
    let taken = show(cat, world).await["taken"]["id"].clone();
    cat.post(&at(world, "/give-back"), json!({ "take": taken })).await.ok(200);
    play(cat, world, "one").await;
    take(cat, world).await;
    send(cat, world, zip("unsent")).await;
    ann.delete(&at(world, "")).await.ok(204);
    ann.get(&at(world, "")).await.ok(404);
    wait_until_empty(&w.s.server.files).await;
    let log = ann.get(&format!("/servers/{}/log?action=shelf_world_deleted", w.s.id)).await.ok(200);
    let details = &log["entries"][0]["details"];
    assert_eq!((&details["game"], &details["name"]), (&json!("Valheim"), &json!("Winter")));

    // A game holds 20.
    sqlx::query(
        "INSERT INTO worlds (id, game_id, name)
         SELECT gen_random_uuid(), $1::uuid, 'w' FROM generate_series(1, 20)",
    )
    .bind(&w.game)
    .execute(&db)
    .await
    .unwrap();
    ann.post(&worlds, json!({ "name": "x" })).await.ok(409);
}

/// The worlds of a game go for good, so whoever takes it off has to know of each.
#[sqlx::test]
async fn a_game_goes_with_its_worlds(db: PgPool) {
    let w = Worlds::start(db.clone()).await;
    let (ann, cat) = (&w.s.ann, &w.s.cat);
    play(cat, &w.world, "one").await;
    let game = format!("/shelf/games/{}", w.game);
    for wrong in ["", "?worlds=0", "?worlds=2"] {
        refused(ann.delete(&format!("{game}{wrong}")).await, 409, "worlds_would_go");
    }
    show(cat, &w.world).await;
    ann.delete(&format!("{game}?worlds=1")).await.ok(204);
    wait_until_empty(&w.s.server.files).await;
    let back = ann.post(&format!("{game}/restore"), Value::Null).await.ok(200);
    assert_eq!(back["worlds"], json!([]));
    cat.get(&at(&w.world, "")).await.ok(404);
    ann.delete(&game).await.ok(204);
}

#[sqlx::test]
async fn a_bad_save_is_refused(db: PgPool) {
    let w = Worlds::start(db).await;
    let (cat, world) = (&w.s.cat, &w.world);
    let taken = take(cat, world).await;
    let link = 0o120_777 << 16;
    let bad: [(&str, Vec<u8>); 8] = [
        ("not a zip", b"hello".to_vec()),
        ("empty", zip_of(&[])),
        ("leads out", zip_of(&[("../x", b"", 0)])),
        ("a link", zip_of(&[("x", b"/etc", link)])),
        ("a shortcut", zip_of(&[("a/b.lnk", b"", 0)])),
        ("twice", zip_of(&[("a", b"", 0), ("A", b"", 0)])),
        ("a home folder", zip_of(&[("a", b"", 0), ("cat/.ssh/id", b"", 0)])),
        ("more behind it", [zip("x"), b"x".to_vec()].concat()),
    ];
    for (what, content) in bad {
        let file = send(cat, world, content).await;
        let give = json!({ "take": taken["id"], "file_id": file });
        let reply = cat.post(&at(world, "/give-back"), give).await;
        assert_eq!(
            (reply.status, &reply.body["error"]["code"]),
            (400, &json!("save_refused")),
            "{what}"
        );
        let reply = cat.post(&at(world, "/copies"), json!({ "file_id": file })).await;
        assert_eq!(reply.status, 400, "{what}");
        cat.delete(&format!("/files/{file}")).await.ok(204);
    }
    // They still have it.
    assert_eq!(show(cat, world).await["taken"], taken);

    // What arrives has to be what was sent.
    let content = zip("one");
    let body = json!({ "size": content.len(), "sha256": sha256(b"other") });
    let file = text(&cat.post(&at(world, "/files"), body).await.ok(201)["id"]);
    assert_eq!(cat.upload(&file, content).await, 400);
    cat.post(&at(world, "/give-back"), json!({ "take": taken["id"], "file_id": file }))
        .await
        .ok(400);
    for wrong in ["", "xyz", &"0".repeat(63), &"g".repeat(64)] {
        cat.post(&at(world, "/files"), json!({ "size": 5, "sha256": wrong })).await.ok(400);
    }
    let large = json!({ "size": 200_001, "sha256": sha256(b"") });
    refused(cat.post(&at(world, "/files"), large).await, 400, "save_too_large");
}

#[sqlx::test]
async fn a_save_is_not_a_file_that_waits_or_goes_elsewhere(db: PgPool) {
    let w = Worlds::start(db.clone()).await;
    let (ann, cat, world) = (&w.s.ann, &w.s.cat, &w.world);
    let taken = take(ann, world).await;
    let (sent, waiting) = (send(ann, world, zip("one")).await, send(ann, world, zip("two")).await);
    let give = json!({ "take": taken["id"], "file_id": sent });
    ann.post(&at(world, "/give-back"), give).await.ok(200);
    assert_eq!(ann.upload(&sent, zip("one")).await, 404);
    ann.delete(&format!("/files/{sent}")).await.ok(404);
    for file in [&sent, &waiting] {
        ann.put(&format!("/files/{file}/words"), json!({ "words": "x" })).await.ok(404);
        ann.post_message(&w.s.channel, json!({ "file_ids": [file] })).await.ok(400);
        let section = json!({ "title": "x", "file_ids": [file] });
        ann.post(&format!("/shelf/games/{}/sections", w.game), section).await.ok(400);
    }
    // One that is not in the world yet is only for whoever sent it.
    assert_eq!(status(cat, &format!("/files/{waiting}")).await, 404);
    assert_eq!(status(ann, &format!("/files/{waiting}")).await, 200);

    sql(&db, "UPDATE files SET created_at = now() - interval '2 days'").await;
    null9_server::events::clean_up_once(&db).await.unwrap();
    assert_eq!(status(cat, &format!("/files/{sent}")).await, 200);
    assert_eq!(status(ann, &format!("/files/{waiting}")).await, 404);

    // Sent saves don't count as waiting.
    sql(
        &db,
        "INSERT INTO files (id, shelf_of, world_id, is_save, uploader_id, name, size, uploaded,
             sha256)
         SELECT gen_random_uuid(), shelf_of, world_id, true, uploader_id, name, size, true, sha256
         FROM files, generate_series(1, 20)",
    )
    .await;
    send(ann, world, zip("three")).await;
    let waves = gifs::add(ann, &w.s.id, "waves").await;
    gifs::choose(ann, &w.s.channel, &waves).await.ok(201);
}

#[sqlx::test]
async fn someone_who_may_not_write_can_only_free_a_world(db: PgPool) {
    let w = Worlds::start(db).await;
    let (ann, cat, dan, world) = (&w.s.ann, &w.s.cat, &w.dan, &w.world);
    let save = play(cat, world, "one").await;
    let taken = take(cat, world).await;
    let file = send(cat, world, zip("two")).await;
    let timeout = format!("/servers/{}/timeouts/{}", w.s.id, cat.id);
    ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    let lockdown = format!("/servers/{}/lockdown", w.s.id);
    ann.post(&lockdown, json!({ "minutes": 60, "read_only": true })).await.ok(201);
    for who in [cat, dan] {
        show(who, world).await;
        let size = json!({ "size": 5, "sha256": sha256(b"") });
        who.post(&at(world, "/files"), size).await.ok(403);
        who.post(&at(world, "/copies"), json!({ "file_id": file })).await.ok(403);
        who.post(&format!("/shelf/saves/{}/newest", text(&save["id"])), Value::Null).await.ok(403);
    }
    let give = json!({ "take": taken["id"], "file_id": file, "builds_on": save["id"] });
    cat.post(&at(world, "/give-back"), give).await.ok(403);
    cat.post(&at(world, "/give-back"), json!({ "take": taken["id"] })).await.ok(200);
    for who in [cat, dan] {
        who.post(&at(world, "/take"), Value::Null).await.ok(403);
    }
    // A lockdown stops nobody who may edit the shelf.
    w.s.make_editor(dan).await;
    play(dan, world, "three").await;
}

#[sqlx::test]
async fn what_someone_made_goes_with_their_account(db: PgPool) {
    let w = Worlds::start(db.clone()).await;
    let (ann, cat, dan, world) = (&w.s.ann, &w.s.cat, &w.dan, &w.world);
    let first = play(cat, world, "one").await;
    let second = play(dan, world, "two").await;
    let taken = take(cat, world).await;
    let file = send(cat, world, zip("three")).await;
    dan.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    for _ in 0..200 {
        if show(ann, world).await["saves"].as_array().unwrap().len() == 1 {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    assert_eq!(show(ann, world).await["newest"]["id"], first["id"]);
    // What cat played still counts, although what it builds on is gone.
    let give = json!({ "take": taken["id"], "file_id": file, "builds_on": second["id"] });
    let after = cat.post(&at(world, "/give-back"), give).await.ok(200);
    assert_eq!(after["newest"]["builds_on"], Value::Null);

    // A world that someone had is free once they are gone.
    take(cat, world).await;
    cat.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    for _ in 0..200 {
        if show(ann, world).await["taken"] == Value::Null {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    let left = show(ann, world).await;
    assert_eq!((&left["taken"], &left["saves"]), (&Value::Null, &json!([])));
    wait_until_empty(&w.s.server.files).await;
}

/// Waits until they hear of this, whatever else changes on the shelf.
async fn hear(live: &mut Live, what: &str) {
    loop {
        let heard = live.next().await;
        if heard["type"] == what {
            return;
        }
        assert_eq!(heard["type"], "shelf_changed", "{heard}");
    }
}

/// Nobody hears that something changed about a world that they can't see any more.
#[sqlx::test]
async fn a_notice_changes_only_for_people_who_see_the_world(db: PgPool) {
    let w = Worlds::start(db.clone()).await;
    let (ann, cat, world) = (&w.s.ann, &w.s.cat, &w.world);
    let (game, role) = (
        format!("/shelf/games/{}", w.game),
        format!("/servers/{}/members/{}/roles/{}", w.s.id, cat.id, w.s.keys),
    );
    let taken = take(cat, world).await;
    sql(&db, "UPDATE world_takes SET reminded_at = now()").await;
    let listen = async || {
        let seq = cat.get(&format!("/servers/{}", w.s.id)).await.ok(200)["seq"].clone();
        let mut live = cat.live(json!({ (w.s.id.as_str()): seq })).await;
        live.next_of("ready").await;
        live
    };

    // The notice has the name of the game, and ends with its roles.
    let change = async |path: &str, mut change: Value| {
        change["revision"] = ann.get(path).await.ok(200)["revision"].clone();
        ann.patch(path, change).await.ok(200);
    };
    let mut live = listen().await;
    change(&game, json!({ "name": "Valheim 2" })).await;
    hear(&mut live, "world_notices_changed").await;
    assert_eq!(w.notices(cat).await[0]["game_name"], "Valheim 2");
    for path in [&game, &at(world, "")] {
        change(path, json!({ "role_ids": [] })).await;
        hear(&mut live, "world_notices_changed").await;
        assert_eq!(w.notices(cat).await, json!([]));
        let back = if *path == game { Value::Null } else { json!([w.s.keys]) };
        change(path, json!({ "role_ids": back })).await;
        hear(&mut live, "world_notices_changed").await;
        assert_eq!(w.notices(cat).await.as_array().unwrap().len(), 1);
    }

    ann.delete(&role).await.ok(204);
    let mut live = listen().await;
    change(&game, json!({ "name": "Valheim 3" })).await;
    hear(&mut live, "shelf_changed").await;
    change(&at(world, ""), json!({ "name": "Summer" })).await;
    ann.post(&at(world, "/release"), json!({ "take": taken["id"] })).await.ok(200);
    change(&at(world, ""), json!({ "name": "Autumn" })).await;
    ann.delete(&at(world, "")).await.ok(204);
    hears_nothing_until(&mut live, ann.say(&w.s.channel, "hello")).await;
}

#[sqlx::test]
async fn a_save_for_a_world_that_goes_meanwhile_finds_nothing(db: PgPool) {
    let w = Worlds::start(db.clone()).await;
    let mut deletion = db.begin().await.unwrap();
    sqlx::query("DELETE FROM worlds").execute(&mut *deletion).await.unwrap();
    let path = at(&w.world, "/files");
    let announce = w.s.cat.post(&path, json!({ "size": 5, "sha256": "00".repeat(32) }));
    let end = async {
        tokio::time::sleep(std::time::Duration::from_millis(500)).await;
        deletion.commit().await.unwrap();
    };
    tokio::join!(announce, end).0.ok(404);
}

/// The files of a hidden message are kept as rows from before the update.
#[sqlx::test(migrations = false)]
async fn messages_hidden_before_the_update_can_be_shown_again(db: PgPool) {
    crate::common::empty(&db).await;
    let update = null9_server::MIGRATOR.iter().find(|m| m.description == "shared worlds").unwrap();
    for migration in null9_server::MIGRATOR.iter().filter(|m| m.version < update.version) {
        sqlx::raw_sql(migration.sql.clone()).execute(&db).await.unwrap();
    }
    sqlx::raw_sql(
        "INSERT INTO users (id, username, display_name, password_hash)
             VALUES (gen_random_uuid(), 'ann', 'ann', '');
         INSERT INTO servers (id, name, owner_id) SELECT gen_random_uuid(), 's', id FROM users;
         INSERT INTO channels (id, server_id, name, topic, position, kind)
             SELECT gen_random_uuid(), id, 'c', '', 0, 'text' FROM servers;
         INSERT INTO messages (id, channel_id, author_id, nonce, seq, body)
             SELECT gen_random_uuid(), c.id, u.id, gen_random_uuid(), n, '' FROM channels c, users u,
                 generate_series(1, 2) n;
         INSERT INTO reports (id, code, server_id, for_host, kind, body, excerpt)
             SELECT gen_random_uuid(), 'r', id, false, 'message', '', '{}' FROM servers;
         INSERT INTO files (id, channel_id, uploader_id, name, size)
             SELECT gen_random_uuid(), c.id, u.id, n, 1 FROM channels c, users u,
                 (VALUES ('a'), ('b')) v (n);
         INSERT INTO hidden_messages (message_id, report_id, body, files)
             SELECT m.id, r.id, '', CASE m.seq WHEN 1 THEN '[]'
                 ELSE (SELECT jsonb_agg(to_jsonb(f)) FROM files f) END
             FROM messages m, reports r;
         DELETE FROM files;",
    )
    .execute(&db)
    .await
    .unwrap();
    sqlx::raw_sql(update.sql.clone()).execute(&db).await.unwrap();
    // As in `reports/handling.rs`.
    let back: Vec<(String, bool)> = sqlx::query_as(
        "INSERT INTO files SELECT f.* FROM hidden_messages h,
             jsonb_populate_recordset(NULL::files, h.files) f RETURNING name, is_save",
    )
    .fetch_all(&db)
    .await
    .unwrap();
    assert_eq!(back, [("a".to_owned(), false), ("b".into(), false)]);
    let empty: i64 = sqlx::query_scalar("SELECT count(*) FROM hidden_messages WHERE files = '[]'")
        .fetch_one(&db)
        .await
        .unwrap();
    assert_eq!(empty, 1);
}
