//! How voices are sent in a voice channel.

use crate::common::{Client, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;

async fn sound_of(who: &Client, server_id: &str, channel: &str) -> Value {
    let details = who.get(&format!("/servers/{server_id}")).await.ok(200);
    let channels = details["channels"].as_array().unwrap();
    channels.iter().find(|c| c["id"] == json!(channel)).unwrap()["sound"].clone()
}

#[sqlx::test]
async fn is_chosen_with_the_channel_and_changed_later(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let channels = format!("/servers/{id}/channels");

    let normal = json!({ "mode": "voice", "kbps": 96 });
    let made = ann.post(&channels, json!({ "name": "Talk", "kind": "voice" })).await.ok(201);
    assert_eq!(made["sound"], normal);

    let music = json!({ "mode": "music", "kbps": 192 });
    let body = json!({ "name": "Jam", "kind": "voice", "sound": music });
    bob.post(&channels, body.clone()).await.ok(403);
    let made = ann.post(&channels, body).await.ok(201);
    assert_eq!(made["sound"], music);
    let jam = text(&made["id"]);
    assert_eq!(sound_of(&bob, &id, &jam).await, music);

    // Another change leaves it alone, and is no change of sound in the log.
    let path = format!("/channels/{jam}");
    ann.patch(&path, json!({ "name": "Band" })).await.ok(204);
    assert_eq!(sound_of(&bob, &id, &jam).await, music);
    let low = json!({ "mode": "music", "kbps": 32 });
    bob.patch(&path, json!({ "sound": low })).await.ok(403);
    ann.patch(&path, json!({ "sound": low })).await.ok(204);
    assert_eq!(sound_of(&bob, &id, &jam).await, low);

    let log = ann.get(&format!("/servers/{id}/log?action=channel_updated")).await.ok(200);
    let details: Vec<_> =
        log["entries"].as_array().unwrap().iter().map(|e| e["details"].clone()).collect();
    assert_eq!(
        details,
        [
            json!({ "sound_kbps": { "from": 192, "to": 32 } }),
            json!({ "name": { "from": "Jam", "to": "Band" } }),
        ]
    );
}

#[sqlx::test]
async fn is_refused_where_it_makes_no_sense(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, text_channel) = ann.create_server().await;
    let channels = format!("/servers/{id}/channels");
    let normal = json!({ "mode": "voice", "kbps": 96 });

    let body = json!({ "name": "notes", "kind": "text", "sound": normal });
    ann.post(&channels, body).await.ok(400);
    ann.patch(&format!("/channels/{text_channel}"), json!({ "sound": normal })).await.ok(400);

    for kbps in [i32::MIN, 0, 31, 257, i32::MAX] {
        let sound = json!({ "mode": "voice", "kbps": kbps });
        let body = json!({ "name": "Talk", "kind": "voice", "sound": sound });
        ann.post(&channels, body).await.ok(400);
    }
    for kbps in [32, 256] {
        let sound = json!({ "mode": "voice", "kbps": kbps });
        let body = json!({ "name": "Talk", "kind": "voice", "sound": sound });
        ann.post(&channels, body).await.ok(201);
    }
}
