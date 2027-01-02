//! The host's own AI. A made-up model writes down all that it gets.

use std::{
    net::IpAddr,
    sync::{
        Arc, Mutex,
        atomic::{AtomicUsize, Ordering},
    },
    time::Duration,
};

use axum::{
    Router,
    body::Bytes,
    http::{HeaderMap, StatusCode, Uri},
    response::{IntoResponse, Response},
};
use null9_server::ai::Setup;
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;
use tokio::{net::TcpListener, sync::Semaphore};

use crate::common::{Client, Live, TestServer, text};

const KEY: &str = "made-up-key";

/// What the model says next.
#[derive(Clone)]
enum Says {
    Text(String),
    /// Anything else, with this status.
    Raw(u16, Vec<u8>),
    Redirect(String),
}

struct Got {
    path: String,
    headers: HeaderMap,
    body: String,
}

struct Model {
    port: u16,
    got: Arc<Mutex<Vec<Got>>>,
    says: Arc<Mutex<Says>>,
    /// It answers one question for each of these.
    answers: Arc<Semaphore>,
}

impl Model {
    /// Answers "Yes." at once.
    async fn start() -> Self {
        let model = Self::start_silent().await;
        model.answers.add_permits(1_000);
        model
    }

    /// Answers only after `answer`.
    async fn start_silent() -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let got: Arc<Mutex<Vec<Got>>> = Arc::default();
        let says = Arc::new(Mutex::new(Says::Text("Yes.".into())));
        let answers = Arc::new(Semaphore::new(0));
        let model = Self { port, got: got.clone(), says: says.clone(), answers: answers.clone() };
        let reply = move |uri: Uri, headers: HeaderMap, body: Bytes| async move {
            let body = String::from_utf8(body.to_vec()).unwrap();
            got.lock().unwrap().push(Got { path: uri.to_string(), headers, body });
            answers.acquire().await.unwrap().forget();
            let says = says.lock().unwrap().clone();
            respond(says)
        };
        let app = Router::new().fallback(reply);
        tokio::spawn(async { axum::serve(listener, app).await });
        model
    }

    fn setup(&self) -> Setup {
        self.setup_at(&format!("http://127.0.0.1:{}", self.port))
    }

    fn setup_at(&self, url: &str) -> Setup {
        let mut setup = Setup::new(url, "llama-test", None, Some(KEY.into()), true).unwrap();
        // Longer than any test takes on a busy machine, or what waits is asked too early.
        setup.patience = Duration::from_secs(60);
        setup
    }

    fn say(&self, text: &str) {
        *self.says.lock().unwrap() = Says::Text(text.into());
    }

    fn say_raw(&self, status: u16, body: impl Into<Vec<u8>>) {
        *self.says.lock().unwrap() = Says::Raw(status, body.into());
    }

    fn answer(&self) {
        self.answers.add_permits(1);
    }

    fn times_asked(&self) -> usize {
        self.got.lock().unwrap().len()
    }

    /// Waits until it was asked this often.
    async fn is_asked(&self, times: usize) {
        wait_until(async || self.times_asked() >= times).await;
        assert_eq!(self.times_asked(), times);
    }

    /// The messages of the last question, without Null9's own text at the start.
    fn last(&self) -> Vec<(String, String)> {
        let got = self.got.lock().unwrap();
        let body: Value = serde_json::from_str(&got.last().unwrap().body).unwrap();
        let messages = body["messages"].as_array().unwrap();
        let from_null9 = usize::from(messages[0]["role"] == "system");
        messages[from_null9..].iter().map(|m| (text(&m["role"]), text(&m["content"]))).collect()
    }

    fn last_from_people(&self) -> Vec<String> {
        self.last().into_iter().map(|(_, content)| content).collect()
    }

    /// Everything it ever got, as one text.
    fn all(&self) -> String {
        let got = self.got.lock().unwrap();
        got.iter().map(|g| format!("{} {:?} {}\n", g.path, g.headers, g.body)).collect()
    }
}

fn respond(says: Says) -> Response {
    match says {
        Says::Text(text) => {
            let message = json!({ "role": "assistant", "content": text });
            axum::Json(json!({ "choices": [{ "index": 0, "message": message }] })).into_response()
        }
        Says::Raw(status, body) => (StatusCode::from_u16(status).unwrap(), body).into_response(),
        Says::Redirect(to) => axum::response::Redirect::temporary(&to).into_response(),
    }
}

async fn wait_until(mut is_so: impl AsyncFnMut() -> bool) {
    let wait = async {
        while !is_so().await {
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    };
    tokio::time::timeout(Duration::from_secs(20), wait).await.expect("it never came to that");
}

async fn allow(person: &Client, channel: &str, allowed: bool) {
    let path = format!("/channels/{channel}/ai");
    person.put(&path, json!({ "allowed": allowed })).await.ok(204);
}

fn question(body: &str) -> Value {
    json!({ "body": body, "ask_ai": true })
}

async fn ask(person: &Client, channel: &str, body: &str) -> Value {
    person.post_message(channel, question(body)).await.ok(201)
}

async fn ask_in(person: &Client, channel: &str, root: &Value, body: &str) -> Value {
    let mut message = question(body);
    message["thread_root_id"] = root["id"].clone();
    person.post_message(channel, message).await.ok(201)
}

async fn reply(person: &Client, channel: &str, root: &Value, body: &str) -> Value {
    let message = json!({ "body": body, "thread_root_id": root["id"] });
    person.post_message(channel, message).await.ok(201)
}

fn path(message: &Value) -> String {
    format!("/messages/{}", text(&message["id"]))
}

async fn state(person: &Client, question: &Value) -> Value {
    person.get(&path(question)).await.ok(200)["ai_question"].clone()
}

async fn waits_for_state(person: &Client, question: &Value, wanted: &str) {
    wait_until(async || state(person, question).await != "waiting").await;
    assert_eq!(state(person, question).await, wanted);
}

/// All replies in a thread that are still there.
async fn replies(person: &Client, root: &Value) -> Vec<Value> {
    let page = person.get(&format!("{}/replies", path(root))).await.ok(200);
    page["messages"].as_array().unwrap().clone()
}

async fn answers(person: &Client, root: &Value) -> Vec<Value> {
    let all = replies(person, root).await;
    all.into_iter().filter(|m| m["kind"] == "ai_answer").collect()
}

/// Waits until the question is answered, and returns the newest answer in its thread.
async fn answer_to(person: &Client, question: &Value) -> Value {
    waits_for_state(person, question, "answered").await;
    let root = match question["thread_root_id"].as_str() {
        Some(id) => json!({ "id": id }),
        None => question.clone(),
    };
    answers(person, &root).await.pop().unwrap()
}

/// The names of the lines that the server wrote in a channel.
async fn lines(person: &Client, channel: &str) -> Vec<(String, String)> {
    let page = person.get(&format!("/channels/{channel}/messages")).await.ok(200);
    let lines = page["messages"].as_array().unwrap().iter().filter(|m| !m["kind"].is_null());
    lines.map(|m| (text(&m["kind"]), text(&m["body"]))).collect()
}

async fn channel_of(person: &Client, server: &str, channel: &str) -> Value {
    let details = person.get(&format!("/servers/{server}")).await.ok(200);
    details["channels"].as_array().unwrap().iter().find(|c| c["id"] == channel).unwrap().clone()
}

async fn add_channel(person: &Client, server: &str) -> String {
    let body = json!({ "name": "other", "kind": "text" });
    text(&person.post(&format!("/servers/{server}/channels"), body).await.ok(201)["id"])
}

struct Home {
    server: TestServer,
    model: Model,
    ann: Client,
    bob: Client,
    id: String,
    channel: String,
}

/// Ann's server with Bob in it, where the AI is allowed in the first channel.
async fn home(db: PgPool, model: Model) -> Home {
    let server = TestServer::start_with_ai(db, Some(model.setup())).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    allow(&ann, &channel, true).await;
    Home { server, model, ann, bob, id, channel }
}

#[sqlx::test]
async fn a_question_in_a_channel_is_all_that_the_model_gets(db: PgPool) {
    let h = home(db, Model::start().await).await;
    h.bob.say(&h.channel, "in the channel").await;
    let sent = ask(&h.bob, &h.channel, "@ai is it raining?").await;
    assert_eq!(sent["ai_question"], "waiting");
    let answer = answer_to(&h.ann, &sent).await;

    assert_eq!(h.model.last(), [("user".into(), "Person 1: @ai is it raining?".into())]);
    {
        let got = h.model.got.lock().unwrap();
        assert_eq!(got[0].path, "/v1/chat/completions");
        assert_eq!(got[0].headers["authorization"], format!("Bearer {KEY}"));
        let body: Value = serde_json::from_str(&got[0].body).unwrap();
        let names: Vec<&String> = body.as_object().unwrap().keys().collect();
        assert_eq!(names, ["messages", "model", "stream"]);
        assert_eq!(body["messages"][0]["role"], "system");
        assert_eq!((&body["model"], &body["stream"]), (&json!("llama-test"), &json!(false)));
    }

    assert_eq!(answer["thread_root_id"], sent["id"]);
    assert_eq!(answer["author_id"], "00000000-0000-0000-0000-000000000000");
    assert_eq!(answer["quotable"], false);
    assert_eq!(answer["author_username"], "");
    // For apps that don't know the kind.
    assert_eq!(answer["body"], "An AI answered. Update Null9 to read it.");
    let expected = json!({
        "text": "Yes.", "cut_off": false, "question_id": sent["id"], "asked_by": h.bob.id,
        "asked_by_name": "bob", "given": 1, "changed": null,
    });
    assert_eq!(answer["ai_answer"], expected);
    // Everything else about messages stays as it was.
    let plain = h.bob.say(&h.channel, "thanks").await;
    assert!(["kind", "ai_answer", "ai_question"].iter().all(|name| plain.get(name).is_none()));
}

#[sqlx::test]
async fn in_a_thread_it_gets_that_thread_without_names_or_ids(db: PgPool) {
    let h = home(db, Model::start().await).await;
    let other = add_channel(&h.ann, &h.id).await;
    allow(&h.ann, &other, true).await;
    let elsewhere = h.ann.say(&other, "secret elsewhere").await;
    reply(&h.ann, &other, &elsewhere, "secret elsewhere").await;
    let sibling = h.ann.say(&h.channel, "secret beside").await;
    reply(&h.ann, &h.channel, &sibling, "secret beside").await;

    let root = h.ann.say(&h.channel, &format!("hello <@{}>", h.bob.id)).await;
    let gone = reply(&h.bob, &h.channel, &root, "secret deleted").await;
    h.bob.delete(&path(&gone)).await.ok(204);
    let file = h.bob.announce(&h.channel, "secret.txt", 3).await;
    assert_eq!(h.bob.upload(&file, b"hey".to_vec()).await, 204);
    let with_file = json!({ "body": "look", "thread_root_id": root["id"], "file_ids": [file] });
    h.bob.post_message(&h.channel, with_file).await.ok(201);
    let first = ask_in(&h.ann, &h.channel, &root, "@ai what is it?").await;
    answer_to(&h.ann, &first).await;
    let second = ask_in(&h.bob, &h.channel, &root, "@ai sure?").await;
    answer_to(&h.bob, &second).await;

    let user = |text: &str| ("user".to_owned(), text.to_owned());
    let expected = [
        user("Person 1: hello Person 2"),
        user("Person 2: look\n[a file]"),
        user("Person 1: @ai what is it?"),
        ("assistant".into(), "Yes.".into()),
        user("Person 2: @ai sure?"),
    ];
    assert_eq!(h.model.last(), expected);
    let all = h.model.all().to_lowercase();
    let (root, second) = (text(&root["id"]), text(&second["id"]));
    let ids = [&h.ann.id, &h.bob.id, &h.id, &h.channel, &root, &second];
    for word in ids.into_iter().map(String::as_str).chain(["ann", "bob", "secret", "general"]) {
        assert!(!all.contains(word), "{word}");
    }
}

#[sqlx::test]
async fn a_long_thread_is_cut_at_its_start_and_the_question_never(db: PgPool) {
    let h = home(db, Model::start().await).await;
    let root = h.ann.say(&h.channel, "the start").await;
    reply(&h.ann, &h.channel, &root, &"a".repeat(7_000)).await;
    reply(&h.ann, &h.channel, &root, &"b".repeat(1_100)).await;
    let short = ask_in(&h.bob, &h.channel, &root, "@ai short").await;
    answer_to(&h.bob, &short).await;
    let got = h.model.last_from_people();
    let sizes: Vec<usize> = got.iter().map(|m| m.chars().count()).collect();
    // "the start" would still fit, but nothing may be missing in between.
    assert_eq!(sizes, [1_110, 19]);
    let long = ask_in(&h.bob, &h.channel, &root, &format!("@ai {}", "d".repeat(7_996))).await;
    answer_to(&h.bob, &long).await;
    assert_eq!(h.model.last_from_people().len(), 1);
}

#[sqlx::test]
async fn nothing_from_before_it_was_allowed_reaches_it(db: PgPool) {
    let h = home(db.clone(), Model::start().await).await;
    let root = h.ann.say(&h.channel, "secret one").await;
    let asked = ask_in(&h.ann, &h.channel, &root, "@ai secret two").await;
    answer_to(&h.ann, &asked).await;
    allow(&h.ann, &h.channel, false).await;
    reply(&h.bob, &h.channel, &root, "secret three").await;
    allow(&h.ann, &h.channel, true).await;
    // Changing an old message doesn't make it a new one.
    h.ann.patch(&path(&root), json!({ "body": "secret four" })).await.ok(200);
    reply(&h.bob, &h.channel, &root, "after").await;
    let asked = ask_in(&h.ann, &h.channel, &root, "@ai now?").await;
    answer_to(&h.ann, &asked).await;
    assert_eq!(h.model.last_from_people(), ["Person 1: after", "Person 2: @ai now?"]);

    // The same when the host turns it off for the machine and on again.
    let Home { mut server, model, ann, bob, channel, .. } = h;
    server.stop().await;
    let mut off = model.setup();
    off.is_on = false;
    let mut server = TestServer::start_with_ai(db.clone(), Some(off)).await;
    let ann = ann.on(&server);
    let refused = ann.post_message(&channel, question("@ai hello?")).await;
    assert_eq!((refused.status, &refused.body["error"]["code"]), (409, &json!("ai_off")));
    let while_off = reply(&ann, &channel, &root, "secret five").await;
    server.stop().await;
    let mut server = TestServer::start_with_ai(db.clone(), Some(model.setup())).await;
    let (ann, bob) = (ann.on(&server), bob.on(&server));
    // An old question can't be asked again either.
    let again = ann.post(&format!("{}/ask", path(&asked)), Value::Null).await;
    assert_eq!((again.status, &again.body["error"]["code"]), (409, &json!("ai_not_here")));
    let asked = ask_in(&bob, &channel, &root, "@ai and now?").await;
    answer_to(&bob, &asked).await;
    assert_eq!(model.last_from_people(), ["Person 1: @ai and now?"]);
    assert_eq!(while_off["deleted"], false);

    // A restart alone changes nothing.
    server.stop().await;
    let server = TestServer::start_with_ai(db, Some(model.setup())).await;
    let bob = bob.on(&server);
    let asked = ask_in(&bob, &channel, &root, "@ai still?").await;
    answer_to(&bob, &asked).await;
    assert_eq!(model.last_from_people().len(), 3);
    let kinds: Vec<String> = lines(&bob, &channel).await.into_iter().map(|l| l.0).collect();
    assert_eq!(kinds, ["ai_allowed", "ai_turned_off", "ai_allowed", "ai_host_off", "ai_host_on"]);
}

#[sqlx::test]
async fn it_is_off_until_someone_allows_it_and_someone_asks(db: PgPool) {
    let model = Model::start().await;
    let server = TestServer::start_with_ai(db, Some(model.setup())).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let refused = ann.post_message(&channel, question("@ai hello?")).await;
    assert_eq!((refused.status, &refused.body["error"]["code"]), (409, &json!("ai_not_here")));
    assert_eq!(channel_of(&ann, &id, &channel).await["ai"], Value::Null);
    allow(&ann, &channel, true).await;
    // An app that doesn't know about it can't ask by accident, because it told nobody first.
    let plain = ann.say(&channel, "@ai hello?").await;
    assert!(plain.get("ai_question").is_none());
    // Everyone has to see that it was asked.
    for body in ["hello?", "@aid me", "mail me@ai", "@ais", "@AI_2"] {
        ann.post_message(&channel, question(body)).await.ok(400);
    }
    let voice = ann.voice_channel(&id).await;
    ann.put(&format!("/channels/{voice}/ai"), json!({ "allowed": true })).await.ok(400);
    assert_eq!(model.times_asked(), 0);
    for body in ["@AI: hello", "(@ai) hello", "hello @ai", "@ai"] {
        let asked = ask(&ann, &channel, body).await;
        answer_to(&ann, &asked).await;
    }
}

#[sqlx::test]
async fn without_a_model_there_is_nothing_to_turn_on(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200)["ai"], Value::Null);
    let refused = ann.put(&format!("/channels/{channel}/ai"), json!({ "allowed": true })).await;
    assert_eq!((refused.status, &refused.body["error"]["code"]), (409, &json!("ai_off")));
    let refused = ann.post_message(&channel, question("@ai hello?")).await;
    assert_eq!((refused.status, &refused.body["error"]["code"]), (409, &json!("ai_off")));
    let page = ann.get("/ai").await.ok(200);
    assert_eq!((&page["model"], &page["is_on"]), (&Value::Null, &json!(false)));
}

#[sqlx::test]
async fn only_people_who_manage_the_server_allow_it_and_everyone_reads_of_it(db: PgPool) {
    let h = home(db, Model::start().await).await;
    let switch = format!("/channels/{}/ai", h.channel);
    h.bob.put(&switch, json!({ "allowed": false })).await.ok(403);
    h.ann.give_role(&h.id, &h.bob, json!(["manage_channels", "manage_messages"])).await;
    h.bob.put(&switch, json!({ "allowed": false })).await.ok(403);
    // Twice is once.
    allow(&h.ann, &h.channel, true).await;
    let allowed = channel_of(&h.bob, &h.id, &h.channel).await;
    assert_eq!(allowed["ai"]["allowed_by"], json!(h.ann.id));
    assert_eq!(allowed["ai"]["allowed_by_name"], "ann");
    assert!(allowed["ai"]["since"].is_string() && allowed["ai"]["since_seq"].is_number());
    // Of the line, for everyone but whoever caused it.
    assert_eq!(allowed["unread"], 1);
    assert_eq!(channel_of(&h.ann, &h.id, &h.channel).await["unread"], 0);
    h.ann.give_role(&h.id, &h.bob, json!(["manage_server"])).await;
    allow(&h.bob, &h.channel, false).await;
    assert_eq!(channel_of(&h.bob, &h.id, &h.channel).await["ai"], Value::Null);
    let expected = [
        (
            "ai_allowed",
            "ann allowed the AI here. Messages in threads from now on can be given to it when \
             someone asks.",
        ),
        ("ai_turned_off", "bob turned the AI off here."),
    ];
    let expected = expected.map(|(kind, body)| (kind.to_owned(), body.to_owned()));
    assert_eq!(lines(&h.bob, &h.channel).await, expected);

    let log = h.ann.get(&format!("/servers/{}/log?action=channel_updated", h.id)).await.ok(200);
    let entries = log["entries"].as_array().unwrap();
    assert_eq!(entries.len(), 2);
    assert_eq!(entries[0]["details"], json!({ "ai": { "from": true, "to": false } }));
    assert_eq!(entries[0]["actor_id"], json!(h.bob.id));

    // Nobody can take the lines away, change them or write them.
    let page = h.ann.get(&format!("/channels/{}/messages", h.channel)).await.ok(200);
    for line in page["messages"].as_array().unwrap() {
        h.ann.delete(&path(line)).await.ok(403);
        h.ann.patch(&path(line), json!({ "body": "no" })).await.ok(403);
    }
}

#[sqlx::test]
async fn no_member_can_write_or_change_an_answer(db: PgPool) {
    let h = home(db, Model::start().await).await;
    let asked = ask(&h.bob, &h.channel, "@ai hello?").await;
    let answer = answer_to(&h.bob, &asked).await;
    for person in [&h.ann, &h.bob] {
        person.patch(&path(&answer), json!({ "body": "no" })).await.ok(403);
        let forged = json!({
            "body": "no", "kind": "ai_answer", "by_id": person.id, "author_id": null,
            "ai_answer": answer["ai_answer"], "thread_root_id": asked["id"],
        });
        let sent = person.post_message(&h.channel, forged).await.ok(201);
        assert!(sent.get("kind").is_none() && sent.get("ai_answer").is_none());
        assert_eq!(sent["author_id"], json!(person.id));
    }
    assert_eq!(answer_to(&h.bob, &asked).await["ai_answer"]["text"], "Yes.");
    // Bob asked, and Ann moderates.
    h.bob.delete(&path(&answer)).await.ok(204);
    assert!(answers(&h.bob, &asked).await.is_empty());
    let asked = ask(&h.bob, &h.channel, "@ai once more?").await;
    let answer = answer_to(&h.bob, &asked).await;
    let cat = h.server.join(&h.ann, &h.id, "cat").await;
    cat.delete(&path(&answer)).await.ok(403);
    h.ann.delete(&path(&answer)).await.ok(204);
    let log = h.ann.get(&format!("/servers/{}/log?action=message_deleted", h.id)).await.ok(200);
    assert_eq!(log["entries"].as_array().unwrap().len(), 1);
    assert_eq!(log["entries"][0]["user_id"], Value::Null);
    assert_eq!(log["entries"][0]["details"]["by_ai"], true);
}

#[sqlx::test]
async fn only_what_a_person_wrote_can_be_pinned_reported_or_copied(db: PgPool) {
    let h = home(db, Model::start().await).await;
    let asked = ask(&h.bob, &h.channel, "@ai hello?").await;
    let answer = answer_to(&h.bob, &asked).await;
    let page = h.ann.get(&format!("/channels/{}/messages", h.channel)).await.ok(200);
    let line = page["messages"].as_array().unwrap().iter().find(|m| m["kind"] == "ai_allowed");
    for message in [&answer, line.unwrap()] {
        h.ann.put(&format!("{}/pin", path(message)), Value::Null).await.ok(409);
        h.ann.put(&format!("{}/decision", path(message)), json!({ "line": "Yes" })).await.ok(409);
        let task = json!({ "title": "Say yes", "message_id": message["id"] });
        h.ann.post(&format!("/channels/{}/tasks", h.channel), task).await.ok(409);
        let report = json!({ "message_id": message["id"], "reason": "other", "words": "Look" });
        h.ann.post(&format!("/servers/{}/reports", h.id), report).await.ok(409);
    }
    h.ann.put(&format!("{}/pin", path(&asked)), Value::Null).await.ok(200);
}

/// What says where the AI is allowed stays, as when deleting one message.
#[sqlx::test]
async fn deleting_many_takes_an_answer_but_not_the_lines(db: PgPool) {
    let h = home(db, Model::start().await).await;
    let asked = ask(&h.bob, &h.channel, "@ai hello?").await;
    let answer = answer_to(&h.bob, &asked).await;
    let page = h.ann.get(&format!("/channels/{}/messages", h.channel)).await.ok(200);
    let line = page["messages"].as_array().unwrap().iter().find(|m| m["kind"] == "ai_allowed");
    let line = &line.unwrap()["id"];
    let chosen = json!({ "id": uuid::Uuid::new_v4(), "message_ids": [answer["id"], line] });
    let done = h.ann.post(&format!("/channels/{}/messages/delete", h.channel), chosen).await;
    let done = done.ok(200);
    assert_eq!((&done["messages"], &done["kept_ids"]), (&json!(1), &json!([line])));
    assert_eq!(answers(&h.bob, &asked).await, [] as [Value; 0]);
}

#[sqlx::test]
async fn people_can_reply_to_what_the_server_wrote(db: PgPool) {
    let h = home(db, Model::start_silent().await).await;
    let page = h.bob.get(&format!("/channels/{}/messages", h.channel)).await.ok(200);
    let line = page["messages"].as_array().unwrap().iter().find(|m| m["kind"] == "ai_allowed");
    let line = line.unwrap();
    reply(&h.bob, &h.channel, line, "Nice").await;
    assert_eq!(replies(&h.ann, line).await.len(), 1);
}

#[sqlx::test]
async fn a_question_is_nothing_else(db: PgPool) {
    let h = home(db, Model::start_silent().await).await;
    let messages = format!("/channels/{}/messages", h.channel);
    let poll = json!({ "answers": ["Yes", "No"], "several": false, "minutes": 60 });
    for (body, more) in [("", json!({ "roll": "2d6" })), ("@ai or not?", json!({ "poll": poll }))] {
        let mut sent = question(body);
        sent.as_object_mut().unwrap().extend(more.as_object().unwrap().clone());
        h.bob.post_message(&h.channel, sent.clone()).await.ok(400);
        // It was only refused for that.
        sent.as_object_mut().unwrap().remove("ask_ai");
        h.bob.post_message(&h.channel, sent).await.ok(201);
    }
    assert_eq!(h.model.times_asked(), 0);
    let page = h.bob.get(&messages).await.ok(200);
    assert!(page["messages"].as_array().unwrap().iter().all(|m| m["ai_question"].is_null()));
}

#[sqlx::test]
async fn hiding_a_reported_message_deletes_the_answers_that_were_given_it(db: PgPool) {
    let h = home(db, Model::start().await).await;
    let asked = ask(&h.bob, &h.channel, "@ai hello?").await;
    let answer = answer_to(&h.bob, &asked).await;
    let cat = h.server.join(&h.ann, &h.id, "cat").await;
    let report = json!({ "message_id": asked["id"], "reason": "other", "words": "Look" });
    cat.post(&format!("/servers/{}/reports", h.id), report).await.ok(201);
    let reports = h.ann.get(&format!("/servers/{}/reports", h.id)).await.ok(200);
    let code = text(&reports["reports"][0]["code"]);
    let hidden = format!("/servers/{}/reports/{code}/hidden", h.id);
    h.ann.put(&hidden, Value::Null).await.ok(204);
    assert_eq!(h.bob.get(&path(&answer)).await.ok(200)["deleted"], true);
    // Showing it again brings no answer back.
    h.ann.delete(&hidden).await.ok(204);
    assert_eq!(h.bob.get(&path(&asked)).await.ok(200)["body"], "@ai hello?");
    assert!(answers(&h.bob, &asked).await.is_empty());
}

#[sqlx::test]
async fn a_lockdown_drops_what_waits(db: PgPool) {
    let h = home(db, Model::start_silent().await).await;
    let asked = ask(&h.bob, &h.channel, "@ai hello?").await;
    h.model.is_asked(1).await;
    let body = json!({ "minutes": 60, "read_only": true });
    h.ann.post(&format!("/servers/{}/lockdown", h.id), body).await.ok(201);
    h.bob.post_message(&h.channel, question("@ai more?")).await.ok(403);
    h.model.answer();
    waits_for_state(&h.bob, &asked, "dropped").await;
    assert!(answers(&h.bob, &asked).await.is_empty());
}

#[sqlx::test]
async fn an_answer_is_only_cleaned_text(db: PgPool) {
    let h = home(db, Model::start().await).await;
    let asked = async |says: &str| {
        h.model.say(says);
        let asked = ask(&h.bob, &h.channel, "@ai go").await;
        answer_to(&h.bob, &asked).await["ai_answer"].clone()
    };
    for (says, wanted) in [
        (
            "<b>hi</b> [x](https://example.org)\n\n# no",
            "<b>hi</b> [x](https://example.org)\n\n# no",
        ),
        ("a\u{202E}b\u{200B}c\u{0}d\u{1B}[31m\u{7}\r\ne\tf", "abcd[31m\ne f"),
        ("\n\n  hi  \n", "hi"),
        ("\u{E000}\u{FFFE}Zoë 東京 👩\u{200D}💻", "Zoë 東京 👩\u{200D}💻"),
    ] {
        assert_eq!(asked(says).await["text"], wanted, "{says:?}");
    }
    let mention = format!("@ai @everyone <@{}> look", h.ann.id);
    let before = h.model.times_asked();
    assert_eq!(asked(&mention).await["text"], json!(mention));
    assert_eq!(h.model.times_asked(), before + 1);
    let long = asked(&"é".repeat(4_001)).await;
    assert_eq!(text(&long["text"]).chars().count(), 4_000);
    assert_eq!(long["cut_off"], true);
    assert_eq!(asked(&"é".repeat(4_000)).await["cut_off"], false);
    let details = h.ann.get(&format!("/servers/{}", h.id)).await.ok(200);
    assert_eq!(details["threads"], json!({ "unread": 0, "mentioned": 0 }));
}

#[sqlx::test]
async fn whatever_else_the_model_sends_is_no_answer(db: PgPool) {
    let h = home(db, Model::start().await).await;
    let tools = json!({ "choices": [
        { "message": { "content": null, "tool_calls": [{ "function": { "name": "secret" } }] } },
        { "message": { "content": "a second one" } }] });
    let said = |text: &str| json!({ "choices": [{ "message": { "content": text } }] }).to_string();
    let huge = said(&"a".repeat(10_000_000));
    for (status, body, wanted) in [
        (200, tools.to_string(), "nothing_said"),
        (200, said(" \u{200B}\n"), "nothing_said"),
        (200, "nonsense".into(), "no_answer"),
        (200, json!({ "choices": [] }).to_string(), "no_answer"),
        (200, huge, "no_answer"),
        (404, said("wrong name"), "no_answer"),
        (500, said("broken"), "no_answer"),
    ] {
        h.model.say_raw(status, body);
        let asked = ask(&h.bob, &h.channel, "@ai go").await;
        waits_for_state(&h.bob, &asked, wanted).await;
        assert!(replies(&h.bob, &asked).await.is_empty());
    }
    // It goes nowhere else, not even to another address of the same model.
    let elsewhere = Model::start().await;
    let to = format!("http://127.0.0.1:{}/v1/chat/completions", elsewhere.port);
    *h.model.says.lock().unwrap() = Says::Redirect(to);
    let asked = ask(&h.bob, &h.channel, "@ai go").await;
    waits_for_state(&h.bob, &asked, "no_answer").await;
    assert_eq!(elsewhere.times_asked(), 0);
}

#[sqlx::test]
async fn a_model_that_never_answers_holds_nobody_up_for_long(db: PgPool) {
    let model = Model::start_silent().await;
    let mut setup = model.setup();
    setup.patience = Duration::from_millis(500);
    let server = TestServer::start_with_ai(db, Some(setup)).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    allow(&ann, &channel, true).await;
    let answers =
        async || ann.get(&format!("/channels/{channel}/ai")).await.ok(200)["answers"].clone();
    assert_eq!(answers().await, true);
    let asked = ask(&ann, &channel, "@ai hello?").await;
    waits_for_state(&ann, &asked, "no_answer").await;
    assert_eq!(answers().await, false);
    // The sign stays, because only the host's settings count for that.
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200)["ai"]["is_on"], true);
    ask(&ann, &channel, "@ai hello?").await;
    model.is_asked(2).await;
}

/// Looks up names as this says, and counts how often.
fn looking_up(
    setup: &mut Setup,
    find: impl Fn(usize) -> Vec<&'static str> + Send + Sync + 'static,
) -> Arc<AtomicUsize> {
    let times = Arc::new(AtomicUsize::new(0));
    let counted = times.clone();
    setup.look_up = Arc::new(move |_| {
        let found = find(counted.fetch_add(1, Ordering::SeqCst));
        let found = found.into_iter().map(|a| a.parse::<IpAddr>().unwrap()).collect();
        Box::pin(async move { Ok(found) })
    });
    times
}

#[sqlx::test]
async fn a_name_that_leads_outside_is_never_connected_to(db: PgPool) {
    let model = Model::start().await;
    let mut setup = model.setup_at(&format!("http://model.example:{}", model.port));
    let times = looking_up(&mut setup, |time| match time {
        0 => vec!["203.0.113.5"],
        1 => vec!["127.0.0.1", "169.254.169.254"],
        2 => vec!["::ffff:127.0.0.1"],
        3 => vec![],
        // From here on it changes with every look.
        n if n % 2 == 0 => vec!["127.0.0.1"],
        _ => vec!["203.0.113.5"],
    });
    let server = TestServer::start_with_ai(db, Some(setup)).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    allow(&ann, &channel, true).await;
    for _ in 0..4 {
        let asked = ask(&ann, &channel, "@ai hello?").await;
        waits_for_state(&ann, &asked, "no_answer").await;
    }
    assert_eq!(model.times_asked(), 0);
    let asked = ask(&ann, &channel, "@ai hello?").await;
    answer_to(&ann, &asked).await;
    // Looked up once, and connected to what that said.
    assert_eq!(times.load(Ordering::SeqCst), 5);
    let host = model.got.lock().unwrap()[0].headers["host"].clone();
    assert_eq!(host, format!("model.example:{}", model.port));
}

#[sqlx::test]
async fn deleting_a_message_deletes_every_answer_that_was_given_it(db: PgPool) {
    let h = home(db.clone(), Model::start().await).await;
    let root = h.ann.say(&h.channel, "the start").await;
    let told = reply(&h.ann, &h.channel, &root, "a secret").await;
    let first = ask_in(&h.bob, &h.channel, &root, "@ai one").await;
    answer_to(&h.bob, &first).await;
    // Only through the first answer does the second one know the secret.
    let second = ask_in(&h.bob, &h.channel, &root, "@ai two").await;
    let last = answer_to(&h.bob, &second).await;
    sqlx::query(
        "DELETE FROM ai_given WHERE answer_id = $1::text::uuid AND message_id = $2::text::uuid",
    )
    .bind(text(&last["id"]))
    .bind(text(&told["id"]))
    .execute(&db)
    .await
    .unwrap();
    let other = ask(&h.bob, &h.channel, "@ai apart").await;
    answer_to(&h.bob, &other).await;

    let count = json!({ "message_ids": [told["id"], first["id"]] });
    let path_to_count = format!("/channels/{}/ai/answers", h.channel);
    assert_eq!(h.bob.post(&path_to_count, count).await.ok(200), json!({ "count": 2 }));
    let mut live = connect(&h.bob).await;
    h.ann.delete(&path(&told)).await.ok(204);
    let mut updated: Vec<Value> = vec![];
    for _ in 0..3 {
        let event = live.next_of("message_updated").await;
        assert_eq!(
            (&event["message"]["deleted"], &event["message"]["body"]),
            (&json!(true), &json!(""))
        );
        assert!(event["message"]["ai_answer"].is_null());
        updated.push(event["message"]["id"].clone());
    }
    assert!(updated.contains(&told["id"]) && updated.contains(&last["id"]));
    assert!(answers(&h.bob, &root).await.is_empty());
    assert_eq!(answers(&h.bob, &other).await.len(), 1);
    let kept: Vec<String> =
        sqlx::query_scalar("SELECT text FROM ai_answers").fetch_all(&db).await.unwrap();
    assert_eq!(kept.len(), 1);
}

#[sqlx::test]
async fn deleting_an_account_deletes_the_answers_that_know_what_it_wrote(db: PgPool) {
    let h = home(db.clone(), Model::start().await).await;
    let root = h.bob.say(&h.channel, "a secret").await;
    let asked = ask_in(&h.ann, &h.channel, &root, "@ai one").await;
    answer_to(&h.ann, &asked).await;
    h.bob.post("/me/delete", json!({ "password": crate::common::PASSWORD })).await.ok(204);
    wait_until(async || answers(&h.ann, &root).await.is_empty()).await;
    let left: i64 =
        sqlx::query_scalar("SELECT count(*) FROM ai_answers").fetch_one(&db).await.unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn an_answer_is_dropped_when_what_it_was_given_goes_meanwhile(db: PgPool) {
    let h = home(db, Model::start_silent().await).await;
    let root = h.ann.say(&h.channel, "the start").await;
    let told = reply(&h.ann, &h.channel, &root, "a secret").await;
    let asked = ask_in(&h.bob, &h.channel, &root, "@ai one").await;
    h.model.is_asked(1).await;
    h.ann.delete(&path(&told)).await.ok(204);
    h.model.answer();
    waits_for_state(&h.bob, &asked, "dropped").await;
    assert!(answers(&h.bob, &root).await.is_empty());

    // The question itself, and the message that the answer would hang from.
    let asked = ask_in(&h.bob, &h.channel, &root, "@ai two").await;
    h.model.is_asked(2).await;
    h.bob.delete(&path(&asked)).await.ok(204);
    let asked = ask_in(&h.bob, &h.channel, &root, "@ai three").await;
    h.model.is_asked(3).await;
    h.ann.delete(&path(&root)).await.ok(204);
    h.model.answers.add_permits(5);
    waits_for_state(&h.bob, &asked, "dropped").await;
    assert!(answers(&h.bob, &root).await.is_empty());
}

#[sqlx::test]
async fn a_question_that_should_not_be_asked_any_more_is_not(db: PgPool) {
    let h = home(db, Model::start_silent().await).await;
    let other = add_channel(&h.ann, &h.id).await;
    allow(&h.ann, &other, true).await;
    let mut people = vec![];
    for name in ["cat", "dan", "eve", "fay", "gus"] {
        people.push(h.server.join(&h.ann, &h.id, name).await);
    }
    let holder = ask(&h.ann, &h.channel, "@ai first").await;
    h.model.is_asked(1).await;
    let mut asked = vec![];
    for (person, channel) in
        people.iter().zip([&h.channel, &h.channel, &h.channel, &other, &h.channel])
    {
        asked.push(ask(person, channel, "@ai no").await);
    }
    // Cat deletes theirs, Dan is banned, Eve may not write any more, Fay's channel stops it,
    // and Gus stops it.
    people[0].delete(&path(&asked[0])).await.ok(204);
    h.ann.put(&format!("/servers/{}/bans/{}", h.id, people[1].id), json!({})).await.ok(204);
    let timeout = json!({ "minutes": 10 });
    h.ann.put(&format!("/servers/{}/timeouts/{}", h.id, people[2].id), timeout).await.ok(200);
    allow(&h.ann, &other, false).await;
    waits_for_state(&h.ann, &asked[3], "dropped").await;
    h.bob.delete(&format!("{}/ask", path(&asked[4]))).await.ok(403);
    people[4].delete(&format!("{}/ask", path(&asked[4]))).await.ok(204);
    assert_eq!(state(&h.ann, &asked[4]).await, "stopped");
    let last = ask(&h.bob, &h.channel, "@ai last").await;
    h.model.answers.add_permits(10);
    answer_to(&h.ann, &holder).await;
    answer_to(&h.ann, &last).await;
    assert_eq!(state(&h.ann, &asked[1]).await, "dropped");
    assert_eq!(state(&h.ann, &asked[2]).await, "dropped");
    assert_eq!(h.model.times_asked(), 2);
    assert!(!h.model.all().contains("@ai no"));
}

#[sqlx::test]
async fn an_answer_under_way_is_dropped_when_the_ai_is_turned_off_or_stopped(db: PgPool) {
    let h = home(db, Model::start_silent().await).await;
    let asked = ask(&h.bob, &h.channel, "@ai one").await;
    h.model.is_asked(1).await;
    allow(&h.ann, &h.channel, false).await;
    allow(&h.ann, &h.channel, true).await;
    assert_eq!(state(&h.bob, &asked).await, "dropped");
    // The next one doesn't wait for the model to finish.
    let asked = ask(&h.bob, &h.channel, "@ai two").await;
    h.model.is_asked(2).await;
    h.bob.delete(&format!("{}/ask", path(&asked))).await.ok(204);
    let third = ask(&h.bob, &h.channel, "@ai three").await;
    h.model.is_asked(3).await;
    h.model.answers.add_permits(10);
    answer_to(&h.bob, &third).await;
    assert_eq!(state(&h.bob, &asked).await, "stopped");
    assert!(answers(&h.bob, &asked).await.is_empty());
}

#[sqlx::test]
async fn it_can_be_asked_again_by_whoever_asked(db: PgPool) {
    let h = home(db, Model::start().await).await;
    h.model.say_raw(500, "");
    let asked = ask(&h.bob, &h.channel, "@ai hello?").await;
    waits_for_state(&h.bob, &asked, "no_answer").await;
    h.model.say("Now.");
    let again = format!("{}/ask", path(&asked));
    h.ann.post(&again, Value::Null).await.ok(403);
    h.bob.post(&again, Value::Null).await.ok(204);
    assert_eq!(answer_to(&h.bob, &asked).await["ai_answer"]["text"], "Now.");
    // Only what already was a question.
    let plain = h.bob.say(&h.channel, "@ai no").await;
    h.bob.post(&format!("{}/ask", path(&plain)), Value::Null).await.ok(409);
}

/// As after a connection that ended between saving the question and putting it in the line.
#[sqlx::test]
async fn a_question_that_is_in_no_line_can_be_asked_again(db: PgPool) {
    let h = home(db.clone(), Model::start().await).await;
    h.model.say_raw(500, "");
    let asked = ask(&h.bob, &h.channel, "@ai hello?").await;
    waits_for_state(&h.bob, &asked, "no_answer").await;
    sqlx::query("UPDATE ai_questions SET state = 'waiting'").execute(&db).await.unwrap();
    h.model.say("Now.");
    h.bob.post(&format!("{}/ask", path(&asked)), Value::Null).await.ok(204);
    assert_eq!(answer_to(&h.bob, &asked).await["ai_answer"]["text"], "Now.");
}

#[sqlx::test]
async fn one_question_each_and_twenty_in_line(db: PgPool) {
    let h = home(db, Model::start_silent().await).await;
    ask(&h.ann, &h.channel, "@ai first").await;
    h.model.is_asked(1).await;
    let refused = async |person: &Client| {
        let reply = person.post_message(&h.channel, question("@ai more")).await;
        (reply.status, text(&reply.body["error"]["code"]))
    };
    // The one that is being answered counts too.
    assert_eq!(refused(&h.ann).await, (429, "ai_waiting".into()));
    let mut people = vec![h.bob.clone()];
    for n in 0..19 {
        people.push(h.server.join(&h.ann, &h.id, &format!("p{n}x")).await);
    }
    for person in people {
        let mut message = question("@ai wait");
        message["nonce"] = json!(uuid::Uuid::new_v4());
        person.post_message(&h.channel, message.clone()).await.ok(201);
        // Sending the same again is not asking again.
        person.post_message(&h.channel, message).await.ok(200);
    }
    // Someone who didn't come with a new account, because those have a limit too.
    let zed = h.server.admin("zed").await;
    let invite = json!({ "code": h.ann.invite(&h.id).await });
    zed.post("/invites/accept", invite).await.ok(200);
    assert_eq!(refused(&zed).await, (429, "ai_busy".into()));
    let page = h.ann.get(&format!("/channels/{}/messages?limit=1", h.channel)).await.ok(200);
    assert_eq!(page["messages"][0]["body"], "@ai wait");
    // Never two at once.
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(h.model.times_asked(), 1);
}

#[sqlx::test]
async fn twenty_questions_an_hour(db: PgPool) {
    let h = home(db, Model::start().await).await;
    for _ in 0..20 {
        let asked = ask(&h.bob, &h.channel, "@ai hello?").await;
        answer_to(&h.bob, &asked).await;
    }
    // Writing has a limit of its own.
    tokio::time::sleep(Duration::from_secs(2)).await;
    let refused = h.bob.post_message(&h.channel, question("@ai hello?")).await;
    assert_eq!((refused.status, &refused.body["error"]["code"]), (429, &json!("ai_too_many")));
    let wait = refused.body["error"]["wait_seconds"].as_i64().unwrap();
    assert!((3_000..=3_600).contains(&wait), "{wait}");
    let asked = ask(&h.ann, &h.channel, "@ai hello?").await;
    answer_to(&h.ann, &asked).await;
}

#[sqlx::test]
async fn a_restart_loses_what_waits(db: PgPool) {
    let h = home(db.clone(), Model::start_silent().await).await;
    let first = ask(&h.ann, &h.channel, "@ai one").await;
    h.model.is_asked(1).await;
    let second = ask(&h.bob, &h.channel, "@ai two").await;
    let Home { mut server, model, ann, bob, .. } = h;
    server.stop().await;
    let server = TestServer::start_with_ai(db, Some(model.setup())).await;
    let (ann, bob) = (ann.on(&server), bob.on(&server));
    assert_eq!(state(&ann, &first).await, "lost");
    assert_eq!(state(&ann, &second).await, "lost");
    model.answers.add_permits(10);
    bob.post(&format!("{}/ask", path(&second)), Value::Null).await.ok(204);
    answer_to(&bob, &second).await;
}

#[sqlx::test]
async fn an_edit_marks_the_answers_that_have_older_words(db: PgPool) {
    let h = home(db, Model::start().await).await;
    let root = h.ann.say(&h.channel, "the start").await;
    let told = reply(&h.ann, &h.channel, &root, "before").await;
    h.ann.patch(&path(&told), json!({ "body": "earlier edit" })).await.ok(200);
    let asked = ask_in(&h.bob, &h.channel, &root, "@ai one").await;
    let answer = answer_to(&h.bob, &asked).await;
    assert_eq!(answer["ai_answer"]["changed"], Value::Null);
    let given = h.bob.get(&format!("{}/given", path(&answer))).await.ok(200);
    let ids: Vec<&Value> = given["messages"].as_array().unwrap().iter().map(|m| &m["id"]).collect();
    assert_eq!(ids, [&root["id"], &told["id"], &asked["id"]]);

    let mut live = connect(&h.bob).await;
    h.ann.patch(&path(&told), json!({ "body": "after" })).await.ok(200);
    let mut events = [live.next().await, live.next().await];
    events.sort_by_key(|e| e["message"]["id"] == answer["id"]);
    let changed = &events[1]["message"]["ai_answer"]["changed"];
    assert_eq!((&changed["message_id"], &changed["name"]), (&told["id"], &json!("ann")));
    assert!(changed["at"].is_string());
    assert_eq!(events[1]["message"]["ai_answer"]["text"], "Yes.");
}

#[sqlx::test]
async fn what_was_given_is_only_for_those_who_can_read_it(db: PgPool) {
    let h = home(db, Model::start().await).await;
    let asked = ask(&h.ann, &h.channel, "@ai hello?").await;
    let answer = answer_to(&h.ann, &asked).await;
    let roles = h.ann.get(&format!("/servers/{}", h.id)).await.ok(200)["roles"].clone();
    let everyone = text(&roles[0]["id"]);
    let hide = json!({ "allow": [], "deny": ["view_channel"] });
    h.ann.put(&format!("/channels/{}/overrides/{everyone}", h.channel), hide).await.ok(204);
    h.bob.get(&format!("{}/given", path(&answer))).await.ok(404);
    h.bob.get(&format!("/channels/{}/ai", h.channel)).await.ok(404);
    h.bob.put(&format!("/channels/{}/ai", h.channel), json!({ "allowed": true })).await.ok(404);
    let count = json!({ "message_ids": [asked["id"]] });
    let counts = |channel: &str| format!("/channels/{channel}/ai/answers");
    h.bob.post(&counts(&h.channel), count.clone()).await.ok(404);
    // Nor by asking in a channel that they can see.
    let other = add_channel(&h.ann, &h.id).await;
    assert_eq!(h.bob.post(&counts(&other), count).await.ok(200), json!({ "count": 0 }));
    // Only an answer was given something.
    h.ann.get(&format!("{}/given", path(&asked))).await.ok(404);
}

async fn connect(person: &Client) -> Live {
    let mut live = person.live(json!({})).await;
    live.next_of("ready").await;
    live
}

/// The next news about the line of questions, skipping messages and that someone follows the
/// thread of an answer, which can come before or after.
async fn next_line(live: &mut Live) -> Value {
    loop {
        let news = live.next().await;
        if news["type"] == "ai_questions" {
            return news;
        }
        assert!(news["type"] == "event" || news["type"] == "thread_followed", "{news}");
    }
}

#[sqlx::test]
async fn everyone_in_the_channel_sees_how_long_a_question_still_waits(db: PgPool) {
    let h = home(db, Model::start_silent().await).await;
    let hidden = add_channel(&h.ann, &h.id).await;
    let roles = h.ann.get(&format!("/servers/{}", h.id)).await.ok(200)["roles"].clone();
    let hide = json!({ "allow": [], "deny": ["view_channel"] });
    let everyone = text(&roles[0]["id"]);
    h.ann.put(&format!("/channels/{hidden}/overrides/{everyone}"), hide).await.ok(204);
    allow(&h.ann, &hidden, true).await;
    let mut live = connect(&h.bob).await;

    let first = ask(&h.ann, &hidden, "@ai one").await;
    h.model.is_asked(1).await;
    let second = ask(&h.bob, &h.channel, "@ai two").await;
    let news = next_line(&mut live).await;
    let line = |ahead: i32, answering: bool| {
        json!([{ "question_id": second["id"], "root_id": second["id"], "asked_by": h.bob.id,
                 "ahead": ahead, "answering": answering }])
    };
    // Bob never heard of the first one, only that something is before theirs.
    let expected = json!({ "type": "ai_questions", "server_id": h.id, "channel_id": h.channel,
                           "questions": line(1, false) });
    assert_eq!(news, expected);
    let now = h.ann.get(&format!("/channels/{}/ai", h.channel)).await.ok(200);
    assert_eq!(now["questions"], line(1, false));
    h.model.answer();
    h.model.is_asked(2).await;
    assert_eq!(next_line(&mut live).await["questions"], line(0, true));
    h.model.answer();
    assert_eq!(next_line(&mut live).await["questions"], json!([]));
    answer_to(&h.ann, &first).await;
}

#[sqlx::test]
async fn only_who_asked_hears_of_the_answer(db: PgPool) {
    let h = home(db, Model::start_silent().await).await;
    let cat = h.server.join(&h.ann, &h.id, "cat").await;
    let root = h.ann.say(&h.channel, "the start").await;
    reply(&cat, &h.channel, &root, "me too").await;
    let asked = ask_in(&h.bob, &h.channel, &root, "@ai one").await;
    h.model.is_asked(1).await;
    let read = json!({ "seq": 1_000_000 });
    for person in [&h.ann, &h.bob, &cat] {
        person.put(&format!("{}/read", path(&root)), read.clone()).await.ok(204);
        person.put(&format!("/channels/{}/read", h.channel), read.clone()).await.ok(204);
    }
    let mut phones = vec![];
    for person in [&h.bob, &h.ann] {
        let mut phone = person.quiet().await;
        assert_eq!(phone.next().await, json!({ "notices": [] }));
        phones.push(phone);
    }
    h.model.answer();
    let answer = answer_to(&h.bob, &asked).await;
    let unread = async |person: &Client| {
        person.get(&format!("/servers/{}", h.id)).await.ok(200)["threads"]["unread"].clone()
    };
    assert_eq!([unread(&h.bob).await, unread(&h.ann).await, unread(&cat).await], [1, 0, 0]);
    let notices = phones[0].next().await["notices"].clone();
    assert_eq!(notices.as_array().unwrap().len(), 1);
    assert_eq!(notices[0]["message_id"], answer["id"]);
    assert_eq!(notices[0]["is_ai_answer"], true);
    assert_eq!(notices[0]["body"], "An AI answered. Update Null9 to read it.");
    // Ann's phone hears of the next message, and of nothing before that.
    reply(&cat, &h.channel, &root, "well").await;
    let notices = phones[1].next().await["notices"].clone();
    assert_eq!(notices[0]["body"], "well");

    // Whoever asks in a channel follows the thread that the answer starts.
    let asked = ask(&cat, &h.channel, "@ai two").await;
    h.model.answer();
    answer_to(&cat, &asked).await;
    let threads = cat.get(&format!("/servers/{}/threads", h.id)).await.ok(200);
    let of_answer = &threads["threads"][0];
    assert_eq!((&of_answer["root"]["id"], &of_answer["unread"]), (&asked["id"], &json!(1)));
}

#[sqlx::test]
async fn searching_never_finds_an_answer(db: PgPool) {
    let h = home(db, Model::start().await).await;
    h.model.say("rhubarb");
    let asked = ask(&h.bob, &h.channel, "@ai hello?").await;
    answer_to(&h.bob, &asked).await;
    for query in ["rhubarb", "update null9", "allowed"] {
        let path = format!("/servers/{}/search", h.id);
        let found = h.bob.post(&path, json!({ "query": query })).await.ok(200);
        assert_eq!(found["messages"], json!([]), "{query}");
    }
}

#[sqlx::test]
async fn the_page_for_the_host_shows_the_model_and_no_question(db: PgPool) {
    let h = home(db.clone(), Model::start().await).await;
    h.bob.get("/ai").await.ok(403);
    h.bob.post("/ai/test", Value::Null).await.ok(403);
    let asked = ask(&h.bob, &h.channel, "@ai a secret?").await;
    answer_to(&h.bob, &asked).await;
    let page = h.ann.get("/ai").await.ok(200);
    let address = format!("http://127.0.0.1:{}/v1/chat/completions", h.model.port);
    for (name, wanted) in [
        ("is_on", json!(true)),
        ("model", json!("llama-test")),
        ("words", json!("llama-test")),
        ("address", json!(address)),
        ("place", json!("this_machine")),
        ("others_could_read", json!(false)),
        ("asked_in_a_day", json!(1)),
        ("channels", json!(1)),
        ("servers", json!(1)),
        ("problem", Value::Null),
        ("test", Value::Null),
    ] {
        assert_eq!(page[name], wanted, "{name}");
    }
    assert!(
        page["last_answer"]["milliseconds"].is_number() && page["last_answer"]["at"].is_string()
    );
    assert!(!page.to_string().contains(KEY) && !page.to_string().contains("secret"));

    h.model.say("I am\u{202E} here.");
    h.ann.post("/ai/test", Value::Null).await.ok(202);
    let test = async || h.ann.get("/ai").await.ok(200)["test"].clone();
    wait_until(async || test().await["is_running"] == false).await;
    assert_eq!(test().await["text"], "I am here.");
    let got = h.model.last();
    assert!(got.len() == 1 && !got[0].1.contains("Person"));

    for (status, problem) in [(404, "wrong_model"), (401, "wrong_key"), (500, "no_answer")] {
        h.model.say_raw(status, "a secret");
        h.ann.post("/ai/test", Value::Null).await.ok(202);
        wait_until(async || test().await["is_running"] == false).await;
        assert_eq!(test().await["problem"], problem);
        let page = h.ann.get("/ai").await.ok(200);
        assert_eq!(page["problem"]["kind"], problem);
        assert!(page["problem"]["since"].is_string() && !page.to_string().contains("secret"));
    }
    let details = h.bob.get(&format!("/servers/{}", h.id)).await.ok(200)["ai"].clone();
    assert_eq!((&details["words"], &details["is_on"]), (&json!("llama-test"), &json!(true)));
    let setup_id = details["setup_id"].clone();

    // The same id as long as the model and its address stay the same.
    let Home { mut server, model, ann, id, .. } = h;
    server.stop().await;
    let setup_after = async |setup: Setup| {
        let mut server = TestServer::start_with_ai(db.clone(), Some(setup)).await;
        let details = ann.on(&server).get(&format!("/servers/{id}")).await.ok(200)["ai"].clone();
        server.stop().await;
        details["setup_id"].clone()
    };
    assert_eq!(setup_after(model.setup()).await, setup_id);
    let mut other = model.setup();
    other.model = "another".into();
    assert_ne!(setup_after(other).await, setup_id);
}

#[sqlx::test]
async fn only_a_few_methods_are_there(db: PgPool) {
    // The settings of the model can't be changed from outside the machine.
    let h = home(db, Model::start().await).await;
    for method in [Method::PUT, Method::PATCH, Method::POST, Method::DELETE] {
        let status = h.ann.send(method, "/ai", Some(json!({ "model": "x" }))).await.status;
        assert_eq!(status, 405);
    }
}

/// Starts a game club in the first channel, and returns its only part. Ann has finished it.
async fn part_of_a_club(h: &Home) -> String {
    let club = json!({ "title": "Lantern Road", "parts": [{ "name": "The harbor" }] });
    let club = h.ann.post(&format!("/channels/{}/clubs", h.channel), club).await.ok(201);
    let part = text(&club["parts"][0]["id"]);
    finish_part(&h.ann, &part, true).await;
    part
}

async fn finish_part(person: &Client, part: &str, finished: bool) {
    let path = format!("/club-parts/{part}/finished");
    person.put(&path, json!({ "finished": finished })).await.ok(200);
}

fn question_about(part: &str, body: &str) -> Value {
    json!({ "body": body, "ask_ai": true, "club_part_id": part })
}

#[sqlx::test]
async fn a_closed_talk_of_a_game_club_stays_closed(db: PgPool) {
    let h = home(db, Model::start().await).await;
    let part = part_of_a_club(&h).await;
    h.model.say("The dragon wins.");
    let asked = question_about(&part, "@ai who wins?");
    let asked = h.ann.post_message(&h.channel, asked).await.ok(201);
    let root = json!({ "id": asked["thread_root_id"] });
    waits_for_state(&h.ann, &asked, "answered").await;
    let answer = answers(&h.ann, &root).await.pop().unwrap();
    assert_eq!(answer["ai_answer"]["text"], "The dragon wins.");

    for message in replies(&h.bob, &root).await {
        assert!(!message.to_string().contains("wins"), "{message}");
        assert!(message.get("ai_answer").is_none() && message.get("ai_question").is_none());
    }
    h.bob.get(&format!("{}/given", path(&answer))).await.ok(404);
    // The answer would be about what Bob has not seen.
    let asks = question_about(&part, "@ai tell me");
    h.bob.post_message(&h.channel, asks.clone()).await.ok(409);
    let in_thread = json!({ "body": "@ai tell me", "ask_ai": true, "thread_root_id": root["id"] });
    h.bob.post_message(&h.channel, in_thread).await.ok(409);
    assert_eq!(h.model.times_asked(), 1);

    h.bob.put(&format!("{}/talk", path(&root)), json!({ "open": true })).await.ok(204);
    assert_eq!(answers(&h.bob, &root).await[0]["ai_answer"]["text"], "The dragon wins.");
    h.bob.post_message(&h.channel, asks).await.ok(201);
}

#[sqlx::test]
async fn a_question_is_dropped_if_the_talk_is_closed_by_then(db: PgPool) {
    let h = home(db, Model::start_silent().await).await;
    let part = part_of_a_club(&h).await;
    let asked = question_about(&part, "@ai who wins?");
    let asked = h.ann.post_message(&h.channel, asked).await.ok(201);
    h.model.is_asked(1).await;
    finish_part(&h.ann, &part, false).await;
    h.model.answer();
    waits_for_state(&h.ann, &asked, "dropped").await;
    h.ann.post(&format!("{}/ask", path(&asked)), Value::Null).await.ok(409);
}
