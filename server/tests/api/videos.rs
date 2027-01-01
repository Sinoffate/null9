//! Watching videos together. When a video ends by itself is tested in `src/videos.rs`.

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, Live, Reply, TestServer, text},
    planned,
};

const YOUTUBE_ID: &str = "dQw4w9WgXcQ";

fn video(title: &str) -> Value {
    json!({ "title": title, "nonce": Uuid::new_v4(), "youtube_id": YOUTUBE_ID })
}

/// Returns the id of the video.
pub async fn start(who: &Client, channel: &str, title: &str) -> String {
    text(&who.post(&format!("/channels/{channel}/videos"), video(title)).await.ok(201)["id"])
}

async fn end(who: &Client, video: &str) -> Reply {
    who.post(&format!("/streams/{video}/end"), Value::Null).await
}

/// Skips what is not about videos.
async fn next(live: &mut Live) -> Value {
    loop {
        let heard = live.next().await;
        if heard["type"].as_str().is_some_and(|kind| kind.starts_with("video")) {
            return heard;
        }
    }
}

/// A device that watches.
pub struct Viewer {
    who: Client,
    live: Live,
    video: String,
}

impl Viewer {
    pub async fn new(who: &Client, video: &str) -> Self {
        let live = who.live(json!({})).await;
        let mut viewer = Self { who: who.clone(), live, video: video.into() };
        viewer.say("video_watch").await;
        assert_eq!(next(&mut viewer.live).await["type"], "video");
        viewer
    }

    async fn say(&mut self, kind: &str) {
        self.live.say(json!({ "type": kind, "video_id": self.video })).await;
    }

    pub async fn set(&self, revision: i64, playing: bool, position_ms: i64) -> Reply {
        let body = json!({ "revision": revision, "playing": playing, "position_ms": position_ms });
        self.who.put(&format!("/videos/{}/playback", self.video), body).await
    }

    /// Waits for a state that has this.
    async fn sees(&mut self, key: &str, value: Value) -> Value {
        loop {
            let heard = next(&mut self.live).await;
            assert_eq!(heard["type"], "video", "{heard}");
            if heard[key] == value {
                return heard;
            }
        }
    }

    /// Waits until this device is told that it does not watch any more, and why.
    async fn closed(&mut self) -> String {
        loop {
            let heard = next(&mut self.live).await;
            if heard["type"] == "video_closed" {
                assert_eq!(heard["video_id"], self.video);
                return text(&heard["reason"]);
            }
        }
    }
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

    async fn deny(&self, permissions: Value) {
        let path = format!("/channels/{}/overrides/members/{}", self.lounge, self.bob.id);
        let body = json!({ "deny": permissions, "knows_parts": true });
        self.ann.put(&path, body).await.ok(204);
    }

    async fn streams(&self, which: &str) -> Vec<Value> {
        let list = self.bob.get(&format!("/servers/{}/streams", self.id)).await.ok(200);
        list[which].as_array().unwrap().clone()
    }

    fn sorted(&self, who: &[&Client]) -> Value {
        let mut ids: Vec<&str> = who.iter().map(|person| person.id.as_str()).collect();
        ids.sort();
        json!(ids)
    }
}

#[sqlx::test]
async fn everyone_follows_the_same_moment(db: PgPool) {
    let s = Scene::new(db).await;
    let mut body = video(" Film night ");
    body["position_ms"] = json!(90_000);
    let path = format!("/channels/{}/videos", s.lounge);
    let made = s.ann.post(&path, body.clone()).await.ok(201);
    // Sending it again after a lost answer makes no second one.
    assert_eq!(s.ann.post(&path, body).await.ok(200)["id"], made["id"]);
    let id = text(&made["id"]);
    let mut anns = Viewer::new(&s.ann, &id).await;
    let mut bobs = Viewer::new(&s.bob, &id).await;

    let both = s.sorted(&[&s.ann, &s.bob]);
    let mut state = anns.sees("viewers", both.clone()).await;
    let started_at = state["moved_at"].as_i64().unwrap();
    let mut wanted = json!({
        "type": "video", "video_id": id, "channel_id": s.lounge, "started_by": s.ann.id,
        "youtube_id": YOUTUBE_ID, "viewers_control": true, "playing": false,
        "position_ms": 90_000, "moved_at": started_at, "revision": 1, "changed_by": s.ann.id,
        "viewers": both,
    });
    assert_eq!(state, wanted);

    // The one who changes it gets the same in the answer.
    let answer = bobs.set(1, true, 95_000).await.ok(200);
    state = anns.sees("revision", json!(2)).await;
    assert_eq!(state, bobs.sees("revision", json!(2)).await);
    assert!(state["moved_at"].as_i64().unwrap() >= started_at);
    for (key, value) in [
        ("playing", json!(true)),
        ("position_ms", json!(95_000)),
        ("revision", json!(2)),
        ("changed_by", json!(s.bob.id)),
        ("moved_at", state["moved_at"].clone()),
    ] {
        wanted[key] = value;
    }
    assert_eq!(state, wanted);
    wanted.as_object_mut().unwrap().remove("type");
    assert_eq!(answer, wanted);
    assert_eq!(s.ann.get(&format!("/videos/{id}")).await.ok(200), wanted);

    // Leaving, closing the app and watching something else all count.
    bobs.say("video_leave").await;
    anns.sees("viewers", json!([s.ann.id])).await;
    let phone = Viewer::new(&s.server.sign_in("bob").await, &id).await;
    anns.sees("viewers", both.clone()).await;
    drop(phone);
    anns.sees("viewers", json!([s.ann.id])).await;
    bobs.say("video_watch").await;
    anns.sees("viewers", both).await;
    let other = start(&s.bob, &s.lounge, "").await;
    bobs.live.say(json!({ "type": "video_watch", "video_id": other })).await;
    anns.sees("viewers", json!([s.ann.id])).await;
}

#[sqlx::test]
async fn two_changes_at_once_do_not_undo_each_other(db: PgPool) {
    let s = Scene::new(db).await;
    let id = start(&s.ann, &s.lounge, "").await;
    let (anns, bobs) = (Viewer::new(&s.ann, &id).await, Viewer::new(&s.bob, &id).await);
    anns.set(1, true, 0).await.ok(200);
    // Both press the button that pauses.
    let (one, two) = tokio::join!(anns.set(2, false, 1000), bobs.set(2, false, 1050));
    let mut results = [one.status, two.status];
    results.sort();
    assert_eq!(results, [200, 409]);
    let refused = if one.status == 409 { one } else { two };
    assert_eq!(refused.body["error"]["code"], "stale", "{}", refused.body);
    let state = s.bob.get(&format!("/videos/{id}")).await.ok(200);
    assert_eq!((&state["playing"], &state["revision"]), (&json!(false), &json!(3)));
}

#[sqlx::test]
async fn a_video_stands_among_the_streams(db: PgPool) {
    let s = Scene::new(db.clone()).await;
    let first = start(&s.ann, &s.lounge, "Film night").await;
    let mut anns = Viewer::new(&s.ann, &first).await;
    let running = s.streams("running").await;
    assert_eq!(running.len(), 1);
    // What an app from before this needs, to show it as a stream with a chat.
    assert_eq!(
        (&running[0]["is_stream"], &running[0]["body"]),
        (&json!(true), &json!("Film night"))
    );
    assert_eq!(running[0]["video_from"], "youtube");
    assert!(!running[0].to_string().contains(YOUTUBE_ID));
    let reply = json!({ "body": "hi", "thread_root_id": first });
    s.bob.post_message(&s.lounge, reply).await.ok(201);

    // A stream of the same device goes on beside it, and says nothing about a video.
    let stream = json!({ "nonce": Uuid::new_v4() });
    let path = format!("/channels/{}/streams", s.lounge);
    let stream = s.ann.post(&path, stream).await.ok(201);
    assert!(stream.get("video_from").is_none());
    assert_eq!(s.streams("running").await.len(), 2);

    // A person has one video at a time. What it was is forgotten with its end.
    let second = start(&s.ann, &s.lounge, "").await;
    assert_eq!(anns.closed().await, "over");
    let ended = s.streams("ended").await;
    assert_eq!((ended.len(), &ended[0]["id"]), (1, &json!(first)));
    assert_eq!((&ended[0]["video_from"], &ended[0]["reply_count"]), (&json!("youtube"), &json!(1)));
    s.bob.get(&format!("/videos/{first}")).await.ok(404);
    let known: Vec<Uuid> =
        sqlx::query_scalar("SELECT message_id FROM videos").fetch_all(&db).await.unwrap();
    assert_eq!(known, [second.parse::<Uuid>().unwrap()]);
    anns.say("video_watch").await;
    assert_eq!(anns.closed().await, "over");
}

/// Nothing may be in front of YouTube's player, and a planned stream is not a video.
#[sqlx::test]
async fn a_video_shows_no_counter_and_begins_no_planned_stream(db: PgPool) {
    let s = Scene::new(db.clone()).await;
    let server = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(server["has_videos"], true);
    let mut plan = planned::plan(&s.lounge, "My stream", 0);
    plan["starts_at"] = json!(planned::in_minutes(30));
    plan["is_stream"] = json!(true);
    planned::make(&s.ann, &s.id, plan).await.ok(201);

    let video = start(&s.ann, &s.lounge, "").await;
    let (begun, may_begin): (i64, bool) = sqlx::query_as(
        "SELECT (SELECT count(*) FROM planned_events WHERE stream_id IS NOT NULL), may_be_planned
         FROM streams",
    )
    .fetch_one(&db)
    .await
    .unwrap();
    assert_eq!((begun, may_begin), (0, false));

    let path = format!("/channels/{}/counters", s.lounge);
    let counter = s.ann.post(&path, json!({ "name": "Deaths" })).await.ok(201);
    let body = json!({ "counter_id": counter["id"], "corner": "top_left" });
    s.ann.put(&format!("/streams/{video}/counter"), body).await.ok(409);
}

#[sqlx::test]
async fn permissions_decide_who_starts_and_who_watches(db: PgPool) {
    let s = Scene::new(db).await;
    let path = format!("/channels/{}/videos", s.lounge);
    let id = start(&s.ann, &s.lounge, "").await;
    for permission in ["connect", "share_screen", "start_streams", "share_sound", "speak"] {
        s.deny(json!([permission])).await;
        s.bob.post(&path, video("")).await.ok(403);
    }
    s.deny(json!([])).await;
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let written = details["channels"].as_array().unwrap().iter().find(|c| c["kind"] == "text");
    let written = format!("/channels/{}/videos", text(&written.unwrap()["id"]));
    s.bob.post(&written, video("")).await.ok(403);

    // Losing `connect` ends the watching, and the page stays.
    let mut bobs = Viewer::new(&s.bob, &id).await;
    s.deny(json!(["connect"])).await;
    bobs.set(1, true, 0).await.ok(403);
    assert_eq!(bobs.closed().await, "not_allowed");
    bobs.say("video_watch").await;
    assert_eq!(bobs.closed().await, "not_allowed");
    let state = s.bob.get(&format!("/videos/{id}")).await.ok(200);
    assert_eq!((&state["viewers"], &state["revision"]), (&json!([]), &json!(1)));

    // Someone who can't see the channel learns nothing, not even that there is a video.
    s.deny(json!(["view_channel"])).await;
    bobs.say("video_watch").await;
    assert_eq!(bobs.closed().await, "not_allowed");
    bobs.set(1, true, 0).await.ok(404);
    s.bob.get(&format!("/videos/{id}")).await.ok(404);
    end(&s.bob, &id).await.ok(404);
    s.bob.post(&path, video("")).await.ok(404);
}

#[sqlx::test]
async fn only_someone_who_watches_controls_it_and_only_while_they_may(db: PgPool) {
    let s = Scene::new(db).await;
    let id = start(&s.ann, &s.lounge, "").await;
    let mut anns = Viewer::new(&s.ann, &id).await;
    let mut bobs = Viewer::new(&s.bob, &id).await;
    // Another device of his does not watch.
    let laptop = s.server.sign_in("bob").await;
    let path = format!("/videos/{id}/playback");
    let play = json!({ "revision": 1, "playing": true, "position_ms": 0 });
    laptop.put(&path, play).await.ok(409);

    let control = format!("/videos/{id}/control");
    s.bob.put(&control, json!({ "viewers_control": false })).await.ok(403);
    s.ann.put(&control, json!({ "viewers_control": false })).await.ok(204);
    assert_eq!(bobs.sees("viewers_control", json!(false)).await["revision"], 2);
    bobs.set(2, true, 0).await.ok(403);
    anns.set(2, true, 0).await.ok(200);
    s.ann.put(&control, json!({ "viewers_control": true })).await.ok(204);
    bobs.set(4, false, 1000).await.ok(200);
    anns.sees("changed_by", json!(s.bob.id)).await;
}

#[sqlx::test]
async fn moderators_can_end_it(db: PgPool) {
    let s = Scene::new(db).await;
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    let id = start(&s.bob, &s.lounge, "").await;
    let mut cats = Viewer::new(&cat, &id).await;
    end(&cat, &id).await.ok(403);
    // The owner may, and it is in the log. Ending it again changes nothing.
    end(&s.ann, &id).await.ok(204);
    assert_eq!(cats.closed().await, "over");
    end(&s.ann, &id).await.ok(204);
    let log = format!("/servers/{}/log?action=video_ended", s.id);
    let entries = s.ann.get(&log).await.ok(200)["entries"].clone();
    assert_eq!(entries.as_array().unwrap().len(), 1);
    assert_eq!(
        (&entries[0]["user_id"], &entries[0]["channel_id"]),
        (&json!(s.bob.id), &json!(s.lounge))
    );

    s.ann.give_role(&s.id, &cat, json!(["move_members"])).await;
    let anns = start(&s.ann, &s.lounge, "").await;
    end(&cat, &anns).await.ok(403);
    let id = start(&s.bob, &s.lounge, "").await;
    end(&cat, &id).await.ok(204);

    // Whoever is taken out of the channel shows nothing there any more.
    let id = start(&s.bob, &s.lounge, "").await;
    cats.video = id;
    cats.say("video_watch").await;
    let path = format!("/channels/{}/call/members/{}/removal", s.lounge, s.bob.id);
    s.ann.put(&path, Value::Null).await.ok(204);
    assert_eq!(cats.closed().await, "over");
    // Nobody else logs that end.
    let entries = s.ann.get(&log).await.ok(200)["entries"].clone();
    assert_eq!(entries.as_array().unwrap().len(), 2);
}

#[sqlx::test]
async fn deleting_the_channel_ends_it(db: PgPool) {
    let s = Scene::new(db).await;
    let id = start(&s.ann, &s.lounge, "").await;
    let mut bobs = Viewer::new(&s.bob, &id).await;
    s.ann.delete(&format!("/channels/{}", s.lounge)).await.ok(204);
    assert_eq!(bobs.closed().await, "over");
}

#[sqlx::test]
async fn anything_of_another_form_is_refused(db: PgPool) {
    let s = Scene::new(db).await;
    let path = format!("/channels/{}/videos", s.lounge);
    for (key, value) in [
        ("youtube_id", json!("https://youtu.be/dQw4w9WgXcQ")),
        ("youtube_id", json!("dQw4w9WgX?Q")),
        ("youtube_id", json!("")),
        ("youtube_id", Value::Null),
        ("position_ms", json!(-1)),
        ("position_ms", json!(86_400_001)),
        ("position_ms", json!(1.5)),
        ("title", json!("two\nlines")),
    ] {
        let mut body = video("");
        body[key] = value;
        s.ann.post(&path, body).await.ok(400);
    }
    assert!(s.streams("running").await.is_empty());

    let id = start(&s.ann, &s.lounge, "").await;
    let anns = Viewer::new(&s.ann, &id).await;
    for position in [-1, 86_400_001] {
        anns.set(1, true, position).await.ok(400);
    }
    anns.set(1, true, 86_400_000).await.ok(200);
    // A stream that is no video.
    let path = format!("/channels/{}/streams", s.lounge);
    let stream = s.ann.post(&path, json!({ "nonce": Uuid::new_v4() })).await.ok(201);
    s.ann.get(&format!("/videos/{}", text(&stream["id"]))).await.ok(404);
    // The nonce of a stream can't name a video.
    let mut body = video("");
    body["nonce"] = stream["nonce"].clone();
    s.ann.post(&format!("/channels/{}/videos", s.lounge), body).await.ok(409);
}

#[sqlx::test]
async fn an_app_can_compare_its_clock_but_not_too_often(db: PgPool) {
    let s = Scene::new(db).await;
    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;
    let ms = || (time::OffsetDateTime::now_utc().unix_timestamp_nanos() / 1_000_000) as i64;
    let before = ms();
    live.say(json!({ "type": "video_clock", "sent": -7 })).await;
    let heard = live.next().await;
    assert_eq!((&heard["type"], &heard["sent"]), (&json!("video_clock"), &json!(-7)));
    assert!((before..=ms()).contains(&heard["now"].as_i64().unwrap()));

    for sent in 0..100 {
        live.say(json!({ "type": "video_clock", "sent": sent })).await;
    }
    live.say(json!({ "type": "video_watch", "video_id": Uuid::new_v4() })).await;
    let mut answers = 0;
    let closed = loop {
        let heard = live.next().await;
        match heard["type"].as_str() {
            Some("video_clock") => answers += 1,
            _ => break heard,
        }
    };
    assert_eq!(closed["reason"], "try_again");
    assert!((29..40).contains(&answers), "{answers}");
}

#[sqlx::test]
async fn a_restart_does_not_lose_the_moment(db: PgPool) {
    let mut s = Scene::new(db.clone()).await;
    let id = start(&s.ann, &s.lounge, "").await;
    let anns = Viewer::new(&s.ann, &id).await;
    let before = anns.set(1, true, 60_000).await.ok(200);
    drop(anns);
    s.server.stop().await;
    let server = TestServer::start(db).await;
    let mut bobs = Viewer::new(&s.bob.on(&server), &id).await;
    bobs.say("video_watch").await;
    let after = bobs.sees("revision", json!(2)).await;
    for key in ["playing", "position_ms", "moved_at"] {
        assert_eq!(after[key], before[key], "{key}");
    }
}
