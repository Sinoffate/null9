//! Muting people in a call, taking them out, and moving them.

use std::time::{Duration, Instant};

use crate::{
    common::{Client, TestServer, text},
    permissions::claims,
    presence::{Media, device},
};
use serde_json::{Value, json};
use sqlx::PgPool;

struct Scene {
    server: TestServer,
    media: Media,
    id: String,
    lounge: String,
    ann: Client,
    /// Has the ready-made Moderator role.
    mod_: Client,
    bob: Client,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let lounge = ann.voice_channel(&id).await;
        let mod_ = server.join(&ann, &id, "mod").await;
        let bob = server.join(&ann, &id, "bob").await;
        let ready = ann.get("/ready-made-roles").await.ok(200)[0]["permissions"].clone();
        ann.give_role(&id, &mod_, ready).await;
        Self { server, media, id, lounge, ann, mod_, bob }
    }

    fn path(&self, who: &Client, action: &str) -> String {
        format!("/channels/{}/call/members/{}/{action}", self.lounge, who.id)
    }

    /// The lounge as this person's app gets it.
    async fn seen(&self, who: &Client) -> Value {
        let details = who.get(&format!("/servers/{}", self.id)).await.ok(200);
        let channels = details["channels"].as_array().unwrap();
        channels.iter().find(|c| c["id"] == json!(self.lounge)).unwrap().clone()
    }

    async fn may(&self, who: &Client, permission: &str) -> bool {
        self.seen(who).await["permissions"].as_array().unwrap().contains(&json!(permission))
    }

    async fn make_voice(&self, name: &str) -> String {
        let body = json!({ "name": name, "kind": "voice" });
        text(&self.ann.post(&format!("/servers/{}/channels", self.id), body).await.ok(201)["id"])
    }

    /// What was logged about Bob, oldest first.
    async fn logged(&self) -> Vec<String> {
        let path = format!("/servers/{}/log?user_id={}", self.id, self.bob.id);
        let page = self.ann.get(&path).await.ok(200);
        page["entries"].as_array().unwrap().iter().rev().map(|e| text(&e["action"])).collect()
    }
}

fn may_send(sources: Value) -> Value {
    json!({
        "can_subscribe": true, "can_publish": sources != json!([]), "can_publish_data": false,
        "can_publish_sources": sources,
    })
}

#[sqlx::test]
async fn a_mute_is_kept_by_the_server_until_a_moderator_ends_it(db: PgPool) {
    let s = Scene::start(db).await;
    // Administrators can be muted as well, by someone above them.
    let admin = s.ann.give_role(&s.id, &s.bob, json!(["administrator"])).await;
    let bobs = device(&s.bob, json!([])).await;
    s.media.set(json!({ (s.lounge.as_str()): [bobs] }));
    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;
    let path = s.path(&s.bob, "mute");

    s.ann.put(&path, Value::Null).await.ok(204);
    let news = live.next_of("call_muted").await;
    assert_eq!((&news["channel_id"], &news["by"]), (&json!(s.lounge), &json!(s.ann.id)));
    // Not even screen sound, which could carry a microphone.
    s.media.wait_for_permission(&s.lounge, &may_send(json!(["CAMERA", "SCREEN_SHARE"]))).await;
    let calls = json!({ (s.lounge.as_str()): {
        (s.bob.id.as_str()): { "sharing_screen": false, "muted": true, "being_removed": false, "priority": false, "recording": false } } });
    live.wait_for_presence(&s.id, &[&s.bob], calls).await;
    assert!(!s.may(&s.bob, "speak").await && s.may(&s.bob, "connect").await);
    assert_eq!(s.seen(&s.bob).await["muted"], true);
    let why = format!("/channels/{}/access/{}", s.lounge, s.bob.id);
    let why = s.ann.get(&why).await.ok(200);
    let speak = why["permissions"].as_array().unwrap();
    let speak = speak.iter().find(|p| p["permission"] == "speak").unwrap();
    assert_eq!((&speak["allowed"], &speak["decided_by"]), (&json!(false), &json!("mute")));

    // He cannot end it himself, and leaving does not either.
    s.bob.delete(&path).await.ok(403);
    s.ann.delete(&format!("/servers/{}/members/{}/roles/{admin}", s.id, s.bob.id)).await.ok(204);
    s.bob.delete(&format!("/servers/{}/members/{}", s.id, s.bob.id)).await.ok(204);
    let code = s.ann.invite(&s.id).await;
    s.bob.post("/invites/accept", json!({ "code": code })).await.ok(200);
    assert!(!s.may(&s.bob, "speak").await);
    let listed = s.mod_.get(&format!("/channels/{}/call/limits", s.lounge)).await.ok(200);
    assert_eq!(listed.as_array().unwrap().len(), 1);
    assert_eq!((&listed[0]["user_id"], &listed[0]["kind"]), (&json!(s.bob.id), &json!("muted")));

    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;
    // Muting twice changes nothing, so it tells nobody.
    s.mod_.put(&path, Value::Null).await.ok(204);
    s.mod_.delete(&path).await.ok(204);
    assert_eq!(live.next_of("call_unmuted").await["by"], json!(s.mod_.id));
    assert!(s.may(&s.bob, "speak").await);
    s.mod_.delete(&path).await.ok(404);
    let logged = s.logged().await;
    let voice: Vec<_> = logged.iter().filter(|a| a.ends_with("muted")).collect();
    assert_eq!(voice, ["member_muted", "member_unmuted"]);
}

#[sqlx::test]
async fn someone_taken_out_stays_out_until_they_are_let_in(db: PgPool) {
    let s = Scene::start(db).await;
    let (host, bobs) = (device(&s.ann, json!([])).await, device(&s.bob, json!([])).await);
    let both = json!({ (s.lounge.as_str()): [host, bobs] });
    s.media.set(both.clone());
    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;
    let path = s.path(&s.bob, "removal");
    let call = format!("/channels/{}/call", s.lounge);
    s.bob.post(&call, Value::Null).await.ok(200);

    // It is kept even when the media server is away at that moment.
    s.media.fail();
    s.mod_.put(&path, Value::Null).await.ok(204);
    assert_eq!(live.next_of("call_removed").await["by"], json!(s.mod_.id));
    s.media.set(both.clone());
    s.media.wait_for(&s.lounge, &[&host]).await;
    s.bob.post(&call, Value::Null).await.ok(403);
    assert_eq!(s.seen(&s.bob).await["removed"], true);
    // Nor does a token from before help.
    s.media.set(both);
    s.media.wait_for(&s.lounge, &[&host]).await;

    s.bob.delete(&path).await.ok(403);
    s.mod_.delete(&path).await.ok(204);
    live.next_of("call_let_in").await;
    s.bob.post(&call, Value::Null).await.ok(200);
    assert_eq!(s.logged().await, ["member_taken_out", "member_let_in"]);
}

#[sqlx::test]
async fn moving_takes_the_right_to_do_so_in_both_channels(db: PgPool) {
    let s = Scene::start(db).await;
    let other = s.make_voice("other").await;
    let roles = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200)["roles"].clone();
    let base = roles.as_array().unwrap().iter().find(|r| r["position"] == 0).unwrap();
    let limit = format!("/channels/{other}/overrides/{}", text(&base["id"]));
    let own = |who: &Client| format!("/channels/{other}/overrides/members/{}", who.id);
    let (host, bobs) = (device(&s.ann, json!([])).await, device(&s.bob, json!([])).await);
    let mut phone = bobs.clone();
    let session = text(&device(&s.server.sign_in("bob").await, json!([])).await["identity"]);
    phone["identity"] = json!(session);
    s.media.set(json!({ (s.lounge.as_str()): [host, bobs, phone], (other.as_str()): [] }));
    let path = s.path(&s.bob, "move");
    let there = json!({ "channel_id": other });
    let refuse = async |status: u16| {
        s.mod_.post(&path, there.clone()).await.ok(status);
        s.media.wait_for(&s.lounge, &[&host, &bobs, &phone]).await;
    };

    // The mover has to see the other channel, and be allowed to move people there.
    s.ann.put(&own(&s.mod_), json!({ "deny": ["view_channel"] })).await.ok(204);
    refuse(404).await;
    s.ann.put(&own(&s.mod_), json!({ "deny": ["move_members"] })).await.ok(204);
    refuse(403).await;
    s.ann.put(&own(&s.mod_), json!({})).await.ok(204);
    // The person has to be allowed in.
    s.ann.put(&limit, json!({ "deny": ["connect"] })).await.ok(204);
    refuse(403).await;
    s.ann.put(&limit, json!({})).await.ok(204);
    let text_channel = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200)["channels"].clone();
    let text_channel =
        text_channel.as_array().unwrap().iter().find(|c| c["kind"] == "text").unwrap()["id"]
            .clone();
    s.mod_.post(&path, json!({ "channel_id": text_channel })).await.ok(403);
    s.mod_.post(&path, json!({ "channel_id": s.lounge })).await.ok(409);
    s.mod_.post(&path, json!({ "channel_id": uuid::Uuid::now_v7() })).await.ok(404);
    s.bob.post(&path, there.clone()).await.ok(403);

    s.media.fail();
    s.mod_.post(&path, there.clone()).await.ok(503);
    assert!(s.logged().await.is_empty());
    s.media.set(json!({ (s.lounge.as_str()): [host, bobs, phone] }));
    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;
    s.mod_.post(&path, there.clone()).await.ok(204);
    s.media.wait_for(&s.lounge, &[&host]).await;
    let news = live.next_of("call_moved").await;
    assert_eq!((&news["channel_id"], &news["to_channel_id"]), (&json!(s.lounge), &json!(other)));
    assert_eq!(news["by"], json!(s.mod_.id));
    assert_eq!(s.logged().await, ["member_moved_out", "member_moved_in"]);
    // He may go back, and is no longer there to be moved.
    s.bob.post(&format!("/channels/{}/call", s.lounge), Value::Null).await.ok(200);
    s.mod_.post(&path, there).await.ok(409);
}

#[sqlx::test]
async fn nobody_acts_on_someone_at_or_above_their_rank(db: PgPool) {
    let s = Scene::start(db).await;
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    // One exception is enough to moderate a single channel, but ranks still count.
    let own = format!("/channels/{}/overrides/members/{}", s.lounge, cat.id);
    let allow = json!({ "allow": ["mute_members", "move_members"] });
    s.ann.put(&own, allow).await.ok(204);
    let there = json!({ "channel_id": s.make_voice("other").await });
    for (who, target) in [
        (&s.mod_, &s.ann),
        (&s.mod_, &s.mod_),
        (&s.ann, &s.ann),
        (&cat, &s.mod_),
        (&cat, &s.bob),
        (&s.bob, &cat),
    ] {
        who.put(&s.path(target, "mute"), Value::Null).await.ok(403);
        who.put(&s.path(target, "removal"), Value::Null).await.ok(403);
        who.post(&s.path(target, "move"), there.clone()).await.ok(403);
    }
    s.bob.get(&format!("/channels/{}/call/limits", s.lounge)).await.ok(403);

    // Text channels hold no calls, and strangers cannot be limited in advance.
    let general = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200)["channels"].clone();
    let general = general.as_array().unwrap().iter().find(|c| c["kind"] == "text").unwrap().clone();
    let path = format!("/channels/{}/call/members/{}/mute", text(&general["id"]), s.bob.id);
    s.mod_.put(&path, Value::Null).await.ok(403);
    let stranger = s.server.admin("eve").await;
    s.mod_.put(&s.path(&stranger, "mute"), Value::Null).await.ok(404);

    // Whoever becomes the owner is no longer held by a mute.
    s.mod_.put(&s.path(&s.bob, "mute"), Value::Null).await.ok(204);
    let owner = json!({ "user_id": s.bob.id });
    s.ann.put(&format!("/servers/{}/owner", s.id), owner).await.ok(204);
    assert!(s.may(&s.bob, "speak").await);
}

#[sqlx::test]
async fn a_slow_media_server_does_not_hold_up_everything_else(db: PgPool) {
    let s = Scene::start(db).await;
    let there = json!({ "channel_id": s.make_voice("other").await });
    // Each answer comes in time, but together they take too long.
    let mut devices = vec![device(&s.bob, json!([])).await];
    for _ in 0..3 {
        devices.push(device(&s.server.sign_in("bob").await, json!([])).await);
    }
    s.media.slow_down(Duration::from_millis(1500));
    s.media.set(json!({ (s.lounge.as_str()): devices }));
    let started = Instant::now();
    s.mod_.post(&s.path(&s.bob, "move"), there).await.ok(503);
    assert!(started.elapsed() < Duration::from_secs(5), "{:?}", started.elapsed());
    assert!(s.logged().await.is_empty());
}

#[sqlx::test]
async fn a_stopped_camera_stays_off_until_a_moderator_allows_it(db: PgPool) {
    let s = Scene::start(db).await;
    let bobs = device(&s.bob, json!([{ "source": "CAMERA" }])).await;
    s.media.set(json!({ (s.lounge.as_str()): [bobs] }));
    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;
    let path = s.path(&s.bob, "camera-stop");
    s.bob.put(&path, Value::Null).await.ok(403);
    s.mod_.put(&s.path(&s.ann, "camera-stop"), Value::Null).await.ok(403);

    s.mod_.put(&path, Value::Null).await.ok(204);
    let news = live.next_of("call_camera_stopped").await;
    assert_eq!((&news["channel_id"], &news["by"]), (&json!(s.lounge), &json!(s.mod_.id)));
    let voice_and_screen = json!(["MICROPHONE", "SCREEN_SHARE", "SCREEN_SHARE_AUDIO"]);
    s.media.wait_for_permission(&s.lounge, &may_send(voice_and_screen)).await;
    assert!(!s.may(&s.bob, "use_camera").await && s.may(&s.bob, "speak").await);
    let seen = s.seen(&s.bob).await;
    assert_eq!((&seen["camera_stopped"], &seen["muted"]), (&json!(true), &json!(false)));
    let why = format!("/channels/{}/access/{}", s.lounge, s.bob.id);
    let why = s.ann.get(&why).await.ok(200);
    let camera = why["permissions"].as_array().unwrap();
    let camera = camera.iter().find(|p| p["permission"] == "use_camera").unwrap();
    assert_eq!(camera["decided_by"], "camera_stop");
    let person = json!({ "sharing_screen": false, "has_camera_on": true, "camera_stopped": true,
        "muted": false, "being_removed": false, "priority": false, "recording": false });
    let calls = json!({ (s.lounge.as_str()): { (s.bob.id.as_str()): person } });
    live.wait_for_presence(&s.id, &[&s.bob], calls).await;

    // Neither he nor a new token gets around it.
    s.bob.delete(&path).await.ok(403);
    let call = s.bob.post(&format!("/channels/{}/call", s.lounge), Value::Null).await.ok(200);
    let sources = json!(["microphone", "screen_share", "screen_share_audio"]);
    assert_eq!(claims(&call)["video"]["canPublishSources"], sources);
    let limits = format!("/channels/{}/call/limits", s.lounge);
    let listed = s.mod_.get(&format!("{limits}?cameras=true")).await.ok(200);
    assert_eq!(listed[0]["kind"], "camera_stopped");
    // An app from before would show it as a mute.
    assert_eq!(s.mod_.get(&limits).await.ok(200), json!([]));

    s.mod_.delete(&path).await.ok(204);
    assert_eq!(live.next_of("call_camera_allowed").await["by"], json!(s.mod_.id));
    assert!(s.may(&s.bob, "use_camera").await);
    s.mod_.delete(&path).await.ok(404);
    assert_eq!(s.logged().await, ["member_camera_stopped", "member_camera_allowed"]);
}
