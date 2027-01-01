//! Goals of a text channel: something to finish together by a day.

use null9_server::{events::clean_up_once, goals::finish_due};
use serde_json::{Value, json};
use sqlx::PgPool;
use time::{Duration, OffsetDateTime, format_description::well_known::Rfc3339};
use uuid::Uuid;

use crate::{
    common::{Client, Reply, TestServer, text},
    free_times,
};

/// A moment in this many days, without parts of a second.
fn days(days: i64) -> String {
    let at = OffsetDateTime::now_utc() + Duration::days(days);
    at.replace_nanosecond(0).unwrap().format(&Rfc3339).unwrap()
}

/// One that each person reaches alone, or with a target one that everyone adds to.
pub fn goal(title: &str, target: Option<i32>) -> Value {
    json!({ "body": title, "goal": { "ends_at": days(7), "target": target } })
}

pub async fn set(who: &Client, channel: &str, title: &str, target: Option<i32>) -> String {
    text(&who.post_message(channel, goal(title, target)).await.ok(201)["id"])
}

pub async fn say(who: &Client, message: &str, state: &str) -> Reply {
    let version = shown(who, message).await["version"].clone();
    let body = json!({ "state": state, "version": version });
    who.put(&format!("/messages/{message}/goal/me"), body).await
}

pub async fn take_back(who: &Client, message: &str) -> Reply {
    who.put(&format!("/messages/{message}/goal/me"), json!({ "state": null })).await
}

pub async fn count(who: &Client, message: &str, by: i64) -> Reply {
    who.post(&format!("/messages/{message}/goal/count"), json!({ "by": by })).await
}

pub async fn change(who: &Client, message: &str, mut body: Value) -> Reply {
    if body["version"].is_null() {
        body["version"] = shown(who, message).await["version"].clone();
    }
    who.patch(&format!("/messages/{message}/goal"), body).await
}

pub async fn end(who: &Client, message: &str) -> Reply {
    who.post(&format!("/messages/{message}/goal/end"), Value::Null).await
}

/// The goal as it stands in its message.
pub async fn shown(who: &Client, message: &str) -> Value {
    who.get(&format!("/messages/{message}")).await.body["goal"].clone()
}

async fn messages(who: &Client, channel: &str) -> Vec<Value> {
    let page = who.get(&format!("/channels/{channel}/messages")).await.ok(200);
    page["messages"].as_array().unwrap().clone()
}

/// The messages that say what was reached.
async fn results(who: &Client, channel: &str) -> Vec<Value> {
    let all = messages(who, channel).await;
    all.into_iter().filter(|message| message["goal_result"].is_object()).collect()
}

/// Moves every goal so that its last day ended this many hours ago.
async fn let_time_pass(db: &PgPool, hours: i32) {
    sqlx::query("UPDATE goals SET ends_at = now() - make_interval(hours => $1)")
        .bind(hours)
        .execute(db)
        .await
        .unwrap();
}

async fn count_people(db: &PgPool) -> i64 {
    sqlx::query_scalar("SELECT count(*) FROM goal_people").fetch_one(db).await.unwrap()
}

struct Scene {
    server: TestServer,
    db: PgPool,
    ann: Client,
    bob: Client,
    id: String,
    channel: String,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db.clone()).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let bob = server.join(&ann, &id, "bob").await;
        Self { server, db, ann, bob, id, channel }
    }

    async fn join(&self, name: &str) -> Client {
        self.server.join(&self.ann, &self.id, name).await
    }

    /// Does everything that is due, as the server itself does every few seconds.
    async fn finish(&self) {
        finish_due(&self.db).await.unwrap();
    }
}

#[sqlx::test]
async fn each_person_says_how_far_they_are(db: PgPool) {
    let s = Scene::start(db).await;
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_goals"], true);
    assert_eq!(s.ann.say(&s.channel, "hello").await["goal"], Value::Null);

    let sent = goal("Beat the second boss", None);
    let message = s.ann.post_message(&s.channel, sent.clone()).await.ok(201);
    let expected = json!({
        "title": "Beat the second boss", "ends_at": sent["goal"]["ends_at"], "is_over": false,
        "target": null, "number": null, "version": 1, "done": 0, "on_the_way": 0, "people": [],
        "mine": null, "my_part": null, "people_deleted": false, "changed": null, "reached": null,
        "next": null,
    });
    assert_eq!(message["goal"], expected);
    let message = text(&message["id"]);

    say(&s.bob, &message, "on_the_way").await.ok(200);
    let answer = say(&s.ann, &message, "done").await.ok(200);
    assert_eq!(answer["goal"]["mine"], "done");
    let now = shown(&s.bob, &message).await;
    assert_eq!((&now["done"], &now["on_the_way"]), (&json!(1), &json!(1)));
    assert_eq!(now["mine"], "on_the_way");
    let people = json!([
        { "user_id": s.bob.id, "name": "bob", "state": "on_the_way" },
        { "user_id": s.ann.id, "name": "ann", "state": "done" },
    ]);
    assert_eq!(now["people"], people);

    say(&s.bob, &message, "done").await.ok(200);
    assert_eq!(shown(&s.bob, &message).await["done"], 2);
    take_back(&s.bob, &message).await.ok(200);
    let now = shown(&s.bob, &message).await;
    assert_eq!((&now["done"], &now["mine"]), (&json!(1), &Value::Null));
    assert_eq!(count_people(&s.db).await, 1);
    say(&s.bob, &message, "behind").await.ok(400);
    count(&s.bob, &message, 1).await.ok(400);
}

/// The issue asks for this: there is no way to name someone else, and nothing says who is silent.
#[sqlx::test]
async fn nobody_speaks_for_others_or_learns_who_said_nothing(db: PgPool) {
    let s = Scene::start(db).await;
    let cat = s.join("cat").await;
    let message = set(&s.ann, &s.channel, "Beat the second boss", None).await;
    let body = json!({ "state": "done", "version": 1, "user_id": cat.id });
    s.bob.put(&format!("/messages/{message}/goal/me"), body).await.ok(200);
    s.ann
        .put(&format!("/messages/{message}/goal/{}", cat.id), json!({ "state": "done" }))
        .await
        .ok(404);
    let all = [
        s.ann.get(&format!("/messages/{message}")).await.ok(200),
        s.ann.get(&format!("/messages/{message}/goal")).await.ok(200),
        s.ann.get(&format!("/channels/{}/goals", s.channel)).await.ok(200),
    ];
    for answer in all {
        let answer = answer.to_string();
        assert!(answer.contains(&s.bob.id));
        assert!(!answer.contains(&cat.id) && !answer.contains("\"cat\""), "{answer}");
    }
}

#[sqlx::test]
async fn everyone_adds_to_a_shared_number(db: PgPool) {
    let s = Scene::start(db).await;
    let message = set(&s.ann, &s.channel, "Rescue villagers", Some(100)).await;
    let now = shown(&s.bob, &message).await;
    assert_eq!((&now["number"], &now["target"]), (&json!(0), &json!(100)));

    // Two at the same moment both count.
    let (one, two) = tokio::join!(count(&s.ann, &message, 30), count(&s.bob, &message, 80));
    one.ok(200);
    two.ok(200);
    let now = count(&s.bob, &message, -5).await.ok(200);
    assert_eq!(now["goal"]["number"], 105, "more than the target is fine");
    // Nobody can take off what someone else added.
    for (by, status) in [(0, 400), (1_000_000, 400), (-1_000_000, 400), (-76, 409)] {
        count(&s.bob, &message, by).await.ok(status);
    }
    // Each person gets only their own part, and nothing says that others have one.
    let cat = s.join("cat").await;
    for (who, part) in [(&s.ann, json!(30)), (&s.bob, json!(75)), (&cat, json!(0))] {
        for now in [
            shown(who, &message).await,
            who.get(&format!("/messages/{message}/goal")).await.ok(200),
        ] {
            assert_eq!(now["my_part"], part);
            assert_eq!((&now["people"], &now["mine"]), (&json!([]), &Value::Null));
            assert_eq!((&now["done"], &now["on_the_way"]), (&json!(0), &json!(0)));
        }
    }
    count(&s.bob, &message, 999_999).await.ok(409);
    say(&s.bob, &message, "done").await.ok(400);
    assert_eq!(shown(&s.bob, &message).await["number"], 105);

    // Taking all of it back. What someone added stays when they leave, without them.
    let now = take_back(&s.ann, &message).await.ok(200);
    assert_eq!((&now["goal"]["number"], &now["goal"]["my_part"]), (&json!(75), &json!(0)));
    s.bob.delete(&format!("/servers/{}/members/{}", s.id, s.bob.id)).await.ok(204);
    assert_eq!(shown(&s.ann, &message).await["number"], 75);
    assert_eq!(count_people(&s.db).await, 0);
}

#[sqlx::test]
async fn nobody_hears_live_who_added_how_much(db: PgPool) {
    let s = Scene::start(db).await;
    let message = set(&s.ann, &s.channel, "Rescue villagers", Some(100)).await;
    let mut anns = s.ann.live(json!({})).await;
    let mut bobs = s.bob.live(json!({})).await;
    anns.next_of("ready").await;
    bobs.next_of("ready").await;
    count(&s.bob, &message, 12).await.ok(200);
    for (live, part) in [(&mut anns, 0), (&mut bobs, 12)] {
        let event = live.next_of("message_updated").await;
        let goal = &event["message"]["goal"];
        assert_eq!((&goal["number"], &goal["my_part"]), (&json!(12), &json!(part)));
        assert!(!event.to_string().contains(&s.bob.id));
    }
}

#[sqlx::test]
async fn a_goal_keeps_to_the_rules(db: PgPool) {
    let s = Scene::start(db).await;
    let wrong = |name: &str, value: Value| {
        let mut body = goal("Goal", None);
        body["goal"][name] = value;
        body
    };
    let mut refused = vec![
        wrong("ends_at", json!(days(-1))),
        wrong("ends_at", json!(days(32))),
        wrong("ends_at", json!("9999-12-31T23:30:00-08:00")),
        wrong("target", json!(0)),
        wrong("target", json!(1_000_000)),
        goal(" ", None),
        goal(&"x".repeat(101), None),
        goal("two\nlines", None),
    ];
    for (name, value) in [
        ("roll", json!("d6")),
        ("file_ids", json!([Uuid::new_v4()])),
        ("poll", json!({ "answers": ["a", "b"], "several": false, "minutes": 60 })),
        ("free_times", free_times::question(free_times::evenings())["free_times"].clone()),
        ("thread_root_id", s.ann.say(&s.channel, "root").await["id"].clone()),
    ] {
        let mut body = goal("Goal", None);
        body[name] = value;
        refused.push(body);
    }
    for body in refused {
        let reply = s.ann.post_message(&s.channel, body.clone()).await;
        assert_eq!(reply.status, 400, "{body}");
    }
    s.ann.post_message(&s.channel, wrong("ends_at", json!(days(30)))).await.ok(201);
    s.ann.post_message(&s.channel, wrong("target", json!(999_999))).await.ok(201);

    let voice = s.ann.voice_channel(&s.id).await;
    s.ann.post_message(&voice, goal("Goal", None)).await.ok(403);
}

#[sqlx::test]
async fn a_channel_has_three_goals_at_once(db: PgPool) {
    let s = Scene::start(db).await;
    let first = set(&s.ann, &s.channel, "one", None).await;
    set(&s.bob, &s.channel, "two", None).await;
    // Two people at the same moment don't make it four.
    let (a, b) = tokio::join!(
        s.ann.post_message(&s.channel, goal("three", None)),
        s.bob.post_message(&s.channel, goal("three", None)),
    );
    let mut both = [a.status, b.status];
    both.sort_unstable();
    assert_eq!(both, [201, 409]);
    let other = json!({ "name": "other", "kind": "text" });
    let other = s.ann.post(&format!("/servers/{}/channels", s.id), other).await.ok(201);
    set(&s.ann, &text(&other["id"]), "elsewhere", None).await;

    end(&s.ann, &first).await.ok(200);
    let fourth = set(&s.ann, &s.channel, "four", None).await;
    s.ann.delete(&format!("/messages/{fourth}")).await.ok(204);
    let fifth = set(&s.ann, &s.channel, "five", None).await;
    change(&s.ann, &fifth, json!({ "ends_at": days(2) })).await.ok(200);

    // Running ones first, and the next to end before the others.
    let list = s.bob.get(&format!("/channels/{}/goals", s.channel)).await.ok(200);
    let titles: Vec<_> =
        list["goals"].as_array().unwrap().iter().map(|m| text(&m["goal"]["title"])).collect();
    assert_eq!(titles, ["five", "two", "three", "one"]);
}

#[sqlx::test]
async fn whoever_set_it_or_a_moderator_changes_and_ends_it(db: PgPool) {
    let s = Scene::start(db).await;
    let mod_ = s.join("mod").await;
    s.ann.give_role(&s.id, &mod_, json!(["manage_messages"])).await;
    let cat = s.join("cat").await;
    let message = set(&s.bob, &s.channel, "Rescue villagers", Some(100)).await;

    change(&cat, &message, json!({ "target": 5 })).await.ok(403);
    end(&cat, &message).await.ok(403);
    let now = change(&s.bob, &message, json!({ "target": 50 })).await.ok(200);
    assert_eq!((&now["goal"]["target"], &now["goal"]["version"]), (&json!(50), &json!(2)));
    let changed = &now["goal"]["changed"];
    assert_eq!((&changed["by"], &changed["by_name"]), (&json!(s.bob.id), &json!("bob")));
    assert_eq!((&changed["old_target"], &changed["old_ends_at"]), (&json!(100), &Value::Null));
    assert!(changed["at"].is_string());
    let sooner = now["goal"]["ends_at"].clone();
    let later = days(9);
    let now = change(&mod_, &message, json!({ "ends_at": later })).await.ok(200);
    assert_eq!(now["goal"]["ends_at"], later);
    let changed = &now["goal"]["changed"];
    assert_eq!((&changed["old_target"], &changed["old_ends_at"]), (&Value::Null, &sooner));
    assert_eq!(changed["by"], json!(mod_.id));
    // Nobody puts words in someone else's mouth.
    change(&mod_, &message, json!({ "title": "Something rude" })).await.ok(403);

    let old = json!({ "version": 2, "target": 70 });
    let refused = change(&s.bob, &message, old).await.ok(409);
    assert_eq!(refused["error"]["code"], "goal_changed");
    for wrong in [
        json!({ "target": 0 }),
        json!({ "target": null, "title": "" }),
        json!({ "ends_at": days(-1) }),
        json!({ "ends_at": days(32) }),
    ] {
        change(&s.bob, &message, wrong).await.ok(400);
    }
    // The same again changes nothing.
    let now = change(&s.bob, &message, json!({ "target": 50 })).await.ok(200);
    assert_eq!(now["goal"]["version"], 3);

    end(&mod_, &message).await.ok(200);
    assert_eq!(shown(&s.bob, &message).await["is_over"], true);
    for refused in [
        end(&s.bob, &message).await,
        change(&s.bob, &message, json!({ "target": 1 })).await,
        count(&s.bob, &message, 1).await,
    ] {
        refused.ok(409);
    }

    // Only what a moderator did to someone else's is in the log, and never what it says.
    let log = s.ann.get(&format!("/servers/{}/log", s.id)).await.ok(200);
    let entries = log["entries"].as_array().unwrap();
    let about: Vec<_> =
        entries.iter().filter(|e| text(&e["action"]).starts_with("goal_")).collect();
    let actions: Vec<_> = about.iter().map(|e| text(&e["action"])).collect();
    assert_eq!(actions, ["goal_ended", "goal_changed"]);
    for entry in about {
        assert_eq!((&entry["actor_id"], &entry["user_id"]), (&json!(mod_.id), &json!(s.bob.id)));
        assert!(!entry["details"].to_string().contains("villagers"));
    }
}

/// Someone who said "done" said so about the words that stood there.
#[sqlx::test]
async fn other_words_start_anew(db: PgPool) {
    let s = Scene::start(db).await;
    let message = set(&s.ann, &s.channel, "Beat the first boss", None).await;
    say(&s.bob, &message, "done").await.ok(200);
    change(&s.ann, &message, json!({ "ends_at": days(3) })).await.ok(200);
    assert_eq!(shown(&s.bob, &message).await["done"], 1, "another day takes nothing away");

    let words = json!({ "title": format!("Beat all bosses, <@{}>", s.bob.id) });
    let now = change(&s.ann, &message, words).await.ok(200);
    assert_eq!((&now["goal"]["done"], &now["goal"]["version"]), (&json!(0), &json!(3)));
    assert!(now["edited_at"].is_string());
    let mentions: i64 =
        sqlx::query_scalar("SELECT count(*) FROM mentions").fetch_one(&s.db).await.unwrap();
    assert_eq!(mentions, 1);
    assert_eq!(count_people(&s.db).await, 0);

    // Pressed while the old words were still on the screen.
    let late = json!({ "state": "done", "version": 2 });
    let refused = s.bob.put(&format!("/messages/{message}/goal/me"), late).await.ok(409);
    assert_eq!(refused["error"]["code"], "goal_changed");
    // What someone added to a number holds, whatever it is called.
    let number = set(&s.ann, &s.channel, "Rescue 100 villagers", Some(100)).await;
    count(&s.bob, &number, 12).await.ok(200);
    let words = json!({ "title": "Rescue 150 villagers", "target": 150 });
    change(&s.ann, &number, words).await.ok(200);
    assert_eq!(shown(&s.bob, &number).await["my_part"], 12);

    // There is no way around it.
    let edit = json!({ "body": "Something else" });
    s.ann.patch(&format!("/messages/{message}"), edit).await.ok(409);
    change(&s.ann, &message, json!({ "target": 5 })).await.ok(400);
}

#[sqlx::test]
async fn the_last_message_says_what_was_reached_and_names_nobody(db: PgPool) {
    let s = Scene::start(db).await;
    let cat = s.join("cat").await;
    let dan = s.join("dan").await;
    let alone = set(&s.ann, &s.channel, "Beat the second boss", None).await;
    for (who, state) in [(&s.bob, "on_the_way"), (&cat, "done"), (&dan, "done")] {
        say(who, &alone, state).await.ok(200);
    }
    let number = set(&s.bob, &s.channel, "Rescue villagers", Some(100)).await;
    count(&cat, &number, 87).await.ok(200);
    let nobody = set(&s.ann, &s.channel, "Climb the tower", None).await;
    say(&s.bob, &nobody, "on_the_way").await.ok(200);
    s.finish().await;
    assert!(results(&s.ann, &s.channel).await.is_empty(), "not before its time");

    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;
    let_time_pass(&s.db, 1).await;
    s.finish().await;
    let all = results(&s.ann, &s.channel).await;
    assert_eq!(all.len(), 3);
    let of = |goal: &str| all.iter().find(|m| m["goal_result"]["goal_id"] == goal).unwrap();
    let expected = json!({
        "goal_id": alone, "title": "Beat the second boss", "target": null, "reached": 2,
    });
    assert_eq!(of(&alone)["goal_result"], expected);
    assert_eq!(of(&alone)["author_id"], json!(s.ann.id));
    assert_eq!(of(&alone)["body"], "The goal is over: Beat the second boss\n\n2 people did it.");
    let expected =
        json!({ "goal_id": number, "title": "Rescue villagers", "target": 100, "reached": 87 });
    assert_eq!(of(&number)["goal_result"], expected);
    assert_eq!(
        of(&number)["body"],
        "The goal is over: Rescue villagers\n\nTogether you got to 87."
    );
    // It doesn't rub it in.
    assert_eq!(of(&nobody)["body"], "The goal is over: Climb the tower");
    for message in &all {
        let message = message.to_string();
        for person in [&cat, &dan] {
            assert!(!message.contains(&person.id), "{message}");
        }
    }
    assert!(!of(&alone).to_string().contains(&s.bob.id));
    assert!(!of(&nobody).to_string().contains(&s.bob.id));

    let now = shown(&s.bob, &alone).await;
    assert_eq!((&now["is_over"], &now["reached"]), (&json!(true), &json!(2)));
    // The goal itself changes too, just before.
    let told = loop {
        let event = live.next().await;
        if event["kind"] == "message_created" {
            break event;
        }
    };
    assert!(told["message"]["goal_result"].is_object());

    // Nobody can change what the server wrote, and its author can delete it.
    let path = format!("/messages/{}", text(&of(&alone)["id"]));
    s.ann.patch(&path, json!({ "body": "Everyone failed" })).await.ok(403);
    s.ann.delete(&path).await.ok(204);
    assert_eq!(results(&s.ann, &s.channel).await.len(), 2);
}

#[sqlx::test]
async fn the_last_message_comes_once(db: PgPool) {
    let mut s = Scene::start(db).await;
    set(&s.ann, &s.channel, "Beat the second boss", None).await;
    // The day ends while the server is off.
    s.server.stop().await;
    let_time_pass(&s.db, 24 * 30).await;
    // What people said waits until it was counted.
    clean_up_once(&s.db).await.unwrap();
    for _ in 0..2 {
        s.server = TestServer::start(s.db.clone()).await;
        let ann = s.ann.on(&s.server);
        for _ in 0..100 {
            if !results(&ann, &s.channel).await.is_empty() {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
        assert_eq!(results(&ann, &s.channel).await.len(), 1, "without anyone asking for it");
        let (a, b) = tokio::join!(finish_due(&s.db), finish_due(&s.db));
        a.unwrap();
        b.unwrap();
        assert_eq!(results(&ann, &s.channel).await.len(), 1);
        s.server.stop().await;
    }
}

#[sqlx::test]
async fn several_at_once_still_write_one_message(db: PgPool) {
    let s = Scene::start(db).await;
    let message = set(&s.ann, &s.channel, "Beat the second boss", None).await;
    say(&s.bob, &message, "done").await.ok(200);
    let_time_pass(&s.db, 1).await;
    let all = tokio::join!(finish_due(&s.db), finish_due(&s.db), end(&s.ann, &message));
    all.0.unwrap();
    all.1.unwrap();
    assert!([200, 409].contains(&all.2.status));
    assert_eq!(results(&s.ann, &s.channel).await.len(), 1);
}

#[sqlx::test]
async fn what_people_said_goes_a_week_after_the_last_day(db: PgPool) {
    let s = Scene::start(db).await;
    let cat = s.join("cat").await;
    let message = set(&s.ann, &s.channel, "Beat the second boss", None).await;
    change(&s.ann, &message, json!({ "ends_at": days(3) })).await.ok(200);
    for who in [&s.ann, &s.bob, &cat] {
        say(who, &message, "done").await.ok(200);
    }
    let_time_pass(&s.db, 1).await;
    say(&s.bob, &message, "on_the_way").await.ok(409);
    // Older than a week, but not counted yet.
    let_time_pass(&s.db, 24 * 7 + 1).await;
    s.finish().await;
    let_time_pass(&s.db, 24 * 7 - 1).await;
    clean_up_once(&s.db).await.unwrap();
    assert_eq!(count_people(&s.db).await, 3);
    // Taking one's own back always works, and changes nothing about the result.
    take_back(&s.bob, &message).await.ok(200);
    let now = shown(&s.ann, &message).await;
    assert_eq!((&now["done"], &now["reached"]), (&json!(2), &json!(3)));

    // Nobody sees them any more, even if the clean-up is late.
    let_time_pass(&s.db, 24 * 7 + 1).await;
    let all = s.ann.get(&format!("/messages/{message}/goal")).await.ok(200);
    for late in [shown(&s.ann, &message).await, all] {
        assert_eq!((&late["people"], &late["people_deleted"]), (&json!([]), &json!(true)));
        assert_eq!((&late["done"], &late["mine"]), (&json!(0), &Value::Null));
        assert_eq!(late["changed"], Value::Null);
        assert_eq!((&late["title"], &late["reached"]), (&json!("Beat the second boss"), &json!(3)));
    }
    assert_eq!(count_people(&s.db).await, 2);
    clean_up_once(&s.db).await.unwrap();
    assert_eq!(count_people(&s.db).await, 0);
    let names: i64 =
        sqlx::query_scalar("SELECT count(changed_by) FROM goals").fetch_one(&s.db).await.unwrap();
    assert_eq!(names, 0);
    let list = s.ann.get(&format!("/channels/{}/goals", s.channel)).await.ok(200);
    assert_eq!(list["goals"], json!([]), "and the list leaves it out");
}

#[sqlx::test]
async fn what_someone_said_goes_when_they_leave(db: PgPool) {
    let s = Scene::start(db).await;
    let message = set(&s.ann, &s.channel, "Beat the second boss", None).await;
    say(&s.bob, &message, "done").await.ok(200);
    s.bob.delete(&format!("/servers/{}/members/{}", s.id, s.bob.id)).await.ok(204);
    assert_eq!(count_people(&s.db).await, 0);
    assert_eq!(shown(&s.ann, &message).await["done"], 0);
}

#[sqlx::test]
async fn only_people_who_see_the_channel_take_part(db: PgPool) {
    let s = Scene::start(db).await;
    let message = set(&s.ann, &s.channel, "Beat the second boss", None).await;
    let number = set(&s.ann, &s.channel, "Rescue villagers", Some(100)).await;
    let own = format!("/channels/{}/overrides/members/{}", s.channel, s.bob.id);
    say(&s.bob, &message, "done").await.ok(200);
    s.ann.put(&own, json!({ "deny": ["send_messages"] })).await.ok(204);
    say(&s.bob, &message, "on_the_way").await.ok(403);
    count(&s.bob, &number, 1).await.ok(403);
    s.bob.post_message(&s.channel, goal("Mine", None)).await.ok(403);

    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    say(&s.bob, &message, "on_the_way").await.ok(403);
    take_back(&s.bob, &message).await.ok(200);
    s.ann.delete(&timeout).await.ok(204);

    s.ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
    let eve = s.server.admin("eve").await;
    for person in [&s.bob, &eve] {
        let body = json!({ "state": "done", "version": 1 });
        person.put(&format!("/messages/{message}/goal/me"), body).await.ok(404);
        count(person, &number, 1).await.ok(404);
        end(person, &message).await.ok(404);
        change(person, &message, json!({ "version": 1, "ends_at": days(3) })).await.ok(404);
        person.get(&format!("/messages/{message}/goal")).await.ok(404);
        person.get(&format!("/channels/{}/goals", s.channel)).await.ok(404);
    }
    let plain = text(&s.ann.say(&s.channel, "hello").await["id"]);
    s.ann.get(&format!("/messages/{plain}/goal")).await.ok(404);
    take_back(&s.ann, &plain).await.ok(404);
    count(&s.ann, &plain, 1).await.ok(404);
    end(&s.ann, &plain).await.ok(404);
}

#[sqlx::test]
async fn one_press_sets_the_same_goal_again(db: PgPool) {
    let s = Scene::start(db).await;
    let first = set(&s.ann, &s.channel, "Beat the second boss", None).await;
    let again = |of: &str| {
        let mut body = goal("Beat the second boss", None);
        body["goal"]["again_of"] = json!(of);
        body
    };
    s.bob.post_message(&s.channel, again(&first)).await.ok(409);
    end(&s.ann, &first).await.ok(200);
    // Anyone who may write can, but not two of them.
    let second = s.bob.post_message(&s.channel, again(&first)).await.ok(201);
    assert_eq!(shown(&s.ann, &first).await["next"], second["id"]);
    let refused = s.ann.post_message(&s.channel, again(&first)).await.ok(409);
    assert_eq!(refused["error"]["code"], "goal_set_again");
    // Once that one is deleted, it works again.
    s.bob.delete(&format!("/messages/{}", text(&second["id"]))).await.ok(204);
    assert_eq!(shown(&s.ann, &first).await["next"], Value::Null);
    s.ann.post_message(&s.channel, again(&first)).await.ok(201);

    // Nothing tells whether there is such a goal elsewhere.
    let (_, elsewhere) = s.ann.create_server().await;
    let other = set(&s.ann, &elsewhere, "Beat the second boss", None).await;
    end(&s.ann, &other).await.ok(200);
    let plain = text(&s.ann.say(&s.channel, "hello").await["id"]);
    for wrong in [other, plain, Uuid::new_v4().to_string()] {
        s.ann.post_message(&s.channel, again(&wrong)).await.ok(400);
    }
}

#[sqlx::test]
async fn others_hear_of_it_live(db: PgPool) {
    let s = Scene::start(db).await;
    let message = set(&s.ann, &s.channel, "Beat the second boss", None).await;
    let mut anns = s.ann.live(json!({})).await;
    let mut bobs = s.bob.live(json!({})).await;
    anns.next_of("ready").await;
    bobs.next_of("ready").await;
    say(&s.bob, &message, "done").await.ok(200);
    // This changes nothing, so nobody hears of it.
    say(&s.bob, &message, "done").await.ok(200);
    for (live, own) in [(&mut anns, Value::Null), (&mut bobs, json!("done"))] {
        let event = live.next().await;
        assert_eq!(event["kind"], "message_updated", "{event}");
        let goal = &event["message"]["goal"];
        assert_eq!((&goal["done"], &goal["mine"]), (&json!(1), &own));
        assert_eq!(event["message"]["edited_at"], Value::Null);
    }
    s.ann.say(&s.channel, "hello").await;
    assert_eq!(anns.next().await["kind"], "message_created");
}

#[sqlx::test]
async fn an_older_app_gets_a_plain_message(db: PgPool) {
    let s = Scene::start(db).await;
    let mut body = goal("Beat the second boss", None);
    let sunday = OffsetDateTime::now_utc() + Duration::days(7);
    let sunday = sunday.replace_time(time::Time::from_hms(20, 30, 0).unwrap());
    body["goal"]["ends_at"] = json!(sunday.format(&Rfc3339).unwrap());
    let day = format!("{} {} {}, 20:30 UTC", sunday.day(), sunday.month(), sunday.year());
    let sent = s.ann.post_message(&s.channel, body.clone()).await.ok(201);
    let expected = format!(
        "Goal: Beat the second boss\n\nEach of us alone, until {day}. Update Null9 to join in."
    );
    assert_eq!(sent["body"], expected);
    body["goal"]["target"] = json!(100);
    let sent = s.ann.post_message(&s.channel, body).await.ok(201);
    let now = count(&s.bob, &text(&sent["id"]), 12).await.ok(200);
    let expected = format!(
        "Goal: Beat the second boss\n\n\
         All of us together, 12 of 100, until {day}. Update Null9 to join in."
    );
    assert_eq!(now["body"], expected);

    let search = |words: &str| {
        let (bob, path) = (&s.bob, format!("/servers/{}/search", s.id));
        let body = json!({ "query": words });
        async move { bob.post(&path, body).await.ok(200)["messages"].as_array().unwrap().len() }
    };
    assert_eq!((search("boss").await, search("update").await), (2, 0));
}

#[sqlx::test]
async fn it_goes_with_its_message(db: PgPool) {
    let s = Scene::start(db).await;
    let message = set(&s.ann, &s.channel, "Beat the second boss", None).await;
    say(&s.bob, &message, "done").await.ok(200);
    let reply = json!({ "body": "a reply", "thread_root_id": message });
    s.ann.post_message(&s.channel, reply).await.ok(201);
    s.ann.delete(&format!("/messages/{message}")).await.ok(204);
    assert_eq!(shown(&s.ann, &message).await, Value::Null);
    assert_eq!(count_people(&s.db).await, 0);
    let_time_pass(&s.db, 1).await;
    s.finish().await;
    assert!(results(&s.ann, &s.channel).await.is_empty());
}

#[sqlx::test]
async fn a_message_names_ten_people_and_the_list_everyone(db: PgPool) {
    let s = Scene::start(db).await;
    let message = set(&s.ann, &s.channel, "Beat the second boss", None).await;
    s.server.allow_changes_without_event("members").await;
    sqlx::raw_sql(
        "INSERT INTO users (id, username, display_name, password_hash)
             SELECT gen_random_uuid(), 'p' || n, 'P' || n, '' FROM generate_series(1, 12) n;
         INSERT INTO members (server_id, user_id, joined_seq)
             SELECT s.id, u.id, 0 FROM servers s, users u WHERE u.username ~ '^p[0-9]';
         INSERT INTO goal_people (message_id, server_id, user_id, is_done)
             SELECT g.message_id, m.server_id, m.user_id, true
             FROM goals g, members m JOIN users u ON u.id = m.user_id
             WHERE u.username ~ '^p[0-9]';",
    )
    .execute(&s.db)
    .await
    .unwrap();
    let now = shown(&s.ann, &message).await;
    assert_eq!((&now["done"], now["people"].as_array().unwrap().len()), (&json!(12), 10));
    let all = s.ann.get(&format!("/messages/{message}/goal")).await.ok(200);
    assert_eq!(all["people"].as_array().unwrap().len(), 12);
    assert_eq!(all["title"], "Beat the second boss");
}
