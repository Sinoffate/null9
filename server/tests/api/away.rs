//! The channel for people who are away. Their own apps do the moving.

use crate::common::{TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;

#[sqlx::test]
async fn it_is_off_until_a_manager_chooses_a_channel(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, general) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    ann.give_role(&id, &cat, json!(["manage_server"])).await;
    let path = format!("/servers/{id}");
    let seen = async || bob.get(&path).await.ok(200)["away"].clone();
    assert_eq!(seen().await, Value::Null);

    let lounge = ann.voice_channel(&id).await;
    let wanted = json!({ "channel_id": lounge, "minutes": 15 });
    bob.patch(&path, json!({ "away": wanted })).await.ok(403);
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    cat.patch(&path, json!({ "away": wanted })).await.ok(204);
    live.next_of("server_updated").await;
    assert_eq!(seen().await, wanted);
    // Other changes leave it alone.
    cat.patch(&path, json!({ "name": "New" })).await.ok(204);
    assert_eq!(seen().await, wanted);

    let (other, _) = ann.create_server().await;
    let elsewhere = ann.voice_channel(&other).await;
    let missing = json!(uuid::Uuid::now_v7());
    for channel in [json!(general), json!(elsewhere), missing] {
        let body = json!({ "away": { "channel_id": channel, "minutes": 15 } });
        ann.patch(&path, body).await.ok(400);
    }
    for minutes in [4, 1441] {
        let body = json!({ "away": { "channel_id": lounge, "minutes": minutes } });
        ann.patch(&path, body).await.ok(400);
    }
    let group = ann.post(&format!("{path}/groups"), json!({ "name": "g" })).await.ok(201);
    let made = json!({ "name": "x", "kind": "voice", "group_id": group["id"], "temporary": {} });
    let made = ann.post(&format!("{path}/channels"), made).await.ok(201);
    let body = json!({ "away": { "channel_id": made["id"], "minutes": 15 } });
    ann.patch(&path, body).await.ok(400);
    assert_eq!(seen().await, wanted);

    cat.patch(&path, json!({ "away": null })).await.ok(204);
    assert_eq!(seen().await, Value::Null);
    // A server that has one can still be deleted.
    cat.patch(&path, json!({ "away": wanted })).await.ok(204);
    ann.delete_server(&id).await.ok(204);
}

#[sqlx::test]
async fn a_hidden_or_deleted_channel_looks_like_none(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    ann.give_role(&id, &bob, json!(["manage_server", "view_log"])).await;
    let path = format!("/servers/{id}");
    let details = ann.get(&path).await.ok(200);
    let everyone = &details["roles"].as_array().unwrap().iter().find(|r| r["position"] == 0);
    let deny = json!([{ "role_id": everyone.unwrap()["id"], "deny": ["view_channel"] }]);
    let hidden = json!({ "name": "AFK", "kind": "voice", "overrides": deny });
    let hidden = text(&ann.post(&format!("{path}/channels"), hidden).await.ok(201)["id"]);
    let lounge = ann.voice_channel(&id).await;

    let to = |channel: &str| json!({ "away": { "channel_id": channel, "minutes": 5 } });
    let missing = to(&uuid::Uuid::now_v7().to_string());
    let missing = bob.patch(&path, missing).await.ok(400);
    assert_eq!(bob.patch(&path, to(&hidden)).await.ok(400), missing);
    ann.patch(&path, to(&lounge)).await.ok(204);
    ann.patch(&path, to(&hidden)).await.ok(204);
    // Saving the same again adds nothing to the log.
    ann.patch(&path, to(&hidden)).await.ok(204);
    assert_eq!(ann.get(&path).await.ok(200)["away"], to(&hidden)["away"]);
    assert_eq!(bob.get(&path).await.ok(200)["away"], Value::Null);
    let logged = async |who: &crate::common::Client| -> Vec<Value> {
        let page = who.get(&format!("{path}/log")).await.ok(200);
        let entries = page["entries"].as_array().unwrap().iter().rev();
        entries
            .filter(|e| text(&e["action"]).starts_with("away"))
            .map(|e| json!([e["action"], e["channel_id"], e["details"]]))
            .collect()
    };
    let (set, unset) = ("away_channel_set", "away_channel_unset");
    let first = json!([set, lounge, { "minutes": 5 }]);
    let then = json!([unset, lounge, {}]);
    assert_eq!(logged(&bob).await, [first.clone(), then.clone()]);
    assert_eq!(logged(&ann).await, [first, then, json!([set, hidden, { "minutes": 5 }])]);

    // Deleting it turns this off, and only administrators hear why.
    ann.delete(&format!("/channels/{hidden}")).await.ok(204);
    let left = json!({ "channel_id": null, "minutes": 5 });
    assert_eq!(ann.get(&path).await.ok(200)["away"], left);
    assert_eq!(bob.get(&path).await.ok(200)["away"], Value::Null);
}
