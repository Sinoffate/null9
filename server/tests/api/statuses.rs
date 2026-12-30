//! What people say about themselves for now, and whether they use a device.

use serde_json::{Value, json};
use sqlx::PgPool;
use time::{Duration, OffsetDateTime, format_description::well_known::Rfc3339};

use crate::common::{Client, Live, TestServer};

fn status(availability: &str, words: &str) -> Value {
    json!({ "availability": availability, "emoji": "", "words": words, "ends_at": null })
}

/// What `person` sees of the status of `other`, in the list of members and the profile.
async fn seen(person: &Client, server: &str, other: &Client) -> Value {
    let members = person.get(&format!("/servers/{server}/members")).await.ok(200);
    let listed = members.as_array().unwrap().iter().find(|m| m["id"] == other.id).unwrap();
    let profile = person.get(&format!("/users/{}", other.id)).await.ok(200);
    assert_eq!(listed["status"], profile["status"]);
    listed["status"].clone()
}

async fn is_silent(person: &Client) -> Value {
    person.get("/me/notifications").await.ok(200)["do_not_disturb"].clone()
}

/// The new status arrives too, before or after it.
async fn until_notifications_changed(live: &mut Live) {
    while live.next().await["type"] != "notifications_changed" {}
}

async fn wait_for_idle(live: &mut Live, server: &str, idle: Value) {
    loop {
        let news = live.next_presence().await;
        if news["server_id"] == server && news["idle"] == idle {
            return;
        }
    }
}

#[sqlx::test]
async fn people_who_share_a_server_see_a_status(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;
    assert_eq!(seen(&ann, &id, &bob).await, Value::Null);

    let holiday = json!({ "availability": "away", "emoji": "🌴", "words": " On holiday " });
    let me = bob.put("/me/status", holiday.clone()).await.ok(200);
    let shown = json!({
        "availability": "away", "emoji": "🌴", "words": "On holiday", "ends_at": null
    });
    assert_eq!(me["status"], shown);
    assert_eq!(live.next_of("member_updated").await["user_id"], bob.id);
    assert_eq!(seen(&ann, &id, &bob).await, shown);
    assert_eq!(bob.get("/me").await.ok(200)["status"], shown);
    eve.get(&format!("/users/{}", bob.id)).await.ok(404);

    // The same again tells nobody.
    let seq = ann.get(&format!("/servers/{id}")).await.ok(200)["seq"].clone();
    bob.put("/me/status", holiday).await.ok(200);
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200)["seq"], seq);

    let me = bob.put("/me/status", json!({ "availability": "online" })).await.ok(200);
    assert_eq!(me["status"], Value::Null);
    live.next_of("member_updated").await;
    assert_eq!(seen(&ann, &id, &bob).await, Value::Null);

    for bad in [
        json!({}),
        status("invisible", ""),
        status("online", "a\u{202E}b"),
        status("online", &"a".repeat(129)),
        json!({ "availability": "online", "emoji": "hi" }),
        json!({ "availability": "online", "words": "a", "ends_at": "2020-01-01T00:00:00Z" }),
        json!({ "availability": "online", "words": "a", "ends_at": "soon" }),
    ] {
        bob.put("/me/status", bad).await.ok(400);
    }
    server.anyone().put("/me/status", status("away", "")).await.ok(401);
}

#[sqlx::test]
async fn words_end_without_the_app(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;

    let end = (OffsetDateTime::now_utc() + Duration::SECOND).format(&Rfc3339).unwrap();
    let ending = |availability| json!({ "availability": availability, "emoji": "🍜", "words": "At lunch", "ends_at": end });
    bob.put("/me/status", ending("online")).await.ok(200);
    live.next_of("member_updated").await;
    cat.put("/me/status", ending("do_not_disturb")).await.ok(200);
    live.next_of("member_updated").await;
    assert_eq!(seen(&ann, &id, &bob).await["words"], "At lunch");

    // Gone at once, and then the apps hear of it.
    tokio::time::sleep(std::time::Duration::from_millis(1_100)).await;
    assert_eq!(seen(&ann, &id, &bob).await, Value::Null);
    assert_eq!(seen(&ann, &id, &cat).await, status("do_not_disturb", ""));
    for _ in 0..2 {
        live.next_of("member_updated").await;
    }
    let left: Vec<(String, String)> =
        sqlx::query_as("SELECT availability, words FROM statuses").fetch_all(&db).await.unwrap();
    assert_eq!(left, [("do_not_disturb".into(), String::new())]);
    // Only the words had an end.
    assert_eq!(is_silent(&cat).await, true);
}

#[sqlx::test]
async fn do_not_disturb_silences_every_device(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let phone = server.sign_in("bob").await;
    let mut quiet = phone.quiet().await;
    assert_eq!(quiet.next().await, json!({ "notices": [] }));
    let mut live = phone.live(json!({})).await;
    live.next_of("ready").await;

    bob.put("/me/status", status("do_not_disturb", "Exams")).await.ok(200);
    until_notifications_changed(&mut live).await;
    assert_eq!(is_silent(&phone).await, true);
    ann.say(&channel, &format!("<@{}> hello", bob.id)).await;

    bob.put("/me/status", status("away", "Exams")).await.ok(200);
    until_notifications_changed(&mut live).await;
    assert_eq!(is_silent(&phone).await, false);
    // The first thing that the phone hears is what it missed.
    let heard = quiet.next().await;
    assert_eq!(heard["notices"].as_array().unwrap().len(), 1, "{heard}");
}

#[sqlx::test]
async fn silence_that_nobody_was_told_of_stays_private(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;

    // As apps without a status do it.
    bob.put("/me/do-not-disturb", json!({ "on": true })).await.ok(204);
    assert_eq!(seen(&ann, &id, &bob).await, Value::Null);
    // Another status leaves it as it is.
    bob.put("/me/status", status("away", "")).await.ok(200);
    bob.put("/me/status", status("online", "")).await.ok(200);
    assert_eq!(is_silent(&bob).await, true);

    // Whoever lets notifications in again does not go on saying the opposite.
    bob.put("/me/status", status("do_not_disturb", "Exams")).await.ok(200);
    bob.put("/me/do-not-disturb", json!({ "on": false })).await.ok(204);
    assert_eq!(is_silent(&bob).await, false);
    assert_eq!(seen(&ann, &id, &bob).await, status("online", "Exams"));
    bob.put("/me/status", status("do_not_disturb", "")).await.ok(200);
    bob.put("/me/do-not-disturb", json!({ "on": false })).await.ok(204);
    assert_eq!(seen(&ann, &id, &bob).await, Value::Null);
}

#[sqlx::test]
async fn new_statuses_are_slowed_down(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    for number in 0..10 {
        ann.put("/me/status", status("online", &number.to_string())).await.ok(200);
    }
    ann.put("/me/status", status("online", "more")).await.ok(429);
    // Taking one away always works.
    ann.put("/me/status", status("online", "")).await.ok(200);
}

#[sqlx::test]
async fn someone_is_idle_only_when_no_device_is_used(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (elsewhere, _) = ann.create_server().await;
    let mut anns = ann.live(json!({})).await;
    let mut laptop = bob.live(json!({})).await;
    let says = |idle: bool| json!({ "type": "idle", "idle": idle });

    laptop.say(says(true)).await;
    wait_for_idle(&mut anns, &id, json!([bob.id])).await;
    // Another device that says nothing, such as one with an older app.
    let phone = server.sign_in("bob").await.live(json!({})).await;
    wait_for_idle(&mut anns, &id, Value::Null).await;
    drop(phone);
    wait_for_idle(&mut anns, &id, json!([bob.id])).await;
    laptop.say(says(false)).await;
    wait_for_idle(&mut anns, &id, Value::Null).await;

    // A new connection starts anew.
    laptop.say(says(true)).await;
    wait_for_idle(&mut anns, &id, json!([bob.id])).await;
    drop(laptop);
    let _laptop = bob.live(json!({})).await;
    wait_for_idle(&mut anns, &id, Value::Null).await;

    // Nobody in a server without Bob hears of it.
    anns.say(says(true)).await;
    loop {
        let news = anns.next_presence().await;
        assert!(news["idle"].as_array().is_none_or(|idle| !idle.contains(&json!(bob.id))));
        if news["server_id"] == elsewhere && news["idle"] == json!([ann.id]) {
            break;
        }
    }
}
