//! What members say they can help with.

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, TestServer, text};

/// Replaces what someone can help with.
pub async fn say(person: &Client, server: &str, topics: &[&str], not_now: bool) -> Value {
    let body = json!({ "topics": topics, "not_now": not_now });
    person.put(&format!("/servers/{server}/can-help"), body).await.ok(200)
}

async fn list(viewer: &Client, server: &str) -> Value {
    viewer.get(&format!("/servers/{server}/can-help")).await.ok(200)
}

/// Everyone on the list, with their words.
async fn seen(viewer: &Client, server: &str) -> Vec<(String, Vec<String>)> {
    let list = list(viewer, server).await;
    let people = list.as_array().unwrap().iter();
    people.map(|one| (text(&one["user_id"]), words(one))).collect()
}

fn words(one: &Value) -> Vec<String> {
    one["topics"].as_array().unwrap().iter().map(|topic| text(&topic["words"])).collect()
}

async fn seq(person: &Client, server: &str) -> i64 {
    person.get(&format!("/servers/{server}")).await.ok(200)["seq"].as_i64().unwrap()
}

#[sqlx::test]
async fn members_find_who_can_help_on_their_server(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let (other, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.join(&ann, &other, "eve").await;
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    assert_eq!(details["has_can_help"], true);
    assert!(seen(&ann, &id).await.is_empty());

    let mut live = ann.live(json!({ &id: details["seq"] })).await;
    live.next_of("ready").await;
    let mine = say(&bob, &id, &[" sound under Linux ", "raid leading"], false).await;
    assert_eq!(live.next_of("member_updated").await["user_id"], bob.id);
    assert_eq!((&mine["user_id"], &mine["not_now"]), (&json!(bob.id), &json!(false)));
    for person in [&ann, &bob] {
        assert_eq!(list(person, &id).await, json!([mine]));
    }
    assert_eq!(words(&mine), ["sound under Linux", "raid leading"]);

    // Each server has its own.
    assert!(seen(&ann, &other).await.is_empty());
    eve.get(&format!("/servers/{id}/can-help")).await.ok(404);
    let body = json!({ "topics": ["sound"], "not_now": false });
    eve.put(&format!("/servers/{id}/can-help"), body).await.ok(404);

    // What stays keeps its id. What is the same again tells nobody.
    let first = &mine["topics"][0];
    let now = say(&bob, &id, &["cooking", "sound under Linux"], false).await;
    assert_eq!((&now["topics"][0], words(&now)[1].as_str()), (first, "cooking"));
    let before = seq(&ann, &id).await;
    assert_eq!(say(&bob, &id, &["sound under Linux", "cooking"], false).await, now);
    assert_eq!(seq(&ann, &id).await, before);

    say(&bob, &id, &[], false).await;
    assert!(seen(&ann, &id).await.is_empty());
}

#[sqlx::test]
async fn not_now_takes_someone_off_the_list(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    say(&bob, &id, &["sound"], true).await;
    // Not even the owner learns of it.
    assert_eq!(list(&ann, &id).await, json!([]));
    let own = list(&bob, &id).await;
    assert_eq!((own[0]["not_now"].clone(), words(&own[0])), (json!(true), vec!["sound".into()]));
    say(&bob, &id, &["sound"], false).await;
    assert_eq!(seen(&ann, &id).await, [(bob.id.clone(), vec!["sound".into()])]);
    // It holds without any words too, for those that come later.
    assert_eq!(say(&bob, &id, &[], true).await["not_now"], true);
    assert_eq!(list(&bob, &id).await[0]["not_now"], true);
}

#[sqlx::test]
async fn words_are_few_short_and_visible(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let path = format!("/servers/{id}/can-help");
    let long = "é".repeat(41);
    let eleven: Vec<String> = (0..11).map(|n| format!("game {n}")).collect();
    for bad in [
        json!([""]),
        json!(["  "]),
        json!([long]),
        json!(["a\nb"]),
        json!(["a\u{202E}b"]),
        json!(["Sound", "sound "]),
        json!(["ÄPFEL", "äpfel"]),
        json!(eleven),
        json!([1]),
        json!(["see HTTPS://example.org"]),
        json!(["Www.example.org"]),
        json!("sound"),
    ] {
        ann.put(&path, json!({ "topics": bad, "not_now": false })).await.ok(400);
    }
    ann.put(&path, json!({ "topics": [] })).await.ok(400);
    assert!(seen(&ann, &id).await.is_empty());
    let most: Vec<String> = (0..10).map(|n| format!("{n}{}", "é".repeat(39))).collect();
    let most: Vec<&str> = most.iter().map(String::as_str).collect();
    assert_eq!(words(&say(&ann, &id, &most, false).await), most);
}

#[sqlx::test]
async fn moderators_take_one_off_and_the_log_says_so(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let dan = server.join(&ann, &id, "dan").await;
    ann.give_role(&id, &cat, json!(["manage_messages"])).await;
    let path = |who: &Client, topic: &Value| {
        format!("/servers/{id}/members/{}/can-help/{}", who.id, text(&topic["id"]))
    };
    let mine = say(&bob, &id, &["sound", "a rude word", "maps"], false).await;
    let owners = say(&ann, &id, &["hosting"], false).await;

    let rude = path(&bob, &mine["topics"][1]);
    dan.delete(&rude).await.ok(403);
    // It has to be that person's.
    cat.delete(&path(&dan, &mine["topics"][1])).await.ok(404);
    let before = seq(&ann, &id).await;
    cat.delete(&rude).await.ok(204);
    assert!(seq(&ann, &id).await > before);
    cat.delete(&rude).await.ok(404);
    // As with messages, rank does not matter.
    cat.delete(&path(&ann, &owners["topics"][0])).await.ok(204);
    assert_eq!(seen(&dan, &id).await, [(bob.id.clone(), vec!["sound".into(), "maps".into()])]);

    // Only the person reads what was taken off, until their app says that they have.
    assert_eq!(list(&dan, &id).await[0]["taken_off"], json!([]));
    let own = list(&bob, &id).await;
    assert_eq!(own[0]["taken_off"], json!([mine["topics"][1]]));
    dan.delete(&rude).await.ok(403);
    assert_eq!(say(&bob, &id, &["sound", "maps"], false).await, own[0]);
    bob.delete(&rude).await.ok(204);
    assert_eq!(list(&bob, &id).await[0]["taken_off"], json!([]));

    // Their own needs no permission, and is no news for the log.
    bob.delete(&path(&bob, &mine["topics"][0])).await.ok(204);
    let log = ann.get(&format!("/servers/{id}/log?action=can_help_removed")).await.ok(200);
    let entries = log["entries"].as_array().unwrap();
    assert_eq!(entries.len(), 2);
    assert_eq!((&entries[1]["actor_id"], &entries[1]["user_id"]), (&json!(cat.id), &json!(bob.id)));
    assert_eq!(entries[1]["details"], json!({}));

    // Not with an id from another server.
    let (other, _) = ann.create_server().await;
    let topic = text(&mine["topics"][2]["id"]);
    ann.delete(&format!("/servers/{other}/members/{}/can-help/{topic}", bob.id)).await.ok(404);
    assert_eq!(seen(&dan, &id).await.len(), 1);
}

/// The notice has to reach someone whose only entry it was, and who is off the list.
#[sqlx::test]
async fn someone_with_nothing_left_still_reads_what_was_taken_off(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    for n in 0..11 {
        // A new one each time, and more than the limit allows at once.
        sqlx::query(
            "INSERT INTO help_topics (id, server_id, user_id, words) VALUES ($1, $2, $3, $4)",
        )
        .bind(uuid::Uuid::from_u128(n))
        .bind(id.parse::<uuid::Uuid>().unwrap())
        .bind(bob.id.parse::<uuid::Uuid>().unwrap())
        .bind(format!("gold {n}"))
        .execute(&server.db)
        .await
        .unwrap();
        let topic = uuid::Uuid::from_u128(n);
        ann.delete(&format!("/servers/{id}/members/{}/can-help/{topic}", bob.id)).await.ok(204);
    }
    assert_eq!(list(&ann, &id).await, json!([]));
    let own = list(&bob, &id).await;
    assert_eq!(own[0]["topics"], json!([]));
    let taken: Vec<String> =
        own[0]["taken_off"].as_array().unwrap().iter().map(|t| text(&t["words"])).collect();
    // The last 10.
    assert_eq!(taken, (1..11).map(|n| format!("gold {n}")).collect::<Vec<_>>());
}

#[sqlx::test]
async fn they_go_with_the_membership(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    say(&bob, &id, &["sound"], true).await;
    bob.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    let code = ann.invite(&id).await;
    bob.post("/invites/accept", json!({ "code": code })).await.ok(200);
    assert_eq!(list(&bob, &id).await, json!([]));
}

#[sqlx::test]
async fn nobody_adds_words_in_a_timeout_or_lockdown(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let path = format!("/servers/{id}/can-help");
    let body = |topics: Value| json!({ "topics": topics, "not_now": false });
    say(&bob, &id, &["sound", "maps"], false).await;

    let timeout = format!("/servers/{id}/timeouts/{}", bob.id);
    ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    bob.put(&path, body(json!(["sound", "maps", "more"]))).await.ok(403);
    // Taking away always works, and so does staying off the list.
    say(&bob, &id, &["sound"], true).await;
    bob.put(&path, body(json!(["sound"]))).await.ok(403);
    ann.delete(&timeout).await.ok(204);
    // The same for someone who has just joined.
    server.only_reads(&bob, true).await;
    let refused = bob.put(&path, body(json!(["sound"]))).await.ok(403);
    assert_eq!(refused["error"]["code"], "new_here", "{refused}");
    server.only_reads(&bob, false).await;
    say(&bob, &id, &["sound"], false).await;

    let lockdown = json!({ "minutes": 5, "read_only": true });
    ann.post(&format!("/servers/{id}/lockdown"), lockdown).await.ok(201);
    let refused = bob.put(&path, body(json!(["more"]))).await.ok(403);
    assert_eq!(refused["error"]["code"], "read_only", "{refused}");
    say(&ann, &id, &["hosting"], false).await;
    say(&bob, &id, &[], false).await;
}

#[sqlx::test]
async fn adding_is_limited_and_taking_away_is_not(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let path = format!("/servers/{id}/can-help");
    for n in 0..10 {
        say(&ann, &id, &[&format!("game {n}")], false).await;
    }
    ann.put(&path, json!({ "topics": ["more"], "not_now": false })).await.ok(429);
    say(&ann, &id, &["game 9"], true).await;
    ann.put(&path, json!({ "topics": ["game 9"], "not_now": false })).await.ok(429);
    say(&ann, &id, &[], true).await;
}

#[sqlx::test]
async fn a_long_list_comes_in_pages(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    server.allow_changes_without_event("members").await;
    sqlx::query(
        "WITH people AS (
             INSERT INTO users (id, username, display_name, password_hash)
             SELECT gen_random_uuid(), 'p' || n, 'P', '' FROM generate_series(1, 205) n
             RETURNING id),
         joined AS (
             INSERT INTO members (server_id, user_id, joined_seq) SELECT $1, id, 0 FROM people
             RETURNING server_id, user_id)
         SELECT count(*) FROM joined",
    )
    .bind(id.parse::<uuid::Uuid>().unwrap())
    .execute(&db)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO help_topics (id, server_id, user_id, words)
         SELECT gen_random_uuid(), server_id, user_id, 'sound' FROM members WHERE user_id <> $1",
    )
    .bind(ann.id.parse::<uuid::Uuid>().unwrap())
    .execute(&db)
    .await
    .unwrap();
    let mut all = seen(&ann, &id).await;
    assert_eq!(all.len(), 200);
    let path = format!("/servers/{id}/can-help?after={}", all[199].0);
    let rest = ann.get(&path).await.ok(200);
    all.extend(rest.as_array().unwrap().iter().map(|one| (text(&one["user_id"]), words(one))));
    assert_eq!(all.len(), 205);
    assert!(all.is_sorted_by(|a, b| a.0 < b.0));
}
