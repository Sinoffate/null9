//! Messages with a question and answers to choose from.

use crate::common::{Client, Reply, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

/// A poll that ends in an hour.
fn poll(answers: Value, several: bool) -> Value {
    json!({ "body": "When do we play?",
        "poll": { "answers": answers, "several": several, "minutes": 60 } })
}

/// Makes a poll about three days and gives its id.
async fn ask(who: &Client, channel: &str, several: bool) -> String {
    let answers = json!(["Friday", "Saturday", "Sunday"]);
    text(&who.post_message(channel, poll(answers, several)).await.ok(201)["id"])
}

async fn vote(who: &Client, message: &str, answers: Value) -> Reply {
    who.put(&format!("/messages/{message}/vote"), json!({ "answers": answers })).await
}

async fn end(who: &Client, message: &str) -> Reply {
    who.post(&format!("/messages/{message}/poll/end"), Value::Null).await
}

/// How many chose each answer.
fn votes(message: &Value) -> Vec<i64> {
    let answers = message["poll"]["answers"].as_array().unwrap();
    answers.iter().map(|answer| answer["votes"].as_i64().unwrap()).collect()
}

/// Which answers are of the person who asked.
fn mine(message: &Value) -> Vec<bool> {
    let answers = message["poll"]["answers"].as_array().unwrap();
    answers.iter().map(|answer| answer["mine"].as_bool().unwrap()).collect()
}

async fn shown(who: &Client, message: &str) -> Value {
    who.get(&format!("/messages/{message}")).await.ok(200)
}

/// As if the hour had passed.
async fn let_time_pass(db: &PgPool) {
    sqlx::query("UPDATE polls SET ends_at = now() - interval '1 second'")
        .execute(db)
        .await
        .unwrap();
}

#[sqlx::test]
async fn people_vote_change_it_and_take_it_back(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let plain = ann.say(&channel, "hello").await;
    assert_eq!(plain["poll"], Value::Null);
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    assert_eq!(details["has_polls"], true);

    let message = ask(&ann, &channel, false).await;
    let new = shown(&bob, &message).await;
    let poll = &new["poll"];
    assert_eq!(poll["question"], "When do we play?");
    assert_eq!(
        (&poll["several"], &poll["ended"], &poll["voters"]),
        (&json!(false), &json!(false), &json!(0))
    );
    assert!(poll["ends_at"].is_string());
    assert_eq!(poll["answers"][1]["text"], "Saturday");

    assert_eq!(votes(&vote(&ann, &message, json!([1])).await.ok(200)), [0, 1, 0]);
    let now = vote(&bob, &message, json!([1])).await.ok(200);
    assert_eq!((votes(&now), mine(&now)), (vec![0, 2, 0], vec![false, true, false]));
    assert_eq!(now["poll"]["voters"], 2);
    let people =
        json!([{ "user_id": ann.id, "name": "ann" }, { "user_id": bob.id, "name": "bob" }]);
    assert_eq!(now["poll"]["answers"][1]["people"], people);
    assert_eq!(now["edited_at"], Value::Null);

    // Only one choice, so it moves.
    let now = vote(&bob, &message, json!([2])).await.ok(200);
    assert_eq!((votes(&now), mine(&now)), (vec![0, 1, 1], vec![false, false, true]));
    assert_eq!(mine(&shown(&ann, &message).await), [false, true, false]);
    let now = vote(&bob, &message, json!([])).await.ok(200);
    assert_eq!((votes(&now), &now["poll"]["voters"]), (vec![0, 1, 0], &json!(1)));
}

#[sqlx::test]
async fn several_answers_only_where_the_poll_allows_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let one = ask(&ann, &channel, false).await;
    vote(&ann, &one, json!([0, 1])).await.ok(400);
    let many = ask(&ann, &channel, true).await;
    let now = vote(&ann, &many, json!([0, 2, 0])).await.ok(200);
    assert_eq!((votes(&now), &now["poll"]["voters"]), (vec![1, 0, 1], &json!(1)));
    vote(&bob, &many, json!([2])).await.ok(200);
    let now = vote(&ann, &many, json!([1, 2])).await.ok(200);
    assert_eq!((votes(&now), &now["poll"]["voters"]), (vec![0, 1, 2], &json!(2)));
    for wrong in [json!([3]), json!([-1]), json!(["Friday"])] {
        let status = vote(&ann, &many, wrong.clone()).await.status;
        assert!((400..500).contains(&status), "{wrong}: {status}");
    }
    assert_eq!(votes(&shown(&ann, &many).await), [0, 1, 2]);
    let plain = text(&ann.say(&channel, "hello").await["id"]);
    vote(&ann, &plain, json!([0])).await.ok(404);
    end(&ann, &plain).await.ok(404);
}

#[sqlx::test]
async fn voting_twice_at_the_same_moment_counts_once(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let message = ask(&ann, &channel, false).await;
    let phone = server.sign_in("ann").await;
    let (a, b, c) = tokio::join!(
        vote(&ann, &message, json!([0])),
        vote(&phone, &message, json!([1])),
        vote(&ann, &message, json!([0])),
    );
    for reply in [a, b, c] {
        assert_eq!(votes(&reply.ok(200)).iter().sum::<i64>(), 1);
    }
    let count: i64 =
        sqlx::query_scalar("SELECT count(*) FROM poll_votes").fetch_one(&server.db).await.unwrap();
    assert_eq!(count, 1);
}

#[sqlx::test]
async fn others_see_the_count_live(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut anns = ann.live(json!({})).await;
    let mut bobs = bob.live(json!({})).await;
    anns.next_of("ready").await;
    bobs.next_of("ready").await;
    let message = ask(&ann, &channel, false).await;
    for live in [&mut anns, &mut bobs] {
        let new = live.next_of("message_created").await;
        assert_eq!(votes(&new["message"]), [0, 0, 0]);
    }
    vote(&bob, &message, json!([0])).await.ok(200);
    // This changes nothing, so nobody hears of it.
    vote(&bob, &message, json!([0])).await.ok(200);
    for (live, own) in [(&mut anns, false), (&mut bobs, true)] {
        let event = live.next_of("message_updated").await;
        assert_eq!(votes(&event["message"]), [1, 0, 0]);
        assert_eq!(mine(&event["message"])[0], own);
    }
    end(&ann, &message).await.ok(200);
    let next = bobs.next().await;
    assert_eq!(next["kind"], "message_updated", "{next}");
    assert_eq!(next["message"]["poll"]["ended"], true);
}

#[sqlx::test]
async fn no_votes_after_the_end_not_even_after_a_restart(db: PgPool) {
    let mut server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = ask(&ann, &channel, false).await;
    vote(&bob, &message, json!([0])).await.ok(200);
    let_time_pass(&db).await;
    let late = shown(&bob, &message).await;
    assert_eq!((&late["poll"]["ended"], votes(&late)), (&json!(true), vec![1, 0, 0]));
    for answers in [json!([1]), json!([])] {
        vote(&bob, &message, answers).await.ok(409);
    }
    server.stop().await;
    let server = TestServer::start(db).await;
    let bob = bob.on(&server);
    vote(&bob, &message, json!([1])).await.ok(409);
    assert_eq!(votes(&shown(&bob, &message).await), [1, 0, 0]);
}

#[sqlx::test]
async fn only_whoever_made_it_ends_it_early(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = ask(&bob, &channel, false).await;
    // Not even the owner, who can delete it.
    end(&ann, &message).await.ok(403);
    vote(&ann, &message, json!([0])).await.ok(200);
    let ended = end(&bob, &message).await.ok(200);
    assert_eq!(ended["poll"]["ended"], true);
    // Again changes nothing.
    assert_eq!(end(&bob, &message).await.ok(200)["poll"]["ends_at"], ended["poll"]["ends_at"]);
    vote(&ann, &message, json!([1])).await.ok(409);
    ann.delete(&format!("/messages/{message}")).await.ok(204);
}

#[sqlx::test]
async fn a_poll_has_two_to_ten_answers_and_an_end(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let days = |n: usize| -> Value { (0..n).map(|day| format!("Day {day}")).collect() };
    let send = async |answers: Value, minutes: i64, body: &str| {
        let poll = json!({ "answers": answers, "several": false, "minutes": minutes });
        ann.post_message(&channel, json!({ "body": body, "poll": poll })).await.status
    };
    assert_eq!(send(days(2), 60, "ok").await, 201);
    assert_eq!(send(days(10), 14 * 24 * 60, "ok").await, 201);
    for (answers, minutes, body) in [
        (days(1), 60, "one answer"),
        (days(11), 60, "eleven"),
        (json!(["Same", " Same "]), 60, "twice the same"),
        (json!(["Empty", " "]), 60, "an empty one"),
        (json!(["Long", "x".repeat(101)]), 60, "a long one"),
        (json!(["Lines", "a\nb"]), 60, "two lines"),
        (days(2), 59, "too short"),
        (days(2), 14 * 24 * 60 + 1, "too long"),
        (days(2), 60, " "),
        (days(2), 60, &"x".repeat(301)),
    ] {
        assert_eq!(send(answers, minutes, body).await, 400, "{body}");
    }
    let file = ann.announce(&channel, "a.txt", 5).await;
    assert_eq!(ann.upload(&file, b"hello".to_vec()).await, 204);
    let mut with_file = poll(days(2), false);
    with_file["file_ids"] = json!([file]);
    ann.post_message(&channel, with_file).await.ok(400);
}

#[sqlx::test]
async fn an_older_app_gets_it_as_text(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    // Nobody is mentioned by an answer.
    let answers = json!(["Friday", format!("<<@{}>", bob.id)]);
    let message = ann.post_message(&channel, poll(answers, false)).await.ok(201);
    let expected =
        format!("When do we play?\n\n- Friday\n- << @{}>\n\nUpdate Null9 to vote.", bob.id);
    assert_eq!(message["body"], expected);

    // Only what the person wrote as the question is searched.
    let path = format!("/servers/{id}/search");
    let found = bob.post(&path, json!({ "query": "play" })).await.ok(200);
    assert_eq!(found["messages"][0]["poll"]["question"], "When do we play?");
    let found = bob.post(&path, json!({ "query": "update" })).await.ok(200);
    assert!(found["messages"].as_array().unwrap().is_empty());
}

#[sqlx::test]
async fn the_question_mentions_people_and_counts_as_unread(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut asked = poll(json!(["yes", "no"]), false);
    asked["body"] = json!(format!("<@{}>, do you come?", bob.id));
    asked["nonce"] = json!(Uuid::new_v4());
    let message = text(&ann.post_message(&channel, asked.clone()).await.ok(201)["id"]);
    // Sent again because no answer came.
    assert_eq!(ann.post_message(&channel, asked).await.ok(200)["id"], json!(message));
    vote(&ann, &message, json!([0])).await.ok(200);
    let details = bob.get(&format!("/servers/{id}")).await.ok(200);
    let channels = details["channels"].as_array().unwrap();
    let shown = channels.iter().find(|c| c["id"] == json!(channel)).unwrap();
    assert_eq!((&shown["unread"], &shown["mentions"]), (&json!(1), &json!(1)));
}

#[sqlx::test]
async fn whoever_can_read_can_vote_and_nobody_else(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = ask(&ann, &channel, false).await;
    let own = format!("/channels/{channel}/overrides/members/{}", bob.id);
    let quiet = json!({ "deny": ["send_messages", "add_reactions"] });
    ann.put(&own, quiet).await.ok(204);
    bob.post_message(&channel, poll(json!(["a", "b"]), false)).await.ok(403);
    vote(&bob, &message, json!([0])).await.ok(200);

    let why = json!({ "minutes": 5 });
    let timeout = format!("/servers/{id}/timeouts/{}", bob.id);
    ann.put(&timeout, why).await.ok(200);
    vote(&bob, &message, json!([1])).await.ok(403);
    vote(&bob, &message, json!([])).await.ok(200);
    ann.delete(&timeout).await.ok(204);

    ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
    vote(&bob, &message, json!([0])).await.ok(404);
    bob.get(&format!("/messages/{message}/votes")).await.ok(404);
    let eve = server.admin("eve").await;
    vote(&eve, &message, json!([0])).await.ok(404);
    end(&eve, &message).await.ok(404);
    assert_eq!(votes(&shown(&ann, &message).await), [0, 0, 0]);
}

#[sqlx::test]
async fn a_message_names_ten_people_and_the_list_everyone(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let message = ask(&ann, &channel, false).await;
    sqlx::raw_sql(
        "INSERT INTO users (id, username, display_name, password_hash)
             SELECT gen_random_uuid(), 'p' || n, 'P' || n, '' FROM generate_series(1, 12) n;
         INSERT INTO poll_votes (message_id, position, user_id)
             SELECT p.message_id, 0, u.id FROM polls p, users u WHERE u.username LIKE 'p%';",
    )
    .execute(&server.db)
    .await
    .unwrap();
    let now = shown(&ann, &message).await;
    assert_eq!(votes(&now), [12, 0, 0]);
    let named = |poll: &Value| poll["answers"][0]["people"].as_array().unwrap().len();
    assert_eq!(named(&now["poll"]), 10);
    let all = ann.get(&format!("/messages/{message}/votes")).await.ok(200);
    assert_eq!((named(&all), &all["voters"]), (12, &json!(12)));
    let plain = text(&ann.say(&channel, "hello").await["id"]);
    ann.get(&format!("/messages/{plain}/votes")).await.ok(404);
}

#[sqlx::test]
async fn it_cannot_be_edited_and_goes_with_its_message(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let message = ask(&ann, &channel, false).await;
    vote(&ann, &message, json!([0])).await.ok(200);
    let path = format!("/messages/{message}");
    ann.patch(&path, json!({ "body": "Something else?" })).await.ok(409);
    ann.post_message(&channel, json!({ "body": "a reply", "thread_root_id": message }))
        .await
        .ok(201);
    ann.delete(&path).await.ok(204);
    let gone = shown(&ann, &message).await;
    assert_eq!((&gone["poll"], &gone["body"]), (&Value::Null, &json!("")));
    vote(&ann, &message, json!([0])).await.ok(404);
    let left: i64 = sqlx::query_scalar(
        "SELECT (SELECT count(*) FROM polls) + (SELECT count(*) FROM poll_answers)
             + (SELECT count(*) FROM poll_votes)",
    )
    .fetch_one(&server.db)
    .await
    .unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn a_poll_counts_for_slow_mode(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    ann.patch(&format!("/channels/{channel}"), json!({ "slow_mode_seconds": 30 })).await.ok(204);
    let asked = ask(&bob, &channel, false).await;
    let another = bob.post_message(&channel, poll(json!(["Yes", "No"]), false)).await;
    assert_eq!(another.ok(429)["error"]["code"], "slow_mode");
    // Voting is not writing.
    vote(&bob, &asked, json!([0])).await.ok(200);
}
