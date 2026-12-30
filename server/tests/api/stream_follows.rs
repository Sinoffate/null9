use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;
use tokio::time;

use crate::common::{Client, Live, TestServer, text};

fn path(person: &Client) -> String {
    format!("/me/stream-follows/{}", person.id)
}

async fn follow(from: &Client, to: &Client) {
    from.put(&path(to), Value::Null).await.ok(204);
}

async fn followed(person: &Client) -> Value {
    person.get("/me/notifications").await.ok(200)["stream_follows"].clone()
}

async fn connect(person: &Client) -> Live {
    let mut live = person.live(json!({})).await;
    live.next_of("ready").await;
    live
}

/// The quiet connection of a phone that knows about streams.
async fn phone(person: &Client) -> Live {
    person.open("/me/notifications/live?ping_seconds=30&streams=true").await
}

/// Ann streams in the lounge. Bob follows her.
struct Scene {
    server: TestServer,
    ann: Client,
    bob: Client,
    id: String,
    channel: String,
    lounge: String,
}

impl Scene {
    async fn new(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let lounge = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        follow(&bob, &ann).await;
        Self { server, ann, bob, id, channel, lounge }
    }

    async fn follower(&self, name: &str) -> Client {
        let person = self.server.join(&self.ann, &self.id, name).await;
        follow(&person, &self.ann).await;
        person
    }

    async fn stream(&self, who: &Client, title: &str, tell: Value) -> Value {
        let mut body = json!({ "title": title, "nonce": uuid::Uuid::new_v4() });
        if !tell.is_null() {
            body["tell_followers"] = tell;
        }
        who.post(&format!("/channels/{}/streams", self.lounge), body).await.ok(201)
    }

    async fn start(&self, title: &str) -> Value {
        self.stream(&self.ann, title, json!(true)).await
    }

    async fn end(&self, stream: &Value) {
        let path = format!("/streams/{}/end", text(&stream["id"]));
        self.ann.post(&path, Value::Null).await.ok(204);
    }

    fn news(&self, stream: &Value) -> Value {
        json!({
            "type": "stream_started", "server_id": self.id, "channel_id": self.lounge,
            "message_id": stream["id"],
        })
    }

    async fn hears_of(&self, live: &mut Live, stream: &Value) {
        while live.next().await != self.news(stream) {}
    }

    /// Only once someone else heard of the stream, because everyone hears of it at once.
    async fn heard_of_none(&self, others: &mut [Live]) {
        let last = self.ann.say(&self.channel, "that was all").await;
        for (which, live) in others.iter_mut().enumerate() {
            loop {
                let heard = live.next().await;
                assert_ne!(heard["type"], "stream_started", "number {which}");
                if heard["message"]["id"] == last["id"] {
                    break;
                }
            }
        }
    }

    async fn hide_lounge_from(&self, person: &Client) {
        let path = format!("/channels/{}/overrides/members/{}", self.lounge, person.id);
        self.ann.put(&path, json!({ "deny": ["view_channel"] })).await.ok(204);
    }

    async fn ten_minutes_pass(&self) {
        sqlx::query("UPDATE stream_follows SET told_at = told_at - interval '10 minutes'")
            .execute(&self.server.db)
            .await
            .unwrap();
    }
}

#[sqlx::test]
async fn following_is_kept_for_all_of_ones_devices_and_for_nobody_else(db: PgPool) {
    let s = Scene::new(db).await;
    assert_eq!(followed(&s.bob).await, json!([s.ann.id]));
    assert_eq!(followed(&s.ann).await, json!([]));

    let (mut other, mut anns) = (connect(&s.bob).await, connect(&s.ann).await);
    s.bob.delete(&path(&s.ann)).await.ok(204);
    other.next_of("notifications_changed").await;
    assert_eq!(followed(&s.bob).await, json!([]));
    follow(&s.bob, &s.ann).await;
    other.next_of("notifications_changed").await;
    // Repeating either changes nothing.
    follow(&s.bob, &s.ann).await;
    assert_eq!(followed(&s.bob).await, json!([s.ann.id]));

    // Ann hears nothing of it.
    let last = s.ann.say(&s.channel, "hello").await;
    assert_eq!(anns.next().await["message"]["id"], last["id"]);
}

#[sqlx::test]
async fn only_someone_in_the_same_server_can_be_followed(db: PgPool) {
    let s = Scene::new(db).await;
    let stranger = s.server.admin("eve").await;
    stranger.put(&path(&s.ann), Value::Null).await.ok(404);
    let nobody = format!("/me/stream-follows/{}", uuid::Uuid::new_v4());
    s.bob.put(&nobody, Value::Null).await.ok(404);
    s.bob.put(&path(&s.bob), Value::Null).await.ok(400);
    // Nor does it show whether Ann blocked someone.
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    s.ann.put(&format!("/me/whispers/blocked/{}", cat.id), Value::Null).await.ok(204);
    follow(&cat, &s.ann).await;
    assert_eq!(followed(&cat).await, json!([s.ann.id]));
    s.server.anyone().put(&path(&s.ann), Value::Null).await.ok(401);
}

#[sqlx::test]
async fn nobody_follows_more_than_a_thousand_people(db: PgPool) {
    let s = Scene::new(db).await;
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
        "WITH made AS (INSERT INTO users (id, username, display_name, password_hash)
             SELECT gen_random_uuid(), 'person' || n, '', '' FROM generate_series(1, 999) n
             RETURNING id)
         INSERT INTO stream_follows (follower_id, followed_id) SELECT '{}', id FROM made",
        s.bob.id
    )))
    .execute(&s.server.db)
    .await
    .unwrap();
    s.bob.put(&path(&cat), Value::Null).await.ok(409);
    // Repeating an earlier one still works.
    follow(&s.bob, &s.ann).await;
    s.bob.delete(&path(&s.ann)).await.ok(204);
    follow(&s.bob, &cat).await;
}

#[sqlx::test]
async fn only_followers_who_may_know_hear_of_a_stream(db: PgPool) {
    let s = Scene::new(db).await;
    let not_following = s.server.join(&s.ann, &s.id, "cat").await;
    let shut_out = s.follower("dan").await;
    s.hide_lounge_from(&shut_out).await;
    let blocked = s.follower("eve").await;
    s.ann.put(&format!("/me/whispers/blocked/{}", blocked.id), Value::Null).await.ok(204);
    let blocks = s.follower("fay").await;
    blocks.put(&format!("/me/whispers/blocked/{}", s.ann.id), Value::Null).await.ok(204);
    let busy = s.follower("gil").await;
    busy.put("/me/do-not-disturb", json!({ "on": true })).await.ok(204);
    let quiet = s.follower("hal").await;
    let level = json!({ "level": "nothing" });
    quiet.put(&format!("/channels/{}/notifications", s.lounge), level).await.ok(204);

    let muted_one = s.follower("jan").await;
    let mute = format!("/channels/{}/notifications/mute", s.lounge);
    muted_one.put(&mute, json!({ "on": true })).await.ok(204);
    let muted_all = s.follower("kim").await;
    let mute = format!("/servers/{}/notifications/mute", s.id);
    muted_all.put(&mute, json!({ "on": true })).await.ok(204);

    let mut bobs = connect(&s.bob).await;
    let mut others = Vec::new();
    let silent = [&shut_out, &blocked, &blocks, &busy, &quiet, &muted_one, &muted_all];
    for person in silent.into_iter().chain([&not_following, &s.ann]) {
        others.push(connect(person).await);
    }
    let gone = s.follower("ida").await;
    gone.delete(&format!("/servers/{}/members/{}", s.id, gone.id)).await.ok(204);
    let mut gones = connect(&gone).await;

    let stream = s.start("Late raid").await;
    s.hears_of(&mut bobs, &stream).await;
    s.heard_of_none(&mut others).await;
    let heard = time::timeout(Duration::from_secs(1), gones.next()).await;
    assert!(heard.is_err(), "{heard:?}");
}

#[sqlx::test]
async fn whoever_streams_decides_whether_followers_hear_of_it(db: PgPool) {
    let s = Scene::new(db).await;
    follow(&s.ann, &s.bob).await;
    let mut anns = connect(&s.ann).await;
    let mut bobs = connect(&s.bob).await;
    // An app from before this feature doesn't ask, so it tells nobody.
    s.stream(&s.ann, "", Value::Null).await;
    s.stream(&s.ann, "", json!(false)).await;
    let told = s.stream(&s.bob, "", json!(true)).await;
    s.hears_of(&mut anns, &told).await;
    s.heard_of_none(std::slice::from_mut(&mut bobs)).await;
}

#[sqlx::test]
async fn a_stream_that_starts_again_soon_tells_nobody_twice(db: PgPool) {
    let s = Scene::new(db).await;
    let mut bobs = connect(&s.bob).await;
    let first = s.start("first").await;
    s.hears_of(&mut bobs, &first).await;
    let late = s.follower("cat").await;
    let mut cats = connect(&late).await;
    let second = s.start("second").await;
    s.hears_of(&mut cats, &second).await;
    s.heard_of_none(std::slice::from_mut(&mut bobs)).await;

    s.ten_minutes_pass().await;
    let third = s.start("third").await;
    s.hears_of(&mut bobs, &third).await;
}

#[sqlx::test]
async fn a_phone_shows_a_stream_while_it_runs(db: PgPool) {
    let s = Scene::new(db).await;
    let mut phone = phone(&s.bob).await;
    assert_eq!(phone.next().await["notices"], json!([]));
    let stream = s.start("Late raid").await;
    let told = phone.next().await;
    let notice = &told["notices"][0];
    assert_eq!(told["notices"].as_array().unwrap().len(), 1);
    assert_eq!((&notice["message_id"], &notice["is_stream"]), (&stream["id"], &json!(true)));
    assert_eq!((&notice["author_name"], &notice["body"]), (&json!("ann"), &json!("Late raid")));
    assert_eq!(notice["channel_id"], json!(s.lounge));

    // An app from before this feature is left alone.
    assert_eq!(s.bob.quiet().await.next().await["notices"], json!([]));

    s.end(&stream).await;
    assert_eq!(phone.next().await["notices"], json!([]));
}

#[sqlx::test]
async fn a_phone_forgets_a_stream_that_was_seen_or_hidden(db: PgPool) {
    let s = Scene::new(db).await;
    let mut bobs = phone(&s.bob).await;
    bobs.next().await;
    let stream = s.start("").await;
    assert_eq!(bobs.next().await["notices"].as_array().unwrap().len(), 1);
    let read = json!({ "seq": stream["seq"] });
    s.bob.put(&format!("/channels/{}/read", s.lounge), read).await.ok(204);
    assert_eq!(bobs.next().await["notices"], json!([]));

    s.ten_minutes_pass().await;
    s.start("").await;
    assert_eq!(bobs.next().await["notices"].as_array().unwrap().len(), 1);
    s.hide_lounge_from(&s.bob).await;
    assert_eq!(bobs.next().await["notices"], json!([]));
}

#[sqlx::test]
async fn a_phone_shows_no_stream_that_its_owner_was_not_told_of(db: PgPool) {
    let s = Scene::new(db).await;
    let blocked = s.follower("cat").await;
    let busy = s.follower("dan").await;
    busy.put("/me/do-not-disturb", json!({ "on": true })).await.ok(204);
    let mut bobs = connect(&s.bob).await;
    let mut cats = connect(&blocked).await;
    let stream = s.start("").await;
    s.hears_of(&mut bobs, &stream).await;
    s.hears_of(&mut cats, &stream).await;

    // Ann blocks one of them afterwards, and the other can be disturbed again.
    assert_eq!(phone(&blocked).await.next().await["notices"].as_array().unwrap().len(), 1);
    s.ann.put(&format!("/me/whispers/blocked/{}", blocked.id), Value::Null).await.ok(204);
    assert_eq!(phone(&blocked).await.next().await["notices"], json!([]));
    busy.put("/me/do-not-disturb", json!({ "on": false })).await.ok(204);
    assert_eq!(phone(&busy).await.next().await["notices"], json!([]));
    // Someone who starts to follow later has nothing to catch up on.
    let late = s.follower("eve").await;
    assert_eq!(phone(&late).await.next().await["notices"], json!([]));
    // Whoever stops following has it taken away.
    s.bob.delete(&path(&s.ann)).await.ok(204);
    assert_eq!(phone(&s.bob).await.next().await["notices"], json!([]));
}
