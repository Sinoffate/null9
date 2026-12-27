use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, TestServer, text};

async fn start(who: &Client, channel: &str, title: &str) -> Value {
    who.post(&format!("/channels/{channel}/streams"), stream(title)).await.ok(201)
}

fn stream(title: &str) -> Value {
    json!({ "title": title, "nonce": uuid::Uuid::new_v4() })
}

async fn end(who: &Client, stream: &Value) -> u16 {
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
        let server = TestServer::start(db).await;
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
        self.ann.put(&path, json!({ "deny": permissions })).await.ok(204);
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
    for permission in ["connect", "share_screen"] {
        s.deny(json!([permission])).await;
        s.bob.post(&path, stream("")).await.ok(403);
    }
    s.deny(json!(["send_messages"])).await;
    s.bob.post_message(&s.lounge, reply.clone()).await.ok(403);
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
