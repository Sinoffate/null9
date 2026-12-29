//! Security keys as the second step at sign-in.

use null9_server::two_factor;
use p256::ecdsa::{Signature, SigningKey, signature::Signer};
use reqwest::Method;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use sqlx::PgPool;

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as BASE64};

use crate::{
    common::{Client, DOMAIN, PASSWORD, Reply, TestServer, text},
    two_factor::{start as start_app, turn_on},
    version::Helper,
};

/// Does what a security key and the app do together. Each field can be made wrong.
struct FakeKey {
    secret: SigningKey,
    id: [u8; 32],
    counter: u32,
    domain: String,
    is_touched: bool,
}

impl FakeKey {
    fn new(seed: u8) -> Self {
        Self {
            secret: SigningKey::from_slice(&[seed; 32]).unwrap(),
            id: [seed; 32],
            counter: 1,
            domain: DOMAIN.into(),
            is_touched: true,
        }
    }

    fn about(&self, has_key: bool) -> Vec<u8> {
        let mut about = Sha256::digest(&self.domain).to_vec();
        about.push(u8::from(self.is_touched) | if has_key { 0x40 } else { 0 });
        about.extend(self.counter.to_be_bytes());
        about
    }

    fn client_data(&self, kind: &str, asked: &Value) -> Vec<u8> {
        let challenge = &asked["publicKey"]["challenge"];
        let origin = format!("https://{}", self.domain);
        json!({ "type": kind, "challenge": challenge, "origin": origin }).to_string().into()
    }

    /// The answer to a request to add it, as `none` attestation in CBOR.
    fn register(&self, asked: &Value) -> Value {
        let mut about = self.about(true);
        about.extend([0; 16]);
        about.extend([0, 32]);
        about.extend(self.id);
        let point = self.secret.verifying_key().to_sec1_point(false);
        about.extend([0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20]);
        about.extend(&point.as_bytes()[1..33]);
        about.extend([0x22, 0x58, 0x20]);
        about.extend(&point.as_bytes()[33..]);
        let mut object = b"\xa3\x63fmt\x64none\x67attStmt\xa0\x68authData\x58".to_vec();
        object.push(about.len().try_into().unwrap());
        object.extend(about);
        json!({
            "challenge_id": asked["challenge_id"],
            "credential": {
                "id": BASE64.encode(self.id),
                "rawId": BASE64.encode(self.id),
                "type": "public-key",
                "response": {
                    "attestationObject": BASE64.encode(object),
                    "clientDataJSON": BASE64.encode(self.client_data("webauthn.create", asked)),
                },
            },
        })
    }

    fn sign(&mut self, asked: &Value) -> Value {
        self.counter += 1;
        self.sign_without_counting(asked)
    }

    fn sign_without_counting(&self, asked: &Value) -> Value {
        let about = self.about(false);
        let client_data = self.client_data("webauthn.get", asked);
        let signed = [about.as_slice(), &Sha256::digest(&client_data)].concat();
        let signature: Signature = self.secret.sign(&signed);
        json!({
            "challenge_id": asked["challenge_id"],
            "credential": {
                "id": BASE64.encode(self.id),
                "rawId": BASE64.encode(self.id),
                "type": "public-key",
                "response": {
                    "authenticatorData": BASE64.encode(about),
                    "clientDataJSON": BASE64.encode(client_data),
                    "signature": BASE64.encode(signature.to_der()),
                    "userHandle": null,
                },
            },
        })
    }
}

const KEYS: &str = "/me/two-factor/security-keys";
const CONFIRM: &str = "/me/two-factor/security-keys/confirm";

fn named(name: &str, mut answer: Value) -> Value {
    answer["name"] = json!(name);
    answer
}

/// Adds the first key of an account, and returns the recovery codes.
async fn add_first(person: &Client, key: &FakeKey) -> Vec<String> {
    let asked = person.post(KEYS, json!({ "password": PASSWORD })).await.ok(200);
    let reply = person.post(CONFIRM, named("Mine", key.register(&asked))).await.ok(200);
    reply["recovery_codes"].as_array().unwrap().iter().map(text).collect()
}

/// For an account that has a second step already.
pub async fn add_with_code(person: &Client, name: &str, code: &str) {
    let asked = person.post(KEYS, json!({ "password": PASSWORD, "code": code })).await.ok(200);
    let reply = person.post(CONFIRM, named(name, FakeKey::new(99).register(&asked))).await;
    assert_eq!(reply.ok(200)["recovery_codes"], json!([]));
}

async fn sign_in(server: &TestServer, username: &str, security_key: Value) -> Reply {
    let body = json!({ "username": username, "password": PASSWORD, "security_key": security_key });
    server.anyone().post("/sign-in", body).await
}

fn second_step(reply: Reply) -> Value {
    let error = &reply.ok(403)["error"];
    assert_eq!(error["code"], "two_factor_needed", "{error}");
    error["second_step"].clone()
}

/// What the key has to sign to sign in.
async fn ask(server: &TestServer, username: &str) -> Value {
    second_step(sign_in(server, username, Value::Null).await)["security_key"].clone()
}

fn is_refused(reply: Reply) {
    assert_eq!(reply.ok(403)["error"]["code"], "security_key_wrong");
}

#[sqlx::test]
async fn signing_in_takes_the_key(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    ann.post(KEYS, json!({ "password": "not the password" })).await.ok(403);
    let mut key = FakeKey::new(1);
    assert_eq!(add_first(&ann, &key).await.len(), 8);
    let status = ann.get("/me/two-factor").await.ok(200);
    assert_eq!((&status["is_on"], &status["has_app"]), (&json!(true), &json!(false)));
    assert_eq!(status["security_keys"][0]["name"], "Mine");
    assert_eq!(status["security_keys"][0]["last_used_at"], Value::Null);

    let step = second_step(sign_in(&server, "ann", Value::Null).await);
    assert_eq!(step["has_app"], false);
    let asked = &step["security_key"];
    assert_eq!(asked["publicKey"]["rpId"], DOMAIN);
    let device = server.signed_in(sign_in(&server, "ann", key.sign(asked)).await.ok(200));
    let status = device.get("/me/two-factor").await.ok(200);
    assert!(status["security_keys"][0]["last_used_at"].is_string());
    assert_eq!(status["recovery_codes_left"], 8);
}

#[sqlx::test]
async fn a_wrong_password_does_not_tell_that_there_is_a_key(db: PgPool) {
    let server = TestServer::start(db).await;
    add_first(&server.admin("ann").await, &FakeKey::new(1)).await;
    server.admin("bob").await;
    let mut answers = Vec::new();
    for username in ["ann", "bob"] {
        let body = json!({ "username": username, "password": "not the password" });
        answers.push(server.anyone().post("/sign-in", body).await.ok(401));
    }
    assert_eq!(answers[0], answers[1]);
}

#[sqlx::test]
async fn an_answer_counts_once_and_only_for_its_own_challenge(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let bob = server.admin("bob").await;
    let (mut key, mut other) = (FakeKey::new(1), FakeKey::new(2));
    add_first(&ann, &key).await;
    add_first(&bob, &other).await;

    let answer = key.sign(&ask(&server, "ann").await);
    let replies = tokio::join!(
        sign_in(&server, "ann", answer.clone()),
        sign_in(&server, "ann", answer.clone()),
    );
    let right = [&replies.0, &replies.1].iter().filter(|reply| reply.status == 200).count();
    assert_eq!(right, 1);
    is_refused(sign_in(&server, "ann", answer).await);

    // The signature is for another challenge.
    let (first, second) = (ask(&server, "ann").await, ask(&server, "ann").await);
    let mut mixed = key.sign(&first);
    mixed["challenge_id"] = second["challenge_id"].clone();
    is_refused(sign_in(&server, "ann", mixed).await);
    // Someone else's challenge, and someone else's key.
    let asked = ask(&server, "bob").await;
    is_refused(sign_in(&server, "ann", key.sign(&asked)).await);
    sign_in(&server, "bob", other.sign(&asked)).await.ok(200);
    is_refused(sign_in(&server, "ann", other.sign(&ask(&server, "ann").await)).await);

    // One for signing in is not good for a change, nor the other way round.
    let off = async |answer: Value| {
        let body = json!({ "password": PASSWORD, "security_key": answer });
        ann.post("/me/two-factor/off", body).await
    };
    is_refused(off(key.sign(&ask(&server, "ann").await)).await);
    let asked = second_step(off(Value::Null).await)["security_key"].clone();
    is_refused(sign_in(&server, "ann", key.sign(&asked)).await);
    off(key.sign(&asked)).await.ok(204);
}

#[sqlx::test]
async fn a_key_has_to_be_touched_and_used_for_this_domain(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let start = || ann.post(KEYS, json!({ "password": PASSWORD }));
    let other_domain = |mut key: FakeKey| {
        key.domain = "other.example.org".into();
        key
    };
    let untouched = |mut key: FakeKey| {
        key.is_touched = false;
        key
    };
    for wrong in [other_domain(FakeKey::new(1)), untouched(FakeKey::new(1))] {
        let asked = start().await.ok(200);
        is_refused(ann.post(CONFIRM, named("Mine", wrong.register(&asked))).await);
    }
    add_first(&ann, &FakeKey::new(1)).await;
    for mut wrong in [other_domain(FakeKey::new(1)), untouched(FakeKey::new(1))] {
        is_refused(sign_in(&server, "ann", wrong.sign(&ask(&server, "ann").await)).await);
    }
    // Even when the app claims the right address, the hash that the key signed counts.
    let mut key = other_domain(FakeKey::new(1));
    let asked = ask(&server, "ann").await;
    let mut answer = key.sign(&asked);
    let right = FakeKey::new(1).client_data("webauthn.get", &asked);
    answer["credential"]["response"]["clientDataJSON"] = json!(BASE64.encode(right));
    is_refused(sign_in(&server, "ann", answer).await);
}

#[sqlx::test]
async fn a_counter_that_goes_back_is_refused(db: PgPool) {
    let server = TestServer::start(db).await;
    let (ann, bob) = (server.admin("ann").await, server.admin("bob").await);
    let mut key = FakeKey::new(1);
    add_first(&ann, &key).await;
    // Asked before the key is used elsewhere, and answered after.
    let early = key.sign(&ask(&server, "ann").await);
    sign_in(&server, "ann", key.sign(&ask(&server, "ann").await)).await.ok(200);
    is_refused(sign_in(&server, "ann", early).await);
    let again = key.sign_without_counting(&ask(&server, "ann").await);
    is_refused(sign_in(&server, "ann", again).await);
    sign_in(&server, "ann", key.sign(&ask(&server, "ann").await)).await.ok(200);

    // Some keys never count.
    let mut silent = FakeKey::new(2);
    silent.counter = 0;
    add_first(&bob, &silent).await;
    for _ in 0..2 {
        let answer = silent.sign_without_counting(&ask(&server, "bob").await);
        sign_in(&server, "bob", answer).await.ok(200);
    }
}

#[sqlx::test]
async fn a_second_step_is_needed_to_add_another(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let mut first = FakeKey::new(1);
    // Both started with only the password, when that was enough.
    let early = ann.post(KEYS, json!({ "password": PASSWORD })).await.ok(200);
    let early_app = start_app(&ann).await;
    add_first(&ann, &first).await;
    ann.post(CONFIRM, named("Early", FakeKey::new(2).register(&early))).await.ok(409);
    let code = json!({ "code": early_app.code(0) });
    ann.post("/me/two-factor/confirm", code).await.ok(403);

    for path in [KEYS, "/me/two-factor"] {
        let step = second_step(ann.post(path, json!({ "password": PASSWORD })).await);
        let answer = first.sign(&step["security_key"]);
        let body = json!({ "password": PASSWORD, "security_key": answer });
        let reply = ann.post(path, body).await.ok(200);
        if path == KEYS {
            let excluded = &reply["publicKey"]["excludeCredentials"][0]["id"];
            assert_eq!(excluded, &json!(BASE64.encode(first.id)));
            let same = named("Same", first.register(&reply));
            assert!(ann.post(CONFIRM, same).await.status >= 400);
        }
    }
    assert_eq!(
        ann.get("/me/two-factor").await.ok(200)["security_keys"].as_array().unwrap().len(),
        1
    );
}

#[sqlx::test]
async fn an_answer_from_another_session_does_not_add_a_key(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let phone = server.sign_in("ann").await;
    let asked = ann.post(KEYS, json!({ "password": PASSWORD })).await.ok(200);
    let answer = named("Mine", FakeKey::new(1).register(&asked));
    phone.post(CONFIRM, answer.clone()).await.ok(409);
    ann.post(CONFIRM, named(" ", answer.clone())).await.ok(400);
    let mut confirm = answer;
    confirm["sign_out_others"] = json!(true);
    ann.post(CONFIRM, confirm.clone()).await.ok(200);
    ann.post(CONFIRM, confirm).await.ok(409);
    phone.get("/me").await.ok(401);
}

#[sqlx::test]
async fn it_stays_on_until_the_last_kind_is_gone(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, codes) = turn_on(&ann).await;
    add_with_code(&ann, "Blue key", &codes[0]).await;
    let status = async || ann.get("/me/two-factor").await.ok(200);
    let id = text(&status().await["security_keys"][0]["id"]);
    let step = second_step(sign_in(&server, "ann", Value::Null).await);
    assert!(step["has_app"] == true && step["security_key"].is_object());

    let with = |code: &str| json!({ "password": PASSWORD, "code": code });
    ann.post("/me/two-factor/app/remove", with(&codes[1])).await.ok(204);
    ann.post("/me/two-factor/app/remove", with(&codes[2])).await.ok(409);
    let now = status().await;
    // A refused change does not use a code up.
    assert_eq!((&now["is_on"], &now["recovery_codes_left"]), (&json!(true), &json!(6)));

    let bob = server.admin("bob").await;
    bob.post(&format!("{KEYS}/{id}/remove"), json!({ "password": PASSWORD })).await.ok(404);
    let remove = format!("{KEYS}/{id}/remove");
    second_step(ann.post(&remove, json!({ "password": PASSWORD })).await);
    ann.post(&remove, with(&codes[2])).await.ok(204);
    let now = status().await;
    assert_eq!((&now["is_on"], &now["recovery_codes_left"]), (&json!(false), &json!(0)));
    sign_in(&server, "ann", Value::Null).await.ok(200);
}

#[sqlx::test]
async fn wrong_answers_do_not_use_up_the_tries_for_codes(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (app, codes) = turn_on(&ann).await;
    add_with_code(&ann, "Blue key", &codes[0]).await;
    for n in 0..12 {
        let asked = ask(&server, "ann").await;
        let body = json!({
            "username": "ann", "password": PASSWORD, "security_key": FakeKey::new(3).sign(&asked),
        });
        let address = format!("198.51.100.{n}");
        let reply = server.anyone().send_from(&address, Method::POST, "/sign-in", Some(body)).await;
        is_refused(reply);
    }
    let body = json!({ "username": "ann", "password": PASSWORD, "code": app.code(0) });
    server.anyone().post("/sign-in", body).await.ok(200);
}

#[sqlx::test]
async fn whoever_runs_the_server_can_remove_them(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    add_first(&server.admin("ann").await, &FakeKey::new(1)).await;
    assert!(two_factor::turn_off_for(&db, "ann").await.unwrap());
    sign_in(&server, "ann", Value::Null).await.ok(200);
}

#[sqlx::test]
async fn an_answer_for_an_update_changes_nothing_else(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let helper = Helper::start(&server);
    let mut key = FakeKey::new(1);
    add_first(&ann, &key).await;
    let (update, codes) = ("/version/update", "/me/two-factor/recovery-codes");
    let only_password = || json!({ "password": PASSWORD });
    for (asked_for, used_for) in [(update, codes), (codes, update)] {
        let asked = second_step(ann.post(asked_for, only_password()).await)["security_key"].take();
        let body = json!({ "password": PASSWORD, "security_key": key.sign(&asked) });
        is_refused(ann.post(used_for, body).await);
    }
    assert!(!helper.was_asked());
    let asked = second_step(ann.post(update, only_password()).await)["security_key"].take();
    let body = json!({ "password": PASSWORD, "security_key": key.sign(&asked) });
    ann.post(update, body).await.ok(204);
    assert!(helper.was_asked());
}
