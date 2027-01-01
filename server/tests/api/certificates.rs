//! Certificates on smart cards as the second step at sign-in.

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as BASE64};
use null9_server::two_factor;
use p256::{
    ecdsa::{Signature, SigningKey, signature::Signer},
    pkcs8::EncodePublicKey,
};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, DOMAIN, PASSWORD, Reply, TestServer, text},
    two_factor::turn_on,
    version::Helper,
};

const SIGN_IN: u8 = 1;
const CHANGE: u8 = 2;
const ADD: u8 = 3;
const UPDATE: u8 = 4;
const GIVE_SERVER: u8 = 9;
const DELETE_SERVER: u8 = 10;

/// Does what a card and the app do together.
struct FakeCard(SigningKey);

impl FakeCard {
    fn new(seed: u8) -> Self {
        Self(SigningKey::from_slice(&[seed; 32]).unwrap())
    }

    fn public_key(&self) -> Vec<u8> {
        self.0.verifying_key().to_public_key_der().unwrap().into_vec()
    }

    /// As `docs/server-api.md` describes it. `purpose` and `host` can be made wrong.
    fn sign_for(&self, asked: &Value, purpose: u8, host: &str) -> String {
        let account: Uuid = text(&asked["account_id"]).parse().unwrap();
        let mut message = b"Null9 certificate check v1\0".to_vec();
        message.push(purpose);
        message.extend(u16::try_from(host.len()).unwrap().to_be_bytes());
        message.extend(host.as_bytes());
        message.extend(account.as_bytes());
        message.extend(Sha256::digest(self.public_key()));
        message.extend(BASE64.decode(text(&asked["challenge"])).unwrap());
        let signature: Signature = self.0.sign(&message);
        BASE64.encode(signature.to_bytes())
    }

    /// As a proof. Takes the first of the account's certificates.
    fn sign(&self, asked: &Value, purpose: u8) -> Value {
        proof(asked, self.sign_for(asked, purpose, DOMAIN))
    }

    fn register(&self, asked: &Value, name: &str) -> Value {
        json!({
            "challenge_id": asked["challenge_id"],
            "public_key": BASE64.encode(self.public_key()),
            "signature": self.sign_for(asked, ADD, DOMAIN),
            "name": name,
        })
    }
}

fn proof(asked: &Value, signature: String) -> Value {
    json!({
        "challenge_id": asked["challenge_id"],
        "certificate_id": asked["keys"][0]["id"],
        "signature": signature,
    })
}

const CERTIFICATES: &str = "/me/two-factor/certificates";
const CONFIRM: &str = "/me/two-factor/certificates/confirm";

/// Adds the first certificate of an account, and returns the recovery codes.
async fn add_first(person: &Client, card: &FakeCard) -> Vec<String> {
    let asked = person.post(CERTIFICATES, json!({ "password": PASSWORD })).await.ok(200);
    let reply = person.post(CONFIRM, card.register(&asked, "My card")).await.ok(200);
    reply["recovery_codes"].as_array().unwrap().iter().map(text).collect()
}

/// For an account that has a second step already.
pub async fn add_with_code(person: &Client, name: &str, code: &str) {
    let body = json!({ "password": PASSWORD, "code": code });
    let asked = person.post(CERTIFICATES, body).await.ok(200);
    let reply = person.post(CONFIRM, FakeCard::new(99).register(&asked, name)).await;
    assert_eq!(reply.ok(200)["recovery_codes"], json!([]));
}

async fn sign_in(server: &TestServer, username: &str, certificate: Value) -> Reply {
    let body = json!({ "username": username, "password": PASSWORD, "certificate": certificate });
    server.anyone().post("/sign-in", body).await
}

fn second_step(reply: Reply) -> Value {
    let error = &reply.ok(403)["error"];
    assert_eq!(error["code"], "two_factor_needed", "{error}");
    error["second_step"].clone()
}

/// What the card has to sign to sign in.
async fn ask(server: &TestServer, username: &str) -> Value {
    second_step(sign_in(server, username, Value::Null).await)["certificate"].clone()
}

fn is_refused(reply: Reply) {
    assert_eq!(reply.ok(403)["error"]["code"], "certificate_wrong");
}

#[sqlx::test]
async fn signing_in_takes_the_card(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    ann.post(CERTIFICATES, json!({ "password": "not the password" })).await.ok(403);
    let card = FakeCard::new(1);
    assert_eq!(add_first(&ann, &card).await.len(), 8);
    let status = ann.get("/me/two-factor").await.ok(200);
    assert_eq!((&status["is_on"], &status["has_app"]), (&json!(true), &json!(false)));
    assert_eq!(status["certificates"][0]["name"], "My card");
    assert_eq!(status["certificates"][0]["last_used_at"], Value::Null);

    let step = second_step(sign_in(&server, "ann", Value::Null).await);
    assert_eq!((&step["has_app"], &step["security_key"]), (&json!(false), &Value::Null));
    let asked = &step["certificate"];
    assert_eq!(asked["host"], DOMAIN);
    let hash = BASE64.encode(Sha256::digest(card.public_key()));
    assert_eq!(asked["keys"][0]["public_key_hash"], hash);
    let device = server.signed_in(sign_in(&server, "ann", card.sign(asked, SIGN_IN)).await.ok(200));
    let status = device.get("/me/two-factor").await.ok(200);
    assert!(status["certificates"][0]["last_used_at"].is_string());
    assert_eq!(status["recovery_codes_left"], 8);
}

#[sqlx::test]
async fn a_wrong_password_does_not_tell_that_there_is_a_certificate(db: PgPool) {
    let server = TestServer::start(db).await;
    add_first(&server.admin("ann").await, &FakeCard::new(1)).await;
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
    let (ann, bob) = (server.admin("ann").await, server.admin("bob").await);
    let (card, other) = (FakeCard::new(1), FakeCard::new(2));
    add_first(&ann, &card).await;
    add_first(&bob, &other).await;

    let answer = card.sign(&ask(&server, "ann").await, SIGN_IN);
    let replies = tokio::join!(
        sign_in(&server, "ann", answer.clone()),
        sign_in(&server, "ann", answer.clone()),
    );
    let right = [&replies.0, &replies.1].iter().filter(|reply| reply.status == 200).count();
    assert_eq!(right, 1);
    is_refused(sign_in(&server, "ann", answer).await);

    // A wrong answer uses the challenge up.
    let asked = ask(&server, "ann").await;
    is_refused(sign_in(&server, "ann", proof(&asked, "AAAA".into())).await);
    is_refused(sign_in(&server, "ann", card.sign(&asked, SIGN_IN)).await);

    // The signature is for another challenge.
    let (first, second) = (ask(&server, "ann").await, ask(&server, "ann").await);
    let mut mixed = card.sign(&first, SIGN_IN);
    mixed["challenge_id"] = second["challenge_id"].clone();
    is_refused(sign_in(&server, "ann", mixed).await);

    // Someone else's challenge, someone else's card, and both.
    let (anns, bobs) = (ask(&server, "ann").await, ask(&server, "bob").await);
    is_refused(sign_in(&server, "ann", card.sign(&bobs, SIGN_IN)).await);
    let mut stolen = other.sign(&anns, SIGN_IN);
    stolen["certificate_id"] = bobs["keys"][0]["id"].clone();
    is_refused(sign_in(&server, "ann", stolen).await);
    is_refused(sign_in(&server, "ann", other.sign(&ask(&server, "ann").await, SIGN_IN)).await);
    sign_in(&server, "bob", other.sign(&bobs, SIGN_IN)).await.ok(200);
}

#[sqlx::test]
async fn a_signature_is_only_for_this_server_and_one_purpose(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let card = FakeCard::new(1);

    let start = async || ann.post(CERTIFICATES, json!({ "password": PASSWORD })).await.ok(200);
    for (purpose, host) in [(SIGN_IN, DOMAIN), (ADD, "other.example.org")] {
        let asked = start().await;
        let mut answer = card.register(&asked, "My card");
        answer["signature"] = json!(card.sign_for(&asked, purpose, host));
        is_refused(ann.post(CONFIRM, answer).await);
    }
    // The signature of one card does not add another.
    let asked = start().await;
    let mut answer = card.register(&asked, "My card");
    answer["public_key"] = json!(BASE64.encode(FakeCard::new(2).public_key()));
    is_refused(ann.post(CONFIRM, answer).await);

    add_first(&ann, &card).await;
    for (purpose, host) in [(CHANGE, DOMAIN), (ADD, DOMAIN), (SIGN_IN, "other.example.org")] {
        let asked = ask(&server, "ann").await;
        let answer = proof(&asked, card.sign_for(&asked, purpose, host));
        is_refused(sign_in(&server, "ann", answer).await);
    }
}

#[sqlx::test]
async fn a_challenge_is_only_for_one_purpose(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let card = FakeCard::new(1);
    add_first(&ann, &card).await;
    // The challenge for signing in is not good for a change, nor the other way round, even
    // when the card signs for the right purpose.
    let off = async |answer: Value| {
        let body = json!({ "password": PASSWORD, "certificate": answer });
        ann.post("/me/two-factor/off", body).await
    };
    is_refused(off(card.sign(&ask(&server, "ann").await, CHANGE)).await);
    let asked = second_step(off(Value::Null).await)["certificate"].clone();
    is_refused(sign_in(&server, "ann", card.sign(&asked, SIGN_IN)).await);
    is_refused(off(card.sign(&asked, SIGN_IN)).await);
    let asked = second_step(off(Value::Null).await)["certificate"].clone();
    off(card.sign(&asked, CHANGE)).await.ok(204);
}

#[sqlx::test]
async fn an_answer_for_an_update_changes_nothing_else(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let helper = Helper::start(&server);
    let card = FakeCard::new(1);
    add_first(&ann, &card).await;
    let (update, codes) = ("/version/update", "/me/two-factor/recovery-codes");
    let ask = async |path| {
        let reply = ann.post(path, json!({ "password": PASSWORD })).await;
        second_step(reply)["certificate"].take()
    };
    let answer = async |path, answer: Value| {
        ann.post(path, json!({ "password": PASSWORD, "certificate": answer })).await
    };
    // The first two are challenges for the other one. In the last one, only what the card
    // signed is.
    for (asked_for, signed, used_for) in
        [(update, CHANGE, codes), (codes, UPDATE, update), (update, CHANGE, update)]
    {
        let proof = card.sign(&ask(asked_for).await, signed);
        is_refused(answer(used_for, proof).await);
    }
    assert!(!helper.was_asked());
    answer(update, card.sign(&ask(update).await, UPDATE)).await.ok(204);
    assert!(helper.was_asked());
}

#[sqlx::test]
async fn an_answer_for_giving_a_server_away_is_for_that_server_and_sign_in(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let phone = server.sign_in("ann").await;
    let (one, _) = ann.create_server().await;
    let (other, _) = ann.create_server().await;
    let bob = server.join(&ann, &one, "bob").await;
    let invite = json!({ "code": ann.invite(&other).await });
    bob.post("/invites/accept", invite).await.ok(200);
    let card = FakeCard::new(1);
    add_first(&ann, &card).await;

    let give = async |from: &Client, id: &str, answer: Value| {
        let body = json!({ "user_id": bob.id, "password": PASSWORD, "certificate": answer });
        from.put(&format!("/servers/{id}/owner"), body).await
    };
    let ask = async |from: &Client, id: &str| {
        second_step(give(from, id, Value::Null).await)["certificate"].take()
    };
    let codes = "/me/two-factor/recovery-codes";
    let with = |answer: Value| json!({ "password": PASSWORD, "certificate": answer });

    is_refused(give(&ann, &other, card.sign(&ask(&ann, &one).await, GIVE_SERVER)).await);
    is_refused(give(&ann, &one, card.sign(&ask(&phone, &one).await, GIVE_SERVER)).await);
    // A challenge from another step, and one from here for another step.
    let asked = second_step(ann.post(codes, with(Value::Null)).await)["certificate"].take();
    is_refused(give(&ann, &one, card.sign(&asked, GIVE_SERVER)).await);
    for id in [&one, &other] {
        let details = ann.get(&format!("/servers/{id}")).await.ok(200);
        assert_eq!(details["owner_id"], json!(ann.id));
    }
    // A server that starts again has forgotten the tries above.
    drop(server);
    let server = TestServer::start(db).await;
    let (ann, phone) = (ann.on(&server), phone.on(&server));
    let asked = ask(&phone, &one).await;
    is_refused(phone.post(codes, with(card.sign(&asked, CHANGE))).await);

    give(&ann, &one, card.sign(&ask(&ann, &one).await, GIVE_SERVER)).await.ok(204);
}

#[sqlx::test]
async fn an_answer_for_deleting_a_server_is_for_that_server_and_step(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (one, _) = ann.create_server().await;
    let (other, _) = ann.create_server().await;
    let bob = server.join(&ann, &one, "bob").await;
    let card = FakeCard::new(1);
    add_first(&ann, &card).await;

    let delete = async |id: &str, answer: Value| {
        let body = json!({ "password": PASSWORD, "certificate": answer });
        ann.post(&format!("/servers/{id}/delete"), body).await
    };
    let give = async |answer: Value| {
        let body = json!({ "user_id": bob.id, "password": PASSWORD, "certificate": answer });
        ann.put(&format!("/servers/{one}/owner"), body).await
    };
    let ask = async |id: &str| second_step(delete(id, Value::Null).await)["certificate"].take();

    is_refused(delete(&other, card.sign(&ask(&one).await, DELETE_SERVER)).await);
    let asked = second_step(give(Value::Null).await)["certificate"].take();
    is_refused(delete(&one, card.sign(&asked, DELETE_SERVER)).await);
    is_refused(give(card.sign(&ask(&one).await, GIVE_SERVER)).await);
    for id in [&one, &other] {
        let details = ann.get(&format!("/servers/{id}")).await.ok(200);
        assert_eq!(details["owner_id"], json!(ann.id));
    }
    delete(&one, card.sign(&ask(&one).await, DELETE_SERVER)).await.ok(204);
    ann.get(&format!("/servers/{other}")).await.ok(200);
}

#[sqlx::test]
async fn a_second_step_is_needed_to_add_another(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (first, second) = (FakeCard::new(1), FakeCard::new(2));
    // Started with only the password, when that was enough.
    let early = ann.post(CERTIFICATES, json!({ "password": PASSWORD })).await.ok(200);
    add_first(&ann, &first).await;
    ann.post(CONFIRM, second.register(&early, "Early")).await.ok(409);

    let start = async || {
        let step = second_step(ann.post(CERTIFICATES, json!({ "password": PASSWORD })).await);
        let answer = first.sign(&step["certificate"], CHANGE);
        let body = json!({ "password": PASSWORD, "certificate": answer });
        ann.post(CERTIFICATES, body).await.ok(200)
    };
    ann.post(CONFIRM, first.register(&start().await, "Same")).await.ok(409);
    let reply = ann.post(CONFIRM, second.register(&start().await, "Second")).await.ok(200);
    assert_eq!(reply["recovery_codes"], json!([]));
    let status = ann.get("/me/two-factor").await.ok(200);
    assert_eq!(status["certificates"].as_array().unwrap().len(), 2);

    // Two accounts can have the same card.
    add_first(&server.admin("bob").await, &first).await;
}

#[sqlx::test]
async fn an_answer_from_another_session_does_not_add_a_certificate(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let phone = server.sign_in("ann").await;
    let asked = ann.post(CERTIFICATES, json!({ "password": PASSWORD })).await.ok(200);
    let card = FakeCard::new(1);
    phone.post(CONFIRM, card.register(&asked, "My card")).await.ok(409);
    ann.post(CONFIRM, card.register(&asked, " ")).await.ok(400);
    let mut confirm = card.register(&asked, "My card");
    confirm["public_key"] = json!("AAAA");
    ann.post(CONFIRM, confirm).await.ok(400);
    let mut confirm = card.register(&asked, "My card");
    confirm["sign_out_others"] = json!(true);
    ann.post(CONFIRM, confirm.clone()).await.ok(200);
    ann.post(CONFIRM, confirm).await.ok(409);
    phone.get("/me").await.ok(401);
}

#[sqlx::test]
async fn it_stays_on_until_the_last_kind_is_gone(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (_, codes) = turn_on(&ann).await;
    add_with_code(&ann, "My card", &codes[0]).await;
    let status = async || ann.get("/me/two-factor").await.ok(200);
    let now = status().await;
    let card = format!("{CERTIFICATES}/{}/remove", text(&now["certificates"][0]["id"]));
    let step = second_step(sign_in(&server, "ann", Value::Null).await);
    assert!(step["has_app"] == true && step["certificate"].is_object());

    let with = |code: &str| json!({ "password": PASSWORD, "code": code });
    ann.post("/me/two-factor/app/remove", with(&codes[1])).await.ok(204);
    let now = status().await;
    assert_eq!((&now["is_on"], &now["recovery_codes_left"]), (&json!(true), &json!(6)));

    let bob = server.admin("bob").await;
    bob.post(&card, json!({ "password": PASSWORD })).await.ok(404);
    second_step(ann.post(&card, json!({ "password": PASSWORD })).await);
    ann.post(&card, with(&codes[2])).await.ok(204);
    let now = status().await;
    assert_eq!((&now["is_on"], &now["recovery_codes_left"]), (&json!(false), &json!(0)));
    sign_in(&server, "ann", Value::Null).await.ok(200);

    // Whoever runs the server can remove them too.
    add_first(&bob, &FakeCard::new(1)).await;
    assert!(two_factor::turn_off_for(&db, "bob").await.unwrap());
    sign_in(&server, "bob", Value::Null).await.ok(200);
}
