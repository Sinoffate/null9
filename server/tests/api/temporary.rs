//! Voice channels that go away by themselves. When they go is tested in `src/temporary.rs`.

use crate::{
    common::{Client, Reply, TestServer, text},
    presence::{Media, device},
};
use serde_json::{Value, json};
use sqlx::PgPool;

struct Scene {
    server: TestServer,
    media: Media,
    id: String,
    /// The role that every member has.
    everyone: String,
    group: String,
    ann: Client,
    /// May make temporary channels in the group.
    bob: Client,
    cat: Client,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let details = ann.get(&format!("/servers/{id}")).await.ok(200);
        let everyone = text(&details["roles"][0]["id"]);
        let body = json!({ "name": "Games" });
        let group = text(&ann.post(&format!("/servers/{id}/groups"), body).await.ok(201)["id"]);
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        let scene = Self { server, media, id, everyone, group, ann, bob, cat };
        let allow = json!({ "allow": ["make_temporary_channels"] });
        scene.ann.put(&scene.exception(&scene.bob), allow).await.ok(204);
        scene
    }

    fn exception(&self, who: &Client) -> String {
        format!("/servers/{}/groups/{}/overrides/members/{}", self.id, self.group, who.id)
    }

    async fn set_everyone(&self, body: Value) {
        let path =
            format!("/servers/{}/groups/{}/overrides/{}", self.id, self.group, self.everyone);
        self.ann.put(&path, body).await.ok(204);
    }

    async fn try_make(&self, who: &Client, changes: Value) -> Reply {
        let mut body = json!({
            "name": "Match", "kind": "voice", "group_id": self.group, "temporary": {},
        });
        for (name, value) in changes.as_object().unwrap() {
            body[name] = value.clone();
        }
        who.post(&format!("/servers/{}/channels", self.id), body).await
    }

    /// Bob makes one, and gets its id.
    async fn make(&self, max_people: Value) -> String {
        let changes = json!({ "temporary": { "max_people": max_people } });
        text(&self.try_make(&self.bob, changes).await.ok(201)["id"])
    }

    /// The channel as this person's app gets it, or null.
    async fn seen(&self, who: &Client, channel: &str) -> Value {
        let details = who.get(&format!("/servers/{}", self.id)).await.ok(200);
        let channels = details["channels"].as_array().unwrap();
        channels.iter().find(|c| c["id"] == json!(channel)).cloned().unwrap_or(Value::Null)
    }

    async fn logged(&self, who: &Client, channel: &str) -> Vec<Value> {
        let page = who.get(&format!("/servers/{}/log", self.id)).await.ok(200);
        let entries = page["entries"].as_array().unwrap().iter().rev();
        entries.filter(|e| e["channel_id"] == json!(channel)).cloned().collect()
    }
}

#[sqlx::test]
async fn making_one_takes_a_permission_and_gives_no_other(db: PgPool) {
    let s = Scene::start(db).await;
    s.try_make(&s.cat, json!({})).await.ok(403);
    // Managing channels is something else.
    s.ann.put(&s.exception(&s.cat), json!({ "allow": ["manage_channels"] })).await.ok(204);
    s.try_make(&s.cat, json!({})).await.ok(403);
    s.ann.put(&s.exception(&s.cat), json!({ "allow": ["make_temporary_channels"] })).await.ok(204);
    s.try_make(&s.bob, json!({ "temporary": null })).await.ok(403);

    let mut live = s.cat.live(json!({})).await;
    live.next_of("ready").await;
    let channel = s.make(json!(5)).await;
    live.next_of("channels_changed").await;
    let seen = s.seen(&s.cat, &channel).await;
    assert_eq!(seen["temporary"], json!({ "made_by": s.bob.id, "max_people": 5 }));
    assert_eq!((&seen["follows_group"], &seen["name"]), (&json!(true), &json!("Match")));
    let lounge = s.ann.voice_channel(&s.id).await;
    assert_eq!(s.seen(&s.cat, &lounge).await["temporary"], Value::Null);

    // Bob can change two things about it.
    let one = format!("/channels/{channel}");
    let own = format!("{one}/temporary");
    s.bob.patch(&own, json!({ "name": "Rematch" })).await.ok(204);
    live.next_of("channels_changed").await;
    let seen = s.seen(&s.cat, &channel).await;
    assert_eq!((&seen["name"], &seen["temporary"]["max_people"]), (&json!("Rematch"), &json!(5)));
    s.bob.patch(&own, json!({ "max_people": null })).await.ok(204);
    assert_eq!(s.seen(&s.cat, &channel).await["temporary"]["max_people"], Value::Null);
    s.bob.patch(&own, json!({ "max_people": 0 })).await.ok(400);
    s.bob.patch(&own, json!({ "max_people": 101 })).await.ok(400);
    s.bob.patch(&one, json!({ "name": "x" })).await.ok(403);
    s.bob.delete(&one).await.ok(403);
    s.bob.get(&format!("{one}/overrides")).await.ok(403);
    s.bob.put(&format!("{one}/call/members/{}/mute", s.cat.id), Value::Null).await.ok(403);
    let other = format!("/channels/{lounge}/temporary");
    s.bob.patch(&other, json!({ "name": "x" })).await.ok(409);

    // Someone else who may make them cannot change his. Whoever manages it can.
    s.cat.patch(&own, json!({ "name": "x" })).await.ok(403);
    s.ann.patch(&own, json!({ "max_people": 3 })).await.ok(204);

    // Nor can he during a timeout, or without the permission.
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    s.bob.patch(&own, json!({ "name": "x" })).await.ok(403);
    s.try_make(&s.bob, json!({})).await.ok(403);
    s.ann.delete(&timeout).await.ok(204);
    s.ann.put(&s.exception(&s.bob), json!({})).await.ok(204);
    s.bob.patch(&own, json!({ "name": "x" })).await.ok(403);

    s.ann.delete(&one).await.ok(204);
    let logged = s.logged(&s.ann, &channel).await;
    let about: Vec<_> = logged.iter().map(|e| (text(&e["action"]), text(&e["actor_id"]))).collect();
    let by = |action: &str, who: &Client| (action.to_owned(), who.id.clone());
    let wanted = [
        by("channel_created", &s.bob),
        by("channel_updated", &s.bob),
        by("channel_updated", &s.bob),
        by("channel_updated", &s.ann),
        by("channel_deleted", &s.ann),
    ];
    assert_eq!(about, wanted);
    let created = json!({ "name": "Match", "kind": "voice", "temporary": true });
    assert_eq!(logged[0]["details"], created);
    assert_eq!(logged[2]["details"], json!({ "max_people": { "from": 5, "to": null } }));
}

#[sqlx::test]
async fn one_in_a_hidden_group_stays_hidden(db: PgPool) {
    let s = Scene::start(db).await;
    s.set_everyone(json!({ "deny": ["view_channel"] })).await;
    // The same answer as for a group that does not exist, also with the permission.
    let allow = json!({ "allow": ["make_temporary_channels"] });
    s.ann.put(&s.exception(&s.cat), allow).await.ok(204);
    let hidden = s.try_make(&s.cat, json!({})).await.ok(400);
    let missing = json!({ "group_id": uuid::Uuid::now_v7() });
    assert_eq!(hidden, s.try_make(&s.cat, missing).await.ok(400));
    s.ann.give_role(&s.id, &s.cat, json!(["view_log"])).await;

    let allow = json!({ "allow": ["view_channel", "make_temporary_channels"] });
    s.ann.put(&s.exception(&s.bob), allow).await.ok(204);
    let channel = s.make(Value::Null).await;
    assert_eq!(s.seen(&s.bob, &channel).await["name"], "Match");
    assert_eq!(s.seen(&s.cat, &channel).await, Value::Null);
    let path = format!("/channels/{channel}/temporary");
    s.cat.patch(&path, json!({ "name": "x" })).await.ok(404);
    s.cat.post(&format!("/channels/{channel}/call"), Value::Null).await.ok(404);
    assert!(s.logged(&s.cat, &channel).await.is_empty());

    // It does not open when its group goes, nor in the log when it goes itself.
    s.ann.delete(&format!("/servers/{}/groups/{}", s.id, s.group)).await.ok(204);
    assert_eq!(s.seen(&s.cat, &channel).await, Value::Null);
    s.ann.delete(&format!("/channels/{channel}")).await.ok(204);
    assert!(s.logged(&s.cat, &channel).await.is_empty());
    assert_eq!(s.logged(&s.ann, &channel).await.len(), 2);
}

#[sqlx::test]
async fn it_always_follows_its_group(db: PgPool) {
    let s = Scene::start(db).await;
    for changes in [
        json!({ "kind": "text" }),
        json!({ "group_id": null }),
        json!({ "topic": "t" }),
        json!({ "follows_group": false }),
        json!({ "overrides": [{ "role_id": s.everyone, "deny": ["speak"] }] }),
        json!({ "temporary": { "max_people": 0 } }),
    ] {
        s.try_make(&s.ann, changes).await.ok(400);
    }
    let channel = s.make(Value::Null).await;
    let one = format!("/channels/{channel}");
    let limit = json!({ "deny": ["speak"] });
    s.ann.put(&format!("{one}/overrides/{}", s.everyone), limit.clone()).await.ok(409);
    s.ann.put(&format!("{one}/overrides/members/{}", s.cat.id), limit.clone()).await.ok(409);
    s.ann.patch(&one, json!({ "follows_group": false })).await.ok(409);
    s.ann.patch(&one, json!({ "group_id": null })).await.ok(409);
    s.ann.patch(&one, json!({ "after": null })).await.ok(409);
    s.ann.patch(&one, json!({ "group_id": s.group })).await.ok(204);
    s.set_everyone(limit).await;
    let may = s.seen(&s.cat, &channel).await["permissions"].clone();
    let may = may.as_array().unwrap();
    assert!(may.contains(&json!("connect")) && !may.contains(&json!("speak")));
}

#[sqlx::test]
async fn a_full_one_lets_nobody_else_in(db: PgPool) {
    let s = Scene::start(db).await;
    let mod_ = s.server.join(&s.ann, &s.id, "mod").await;
    let body = json!({ "allow": ["move_members"], "knows_parts": true });
    s.ann.put(&s.exception(&s.cat), body).await.ok(204);
    let body = json!({ "allow": ["join_full_channels"], "knows_parts": true });
    s.ann.put(&s.exception(&mod_), body).await.ok(204);
    let channel = s.make(json!(1)).await;
    let lounge = s.ann.voice_channel(&s.id).await;
    let call = format!("/channels/{channel}/call");
    let own = format!("/channels/{channel}/temporary");
    let bobs = device(&s.bob, json!([])).await;
    let phone = device(&s.server.sign_in("bob").await, json!([])).await;
    let cats = device(&s.cat, json!([])).await;
    let mods = device(&mod_, json!([])).await;
    s.cat.post(&call, Value::Null).await.ok(200);
    let set = |inside: Value| {
        s.media.set(json!({ (channel.as_str()): inside, (lounge.as_str()): [cats] }))
    };

    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;
    set(json!([bobs, phone]));
    let present = |sharing: bool| {
        json!({
            "sharing_screen": sharing, "muted": false, "being_removed": false, "priority": false, "recording": false,
        })
    };
    let calls = json!({
        (channel.as_str()): { (s.bob.id.as_str()): present(false) },
        (lounge.as_str()): { (s.cat.id.as_str()): present(false) },
    });
    live.wait_for_presence(&s.id, &[&s.bob], calls).await;
    s.cat.post(&call, Value::Null).await.ok(409);
    // Another device of someone inside takes no room.
    s.server.sign_in("bob").await.post(&call, Value::Null).await.ok(200);
    let there = json!({ "channel_id": channel });
    let path = format!("/channels/{lounge}/call/members/{}/move", s.cat.id);
    s.ann.post(&path, there.clone()).await.ok(409);

    // She comes anyway, with the token from before, and is taken out.
    set(json!([cats, bobs, phone]));
    s.media.wait_for(&channel, &[&bobs, &phone]).await;
    // Whoever may join full channels gets in, to be able to help. Moving people, as Cat
    // may, is something else.
    mod_.post(&call, Value::Null).await.ok(200);
    set(json!([mods, bobs, cats, phone]));
    s.media.wait_for(&channel, &[&mods, &bobs, &phone]).await;

    s.bob.patch(&own, json!({ "max_people": 3 })).await.ok(204);
    s.cat.post(&call, Value::Null).await.ok(200);
    set(json!([mods, bobs, cats, phone]));
    let calls = json!({
        (channel.as_str()): {
            (s.bob.id.as_str()): present(false),
            (s.cat.id.as_str()): present(false),
            (mod_.id.as_str()): present(false),
        },
        (lounge.as_str()): { (s.cat.id.as_str()): present(false) },
    });
    live.wait_for_presence(&s.id, &[&s.bob], calls).await;
    // Making it smaller takes nobody out.
    s.bob.patch(&own, json!({ "max_people": 1 })).await.ok(204);
    tokio::time::sleep(std::time::Duration::from_millis(2500)).await;
    s.media.wait_for(&channel, &[&mods, &bobs, &cats, &phone]).await;
}

#[sqlx::test]
async fn there_can_only_be_so_many(db: PgPool) {
    let s = Scene::start(db).await;
    for _ in 0..10 {
        s.make(Value::Null).await;
    }
    s.try_make(&s.bob, json!({})).await.ok(429);
    // Someone else is not slowed down by him.
    s.try_make(&s.ann, json!({})).await.ok(201);
    let more = "WITH made AS (
             INSERT INTO channels
                 (id, server_id, group_id, name, topic, position, kind, follows_group)
             SELECT gen_random_uuid(), server_id, id, 'x', '', 0, 'voice', true
             FROM channel_groups, generate_series(12, 50) RETURNING id)
         INSERT INTO temporary_channels (channel_id) SELECT id FROM made";
    s.server.allow_changes_without_event("channels").await;
    sqlx::query(more).execute(&s.server.db).await.unwrap();
    s.try_make(&s.ann, json!({})).await.ok(409);
    // Other channels do not count.
    s.try_make(&s.ann, json!({ "temporary": null })).await.ok(201);
}
