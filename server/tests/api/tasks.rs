//! The tasks of a text channel.

use crate::common::{Client, Live, Reply, TestServer, text};
use serde_json::{Value, json};
use sqlx::{PgPool, raw_sql};
use uuid::Uuid;

async fn make(who: &Client, channel: &str, body: Value) -> Reply {
    who.post(&format!("/channels/{channel}/tasks"), body).await
}

/// Changes a task as someone who has just looked at it.
async fn change(who: &Client, task: &str, mut body: Value) -> Reply {
    body["version"] = show(who, task).await["version"].clone();
    send(who, task, body).await
}

async fn send(who: &Client, task: &str, body: Value) -> Reply {
    who.patch(&format!("/tasks/{task}"), body).await
}

async fn show(who: &Client, task: &str) -> Value {
    who.get(&format!("/tasks/{task}")).await.ok(200)
}

async fn titles(who: &Client, path: &str) -> Vec<String> {
    let list = who.get(path).await.ok(200);
    list["tasks"].as_array().unwrap().iter().map(|task| text(&task["title"])).collect()
}

async fn open(who: &Client, channel: &str) -> Vec<String> {
    titles(who, &format!("/channels/{channel}/tasks")).await
}

async fn done(who: &Client, channel: &str) -> Vec<String> {
    titles(who, &format!("/channels/{channel}/tasks/done")).await
}

/// The next message of a kind, after those about the channel.
async fn told(live: &mut Live, kind: &str) -> Value {
    loop {
        let next = live.next().await;
        if next["type"] != "event" {
            assert_eq!(next["type"], kind, "{next}");
            return next;
        }
    }
}

async fn except(ann: &Client, channel: &str, who: &Client, deny: Value) {
    let own = format!("/channels/{channel}/overrides/members/{}", who.id);
    ann.put(&own, json!({ "deny": deny })).await.ok(204);
}

#[sqlx::test]
async fn a_task_can_be_made_changed_done_and_opened_again(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let details = bob.get(&format!("/servers/{id}")).await.ok(200);
    assert_eq!(details["has_tasks"], true);

    let message = text(&bob.say(&channel, "the back door is stuck").await["id"]);
    let body =
        json!({ "title": " Fix the back door ", "message_id": message, "due": "2027-01-02" });
    let task = make(&ann, &channel, body).await.ok(201);
    assert_eq!(task["title"], "Fix the back door");
    assert_eq!((&task["message_id"], &task["due"]), (&json!(message), &json!("2027-01-02")));
    assert_eq!((&task["made_by"], &task["made_by_name"]), (&json!(ann.id), &json!("ann")));
    assert_eq!((&task["assigned_to"], &task["done_at"]), (&Value::Null, &Value::Null));
    make(&bob, &channel, json!({ "title": "Second" })).await.ok(201);
    assert_eq!(open(&bob, &channel).await, ["Fix the back door", "Second"]);

    // Anyone who may write there can do all of this.
    let task = text(&task["id"]);
    let taken = change(&bob, &task, json!({ "assigned_to": bob.id })).await.ok(200);
    assert_eq!((&taken["assigned_to_name"], &taken["is_new"]), (&json!("bob"), &json!(false)));
    let edited = change(&bob, &task, json!({ "title": "Oil it", "due": null })).await.ok(200);
    assert_eq!((&edited["title"], &edited["due"]), (&json!("Oil it"), &Value::Null));
    assert_eq!(edited["assigned_to"], json!(bob.id), "what is left out stays");
    // The same again is no change.
    let same = change(&bob, &task, json!({ "title": "Oil it" })).await.ok(200);
    assert_eq!(same["version"], edited["version"]);
    let finished = change(&bob, &task, json!({ "done": true })).await.ok(200);
    assert!(finished["done_at"].is_string());
    assert_eq!(open(&ann, &channel).await, ["Second"]);
    assert_eq!(done(&ann, &channel).await, ["Oil it"]);
    change(&ann, &task, json!({ "title": "Other" })).await.ok(409);
    change(&ann, &task, json!({ "done": false })).await.ok(200);
    assert_eq!(open(&ann, &channel).await, ["Oil it", "Second"]);
    assert!(done(&ann, &channel).await.is_empty());

    let shown = show(&ann, &task).await;
    let history: Vec<_> = shown["history"]
        .as_array()
        .unwrap()
        .iter()
        .map(|c| (text(&c["what"]), text(&c["changed_by_name"]), c["person_id"].clone()))
        .collect();
    let entry = |what: &str, by: &str, person: Value| (what.to_owned(), by.to_owned(), person);
    assert_eq!(
        history,
        [
            entry("made", "ann", Value::Null),
            entry("given", "bob", json!(bob.id)),
            entry("title", "bob", Value::Null),
            entry("due", "bob", Value::Null),
            entry("done", "bob", Value::Null),
            entry("reopened", "ann", Value::Null),
        ]
    );
    assert!(!shown["history"].to_string().contains("door"));
    // None of it is in the log of the server.
    let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
    assert!(!log.to_string().contains("task"));
}

#[sqlx::test]
async fn two_changes_at_once_do_not_overwrite_each_other(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let task = make(&ann, &channel, json!({ "title": "x" })).await.ok(201);
    let (id, version) = (text(&task["id"]), &task["version"]);
    let (one, other) = tokio::join!(
        send(&ann, &id, json!({ "version": version, "title": "from ann" })),
        send(&bob, &id, json!({ "version": version, "title": "from bob" })),
    );
    let mut statuses = [one.status, other.status];
    statuses.sort();
    assert_eq!(statuses, [200, 409]);
    let winner = if one.status == 200 { "from ann" } else { "from bob" };
    assert_eq!(open(&ann, &channel).await, [winner]);
    // Not even for something else in the task.
    send(&bob, &id, json!({ "version": version, "due": "2027-01-02" })).await.ok(409);
    // Without the version, nobody can tell.
    send(&bob, &id, json!({ "title": "y" })).await.ok(400);
}

#[sqlx::test]
async fn only_people_who_see_the_channel_see_tasks_or_get_one(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let body = json!({ "title": "secret plan", "assigned_to": bob.id });
    let task = text(&make(&ann, &channel, body).await.ok(201)["id"]);
    assert_eq!(titles(&bob, "/me/tasks").await, ["secret plan"]);

    except(&ann, &channel, &bob, json!(["view_channel"])).await;
    assert!(titles(&bob, "/me/tasks").await.is_empty());
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    change(&ann, &task, json!({ "title": "secret two" })).await.ok(200);
    for person in [&bob, &eve] {
        for path in ["tasks", "tasks/done"] {
            person.get(&format!("/channels/{channel}/{path}")).await.ok(404);
        }
        person.get(&format!("/tasks/{task}")).await.ok(404);
        make(person, &channel, json!({ "title": "x" })).await.ok(404);
        for body in [json!({ "done": true }), json!({ "assigned_to": null })] {
            let mut body = body;
            body["version"] = json!(2);
            send(person, &task, body).await.ok(404);
        }
        // Neither can be given one.
        let body = json!({ "title": "x", "assigned_to": person.id });
        make(&ann, &channel, body).await.ok(409);
    }
    change(&ann, &task, json!({ "assigned_to": null })).await.ok(200);
    change(&ann, &task, json!({ "assigned_to": bob.id })).await.ok(409);
    change(&ann, &task, json!({ "assigned_to": Uuid::new_v4() })).await.ok(409);
    // Bob's app heard nothing of the change that he may not see.
    ann.patch(&format!("/servers/{id}"), json!({ "name": "New" })).await.ok(204);
    // Only that the task that he had is not his any more.
    let gone = live.next_of("task_seen").await;
    assert_eq!(gone, json!({ "type": "task_seen", "task_id": task }));
    let next = live.next_of("event").await;
    assert_eq!(next["kind"], "server_updated", "{next}");
}

#[sqlx::test]
async fn whoever_may_only_read_can_still_hand_a_task_back(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    for reader in [&bob, &cat] {
        except(&ann, &channel, reader, json!(["send_messages"])).await;
    }
    let body = json!({ "title": "x", "assigned_to": bob.id });
    let task = text(&make(&ann, &channel, body).await.ok(201)["id"]);
    make(&bob, &channel, json!({ "title": "y" })).await.ok(403);
    for body in [
        json!({ "done": true }),
        json!({ "title": "y" }),
        json!({ "assigned_to": cat.id }),
        json!({ "assigned_to": null, "done": true }),
    ] {
        change(&bob, &task, body).await.ok(403);
    }
    change(&cat, &task, json!({ "assigned_to": null })).await.ok(403);
    let freed = change(&bob, &task, json!({ "assigned_to": null })).await.ok(200);
    assert_eq!(freed["assigned_to"], Value::Null);
    change(&bob, &task, json!({ "assigned_to": bob.id })).await.ok(403);
}

#[sqlx::test]
async fn the_person_is_told_once_on_every_device(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    let mut phone = bob.quiet().await;
    let first = phone.next().await;
    assert_eq!(first, json!({ "notices": [] }));

    let body = json!({ "title": "x", "assigned_to": bob.id });
    let task = text(&make(&ann, &channel, body).await.ok(201)["id"]);
    let news = told(&mut live, "task_given").await;
    assert_eq!((&news["task_id"], &news["channel_id"]), (&json!(task), &json!(channel)));
    assert_eq!(news["server_id"], json!(id));
    let notice = phone.next().await["tasks"][0].clone();
    assert_eq!((&notice["task_id"], &notice["title"]), (&json!(task), &json!("x")));
    assert_eq!(notice["given_by_name"], "ann");
    // Whoever was away finds it here.
    let mine = bob.get("/me/tasks").await.ok(200);
    assert_eq!(mine["tasks"][0]["is_new"], true);
    assert_eq!(show(&ann, &task).await["is_new"], false, "nobody else is told that");

    // A new title tells nobody again, but the phone shows the right one.
    change(&ann, &task, json!({ "title": "y" })).await.ok(200);
    assert_eq!(phone.next().await["tasks"][0]["title"], "y");
    // Nobody can do this for someone else.
    ann.put(&format!("/tasks/{task}/seen"), Value::Null).await.ok(204);
    assert_eq!(show(&bob, &task).await["is_new"], true);
    for _ in 0..2 {
        bob.put(&format!("/tasks/{task}/seen"), Value::Null).await.ok(204);
    }
    assert_eq!(show(&bob, &task).await["is_new"], false);
    assert_eq!(told(&mut live, "task_seen").await["task_id"], json!(task));
    assert_eq!(phone.next().await, json!({ "notices": [] }));

    // Taking one yourself tells you nothing.
    let own = text(&make(&bob, &channel, json!({ "title": "own" })).await.ok(201)["id"]);
    change(&bob, &own, json!({ "assigned_to": bob.id })).await.ok(200);
    assert_eq!(show(&bob, &own).await["is_new"], false);
    ann.say(&channel, "end").await;
    loop {
        let next = live.next().await;
        assert!(next["type"] != "task_given" && next["type"] != "task_seen", "{next}");
        if next["kind"] == "message_created" {
            break;
        }
    }
}

#[sqlx::test]
async fn a_phone_stays_quiet_where_its_owner_wants_that(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let body = json!({ "title": "x", "assigned_to": bob.id });
    make(&ann, &channel, body).await.ok(201);
    let notices = async || bob.quiet().await.next().await["tasks"].clone();
    assert_eq!(notices().await.as_array().unwrap().len(), 1);
    let level = format!("/channels/{channel}/notifications");
    bob.put(&level, json!({ "level": "nothing" })).await.ok(204);
    assert_eq!(notices().await, Value::Null);
    bob.put(&level, json!({ "level": null })).await.ok(204);
    for path in [format!("/servers/{id}/notifications/mute"), format!("{level}/mute")] {
        bob.put(&path, json!({ "on": true })).await.ok(204);
        assert_eq!(notices().await, Value::Null);
        bob.put(&path, json!({ "on": false })).await.ok(204);
    }
    assert_eq!(notices().await.as_array().unwrap().len(), 1);
    bob.put("/me/do-not-disturb", json!({ "on": true })).await.ok(204);
    assert_eq!(notices().await, Value::Null);
    bob.put("/me/do-not-disturb", json!({ "on": false })).await.ok(204);
    except(&ann, &channel, &bob, json!(["view_channel"])).await;
    assert_eq!(notices().await, Value::Null);
}

#[sqlx::test]
async fn a_task_from_someone_blocked_tells_nobody(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let block = format!("/me/blocks/{}", cat.id);
    bob.put(&block, Value::Null).await.ok(204);
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;

    // Neither with a new task nor with one that was there. Cat learns nothing of the block.
    let body = json!({ "title": "x", "assigned_to": bob.id });
    let task = make(&cat, &channel, body).await.ok(201);
    assert_eq!(task["assigned_to"], json!(bob.id));
    let other = text(&make(&cat, &channel, json!({ "title": "y" })).await.ok(201)["id"]);
    change(&cat, &other, json!({ "assigned_to": bob.id })).await.ok(200);
    assert_eq!(bob.quiet().await.next().await, json!({ "notices": [] }));
    // It stands in the list all the same.
    assert_eq!(bob.get("/me/tasks").await.ok(200)["tasks"][0]["is_new"], true);

    // Whoever else gives one is heard. It is the first that the person is told of.
    let body = json!({ "title": "z", "assigned_to": bob.id });
    let heard = text(&make(&ann, &channel, body).await.ok(201)["id"]);
    assert_eq!(told(&mut live, "task_given").await["task_id"], json!(heard));
    let shown = bob.quiet().await.next().await["tasks"].clone();
    assert_eq!((shown.as_array().unwrap().len(), &shown[0]["task_id"]), (1, &json!(heard)));
}

#[sqlx::test]
async fn a_moderator_can_delete_a_task_and_the_log_says_so(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let body = json!({ "title": "secret words", "assigned_to": cat.id });
    let task = text(&make(&bob, &channel, body).await.ok(201)["id"]);
    let path = format!("/tasks/{task}");
    // Not even whoever made it, and nobody learns of one that they can't see.
    bob.delete(&path).await.ok(403);
    except(&ann, &channel, &bob, json!(["view_channel"])).await;
    bob.delete(&path).await.ok(404);

    let mut live = cat.live(json!({})).await;
    live.next_of("ready").await;
    let mut phone = cat.quiet().await;
    assert_eq!(phone.next().await["tasks"][0]["task_id"], json!(task));
    ann.delete(&path).await.ok(204);
    assert_eq!(told(&mut live, "task_seen").await["task_id"], json!(task));
    assert_eq!(phone.next().await, json!({ "notices": [] }));
    ann.delete(&path).await.ok(404);
    ann.get(&path).await.ok(404);
    assert!(open(&ann, &channel).await.is_empty());

    let log = ann.get(&format!("/servers/{id}/log?action=task_deleted")).await.ok(200);
    let entry = &log["entries"][0];
    assert_eq!((&entry["actor_id"], &entry["user_id"]), (&json!(ann.id), &json!(bob.id)));
    assert_eq!(entry["channel_id"], json!(channel));
    assert_eq!(log["entries"].as_array().unwrap().len(), 1);
    assert!(!log.to_string().contains("secret"));

    // A done one goes as well.
    let old = text(&make(&cat, &channel, json!({ "title": "old" })).await.ok(201)["id"]);
    change(&cat, &old, json!({ "done": true })).await.ok(200);
    ann.delete(&format!("/tasks/{old}")).await.ok(204);
    assert!(done(&ann, &channel).await.is_empty());
}

#[sqlx::test]
async fn others_hear_of_changes_live_and_nothing_becomes_unread(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    let task = text(&make(&ann, &channel, json!({ "title": "x" })).await.ok(201)["id"]);
    change(&ann, &task, json!({ "done": true })).await.ok(200);
    for _ in 0..2 {
        let event = live.next_of("event").await;
        assert_eq!(event["kind"], "task_changed");
        assert_eq!((&event["channel_id"], &event["task_id"]), (&json!(channel), &json!(task)));
        assert!(event["user_id"].is_null() && event["message"].is_null(), "{event}");
    }
    let details = bob.get(&format!("/servers/{id}")).await.ok(200);
    let channels = details["channels"].as_array().unwrap();
    let shown = channels.iter().find(|c| c["id"] == json!(channel)).unwrap();
    assert_eq!(shown["unread"], 0);
}

#[sqlx::test]
async fn deleting_the_message_takes_its_words_out(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = text(&bob.say(&channel, "my number is 555 0100 123").await["id"]);
    let from = |title: &str| json!({ "title": title, "message_id": message });
    let copied = text(&make(&ann, &channel, from("Number is 555-0100-123")).await.ok(201)["id"]);
    let own = text(&make(&ann, &channel, from("Call Bob")).await.ok(201)["id"]);
    // The words stay copied after the message was edited, also in a longer title.
    let edited = json!({ "body": "never mind" });
    bob.patch(&format!("/messages/{message}"), edited).await.ok(200);
    let longer = json!({ "title": "Write down: number is 555-0100-123" });
    change(&ann, &copied, longer).await.ok(200);
    // This one lost them.
    let cleaned = text(&make(&ann, &channel, from("never mind that")).await.ok(201)["id"]);
    change(&ann, &cleaned, json!({ "title": "Tidy up" })).await.ok(200);
    let other = text(&make(&ann, &channel, json!({ "title": "never mind" })).await.ok(201)["id"]);

    let version = show(&ann, &copied).await["version"].clone();
    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;
    bob.delete(&format!("/messages/{message}")).await.ok(204);
    let mut changed = Vec::new();
    while changed.len() < 3 {
        let event = live.next_of("event").await;
        if event["kind"] == "task_changed" {
            changed.push(text(&event["task_id"]));
        }
    }
    for (task, title) in [(&copied, ""), (&own, "Call Bob"), (&cleaned, "Tidy up")] {
        assert!(changed.contains(task));
        let shown = show(&ann, task).await;
        assert_eq!(shown["title"], title);
        assert_eq!((&shown["message_id"], &shown["message_deleted"]), (&Value::Null, &json!(true)));
    }
    assert_eq!(show(&ann, &other).await["title"], "never mind", "it never had that link");
    // The whole number, because a random id can have a part of it.
    let left = "SELECT count(*) FROM tasks t
                WHERE t::text LIKE '%555_0100_123%' OR message_id IS NOT NULL";
    assert_eq!(sqlx::query_scalar::<_, i64>(left).fetch_one(&server.db).await.unwrap(), 0);
    // Whoever still had the old one open does not put the words back by accident.
    let stale = json!({ "version": version, "due": "2027-01-02" });
    send(&ann, &copied, stale).await.ok(409);
    change(&ann, &copied, json!({ "title": "Something new" })).await.ok(200);
    make(&ann, &channel, from("x")).await.ok(409);
}

#[sqlx::test]
async fn the_name_of_a_file_counts_as_copied_too(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let file = ann.announce(&channel, "blueprint of the base.png", 5).await;
    assert_eq!(ann.upload(&file, b"hello".to_vec()).await, 204);
    let sent = ann.post_message(&channel, json!({ "file_ids": [file] })).await.ok(201);
    let message = text(&sent["id"]);
    let body = json!({ "title": "Blueprint of the base", "message_id": message });
    let task = text(&make(&ann, &channel, body).await.ok(201)["id"]);
    ann.delete(&format!("/messages/{message}")).await.ok(204);
    assert_eq!(show(&ann, &task).await["title"], "");
}

#[sqlx::test]
async fn leaving_the_server_frees_open_tasks(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let body = |title: &str| json!({ "title": title, "assigned_to": bob.id });
    let task = text(&make(&ann, &channel, body("open")).await.ok(201)["id"]);
    let finished = text(&make(&ann, &channel, body("done")).await.ok(201)["id"]);
    change(&bob, &finished, json!({ "done": true })).await.ok(200);
    let version = show(&ann, &task).await["version"].clone();
    ann.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);

    let shown = show(&ann, &task).await;
    assert_eq!(shown["assigned_to"], Value::Null);
    assert_ne!(shown["version"], version);
    let last = shown["history"].as_array().unwrap().last().unwrap().clone();
    assert_eq!((&last["what"], &last["person_name"]), (&json!("left"), &json!("bob")));
    assert_eq!(last["changed_by"], Value::Null);
    assert_eq!(show(&ann, &finished).await["assigned_to_name"], "bob");
    assert!(titles(&bob, "/me/tasks").await.is_empty());
}

#[sqlx::test]
async fn a_channel_holds_two_hundred_open_tasks(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let first = text(&make(&ann, &channel, json!({ "title": "a" })).await.ok(201)["id"]);
    change(&ann, &first, json!({ "done": true })).await.ok(200);
    raw_sql(
        "INSERT INTO tasks (id, server_id, channel_id, title)
             SELECT gen_random_uuid(), server_id, channel_id, 'x'
             FROM tasks, generate_series(1, 199)",
    )
    .execute(&server.db)
    .await
    .unwrap();
    // Two people at the same moment, with room for one.
    let (one, other) = tokio::join!(
        make(&ann, &channel, json!({ "title": "b" })),
        make(&bob, &channel, json!({ "title": "b" })),
    );
    let mut statuses = [one.status, other.status];
    statuses.sort();
    assert_eq!(statuses, [201, 409]);
    change(&ann, &first, json!({ "done": false })).await.ok(409);
    let last = if one.status == 201 { one } else { other };
    change(&ann, &text(&last.body["id"]), json!({ "done": true })).await.ok(200);
    change(&ann, &first, json!({ "done": false })).await.ok(200);
}

#[sqlx::test]
async fn done_tasks_come_a_page_at_a_time(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    for title in ["a", "b", "c"] {
        let task = text(&make(&ann, &channel, json!({ "title": title })).await.ok(201)["id"]);
        change(&ann, &task, json!({ "done": true })).await.ok(200);
    }
    let path = format!("/channels/{channel}/tasks/done?limit=2");
    let page = ann.get(&path).await.ok(200);
    assert_eq!(page["has_more"], true);
    assert_eq!(titles(&ann, &path).await, ["c", "b"]);
    let next = format!("{path}&before={}", page["tasks"][1]["done_seq"]);
    assert_eq!(titles(&ann, &next).await, ["a"]);
    assert_eq!(ann.get(&next).await.ok(200)["has_more"], false);
}

#[sqlx::test]
async fn bad_tasks_are_refused(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let voice = ann.voice_channel(&id).await;
    make(&ann, &voice, json!({ "title": "x" })).await.ok(409);
    for title in ["", "  ", "a\nb", &"x".repeat(201)] {
        make(&ann, &channel, json!({ "title": title })).await.ok(400);
    }
    make(&ann, &channel, json!({ "title": "x", "due": "tomorrow" })).await.ok(400);
    // A message from another channel.
    let (_, elsewhere) = ann.create_server().await;
    let message = ann.say(&elsewhere, "hello").await["id"].clone();
    make(&ann, &channel, json!({ "title": "x", "message_id": message })).await.ok(409);
    assert!(open(&ann, &channel).await.is_empty());
}

#[sqlx::test]
async fn the_history_keeps_the_newest_changes(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let task = text(&make(&ann, &channel, json!({ "title": "a" })).await.ok(201)["id"]);
    raw_sql(
        "INSERT INTO task_changes (task_id, what) SELECT id, 'due' FROM tasks,
             generate_series(1, 150)",
    )
    .execute(&server.db)
    .await
    .unwrap();
    change(&ann, &task, json!({ "title": "b" })).await.ok(200);
    let history = show(&ann, &task).await["history"].as_array().unwrap().clone();
    assert_eq!(history.len(), 100);
    assert_eq!(history[99]["what"], "title");
}

#[sqlx::test]
async fn tasks_of_a_deleted_hidden_channel_stay_hidden(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    except(&ann, &channel, &bob, json!(["view_channel"])).await;
    make(&ann, &channel, json!({ "title": "x" })).await.ok(201);
    ann.delete(&format!("/channels/{channel}")).await.ok(204);
    ann.patch(&format!("/servers/{id}"), json!({ "name": "Later" })).await.ok(204);
    // As an app that comes back with the last event it saw.
    let mut live = bob.live(json!({ (id.as_str()): 0 })).await;
    live.next_of("ready").await;
    loop {
        let event = live.next_of("event").await;
        assert_ne!(event["kind"], "task_changed", "{event}");
        if event["kind"] == "server_updated" {
            break;
        }
    }
}

#[sqlx::test]
async fn newer_hidden_tasks_do_not_keep_one_off_the_phone(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    make(&ann, &channel, json!({ "title": "seen", "assigned_to": bob.id })).await.ok(201);
    let body = json!({ "name": "hidden", "kind": "text" });
    let hidden = text(&ann.post(&format!("/servers/{id}/channels"), body).await.ok(201)["id"]);
    make(&ann, &hidden, json!({ "title": "x", "assigned_to": bob.id })).await.ok(201);
    raw_sql(
        "INSERT INTO tasks (id, server_id, channel_id, title, assigned_to, given_at)
             SELECT gen_random_uuid(), server_id, channel_id, title, assigned_to, now()
             FROM tasks, generate_series(1, 20) WHERE title = 'x'",
    )
    .execute(&server.db)
    .await
    .unwrap();
    except(&ann, &hidden, &bob, json!(["view_channel"])).await;
    let tasks = bob.quiet().await.next().await["tasks"].clone();
    assert_eq!(tasks.as_array().map(Vec::len), Some(1), "{tasks}");
    assert_eq!(tasks[0]["title"], "seen");
}
