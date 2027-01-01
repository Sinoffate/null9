//! Reports: who may know about one, what they get to see, and what can be done with it.

use std::time::Duration;

use null9_server::{
    App,
    config::{Config, FileConfig},
    deletion,
    health::Machine,
    reports::host::{self, Action},
};
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;
use time::{OffsetDateTime, format_description::well_known::Rfc3339};
use tokio::io::AsyncReadExt;
use uuid::Uuid;

use crate::{
    common::{Client, Live, PASSWORD, TestServer, text},
    emoji,
    files::{on_disk, wait_until_empty},
    free_times, gifs,
};

/// Ann owns the server. Mia and Mo may handle reports, and Mia ranks above Mo. Bob, Cy and Dan are
/// ordinary members.
struct Scene {
    server: TestServer,
    ann: Client,
    mia: Client,
    mo: Client,
    bob: Client,
    cy: Client,
    dan: Client,
    id: String,
    channel: String,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let mo = server.join(&ann, &id, "mo").await;
        let mia = server.join(&ann, &id, "mia").await;
        let bob = server.join(&ann, &id, "bob").await;
        let cy = server.join(&ann, &id, "cy").await;
        let dan = server.join(&ann, &id, "dan").await;
        let may = json!(["handle_reports", "manage_messages", "view_log"]);
        let low = ann.give_role(&id, &mo, may.clone()).await;
        let high = ann.give_role(&id, &mia, may).await;
        let details = ann.get(&format!("/servers/{id}")).await.ok(200);
        let position = |role: &str| {
            let mut roles = details["roles"].as_array().unwrap().iter();
            roles.find(|r| r["id"] == role).unwrap()["position"].as_i64().unwrap()
        };
        if position(&low) > position(&high) {
            let body = json!({ "position": position(&low) });
            ann.patch(&format!("/servers/{id}/roles/{high}"), body).await.ok(200);
        }
        Self { server, ann, mia, mo, bob, cy, dan, id, channel }
    }

    fn path(&self, rest: &str) -> String {
        format!("/servers/{}/reports{rest}", self.id)
    }

    /// Returns its code.
    async fn report(&self, by: &Client, body: Value) -> String {
        text(&by.post(&self.path(""), body).await.ok(201)["code"])
    }

    async fn message(&self, by: &Client, words: &str) -> String {
        text(&by.say(&self.channel, words).await["id"])
    }

    /// A message with one file.
    async fn picture(&self, by: &Client, content: &[u8]) -> (String, String) {
        let file = by.announce(&self.channel, "beach.png", content.len()).await;
        assert_eq!(by.upload(&file, content.to_vec()).await, 204);
        let body = json!({ "body": "look", "file_ids": [file] });
        let sent = by.post_message(&self.channel, body).await.ok(201);
        (text(&sent["id"]), file)
    }

    async fn list(&self, who: &Client) -> Vec<Value> {
        let page = who.get(&self.path("")).await.ok(200);
        page["reports"].as_array().unwrap().clone()
    }

    async fn codes(&self, who: &Client) -> Vec<String> {
        self.list(who).await.iter().map(|r| text(&r["code"])).collect()
    }

    async fn state(&self, who: &Client, code: &str) -> String {
        let all = who.get(&self.path("/sent")).await.ok(200);
        let mut all = all.as_array().unwrap().iter();
        text(&all.find(|r| r["code"] == code).unwrap()["state"])
    }

    /// The server as the commands on the machine see it.
    fn on_the_machine(&self) -> App {
        let config = Config {
            listen: self.server.address,
            trusted_proxies: vec![],
            calls: None,
            files: Some(FileConfig {
                dir: self.server.files.clone(),
                max_file_bytes: 1,
                max_total_bytes: 1,
                max_person_bytes: 1,
            }),
            max_emoji_bytes: 0,
            max_gif_bytes: 0,
            about: Default::default(),
            setup_code: None,
            two_factor_key: None,
            own_login: None,
            update_dir: None,
            games_dir: None,
            domain: None,
            guests: true,
            machine: Machine::real(None, None, None, None),
            spare: None,
            time_zone: "UTC".into(),
            ai: None,
            steam: None,
        };
        App::new(self.server.db.clone(), config)
    }
}

async fn connect(person: &Client) -> Live {
    let mut live = person.live(json!({})).await;
    live.next_of("ready").await;
    live
}

#[sqlx::test]
async fn moderators_see_what_was_reported_but_never_by_whom(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.message(&s.dan, "I post your address").await;
    let body = json!({ "message_id": message, "reason": "threats", "words": "Second time." });
    let sent = s.bob.post(&s.path(""), body).await.ok(201);
    assert_eq!((&sent["state"], &sent["kind"]), (&json!("sent"), &json!("message")));
    let code = text(&sent["code"]);
    assert_eq!(code.len(), 4);

    // The copy stays as it was, whatever the author does next.
    s.dan.patch(&format!("/messages/{message}"), json!({ "body": "hi" })).await.ok(200);
    let report = &s.list(&s.mo).await[0];
    assert_eq!(report["body"], "I post your address");
    assert_eq!((&report["user_id"], &report["code"]), (&json!(s.dan.id), &json!(code)));
    assert_eq!(report["reasons"], json!(["threats"]));
    assert_eq!(report["words"], json!(["Second time."]));
    assert_eq!((&report["is_there"], &report["is_hidden"]), (&json!(true), &json!(false)));
    s.dan.delete(&format!("/messages/{message}")).await.ok(204);
    let page = s.mo.get(&s.path("")).await.ok(200);
    assert_eq!(page["reports"][0]["body"], "I post your address");
    assert_eq!((&page["reports"][0]["is_there"], &page["new"]), (&json!(false), &json!(1)));
    // Not even as an id.
    for who in [&s.ann, &s.mia, &s.mo] {
        let page = who.get(&s.path("")).await.ok(200).to_string();
        assert!(!page.contains(&s.bob.id) && !page.contains("\"bob\""), "{page}");
    }

    for who in [&s.bob, &s.dan] {
        who.get(&s.path("")).await.ok(403);
        who.put(&s.path(&format!("/{code}/taken")), json!({})).await.ok(403);
    }
    let eve = s.server.admin("eve").await;
    eve.get(&s.path("")).await.ok(404);
    eve.post(&s.path(""), json!({ "user_id": s.dan.id, "reason": "spam" })).await.ok(404);
}

#[sqlx::test]
async fn a_report_about_a_moderator_goes_only_to_those_above(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let about = |who: &Client| json!({ "user_id": who.id, "reason": "harassment" });
    let mut news = [connect(&s.mo).await, connect(&s.mia).await, connect(&s.ann).await];
    let on_dan = s.report(&s.bob, about(&s.dan)).await;
    let on_mo = s.report(&s.bob, about(&s.mo)).await;
    let on_mia = s.report(&s.bob, about(&s.mia)).await;
    let on_ann = s.report(&s.bob, about(&s.ann)).await;

    assert_eq!(s.codes(&s.mo).await, std::slice::from_ref(&on_dan));
    assert_eq!(s.codes(&s.mia).await, [on_mo.clone(), on_dan.clone()]);
    assert_eq!(s.codes(&s.ann).await, [on_mia.clone(), on_mo.clone(), on_dan.clone()]);
    assert_eq!(s.mo.get(&s.path("")).await.ok(200)["new"], 1);
    // The next thing that each of them hears is a message, after what they may know about.
    s.message(&s.dan, "hi").await;
    for (live, expected) in news.iter_mut().zip([1, 2, 3]) {
        for _ in 0..expected {
            let changed = json!({ "type": "reports_changed", "server_id": s.id, "is_new": true });
            assert_eq!(live.next().await, changed);
        }
        live.next_of("message_created").await;
    }

    // Knowing the code does not help, and the answer is the same as for one that isn't there.
    for code in [on_mo.as_str(), &on_mia, &on_ann, "0000"] {
        let one = |what: &str| s.path(&format!("/{code}/{what}"));
        for path in [one("taken"), one("hidden")] {
            s.mo.put(&path, json!({})).await.ok(404);
            s.mo.delete(&path).await.ok(404);
        }
        s.mo.post(&one("close"), json!({ "outcome": "acted" })).await.ok(404);
        s.mo.post(&one("pass-on"), json!({ "reason": "harm_to_child" })).await.ok(404);
        s.mo.post(&one("reopen"), json!({})).await.ok(404);
        assert_eq!(
            s.mo.get(&s.path(&format!("?before={code}"))).await.ok(200)["reports"],
            json!([])
        );
    }
    // Nobody here ranks above the owner.
    assert!(host::list(&db).await.unwrap().contains(&on_ann));

    // Who will read it is said beforehand.
    for (who, readers) in
        [(&s.dan, "moderators"), (&s.mo, "above"), (&s.mia, "above"), (&s.ann, "host")]
    {
        let answer = s.bob.get(&s.path(&format!("/readers?user_id={}", who.id))).await.ok(200);
        assert_eq!(answer["readers"], readers);
    }

    // Someone who leaves is not judged by those they ranked above.
    s.mia.delete(&format!("/servers/{}/members/{}", s.id, s.mia.id)).await.ok(204);
    assert_eq!(s.codes(&s.mo).await, [on_dan]);
    // Someone who becomes the owner can't read the one about them, and it isn't lost.
    s.ann.give_server(&s.id, &s.mo.id).await.ok(204);
    assert!(!s.codes(&s.mo).await.contains(&on_mo));
    assert!(host::list(&db).await.unwrap().contains(&on_mo));
}

#[sqlx::test]
async fn the_two_most_serious_reasons_reach_only_the_host(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let (message, file) = s.picture(&s.dan, b"a picture").await;
    let mut news = connect(&s.ann).await;
    let serious =
        |reason: &str| json!({ "file_id": file, "reason": reason, "words": "Look at this" });
    let code = &s.report(&s.bob, serious("harm_to_child")).await;
    // The same thing from someone else is the same report.
    assert_eq!(&s.report(&s.cy, serious("intimate_image")).await, code);
    for who in [&s.ann, &s.mia, &s.mo] {
        assert!(s.list(who).await.is_empty());
        assert_eq!(who.get(&s.path("")).await.ok(200)["new"], 0);
        who.post(&s.path(&format!("/{code}/close")), json!({ "outcome": "acted" })).await.ok(404);
    }
    s.message(&s.dan, "hi").await;
    news.next_of("message_created").await;
    // An ordinary report about the same message doesn't touch the other one or say that it is
    // there.
    let ordinary = s.report(&s.cy, json!({ "message_id": message, "reason": "spam" })).await;
    assert_ne!(&ordinary, code);
    assert_eq!(s.list(&s.mo).await[0]["words"], json!([]));

    let app = s.on_the_machine();
    let listed = host::list(&db).await.unwrap();
    assert!(listed.contains(code) && listed.contains("harm_to_child"), "{listed}");
    assert!(!listed.contains(&ordinary) && !listed.contains("dan"), "{listed}");
    let shown = host::read(&db, &code.to_lowercase()).await.unwrap();
    for part in ["dan", "bob", "cy", "Look at this", "beach.png", "everyone in the channel"] {
        assert!(shown.contains(part), "{part}: {shown}");
    }
    assert!(host::read(&db, &ordinary).await.is_err());

    // Everyone loses it, and so does its author. A moderator can't bring it back.
    s.mo.put(&s.path(&format!("/{ordinary}/hidden")), json!({})).await.ok(204);
    host::act(&app, code, Action::Hide).await.unwrap();
    let report = &s.list(&s.mo).await[0];
    assert_eq!((&report["is_hidden"], &report["is_there"]), (&json!(false), &json!(false)));
    s.mo.delete(&s.path(&format!("/{ordinary}/hidden"))).await.ok(204);
    s.dan.get(&format!("/files/{file}")).await.ok(404);
    assert_eq!(s.dan.get(&format!("/messages/{message}")).await.ok(200)["body"], "");

    let mut content = Vec::new();
    let mut copy = host::open_file(&app, code, 1).await.unwrap();
    copy.read_to_end(&mut content).await.unwrap();
    assert_eq!(content, b"a picture");
    for number in [0, 2, -1] {
        assert!(host::open_file(&app, code, number).await.is_err());
    }
    // Each time that someone looked is noted.
    let shown = host::read(&db, code).await.unwrap();
    assert_eq!(shown.matches(", read\n").count(), 2, "{shown}");
    assert!(shown.contains("opened file 1") && shown.contains("now hidden"), "{shown}");

    let mut bobs = connect(&s.bob).await;
    host::act(&app, code, Action::Close).await.unwrap();
    assert_eq!(bobs.next().await, json!({ "type": "report_handled", "server_id": s.id }));
    assert_eq!(s.state(&s.bob, code).await, "done");
    assert!(host::act(&app, code, Action::Keep(100_000)).await.is_err());
}

#[sqlx::test]
async fn a_report_to_the_host_outlives_what_it_is_about(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let (first, _) = s.picture(&s.dan, b"first").await;
    let (second, file) = s.picture(&s.dan, b"second").await;
    let serious = |id: &str| json!({ "message_id": id, "reason": "harm_to_child" });
    let kept = s.report(&s.bob, serious(&first)).await;
    let also_kept = s.report(&s.bob, serious(&second)).await;
    s.report(&s.bob, json!({ "message_id": second, "reason": "spam" })).await;
    s.dan.delete(&format!("/messages/{first}")).await.ok(204);
    s.dan.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    let kept_folder = s.server.files.join("kept");
    for _ in 0..200 {
        if on_disk(&kept_folder).len() == 2 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert_eq!(on_disk(&s.server.files).len(), 2);
    assert_eq!(on_disk(&kept_folder).len(), 2, "apart from the other files");
    // What moderators had is gone, with who it was about.
    let ordinary = &s.list(&s.mo).await[0];
    assert_eq!((&ordinary["body"], &ordinary["user_id"]), (&json!(""), &Value::Null));
    assert_eq!(ordinary["files"], json!([]));

    // Deleting the server doesn't help its owner either.
    s.ann.delete_server(&s.id).await.ok(204);
    let app = s.on_the_machine();
    for (code, content) in [(&kept, "first"), (&also_kept, "second")] {
        let shown = host::read(&db, code).await.unwrap();
        assert!(shown.contains("dan (deleted their account)"), "{shown}");
        let mut copy = String::new();
        let mut opened = host::open_file(&app, code, 1).await.unwrap();
        opened.read_to_string(&mut copy).await.unwrap();
        assert_eq!(copy, content);
    }
    s.bob.get(&format!("/files/{file}")).await.ok(404);
    host::act(&app, &kept, Action::Close).await.unwrap();

    // Until its end date, and then nothing is left.
    host::act(&app, &kept, Action::Keep(0)).await.unwrap();
    host::act(&app, &also_kept, Action::Keep(30)).await.unwrap();
    null9_server::events::clean_up_once(&db).await.unwrap();
    assert!(host::read(&db, &kept).await.is_err());
    host::act(&app, &also_kept, Action::Keep(0)).await.unwrap();
    null9_server::events::clean_up_once(&db).await.unwrap();
    // Anything that wakes the removal of files.
    let (_, channel) = s.ann.create_server().await;
    let gone = text(&s.ann.say(&channel, "x").await["id"]);
    s.ann.delete(&format!("/messages/{gone}")).await.ok(204);
    wait_until_empty(&s.server.files).await;
}

/// Clearing files must not take the copy of a report, and nobody learns from it that there is one.
#[sqlx::test]
async fn a_report_keeps_a_file_that_was_cleared(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let (message, file) = s.picture(&s.dan, b"evidence").await;
    let (late, _) = s.picture(&s.dan, b"too late").await;
    let clearings = format!("/servers/{}/space/clearings", s.id);
    let files = async |who: &Client, id: &str| {
        who.get(&format!("/messages/{id}")).await.ok(200)["files"].clone()
    };
    let late_file = text(&files(&s.dan, &late).await[0]["id"]);
    let code = s.report(&s.bob, json!({ "message_id": message, "reason": "harm_to_child" })).await;
    let ordinary = s.report(&s.bob, json!({ "message_id": message, "reason": "spam" })).await;
    let ids = json!({ "file_ids": [file, late_file] });
    s.mia.post(&clearings, ids).await.ok(200);
    let hide = format!("/{ordinary}/hidden");
    // Hidden during that week, and shown again after it.
    s.mia.put(&s.path(&hide), json!({})).await.ok(204);
    s.mia.delete(&s.path(&hide)).await.ok(204);
    assert_eq!(files(&s.dan, &message).await[0]["cleared"], true);

    let up_to = s.ann.get("/space").await.ok(200)["cleared"]["up_to"].clone();
    s.ann.post("/space/free", json!({ "up_to": up_to })).await.ok(200);
    let kept = s.server.files.join("kept");
    for _ in 0..100 {
        if on_disk(&s.server.files).len() == 1 && on_disk(&kept).len() == 1 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert_eq!(on_disk(&kept), std::slice::from_ref(&file));
    assert_eq!(on_disk(&s.server.files).len(), 1);
    // Moderators see no more of it. Only the host's total counts it, 8 bytes.
    let space = s.mia.get(&format!("/servers/{}/space", s.id)).await.ok(200);
    assert_eq!((&space["files"], &space["cleared"]), (&json!(0), &json!([])));
    let machine = s.ann.get("/space").await.ok(200);
    assert_eq!((&machine["size"], &machine["servers"]), (&json!(8), &json!([])));

    // Hiding and showing the message brings back that the file was cleared, not the file.
    s.mia.put(&s.path(&hide), json!({})).await.ok(204);
    assert_eq!(files(&s.dan, &message).await, json!([]));
    s.mia.delete(&s.path(&hide)).await.ok(204);
    assert_eq!(files(&s.dan, &message).await[0]["cleared"], true);
    s.dan.get(&format!("/files/{file}")).await.ok(410);
    assert_eq!(on_disk(&kept), std::slice::from_ref(&file));

    // What is gone can't be kept by a report that comes later.
    let late = s.report(&s.bob, json!({ "message_id": late, "reason": "harm_to_child" })).await;
    let shown = host::read(&db, &late).await.unwrap();
    assert!(shown.contains("not kept: it had been cleared"), "{shown}");

    let app = s.on_the_machine();
    let mut copy = String::new();
    host::open_file(&app, &code, 1).await.unwrap().read_to_string(&mut copy).await.unwrap();
    assert_eq!(copy, "evidence");

    // The message is still there, but the copy goes with the last report.
    let close = json!({ "outcome": "no_rule_broken" });
    s.mia.post(&s.path(&format!("/{ordinary}/close")), close).await.ok(204);
    sqlx::query("UPDATE reports SET closed_at = now() - interval '91 days' WHERE NOT for_host")
        .execute(&db)
        .await
        .unwrap();
    host::act(&app, &code, Action::Keep(0)).await.unwrap();
    null9_server::events::clean_up_once(&db).await.unwrap();
    let gone = text(&s.ann.say(&s.channel, "x").await["id"]);
    s.ann.delete(&format!("/messages/{gone}")).await.ok(204);
    wait_until_empty(&s.server.files).await;
}

#[sqlx::test]
async fn hiding_looks_like_deleting_and_can_be_taken_back(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let (message, file) = s.picture(&s.dan, b"a picture").await;
    let reply = json!({ "body": "wow", "thread_root_id": message });
    s.cy.post_message(&s.channel, reply).await.ok(201);
    let code = s.report(&s.bob, json!({ "file_id": file, "reason": "harassment" })).await;
    let edited = format!("edited for <@{}>", s.cy.id);
    s.dan.patch(&format!("/messages/{message}"), json!({ "body": edited })).await.ok(200);
    let hidden = s.path(&format!("/{code}/hidden"));
    let search = format!("/servers/{}/search", s.id);
    let found = async || {
        let page = s.bob.post(&search, json!({ "query": "edited" })).await.ok(200);
        page["messages"].as_array().unwrap().len()
    };

    // Handling reports alone is not enough to take a message away.
    let hal = s.server.join(&s.ann, &s.id, "hal").await;
    s.ann.give_role(&s.id, &hal, json!(["handle_reports"])).await;
    hal.put(&hidden, json!({})).await.ok(403);
    assert_eq!(found().await, 1);

    let mut live = connect(&s.dan).await;
    for round in 0..2 {
        s.mo.put(&hidden, json!({})).await.ok(204);
        s.mo.put(&hidden, json!({})).await.ok(204);
        let news = live.next_of("message_updated").await;
        assert_eq!(
            (&news["message"]["deleted"], &news["message"]["body"]),
            (&json!(true), &json!(""))
        );
        for who in [&s.dan, &s.bob, &s.mo, &s.ann] {
            who.get(&format!("/files/{file}")).await.ok(404);
            let seen = who.get(&format!("/messages/{message}")).await.ok(200);
            assert_eq!((&seen["deleted"], &seen["files"]), (&json!(true), &json!([])));
        }
        assert_eq!(found().await, 0);
        s.dan.patch(&format!("/messages/{message}"), json!({ "body": "x" })).await.ok(404);
        assert_eq!(s.list(&s.mo).await[0]["is_hidden"], true);
        if round == 0 {
            // Both before and after the file has been moved away.
            let kept = s.server.files.join("kept");
            while on_disk(&kept).is_empty() {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        }
        s.mo.delete(&hidden).await.ok(204);
        let news = live.next_of("message_updated").await;
        assert_eq!(
            (&news["message"]["deleted"], &news["message"]["body"]),
            (&json!(false), &json!(edited))
        );
        assert_eq!(s.bob.get(&format!("/files/{file}")).await.ok(200), json!("a picture"));
        assert_eq!(found().await, 1);
    }

    // Closing asks what should become of it.
    s.mo.put(&hidden, json!({})).await.ok(204);
    let close = s.path(&format!("/{code}/close"));
    s.mo.post(&close, json!({ "outcome": "acted" })).await.ok(409);
    hal.post(&close, json!({ "outcome": "acted", "hidden": "show" })).await.ok(403);
    s.mo.post(&close, json!({ "outcome": "acted", "hidden": "delete" })).await.ok(204);
    s.mo.post(&s.path(&format!("/{code}/reopen")), json!({})).await.ok(204);
    s.mo.delete(&hidden).await.ok(204);
    s.mo.put(&hidden, json!({})).await.ok(409);
    assert_eq!(s.bob.get(&format!("/messages/{message}")).await.ok(200)["deleted"], true);
    // Whoever wrote it can still delete it for good while it is hidden.
    let other = s.message(&s.dan, "other").await;
    let code = s.report(&s.bob, json!({ "message_id": other, "reason": "spam" })).await;
    let hidden = s.path(&format!("/{code}/hidden"));
    s.mo.put(&hidden, json!({})).await.ok(204);
    s.dan.delete(&format!("/messages/{other}")).await.ok(204);
    s.mo.delete(&hidden).await.ok(204);
    assert_eq!(s.bob.get(&format!("/messages/{other}")).await.ok(200)["deleted"], true);
}

#[sqlx::test]
async fn hiding_ends_a_pin_and_showing_again_brings_back_the_emoji(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let party = emoji::add(&s.ann, &s.id, "party").await;
    let message = text(&s.dan.say(&s.channel, "a :party:").await["id"]);
    let pin = format!("/messages/{message}/pin");
    s.ann.put(&pin, json!({})).await.ok(200);
    let pins = format!("/channels/{}/pins", s.channel);
    let pinned = async || s.bob.get(&pins).await.ok(200)["pins"].as_array().unwrap().len();
    assert_eq!(pinned().await, 1);

    let code = s.report(&s.bob, json!({ "message_id": message, "reason": "spam" })).await;
    let hidden = s.path(&format!("/{code}/hidden"));
    s.mo.put(&hidden, json!({})).await.ok(204);
    assert_eq!(pinned().await, 0);
    let one = format!("/messages/{message}");
    assert!(s.bob.get(&one).await.ok(200).get("emoji").is_none());
    s.ann.put(&pin, json!({})).await.ok(404);

    s.mo.delete(&hidden).await.ok(204);
    let shown = s.bob.get(&one).await.ok(200);
    assert_eq!(shown["body"], "a :party:");
    assert_eq!(shown["emoji"], json!({ "party": party }));
    assert_eq!((&shown["pinned"], pinned().await), (&json!(false), 0));

    // One without any stays without.
    let plain = s.message(&s.dan, "plain").await;
    let code = s.report(&s.bob, json!({ "message_id": plain, "reason": "spam" })).await;
    let hidden = s.path(&format!("/{code}/hidden"));
    s.mo.put(&hidden, json!({})).await.ok(204);
    s.mo.delete(&hidden).await.ok(204);
    assert!(s.bob.get(&format!("/messages/{plain}")).await.ok(200).get("emoji").is_none());
}

#[sqlx::test]
async fn showing_again_brings_back_what_nobody_can_edit(db: PgPool) {
    let s = Scene::start(db).await;
    let voice = s.ann.voice_channel(&s.id).await;
    let hide_and_show = async |message: &str| {
        let code = s.report(&s.bob, json!({ "message_id": message, "reason": "spam" })).await;
        let reported = s.list(&s.mo).await[0]["body"].clone();
        let hidden = s.path(&format!("/{code}/hidden"));
        s.mo.put(&hidden, json!({})).await.ok(204);
        let gone = s.bob.get(&format!("/messages/{message}")).await.ok(200);
        s.mo.delete(&hidden).await.ok(204);
        let edit = json!({ "body": "something else" });
        let refused = s.dan.patch(&format!("/messages/{message}"), edit).await.status;
        assert!([403, 409].contains(&refused), "{refused}");
        (text(&reported), gone, s.bob.get(&format!("/messages/{message}")).await.ok(200))
    };

    let sent = s.dan.post_message(&s.channel, json!({ "roll": "3d6" })).await.ok(201);
    let (_, gone, shown) = hide_and_show(&text(&sent["id"])).await;
    assert_eq!((&gone["body"], &gone["roll"]), (&json!(""), &Value::Null));
    assert!(sent["roll"].is_object());
    assert_eq!((&shown["body"], &shown["roll"]), (&sent["body"], &sent["roll"]));

    let form = json!({ "name": "Bug", "fields": [{ "kind": "line", "name": "What" }] });
    let form = s.ann.post(&format!("/channels/{}/forms", s.channel), form).await.ok(201);
    let answer = json!({ "field_id": form["fields"][0]["id"], "value": "It broke" });
    let filled = json!({ "form": { "id": form["id"], "version": 1, "answers": [answer] } });
    let sent = s.dan.post_message(&s.channel, filled).await.ok(201);
    let (_, gone, shown) = hide_and_show(&text(&sent["id"])).await;
    assert_eq!((&gone["body"], &gone["form"]), (&json!(""), &Value::Null));
    assert!(sent["form"].is_object());
    assert_eq!((&shown["body"], &shown["form"]), (&sent["body"], &sent["form"]));

    let question = free_times::ask(&s.dan, &s.channel).await;
    let sent = s.dan.get(&format!("/messages/{question}")).await.ok(200);
    let marks = json!(["2222", "0000"]);
    free_times::answer(&s.bob, &question, marks, &Value::Null).await.ok(200);
    let (reported, gone, shown) = hide_and_show(&question).await;
    assert_eq!(reported, "Finish the last dungeon");
    assert_eq!((&gone["body"], &gone["free_times"]), (&json!(""), &Value::Null));
    assert_eq!((&shown["body"], &shown["free_times"]), (&sent["body"], &sent["free_times"]));

    let asked =
        json!({ "body": "Deep Rock Galactic", "players": { "places": 4, "channel_id": voice } });
    let sent = s.dan.post_message(&s.channel, asked).await.ok(201);
    let (reported, gone, shown) = hide_and_show(&text(&sent["id"])).await;
    assert_eq!(reported, "Deep Rock Galactic");
    assert_eq!((&gone["body"], &gone["players"]), (&json!(""), &Value::Null));
    assert_eq!(shown["body"], sent["body"]);

    s.ann.give_role(&s.id, &s.dan, json!(["make_events"])).await;
    let at = |days: i64| {
        let at = OffsetDateTime::now_utc() + time::Duration::days(days);
        at.replace_nanosecond(0).unwrap().format(&Rfc3339).unwrap()
    };
    let asked = json!({ "games": ["Valheim", "Rust <@x>"], "times": [at(2)], "channel_id": voice,
        "ends_at": at(1) });
    let sent = s.dan.post_message(&s.channel, json!({ "game_vote": asked })).await.ok(201);
    let (reported, gone, shown) = hide_and_show(&text(&sent["id"])).await;
    assert_eq!(reported, "- Valheim\n- Rust < @x>\n");
    assert_eq!((&gone["body"], &gone["game_vote"]), (&json!(""), &Value::Null));
    assert_eq!((&shown["body"], &shown["game_vote"]), (&sent["body"], &sent["game_vote"]));

    let poll = json!({ "answers": ["Yes", "No"], "several": true, "minutes": 60 });
    let sent = s.dan.post_message(&s.channel, json!({ "body": "Raid?", "poll": poll })).await;
    let sent = sent.ok(201);
    let message = text(&sent["id"]);
    let vote = json!({ "answers": [1] });
    s.bob.put(&format!("/messages/{message}/vote"), vote).await.ok(200);
    let task = json!({ "title": "Raid? Yes or no", "message_id": message });
    let task = s.cy.post(&format!("/channels/{}/tasks", s.channel), task).await.ok(201);
    let decided = json!({ "line": "Raid? Yes or no" });
    let decision = format!("/messages/{message}/decision");
    s.cy.put(&decision, decided).await.ok(200);
    let (reported, gone, shown) = hide_and_show(&message).await;
    assert_eq!(reported, "Raid?\n\n- Yes\n- No\n");
    assert_eq!((&gone["body"], &gone["poll"]), (&json!(""), &Value::Null));
    // As it was, but nobody has voted.
    assert_eq!((&shown["body"], &shown["poll"]), (&sent["body"], &sent["poll"]));
    let task = s.cy.get(&format!("/tasks/{}", text(&task["id"]))).await.ok(200);
    assert_eq!((&task["title"], &task["message_deleted"]), (&json!(""), &json!(true)));
    let all = s.cy.get(&format!("/channels/{}/decisions", s.channel)).await.ok(200);
    let decision = &all["decisions"][0];
    assert_eq!((&decision["line"], &decision["message"]), (&json!(""), &Value::Null));
}

#[sqlx::test]
async fn the_words_in_a_hidden_picture_are_hidden_with_it(db: PgPool) {
    let s = Scene::start(db).await;
    let mut files = Vec::new();
    for words in ["Error 1204", "Retry"] {
        let file = s.dan.announce(&s.channel, "beach.png", 1).await;
        assert_eq!(s.dan.upload(&file, b"x".to_vec()).await, 204);
        s.dan.put(&format!("/files/{file}/words"), json!({ "words": words })).await.ok(204);
        files.push(file);
    }
    let sent = s.dan.post_message(&s.channel, json!({ "file_ids": files })).await.ok(201);
    let found = async || {
        let search = format!("/servers/{}/search", s.id);
        s.bob.post(&search, json!({ "query": "1204" })).await.ok(200)["found_in_pictures"].clone()
    };
    let code = s.report(&s.bob, json!({ "message_id": sent["id"], "reason": "spam" })).await;
    let hidden = s.path(&format!("/{code}/hidden"));
    s.mo.put(&hidden, json!({})).await.ok(204);
    assert_eq!(found().await, json!([]));
    s.bob.get(&format!("/files/{}/words", files[0])).await.ok(404);

    s.mo.delete(&hidden).await.ok(204);
    assert_eq!(found().await, json!([files[0]]));
    for (file, words) in files.iter().zip(["Error 1204", "Retry"]) {
        let shown = s.bob.get(&format!("/files/{file}/words")).await.ok(200);
        assert_eq!(shown, json!({ "words": words }));
    }
}

#[sqlx::test]
async fn a_role_that_says_never_keeps_reports_away(db: PgPool) {
    let s = Scene::start(db).await;
    let roles = format!("/servers/{}/roles", s.id);
    let readers = async |who: &Client| {
        let answer = s.bob.get(&s.path(&format!("/readers?user_id={}", who.id))).await.ok(200);
        text(&answer["readers"])
    };
    // They rank above dan, and only mo ranks as low as mo.
    assert_eq!(readers(&s.mo).await, "above");
    let on_dan = json!({ "user_id": s.dan.id, "reason": "harassment" });
    let code = s.report(&s.bob, on_dan).await;
    assert_eq!(s.codes(&s.mo).await, std::slice::from_ref(&code));

    let body = json!({ "name": "never", "permissions": [], "never": ["handle_reports"],
        "knows_parts": true });
    let never = text(&s.ann.post(&roles, body).await.ok(201)["id"]);
    let path = format!("/servers/{}/members/{}/roles/{never}", s.id, s.mo.id);
    s.ann.put(&path, json!({})).await.ok(204);
    s.mo.get(&s.path("")).await.ok(403);
    s.mo.put(&s.path(&format!("/{code}/taken")), json!({})).await.ok(403);
    // Everyone who still handles them ranks above mo.
    assert_eq!(readers(&s.mo).await, "moderators");

    let [mut mos, mut mias] = [connect(&s.mo).await, connect(&s.mia).await];
    let on_cy = json!({ "user_id": s.cy.id, "reason": "harassment" });
    s.report(&s.bob, on_cy).await;
    s.message(&s.dan, "hi").await;
    assert_eq!(mias.next().await["type"], "reports_changed");
    assert_eq!(mos.next().await["kind"], "message_created");

    // It takes nothing from an administrator.
    s.ann.give_role(&s.id, &s.mo, json!(["administrator"])).await;
    assert_eq!(s.codes(&s.mo).await.len(), 2);
}

#[sqlx::test]
async fn passing_one_on_takes_it_from_every_moderator(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let (message, file) = s.picture(&s.dan, b"a picture").await;
    let code = s.report(&s.bob, json!({ "file_id": file, "reason": "spam" })).await;
    let one = |what: &str| s.path(&format!("/{code}/{what}"));
    s.mo.put(&one("taken"), json!({})).await.ok(204);
    let mut mias = connect(&s.mia).await;
    s.mo.post(&one("pass-on"), json!({ "reason": "threats" })).await.ok(400);
    s.mo.post(&one("pass-on"), json!({ "reason": "intimate_image" })).await.ok(204);
    let news = mias.next().await;
    let next = mias.next().await;
    assert!([&news, &next].iter().any(|n| n["type"] == "reports_changed"), "{news} {next}");

    for who in [&s.ann, &s.mia, &s.mo] {
        assert!(s.list(who).await.is_empty());
        let log = who.get(&format!("/servers/{}/log", s.id)).await.ok(200).to_string();
        assert!(!log.contains("\"report_") && !log.contains(&code), "{log}");
        assert_eq!(log.matches("\"message_deleted\"").count(), 1, "{log}");
    }
    s.dan.get(&format!("/files/{file}")).await.ok(404);
    assert_eq!(s.bob.get(&format!("/messages/{message}")).await.ok(200)["deleted"], true);
    // Whoever reported it doesn't learn that either.
    assert_eq!(s.state(&s.bob, &code).await, "sent");
    let shown = host::read(&db, &code).await.unwrap();
    assert!(shown.contains("by mo, as intimate_image"), "{shown}");
    let app = s.on_the_machine();
    host::act(&app, &code, Action::ShowAgain).await.unwrap();
    assert_eq!(s.bob.get(&format!("/files/{file}")).await.ok(200), json!("a picture"));
}

#[sqlx::test]
async fn several_reports_of_one_thing_are_one(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.message(&s.dan, "buy gold").await;
    let body = json!({ "message_id": message, "reason": "spam" });
    let code = s.report(&s.bob, body.clone()).await;
    s.mo.put(&s.path(&format!("/{code}/taken")), json!({})).await.ok(204);
    assert_eq!(s.state(&s.bob, &code).await, "taken");
    // The second person can't tell that they are not the first.
    let sent = s.cy.post(&s.path(""), body.clone()).await.ok(201);
    assert_eq!((&sent["code"], &sent["state"]), (&json!(code), &json!("sent")));
    let again = s.bob.post(&s.path(""), body.clone()).await.ok(200);
    assert_eq!((&again["code"], &again["state"]), (&json!(code), &json!("taken")));
    assert_eq!((&sent["is_new"], &again["is_new"]), (&json!(true), &json!(false)));
    let all = s.list(&s.mo).await;
    assert_eq!((all.len(), &all[0]["reasons"]), (1, &json!(["spam"])));

    // A harmless report can't cover for what the message says after an edit.
    s.dan
        .patch(&format!("/messages/{message}"), json!({ "body": "I will hurt you" }))
        .await
        .ok(200);
    let other = s.report(&s.cy, body.clone()).await;
    assert_ne!(other, code);
    assert_eq!(s.list(&s.mo).await[0]["body"], "I will hurt you");

    // Someone can do something again, so new words about a person count.
    let about = |words: &str| json!({ "user_id": s.dan.id, "reason": "other", "words": words });
    let first = s.report(&s.bob, about("He shouts")).await;
    s.bob.post(&s.path(""), about("He shouts")).await.ok(200);
    assert_ne!(s.report(&s.bob, about("He shouts again")).await, first);

    // Each hears once that someone looked, and nothing about the outcome.
    let mut news = [connect(&s.bob).await, connect(&s.cy).await];
    let close = json!({ "outcome": "no_rule_broken", "note": "Just\nspam" });
    s.mo.post(&s.path(&format!("/{code}/close")), close.clone()).await.ok(204);
    s.mo.post(&s.path(&format!("/{code}/close")), close.clone()).await.ok(409);
    s.mo.post(&s.path(&format!("/{code}/reopen")), json!({})).await.ok(204);
    s.mo.post(&s.path(&format!("/{code}/close")), close).await.ok(204);
    s.message(&s.dan, "hi").await;
    for live in &mut news {
        assert_eq!(live.next().await, json!({ "type": "report_handled", "server_id": s.id }));
        live.next_of("message_created").await;
    }
    let all = s.bob.get(&s.path("/sent")).await.ok(200).to_string();
    assert!(all.contains("\"done\"") && !all.contains("rule") && !all.contains(&s.mo.id), "{all}");
    let done = s.mo.get(&s.path("?closed=true")).await.ok(200);
    assert_eq!(done["reports"][0]["note"], "Just\nspam");
    assert_eq!(done["reports"][0]["closed_by"], json!(s.mo.id));
}

#[sqlx::test]
async fn each_file_of_a_message_has_its_own_report(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let mut files = Vec::new();
    for name in ["one.png", "two.png"] {
        let file = s.dan.announce(&s.channel, name, 1).await;
        assert_eq!(s.dan.upload(&file, b"x".to_vec()).await, 204);
        files.push(file);
    }
    s.dan.post_message(&s.channel, json!({ "file_ids": files })).await.ok(201);
    let about = |file: &str| json!({ "file_id": file, "reason": "harm_to_child" });
    let first = s.report(&s.bob, about(&files[0])).await;
    let others = s.report(&s.cy, about(&files[1])).await;
    assert_eq!(s.report(&s.bob, about(&files[1])).await, others);
    assert_ne!(first, others);
    for (code, name) in [(first, "one.png"), (others, "two.png")] {
        let shown = host::read(&db, &code).await.unwrap();
        let line = shown.lines().find(|line| line.contains("the one that was reported"));
        assert!(line.unwrap().contains(name), "{shown}");
    }
}

#[sqlx::test]
async fn files_that_reports_keep_have_a_limit(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let app = s.on_the_machine();
    // Reports may hold 250,000 bytes, and those for moderators half of that.
    let post = async |byte: u8| s.picture(&s.dan, &[byte; 100_000]).await.0;
    let report = async |message: &str, reason: &str| {
        s.report(&s.bob, json!({ "message_id": message, "reason": reason })).await
    };
    let gone = async |message: &str| {
        s.dan.delete(&format!("/messages/{message}")).await.ok(204);
    };
    for byte in 0..3 {
        let message = post(byte).await;
        report(&message, "spam").await;
        gone(&message).await;
    }
    let reports = s.list(&s.mo).await;
    assert!(reports.iter().all(|r| r["files"][0]["size"] == 100_000), "{reports:?}");
    let kept = "SELECT count(*) FROM report_files WHERE kept";
    let kept = async || sqlx::query_scalar::<_, i64>(kept).fetch_one(&db).await.unwrap();
    assert_eq!(kept().await, 1);

    // There is still room for a serious one, but not without end.
    let message = post(3).await;
    let code = report(&message, "harm_to_child").await;
    gone(&message).await;
    assert_eq!(kept().await, 2);
    let mut content = Vec::new();
    let mut copy = host::open_file(&app, &code, 1).await.unwrap();
    copy.read_to_end(&mut content).await.unwrap();
    assert_eq!(content, [3; 100_000]);
    let message = post(4).await;
    let code = report(&message, "harm_to_child").await;
    let shown = host::read(&db, &code).await.unwrap();
    assert!(shown.contains("goes with its message"), "{shown}");
    gone(&message).await;
    let shown = host::read(&db, &code).await.unwrap();
    assert!(shown.contains("beach.png (100000 bytes, not kept"), "{shown}");
    assert_eq!(kept().await, 2);
    let kept_folder = s.server.files.join("kept");
    for _ in 0..200 {
        if on_disk(&s.server.files).len() == 2 && on_disk(&kept_folder).len() == 2 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert_eq!((on_disk(&s.server.files).len(), on_disk(&kept_folder).len()), (2, 2));

    // Hiding must not lose a file, unless it can't wait.
    let message = post(5).await;
    let code = report(&message, "spam").await;
    s.mo.put(&s.path(&format!("/{code}/hidden")), json!({})).await.ok(409);
    let one = format!("/messages/{message}");
    assert_eq!(s.bob.get(&one).await.ok(200)["deleted"], false);
    let body = json!({ "reason": "intimate_image" });
    s.mo.post(&s.path(&format!("/{code}/pass-on")), body).await.ok(204);
    assert_eq!(s.bob.get(&one).await.ok(200)["deleted"], true);
    host::act(&app, &code, Action::ShowAgain).await.unwrap();
    let shown = s.bob.get(&one).await.ok(200);
    assert_eq!((&shown["body"], &shown["files"]), (&json!("look"), &json!([])));

    // Whoever runs the machine decides about its space.
    let message = post(6).await;
    let code = report(&message, "harm_to_child").await;
    host::act(&app, &code, Action::Hide).await.unwrap();
    assert_eq!(kept().await, 3);
    assert_eq!(on_disk(&kept_folder).len(), 3, "at once, for the next backup");
    host::act(&app, &code, Action::ShowAgain).await.unwrap();
    assert_eq!(
        s.bob.get(&format!("/messages/{message}")).await.ok(200)["files"][0]["size"],
        100_000
    );
}

/// Reports may hold 250,000 bytes here, and those for moderators half of that.
#[sqlx::test]
async fn older_versions_get_the_room_that_is_left(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let app = s.on_the_machine();
    let two_versions = async |size: usize| {
        let (message, old) = s.picture(&s.dan, &vec![1; size]).await;
        let new = s.dan.announce(&s.channel, "beach.png", size).await;
        assert_eq!(s.dan.upload(&new, vec![2; size]).await, 204);
        let body = json!({ "file_id": new, "nonce": Uuid::new_v4() });
        s.dan.post(&format!("/files/{old}/versions"), body).await.ok(201);
        (message, old, new)
    };
    let shown = async |message: &str| {
        s.bob.get(&format!("/messages/{message}")).await.ok(200)["files"].clone()
    };

    let (message, old, new) = two_versions(100_000).await;
    let code = s.report(&s.bob, json!({ "message_id": message, "reason": "spam" })).await;
    let listed = s.list(&s.mo).await[0]["files"].clone();
    assert_eq!((&listed[0]["id"], &listed[1]["id"]), (&json!(new), &json!(old)));
    let hidden = s.path(&format!("/{code}/hidden"));
    s.mo.put(&hidden, json!({})).await.ok(409);
    // One that is gone needs no room, and there was room for the newest.
    s.dan.delete(&format!("/files/{old}")).await.ok(204);
    s.mo.put(&hidden, json!({})).await.ok(204);
    s.mo.delete(&hidden).await.ok(204);
    assert_eq!(shown(&message).await[0]["id"], json!(new));
    s.dan.delete(&format!("/messages/{message}")).await.ok(204);
    sqlx::query("DELETE FROM reports").execute(&db).await.unwrap();

    // An older one that was reported comes first, but never comes back in the place of the newest.
    let (message, old, _) = two_versions(130_000).await;
    let code = s.report(&s.bob, json!({ "file_id": old, "reason": "spam" })).await;
    let why = json!({ "reason": "intimate_image" });
    s.mo.post(&s.path(&format!("/{code}/pass-on")), why).await.ok(204);
    let kept = "SELECT file_id FROM report_files WHERE kept";
    let kept: Vec<Uuid> = sqlx::query_scalar(kept).fetch_all(&db).await.unwrap();
    assert_eq!(kept, [old.parse::<Uuid>().unwrap()]);
    host::act(&app, &code, Action::ShowAgain).await.unwrap();
    assert_eq!(shown(&message).await, json!([]));
    s.bob.get(&format!("/files/{old}")).await.ok(404);
}

#[sqlx::test]
async fn a_report_stays_when_its_channel_is_deleted(db: PgPool) {
    let s = Scene::start(db).await;
    let open = s.ann.voice_channel(&s.id).await;
    let body = json!({ "name": "Staff", "kind": "voice" });
    let closed = s.ann.post(&format!("/servers/{}/channels", s.id), body).await.ok(201);
    let closed = text(&closed["id"]);
    let mut codes = Vec::new();
    for channel in [&open, &closed] {
        let said = json!({ "user_id": s.dan.id, "channel_id": channel, "reason": "threats",
            "words": "He said it in the call" });
        codes.push(s.report(&s.bob, said).await);
    }
    let message = s.message(&s.dan, "in here").await;
    codes.push(s.report(&s.bob, json!({ "message_id": message, "reason": "spam" })).await);
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let mut roles = details["roles"].as_array().unwrap().iter();
    let everyone = text(&roles.find(|r| r["position"] == 0).unwrap()["id"]);
    let path = format!("/channels/{closed}/overrides/{everyone}");
    s.ann.put(&path, json!({ "deny": ["view_channel"] })).await.ok(204);
    for channel in [&open, &closed, &s.channel] {
        s.ann.delete(&format!("/channels/{channel}")).await.ok(204);
    }
    let page = s.mo.get(&s.path("")).await.ok(200);
    assert_eq!((page["reports"].as_array().unwrap().len(), &page["new"]), (2, &json!(2)));
    assert_eq!(s.codes(&s.mo).await, [codes[2].clone(), codes[0].clone()]);
    assert_eq!(s.codes(&s.ann).await.len(), 3);
    let close = json!({ "outcome": "acted" });
    s.mo.post(&s.path(&format!("/{}/close", codes[2])), close.clone()).await.ok(204);
    s.mo.post(&s.path(&format!("/{}/close", codes[1])), close).await.ok(404);

    // Whoever never sees channels doesn't see what was said in them either.
    let blind = json!({ "name": "Blind", "never": ["view_channel"], "knows_parts": true });
    let blind = s.ann.post(&format!("/servers/{}/roles", s.id), blind).await.ok(201);
    let held = format!("/servers/{}/members/{}/roles/{}", s.id, s.mo.id, text(&blind["id"]));
    s.ann.put(&held, serde_json::Value::Null).await.ok(204);
    assert_eq!(s.codes(&s.mo).await.len(), 0);
}

#[sqlx::test]
async fn a_report_is_free_again_when_whoever_took_it_is_gone(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.message(&s.dan, "buy gold").await;
    let code = s.report(&s.bob, json!({ "message_id": message, "reason": "spam" })).await;
    let taken = s.path(&format!("/{code}/taken"));
    let seen = async || {
        let page = s.mia.get(&s.path("")).await.ok(200);
        (page["reports"][0]["taken_by"].clone(), page["new"].clone())
    };
    s.mia.delete(&taken).await.ok(204);
    s.mo.put(&taken, json!({})).await.ok(204);
    assert_eq!(seen().await, (json!(s.mo.id), json!(0)));
    s.mia.put(&taken, json!({})).await.ok(409);
    s.mia.delete(&taken).await.ok(409);

    s.ann.delete(&format!("/servers/{}/members/{}", s.id, s.mo.id)).await.ok(204);
    assert_eq!(seen().await, (Value::Null, json!(1)));
    s.mia.delete(&taken).await.ok(204);
    s.mia.put(&taken, json!({})).await.ok(204);
    assert_eq!(seen().await, (json!(s.mia.id), json!(0)));
}

#[sqlx::test]
async fn the_log_shows_entries_only_to_those_who_can_read_the_report(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.message(&s.mo, "nobody will know").await;
    let body = json!({ "message_id": message, "reason": "threats", "words": "secret words" });
    let code = s.report(&s.bob, body).await;
    s.mia.put(&s.path(&format!("/{code}/hidden")), json!({})).await.ok(204);
    let close = json!({ "outcome": "acted", "hidden": "show", "note": "a private note" });
    s.mia.post(&s.path(&format!("/{code}/close")), close).await.ok(204);
    let log = async |who: &Client, query: &str| {
        who.get(&format!("/servers/{}/log{query}", s.id)).await.ok(200)["entries"].clone()
    };
    for who in [&s.mia, &s.ann] {
        let entries = log(who, "").await;
        assert_eq!(entries[0]["action"], "report_closed");
        let details = json!({ "code": code, "outcome": "acted", "message_deleted": false, "message_shown": true });
        assert_eq!(entries[0]["details"], details);
        assert_eq!(entries[1]["action"], "report_hidden");
        assert_eq!(entries[2]["action"], "message_deleted");
        let all = entries.to_string();
        for secret in ["secret", "private note", "nobody will", &s.bob.id] {
            let about_joining = entries.as_array().unwrap().iter();
            let about_reports = about_joining.filter(|e| text(&e["action"]).starts_with("report"));
            assert!(about_reports.clone().count() == 2);
            for entry in about_reports {
                assert!(!entry.to_string().contains(secret), "{all}");
            }
        }
    }
    // Mo has `view_log`, and it is about him. To him it is a deletion like any other, so there is
    // no gap that would give the report away.
    let entry = log(&s.mo, "").await[0].clone();
    assert_eq!(
        (&entry["action"], &entry["actor_id"]),
        (&json!("message_deleted"), &json!(s.mia.id))
    );
    let other = s.message(&s.mo, "another one").await;
    s.mia.delete(&format!("/messages/{other}")).await.ok(204);
    let plain = log(&s.mo, "").await[0].clone();
    let names =
        |entry: &Value| entry["details"].as_object().unwrap().keys().cloned().collect::<Vec<_>>();
    assert_eq!((&plain["action"], names(&plain)), (&json!("message_deleted"), names(&entry)));
    assert!(!log(&s.mo, "").await.to_string().contains("\"report_"));
    assert_eq!(log(&s.mo, "?action=report_closed").await, json!([]));
    assert_eq!(
        log(&s.mo, &format!("?user_id={}", s.mo.id)).await.to_string().matches("\"report_").count(),
        0
    );
    // With `view_log` alone, nobody learns of any report.
    let vic = s.server.join(&s.ann, &s.id, "vic").await;
    s.ann.give_role(&s.id, &vic, json!(["view_log"])).await;
    assert!(!log(&vic, "").await.to_string().contains("\"report_"));
}

#[sqlx::test]
async fn reports_from_a_hidden_channel_stay_hidden(db: PgPool) {
    let s = Scene::start(db).await;
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let mut roles = details["roles"].as_array().unwrap().iter();
    let everyone = text(&roles.find(|r| r["position"] == 0).unwrap()["id"]);
    let message = s.message(&s.dan, "in here").await;
    let voice = s.ann.voice_channel(&s.id).await;
    let said = json!({ "user_id": s.dan.id, "channel_id": voice, "reason": "threats" });
    s.bob.post(&s.path(""), said.clone()).await.ok(400);
    let mut explained = said.clone();
    explained["words"] = json!("He said it in the call");
    s.report(&s.bob, explained.clone()).await;
    let code = s.report(&s.bob, json!({ "message_id": message, "reason": "spam" })).await;
    assert_eq!(s.codes(&s.mo).await.len(), 2);

    let hide = json!({ "deny": ["view_channel"] });
    for channel in [&s.channel, &voice] {
        let path = format!("/channels/{channel}/overrides/{everyone}");
        s.ann.put(&path, hide.clone()).await.ok(204);
    }
    assert!(s.codes(&s.mo).await.is_empty());
    s.mo.put(&s.path(&format!("/{code}/taken")), json!({})).await.ok(404);
    assert_eq!(s.codes(&s.ann).await.len(), 2);
    // Reporting is no way to find out what is there.
    s.cy.post(&s.path(""), json!({ "message_id": message, "reason": "spam" })).await.ok(404);
    s.cy.post(&s.path(""), explained).await.ok(404);
    let sent = s.bob.get(&s.path("/sent")).await.ok(200);
    assert_eq!((sent.as_array().unwrap().len(), &sent[0]["channel_id"]), (2, &Value::Null));
}

#[sqlx::test]
async fn private_messages_are_a_claim_that_the_reporter_chose(db: PgPool) {
    let s = Scene::start(db).await;
    let excerpt = json!(["I know your school", "answer me"]);
    let body = json!({ "user_id": s.dan.id, "from_private_messages": true, "excerpt": excerpt,
        "reason": "threats" });
    s.report(&s.bob, body.clone()).await;
    // What someone else says about private messages is never mixed with it.
    s.report(&s.cy, body.clone()).await;
    let all = s.list(&s.mo).await;
    assert_eq!(all.len(), 2);
    assert_eq!((&all[0]["kind"], &all[0]["excerpt"]), (&json!("private_message"), &excerpt));
    assert_eq!((&all[0]["body"], &all[0]["sent_at"]), (&json!(""), &Value::Null));

    let refused = async |change: Value| {
        let mut body = body.clone();
        for (name, value) in change.as_object().unwrap() {
            body[name] = value.clone();
        }
        s.dan.post(&s.path(""), body).await.ok(400);
    };
    // For these reasons nothing may be passed around again, only described.
    refused(json!({ "user_id": s.bob.id, "reason": "intimate_image" })).await;
    refused(json!({ "user_id": s.bob.id, "excerpt": [] })).await;
    refused(json!({ "user_id": s.bob.id, "from_private_messages": false })).await;
    refused(json!({ "user_id": s.bob.id, "excerpt": vec!["x"; 21] })).await;
    refused(json!({ "user_id": s.bob.id, "excerpt": vec!["x".repeat(8_000); 3] })).await;
    refused(json!({ "user_id": s.dan.id })).await;
    refused(json!({ "message_id": s.dan.id })).await;
    refused(json!({ "user_id": s.bob.id, "words": "a\u{202e}b" })).await;
    refused(json!({ "user_id": s.bob.id, "picture": "x" })).await;
    refused(json!({ "user_id": s.bob.id, "reason": "ugly" })).await;
}

#[sqlx::test]
async fn reports_are_limited_but_a_serious_one_still_gets_through(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let body = json!({ "user_id": s.dan.id, "reason": "spam" });
    s.bob.post(&s.path(""), body.clone()).await.ok(201);
    for _ in 0..9 {
        s.bob.post(&s.path(""), body.clone()).await.ok(200);
    }
    s.bob.post(&s.path(""), body).await.ok(429);
    let serious = json!({ "user_id": s.dan.id, "reason": "harm_to_child", "words": "x" });
    s.bob.post(&s.path(""), serious).await.ok(201);
    // Also during a timeout.
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.cy.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    s.report(&s.cy, json!({ "user_id": s.dan.id, "reason": "spam" })).await;
}

#[sqlx::test]
async fn old_reports_go_with_their_files(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let (message, _) = s.picture(&s.dan, b"a picture").await;
    let code = s.report(&s.bob, json!({ "message_id": message, "reason": "spam" })).await;
    s.report(&s.bob, json!({ "user_id": s.dan.id, "reason": "spam" })).await;
    s.mo.put(&s.path(&format!("/{code}/hidden")), json!({})).await.ok(204);
    let close = json!({ "outcome": "acted", "hidden": "delete" });
    s.mo.post(&s.path(&format!("/{code}/close")), close).await.ok(204);
    let age = async |days: i32| {
        sqlx::query("UPDATE reports SET closed_at = now() - make_interval(days => $1) WHERE closed_at IS NOT NULL")
            .bind(days)
            .execute(&db)
            .await
            .unwrap();
        null9_server::events::clean_up_once(&db).await.unwrap();
        sqlx::query_scalar::<_, i64>("SELECT count(*) FROM reports").fetch_one(&db).await.unwrap()
    };
    assert_eq!(age(89).await, 2);
    assert_eq!(age(91).await, 1, "the open one stays");
    let gone = s.message(&s.dan, "x").await;
    s.dan.delete(&format!("/messages/{gone}")).await.ok(204);
    wait_until_empty(&s.server.files).await;
}

/// The account may be on its way out while its messages are still there.
#[sqlx::test]
async fn someone_who_is_deleting_their_account_is_not_named(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    s.report(&s.bob, json!({ "user_id": s.dan.id, "reason": "spam" })).await;
    let account = deletion::look_up(&db, "dan").await.unwrap();
    deletion::close(&db, account.id, &account.password_hash, None).await.unwrap();
    let page = s.mo.get(&s.path("")).await.ok(200);
    assert_eq!((page["reports"].as_array().unwrap().len(), &page["people"]), (1, &json!([])));
}

/// Handling reports is for the whole server, so roles held in one channel change neither who may
/// nor who ranks above whom.
#[sqlx::test]
async fn a_role_in_one_channel_does_not_count_for_reports(db: PgPool) {
    let s = Scene::start(db).await;
    let may = json!({ "name": "Here", "permissions": ["handle_reports"], "knows_parts": true });
    let made = s.ann.post(&format!("/servers/{}/roles", s.id), may).await.ok(201);
    let top = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200)["roles"].clone();
    let top = top.as_array().unwrap().iter().map(|r| r["position"].as_i64().unwrap()).max();
    let role = text(&made["id"]);
    let path = format!("/servers/{}/roles/{role}", s.id);
    s.ann.patch(&path, json!({ "position": top })).await.ok(200);
    for person in [&s.bob, &s.cy] {
        let path = format!("/channels/{}/members/{}/roles/{role}", s.channel, person.id);
        s.ann.put(&path, Value::Null).await.ok(204);
    }
    let message = s.message(&s.bob, "rude").await;
    let body = json!({ "message_id": message, "reason": "harassment" });
    let code = s.report(&s.dan, body).await;
    assert_eq!(s.codes(&s.mo).await, [code]);
    assert_eq!(s.cy.get(&s.path("")).await.status, 403);
}

#[sqlx::test]
async fn a_gif_of_the_server_stays_in_a_report_after_it_was_removed(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let send = async || {
        let gif = gifs::add(&s.ann, &s.id, "dance").await;
        let chosen = json!({ "gif_id": gif });
        let path = format!("/channels/{}/gifs", s.channel);
        let file = text(&s.dan.post(&path, chosen).await.ok(201)["id"]);
        let body = json!({ "body": "", "file_ids": [file] });
        let sent = s.dan.post_message(&s.channel, body).await.ok(201);
        (gif, text(&sent["id"]), file)
    };
    let app = s.on_the_machine();
    let has_copy = async |code: &str| {
        let mut copy = Vec::new();
        let mut opened = host::open_file(&app, code, 1).await.unwrap();
        opened.read_to_end(&mut copy).await.unwrap();
        copy == gifs::gif()
    };
    let load = async |file: &str| {
        s.bob.raw(Method::GET, &format!("/files/{file}")).send().await.unwrap().status().as_u16()
    };

    let (gif, message, file) = send().await;
    let code = s.report(&s.bob, json!({ "file_id": file, "reason": "spam" })).await;
    let hidden = s.path(&format!("/{code}/hidden"));
    s.mo.put(&hidden, json!({})).await.ok(204);
    assert_eq!(load(&file).await, 404);
    s.mo.delete(&hidden).await.ok(204);
    assert_eq!(load(&file).await, 200);

    // The copy goes with the report, although the message stays.
    let (_, other_message, other) = send().await;
    let serious = json!({ "message_id": other_message, "reason": "harm_to_child" });
    let ends = s.report(&s.bob, serious).await;
    let copy = s.server.files.join("kept").join(&other);
    assert!(copy.exists());
    host::act(&app, &ends, Action::Keep(0)).await.unwrap();
    null9_server::events::clean_up_once(&db).await.unwrap();
    let gone = s.message(&s.bob, "x").await;
    s.bob.delete(&format!("/messages/{gone}")).await.ok(204);
    while copy.exists() {
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    assert_eq!(load(&other).await, 200);

    // Without the GIF, the message comes back, but only the host still has what was in it.
    let serious = json!({ "message_id": message, "reason": "harm_to_child" });
    let for_host = s.report(&s.bob, serious).await;
    s.mo.put(&hidden, json!({})).await.ok(204);
    s.ann.delete(&format!("/servers/{}/gifs/{gif}", s.id)).await.ok(204);
    s.mo.delete(&hidden).await.ok(204);
    let seen = s.bob.get(&format!("/messages/{message}")).await.ok(200);
    assert_eq!((&seen["deleted"], &seen["files"][0]["id"]), (&json!(false), &json!(file)));
    assert_eq!(seen["files"][0]["name"], "GIF.gif");
    assert_eq!(load(&file).await, 410);
    assert!(has_copy(&for_host).await);

    // Nothing is left behind.
    s.ann.delete_server(&s.id).await.ok(204);
    assert!(has_copy(&for_host).await);
    host::act(&app, &for_host, Action::Keep(0)).await.unwrap();
    null9_server::events::clean_up_once(&db).await.unwrap();
    let (_, channel) = s.ann.create_server().await;
    let gone = text(&s.ann.say(&channel, "x").await["id"]);
    s.ann.delete(&format!("/messages/{gone}")).await.ok(204);
    wait_until_empty(&s.server.files).await;
}
