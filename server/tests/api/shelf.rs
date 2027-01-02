//! The game shelf. Most of all: what someone may not see leaves no trace.

use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

mod worlds;
pub use worlds::fill as fill_worlds;

use crate::{
    common::{Client, PASSWORD, Reply, TestServer, text},
    deletion::holding,
    files::wait_until_empty,
    gifs,
};

/// A picture that is not square, as wide as it is high times 16 through 9.
fn cover() -> Vec<u8> {
    let mut file = b"\x89PNG\r\n\x1a\n".to_vec();
    let header = [0, 0, 0, 16, 0, 0, 0, 9, 8, 2, 0, 0, 0];
    for (kind, data) in [(b"IHDR", &header[..]), (b"IDAT", b"x"), (b"IEND", b"")] {
        file.extend((data.len() as u32).to_be_bytes());
        file.extend(kind);
        file.extend(data);
        file.extend([0; 4]);
    }
    file
}

async fn send_cover(who: &Client, game: &str, image: Vec<u8>) -> Reply {
    let path = format!("/shelf/games/{game}/picture");
    let response = who.raw(Method::PUT, &path).body(image).send().await.unwrap();
    Reply { status: response.status().as_u16(), body: response.json().await.unwrap() }
}

/// Ann owns the server, bob is a member, and cat has the role `keys`.
struct Scene {
    server: TestServer,
    ann: Client,
    bob: Client,
    cat: Client,
    id: String,
    channel: String,
    keys: String,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        let keys = ann.give_role(&id, &cat, json!([])).await;
        Self { server, ann, bob, cat, id, channel, keys }
    }

    fn at(&self, rest: &str) -> String {
        format!("/servers/{}/shelf{rest}", self.id)
    }

    async fn game(&self, body: Value) -> String {
        text(&self.ann.post(&self.at("/games"), body).await.ok(201)["id"])
    }

    async fn section(&self, game: &str, body: Value) -> Value {
        self.ann.post(&format!("/shelf/games/{game}/sections"), body).await.ok(201)
    }

    async fn update(&self, section: &Value, change: Value) -> Value {
        update(&self.ann, section, change).await.ok(200)
    }

    /// Returns the role. An app from before the shelf can't give this permission, or it could
    /// happen by accident.
    async fn make_editor(&self, who: &Client) -> String {
        let role = self.ann.give_role(&self.id, who, json!(["edit_shelf"])).await;
        assert_eq!(who.get(&self.at("")).await.ok(200)["can_edit"], false);
        let body = json!({ "permissions": ["edit_shelf"], "knows_parts": true });
        self.ann.patch(&format!("/servers/{}/roles/{role}", self.id), body).await.ok(200);
        // It does not take it away either.
        let older = json!({ "permissions": [] });
        self.ann.patch(&format!("/servers/{}/roles/{role}", self.id), older).await.ok(200);
        assert_eq!(who.get(&self.at("")).await.ok(200)["can_edit"], true);
        role
    }

    /// Uploads a file for a section.
    async fn file(&self, name: &str) -> String {
        let body = json!({ "name": name, "size": 5 });
        let file = text(&self.ann.post(&self.at("/files"), body).await.ok(201)["id"]);
        assert_eq!(self.ann.upload(&file, b"hello".to_vec()).await, 204);
        file
    }

    /// Everything that someone can load about the shelf.
    async fn all(&self, who: &Client) -> Value {
        let list = who.get(&self.at("")).await.ok(200);
        let mut pages = Vec::new();
        for game in list["games"].as_array().unwrap() {
            pages.push(who.get(&format!("/shelf/games/{}", text(&game["id"]))).await.ok(200));
        }
        json!([list, pages])
    }

    async fn search(&self, who: &Client, query: &str) -> Vec<String> {
        let body = json!({ "query": query });
        let found = who.post(&self.at("/search"), body).await.ok(200);
        found.as_array().unwrap().iter().map(|found| text(&found["title"])).collect()
    }
}

async fn update(who: &Client, section: &Value, mut change: Value) -> Reply {
    change["revision"] = section["revision"].clone();
    who.patch(&path(section), change).await
}

fn path(section: &Value) -> String {
    format!("/shelf/sections/{}", text(&section["id"]))
}

fn password(value: &str) -> Value {
    json!([{ "kind": "password", "value": value }])
}

async fn status(who: &Client, path: &str) -> u16 {
    who.raw(Method::GET, path).send().await.unwrap().status().as_u16()
}

/// Pretends that this happened `days` ago.
async fn age(db: &PgPool, days: i32) {
    for query in [
        "UPDATE shelf_games SET deleted_at = deleted_at - $1 * interval '1 day'",
        "UPDATE shelf_sections SET deleted_at = deleted_at - $1 * interval '1 day'",
        "UPDATE shelf_versions SET replaced_at = replaced_at - $1 * interval '1 day'",
    ] {
        sqlx::query(query).bind(days).execute(db).await.unwrap();
    }
}

/// Something of each kind by one person, for the test in `deletion.rs`.
pub async fn fill(zan: &Client, server: &str) {
    let games = format!("/servers/{server}/shelf/games");
    for title in ["kept", "gone"] {
        let game = zan.post(&games, json!({ "name": title })).await.ok(201);
        let game = format!("/shelf/games/{}", text(&game["id"]));
        let new = json!({ "title": title, "text": "zanzibar", "fields": password("zanzibar") });
        let section = zan.post(&format!("{game}/sections"), new.clone()).await.ok(201);
        zan.post(&format!("{game}/sections"), new).await.ok(201);
        zan.delete(&path(&section)).await.ok(204);
        send_cover(zan, game.rsplit('/').next().unwrap(), cover()).await.ok(200);
        if title == "gone" {
            zan.delete(&game).await.ok(204);
        }
    }
}

#[sqlx::test]
async fn a_group_writes_down_what_it_knows(db: PgPool) {
    let s = Scene::start(db).await;
    assert_eq!(s.ann.get(&format!("/servers/{}", s.id)).await.ok(200)["has_shelf"], true);
    let empty = json!({ "can_edit": false, "games": [] });
    assert_eq!(s.bob.get(&s.at("")).await.ok(200), empty);

    let valheim = s.game(json!({ "name": " valheim " })).await;
    let ark = s.game(json!({ "name": "Ark" })).await;
    let file = s.file("mods.txt").await;
    let rules = json!({ "title": "Rules", "text": "Be kind.\n\n**No** griefing.",
        "file_ids": [file] });
    let rules = s.section(&valheim, rules).await;
    let mods = s.section(&valheim, json!({ "title": "Mods" })).await;
    assert_eq!(rules["role_ids"], Value::Null);
    assert_eq!(rules["files"], json!([{ "id": file, "name": "mods.txt", "size": 5 }]));
    assert_eq!(
        (&rules["changed_by"], &rules["changed_by_name"]),
        (&json!(s.ann.id), &json!("ann"))
    );

    let list = s.bob.get(&s.at("")).await.ok(200);
    assert_eq!(list["games"][0]["name"], "Ark");
    assert_eq!(list["games"][0]["last_change"], Value::Null);
    let game = &list["games"][1];
    assert_eq!((&game["id"], &game["name"]), (&json!(valheim), &json!("valheim")));
    let titles = json!([{ "id": rules["id"], "title": "Rules" }, { "id": mods["id"],
        "title": "Mods" }]);
    assert_eq!(game["sections"], titles);
    assert_eq!(game["last_change"]["changed_at"], mods["changed_at"]);

    let page = s.bob.get(&format!("/shelf/games/{valheim}")).await.ok(200);
    assert_eq!((&page["server_id"], &page["can_edit"]), (&json!(s.id), &json!(false)));
    assert_eq!(page["sections"], json!([rules, mods]));
    assert_eq!(status(&s.bob, &format!("/files/{file}")).await, 200);

    // The order.
    let place = format!("{}/place", path(&mods));
    s.ann.put(&place, json!({ "after": null })).await.ok(204);
    let list = s.bob.get(&s.at("")).await.ok(200);
    assert_eq!(list["games"][1]["sections"][0]["title"], "Mods");
    s.ann.put(&place, json!({ "after": rules["id"] })).await.ok(204);
    let list = s.bob.get(&s.at("")).await.ok(200);
    assert_eq!(list["games"][1]["sections"], titles);
    s.ann.put(&place, json!({ "after": Uuid::new_v4() })).await.ok(400);
    s.ann.put(&place, json!({ "after": mods["id"] })).await.ok(400);

    // A picture.
    let shown = send_cover(&s.ann, &ark, cover()).await.ok(200);
    let picture = format!("/shelf/pictures/{}", text(&shown["picture"]));
    let loaded = s.bob.raw(Method::GET, &picture).send().await.unwrap();
    assert_eq!(loaded.headers()["content-type"], "application/octet-stream");
    assert_eq!(loaded.bytes().await.unwrap(), cover());
    send_cover(&s.ann, &ark, b"GIF89a".to_vec()).await.ok(400);
    send_cover(&s.ann, &ark, vec![0; 500_001]).await.ok(400);
    send_cover(&s.bob, &ark, cover()).await.ok(403);
    // All pictures of a server share their space.
    let full = "UPDATE shelf_pictures SET image = decode(repeat('00', 49999990), 'hex')";
    sqlx::query(full).execute(&s.server.db).await.unwrap();
    send_cover(&s.ann, &valheim, cover()).await.ok(409);
    // Replacing one gives its space back first.
    send_cover(&s.ann, &ark, cover()).await.ok(200);
    let shown = s.ann.delete(&format!("/shelf/games/{ark}/picture")).await.ok(200);
    assert_eq!(shown["picture"], Value::Null);
    assert_eq!(status(&s.bob, &picture).await, 404);

    // The limits, and files that are not for this section.
    let long = json!({ "title": "x", "text": "é".repeat(10_001) });
    let new = format!("/shelf/games/{ark}/sections");
    s.ann.post(&new, long).await.ok(400);
    s.ann.post(&new, json!({ "title": " " })).await.ok(400);
    let many: Vec<Value> = vec![json!({ "kind": "address", "value": "x" }); 11];
    s.ann.post(&new, json!({ "title": "x", "fields": many })).await.ok(400);
    for wrong in [file, s.ann.announce(&s.channel, "a.txt", 5).await, Uuid::new_v4().to_string()] {
        s.ann.post(&new, json!({ "title": "x", "file_ids": [wrong] })).await.ok(400);
    }
}

#[sqlx::test]
async fn a_closed_section_leaves_no_trace(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    // Bob reads the log, and is told about everything that he may know of.
    s.ann.give_role(&s.id, &s.bob, json!(["view_log"])).await;
    let game = s.game(json!({ "name": "Valheim" })).await;
    let open = s.section(&game, json!({ "title": "Rules", "text": "Be kind." })).await;
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    let before = s.all(&s.bob).await;
    let log = format!("/servers/{}/log", s.id);
    let log_before = s.bob.get(&log).await.ok(200);
    assert!(!log_before.to_string().contains("shelf"), "{log_before}");
    let mut live = s.bob.live(json!({ (s.id.as_str()): details["seq"] })).await;
    live.next_of("ready").await;
    let mut cats = s.cat.live(json!({ (s.id.as_str()): details["seq"] })).await;
    cats.next_of("ready").await;

    let file = s.file("xyzzy.txt").await;
    let new = json!({ "title": "Xyzzy one", "text": "xyzzy two", "file_ids": [file],
        "fields": [{ "kind": "address", "value": "xyzzy three" },
            { "kind": "password", "value": "xyzzy four" }], "role_ids": [s.keys] });
    let hidden = s.section(&game, new).await;
    let hidden = s.update(&hidden, json!({ "text": "xyzzy five" })).await;
    s.ann.put(&format!("{}/place", path(&hidden)), json!({ "after": null })).await.ok(204);
    let second = s.section(&game, json!({ "title": "Xyzzy two", "role_ids": [] })).await;
    let hidden_game = s.game(json!({ "name": "Xyzzy", "role_ids": [s.keys] })).await;
    // Open in itself, but its game is not.
    let inside = s.section(&hidden_game, json!({ "title": "Xyzzy" })).await;
    let picture = send_cover(&s.ann, &hidden_game, cover()).await.ok(200)["picture"].clone();

    // Bob's shelf, log and place in the line of changes are as before, to the letter.
    assert_eq!(s.all(&s.bob).await, before);
    assert_eq!(s.bob.get(&log).await.ok(200), log_before);
    let now = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(now["seq"], details["seq"]);
    for query in ["xyzzy", "Valheim", "five", "kind"] {
        let found = s.search(&s.bob, query).await;
        assert!(found.iter().all(|title| title == "Rules"), "{found:?}");
    }
    // Those with the role see it, and hear of it. Nobody finds a password by searching.
    let cats_view = s.all(&s.cat).await.to_string();
    assert!(cats_view.contains("xyzzy four") && !cats_view.contains("Xyzzy two"), "{cats_view}");
    assert_eq!(cats.next().await, json!({ "type": "shelf_changed", "server_id": s.id }));
    assert_eq!(s.search(&s.cat, "five").await, ["Xyzzy one"]);
    assert_eq!(s.search(&s.cat, "four").await, [""; 0]);
    assert_eq!(s.search(&s.ann, "three").await, [""; 0]);
    assert_eq!(status(&s.cat, &format!("/files/{file}")).await, 200);

    // What is closed, what was taken off and what never was give the same answer.
    let gone = s.section(&game, json!({ "title": "Gone", "role_ids": [] })).await;
    s.ann.delete(&path(&gone)).await.ok(204);
    let version = s.ann.get(&format!("{}/versions", path(&hidden))).await.ok(200);
    let version = version["versions"][0]["id"].clone();
    let nothing = json!(Uuid::new_v4());
    let revision = &hidden["revision"];
    let missing = s.bob.get(&format!("/shelf/games/{}", text(&nothing))).await.ok(404);
    let mut calls = Vec::new();
    for id in [&hidden["id"], &second["id"], &inside["id"], &gone["id"], &nothing] {
        let at = format!("/shelf/sections/{}", text(id));
        calls.push((Method::PATCH, at.clone(), json!({ "revision": revision, "title": "x" })));
        calls.push((Method::DELETE, at.clone(), Value::Null));
        calls.push((Method::PUT, format!("{at}/place"), json!({ "after": null })));
        calls.push((Method::POST, format!("{at}/restore"), Value::Null));
        calls.push((Method::GET, format!("{at}/versions"), Value::Null));
    }
    for id in [&json!(hidden_game), &nothing] {
        let at = format!("/shelf/games/{}", text(id));
        calls.push((Method::GET, at.clone(), Value::Null));
        calls.push((Method::PATCH, at.clone(), json!({ "revision": revision, "name": "x" })));
        calls.push((Method::DELETE, at.clone(), Value::Null));
        calls.push((Method::DELETE, format!("{at}/picture"), Value::Null));
        calls.push((Method::POST, format!("{at}/restore"), Value::Null));
        calls.push((Method::POST, format!("{at}/sections"), json!({ "title": "x" })));
    }
    for (kind, id) in [("shelf/versions", &version), ("shelf/pictures", &picture)] {
        for id in [id, &nothing] {
            calls.push((Method::GET, format!("/{kind}/{}", text(id)), Value::Null));
        }
    }
    calls.push((Method::GET, format!("/files/{file}"), Value::Null));
    calls.push((Method::DELETE, format!("/files/{file}"), Value::Null));
    // One person may only ask so much at once.
    for (n, calls) in calls.chunks(20).enumerate() {
        let who = s.server.join(&s.ann, &s.id, &format!("other{n}")).await;
        for (method, at, body) in calls {
            let answer = who.send(method.clone(), at, Some(body.clone())).await;
            assert_eq!((answer.status, &answer.body), (404, &missing), "{method} {at}");
        }
    }
    let sent = send_cover(&s.bob, &hidden_game, cover()).await;
    assert_eq!((sent.status, sent.body), (404, missing));
    // Which is not what they hear about something that they can read.
    update(&s.bob, &open, json!({ "title": "x" })).await.ok(403);
    s.bob.delete(&path(&open)).await.ok(403);
    s.bob.get(&format!("{}/versions", path(&open))).await.ok(403);
    s.bob.get(&s.at("/deleted")).await.ok(403);
    s.bob.post(&s.at("/readers"), json!({ "game_id": game })).await.ok(403);
    s.bob.post(&s.at("/games"), json!({ "name": "x" })).await.ok(403);

    // The first thing that Bob's app hears about is something else.
    s.ann.say(&s.channel, "hello").await;
    let mut heard = live.next().await;
    while heard["kind"] == "member_joined" {
        heard = live.next().await;
    }
    assert_eq!(heard["kind"], "message_created", "{heard}");
    s.update(&open, json!({ "text": "Be very kind." })).await;
    assert_eq!(live.next().await, json!({ "type": "shelf_changed", "server_id": s.id }));

    // Outsiders have no shelf at all.
    let eve = s.server.admin("eve").await;
    for at in [s.at(""), s.at("/deleted"), format!("/shelf/games/{game}")] {
        eve.get(&at).await.ok(404);
    }
    eve.post(&s.at("/search"), json!({ "query": "kind" })).await.ok(404);
    // Only the section itself holds what is secret. The log has titles and nothing else.
    let secrets = ["xyzzy three", "xyzzy four"];
    assert_eq!(holding(&db, &secrets).await, ["shelf_versions.fields".to_owned()].into());
    let texts = ["xyzzy five", "xyzzy.txt"];
    let places = ["files.name", "shelf_versions.body"].map(str::to_owned);
    let mut found = holding(&db, &texts).await;
    found.remove("shelf_versions.search");
    assert_eq!(found, places.into());
}

#[sqlx::test]
async fn addresses_and_passwords_start_closed(db: PgPool) {
    let s = Scene::start(db).await;
    let game = s.game(json!({ "name": "Valheim" })).await;
    let sees = async |who: &Client, section: &Value| {
        let page = who.get(&format!("/shelf/games/{game}")).await.ok(200);
        page["sections"].as_array().unwrap().iter().any(|other| other["id"] == section["id"])
    };
    for kind in ["address", "password"] {
        let fields = json!([{ "kind": kind, "value": "x" }]);
        let new = s.section(&game, json!({ "title": "Join", "fields": fields })).await;
        assert_eq!(new["role_ids"], json!([]));
        assert!(!sees(&s.bob, &new).await && !sees(&s.cat, &new).await);
    }
    // Someone can choose otherwise.
    let chosen = json!({ "title": "Join", "fields": password("x"), "role_ids": null });
    let open = s.section(&game, chosen).await;
    assert!(sees(&s.bob, &open).await);
    // An open one needs a choice before it gets another.
    let more = json!([{ "kind": "password", "value": "x" }, { "kind": "address", "value": "x" }]);
    update(&s.ann, &open, json!({ "fields": more })).await.ok(400);
    let address = json!([{ "kind": "address", "value": "x" }]);
    update(&s.ann, &open, json!({ "fields": address })).await.ok(400);
    // So does a new value for the one that it has. Everything else does not.
    update(&s.ann, &open, json!({ "fields": password("y") })).await.ok(400);
    let open = s.update(&open, json!({ "fields": password("x"), "text": "ask me" })).await;
    let closed = s.update(&open, json!({ "fields": more, "role_ids": [s.keys] })).await;
    assert!(!sees(&s.bob, &closed).await && sees(&s.cat, &closed).await);

    // A role that is deleted opens nothing.
    s.ann.delete(&format!("/servers/{}/roles/{}", s.id, s.keys)).await.ok(204);
    assert!(!sees(&s.bob, &closed).await && !sees(&s.cat, &closed).await);
    let page = s.ann.get(&format!("/shelf/games/{game}")).await.ok(200);
    assert_eq!(page["sections"][2]["role_ids"], json!([]));

    // The role that everyone has, roles from elsewhere and roles named twice are refused.
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let roles = details["roles"].as_array().unwrap();
    let everyone = &roles.iter().find(|role| role["position"] == 0).unwrap()["id"];
    let role = json!({ "name": "x", "permissions": [] });
    let role = s.ann.post(&format!("/servers/{}/roles", s.id), role).await.ok(201)["id"].clone();
    for wrong in [json!([everyone]), json!([Uuid::new_v4()]), json!([role, role])] {
        update(&s.ann, &closed, json!({ "role_ids": wrong })).await.ok(400);
        s.ann.post(&s.at("/games"), json!({ "name": "x", "role_ids": wrong })).await.ok(400);
        s.ann.post(&s.at("/readers"), json!({ "role_ids": wrong })).await.ok(400);
    }
}

#[sqlx::test]
async fn editing_needs_the_permission_and_shows_everything(db: PgPool) {
    let s = Scene::start(db).await;
    let game = s.game(json!({ "name": "Valheim", "role_ids": [s.keys] })).await;
    let closed = json!({ "title": "Join", "fields": password("x") });
    let closed = s.section(&game, closed).await;
    let role = s.make_editor(&s.bob).await;
    let page = s.bob.get(&format!("/shelf/games/{game}")).await.ok(200);
    assert_eq!((&page["can_edit"], &page["sections"]), (&json!(true), &json!([closed])));
    let changed = update(&s.bob, &closed, json!({ "title": "How to join" })).await.ok(200);
    assert_eq!(changed["changed_by_name"], "bob");

    // How many people could read something, before it is saved.
    let readers = async |choice: Value| {
        let found = s.bob.post(&s.at("/readers"), choice).await.ok(200);
        found["user_ids"].as_array().unwrap().iter().map(text).collect::<Vec<_>>()
    };
    let sorted = |people: &[&Client]| {
        let mut ids: Vec<String> = people.iter().map(|person| person.id.clone()).collect();
        ids.sort();
        ids
    };
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    assert_eq!(readers(json!({ "role_ids": [] })).await, sorted(&[&s.ann, &s.bob]));
    let (role_only, all) = (json!({ "role_ids": [s.keys] }), json!({ "role_ids": null }));
    assert_eq!(readers(role_only).await, sorted(&[&s.ann, &s.bob, &s.cat]));
    assert_eq!(readers(all).await, sorted(&[&s.ann, &s.bob, &s.cat, &dan]));
    let within = json!({ "role_ids": null, "game_id": game });
    assert_eq!(readers(within).await, sorted(&[&s.ann, &s.bob, &s.cat]));

    // Someone who may not write for a while can still read.
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    let page = s.bob.get(&format!("/shelf/games/{game}")).await.ok(200);
    assert_eq!((&page["can_edit"], &page["sections"]), (&json!(false), &json!([changed])));
    update(&s.bob, &changed, json!({ "title": "x" })).await.ok(403);
    s.bob.post(&s.at("/files"), json!({ "name": "x", "size": 5 })).await.ok(403);
    s.ann.delete(&timeout).await.ok(204);

    // Without the permission, all of it is gone again.
    s.ann.delete(&format!("/servers/{}/roles/{role}", s.id)).await.ok(204);
    assert_eq!(s.bob.get(&s.at("")).await.ok(200)["games"], json!([]));
    s.bob.get(&format!("/shelf/games/{game}")).await.ok(404);
}

#[sqlx::test]
async fn nobody_saves_over_what_they_have_not_seen(db: PgPool) {
    let s = Scene::start(db).await;
    let game = s.game(json!({ "name": "Valheim" })).await;
    let old = s.section(&game, json!({ "title": "Rules", "text": "one" })).await;
    // Nothing changed, so there is nothing to save.
    assert_eq!(s.update(&old, json!({ "text": "one", "role_ids": null })).await, old);
    let (a, b) = tokio::join!(
        update(&s.ann, &old, json!({ "text": "two" })),
        update(&s.ann, &old, json!({ "text": "three" })),
    );
    let mut statuses = [a.status, b.status];
    statuses.sort();
    assert_eq!(statuses, [200, 409]);
    let saved = if a.status == 200 { a.body } else { b.body };
    // After too many versions the text stays, but it can still be closed.
    let many = "INSERT INTO shelf_versions
             (id, section_id, author_id, title, body, fields, file_ids, replaced_at)
         SELECT gen_random_uuid(), section_id, author_id, '', '', '[]', '{}', now()
         FROM shelf_versions, generate_series(1, 500) WHERE replaced_at IS NULL";
    sqlx::query(many).execute(&s.server.db).await.unwrap();
    update(&s.ann, &saved, json!({ "text": "five" })).await.ok(409);
    // Also when only the roles changed, or someone could open it without noticing.
    let closed = s.update(&saved, json!({ "role_ids": [] })).await;
    assert_eq!(closed["changed_at"], saved["changed_at"]);
    update(&s.ann, &saved, json!({ "text": "four" })).await.ok(409);
    s.ann.patch(&path(&closed), json!({ "text": "four" })).await.ok(400);

    let page = s.ann.get(&format!("/shelf/games/{game}")).await.ok(200);
    let change = json!({ "revision": page["revision"], "name": "Ark" });
    s.ann.patch(&format!("/shelf/games/{game}"), change.clone()).await.ok(200);
    s.ann.patch(&format!("/shelf/games/{game}"), change).await.ok(409);
}

#[sqlx::test]
async fn earlier_versions_stay_for_30_days(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let game = s.game(json!({ "name": "Valheim" })).await;
    let file = s.file("map.txt").await;
    let new = json!({ "title": "Join", "text": "old text", "fields": password("old one"),
        "file_ids": [file], "role_ids": [s.keys] });
    let first = s.section(&game, new).await;
    let change = json!({ "text": "", "fields": [], "file_ids": [], "role_ids": null });
    let second = s.update(&first, change).await;
    let versions = format!("{}/versions", path(&first));
    let list = s.ann.get(&versions).await.ok(200);
    let list = list["versions"].as_array().unwrap();
    assert_eq!(list.len(), 2);
    assert_eq!(list[0]["replaced_at"], Value::Null);
    assert_eq!(list[1]["changed_by_name"], "ann");
    let earlier = format!("/shelf/versions/{}", text(&list[1]["id"]));
    let old = s.ann.get(&earlier).await.ok(200);
    assert_eq!((&old["fields"], &old["files"]), (&first["fields"], &first["files"]));

    // The section is open now, but not what it said before.
    let load = format!("/files/{file}");
    for who in [&s.bob, &s.cat] {
        who.get(&versions).await.ok(403);
        who.get(&earlier).await.ok(404);
        assert_eq!(status(who, &load).await, 404);
    }
    assert_eq!(status(&s.ann, &load).await, 200);

    // Using it again is saving it again, with the choice of roles that this needs.
    let mut again = json!({ "text": old["text"], "fields": old["fields"], "file_ids": [file] });
    update(&s.ann, &second, again.clone()).await.ok(400);
    again["role_ids"] = json!([s.keys]);
    let third = s.update(&second, again).await;
    assert_eq!((&third["fields"], &third["files"]), (&first["fields"], &first["files"]));
    assert_eq!(status(&s.cat, &load).await, 200);
    let fourth = s.update(&third, json!({ "fields": [], "file_ids": [] })).await;
    assert_eq!(status(&s.cat, &load).await, 404);

    // After 30 days they are gone, also before the clean-up comes by.
    age(&db, 29).await;
    null9_server::events::clean_up_once(&db).await.unwrap();
    s.ann.get(&earlier).await.ok(200);
    age(&db, 2).await;
    s.ann.get(&earlier).await.ok(404);
    assert_eq!(s.ann.get(&versions).await.ok(200)["versions"].as_array().unwrap().len(), 1);
    null9_server::events::clean_up_once(&db).await.unwrap();
    assert!(holding(&db, &["old one", &file]).await.is_subset(&["removed_files.id".into()].into()));
    let page = s.ann.get(&format!("/shelf/games/{game}")).await.ok(200);
    assert_eq!(page["sections"], json!([fourth]));
}

#[sqlx::test]
async fn what_was_taken_off_can_come_back(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let game = s.game(json!({ "name": "Valheim", "role_ids": [s.keys] })).await;
    let file = s.file("map.txt").await;
    let new = json!({ "title": "Join", "fields": password("x"), "file_ids": [file],
        "role_ids": [s.keys] });
    let section = s.section(&game, new).await;
    let rules = s.section(&game, json!({ "title": "Rules" })).await;
    let before = s.all(&s.cat).await;
    let load = format!("/files/{file}");

    s.ann.delete(&path(&section)).await.ok(204);
    s.ann.delete(&path(&section)).await.ok(404);
    assert_eq!(status(&s.cat, &load).await, 404);
    let left = s.all(&s.cat).await;
    assert_eq!(left[0]["games"][0]["sections"].as_array().unwrap().len(), 1);
    let gone = s.ann.get(&s.at("/deleted")).await.ok(200);
    assert_eq!((&gone["games"], &gone["sections"][0]["name"]), (&json!([]), &json!("Join")));
    assert_eq!(gone["sections"][0]["deleted_by"], json!(s.ann.id));
    s.cat.get(&s.at("/deleted")).await.ok(403);
    let restore = format!("{}/restore", path(&section));
    s.cat.post(&restore, Value::Null).await.ok(404);
    // For the same roles as before.
    let back = s.ann.post(&restore, Value::Null).await.ok(200);
    assert_eq!(back["role_ids"], json!([s.keys]));
    s.ann.post(&restore, Value::Null).await.ok(404);

    // A game takes everything in it along.
    s.ann.delete(&path(&rules)).await.ok(204);
    let shelf_game = format!("/shelf/games/{game}");
    s.ann.delete(&shelf_game).await.ok(204);
    assert_eq!(status(&s.cat, &load).await, 404);
    s.ann.get(&shelf_game).await.ok(404);
    let gone = s.ann.get(&s.at("/deleted")).await.ok(200);
    assert_eq!((&gone["games"][0]["name"], &gone["sections"]), (&json!("Valheim"), &json!([])));
    s.ann.post(&format!("{}/restore", path(&rules)), Value::Null).await.ok(404);
    s.cat.post(&format!("{shelf_game}/restore"), Value::Null).await.ok(404);
    let back = s.ann.post(&format!("{shelf_game}/restore"), Value::Null).await.ok(200);
    assert_eq!(back["sections"].as_array().unwrap().len(), 1);
    s.ann.post(&format!("{}/restore", path(&rules)), Value::Null).await.ok(200);
    let after = s.all(&s.cat).await;
    assert_eq!(after[0]["games"][0]["sections"], before[0]["games"][0]["sections"]);
    assert_eq!(status(&s.cat, &load).await, 200);
    s.bob.get(&shelf_game).await.ok(404);

    // Until 30 days have passed.
    s.ann.delete(&path(&rules)).await.ok(204);
    age(&db, 31).await;
    s.ann.post(&format!("{}/restore", path(&rules)), Value::Null).await.ok(404);
    s.ann.delete(&shelf_game).await.ok(204);
    age(&db, 31).await;
    s.ann.post(&format!("{shelf_game}/restore"), Value::Null).await.ok(404);
    let gone = s.ann.get(&s.at("/deleted")).await.ok(200);
    assert_eq!(gone, json!({ "games": [], "sections": [] }));
    null9_server::events::clean_up_once(&db).await.unwrap();
    let left = "SELECT (SELECT count(*) FROM shelf_games) + (SELECT count(*) FROM files)";
    assert_eq!(sqlx::query_scalar::<_, i64>(left).fetch_one(&db).await.unwrap(), 0);
}

#[sqlx::test]
async fn an_older_text_comes_back_closed_when_its_author_goes(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let editors = s.make_editor(&s.bob).await;
    let game = s.game(json!({ "name": "Valheim" })).await;
    let new = json!({ "title": "Join", "fields": password("from before") });
    let old = s.section(&game, new).await;
    let opened = json!({ "text": "ask me", "fields": [], "role_ids": null });
    let open = update(&s.bob, &old, opened).await.ok(200);
    let sections = format!("/shelf/games/{game}/sections");
    let own = s.bob.post(&sections, json!({ "title": "Mine" })).await.ok(201);
    let body = json!({ "name": "x.txt", "size": 5 });
    let file = text(&s.bob.post(&s.at("/files"), body).await.ok(201)["id"]);
    assert_eq!(s.bob.upload(&file, b"hello".to_vec()).await, 204);
    let anns = s.section(&game, json!({ "title": "Rules" })).await;
    let anns = update(&s.bob, &anns, json!({ "file_ids": [file] })).await.ok(200);
    let anns = s.update(&anns, json!({ "text": "Be kind." })).await;
    send_cover(&s.bob, &game, cover()).await.ok(200);
    let seen = s.cat.get(&format!("/shelf/games/{game}")).await.ok(200);
    assert_eq!(seen["sections"], json!([open, own, anns]));

    s.bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    for _ in 0..200 {
        let left = "SELECT count(*) FROM users WHERE being_deleted";
        if sqlx::query_scalar::<_, i64>(left).fetch_one(&db).await.unwrap() == 0 {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    assert!(holding(&db, &[&s.bob.id]).await.is_empty());
    wait_until_empty(&s.server.files).await;
    let page = s.ann.get(&format!("/shelf/games/{game}")).await.ok(200);
    assert_eq!((page["sections"].as_array().unwrap().len(), &page["picture"]), (2, &Value::Null));
    let first = &page["sections"][0];
    assert_eq!((&first["fields"], &first["role_ids"]), (&old["fields"], &json!([])));
    assert_eq!(page["sections"][1]["files"], json!([]));
    let seen = s.cat.get(&format!("/shelf/games/{game}")).await.ok(200);
    assert_eq!(seen["sections"], json!([page["sections"][1]]));
    let log = format!("/servers/{}/log?action=shelf_section_reverted", s.id);
    let entry = s.ann.get(&log).await.ok(200)["entries"][0].clone();
    assert_eq!((&entry["by_server"], &entry["details"]["title"]), (&json!(true), &json!("Join")));
    s.ann.delete(&format!("/servers/{}/roles/{editors}", s.id)).await.ok(204);
}

#[sqlx::test]
async fn a_role_held_in_one_place_opens_nothing(db: PgPool) {
    let s = Scene::start(db).await;
    let editor = s.make_editor(&s.cat).await;
    let game = s.game(json!({ "name": "Valheim" })).await;
    let file = s.file("map.txt").await;
    let new = json!({ "title": "Join", "fields": password("x"), "file_ids": [file],
        "role_ids": [s.keys] });
    s.section(&game, new).await;
    let before = s.all(&s.bob).await;
    let group = json!({ "name": "Games" });
    let group = text(&s.ann.post(&format!("/servers/{}/groups", s.id), group).await.ok(201)["id"]);
    for place in [format!("/channels/{}", s.channel), format!("/servers/{}/groups/{group}", s.id)] {
        for role in [&s.keys, &editor] {
            let held = format!("{place}/members/{}/roles/{role}", s.bob.id);
            s.ann.put(&held, Value::Null).await.ok(204);
        }
    }
    assert_eq!(s.all(&s.bob).await, before);
    assert_eq!(before[0]["can_edit"], false);
    assert_eq!(status(&s.bob, &format!("/files/{file}")).await, 404);
    s.bob.post(&s.at("/games"), json!({ "name": "x" })).await.ok(403);
    let choice = json!({ "role_ids": [s.keys] });
    let readers = s.ann.post(&s.at("/readers"), choice).await.ok(200);
    assert!(!readers["user_ids"].as_array().unwrap().contains(&json!(s.bob.id)));
}

#[sqlx::test]
async fn the_permission_follows_what_roles_say_about_it(db: PgPool) {
    let s = Scene::start(db).await;
    let game = s.game(json!({ "name": "Valheim" })).await;
    s.section(&game, json!({ "title": "Join", "fields": password("x") })).await;
    let roles = format!("/servers/{}/roles", s.id);
    let editor = s.make_editor(&s.bob).await;
    let sections = async || {
        let list = s.bob.get(&s.at("")).await.ok(200);
        (list["can_edit"] == true, list["games"][0]["sections"].as_array().unwrap().len())
    };
    assert_eq!(sections().await, (true, 1));

    // Another role says never.
    let never = json!({ "name": "x", "never": ["edit_shelf"], "knows_parts": true });
    let never = text(&s.ann.post(&roles, never).await.ok(201)["id"]);
    let held = format!("/servers/{}/members/{}/roles/{never}", s.id, s.bob.id);
    s.ann.put(&held, Value::Null).await.ok(204);
    assert_eq!(sections().await, (false, 0));
    s.bob.post(&s.at("/games"), json!({ "name": "x" })).await.ok(403);
    s.ann.delete(&held).await.ok(204);

    // No channel can deny it, so there is no always that could beat a never.
    let always = json!({ "permissions": ["edit_shelf"], "always": ["edit_shelf"],
        "knows_parts": true });
    s.ann.patch(&format!("{roles}/{editor}"), always).await.ok(400);

    // Someone who may not hand it on can't put it in a role, and someone else can.
    let lead = json!({ "name": "lead", "permissions": ["manage_roles"] });
    let lead = text(&s.ann.post(&roles, lead).await.ok(201)["id"]);
    s.ann
        .put(&format!("/servers/{}/members/{}/roles/{lead}", s.id, s.bob.id), Value::Null)
        .await
        .ok(204);
    let own_only = json!({ "own_only": ["edit_shelf"], "knows_parts": true });
    s.ann.patch(&format!("{roles}/{editor}"), own_only).await.ok(200);
    assert_eq!(sections().await, (true, 1));
    let new = json!({ "name": "y", "permissions": ["edit_shelf"], "knows_parts": true });
    s.bob.post(&roles, new.clone()).await.ok(403);
    let free = json!({ "own_only": [], "knows_parts": true });
    s.ann.patch(&format!("{roles}/{editor}"), free).await.ok(200);
    s.bob.post(&roles, new).await.ok(201);
}

/// A raid can be why a password has to change.
#[sqlx::test]
async fn the_shelf_can_change_during_a_lockdown(db: PgPool) {
    let s = Scene::start(db).await;
    s.make_editor(&s.bob).await;
    let game = s.game(json!({ "name": "Valheim" })).await;
    let section = s.section(&game, json!({ "title": "Join", "fields": password("x") })).await;
    let lockdown = json!({ "minutes": 60, "read_only": true });
    s.ann.post(&format!("/servers/{}/lockdown", s.id), lockdown).await.ok(201);
    s.bob.post_message(&s.channel, json!({ "body": "hi" })).await.ok(403);
    update(&s.bob, &section, json!({ "fields": password("y") })).await.ok(200);
    s.bob.post(&s.at("/files"), json!({ "name": "x", "size": 5 })).await.ok(201);
    s.cat.post(&s.at("/games"), json!({ "name": "x" })).await.ok(403);
}

#[sqlx::test]
async fn a_file_on_the_shelf_is_not_one_that_waits(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let game = s.game(json!({ "name": "Valheim" })).await;
    let file = s.file("map.txt").await;
    s.section(&game, json!({ "title": "Maps", "file_ids": [file] })).await;
    // As many as someone may have waiting.
    let many = "WITH copies AS (
             INSERT INTO files (id, shelf_of, section_id, uploader_id, name, size, uploaded)
             SELECT gen_random_uuid(), shelf_of, section_id, uploader_id, name, size, true
             FROM files, generate_series(1, 20) RETURNING id)
         UPDATE shelf_versions SET file_ids = file_ids || ARRAY(SELECT id FROM copies)";
    sqlx::query(many).execute(&db).await.unwrap();
    let waves = gifs::add(&s.ann, &s.id, "waves").await;
    gifs::choose(&s.ann, &s.channel, &waves).await.ok(201);
    let waiting = s.file("unsent.txt").await;

    // Its contents and words are not for changing, and it can't be cancelled or sent.
    assert_eq!(s.ann.upload(&file, b"other".to_vec()).await, 404);
    s.ann.delete(&format!("/files/{file}")).await.ok(404);
    for file in [&file, &waiting] {
        s.ann.put(&format!("/files/{file}/words"), json!({ "words": "x" })).await.ok(404);
        s.ann.post_message(&s.channel, json!({ "file_ids": [file] })).await.ok(400);
    }

    // The clean-up takes only what was never saved.
    sqlx::query("UPDATE files SET created_at = now() - interval '2 days'")
        .execute(&db)
        .await
        .unwrap();
    null9_server::events::clean_up_once(&db).await.unwrap();
    assert_eq!(status(&s.bob, &format!("/files/{file}")).await, 200);
    assert_eq!(status(&s.ann, &format!("/files/{waiting}")).await, 404);
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM files").fetch_one(&db).await.unwrap();
    assert_eq!(left, 21);
}
