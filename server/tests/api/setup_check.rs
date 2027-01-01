//! What a host's app asks for to find out whether others can reach the server.

use std::time::Duration;

use axum::http::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, Reply, TestServer, text},
    permissions::claims_for,
    presence::{Media, device},
};

const CHECK: &str = "/me/setup-check";
const UPLOAD: &str = "/me/setup-check/upload";
/// Longer than it takes the server to look around.
const A_LOOK: Duration = Duration::from_millis(2500);

async fn start(client: &Client) -> Reply {
    client.post(CHECK, Value::Null).await
}

/// How much arrives.
async fn measure(client: &Client) -> usize {
    let answer = client.raw(Method::POST, UPLOAD).send().await.unwrap();
    assert_eq!(answer.status(), 200);
    assert_eq!(answer.headers()["content-type"], "application/octet-stream");
    answer.bytes().await.unwrap().len()
}

#[sqlx::test]
async fn only_hosts_get_anything(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    bob.get(CHECK).await.ok(403);
    start(&bob).await.ok(403);
    bob.post(UPLOAD, Value::Null).await.ok(403);
    bob.delete(CHECK).await.ok(204);
    assert!(media.made().is_empty());

    let mut stranger = ann.clone();
    stranger.token = Some("made-up".into());
    stranger.get(CHECK).await.ok(401);
    start(&stranger).await.ok(401);
    stranger.post(UPLOAD, Value::Null).await.ok(401);
}

#[sqlx::test]
async fn it_says_from_where_the_app_comes(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    for (address, from) in
        [("198.51.100.7", "outside"), ("192.168.1.20", "same_house"), ("100.101.2.3", "tailscale")]
    {
        let found = ann.send_from(address, Method::GET, CHECK, None).await.ok(200);
        assert_eq!(found, json!({ "from": from, "in_calls": 0 }));
    }
}

#[sqlx::test]
async fn it_says_how_many_are_in_calls(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    media.set(json!({ (lounge.as_str()): [device(&bob, json!([])).await] }));
    tokio::time::sleep(A_LOOK).await;
    assert_eq!(ann.get(CHECK).await.ok(200)["in_calls"], 1);
}

#[sqlx::test]
async fn a_check_gets_a_room_that_carries_neither_sound_nor_pictures(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let check = start(&ann).await.ok(200);
    assert_eq!(check["seconds"], 90);
    let call = &check["call"];
    let room = text(&call["room"]);
    assert!(room.starts_with("setup-check:"), "{room}");
    assert!(room.len() >= "setup-check:".len() + 32, "{room}");
    assert!(text(&call["url"]).starts_with("ws"));

    let me = text(&device(&ann, json!([])).await["identity"]);
    for (token, ending, sends) in [("send_token", "send", true), ("hear_token", "hear", false)] {
        let claims = claims_for(&call[token], 60);
        assert_eq!(claims["sub"], json!(format!("{me}:setup:{ending}")));
        assert_eq!(claims["name"], "");
        assert_eq!(
            claims["video"],
            json!({
                "room": room, "roomJoin": true, "canSubscribe": !sends, "canPublish": false,
                "canPublishData": sends, "canPublishSources": [],
            })
        );
    }
    // The media server lets in no third one.
    assert_eq!(media.made().len(), 1);
    assert_eq!(media.made()[0]["max_participants"], 2);

    // It stays while the check runs, and is gone at once when it is over.
    tokio::time::sleep(A_LOOK).await;
    assert_eq!(media.names(), [room]);
    ann.delete(CHECK).await.ok(204);
    assert!(media.names().is_empty());
    ann.delete(CHECK).await.ok(204);
}

#[sqlx::test]
async fn rooms_without_a_running_check_go_away(db: PgPool) {
    let (media, url) = Media::start().await;
    media.set(json!({ "setup-check:0123": [], "test": [] }));
    let server = TestServer::start_with_media(db, &url).await;
    media.wait_for_rooms(&["test"]).await;
    let ann = server.admin("ann").await;
    start(&ann).await.ok(200);
    ann.post("/sign-out", Value::Null).await.ok(204);
    media.wait_for_rooms(&["test"]).await;
}

#[sqlx::test]
async fn the_microphone_of_a_call_stays_as_it_is(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    let anns = device(&ann, json!(["MICROPHONE", "CAMERA", "SCREEN_SHARE", "SCREEN_SHARE_AUDIO"]));
    media.set(json!({ (lounge.as_str()): [anns.await] }));
    tokio::time::sleep(A_LOOK).await;
    let before = media.now(&lounge);
    start(&ann).await.ok(200);
    tokio::time::sleep(A_LOOK).await;
    assert_eq!(media.now(&lounge), before);
}

#[sqlx::test]
async fn without_the_media_server_the_rest_can_still_be_checked(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    media.fail();
    assert_eq!(start(&ann).await.ok(200)["call"], Value::Null);
    assert_eq!(measure(&ann).await, 10_000_000);
}

#[sqlx::test]
async fn each_check_measures_the_upload_once(db: PgPool) {
    let (_media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    ann.post(UPLOAD, Value::Null).await.ok(409);
    start(&ann).await.ok(200);
    assert_eq!(measure(&ann).await, 10_000_000);
    ann.post(UPLOAD, Value::Null).await.ok(409);
    ann.delete(CHECK).await.ok(204);
    ann.post(UPLOAD, Value::Null).await.ok(409);
}

#[sqlx::test]
async fn too_many_in_a_row_have_a_pause(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let phone = server.sign_in("ann").await;
    for _ in 0..3 {
        start(&ann).await.ok(200);
    }
    let refused = start(&phone).await.ok(429);
    assert_eq!(refused["error"]["code"], "too_many_requests");
    let wait = refused["error"]["wait_seconds"].as_i64().unwrap();
    assert!((110..=120).contains(&wait), "{wait}");
}
