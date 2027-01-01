//! GIFs that a server keeps for everyone to choose from.

use base64::{Engine, prelude::BASE64_STANDARD};
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, Reply, TestServer, text},
    files::wait_until_empty,
};

/// A moving GIF of 2 by 2 pixels.
pub fn gif() -> Vec<u8> {
    let frame = b"\x21\xf9\x04\x00\x0a\x00\x00\x00\x2c\x00\x00\x00\x00\x02\x00\x02\x00\x00\x02\x02\x44\x01\x00";
    let head = b"GIF89a\x02\x00\x02\x00\x80\x00\x00\x00\x00\x00\xff\xff\xff\x21\xff\x0bNETSCAPE2.0\x03\x01\x00\x00\x00";
    [&head[..], frame, frame, b"\x3b"].concat()
}

async fn send(who: &Client, server: &str, name: &str, file: &[u8]) -> Reply {
    let body = json!({ "name": name, "file": BASE64_STANDARD.encode(file) });
    who.post(&format!("/servers/{server}/gifs"), body).await
}

/// Adds one and returns its id.
pub async fn add(who: &Client, server: &str, name: &str) -> String {
    text(&send(who, server, name, &gif()).await.ok(201)["id"])
}

async fn load(who: &Client, path: &str) -> (u16, Vec<u8>) {
    let response = who.raw(Method::GET, path).send().await.unwrap();
    (response.status().as_u16(), response.bytes().await.unwrap().to_vec())
}

pub async fn choose(who: &Client, channel: &str, gif: &str) -> Reply {
    who.post(&format!("/channels/{channel}/gifs"), json!({ "gif_id": gif })).await
}

#[sqlx::test]
async fn a_moderator_adds_one_and_everyone_can_send_it(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let eve = server.admin("eve").await;
    let mut role = ann.get("/ready-made-roles").await.ok(200)[0].clone();
    role["knows_parts"] = json!(true);
    let role = ann.post(&format!("/servers/{id}/roles"), role).await.ok(201);
    let give = format!("/servers/{id}/members/{}/roles/{}", bob.id, text(&role["id"]));
    ann.put(&give, Value::Null).await.ok(204);

    let all = format!("/servers/{id}/gifs");
    let added = send(&bob, &id, " Happy dance ", &gif()).await.ok(201);
    assert_eq!((&added["name"], &added["added_by"]), (&json!("Happy dance"), &json!(bob.id)));
    assert_eq!(added["size"], gif().len());
    assert_eq!(cat.get(&all).await.ok(200), json!({ "gifs": [added], "max_bytes": 300 }));
    let dance = text(&added["id"]);
    let one = format!("{all}/{dance}");
    let response = cat.raw(Method::GET, &format!("/gifs/{dance}")).send().await.unwrap();
    assert_eq!(response.headers()["content-type"], "application/octet-stream");
    assert_eq!(response.headers()["content-security-policy"], "default-src 'none'; sandbox");
    assert_eq!(response.bytes().await.unwrap(), gif());

    // Others can only use it, and strangers learn nothing.
    send(&cat, &id, "mine", &gif()).await.ok(403);
    cat.patch(&one, json!({ "name": "mine" })).await.ok(403);
    cat.delete(&one).await.ok(403);
    let (hers, her_channel) = eve.create_server().await;
    eve.get(&all).await.ok(404);
    send(&eve, &id, "mine", &gif()).await.ok(404);
    assert_eq!(load(&eve, &format!("/gifs/{dance}")).await.0, 404);
    choose(&eve, &channel, &dance).await.ok(404);
    choose(&eve, &her_channel, &dance).await.ok(409);
    eve.delete(&format!("/servers/{hers}/gifs/{dance}")).await.ok(404);

    let file = choose(&cat, &channel, &dance).await.ok(201);
    assert_eq!(file["name"], "Happy dance.gif");
    let path = format!("/files/{}", text(&file["id"]));
    assert_eq!(load(&bob, &path).await.0, 404, "not sent yet");
    let body = json!({ "file_ids": [file["id"]] });
    let sent = cat.post_message(&channel, body).await.ok(201);
    assert_eq!(sent["files"], json!([file]));
    assert_eq!(load(&bob, &path).await, (200, gif()));
    // A message that goes takes nothing from the others.
    let again = choose(&bob, &channel, &dance).await.ok(201);
    bob.post_message(&channel, json!({ "file_ids": [again["id"]] })).await.ok(201);
    cat.delete(&format!("/messages/{}", text(&sent["id"]))).await.ok(204);
    let removed = "SELECT count(*) FROM removed_files";
    while sqlx::query_scalar::<_, i64>(removed).fetch_one(&db).await.unwrap() > 0 {
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    let path = format!("/files/{}", text(&again["id"]));
    assert_eq!(load(&cat, &path).await, (200, gif()));

    bob.patch(&one, json!({ "name": "Rave" })).await.ok(204);
    assert_eq!(cat.get(&all).await.ok(200)["gifs"][0]["name"], "Rave");
    // Removing one takes it out of the messages too.
    bob.delete(&one).await.ok(204);
    bob.delete(&one).await.ok(404);
    wait_until_empty(&server.files).await;
    assert_eq!(load(&cat, &path).await.0, 410);
    choose(&cat, &channel, &dance).await.ok(409);
    let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
    let entries = log["entries"].as_array().unwrap().iter();
    let actions: Vec<_> = entries
        .map(|entry| text(&entry["action"]))
        .filter(|action| action.starts_with("gif_"))
        .collect();
    assert_eq!(actions, ["gif_removed", "gif_renamed", "gif_added"]);
    assert!(!log.to_string().contains("dance") && !log.to_string().contains("Rave"));
}

#[sqlx::test]
async fn only_plain_gifs_that_fit_are_accepted(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    for name in ["", "a/b", "a\\b", "a\nb", &"x".repeat(61)] {
        send(&ann, &id, name, &gif()).await.ok(400);
    }
    let page = [&gif()[..], b"<script>"].concat();
    for file in [&b""[..], b"<html>", &page, &gif()[..40]] {
        send(&ann, &id, "dance", file).await.ok(400);
    }
    send(&ann, &id, "dance", &vec![7; 8_100_000]).await.ok(400);
    // There is room for 300 bytes.
    let count = 300 / gif().len();
    for _ in 0..count {
        add(&ann, &id, "dance").await;
    }
    send(&ann, &id, "dance", &gif()).await.ok(409);

    // Without the permission to share files, nobody sends one.
    let bob = server.join(&ann, &id, "bob").await;
    let any = text(&ann.get(&format!("/servers/{id}/gifs")).await.ok(200)["gifs"][0]["id"]);
    let path = format!("/channels/{channel}/overrides/members/{}", bob.id);
    ann.put(&path, json!({ "deny": ["attach_files"] })).await.ok(204);
    choose(&bob, &channel, &any).await.ok(403);
}

/// They are kept once, however often people send them, and take nothing from anyone's space.
#[sqlx::test]
async fn sending_one_takes_no_space(db: PgPool) {
    let server = TestServer::start_with_space(db, 100).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let dance = add(&ann, &id, "dance").await;
    for _ in 0..5 {
        let file = choose(&ann, &channel, &dance).await.ok(201);
        ann.post_message(&channel, json!({ "file_ids": [file["id"]] })).await.ok(201);
    }
    // More than 200 bytes together, which is all that one person has here.
    ann.announce(&channel, "a.txt", 100).await;
    ann.announce(&channel, "b.txt", 100).await;
    for _ in 0..18 {
        choose(&ann, &channel, &dance).await.ok(201);
    }
    choose(&ann, &channel, &dance).await.ok(409);
}
