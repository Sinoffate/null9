//! Messages that are pinned in a channel.

use crate::common::{Client, Reply, TestServer, text};
use serde_json::{Value, json};
use sqlx::{PgPool, raw_sql};
use uuid::Uuid;

async fn pin(who: &Client, message: &str) -> Reply {
    who.put(&format!("/messages/{message}/pin"), Value::Null).await
}

async fn unpin(who: &Client, message: &str) -> Reply {
    who.delete(&format!("/messages/{message}/pin")).await
}

async fn pins(who: &Client, channel: &str) -> Vec<Value> {
    let list = who.get(&format!("/channels/{channel}/pins")).await.ok(200);
    list["pins"].as_array().unwrap().clone()
}

/// The ids of what is pinned, in the order of the list.
async fn pinned(who: &Client, channel: &str) -> Vec<String> {
    pins(who, channel).await.iter().map(|pin| text(&pin["message"]["id"])).collect()
}

async fn let_pin(ann: &Client, channel: &str, who: &Client) {
    let own = format!("/channels/{channel}/overrides/members/{}", who.id);
    ann.put(&own, json!({ "allow": ["pin_messages"], "knows_parts": true })).await.ok(204);
}

async fn count(db: &PgPool) -> i64 {
    sqlx::query_scalar("SELECT count(*) FROM pins").fetch_one(db).await.unwrap()
}

#[sqlx::test]
async fn the_list_has_the_newest_pin_first_and_says_who_pinned(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let_pin(&ann, &channel, &bob).await;
    let first = ann.say(&channel, "first").await;
    assert_eq!(first["pinned"], false);
    let (first, second) = (text(&first["id"]), text(&bob.say(&channel, "second").await["id"]));
    let reply = json!({ "body": "a reply", "thread_root_id": first });
    let reply = text(&bob.post_message(&channel, reply).await.ok(201)["id"]);
    assert!(pins(&ann, &channel).await.is_empty());

    assert_eq!(pin(&ann, &second).await.ok(200)["pinned"], true);
    pin(&bob, &first).await.ok(200);
    pin(&bob, &reply).await.ok(200);
    // Again changes nothing, not even who did it.
    pin(&ann, &first).await.ok(200);
    let list = pins(&ann, &channel).await;
    let ids: Vec<_> = list.iter().map(|pin| text(&pin["message"]["id"])).collect();
    assert_eq!(ids, [&*reply, &first, &second]);
    assert_eq!(list[1]["message"]["body"], "first");
    assert_eq!(list[1]["message"]["pinned"], true);
    assert_eq!(list[1]["pinned_by"], json!(bob.id));
    assert_eq!(list[1]["pinned_by_name"], "bob");
    assert_eq!(list[2]["pinned_by"], json!(ann.id));
    assert!(list[1]["pinned_at"].is_string());

    assert_eq!(unpin(&ann, &first).await.ok(200)["pinned"], false);
    unpin(&ann, &first).await.ok(200);
    assert_eq!(pinned(&ann, &channel).await, [&*reply, &second]);
    pin(&ann, &first).await.ok(200);
    assert_eq!(pinned(&ann, &channel).await[0], first);
}

#[sqlx::test]
async fn others_see_it_live_and_nothing_becomes_unread(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = ann.say(&channel, "hello").await;
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    let read = json!({ "seq": message["seq"] });
    bob.put(&format!("/channels/{channel}/read"), read).await.ok(204);
    live.next_of("channel_read").await;
    let message = text(&message["id"]);

    pin(&ann, &message).await.ok(200);
    // Neither of these changes anything, so nobody hears of it.
    pin(&ann, &message).await.ok(200);
    let event = live.next_of("message_updated").await;
    assert_eq!(event["message"]["pinned"], true);
    assert_eq!(event["message"]["edited_at"], Value::Null);
    unpin(&ann, &message).await.ok(200);
    unpin(&ann, &message).await.ok(200);
    let event = live.next_of("message_updated").await;
    assert_eq!(event["message"]["pinned"], false);
    ann.say(&channel, "next").await;
    let next = live.next().await;
    assert_eq!(next["kind"], "message_created", "{next}");

    pin(&ann, &message).await.ok(200);
    let details = bob.get(&format!("/servers/{id}")).await.ok(200);
    assert_eq!(details["has_pins"], true);
    let channels = details["channels"].as_array().unwrap();
    let shown = channels.iter().find(|c| c["id"] == json!(channel)).unwrap();
    // Only the new message, not the pins.
    assert_eq!(shown["unread"], 1);
}

#[sqlx::test]
async fn it_takes_the_permission_and_seeing_the_channel(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = text(&bob.say(&channel, "mine").await["id"]);
    // Not even for a message of one's own.
    pin(&bob, &message).await.ok(403);
    pin(&ann, &message).await.ok(200);
    unpin(&bob, &message).await.ok(403);
    assert_eq!(pinned(&bob, &channel).await, [&*message]);

    let_pin(&ann, &channel, &bob).await;
    unpin(&bob, &message).await.ok(200);
    pin(&bob, &message).await.ok(200);
    let own = format!("/channels/{channel}/overrides/members/{}", bob.id);
    ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
    bob.get(&format!("/channels/{channel}/pins")).await.ok(404);
    pin(&bob, &message).await.ok(404);
    unpin(&bob, &message).await.ok(404);

    let eve = server.admin("eve").await;
    eve.get(&format!("/channels/{channel}/pins")).await.ok(404);
    pin(&eve, &message).await.ok(404);
    pin(&ann, &Uuid::new_v4().to_string()).await.ok(404);
}

#[sqlx::test]
async fn the_chat_of_a_stream_has_no_pins(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let voice = ann.voice_channel(&id).await;
    let body = json!({ "title": "game", "nonce": Uuid::new_v4() });
    let stream = ann.post(&format!("/channels/{voice}/streams"), body).await.ok(201);
    let stream = text(&stream["id"]);
    pin(&ann, &stream).await.ok(409);
    assert!(pins(&ann, &voice).await.is_empty());
}

#[sqlx::test]
async fn a_channel_holds_a_hundred_pins(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let_pin(&ann, &channel, &bob).await;
    let a = text(&ann.say(&channel, "a").await["id"]);
    let b = text(&ann.say(&channel, "b").await["id"]);
    raw_sql(
        "INSERT INTO messages (id, channel_id, seq, author_id, body, nonce)
             SELECT gen_random_uuid(), m.channel_id, 1000 + n, m.author_id, 'x', gen_random_uuid()
             FROM messages m, generate_series(1, 99) n WHERE m.body = 'a';
         INSERT INTO pins (message_id, channel_id, seq, pinned_by)
             SELECT id, channel_id, seq - 1000, author_id FROM messages WHERE body = 'x';",
    )
    .execute(&server.db)
    .await
    .unwrap();
    // Two people at the same moment, with room for one.
    let (one, other) = tokio::join!(pin(&ann, &a), pin(&bob, &b));
    let mut statuses = [one.status, other.status];
    statuses.sort();
    assert_eq!(statuses, [200, 409]);
    let list = pins(&ann, &channel).await;
    assert_eq!(list.len(), 100);
    // One that is pinned already does not need room.
    let first = pinned(&ann, &channel).await[0].clone();
    pin(&ann, &first).await.ok(200);
    unpin(&ann, &first).await.ok(200);
    let left = if first == a { &b } else { &a };
    pin(&ann, left).await.ok(200);
}

#[sqlx::test]
async fn deleting_a_message_removes_its_pin(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let message = text(&ann.say(&channel, "hello").await["id"]);
    let reply = json!({ "body": "so that it stays", "thread_root_id": message });
    ann.post_message(&channel, reply).await.ok(201);
    pin(&ann, &message).await.ok(200);
    ann.delete(&format!("/messages/{message}")).await.ok(204);
    assert!(pins(&ann, &channel).await.is_empty());
    assert_eq!(count(&server.db).await, 0);
    let shown = ann.get(&format!("/messages/{message}")).await.ok(200);
    assert_eq!(shown["pinned"], false);
    pin(&ann, &message).await.ok(404);
    assert_eq!(count(&server.db).await, 0);
}

#[sqlx::test]
async fn the_log_says_who_pinned_and_unpinned(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = text(&bob.say(&channel, "the secret words").await["id"]);
    for _ in 0..2 {
        pin(&ann, &message).await.ok(200);
    }
    for _ in 0..2 {
        unpin(&ann, &message).await.ok(200);
    }
    for action in ["message_pinned", "message_unpinned"] {
        let log = ann.get(&format!("/servers/{id}/log?action={action}")).await.ok(200);
        let entries = log["entries"].as_array().unwrap();
        assert_eq!(entries.len(), 1, "{action}");
        assert_eq!(entries[0]["actor_id"], json!(ann.id));
        assert_eq!(entries[0]["user_id"], json!(bob.id));
        assert_eq!(entries[0]["channel_id"], json!(channel));
        assert_eq!(entries[0]["details"]["message_id"], json!(message));
        assert!(!log.to_string().contains("secret"));
    }
}

/// Whoever could delete the messages of others before can also pin.
#[sqlx::test(migrations = false)]
async fn the_update_gives_it_to_whoever_manages_messages(db: PgPool) {
    crate::common::empty(&db).await;
    let (before, after): (Vec<_>, Vec<_>) =
        null9_server::MIGRATOR.iter().partition(|m| m.description != "pins");
    for migration in before {
        raw_sql(migration.sql.clone()).execute(&db).await.unwrap();
    }
    // 512 is manage_messages, 128 view_channel.
    raw_sql(
        "INSERT INTO users (id, username, display_name, password_hash)
             VALUES (gen_random_uuid(), 'ann', 'ann', '');
         INSERT INTO servers (id, name, owner_id) SELECT gen_random_uuid(), 's', id FROM users;
         INSERT INTO roles (id, server_id, name, position, permissions)
             SELECT gen_random_uuid(), s.id, r.name, r.position, r.permissions
             FROM servers s, (VALUES ('everyone', 0, 128), ('manages', 1, 640))
                 r (name, position, permissions);
         INSERT INTO channels (id, server_id, name, topic, position, kind)
             SELECT gen_random_uuid(), s.id, 'c', '', 0, 'text' FROM servers s;
         INSERT INTO overrides (server_id, channel_id, role_id, allow, deny)
             SELECT r.server_id, c.id, r.id, o.allow, o.deny
             FROM channels c, roles r
             JOIN (VALUES ('everyone', 512, 128), ('manages', 128, 512)) o (name, allow, deny)
                 ON o.name = r.name;",
    )
    .execute(&db)
    .await
    .unwrap();
    assert_eq!(after.len(), 1);
    raw_sql(after[0].sql.clone()).execute(&db).await.unwrap();

    const PIN: i64 = 1 << 46;
    let now: Vec<(String, i64, i64, i64)> = sqlx::query_as(
        "SELECT r.name, r.permissions, o.allow, o.deny
         FROM roles r JOIN overrides o ON o.role_id = r.id ORDER BY r.name",
    )
    .fetch_all(&db)
    .await
    .unwrap();
    let expected =
        [("everyone".into(), 128, 512 | PIN, 128), ("manages".into(), 640 | PIN, 128, 512 | PIN)];
    assert_eq!(now, expected);
}
