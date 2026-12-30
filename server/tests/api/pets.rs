//! The creature that can live in a voice channel. How it grows is tested in `src/pets.rs`.

use crate::common::{Client, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;

async fn pet_in(who: &Client, server_id: &str, channel: &str) -> Value {
    let details = who.get(&format!("/servers/{server_id}")).await.ok(200);
    let channels = details["channels"].as_array().unwrap();
    channels.iter().find(|c| c["id"] == json!(channel)).unwrap()["pet"].clone()
}

#[sqlx::test]
async fn it_comes_only_when_someone_who_can_change_the_channel_adds_it(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let lounge = ann.voice_channel(&id).await;
    let path = format!("/channels/{lounge}/pet");
    assert_eq!(pet_in(&bob, &id, &lounge).await, Value::Null);

    let fox = json!({ "name": " Rusty ", "kind": "fox" });
    bob.put(&path, fox.clone()).await.ok(403);
    bob.delete(&path).await.ok(403);
    ann.delete(&path).await.ok(404);
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    ann.put(&path, fox.clone()).await.ok(204);
    live.next_of("channels_changed").await;
    let new = json!({ "name": "Rusty", "kind": "fox", "game_nights": 0 });
    assert_eq!(pet_in(&bob, &id, &lounge).await, new);

    // Another name is still the same pet.
    sqlx::query("UPDATE channel_pets SET game_nights = 7").execute(&db).await.unwrap();
    ann.put(&path, json!({ "name": "Rust", "kind": "fox" })).await.ok(204);
    let renamed = json!({ "name": "Rust", "kind": "fox", "game_nights": 7 });
    assert_eq!(pet_in(&bob, &id, &lounge).await, renamed);
    ann.put(&path, json!({ "name": "Rust", "kind": "red_panda" })).await.ok(409);
    // Saving the same again adds nothing to the log.
    ann.put(&path, json!({ "name": "Rust", "kind": "fox" })).await.ok(204);

    ann.delete(&path).await.ok(204);
    assert_eq!(pet_in(&bob, &id, &lounge).await, Value::Null);
    // The next one starts from the beginning.
    ann.put(&path, fox).await.ok(204);
    assert_eq!(pet_in(&bob, &id, &lounge).await, new);

    let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
    let entries = log["entries"].as_array().unwrap().iter().rev();
    let logged: Vec<Value> = entries
        .filter(|e| text(&e["action"]).starts_with("pet_"))
        .map(|e| {
            assert_eq!((&e["channel_id"], &e["actor_id"]), (&json!(lounge), &json!(ann.id)));
            json!([e["action"], e["details"]])
        })
        .collect();
    let added = json!(["pet_added", { "name": "Rusty", "kind": "fox" }]);
    let changed = json!(["pet_updated", { "name": { "from": "Rusty", "to": "Rust" } }]);
    let removed = json!(["pet_removed", { "name": "Rust", "kind": "fox", "game_nights": 7 }]);
    assert_eq!(logged, [added.clone(), changed, removed, added]);

    // A channel that has one can still be deleted.
    ann.delete(&format!("/channels/{lounge}")).await.ok(204);
}

#[sqlx::test]
async fn it_is_refused_where_it_makes_no_sense(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, general) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    let fox = json!({ "name": "Rusty", "kind": "fox" });
    ann.put(&format!("/channels/{general}/pet"), fox.clone()).await.ok(400);
    ann.put(&format!("/channels/{}/pet", uuid::Uuid::now_v7()), fox.clone()).await.ok(404);

    // This one would go away with everything the pet had become.
    let group = ann.post(&format!("/servers/{id}/groups"), json!({ "name": "g" })).await.ok(201);
    let made = json!({ "name": "x", "kind": "voice", "group_id": group["id"], "temporary": {} });
    let made = ann.post(&format!("/servers/{id}/channels"), made).await.ok(201);
    ann.put(&format!("/channels/{}/pet", text(&made["id"])), fox).await.ok(409);

    let path = format!("/channels/{lounge}/pet");
    // It would never grow in the away channel.
    let away = json!({ "away": { "channel_id": lounge, "minutes": 15 } });
    ann.patch(&format!("/servers/{id}"), away).await.ok(204);
    ann.put(&path, json!({ "name": "Rusty", "kind": "fox" })).await.ok(409);
    ann.patch(&format!("/servers/{id}"), json!({ "away": null })).await.ok(204);
    for name in ["", " ", "a\u{202e}b", &"x".repeat(31)] {
        ann.put(&path, json!({ "name": name, "kind": "fox" })).await.ok(400);
    }
    for kind in ["", "Fox", "a b", "fox1", &"x".repeat(21)] {
        ann.put(&path, json!({ "name": "Rusty", "kind": kind })).await.ok(400);
    }
    assert_eq!(pet_in(&ann, &id, &lounge).await, Value::Null);
}

#[sqlx::test]
async fn nobody_learns_of_one_in_a_hidden_channel(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    ann.give_role(&id, &bob, json!(["manage_channels", "view_log"])).await;
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let roles = details["roles"].as_array().unwrap();
    let everyone = &roles.iter().find(|r| r["position"] == 0).unwrap()["id"];
    let deny = json!([{ "role_id": everyone, "deny": ["view_channel"] }]);
    let hidden = json!({ "name": "Secret", "kind": "voice", "overrides": deny });
    let hidden = ann.post(&format!("/servers/{id}/channels"), hidden).await.ok(201);
    let path = format!("/channels/{}/pet", text(&hidden["id"]));
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    ann.put(&path, json!({ "name": "Rusty", "kind": "fox" })).await.ok(204);

    // Not even that something changed.
    ann.patch(&format!("/servers/{id}"), json!({ "name": "New" })).await.ok(204);
    live.next_of("server_updated").await;

    bob.put(&path, json!({ "name": "Mine", "kind": "fox" })).await.ok(404);
    bob.delete(&path).await.ok(404);
    let seen = bob.get(&format!("/servers/{id}")).await.ok(200).to_string();
    let log = bob.get(&format!("/servers/{id}/log")).await.ok(200).to_string();
    assert!(!seen.contains("Rusty") && !log.contains("Rusty"));
}
