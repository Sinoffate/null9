use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, TestServer, text},
    keys::Phone,
    presence::{Media, device},
};

/// Bob is alone in a call that Ann watches from outside.
struct Scene {
    server: TestServer,
    ann: Client,
    bob: Client,
    id: String,
    channel: String,
    phone: Phone,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let channel = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let phone = in_call(&bob, &channel).await;
        media.set(json!({ (channel.as_str()): [device(&bob, json!([])).await] }));
        Self { server, ann, bob, id, channel, phone }
    }

    fn path(&self) -> String {
        format!("/channels/{}/call/priority", self.channel)
    }

    async fn allow(&self, allow: Value) {
        let path = format!("/channels/{}/overrides/members/{}", self.channel, self.bob.id);
        self.ann.put(&path, json!({ "allow": allow })).await.ok(204);
    }

    /// Waits until everyone is told whether Bob is a priority speaker.
    async fn wait_until(&self, priority: bool) {
        let bob = json!({ "sharing_screen": false, "muted": false, "being_removed": false,
            "priority": priority, "recording": false });
        let calls = json!({ (self.channel.as_str()): { (self.bob.id.as_str()): bob } });
        // A new connection is told how things are now.
        let mut live = self.bob.live(json!({})).await;
        live.wait_for_presence(&self.id, &[&self.bob], calls).await;
    }
}

async fn in_call(person: &Client, channel: &str) -> Phone {
    let mut phone = Phone::new(person, channel).await;
    phone.join().await;
    phone.create_group().await;
    phone
}

#[sqlx::test]
async fn only_someone_with_the_permission_becomes_a_priority_speaker(db: PgPool) {
    let s = Scene::start(db).await;
    s.wait_until(false).await;
    s.bob.put(&s.path(), Value::Null).await.ok(403);
    s.allow(json!(["priority_speaker"])).await;
    s.bob.put(&s.path(), Value::Null).await.ok(204);
    s.wait_until(true).await;
    s.bob.delete(&s.path()).await.ok(204);
    s.wait_until(false).await;

    // Losing the permission ends it.
    s.bob.put(&s.path(), Value::Null).await.ok(204);
    s.wait_until(true).await;
    s.allow(json!([])).await;
    s.wait_until(false).await;
    s.allow(json!(["priority_speaker"])).await;
    s.bob.put(&s.path(), Value::Null).await.ok(204);
    s.wait_until(true).await;
}

#[sqlx::test]
async fn it_works_only_in_the_call_and_ends_with_it(db: PgPool) {
    let mut s = Scene::start(db).await;
    // Ann owns the server, but is not in the call.
    s.ann.put(&s.path(), Value::Null).await.ok(409);
    s.allow(json!(["priority_speaker"])).await;
    // Nor is another device of Bob's.
    let other = s.server.sign_in("bob").await;
    other.put(&s.path(), Value::Null).await.ok(409);
    s.bob.put(&s.path(), Value::Null).await.ok(204);
    s.wait_until(true).await;

    // The media server still has him, so only leaving the keys can have ended it.
    let leave = json!({ "type": "call_leave", "channel_id": s.channel, "group_id": s.phone.group });
    s.phone.live.say(leave).await;
    s.wait_until(false).await;
    s.phone = in_call(&s.bob, &s.channel).await;
    s.wait_until(false).await;
    s.bob.put(&s.path(), Value::Null).await.ok(204);
    s.wait_until(true).await;
    // Any of his devices can turn it off, because everyone sees one person.
    other.delete(&s.path()).await.ok(204);
    s.wait_until(false).await;
}

#[sqlx::test]
async fn it_is_set_for_a_channel_and_nobody_has_it_at_first(db: PgPool) {
    let s = Scene::start(db).await;
    let held = async || {
        let server = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
        let channels = server["channels"].as_array().unwrap().clone();
        let has =
            |c: &Value| c["permissions"].as_array().unwrap().contains(&json!("priority_speaker"));
        channels.iter().filter(|c| has(c)).map(|c| text(&c["id"])).collect::<Vec<_>>()
    };
    assert!(held().await.is_empty());
    s.allow(json!(["priority_speaker"])).await;
    assert_eq!(held().await, std::slice::from_ref(&s.channel));
}
