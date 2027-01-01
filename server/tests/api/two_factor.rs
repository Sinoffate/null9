//! The optional second step at sign-in.

use std::{
    thread::sleep,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use null9_server::two_factor;
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;
use totp_rs::{Algorithm, Builder, Secret, Totp};

use crate::common::{Client, PASSWORD, Reply, TestServer, text};

/// What an authenticator app does with the key.
pub struct Authenticator(Totp);

impl Authenticator {
    fn new(key: &Value) -> Self {
        let secret = Secret::try_from_base32(text(key)).unwrap();
        let app = Builder::new().with_algorithm(Algorithm::SHA1).with_secret(secret);
        Self(app.with_digits(6).with_step_duration(30).build().unwrap())
    }

    /// The code from a number of steps ago or ahead.
    pub fn code(&self, steps: i64) -> String {
        let now = || SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs();
        // Not just before the next code, or the server could already be past it.
        while now() % 30 >= 27 {
            sleep(Duration::from_millis(100));
        }
        self.0.generate(now().checked_add_signed(30 * steps).unwrap()).to_string()
    }

    /// One that is not right now, and not soon either.
    fn wrong(&self) -> String {
        let near: Vec<String> = (-3..=3).map(|steps| self.code(steps)).collect();
        (0..).map(|n| format!("{n:06}")).find(|code| !near.contains(code)).unwrap()
    }
}

pub async fn start(person: &Client) -> Authenticator {
    let key = person.post("/me/two-factor", json!({ "password": PASSWORD })).await.ok(200);
    Authenticator::new(&key["key"])
}

/// Returns the authenticator app and the recovery codes. Uses up the code of the step
/// before, so the one for now still works.
pub async fn turn_on(person: &Client) -> (Authenticator, Vec<String>) {
    let app = start(person).await;
    let code = json!({ "code": app.code(-1) });
    let reply = person.post("/me/two-factor/confirm", code).await.ok(200);
    (app, recovery_codes(&reply))
}

fn recovery_codes(reply: &Value) -> Vec<String> {
    reply["recovery_codes"].as_array().unwrap().iter().map(text).collect()
}

async fn sign_in(server: &TestServer, code: Option<&str>) -> Reply {
    let body = json!({ "username": "ann", "password": PASSWORD, "code": code });
    server.anyone().post("/sign-in", body).await
}

fn is_refused(reply: Reply, code: &str) {
    assert_eq!(reply.ok(403)["error"]["code"], code);
}

/// So that a test does not have to wait for the next code.
async fn forget_used_codes(db: &PgPool) {
    sqlx::query("UPDATE two_factor SET last_step = 0").execute(db).await.unwrap();
}

#[sqlx::test]
async fn signing_in_takes_a_code_only_once_it_is_confirmed(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let status = async || ann.get("/me/two-factor").await.ok(200);
    let expected = |is_on: bool, codes: u8| {
        json!({
            "is_available": true, "is_on": is_on, "has_app": is_on, "recovery_codes_left": codes,
            "are_security_keys_available": true, "security_keys": [],
            "are_certificates_available": true, "certificates": [],
        })
    };
    let off = expected(false, 0);
    assert_eq!(status().await, off);
    ann.post("/me/two-factor", json!({ "password": "not the password" })).await.ok(403);
    is_refused(
        ann.post("/me/two-factor/confirm", json!({ "code": "123456" })).await,
        "two_factor_wrong",
    );

    // A key that was not confirmed changes nothing, and starting again replaces it.
    let old = start(&ann).await;
    assert_eq!(status().await, off);
    sign_in(&server, None).await.ok(200);
    let app = start(&ann).await;
    let confirm = |code: String| ann.post("/me/two-factor/confirm", json!({ "code": code }));
    is_refused(confirm(old.code(0)).await, "two_factor_wrong");
    let codes = recovery_codes(&confirm(app.code(-1)).await.ok(200));
    assert_eq!(codes.len(), 8);
    assert!(codes.iter().all(|code| code.len() == 19), "{codes:?}");
    assert_eq!(status().await, expected(true, 8));

    // It cannot be replaced without turning it off.
    is_refused(
        ann.post("/me/two-factor", json!({ "password": PASSWORD })).await,
        "two_factor_needed",
    );
    let again = json!({ "password": PASSWORD, "code": codes[7] });
    ann.post("/me/two-factor", again).await.ok(409);
    confirm(app.code(0)).await.ok(409);

    for nothing in [None, Some(""), Some(" ")] {
        is_refused(sign_in(&server, nothing).await, "two_factor_needed");
    }
    is_refused(sign_in(&server, Some(&app.wrong())).await, "two_factor_wrong");
    let code = app.code(0);
    let spaced = format!(" {} {}", &code[..3], &code[3..]);
    let device = server.signed_in(sign_in(&server, Some(&spaced)).await.ok(200));
    device.get("/me").await.ok(200);
}

#[sqlx::test]
async fn a_wrong_password_does_not_tell_that_it_is_on(db: PgPool) {
    let server = TestServer::start(db).await;
    let (app, _) = turn_on(&server.admin("ann").await).await;
    server.admin("bob").await;
    let mut answers = Vec::new();
    for (username, code) in [("ann", None), ("ann", Some(app.code(0))), ("bob", None)] {
        let body = json!({ "username": username, "password": "not the password", "code": code });
        answers.push(server.anyone().post("/sign-in", body).await.ok(401));
    }
    assert!(answers.iter().all(|answer| *answer == answers[0]), "{answers:?}");
    // That did not use up the code.
    sign_in(&server, Some(&app.code(0))).await.ok(200);
}

#[sqlx::test]
async fn a_code_works_once(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let (app, codes) = turn_on(&server.admin("ann").await).await;
    let count = async |code: &str| {
        let replies = tokio::join!(
            sign_in(&server, Some(code)),
            sign_in(&server, Some(code)),
            sign_in(&server, Some(code))
        );
        [replies.0, replies.1, replies.2].iter().filter(|reply| reply.status == 200).count()
    };
    let code = app.code(0);
    assert_eq!(count(&code).await, 1);
    is_refused(sign_in(&server, Some(&code)).await, "two_factor_wrong");
    // Nor does one from before it.
    is_refused(sign_in(&server, Some(&app.code(-1))).await, "two_factor_wrong");

    assert_eq!(count(&codes[0]).await, 1);
    is_refused(sign_in(&server, Some(&codes[0])).await, "two_factor_wrong");
    let typed = codes[1].replace('-', " ").to_uppercase();
    let ann = server.signed_in(sign_in(&server, Some(&typed)).await.ok(200));
    assert_eq!(ann.get("/me/two-factor").await.ok(200)["recovery_codes_left"], 6);
}

#[sqlx::test]
async fn guessing_is_cut_off_from_every_address_but_not_for_recovery_codes(db: PgPool) {
    let server = TestServer::start(db).await;
    let (app, codes) = turn_on(&server.admin("ann").await).await;
    let from = async |n: usize, code: &str| {
        let body = json!({ "username": "ann", "password": PASSWORD, "code": code });
        let address = format!("198.51.100.{n}");
        server.anyone().send_from(&address, Method::POST, "/sign-in", Some(body)).await
    };
    for n in 0..10 {
        is_refused(from(n, &app.wrong()).await, "two_factor_wrong");
    }
    from(20, &app.code(0)).await.ok(429);
    from(21, &codes[0]).await.ok(200);

    // Recovery codes keep the limit for one address.
    for _ in 0..10 {
        is_refused(from(22, "aaaa-aaaa-aaaa-aaaa").await, "two_factor_wrong");
    }
    from(22, &codes[1]).await.ok(429);
    from(23, &codes[1]).await.ok(200);
}

#[sqlx::test]
async fn right_codes_do_not_count_towards_the_limit(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let (app, _) = turn_on(&server.admin("ann").await).await;
    for _ in 0..15 {
        forget_used_codes(&db).await;
        sign_in(&server, None).await.ok(403);
        sign_in(&server, Some(&app.code(0))).await.ok(200);
    }
}

#[sqlx::test]
async fn changes_take_the_password_and_a_code(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let body = |password: &str, code: &str| json!({ "password": password, "code": code });
    for path in ["/me/two-factor/off", "/me/two-factor/recovery-codes"] {
        ann.post(path, body(PASSWORD, "123456")).await.ok(409);
    }
    let (app, old) = turn_on(&ann).await;

    // A server that starts again has forgotten the tries above.
    drop(server);
    let server = TestServer::start(db.clone()).await;
    let ann = server.signed_in(sign_in(&server, Some(&old[0])).await.ok(200));
    ann.post("/me/two-factor/off", body("not the password", &app.code(0))).await.ok(403);
    is_refused(
        ann.post("/me/two-factor/off", body(PASSWORD, &app.wrong())).await,
        "two_factor_wrong",
    );
    let new = ann.post("/me/two-factor/recovery-codes", body(PASSWORD, &app.code(0))).await;
    let new = recovery_codes(&new.ok(200));
    assert!(new.len() == 8 && new.iter().all(|code| !old.contains(code)));
    is_refused(sign_in(&server, Some(&old[1])).await, "two_factor_wrong");
    sign_in(&server, Some(&new[0])).await.ok(200);

    ann.post("/me/two-factor/off", body(PASSWORD, &new[1])).await.ok(204);
    sign_in(&server, None).await.ok(200);
    let left: i64 = sqlx::query_scalar(
        "SELECT (SELECT count(*) FROM two_factor) + (SELECT count(*) FROM recovery_codes)",
    )
    .fetch_one(&db)
    .await
    .unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn other_devices_are_signed_out_only_when_asked(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let phone = server.sign_in("ann").await;
    let (app, _) = turn_on(&ann).await;
    phone.get("/me").await.ok(200);
    let off = json!({ "password": PASSWORD, "code": app.code(0) });
    ann.post("/me/two-factor/off", off).await.ok(204);

    let app = start(&ann).await;
    let confirm = json!({ "code": app.code(0), "sign_out_others": true });
    ann.post("/me/two-factor/confirm", confirm).await.ok(200);
    ann.get("/me").await.ok(200);
    phone.get("/me").await.ok(401);
}

#[sqlx::test]
async fn the_database_holds_no_key_or_recovery_code(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let (app, codes) = turn_on(&server.admin("ann").await).await;
    let stored: String = sqlx::query_scalar(
        "SELECT (SELECT string_agg(t::text, '') FROM two_factor t)
             || (SELECT string_agg(r::text, '') FROM recovery_codes r)",
    )
    .fetch_one(&db)
    .await
    .unwrap();
    let hex = |bytes: &[u8]| bytes.iter().map(|b| format!("{b:02x}")).collect::<String>();
    assert!(!stored.contains(&hex(app.0.secret().as_bytes())));
    for code in codes {
        let plain = code.replace('-', "");
        assert!(!stored.contains(&plain) && !stored.contains(&hex(plain.as_bytes())));
    }
}

#[sqlx::test]
async fn without_the_servers_key_only_recovery_codes_work(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let (app, codes) = turn_on(&server.admin("ann").await).await;
    drop(server);

    let server = TestServer::start_without_two_factor_key(db.clone()).await;
    sign_in(&server, Some(&app.code(0))).await.ok(503);
    let ann = server.signed_in(sign_in(&server, Some(&codes[0])).await.ok(200));
    let off = json!({ "password": PASSWORD, "code": codes[1] });
    ann.post("/me/two-factor/off", off).await.ok(204);
    assert_eq!(ann.get("/me/two-factor").await.ok(200)["is_available"], false);
    ann.post("/me/two-factor", json!({ "password": PASSWORD })).await.ok(503);
}

#[sqlx::test]
async fn whoever_runs_the_server_can_turn_it_off(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    turn_on(&server.admin("ann").await).await;
    assert!(two_factor::turn_off_for(&db, "nobody").await.is_err());
    assert!(two_factor::turn_off_for(&db, "ann").await.unwrap());
    assert!(!two_factor::turn_off_for(&db, "ann").await.unwrap());
    sign_in(&server, None).await.ok(200);
}

#[sqlx::test]
async fn the_servers_key_can_be_replaced(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let (app, _) = turn_on(&server.admin("ann").await).await;
    let (old, new) = ([8; 32], [9; 32]);
    // The wrong old key changes nothing.
    assert_eq!(two_factor::reseal(&db, new, [7; 32]).await.unwrap(), (0, 0));
    assert_eq!(two_factor::reseal(&db, old, new).await.unwrap(), (1, 0));
    // As when it was cut short and runs again.
    assert_eq!(two_factor::reseal(&db, old, new).await.unwrap(), (0, 0));
    // This server still has the old one.
    sign_in(&server, Some(&app.code(0))).await.ok(503);
    assert_eq!(two_factor::reseal(&db, new, old).await.unwrap(), (1, 0));
    sign_in(&server, Some(&app.code(0))).await.ok(200);
}
