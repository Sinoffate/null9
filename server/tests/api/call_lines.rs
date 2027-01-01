//! The line on a voice channel that says what the people in the call are doing.

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, TestServer},
    keys::Phone,
    presence::{Media, device},
};

/// Waits until this person is told that the only line is this one.
async fn sees(person: &Client, channel: &str, line: Value) {
    let wanted = if line.is_null() { Value::Null } else { json!({ channel: line }) };
    let mut live = person.live(json!({})).await;
    let mut last = Value::Null;
    let wait = async {
        loop {
            last = live.next_presence().await["lines"].clone();
            if last == wanted {
                return;
            }
        }
    };
    let done = tokio::time::timeout(std::time::Duration::from_secs(5), wait).await;
    assert!(done.is_ok(), "wanted {wanted}, last was {last}");
}

#[sqlx::test]
async fn people_in_a_call_say_what_they_are_doing(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let channel = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let (mut bobs, mut cats) = (Phone::new(&bob, &channel).await, Phone::new(&cat, &channel).await);
    bobs.join().await;
    bobs.create_group().await;
    cats.join().await;
    bobs.commit().await;
    cats.wait_for_welcome().await;
    for phone in [&mut bobs, &mut cats] {
        phone.wait_for("call_everyone_ready").await;
    }
    let inside = [device(&bob, json!([])).await, device(&cat, json!([])).await];
    media.set(json!({ (channel.as_str()): inside }));

    let path = format!("/channels/{channel}/call/line");
    let write = |text: &str| json!({ "text": text });
    let by = |who: &Client, text: &str| json!({ "text": text, "user_id": who.id });
    // Only for those in the call. Owning the server makes no difference.
    ann.put(&path, write("hi")).await.ok(409);
    bob.put(&path, write(&"x".repeat(61))).await.ok(400);
    bob.put(&path, write("two\nlines")).await.ok(400);
    bob.put(&path, write("  Last round ")).await.ok(204);
    sees(&ann, &channel, by(&bob, "Last round")).await;
    cat.put(&path, write(&"é".repeat(60))).await.ok(204);
    sees(&ann, &channel, by(&cat, &"é".repeat(60))).await;
    bob.put(&path, write(" ")).await.ok(204);
    sees(&ann, &channel, Value::Null).await;

    // Someone who may not speak can't write either, and can't take it away.
    let mute = format!("/channels/{channel}/call/members/{}/mute", cat.id);
    ann.put(&mute, Value::Null).await.ok(204);
    cats.wait_for("call_muted").await;
    cat.put(&path, write("Hello")).await.ok(403);
    bob.put(&path, write("Just talking")).await.ok(204);
    cat.put(&path, write("")).await.ok(403);
    cat.delete(&path).await.ok(403);
    sees(&ann, &channel, by(&bob, "Just talking")).await;
    ann.delete(&path).await.ok(204);
    sees(&ann, &channel, Value::Null).await;

    // Only people who see the channel get it.
    bob.put(&path, write("Secret plans")).await.ok(204);
    let dan = server.join(&ann, &id, "dan").await;
    sees(&dan, &channel, by(&bob, "Secret plans")).await;
    let own = format!("/channels/{channel}/overrides/members/{}", dan.id);
    ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
    sees(&dan, &channel, Value::Null).await;
    dan.put(&path, write("hi")).await.ok(404);
    dan.delete(&path).await.ok(404);
    let log = ann.get(&format!("/servers/{id}/log")).await.ok(200).to_string();
    assert!(!log.contains("Secret plans"));

    // It stays when its writer leaves, and goes with the last person.
    bobs.leave().await;
    cats.commit().await;
    media.set(json!({ (channel.as_str()): [inside[1]] }));
    sees(&ann, &channel, by(&bob, "Secret plans")).await;
    cats.leave().await;
    media.set(json!({}));
    sees(&ann, &channel, Value::Null).await;
    // The next call starts without it.
    bobs = Phone::new(&bob, &channel).await;
    bobs.join().await;
    bobs.create_group().await;
    media.set(json!({ (channel.as_str()): [inside[0]] }));
    let person = json!({ "sharing_screen": false, "muted": false, "being_removed": false,
        "priority": false, "recording": false });
    let calls = json!({ (channel.as_str()): { (bob.id.as_str()): person } });
    ann.live(json!({})).await.wait_for_presence(&id, &[&ann, &bob, &cat], calls).await;
}

#[sqlx::test]
async fn nobody_can_rewrite_the_line_without_end(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let channel = ann.voice_channel(&id).await;
    let mut anns = Phone::new(&ann, &channel).await;
    anns.join().await;
    anns.create_group().await;
    let path = format!("/channels/{channel}/call/line");
    for _ in 0..5 {
        ann.put(&path, json!({ "text": "again" })).await.ok(204);
    }
    ann.put(&path, json!({ "text": "again" })).await.ok(429);
}

/// Everyone who sees the channel reads the line.
#[sqlx::test]
async fn only_moderators_write_it_while_a_lockdown_is_read_only(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let channel = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut bobs = Phone::new(&bob, &channel).await;
    bobs.join().await;
    bobs.create_group().await;
    let path = format!("/channels/{channel}/call/line");
    let lockdown = json!({ "minutes": 60, "read_only": true });
    ann.post(&format!("/servers/{id}/lockdown"), lockdown).await.ok(201);
    let refused = bob.put(&path, json!({ "text": "spam" })).await.ok(403);
    assert_eq!(refused["error"]["code"], "read_only");
    // Taking it away is no writing.
    bob.put(&path, json!({ "text": "" })).await.ok(204);
    ann.give_role(&id, &bob, json!(["manage_messages"])).await;
    bob.put(&path, json!({ "text": "Keep calm" })).await.ok(204);
}
