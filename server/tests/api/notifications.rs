use crate::common::TestServer;
use serde_json::{Value, json};
use sqlx::PgPool;

#[sqlx::test]
async fn settings_follow_a_person_between_devices(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let phone = server.sign_in("bob").await;
    let start = json!({ "do_not_disturb": false, "accepts_pokes": true, "event_reminders": true, "servers": { &id: "mentions" }, "channels": {}, "muted_servers": [], "muted_channels": [], "stream_follows": [] });
    assert_eq!(phone.get("/me/notifications").await.ok(200), start);

    let mut live = phone.live(json!({})).await;
    let mut other = ann.live(json!({})).await;
    live.next_of("ready").await;
    other.next_of("ready").await;
    let channel_path = format!("/channels/{channel}/notifications");
    for (path, body) in [
        ("/me/do-not-disturb".to_owned(), json!({ "on": true })),
        (format!("/servers/{id}/notifications"), json!({ "level": "nothing" })),
        (channel_path.clone(), json!({ "level": "mentions" })),
        (channel_path.clone(), json!({ "level": "all" })),
    ] {
        bob.put(&path, body).await.ok(204);
        live.next_of("notifications_changed").await;
    }
    let changed = json!({
        "do_not_disturb": true, "accepts_pokes": true, "event_reminders": true, "servers": { &id: "nothing" }, "channels": { &channel: "all" },
        "muted_servers": [], "muted_channels": [], "stream_follows": []
    });
    assert_eq!(phone.get("/me/notifications").await.ok(200), changed);

    bob.put(&channel_path, json!({ "level": null })).await.ok(204);
    assert_eq!(phone.get("/me/notifications").await.ok(200)["channels"], json!({}));

    // None of it reached anyone else.
    assert_eq!(ann.get("/me/notifications").await.ok(200), start);
    ann.say(&channel, "hello").await;
    assert_eq!(other.next().await["kind"], "message_created");
}

#[sqlx::test]
async fn a_mute_leaves_the_levels_for_afterwards(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut live = server.sign_in("bob").await.live(json!({})).await;
    live.next_of("ready").await;
    let level = format!("/channels/{channel}/notifications");
    let (one, all) = (format!("{level}/mute"), format!("/servers/{id}/notifications/mute"));
    let kept = async || {
        let now = bob.get("/me/notifications").await.ok(200);
        (now["channels"].clone(), now["muted_channels"].clone(), now["muted_servers"].clone())
    };

    // A muted channel can follow its server, and its level can change meanwhile.
    bob.put(&one, json!({ "on": true })).await.ok(204);
    live.next_of("notifications_changed").await;
    assert_eq!(kept().await, (json!({}), json!([&channel]), json!([])));
    bob.put(&level, json!({ "level": "all" })).await.ok(204);
    bob.put(&all, json!({ "on": true })).await.ok(204);
    assert_eq!(kept().await, (json!({ &channel: "all" }), json!([&channel]), json!([&id])));

    bob.put(&one, json!({ "on": false })).await.ok(204);
    assert_eq!(kept().await, (json!({ &channel: "all" }), json!([]), json!([&id])));
    bob.put(&one, json!({ "on": true })).await.ok(204);
    bob.put(&level, json!({ "level": null })).await.ok(204);
    bob.put(&all, json!({ "on": false })).await.ok(204);
    assert_eq!(kept().await, (json!({}), json!([&channel]), json!([])));

    // Only for whoever asked, and only where they are.
    assert_eq!(ann.get("/me/notifications").await.ok(200)["muted_channels"], json!([]));
    bob.put(&one, json!({})).await.ok(400);
    bob.put(&all, json!({ "on": true })).await.ok(204);
    bob.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    assert_eq!(kept().await, (json!({}), json!([]), json!([])));
    bob.put(&one, json!({ "on": true })).await.ok(404);
    bob.put(&all, json!({ "on": true })).await.ok(404);
}

#[sqlx::test]
async fn leaving_forgets_the_settings_for_that_server(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let path = format!("/channels/{channel}/notifications");
    bob.put(&path, json!({ "level": "all" })).await.ok(204);
    bob.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    let left = bob.get("/me/notifications").await.ok(200);
    assert_eq!((&left["servers"], &left["channels"]), (&json!({}), &json!({})));

    // From here on it is somebody else's server.
    bob.put(&path, json!({ "level": "all" })).await.ok(404);
    let path = format!("/servers/{id}/notifications");
    bob.put(&path, json!({ "level": "all" })).await.ok(404);
}

#[sqlx::test]
async fn hidden_channels_and_unknown_levels_are_refused(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let path = format!("/channels/{channel}/notifications");
    bob.put(&path, json!({ "level": "loud" })).await.ok(400);
    bob.put(&format!("/servers/{id}/notifications"), json!({ "level": null })).await.ok(400);

    let roles = ann.get(&format!("/servers/{id}")).await.ok(200)["roles"].clone();
    let everyone = roles[0]["id"].as_str().unwrap();
    let hide = json!({ "deny": ["view_channel"] });
    let reply = ann.put(&format!("/channels/{channel}/overrides/{everyone}"), hide).await;
    assert!(reply.status < 300, "{}", reply.body);
    bob.put(&path, json!({ "level": "all" })).await.ok(404);
    bob.put(&format!("{path}/mute"), json!({ "on": true })).await.ok(404);
    server.anyone().get("/me/notifications").await.ok(401);
    assert_eq!(ann.put(&path, Value::Null).await.status, 400);
}
