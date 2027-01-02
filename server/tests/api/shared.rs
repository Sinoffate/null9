//! The list of files and links of a channel.

use crate::common::{Client, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

async fn shared(who: &Client, channel: &str, filter: Value) -> Value {
    who.post(&format!("/channels/{channel}/shared"), filter).await.ok(200)
}

/// What is in the list: the names of files, and the text of messages with links.
async fn names(who: &Client, channel: &str, filter: Value) -> Vec<String> {
    let page = shared(who, channel, filter).await;
    let mut names = vec![];
    for entry in page["entries"].as_array().unwrap() {
        for file in entry["message"]["files"].as_array().unwrap() {
            if entry["file_ids"].as_array().unwrap().contains(&file["id"]) {
                names.push(text(&file["name"]));
            }
        }
        if entry["links"] == true {
            names.push(text(&entry["message"]["body"]));
        }
    }
    names
}

async fn send(who: &Client, channel: &str, body: &str, files: &[&str]) -> String {
    let mut ids = vec![];
    for name in files {
        let id = who.announce(channel, name, 2).await;
        assert_eq!(who.upload(&id, b"hi".to_vec()).await, 204);
        ids.push(id);
    }
    let message = json!({ "body": body, "file_ids": ids });
    text(&who.post_message(channel, message).await.ok(201)["id"])
}

async fn people(who: &Client, channel: &str) -> Vec<String> {
    let list = who.get(&format!("/channels/{channel}/shared/people")).await.ok(200);
    list["people"].as_array().unwrap().iter().map(|person| text(&person["username"])).collect()
}

const VOICE: &str = "voice-message-0m07s.ogg";

#[sqlx::test]
async fn it_has_files_and_links_newest_first_and_filters_them(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let details = bob.get(&format!("/servers/{id}")).await.ok(200);
    assert_eq!(details["has_shared_list"], true);
    let none = json!({});
    assert_eq!(shared(&ann, &channel, none.clone()).await, json!({ "entries": [], "next": null }));
    assert!(people(&ann, &channel).await.is_empty());

    ann.say(&channel, "nothing here").await;
    let both = "see HTTPS://a.example/Route";
    send(&ann, &channel, both, &["Route map.PNG", "route.pdf"]).await;
    let root = send(&bob, &channel, "", &[VOICE, "my-voice-message-0m07s.ogg"]).await;
    // One in a thread counts too. A file that was not sent does not.
    let link = "[plan](http://b.example)";
    let reply = json!({ "body": link, "thread_root_id": root });
    ann.post_message(&channel, reply).await.ok(201);
    bob.announce(&channel, "waiting.png", 2).await;

    let voice = [VOICE, "my-voice-message-0m07s.ogg"];
    let all = [link, voice[0], voice[1], "Route map.PNG", "route.pdf", both];
    assert_eq!(names(&bob, &channel, none).await, all);
    // In turns, because each of them may only search so often.
    for (who, (filter, expected)) in [&ann, &bob].into_iter().cycle().zip([
        (json!({ "kind": "pictures" }), &["Route map.PNG"][..]),
        (json!({ "kind": "voice_messages" }), &[VOICE]),
        (json!({ "kind": "files" }), &[voice[1], "route.pdf"]),
        (json!({ "kind": "links" }), &[link, both]),
        (json!({ "author_id": bob.id }), &voice),
        (json!({ "author_id": bob.id, "kind": "links" }), &[]),
        (json!({ "name": " ROUTE " }), &["Route map.PNG", "route.pdf", both]),
        (json!({ "name": "%" }), &[]),
        (json!({ "name": "route", "kind": "files" }), &["route.pdf"]),
        (json!({ "name": "" }), &all),
    ]) {
        assert_eq!(names(who, &channel, filter.clone()).await, expected, "{filter}");
    }
    let path = format!("/channels/{channel}/shared");
    ann.post(&path, json!({ "kind": "themes" })).await.ok(400);
    ann.post(&path, json!({ "name": "a\nb" })).await.ok(400);
    assert_eq!(people(&ann, &channel).await, ["ann", "bob"]);

    // Someone who left still has files here.
    ann.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    assert_eq!(people(&ann, &channel).await, ["ann", "bob"]);
}

#[sqlx::test]
async fn it_comes_in_pages_without_gaps(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let mut sent = vec![];
    for n in 0..7 {
        let file = format!("{n}.txt");
        let files: &[&str] = if n % 2 == 0 { &[&file] } else { &[] };
        let body = if n % 3 == 0 || n % 2 == 1 { "http://a.example" } else { "" };
        sent.insert(0, send(&ann, &channel, body, files).await);
    }
    let mut seen = vec![];
    let mut before = Value::Null;
    loop {
        let page = shared(&ann, &channel, json!({ "before": before, "limit": 3 })).await;
        seen.extend(
            page["entries"].as_array().unwrap().iter().map(|entry| text(&entry["message"]["id"])),
        );
        before = page["next"].clone();
        if before.is_null() {
            break;
        }
        assert_eq!(seen.len() % 3, 0);
    }
    assert_eq!(seen, sent);
}

#[sqlx::test]
async fn deleting_and_editing_take_things_out(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let gone = send(&ann, &channel, "http://a.example", &["a.txt"]).await;
    // So that an empty record of it stays.
    let reply = json!({ "body": "reply", "thread_root_id": gone });
    ann.post_message(&channel, reply).await.ok(201);
    let edited = send(&ann, &channel, "http://b.example", &[]).await;
    assert_eq!(names(&ann, &channel, json!({})).await.len(), 3);
    ann.delete(&format!("/messages/{gone}")).await.ok(204);
    assert_eq!(names(&ann, &channel, json!({})).await, ["http://b.example"]);
    ann.patch(&format!("/messages/{edited}"), json!({ "body": "never mind" })).await.ok(200);
    assert!(names(&ann, &channel, json!({})).await.is_empty());
    assert!(people(&ann, &channel).await.is_empty());
}

#[sqlx::test]
async fn it_takes_seeing_the_channel_each_time(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    send(&bob, &channel, "http://a.example", &["a.txt"]).await;
    send(&bob, &channel, "http://b.example", &[]).await;
    let page = shared(&bob, &channel, json!({ "limit": 1 })).await;
    let next = json!({ "before": page["next"], "limit": 1 });
    shared(&bob, &channel, next.clone()).await;

    // While the list is open. Not even for what they shared themselves.
    let own = format!("/channels/{channel}/overrides/members/{}", bob.id);
    ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
    let eve = server.admin("eve").await;
    for who in [&bob, &eve] {
        who.post(&format!("/channels/{channel}/shared"), next.clone()).await.ok(404);
        who.get(&format!("/channels/{channel}/shared/people")).await.ok(404);
    }
    ann.post(&format!("/channels/{}/shared", Uuid::new_v4()), json!({})).await.ok(404);

    // One channel never shows what is in another.
    let body = json!({ "name": "other", "kind": "text" });
    let other = ann.post(&format!("/servers/{id}/channels"), body).await.ok(201);
    assert!(names(&ann, &text(&other["id"]), json!({})).await.is_empty());
}

#[sqlx::test]
async fn the_title_of_a_stream_is_no_link(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let voice = ann.voice_channel(&id).await;
    let body = json!({ "title": "http://a.example", "nonce": Uuid::new_v4() });
    let stream = ann.post(&format!("/channels/{voice}/streams"), body).await.ok(201);
    let reply = json!({ "body": "http://b.example", "thread_root_id": stream["id"] });
    ann.post_message(&voice, reply).await.ok(201);
    assert_eq!(names(&ann, &voice, json!({})).await, ["http://b.example"]);
}
