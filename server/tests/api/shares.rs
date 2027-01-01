//! The extra connection of a device that shares its screen from a separate program.

use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, TestServer, text},
    keys::Phone,
    permissions::claims,
    presence::{Media, device},
};

struct Scene {
    server: TestServer,
    media: Media,
    url: String,
    id: String,
    lounge: String,
    ann: Client,
    bob: Client,
    /// Bob, alone in the call of the lounge.
    phone: Phone,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let lounge = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let mut phone = Phone::new(&bob, &lounge).await;
        phone.join().await;
        phone.create_group().await;
        Self { server, media, url, id, lounge, ann, bob, phone }
    }

    fn token(&self) -> String {
        format!("/channels/{}/share", self.lounge)
    }

    fn member(&self, action: &str) -> String {
        format!("/channels/{}/call/members/{}/{action}", self.lounge, self.bob.id)
    }

    fn room(&self, people: &[&Value]) {
        self.media.set(json!({ (self.lounge.as_str()): people }));
    }

    async fn wait_for(&self, people: &[&Value]) {
        self.media.wait_for(&self.lounge, people).await;
    }

    /// Longer than it takes the server to look around.
    async fn assert_stays(&self, people: &[&Value]) {
        tokio::time::sleep(Duration::from_millis(2500)).await;
        self.wait_for(people).await;
    }

    async fn deny(&self, permissions: Value) {
        let details = self.ann.get(&format!("/servers/{}", self.id)).await.ok(200);
        let everyone = text(&details["roles"][0]["id"]);
        let path = format!("/channels/{}/overrides/{everyone}", self.lounge);
        let body = json!({ "deny": permissions, "knows_parts": true });
        self.ann.put(&path, body).await.ok(204);
    }
}

/// What the share of a device looks like on the media server.
pub fn share_of(device: &Value) -> Value {
    let mut share = device.clone();
    share["identity"] = json!(format!("{}:share", text(&device["identity"])));
    share["tracks"] = json!([{ "source": "SCREEN_SHARE" }]);
    share["permission"] = json!({
        "can_subscribe": false, "can_publish": true, "can_publish_sources": ["SCREEN_SHARE"],
    });
    share
}

/// The same, when it may send sound with the picture.
pub fn share_with_sound_of(device: &Value) -> Value {
    let mut share = share_of(device);
    share["permission"]["can_publish_sources"] = json!(["SCREEN_SHARE", "SCREEN_SHARE_AUDIO"]);
    share
}

fn person(sharing: bool, being_removed: bool) -> Value {
    json!({
        "sharing_screen": sharing, "muted": false, "being_removed": being_removed, "priority": false, "recording": false,
    })
}

#[sqlx::test]
async fn a_share_gets_a_token_that_only_sends_a_screen(db: PgPool) {
    let s = Scene::start(db).await;
    let call = s.bob.post(&format!("/channels/{}/call", s.lounge), Value::Null).await.ok(200);
    let share = s.bob.post(&s.token(), Value::Null).await.ok(200);
    assert_eq!((&share["url"], &share["room"]), (&call["url"], &call["room"]));
    let (own, claims) = (claims(&call), claims(&share));
    assert_eq!(claims["sub"], format!("{}:share", text(&own["sub"])));
    assert_eq!(claims["name"], "");
    let rights = json!({
        "room": s.lounge, "roomJoin": true, "canSubscribe": false, "canPublish": true,
        "canPublishData": false, "canPublishSources": ["screen_share"],
    });
    assert_eq!(claims["video"], rights);

    // Not for someone else's device, nor for another one of his.
    s.ann.post(&s.token(), Value::Null).await.ok(409);
    let mut anns = Phone::new(&s.ann, &s.lounge).await;
    anns.join().await;
    // She is only on her way in.
    s.ann.post(&s.token(), Value::Null).await.ok(409);
    s.server.sign_in("bob").await.post(&s.token(), Value::Null).await.ok(409);
    // A mute does not stop a picture, and doesn't change what a share may do.
    s.ann.put(&s.member("mute"), Value::Null).await.ok(204);
    let muted = s.bob.post(&s.token(), Value::Null).await.ok(200);
    assert_eq!(crate::permissions::claims(&muted)["video"], rights);
    s.deny(json!(["share_screen"])).await;
    s.bob.post(&s.token(), Value::Null).await.ok(403);
    s.deny(json!([])).await;
    s.ann.put(&s.member("removal"), Value::Null).await.ok(204);
    s.bob.post(&s.token(), Value::Null).await.ok(403);
    let stranger = s.server.admin("eve").await;
    stranger.post(&s.token(), Value::Null).await.ok(404);
}

#[sqlx::test]
async fn a_share_may_send_sound_only_when_asked_and_allowed(db: PgPool) {
    let s = Scene::start(db).await;
    let with_sound = format!("{}?sound=true", s.token());
    let rights = async |path: &str| {
        let token = s.bob.post(path, Value::Null).await.ok(200);
        claims(&token)["video"].clone()
    };
    let expected = |sources: Value| {
        json!({
            "room": s.lounge, "roomJoin": true, "canSubscribe": false, "canPublish": true,
            "canPublishData": false, "canPublishSources": sources,
        })
    };
    let (both, picture) = (
        expected(json!(["screen_share", "screen_share_audio"])),
        expected(json!(["screen_share"])),
    );
    assert_eq!(rights(&with_sound).await, both);
    assert_eq!(rights(&format!("{}?sound=false", s.token())).await, picture);
    // Nobody can check what is in it, so it would be a way around a mute.
    s.ann.put(&s.member("mute"), Value::Null).await.ok(204);
    assert_eq!(rights(&with_sound).await, picture);
    s.ann.delete(&s.member("mute")).await.ok(204);
    for denied in ["speak", "share_sound"] {
        s.deny(json!([denied])).await;
        assert_eq!(rights(&with_sound).await, picture);
    }
    // A share in the call is not a stream.
    s.deny(json!(["start_streams"])).await;
    assert_eq!(rights(&with_sound).await, both);
    s.deny(json!(["share_screen"])).await;
    s.bob.post(&with_sound, Value::Null).await.ok(403);
}

#[sqlx::test]
async fn a_share_belongs_to_its_device_in_presence(db: PgPool) {
    let s = Scene::start(db).await;
    let bobs = device(&s.bob, json!([])).await;
    let share = share_of(&bobs);
    let mut live = s.ann.live(json!({})).await;
    let lounge = |bob: Value| json!({ (s.lounge.as_str()): { (s.bob.id.as_str()): bob } });
    s.room(&[&bobs, &share]);
    let online = [&s.ann, &s.bob];
    live.wait_for_presence(&s.id, &online, lounge(person(true, false))).await;
    let mut quiet = share.clone();
    quiet["tracks"] = json!([]);
    s.room(&[&bobs, &quiet]);
    live.wait_for_presence(&s.id, &online, lounge(person(false, false))).await;
    s.assert_stays(&[&bobs, &quiet]).await;

    // Whoever is taken out is not gone before both of their connections are.
    s.media.slow_down(Duration::from_secs(1));
    s.ann.put(&s.member("removal"), Value::Null).await.ok(204);
    s.room(&[&share]);
    live.wait_for_presence(&s.id, &online, lounge(person(false, true))).await;
    s.wait_for(&[]).await;
    live.wait_for_presence(&s.id, &online, json!({})).await;
}

#[sqlx::test]
async fn a_share_ends_with_its_devices_place_in_the_call(db: PgPool) {
    let mut s = Scene::start(db).await;
    let anns = device(&s.ann, json!([])).await;
    let bobs = device(&s.bob, json!([])).await;
    let share = share_of(&bobs);
    let all = [&anns, &bobs, &share];
    s.room(&all);
    s.assert_stays(&all).await;

    // His device left the media server, or another one of his is there instead.
    s.room(&[&anns, &share]);
    s.wait_for(&[&anns]).await;
    let other = device(&s.server.sign_in("bob").await, json!([])).await;
    s.room(&[&other, &share]);
    s.wait_for(&[&other]).await;
    // One that is only on its way into the call.
    let mut waiting = Phone::new(&s.ann, &s.lounge).await;
    waiting.join().await;
    let strange = share_of(&anns);
    s.room(&[&anns, &strange]);
    s.wait_for(&[&anns]).await;

    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    s.room(&all);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    s.wait_for(&[&anns]).await;
    // An old token brings a changed app back in, but not for long.
    s.room(&all);
    s.wait_for(&[&anns]).await;
    s.ann.delete(&timeout).await.ok(204);

    s.phone = Phone::new(&s.bob, &s.lounge).await;
    waiting.leave().await;
    s.phone.join().await;
    s.phone.create_group().await;
    s.room(&all);
    s.assert_stays(&all).await;
    s.phone.leave().await;
    s.wait_for(&[&anns, &bobs]).await;
}

#[sqlx::test]
async fn moving_someone_ends_their_share_too(db: PgPool) {
    let s = Scene::start(db).await;
    let body = json!({ "name": "other", "kind": "voice" });
    let made = s.ann.post(&format!("/servers/{}/channels", s.id), body).await.ok(201);
    let to = json!({ "channel_id": made["id"] });
    let anns = device(&s.ann, json!([])).await;
    let bobs = device(&s.bob, json!([])).await;
    let share = share_of(&bobs);
    s.room(&[&anns, &bobs, &share]);
    s.ann.post(&s.member("move"), to.clone()).await.ok(204);
    // At once, and not only when the server looks around.
    assert_eq!(s.media.now(&s.lounge), json!([anns]));
    // A share alone is not someone in the call.
    s.room(&[&anns, &share]);
    s.ann.post(&s.member("move"), to).await.ok(409);
}

#[sqlx::test]
async fn a_share_never_gets_other_rights(db: PgPool) {
    let s = Scene::start(db).await;
    let bobs = device(&s.bob, json!([])).await;
    let share = share_of(&bobs);
    s.room(&[&bobs, &share]);
    for denied in [json!(["speak"]), json!([])] {
        s.deny(denied).await;
        s.assert_stays(&[&bobs, &share]).await;
        assert_eq!(s.media.now(&s.lounge)[1], share);
    }
    // Only the share ends, and the device stays in the call.
    s.deny(json!(["share_screen"])).await;
    s.wait_for(&[&bobs]).await;
    s.deny(json!([])).await;

    // One that has more rights than this server gives is not left alone.
    for (right, value) in [
        ("can_subscribe", json!(true)),
        ("can_publish_sources", json!(["SCREEN_SHARE", "MICROPHONE"])),
        ("can_publish_sources", json!(["SCREEN_SHARE", "SCREEN_SHARE_AUDIO", "MICROPHONE"])),
        ("can_publish_sources", json!(["SCREEN_SHARE_AUDIO"])),
        ("can_publish_sources", json!([])),
    ] {
        let mut wrong = share.clone();
        wrong["permission"][right] = value;
        s.room(&[&bobs, &wrong]);
        s.wait_for(&[&bobs]).await;
    }
}

#[sqlx::test]
async fn a_share_with_sound_ends_when_its_owner_may_not_speak(db: PgPool) {
    let s = Scene::start(db).await;
    let bobs = device(&s.bob, json!([])).await;
    let share = share_with_sound_of(&bobs);
    s.room(&[&bobs, &share]);
    s.assert_stays(&[&bobs, &share]).await;

    let mut muted = bobs.clone();
    muted["permission"]["can_publish_sources"] = json!(["SCREEN_SHARE"]);
    s.ann.put(&s.member("mute"), Value::Null).await.ok(204);
    s.wait_for(&[&muted]).await;
    // An old token brings a changed app back in, but not for long.
    s.room(&[&muted, &share]);
    s.wait_for(&[&muted]).await;
    // The app can go on with the picture.
    let quiet = share_of(&bobs);
    s.room(&[&muted, &quiet]);
    s.assert_stays(&[&muted, &quiet]).await;

    s.ann.delete(&s.member("mute")).await.ok(204);
    s.deny(json!(["share_sound"])).await;
    let mut talking = bobs.clone();
    talking["permission"]["can_publish_sources"] = json!(["MICROPHONE", "SCREEN_SHARE"]);
    s.room(&[&bobs, &share]);
    s.wait_for(&[&talking]).await;
}

#[sqlx::test]
async fn a_share_goes_on_when_the_server_starts_again(db: PgPool) {
    let mut s = Scene::start(db.clone()).await;
    let bobs = device(&s.bob, json!([])).await;
    let share = share_of(&bobs);
    s.room(&[&bobs, &share]);
    s.server.stop().await;
    // It takes a while until the server can read who is in the calls.
    let mut slow = db.begin().await.unwrap();
    sqlx::query("LOCK TABLE call_groups").execute(&mut *slow).await.unwrap();
    let _server = TestServer::start_with_media(db, &s.url).await;
    s.assert_stays(&[&bobs, &share]).await;
    slow.commit().await.unwrap();
    s.assert_stays(&[&bobs, &share]).await;
}

#[sqlx::test]
async fn a_share_takes_no_place_in_a_channel_for_few(db: PgPool) {
    let s = Scene::start(db).await;
    let group = s.ann.post(&format!("/servers/{}/groups", s.id), json!({ "name": "g" })).await;
    let body = json!({
        "name": "few", "kind": "voice", "group_id": group.ok(201)["id"],
        "temporary": { "max_people": 1 },
    });
    let made = s.ann.post(&format!("/servers/{}/channels", s.id), body).await.ok(201);
    let channel = text(&made["id"]);
    let mut phone = Phone::new(&s.bob, &channel).await;
    phone.join().await;
    phone.create_group().await;

    let bobs = device(&s.bob, json!([])).await;
    let share = share_of(&bobs);
    let room = |people: Value| s.media.set(json!({ (channel.as_str()): people }));
    room(json!([bobs, share]));
    tokio::time::sleep(Duration::from_millis(2500)).await;
    s.media.wait_for(&channel, &[&bobs, &share]).await;

    // Someone who does not fit goes, with their share.
    let eve = s.server.join(&s.ann, &s.id, "eve").await;
    let eves = device(&eve, json!([])).await;
    room(json!([bobs, share, eves, share_of(&eves)]));
    s.media.wait_for(&channel, &[&bobs, &share]).await;
}
