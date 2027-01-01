//! Private messages, with real MLS clients that keep what an app would keep. The rules for a
//! commit by itself are tested in `call-keys/tests/direct.rs`.

use std::{collections::HashMap, time::Duration};

use null9_call_keys::{
    Call, Identity,
    rules::{CIPHERSUITE, read},
};
use openmls::prelude::{
    CredentialWithKey, KeyPackage, LeafNodeIndex, Lifetime, MIXED_PLAINTEXT_WIRE_FORMAT_POLICY,
    MlsGroup, MlsGroupCreateConfig, MlsGroupJoinConfig, MlsMessageBodyIn, MlsMessageOut,
    OpenMlsProvider, ProcessedMessageContent, ProtocolMessage, ProtocolVersion, SignatureScheme,
    StagedWelcome, tls_codec::Serialize as _,
};
use openmls_basic_credential::SignatureKeyPair;
use openmls_rust_crypto::OpenMlsRustCrypto;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, Live, PASSWORD, Reply, TestServer, text},
    deletion::holding,
    keys::{base64, bytes},
    two_factor::turn_on,
};

const LARGE: usize = 100_000;
const MONTHS: u64 = 80 * 24 * 60 * 60;

fn sent(message: &MlsMessageOut) -> Vec<u8> {
    message.tls_serialize_detached().unwrap()
}

/// A device with everything that its app would keep.
pub struct Device {
    pub client: Client,
    pub me: Identity,
    provider: OpenMlsRustCrypto,
    signer: SignatureKeyPair,
    server_key: [u8; 32],
    pub own: String,
    groups: HashMap<String, MlsGroup>,
    /// The last entry that it has stored of each conversation.
    has: HashMap<String, i64>,
    /// What it could read, without its own.
    pub read: Vec<String>,
}

#[track_caller]
fn code(reply: Reply, status: u16) -> String {
    text(&reply.ok(status)["error"]["code"])
}

impl Device {
    /// Signed in, but it has not sent anything yet, like an older app.
    pub async fn new(client: Client) -> Self {
        let sessions = client.get("/me/sessions").await.ok(200);
        let current = sessions.as_array().unwrap().iter().find(|s| s["current"] == true).unwrap();
        let me = Identity {
            user: client.id.parse().unwrap(),
            session: text(&current["id"]).parse().unwrap(),
        };
        let settings = client.get("/me/direct").await.ok(200);
        assert_eq!(settings["state"], "new");
        Self {
            client,
            me,
            provider: OpenMlsRustCrypto::default(),
            signer: SignatureKeyPair::new(SignatureScheme::ED25519).unwrap(),
            server_key: bytes(&settings["server_key"]).try_into().unwrap(),
            own: String::new(),
            groups: HashMap::new(),
            has: HashMap::new(),
            read: Vec::new(),
        }
    }

    /// The first device of someone, ready to be written to.
    pub async fn first(client: Client) -> Self {
        let mut device = Self::new(client).await;
        device.publish(5).await;
        device.start(json!({})).await.ok(201);
        device
    }

    fn credential(&self) -> CredentialWithKey {
        CredentialWithKey {
            credential: self.me.credential(),
            signature_key: self.signer.public().into(),
        }
    }

    fn package(&self, is_last_resort: bool, seconds: u64) -> Value {
        let mut builder = KeyPackage::builder().key_package_lifetime(Lifetime::new(seconds));
        if is_last_resort {
            builder = builder.mark_as_last_resort();
        }
        let made =
            builder.build(CIPHERSUITE, &self.provider, &self.signer, self.credential()).unwrap();
        base64(sent(&made.key_package().clone().into()))
    }

    async fn publish(&self, count: usize) -> Value {
        let packages: Vec<_> = (0..count).map(|_| self.package(false, MONTHS)).collect();
        let body = json!({ "packages": packages, "last_resort": self.package(true, MONTHS) });
        self.client.put("/me/key-packages", body).await.ok(200)
    }

    /// Makes a group with these devices, as `devices` came from the server.
    fn found(&self, devices: &Value) -> (MlsGroup, Value) {
        let group_id = Uuid::new_v4();
        let call = Call { group_id, server_key: self.server_key };
        let config = MlsGroupCreateConfig::builder()
            .ciphersuite(CIPHERSUITE)
            .wire_format_policy(MIXED_PLAINTEXT_WIRE_FORMAT_POLICY)
            .use_ratchet_tree_extension(true)
            .with_group_context_extensions(call.settings().unwrap())
            .build();
        let mut group = MlsGroup::new_with_group_id(
            &self.provider,
            &self.signer,
            &config,
            call.mls_group_id(),
            self.credential(),
        )
        .unwrap();
        let crypto = self.provider.crypto();
        let info = group.export_group_info(crypto, &self.signer, true).unwrap();
        let mut body = json!({ "group_id": group_id, "group_info": base64(sent(&info)) });
        let packages = self.packages(devices);
        if !packages.is_empty() {
            let (commit, welcome, _) =
                group.add_members(&self.provider, &self.signer, &packages).unwrap();
            group.merge_pending_commit(&self.provider).unwrap();
            body["commit"] = base64(sent(&commit));
            body["welcome"] = base64(sent(&welcome));
        }
        (group, body)
    }

    fn packages(&self, devices: &Value) -> Vec<KeyPackage> {
        let read_one = |device: &Value| match read(&bytes(&device["key_package"]), LARGE).unwrap() {
            MlsMessageBodyIn::KeyPackage(package) => {
                package.validate(self.provider.crypto(), ProtocolVersion::Mls10).unwrap()
            }
            _ => panic!("not a key package"),
        };
        devices.as_array().unwrap().iter().map(read_one).collect()
    }

    /// Makes the own group.
    async fn start(&mut self, mut body: Value) -> Reply {
        let (group, made) = self.found(&json!([]));
        body["group"] = made;
        body["nonce"] = json!(Uuid::new_v4());
        let reply = self.client.post("/me/direct/start", body).await;
        if reply.status == 201 {
            self.own = text(&reply.body["id"]);
            self.groups.insert(self.own.clone(), group);
            self.has.insert(self.own.clone(), 0);
        }
        reply
    }

    /// Someone's next device, which this one lets in.
    pub async fn approve(&mut self, client: Client) -> Device {
        let mut new = Device::new(client).await;
        new.publish(5).await;
        new.client.post("/me/direct/ask", Value::Null).await.ok(204);
        let own = self.own.clone();
        self.sync(&own).await;
        self.add_waiting(&own).await.ok(200);
        let path = format!("/me/direct/devices/{}/approve", new.me.session);
        self.client.post(&path, Value::Null).await.ok(204);
        new.own = own.clone();
        new.sync(&own).await;
        new
    }

    /// Starts a conversation with these people.
    pub async fn write_to(&mut self, kind: &str, people: &[&Client]) -> Reply {
        let ids: Vec<&str> = people.iter().map(|person| person.id.as_str()).collect();
        let ask = json!({ "user_ids": ids });
        let reply = self.client.post("/conversations/key-packages", ask).await;
        if reply.status != 200 {
            return reply;
        }
        let (group, made) = self.found(&reply.body["devices"]);
        let body = json!({ "kind": kind, "user_ids": ids, "group": made, "nonce": Uuid::new_v4() });
        let reply = self.client.post("/conversations", body).await;
        if reply.status == 201 {
            let id = text(&reply.body["id"]);
            self.has.insert(id.clone(), reply.body["last_number"].as_i64().unwrap());
            self.groups.insert(id, group);
        }
        reply
    }

    pub async fn pair_with(&mut self, other: &Client) -> String {
        text(&self.write_to("pair", &[other]).await.ok(201)["id"])
    }

    pub async fn show(&self, id: &str) -> Value {
        self.client.get(&format!("/conversations/{id}")).await.ok(200)
    }

    async fn fetch(&self, id: &str, after: i64) -> Vec<Value> {
        let path = format!("/conversations/{id}/entries?after={after}");
        self.client.get(&path).await.ok(200)["entries"].as_array().unwrap().clone()
    }

    /// Joins if it was added, and takes in everything that is new.
    pub async fn sync(&mut self, id: &str) {
        let welcome = self.client.get(&format!("/conversations/{id}/welcome")).await;
        if welcome.status == 200 {
            self.join(id, &welcome.body);
        }
        let after = self.has[id];
        for entry in self.fetch(id, after).await {
            self.take(id, &entry);
        }
        let have = json!({ "number": self.has[id] });
        self.client.post(&format!("/conversations/{id}/have"), have).await.ok(204);
    }

    fn join(&mut self, id: &str, welcome: &Value) {
        let MlsMessageBodyIn::Welcome(message) = read(&bytes(&welcome["welcome"]), LARGE).unwrap()
        else {
            panic!("not a welcome")
        };
        let config = MlsGroupJoinConfig::builder()
            .wire_format_policy(MIXED_PLAINTEXT_WIRE_FORMAT_POLICY)
            .use_ratchet_tree_extension(true)
            .build();
        if let Some(mut old) = self.groups.remove(id) {
            old.delete(self.provider.storage()).unwrap();
        }
        let group = StagedWelcome::new_from_welcome(&self.provider, &config, message, None)
            .unwrap()
            .into_group(&self.provider)
            .unwrap();
        assert_eq!(welcome["epoch"], group.epoch().as_u64());
        assert_eq!(
            json!(Uuid::from_slice(group.group_id().as_slice()).unwrap()),
            welcome["group_id"]
        );
        let tag = group.confirmation_tag().tls_serialize_detached().unwrap();
        assert_eq!(bytes(&welcome["confirmation_tag"]), tag);
        self.groups.insert(id.into(), group);
        self.has.insert(id.into(), welcome["number"].as_i64().unwrap());
    }

    fn take(&mut self, id: &str, entry: &Value) {
        let number = entry["number"].as_i64().unwrap();
        assert_eq!(number, self.has[id] + 1, "a gap");
        self.has.insert(id.into(), number);
        if entry["from"]["session_id"] == json!(self.me.session)
            || ["erased", "ended"].iter().any(|kind| entry["kind"] == *kind)
        {
            return;
        }
        let group = self.groups.get_mut(id).unwrap();
        assert_eq!(entry["epoch"], group.epoch().as_u64());
        let message = match read(&bytes(&entry["data"]), LARGE).unwrap() {
            MlsMessageBodyIn::PublicMessage(m) => ProtocolMessage::PublicMessage(m.into()),
            MlsMessageBodyIn::PrivateMessage(m) => ProtocolMessage::PrivateMessage(m),
            _ => panic!("not part of a line"),
        };
        match group.process_message(&self.provider, message).unwrap().into_content() {
            ProcessedMessageContent::ApplicationMessage(message) => {
                self.read.push(String::from_utf8(message.into_bytes()).unwrap());
            }
            ProcessedMessageContent::ProposalMessage(proposal) => {
                group.store_pending_proposal(self.provider.storage(), *proposal).unwrap();
            }
            ProcessedMessageContent::StagedCommitMessage(commit) => {
                group.merge_staged_commit(&self.provider, *commit).unwrap();
            }
            _ => panic!("from outside the group"),
        }
    }

    fn stands(&self, id: &str) -> Value {
        let group = &self.groups[id];
        json!({
            "nonce": Uuid::new_v4(),
            "group_id": Uuid::from_slice(group.group_id().as_slice()).unwrap(),
            "epoch": group.epoch().as_u64(),
        })
    }

    fn seal(&mut self, id: &str, words: &str) -> Value {
        let mut body = self.stands(id);
        let group = self.groups.get_mut(id).unwrap();
        let message = group.create_message(&self.provider, &self.signer, words.as_bytes()).unwrap();
        body["message"] = base64(sent(&message));
        body
    }

    async fn send(&self, id: &str, body: Value) -> Reply {
        self.client.post(&format!("/conversations/{id}/messages"), body).await
    }

    /// Writes a message in the state that this device is in.
    pub async fn say(&mut self, id: &str, words: &str) -> Reply {
        let body = self.seal(id, words);
        self.send(id, body).await
    }

    /// A commit of every open proposal, and of these that are written out.
    pub fn commit(&mut self, id: &str, add: &Value, remove: &[Identity]) -> Value {
        let mut body = self.stands(id);
        let add = self.packages(add);
        let places: Vec<LeafNodeIndex> = remove.iter().map(|who| self.place(id, *who)).collect();
        let group = self.groups.get_mut(id).unwrap();
        group.clear_pending_commit(self.provider.storage()).unwrap();
        let made = group
            .commit_builder()
            .force_self_update(true)
            .propose_adds(add)
            .propose_removals(places)
            .load_psks(self.provider.storage())
            .unwrap()
            .build(self.provider.rand(), self.provider.crypto(), &self.signer, |_| true)
            .unwrap()
            .stage_commit(&self.provider)
            .unwrap();
        let (commit, welcome, _) = made.into_messages();
        body["commit"] = base64(sent(&commit));
        body["welcome"] = json!(welcome.map(|welcome| base64(sent(&welcome))));
        body
    }

    fn place(&self, id: &str, who: Identity) -> LeafNodeIndex {
        let credential = who.credential();
        self.groups[id].members().find(|m| m.credential == credential).unwrap().index
    }

    /// Sends a commit of its own, and uses it if it was taken.
    pub async fn send_commit(&mut self, id: &str, body: Value) -> Reply {
        let reply = self.client.post(&format!("/conversations/{id}/commits"), body).await;
        let group = self.groups.get_mut(id).unwrap();
        if reply.status == 200 {
            group.merge_pending_commit(&self.provider).unwrap();
            self.has.insert(id.into(), reply.body["number"].as_i64().unwrap());
        } else {
            group.clear_pending_commit(self.provider.storage()).unwrap();
        }
        reply
    }

    async fn packages_for(&self, id: &str, people: &[&Client]) -> Reply {
        let ids: Vec<&str> = people.iter().map(|person| person.id.as_str()).collect();
        let path = format!("/conversations/{id}/key-packages");
        self.client.post(&path, json!({ "user_ids": ids })).await
    }

    /// Uses every open proposal, and adds everyone that waits and that it may add.
    pub async fn add_waiting(&mut self, id: &str) -> Reply {
        let devices = self.packages_for(id, &[]).await.ok(200)["devices"].clone();
        let body = self.commit(id, &devices, &[]);
        self.send_commit(id, body).await
    }

    pub async fn leave(&mut self, id: &str) -> Reply {
        let mut body = self.stands(id);
        let group = self.groups.get_mut(id).unwrap();
        let proposal = group.leave_group(&self.provider, &self.signer).unwrap();
        body["proposal"] = base64(sent(&proposal));
        self.client.post(&format!("/conversations/{id}/leave"), body).await
    }

    async fn put_back(&self, id: &str, number: i64) -> Reply {
        let mut body = self.stands(id);
        body["number"] = json!(number);
        self.client.post(&format!("/conversations/{id}/put-back"), body).await
    }

    fn members(&self, id: &str) -> usize {
        self.groups[id].members().count()
    }
}

pub struct Setup {
    pub server: TestServer,
    pub id: String,
    pub ann: Client,
    pub tess: Client,
}

pub async fn setup(db: PgPool) -> Setup {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let tess = server.join(&ann, &id, "tess").await;
    Setup { server, id, ann, tess }
}

pub async fn accept(device: &Device, id: &str) {
    device.client.post(&format!("/conversations/{id}/accept"), Value::Null).await.ok(204);
}

pub async fn next_of(live: &mut Live, kind: &str) -> Value {
    loop {
        let message = live.next().await;
        if message["type"] == kind {
            return message;
        }
    }
}

/// Waits for something that the server does by itself.
pub async fn wait_until(mut is_done: impl AsyncFnMut() -> bool) {
    for _ in 0..200 {
        if is_done().await {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("it did not happen");
}

pub async fn count(db: &PgPool, table: &str) -> i64 {
    let query = sqlx::AssertSqlSafe(format!("SELECT count(*) FROM {table}"));
    sqlx::query_scalar(query).fetch_one(db).await.unwrap()
}

#[sqlx::test]
async fn messages_reach_every_device_and_nobody_else_can_read_them(db: PgPool) {
    let Setup { server, id: _, ann, tess } = setup(db.clone()).await;
    let mut desk = Device::first(ann.clone()).await;
    let mut phone = desk.approve(server.sign_in("ann").await).await;
    let mut hers = Device::first(tess.clone()).await;
    let mut laptop = hers.approve(server.sign_in("tess").await).await;

    // Everyone else is offline from here on.
    let id = desk.pair_with(&tess).await;
    assert_eq!(desk.members(&id), 4);
    desk.say(&id, "xylophone one").await.ok(200);
    desk.say(&id, "xylophone two").await.ok(200);

    let request = hers.show(&id).await;
    assert_eq!((&request["state"], &request["kind"]), (&json!("request"), &json!("pair")));
    assert_eq!((&request["last_number"], &request["last_message"]), (&json!(3), &json!(3)));
    assert_eq!((&request["read"], &request["run_by"]), (&json!(0), &Value::Null));
    assert_eq!((&request["waiting"], &request["needs_group"]), (&json!([]), &json!(false)));
    assert_eq!(request["people"], json!([ann.id, tess.id]));
    accept(&hers, &id).await;
    for device in [&mut hers, &mut laptop, &mut phone] {
        assert_eq!(device.show(&id).await["state"], "open");
        device.sync(&id).await;
        assert_eq!(device.read, ["xylophone one", "xylophone two"]);
    }
    laptop.say(&id, "xylophone three").await.ok(200);
    for device in [&mut desk, &mut phone, &mut hers] {
        device.sync(&id).await;
        assert_eq!(device.read.last().unwrap(), "xylophone three");
    }

    // Nothing that this server stores has the text in it, in any form that it could be in.
    let hex: String = "xylophone".bytes().map(|byte| format!("{byte:02x}")).collect();
    let words = ["xylophone", &hex, "eHlsb3Bob25l"];
    assert_eq!(holding(&db, &words).await, Default::default());
    // What everyone has is gone.
    laptop.sync(&id).await;
    let left = format!("direct_entries WHERE conversation_id = '{id}'");
    assert_eq!(count(&db, &left).await, 0);
    assert_eq!(count(&db, "direct_members WHERE welcome IS NOT NULL").await, 0);

    // Someone who is in neither place hears nothing.
    let stranger = server.anyone();
    stranger.get(&format!("/conversations/{id}")).await.ok(401);
    let bob = server.join(&ann, &text(&ann.get("/servers").await.ok(200)[0]["id"]), "bob").await;
    let bobs = Device::first(bob).await;
    for path in ["", "/entries", "/welcome"] {
        bobs.client.get(&format!("/conversations/{id}{path}")).await.ok(404);
    }
    let have = json!({ "number": 1 });
    bobs.client.post(&format!("/conversations/{id}/have"), have).await.ok(404);
}

#[sqlx::test]
async fn an_app_hears_live_what_happens(db: PgPool) {
    let Setup { server, ann, tess, .. } = setup(db).await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    // An app of 0.4 on another device never sends key packages.
    let mut old = server.sign_in("tess").await.live(json!({})).await;
    old.next_of("ready").await;
    let mut live = tess.live(json!({})).await;
    let start = next_of(&mut live, "direct").await;
    assert_eq!(start["conversations"], json!([{ "id": hers.own, "last_number": 0 }]));

    let id = desk.pair_with(&tess).await;
    assert_eq!(next_of(&mut live, "direct_changed").await["conversation_id"], id);
    let placed = desk.say(&id, "hello").await.ok(200);
    let news = next_of(&mut live, "direct_entry").await;
    let entry = &news["entry"];
    assert_eq!((&news["conversation_id"], &entry["number"]), (&json!(id), &placed["number"]));
    assert_eq!((&entry["kind"], &entry["sent_at"]), (&json!("message"), &placed["sent_at"]));
    let from = json!({ "user_id": ann.id, "session_id": desk.me.session });
    assert_eq!(entry["from"], from);
    hers.sync(&id).await;
    assert_eq!(hers.read, ["hello"]);

    let path = format!("/conversations/{id}/read");
    for _ in 0..2 {
        tess.put(&path, json!({ "number": 99 })).await.ok(204);
    }
    assert_eq!(next_of(&mut live, "direct_read").await["number"], placed["number"]);
    assert_eq!(hers.show(&id).await["read"], placed["number"]);

    let mut laptop = Device::new(server.sign_in("tess").await).await;
    laptop.publish(1).await;
    // The state is looked up when the news arrives, so it has to arrive before the next step.
    assert_eq!(next_of(&mut live, "direct_device").await["state"], "new");
    laptop.client.post("/me/direct/ask", Value::Null).await.ok(204);
    let waits = next_of(&mut live, "direct_device").await;
    assert_eq!((&waits["state"], &waits["name"]), (&json!("waiting"), &json!("test")));
    // It took someone else's word for nothing: only its own state changed.
    laptop.start(json!({})).await.ok(409);

    let heard = tokio::time::timeout(Duration::from_secs(1), old.next()).await;
    assert!(heard.is_err(), "{heard:?}");
}

#[sqlx::test]
async fn a_new_device_waits_until_an_old_one_lets_it_in(db: PgPool) {
    let Setup { server, ann, tess, .. } = setup(db.clone()).await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let id = desk.pair_with(&tess).await;
    accept(&hers, &id).await;

    let mut laptop = Device::new(server.sign_in("tess").await).await;
    // Nothing works before it has sent key packages.
    assert_eq!(code(laptop.client.post("/me/direct/ask", Value::Null).await, 403), "not_approved");
    laptop.publish(5).await;
    assert_eq!(laptop.client.get("/conversations").await.ok(200)["conversations"], json!([]));
    assert_eq!(code(laptop.client.get(&format!("/conversations/{id}")).await, 404), "not_found");
    for refused in [
        laptop.write_to("pair", &[&ann]).await,
        laptop.packages_for(&id, &[]).await,
        laptop.client.post(&format!("/conversations/{id}/accept"), Value::Null).await,
    ] {
        assert_eq!(code(refused, 403), "not_approved");
    }
    assert_eq!(laptop.start(json!({})).await.status, 409);

    // Nobody can approve it before it is in the own group, and not by itself.
    let approve = format!("/me/direct/devices/{}/approve", laptop.me.session);
    tess.post(&approve, Value::Null).await.ok(409);
    laptop.client.post("/me/direct/ask", Value::Null).await.ok(204);
    tess.post(&approve, Value::Null).await.ok(409);
    assert_eq!(code(laptop.client.post(&approve, Value::Null).await, 403), "not_approved");
    ann.post(&approve, Value::Null).await.ok(404);

    // Others don't get to know of it yet.
    assert_eq!(desk.show(&id).await["waiting"], json!([]));
    let own = hers.own.clone();
    let waits = json!([{
        "user_id": tess.id, "session_id": laptop.me.session, "reason": "new",
    }]);
    assert_eq!(hers.show(&own).await["waiting"], waits);
    hers.add_waiting(&own).await.ok(200);
    laptop.own = own.clone();
    laptop.sync(&own).await;
    // It is in the group, but can't change it.
    let body = laptop.commit(&own, &json!([]), &[]);
    assert_eq!(code(laptop.send_commit(&own, body).await, 403), "not_approved");
    assert_eq!(code(laptop.say(&own, "let me in").await, 403), "not_approved");
    assert_eq!(desk.show(&id).await["waiting"], json!([]));
    tess.post(&approve, Value::Null).await.ok(204);
    assert_eq!(desk.show(&id).await["waiting"], waits);

    // Only her own devices add it, and it gets nothing from before.
    assert_eq!(desk.packages_for(&id, &[]).await.ok(200)["devices"], json!([]));
    desk.say(&id, "before").await.ok(200);
    hers.sync(&id).await;
    hers.add_waiting(&id).await.ok(200);
    desk.sync(&id).await;
    desk.say(&id, "after").await.ok(200);
    laptop.sync(&id).await;
    assert_eq!(laptop.read, ["after"]);
    assert_eq!(laptop.client.get("/me/direct").await.ok(200)["state"], "approved");
}

#[sqlx::test]
async fn a_key_package_is_given_out_once_until_only_the_last_resort_is_left(db: PgPool) {
    let Setup { ann, tess, server: _server, .. } = setup(db).await;
    let desk = Device::first(ann).await;
    let hers = Device::new(tess.clone()).await;
    // Broken ones, those of others, and those that are gone too soon.
    let put = async |body| hers.client.put("/me/key-packages", body).await;
    let mine = hers.package(false, MONTHS);
    for broken in [
        json!({}),
        json!({ "packages": ["AAAA"] }),
        json!({ "packages": [desk.package(false, MONTHS)] }),
        json!({ "packages": [hers.package(false, 60 * 60)] }),
        json!({ "packages": [hers.package(true, MONTHS)] }),
        json!({ "packages": [hers.package(true, MONTHS)], "last_resort": mine }),
        json!({ "last_resort": mine }),
    ] {
        assert_eq!(code(put(broken).await, 400), "invalid");
    }
    let mut hers = hers;
    assert_eq!(hers.publish(3).await["left"], 3);
    hers.start(json!({})).await.ok(201);
    assert_eq!(tess.get("/me/direct").await.ok(200)["packages_left"], 3);

    let ask = async || {
        let body = json!({ "user_ids": [tess.id] });
        let reply = desk.client.post("/conversations/key-packages", body).await.ok(200);
        assert_eq!(reply["devices"][0]["session_id"], json!(hers.me.session));
        text(&reply["devices"][0]["key_package"])
    };
    let mut given = Vec::new();
    for _ in 0..5 {
        given.push(ask().await);
    }
    assert_eq!(given[3], given[4]);
    given.sort();
    given.dedup();
    assert_eq!(given.len(), 4);

    // After ten, someone who goes on asking gets only that one, so they can't use them up.
    hers.publish(50).await;
    for _ in 0..8 {
        ask().await;
    }
    let left = tess.get("/me/direct").await.ok(200)["packages_left"].as_i64().unwrap();
    assert_eq!(left, 45);
    let more: Vec<_> = (0..6).map(|_| hers.package(false, MONTHS)).collect();
    let too_many = hers.client.put("/me/key-packages", json!({ "packages": more })).await;
    assert_eq!(code(too_many, 409), "full");
}

#[sqlx::test]
async fn a_commit_that_breaks_a_rule_is_refused(db: PgPool) {
    let Setup { server, id: place, ann, tess } = setup(db).await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let bob = server.join(&ann, &place, "bob").await;
    let bobs = Device::first(bob.clone()).await;
    let id = desk.pair_with(&tess).await;
    accept(&hers, &id).await;
    hers.sync(&id).await;

    let nobody = json!([]);
    let package =
        |of: &Device| json!([{ "user_id": of.me.user, "key_package": of.package(false, MONTHS) }]);
    // Someone else in a pair, given out or not.
    let ask = json!({ "user_ids": [bob.id] });
    let given = ann.post("/conversations/key-packages", ask).await.ok(200)["devices"].clone();
    for theirs in [given, package(&bobs)] {
        let body = desk.commit(&id, &theirs, &[]);
        assert_eq!(code(desk.send_commit(&id, body).await, 400), "invalid");
    }
    assert_eq!(code(desk.packages_for(&id, &[&bob]).await, 400), "invalid");
    // The other one, whoever is said to be taken out.
    for taken_out in [json!([]), json!([tess.id])] {
        let mut body = desk.commit(&id, &nobody, &[hers.me]);
        body["taken_out"] = taken_out;
        assert!([400, 403].contains(&desk.send_commit(&id, body).await.status));
    }
    // A device with a key package that this server did not give out for this.
    let laptop = Device::new(server.sign_in("tess").await).await;
    let body = desk.commit(&id, &package(&laptop), &[]);
    assert_eq!(code(desk.send_commit(&id, body).await, 400), "invalid");
    // Made by another device than the one that sends it.
    let body = hers.commit(&id, &nobody, &[]);
    let path = format!("/conversations/{id}/commits");
    assert_eq!(code(ann.post(&path, body.clone()).await, 400), "invalid");
    // A message where a commit should be, and the other way round.
    let mut wrong = body.clone();
    wrong["commit"] = desk.seal(&id, "hello")["message"].clone();
    assert_eq!(code(ann.post(&path, wrong).await, 400), "invalid");
    let mut wrong = hers.stands(&id);
    wrong["message"] = body["commit"].clone();
    assert_eq!(code(hers.send(&id, wrong).await, 400), "invalid");
    // One with a mistake in it.
    let mut wrong = body.clone();
    let mut damaged = bytes(&body["commit"]);
    // Only members can check the last bytes, so this is one from the middle.
    let middle = damaged.len() / 2;
    damaged[middle] ^= 1;
    wrong["commit"] = base64(damaged);
    assert_eq!(code(tess.post(&path, wrong).await, 400), "invalid");
    // One without a reason is fine once in a while.
    hers.send_commit(&id, body).await.ok(200);
    let body = hers.commit(&id, &nobody, &[]);
    assert_eq!(code(hers.send_commit(&id, body).await, 400), "invalid");

    // None of that changed anything.
    desk.sync(&id).await;
    assert_eq!((desk.members(&id), desk.show(&id).await["epoch"].clone()), (2, json!(2)));
    desk.say(&id, "still here").await.ok(200);
    hers.sync(&id).await;
    assert_eq!(hers.read, ["still here"]);
}

#[sqlx::test]
async fn of_two_commits_at_once_one_wins_and_a_repeated_one_counts_once(db: PgPool) {
    let Setup { ann, tess, server: _server, .. } = setup(db.clone()).await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let id = desk.pair_with(&tess).await;
    accept(&hers, &id).await;
    hers.sync(&id).await;
    // Both are due to change their keys, also hers after the first round.
    let long_ago = "UPDATE direct_members SET last_key_change = now() - interval '7 days'";
    sqlx::query(long_ago).execute(&db).await.unwrap();

    let (one, other) = (desk.commit(&id, &json!([]), &[]), hers.commit(&id, &json!([]), &[]));
    let late = desk.seal(&id, "too late");
    let (first, second) =
        tokio::join!(desk.send_commit(&id, one.clone()), hers.send_commit(&id, other.clone()));
    let statuses = [first.status, second.status];
    assert!(statuses == [200, 409] || statuses == [409, 200], "{statuses:?}");
    assert_eq!(code(desk.send(&id, late).await, 409), "stale");
    // Sent again after a lost answer.
    let path = format!("/conversations/{id}/commits");
    if first.status == 200 {
        assert_eq!(ann.post(&path, one).await.ok(200), first.body);
        hers.sync(&id).await;
    } else {
        assert_eq!(tess.post(&path, other).await.ok(200), second.body);
        desk.sync(&id).await;
    }
    let message = desk.seal(&id, "once");
    let placed = desk.send(&id, message.clone()).await.ok(200);
    hers.sync(&id).await;
    sqlx::query(long_ago).execute(&db).await.unwrap();
    let body = hers.commit(&id, &json!([]), &[]);
    hers.send_commit(&id, body).await.ok(200);
    // Also after the line has moved on.
    assert_eq!(desk.send(&id, message.clone()).await.ok(200), placed);
    // A nonce belongs to one conversation.
    let own = desk.own.clone();
    assert_eq!(code(desk.send(&own, message).await, 400), "invalid");
    assert_eq!(hers.read, ["once"]);
}

#[sqlx::test]
async fn whoever_leaves_or_is_taken_out_or_signed_out_gets_nothing_new(db: PgPool) {
    let Setup { server, id: place, ann, tess } = setup(db.clone()).await;
    let bob = server.join(&ann, &place, "bob").await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let mut laptop = hers.approve(server.sign_in("tess").await).await;
    let mut bobs = Device::first(bob.clone()).await;
    let made = desk.write_to("group", &[&tess, &bob]).await.ok(201);
    let id = text(&made["id"]);
    assert_eq!(made["run_by"], ann.id);
    for device in [&mut hers, &mut laptop, &mut bobs] {
        device.sync(&id).await;
        assert_eq!(device.members(&id), 4);
    }

    // Signed out from somewhere else.
    let path = format!("/me/sessions/{}", laptop.me.session);
    tess.delete(&path).await.ok(204);
    let removals = format!("direct_entries WHERE kind = 'proposal' AND conversation_id = '{id}'");
    wait_until(async || count(&db, &removals).await == 1).await;
    // The removal comes first, and a commit can't leave it out.
    assert_eq!(code(desk.say(&id, "too early").await, 409), "stale");
    let body = desk.commit(&id, &json!([]), &[]);
    assert_eq!(code(desk.send_commit(&id, body).await, 409), "stale");
    desk.sync(&id).await;
    let entry = &bobs.fetch(&id, bobs.has[&id]).await[0];
    assert_eq!((&entry["kind"], &entry["from"]), (&json!("proposal"), &Value::Null));
    desk.add_waiting(&id).await.ok(200);
    assert_eq!(desk.members(&id), 3);

    // Only whoever runs the group can take someone out, and has to say so.
    for device in [&mut hers, &mut bobs] {
        device.sync(&id).await;
    }
    let mut body = bobs.commit(&id, &json!([]), &[hers.me]);
    body["taken_out"] = json!([tess.id]);
    assert_eq!(code(bobs.send_commit(&id, body).await, 403), "forbidden");
    let body = desk.commit(&id, &json!([]), &[hers.me]);
    assert_eq!(code(desk.send_commit(&id, body).await, 400), "invalid");
    let mut body = desk.commit(&id, &json!([]), &[bobs.me]);
    body["taken_out"] = json!([tess.id]);
    assert_eq!(code(desk.send_commit(&id, body).await, 400), "invalid");
    // Once each, or that would make room for more people than a group can have.
    let mut body = desk.commit(&id, &json!([]), &[hers.me]);
    body["taken_out"] = json!([tess.id, tess.id, tess.id, tess.id]);
    let reply = desk.send_commit(&id, body).await;
    assert_eq!(
        (reply.status, &reply.body["error"]["message"]),
        (400, &json!("Name everyone once."))
    );
    let mut live = tess.live(json!({})).await;
    next_of(&mut live, "direct").await;
    let mut body = desk.commit(&id, &json!([]), &[hers.me]);
    body["taken_out"] = json!([tess.id]);
    desk.send_commit(&id, body).await.ok(200);
    assert_eq!(next_of(&mut live, "direct_changed").await["conversation_id"], id);
    desk.say(&id, "without her").await.ok(200);
    for path in ["", "/entries", "/welcome"] {
        tess.get(&format!("/conversations/{id}{path}")).await.ok(404);
    }
    let heard = tokio::time::timeout(Duration::from_secs(1), live.next()).await;
    assert!(heard.is_err(), "{heard:?}");

    // Leaving ends it at once, and the next commit changes the keys.
    bobs.sync(&id).await;
    assert_eq!(bobs.read, ["without her"]);
    bobs.leave(&id).await.ok(200);
    bob.get(&format!("/conversations/{id}")).await.ok(404);
    assert_eq!(code(desk.say(&id, "to nobody").await, 409), "stale");
    desk.sync(&id).await;
    desk.add_waiting(&id).await.ok(200);
    desk.say(&id, "to nobody").await.ok(200);
    assert_eq!((desk.members(&id), desk.show(&id).await["people"].clone()), (1, json!([ann.id])));

    // The last one takes everything along.
    desk.leave(&id).await.ok(200);
    ann.get(&format!("/conversations/{id}")).await.ok(404);
    assert_eq!(count(&db, "conversations WHERE kind = 'group'").await, 0);
}

#[sqlx::test]
async fn people_come_into_a_group_later_with_all_their_devices(db: PgPool) {
    let Setup { server, id: place, ann, tess } = setup(db).await;
    let bob = server.join(&ann, &place, "bob").await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let mut bobs = Device::first(bob.clone()).await;
    let mut phone = bobs.approve(server.sign_in("bob").await).await;
    let id = text(&desk.write_to("group", &[&tess]).await.ok(201)["id"]);
    hers.sync(&id).await;

    // Anyone can bring someone in, but not with some of their devices only.
    let devices = hers.packages_for(&id, &[&bob]).await.ok(200)["devices"].clone();
    assert_eq!(devices.as_array().unwrap().len(), 2);
    let body = hers.commit(&id, &json!([devices[0]]), &[]);
    assert_eq!(code(hers.send_commit(&id, body).await, 409), "stale");
    let body = hers.commit(&id, &devices, &[]);
    hers.send_commit(&id, body).await.ok(200);
    hers.say(&id, "welcome").await.ok(200);
    for device in [&mut bobs, &mut phone] {
        assert_eq!(device.show(&id).await["state"], "request");
        device.sync(&id).await;
        assert_eq!(device.read, ["welcome"]);
    }
    assert_eq!(desk.show(&id).await["people"], json!([ann.id, tess.id, bob.id]));
    // Whoever has not accepted can't hold up the others.
    for _ in 0..4 {
        hers.say(&id, "more").await.ok(200);
    }
    // A group can't be refused in silence.
    let decline = format!("/conversations/{id}/decline");
    assert_eq!(code(bob.post(&decline, Value::Null).await, 400), "invalid");
    // Answering accepts.
    bobs.sync(&id).await;
    bobs.say(&id, "thanks").await.ok(200);
    assert_eq!(bobs.show(&id).await["state"], "open");

    // His key packages were used up by the first commit.
    desk.sync(&id).await;
    let mut body = desk.commit(&id, &json!([]), &[bobs.me, phone.me]);
    body["taken_out"] = json!([bob.id]);
    desk.send_commit(&id, body).await.ok(200);
    hers.sync(&id).await;
    let body = hers.commit(&id, &devices, &[]);
    assert_eq!(code(hers.send_commit(&id, body).await, 400), "invalid");
}

#[sqlx::test]
async fn a_refusal_never_says_why(db: PgPool) {
    let Setup { server, id: place, ann, tess } = setup(db.clone()).await;
    let mut desk = Device::first(ann.clone()).await;
    let _hers = Device::first(tess.clone()).await;
    let mut others = Vec::new();
    for name in ["blocks", "nobody", "elsewhere", "deleted", "old", "blocked"] {
        let person = server.join(&ann, &place, name).await;
        if name != "old" {
            Device::first(person.clone()).await;
        }
        others.push(person);
    }
    let [blocks, nobody, elsewhere, deleted, _, blocked] = &others[..] else { unreachable!() };
    blocks.put(&format!("/me/blocks/{}", ann.id), Value::Null).await.ok(204);
    ann.put(&format!("/me/blocks/{}", blocked.id), Value::Null).await.ok(204);
    nobody.put("/me/direct", json!({ "who_may_write": "nobody" })).await.ok(204);
    elsewhere.delete(&format!("/servers/{place}/members/{}", elsewhere.id)).await.ok(204);
    deleted.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    let never = server.person(&Uuid::new_v4().to_string());

    let mut answers = Vec::new();
    for person in others.iter().chain([&never]) {
        // Also with someone who can be reached.
        for people in [vec![person], vec![&tess, person]] {
            let refused = desk.write_to("group", &people).await;
            answers.push((refused.status, refused.body.to_string()));
        }
        let (_, group) = desk.found(&json!([]));
        let body = json!({
            "kind": "pair", "user_ids": [person.id], "group": group, "nonce": Uuid::new_v4(),
        });
        let refused = ann.post("/conversations", body).await;
        answers.push((refused.status, refused.body.to_string()));
    }
    assert_eq!(answers[0].0, 403);
    assert!(answers[0].1.contains("not_reachable"), "{}", answers[0].1);
    assert!(answers.iter().all(|answer| *answer == answers[0]), "{answers:?}");
}

#[sqlx::test]
async fn blocking_closes_a_pair_without_a_word(db: PgPool) {
    let Setup { id: place, ann, tess, server: _server } = setup(db).await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let id = desk.pair_with(&tess).await;
    accept(&hers, &id).await;
    hers.sync(&id).await;
    let mut live = tess.live(json!({})).await;
    next_of(&mut live, "direct").await;
    let mut anns = ann.live(json!({})).await;
    next_of(&mut anns, "direct").await;

    let block = format!("/me/blocks/{}", ann.id);
    tess.put(&block, Value::Null).await.ok(204);
    next_of(&mut live, "blocks_changed").await;
    let heard = tokio::time::timeout(Duration::from_secs(1), anns.next()).await;
    assert!(heard.is_err(), "{heard:?}");
    let refused = desk.say(&id, "hello?").await;
    let because_blocked = refused.body.to_string();
    assert_eq!(code(refused, 403), "not_reachable");
    let body = desk.commit(&id, &json!([]), &[]);
    assert_eq!(code(desk.send_commit(&id, body).await, 403), "not_reachable");
    let shown = desk.show(&id).await;
    assert_eq!(shown["state"], "closed");
    let path = format!("/conversations/{id}/files");
    assert_eq!(code(ann.post(&path, json!({ "size": 100 })).await, 403), "not_reachable");

    // It looks the same when they have no server in common.
    tess.delete(&block).await.ok(204);
    assert_eq!(desk.show(&id).await["state"], "open");
    tess.delete(&format!("/servers/{place}/members/{}", tess.id)).await.ok(204);
    assert_eq!(desk.say(&id, "hello?").await.body.to_string(), because_blocked);
    assert_eq!(desk.show(&id).await, shown);

    // Both can still leave, and it looks the same again.
    hers.leave(&id).await.ok(200);
    let mut after = desk.show(&id).await;
    assert_eq!(after["people"], json!([ann.id]));
    after["people"] = shown["people"].clone();
    after["last_number"] = shown["last_number"].clone();
    assert_eq!(after, shown);
    assert_eq!(desk.say(&id, "hello?").await.body.to_string(), because_blocked);
    desk.sync(&id).await;
    desk.leave(&id).await.ok(200);
    ann.get(&format!("/conversations/{id}")).await.ok(404);
}

#[sqlx::test]
async fn a_request_that_was_deleted_looks_like_one_that_nobody_opened(db: PgPool) {
    let Setup { server, id: place, ann, tess } = setup(db.clone()).await;
    let bob = server.join(&ann, &place, "bob").await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let mut bobs = Device::first(bob.clone()).await;

    let mut seen = Vec::new();
    for (person, deletes) in [(&tess, true), (&bob, false)] {
        let id = desk.pair_with(person).await;
        desk.say(&id, "one").await.ok(200);
        if deletes {
            person.post(&format!("/conversations/{id}/decline"), Value::Null).await.ok(204);
            person.get(&format!("/conversations/{id}")).await.ok(404);
        }
        let mut answers = Vec::new();
        for _ in 0..3 {
            let reply = desk.say(&id, "more").await;
            answers.push((reply.status, reply.body["error"].to_string()));
        }
        let files = ann.post(&format!("/conversations/{id}/files"), json!({ "size": 9 })).await;
        assert_eq!(code(files, 403), "not_accepted");
        let mut shown = desk.show(&id).await;
        for field in ["id", "group_id", "people"] {
            shown[field] = Value::Null;
        }
        seen.push((answers, shown));
        // Writing again finds the one that is there.
        assert_eq!(desk.write_to("pair", &[person]).await.ok(200)["id"], id);
    }
    assert_eq!(seen[0], seen[1]);
    assert_eq!(seen[0].0[2].0, 403);
    assert!(seen[0].0[2].1.contains("not_accepted"));

    // What was thrown away waits for nobody but the device that sent it.
    for person in [&tess, &bob] {
        let id = text(&desk.write_to("pair", &[person]).await.ok(200)["id"]);
        desk.sync(&id).await;
    }
    let theirs = "direct_entries e JOIN conversation_people p USING (conversation_id)
         WHERE p.declined";
    assert_eq!(count(&db, theirs).await, 0);
    // She can change her mind by writing first. What came before stays gone.
    let found = hers.write_to("pair", &[&ann]).await.ok(200);
    let id = text(&found["id"]);
    assert_eq!(found["state"], "open");
    desk.sync(&id).await;
    desk.add_waiting(&id).await.ok(200);
    hers.sync(&id).await;
    desk.say(&id, "at last").await.ok(200);
    hers.sync(&id).await;
    assert_eq!(hers.read, ["at last"]);
    // Bob never answered, and still has all three.
    let waiting = bobs.client.get("/conversations").await.ok(200);
    let request = waiting["conversations"].as_array().unwrap();
    let request = request.iter().find(|c| c["state"] == "request").unwrap();
    bobs.sync(&text(&request["id"])).await;
    assert_eq!(bobs.read, ["one", "more", "more"]);
}

#[sqlx::test]
async fn a_device_that_cannot_go_on_is_put_back(db: PgPool) {
    let Setup { server, ann, tess, .. } = setup(db).await;
    let mut desk = Device::first(ann.clone()).await;
    let mut phone = desk.approve(server.sign_in("ann").await).await;
    let mut hers = Device::first(tess.clone()).await;
    let id = desk.pair_with(&tess).await;
    accept(&hers, &id).await;
    for device in [&mut phone, &mut hers] {
        device.sync(&id).await;
    }
    let number = desk.say(&id, "one").await.ok(200)["number"].as_i64().unwrap();
    phone.sync(&id).await;
    hers.put_back(&id, number).await.ok(204);
    // Twice changes nothing.
    hers.put_back(&id, number).await.ok(204);
    let waits = json!([{
        "user_id": tess.id, "session_id": hers.me.session, "reason": "put_back",
    }]);
    assert_eq!(desk.show(&id).await["waiting"], waits);
    desk.sync(&id).await;
    // Someone else can do that. Its removal and the way back are one commit.
    desk.add_waiting(&id).await.ok(200);
    assert_eq!(desk.show(&id).await["waiting"], json!([]));
    desk.say(&id, "two").await.ok(200);
    hers.sync(&id).await;
    assert_eq!(hers.read, ["two"]);

    // When most of them can't use the same entry, that one is broken and the group is lost.
    let number = desk.say(&id, "three").await.ok(200)["number"].as_i64().unwrap();
    hers.put_back(&id, number).await.ok(204);
    phone.put_back(&id, number).await.ok(204);
    assert_eq!(desk.show(&id).await["needs_group"], true);
    assert_eq!(code(desk.say(&id, "four").await, 409), "needs_group");
    let devices = hers.packages_for(&id, &[]).await.ok(200)["devices"].clone();
    let (group, body) = hers.found(&devices);
    let path = format!("/conversations/{id}/group");
    let body = json!({ "group": body, "nonce": Uuid::new_v4() });
    for _ in 0..2 {
        tess.post(&path, body.clone()).await.ok(204);
    }
    let first = hers.fetch(&id, 0).await;
    assert_eq!((first.len(), &first[0]["nonce"]), (1, &body["nonce"]));
    assert_eq!(code(ann.post(&path, body).await, 409), "stale");
    hers.groups.insert(id.clone(), group);
    // Numbers go on far behind the old ones.
    let next = hers.say(&id, "five").await.ok(200)["number"].as_i64().unwrap();
    assert!(next > 1_000_000);
    for device in [&mut desk, &mut phone] {
        device.sync(&id).await;
        assert_eq!(device.read.last().unwrap(), "five");
    }
    // The limit of one device in one conversation.
    hers.has.insert(id.clone(), next);
    let mut statuses = Vec::new();
    for _ in 0..3 {
        statuses.push(hers.put_back(&id, next).await.status);
    }
    assert_eq!(statuses.last(), Some(&429));
}

#[sqlx::test]
async fn another_key_on_the_same_sign_in_takes_out_only_that_device(db: PgPool) {
    let Setup { server, ann, tess, .. } = setup(db).await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let mut laptop = hers.approve(server.sign_in("tess").await).await;
    let id = desk.pair_with(&tess).await;
    accept(&hers, &id).await;
    for device in [&mut hers, &mut laptop] {
        device.sync(&id).await;
    }

    let gone = laptop.me;
    laptop = Device { read: Vec::new(), ..fresh(&laptop) };
    laptop.publish(2).await;
    assert_eq!(laptop.client.get("/me/direct").await.ok(200)["state"], "new");
    for conversation in [&id, &hers.own.clone()] {
        wait_until(async || hers.fetch(conversation, hers.has[conversation]).await.len() == 1)
            .await;
        hers.sync(conversation).await;
        // Exactly one proposal, for the old member of that device and of nobody else.
        let group = &hers.groups[conversation];
        let open: Vec<_> = group.pending_proposals().map(|open| open.proposal().clone()).collect();
        let [openmls::prelude::Proposal::Remove(remove)] = &open[..] else { panic!("{open:?}") };
        assert_eq!(remove.removed(), hers.place(conversation, gone));
    }
    // Nobody hands it out until it is approved again.
    assert_eq!(desk.show(&id).await["waiting"], json!([]));
    hers.add_waiting(&id).await.ok(200);
    assert_eq!(hers.members(&id), 2);

    laptop.client.post("/me/direct/ask", Value::Null).await.ok(204);
    let own = hers.own.clone();
    hers.sync(&own).await;
    hers.add_waiting(&own).await.ok(200);
    let path = format!("/me/direct/devices/{}/approve", laptop.me.session);
    tess.post(&path, Value::Null).await.ok(204);
    hers.add_waiting(&id).await.ok(200);
    laptop.sync(&id).await;
    desk.sync(&id).await;
    desk.say(&id, "back").await.ok(200);
    laptop.sync(&id).await;
    assert_eq!(laptop.read, ["back"]);
}

/// The same sign-in, after its app has lost everything.
fn fresh(device: &Device) -> Device {
    Device {
        client: device.client.clone(),
        me: device.me,
        provider: OpenMlsRustCrypto::default(),
        signer: SignatureKeyPair::new(SignatureScheme::ED25519).unwrap(),
        server_key: device.server_key,
        own: device.own.clone(),
        groups: HashMap::new(),
        has: HashMap::new(),
        read: Vec::new(),
    }
}

#[sqlx::test]
async fn starting_over_needs_the_password_and_warns_the_other_devices(db: PgPool) {
    let Setup { server, ann, tess, .. } = setup(db).await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let id = desk.pair_with(&tess).await;
    accept(&hers, &id).await;
    hers.sync(&id).await;
    let (_, codes) = turn_on(&tess).await;
    let body = json!({ "username": "tess", "password": PASSWORD, "device_name": "new",
        "code": codes[0] });
    let client = server.signed_in(server.anyone().post("/sign-in", body).await.ok(200));
    let mut new = Device::new(client).await;
    new.publish(3).await;
    let mut live = tess.live(json!({})).await;
    next_of(&mut live, "direct").await;

    new.start(json!({})).await.ok(409);
    assert_eq!(new.start(json!({ "start_over": true })).await.status, 400);
    let wrong = json!({ "start_over": true, "password": "not the password" });
    new.start(wrong).await.ok(403);
    let only = json!({ "start_over": true, "password": PASSWORD });
    assert_eq!(code(new.start(only).await, 403), "two_factor_needed");
    let (group, made) = new.found(&json!([]));
    let all = json!({ "start_over": true, "password": PASSWORD, "code": codes[1],
        "group": made, "nonce": Uuid::new_v4() });
    let started = new.client.post("/me/direct/start", all.clone()).await.ok(201);
    // The code is used up, but the answer may have been lost.
    assert_eq!(new.client.post("/me/direct/start", all).await.ok(200), started);
    new.own = text(&started["id"]);
    new.groups.insert(new.own.clone(), group);
    let warning = next_of(&mut live, "direct_started_over").await;
    assert_eq!((&warning["session_id"], &warning["name"]), (&json!(new.me.session), &json!("new")));

    // The old one goes on where it was, and starts nothing.
    assert_eq!(tess.get("/me/direct").await.ok(200)["state"], "new");
    tess.get(&format!("/conversations/{}", hers.own)).await.ok(404);
    assert_eq!(code(hers.write_to("group", &[&ann]).await, 403), "not_approved");
    hers.say(&id, "still me").await.ok(200);
    desk.sync(&id).await;
    assert_eq!(desk.read, ["still me"]);
    // Nobody of hers is there who could add the new one, so someone else does.
    let waits = json!([{
        "user_id": tess.id, "session_id": new.me.session, "reason": "started_over",
    }]);
    assert_eq!(desk.show(&id).await["waiting"], waits);
    desk.add_waiting(&id).await.ok(200);
    new.sync(&id).await;
    desk.say(&id, "who is this?").await.ok(200);
    new.sync(&id).await;
    assert_eq!(new.read, ["who is this?"]);
}

#[sqlx::test]
async fn an_account_that_goes_leaves_nothing_once_the_others_have_caught_up(db: PgPool) {
    let Setup { server, id: place, ann, tess } = setup(db.clone()).await;
    let bob = server.join(&ann, &place, "bob").await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let mut bobs = Device::first(bob.clone()).await;
    let pair = hers.pair_with(&ann).await;
    let id = text(&hers.write_to("group", &[&ann, &bob]).await.ok(201)["id"]);
    bobs.sync(&id).await;
    bobs.say(&id, "from bob").await.ok(200);
    hers.sync(&id).await;
    hers.say(&id, "from tess").await.ok(200);

    tess.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    wait_until(async || count(&db, "users WHERE being_deleted").await == 0).await;
    ann.get(&format!("/conversations/{pair}")).await.ok(404);
    desk.sync(&id).await;
    assert_eq!(desk.read, ["from bob"]);
    let shown = desk.show(&id).await;
    // Someone else runs it now.
    assert_eq!((&shown["people"], &shown["run_by"]), (&json!([ann.id, bob.id]), &json!(ann.id)));
    wait_until(async || count(&db, "direct_members WHERE is_going").await == 1).await;
    desk.sync(&id).await;
    let proposed = count(&db, "direct_entries WHERE kind = 'erased'").await;
    assert_eq!(proposed, 1);
    desk.add_waiting(&id).await.ok(200);
    desk.say(&id, "bye tess").await.ok(200);
    bobs.sync(&id).await;
    desk.sync(&id).await;
    assert_eq!(bobs.read, ["bye tess"]);
    let hex: String = tess.id.bytes().map(|byte| format!("{byte:02x}")).collect();
    assert_eq!(holding(&db, &[&tess.id, &hex]).await, Default::default());
}

/// What `docs/self-hosting.md` does: the tables that a backup leaves out are empty.
async fn restore_backup(db: &PgPool) {
    let tables: Vec<String> = sqlx::query_scalar(
        "SELECT relname::text FROM pg_class WHERE relkind = 'r' AND relname LIKE 'direct\\_%'",
    )
    .fetch_all(db)
    .await
    .unwrap();
    assert_eq!(tables.len(), 10);
    let empty = format!("TRUNCATE {} CASCADE; DELETE FROM sessions", tables.join(", "));
    sqlx::raw_sql(sqlx::AssertSqlSafe(empty)).execute(db).await.unwrap();
}

#[sqlx::test]
async fn after_a_restored_backup_everyone_starts_new_groups(db: PgPool) {
    let Setup { server, ann, tess, .. } = setup(db.clone()).await;
    let mut desk = Device::first(ann.clone()).await;
    let hers = Device::first(tess.clone()).await;
    let id = desk.pair_with(&tess).await;
    accept(&hers, &id).await;
    let before = desk.say(&id, "one").await.ok(200)["number"].as_i64().unwrap();

    restore_backup(&db).await;
    let mut desk = Device::first(server.sign_in("ann").await).await;
    let mut hers = Device::first(server.sign_in("tess").await).await;
    let shown = desk.show(&id).await;
    assert_eq!((&shown["needs_group"], &shown["state"]), (&json!(true), &json!("open")));
    let devices = desk.packages_for(&id, &[]).await.ok(200)["devices"].clone();
    let (group, body) = desk.found(&devices);
    let path = format!("/conversations/{id}/group");
    let body = json!({ "group": body, "nonce": Uuid::new_v4() });
    desk.client.post(&path, body).await.ok(204);
    desk.groups.insert(id.clone(), group);
    let after = desk.say(&id, "two").await.ok(200)["number"].as_i64().unwrap();
    assert!(after > before + 1_000_000);
    hers.sync(&id).await;
    assert_eq!(hers.read, ["two"]);
}

#[sqlx::test]
async fn a_new_group_can_leave_out_someone_who_had_left(db: PgPool) {
    let Setup { server, id: place, ann, tess } = setup(db.clone()).await;
    let bob = server.join(&ann, &place, "bob").await;
    let mut desk = Device::first(ann.clone()).await;
    Device::first(tess.clone()).await;
    Device::first(bob.clone()).await;
    let id = text(&desk.write_to("group", &[&tess, &bob]).await.ok(201)["id"]);

    // Bob left after the backup, so the list has bob again. Only the apps know.
    restore_backup(&db).await;
    let mut desk = Device::first(server.sign_in("ann").await).await;
    let mut hers = Device::first(server.sign_in("tess").await).await;
    hers.approve(server.sign_in("tess").await).await;
    Device::first(server.sign_in("bob").await).await;
    let devices = desk.packages_for(&id, &[]).await.ok(200)["devices"].clone();
    let path = format!("/conversations/{id}/group");

    let only = |devices: &Value, comes: &dyn Fn(&Value) -> bool| {
        json!(devices.as_array().unwrap().iter().filter(|d| comes(d)).collect::<Vec<_>>())
    };

    // Whoever comes has to come with every device.
    let some = only(&devices, &|device| device["session_id"] == json!(hers.me.session));
    let (_, body) = desk.found(&some);
    let body = json!({ "group": body, "nonce": Uuid::new_v4() });
    assert_eq!(code(desk.client.post(&path, body).await, 409), "stale");

    let devices = desk.packages_for(&id, &[]).await.ok(200)["devices"].clone();
    let (group, body) = desk.found(&only(&devices, &|device| device["user_id"] == json!(tess.id)));
    let body = json!({ "group": body, "nonce": Uuid::new_v4() });
    desk.client.post(&path, body).await.ok(204);
    desk.groups.insert(id.clone(), group);
    desk.say(&id, "two").await.ok(200);
    hers.sync(&id).await;
    assert_eq!(hers.read, ["two"]);
}

#[sqlx::test]
async fn files_belong_to_the_conversation(db: PgPool) {
    let Setup { server, id: place, ann, tess } = setup(db.clone()).await;
    let bob = server.join(&ann, &place, "bob").await;
    let mut desk = Device::first(ann.clone()).await;
    let hers = Device::first(tess.clone()).await;
    Device::first(bob.clone()).await;
    let id = desk.pair_with(&tess).await;
    accept(&hers, &id).await;

    let announce = format!("/conversations/{id}/files");
    // The largest file is a little larger once it is sealed.
    let sealed = 200_000 + 1 + 16 * 4;
    ann.post(&announce, json!({ "size": sealed + 1 })).await.ok(400);
    let largest = ann.post(&announce, json!({ "size": sealed })).await.ok(201);
    ann.delete(&format!("/files/{}", text(&largest["id"]))).await.ok(204);
    let made = ann.post(&announce, json!({ "size": 5 })).await.ok(201);
    let file = text(&made["id"]);
    let mut body = desk.seal(&id, "a file");
    body["file_ids"] = json!([file]);
    assert_eq!(code(desk.send(&id, body.clone()).await, 400), "invalid");
    assert_eq!(ann.upload(&file, b"12345".to_vec()).await, 204);
    // The words in a private picture are never for the server.
    ann.put(&format!("/files/{file}/words"), json!({ "words": "x" })).await.ok(404);
    tess.get(&format!("/files/{file}")).await.ok(404);
    desk.send(&id, body.clone()).await.ok(200);
    // Once is enough.
    body["nonce"] = json!(Uuid::new_v4());
    assert_eq!(code(desk.send(&id, body).await, 400), "invalid");

    let entry = hers.fetch(&id, 0).await;
    assert_eq!(entry.last().unwrap()["file_ids"], json!([file]));
    let load = tess.raw(reqwest::Method::GET, &format!("/files/{file}")).send().await.unwrap();
    assert_eq!(load.status(), 200);
    let name = load.headers()["content-disposition"].to_str().unwrap().to_owned();
    assert!(name.contains(&file), "{name}");
    assert_eq!(load.bytes().await.unwrap().as_ref(), b"12345");
    bob.get(&format!("/files/{file}")).await.ok(404);

    // It is not cleaned up as one that nobody sent, and its sender can delete it.
    sqlx::query("UPDATE files SET created_at = now() - interval '2 days'")
        .execute(&db)
        .await
        .unwrap();
    let mut server = server;
    server.stop().await;
    let server = TestServer::start(db.clone()).await;
    let (ann, tess) = (ann.on(&server), tess.on(&server));
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert_eq!(count(&db, "files").await, 1);
    tess.delete(&format!("/files/{file}")).await.ok(404);
    ann.delete(&format!("/files/{file}")).await.ok(204);
    assert_eq!(count(&db, "files").await, 0);
}

#[sqlx::test]
async fn a_phone_is_told_who_wrote_and_not_what(db: PgPool) {
    let Setup { server, ann, tess, .. } = setup(db).await;
    let mut desk = Device::first(ann.clone()).await;
    let hers = Device::first(tess.clone()).await;
    let old = server.sign_in("tess").await;
    let id = desk.pair_with(&tess).await;
    let first = desk.say(&id, "one").await.ok(200);
    desk.say(&id, "two").await.ok(200);

    let mut phone = tess.quiet().await;
    let told = phone.next().await;
    let notice = json!({
        "conversation_id": id, "kind": "pair", "author_name": "", "number": first["number"],
        "request": true,
    });
    assert_eq!(told, json!({ "notices": [], "direct": [notice] }));
    accept(&hers, &id).await;
    let third = desk.say(&id, "three").await.ok(200);
    loop {
        let told = phone.next().await;
        let notice = &told["direct"][0];
        assert_eq!((&notice["author_name"], &notice["request"]), (&json!("ann"), &json!(false)));
        if notice["number"] == third["number"] {
            break;
        }
    }
    // Quiet ones, such as a reaction, make no notice.
    let mut quiet = desk.seal(&id, "a reaction");
    quiet["quiet"] = json!(true);
    desk.send(&id, quiet).await.ok(200);
    assert_eq!(hers.show(&id).await["last_message"], third["number"]);
    tess.put(&format!("/conversations/{id}/notifications"), json!({ "level": "nothing" }))
        .await
        .ok(204);
    assert_eq!(phone.next().await, json!({ "notices": [] }));
    // Nor does an app that doesn't know any of this.
    assert_eq!(old.quiet().await.next().await, json!({ "notices": [] }));
    tess.put(&format!("/conversations/{id}/notifications"), json!({ "level": "all" }))
        .await
        .ok(204);
    assert_eq!(phone.next().await["direct"][0]["number"], third["number"]);
    tess.put(&format!("/conversations/{id}/read"), json!({ "number": 99 })).await.ok(204);
    assert_eq!(phone.next().await, json!({ "notices": [] }));
}

async fn befriend(one: &Client, other: &Client) {
    one.put(&format!("/me/friends/{}", other.id), Value::Null).await.ok(204);
    other.put(&format!("/me/friends/{}", one.id), Value::Null).await.ok(204);
}

#[sqlx::test]
async fn friends_write_without_asking_until_that_ends(db: PgPool) {
    let Setup { server, id: place, ann, tess } = setup(db).await;
    let bob = server.join(&ann, &place, "bob").await;
    let mut desk = Device::first(ann.clone()).await;
    let _hers = Device::first(tess.clone()).await;
    let mut bobs = Device::first(bob.clone()).await;
    for person in [&tess, &bob] {
        person.put("/me/direct", json!({ "who_may_write": "nobody" })).await.ok(204);
    }

    // Being asked is not enough.
    ann.put(&format!("/me/friends/{}", bob.id), Value::Null).await.ok(204);
    assert_eq!(code(desk.write_to("pair", &[&bob]).await, 403), "not_reachable");
    befriend(&bob, &ann).await;
    let id = desk.pair_with(&bob).await;
    for number in 0..4 {
        desk.say(&id, &number.to_string()).await.ok(200);
    }
    ann.post(&format!("/conversations/{id}/files"), json!({ "size": 9 })).await.ok(201);
    assert_eq!(bobs.show(&id).await["state"], "open");
    bobs.sync(&id).await;
    assert_eq!(bobs.read, ["0", "1", "2", "3"]);
    let block = format!("/me/blocks/{}", ann.id);
    bob.put(&block, Value::Null).await.ok(204);
    assert_eq!(code(desk.say(&id, "hello?").await, 403), "not_reachable");

    // Without a conversation from before, nothing is left of it once the block is undone, or
    // once the friendship just ends.
    befriend(&tess, &ann).await;
    tess.put(&block, Value::Null).await.ok(204);
    assert_eq!(code(desk.write_to("pair", &[&tess]).await, 403), "not_reachable");
    tess.delete(&block).await.ok(204);
    assert_eq!(code(desk.write_to("pair", &[&tess]).await, 403), "not_reachable");
    befriend(&tess, &ann).await;
    ann.delete(&format!("/me/friends/{}", tess.id)).await.ok(204);
    assert_eq!(code(desk.write_to("pair", &[&tess]).await, 403), "not_reachable");

    // A friend still needs a server in common.
    befriend(&tess, &ann).await;
    tess.delete(&format!("/servers/{place}/members/{}", tess.id)).await.ok(204);
    assert_eq!(code(desk.write_to("pair", &[&tess]).await, 403), "not_reachable");
}

#[sqlx::test]
async fn becoming_friends_answers_the_request_to_write(db: PgPool) {
    let Setup { server, id: place, ann, tess } = setup(db).await;
    let bob = server.join(&ann, &place, "bob").await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let mut bobs = Device::first(bob.clone()).await;
    let with_tess = desk.pair_with(&tess).await;
    let with_bob = desk.pair_with(&bob).await;
    for id in [&with_tess, &with_bob] {
        for _ in 0..3 {
            desk.say(id, "before").await.ok(200);
        }
        assert_eq!(code(desk.say(id, "more").await, 403), "not_accepted");
    }
    tess.post(&format!("/conversations/{with_tess}/decline"), Value::Null).await.ok(204);

    befriend(&ann, &bob).await;
    assert_eq!(bobs.show(&with_bob).await["state"], "open");
    desk.say(&with_bob, "after").await.ok(200);
    bobs.sync(&with_bob).await;
    assert_eq!(bobs.read, ["before", "before", "before", "after"]);

    // What came to a request that was deleted stays gone.
    befriend(&tess, &ann).await;
    assert_eq!(hers.show(&with_tess).await["state"], "open");
    desk.sync(&with_tess).await;
    desk.add_waiting(&with_tess).await.ok(200);
    hers.sync(&with_tess).await;
    desk.say(&with_tess, "after").await.ok(200);
    hers.sync(&with_tess).await;
    assert_eq!(hers.read, ["after"]);
}

#[sqlx::test]
async fn there_is_a_limit_to_unanswered_requests(db: PgPool) {
    let Setup { server, id: place, ann, .. } = setup(db.clone()).await;
    let mut desk = Device::first(ann.clone()).await;
    for number in 0..3 {
        let person = server.join(&ann, &place, &format!("person{number}")).await;
        Device::first(person).await;
    }
    let people: Vec<(String,)> = sqlx::query_as(
        "SELECT id::text FROM users WHERE username LIKE 'person%' ORDER BY username",
    )
    .fetch_all(&db)
    .await
    .unwrap();
    let person = |place: usize| server.person(&people[place].0);
    desk.pair_with(&person(0)).await;
    // As if there were 18 more.
    sqlx::query(
        "WITH made AS (INSERT INTO conversations (id, kind)
             SELECT gen_random_uuid(), 'group' FROM generate_series(1, 18) RETURNING id)
         INSERT INTO conversation_people (conversation_id, user_id, accepted, asked_by)
         SELECT made.id, $1, false, $2 FROM made",
    )
    .bind(people[0].0.parse::<Uuid>().unwrap())
    .bind(ann.id.parse::<Uuid>().unwrap())
    .execute(&db)
    .await
    .unwrap();
    desk.pair_with(&person(1)).await;
    assert_eq!(code(desk.write_to("pair", &[&person(2)]).await, 409), "full");
    // Not for someone who takes messages from everyone.
    sqlx::query("UPDATE users SET who_may_write = 'everyone' WHERE username = 'person2'")
        .execute(&db)
        .await
        .unwrap();
    desk.pair_with(&person(2)).await;
}

#[sqlx::test]
async fn leaving_takes_every_device_out(db: PgPool) {
    let Setup { server, ann, tess, .. } = setup(db.clone()).await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let mut laptop = hers.approve(server.sign_in("tess").await).await;
    let id = text(&desk.write_to("group", &[&tess]).await.ok(201)["id"]);
    for device in [&mut hers, &mut laptop] {
        device.sync(&id).await;
    }
    // Without her own word only when none of her devices could give it.
    let path = format!("/conversations/{id}/leave");
    let bare = || json!({ "nonce": Uuid::new_v4() });
    assert_eq!(code(tess.post(&path, bare()).await, 409), "stale");
    hers.leave(&id).await.ok(200);
    laptop.client.get(&path.replace("/leave", "/entries")).await.ok(404);
    // The server proposes to remove the other one.
    desk.sync(&id).await;
    assert_eq!(desk.groups[&id].pending_proposals().count(), 2);
    desk.add_waiting(&id).await.ok(200);
    assert_eq!(desk.members(&id), 1);

    // The group is lost: its only device could not go on.
    let id = desk.pair_with(&tess).await;
    desk.put_back(&id, 1).await.ok(204);
    let waits = hers.show(&id).await;
    assert_eq!(waits["waiting"][0]["reason"], "put_back");
    for device in [&hers, &laptop] {
        device.client.get(&format!("/conversations/{id}")).await.ok(200);
    }
    hers.sync(&id).await;
    laptop.sync(&id).await;
    for device in [&hers, &laptop] {
        device.put_back(&id, 1).await;
    }
    assert_eq!(desk.show(&id).await["needs_group"], true);
    let placed = ann.post(&format!("/conversations/{id}/leave"), bare()).await.ok(200);
    assert_eq!(placed["number"], hers.show(&id).await["last_number"]);
    assert_eq!(hers.show(&id).await["state"], "closed");
    // They can start again.
    desk.pair_with(&tess).await;
}

#[sqlx::test]
async fn two_people_who_write_to_each_other_at_once_get_one_conversation(db: PgPool) {
    let Setup { ann, tess, server: _server, .. } = setup(db.clone()).await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let (to_tess, to_ann) = ([&tess], [&ann]);
    let (one, other) =
        tokio::join!(desk.write_to("pair", &to_tess), hers.write_to("pair", &to_ann));
    let statuses = [one.status, other.status];
    assert!(statuses == [200, 201] || statuses == [201, 200], "{statuses:?}");
    assert_eq!(one.body["id"], other.body["id"]);
    // Whoever came second took the other's request by writing.
    for device in [&desk, &hers] {
        assert_eq!(device.show(&text(&one.body["id"])).await["state"], "open");
    }
    assert_eq!(count(&db, "conversations WHERE kind = 'pair'").await, 1);
}

#[sqlx::test]
async fn a_conversation_that_is_started_twice_is_there_once(db: PgPool) {
    let Setup { ann, tess, server: _server, .. } = setup(db.clone()).await;
    let desk = Device::first(ann.clone()).await;
    let _hers = Device::first(tess.clone()).await;
    let ask = json!({ "user_ids": [tess.id] });
    let given = ann.post("/conversations/key-packages", ask).await.ok(200);
    let (_, group) = desk.found(&given["devices"]);
    let nonce = Uuid::new_v4();
    let body = json!({ "kind": "group", "user_ids": [tess.id], "group": group, "nonce": nonce });
    let made = ann.post("/conversations", body.clone()).await.ok(201);
    assert_eq!(ann.post("/conversations", body).await.ok(200), made);
    assert_eq!(count(&db, "conversations WHERE kind = 'group'").await, 1);
    // The app knows its own commit by this.
    let entries = desk.fetch(&text(&made["id"]), 0).await;
    assert_eq!((entries.len(), &entries[0]["nonce"]), (1, &json!(nonce)));
}

async fn connect_directly(person: &Client, on: bool) {
    person.put("/me/direct", json!({ "connect_directly": on })).await.ok(204);
}

/// Two people with one device each, who may connect directly.
async fn connected(ann: &Client, tess: &Client) -> (Device, Device, String) {
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let id = desk.pair_with(tess).await;
    accept(&hers, &id).await;
    hers.sync(&id).await;
    for person in [ann, tess] {
        connect_directly(person, true).await;
    }
    (desk, hers, id)
}

impl Device {
    /// Takes a place for a message, and gives the sealed bytes that go there.
    async fn place_for(&mut self, id: &str, words: &str, files: Value) -> (Value, Vec<u8>, Reply) {
        let mut body = self.seal(id, words);
        let sealed = bytes(&body["message"]);
        body.as_object_mut().unwrap().remove("message");
        body["sha256"] = base64(Sha256::digest(&sealed));
        body["size"] = json!(sealed.len());
        body["file_ids"] = files;
        let reply = self.send(id, body.clone()).await;
        (body, sealed, reply)
    }

    async fn fill(&self, id: &str, number: &Value, sealed: &[u8]) -> (u16, String) {
        let path = format!("/conversations/{id}/entries/{number}/message");
        let request = self.client.raw(reqwest::Method::PUT, &path).body(sealed.to_vec());
        let reply = request.send().await.unwrap();
        let status = reply.status().as_u16();
        let body: Value = serde_json::from_str(&reply.text().await.unwrap()).unwrap_or(Value::Null);
        (status, body["error"]["code"].as_str().unwrap_or_default().into())
    }
}

#[sqlx::test]
async fn devices_can_only_find_each_other_when_both_people_want_it(db: PgPool) {
    let Setup { server, id: place, ann, tess } = setup(db.clone()).await;
    let bob = server.join(&ann, &place, "bob").await;
    let bobs = Device::first(bob.clone()).await;
    let mut desk = Device::first(ann.clone()).await;
    let laptop = desk.approve(server.sign_in("ann").await).await;
    let mut hers = Device::first(tess.clone()).await;
    let id = desk.pair_with(&tess).await;
    let group = text(&desk.write_to("group", &[&tess]).await.ok(201)["id"]);
    assert_eq!(ann.get("/me/direct").await.ok(200)["connect_directly"], Value::Null);
    // Someone's device that no other one has approved.
    let new = Device::new(server.sign_in("tess").await).await;
    new.publish(1).await;
    let mut live = tess.live(json!({})).await;
    next_of(&mut live, "direct").await;
    let mut news = new.client.live(json!({})).await;
    next_of(&mut news, "direct").await;

    let mut sent = 0;
    // Whoever sends one gets the same answer each time. `None` when it must not arrive.
    let mut signal = async |live: &mut Live, id: &str, from: &Device, to: &Device, hears: bool| {
        sent += 1;
        let data = format!("candidate {sent}");
        let body = json!({ "to": to.me.session, "connection": Uuid::new_v4(), "data": data });
        let reply = from.client.post(&format!("/conversations/{id}/signal"), body.clone()).await;
        assert_eq!((reply.status, reply.body), (204, json!("")));
        let heard =
            tokio::time::timeout(Duration::from_millis(500), next_of(live, "direct_signal")).await;
        if !hears {
            assert!(heard.is_err(), "{heard:?}");
            return;
        }
        let mut wanted = json!({
            "type": "direct_signal", "conversation_id": id, "from": from.me.session, "data": data,
        });
        wanted["connection"] = body["connection"].clone();
        assert_eq!(heard.unwrap(), wanted);
    };

    // A request, and then a person who has not chosen.
    connect_directly(&ann, true).await;
    signal(&mut live, &id, &desk, &hers, false).await;
    connect_directly(&tess, true).await;
    signal(&mut live, &id, &desk, &hers, false).await;
    accept(&hers, &id).await;
    accept(&hers, &group).await;
    assert_eq!(desk.show(&id).await["direct"], true);
    signal(&mut live, &id, &desk, &hers, true).await;
    // One's own devices too, because a message goes directly only if it reaches all of them.
    let mut own = laptop.client.live(json!({})).await;
    next_of(&mut own, "direct").await;
    signal(&mut own, &id, &desk, &laptop, true).await;
    signal(&mut own, &id, &laptop, &laptop, false).await;
    signal(&mut own, &group, &desk, &laptop, false).await;
    // Not in a group, not to a device that waits, and not to someone else's.
    assert_eq!(desk.show(&group).await["direct"], false);
    signal(&mut live, &group, &desk, &hers, false).await;
    signal(&mut news, &id, &desk, &new, false).await;
    signal(&mut news, &id, &new, &desk, false).await;
    signal(&mut live, &id, &desk, &bobs, false).await;
    // Someone who is not in the conversation learns nothing about it.
    let body = json!({ "to": hers.me.session, "connection": Uuid::new_v4(), "data": "x" });
    let path = format!("/conversations/{id}/signal");
    bob.post(&path, body.clone()).await.ok(404);
    let mut large = body;
    large["data"] = json!("x".repeat(16 * 1024 + 1));
    ann.post(&path, large).await.ok(400);

    // Either of the two can end it, and the other one can't tell who did, or why.
    let mut anns = ann.live(json!({})).await;
    next_of(&mut anns, "direct").await;
    connect_directly(&tess, false).await;
    assert_eq!(next_of(&mut anns, "direct_changed").await["conversation_id"], id);
    let off = desk.show(&id).await;
    assert_eq!((&off["direct"], &off["state"]), (&json!(false), &json!("open")));
    signal(&mut live, &id, &desk, &hers, false).await;
    signal(&mut own, &id, &desk, &laptop, false).await;
    connect_directly(&tess, true).await;
    connect_directly(&ann, false).await;
    assert_eq!(desk.show(&id).await, off);
    signal(&mut live, &id, &desk, &hers, false).await;
    connect_directly(&ann, true).await;
    let block = format!("/me/blocks/{}", ann.id);
    tess.put(&block, Value::Null).await.ok(204);
    assert_eq!(desk.show(&id).await["direct"], false);
    signal(&mut live, &id, &desk, &hers, false).await;
    tess.delete(&block).await.ok(204);
    signal(&mut live, &id, &desk, &hers, true).await;

    // The other setting stays as it was, and an app that knows only that one changes nothing.
    tess.put("/me/direct", json!({ "who_may_write": "nobody" })).await.ok(204);
    let settings = tess.get("/me/direct").await.ok(200);
    assert_eq!(
        (&settings["who_may_write"], &settings["connect_directly"]),
        (&json!("nobody"), &json!(true))
    );
    hers.sync(&id).await;
}

#[sqlx::test]
async fn a_message_sent_directly_leaves_a_place_without_contents(db: PgPool) {
    let Setup { ann, tess, server: _server, .. } = setup(db.clone()).await;
    let (mut desk, mut hers, id) = connected(&ann, &tess).await;
    let mut live = tess.live(json!({})).await;
    next_of(&mut live, "direct").await;

    let (_, sealed, reply) = desk.place_for(&id, "straight to you", json!([])).await;
    let number = reply.ok(200)["number"].clone();
    let entry = next_of(&mut live, "direct_entry").await["entry"].clone();
    assert_eq!((&entry["kind"], &entry["data"]), (&json!("message"), &Value::Null));
    assert_eq!(entry["size"], sealed.len());
    assert_eq!(entry["sha256"], base64(Sha256::digest(&sealed)));
    assert_eq!(count(&db, "direct_entries WHERE kind = 'message' AND data IS NOT NULL").await, 0);
    assert_eq!(desk.show(&id).await["last_message"], number);

    // It did not arrive, so the sender brings it here. Nobody else can, and nothing else.
    assert_eq!(hers.fill(&id, &number, &sealed).await, (403, "forbidden".into()));
    let mut other = sealed.clone();
    *other.last_mut().unwrap() ^= 1;
    assert_eq!(desk.fill(&id, &number, &other).await, (400, "invalid".into()));
    for _ in 0..2 {
        assert_eq!(desk.fill(&id, &number, &sealed).await.0, 204);
    }
    let entry = next_of(&mut live, "direct_entry").await["entry"].clone();
    assert_eq!((&entry["number"], bytes(&entry["data"])), (&number, sealed));
    assert!(entry.get("sha256").is_none() && entry.get("size").is_none());
    hers.sync(&id).await;
    assert_eq!(hers.read, ["straight to you"]);

    // This one arrived everywhere, so it is gone, and the upload is not needed any more.
    let (_, sealed, reply) = desk.place_for(&id, "again", json!([])).await;
    let number = reply.ok(200)["number"].clone();
    for device in [&desk, &hers] {
        let have = json!({ "number": number });
        device.client.post(&format!("/conversations/{id}/have"), have).await.ok(204);
    }
    assert_eq!(count(&db, &format!("direct_entries WHERE number = {number}")).await, 0);
    assert_eq!(desk.fill(&id, &number, &sealed).await.0, 204);

    // Contents and a hash together, half of it, too large, and where nobody wants it.
    let both = {
        let mut body = desk.seal(&id, "both");
        body["sha256"] = base64(vec![0; 32]);
        body["size"] = json!(10);
        body
    };
    let without = |name: &str, value: Value| {
        let mut body = both.clone();
        body.as_object_mut().unwrap().remove("message");
        body[name] = value;
        body
    };
    let bad = [
        both.clone(),
        without("size", Value::Null),
        without("size", json!(0)),
        without("size", json!(44 * 1024 + 1)),
        without("sha256", base64(vec![0; 31])),
    ];
    for body in bad {
        assert_eq!(code(desk.send(&id, body).await, 400), "invalid");
    }
    connect_directly(&tess, false).await;
    let (_, _, reply) = desk.place_for(&id, "no", json!([])).await;
    assert_eq!(code(reply, 409), "stale");
}

#[sqlx::test]
async fn a_place_that_stays_empty_ends_and_holds_up_nobody(db: PgPool) {
    let Setup { ann, tess, server: _server, .. } = setup(db.clone()).await;
    let (mut desk, mut hers, id) = connected(&ann, &tess).await;
    let read = desk.say(&id, "one").await.ok(200)["number"].clone();
    hers.sync(&id).await;
    let mut anns = ann.live(json!({})).await;
    next_of(&mut anns, "direct").await;

    // A commit ends it at once.
    let made = ann.post(&format!("/conversations/{id}/files"), json!({ "size": 5 })).await;
    let file = text(&made.ok(201)["id"]);
    let (mut body, sealed, reply) = desk.place_for(&id, "lost", json!([file])).await;
    let number = reply.ok(200)["number"].clone();
    assert_eq!(next_of(&mut anns, "direct_entry").await["entry"]["file_ids"], json!([file]));
    // Its file is still needed when the message goes again, even if everyone has it.
    tess.post(&format!("/files/{file}/have"), Value::Null).await.ok(204);
    assert_eq!(count(&db, "files").await, 1);
    // The sender says that it has it, and still hears of the end.
    desk.client
        .post(&format!("/conversations/{id}/have"), json!({ "number": number }))
        .await
        .ok(204);
    sqlx::query("UPDATE direct_members SET last_key_change = now() - interval '7 days'")
        .execute(&db)
        .await
        .unwrap();
    let commit = hers.commit(&id, &json!([]), &[]);
    let placed = hers.send_commit(&id, commit).await.ok(200);
    let entry = next_of(&mut anns, "direct_entry").await["entry"].clone();
    assert_eq!((&entry["number"], &entry["kind"]), (&number, &json!("ended")));
    assert_eq!((&entry["data"], &entry["file_ids"]), (&Value::Null, &json!([])));
    assert_eq!(placed["number"].as_i64(), number.as_i64().map(|n| n + 1));
    assert_eq!(desk.show(&id).await["last_message"], read);
    assert_eq!(desk.fill(&id, &number, &sealed).await, (409, "stale".into()));

    // The same message goes again, with the same nonce and file.
    desk.has.insert(id.clone(), number.as_i64().unwrap());
    desk.sync(&id).await;
    let nonce = body["nonce"].clone();
    body = desk.seal(&id, "lost");
    body["nonce"] = nonce;
    body["file_ids"] = json!([file]);
    assert_eq!(ann.upload(&file, b"12345".to_vec()).await, 204);
    let again = desk.send(&id, body).await.ok(200)["number"].clone();
    assert!(again.as_i64() > placed["number"].as_i64());
    hers.sync(&id).await;
    assert_eq!(hers.read, ["one", "lost"]);

    // Two of them, with nothing else going on. Neither counts as unread afterwards.
    let mut places = Vec::new();
    for words in ["two", "three"] {
        places.push(desk.place_for(&id, words, json!([])).await.2.ok(200)["number"].clone());
    }
    assert_eq!(desk.show(&id).await["last_message"], places[1]);
    sqlx::query("UPDATE direct_entries SET sent_at = now() - interval '31 seconds'")
        .execute(&db)
        .await
        .unwrap();
    wait_until(async || count(&db, "direct_entries WHERE kind = 'ended'").await >= 2).await;
    assert_eq!(desk.show(&id).await["last_message"], again);
    // They can still be passed by everyone.
    hers.sync(&id).await;
    assert_eq!(hers.has[&id], places[1].as_i64().unwrap());

    // An old one ends with the next request, also when nobody looked yet.
    let (body, sealed, reply) = desk.place_for(&id, "four", json!([])).await;
    let four = reply.ok(200)["number"].clone();
    // The app did not hear the answer, so it asks again.
    assert_eq!(desk.send(&id, body.clone()).await.ok(200)["number"], four);
    sqlx::query("UPDATE direct_entries SET sent_at = now() - interval '31 seconds'")
        .execute(&db)
        .await
        .unwrap();
    desk.say(&id, "five").await.ok(200);
    assert_eq!(count(&db, "direct_entries WHERE data IS NULL AND kind = 'message'").await, 0);
    hers.sync(&id).await;
    assert_eq!(hers.read, ["one", "lost", "five"]);

    // It asks once more, and that place has ended by now. It gets a new one.
    let new = desk.send(&id, body).await.ok(200)["number"].clone();
    assert!(new.as_i64() > four.as_i64());
    assert_eq!(desk.fill(&id, &four, &sealed).await, (409, "stale".into()));
    assert_eq!(desk.fill(&id, &new, &sealed).await.0, 204);
    hers.sync(&id).await;
    assert_eq!(hers.read, ["one", "lost", "five", "four"]);
}

#[sqlx::test]
async fn a_file_goes_once_every_device_has_it(db: PgPool) {
    let Setup { server, ann, tess, .. } = setup(db.clone()).await;
    let mut desk = Device::first(ann.clone()).await;
    let mut hers = Device::first(tess.clone()).await;
    let mut laptop = hers.approve(server.sign_in("tess").await).await;
    let id = desk.pair_with(&tess).await;
    accept(&hers, &id).await;
    for person in [&ann, &tess] {
        connect_directly(person, true).await;
    }
    for device in [&mut hers, &mut laptop] {
        device.sync(&id).await;
    }
    let mut live = tess.live(json!({})).await;
    next_of(&mut live, "direct").await;
    let announce = async || {
        let made = ann.post(&format!("/conversations/{id}/files"), json!({ "size": 5 })).await;
        text(&made.ok(201)["id"])
    };
    let has = async |device: &Device, file: &str| {
        device.client.post(&format!("/files/{file}/have"), Value::Null).await.ok(204);
    };

    // Its contents come after the message, because one device was not there.
    let file = announce().await;
    let (_, sealed, reply) = desk.place_for(&id, "a file", json!([file])).await;
    assert_eq!(desk.fill(&id, &reply.ok(200)["number"], &sealed).await.0, 204);
    has(&hers, &file).await;
    tess.get(&format!("/files/{file}")).await.ok(404);
    assert_eq!(ann.upload(&file, b"12345".to_vec()).await, 204);
    let news = next_of(&mut live, "direct_file").await;
    assert_eq!((&news["conversation_id"], &news["file_id"]), (&json!(id), &json!(file)));
    let load = laptop.client.raw(reqwest::Method::GET, &format!("/files/{file}"));
    assert_eq!(load.send().await.unwrap().bytes().await.unwrap().as_ref(), b"12345");
    // Again, and from someone whom nobody waits for.
    has(&hers, &file).await;
    has(&desk, &file).await;
    assert_eq!(count(&db, "files").await, 1);
    has(&laptop, &file).await;
    assert_eq!(count(&db, "files").await, 0);
    wait_until(async || count(&db, "removed_files").await == 0).await;

    // When the message went directly too, both go once everyone has both.
    let direct = announce().await;
    let reply = desk.place_for(&id, "at once", json!([direct])).await.2;
    let number = reply.ok(200)["number"].clone();
    for device in [&hers, &laptop] {
        has(device, &direct).await;
    }
    assert_eq!(count(&db, "files").await, 1);
    for device in [&desk, &hers, &laptop] {
        let path = format!("/conversations/{id}/have");
        device.client.post(&path, json!({ "number": number })).await.ok(204);
    }
    assert_eq!(count(&db, "files").await, 0);
    desk.has.insert(id.clone(), number.as_i64().unwrap());

    // One that nobody waits for, because that device was signed out.
    let gone = announce().await;
    let (_, sealed, reply) = desk.place_for(&id, "another", json!([gone])).await;
    assert_eq!(desk.fill(&id, &reply.ok(200)["number"], &sealed).await.0, 204);
    has(&hers, &gone).await;
    tess.delete(&format!("/me/sessions/{}", laptop.me.session)).await.ok(204);
    let clean = async || null9_server::events::clean_up_once(&db).await.unwrap();
    clean().await;
    assert_eq!(count(&db, "files").await, 0);

    // One that a device never fetches goes after 30 days.
    let removals = format!("direct_entries WHERE kind = 'proposal' AND conversation_id = '{id}'");
    wait_until(async || count(&db, &removals).await == 1).await;
    desk.sync(&id).await;
    desk.add_waiting(&id).await.ok(200);
    let old = announce().await;
    desk.place_for(&id, "large", json!([old])).await.2.ok(200);
    let age = async |days: i32| {
        sqlx::query("UPDATE files SET created_at = now() - make_interval(days => $1)")
            .bind(days)
            .execute(&db)
            .await
            .unwrap();
    };
    age(29).await;
    clean().await;
    assert_eq!(count(&db, "files").await, 1);
    age(31).await;
    clean().await;
    assert_eq!(count(&db, "files").await, 0);
}

const BACKUP: &str = "/me/direct/backup";

/// Announces and uploads one part.
async fn part(client: &Client, contents: &[u8]) -> String {
    let made = client.post("/me/direct/backup/parts", json!({ "size": contents.len() })).await;
    let id = text(&made.ok(201)["id"]);
    assert_eq!(upload_part(client, &id, contents).await, 204);
    id
}

async fn upload_part(client: &Client, id: &str, contents: &[u8]) -> u16 {
    let request = client.raw(reqwest::Method::PUT, &format!("{BACKUP}/parts/{id}/content"));
    request.body(contents.to_vec()).send().await.unwrap().status().as_u16()
}

async fn load_part(client: &Client, id: &str) -> (u16, Vec<u8>) {
    let request = client.raw(reqwest::Method::GET, &format!("{BACKUP}/parts/{id}/content"));
    let reply = request.send().await.unwrap();
    (reply.status().as_u16(), reply.bytes().await.unwrap().to_vec())
}

async fn index(client: &Client, replaces: u64, index: &str, parts: &[&String]) -> Reply {
    let body = json!({ "replaces": replaces, "index": base64(index), "parts": parts });
    client.put(BACKUP, body).await
}

/// A backup with one part, and another part that no index names.
pub async fn back_up(device: &Device) {
    let first = part(&device.client, b"sealed").await;
    index(&device.client, 0, "sealed too", &[&first]).await.ok(200);
    part(&device.client, b"next").await;
}

#[sqlx::test]
async fn a_locked_backup_is_there_for_its_owner_alone(db: PgPool) {
    let Setup { mut server, ann, tess, .. } = setup(db.clone()).await;
    let new = server.sign_in("ann").await;
    let bodies = json!({ "replaces": 0, "index": base64("x"), "parts": [] });
    // Only an approved device may do any of it.
    let id = Uuid::new_v4();
    for reply in [
        new.get(BACKUP).await,
        new.post(&format!("{BACKUP}/parts"), json!({ "size": 5 })).await,
        new.put(BACKUP, bodies).await,
        new.delete(BACKUP).await,
    ] {
        assert_eq!(code(reply, 403), "not_approved");
    }
    assert_eq!(upload_part(&new, &id.to_string(), b"12345").await, 403);
    assert_eq!(load_part(&new, &id.to_string()).await.0, 403);

    Device::first(ann.clone()).await;
    Device::first(tess.clone()).await;
    ann.get(BACKUP).await.ok(404);
    let one = part(&ann, b"part one").await;
    let two = part(&ann, b"part two!").await;
    assert_eq!(index(&ann, 0, "index", &[&one, &two]).await.ok(200), json!({ "version": 1 }));
    let shown = ann.get(BACKUP).await.ok(200);
    assert_eq!((&shown["version"], &shown["index"]), (&json!(1), &base64("index")));
    assert_eq!(shown["size"], 5 + 8 + 9);
    assert_eq!(load_part(&ann, &one).await, (200, b"part one".to_vec()));
    // Doing it twice is fine, and changes nothing.
    assert_eq!(upload_part(&ann, &one, b"something").await, 204);
    assert_eq!(load_part(&ann, &one).await, (200, b"part one".to_vec()));

    // Nobody else gets to it, and it is no file like the others.
    tess.get(BACKUP).await.ok(404);
    assert_eq!(load_part(&tess, &one).await.0, 404);
    assert_eq!(upload_part(&tess, &one, b"part one").await, 404);
    assert_eq!(code(index(&tess, 0, "mine", &[&one]).await, 400), "invalid");
    for client in [&ann, &tess] {
        client.get(&format!("/files/{one}")).await.ok(404);
        client.delete(&format!("/files/{one}")).await.ok(404);
        assert_eq!(client.upload(&one, b"part one".to_vec()).await, 404);
    }
    let (_, channel) = ann.create_server().await;
    ann.post_message(&channel, json!({ "file_ids": [one] })).await.ok(400);

    // Whoever is second has to look first.
    assert_eq!(code(index(&ann, 0, "other", &[&two]).await, 409), "stale");
    let three = part(&ann, b"3").await;
    let waiting = part(&ann, b"for later").await;
    assert_eq!(code(index(&ann, 1, "x", &[&two, &two]).await, 400), "invalid");
    assert_eq!(code(index(&ann, 1, "x", &[&two, &id.to_string()]).await, 400), "invalid");
    assert_eq!(ann.get(BACKUP).await.ok(200), shown);
    assert_eq!(index(&ann, 1, "new", &[&two, &three]).await.ok(200)["version"], 2);
    assert_eq!(load_part(&ann, &one).await.0, 404);
    for part in [&two, &three, &waiting] {
        assert_eq!(load_part(&ann, part).await.0, 200);
    }

    // After a day, only what the index names is still there.
    sqlx::query("UPDATE files SET created_at = now() - interval '2 days'")
        .execute(&db)
        .await
        .unwrap();
    null9_server::events::clean_up_once(&db).await.unwrap();
    assert_eq!(count(&db, "files").await, 2);
    assert_eq!(load_part(&ann, &waiting).await.0, 404);
    server.stop().await;
    let server = TestServer::start(db.clone()).await;
    let ann = ann.on(&server);

    // Turned off, and on again. An app that still holds the old one can't replace the new one.
    part(&ann, b"never used").await;
    ann.delete(BACKUP).await.ok(204);
    ann.get(BACKUP).await.ok(404);
    assert_eq!(count(&db, "files").await, 0);
    assert_eq!(code(index(&ann, 2, "old", &[]).await, 409), "stale");
    assert_eq!(index(&ann, 0, "again", &[]).await.ok(200)["version"], 4);
    ann.delete(BACKUP).await.ok(204);
}

/// The tidying and a new index can want the same part at the same moment.
#[sqlx::test]
async fn no_index_names_a_part_that_is_being_deleted(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    Device::first(ann.clone()).await;
    let gone = part(&ann, b"gone").await;
    let mut tidying = db.begin().await.unwrap();
    sqlx::query("DELETE FROM files").execute(&mut *tidying).await.unwrap();
    let parts = [&gone];
    let (reply, ()) = tokio::join!(index(&ann, 0, "x", &parts), async {
        tokio::time::sleep(Duration::from_millis(500)).await;
        tidying.commit().await.unwrap();
    });
    assert_eq!(code(reply, 400), "invalid");

    let used = part(&ann, b"used").await;
    let old = "UPDATE files SET created_at = now() - interval '2 days'";
    sqlx::query(old).execute(&db).await.unwrap();
    let mut using = db.begin().await.unwrap();
    sqlx::query("UPDATE files SET in_backup = true").execute(&mut *using).await.unwrap();
    // It doesn't wait either.
    null9_server::events::clean_up_once(&db).await.unwrap();
    using.commit().await.unwrap();
    assert_eq!(load_part(&ann, &used).await.0, 200);
}

#[sqlx::test]
async fn a_locked_backup_has_limits_of_its_own(db: PgPool) {
    // 200,000 bytes for each person's files, and 250,000 for everyone's together.
    let server = TestServer::start_with_space(db.clone(), 100_000).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    Device::first(ann.clone()).await;
    let announce =
        async |size: i64| ann.post(&format!("{BACKUP}/parts"), json!({ "size": size })).await;
    announce(0).await.ok(400);
    announce(50_000_001).await.ok(400);
    // It takes nothing from the space for files, but the disk is there for both.
    for _ in 0..2 {
        ann.announce(&channel, "a", 100_000).await;
    }
    let part = part(&ann, &[7; 40_000]).await;
    announce(10_001).await.ok(409);

    let sized = async |bytes: i64, waits: bool| {
        sqlx::query("UPDATE files SET size = $1, in_backup = NOT $2 WHERE in_backup IS NOT NULL")
            .bind(bytes)
            .bind(waits)
            .execute(&db)
            .await
            .unwrap();
    };
    sized(499_999_999, true).await;
    assert_eq!(code(announce(2).await, 409), "full");
    // Those in the index leave room for a whole new backup.
    sized(500_000_000, false).await;
    assert_ne!(code(announce(2).await, 409), "full");
    index(&ann, 0, "x", &[&part]).await.ok(200);
    sized(500_000_001, true).await;
    assert_eq!(code(index(&ann, 1, "x", &[&part]).await, 409), "full");

    let large = "x".repeat(1_000_001);
    assert_eq!(code(index(&ann, 1, &large, &[]).await, 400), "invalid");
    index(&ann, 1, &large[1..], &[]).await.ok(200);
    let mut last = 0;
    for _ in 0..10 {
        last = index(&ann, 0, "x", &[]).await.status;
    }
    assert_eq!(last, 429);
}
