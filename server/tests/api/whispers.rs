//! Whispers over real connections, with real MLS clients. `src/keys/whisper/tests.rs`
//! covers what can go wrong within a whisper group.

use std::{collections::HashMap, time::Duration};

use null9_call_keys::{Call, rules::read_key_package};
use openmls::prelude::{OpenMlsProvider, ProtocolVersion};
use openmls_rust_crypto::OpenMlsRustCrypto;
use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, TestServer, text},
    keys::{Phone, base64, bytes, clients::App},
    permissions::claims,
    presence::{Media, device},
};

/// The key that every test server signs with.
fn server_key() -> [u8; 32] {
    ed25519_dalek::SigningKey::from_bytes(&[7; 32]).verifying_key().to_bytes()
}

/// Someone in a call who can whisper.
struct Whisperer {
    phone: Phone,
    groups: HashMap<String, App>,
    /// Everything they were sent about whispers.
    heard: Vec<Value>,
}

impl Whisperer {
    /// Alone in the call of a channel.
    async fn new(person: &Client, channel: &str) -> Self {
        let mut phone = Phone::new(person, channel).await;
        phone.join().await;
        phone.create_group().await;
        Self { phone, groups: HashMap::new(), heard: Vec::new() }
    }

    /// Joins the call that `host` is in.
    async fn beside(host: &mut Self, person: &Client, channel: &str) -> Self {
        let mut phone = Phone::new(person, channel).await;
        phone.join().await;
        host.phone.commit().await;
        phone.wait_for_welcome().await;
        Self { phone, groups: HashMap::new(), heard: Vec::new() }
    }

    async fn say(&mut self, kind: &str, group: &str, mut message: Value) {
        message["type"] = json!(kind);
        message["group_id"] = json!(group);
        self.phone.live.say(message).await;
    }

    async fn hear(&mut self) -> Value {
        loop {
            let message = self.phone.live.next().await;
            if message["type"].as_str().is_some_and(|kind| kind.starts_with("whisper_")) {
                self.heard.push(message.clone());
                return message;
            }
        }
    }

    async fn hear_of(&mut self, kind: &str) -> Value {
        let message = self.hear().await;
        assert_eq!(message["type"], kind, "{message}");
        message
    }

    /// Asks for something that is always refused, and so shows that nothing else came
    /// before the answer.
    async fn assert_nothing_new(&mut self) {
        // Longer than it takes the server to look around.
        tokio::time::sleep(std::time::Duration::from_millis(1500)).await;
        let nowhere = Uuid::new_v4().to_string();
        self.say("whisper_leave", &nowhere, json!({})).await;
        let refused = self.hear_of("whisper_refused").await;
        assert_eq!((&refused["group_id"], &refused["code"]), (&json!(nowhere), &json!("stale")));
    }

    async fn ask_to_start(&mut self, channel: &str, to: Value) -> String {
        let id = Uuid::new_v4();
        let call = Call { group_id: id, server_key: server_key() };
        let mut app = App::new(&self.phone.app.name);
        let info = base64(app.create(id, call.settings().unwrap()));
        let id = id.to_string();
        self.groups.insert(id.clone(), app);
        let body = json!({ "channel_id": channel, "to": to, "group_info": info });
        self.say("whisper_start", &id, body).await;
        id
    }

    async fn start(&mut self, channel: &str, to: Value) -> String {
        let id = self.ask_to_start(channel, to).await;
        assert_eq!(self.hear_of("whisper_started").await["group_id"], json!(id));
        id
    }

    async fn start_is_refused(&mut self, channel: &str, to: Value) {
        self.ask_to_start(channel, to).await;
        let refused = self.hear_of("whisper_refused").await;
        assert_eq!(
            (&refused["about"], &refused["code"]),
            (&json!("whisper_start"), &json!("forbidden")),
            "{channel}"
        );
    }

    async fn accept(&mut self) {
        let invite = self.hear_of("whisper_invite").await;
        assert_eq!(bytes(&invite["server_key"]), server_key());
        let id = text(&invite["group_id"]);
        let app = App::new(&self.phone.app.name);
        let package = base64(app.package());
        self.groups.insert(id.clone(), app);
        self.say("whisper_accept", &id, json!({ "key_package": package })).await;
    }

    async fn let_in(&mut self) {
        let offer = self.hear_of("whisper_offer").await;
        let crypto = OpenMlsRustCrypto::default();
        let package = read_key_package(&bytes(&offer["key_package"])).unwrap();
        let package = package.validate(crypto.crypto(), ProtocolVersion::Mls10).unwrap();
        let name = package.hash_ref(crypto.crypto()).unwrap();
        let body = json!({ "packages": [base64(name.as_slice())] });
        self.say("whisper_let_in", &text(&offer["group_id"]), body).await;
    }

    async fn commit(&mut self) {
        let asked = self.hear_of("whisper_proposals").await;
        assert_eq!(asked["commit_now"], true);
        let id = text(&asked["group_id"]);
        let list: Vec<Vec<u8>> = asked["proposals"].as_array().unwrap().iter().map(bytes).collect();
        let app = self.groups.get_mut(&id).unwrap();
        app.take(&list);
        let (commit, welcome) = app.commit(None);
        let body = json!({
            "epoch": asked["epoch"], "commit": base64(commit), "welcome": welcome.map(base64),
        });
        self.say("whisper_commit", &id, body).await;
        self.hear_of("whisper_commit").await;
        self.groups.get_mut(&id).unwrap().use_own();
    }

    async fn welcome(&mut self) {
        let welcome = self.hear_of("whisper_welcome").await;
        let app = self.groups.get_mut(&text(&welcome["group_id"])).unwrap();
        app.join(&bytes(&welcome["welcome"]));
        assert_eq!(app.tag(), bytes(&welcome["confirmation_tag"]));
    }

    /// Whispers to `listener`, who is in the call of `channel`.
    async fn whisper_to(&mut self, listener: &mut Self, person: &Client, channel: &str) -> String {
        let id = self.start(channel, json!({ "people": [person.id] })).await;
        listener.accept().await;
        self.let_in().await;
        self.commit().await;
        listener.welcome().await;
        assert_eq!(self.groups[&id].tag(), listener.groups[&id].tag());
        id
    }
}

async fn make_voice(ann: &Client, server: &str, name: &str) -> String {
    let body = json!({ "name": name, "kind": "voice" });
    text(&ann.post(&format!("/servers/{server}/channels"), body).await.ok(201)["id"])
}

/// Keeps one person out of a channel.
async fn hide(ann: &Client, channel: &str, from: &Client) {
    let path = format!("/channels/{channel}/overrides/members/{}", from.id);
    ann.put(&path, json!({ "deny": ["view_channel"] })).await.ok(204);
}

/// A device's connection that only sends a whisper.
async fn extra(person: &Client) -> Value {
    let mut extra = device(person, json!([{ "source": "MICROPHONE" }])).await;
    extra["permission"] = json!({
        "can_subscribe": false, "can_publish": true, "can_publish_sources": ["MICROPHONE"],
    });
    extra
}

#[sqlx::test]
async fn a_muted_or_timed_out_person_cannot_whisper_anywhere(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let (lounge, other) = (ann.voice_channel(&id).await, make_voice(&ann, &id, "other").await);
    let bob = server.join(&ann, &id, "bob").await;
    let mut bobs = Whisperer::new(&bob, &lounge).await;
    let mut anns = Whisperer::new(&ann, &other).await;

    let token = format!("/channels/{other}/whisper");
    bob.post(&token, Value::Null).await.ok(409);
    bobs.whisper_to(&mut anns, &ann, &other).await;
    let whisper = bob.post(&token, Value::Null).await.ok(200);
    assert_eq!((&whisper["room"], &whisper["url"]), (&json!(other), &json!("wss://calls.example")));
    let claims = claims(&whisper);
    assert_eq!(
        claims["video"],
        json!({
            "room": other, "roomJoin": true, "canSubscribe": false, "canPublish": true,
            "canPublishData": false, "canPublishSources": ["microphone"],
        })
    );
    // Not to his own channel, where it would end his call.
    bob.post(&format!("/channels/{lounge}/whisper"), Value::Null).await.ok(409);

    // The connection stays, and nobody is told that he is in that channel.
    let (host, whispering) = (device(&ann, json!([])).await, extra(&bob).await);
    let own = device(&bob, json!([])).await;
    let rooms = json!({ (other.as_str()): [host, whispering], (lounge.as_str()): [own] });
    media.set(rooms.clone());
    let person = json!({ "sharing_screen": false, "muted": false, "being_removed": false, "priority": false, "recording": false });
    let calls = json!({
        (other.as_str()): { (ann.id.as_str()): person },
        (lounge.as_str()): { (bob.id.as_str()): person },
    });
    let mut watching = ann.live(json!({})).await;
    watching.wait_for_presence(&id, &[&ann, &bob], calls).await;
    bobs.assert_nothing_new().await;
    media.wait_for(&other, &[&host, &whispering]).await;

    let mute = format!("/channels/{lounge}/call/members/{}/mute", bob.id);
    let timeout = format!("/servers/{id}/timeouts/{}", bob.id);
    let to = json!({ "people": [ann.id] });
    ann.put(&mute, Value::Null).await.ok(204);
    assert_eq!(bobs.hear_of("whisper_ended").await["reason"], "removed");
    assert_eq!(anns.hear_of("whisper_ended").await["reason"], "over");
    media.wait_for(&other, &[&host]).await;
    // An old token brings a changed app back in, but not for long.
    media.set(rooms.clone());
    media.wait_for(&other, &[&host]).await;
    bob.post(&token, Value::Null).await.ok(403);
    bobs.start_is_refused(&other, to.clone()).await;
    let why = ann.get(&format!("/channels/{other}/access/{}", bob.id)).await.ok(200);
    let why = why["permissions"].as_array().unwrap().iter().find(|p| p["permission"] == "whisper");
    assert_eq!(why.unwrap()["decided_by"], "mute", "{why:?}");

    ann.delete(&mute).await.ok(204);
    bobs.whisper_to(&mut anns, &ann, &other).await;
    media.set(rooms.clone());
    ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    assert_eq!(anns.hear_of("whisper_ended").await["reason"], "over");
    media.wait_for(&other, &[&host]).await;
    bob.post(&token, Value::Null).await.ok(403);
    media.set(rooms);
    media.wait_for(&other, &[&host]).await;
}

/// Otherwise a night would have a way around it.
#[sqlx::test]
async fn whispers_end_when_a_game_mutes_the_speaker(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let (lounge, other) = (ann.voice_channel(&id).await, make_voice(&ann, &id, "other").await);
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let mut anns = Whisperer::new(&ann, &lounge).await;
    let mut bobs = Whisperer::beside(&mut anns, &bob, &lounge).await;
    let mut cats = Whisperer::new(&cat, &other).await;
    bobs.whisper_to(&mut cats, &cat, &other).await;
    let whispering = extra(&bob).await;
    media.set(json!({ (other.as_str()): [whispering] }));

    let roles = json!({ "roles": [{ "name": "Spy", "count": 1 }], "others": "Agent" });
    let game = ann.post(&format!("/channels/{lounge}/round/secret-roles"), roles).await.ok(201);
    let game = format!("/channels/{lounge}/rounds/{}", text(&game["id"]));
    bob.put(&format!("{game}/player"), Value::Null).await.ok(204);
    let dan = server.join(&ann, &id, "dan").await;
    let mut dans = Phone::new(&dan, &lounge).await;
    dans.join().await;
    dans.wait_for("call_wait").await;
    dan.put(&format!("{game}/player"), Value::Null).await.ok(204);
    ann.post(&format!("{game}/deal"), Value::Null).await.ok(204);
    bobs.assert_nothing_new().await;

    ann.put(&format!("{game}/night"), Value::Null).await.ok(204);
    assert_eq!(bobs.hear_of("whisper_ended").await["reason"], "removed");
    assert_eq!(cats.hear_of("whisper_ended").await["reason"], "over");
    media.wait_for(&other, &[]).await;
    bob.post(&format!("/channels/{other}/whisper"), Value::Null).await.ok(403);
    bobs.start_is_refused(&other, json!({ "people": [cat.id] })).await;

    bob.delete(&format!("{game}/player")).await.ok(204);
    bobs.whisper_to(&mut cats, &cat, &other).await;
}

#[sqlx::test]
async fn someone_missing_looks_the_same_whatever_the_reason(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, words) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    let hidden = make_voice(&ann, &id, "hidden").await;
    let [bob, cat, dan, eve, fay] = {
        let names = ["bob", "cat", "dan", "eve", "fay"];
        let mut all = Vec::new();
        for name in names {
            all.push(server.join(&ann, &id, name).await);
        }
        <[Client; 5]>::try_from(all).ok().unwrap()
    };
    hide(&ann, &hidden, &bob).await;
    let mut bobs = Whisperer::new(&bob, &lounge).await;
    let mut cats = Whisperer::new(&cat, &hidden).await;
    // These two are in the lounge as well, but do not want his whispers.
    let mut dans = Whisperer::beside(&mut bobs, &dan, &lounge).await;
    dan.put("/me/whispers", json!({ "on": false })).await.ok(204);
    let mut eves = Phone::new(&eve, &lounge).await;
    eve.put(&format!("/me/whispers/blocked/{}", bob.id), Value::Null).await.ok(204);
    for phone in [&mut bobs.phone, &mut dans.phone] {
        phone.hear_of("call_everyone_ready").await;
    }
    eves.join().await;
    // Whoever doesn't let her in is soon out of the call, and so their whispers end.
    bobs.phone.commit().await;
    dans.phone.follow().await;
    eves.wait_for_welcome().await;
    let nobody = Uuid::new_v4().to_string();
    for missing in [&cat.id, &fay.id, &nobody, &dan.id, &eve.id] {
        bobs.start(&lounge, json!({ "people": [missing] })).await;
        bobs.assert_nothing_new().await;
    }
    cats.assert_nothing_new().await;
    dans.assert_nothing_new().await;

    // Nor does he learn that the hidden channel exists.
    let eves_server = server.admin("gus").await;
    let (elsewhere, _) = eves_server.create_server().await;
    let foreign = eves_server.voice_channel(&elsewhere).await;
    for channel in [&hidden, &nobody, &words, &foreign] {
        bobs.start_is_refused(channel, json!({ "people": [cat.id] })).await;
    }
    for channel in [&hidden, &nobody] {
        bob.post(&format!("/channels/{channel}/whisper"), Value::Null).await.ok(404);
    }

    // Dan changes his mind, and is asked.
    dan.put("/me/whispers", json!({ "on": true })).await.ok(204);
    dans.accept().await;
}

/// A role can say whose whispers its people hear. The speaker is not told about it.
#[sqlx::test]
async fn a_role_says_who_may_whisper_to_its_people(db: PgPool) {
    let (_media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let (lounge, other) = (ann.voice_channel(&id).await, make_voice(&ann, &id, "other").await);
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let friend = ann.give_role(&id, &cat, json!([])).await;
    let quiet = ann.give_role(&id, &cat, json!([])).await;
    let path = format!("/servers/{id}/roles/{quiet}");
    ann.patch(&path, json!({ "protection": { "whisper": [friend] } })).await.ok(200);

    let mut bobs = Whisperer::new(&bob, &lounge).await;
    let mut cats = Whisperer::new(&cat, &other).await;
    bobs.start(&other, json!({ "people": [cat.id] })).await;
    cats.assert_nothing_new().await;
    // With the named role he reaches her, in the same group.
    let held = format!("/servers/{id}/members/{}/roles/{friend}", bob.id);
    ann.put(&held, Value::Null).await.ok(204);
    cats.accept().await;
    bobs.let_in().await;
    bobs.commit().await;
    cats.welcome().await;
    // And no longer without it.
    ann.delete(&held).await.ok(204);
    cats.hear_of("whisper_ended").await;
}

#[sqlx::test]
async fn listeners_never_hear_of_another_channel(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    let hidden = make_voice(&ann, &id, "hidden").await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    hide(&ann, &hidden, &bob).await;
    let mut anns = Whisperer::new(&ann, &lounge).await;
    let mut bobs = Whisperer::beside(&mut anns, &bob, &lounge).await;
    let mut cats = Whisperer::new(&cat, &hidden).await;
    let open = anns.whisper_to(&mut bobs, &bob, &lounge).await;
    let secret = anns.whisper_to(&mut cats, &cat, &hidden).await;
    // Cat goes, so the hidden group changes, and then ends.
    drop(cats.phone);
    anns.say("whisper_leave", &secret, json!({})).await;
    bobs.assert_nothing_new().await;
    anns.say("whisper_leave", &open, json!({})).await;
    assert_eq!(bobs.hear_of("whisper_ended").await["reason"], "over");
    let mut all = Vec::new();
    for message in &bobs.heard {
        all.extend(message.to_string().into_bytes());
        for value in message.as_object().unwrap().values().filter(|v| v.is_string()) {
            use base64::{Engine, prelude::BASE64_STANDARD};
            all.extend(BASE64_STANDARD.decode(text(value)).unwrap_or_default());
        }
    }
    let all = String::from_utf8_lossy(&all);
    assert!(all.contains(&ann.id) && all.contains(&lounge));
    for id in [&cat.id, &hidden, &secret] {
        assert!(!all.contains(id.as_str()), "{all}");
    }
}

#[sqlx::test]
async fn joining_a_call_ends_the_whisper_connection_first(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let (lounge, other) = (ann.voice_channel(&id).await, make_voice(&ann, &id, "other").await);
    let bob = server.join(&ann, &id, "bob").await;
    let mut bobs = Whisperer::new(&bob, &lounge).await;
    let mut anns = Whisperer::new(&ann, &other).await;
    bobs.whisper_to(&mut anns, &ann, &other).await;
    let host = device(&ann, json!([])).await;
    media.set(json!({ (other.as_str()): [host, extra(&bob).await] }));
    let join = format!("/channels/{other}/call");
    bob.post(&join, Value::Null).await.ok(200);
    assert_eq!(media.now(&other), json!([host]));
    // His connection to the call is not touched.
    let own = device(&bob, json!([])).await;
    media.set(json!({ (other.as_str()): [host, own] }));
    bob.post(&join, Value::Null).await.ok(200);
    assert_eq!(media.now(&other), json!([host, own]));
}

/// The server corrects what people may send in a call. Doing that to a whisper connection
/// would let it hear the call.
#[sqlx::test]
async fn a_whisper_connection_is_never_given_more_rights(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let (lounge, other) = (ann.voice_channel(&id).await, make_voice(&ann, &id, "other").await);
    let bob = server.join(&ann, &id, "bob").await;
    let mut bobs = Whisperer::new(&bob, &lounge).await;
    let mut anns = Whisperer::new(&ann, &other).await;
    bobs.whisper_to(&mut anns, &ann, &other).await;
    let (right, whisper) = (device(&ann, json!([])).await, extra(&bob).await);
    let mut wrong = right.clone();
    wrong["permission"]["can_publish_sources"] = json!(["MICROPHONE"]);
    // The second time, everything from the first round is done.
    for _ in 0..2 {
        media.set(json!({ (other.as_str()): [wrong, whisper] }));
        let wanted = json!({
            "can_subscribe": true, "can_publish": true, "can_publish_data": false,
            "can_publish_sources": right["permission"]["can_publish_sources"],
        });
        media.wait_for_permission(&other, &wanted).await;
        tokio::time::sleep(Duration::from_millis(300)).await;
        assert_eq!(media.now(&other)[1], whisper);
    }
}

#[sqlx::test]
async fn only_the_device_that_whispered_waits_for_the_media_server(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let voice = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    // Bob's app is changed, and nobody listens. The server takes its time to end that.
    media.slow_down(Duration::from_secs(1));
    media.set(json!({ (voice.as_str()): [extra(&bob).await] }));
    media.wait_until_removing().await;
    let join = format!("/channels/{voice}/call");
    let is_ended = || media.now(&voice) == json!([]);
    ann.post(&join, Value::Null).await.ok(200);
    assert!(!is_ended());
    bob.post(&join, Value::Null).await.ok(200);
    assert!(is_ended());
}

#[sqlx::test]
async fn people_choose_whose_whispers_they_hear(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    let start = json!({ "on": true, "blocked": [] });
    assert_eq!(bob.get("/me/whispers").await.ok(200), start);
    let block = format!("/me/whispers/blocked/{}", ann.id);
    for _ in 0..2 {
        bob.put(&block, Value::Null).await.ok(204);
        live.next_of("whispers_changed").await;
    }
    bob.put("/me/whispers", json!({ "on": false })).await.ok(204);
    let now = json!({ "on": false, "blocked": [ann.id] });
    assert_eq!(bob.get("/me/whispers").await.ok(200), now);
    // Nobody is told.
    assert_eq!(ann.get("/me/whispers").await.ok(200), start);
    bob.delete(&block).await.ok(204);
    bob.put("/me/whispers", json!({ "on": true })).await.ok(204);
    assert_eq!(bob.get("/me/whispers").await.ok(200), start);
    bob.put(&format!("/me/whispers/blocked/{}", bob.id), Value::Null).await.ok(400);
    // An answer of its own for an id that is not in use would tell someone who is blocked
    // whether an account is still there.
    bob.put(&format!("/me/whispers/blocked/{}", Uuid::new_v4()), Value::Null).await.ok(204);
    assert_eq!(bob.get("/me/whispers").await.ok(200), start);
}

/// The same list for whispers and everything else, at an old and a new address.
#[sqlx::test]
async fn there_is_one_list_of_blocked_people(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let list = async || bob.get("/me/blocks").await.ok(200)["blocked"].clone();
    assert_eq!(list().await, json!([]));
    let (old, new) = (format!("/me/whispers/blocked/{}", ann.id), format!("/me/blocks/{}", ann.id));
    for (block, unblock) in [(&old, &new), (&new, &old)] {
        bob.put(block, Value::Null).await.ok(204);
        assert_eq!(list().await, json!([ann.id]));
        assert_eq!(bob.get("/me/whispers").await.ok(200)["blocked"], json!([ann.id]));
        bob.delete(unblock).await.ok(204);
        assert_eq!(list().await, json!([]));
    }
    bob.put(&format!("/me/blocks/{}", bob.id), Value::Null).await.ok(400);
    bob.put(&format!("/me/blocks/{}", Uuid::new_v4()), Value::Null).await.ok(204);
    assert_eq!(list().await, json!([]));
}

#[sqlx::test]
async fn whisper_messages_have_limits(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    let group = Uuid::new_v4().to_string();
    // Without a call there are no whispers.
    let mut anns = Whisperer {
        phone: Phone::new(&ann, &lounge).await,
        groups: HashMap::new(),
        heard: Vec::new(),
    };
    anns.say("whisper_leave", &group, json!({})).await;
    assert_eq!(anns.hear().await["code"], "not_in_call");
    anns.phone.join().await;
    anns.phone.create_group().await;
    anns.say("whisper_accept", &group, json!({ "key_package": "not base64!" })).await;
    let refused = anns.hear().await;
    assert_eq!(
        (&refused["about"], &refused["code"]),
        (&json!("whisper_accept"), &json!("invalid"))
    );
    // Leaving out whom it is for never means everyone.
    anns.say("whisper_choose", &group, json!({})).await;
    assert_eq!(anns.hear().await["code"], "invalid");
    let mut codes = Vec::new();
    for _ in 0..32 {
        anns.say("whisper_choose", &group, json!({ "to": "everyone" })).await;
        codes.push(text(&anns.hear().await["code"]));
    }
    assert_eq!((codes[0].as_str(), codes[31].as_str()), ("stale", "slow_down"));
}
