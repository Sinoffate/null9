//! Secret roles over real connections, and the mute at night. The rules of the game are tested
//! in `src/secret_roles/tests.rs`.

use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, TestServer, text},
    keys::Phone,
    permissions::claims,
    presence::{Media, device},
    rounds::joined,
    shares::{share_of, share_with_sound_of},
};

/// Ann owns the server and leads. Bob and Cat are in the call with her.
struct Scene {
    server: TestServer,
    media: Media,
    ann: Client,
    bob: Client,
    cat: Client,
    channel: String,
    anns: Phone,
    bobs: Phone,
    cats: Phone,
}

fn roles() -> Value {
    json!({ "roles": [{ "name": "Spy", "count": 1, "picks": true }], "others": "Agent" })
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let channel = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        let mut anns = Phone::new(&ann, &channel).await;
        anns.join().await;
        anns.create_group().await;
        let bobs = joined(&mut anns, &bob, &channel).await;
        let mut cats = Phone::new(&cat, &channel).await;
        cats.join().await;
        anns.commit().await;
        cats.wait_for_welcome().await;
        Self { server, media, ann, bob, cat, channel, anns, bobs, cats }
    }

    fn path(&self, what: &str) -> String {
        format!("/channels/{}{what}", self.channel)
    }

    /// Answers with the path of the game.
    async fn ask(&self) -> String {
        let game = self.ann.post(&self.path("/round/secret-roles"), roles()).await.ok(201);
        self.path(&format!("/rounds/{}", text(&game["id"])))
    }

    async fn deal(&self) -> String {
        let game = self.ask().await;
        for person in [&self.bob, &self.cat] {
            person.put(&format!("{game}/player"), Value::Null).await.ok(204);
        }
        self.ann.post(&format!("{game}/deal"), Value::Null).await.ok(204);
        game
    }

    async fn sees(&self, person: &Client) -> Value {
        person.get(&self.path("/round")).await.ok(200)
    }

    async fn mute(&self, person: &Client) {
        let path = self.path(&format!("/call/members/{}/mute", person.id));
        self.ann.put(&path, Value::Null).await.ok(204);
    }

    /// Waits until the devices in the room may send exactly this.
    async fn wait_for_rights(&self, wanted: &[&[&str]]) {
        let wanted = json!(wanted);
        let mut now = Value::Null;
        for _ in 0..100 {
            let devices = self.media.now(&self.channel);
            let devices = devices.as_array().unwrap().iter();
            now = devices.map(|d| d["permission"]["can_publish_sources"].clone()).collect();
            if now == wanted {
                return;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        assert_eq!(now, wanted);
    }
}

/// The next news about the round that `is_it` accepts.
async fn hear(phone: &mut Phone, is_it: impl Fn(&Value) -> bool) -> Value {
    loop {
        let round = phone.wait_for("round_changed").await["round"].clone();
        if is_it(&round) {
            return round;
        }
    }
}

const ALL: [&str; 4] = ["MICROPHONE", "CAMERA", "SCREEN_SHARE", "SCREEN_SHARE_AUDIO"];
const PICTURES: [&str; 2] = ["CAMERA", "SCREEN_SHARE"];

#[sqlx::test]
async fn each_app_gets_only_what_its_person_may_know(db: PgPool) {
    let mut s = Scene::start(db).await;
    let game = s.deal().await;
    let bob_is_spy = s.sees(&s.bob).await["you"]["role"] == 0;
    let (spy, agent) = if bob_is_spy { (&s.bob, &s.cat) } else { (&s.cat, &s.bob) };
    let (spys, agents) =
        if bob_is_spy { (&mut s.bobs, &mut s.cats) } else { (&mut s.cats, &mut s.bobs) };
    s.ann.put(&format!("{game}/night"), Value::Null).await.ok(204);
    let pick = format!("{game}/pick");
    agent.put(&pick, json!({ "user_id": spy.id })).await.ok(403);
    spy.put(&pick, json!({ "user_id": agent.id })).await.ok(204);

    let picked = json!([{ "by": spy.id, "user_id": agent.id }]);
    for phone in [spys, &mut s.anns] {
        let seen = hear(phone, |round| !round["picked"].is_null()).await;
        assert_eq!((&seen["kind"], &seen["picked"]), (&json!("secret_roles"), &picked));
    }
    s.ann.delete(&format!("{game}/night")).await.ok(204);
    // Nothing between the start of the night and its end says that someone picked.
    hear(agents, |round| round["phase"] == "night").await;
    let next = agents.wait_for("round_changed").await["round"].clone();
    assert_eq!((&next["phase"], &next["night_ended"]), (&json!("day"), &json!("by_leader")));
    assert!(next.get("picked").is_none() && next.get("all_roles").is_none(), "{next}");
    assert_eq!(next["you"], json!({ "role": 1, "know": [], "picks": false }));

    s.ann.delete(&game).await.ok(204);
    let last = hear(agents, |round| !round["ended"].is_null()).await;
    assert_eq!(last["all_roles"].as_array().unwrap().len(), 2);
    assert!(s.sees(&s.ann).await.is_null());
}

#[sqlx::test]
async fn a_night_takes_all_sound_from_those_who_play_and_from_nobody_else(db: PgPool) {
    let s = Scene::start(db).await;
    let room = async |sharer: &Client| {
        let bobs = device(&s.bob, json!([])).await;
        let shares = share_with_sound_of(&device(sharer, json!([])).await);
        let (anns, cats) = (device(&s.ann, json!([])).await, device(&s.cat, json!([])).await);
        s.media.set(json!({ (s.channel.as_str()): [anns, bobs, cats, shares] }));
    };
    room(&s.bob).await;
    let game = s.deal().await;
    let own = format!("{game}/player");
    let sound: &[&str] = &["SCREEN_SHARE", "SCREEN_SHARE_AUDIO"];
    s.wait_for_rights(&[&ALL, &ALL, &ALL, sound]).await;
    s.ann.put(&format!("{game}/night"), Value::Null).await.ok(204);
    // The picture of a share goes on.
    s.wait_for_rights(&[&ALL, &PICTURES, &PICTURES, &["SCREEN_SHARE"]]).await;
    assert_eq!(s.media.now(&s.channel)[3]["permission"]["can_subscribe"], false);

    // Everyone sees who is muted, and that no moderator did it.
    let mut live = s.ann.live(json!({})).await;
    let muted = loop {
        let presence = live.next_presence().await;
        let people = presence["calls"][&s.channel].clone();
        if people[&s.cat.id]["muted_by_game"] == true {
            break people;
        }
    };
    assert_eq!(muted[&s.bob.id]["muted"], false);
    assert!(muted[&s.ann.id].get("muted_by_game").is_none(), "{muted}");

    // No token helps.
    let sources = async |path: &str| {
        let token = s.bob.post(&s.path(path), Value::Null).await.ok(200);
        claims(&token)["video"]["canPublishSources"].clone()
    };
    assert_eq!(sources("/call").await, json!(["camera", "screen_share"]));
    assert_eq!(sources("/share?sound=true").await, json!(["screen_share"]));
    s.bob.post(&s.path("/share-voice"), Value::Null).await.ok(403);

    // Leaving needs no device in the call, and ends the mute only for him.
    let laptop = s.server.sign_in("bob").await;
    laptop.delete(&own).await.ok(204);
    s.wait_for_rights(&[&ALL, &ALL, &PICTURES, &["SCREEN_SHARE"]]).await;
    s.bob.delete(&own).await.ok(204);

    // A mute by a moderator is another one, and outlasts the night and the game.
    s.mute(&s.cat).await;
    s.ann.delete(&game).await.ok(204);
    s.cat.delete(&own).await.ok(204);
    tokio::time::sleep(Duration::from_millis(1500)).await;
    s.wait_for_rights(&[&ALL, &ALL, &PICTURES, &["SCREEN_SHARE"]]).await;
}

#[sqlx::test]
async fn the_voice_for_viewers_and_the_sign_for_talking_end_at_night(db: PgPool) {
    let mut s = Scene::start(db).await;
    let bobs = device(&s.bob, json!([])).await;
    let mut voice = share_of(&bobs);
    voice["identity"] = json!(format!("{}:voice:share", text(&bobs["identity"])));
    voice["permission"]["can_publish_sources"] = json!(["SCREEN_SHARE_AUDIO"]);
    s.media.set(json!({ (s.channel.as_str()): [bobs, voice] }));
    let game = s.deal().await;
    let mut live = s.ann.live(json!({})).await;
    let says = json!({ "type": "talking", "channel_id": s.channel, "talking": true });
    s.bobs.live.say(says).await;
    let talks = live.next_talking().await;
    assert_eq!(talks["channels"][&s.channel], json!([s.bob.id]));

    s.ann.put(&format!("{game}/night"), Value::Null).await.ok(204);
    assert_eq!(live.next_talking().await["channels"], json!({}));
    s.media.wait_for(&s.channel, &[&bobs]).await;
}

#[sqlx::test]
async fn who_may_ask_join_and_lead(db: PgPool) {
    let s = Scene::start(db).await;
    let start = s.path("/round/secret-roles");
    let deny = async |permissions: Value| {
        let path = s.path(&format!("/overrides/members/{}", s.bob.id));
        s.ann.put(&path, json!({ "deny": permissions })).await.ok(204);
    };
    deny(json!(["send_messages"])).await;
    s.bob.post(&start, roles()).await.ok(403);
    s.server.sign_in("ann").await.post(&start, roles()).await.ok(409);
    s.ann.post(&start, json!({ "roles": [], "others": "Agent" })).await.ok(400);

    let game = s.ask().await;
    let own = format!("{game}/player");
    s.ann.put(&own, Value::Null).await.ok(409);
    s.bob.put(&own, Value::Null).await.ok(403);
    deny(json!(["speak"])).await;
    s.bob.put(&own, Value::Null).await.ok(403);
    deny(json!([])).await;
    s.mute(&s.bob).await;
    s.bob.put(&own, Value::Null).await.ok(403);
    let mute = s.path(&format!("/call/members/{}/mute", s.bob.id));
    s.ann.delete(&mute).await.ok(204);
    s.server.sign_in("bob").await.put(&own, Value::Null).await.ok(409);
    s.bob.put(&own, Value::Null).await.ok(204);
    s.cat.put(&own, Value::Null).await.ok(204);

    // Another game's id changes nothing in this one.
    let other = s.path(&format!("/rounds/{}/player", Uuid::new_v4()));
    s.bob.put(&other, Value::Null).await.ok(409);
    s.bob.delete(&other).await.ok(204);
    assert_eq!(s.sees(&s.ann).await["people"].as_array().unwrap().len(), 2);

    let member = format!("{game}/players/{}", s.bob.id);
    s.cat.put(&format!("{game}/roles"), roles()).await.ok(403);
    s.ann.put(&format!("{game}/roles"), roles()).await.ok(204);
    s.cat.post(&format!("{game}/deal"), Value::Null).await.ok(403);
    s.ann.post(&format!("{game}/deal"), Value::Null).await.ok(204);
    s.cat.put(&format!("{game}/night"), Value::Null).await.ok(403);
    s.cat.delete(&format!("{game}/night")).await.ok(403);
    s.cat.put(&format!("{member}/out"), Value::Null).await.ok(403);
    s.cat.delete(&member).await.ok(403);
    s.ann.put(&format!("{member}/out"), Value::Null).await.ok(204);
    s.ann.delete(&format!("{member}/out")).await.ok(204);
    s.ann.delete(&member).await.ok(204);
    assert_eq!(s.sees(&s.cat).await["people"], json!([{ "user_id": s.cat.id, "is_out": false }]));
    // The game is not one of the other kinds.
    s.cat.put(&format!("{game}/ready"), Value::Null).await.ok(409);
    s.cat.delete(&game).await.ok(403);
}

#[sqlx::test]
async fn without_whoever_leads_the_night_ends_and_their_return_saves_the_game(db: PgPool) {
    let mut s = Scene::start(db).await;
    let game = s.deal().await;
    s.ann.put(&format!("{game}/night"), Value::Null).await.ok(204);
    s.anns.leave().await;
    let alone = hear(&mut s.bobs, |round| !round["kept_seconds"].is_null()).await;
    assert_eq!(alone["phase"], "night");
    assert!((55..=60).contains(&alone["kept_seconds"].as_u64().unwrap()), "{alone}");
    assert_eq!(alone["people"].as_array().unwrap().len(), 2);
    s.anns.join().await;
    let back = hear(&mut s.bobs, |round| round["kept_seconds"].is_null()).await;
    assert_eq!(back["phase"], "night");
    s.ann.delete(&format!("{game}/night")).await.ok(204);
    // Someone who leaves the call is out of the game, and so is unmuted.
    s.cats.leave().await;
    let left = hear(&mut s.bobs, |round| round["people"].as_array().unwrap().len() == 1).await;
    assert_eq!(left["people"][0]["user_id"], json!(s.bob.id));
}
