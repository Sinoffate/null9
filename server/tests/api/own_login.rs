//! Signing in with the login service of the host. The numbers are those of the list in
//! `docs/own-login.md`.

use std::time::Duration;

use base64::{Engine, prelude::BASE64_URL_SAFE_NO_PAD};
use null9_server::own_login::{
    test_run::{self, Pace},
    ties,
};
use reqwest::Method;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use sqlx::PgPool;

use crate::{
    common::{Client, PASSWORD, Reply, TestServer, text},
    login_service::{Does, LoginService, Wrong, now, subject},
    two_factor,
};

const DEVICE: &str = "Ann's laptop";

struct Scene {
    server: TestServer,
    login: LoginService,
    /// Hosts, and is not tied.
    host: Client,
    id: String,
}

/// What an app keeps about a sign-in that it started.
#[derive(Clone)]
struct Attempt {
    id: String,
    secret: String,
    url: String,
}

/// What one browser has.
struct Page {
    cookie: String,
    value: String,
    html: String,
}

fn form(request: reqwest::RequestBuilder, name: &str, value: &str) -> reqwest::RequestBuilder {
    // Nothing that a test sends needs escaping.
    let kind = "application/x-www-form-urlencoded";
    request.header("content-type", kind).body(format!("{name}={value}"))
}

/// An address that nobody else has.
fn address() -> String {
    format!("2001:db8:{:x}::1", rand::random::<u32>() & 0xffff)
}

fn hash(secret: &str) -> String {
    BASE64_URL_SAFE_NO_PAD.encode(Sha256::digest(secret))
}

impl Attempt {
    fn with(&self, ticket: Option<&str>, mut more: Value) -> Value {
        more["attempt"] = json!(self.id);
        more["secret"] = json!(self.secret);
        more["ticket"] = json!(ticket);
        more
    }
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        Self::start_as(db, false).await
    }

    async fn start_as(db: PgPool, is_open: bool) -> Self {
        let login = LoginService::start().await;
        login.turn_on(&db).await;
        let server = TestServer::start_with_login(db, login.settings(is_open)).await;
        let host = server.admin("host").await;
        let (id, _) = host.create_server().await;
        Self { server, login, host, id }
    }

    async fn begin(&self, who: &Client, path: &str, mut body: Value) -> Reply {
        body["back"] = json!({ "port": 40_000 });
        body["device_name"] = json!(DEVICE);
        who.post(path, body).await
    }

    async fn start_attempt(&self, who: &Client, aim: Option<&str>, more: Value) -> Attempt {
        let secret = uuid::Uuid::new_v4().to_string();
        let mut body = more;
        body["secret_hash"] = json!(hash(&secret));
        // Some are for one server, as in "give_server:<its id>".
        body["aim"] = match aim.and_then(|aim| aim.split_once(':')) {
            Some((kind, id)) => json!({ kind: id }),
            None => json!(aim),
        };
        let path = if aim.is_some() { "/me/own-login/attempts" } else { "/own-login/attempts" };
        // Other people start from other addresses.
        body["back"] = json!({ "port": 40_000 });
        body["device_name"] = json!(DEVICE);
        let from = address();
        let started = who.send_from(&from, Method::POST, path, Some(body)).await.ok(200);
        Attempt { id: text(&started["attempt"]), url: text(&started["url"]), secret }
    }

    fn browser(&self, method: Method, path: &str) -> reqwest::RequestBuilder {
        let policy = reqwest::redirect::Policy::none();
        let client = reqwest::Client::builder().no_proxy().redirect(policy).build().unwrap();
        client.request(method, format!("http://{}/api/v1{path}", self.server.address))
    }

    /// The browser comes back from the login service.
    async fn come_back(&self, path: &str) -> Option<Page> {
        let reply = self.browser(Method::GET, path).send().await.unwrap();
        let headers = reply.headers().clone();
        assert_eq!(headers["cache-control"], "no-store");
        assert_eq!(headers["referrer-policy"], "no-referrer");
        let rules = headers["content-security-policy"].to_str().unwrap();
        assert!(rules.contains("default-src 'none'") && rules.contains("frame-ancestors 'none'"));
        let status = reply.status();
        let html = reply.text().await.unwrap();
        if status != 200 {
            assert!(html.contains("This page doesn&#39;t work any more"), "{html}");
            return None;
        }
        let cookie = headers["set-cookie"].to_str().unwrap();
        for part in ["Secure", "HttpOnly", "SameSite=Strict", "Path=/;"] {
            assert!(cookie.contains(part), "{cookie}");
        }
        let cookie = cookie.split(';').next().unwrap().to_owned();
        let value = html.split("name=\"value\" value=\"").nth(1).unwrap();
        let value = value.split('"').next().unwrap().to_owned();
        Some(Page { cookie, value, html })
    }

    /// Someone presses the button. Returns the ticket that the browser takes to the app.
    async fn press(&self, page: &Page) -> Option<String> {
        let request = self.browser(Method::POST, "/own-login/press");
        let request = request.header("cookie", format!("other=1; {}", page.cookie));
        let reply = form(request, "value", &page.value).send().await.unwrap();
        assert_eq!(reply.headers()["cache-control"], "no-store");
        assert_eq!(reply.headers()["referrer-policy"], "no-referrer");
        if reply.status() != 303 {
            assert!(reply.text().await.unwrap().contains("This page doesn&#39;t work any more"));
            return None;
        }
        let way_on = reply.headers()["location"].to_str().unwrap();
        Some(way_on.strip_prefix("http://127.0.0.1:40000/?ticket=").unwrap().to_owned())
    }

    /// All that happens in the browser.
    async fn ticket(&self, attempt: &Attempt, person: &str) -> Option<String> {
        let back = self.login.sign_in(&attempt.url, person);
        self.press(&self.come_back(&back).await?).await
    }

    async fn finish(&self, who: &Client, body: Value) -> Reply {
        who.post("/own-login/sign-in", body).await
    }

    async fn sign_in_with(&self, person: &str, more: Value) -> Reply {
        let nobody = self.server.anyone();
        let attempt = self.start_attempt(&nobody, None, json!({})).await;
        let ticket = self.ticket(&attempt, person).await.unwrap();
        self.finish(&nobody, attempt.with(Some(&ticket), more)).await
    }

    async fn sign_in(&self, person: &str) -> Client {
        self.server.signed_in(self.sign_in_with(person, json!({})).await.ok(200))
    }

    async fn tie_with(&self, who: &Client, person: &str, more: Value) -> Reply {
        let attempt = self.start_attempt(who, Some("tie"), json!({})).await;
        let ticket = self.ticket(&attempt, person).await.unwrap();
        who.post("/me/own-login/tie", attempt.with(Some(&ticket), more)).await
    }

    async fn tie(&self, who: &Client, person: &str) -> Client {
        let tied = self.tie_with(who, person, json!({ "password": PASSWORD })).await.ok(200);
        Client { token: Some(text(&tied["token"])), ..who.clone() }
    }

    /// A member whose account is tied to a login of the same name.
    async fn tied(&self, name: &str) -> Client {
        let person = self.server.join(&self.host, &self.id, name).await;
        self.tie(&person, name).await
    }

    /// What a request holds after a fresh sign-in for this step.
    async fn fresh(&self, who: &Client, aim: &str, person: &str) -> Value {
        let attempt = self.start_attempt(who, Some(aim), json!({})).await;
        let ticket = self.ticket(&attempt, person).await.unwrap();
        json!({ "fresh_sign_in": attempt.with(Some(&ticket), json!({})) })
    }

    async fn sql(&self, query: &'static str, who: &Client) {
        let id: uuid::Uuid = who.id.parse().unwrap();
        sqlx::query(query).bind(id).execute(&self.server.db).await.unwrap();
    }

    /// As if the last yes of the login service was so many hours ago.
    async fn unconfirmed_for(&self, who: &Client, hours: f64) {
        let id: uuid::Uuid = who.id.parse().unwrap();
        let query = "UPDATE login_renewals SET confirmed_at = now() - make_interval(mins => $2)
             WHERE session_id IN (SELECT id FROM sessions WHERE user_id = $1)";
        let minutes = (hours * 60.0) as i32;
        sqlx::query(query).bind(id).bind(minutes).execute(&self.server.db).await.unwrap();
    }

    async fn renew_now(&self, who: &Client) {
        const NOW: &str = "UPDATE login_renewals SET next_at = now() WHERE session_id IN
                 (SELECT id FROM sessions WHERE user_id = $1)";
        self.sql(NOW, who).await;
    }
}

/// Waits until a device gets this answer.
async fn until(who: &Client, status: u16, code: Option<&str>) {
    let mut last = Value::Null;
    for _ in 0..200 {
        let reply = who.get("/me").await;
        last = json!([reply.status, reply.body["error"]["code"]]);
        if last == json!([status, code]) {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("wanted {status} {code:?}, last was {last}");
}

#[track_caller]
fn code(reply: Reply, status: u16) -> String {
    text(&reply.ok(status)["error"]["code"])
}

/// No session of a tied account is ever without something to renew it with.
async fn every_session_can_be_renewed(db: &PgPool) {
    let without: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM sessions s JOIN login_ties t ON t.user_id = s.user_id
         WHERE NOT EXISTS (SELECT FROM login_renewals r WHERE r.session_id = s.id)",
    )
    .fetch_one(db)
    .await
    .unwrap();
    assert_eq!(without, 0);
}

#[sqlx::test]
async fn a_tied_account_signs_in_through_the_browser(db: PgPool) {
    let s = Scene::start(db).await;
    let about = s.server.anyone().get("/about").await.ok(200);
    assert_eq!(about["login_service"], json!({ "host": "127.0.0.1", "is_open": false }));
    let ann = s.tied("ann").await;
    let again = s.sign_in("ann").await;
    assert_eq!(again.id, ann.id);
    assert_eq!(again.get("/me").await.ok(200)["username"], "ann");
    let own = again.get("/me/own-login").await.ok(200);
    assert!(own["tied_at"].is_string() && own["rests_at"].is_null());
    assert_eq!(own["is_last_host"], false);
    assert_eq!(s.host.get("/me/own-login").await.ok(200)["is_last_host"], true);
    // Only who can host sees who is tied.
    again.get("/own-login/accounts").await.ok(403);
    let all = s.host.get("/own-login/accounts").await.ok(200);
    assert_eq!(all[0]["username"], "ann");
    assert_eq!((all.as_array().unwrap().len(), &all[0]["is_resting"]), (1, &json!(false)));
    every_session_can_be_renewed(&s.server.db).await;
}

#[sqlx::test]
async fn nothing_is_there_before_the_test_on_the_command_line(db: PgPool) {
    let login = LoginService::start().await;
    let server = TestServer::start_with_login(db.clone(), login.settings(true)).await;
    let host = server.admin("host").await;
    assert_eq!(server.anyone().get("/about").await.ok(200)["login_service"], Value::Null);
    let body = json!({ "secret_hash": hash("a"), "back": "android", "aim": "tie" });
    let nobody = server.anyone();
    assert_eq!(
        code(nobody.post("/own-login/attempts", body.clone()).await, 404),
        "no_login_service"
    );
    assert_eq!(code(host.post("/me/own-login/attempts", body).await, 404), "no_login_service");
    login.turn_on(&db).await;
    assert_eq!(nobody.get("/about").await.ok(200)["login_service"]["is_open"], true);
}

/// Number 2.
#[sqlx::test]
async fn a_bad_token_lets_nobody_in(db: PgPool) {
    let s = Scene::start(db).await;
    s.tied("ann").await;
    let nobody = s.server.anyone();
    let bad = [
        Wrong::Signature,
        Wrong::Issuer,
        Wrong::Receiver,
        Wrong::Nonce,
        Wrong::NoNonce,
        Wrong::Expired,
        Wrong::Unsigned,
        Wrong::SignedWithTheSecret,
    ];
    for wrong in bad {
        s.login.lock().wrong = wrong;
        let attempt = s.start_attempt(&nobody, None, json!({})).await;
        assert!(s.ticket(&attempt, "ann").await.is_none(), "{wrong:?}");
    }
    s.login.lock().wrong = Wrong::Nothing;
    s.sign_in("ann").await;
    // With a new key, the server asks for the keys again.
    s.login.change_key();
    s.sign_in("ann").await;
    // But not twice within a minute, or anyone could make it ask.
    s.login.change_key();
    let attempt = s.start_attempt(&nobody, None, json!({})).await;
    assert!(s.ticket(&attempt, "ann").await.is_none());
}

/// Number 3.
#[sqlx::test]
async fn a_sign_in_belongs_to_the_device_that_started_it(db: PgPool) {
    let s = Scene::start(db).await;
    s.tied("ann").await;
    let nobody = s.server.anyone();
    let mallory = s.server.join(&s.host, &s.id, "mallory").await;

    // Mallory starts one, and Ann finishes it in her browser. The ticket goes to her device,
    // where the secret is not. Without the ticket, Mallory gets nothing.
    let attempt = s.start_attempt(&nobody, None, json!({})).await;
    let ticket = s.ticket(&attempt, "ann").await.unwrap();
    assert_eq!(code(s.finish(&nobody, attempt.with(None, json!({}))).await, 403), "sign_in_over");
    let guess = attempt.with(Some("a guess"), json!({}));
    assert_eq!(code(s.finish(&nobody, guess).await, 403), "sign_in_over");
    let elsewhere = Attempt { secret: "the secret of another app".into(), ..attempt };
    let other = elsewhere.with(Some(&ticket), json!({}));
    assert_eq!(code(s.finish(&nobody, other).await, 403), "sign_in_over");

    // The same for tying Ann's login to Mallory's account: only Mallory's session could finish,
    // and it doesn't have the ticket. Another session can't, also with everything.
    let attempt = s.start_attempt(&mallory, Some("tie"), json!({})).await;
    let ticket = s.ticket(&attempt, "someone").await.unwrap();
    let body = |ticket| attempt.with(ticket, json!({ "password": PASSWORD }));
    let sent = mallory.post("/me/own-login/tie", body(None)).await;
    assert_eq!(code(sent, 403), "sign_in_over");
    let other = s.server.sign_in("mallory").await;
    let sent = other.post("/me/own-login/tie", body(Some(&ticket))).await;
    assert_eq!(code(sent, 403), "sign_in_over");

    // Who started it knows `state` and could press by themselves, but has no cookie.
    let attempt = s.start_attempt(&nobody, None, json!({})).await;
    let back = s.login.sign_in(&attempt.url, "ann");
    let page = s.come_back(&back).await.unwrap();
    assert!(s.come_back(&back).await.is_none());
    let blind = Page { cookie: "a=b".into(), value: page.value.clone(), html: String::new() };
    assert!(s.press(&blind).await.is_none());
    let forged = Page {
        cookie: page.cookie.replace(&page.value, "guess"),
        value: "guess".into(),
        html: String::new(),
    };
    assert!(s.press(&forged).await.is_none());
    assert!(s.press(&page).await.is_some());
    assert!(s.press(&page).await.is_none());
}

/// Number 4. The times are tested next to the code.
#[sqlx::test]
async fn a_ticket_works_once_and_goes_only_to_the_own_device(db: PgPool) {
    let s = Scene::start(db).await;
    s.tied("ann").await;
    let nobody = s.server.anyone();
    let attempt = s.start_attempt(&nobody, None, json!({})).await;
    let ticket = s.ticket(&attempt, "ann").await.unwrap();
    let body = attempt.with(Some(&ticket), json!({}));
    s.finish(&nobody, body.clone()).await.ok(200);
    assert_eq!(code(s.finish(&nobody, body).await, 403), "sign_in_over");

    for back in [
        json!("https://evil.example"),
        json!({ "port": 80 }),
        json!({ "port": 70_000 }),
        json!({ "port": "40000@evil.example" }),
        json!({ "address": "http://evil.example" }),
        Value::Null,
    ] {
        let body = json!({ "secret_hash": hash("a"), "back": back });
        nobody.post("/own-login/attempts", body).await.ok(400);
    }
    let body = json!({ "secret_hash": "short", "back": "android" });
    nobody.post("/own-login/attempts", body).await.ok(400);

    let body = json!({ "secret_hash": hash("a"), "back": "android" });
    let started = nobody.post("/own-login/attempts", body).await.ok(200);
    let page = s.come_back(&s.login.sign_in(started["url"].as_str().unwrap(), "ann")).await;
    let page = page.unwrap();
    let request = s.browser(Method::POST, "/own-login/press").header("cookie", &page.cookie);
    let reply = form(request, "value", &page.value).send().await.unwrap();
    let way_on = reply.headers()["location"].to_str().unwrap();
    assert!(way_on.starts_with("null9://voice.example.org/signed-in#"), "{way_on}");
}

#[sqlx::test]
async fn the_page_says_what_the_press_does(db: PgPool) {
    let s = Scene::start(db).await;
    let ann = s.server.join(&s.host, &s.id, "ann").await;
    // Not what she calls herself, which could be anyone's name.
    ann.patch("/me", json!({ "display_name": "Bob" })).await.ok(200);
    let look = async |who: &Client, aim: Option<&str>| {
        let attempt = s.start_attempt(who, aim, json!({})).await;
        let html = s.come_back(&s.login.sign_in(&attempt.url, "ann")).await.unwrap().html;
        assert!(html.contains("Ann&#39;s laptop") && html.contains("voice.example.org"));
        assert!(!html.contains("Bob") && !html.contains("<script"));
        text(&json!(html.split("<title>").nth(1).unwrap().split('<').next().unwrap()))
    };
    assert_eq!(look(&s.server.anyone(), None).await, "Sign in to Null9?");
    assert_eq!(look(&ann, Some("tie")).await, "Tie your login to the Null9 account ann?");
    let ann = s.tie(&ann, "ann").await;
    for (aim, title) in [
        ("delete_account", "Delete the Null9 account ann?"),
        ("change_second_step", "Change the second step of the Null9 account ann?"),
        ("update_server", "Update this Null9 server as ann?"),
        ("start_over", "Start over with the private messages of the Null9 account ann?"),
        (
            &*format!("give_server:{}", s.id),
            "Give a server of the Null9 account ann to someone else?",
        ),
        (&*format!("delete_server:{}", s.id), "Delete a server of the Null9 account ann?"),
        (&*format!("pick_stand_in:{}", s.id), "Ask someone to stand in for the Null9 account ann?"),
        (&*format!("accept_stand_in:{}", s.id), "Become a stand-in with the Null9 account ann?"),
        (
            &*format!("step_in:{}", s.id),
            "Step in for the owner of a server with the Null9 account ann?",
        ),
        (&*format!("take_back:{}", s.id), "Take a server back with the Null9 account ann?"),
    ] {
        assert_eq!(look(&ann, Some(aim)).await, title);
    }
}

/// Number 5.
#[sqlx::test]
async fn one_login_has_one_account(db: PgPool) {
    let s = Scene::start(db).await;
    let ann = s.server.join(&s.host, &s.id, "ann").await;
    let bob = s.server.join(&s.host, &s.id, "bob").await;
    // The login service calls this person "ann" too, which means nothing.
    let reply = s.sign_in_with("someone", json!({})).await;
    assert_eq!(code(reply, 403), "no_account");

    let password = json!({ "password": PASSWORD });
    let (a, b) = tokio::join!(
        s.tie_with(&ann, "someone", password.clone()),
        s.tie_with(&bob, "someone", password.clone()),
    );
    let mut answers = [a.status, b.status];
    answers.sort();
    assert_eq!(answers, [200, 409]);
    let (tied, other) = if a.status == 200 { (&ann, &bob) } else { (&bob, &ann) };
    assert_eq!(s.sign_in("someone").await.id, tied.id);
    // The other one keeps the password.
    s.server.sign_in(if other.id == ann.id { "ann" } else { "bob" }).await;
    let reply = s.tie_with(other, "someone", password).await;
    assert_eq!(code(reply, 409), "login_has_account");
}

/// Number 6.
#[sqlx::test]
async fn tying_ends_the_password_and_every_session(db: PgPool) {
    let s = Scene::start(db).await;
    let phone = s.server.join(&s.host, &s.id, "ann").await;
    let laptop = s.server.sign_in("ann").await;
    let mut old_line = laptop.live(json!({})).await;
    let mut phone_line = phone.live(json!({})).await;
    assert_eq!(old_line.next().await["type"], "ready");
    assert_eq!(phone_line.next().await["type"], "ready");
    let session = |all: Value| {
        text(&all.as_array().unwrap().iter().find(|s| s["current"] == true).unwrap()["id"])
    };
    let before = session(laptop.get("/me/sessions").await.ok(200));

    // The password is needed, and a wrong one uses nothing up.
    let attempt = s.start_attempt(&laptop, Some("tie"), json!({})).await;
    let ticket = s.ticket(&attempt, "ann").await.unwrap();
    let body = attempt.with(Some(&ticket), json!({ "password": "not the password" }));
    laptop.post("/me/own-login/tie", body).await.ok(403);
    let body = attempt.with(None, json!({ "password": PASSWORD }));
    let tied = laptop.post("/me/own-login/tie", body).await.ok(200);

    assert_eq!(code(phone.get("/me").await, 401), "account_tied");
    // The token from before is no good either, also not where it was in use already.
    assert_eq!(laptop.get("/me").await.status, 401);
    assert_eq!(old_line.next().await, 4001);
    assert_eq!(phone_line.next().await, 4001);
    let laptop = Client { token: Some(text(&tied["token"])), ..laptop };
    // It is the same session, because private messages are bound to it.
    assert_eq!(session(laptop.get("/me/sessions").await.ok(200)), before);
    every_session_can_be_renewed(&s.server.db).await;

    let sign_in = json!({ "username": "ann", "password": PASSWORD });
    s.server.anyone().post("/sign-in", sign_in).await.ok(401);
    let nothing = json!({ "username": "ann", "password": "" });
    s.server.anyone().post("/sign-in", nothing).await.ok(401);
    let change = json!({ "current": PASSWORD, "new": "another long password" });
    laptop.put("/me/password", change).await.ok(409);
    let change = json!({ "current": "", "new": "another long password" });
    laptop.put("/me/password", change).await.ok(409);
    let sent = laptop.post("/me/delete", json!({ "password": PASSWORD })).await;
    assert_eq!(code(sent, 403), "fresh_sign_in_needed");
    let sent = laptop.post("/me/delete", json!({ "password": "" })).await;
    assert_eq!(code(sent, 403), "fresh_sign_in_needed");
}

/// Number 7.
#[sqlx::test]
async fn a_fresh_sign_in_counts_for_one_step_of_one_session(db: PgPool) {
    let s = Scene::start(db).await;
    let ann = s.tied("ann").await;
    let other = s.sign_in("ann").await;
    let start = "/me/two-factor";

    let attempt = s.start_attempt(&ann, Some("change_second_step"), json!({})).await;
    assert!(attempt.url.contains("prompt=login") && attempt.url.contains("max_age=30"));
    assert!(!attempt.url.contains("offline_access"));
    for wrong in [Wrong::NoAuthTime, Wrong::OldAuthTime] {
        s.login.lock().wrong = wrong;
        let attempt = s.start_attempt(&ann, Some("change_second_step"), json!({})).await;
        assert!(s.ticket(&attempt, "ann").await.is_none(), "{wrong:?}");
    }
    // For signing in, neither matters.
    s.sign_in("ann").await;
    s.login.lock().wrong = Wrong::Nothing;

    let proof = s.fresh(&ann, "delete_account", "ann").await;
    assert_eq!(code(ann.post(start, proof).await, 403), "sign_in_over");
    let proof = s.fresh(&ann, "change_second_step", "ann").await;
    assert_eq!(code(other.post(start, proof.clone()).await, 403), "sign_in_over");
    ann.post(start, proof.clone()).await.ok(200);
    assert_eq!(code(ann.post(start, proof).await, 403), "sign_in_over");
    let proof = s.fresh(&ann, "change_second_step", "someone").await;
    assert_eq!(code(ann.post(start, proof).await, 403), "someone_else");
    // A plain sign-in is none.
    let attempt = s.start_attempt(&s.server.anyone(), None, json!({})).await;
    let ticket = s.ticket(&attempt, "ann").await.unwrap();
    let body = json!({ "fresh_sign_in": attempt.with(Some(&ticket), json!({})) });
    assert_eq!(code(ann.post(start, body).await, 403), "sign_in_over");
}

/// Number 8.
#[sqlx::test]
async fn sessions_rest_while_the_login_service_is_down(db: PgPool) {
    let s = Scene::start(db).await;
    let ann = s.tied("ann").await;
    s.login.lock().everyone = Does::Break;
    let mut live = ann.live(json!({})).await;
    assert_eq!(live.next().await["type"], "ready");

    s.unconfirmed_for(&ann, 23.5).await;
    let own = ann.get("/me/own-login").await.ok(200);
    assert!(own["rests_at"].is_string(), "{own}");
    let mut later = ann.live(json!({})).await;
    assert_eq!(later.next().await["type"], "ready");
    let news = later.next().await;
    assert_eq!((&news["type"], &news["at"]), (&json!("sign_in_rests"), &own["rests_at"]));

    s.unconfirmed_for(&ann, 24.1).await;
    until(&ann, 401, Some("session_resting")).await;
    let mut last = live.next().await;
    while last["type"] == "sign_in_rests" {
        last = live.next().await;
    }
    assert_eq!(last, 4003);
    assert_eq!(s.host.get("/own-login/accounts").await.ok(200)[0]["is_resting"], true);
    // The host has the password.
    s.server.sign_in("host").await;
    // It isn't cleaned up.
    null9_server::events::clean_up_once(&s.server.db).await.unwrap();

    s.login.lock().everyone = Does::Work;
    s.renew_now(&ann).await;
    until(&ann, 200, None).await;
    assert_eq!(ann.get("/me/own-login").await.ok(200)["rests_at"], Value::Null);
}

/// A device with private messages goes on when its person signs in anew.
#[sqlx::test]
async fn signing_in_anew_keeps_a_session_that_rested(db: PgPool) {
    let s = Scene::start(db).await;
    let ann = s.tied("ann").await;
    s.tied("bob").await;
    let id = ann.get("/me/sessions").await.ok(200)[0]["id"].clone();
    s.login.lock().everyone = Does::Break;
    s.unconfirmed_for(&ann, 25.0).await;
    until(&ann, 401, Some("session_resting")).await;
    s.login.lock().everyone = Does::Work;

    let with_old_token = async |person: &str| {
        let attempt = s.start_attempt(&s.server.anyone(), None, json!({})).await;
        let ticket = s.ticket(&attempt, person).await.unwrap();
        s.server.signed_in(s.finish(&ann, attempt.with(Some(&ticket), json!({}))).await.ok(200))
    };
    // Not for someone else, who gets a session of their own.
    with_old_token("bob").await;
    until(&ann, 401, Some("session_resting")).await;
    let back = with_old_token("ann").await;
    let sessions = back.get("/me/sessions").await.ok(200);
    assert_eq!((sessions.as_array().unwrap().len(), &sessions[0]["id"]), (1, &id));
    assert_eq!(ann.get("/me").await.status, 401);
    every_session_can_be_renewed(&s.server.db).await;
}

#[sqlx::test]
async fn someone_whom_the_login_service_refuses_is_out(db: PgPool) {
    let s = Scene::start(db).await;
    let (ann, bob) = (s.tied("ann").await, s.tied("bob").await);
    let laptop = s.sign_in("ann").await;
    let mut live = ann.live(json!({})).await;
    assert_eq!(live.next().await["type"], "ready");
    let before = s.login.lock().renewed;
    s.renew_now(&bob).await;
    s.renew_now(&ann).await;
    for _ in 0..100 {
        if s.login.lock().renewed == before + 3 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    // Each once, because a second use of a token would end the sign-in.
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(s.login.lock().renewed, before + 3);

    s.login.does("ann", Does::Refuse);
    s.renew_now(&ann).await;
    s.renew_now(&bob).await;
    until(&ann, 401, Some("login_service_ended")).await;
    until(&laptop, 401, Some("login_service_ended")).await;
    assert_eq!(live.next().await, 4001);
    until(&bob, 200, None).await;
    // The account stays.
    s.host.get(&format!("/users/{}", ann.id)).await.ok(200);
}

/// Number 9.
#[sqlx::test]
async fn nothing_secret_stands_in_the_database(db: PgPool) {
    let s = Scene::start(db).await;
    s.tied("ann").await;
    let tables: Vec<String> =
        sqlx::query_scalar("SELECT tablename::text FROM pg_tables WHERE schemaname = 'public'")
            .fetch_all(&s.server.db)
            .await
            .unwrap();
    let mut all = String::new();
    for table in tables {
        let query = format!("SELECT coalesce(string_agg(t::text, ' '), '') FROM {table} t");
        let query = sqlx::AssertSqlSafe(query);
        all += &sqlx::query_scalar::<_, String>(query).fetch_one(&s.server.db).await.unwrap();
    }
    assert!(all.contains(&subject("ann")));
    for secret in &s.login.lock().secrets {
        let in_hex: String = secret.bytes().map(|byte| format!("{byte:02x}")).collect();
        assert!(!all.contains(secret) && !all.contains(&in_hex));
    }
}

/// Keeps everything that is logged on this thread, where the whole test runs.
#[derive(Clone, Default)]
struct Log(std::sync::Arc<std::sync::Mutex<Vec<u8>>>);

impl std::io::Write for Log {
    fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
        self.0.lock().unwrap().extend(bytes);
        Ok(bytes.len())
    }

    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

/// Number 9 for the log, also with the most that a host can turn on.
#[sqlx::test]
async fn nothing_secret_is_logged(db: PgPool) {
    let log = Log::default();
    let writer = log.clone();
    let subscriber = tracing_subscriber::fmt()
        .with_max_level(tracing::Level::DEBUG)
        .with_ansi(false)
        .with_writer(move || writer.clone())
        .finish();
    // With only one, `tracing` asks the thread that logs something first, and then the other
    // tests turn off what this one needs.
    let _second = tracing::Dispatch::new(tracing::subscriber::NoSubscriber::default());
    let _guard = tracing::subscriber::set_default(subscriber);

    let s = Scene::start(db).await;
    let ann = s.tied("ann").await;
    let attempt = s.start_attempt(&s.server.anyone(), None, json!({})).await;
    let ticket = s.ticket(&attempt, "ann").await.unwrap();
    let body = attempt.with(Some(&ticket), json!({}));
    let phone = s.server.signed_in(s.finish(&s.server.anyone(), body).await.ok(200));
    s.login.does("ann", Does::Break);
    s.renew_now(&ann).await;
    tokio::time::sleep(Duration::from_millis(500)).await;
    s.login.does("ann", Does::Refuse);
    s.renew_now(&ann).await;
    until(&ann, 401, Some("login_service_ended")).await;

    let log = String::from_utf8(log.0.lock().unwrap().clone()).unwrap();
    for sign in ["own-login/sign-in", "could not renew a sign-in", "the login service said so"] {
        assert!(log.contains(sign), "{sign} is missing, so this looked at the wrong log");
    }
    let mut secrets = s.login.lock().secrets.clone();
    secrets.extend([attempt.secret, ticket, ann.token.unwrap(), phone.token.unwrap()]);
    for secret in secrets {
        assert!(!log.contains(&secret), "{secret} is in the log");
    }
}

/// Every address that takes a password, from the code itself, and what a tied account needs
/// there. Whatever is new has to use the one function in `two_factor.rs`.
///
/// Number 10.
#[test]
fn every_serious_step_asks_the_one_function() {
    // Those that check a password by themselves. The first two are for accounts that have one,
    // and the last is for a spare, which has nobody to ask.
    let known =
        [("accounts.rs", 2), ("auth.rs", 1), ("two_factor.rs", 1), ("spare/taking_over.rs", 1)];
    let mut found = Vec::new();
    let mut folders = vec![std::path::PathBuf::from(concat!(env!("CARGO_MANIFEST_DIR"), "/src"))];
    while let Some(folder) = folders.pop() {
        for file in std::fs::read_dir(folder).unwrap() {
            let path = file.unwrap().path();
            if path.is_dir() {
                folders.push(path);
                continue;
            }
            let count = std::fs::read_to_string(&path).unwrap().matches("verify_password(").count();
            // `auth.rs` also has a call of the library with the same name.
            let count = if path.ends_with("src/auth.rs") { count - 1 } else { count };
            if count > 0 {
                let name = path.to_str().unwrap().split_once("/src/").unwrap().1.to_owned();
                found.push((name, count));
            }
        }
    }
    found.sort();
    let mut known = known.map(|(name, count)| (name.to_owned(), count));
    known.sort();
    assert_eq!(found, known);
}

/// The other half of number 10.
#[sqlx::test]
async fn a_tied_account_can_do_every_serious_step(db: PgPool) {
    let s = Scene::start(db).await;
    let key = uuid::Uuid::new_v4();
    let steps = [
        ("/me/two-factor".to_owned(), "change_second_step"),
        ("/me/two-factor/recovery-codes".to_owned(), "change_second_step"),
        ("/me/two-factor/off".to_owned(), "change_second_step"),
        ("/me/two-factor/app/remove".to_owned(), "change_second_step"),
        ("/me/two-factor/security-keys".to_owned(), "change_second_step"),
        (format!("/me/two-factor/security-keys/{key}/remove"), "change_second_step"),
        ("/me/two-factor/certificates".to_owned(), "change_second_step"),
        (format!("/me/two-factor/certificates/{key}/remove"), "change_second_step"),
        ("/me/delete".to_owned(), "delete_account"),
    ];
    for (n, (path, aim)) in steps.into_iter().enumerate() {
        // A person for each, because nobody may change so much in a minute.
        let name = format!("ann{n}");
        let ann = s.tied(&name).await;
        let more = json!({ "name": "key", "certificate_der": "", "certificate": null });
        let with = |mut proof: Value| {
            for (name, value) in more.as_object().unwrap() {
                proof[name] = value.clone();
            }
            proof
        };
        let sent = ann.post(&path, with(json!({}))).await;
        // Some look at the rest of the request first.
        if sent.status != 400 {
            assert_eq!(code(sent, 403), "fresh_sign_in_needed", "{path}");
        }
        let sent = ann.post(&path, with(s.fresh(&ann, aim, &name).await)).await;
        let error = sent.body["error"]["code"].as_str().unwrap_or_default().to_owned();
        assert!(
            sent.status != 401 && !["fresh_sign_in_needed", "sign_in_over"].contains(&&*error),
            "{path}: {}",
            sent.body
        );
        let is_gone = ann.get("/me").await.status == 401;
        assert_eq!(is_gone, aim == "delete_account", "{path}");
    }
}

#[sqlx::test]
async fn a_tied_owner_gives_away_only_the_server_they_signed_in_for(db: PgPool) {
    let s = Scene::start(db).await;
    let ann = s.tied("ann").await;
    let (one, (two, _)) = (s.id.clone(), s.host.create_server().await);
    let bob = s.server.join(&s.host, &one, "bob").await;
    for person in [&ann, &bob] {
        let invite = json!({ "code": s.host.invite(&two).await });
        person.post("/invites/accept", invite).await.ok(200);
    }
    for id in [&one, &two] {
        s.host.give_server(id, &ann.id).await.ok(204);
    }
    let give = async |id: &str, mut body: Value| {
        body["user_id"] = json!(bob.id);
        ann.put(&format!("/servers/{id}/owner"), body).await
    };
    // Apps from before send neither.
    give(&one, json!({})).await.ok(400);
    assert_eq!(
        code(give(&one, json!({ "password": PASSWORD })).await, 403),
        "fresh_sign_in_needed"
    );
    let proof = s.fresh(&ann, "update_server", "ann").await;
    assert_eq!(code(give(&one, proof).await, 403), "sign_in_over");
    let aim = format!("give_server:{one}");
    let proof = s.fresh(&ann, &aim, "ann").await;
    assert_eq!(code(give(&two, proof.clone()).await, 403), "sign_in_over");
    give(&one, proof.clone()).await.ok(204);
    assert_eq!(code(give(&two, proof).await, 403), "sign_in_over");
    assert_eq!(ann.get(&format!("/servers/{one}")).await.ok(200)["owner_id"], json!(bob.id));
    assert_eq!(ann.get(&format!("/servers/{two}")).await.ok(200)["owner_id"], json!(ann.id));
}

#[sqlx::test]
async fn a_tied_owner_deletes_only_the_server_they_signed_in_for(db: PgPool) {
    let s = Scene::start(db).await;
    let ann = s.tied("ann").await;
    let (one, (two, _)) = (s.id.clone(), s.host.create_server().await);
    let invite = json!({ "code": s.host.invite(&two).await });
    ann.post("/invites/accept", invite).await.ok(200);
    for id in [&one, &two] {
        s.host.give_server(id, &ann.id).await.ok(204);
    }
    let delete =
        async |id: &str, body: Value| ann.post(&format!("/servers/{id}/delete"), body).await;
    assert_eq!(code(ann.delete_server(&one).await, 403), "fresh_sign_in_needed");
    // Giving the same server away is another step.
    let proof = s.fresh(&ann, &format!("give_server:{one}"), "ann").await;
    assert_eq!(code(delete(&one, proof).await, 403), "sign_in_over");
    let proof = s.fresh(&ann, &format!("delete_server:{one}"), "ann").await;
    assert_eq!(code(delete(&two, proof.clone()).await, 403), "sign_in_over");
    delete(&one, proof).await.ok(204);
    ann.get(&format!("/servers/{one}")).await.ok(404);
    ann.get(&format!("/servers/{two}")).await.ok(200);
}

/// The same for the steps about a stand-in. A sign-in for one of them counts for no other.
#[sqlx::test]
async fn a_tied_account_can_have_a_stand_in_and_be_one(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let (ann, bob) = (s.tied("ann").await, s.tied("bob").await);
    s.host.give_server(&s.id, &ann.id).await.ok(204);
    ann.post("/me/here", Value::Null).await.ok(204);
    sqlx::query("INSERT INTO two_factor (user_id, sealed_key, is_on) VALUES ($1, 'x', true)")
        .bind(bob.id.parse::<uuid::Uuid>().unwrap())
        .execute(&db)
        .await
        .unwrap();
    let hours = async |hours: i32| {
        let query = "UPDATE stand_ins SET hours = $1";
        sqlx::query(query).bind(hours - 1).execute(&db).await.unwrap();
        null9_server::stand_ins::an_hour_passed(&db).await.unwrap();
    };
    let path = |rest: &str| format!("/servers/{}{rest}", s.id);
    let steps = [
        (&ann, "ann", Method::PUT, "/stand-in", "pick_stand_in"),
        (&bob, "bob", Method::POST, "/stand-in/accept", "accept_stand_in"),
        (&bob, "bob", Method::POST, "/stand-in/step-in", "step_in"),
        (&ann, "ann", Method::POST, "/take-back", "take_back"),
    ];
    for (who, name, method, rest, aim) in steps {
        match aim {
            "step_in" => hours(30 * 24 + 1).await,
            "take_back" => hours(14 * 24 + 1).await,
            _ => {}
        }
        let send = async |mut body: Value| {
            if aim == "pick_stand_in" {
                body["user_id"] = json!(bob.id);
                body["days"] = json!(30);
            }
            who.send(method.clone(), &path(rest), Some(body)).await
        };
        let password = send(json!({ "password": PASSWORD })).await;
        assert_eq!(code(password, 403), "fresh_sign_in_needed", "{aim}");
        let for_another = s.fresh(who, &format!("give_server:{}", s.id), name).await;
        assert_eq!(code(send(for_another).await, 403), "sign_in_over", "{aim}");
        let elsewhere = format!("{aim}:{}", uuid::Uuid::new_v4());
        let elsewhere = s.fresh(who, &elsewhere, name).await;
        assert_eq!(code(send(elsewhere).await, 403), "sign_in_over", "{aim}");
        let proof = s.fresh(who, &format!("{aim}:{}", s.id), name).await;
        let sent = send(proof).await;
        if name == "ann" {
            sent.ok(204);
            continue;
        }
        // The second step comes after it, as for everything.
        assert_eq!(code(sent, 403), "two_factor_needed", "{aim}");
        let phase = if aim == "step_in" { "stepping" } else { "waiting" };
        let done = "UPDATE stand_ins SET phase = $1, hours = 0";
        sqlx::query(done).bind(phase).execute(&db).await.unwrap();
    }
    assert_eq!(ann.get(&path("")).await.ok(200)["owner_id"], json!(ann.id));
}

/// The second step in Null9 is asked after the login service, for everything.
///
/// Number 15.
#[sqlx::test]
async fn a_second_step_stays_after_tying(db: PgPool) {
    let s = Scene::start(db).await;
    let ann = s.server.join(&s.host, &s.id, "ann").await;
    let (app, recovery) = two_factor::turn_on(&ann).await;
    let attempt = s.start_attempt(&ann, Some("tie"), json!({})).await;
    let ticket = s.ticket(&attempt, "ann").await.unwrap();
    let body = attempt.with(Some(&ticket), json!({ "password": PASSWORD }));
    let sent = ann.post("/me/own-login/tie", body).await;
    assert_eq!(code(sent, 403), "two_factor_needed");
    let more = json!({ "password": PASSWORD, "code": recovery[0] });
    let tied = ann.post("/me/own-login/tie", attempt.with(None, more)).await.ok(200);
    let ann = Client { token: Some(text(&tied["token"])), ..ann };

    let nobody = s.server.anyone();
    let attempt = s.start_attempt(&nobody, None, json!({})).await;
    let ticket = s.ticket(&attempt, "ann").await.unwrap();
    let sent = s.finish(&nobody, attempt.with(Some(&ticket), json!({}))).await;
    assert_eq!(code(sent, 403), "two_factor_needed");
    let right = json!({ "code": recovery[1] });
    let elsewhere = Attempt { secret: "another".into(), ..attempt.clone() };
    let sent = s.finish(&nobody, elsewhere.with(None, right.clone())).await;
    assert_eq!(code(sent, 403), "sign_in_over");
    let sent = s.finish(&nobody, attempt.with(None, json!({ "code": "000000" }))).await;
    assert_eq!(code(sent, 403), "two_factor_wrong");
    s.finish(&nobody, attempt.with(None, right.clone())).await.ok(200);
    let sent = s.finish(&nobody, attempt.with(None, right)).await;
    assert_eq!(code(sent, 403), "sign_in_over");

    // For deleting the account too.
    let proof = s.fresh(&ann, "delete_account", "ann").await;
    assert_eq!(code(ann.post("/me/delete", proof.clone()).await, 403), "two_factor_needed");
    let mut proof = proof;
    proof["fresh_sign_in"]["ticket"] = Value::Null;
    proof["code"] = json!(app.code(1));
    // One of these is waiting for its second step while the account goes.
    let waiting = s.start_attempt(&nobody, None, json!({})).await;
    let ticket = s.ticket(&waiting, "ann").await.unwrap();
    let sent = s.finish(&nobody, waiting.with(Some(&ticket), json!({}))).await;
    assert_eq!(code(sent, 403), "two_factor_needed");
    ann.post("/me/delete", proof).await.ok(204);
    let sent = s.finish(&nobody, waiting.with(None, json!({ "code": recovery[2] }))).await;
    assert_eq!(code(sent, 403), "no_account");
}

/// Wrong codes run into the limit of the account, however many sign-ins they are spread over.
#[sqlx::test]
async fn guessing_the_second_step_has_a_limit(db: PgPool) {
    let s = Scene::start(db).await;
    let ann = s.server.join(&s.host, &s.id, "ann").await;
    let (_, recovery) = two_factor::turn_on(&ann).await;
    let more = json!({ "password": PASSWORD, "code": recovery[0] });
    s.tie_with(&ann, "ann", more).await.ok(200);
    let mut answers = Vec::new();
    for _ in 0..3 {
        let nobody = s.server.anyone();
        let attempt = s.start_attempt(&nobody, None, json!({})).await;
        let ticket = s.ticket(&attempt, "ann").await.unwrap();
        let mut ticket = Some(&*ticket);
        for _ in 0..5 {
            let body = attempt.with(ticket.take(), json!({ "code": "000000" }));
            let from = address();
            let path = "/own-login/sign-in";
            answers.push(nobody.send_from(&from, Method::POST, path, Some(body)).await.status);
        }
    }
    assert!(answers[..9].iter().all(|status| *status == 403), "{answers:?}");
    assert_eq!(answers.last(), Some(&429), "{answers:?}");
}

/// Number 12.
#[sqlx::test]
async fn the_host_always_has_a_way_in(db: PgPool) {
    let login = LoginService::start().await;
    login.turn_on(&db).await;
    let server = TestServer::start_with_login(db.clone(), login.settings(true)).await;
    let start = json!({ "secret_hash": hash("a"), "back": "android" });
    let sent = server.anyone().post("/own-login/attempts", start).await;
    assert_eq!(code(sent, 404), "no_login_service");

    let host = server.admin("host").await;
    let s = Scene { login, id: host.create_server().await.0, host, server };
    let tie = json!({ "secret_hash": hash("a"), "back": "android", "aim": "tie" });
    assert_eq!(code(s.host.post("/me/own-login/attempts", tie).await, 409), "last_host");
    let second = s.server.admin("second").await;
    // While both have started, only one can finish.
    let attempts = [&s.host, &second].map(|who| s.start_attempt(who, Some("tie"), json!({})));
    let attempts = futures_util::future::join_all(attempts).await;
    let mut answers = Vec::new();
    for ((who, attempt), person) in [&s.host, &second].into_iter().zip(attempts).zip(["a", "b"]) {
        let ticket = s.ticket(&attempt, person).await.unwrap();
        let body = attempt.with(Some(&ticket), json!({ "password": PASSWORD }));
        answers.push(who.post("/me/own-login/tie", body).await.status);
    }
    assert_eq!(answers, [200, 409]);
    // A tied one doesn't count, so the other can't go either.
    second.post("/me/delete", json!({ "password": PASSWORD })).await.ok(409);
    second.get("/me").await.ok(200);
}

/// Number 13.
#[sqlx::test]
async fn untying_everyone_needs_a_code_for_each_account(db: PgPool) {
    let s = Scene::start(db).await;
    let (ann, bob) = (s.tied("ann").await, s.tied("bob").await);
    s.login.lock().everyone = Does::Break;
    s.unconfirmed_for(&bob, 25.0).await;
    until(&bob, 401, Some("session_resting")).await;
    s.login.lock().everyone = Does::Work;
    let codes = ties::untie_all(&s.server.db).await.unwrap();
    let names: Vec<&str> = codes.iter().map(|(name, _)| name.as_str()).collect();
    assert_eq!(names, ["ann", "bob"]);
    for person in [&ann, &bob] {
        until(person, 401, Some("login_service_changed")).await;
    }
    assert_eq!(code(s.sign_in_with("ann", json!({})).await, 403), "no_account");
    let wrong = json!({ "tie_code": "00000000-0000-0000-0000-000000000000" });
    assert_eq!(code(s.sign_in_with("ann", wrong).await, 403), "wrong_code");
    // The password from before tying is gone for good.
    let password = json!({ "username": "ann", "password": PASSWORD });
    s.server.anyone().post("/sign-in", password).await.ok(401);

    // Without a ticket, a code is worth nothing.
    let nobody = s.server.anyone();
    let attempt = s.start_attempt(&nobody, None, json!({})).await;
    let sent = s.finish(&nobody, attempt.with(None, json!({ "tie_code": codes[0].1 }))).await;
    assert_eq!(code(sent, 403), "sign_in_over");
    // Typed by hand, for another person at the new login service.
    let typed = codes[0].1.replace('-', " ").to_uppercase();
    let back = s.sign_in_with("new-ann", json!({ "tie_code": typed })).await.ok(200);
    assert_eq!(back["account"]["id"], json!(ann.id));
    let again = s.sign_in_with("someone", json!({ "tie_code": codes[0].1 })).await;
    assert_eq!(code(again, 403), "wrong_code");
    let taken = s.sign_in_with("new-ann", json!({ "tie_code": codes[1].1 })).await;
    assert_eq!(code(taken, 409), "login_has_account");
    every_session_can_be_renewed(&s.server.db).await;

    // A new password ends the code.
    let hash = null9_server::auth::hash_password_now(PASSWORD).unwrap();
    let reset = null9_server::accounts::reset_password(&s.server.db, "bob", &hash).await;
    assert!(!reset.unwrap().1);
    let late = s.sign_in_with("someone", json!({ "tie_code": codes[1].1 })).await;
    assert_eq!(code(late, 403), "wrong_code");
    s.server.sign_in("bob").await;

    // And so do 7 days.
    let codes = ties::untie_all(&s.server.db).await.unwrap();
    s.sql("UPDATE tie_codes SET expires_at = now() WHERE user_id = $1", &ann).await;
    let late = s.sign_in_with("someone", json!({ "tie_code": codes[0].1 })).await;
    assert_eq!(code(late, 403), "wrong_code");
}

#[sqlx::test]
async fn a_code_after_untying_still_takes_the_second_step(db: PgPool) {
    let s = Scene::start(db).await;
    let ann = s.server.join(&s.host, &s.id, "ann").await;
    let (_, recovery) = two_factor::turn_on(&ann).await;
    let more = json!({ "password": PASSWORD, "code": recovery[0] });
    s.tie_with(&ann, "ann", more).await.ok(200);
    let codes = ties::untie_all(&s.server.db).await.unwrap();
    // One field holds a code of either kind, so the one from the host has its own name.
    let sent = s.sign_in_with("new-ann", json!({ "tie_code": codes[0].1 })).await;
    assert_eq!(code(sent, 403), "two_factor_needed");
    let both = json!({ "tie_code": codes[0].1, "code": recovery[1] });
    let back = s.sign_in_with("new-ann", both).await.ok(200);
    assert_eq!(back["account"]["id"], json!(ann.id));
}

/// Number 14.
#[sqlx::test]
async fn an_error_for_one_person_alone_makes_their_session_rest(db: PgPool) {
    let s = Scene::start(db).await;
    let (ann, bob) = (s.tied("ann").await, s.tied("bob").await);
    let errors = async |who: &Client| {
        let id: uuid::Uuid = who.id.parse().unwrap();
        sqlx::query_scalar::<_, i32>(
            "SELECT cardinality(r.server_errors) FROM login_renewals r
             JOIN sessions s ON s.id = r.session_id WHERE s.user_id = $1",
        )
        .bind(id)
        .fetch_one(&s.server.db)
        .await
        .unwrap()
    };
    let fail = async |who: &Client, wanted: i32| {
        s.renew_now(who).await;
        for _ in 0..100 {
            if errors(who).await >= wanted {
                break;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        assert_eq!(errors(who).await, wanted);
        tokio::time::sleep(Duration::from_millis(200)).await;
    };
    s.login.does("ann", Does::Break);
    // Nobody else's renewal has worked yet, so it could be the service.
    for times in 1..=4 {
        fail(&ann, times).await;
        ann.get("/me").await.ok(200);
    }
    s.renew_now(&bob).await;
    for _ in 0..100 {
        if s.login.lock().renewed > 0 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    // The errors from more than 15 minutes ago don't count.
    s.sql(
        "UPDATE login_renewals SET server_errors = ARRAY[now() - interval '16 minutes', now()]
         WHERE session_id IN (SELECT id FROM sessions WHERE user_id = $1)",
        &ann,
    )
    .await;
    fail(&ann, 2).await;
    ann.get("/me").await.ok(200);
    fail(&ann, 3).await;
    until(&ann, 401, Some("session_resting")).await;
    until(&bob, 200, None).await;
    // It goes on once the service is well again, or the person is enabled.
    s.login.does("ann", Does::Work);
    s.renew_now(&ann).await;
    until(&ann, 200, None).await;
}

/// Number 16.
#[sqlx::test]
async fn someone_new_needs_an_invite_and_a_free_name(db: PgPool) {
    let s = Scene::start(db).await;
    let nobody = s.server.anyone();
    let begin = async |newcomer: Value| {
        let body = json!({ "secret_hash": hash("a"), "newcomer": newcomer });
        s.begin(&nobody, "/own-login/attempts", body).await
    };
    s.server.join(&s.host, &s.id, "ann").await;
    // Nobody hears whether a name is taken without an invite.
    for name in ["ann", "zoe"] {
        begin(json!({ "username": name })).await.ok(403);
        begin(json!({ "username": name, "invite": "wrong" })).await.ok(403);
    }
    let invite = s.host.invite(&s.id).await;
    let newcomer =
        |name: &str| json!({ "username": name, "invite": invite, "display_name": "Zoe" });
    assert_eq!(code(begin(newcomer("ann")).await, 409), "username_taken");
    begin(newcomer("z")).await.ok(400);
    // During a lockdown they hear it before the browser opens.
    let lockdown = format!("/servers/{}/lockdown", s.id);
    s.host.post(&lockdown, json!({ "minutes": 60 })).await.ok(201);
    assert_eq!(code(begin(newcomer("zoe")).await, 403), "joining_paused");
    s.host.delete(&lockdown).await.ok(204);

    let attempt = s.start_attempt(&nobody, None, json!({ "newcomer": newcomer("zoe") })).await;
    let ticket = s.ticket(&attempt, "zoe").await.unwrap();
    // Someone else takes the name meanwhile.
    s.server.join(&s.host, &s.id, "zoe").await;
    let sent = s.finish(&nobody, attempt.with(Some(&ticket), json!({}))).await;
    assert_eq!(code(sent, 403), "no_account");
    let sent = s.finish(&nobody, attempt.with(None, json!({ "newcomer": newcomer("zoe") }))).await;
    assert_eq!(code(sent, 409), "username_taken");
    let sent =
        s.finish(&nobody, attempt.with(None, json!({ "newcomer": { "username": "zoe2" } }))).await;
    sent.ok(403);
    let sent = s.finish(&nobody, attempt.with(None, json!({ "newcomer": newcomer("zoe2") }))).await;
    let zoe = s.server.signed_in(sent.ok(200));
    zoe.get(&format!("/servers/{}", s.id)).await.ok(200);
    every_session_can_be_renewed(&s.server.db).await;
    assert_eq!(s.sign_in("zoe").await.id, zoe.id);
    // The invite was for one.
    assert_eq!(begin(newcomer("yan")).await.status, 403);
}

#[sqlx::test]
async fn an_open_server_takes_anyone_from_the_login_service(db: PgPool) {
    let s = Scene::start_as(db, true).await;
    let newcomer = json!({ "newcomer": { "username": "zoe" } });
    let sent = s.sign_in_with("zoe", newcomer).await.ok(200);
    assert_eq!(sent["account"]["display_name"], "zoe");
    assert_eq!(sent["account"]["is_admin"], false);
}

#[sqlx::test]
async fn a_logout_message_ends_only_what_it_is_about(db: PgPool) {
    let s = Scene::start(db).await;
    let phone = s.tied("ann").await;
    let laptop = s.sign_in("ann").await;
    let bob = s.tied("bob").await;
    let send = async |token: &str| {
        let request = s.browser(Method::POST, "/own-login/logout");
        let reply = form(request, "logout_token", token).send().await.unwrap();
        assert_eq!(reply.headers()["cache-control"], "no-store");
        (reply.status().as_u16(), reply.text().await.unwrap())
    };
    let sid = async |who: &Client| {
        let hash = null9_server::auth::hash_token(who.token.as_ref().unwrap());
        let query = "SELECT r.service_session FROM login_renewals r
             JOIN sessions s ON s.id = r.session_id WHERE s.token_hash = $1";
        let sid = sqlx::query_scalar::<_, String>(query).bind(hash);
        sid.fetch_one(&s.server.db).await.unwrap()
    };
    let ann = subject("ann");
    let right = |change: Value| s.login.logout_message("logout+jwt", change);
    let first = send("nonsense").await;
    assert_eq!(first.0, 400);
    for wrong in [
        s.login.logout_message("JWT", json!({ "sub": ann })),
        right(json!({})),
        right(json!({ "sub": ann, "iss": "https://login.example.org" })),
        right(json!({ "sub": ann, "aud": "another" })),
        right(json!({ "sub": ann, "exp": now() - 100 })),
        right(json!({ "sub": ann, "events": {} })),
        right(json!({ "sub": ann, "nonce": "a" })),
    ] {
        assert_eq!(send(&wrong).await, first);
    }
    let mut cut = right(json!({ "sub": ann }));
    cut.truncate(cut.len() - 6);
    assert_eq!(send(&cut).await, first);
    let request = s.browser(Method::POST, "/own-login/logout");
    let large = "a".repeat(70_000);
    let reply = form(request, "logout_token", &large).send().await.unwrap();
    assert_eq!((reply.status().as_u16(), reply.text().await.unwrap()), first);
    // Both have to fit.
    let mixed = right(json!({ "sub": ann, "sid": sid(&bob).await }));
    assert_eq!(send(&mixed).await.0, 200);
    for person in [&phone, &laptop, &bob] {
        person.get("/me").await.ok(200);
    }

    let message = right(json!({ "sub": ann, "sid": sid(&laptop).await }));
    assert_eq!(send(&message).await.0, 200);
    assert_eq!(code(laptop.get("/me").await, 401), "login_service_ended");
    phone.get("/me").await.ok(200);
    // The same one again is nothing.
    assert_eq!(send(&message).await, first);
    assert_eq!(send(&right(json!({ "sub": ann }))).await.0, 200);
    assert_eq!(code(phone.get("/me").await, 401), "login_service_ended");
    bob.get("/me").await.ok(200);
}

/// The ticket lasts a minute, and the person still has to press the last button in the app.
#[sqlx::test]
async fn a_fresh_sign_in_can_be_handed_in_before_the_step(db: PgPool) {
    let s = Scene::start(db).await;
    let ann = s.tied("ann").await;
    let confirm = async |who: &str, aim: &str| {
        let attempt = s.start_attempt(&ann, Some("delete_account"), json!({})).await;
        let ticket = s.ticket(&attempt, who).await.unwrap();
        let reply =
            ann.post("/me/own-login/confirm", attempt.with(Some(&ticket), json!({ "aim": aim })));
        (reply.await, attempt)
    };
    assert_eq!(code(confirm("bob", "delete_account").await.0, 403), "someone_else");
    assert_eq!(code(confirm("ann", "update_server").await.0, 403), "sign_in_over");
    let (reply, attempt) = confirm("ann", "delete_account").await;
    reply.ok(204);
    // That did nothing by itself, and counts for this step only, with the app's secret.
    ann.get("/me").await.ok(200);
    let proof = json!({ "fresh_sign_in": attempt.with(None, json!({})) });
    assert_eq!(code(ann.post("/me/two-factor", proof.clone()).await, 403), "sign_in_over");
    let mut wrong = proof.clone();
    wrong["fresh_sign_in"]["secret"] = json!("another");
    assert_eq!(code(ann.post("/me/delete", wrong).await, 403), "sign_in_over");
    ann.post("/me/delete", proof).await.ok(204);
}

/// A login service need not name the sign-in in its token. Then a message about one sign-in
/// can't say whether it is this one, so the server asks.
#[sqlx::test]
async fn a_logout_message_about_an_unknown_sign_in_makes_the_server_ask(db: PgPool) {
    let s = Scene::start(db).await;
    let ann = s.tied("ann").await;
    let bob = s.tied("bob").await;
    let unknown = "UPDATE login_renewals SET service_session = NULL";
    sqlx::raw_sql(unknown).execute(&s.server.db).await.unwrap();
    let due = async || {
        let query =
            "SELECT u.username::text FROM login_renewals r JOIN sessions s ON s.id = r.session_id
             JOIN users u ON u.id = s.user_id WHERE r.next_at <= now() + interval '1 minute'";
        sqlx::query_scalar::<_, String>(query).fetch_all(&s.server.db).await.unwrap()
    };
    assert!(due().await.is_empty());
    s.login.does("ann", Does::Refuse);
    s.login.does("bob", Does::Refuse);
    let message = json!({ "sub": subject("ann"), "sid": "another" });
    let message = s.login.logout_message("logout+jwt", message);
    let request = s.browser(Method::POST, "/own-login/logout");
    let reply = form(request, "logout_token", &message).send().await.unwrap();
    assert_eq!(reply.status().as_u16(), 200);
    until(&ann, 401, Some("login_service_ended")).await;
    assert!(due().await.is_empty());
    bob.get("/me").await.ok(200);
}

/// Authentik ends the sign-in from before when someone signs in anew in the same browser, and
/// says so before the browser is back. The step has to work all the same.
#[sqlx::test]
async fn a_fresh_sign_in_does_not_sign_its_own_device_out(db: PgPool) {
    let s = Scene::start(db).await;
    let ann = s.tied("ann").await;
    let sid = async || {
        let query = "SELECT service_session FROM login_renewals";
        sqlx::query_scalar::<_, String>(query).fetch_one(&s.server.db).await.unwrap()
    };
    let send = async |change: Value| {
        let message = s.login.logout_message("logout+jwt", change);
        let request = s.browser(Method::POST, "/own-login/logout");
        form(request, "logout_token", &message).send().await.unwrap().status().as_u16()
    };
    let ends_at = async || {
        let query = "SELECT ends_at FROM login_renewals";
        let ends_at = sqlx::query_scalar::<_, Option<time::OffsetDateTime>>(query);
        ends_at.fetch_one(&s.server.db).await.unwrap()
    };
    let (sub, old) = (subject("ann"), sid().await);

    let attempt = s.start_attempt(&ann, Some("change_second_step"), json!({})).await;
    let back = s.login.sign_in(&attempt.url, "ann");
    assert_eq!(send(json!({ "sub": sub, "sid": old })).await, 200);
    ann.get("/me").await.ok(200);
    let ticket = s.press(&s.come_back(&back).await.unwrap()).await.unwrap();
    assert!(ends_at().await.is_some());
    let proof = json!({ "fresh_sign_in": attempt.with(Some(&ticket), json!({})) });
    ann.post("/me/two-factor", proof).await.ok(200);
    assert_eq!(ends_at().await, None);
    // The session belongs to the new sign-in now, and ends with that.
    let new = sid().await;
    assert_ne!(new, old);
    assert_eq!(send(json!({ "sub": sub, "sid": old })).await, 200);
    ann.get("/me").await.ok(200);
    assert_eq!(send(json!({ "sub": sub, "sid": new })).await, 200);
    assert_eq!(code(ann.get("/me").await, 401), "login_service_ended");

    // Starting one again and again doesn't put it off, and neither does someone else.
    let ann = s.sign_in("ann").await;
    s.start_attempt(&ann, Some("change_second_step"), json!({})).await;
    send(json!({ "sub": sub, "sid": sid().await })).await;
    let first = ends_at().await;
    let proof = s.fresh(&ann, "change_second_step", "someone").await;
    assert_eq!(code(ann.post("/me/two-factor", proof).await, 403), "someone_else");
    send(json!({ "sub": sub, "sid": sid().await })).await;
    assert_eq!(ends_at().await, first);
    let over = "UPDATE login_renewals SET ends_at = now()";
    sqlx::raw_sql(over).execute(&s.server.db).await.unwrap();
    until(&ann, 401, Some("login_service_ended")).await;

    // Whoever is signed out everywhere, or removed, is out at once.
    for is_removed in [false, true] {
        let ann = s.sign_in("ann").await;
        s.start_attempt(&ann, Some("change_second_step"), json!({})).await;
        let sid = if is_removed { json!(sid().await) } else { Value::Null };
        if is_removed {
            s.login.does("ann", Does::Refuse);
        }
        let mut change = json!({ "sub": sub, "sid": sid });
        if !is_removed {
            change.as_object_mut().unwrap().remove("sid");
        }
        send(change).await;
        until(&ann, 401, Some("login_service_ended")).await;
    }
}

#[sqlx::test]
async fn sign_ins_in_the_browser_have_a_limit(db: PgPool) {
    let s = Scene::start(db).await;
    let body = json!({ "secret_hash": hash("a") });
    let nobody = s.server.anyone();
    for _ in 0..20 {
        s.begin(&nobody, "/own-login/attempts", body.clone()).await.ok(200);
    }
    s.begin(&nobody, "/own-login/attempts", body).await.ok(429);
}

#[sqlx::test]
async fn a_renewal_token_opens_only_in_its_own_row(db: PgPool) {
    let s = Scene::start(db).await;
    let (ann, bob) = (s.tied("ann").await, s.tied("bob").await);
    let before = s.login.lock().renewed;
    sqlx::query(
        "UPDATE login_renewals r SET sealed_token = o.sealed_token, next_at = now()
         FROM login_renewals o WHERE o.session_id <> r.session_id",
    )
    .execute(&s.server.db)
    .await
    .unwrap();
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert_eq!(s.login.lock().renewed, before);
    // That is no answer of the login service, so nobody is signed out.
    for person in [&ann, &bob] {
        person.get("/me").await.ok(200);
    }
}

/// The same key seals both, so nothing but their purpose keeps them apart.
#[sqlx::test]
async fn the_key_for_renewal_tokens_can_be_replaced(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let ann = s.server.join(&s.host, &s.id, "ann").await;
    let (_, recovery) = two_factor::turn_on(&ann).await;
    let more = json!({ "password": PASSWORD, "code": recovery[0] });
    let tied = s.tie_with(&ann, "ann", more).await.ok(200);
    let ann = Client { token: Some(text(&tied["token"])), ..ann };
    let (old, new) = ([8; 32], [9; 32]);
    let reseal = null9_server::two_factor::reseal;
    assert_eq!(reseal(&db, new, [7; 32]).await.unwrap(), (0, 0));
    assert_eq!(reseal(&db, old, new).await.unwrap(), (1, 1));
    assert_eq!(reseal(&db, old, new).await.unwrap(), (0, 0));
    assert_eq!(reseal(&db, new, old).await.unwrap(), (1, 1));
    let before = s.login.lock().renewed;
    s.renew_now(&ann).await;
    for _ in 0..100 {
        if s.login.lock().renewed > before {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("the token can't be read any more");
}

/// Goes through the test on the command line, with a host who does as they are told.
async fn try_out(db: &PgPool, login: &LoginService, is_open: bool) -> (Result<(), String>, String) {
    let server = TestServer::start_with_login(db.clone(), login.settings(is_open)).await;
    let pace = Pace {
        between: Duration::from_millis(1),
        to_notice: Duration::from_millis(100),
        again: Duration::from_millis(20),
    };
    let (mut typing, input) = tokio::io::duplex(1_000);
    let (output, screen) = tokio::io::duplex(100_000);
    let browser = {
        let (login, address) = (login.clone(), server.address);
        async move {
            use tokio::io::{AsyncBufReadExt, AsyncWriteExt};
            let mut lines = tokio::io::BufReader::new(screen).lines();
            let (mut shown, mut person) = (String::new(), "tester");
            while let Ok(Some(line)) = lines.next_line().await {
                if line.contains("second person") {
                    person = "second";
                }
                if line.contains("press Enter") {
                    if login.lock().renewals.contains_key("goes on") {
                        // Nothing changes for the person whom the host disabled.
                    } else if login.lock().renewals.contains_key("breaks") {
                        login.does("tester", Does::Break);
                    } else {
                        login.does("tester", Does::Refuse);
                    }
                    typing.write_all(b"\n").await.unwrap();
                }
                if let Some(url) =
                    line.trim().strip_prefix("https://").filter(|_| line.contains("authorize?"))
                {
                    let back = login.sign_in(&format!("https://{url}"), person);
                    let client = reqwest::Client::builder().no_proxy().build().unwrap();
                    let page = client.get(format!("http://{address}/api/v1{back}")).send().await;
                    let page = page.unwrap().text().await.unwrap();
                    assert!(page.contains("Go back to the terminal"), "{page}");
                }
                shown += &line;
                shown += "\n";
            }
            shown
        }
    };
    let input = tokio::io::BufReader::new(input);
    let settings = login.settings(is_open);
    let test = async { test_run::run(db, settings, pace, input, output).await };
    tokio::join!(test, browser)
}

async fn is_on(db: &PgPool) -> bool {
    let query = "SELECT EXISTS (SELECT FROM login_services)";
    sqlx::query_scalar(query).fetch_one(db).await.unwrap()
}

/// Number 17.
#[sqlx::test]
async fn the_test_fails_for_a_login_service_that_cannot_be_trusted(db: PgPool) {
    let mark = |login: &LoginService, name: &str| {
        login.lock().renewals.insert(name.into(), "nobody".into());
    };
    for (wrong, reason) in [
        (Wrong::NoAuthTime, "auth_time"),
        (Wrong::OldAuthTime, "didn't ask for the password again"),
        (Wrong::SignedWithTheSecret, "RS256"),
    ] {
        let login = LoginService::start().await;
        login.lock().wrong = wrong;
        let (result, _) = try_out(&db, &login, false).await;
        assert!(result.unwrap_err().contains(reason), "{wrong:?}");
        assert!(!is_on(&db).await);
    }
    let login = LoginService::start().await;
    mark(&login, "goes on");
    let (result, _) = try_out(&db, &login, false).await;
    assert!(result.unwrap_err().contains("goes on letting in"));
    assert!(!is_on(&db).await);

    // An error for only the person who was disabled is good enough, with a warning.
    let login = LoginService::start().await;
    mark(&login, "breaks");
    let (result, shown) = try_out(&db, &login, false).await;
    result.unwrap();
    assert!(shown.contains("IMPORTANT") && is_on(&db).await);

    sqlx::query("DELETE FROM login_services").execute(&db).await.unwrap();
    let login = LoginService::start().await;
    let (result, shown) = try_out(&db, &login, false).await;
    result.unwrap();
    assert!(!shown.contains("IMPORTANT") && is_on(&db).await, "{shown}");
}
