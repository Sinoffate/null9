//! Slow mode: how often each person can write in a channel.

use crate::{
    common::{Client, Reply, TestServer, text},
    gifs,
};
use serde_json::{Value, json};
use sqlx::PgPool;

async fn slow(who: &Client, channel: &str, seconds: Value) -> Reply {
    who.patch(&format!("/channels/{channel}"), json!({ "slow_mode_seconds": seconds })).await
}

async fn channel_of(who: &Client, server_id: &str, channel: &str) -> Value {
    let details = who.get(&format!("/servers/{server_id}")).await.ok(200);
    let channels = details["channels"].as_array().unwrap();
    channels.iter().find(|c| c["id"] == json!(channel)).unwrap().clone()
}

/// As if this much time had gone by since everyone wrote.
async fn pass(server: &TestServer, seconds: i32) {
    sqlx::query("UPDATE slow_mode_writes SET at = at - make_interval(secs => $1)")
        .bind(seconds)
        .execute(&server.db)
        .await
        .unwrap();
}

/// Checks that it was refused for slow mode, and returns how many seconds are left.
#[track_caller]
fn wait_in(reply: Reply) -> i64 {
    let error = &reply.ok(429)["error"];
    assert_eq!(error["code"], "slow_mode");
    error["wait_seconds"].as_i64().unwrap()
}

#[sqlx::test]
async fn each_person_writes_once_in_a_while(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let root = ann.say(&channel, "hello").await;
    // Off at first.
    bob.say(&channel, "one").await;
    bob.say(&channel, "two").await;
    slow(&ann, &channel, json!(30)).await.ok(204);

    // What came before it was turned on does not count.
    bob.say(&channel, "three").await;
    let refused = bob.post_message(&channel, json!({ "body": "four" })).await;
    let message = text(&refused.body["error"]["message"]);
    assert!(message.starts_with("Slow mode is on in this channel. You can write again in "));
    assert!((25..=30).contains(&wait_in(refused)));
    // Replies count too, and nobody holds up anyone else.
    let reply = json!({ "body": "reply", "thread_root_id": root["id"] });
    wait_in(bob.post_message(&channel, reply.clone()).await);
    cat.post_message(&channel, reply).await.ok(201);
    wait_in(cat.post_message(&channel, json!({ "body": "x" })).await);
    // It holds for one channel.
    let body = json!({ "name": "other", "kind": "text" });
    let other = ann.post(&format!("/servers/{id}/channels"), body).await.ok(201);
    bob.say(&text(&other["id"]), "here").await;

    // Being refused does not start the time again.
    pass(&server, 31).await;
    bob.say(&channel, "four").await;
    // Turning it off counts at once.
    slow(&ann, &channel, json!(0)).await.ok(204);
    bob.say(&channel, "five").await;
}

#[sqlx::test]
async fn lasts_across_devices_restarts_and_leaving(db: PgPool) {
    let mut server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    slow(&ann, &channel, json!(21600)).await.ok(204);
    let (phone, desktop) = (server.sign_in("bob").await, bob.clone());
    let (a, b) = tokio::join!(
        phone.post_message(&channel, json!({ "body": "phone" })),
        desktop.post_message(&channel, json!({ "body": "desktop" }))
    );
    let mut statuses = [a.status, b.status];
    statuses.sort();
    assert_eq!(statuses, [201, 429]);

    server.stop().await;
    let server = TestServer::start(db).await;
    let (ann, bob) = (ann.on(&server), bob.on(&server));
    wait_in(bob.post_message(&channel, json!({ "body": "x" })).await);
    // The app of another device knows how long to count down.
    let seen = channel_of(&phone.on(&server), &id, &channel).await;
    assert_eq!(seen["slow_mode_seconds"], 21600);
    assert!((21590..=21600).contains(&seen["slow_mode_wait"].as_i64().unwrap()));

    // Deleting the message or coming back does not help.
    let page = bob.get(&format!("/channels/{channel}/messages")).await.ok(200);
    bob.delete(&format!("/messages/{}", text(&page["messages"][0]["id"]))).await.ok(204);
    wait_in(bob.post_message(&channel, json!({ "body": "x" })).await);
    bob.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    let invite = ann.invite(&id).await;
    bob.post("/invites/accept", json!({ "code": invite })).await.ok(200);
    wait_in(bob.post_message(&channel, json!({ "body": "x" })).await);

    // The server forgets when they wrote once it can't matter any more.
    null9_server::events::clean_up_once(&server.db).await.unwrap();
    let count = "SELECT count(*) FROM slow_mode_writes";
    assert_eq!(sqlx::query_scalar::<_, i64>(count).fetch_one(&server.db).await.unwrap(), 1);
    pass(&server, 21601).await;
    assert_eq!(channel_of(&bob, &id, &channel).await["slow_mode_wait"], 0);
    null9_server::events::clean_up_once(&server.db).await.unwrap();
    assert_eq!(sqlx::query_scalar::<_, i64>(count).fetch_one(&server.db).await.unwrap(), 0);
}

#[sqlx::test]
async fn sending_again_after_a_lost_answer_is_not_refused(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    slow(&ann, &channel, json!(60)).await.ok(204);
    let message = json!({ "body": "once", "nonce": uuid::Uuid::new_v4() });
    let sent = bob.post_message(&channel, message.clone()).await.ok(201);
    let again = bob.post_message(&channel, message).await.ok(200);
    assert_eq!(sent["id"], again["id"]);
    // Something refused for another reason does not count as writing.
    pass(&server, 61).await;
    let nowhere = json!({ "body": "x", "file_ids": [uuid::Uuid::new_v4()] });
    bob.post_message(&channel, nowhere).await.ok(400);
    bob.say(&channel, "next").await;
    // Editing is free.
    let path = format!("/messages/{}", text(&sent["id"]));
    bob.patch(&path, json!({ "body": "better" })).await.ok(200);
}

#[sqlx::test]
async fn holds_for_files_before_they_are_uploaded(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    slow(&ann, &channel, json!(60)).await.ok(204);
    // Several files for one message.
    let files =
        [bob.announce(&channel, "a.txt", 3).await, bob.announce(&channel, "b.txt", 3).await];
    for file in &files {
        assert_eq!(bob.upload(file, b"abc".to_vec()).await, 204);
    }
    bob.post_message(&channel, json!({ "file_ids": files })).await.ok(201);
    let body = json!({ "name": "c.txt", "size": 3 });
    let path = format!("/channels/{channel}/files");
    wait_in(bob.post(&path, body.clone()).await);
    let gif = json!({ "gif_id": gifs::add(&ann, &id, "dance").await });
    wait_in(bob.post(&format!("/channels/{channel}/gifs"), gif).await);
    ann.announce(&channel, "d.txt", 3).await;
    pass(&server, 61).await;
    bob.post(&path, body).await.ok(201);
}

#[sqlx::test]
async fn who_manages_messages_sets_it_and_is_not_slowed(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let path = format!("/channels/{channel}");
    slow(&bob, &channel, json!(30)).await.ok(403);
    // Managing the channel is something else.
    ann.give_role(&id, &cat, json!(["manage_channels"])).await;
    slow(&cat, &channel, json!(30)).await.ok(403);
    cat.patch(&path, json!({ "topic": "News", "slow_mode_seconds": 0 })).await.ok(204);

    slow(&ann, &channel, json!(30)).await.ok(204);
    bob.say(&channel, "one").await;
    ann.give_role(&id, &bob, json!(["manage_messages"])).await;
    assert_eq!(channel_of(&bob, &id, &channel).await["slow_mode_wait"], 0);
    bob.say(&channel, "two").await;
    slow(&bob, &channel, json!(60)).await.ok(204);
    slow(&bob, &channel, json!(60)).await.ok(204);
    bob.patch(&path, json!({ "name": "mine", "slow_mode_seconds": 60 })).await.ok(403);
    bob.say(&channel, "three").await;

    // Another change leaves it alone.
    cat.patch(&path, json!({ "topic": "Old news" })).await.ok(204);
    assert_eq!(channel_of(&cat, &id, &channel).await["slow_mode_seconds"], 60);

    let log = ann.get(&format!("/servers/{id}/log?action=channel_updated")).await.ok(200);
    let changes: Vec<_> = log["entries"]
        .as_array()
        .unwrap()
        .iter()
        .filter_map(|e| e["details"].get("slow_mode_seconds").cloned())
        .collect();
    assert_eq!(changes, [json!({ "from": 30, "to": 60 }), json!({ "from": 0, "to": 30 })]);
}

#[sqlx::test]
async fn lasts_from_5_seconds_to_6_hours(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    for seconds in [i32::MIN, -1, 1, 4, 21601, i32::MAX] {
        slow(&ann, &channel, json!(seconds)).await.ok(400);
    }
    for seconds in [5, 21600, 0] {
        slow(&ann, &channel, json!(seconds)).await.ok(204);
        let seen = channel_of(&ann, &id, &channel).await;
        assert_eq!(seen["slow_mode_seconds"], seconds);
    }
}
