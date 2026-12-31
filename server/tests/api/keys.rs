//! Call keys over real connections, with real MLS clients. `src/keys/call/tests.rs`
//! covers what can go wrong within a call.

use base64::{Engine, prelude::BASE64_STANDARD};
use null9_call_keys::Call;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, Live, PASSWORD, TestServer, text};

#[path = "../../src/keys/group/clients.rs"]
#[allow(dead_code)]
pub mod clients;

pub struct Phone {
    pub app: clients::App,
    pub live: Live,
    pub identity: String,
    /// What the messages call the place of the call.
    field: &'static str,
    channel: String,
    pub group: Value,
    list: Vec<Vec<u8>>,
}

pub fn bytes(value: &Value) -> Vec<u8> {
    BASE64_STANDARD.decode(text(value)).unwrap()
}

pub fn base64(bytes: impl AsRef<[u8]>) -> Value {
    json!(BASE64_STANDARD.encode(bytes))
}

impl Phone {
    pub async fn new(person: &Client, channel: &str) -> Self {
        let sessions = person.get("/me/sessions").await.ok(200);
        let current = sessions.as_array().unwrap().iter().find(|s| s["current"] == true).unwrap();
        let identity = format!("{}:{}", person.id, text(&current["id"]));
        Self::on(identity, person.live(json!({})).await, channel)
    }

    pub fn on(identity: String, live: Live, channel: &str) -> Self {
        let app = clients::App::new(&identity);
        let (group, list) = (Value::Null, Vec::new());
        Self { app, live, identity, field: "channel_id", channel: channel.into(), group, list }
    }

    /// The same for the call of a private conversation.
    pub async fn private(person: &Client, conversation: &str) -> Self {
        Self { field: "conversation_id", ..Self::new(person, conversation).await }
    }

    /// The next message of one kind, whatever comes before it.
    pub async fn wait_for(&mut self, kind: &str) -> Value {
        loop {
            let message = self.live.next().await;
            if message["type"] == kind {
                return message;
            }
        }
    }

    pub async fn say(&mut self, kind: &str, mut message: Value) {
        message["type"] = json!(kind);
        message[self.field] = json!(self.channel);
        if message["group_id"].is_null() {
            message["group_id"] = self.group.clone();
        }
        self.live.say(message).await;
    }

    pub async fn join(&mut self) {
        let package = base64(self.app.package());
        self.say("call_join", json!({ "key_package": package })).await;
    }

    /// The next message about a call's keys, and not about what a moderator did.
    pub async fn hear(&mut self) -> Value {
        loop {
            let message = self.live.next().await;
            let others = ["call_removed", "call_let_in", "call_recordings"];
            if others.iter().any(|kind| message["type"] == *kind) {
                continue;
            }
            if message["type"].as_str().is_none_or(|kind| kind.starts_with("call_")) {
                return message;
            }
        }
    }

    pub async fn hear_of(&mut self, kind: &str) -> Value {
        let message = self.hear().await;
        assert_eq!(message["type"], kind, "{message}");
        assert_eq!(message[self.field], json!(self.channel));
        message
    }

    pub async fn create_group(&mut self) {
        let asked = self.hear_of("call_create_group").await;
        self.group = asked["group_id"].clone();
        let call = Call {
            group_id: text(&self.group).parse().unwrap(),
            server_key: bytes(&asked["server_key"]).try_into().unwrap(),
        };
        let info = self.app.create(call.group_id, call.settings().unwrap());
        self.say("call_group_created", json!({ "group_info": base64(info) })).await;
        assert_eq!(self.hear_of("call_everyone_ready").await["epoch"], 0);
    }

    /// Makes the change that the server asks for.
    pub async fn commit(&mut self) {
        let asked = self.hear_of("call_proposals").await;
        assert_eq!(asked["commit_after_ms"], 0);
        self.list = asked["proposals"].as_array().unwrap().iter().map(bytes).collect();
        self.app.take(&self.list);
        let (commit, welcome) = self.app.commit(None);
        let epoch = asked["epoch"].clone();
        let body = json!({
            "epoch": epoch, "commit": base64(&commit), "welcome": welcome.map(base64),
        });
        self.say("call_commit", body).await;
        let accepted = self.hear_of("call_commit").await;
        assert_eq!((bytes(&accepted["commit"]), &accepted["epoch"]), (commit, &epoch));
        self.app.use_own();
        self.ready().await;
    }

    /// Takes over the change that another device makes.
    pub async fn follow(&mut self) {
        let asked = self.hear_of("call_proposals").await;
        self.list = asked["proposals"].as_array().unwrap().iter().map(bytes).collect();
        self.app.take(&self.list);
        let accepted = self.hear_of("call_commit").await;
        self.app.follow(&bytes(&accepted["commit"]));
        self.ready().await;
    }

    pub async fn leave(&mut self) {
        self.say("call_leave", json!({})).await;
    }

    pub async fn wait_for_welcome(&mut self) {
        self.group = self.hear_of("call_wait").await["group_id"].clone();
        let welcome = self.hear_of("call_welcome").await;
        self.app.join(&bytes(&welcome["welcome"]));
        assert_eq!(self.app.tag(), bytes(&welcome["confirmation_tag"]));
        self.ready().await;
    }

    async fn ready(&mut self) {
        self.say("call_ready", json!({ "epoch": self.app.epoch() })).await;
    }

    pub async fn resume(&mut self) {
        let tag = base64(self.app.tag());
        let body = json!({ "epoch": self.app.epoch(), "confirmation_tag": tag });
        self.say("call_resume", body).await;
    }
}

#[sqlx::test]
async fn two_people_agree_on_keys_and_a_removal_changes_them(db: PgPool) {
    let mut server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let channel = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let (mut anns, mut bobs) = (Phone::new(&ann, &channel).await, Phone::new(&bob, &channel).await);

    anns.join().await;
    anns.create_group().await;
    bobs.join().await;
    anns.commit().await;
    bobs.wait_for_welcome().await;
    for phone in [&mut anns, &mut bobs] {
        assert_eq!(phone.hear_of("call_everyone_ready").await["epoch"], 1);
    }
    assert_eq!(anns.app.tag(), bobs.app.tag());

    // The server restarts, and both carry on in the same group.
    server.stop().await;
    let server = TestServer::start(db).await;
    let (ann, bob) = (ann.on(&server), bob.on(&server));
    anns.live = ann.live(json!({})).await;
    bobs.live = bob.live(json!({})).await;
    for phone in [&mut anns, &mut bobs] {
        phone.resume().await;
        assert_eq!(phone.hear_of("call_resumed").await["epoch"], 1);
    }

    // Someone who is kicked hears it, and the others get new keys.
    ann.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    assert_eq!(bobs.hear_of("call_ended").await["reason"], "removed");
    anns.commit().await;
    assert_eq!(anns.hear_of("call_everyone_ready").await["epoch"], 2);
    bobs.resume().await;
    assert_eq!(bobs.hear_of("call_ended").await["reason"], "removed");

    anns.say("call_leave", json!({})).await;
    let left = async || {
        let count = "SELECT count(*) FROM call_groups";
        sqlx::query_scalar::<_, i64>(count).fetch_one(&server.db).await.unwrap()
    };
    for _ in 0..50 {
        if left().await == 0 {
            return;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    panic!("the call is over, but something is still saved");
}

#[sqlx::test]
async fn taking_someone_out_of_a_call_changes_the_keys_until_they_are_let_back_in(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let channel = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let (mut anns, mut bobs) = (Phone::new(&ann, &channel).await, Phone::new(&bob, &channel).await);
    anns.join().await;
    anns.create_group().await;
    bobs.join().await;
    anns.commit().await;
    bobs.wait_for_welcome().await;
    for phone in [&mut anns, &mut bobs] {
        assert_eq!(phone.hear_of("call_everyone_ready").await["epoch"], 1);
    }

    // Moderators can see that he still has the keys until someone has changed them.
    let mut watching = ann.live(json!({})).await;
    let removal = format!("/channels/{channel}/call/members/{}/removal", bob.id);
    ann.put(&removal, Value::Null).await.ok(204);
    let ended = bobs.hear_of("call_ended").await;
    assert_eq!(ended["reason"], "removed");
    let still = json!({ "sharing_screen": false, "muted": false, "being_removed": true, "priority": false, "recording": false });
    let calls = json!({ (channel.as_str()): { (bob.id.as_str()): still } });
    watching.wait_for_presence(&id, &[&ann, &bob], calls).await;
    anns.commit().await;
    watching.wait_for_presence(&id, &[&ann, &bob], json!({})).await;
    assert_eq!(anns.hear_of("call_everyone_ready").await["epoch"], 2);
    assert_ne!(anns.app.tag(), bobs.app.tag());
    // He is still in the server, but not even a new start gets him back in.
    bobs.join().await;
    assert_eq!(bobs.hear_of("call_refused").await["code"], "forbidden");

    ann.delete(&removal).await.ok(204);
    bobs.join().await;
    anns.commit().await;
    bobs.wait_for_welcome().await;
    for phone in [&mut anns, &mut bobs] {
        assert_eq!(phone.hear_of("call_everyone_ready").await["epoch"], 3);
    }
    assert_eq!(anns.app.tag(), bobs.app.tag());
}

#[sqlx::test]
async fn call_messages_give_nothing_away_and_have_limits(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, words) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let roles = ann.get(&format!("/servers/{id}")).await.ok(200)["roles"].clone();
    let deny = json!([{ "role_id": roles[0]["id"], "deny": ["view_channel"] }]);
    let body = json!({ "name": "staff", "kind": "voice", "overrides": deny });
    let hidden = text(&ann.post(&format!("/servers/{id}/channels"), body).await.ok(201)["id"]);

    let mut bobs = Phone::new(&bob, &hidden).await;
    // A hidden channel, one that does not exist, and a text channel.
    let nowhere = uuid::Uuid::new_v4().to_string();
    for channel in [hidden, nowhere, words] {
        bobs.channel = channel;
        bobs.join().await;
        let refused = bobs.hear_of("call_refused").await;
        assert_eq!(
            (&refused["about"], &refused["code"]),
            (&json!("call_join"), &json!("forbidden"))
        );
        bobs.group = json!(uuid::Uuid::new_v4());
        bobs.say("call_resume", json!({ "epoch": 1, "confirmation_tag": "AA==" })).await;
        let ended = bobs.hear_of("call_ended").await;
        assert_eq!((&ended["reason"], &ended["group_id"]), (&json!("removed"), &Value::Null));
    }

    bobs.channel = ann.voice_channel(&id).await;
    // Unknown types are ignored, and broken messages of a known type are not.
    bobs.say("call_dance", json!({})).await;
    bobs.say("call_join", json!({ "key_package": "not base64!" })).await;
    let refused = bobs.hear_of("call_refused").await;
    assert_eq!((&refused["about"], &refused["code"]), (&json!("call_join"), &json!("invalid")));
    bobs.say("call_ready", json!({ "epoch": 1 })).await;
    assert_eq!(bobs.hear_of("call_refused").await["code"], "not_in_call");
    let mut codes = Vec::new();
    for _ in 0..12 {
        bobs.say("call_out_of_step", json!({ "epoch": 1 })).await;
        codes.push(bobs.hear_of("call_refused").await["code"].clone());
    }
    assert_eq!(codes.last().unwrap(), "slow_down");
}

#[sqlx::test]
async fn someone_who_deletes_their_account_leaves_the_call_and_its_saved_copy(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let channel = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let (mut anns, mut bobs) = (Phone::new(&ann, &channel).await, Phone::new(&bob, &channel).await);
    anns.join().await;
    anns.create_group().await;
    bobs.join().await;
    anns.commit().await;
    bobs.wait_for_welcome().await;
    for phone in [&mut anns, &mut bobs] {
        assert_eq!(phone.hear_of("call_everyone_ready").await["epoch"], 1);
    }
    assert!(saved_call(&server).await.contains(&bob.id));

    bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    // He may hear that he is out of the call before the connection closes.
    let last = bobs.hear().await;
    if last != 4002 {
        assert_eq!(last["reason"], "removed", "{last}");
        assert_eq!(bobs.hear().await, 4002);
    }
    anns.commit().await;
    assert_eq!(anns.hear_of("call_everyone_ready").await["epoch"], 2);
    assert_ne!(anns.app.tag(), bobs.app.tag());
    let saved = saved_call(&server).await;
    assert!(saved.contains(&ann.id) && !saved.contains(&bob.id));
}

/// An app keeps its key when the server ends a sign-in, so that others still know it.
#[sqlx::test]
async fn a_device_comes_back_with_its_key_after_its_sign_in_was_ended(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let channel = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let (mut anns, mut bobs) = (Phone::new(&ann, &channel).await, Phone::new(&bob, &channel).await);
    anns.join().await;
    anns.create_group().await;
    bobs.join().await;
    anns.commit().await;
    bobs.wait_for_welcome().await;
    anns.hear_of("call_everyone_ready").await;

    let elsewhere = server.sign_in("bob").await;
    let session = bobs.app.name.split_once(':').unwrap().1.to_owned();
    elsewhere.delete(&format!("/me/sessions/{session}")).await.ok(204);
    anns.commit().await;
    anns.hear_of("call_everyone_ready").await;

    let mut again = Phone::new(&server.sign_in("bob").await, &channel).await;
    assert_ne!(again.app.name, bobs.app.name);
    again.app.signer = bobs.app.signer;
    again.join().await;
    anns.commit().await;
    again.wait_for_welcome().await;
    assert_eq!(anns.app.tag(), again.app.tag());
}

/// The saved copy of the only call, with everything in it that is base64 made readable.
async fn saved_call(server: &TestServer) -> String {
    fn read(value: &Value, out: &mut String) {
        match value {
            Value::Array(all) => all.iter().for_each(|value| read(value, out)),
            Value::Object(all) => all.values().for_each(|value| read(value, out)),
            Value::String(text) => {
                out.push_str(text);
                let bytes = BASE64_STANDARD.decode(text).unwrap_or_default();
                out.push_str(&String::from_utf8_lossy(&bytes));
            }
            _ => {}
        }
    }
    let state: Vec<u8> =
        sqlx::query_scalar("SELECT state FROM call_groups").fetch_one(&server.db).await.unwrap();
    let mut out = String::new();
    read(&serde_json::from_slice(&state).unwrap(), &mut out);
    out
}
