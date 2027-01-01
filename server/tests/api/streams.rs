use std::time::Duration;

use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, TestServer, text},
    permissions::claims,
    presence::{Media, device},
    shares::share_of,
    watch::End,
};

pub async fn start(who: &Client, channel: &str, title: &str) -> Value {
    who.post(&format!("/channels/{channel}/streams"), stream(title)).await.ok(201)
}

fn stream(title: &str) -> Value {
    json!({ "title": title, "nonce": uuid::Uuid::new_v4() })
}

pub async fn end(who: &Client, stream: &Value) -> u16 {
    who.post(&format!("/streams/{}/end", text(&stream["id"])), Value::Null).await.status
}

fn ids(list: &Value) -> Vec<String> {
    list.as_array().unwrap().iter().map(|message| text(&message["id"])).collect()
}

struct Scene {
    server: TestServer,
    id: String,
    lounge: String,
    ann: Client,
    bob: Client,
}

impl Scene {
    async fn new(db: PgPool) -> Self {
        Self::on(TestServer::start(db).await).await
    }

    async fn on(server: TestServer) -> Self {
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let lounge = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        Self { server, id, lounge, ann, bob }
    }

    async fn list(&self, who: &Client) -> Value {
        who.get(&format!("/servers/{}/streams", self.id)).await.ok(200)
    }

    async fn deny(&self, permissions: Value) {
        let path = format!("/channels/{}/overrides/members/{}", self.lounge, self.bob.id);
        let body = json!({ "deny": permissions, "knows_parts": true });
        self.ann.put(&path, body).await.ok(204);
    }

    async fn lounge_as_seen_by(&self, who: &Client) -> Value {
        let details = who.get(&format!("/servers/{}", self.id)).await.ok(200);
        let channels = details["channels"].as_array().unwrap();
        channels.iter().find(|c| c["id"] == json!(self.lounge)).unwrap().clone()
    }
}

#[sqlx::test]
async fn a_stream_has_a_chat_that_stays_when_it_ends(db: PgPool) {
    let s = Scene::new(db).await;
    let mut live = s.bob.live(json!({ (s.id.as_str()): 0 })).await;
    let body = stream(" Late raid ");
    let path = format!("/channels/{}/streams", s.lounge);
    let made = s.ann.post(&path, body.clone()).await.ok(201);
    assert_eq!((&made["body"], &made["is_stream"]), (&json!("Late raid"), &json!(true)));
    assert!(made["stream_ended_at"].is_null());
    // Sending it again after a lost answer makes no second one.
    assert_eq!(s.ann.post(&path, body).await.ok(200)["id"], made["id"]);

    let reply = json!({ "body": format!("hi <@{}>", s.ann.id), "thread_root_id": made["id"] });
    s.bob.post_message(&s.lounge, reply.clone()).await.ok(201);
    let list = s.list(&s.bob).await;
    assert_eq!((ids(&list["running"]), ids(&list["ended"])), (vec![text(&made["id"])], vec![]));
    assert_eq!(list["running"][0]["reply_count"], 1);

    assert_eq!(end(&s.bob, &made).await, 403);
    assert_eq!(end(&s.ann, &made).await, 204);
    assert_eq!(end(&s.ann, &made).await, 204);
    let list = s.list(&s.bob).await;
    assert_eq!((ids(&list["running"]), ids(&list["ended"])), (vec![], vec![text(&made["id"])]));
    s.bob.post_message(&s.lounge, reply).await.ok(201);
    let threads = s.ann.get(&format!("/servers/{}/threads", s.id)).await.ok(200);
    assert_eq!(threads["threads"][0]["mentions"], 2);

    // Everyone hears of the end once.
    let mut ends = 0;
    loop {
        let heard = live.next().await;
        if heard["kind"] == "message_updated" && heard["message"]["id"] == made["id"] {
            assert!(heard["message"]["stream_ended_at"].is_string());
            ends += 1;
        } else if heard["message"]["thread_root_id"] == made["id"] && ends > 0 {
            break;
        }
    }
    assert_eq!(ends, 1);
}

#[sqlx::test]
async fn a_new_stream_tells_nobody(db: PgPool) {
    let s = Scene::new(db).await;
    let level = json!({ "level": "all" });
    s.bob.put(&format!("/servers/{}/notifications", s.id), level).await.ok(204);
    let mention = format!("Come, <@{}>", s.bob.id);
    let made = start(&s.ann, &s.lounge, &mention).await;
    let path = format!("/messages/{}", text(&made["id"]));
    s.ann.patch(&path, json!({ "body": format!("{mention}!") })).await.ok(200);
    let lounge = s.lounge_as_seen_by(&s.bob).await;
    assert_eq!((&lounge["unread"], &lounge["mentions"]), (&json!(0), &json!(0)));
    let mut phone = s.bob.quiet().await;
    assert_eq!(phone.next().await["notices"], json!([]));

    // What is said in its chat does, as in any thread.
    let reply = json!({ "body": mention, "thread_root_id": made["id"] });
    s.ann.post_message(&s.lounge, reply).await.ok(201);
    let mut phone = s.bob.quiet().await;
    assert_eq!(phone.next().await["notices"].as_array().unwrap().len(), 1);
}

#[sqlx::test]
async fn a_voice_channel_holds_nothing_but_streams(db: PgPool) {
    let s = Scene::new(db).await;
    let file = json!({ "name": "a.txt", "size": 1 });
    let files = format!("/channels/{}/files", s.lounge);
    s.ann.post_message(&s.lounge, json!({ "body": "hello" })).await.ok(403);
    s.ann.post(&files, file.clone()).await.ok(403);

    let made = start(&s.ann, &s.lounge, "").await;
    let file = text(&s.ann.post(&files, file).await.ok(201)["id"]);
    assert_eq!(s.ann.upload(&file, b"x".to_vec()).await, 204);
    s.ann.post_message(&s.lounge, json!({ "file_ids": [file] })).await.ok(403);
    let reply = json!({ "file_ids": [file], "thread_root_id": made["id"] });
    s.ann.post_message(&s.lounge, reply).await.ok(201);

    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let written = details["channels"].as_array().unwrap().iter().find(|c| c["kind"] == "text");
    let path = format!("/channels/{}/streams", text(&written.unwrap()["id"]));
    s.ann.post(&path, stream("")).await.ok(403);
    let path = format!("/channels/{}/streams", s.lounge);
    s.ann.post(&path, stream(&"x".repeat(101))).await.ok(400);
    s.ann.post(&path, stream("two\nlines")).await.ok(400);
}

#[sqlx::test]
async fn permissions_decide_who_streams_and_who_reads(db: PgPool) {
    let s = Scene::new(db).await;
    let path = format!("/channels/{}/streams", s.lounge);
    let made = start(&s.ann, &s.lounge, "Secret plans").await;
    let reply = json!({ "body": "secret answer", "thread_root_id": made["id"] });
    s.ann.post_message(&s.lounge, reply.clone()).await.ok(201);
    for permission in ["connect", "share_screen", "start_streams"] {
        s.deny(json!([permission])).await;
        s.bob.post(&path, stream("")).await.ok(403);
    }
    s.deny(json!(["send_messages"])).await;
    s.bob.post_message(&s.lounge, reply.clone()).await.ok(403);
    s.bob.post(&path, stream("")).await.ok(201);

    s.deny(json!(["share_sound"])).await;
    s.bob.post(&path, stream("")).await.ok(201);

    s.deny(json!(["view_channel"])).await;
    s.bob.post(&path, stream("")).await.ok(404);
    s.bob.post_message(&s.lounge, reply).await.ok(404);
    s.bob.get(&format!("/messages/{}", text(&made["id"]))).await.ok(404);
    s.bob.get(&format!("/messages/{}/replies", text(&made["id"]))).await.ok(404);
    assert_eq!(end(&s.bob, &made).await, 404);
    assert_eq!(s.list(&s.bob).await, json!({ "running": [], "ended": [], "has_more": false }));
    let search = json!({ "query": "secret" });
    let found = s.bob.post(&format!("/servers/{}/search", s.id), search).await.ok(200);
    assert_eq!(found["messages"], json!([]));

    let stranger = s.server.admin("eve").await;
    stranger.get(&format!("/servers/{}/streams", s.id)).await.ok(404);
}

#[sqlx::test]
async fn a_device_has_one_stream_at_a_time(db: PgPool) {
    let s = Scene::new(db).await;
    let first = start(&s.ann, &s.lounge, "first").await;
    let second = start(&s.ann, &s.lounge, "second").await;
    let laptop = s.server.sign_in("ann").await;
    let third = start(&laptop, &s.lounge, "third").await;
    let list = s.list(&s.bob).await;
    assert_eq!(ids(&list["running"]), [text(&third["id"]), text(&second["id"])]);
    assert_eq!(ids(&list["ended"]), [text(&first["id"])]);
    // Signing out ends that device's stream, and no other.
    laptop.send(Method::POST, "/sign-out", None).await.ok(204);
    for _ in 0..100 {
        if ids(&s.list(&s.bob).await["running"]) == [text(&second["id"])] {
            return;
        }
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    }
    panic!("the stream goes on");
}

#[sqlx::test]
async fn a_stream_is_deleted_only_once_it_has_ended(db: PgPool) {
    let s = Scene::new(db).await;
    let made = start(&s.bob, &s.lounge, "Rude title").await;
    let path = format!("/messages/{}", text(&made["id"]));
    s.ann.delete(&path).await.ok(409);
    assert_eq!(end(&s.bob, &made).await, 204);
    s.ann.delete(&path).await.ok(204);
    assert_eq!(s.list(&s.bob).await["ended"], json!([]));

    // With a chat it stays, without its title.
    let made = start(&s.bob, &s.lounge, "Rude title").await;
    let reply = json!({ "body": "oh", "thread_root_id": made["id"] });
    s.ann.post_message(&s.lounge, reply).await.ok(201);
    assert_eq!(end(&s.bob, &made).await, 204);
    s.ann.delete(&format!("/messages/{}", text(&made["id"]))).await.ok(204);
    let list = s.list(&s.bob).await;
    assert_eq!(list["ended"][0]["body"], "");
    let older = format!("/servers/{}/streams?before={}", s.id, list["ended"][0]["seq"]);
    assert_eq!(s.bob.get(&older).await.ok(200)["ended"], json!([]));
}

/// Bob streams and is in no call.
struct Outside {
    s: Scene,
    media: Media,
    url: String,
    stream: Value,
    sharer: End,
    /// His own connection to the call, and that of his stream.
    bobs: Value,
    share: Value,
}

impl Outside {
    async fn new(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let s = Scene::on(server).await;
        let stream = start(&s.bob, &s.lounge, "Late raid").await;
        let mut sharer = End::new(&s.bob, s.bob.live(json!({})).await).await;
        sharer.start_with(&s.lounge, outside(&stream)).await;
        sharer.hear_of("watch_started").await;
        let bobs = device(&s.bob, json!([])).await;
        let share = share_of(&bobs);
        media.set(json!({ (s.lounge.as_str()): [share] }));
        Self { s, media, url, stream, sharer, bobs, share }
    }

    async fn token(&self, who: &Client) -> u16 {
        who.post(&format!("/channels/{}/share", self.s.lounge), Value::Null).await.status
    }

    async fn wait_for(&self, people: &[&Value]) {
        self.media.wait_for(&self.s.lounge, people).await;
    }

    /// Longer than it takes the server to look around.
    async fn assert_stays(&self) {
        tokio::time::sleep(Duration::from_millis(2500)).await;
        self.wait_for(&[&self.share]).await;
    }
}

pub fn outside(stream: &Value) -> Value {
    json!({ "stream_id": stream["id"], "outside": true })
}

#[sqlx::test]
async fn someone_streams_without_being_in_the_call(db: PgPool) {
    let mut o = Outside::new(db).await;
    let key = ed25519_dalek::SigningKey::from_bytes(&[7; 32]).verifying_key();
    assert_eq!(o.stream["server_key"], crate::keys::base64(key.to_bytes()));
    let path = format!("/channels/{}/share", o.s.lounge);
    let share = o.s.bob.post(&path, Value::Null).await.ok(200);
    assert!(share["screen_limits"].is_object());
    let rights = json!({
        "room": o.s.lounge, "roomJoin": true, "canSubscribe": false, "canPublish": true,
        "canPublishData": false, "canPublishSources": ["screen_share"],
    });
    assert_eq!(claims(&share)["video"], rights);
    // Only for the device that streams.
    assert_eq!(o.token(&o.s.ann).await, 409);
    assert_eq!(o.token(&o.s.server.sign_in("bob").await).await, 409);
    o.assert_stays().await;

    // Everyone who sees the channel can find it, but not in the call.
    let mut live = o.s.ann.live(json!({})).await;
    let running = json!({ (text(&o.stream["id"])): {
        "user_id": o.s.bob.id, "watch_group": o.sharer.group,
    } });
    loop {
        let heard = live.next_presence().await;
        if !heard["streams"].is_null() {
            assert_eq!(heard["streams"], json!({ (o.s.lounge.as_str()): running }));
            assert_eq!(heard["calls"], json!({}));
            break;
        }
    }
    let mut viewer = End::new(&o.s.ann, live).await;
    viewer.ask(&o.sharer.group).await;
    o.sharer.let_in().await;
    o.sharer.commit(false).await;
    viewer.welcome(&o.sharer).await;

    assert_eq!(end(&o.s.bob, &o.stream).await, 204);
    assert_eq!(viewer.ended().await, "over");
    o.wait_for(&[]).await;
    assert_eq!(o.token(&o.s.bob).await, 409);
}

#[sqlx::test]
async fn a_stream_does_not_care_about_the_call(db: PgPool) {
    let o = Outside::new(db).await;
    let room = |people: &[&Value]| o.media.set(json!({ (o.s.lounge.as_str()): people }));
    room(&[&o.bobs, &o.share]);
    o.wait_for(&[&o.bobs, &o.share]).await;
    room(&[&o.share]);
    o.assert_stays().await;

    // Being moved to another call is about the call only.
    room(&[&o.bobs, &o.share]);
    let body = json!({ "name": "other", "kind": "voice" });
    let other = o.s.ann.post(&format!("/servers/{}/channels", o.s.id), body).await.ok(201);
    let path = format!("/channels/{}/call/members/{}/move", o.s.lounge, o.s.bob.id);
    let to = json!({ "channel_id": other["id"] });
    o.s.ann.post(&path, to.clone()).await.ok(204);
    o.assert_stays().await;
    o.s.ann.post(&path, to).await.ok(409);
    o.assert_stays().await;

    // It never keeps a right that it should not have.
    let mut wrong = o.share.clone();
    wrong["permission"]["can_publish_sources"] = json!(["SCREEN_SHARE", "MICROPHONE"]);
    room(&[&wrong]);
    o.wait_for(&[]).await;
}

#[sqlx::test]
async fn losing_a_permission_ends_a_stream_outside_the_call(db: PgPool) {
    let mut o = Outside::new(db).await;
    for denied in ["share_screen", "start_streams", "connect"] {
        o.s.deny(json!([denied])).await;
        assert_eq!(o.sharer.ended().await, "removed");
        o.wait_for(&[]).await;
        // With only the stream gone, he may still share in the call. He is not in it.
        let refused = if denied == "start_streams" { 409 } else { 403 };
        assert_eq!(o.token(&o.s.bob).await, refused);
        o.s.deny(json!([])).await;
        // An old token lets nobody back in.
        o.media.set(json!({ (o.s.lounge.as_str()): [o.share] }));
        o.wait_for(&[]).await;

        o.sharer.start_with(&o.s.lounge, outside(&o.stream)).await;
        o.sharer.hear_of("watch_started").await;
        o.media.set(json!({ (o.s.lounge.as_str()): [o.share] }));
        o.assert_stays().await;
    }
    // Taken out by a moderator.
    let path = format!("/channels/{}/call/members/{}/removal", o.s.lounge, o.s.bob.id);
    o.s.ann.put(&path, Value::Null).await.ok(204);
    assert_eq!(o.sharer.ended().await, "removed");
    o.wait_for(&[]).await;
}

#[sqlx::test]
async fn sharing_outside_the_call_needs_a_stream_of_ones_own(db: PgPool) {
    let mut o = Outside::new(db).await;
    let anns = start(&o.s.ann, &o.s.lounge, "").await;
    let ended = start(&o.s.bob, &o.s.lounge, "").await;
    assert_eq!(o.sharer.ended().await, "over", "a new stream ends the one before");
    assert_eq!(end(&o.s.bob, &ended).await, 204);
    let none = json!({ "outside": true });
    for (body, code) in [
        (none, "invalid"),
        (outside(&anns), "forbidden"),
        (outside(&ended), "forbidden"),
        (json!({ "stream_id": anns["id"] }), "forbidden"),
    ] {
        o.sharer.start_with(&o.s.lounge, body).await;
        assert_eq!(o.sharer.hear_of("watch_refused").await["code"], code);
    }
}

#[sqlx::test]
async fn a_restart_lets_a_stream_go_on_but_gives_no_token(db: PgPool) {
    let mut o = Outside::new(db.clone()).await;
    let anns = share_of(&device(&o.s.ann, json!([])).await);
    o.s.server.stop().await;
    let server = TestServer::start_with_media(db, &o.url).await;
    let bob = o.s.bob.on(&server);
    o.assert_stays().await;
    assert_eq!(o.token(&bob).await, 409);
    // Someone without a stream gets no such time.
    o.media.set(json!({ (o.s.lounge.as_str()): [o.share, anns] }));
    o.wait_for(&[&o.share]).await;
    assert_eq!(end(&bob, &o.stream).await, 204);
    o.wait_for(&[]).await;
}
