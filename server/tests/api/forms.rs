//! Forms: a channel asks for the same things each time.

use crate::{
    common::{Client, Reply, TestServer, text},
    free_times,
};
use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

/// One field of each kind.
fn report() -> Value {
    json!({ "name": "Bug report", "fields": [
        { "kind": "line", "name": "What is wrong", "required": true },
        { "kind": "lines", "name": "Steps", "hint": "One on each line", "required": true },
        { "kind": "choice", "name": "Where", "choices": ["Windows", "Linux"] },
        { "kind": "yes_no", "name": "Every time" },
        { "kind": "file", "name": "Picture" },
    ] })
}

async fn make(who: &Client, channel: &str, form: Value) -> Reply {
    who.post(&format!("/channels/{channel}/forms"), form).await
}

async fn replace(who: &Client, form: &Value, version: i64, name: &str, fields: Value) -> Reply {
    let body = json!({ "version": version, "name": name, "fields": fields });
    who.put(&format!("/forms/{}", text(&form["id"])), body).await
}

async fn remove(who: &Client, form: &Value) -> Reply {
    who.delete(&format!("/forms/{}", text(&form["id"]))).await
}

async fn only_form(who: &Client, channel: &str, on: bool) -> Reply {
    who.patch(&format!("/channels/{channel}"), json!({ "form_only": on })).await
}

/// A message with the form, where each answer belongs to the field at the same place. Null
/// leaves it out.
fn filled(form: &Value, answers: &[Value]) -> Value {
    let fields = form["fields"].as_array().unwrap().iter();
    let answers: Vec<Value> = fields
        .zip(answers)
        .filter(|(_, value)| !value.is_null())
        .map(|(field, value)| json!({ "field_id": field["id"], "value": value }))
        .collect();
    json!({ "form": { "id": form["id"], "version": form["version"], "answers": answers } })
}

/// The problem with each field that was wrong, by the place of the field.
#[track_caller]
fn problems(reply: Reply, form: &Value) -> Vec<(usize, String)> {
    let error = &reply.ok(400)["error"];
    assert_eq!(error["code"], "form_wrong", "{error}");
    let fields = form["fields"].as_array().unwrap();
    let place = |id: &Value| fields.iter().position(|field| field["id"] == *id).unwrap();
    let wrong = error["fields"].as_array().unwrap().iter();
    wrong.map(|w| (place(&w["field_id"]), text(&w["problem"]))).collect()
}

async fn channel_of(who: &Client, server_id: &str, channel: &str) -> Value {
    let details = who.get(&format!("/servers/{server_id}")).await.ok(200);
    let channels = details["channels"].as_array().unwrap();
    channels.iter().find(|c| c["id"] == json!(channel)).unwrap().clone()
}

async fn log_of(who: &Client, server_id: &str, action: &str) -> Vec<Value> {
    let log = who.get(&format!("/servers/{server_id}/log?action={action}")).await.ok(200);
    log["entries"].as_array().unwrap().iter().map(|entry| entry["details"].clone()).collect()
}

#[sqlx::test]
async fn whoever_manages_the_channel_makes_changes_and_deletes_forms(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    ann.give_role(&id, &cat, json!(["manage_channels"])).await;
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    assert_eq!(details["has_forms"], true);
    let before = channel_of(&bob, &id, &channel).await;
    assert_eq!((&before["forms"], &before["form_only"]), (&json!([]), &json!(false)));

    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    make(&bob, &channel, report()).await.ok(403);
    let form = make(&cat, &channel, report()).await.ok(201);
    live.next_of("channels_changed").await;
    assert_eq!((&form["name"], &form["version"]), (&json!("Bug report"), &json!(1)));
    let fields = form["fields"].as_array().unwrap();
    assert_eq!(fields.len(), 5);
    assert!(fields.iter().all(|field| field["id"].is_string()));
    assert_eq!(fields[1]["hint"], "One on each line");
    assert_eq!((&fields[2]["required"], &fields[2]["hint"]), (&json!(false), &json!("")));
    assert_eq!(fields[2]["choices"], json!(["Windows", "Linux"]));
    // Everyone who sees the channel sees its forms.
    let path = format!("/channels/{channel}/forms");
    assert_eq!(bob.get(&path).await.ok(200), json!({ "forms": [form] }));
    let short = json!([{ "id": form["id"], "name": "Bug report", "version": 1 }]);
    assert_eq!(channel_of(&bob, &id, &channel).await["forms"], short);

    // A field that stays keeps its id, whatever its place and name are.
    let mut kept = fields[1].clone();
    kept["name"] = json!("How to see it");
    let changed = json!([{ "kind": "line", "name": "Version" }, kept]);
    replace(&bob, &form, 1, "Bug", changed.clone()).await.ok(403);
    let new = replace(&cat, &form, 1, "Bug", changed.clone()).await.ok(200);
    live.next_of("channels_changed").await;
    assert_eq!((&new["id"], &new["version"]), (&form["id"], &json!(2)));
    assert_eq!(new["fields"][1], kept);
    assert!(fields.iter().all(|field| field["id"] != new["fields"][0]["id"]));
    // From an app that has not seen the change.
    let late = replace(&ann, &form, 1, "Mine", changed).await.ok(409);
    assert_eq!(late["error"]["code"], "form_changed");
    // The same again changes nothing.
    let same = replace(&cat, &new, 2, "Bug", new["fields"].clone()).await.ok(200);
    assert_eq!(same["version"], 2);

    remove(&bob, &form).await.ok(403);
    remove(&cat, &form).await.ok(204);
    live.next_of("channels_changed").await;
    remove(&cat, &form).await.ok(404);
    assert_eq!(channel_of(&bob, &id, &channel).await["forms"], json!([]));

    assert_eq!(log_of(&ann, &id, "form_created").await, [json!({ "name": "Bug report" })]);
    let entry = json!({ "name": { "from": "Bug report", "to": "Bug" },
        "fields": { "from": 5, "to": 2 }, "fields_changed": true });
    assert_eq!(log_of(&ann, &id, "form_updated").await, [entry]);
    assert_eq!(log_of(&ann, &id, "form_deleted").await, [json!({ "name": "Bug" })]);
}

#[sqlx::test]
async fn a_form_keeps_to_the_limits(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let line = |n: usize| json!({ "kind": "line", "name": format!("Field {n}") });
    let lines = |n: usize| -> Value { (0..n).map(line).collect() };
    let choice = |choices: Value| json!([{ "kind": "choice", "name": "x", "choices": choices }]);
    let many = |n: usize| -> Value { (0..n).map(|n| json!(format!("Choice {n}"))).collect() };
    for (name, fields) in [
        ("none", json!([])),
        ("eleven", lines(11)),
        (" ", lines(1)),
        (&"x".repeat(61), lines(1)),
        ("no name", json!([{ "kind": "line", "name": " " }])),
        ("long name", json!([{ "kind": "line", "name": "x".repeat(61) }])),
        ("hidden sign", json!([{ "kind": "line", "name": "a\u{202E}b" }])),
        ("same name", json!([line(1), line(1)])),
        ("long hint", json!([{ "kind": "line", "name": "x", "hint": "x".repeat(201) }])),
        ("unknown kind", json!([{ "kind": "date", "name": "x" }])),
        ("no choices", choice(json!([]))),
        ("one choice", choice(many(1))),
        ("too many choices", choice(many(21))),
        ("same choices", choice(json!(["a", " a "]))),
        ("empty choice", choice(json!(["a", ""]))),
        ("long choice", choice(json!(["a", "x".repeat(101)]))),
        ("choices of a line", json!([{ "kind": "line", "name": "x", "choices": ["a", "b"] }])),
        // Only a field of this form has an id already.
        ("made up", json!([{ "id": Uuid::new_v4(), "kind": "line", "name": "x" }])),
    ] {
        let reply = make(&ann, &channel, json!({ "name": name, "fields": fields })).await;
        assert_eq!(reply.status, 400, "{name}: {}", reply.body);
    }
    let form = json!({ "name": "x".repeat(60), "fields": lines(10) });
    let form = make(&ann, &channel, form).await.ok(201);
    let twice =
        json!([form["fields"][0], { "id": form["fields"][0]["id"], "kind": "line", "name": "y" }]);
    replace(&ann, &form, 1, "x", twice).await.ok(400);
    make(&ann, &channel, json!({ "name": "2", "fields": choice(many(20)) })).await.ok(201);

    // The third and a fourth at the same moment.
    let (a, b) = tokio::join!(make(&ann, &channel, report()), make(&ann, &channel, report()));
    let mut statuses = [a.status, b.status];
    statuses.sort();
    assert_eq!(statuses, [201, 409]);
    make(&ann, &ann.voice_channel(&id).await, report()).await.ok(409);
}

#[sqlx::test]
async fn a_filled_in_form_is_a_message_with_the_names_of_that_moment(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let form = make(&ann, &channel, report()).await.ok(201);
    let file = bob.announce(&channel, "a.png", 3).await;
    assert_eq!(bob.upload(&file, b"abc".to_vec()).await, 204);
    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;

    let answers =
        [json!(" It rings "), json!("Join\n  Leave\n"), json!("Linux"), json!(false), json!(file)];
    let mut message = filled(&form, &answers);
    message["nonce"] = json!(Uuid::new_v4());
    let sent = bob.post_message(&channel, message.clone()).await.ok(201);
    let expected = json!({ "name": "Bug report", "answers": [
        { "name": "What is wrong", "kind": "line", "value": "It rings" },
        { "name": "Steps", "kind": "lines", "value": "Join\n  Leave" },
        { "name": "Where", "kind": "choice", "value": "Linux" },
        { "name": "Every time", "kind": "yes_no", "value": false },
        { "name": "Picture", "kind": "file", "value": file },
    ] });
    assert_eq!(sent["form"], expected);
    assert_eq!(sent["files"][0]["id"], json!(file));
    // For an app that knows no forms.
    let body = "Bug report\n\nWhat is wrong: It rings\nSteps:\nJoin\n  Leave\nWhere: Linux\n\
        Every time: No\nPicture: see the file";
    assert_eq!(sent["body"], body);
    assert_eq!(live.next_of("message_created").await["message"]["form"], expected);

    // A later change of the form does not touch it, and sending it again makes no second one.
    replace(&ann, &form, 1, "Other", json!([{ "kind": "line", "name": "x" }])).await.ok(200);
    let again = bob.post_message(&channel, message.clone()).await.ok(200);
    assert_eq!(again["id"], sent["id"]);
    remove(&ann, &form).await.ok(204);
    let path = format!("/messages/{}", text(&sent["id"]));
    assert_eq!(ann.get(&path).await.ok(200)["form"], expected);
    message["nonce"] = Value::Null;
    let gone = bob.post_message(&channel, message).await.ok(409);
    assert_eq!(gone["error"]["code"], "form_changed");

    // An answer is found and cannot be taken for another one later.
    let found = ann.post(&format!("/servers/{id}/search"), json!({ "query": "rings" })).await;
    assert_eq!(found.ok(200)["messages"][0]["form"], expected);
    bob.patch(&path, json!({ "body": "Something else" })).await.ok(409);
    let plain = bob.say(&channel, "hello").await;
    assert!(plain.get("form").is_none());

    // It goes with the message, of which a record stays.
    bob.delete(&path).await.ok(204);
    let left = ann.get(&path).await.ok(200);
    assert_eq!((left.get("form"), &left["body"]), (None, &json!("")));
    let kept: i64 = sqlx::query_scalar("SELECT count(*) FROM messages WHERE form IS NOT NULL")
        .fetch_one(&server.db)
        .await
        .unwrap();
    assert_eq!(kept, 0);
}

#[sqlx::test]
async fn each_wrong_answer_is_named(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let form = make(&ann, &channel, report()).await.ok(201);
    let none = Value::Null;
    let send = async |answers: [Value; 5]| {
        problems(ann.post_message(&channel, filled(&form, &answers)).await, &form)
    };
    let of = |found: &[(usize, &str)]| -> Vec<(usize, String)> {
        found.iter().map(|(at, problem)| (*at, (*problem).to_owned())).collect()
    };
    let nothing = [none.clone(), none.clone(), none.clone(), none.clone(), none.clone()];
    assert_eq!(send(nothing).await, of(&[(0, "missing"), (1, "missing")]));
    let wrong = [json!(" "), json!("x".repeat(4001)), json!("Mac"), json!("yes"), json!("a.png")];
    let expected =
        [(0, "missing"), (1, "too_long"), (2, "not_a_choice"), (3, "wrong"), (4, "wrong")];
    assert_eq!(send(wrong).await, of(&expected));
    let wrong = [json!("a\nb"), json!("a\0b"), json!(1), none.clone(), none.clone()];
    assert_eq!(send(wrong).await, of(&[(0, "wrong"), (1, "wrong"), (2, "wrong")]));
    let long = [json!("x".repeat(301)), json!("x"), none.clone(), none.clone(), none.clone()];
    assert_eq!(send(long).await, of(&[(0, "too_long")]));

    let good = [json!("x".repeat(300)), json!("x".repeat(4000))];
    ann.post_message(&channel, filled(&form, &good)).await.ok(201);
    // A file that nobody uploaded.
    let mut answers = good.to_vec();
    answers.extend([none.clone(), none.clone(), json!(Uuid::new_v4())]);
    ann.post_message(&channel, filled(&form, &answers)).await.ok(400);
    // An answer to nothing, and two to one field.
    let mut odd = filled(&form, &good);
    odd["form"]["answers"][1]["field_id"] = json!(Uuid::new_v4());
    ann.post_message(&channel, odd).await.ok(400);
    let mut twice = filled(&form, &good);
    twice["form"]["answers"][1] = twice["form"]["answers"][0].clone();
    ann.post_message(&channel, twice).await.ok(400);
    let mut old = filled(&form, &good);
    old["form"]["version"] = json!(2);
    assert_eq!(ann.post_message(&channel, old).await.ok(409)["error"]["code"], "form_changed");

    // Everything is optional here, but something has to be there. All of it has to fit into
    // one message.
    let fields: Value =
        (0..3).map(|n| json!({ "kind": "lines", "name": format!("Part {n}") })).collect();
    let loose = make(&ann, &channel, json!({ "name": "Loose", "fields": fields })).await.ok(201);
    ann.post_message(&channel, filled(&loose, &[])).await.ok(400);
    let long = json!("x".repeat(3000));
    let all = [long.clone(), long.clone(), long.clone()];
    ann.post_message(&channel, filled(&loose, &all)).await.ok(400);
    ann.post_message(&channel, filled(&loose, &all[..2])).await.ok(201);
}

#[sqlx::test]
async fn a_form_stands_alone_and_belongs_to_its_channel(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let fields = json!([{ "kind": "line", "name": "x" }]);
    let form = make(&ann, &channel, json!({ "name": "One", "fields": fields })).await.ok(201);
    let good = filled(&form, &[json!("ok")]);
    let root = ann.say(&channel, "root").await;
    for (name, value) in [
        ("body", json!("more")),
        ("roll", json!("d6")),
        ("thread_root_id", root["id"].clone()),
        ("file_ids", json!([Uuid::new_v4()])),
        ("poll", json!({ "answers": ["a", "b"], "several": false, "minutes": 60 })),
        ("free_times", free_times::question(free_times::evenings())["free_times"].clone()),
    ] {
        let mut both = good.clone();
        both[name] = value;
        ann.post_message(&channel, both).await.ok(400);
    }
    let other = json!({ "name": "other", "kind": "text" });
    let other = text(&ann.post(&format!("/servers/{id}/channels"), other).await.ok(201)["id"]);
    ann.post_message(&other, good.clone()).await.ok(409);

    // Someone who can't see the channel learns nothing, and nobody writes without the right.
    let own = format!("/channels/{channel}/overrides/members/{}", bob.id);
    ann.put(&own, json!({ "deny": ["send_messages"] })).await.ok(204);
    bob.post_message(&channel, good.clone()).await.ok(403);
    ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
    for who in [&bob, &eve] {
        who.get(&format!("/channels/{channel}/forms")).await.ok(404);
        make(who, &channel, report()).await.ok(404);
        replace(who, &form, 1, "x", json!([])).await.ok(400);
        replace(who, &form, 1, "x", form["fields"].clone()).await.ok(404);
        remove(who, &form).await.ok(404);
        who.post_message(&channel, good.clone()).await.ok(404);
    }
}

#[sqlx::test]
async fn a_file_can_be_left_out_by_whoever_may_not_attach_any(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let fields = json!([{ "kind": "line", "name": "What", "required": true },
        { "kind": "file", "name": "Log", "required": true }]);
    let form = make(&ann, &channel, json!({ "name": "One", "fields": fields })).await.ok(201);
    let without = filled(&form, &[json!("x")]);
    let missing = vec![(1, "missing".to_owned())];
    assert_eq!(problems(bob.post_message(&channel, without.clone()).await, &form), missing);
    let file = bob.announce(&channel, "a.txt", 3).await;
    assert_eq!(bob.upload(&file, b"abc".to_vec()).await, 204);
    let own = format!("/channels/{channel}/overrides/members/{}", bob.id);
    ann.put(&own, json!({ "deny": ["attach_files"] })).await.ok(204);
    bob.post_message(&channel, filled(&form, &[json!("x"), json!(file)])).await.ok(403);
    bob.post_message(&channel, without).await.ok(201);
}

#[sqlx::test]
async fn only_answers_mention_people(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let to_bob = format!("<@{}>", bob.id);
    let fields = json!([{ "kind": "line", "name": to_bob },
        { "kind": "choice", "name": "Who", "choices": [to_bob, "nobody"] }]);
    let form = make(&ann, &channel, json!({ "name": to_bob, "fields": fields })).await.ok(201);
    let answers = [json!(format!("ask <@{}>", cat.id)), json!(to_bob)];
    ann.post_message(&channel, filled(&form, &answers)).await.ok(201);
    let seen = channel_of(&bob, &id, &channel).await;
    assert_eq!((&seen["unread"], &seen["mentions"]), (&json!(1), &json!(0)));
    assert_eq!(channel_of(&cat, &id, &channel).await["mentions"], 1);
}

#[sqlx::test]
async fn a_channel_can_take_only_its_form(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    ann.give_role(&id, &bob, json!(["administrator"])).await;
    let root = text(&ann.say(&channel, "before").await["id"]);
    let nonce = Uuid::new_v4();
    ann.post_message(&channel, json!({ "body": "lost", "nonce": nonce })).await.ok(201);
    only_form(&ann, &channel, true).await.ok(409);
    let fields = json!([{ "kind": "line", "name": "What" }]);
    let form = make(&ann, &channel, json!({ "name": "One", "fields": fields })).await.ok(201);
    only_form(&ann, &channel, true).await.ok(204);
    assert_eq!(channel_of(&bob, &id, &channel).await["form_only"], true);
    // Another change leaves it alone.
    ann.patch(&format!("/channels/{channel}"), json!({ "topic": "Bugs" })).await.ok(204);

    // Every way to write into a channel, also for the owner and administrators.
    for who in [&ann, &bob] {
        let file = who.announce(&channel, "a.txt", 3).await;
        assert_eq!(who.upload(&file, b"abc".to_vec()).await, 204);
        let ways = [
            json!({ "body": "x" }),
            json!({ "file_ids": [file] }),
            json!({ "roll": "d6" }),
            json!({ "body": "x",
                "poll": { "answers": ["a", "b"], "several": false, "minutes": 60 } }),
            free_times::question(free_times::evenings()),
        ];
        for way in ways {
            let refused = who.post_message(&channel, way.clone()).await.ok(403);
            assert_eq!(refused["error"]["code"], "form_only", "{way}");
            assert!(text(&refused["error"]["message"]).contains("update Null9"));
            // Threads stay free.
            let mut reply = way;
            reply["thread_root_id"] = json!(root);
            who.post_message(&channel, reply).await.ok(201);
        }
        let sent = who.post_message(&channel, filled(&form, &[json!("x")])).await.ok(201);
        let reply = json!({ "body": "reply", "thread_root_id": sent["id"] });
        who.post_message(&channel, reply).await.ok(201);
    }
    // Sending again what already arrived before is not a new message.
    ann.post_message(&channel, json!({ "body": "lost", "nonce": nonce })).await.ok(200);

    // It can't be left without any form.
    remove(&ann, &form).await.ok(409);
    only_form(&ann, &channel, false).await.ok(204);
    ann.say(&channel, "free").await;
    remove(&ann, &form).await.ok(204);
    let changes = log_of(&ann, &id, "channel_updated").await;
    let changes: Vec<&Value> = changes.iter().filter_map(|entry| entry.get("form_only")).collect();
    let (on, off) = (json!({ "from": false, "to": true }), json!({ "from": true, "to": false }));
    assert_eq!(changes, [&off, &on]);
}

#[sqlx::test]
async fn managing_messages_is_not_enough_to_take_only_the_form(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    make(&ann, &channel, report()).await.ok(201);
    ann.give_role(&id, &bob, json!(["manage_messages", "arrange_channels"])).await;
    only_form(&bob, &channel, true).await.ok(403);
    ann.give_role(&id, &bob, json!(["manage_channels"])).await;
    only_form(&bob, &channel, true).await.ok(204);
}

/// A new place that stores messages has to look at `form_only` too. Those of a stream are in
/// voice channels, which have no forms. What the server itself and its AI write is no message of a
/// person, and nobody can ask the AI without a form there. The line about a saved copy goes
/// everywhere, because the channel has to learn of it. Those of a game club start a thread, which stays open.
#[test]
fn messages_are_stored_in_known_places_only() {
    let source = concat!(env!("CARGO_MANIFEST_DIR"), "/src");
    let mut found = Vec::new();
    let mut folders = vec![std::path::PathBuf::from(source)];
    while let Some(folder) = folders.pop() {
        for entry in std::fs::read_dir(folder).unwrap() {
            let path = entry.unwrap().path();
            if path.is_dir() {
                folders.push(path);
                continue;
            }
            let code = std::fs::read_to_string(&path).unwrap();
            let code = code.split("#[cfg(test)]").next().unwrap();
            for _ in code.matches("INSERT INTO messages ") {
                found.push(path.file_name().unwrap().to_str().unwrap().to_owned());
            }
        }
    }
    found.sort();
    let known = [
        "answer.rs",
        "clubs.rs",
        "copies.rs",
        "file_versions.rs",
        "messages.rs",
        "messages.rs",
        "streams.rs",
    ];
    assert_eq!(found, known);
}

#[sqlx::test]
async fn a_form_counts_for_slow_mode(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let form = make(&ann, &channel, report()).await.ok(201);
    let slow = json!({ "slow_mode_seconds": 60, "form_only": true });
    ann.patch(&format!("/channels/{channel}"), slow).await.ok(204);
    // One that is wrong does not start the wait.
    assert_eq!(problems(bob.post_message(&channel, filled(&form, &[])).await, &form).len(), 2);
    let good = filled(&form, &[json!("x"), json!("y")]);
    bob.post_message(&channel, good.clone()).await.ok(201);
    assert_eq!(bob.post_message(&channel, good).await.ok(429)["error"]["code"], "slow_mode");
}
