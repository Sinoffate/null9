//! Saving a copy of a channel: how much it is, and the line that tells the channel first.

use crate::common::{Client, PASSWORD, Reply, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

async fn announce(who: &Client, channel: &str, nonce: Uuid) -> Reply {
    who.post(&format!("/channels/{channel}/copy"), json!({ "nonce": nonce })).await
}

async fn size(who: &Client, channel: &str, wanted: &str) -> Value {
    who.get(&format!("/channels/{channel}/copy{wanted}")).await.ok(200)
}

async fn let_save(ann: &Client, channel: &str, who: &Client) {
    let own = format!("/channels/{channel}/overrides/members/{}", who.id);
    ann.put(&own, json!({ "allow": ["save_copies"], "knows_parts": true })).await.ok(204);
}

/// Sends a file of this many bytes, in a thread if there is a root.
async fn share(who: &Client, channel: &str, name: &str, bytes: usize, root: Option<&str>) {
    let file = who.announce(channel, name, bytes).await;
    assert_eq!(who.upload(&file, vec![0; bytes]).await, 204);
    let message = json!({ "file_ids": [file], "thread_root_id": root });
    who.post_message(channel, message).await.ok(201);
}

/// Moves a message into the past.
async fn sent_at(db: &PgPool, message: &Value, at: &str) {
    sqlx::query("UPDATE messages SET created_at = $2::text::timestamptz WHERE id = $1::text::uuid")
        .bind(text(&message["id"]))
        .bind(at)
        .execute(db)
        .await
        .unwrap();
}

#[sqlx::test]
async fn the_channel_and_the_log_are_told(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200)["has_copies"], true);
    let plain = ann.say(&channel, "Saved a copy of this channel").await;
    assert_eq!(plain.get("saved_copy"), None);
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;

    let line = announce(&ann, &channel, Uuid::new_v4()).await.ok(201);
    assert_eq!(line["saved_copy"], true);
    assert_eq!(line["author_id"], json!(ann.id));
    // For an app that doesn't know such lines.
    assert_eq!(line["body"], "Saved a copy of this channel");
    let event = live.next_of("message_created").await;
    assert_eq!(event["message"]["id"], line["id"]);
    assert_eq!(event["message"]["saved_copy"], true);
    let list = bob.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert_eq!(list["messages"][1]["saved_copy"], true);

    let log = ann.get(&format!("/servers/{id}/log?action=channel_copied")).await.ok(200);
    let entries = log["entries"].as_array().unwrap();
    assert_eq!(entries.len(), 1);
    assert_eq!(entries[0]["actor_id"], json!(ann.id));
    assert_eq!(entries[0]["channel_id"], json!(channel));
    assert_eq!(entries[0]["details"], json!({}));
}

#[sqlx::test]
async fn asking_again_tells_nobody_twice(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let nonce = Uuid::new_v4();
    let first = announce(&ann, &channel, nonce).await.ok(201);
    assert_eq!(announce(&ann, &channel, nonce).await.ok(200)["id"], first["id"]);
    let log = ann.get(&format!("/servers/{id}/log?action=channel_copied")).await.ok(200);
    assert_eq!(log["entries"].as_array().unwrap().len(), 1);

    // An ordinary message with that nonce told nobody about a copy.
    let used = Uuid::new_v4();
    let path = format!("/channels/{channel}/messages");
    ann.post(&path, json!({ "body": "hi", "nonce": used })).await.ok(201);
    announce(&ann, &channel, used).await.ok(409);
    let other = json!({ "name": "other", "kind": "text" });
    let other = ann.post(&format!("/servers/{id}/channels"), other).await.ok(201);
    announce(&ann, &text(&other["id"]), nonce).await.ok(409);
}

#[sqlx::test]
async fn it_takes_the_permission_and_seeing_the_channel(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let path = format!("/channels/{channel}/copy");
    announce(&bob, &channel, Uuid::new_v4()).await.ok(403);
    bob.get(&path).await.ok(403);

    let_save(&ann, &channel, &bob).await;
    bob.get(&path).await.ok(200);
    // Even where he may not write: the channel has to learn of it.
    let own = format!("/channels/{channel}/overrides/members/{}", bob.id);
    let silent = json!({ "allow": ["save_copies"], "deny": ["send_messages"],
        "knows_parts": true });
    ann.put(&own, silent).await.ok(204);
    announce(&bob, &channel, Uuid::new_v4()).await.ok(201);

    ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
    announce(&bob, &channel, Uuid::new_v4()).await.ok(404);
    bob.get(&path).await.ok(404);

    let voice = ann.voice_channel(&id).await;
    announce(&ann, &voice, Uuid::new_v4()).await.ok(409);
    ann.get(&format!("/channels/{voice}/copy")).await.ok(409);
}

#[sqlx::test]
async fn nobody_changes_or_removes_the_line(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let line = announce(&ann, &channel, Uuid::new_v4()).await.ok(201);
    let path = format!("/messages/{}", text(&line["id"]));
    ann.patch(&path, json!({ "body": "Nothing happened" })).await.ok(403);
    ann.delete(&path).await.ok(403);
    // Whoever handles a report could hide the line.
    let report = json!({ "message_id": line["id"], "reason": "spam" });
    bob.post(&format!("/servers/{id}/reports"), report).await.ok(403);
    let now = ann.get(&path).await.ok(200);
    assert_eq!((&now["saved_copy"], &now["deleted"]), (&json!(true), &json!(false)));
}

#[sqlx::test]
async fn deleting_many_at_once_leaves_the_line(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let_save(&ann, &channel, &bob).await;
    let first = text(&bob.say(&channel, "one").await["id"]);
    let line = text(&announce(&bob, &channel, Uuid::new_v4()).await.ok(201)["id"]);

    let selected = json!({ "id": Uuid::now_v7(), "message_ids": [first, line] });
    let path = format!("/channels/{channel}/messages/delete");
    let done = ann.post(&path, selected).await.ok(200);
    assert_eq!((&done["messages"], &done["kept_ids"]), (&json!(1), &json!([line])));

    bob.say(&channel, "two").await;
    let written = format!("/servers/{id}/written/{}", bob.id);
    assert_eq!(ann.get(&written).await.ok(200)[0]["messages"], 1);
    let hour = json!({ "id": Uuid::now_v7(), "hours": 1 });
    let done = ann.post(&format!("{written}/delete"), hour).await.ok(200);
    assert_eq!((&done["messages"], &done["kept"]), (&json!(1), &json!(1)));
    let now = ann.get(&format!("/messages/{line}")).await.ok(200);
    assert_eq!((&now["saved_copy"], &now["deleted"]), (&json!(true), &json!(false)));
}

/// The channel has to learn of a copy, also while nobody may write there.
#[sqlx::test]
async fn a_lockdown_does_not_hide_a_copy(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let_save(&ann, &channel, &bob).await;
    let lockdown = json!({ "minutes": 60, "read_only": true });
    ann.post(&format!("/servers/{id}/lockdown"), lockdown).await.ok(201);
    announce(&bob, &channel, Uuid::new_v4()).await.ok(201);
}

#[sqlx::test]
async fn the_size_counts_what_would_be_saved(db: PgPool) {
    let server = TestServer::start_with_space(db, 10_000).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let empty = json!({ "messages": 0, "pictures": 0, "others": 0, "bytes": 0,
        "left_out": 0, "left_out_bytes": 0, "first_seq": null, "last_seq": null });
    assert_eq!(size(&ann, &channel, "").await, empty);

    let old = ann.say(&channel, "old").await;
    share(&ann, &channel, "Map.PNG", 100, Some(&text(&old["id"]))).await;
    sent_at(&server.db, &old, "2025-03-04T12:00:00Z").await;
    share(&ann, &channel, "log.txt", 2_000, None).await;
    let gone = text(&ann.say(&channel, "gone").await["id"]);
    ann.delete(&format!("/messages/{gone}")).await.ok(204);

    let all = size(&ann, &channel, "").await;
    assert_eq!((&all["messages"], &all["pictures"]), (&json!(3), &json!(1)));
    assert_eq!((&all["others"], &all["bytes"]), (&json!(1), &json!(2_100)));
    assert_eq!(all["first_seq"], old["seq"]);

    let small = size(&ann, &channel, "?largest=2000").await;
    assert_eq!(small, all);
    let small = size(&ann, &channel, "?largest=1999").await;
    assert_eq!((&small["others"], &small["bytes"]), (&json!(0), &json!(100)));
    assert_eq!((&small["left_out"], &small["left_out_bytes"]), (&json!(1), &json!(2_000)));

    // A thread belongs to the day when it began, with every answer.
    let early = size(&ann, &channel, "?until=2025-03-05T00:00:00Z").await;
    assert_eq!((&early["messages"], &early["pictures"]), (&json!(2), &json!(1)));
    assert_eq!((&early["first_seq"], &early["last_seq"]), (&old["seq"], &old["seq"]));
    let late = size(&ann, &channel, "?since=2025-03-05T00:00:00Z").await;
    assert_eq!((&late["messages"], &late["others"]), (&json!(1), &json!(1)));
    let none = size(&ann, &channel, "?until=2020-01-01T00:00:00Z").await;
    assert_eq!(none, empty);
}

/// The record of a deleted message that still holds a thread together is no message.
#[sqlx::test]
async fn a_thread_without_its_first_message_still_counts(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let root = ann.say(&channel, "root").await;
    let reply = json!({ "body": "reply", "thread_root_id": root["id"] });
    ann.post_message(&channel, reply).await.ok(201);
    ann.delete(&format!("/messages/{}", text(&root["id"]))).await.ok(204);
    let left = size(&ann, &channel, "").await;
    assert_eq!((&left["messages"], &left["first_seq"]), (&json!(1), &root["seq"]));
}

#[sqlx::test]
async fn the_line_goes_with_the_account(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let_save(&ann, &channel, &bob).await;
    let line = announce(&bob, &channel, Uuid::new_v4()).await.ok(201);
    let reply = json!({ "body": "Why?", "thread_root_id": line["id"] });
    ann.post_message(&channel, reply).await.ok(201);
    bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    let path = format!("/messages/{}", text(&line["id"]));
    for _ in 0..100 {
        let now = ann.get(&path).await.ok(200);
        if now["deleted"] == true {
            assert_eq!((now.get("saved_copy"), &now["body"]), (None, &json!("")));
            return;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    panic!("the line is still there");
}
