//! The private room in which someone hears themselves back from the server.

use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{TestServer, text},
    permissions::claims_for,
    presence::{Media, device},
};

const CHECK: &str = "/me/sound-check";
/// Longer than it takes the server to look around.
const A_LOOK: Duration = Duration::from_millis(2500);

fn all() -> Value {
    json!(["CAMERA", "MICROPHONE", "SCREEN_SHARE", "SCREEN_SHARE_AUDIO"])
}

fn without_microphone() -> Value {
    json!(["CAMERA", "SCREEN_SHARE", "SCREEN_SHARE_AUDIO"])
}

/// What the first device in a room may send, in order.
fn sources(media: &Media, room: &str) -> Value {
    let mut sources = media.now(room)[0]["permission"]["can_publish_sources"].clone();
    sources.as_array_mut().unwrap().sort_by_key(|source| source.to_string());
    sources
}

async fn wait_for_sources(media: &Media, room: &str, wanted: Value) {
    for _ in 0..100 {
        if sources(media, room) == wanted {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert_eq!(sources(media, room), wanted);
}

#[sqlx::test]
async fn a_check_gets_a_room_of_its_own_with_two_ways_in(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let check = ann.post(CHECK, Value::Null).await.ok(200);

    let room = text(&check["room"]);
    assert!(room.starts_with("sound-check:"), "{room}");
    assert!(room.len() >= "sound-check:".len() + 32, "{room}");
    assert_eq!(check["seconds"], 60);
    assert!(text(&check["url"]).starts_with("ws"));
    let me = text(&device(&ann, json!([])).await["identity"]);

    for (token, ending, sends) in [("send_token", "send", true), ("hear_token", "hear", false)] {
        let claims = claims_for(&check[token], 60);
        assert_eq!(claims["sub"], json!(format!("{me}:check:{ending}")));
        assert_eq!(claims["name"], "");
        let sources = if sends { json!(["microphone"]) } else { json!([]) };
        assert_eq!(
            claims["video"],
            json!({
                "room": room, "roomJoin": true, "canSubscribe": !sends, "canPublish": sends,
                "canPublishData": false, "canPublishSources": sources,
            })
        );
    }
    // The media server lets in no third one.
    assert_eq!(media.made().len(), 1);
    assert_eq!(media.made()[0]["name"], json!(room));
    assert_eq!(media.made()[0]["max_participants"], 2);

    // It stays while the check runs, and is gone at once when it is over.
    tokio::time::sleep(A_LOOK).await;
    assert_eq!(media.names(), [room]);
    ann.delete(CHECK).await.ok(204);
    assert!(media.names().is_empty());
    ann.delete(CHECK).await.ok(204);
}

#[sqlx::test]
async fn nobody_gets_into_the_room_of_someone_else(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let anns = ann.post(CHECK, Value::Null).await.ok(200);
    let room = text(&anns["room"]);

    // Naming it brings nothing, and its name is not one of a channel.
    let bobs = bob.post(CHECK, json!({ "room": room })).await.ok(200);
    assert_ne!(bobs["room"], anns["room"]);
    for way in ["call", "share", "share-voice", "watch", "whisper"] {
        let answer = bob.post(&format!("/channels/{room}/{way}"), Value::Null).await;
        assert!((400..500).contains(&answer.status), "{way}: {}", answer.status);
    }
    // Nobody can end that of someone else either.
    bob.delete(CHECK).await.ok(204);
    assert_eq!(media.names(), [room]);

    let mut stranger = ann.clone();
    stranger.token = Some("made-up".into());
    stranger.post(CHECK, Value::Null).await.ok(401);
}

#[sqlx::test]
async fn a_new_check_of_a_device_ends_its_old_one(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let phone = server.sign_in("ann").await;
    let old = ann.post(CHECK, Value::Null).await.ok(200);
    let phones = room_of(&phone.post(CHECK, Value::Null).await.ok(200));
    let new = room_of(&ann.post(CHECK, Value::Null).await.ok(200));
    assert_ne!(text(&old["room"]), new);
    let mut left = [phones.as_str(), new.as_str()];
    left.sort_unstable();
    media.wait_for_rooms(&left).await;
}

fn room_of(check: &Value) -> String {
    text(&check["room"])
}

#[sqlx::test]
async fn rooms_without_a_running_check_go_away(db: PgPool) {
    let (media, url) = Media::start().await;
    // Left behind by a server that stopped, or made again with an old token.
    media.set(json!({ "sound-check:0123": [], "test": [] }));
    let server = TestServer::start_with_media(db, &url).await;
    media.wait_for_rooms(&["test"]).await;

    // Signing out ends a check too.
    let ann = server.admin("ann").await;
    ann.post(CHECK, Value::Null).await.ok(200);
    ann.post("/sign-out", Value::Null).await.ok(204);
    media.wait_for_rooms(&["test"]).await;
}

#[sqlx::test]
async fn the_call_does_not_get_the_microphone_during_a_check(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    let everyone = text(&ann.get(&format!("/servers/{id}")).await.ok(200)["roles"][0]["id"]);
    let bob = server.join(&ann, &id, "bob").await;
    let limit = format!("/channels/{lounge}/overrides/{everyone}");
    ann.put(&limit, json!({ "allow": ["use_camera", "share_screen", "share_sound"] }))
        .await
        .ok(204);
    let phone = server.sign_in("bob").await;
    let none = json!([]);
    let (bobs, phones) = (device(&bob, none.clone()).await, device(&phone, none).await);
    media.set(json!({ (lounge.as_str()): [bobs, phones] }));

    // The answer comes only once it is closed.
    bob.post(CHECK, Value::Null).await.ok(200);
    assert_eq!(sources(&media, &lounge), without_microphone());
    tokio::time::sleep(A_LOOK).await;
    assert_eq!(sources(&media, &lounge), without_microphone());
    // Another device of the same person goes on.
    let other = &media.now(&lounge)[1]["permission"]["can_publish_sources"];
    assert!(other.as_array().unwrap().contains(&json!("MICROPHONE")));

    bob.delete(CHECK).await.ok(204);
    wait_for_sources(&media, &lounge, all()).await;

    // Someone who is muted meanwhile does not get it back.
    bob.post(CHECK, Value::Null).await.ok(200);
    let mute = format!("/channels/{lounge}/call/members/{}/mute", bob.id);
    ann.put(&mute, Value::Null).await.ok(204);
    bob.delete(CHECK).await.ok(204);
    tokio::time::sleep(A_LOOK).await;
    let now = sources(&media, &lounge);
    assert!(!now.as_array().unwrap().contains(&json!("MICROPHONE")), "{now}");
}

#[sqlx::test]
async fn joining_a_call_ends_the_check(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    ann.post(CHECK, Value::Null).await.ok(200);
    ann.post(&format!("/channels/{lounge}/call"), Value::Null).await.ok(200);
    media.wait_for_rooms(&[]).await;
}

#[sqlx::test]
async fn there_is_no_check_without_a_media_server(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    media.fail();
    ann.post(CHECK, Value::Null).await.ok(503);
    media.set(json!({}));
    tokio::time::sleep(A_LOOK).await;
    assert!(media.names().is_empty());
}
