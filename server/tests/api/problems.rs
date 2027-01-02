//! What people tell the host about faults in Null9.

use std::time::Duration;

use base64::{Engine, prelude::BASE64_STANDARD};
use null9_server::events::clean_up_once;
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;
use tokio::time;
use uuid::Uuid;

use crate::{
    common::{Client, PASSWORD, TestServer, text},
    direct,
    server_log::Log,
};

/// A picture as the app makes it, with these bytes as its contents.
fn picture(contents: &[u8]) -> Vec<u8> {
    picture_with(&[(b"IDAT", contents)])
}

fn picture_with(parts: &[(&[u8; 4], &[u8])]) -> Vec<u8> {
    let header = [0, 0, 7, 128, 0, 0, 4, 56, 8, 2, 0, 0, 0];
    let mut file = b"\x89PNG\r\n\x1a\n".to_vec();
    for (kind, data) in [&[(b"IHDR", &header[..])], parts, &[(b"IEND", b"")]].concat() {
        file.extend((data.len() as u32).to_be_bytes());
        file.extend(kind);
        file.extend(data);
        file.extend([0; 4]);
    }
    file
}

pub fn problem(words: &str) -> Value {
    json!({
        "nonce": Uuid::new_v4(), "from_me": true, "did": "I shared my screen", "happened": words,
        "version": "0.5.0-test.12", "system": "Windows 11", "log": null, "pictures": [], "results": [],
    })
}

fn with(mut problem: Value, field: &str, value: Value) -> Value {
    problem[field] = value;
    problem
}

/// Sends one and returns its id.
async fn tell(person: &Client, problem: Value) -> String {
    text(&person.post("/problems", problem).await.ok(201)["id"])
}

async fn load(person: &Client, path: &str) -> (u16, Vec<u8>) {
    let response = person.raw(Method::GET, path).send().await.unwrap();
    (response.status().as_u16(), response.bytes().await.unwrap().to_vec())
}

async fn count(db: &PgPool) -> (i64, i64) {
    let query = "SELECT (SELECT count(*) FROM problems), (SELECT count(*) FROM problem_pictures)";
    sqlx::query_as(query).fetch_one(db).await.unwrap()
}

#[sqlx::test]
async fn the_host_reads_exactly_what_was_sent(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;

    let log = "12:00 started\r\n\n  12:01\tshare failed  \n";
    let pictures = [picture(b"one"), picture(b"two")];
    let sent = with(problem("It stayed black.\nFor everyone."), "log", json!(log));
    let sent = with(sent, "pictures", pictures.iter().map(|p| BASE64_STANDARD.encode(p)).collect());
    let problem = tell(&bob, sent).await;

    let list = ann.get("/problems").await.ok(200);
    assert_eq!(list["is_on"], true);
    let listed = &list["problems"][0];
    assert_eq!(listed["id"], json!(problem));
    assert_eq!(listed["did"], "I shared my screen");
    assert_eq!(listed["happened"], "It stayed black.\nFor everyone.");
    assert_eq!(listed["version"], "0.5.0-test.12");
    assert_eq!(listed["system"], "Windows 11");
    assert_eq!(listed["log_bytes"], log.len());
    assert!(listed.get("log").is_none(), "the list would get too long");
    let sender = json!({ "id": bob.id, "username": "bob", "display_name": "bob" });
    assert_eq!(listed["sender"], sender);

    let shown = ann.get(&format!("/problems/{problem}")).await.ok(200);
    assert_eq!(shown["log"], log);
    for (at, picture) in pictures.iter().enumerate() {
        assert_eq!(shown["picture_bytes"][at], picture.len());
        let path = format!("/problems/{problem}/pictures/{at}");
        assert_eq!(load(&ann, &path).await, (200, picture.clone()));
    }
    ann.get(&format!("/problems/{problem}/pictures/2")).await.ok(404);
}

#[sqlx::test]
async fn only_people_who_can_host_read_them(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let moderator = server.join(&ann, &id, "mod").await;
    ann.give_role(&id, &moderator, json!(["handle_reports", "manage_messages"])).await;
    let administrator = server.join(&ann, &id, "administrator").await;
    ann.give_role(&id, &administrator, json!(["administrator"])).await;
    let owner = server.join(&ann, &id, "owner").await;
    ann.give_server(&id, &owner.id).await.ok(204);

    let image = BASE64_STANDARD.encode(picture(b"x"));
    let problem = tell(&bob, with(problem("It broke"), "pictures", json!([image]))).await;
    let one = format!("/problems/{problem}");
    let image = format!("{one}/pictures/0");
    for person in [&moderator, &administrator, &owner] {
        person.get("/problems").await.ok(403);
        person.put("/problems/settings", json!({ "is_on": false })).await.ok(403);
        // The same as for one that doesn't exist.
        for path in [&one, &image] {
            person.get(path).await.ok(404);
        }
        person.delete(&one).await.ok(404);
    }
    let stranger = server.anyone();
    for path in ["/problems", "/me/problems", &one, &image] {
        stranger.get(path).await.ok(401);
    }
    stranger.post("/problems", self::problem("x")).await.ok(401);
    stranger.put("/problems/settings", json!({ "is_on": false })).await.ok(401);
    stranger.delete(&one).await.ok(401);

    // Whoever may not host any more may not read any more either.
    ann.get(&one).await.ok(200);
    sqlx::query("UPDATE users SET is_admin = false").execute(&server.db).await.unwrap();
    ann.get("/problems").await.ok(403);
    ann.get(&one).await.ok(404);
}

#[sqlx::test]
async fn the_host_sees_who_it_was_only_if_they_said_so(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let problem = tell(&bob, with(problem("It broke"), "from_me", json!(false))).await;

    let list = ann.get("/problems").await.ok(200);
    let shown = ann.get(&format!("/problems/{problem}")).await.ok(200);
    for (all, one) in [(&list, &list["problems"][0]), (&shown, &shown)] {
        assert_eq!(one["sender"], Value::Null);
        let all = all.to_string();
        assert!(!all.contains(&bob.id) && !all.contains("bob"), "{all}");
    }

    // It has to be said either way, so that a mistake in an app gives nobody away.
    let mut silent = self::problem("x");
    silent.as_object_mut().unwrap().remove("from_me");
    bob.post("/problems", silent).await.ok(400);
}

#[sqlx::test]
async fn whoever_sent_one_can_look_at_it_and_take_it_back(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let image = BASE64_STANDARD.encode(picture(b"x"));
    let theirs = with(problem("It broke"), "pictures", json!([image]));
    let problem = tell(&bob, with(theirs, "from_me", json!(false))).await;
    let other = tell(&cat, self::problem("Mine too")).await;

    let own = bob.get("/me/problems").await.ok(200);
    assert_eq!(own["is_on"], true);
    assert_eq!(own["problems"].as_array().unwrap().len(), 1);
    assert_eq!(own["problems"][0]["id"], json!(problem));
    let one = format!("/problems/{problem}");
    assert_eq!(bob.get(&one).await.ok(200)["happened"], "It broke");
    cat.get(&one).await.ok(404);
    cat.delete(&one).await.ok(404);

    bob.delete(&one).await.ok(204);
    ann.get(&one).await.ok(404);
    assert_eq!(count(&db).await, (1, 0));
    // The host can delete one as well.
    ann.delete(&format!("/problems/{other}")).await.ok(204);
    assert_eq!(count(&db).await, (0, 0));
    bob.delete(&one).await.ok(404);
}

#[sqlx::test]
async fn one_goes_after_90_days_and_with_the_account(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let image = json!([BASE64_STANDARD.encode(picture(b"x"))]);
    let old = tell(&bob, with(problem("old"), "pictures", image.clone())).await;
    let newer = tell(&bob, with(problem("newer"), "pictures", image)).await;
    for (id, days) in [(&old, 91), (&newer, 89)] {
        let query = "UPDATE problems SET created_at = now() - make_interval(days => $2)
             WHERE id = $1";
        let query = sqlx::query(query).bind(id.parse::<Uuid>().unwrap()).bind(days);
        query.execute(&db).await.unwrap();
    }
    clean_up_once(&db).await.unwrap();
    assert_eq!(count(&db).await, (1, 1));
    ann.get(&format!("/problems/{newer}")).await.ok(200);

    // At once, and not only when everything else of theirs is erased. What others sent stays.
    tell(&cat, problem("x")).await;
    bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    assert_eq!(count(&db).await, (1, 0));
}

#[sqlx::test]
async fn ten_a_day_for_each_person(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    // What was refused doesn't count.
    bob.post("/problems", problem("")).await.ok(201);
    for _ in 0..3 {
        bob.post("/problems", with(problem("x"), "version", json!("x".repeat(51)))).await.ok(400);
    }
    let mut last = String::new();
    for _ in 1..10 {
        last = tell(&bob, problem("x")).await;
    }
    bob.post("/problems", problem("x")).await.ok(409);
    // Taking one back is no way around it.
    bob.delete(&format!("/problems/{last}")).await.ok(204);
    bob.post("/problems", problem("x")).await.ok(409);
    ann.post("/problems", problem("x")).await.ok(201);

    // Nor is a restart of the server.
    tell_directly(&db, &bob).await;
    let again = TestServer::start(db.clone()).await;
    bob.on(&again).post("/problems", problem("x")).await.ok(409);
    sqlx::query("UPDATE problems SET created_at = now() - interval '25 hours'")
        .execute(&db)
        .await
        .unwrap();
    bob.on(&again).post("/problems", problem("x")).await.ok(201);
}

/// Puts back the one that was taken back.
async fn tell_directly(db: &PgPool, person: &Client) {
    sqlx::query(
        "INSERT INTO problems (id, sender_id, nonce, is_named, did, happened, version, system, size)
         VALUES ($1, $2, $1, true, '', 'x', '', '', 1)",
    )
    .bind(Uuid::now_v7())
    .bind(person.id.parse::<Uuid>().unwrap())
    .execute(db)
    .await
    .unwrap();
}

#[sqlx::test]
async fn sending_again_after_a_lost_answer_makes_no_second_one(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let sent = problem("It broke");
    let first = bob.post("/problems", sent.clone()).await.ok(201);
    for _ in 0..10 {
        assert_eq!(bob.post("/problems", sent.clone()).await.ok(200), first);
    }
    assert_eq!(count(&db).await, (1, 0));
    // Someone else with the same number learns nothing of it.
    assert_ne!(ann.post("/problems", sent).await.ok(201)["id"], first["id"]);
}

#[sqlx::test]
async fn the_host_can_turn_it_off(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let problem = tell(&bob, problem("It broke")).await;

    ann.put("/problems/settings", json!({ "is_on": false })).await.ok(204);
    bob.post("/problems", self::problem("x")).await.ok(403);
    assert_eq!(bob.get("/me/problems").await.ok(200)["is_on"], false);
    let list = ann.get("/problems").await.ok(200);
    assert_eq!((&list["is_on"], list["problems"].as_array().unwrap().len()), (&json!(false), 1));
    bob.delete(&format!("/problems/{problem}")).await.ok(204);

    ann.put("/problems/settings", json!({ "is_on": true })).await.ok(204);
    tell(&bob, self::problem("x")).await;
}

#[sqlx::test]
async fn what_does_not_fit_is_refused(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let encoded = |file: Vec<u8>| BASE64_STANDARD.encode(file);
    let good = encoded(picture(b"x"));
    // Where a camera writes the place, and words that someone could hide.
    let place = encoded(picture_with(&[(b"eXIf", b"52.5 N"), (b"IDAT", b"x")]));
    let words = encoded(picture_with(&[(b"IDAT", b"x"), (b"tEXt", b"Author")]));
    let more = encoded([picture(b"x"), b"more".to_vec()].concat());
    let nothing = with(problem(" \n"), "did", json!(""));
    for bad in [
        nothing,
        with(problem("x"), "did", json!("x".repeat(4_001))),
        with(problem("x"), "happened", json!("a\u{202E}b")),
        with(problem("x"), "system", json!("a\nb")),
        with(problem("x"), "system", json!("x".repeat(101))),
        with(problem("x"), "log", json!("a\0b")),
        with(problem("x"), "log", json!("x".repeat(1_500_001))),
        with(problem("x"), "pictures", json!([good, good, good, good])),
        with(problem("x"), "pictures", json!([place])),
        with(problem("x"), "pictures", json!([words])),
        with(problem("x"), "pictures", json!([more])),
        with(problem("x"), "pictures", json!([encoded(b"\xFF\xD8\xFF".to_vec())])),
        with(problem("x"), "pictures", json!(["?"])),
        with(problem("x"), "address", json!("192.0.2.1")),
    ] {
        ann.post("/problems", bad).await.ok(400);
    }
    assert_eq!(count(&db).await, (0, 0));
}

#[sqlx::test]
async fn ten_megabytes_for_each(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let of = |size: usize| json!([BASE64_STANDARD.encode(picture(&vec![7; size]))]);
    tell(&ann, with(problem("x"), "pictures", of(9_900_000))).await;
    ann.post("/problems", with(problem("x"), "pictures", of(10_000_000))).await.ok(400);
    // So large that it isn't even read.
    ann.post("/problems", with(problem("x"), "pictures", of(20_000_000))).await.ok(400);

    // One person can keep 50 MB, and all of them together 500 MB.
    let fill = "UPDATE problems SET size = $1";
    sqlx::query(fill).bind(50_000_000_i64).execute(&db).await.unwrap();
    ann.post("/problems", problem("x")).await.ok(409);
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    tell(&bob, problem("x")).await;
    sqlx::query(fill).bind(500_000_000_i64).execute(&db).await.unwrap();
    let cat = server.join(&ann, &id, "cat").await;
    cat.post("/problems", problem("x")).await.ok(409);
}

#[sqlx::test]
async fn the_list_comes_in_pages(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    for _ in 0..60 {
        tell_directly(&db, &bob).await;
    }
    let mut seen = Vec::new();
    let mut path = "/problems".to_owned();
    for length in [50, 10, 0] {
        let page = ann.get(&path).await.ok(200);
        let page = page["problems"].as_array().unwrap();
        assert_eq!(page.len(), length);
        seen.extend(page.iter().map(|problem| text(&problem["id"])));
        path = format!("/problems?before={}", seen.last().unwrap());
    }
    // The newest first, and none twice.
    assert!(seen.is_sorted_by(|a, b| a > b));
}

#[sqlx::test]
async fn results_of_what_someone_tried_are_one_report(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let results = json!([
        { "name": "Pin a message", "result": "works", "words": "" },
        { "name": "Close a group of channels", "result": "fails", "words": "It is open again." },
        { "name": "Night voice", "result": "not_tried", "words": "" },
    ]);
    // They need no other words.
    let sent = with(with(problem(""), "did", json!("")), "results", results.clone());
    tell(&ann, sent).await;
    let list = ann.get("/problems").await.ok(200);
    assert_eq!(list["problems"][0]["results"], results);

    let one = |field: &str, value: Value| {
        with(json!({ "name": "x", "result": "works", "words": "" }), field, value)
    };
    for bad in [
        json!([one("name", json!(""))]),
        json!([one("name", json!("x".repeat(101)))]),
        json!([one("words", json!("x".repeat(1_001)))]),
        json!([one("result", json!("maybe"))]),
        json!([one("more", json!("x"))]),
        json!(vec![one("name", json!("x")); 21]),
    ] {
        ann.post("/problems", with(problem("x"), "results", bad)).await.ok(400);
    }
}

#[sqlx::test]
async fn the_host_hears_of_new_ones_and_marks_them_as_opened(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;
    let mut others = bob.live(json!({})).await;
    others.next_of("ready").await;

    let first = tell(&bob, problem("one")).await;
    let latest = json!({ "id": first, "sender": "bob" });
    let told = json!({ "type": "problems", "new": 1, "latest": latest });
    assert_eq!(live.next_of("problems").await, told);
    let second = tell(&bob, with(problem("two"), "from_me", json!(false))).await;
    let latest = json!({ "id": second, "sender": null });
    let told = json!({ "type": "problems", "new": 2, "latest": latest });
    assert_eq!(live.next_of("problems").await, told);
    // A device that comes later hears of them too.
    let mut later = ann.live(json!({})).await;
    later.next_of("ready").await;
    assert_eq!(later.next_of("problems").await, told);

    let opened = format!("/problems/{second}/opened");
    bob.put(&opened, Value::Null).await.ok(403);
    ann.put(&opened, Value::Null).await.ok(204);
    assert_eq!(live.next_of("problems").await["new"], 1);
    ann.put(&format!("/problems/{}/opened", Uuid::new_v4()), Value::Null).await.ok(404);
    let list = ann.get("/problems").await.ok(200);
    assert_eq!((&list["new"], &list["problems"][0]["is_new"]), (&json!(1), &json!(false)));
    let list = ann.get("/problems?new=true").await.ok(200);
    assert_eq!(list["problems"].as_array().unwrap().len(), 1);
    assert_eq!(list["problems"][0]["id"], json!(first));

    // Whoever sent it isn't told whether the host looked at it.
    let own = bob.get("/me/problems").await.ok(200);
    assert_eq!((own.get("new"), own["problems"][0].get("is_new")), (None, None));
    assert_eq!(bob.get(&format!("/problems/{second}")).await.ok(200).get("is_new"), None);

    bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    // That bob left the server can come before it or after it.
    assert_eq!(
        direct::next_of(&mut live, "problems").await,
        json!({ "type": "problems", "new": 0, "latest": null })
    );
    // Nobody else hears of any.
    while let Ok(told) = time::timeout(Duration::from_millis(300), others.next()).await {
        assert_ne!(told["type"], "problems");
        if told.is_number() {
            break;
        }
    }
}

#[sqlx::test]
async fn nothing_of_it_gets_into_the_log_of_the_server(db: PgPool) {
    let log = Log::start();
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let image = BASE64_STANDARD.encode(picture(b"a private picture"));
    let sent = with(problem("a private word"), "did", json!("a private deed"));
    let sent = with(sent, "log", json!("a private log"));
    let sent = with(sent, "pictures", json!([image]));
    // One that is taken, one that is refused, and one that the database can't store.
    let problem = tell(&bob, sent.clone()).await;
    bob.post("/problems", with(sent.clone(), "version", json!(7))).await.ok(400);
    ann.get(&format!("/problems/{problem}")).await.ok(200);
    sqlx::query("DROP TABLE problem_pictures CASCADE").execute(&server.db).await.unwrap();
    bob.post("/problems", with(sent, "nonce", json!(Uuid::new_v4()))).await.ok(500);

    log.line(&["request failed"]).await;
    let text = log.text();
    for private in ["a private", &image, &BASE64_STANDARD.encode("a private"), &bob.id, &problem] {
        assert!(!text.contains(private), "{private} is in the log");
    }
}
