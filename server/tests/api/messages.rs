use crate::common::{TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;

fn bodies(page: &Value) -> Vec<String> {
    page["messages"].as_array().unwrap().iter().map(|m| text(&m["body"])).collect()
}

#[sqlx::test]
async fn sending_again_does_not_post_twice(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let message = json!({ "body": "once", "nonce": uuid::Uuid::new_v4() });
    let (a, b) = tokio::join!(
        ann.post_message(&channel, message.clone()),
        ann.post_message(&channel, message.clone())
    );
    let mut statuses = [a.status, b.status];
    statuses.sort();
    assert_eq!(statuses, [200, 201]);
    assert_eq!(a.body["id"], b.body["id"]);
    let page = ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert_eq!(bodies(&page), ["once"]);
}

#[sqlx::test]
async fn history_pages_both_ways_without_gaps(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    for n in 1..=5 {
        ann.say(&channel, &n.to_string()).await;
    }
    let path = format!("/channels/{channel}/messages?limit=2");
    let newest = ann.get(&path).await.ok(200);
    assert_eq!(
        (bodies(&newest), &newest["has_more"]),
        (vec!["4".into(), "5".into()], &json!(true))
    );
    let older = ann.get(&format!("{path}&before={}", newest["messages"][0]["seq"])).await.ok(200);
    assert_eq!(bodies(&older), ["2", "3"]);
    let oldest = ann.get(&format!("{path}&before={}", older["messages"][0]["seq"])).await.ok(200);
    assert_eq!((bodies(&oldest), &oldest["has_more"]), (vec!["1".into()], &json!(false)));
    let next = ann.get(&format!("{path}&after={}", oldest["messages"][0]["seq"])).await.ok(200);
    assert_eq!((bodies(&next), &next["has_more"]), (vec!["2".into(), "3".into()], &json!(true)));
    ann.get(&format!("{path}&after=1&before=2")).await.ok(400);
}

#[sqlx::test]
async fn replies_stay_in_their_thread(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let root = ann.say(&channel, "question").await;
    let reply = json!({ "body": "answer", "thread_root_id": root["id"] });
    let answer = ann.post_message(&channel, reply).await.ok(201);

    let timeline = ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert_eq!(bodies(&timeline), ["question"]);
    assert_eq!(timeline["messages"][0]["reply_count"], 1);
    assert_eq!(timeline["messages"][0]["last_reply_at"], answer["created_at"]);
    assert_eq!(timeline["messages"][0]["last_reply_by"], ann.id);
    let replies = format!("/messages/{}/replies", text(&root["id"]));
    assert_eq!(bodies(&ann.get(&replies).await.ok(200)), ["answer"]);
    let start = format!("/messages/{}", text(&answer["thread_root_id"]));
    assert_eq!(ann.get(&start).await.ok(200), timeline["messages"][0]);

    let nested = json!({ "body": "x", "thread_root_id": answer["id"] });
    ann.post_message(&channel, nested).await.ok(400);
    let other = ann
        .post(&format!("/servers/{id}/channels"), json!({ "name": "b", "kind": "text" }))
        .await
        .ok(201);
    let elsewhere = json!({ "body": "x", "thread_root_id": root["id"] });
    ann.post_message(&text(&other["id"]), elsewhere).await.ok(400);

    // A deleted question still holds its thread together, and goes with the last reply.
    ann.delete(&format!("/messages/{}", text(&root["id"]))).await.ok(204);
    let timeline = ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert_eq!(
        (&timeline["messages"][0]["deleted"], &timeline["messages"][0]["body"]),
        (&json!(true), &json!(""))
    );
    assert_eq!(ann.get(&start).await.ok(200), timeline["messages"][0]);
    ann.delete(&format!("/messages/{}", text(&answer["id"]))).await.ok(204);
    let timeline = ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert_eq!(timeline["messages"], json!([]));
}

#[sqlx::test]
async fn deleting_a_message_erases_its_text(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let message = text(&ann.say(&channel, "regrettable").await["id"]);
    ann.delete(&format!("/messages/{message}")).await.ok(204);
    ann.patch(&format!("/messages/{message}"), json!({ "body": "back" })).await.ok(404);
    let left: i64 = sqlx::query_scalar(
        "SELECT (SELECT count(*) FROM messages m WHERE m::text LIKE '%regrettable%')
              + (SELECT count(*) FROM events e WHERE e::text LIKE '%regrettable%')",
    )
    .fetch_one(&server.db)
    .await
    .unwrap();
    assert_eq!(left, 0);
    let found = ann.post(&format!("/servers/{id}/search"), json!({ "query": "regrettable" })).await;
    assert_eq!(found.ok(200)["messages"], json!([]));
}

#[sqlx::test]
async fn search_understands_code_and_phrases(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let first = ann.say(&channel, "Call `parse_config(path)` before start").await;
    ann.say(&channel, "The config parser is slow").await;
    ann.say(&channel, "日本語 Grüße").await;
    let search = async |body: Value| {
        bodies(&ann.post(&format!("/servers/{id}/search"), body).await.ok(200)).len()
    };
    assert_eq!(search(json!({ "query": "parse_config" })).await, 1);
    assert_eq!(search(json!({ "query": "CONFIG" })).await, 2);
    assert_eq!(search(json!({ "query": "config -parser" })).await, 1);
    assert_eq!(search(json!({ "query": "\"config parser\"" })).await, 1);
    assert_eq!(search(json!({ "query": "grüße" })).await, 1);
    assert_eq!(search(json!({ "query": "'; DROP TABLE messages; --" })).await, 0);
    assert_eq!(search(json!({ "query": "config", "before": first["seq"] })).await, 0);
    assert_eq!(search(json!({ "query": "config", "author_id": uuid::Uuid::nil() })).await, 0);
}

#[sqlx::test]
async fn unread_and_mentions_follow_the_person(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    ann.say(&channel, "before bob").await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let counts = async || {
        let details = bob.get(&format!("/servers/{id}")).await.ok(200);
        let c = &details["channels"][0];
        (c["unread"].as_i64().unwrap(), c["mentions"].as_i64().unwrap())
    };
    assert_eq!(counts().await, (0, 0));

    let root = ann.say(&channel, &format!("hi <@{}> and <@{}>", bob.id, eve.id)).await;
    let reply = format!("<@{}> see this", bob.id);
    let reply = json!({ "body": reply, "thread_root_id": root["id"] });
    let reply = ann.post_message(&channel, reply).await.ok(201);
    bob.say(&channel, "my own words are not unread").await;
    // The mention inside the thread counts there, not here.
    assert_eq!(counts().await, (1, 1));

    ann.patch(&format!("/messages/{}", text(&reply["id"])), json!({ "body": "never mind" }))
        .await
        .ok(200);
    assert_eq!(counts().await, (1, 1));
    let root = format!("/messages/{}", text(&root["id"]));
    ann.patch(&root, json!({ "body": "never mind" })).await.ok(200);
    assert_eq!(counts().await, (1, 0));
    let read = format!("/channels/{channel}/read");
    bob.put(&read, json!({ "seq": i64::MAX })).await.ok(204);
    assert_eq!(counts().await, (0, 0));
    bob.put(&read, json!({ "seq": 0 })).await.ok(204);
    assert_eq!(counts().await, (0, 0));
    ann.say(&channel, "new").await;
    assert_eq!(counts().await, (1, 0));
}

#[sqlx::test]
async fn a_flood_of_messages_is_slowed_down(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let mut slowed = false;
    for _ in 0..40 {
        slowed |= ann.post_message(&channel, json!({ "body": "spam" })).await.status == 429;
    }
    assert!(slowed);
}

#[sqlx::test]
async fn nothing_is_saved_once_the_author_is_removed(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let old = text(&bob.say(&channel, "before").await["id"]);
    server.allow_changes_without_event("members").await;

    // Hold the server's lock, as a kick does, while Bob's requests pile up behind it.
    let mut kick = server.db.begin().await.unwrap();
    sqlx::query("SELECT FROM servers WHERE id = $1::uuid FOR NO KEY UPDATE")
        .bind(&id)
        .execute(&mut *kick)
        .await
        .unwrap();
    let send = tokio::spawn({
        let (bob, channel) = (bob.clone(), channel.clone());
        async move { bob.post_message(&channel, json!({ "body": "after" })).await.status }
    });
    let edit = tokio::spawn({
        let (bob, path) = (bob.clone(), format!("/messages/{old}"));
        async move { bob.patch(&path, json!({ "body": "after" })).await.status }
    });
    let waiting = async || -> i64 {
        sqlx::query_scalar(
            "SELECT count(*) FROM pg_stat_activity
             WHERE datname = current_database() AND wait_event_type = 'Lock'",
        )
        .fetch_one(&server.db)
        .await
        .unwrap()
    };
    while waiting().await < 2 {
        tokio::time::sleep(std::time::Duration::from_millis(10)).await;
    }
    sqlx::query("DELETE FROM members WHERE user_id = $1::uuid")
        .bind(&bob.id)
        .execute(&mut *kick)
        .await
        .unwrap();
    kick.commit().await.unwrap();
    assert_eq!((send.await.unwrap(), edit.await.unwrap()), (404, 404));
    let page = ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert_eq!(bodies(&page), ["before"]);
}

#[sqlx::test]
async fn people_follow_the_threads_they_take_part_in(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let root = text(&ann.say(&channel, "question").await["id"]);
    let reply = async |who: &crate::common::Client, body: &str| {
        let message = json!({ "body": body, "thread_root_id": root });
        who.post_message(&channel, message).await.ok(201)["seq"].as_i64().unwrap()
    };
    // For each followed thread: unread replies and mentions. The badge must agree.
    let threads = async |who: &crate::common::Client| {
        let list = who.get(&format!("/servers/{id}/threads")).await.ok(200)["threads"].clone();
        let list: Vec<(i64, i64)> = (list.as_array().unwrap().iter())
            .map(|t| (t["unread"].as_i64().unwrap(), t["mentions"].as_i64().unwrap()))
            .collect();
        let badge = who.get(&format!("/servers/{id}")).await.ok(200)["threads"].clone();
        assert_eq!(badge["unread"], list.iter().filter(|t| t.0 > 0).count());
        assert_eq!(badge["mentioned"], list.iter().filter(|t| t.1 > 0).count());
        list
    };

    assert_eq!(threads(&ann).await, []);
    reply(&bob, "answer").await;
    assert_eq!((threads(&ann).await, threads(&bob).await), (vec![(1, 0)], vec![(0, 0)]));
    assert_eq!(threads(&cat).await, []);
    let last = reply(&bob, &format!("<@{}> knows", cat.id)).await;
    assert_eq!((threads(&ann).await, threads(&cat).await), (vec![(2, 0)], vec![(1, 1)]));

    cat.put(&format!("/messages/{root}/read"), json!({ "seq": last })).await.ok(204);
    cat.put(&format!("/messages/{root}/read"), json!({ "seq": 0 })).await.ok(204);
    assert_eq!(threads(&cat).await, [(0, 0)]);

    // Someone who stops following stays out until they reply or are mentioned.
    let follow = format!("/messages/{root}/follow");
    for who in [&ann, &cat] {
        who.put(&follow, json!({ "following": false })).await.ok(204);
    }
    reply(&bob, "anyone?").await;
    assert_eq!((threads(&ann).await, threads(&cat).await), (vec![], vec![]));
    reply(&bob, &format!("<@{}>?", cat.id)).await;
    assert_eq!((threads(&ann).await, threads(&cat).await), (vec![], vec![(1, 1)]));
    ann.put(&follow, json!({ "following": true })).await.ok(204);
    assert_eq!(threads(&ann).await, [(0, 0)]);

    // Editing in a mention counts, but only the first time.
    let edit = async |message: &str, body: String| {
        bob.patch(&format!("/messages/{message}"), json!({ "body": body })).await.ok(200);
    };
    cat.put(&follow, json!({ "following": false })).await.ok(204);
    let late = json!({ "body": "hm", "thread_root_id": root });
    let late = text(&bob.post_message(&channel, late).await.ok(201)["id"]);
    edit(&late, format!("<@{}>!", cat.id)).await;
    assert_eq!(threads(&cat).await, [(1, 1)]);
    cat.put(&follow, json!({ "following": false })).await.ok(204);
    edit(&late, format!("<@{}>!!", cat.id)).await;
    assert_eq!(threads(&cat).await, []);
    cat.put(&follow, json!({ "following": true })).await.ok(204);

    // Losing sight of the channel hides its threads.
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let everyone = text(&details["roles"][0]["id"]);
    let hide = json!({ "deny": ["view_channel"] });
    ann.put(&format!("/channels/{channel}/overrides/{everyone}"), hide).await.ok(204);
    assert_eq!(threads(&cat).await, []);
    cat.put(&follow, json!({ "following": true })).await.ok(404);
    cat.put(&format!("/messages/{root}/read"), json!({ "seq": 1 })).await.ok(404);
}
