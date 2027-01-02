//! Rules with which a server checks messages by itself.

use null9_server::reports::host;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, Reply, TestServer, text},
    deletion::holding,
};

fn path(server: &str, rest: &str) -> String {
    format!("/servers/{server}/message-rules{rest}")
}

async fn rule(who: &Client, server: &str, kind: &str) -> Value {
    let all = who.get(&path(server, "")).await.ok(200);
    let mut rules = all["rules"].as_array().unwrap().iter();
    rules.find(|rule| rule["kind"] == kind).unwrap().clone()
}

/// Changes only this about a rule, and turns it on unless the changes say otherwise.
async fn try_set(who: &Client, server: &str, kind: &str, changes: Value) -> Reply {
    let mut rule = rule(who, server, kind).await;
    rule["mode"] = json!("on");
    rule.as_object_mut().unwrap().extend(changes.as_object().unwrap().clone());
    who.put(&path(server, &format!("/{kind}")), rule).await
}

pub async fn set(who: &Client, server: &str, kind: &str, changes: Value) -> Value {
    try_set(who, server, kind, changes).await.ok(200)
}

/// Ann owns the server, mo handles reports in it, and bob is an ordinary member.
struct Scene {
    server: TestServer,
    ann: Client,
    mo: Client,
    bob: Client,
    id: String,
    channel: String,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let mo = server.join(&ann, &id, "mo").await;
        let bob = server.join(&ann, &id, "bob").await;
        ann.give_role(&id, &mo, json!(["handle_reports", "manage_messages", "view_log"])).await;
        Self { server, ann, mo, bob, id, channel }
    }

    async fn set(&self, kind: &str, changes: Value) -> Value {
        set(&self.ann, &self.id, kind, changes).await
    }

    async fn say(&self, words: &str) -> Reply {
        self.bob.post_message(&self.channel, json!({ "body": words })).await
    }

    /// What the channel holds, the oldest first.
    async fn bodies(&self) -> Vec<String> {
        let page = self.ann.get(&format!("/channels/{}/messages", self.channel)).await.ok(200);
        page["messages"].as_array().unwrap().iter().map(|m| text(&m["body"])).collect()
    }

    async fn reports(&self, who: &Client) -> Vec<Value> {
        let page = who.get(&format!("/servers/{}/reports", self.id)).await.ok(200);
        page["reports"].as_array().unwrap().clone()
    }

    async fn caught(&self, who: &Client, kind: &str) -> Value {
        who.get(&path(&self.id, &format!("/{kind}/caught"))).await.ok(200)
    }

    async fn new_channel(&self) -> String {
        let body = json!({ "name": "other", "kind": "text" });
        let made = self.ann.post(&format!("/servers/{}/channels", self.id), body).await.ok(201);
        text(&made["id"])
    }

    /// Nobody without a role of their own sees this channel any more.
    async fn hide(&self, channel: &str) {
        let details = self.ann.get(&format!("/servers/{}", self.id)).await.ok(200);
        let everyone = everyone(&details);
        let body = json!({ "deny": ["view_channel"] });
        self.ann.put(&format!("/channels/{channel}/overrides/{everyone}"), body).await.ok(204);
    }
}

/// The role that all members have.
fn everyone(details: &Value) -> String {
    let mut roles = details["roles"].as_array().unwrap().iter();
    text(&roles.find(|role| role["position"] == 0).unwrap()["id"])
}

/// Checks that a rule refused it, with a text that older apps can show, and returns the details.
#[track_caller]
fn held(reply: Reply, rule: &str) -> Value {
    let error = reply.ok(403)["error"].clone();
    assert_eq!((&error["code"], &error["rule"]), (&json!("held_back"), &json!(rule)));
    assert!(text(&error["message"]).ends_with('.'));
    error
}

#[sqlx::test]
async fn a_blocked_word_is_held_back_and_stored_nowhere(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    s.say("darn, before the rule").await.ok(201);
    s.set("words", json!({ "words": ["darn", "free gold*"] })).await;

    let error = held(s.say("oh DÁRN quokka").await, "words");
    assert_eq!(error["word"], "darn");
    assert_eq!(error["moderators_told"], false);
    assert_eq!(error["message"], "Not sent. “darn” is a blocked word on this server.");
    held(s.say("free **gold**en quokka").await, "words");
    s.say("darning socks").await.ok(201);
    assert_eq!(s.bodies().await, ["darn, before the rule", "darning socks"]);
    assert!(holding(&db, &["quokka"]).await.is_empty());
    assert!(s.reports(&s.mo).await.is_empty());

    // Whoever may delete messages is left out, and so is the owner.
    s.mo.say(&s.channel, "darn").await;
    s.ann.say(&s.channel, "darn").await;
}

#[sqlx::test]
async fn changing_a_message_is_no_way_around(db: PgPool) {
    let s = Scene::start(db).await;
    let old = text(&s.say("darn, before the rule").await.ok(201)["id"]);
    let fine = text(&s.say("hello").await.ok(201)["id"]);
    s.set("words", json!({ "words": ["darn"], "tells": true })).await;
    let change = async |id: &str, body: &str| {
        s.bob.patch(&format!("/messages/{id}"), json!({ "body": body })).await
    };
    let error = held(change(&fine, "hello darn").await, "words");
    assert!(text(&error["message"]).starts_with("Not changed."));
    assert_eq!(s.bodies().await, ["darn, before the rule", "hello"]);
    // The moderators see what it would have said, and not that the message did.
    let report = s.reports(&s.mo).await.remove(0);
    assert_eq!((&report["body"], &report["message_id"]), (&json!("hello darn"), &Value::Null));
    change(&fine, "hello again").await.ok(200);
    // What was there before stays, also when nothing about it changes.
    change(&old, "darn, before the rule").await.ok(200);
    held(change(&old, "darn, after the rule").await, "words");
}

#[sqlx::test]
async fn polls_forms_files_threads_and_streams_are_checked_too(db: PgPool) {
    let s = Scene::start(db).await;
    let form = json!({ "name": "A darn form", "fields": [
        { "kind": "line", "name": "darn" }, { "kind": "choice", "name": "x", "choices": ["darn", "no"] }] });
    let made = s.ann.post(&format!("/channels/{}/forms", s.channel), form).await.ok(201);
    s.set("words", json!({ "words": ["darn"] })).await;
    let send = async |body: Value| s.bob.post_message(&s.channel, body).await;

    for (question, answer) in [("Well, darn?", "no"), ("Well?", "oh darn")] {
        let poll = json!({ "answers": ["yes", answer], "several": false, "minutes": 60 });
        held(send(json!({ "body": question, "poll": poll })).await, "words");
    }
    // Only what bob typed counts, and not how someone else named a field.
    let filled = |value: &str| {
        let field = |n: usize| made["fields"][n]["id"].clone();
        json!({ "form": { "id": made["id"], "version": 1, "answers": [
            { "field_id": field(0), "value": value }, { "field_id": field(1), "value": "darn" }] } })
    };
    held(send(filled("oh darn")).await, "words");
    send(filled("fine")).await.ok(201);

    let file = s.bob.announce(&s.channel, "darn cat.png", 1).await;
    assert_eq!(s.bob.upload(&file, vec![1]).await, 204);
    held(send(json!({ "body": "look", "file_ids": [file] })).await, "words");
    // It names nothing of somebody else's file.
    s.ann.say(&s.channel, "x").await;
    let theirs = s.ann.announce(&s.channel, "darn dog.png", 1).await;
    send(json!({ "body": "look", "file_ids": [theirs] })).await.ok(400);

    let root = text(&send(json!({ "body": "a thread" })).await.ok(201)["id"]);
    held(send(json!({ "body": "darn", "thread_root_id": root })).await, "words");
    // Nobody typed what the dice show.
    send(json!({ "roll": "2d6" })).await.ok(201);

    let voice = s.ann.voice_channel(&s.id).await;
    let stream = async |title: &str| {
        let body = json!({ "title": title, "nonce": uuid::Uuid::new_v4() });
        s.bob.post(&format!("/channels/{voice}/streams"), body).await
    };
    held(stream("darn fast").await, "words");
    let running = stream("fast").await.ok(201);
    let message = format!("/messages/{}", text(&running["id"]));
    held(s.bob.patch(&message, json!({ "body": "darn" })).await, "words");
    s.bob.patch(&message, json!({ "body": "faster" })).await.ok(200);
}

#[sqlx::test]
async fn mentions_and_repeats_have_a_most(db: PgPool) {
    let s = Scene::start(db).await;
    s.set("mentions", json!({ "most": 2 })).await;
    let people = |count: u128, rest: &str| {
        let ids = (1..=count).map(|n| format!("<@{}>", uuid::Uuid::from_u128(n)));
        ids.collect::<Vec<_>>().join(" ") + rest
    };
    // The same person twice is one, and nobody mentions themselves.
    s.say(&people(2, &format!(" <@{}> <@{}>", uuid::Uuid::from_u128(1), s.bob.id))).await.ok(201);
    assert_eq!(held(s.say(&people(3, "")).await, "mentions")["most"], 2);

    s.set("repeats", json!({ "most": 2, "minutes": 5 })).await;
    let other = s.new_channel().await;
    let nonce = uuid::Uuid::new_v4();
    let first = json!({ "body": "Buy now!", "nonce": nonce });
    s.bob.post_message(&s.channel, first.clone()).await.ok(201);
    // An app that did not hear back is not someone who repeats themselves.
    for _ in 0..3 {
        s.bob.post_message(&s.channel, first.clone()).await.ok(200);
    }
    let second = text(&s.bob.say(&other, "buy  **now**").await["id"]);
    let error = held(s.say("BUY NOW").await, "repeats");
    assert_eq!((&error["most"], &error["minutes"]), (&json!(2), &json!(5)));
    // Somebody else may say it, and changing another message to it is no way around.
    s.mo.say(&s.channel, "buy now").await;
    let harmless = text(&s.say("harmless").await.ok(201)["id"]);
    let to = json!({ "body": "buy now" });
    held(s.bob.patch(&format!("/messages/{harmless}"), to).await, "repeats");
    // Once one of them says something else, there is room again.
    s.bob.patch(&format!("/messages/{second}"), json!({ "body": "sorry" })).await.ok(200);
    s.say("buy now").await.ok(201);
    held(s.say("buy now").await, "repeats");
}

#[sqlx::test]
async fn links_have_to_wait_until_someone_is_no_longer_new(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    s.set("links", json!({ "days": 3 })).await;
    for link in ["see https://example.org", "skins.example.net", "www.example.museum"] {
        let error = held(s.say(link).await, "links");
        assert!(text(&error["message"]).ends_with("You can in 3 days."));
        assert!(text(&error["link_possible_at"]).ends_with('Z'));
    }
    s.say("no link.at all, e.g. this").await.ok(201);
    s.server.allow_changes_without_event("members").await;
    let joined = "UPDATE members SET joined_at = now() - interval '73 hours' WHERE user_id = $1";
    let bob: uuid::Uuid = s.bob.id.parse().unwrap();
    sqlx::query(joined).bind(bob).execute(&db).await.unwrap();
    s.say("see https://example.org").await.ok(201);
}

#[sqlx::test]
async fn moderators_get_one_entry_for_a_person_and_rule(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    s.set("words", json!({ "words": ["darn"], "tells": true })).await;
    let mut live = s.mo.live(json!({})).await;
    live.next_of("ready").await;
    for number in 0..7 {
        let error = held(s.say(&format!("darn {number}")).await, "words");
        assert_eq!(error["moderators_told"], true);
        assert!(text(&error["message"]).contains("The moderators were told"));
        // One notification for the entry, not for each message.
        assert_eq!(live.next_of("reports_changed").await["is_new"], number == 0);
    }
    let reports = s.reports(&s.mo).await;
    assert_eq!(reports.len(), 1);
    let report = &reports[0];
    assert_eq!((&report["rule"], &report["times"]), (&json!("words"), &json!(7)));
    assert_eq!((&report["body"], &report["is_there"]), (&json!("darn 6"), &json!(false)));
    assert_eq!((&report["reasons"], &report["words"]), (&json!([]), &json!([])));
    assert_eq!(report["user_id"], json!(s.bob.id));
    let messages = report["messages"].as_array().unwrap();
    let bodies: Vec<String> = messages.iter().map(|m| text(&m["body"])).collect();
    assert_eq!(bodies, ["darn 6", "darn 5", "darn 4", "darn 3", "darn 2"]);
    assert!(messages.iter().all(|m| m["was_held"] == true && m["message_id"].is_null()));
    // Bob sees none of it in what he reported himself.
    let sent = s.bob.get(&format!("/servers/{}/reports/sent", s.id)).await.ok(200);
    assert_eq!(sent, json!([]));

    // After an hour, or once someone closed it, a new one starts.
    let hour = "UPDATE reports SET created_at = created_at - interval '61 minutes'";
    sqlx::query(hour).execute(&db).await.unwrap();
    held(s.say("darn").await, "words");
    let code = text(&s.reports(&s.mo).await[0]["code"]);
    let close = json!({ "outcome": "acted" });
    s.mo.post(&format!("/servers/{}/reports/{code}/close", s.id), close).await.ok(204);
    held(s.say("darn").await, "words");
    assert_eq!(s.reports(&s.mo).await.len(), 2);
    assert!(!holding(&db, &["darn"]).await.contains("log.details"));
}

#[sqlx::test]
async fn a_rule_can_tell_moderators_and_let_the_message_through(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    s.set("words", json!({ "words": ["darn"], "holds": false, "tells": true })).await;
    let file = s.bob.announce(&s.channel, "cat.png", 3).await;
    assert_eq!(s.bob.upload(&file, vec![1, 2, 3]).await, 204);
    let body = json!({ "body": "a darn cat", "file_ids": [file] });
    let sent = text(&s.bob.post_message(&s.channel, body).await.ok(201)["id"]);
    let report = s.reports(&s.mo).await.remove(0);
    assert_eq!((&report["message_id"], &report["is_there"]), (&json!(sent), &json!(true)));
    assert_eq!(report["messages"][0]["was_held"], false);
    assert_eq!(report["messages"][0]["files"], json!(["cat.png"]));
    assert_eq!(report["files"][0]["id"], json!(file));

    // It can be hidden and shown again with its file, like any other.
    let of = |rest: &str| format!("/servers/{}/reports/{}{rest}", s.id, text(&report["code"]));
    s.mo.put(&of("/hidden"), json!({})).await.ok(204);
    assert!(s.bodies().await.is_empty());
    // The next one doesn't take the place of the one that is hidden.
    s.say("darn again").await.ok(201);
    assert_eq!(s.reports(&s.mo).await.len(), 2);
    s.mo.delete(&of("/hidden")).await.ok(204);
    assert_eq!(s.bodies().await, ["a darn cat", "darn again"]);
    assert_eq!(s.bob.get(&format!("/files/{file}")).await.status, 200);

    // Somebody who reports the same message makes an entry of their own.
    let why = json!({ "message_id": sent, "reason": "spam" });
    s.ann.post(&format!("/servers/{}/reports", s.id), why).await.ok(201);
    assert_eq!(s.reports(&s.mo).await.len(), 3);

    // Whoever runs the machine reads what the rule found.
    let why = json!({ "reason": "harm_to_child" });
    s.mo.post(&of("/pass-on"), why).await.ok(204);
    let shown = host::read(&db, &text(&report["code"])).await.unwrap();
    assert!(shown.contains("the rule words, 1 times") && shown.contains("a darn cat"), "{shown}");
    assert!(!shown.contains("Reported by"));
}

#[sqlx::test]
async fn a_hidden_channel_has_an_entry_of_its_own(db: PgPool) {
    let s = Scene::start(db).await;
    let secret = s.new_channel().await;
    s.hide(&secret).await;
    let allow = json!({ "allow": ["view_channel"] });
    let here = format!("/channels/{secret}/overrides/members/{}", s.bob.id);
    s.ann.put(&here, allow).await.ok(204);
    s.set("words", json!({ "words": ["darn"], "tells": true })).await;

    let mut live = s.mo.live(json!({})).await;
    live.next_of("ready").await;
    held(s.bob.post_message(&secret, json!({ "body": "secret darn" })).await, "words");
    held(s.say("open darn").await, "words");
    assert_eq!(live.next_of("reports_changed").await["is_new"], true);
    let bodies = |reports: Vec<Value>| -> Vec<String> {
        reports.iter().map(|report| text(&report["body"])).collect()
    };
    assert_eq!(bodies(s.reports(&s.mo).await), ["open darn"]);
    assert_eq!(bodies(s.reports(&s.ann).await), ["open darn", "secret darn"]);
}

#[sqlx::test]
async fn the_third_time_ends_in_a_timeout(db: PgPool) {
    let s = Scene::start(db).await;
    s.set("words", json!({ "words": ["darn"], "timeout_minutes": 10 })).await;
    for _ in 0..2 {
        assert_eq!(held(s.say("darn").await, "words")["timed_out_until"], Value::Null);
    }
    let error = held(s.say("darn").await, "words");
    assert!(error["timed_out_until"].is_string());
    assert!(text(&error["message"]).contains("you can't write for 10 minutes"));
    assert_eq!(s.say("hello").await.ok(403)["error"]["code"], "forbidden");

    let details = async || s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details().await["timed_out_by_rule"], "words");
    let timeouts = s.ann.get(&format!("/servers/{}/timeouts", s.id)).await.ok(200);
    assert_eq!((&timeouts[0]["rule"], &timeouts[0]["given_by"]), (&json!("words"), &Value::Null));
    let log = s.ann.get(&format!("/servers/{}/log", s.id)).await.ok(200);
    let entry = &log["entries"][0];
    assert_eq!((&entry["action"], &entry["by_server"]), (&json!("timeout_given"), &json!(true)));
    assert_eq!((&entry["user_id"], &entry["details"]["rule"]), (&json!(s.bob.id), &json!("words")));

    // Once a person gives one instead, it is theirs.
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    assert_eq!(s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200)["rule"], Value::Null);
    assert_eq!(details().await["timed_out_by_rule"], Value::Null);
    s.ann.delete(&timeout).await.ok(204);
    // The count starts anew.
    assert_eq!(held(s.say("darn").await, "words")["timed_out_until"], Value::Null);
}

#[sqlx::test]
async fn a_rule_times_out_only_whom_its_maker_could(db: PgPool) {
    let s = Scene::start(db).await;
    let may = json!(["set_message_rules", "time_out_members"]);
    let low = s.server.join(&s.ann, &s.id, "low").await;
    let low_role = s.ann.give_role(&s.id, &low, may).await;
    let high = s.server.join(&s.ann, &s.id, "high").await;
    let high_role = s.ann.give_role(&s.id, &high, json!([])).await;
    let roles = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200)["roles"].clone();
    let position = |id: &str| {
        let mut roles = roles.as_array().unwrap().iter();
        roles.find(|role| role["id"] == id).unwrap()["position"].as_i64().unwrap()
    };
    let top = json!({ "position": position(&low_role).max(position(&high_role)) });
    s.ann.patch(&format!("/servers/{}/roles/{high_role}", s.id), top).await.ok(200);

    let rule = json!({ "words": ["darn"], "timeout_minutes": 10 });
    set(&low, &s.id, "words", rule.clone()).await;
    let third = async |who: &Client| {
        let mut last = Value::Null;
        for _ in 0..3 {
            let reply = who.post_message(&s.channel, json!({ "body": "darn" })).await;
            last = held(reply, "words")["timed_out_until"].clone();
        }
        last
    };
    assert_eq!(third(&high).await, Value::Null);
    assert!(third(&s.bob).await.is_string());
    // The owner ranks above everyone.
    s.set("words", rule).await;
    assert!(third(&high).await.is_string());
    s.ann.delete(&format!("/servers/{}/timeouts/{}", s.id, high.id)).await.ok(204);
    // Nobody may time out the people of a role that says so.
    let role = format!("/servers/{}/roles/{high_role}", s.id);
    s.ann.patch(&role, json!({ "protection": { "time_out": [] } })).await.ok(200);
    assert_eq!(third(&high).await, Value::Null);
}

#[sqlx::test]
async fn a_rule_leaves_out_channels_groups_and_roles(db: PgPool) {
    let s = Scene::start(db).await;
    let servers = format!("/servers/{}", s.id);
    let group = async |body: Value| {
        text(&s.ann.post(&format!("{servers}/groups"), body).await.ok(201)["id"])
    };
    let outer = group(json!({ "name": "outer" })).await;
    let inner = group(json!({ "name": "inner", "parent_id": outer })).await;
    let inside = s.new_channel().await;
    s.ann.patch(&format!("/channels/{inside}"), json!({ "group_id": inner })).await.ok(204);
    let other = s.new_channel().await;
    let darn =
        async |channel: &str| s.bob.post_message(channel, json!({ "body": "darn" })).await.status;
    let leave_out =
        async |what: Value| s.set("words", json!({ "words": ["darn"], "left_out": what })).await;
    let saved = leave_out(json!({ "channels": [other], "groups": [outer] })).await;
    assert_eq!(saved["left_out"], json!({ "channels": [other], "groups": [outer], "roles": [] }));
    assert_eq!([darn(&s.channel).await, darn(&other).await, darn(&inside).await], [403, 201, 201]);
    let role = s.ann.give_role(&s.id, &s.bob, json!([])).await;
    leave_out(json!({ "roles": [role] })).await;
    assert_eq!([darn(&s.channel).await, darn(&other).await], [201, 201]);
    leave_out(json!({})).await;
    assert_eq!([darn(&s.channel).await, darn(&inside).await], [403, 403]);

    // Everyone is no role to leave out, and nothing from another server is.
    let details = s.ann.get(&servers).await.ok(200);
    let (_, foreign) = s.ann.create_server().await;
    for what in [json!({ "roles": [everyone(&details)] }), json!({ "channels": [foreign] })] {
        try_set(&s.ann, &s.id, "words", json!({ "left_out": what })).await.ok(409);
    }
}

#[sqlx::test]
async fn a_hidden_channel_that_is_left_out_stays_so(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let cy = s.server.join(&s.ann, &s.id, "cy").await;
    s.ann.give_role(&s.id, &cy, json!(["set_message_rules"])).await;
    let secret = s.new_channel().await;
    s.hide(&secret).await;
    let left_out = json!({ "channels": [secret] });
    s.set("words", json!({ "words": ["darn"], "left_out": left_out })).await;

    assert_eq!(rule(&cy, &s.id, "words").await["left_out"]["channels"], json!([]));
    let saved = set(&cy, &s.id, "words", json!({ "words": ["darn", "heck"] })).await;
    assert_eq!(saved["left_out"]["channels"], json!([]));
    assert_eq!(rule(&s.ann, &s.id, "words").await["left_out"]["channels"], json!([secret]));
    // Naming it is answered as if it did not exist.
    try_set(&cy, &s.id, "words", json!({ "left_out": left_out })).await.ok(409);

    // The log says that something changed, but neither a word nor a channel.
    let details: Vec<Value> = sqlx::query_scalar(
        "SELECT details FROM log WHERE action = 'message_rule_changed' ORDER BY id",
    )
    .fetch_all(&db)
    .await
    .unwrap();
    let first = json!({ "rule": "words", "mode": { "from": "off", "to": "on" }, "words_added": 1,
        "left_out_changed": true });
    assert_eq!(details, [first, json!({ "rule": "words", "words_added": 1 })]);
}

#[sqlx::test]
async fn trying_a_rule_out_changes_nothing_for_anyone(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let cy = s.server.join(&s.ann, &s.id, "cy").await;
    s.ann.give_role(&s.id, &cy, json!(["set_message_rules"])).await;
    let secret = s.new_channel().await;
    let trial = json!({ "mode": "trial", "words": ["darn"], "tells": true, "timeout_minutes": 5 });
    assert!(s.set("words", trial.clone()).await["trial_since"].is_string());

    let first = text(&s.say("darn quokka").await.ok(201)["id"]);
    s.say("hello").await.ok(201);
    s.bob.say(&secret, "darn secret").await;
    let fixed = text(&s.say("darn typo").await.ok(201)["id"]);
    let late = text(&s.say("hi").await.ok(201)["id"]);
    s.bob.patch(&format!("/messages/{late}"), json!({ "body": "darn it" })).await.ok(200);
    s.hide(&secret).await;
    assert!(s.reports(&s.ann).await.is_empty());
    // Only the message itself has its text.
    let places: Vec<String> = holding(&db, &["quokka"]).await.into_iter().collect();
    assert_eq!(places, ["messages.body", "messages.search"]);

    let bodies = |caught: &Value| -> Vec<String> {
        caught["messages"].as_array().unwrap().iter().map(|m| text(&m["body"])).collect()
    };
    let all = s.caught(&s.ann, "words").await;
    assert_eq!((bodies(&all).len(), &all["count"]), (4, &json!(4)));
    // What cy can't see is not counted either.
    let some = s.caught(&cy, "words").await;
    assert_eq!(bodies(&some), ["darn it", "darn typo", "darn quokka"]);
    assert_eq!((&some["count"], &some["has_more"]), (&json!(3), &json!(false)));
    let seq = &some["messages"][1]["seq"];
    let page = cy.get(&path(&s.id, &format!("/words/caught?before={seq}"))).await.ok(200);
    assert_eq!((bodies(&page), &page["count"]), (vec!["darn quokka".to_owned()], &json!(3)));

    // A message leaves the list when it is deleted, or no longer says it.
    s.bob.delete(&format!("/messages/{first}")).await.ok(204);
    s.bob.patch(&format!("/messages/{fixed}"), json!({ "body": "typo" })).await.ok(200);
    assert_eq!(bodies(&s.caught(&cy, "words").await), ["darn it"]);
    // Nothing is kept for longer than the list shows.
    let week = "UPDATE message_rule_catches SET caught_at = caught_at - interval '169 hours'";
    sqlx::query(week).execute(&db).await.unwrap();
    assert_eq!(s.caught(&s.ann, "words").await["count"], 0);
    null9_server::events::clean_up_once(&db).await.unwrap();
    let left = "SELECT count(*) FROM message_rule_catches";
    assert_eq!(sqlx::query_scalar::<_, i64>(left).fetch_one(&db).await.unwrap(), 0);

    // Changing the rule empties it, because it no longer fits.
    s.say("darn").await.ok(201);
    assert_eq!(s.caught(&s.ann, "words").await["count"], 1);
    s.set("words", trial).await;
    assert_eq!(s.caught(&s.ann, "words").await["count"], 0);
}

#[sqlx::test]
async fn a_rule_is_checked_before_it_is_saved(db: PgPool) {
    let s = Scene::start(db).await;
    let rules = s.ann.get(&path(&s.id, "")).await.ok(200);
    let rules = rules["rules"].as_array().unwrap();
    let kinds: Vec<&Value> = rules.iter().map(|rule| &rule["kind"]).collect();
    assert_eq!(kinds, ["words", "links", "mentions", "repeats"]);
    assert!(rules.iter().all(|r| r["mode"] == "off" && r["holds"] == true && r["version"] == 0));
    assert_eq!((&rules[1]["days"], &rules[2]["most"]), (&json!(3), &json!(5)));
    assert_eq!((&rules[3]["most"], &rules[3]["minutes"]), (&json!(3), &json!(5)));
    assert!(rules[1].get("words").is_none() && rules[0].get("most").is_none());

    for (kind, bad) in [
        ("words", json!({ "holds": false })),
        ("words", json!({ "timeout_minutes": 1441 })),
        ("words", json!({ "timeout_minutes": 0 })),
        ("words", json!({ "words": ["a*b"] })),
        ("links", json!({ "days": 0 })),
        ("links", json!({ "days": null })),
        ("mentions", json!({ "most": 51 })),
        ("repeats", json!({ "minutes": 61 })),
    ] {
        try_set(&s.ann, &s.id, kind, bad).await.ok(400);
    }
    let reply = try_set(&s.ann, &s.id, "words", json!({ "words": ["fine", "", "ab*"] })).await;
    let message = text(&reply.ok(400)["error"]["message"]);
    assert_eq!(message, "Line 3 needs at least 3 letters before the star.");
    s.ann.put(&path(&s.id, "/nothing"), json!({})).await.ok(404);

    // Nobody overwrites what they have not seen.
    let old = rule(&s.ann, &s.id, "links").await;
    assert_eq!(s.set("links", json!({ "days": 5 })).await["version"], 1);
    let reply = s.ann.put(&path(&s.id, "/links"), old).await;
    assert_eq!(reply.ok(409)["error"]["code"], "conflict");
}

#[sqlx::test]
async fn setting_rules_takes_a_permission(db: PgPool) {
    let s = Scene::start(db).await;
    for who in [&s.bob, &s.mo] {
        who.get(&path(&s.id, "")).await.ok(403);
        who.get(&path(&s.id, "/words/caught")).await.ok(403);
        let rule = rule(&s.ann, &s.id, "words").await;
        who.put(&path(&s.id, "/words"), rule).await.ok(403);
    }
    let eve = s.server.admin("eve").await;
    eve.get(&path(&s.id, "")).await.ok(404);

    // It is not enough for a rule that times people out.
    let cy = s.server.join(&s.ann, &s.id, "cy").await;
    s.ann.give_role(&s.id, &cy, json!(["set_message_rules"])).await;
    let rule = json!({ "words": ["darn"], "timeout_minutes": 30 });
    try_set(&cy, &s.id, "words", rule.clone()).await.ok(403);
    set(&cy, &s.id, "words", json!({ "words": ["darn"] })).await;
    let may = json!({ "name": "Short", "permissions": ["time_out_members"],
        "limits": { "timeout_minutes": 10 } });
    let role = s.ann.post(&format!("/servers/{}/roles", s.id), may).await.ok(201);
    let held = format!("/servers/{}/members/{}/roles/{}", s.id, cy.id, text(&role["id"]));
    s.ann.put(&held, Value::Null).await.ok(204);
    try_set(&cy, &s.id, "words", rule).await.ok(403);
    set(&cy, &s.id, "words", json!({ "timeout_minutes": 10 })).await;
}

#[sqlx::test]
async fn a_held_message_starts_no_slow_mode(db: PgPool) {
    let s = Scene::start(db).await;
    s.set("words", json!({ "words": ["darn"], "tells": true })).await;
    let slow = json!({ "slow_mode_seconds": 60 });
    s.ann.patch(&format!("/channels/{}", s.channel), slow).await.ok(204);
    held(s.say("darn").await, "words");
    s.say("hello").await.ok(201);
    // Waiting comes first, and counts for no rule.
    assert_eq!(s.say("darn").await.ok(429)["error"]["code"], "slow_mode");
    assert_eq!(s.reports(&s.mo).await[0]["times"], 1);
}

/// A new place that stores messages has to ask the rules first.
#[test]
fn every_place_that_stores_messages_asks_the_rules() {
    // A test in `forms.rs` fails if there is another one.
    for code in [include_str!("../../src/messages.rs"), include_str!("../../src/streams.rs")] {
        let (before, _) = code.split_once("INSERT INTO messages ").unwrap();
        assert!(before.contains("message_rules::check("));
    }
}

/// Prints how long sending takes without a rule and with 1,000 blocked words. Run it with
/// `cargo test --release --test api a_thousand -- --ignored --nocapture`.
#[sqlx::test]
#[ignore = "only measures"]
async fn a_thousand_blocked_words_take_no_noticeable_time(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let long = "a message that holds nothing bad ".repeat(7_900 / 33);
    let mut people = Vec::new();
    for number in 0..15 {
        people.push(s.server.join(&s.ann, &s.id, &format!("p{number}")).await);
    }
    for (name, body) in [("short", "see you tonight at eight"), ("8,000 characters", &long)] {
        for words in [0, 1_000] {
            let list: Vec<String> = (0..words).map(|n| format!("blocked{n} phrase{n}*")).collect();
            let mode = if words == 0 { "off" } else { "on" };
            s.set("words", json!({ "mode": mode, "words": list })).await;
            let mut times = Vec::new();
            // A few from each and a rest, or the limit on messages gets in the way.
            tokio::time::sleep(std::time::Duration::from_secs(7)).await;
            for person in &people {
                for _ in 0..13 {
                    let start = std::time::Instant::now();
                    person.say(&s.channel, body).await;
                    times.push(start.elapsed());
                }
            }
            times.sort();
            let at = |percent: usize| times[times.len() * percent / 100];
            println!("{name}, {words} words: median {:?}, 95% {:?}", at(50), at(95));
        }
    }
}
