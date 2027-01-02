//! Watching a share without joining the call, over real connections and with real MLS
//! clients. `src/keys/watch/tests.rs` covers what can go wrong within a watch group.

use std::time::Duration;

use null9_call_keys::{Call, rules::read_key_package};
use openmls::prelude::{OpenMlsProvider, ProtocolVersion};
use openmls_rust_crypto::OpenMlsRustCrypto;
use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, Live, TestServer, text},
    keys::{Phone, base64, bytes, clients::App},
    permissions::claims,
    presence::{Media, device},
};

/// One end of a watch group.
pub struct End {
    app: App,
    pub live: Live,
    pub group: String,
}

impl End {
    pub async fn new(person: &Client, live: Live) -> Self {
        Self::on(text(&device(person, json!([])).await["identity"]), live)
    }

    pub fn on(identity: String, live: Live) -> Self {
        Self { app: App::new(&identity), live, group: String::new() }
    }

    pub async fn say(&mut self, kind: &str, mut message: Value) {
        message["type"] = json!(kind);
        message["group_id"] = json!(self.group);
        self.live.say(message).await;
    }

    pub async fn hear_of(&mut self, kind: &str) -> Value {
        loop {
            let message = self.live.next().await;
            if message["type"].as_str().is_some_and(|kind| kind.starts_with("watch_")) {
                assert_eq!(message["type"], kind, "{message}");
                assert_eq!(message["group_id"], json!(self.group));
                return message;
            }
        }
    }

    pub async fn start(&mut self, channel: &str) {
        self.start_with(channel, json!({})).await;
    }

    pub async fn start_with(&mut self, channel: &str, message: Value) {
        self.start_as("watch_start", channel, message).await;
    }

    pub async fn start_as(&mut self, kind: &str, channel: &str, mut message: Value) {
        let id = Uuid::new_v4();
        let server_key = ed25519_dalek::SigningKey::from_bytes(&[7; 32]).verifying_key();
        let call = Call { group_id: id, server_key: server_key.to_bytes() };
        let info = base64(self.app.create(id, call.settings().unwrap()));
        self.group = id.to_string();
        (message["channel_id"], message["group_info"]) = (json!(channel), info);
        self.say(kind, message).await;
    }

    /// A message to everyone in the group.
    pub fn seal(&mut self, text: &[u8]) -> Vec<u8> {
        self.app.seal(text)
    }

    /// `None` if this device can't read it.
    pub fn open(&mut self, message: &[u8]) -> Option<Vec<u8>> {
        self.app.open(message)
    }

    pub async fn ask(&mut self, group: &str) {
        self.group = group.into();
        self.app = App::new(&self.app.name);
        let package = base64(self.app.package());
        self.say("watch_ask", json!({ "key_package": package })).await;
    }

    async fn ask_with(&mut self, group: &str, formats: Value) {
        self.group = group.into();
        self.app = App::new(&self.app.name);
        let package = base64(self.app.package());
        self.say("watch_ask", json!({ "key_package": package, "formats": formats })).await;
    }

    pub async fn ended(&mut self) -> String {
        text(&self.hear_of("watch_ended").await["reason"])
    }

    pub async fn let_in(&mut self) {
        let offer = self.hear_of("watch_offer").await;
        let crypto = OpenMlsRustCrypto::default();
        let package = read_key_package(&bytes(&offer["key_package"])).unwrap();
        let package = package.validate(crypto.crypto(), ProtocolVersion::Mls10).unwrap();
        let name = package.hash_ref(crypto.crypto()).unwrap();
        self.say("watch_let_in", json!({ "packages": [base64(name.as_slice())] })).await;
    }

    /// Makes the change that the server asks for. Nobody else has to be ready for it.
    pub async fn commit(&mut self, taken_out: bool) {
        let asked = self.hear_of("watch_proposals").await;
        assert_eq!((&asked["commit_now"], &asked["taken_out"]), (&json!(true), &json!(taken_out)));
        let list: Vec<Vec<u8>> = asked["proposals"].as_array().unwrap().iter().map(bytes).collect();
        self.app.take(&list);
        let (commit, welcome) = self.app.commit(None);
        let body = json!({
            "epoch": asked["epoch"], "commit": base64(commit), "welcome": welcome.map(base64),
        });
        self.say("watch_commit", body).await;
        self.hear_of("watch_commit").await;
        self.app.use_own();
        self.hear_of("watch_everyone_ready").await;
    }

    pub async fn welcome(&mut self, sharer: &Self) {
        let welcome = self.hear_of("watch_welcome").await;
        assert_eq!(welcome["sharer"], json!(sharer.app.name));
        self.app.join(&bytes(&welcome["welcome"]));
        assert_eq!(self.app.tag(), sharer.app.tag());
    }
}

/// Ann shares her screen in the lounge, and Bob is in no call.
struct Scene {
    server: TestServer,
    media: Media,
    id: String,
    lounge: String,
    ann: Client,
    bob: Client,
    sharer: End,
    viewer: End,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let lounge = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let mut phone = Phone::new(&ann, &lounge).await;
        phone.join().await;
        phone.create_group().await;
        let mut sharer = End::new(&ann, phone.live).await;
        sharer.start(&lounge).await;
        sharer.hear_of("watch_started").await;
        let viewer = End::new(&bob, bob.live(json!({})).await).await;
        Self { server, media, id, lounge, ann, bob, sharer, viewer }
    }

    fn token(&self) -> String {
        format!("/channels/{}/watch", self.lounge)
    }

    async fn watch(&mut self) {
        self.viewer.ask(&self.sharer.group).await;
        self.sharer.let_in().await;
        self.sharer.commit(false).await;
        self.viewer.welcome(&self.sharer).await;
    }

    async fn deny(&self, permissions: Value) {
        let path = format!("/channels/{}/overrides/members/{}", self.lounge, self.bob.id);
        self.ann.put(&path, json!({ "deny": permissions })).await.ok(204);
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
}

/// What the connection for the voice of someone who shares looks like on the media server.
fn voice_of(device: &Value) -> Value {
    let mut voice = device.clone();
    voice["identity"] = json!(format!("{}:voice:share", text(&device["identity"])));
    voice["permission"] = json!({
        "can_subscribe": false, "can_publish": true,
        "can_publish_sources": ["SCREEN_SHARE_AUDIO"],
    });
    voice
}

/// What the connection of someone who only watches looks like on the media server.
fn watching(device: &Value) -> Value {
    let mut watching = device.clone();
    watching["identity"] = json!(format!("{}:watch", text(&device["identity"])));
    watching["permission"] = json!({ "can_subscribe": true });
    watching
}

#[sqlx::test]
async fn a_viewer_gets_a_token_that_only_receives(db: PgPool) {
    let mut s = Scene::start(db).await;
    // Not before the sharer let them in.
    s.bob.post(&s.token(), Value::Null).await.ok(409);
    s.watch().await;
    let watch = s.bob.post(&s.token(), Value::Null).await.ok(200);
    assert_eq!((&watch["room"], &watch["url"]), (&json!(s.lounge), &json!("wss://calls.example")));
    let claims = claims(&watch);
    assert_eq!(claims["sub"], format!("{}:watch", s.viewer.app.name));
    assert_eq!(claims["name"], "");
    assert_eq!(
        claims["video"],
        json!({
            "room": s.lounge, "roomJoin": true, "canSubscribe": true, "canPublish": false,
            "canPublishData": false, "canPublishSources": [],
        })
    );
    // Not for another device of his, nor for the one who shares.
    s.server.sign_in("bob").await.post(&s.token(), Value::Null).await.ok(409);
    s.ann.post(&s.token(), Value::Null).await.ok(409);
    s.deny(json!(["connect"])).await;
    s.bob.post(&s.token(), Value::Null).await.ok(403);
    s.deny(json!(["view_channel"])).await;
    s.bob.post(&s.token(), Value::Null).await.ok(404);
}

#[sqlx::test]
async fn the_sharer_hears_which_formats_a_viewer_can_play(db: PgPool) {
    let mut s = Scene::start(db).await;
    let group = s.sharer.group.clone();
    // Apps before this said nothing.
    s.viewer.ask(&group).await;
    assert_eq!(s.sharer.hear_of("watch_offer").await["formats"], json!([]));
    // A name that the server doesn't know may come from a newer app, and goes no further.
    s.viewer.ask_with(&group, json!(["av1", "h265", "h265", "<b>h266</b>"])).await;
    s.sharer.hear_of("watch_offer_ended").await;
    assert_eq!(s.sharer.hear_of("watch_offer").await["formats"], json!(["h265", "av1"]));
    for wrong in [json!(vec!["h265"; 9]), json!("h265"), json!([265]), Value::Null] {
        s.viewer.ask_with(&group, wrong).await;
        let refused = s.viewer.hear_of("watch_refused").await;
        assert_eq!((&refused["about"], &refused["code"]), (&json!("watch_ask"), &json!("invalid")));
    }
}

#[sqlx::test]
async fn a_viewer_is_not_in_the_call_and_the_share_can_be_found(db: PgPool) {
    let mut s = Scene::start(db).await;
    let anns = device(&s.ann, json!([])).await;
    let bobs = watching(&device(&s.bob, json!([])).await);
    let mut live = s.ann.live(json!({})).await;
    s.watch().await;
    s.room(&[&anns, &bobs]);
    // Also while the sharer sends nothing, because nobody watches.
    let person = json!({
        "sharing_screen": true, "muted": false, "being_removed": false, "priority": false, "recording": false,
        "watch_groups": [s.sharer.group],
    });
    let calls = json!({ (s.lounge.as_str()): { (s.ann.id.as_str()): person } });
    live.wait_for_presence(&s.id, &[&s.ann, &s.bob], calls).await;
    s.assert_stays(&[&anns, &bobs]).await;

    s.sharer.say("watch_leave", json!({})).await;
    assert_eq!(s.viewer.ended().await, "over");
    s.wait_for(&[&anns]).await;
    let person = json!({ "sharing_screen": false, "muted": false, "being_removed": false, "priority": false, "recording": false });
    let calls = json!({ (s.lounge.as_str()): { (s.ann.id.as_str()): person } });
    live.wait_for_presence(&s.id, &[&s.ann, &s.bob], calls).await;
}

#[sqlx::test]
async fn a_viewer_who_may_not_watch_any_more_is_cut_off(db: PgPool) {
    let mut s = Scene::start(db).await;
    let anns = device(&s.ann, json!([])).await;
    let bobs = watching(&device(&s.bob, json!([])).await);
    let both = [&anns, &bobs];
    s.watch().await;
    s.room(&both);
    // Being muted doesn't matter to someone who says nothing.
    let member = format!("/channels/{}/call/members/{}", s.lounge, s.bob.id);
    s.ann.put(&format!("{member}/mute"), Value::Null).await.ok(204);
    s.assert_stays(&both).await;

    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    for (path, body) in
        [(format!("{member}/removal"), Value::Null), (timeout, json!({ "minutes": 5 }))]
    {
        s.ann.put(&path, body).await;
        assert_eq!(s.viewer.ended().await, "removed");
        s.wait_for(&[&anns]).await;
        s.sharer.commit(true).await;
        // An old token brings a changed app back in, but not for long.
        s.room(&both);
        s.wait_for(&[&anns]).await;
        let group = s.sharer.group.clone();
        s.viewer.ask(&group).await;
        let reason = s.viewer.ended().await;
        assert!(reason == "removed" || reason == "gone", "{reason}");
        s.ann.delete(&path).await.ok(204);
        tokio::time::sleep(Duration::from_secs(2)).await;
        s.watch().await;
        s.room(&both);
        s.assert_stays(&both).await;
    }

    // The sharer takes him out.
    s.sharer.say("watch_take_out", json!({ "user_id": s.bob.id })).await;
    assert_eq!(s.viewer.ended().await, "taken_out");
    s.wait_for(&[&anns]).await;
    s.bob.post(&s.token(), Value::Null).await.ok(409);
}

#[sqlx::test]
async fn a_watch_connection_never_gets_other_rights(db: PgPool) {
    let mut s = Scene::start(db).await;
    let anns = device(&s.ann, json!([])).await;
    let bobs = watching(&device(&s.bob, json!([])).await);
    s.watch().await;
    for (right, value) in [
        ("can_subscribe", json!(false)),
        // Without a list, LiveKit takes any source.
        ("can_publish", json!(true)),
        ("can_publish_data", json!(true)),
        ("can_update_metadata", json!(true)),
        ("hidden", json!(true)),
    ] {
        let mut wrong = bobs.clone();
        wrong["permission"][right] = value;
        s.room(&[&anns, &wrong]);
        s.wait_for(&[&anns]).await;
    }
    s.room(&[&anns, &bobs]);
    s.assert_stays(&[&anns, &bobs]).await;
    assert_eq!(s.media.now(&s.lounge)[1], bobs);
}

#[sqlx::test]
async fn only_the_sharer_gets_a_token_for_their_voice(db: PgPool) {
    let mut s = Scene::start(db).await;
    s.watch().await;
    let path = format!("/channels/{}/share-voice", s.lounge);
    let voice = s.ann.post(&path, Value::Null).await.ok(200);
    let claims = claims(&voice);
    assert_eq!(claims["sub"], format!("{}:voice:share", s.sharer.app.name));
    assert_eq!(claims["name"], "");
    assert_eq!(
        claims["video"],
        json!({
            "room": s.lounge, "roomJoin": true, "canSubscribe": false, "canPublish": true,
            "canPublishData": false, "canPublishSources": ["screen_share_audio"],
        })
    );
    // Not for a viewer, nor for another device of hers.
    s.bob.post(&path, Value::Null).await.ok(409);
    s.server.sign_in("ann").await.post(&path, Value::Null).await.ok(409);
    s.server.admin("eve").await.post(&path, Value::Null).await.ok(404);
    // Nor once the share is over.
    s.sharer.say("watch_leave", json!({})).await;
    assert_eq!(s.viewer.ended().await, "over");
    s.ann.post(&path, Value::Null).await.ok(409);

    // Bob is in the call too, until he may not speak or share.
    let mut phone = Phone::new(&s.bob, &s.lounge).await;
    phone.join().await;
    s.bob.post(&path, Value::Null).await.ok(409);
    for denied in ["speak", "share_screen", "connect"] {
        s.deny(json!([denied])).await;
        s.bob.post(&path, Value::Null).await.ok(403);
    }
}

#[sqlx::test]
async fn the_voice_of_a_sharer_ends_with_the_share(db: PgPool) {
    let mut s = Scene::start(db).await;
    s.watch().await;
    let anns = device(&s.ann, json!([])).await;
    let bobs = watching(&device(&s.bob, json!([])).await);
    let voice = voice_of(&anns);
    let all = [&anns, &voice, &bobs];
    s.room(&all);
    s.assert_stays(&all).await;

    // It is no person in the call.
    let mut live = s.ann.live(json!({})).await;
    let person = json!({
        "sharing_screen": true, "muted": false, "being_removed": false, "priority": false, "recording": false,
        "watch_groups": [s.sharer.group],
    });
    let calls = json!({ (s.lounge.as_str()): { (s.ann.id.as_str()): person } });
    live.wait_for_presence(&s.id, &[&s.ann, &s.bob], calls).await;

    // One that has more rights than this server gives is not left alone, nor is one of
    // someone who shares nothing.
    for (right, value) in [
        ("can_subscribe", json!(true)),
        ("can_publish_sources", json!(["SCREEN_SHARE_AUDIO", "MICROPHONE"])),
        ("can_publish_sources", json!(["SCREEN_SHARE_AUDIO", "SCREEN_SHARE"])),
        ("can_publish_sources", json!(["MICROPHONE"])),
        ("can_publish_sources", json!([])),
    ] {
        let mut wrong = voice.clone();
        wrong["permission"][right] = value;
        s.room(&[&anns, &wrong, &bobs]);
        s.wait_for(&[&anns, &bobs]).await;
    }
    let other = voice_of(&device(&s.bob, json!([])).await);
    s.room(&[&anns, &other]);
    s.wait_for(&[&anns]).await;

    s.room(&all);
    s.sharer.say("watch_leave", json!({})).await;
    s.wait_for(&[&anns]).await;
}

#[sqlx::test]
async fn the_voice_of_a_sharer_ends_when_they_may_not_speak(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut phone = Phone::new(&bob, &lounge).await;
    phone.join().await;
    phone.create_group().await;
    let mut sharer = End::new(&bob, phone.live).await;
    sharer.start(&lounge).await;
    sharer.hear_of("watch_started").await;

    let path = format!("/channels/{lounge}/share-voice");
    bob.post(&path, Value::Null).await.ok(200);
    let bobs = device(&bob, json!([])).await;
    let voice = voice_of(&bobs);
    let room = |people: Value| media.set(json!({ (lounge.as_str()): people }));
    room(json!([bobs, voice]));
    tokio::time::sleep(Duration::from_millis(2500)).await;
    media.wait_for(&lounge, &[&bobs, &voice]).await;

    let mute = format!("/channels/{lounge}/call/members/{}/mute", bob.id);
    ann.put(&mute, Value::Null).await.ok(204);
    bob.post(&path, Value::Null).await.ok(403);
    let mut muted = bobs.clone();
    muted["permission"]["can_publish_sources"] = json!(["SCREEN_SHARE"]);
    // An old token brings a changed app back in, but not for long.
    for _ in 0..2 {
        room(json!([muted, voice]));
        media.wait_for(&lounge, &[&muted]).await;
    }
}

#[sqlx::test]
async fn a_hidden_share_looks_like_one_that_does_not_exist(db: PgPool) {
    let mut s = Scene::start(db).await;
    let group = s.sharer.group.clone();
    s.viewer.ask(&Uuid::new_v4().to_string()).await;
    assert_eq!(s.viewer.ended().await, "gone");
    s.deny(json!(["view_channel"])).await;
    s.viewer.ask(&group).await;
    assert_eq!(s.viewer.ended().await, "gone");
    s.deny(json!(["connect"])).await;
    s.viewer.ask(&group).await;
    assert_eq!(s.viewer.ended().await, "removed");
    s.deny(json!([])).await;
    s.watch().await;
}

#[sqlx::test]
async fn sharing_needs_the_permission_and_a_place_in_the_call(db: PgPool) {
    let mut s = Scene::start(db).await;
    s.viewer.start(&s.lounge).await;
    assert_eq!(s.viewer.hear_of("watch_refused").await["code"], "not_in_call");
    s.deny(json!(["share_screen"])).await;
    s.viewer.start(&s.lounge).await;
    let refused = s.viewer.hear_of("watch_refused").await;
    assert_eq!((&refused["about"], &refused["code"]), (&json!("watch_start"), &json!("forbidden")));
    s.viewer.say("watch_commit", json!({ "epoch": "nonsense" })).await;
    assert_eq!(s.viewer.hear_of("watch_refused").await["code"], "invalid");
}

#[sqlx::test]
async fn a_host_limits_the_viewers_outside_the_call(db: PgPool) {
    let mut s = Scene::start(db).await;
    let path = format!("/servers/{}", s.id);
    assert_eq!(s.bob.get(&path).await.ok(200)["max_viewers"], 25);
    s.bob.patch(&path, json!({ "max_viewers": 1 })).await.ok(403);
    for wrong in [-1, 100] {
        s.ann.patch(&path, json!({ "max_viewers": wrong })).await.ok(400);
    }
    s.ann.patch(&path, json!({ "max_viewers": 0 })).await.ok(204);
    // Other changes leave it alone.
    s.ann.patch(&path, json!({ "screen_limits": {} })).await.ok(204);
    assert_eq!(s.bob.get("/servers").await.ok(200)[0]["max_viewers"], 0);
    let log = s.ann.get(&format!("{path}/log")).await.ok(200);
    let entries = log.as_array().or(log["entries"].as_array()).unwrap();
    let change = json!({ "max_viewers": { "from": 25, "to": 0 } });
    assert!(entries.iter().any(|entry| entry["details"] == change), "{log}");

    let group = s.sharer.group.clone();
    s.viewer.ask(&group).await;
    assert_eq!(s.viewer.ended().await, "full");
    s.ann.patch(&path, json!({ "max_viewers": 1 })).await.ok(204);
    s.watch().await;
}

#[sqlx::test]
async fn a_viewer_takes_no_place_in_a_channel_for_few(db: PgPool) {
    let mut s = Scene::start(db.clone()).await;
    sqlx::query("INSERT INTO temporary_channels (channel_id, max_people) VALUES ($1, 1)")
        .bind(s.lounge.parse::<Uuid>().unwrap())
        .execute(&db)
        .await
        .unwrap();
    let anns = device(&s.ann, json!([])).await;
    let bobs = watching(&device(&s.bob, json!([])).await);
    s.watch().await;
    s.room(&[&bobs, &anns]);
    s.assert_stays(&[&bobs, &anns]).await;
}

#[sqlx::test]
async fn moving_someone_leaves_what_they_watch_alone(db: PgPool) {
    let mut s = Scene::start(db).await;
    let body = json!({ "name": "other", "kind": "voice" });
    let made = s.ann.post(&format!("/servers/{}/channels", s.id), body).await.ok(201);
    s.watch().await;
    let anns = device(&s.ann, json!([])).await;
    let bobs = watching(&device(&s.bob, json!([])).await);
    s.room(&[&anns, &bobs]);
    // Someone who only watches is not in the call.
    let path = format!("/channels/{}/call/members/{}/move", s.lounge, s.bob.id);
    s.ann.post(&path, json!({ "channel_id": made["id"] })).await.ok(409);
    s.assert_stays(&[&anns, &bobs]).await;
}

#[sqlx::test]
async fn a_dot_reaches_everyone_who_watches(db: PgPool) {
    let mut s = Scene::start(db).await;
    s.viewer.ask(&s.sharer.group).await;
    let offer = s.sharer.hear_of("watch_offer").await;
    assert_eq!(offer["points"], json!(false), "an app from before can't point");
    s.viewer.say("watch_leave", json!({})).await;
    s.sharer.hear_of("watch_offer_ended").await;
    s.watch().await;

    // To this server, it is only bytes.
    let (may, dot) = (base64([1, 2, 3]), base64([4, 5, 6]));
    let bob = s.viewer.app.name.clone();
    s.sharer.say("watch_let_point", json!({ "device": bob, "message": may })).await;
    assert_eq!(s.viewer.hear_of("watch_pointing").await["message"], may);
    s.viewer.say("watch_point", json!({ "message": dot })).await;
    assert_eq!(s.sharer.hear_of("watch_pointing").await["message"], dot);

    s.sharer.say("watch_let_point", json!({})).await;
    s.sharer.say("watch_let_point", json!({ "device": "someone else" })).await;
    let refused = s.sharer.hear_of("watch_refused").await;
    assert_eq!((&refused["about"], &refused["code"]), (&json!("watch_let_point"), &json!("stale")));
    s.viewer.say("watch_point", json!({ "message": dot })).await;
    s.viewer.say("watch_let_point", json!({ "device": bob, "message": may })).await;
    assert_eq!(s.viewer.hear_of("watch_refused").await["about"], "watch_let_point");
    s.sharer.say("watch_let_point", json!({ "device": "someone else" })).await;
    // So the last dot went nowhere.
    s.sharer.hear_of("watch_refused").await;
}
