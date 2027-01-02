use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::common::{Client, TestServer, text};

async fn list(who: &Client) -> Value {
    who.get("/me/catch-up").await.ok(200)
}

/// What each entry is, what it says and how many more replies it stands for.
async fn entries(who: &Client) -> Vec<(String, String, i64)> {
    let entries = list(who).await["entries"].clone();
    let entry =
        |e: &Value| (text(&e["kind"]), text(&e["message"]["body"]), e["more"].as_i64().unwrap());
    entries.as_array().unwrap().iter().map(entry).collect()
}

async fn bodies(who: &Client) -> Vec<String> {
    entries(who).await.into_iter().map(|(_, body, _)| body).collect()
}

fn entry(kind: &str, body: &str, more: i64) -> (String, String, i64) {
    (kind.to_owned(), body.to_owned(), more)
}

async fn reply(who: &Client, channel: &str, root: &Value, body: &str) -> Value {
    let message = json!({ "body": body, "thread_root_id": root["id"] });
    who.post_message(channel, message).await.ok(201)
}

async fn new_channel(ann: &Client, server: &str) -> String {
    let body = json!({ "name": "other", "kind": "text" });
    text(&ann.post(&format!("/servers/{server}/channels"), body).await.ok(201)["id"])
}

async fn hide(ann: &Client, server: &str, channel: &str) {
    let details = ann.get(&format!("/servers/{server}")).await.ok(200);
    let everyone = text(&details["roles"][0]["id"]);
    let deny = json!({ "deny": ["view_channel"] });
    ann.put(&format!("/channels/{channel}/overrides/{everyone}"), deny).await.ok(204);
}

async fn unread(who: &Client, server: &str) -> Value {
    who.get(&format!("/servers/{server}")).await.ok(200)["channels"][0]["unread"].clone()
}

async fn see_mention(who: &Client, message: &Value, seen: bool) {
    let path = format!("/me/catch-up/mentions/{}", message["id"].as_str().unwrap());
    who.put(&path, json!({ "seen": seen })).await.ok(204);
}

async fn see_thread(who: &Client, root: &Value, to: Value) {
    let path = format!("/me/catch-up/threads/{}", root["id"].as_str().unwrap());
    who.put(&path, to).await.ok(204);
}

async fn see_all(who: &Client, servers: Value) {
    who.put("/me/catch-up/servers", json!({ "servers": servers })).await.ok(204);
}

#[sqlx::test]
async fn it_gathers_mentions_and_replies_from_every_server(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (one, first) = ann.create_server().await;
    let (two, second) = ann.create_server().await;
    let bob = server.join(&ann, &one, "bob").await;
    assert_eq!(entries(&bob).await, []);

    let own = bob.say(&first, "my question").await;
    let others = ann.say(&first, "ann's thread").await;
    reply(&bob, &first, &others, "I take part").await;
    let at_bob = format!("<@{}> hi", bob.id);
    ann.say(&first, &at_bob).await;
    ann.say(&first, "nothing to do with bob").await;
    reply(&ann, &first, &own, "an answer").await;
    reply(&ann, &first, &own, "a better answer").await;
    reply(&ann, &first, &others, "more in the thread").await;
    let in_thread = format!("<@{}> look", bob.id);
    reply(&ann, &first, &own, &in_thread).await;
    let expected = [
        entry("mention", &in_thread, 0),
        entry("thread", "more in the thread", 0),
        entry("reply", "a better answer", 1),
        entry("mention", &at_bob, 0),
    ];
    assert_eq!(entries(&bob).await, expected);
    // Nobody is told of what they wrote themselves, and it says nothing about others.
    assert_eq!(entries(&ann).await, [entry("reply", "I take part", 0)]);

    let code = ann.invite(&two).await;
    let before_bob = format!("<@{}> too early", bob.id);
    ann.say(&second, &before_bob).await;
    bob.post("/invites/accept", json!({ "code": code })).await.ok(200);
    let elsewhere = format!("<@{}> over here", bob.id);
    ann.say(&second, &elsewhere).await;
    assert_eq!(entries(&bob).await[0], entry("mention", &elsewhere, 0));
    assert_eq!(entries(&bob).await.len(), 5);

    server.anyone().get("/me/catch-up").await.ok(401);
}

#[sqlx::test]
async fn it_shows_nothing_from_a_channel_that_the_person_cannot_see(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let other = new_channel(&ann, &id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let own = bob.say(&other, "question").await;
    let seen = reply(&ann, &other, &own, "secret answer").await;
    let mention = ann.say(&other, &format!("<@{}> secret", bob.id)).await;
    ann.say(&channel, &format!("<@{}> open", bob.id)).await;
    assert_eq!(entries(&bob).await.len(), 3);

    hide(&ann, &id, &other).await;
    // Mentions from after they lost sight of it do not count either.
    ann.say(&other, &format!("<@{}> more secret", bob.id)).await;
    assert_eq!(bodies(&bob).await, [format!("<@{}> open", bob.id)]);
    assert!(!list(&bob).await.to_string().contains("secret"));
    let path = format!("/me/catch-up/mentions/{}", mention["id"].as_str().unwrap());
    bob.put(&path, json!({ "seen": true })).await.ok(404);
    let path = format!("/me/catch-up/threads/{}", own["id"].as_str().unwrap());
    bob.put(&path, json!({ "seq": seen["seq"] })).await.ok(404);

    // Nor anything from a server that they left, also not the old entries once they are back.
    bob.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    assert_eq!(list(&bob).await, json!({ "entries": [], "has_more": false, "servers": {} }));
    let code = ann.invite(&id).await;
    bob.post("/invites/accept", json!({ "code": code })).await.ok(200);
    assert_eq!(entries(&bob).await, []);
}

#[sqlx::test]
async fn ticking_off_leaves_the_channel_unread_and_reaches_all_devices(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let phone = server.sign_in("bob").await;
    let own = bob.say(&channel, "question").await;
    let first = ann.say(&channel, &format!("<@{}> one", bob.id)).await;
    reply(&ann, &channel, &own, "early").await;
    reply(&ann, &channel, &own, &format!("<@{}> two", bob.id)).await;
    let late = reply(&ann, &channel, &own, "late").await;
    let two = entry("mention", &format!("<@{}> two", bob.id), 0);
    let one = entry("mention", &format!("<@{}> one", bob.id), 0);
    let replies = entry("reply", "late", 1);
    let all = [replies.clone(), two.clone(), one.clone()];
    assert_eq!(entries(&bob).await, all);
    let (channel_unread, badge) = (unread(&bob, &id).await, async || {
        bob.get(&format!("/servers/{id}")).await.ok(200)["threads"].clone()
    });
    let badge_before = badge().await;

    let mut live = phone.live(json!({})).await;
    live.next_of("ready").await;
    let mut anns = ann.live(json!({})).await;
    anns.next_of("ready").await;
    see_mention(&bob, &first, true).await;
    assert_eq!(live.next().await, json!({ "type": "catch_up_changed" }));
    assert_eq!(entries(&phone).await, [replies.clone(), two.clone()]);
    // Doing it again changes nothing. Neither does ticking off a message that is no mention.
    see_mention(&bob, &first, true).await;
    see_mention(&bob, &own, true).await;

    // The mention among the replies has a tick of its own.
    see_thread(&bob, &own, json!({ "seq": late["seq"] })).await;
    live.next_of("catch_up_changed").await;
    assert_eq!(entries(&phone).await, std::slice::from_ref(&two));
    see_thread(&bob, &own, json!({ "seq": 1 })).await;
    assert_eq!(entries(&phone).await, std::slice::from_ref(&two));
    let newest = reply(&ann, &channel, &own, "newest").await;
    live.next_of("message_created").await;
    assert_eq!(entries(&phone).await, [entry("reply", "newest", 0), two.clone()]);
    let seen = list(&phone).await["entries"][0]["seen_seq"].clone();
    assert_eq!(seen, late["seq"]);

    // Taking back.
    see_thread(&bob, &own, json!({ "seq": newest["seq"] })).await;
    see_thread(&bob, &own, json!({ "seq": seen, "instead_of": newest["seq"] })).await;
    assert_eq!(entries(&phone).await, [entry("reply", "newest", 0), two.clone()]);
    // Too late: another tick came after it.
    see_thread(&bob, &own, json!({ "seq": 0, "instead_of": newest["seq"] })).await;
    assert_eq!(entries(&phone).await, [entry("reply", "newest", 0), two.clone()]);
    see_mention(&bob, &first, false).await;
    assert_eq!(entries(&phone).await, [entry("reply", "newest", 0), two, one]);
    let path = format!("/me/catch-up/threads/{}", own["id"].as_str().unwrap());
    bob.put(&path, json!({ "seq": 2, "instead_of": 2 })).await.ok(400);

    // None of it read anything, and nobody else heard of it.
    assert_eq!(unread(&bob, &id).await, channel_unread);
    assert_eq!(badge().await["mentioned"], badge_before["mentioned"]);
    assert_eq!(badge().await["unread"], badge_before["unread"]);
    assert_eq!(anns.next().await["kind"], "message_created");
    ann.say(&channel, "hello").await;
    assert_eq!(anns.next().await["kind"], "message_created");
}

#[sqlx::test]
async fn all_seen_spares_what_came_in_since_and_can_be_taken_back(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let own = bob.say(&channel, "question").await;
    ann.say(&channel, &format!("<@{}> one", bob.id)).await;
    reply(&ann, &channel, &own, "answer").await;
    let before = entries(&bob).await;
    let marks = list(&bob).await["servers"][&id].clone();
    assert_eq!(marks["seen_seq"], 0);
    let waiting = unread(&bob, &id).await;

    ann.say(&channel, &format!("<@{}> late", bob.id)).await;
    // Someone else's server does no harm.
    let stranger = Uuid::new_v4().to_string();
    let seq = json!({ "seq": marks["seq"] });
    see_all(&bob, json!({ &id: seq, stranger: seq })).await;
    let late = entry("mention", &format!("<@{}> late", bob.id), 0);
    assert_eq!(entries(&bob).await, std::slice::from_ref(&late));
    assert_eq!(list(&bob).await["servers"][&id]["seen_seq"], marks["seq"]);
    // A slow device can't undo that, and no mark can lie in the future.
    see_all(&bob, json!({ &id: { "seq": 1 } })).await;
    assert_eq!(entries(&bob).await, std::slice::from_ref(&late));
    assert_eq!(unread(&bob, &id).await.as_i64().unwrap(), waiting.as_i64().unwrap() + 1);

    let back = json!({ "seq": marks["seen_seq"], "instead_of": marks["seq"] });
    see_all(&bob, json!({ &id: back })).await;
    assert_eq!(entries(&bob).await, [vec![late], before].concat());

    see_all(&bob, json!({ &id: { "seq": i64::MAX } })).await;
    assert_eq!(entries(&bob).await, []);
    ann.say(&channel, &format!("<@{}> later", bob.id)).await;
    assert_eq!(entries(&bob).await.len(), 1);
}

#[sqlx::test]
async fn reading_deleting_and_unfollowing_take_entries_out(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let own = bob.say(&channel, "question").await;
    let root = own["id"].as_str().unwrap();
    ann.say(&channel, &format!("<@{}> one", bob.id)).await;
    let answer = reply(&ann, &channel, &own, "answer").await;
    let two = reply(&ann, &channel, &own, &format!("<@{}> two", bob.id)).await;
    assert_eq!(entries(&bob).await.len(), 3);

    // Reading the channel leaves its threads alone.
    bob.put(&format!("/channels/{channel}/read"), json!({ "seq": two["seq"] })).await.ok(204);
    assert_eq!(bodies(&bob).await, [text(&two["body"]), "answer".to_owned()]);
    let read = format!("/messages/{root}/read");
    bob.put(&read, json!({ "seq": answer["seq"] })).await.ok(204);
    assert_eq!(bodies(&bob).await, [text(&two["body"])]);

    // Deleting a message takes the tick with it.
    see_mention(&bob, &two, true).await;
    let count = async |table: &str| -> i64 {
        let query = format!("SELECT count(*) FROM {table}");
        sqlx::query_scalar(sqlx::AssertSqlSafe(query)).fetch_one(&server.db).await.unwrap()
    };
    assert_eq!(count("caught_up_mentions").await, 1);
    ann.delete(&format!("/messages/{}", two["id"].as_str().unwrap())).await.ok(204);
    assert_eq!(count("caught_up_mentions").await, 0);
    assert_eq!(entries(&bob).await, []);

    let three = reply(&ann, &channel, &own, "three").await;
    reply(&ann, &channel, &own, "four").await;
    ann.delete(&format!("/messages/{}", three["id"].as_str().unwrap())).await.ok(204);
    assert_eq!(entries(&bob).await, [entry("reply", "four", 0)]);
    reply(&ann, &channel, &own, &format!("<@{}> five", bob.id)).await;
    see_thread(&bob, &own, json!({ "seq": three["seq"] })).await;
    bob.put(&format!("/messages/{root}/follow"), json!({ "following": false })).await.ok(204);
    assert_eq!(entries(&bob).await, []);
    assert_eq!(count("caught_up_threads").await, 0);
    see_thread(&bob, &own, json!({ "seq": three["seq"] })).await;
    assert_eq!(count("caught_up_threads").await, 0);

    // An edit can take a mention out, and put one in.
    let six = ann.say(&channel, &format!("<@{}> six", bob.id)).await;
    assert_eq!(entries(&bob).await.len(), 1);
    let path = format!("/messages/{}", six["id"].as_str().unwrap());
    ann.patch(&path, json!({ "body": "six" })).await.ok(200);
    assert_eq!(entries(&bob).await, []);
    ann.patch(&path, json!({ "body": format!("<@{}>!", bob.id) })).await.ok(200);
    assert_eq!(entries(&bob).await.len(), 1);
}

#[sqlx::test]
async fn muted_channels_only_show_mentions(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let own = bob.say(&channel, "question").await;
    reply(&ann, &channel, &own, "answer").await;
    let mention = format!("<@{}> look", bob.id);
    reply(&ann, &channel, &own, &mention).await;
    assert_eq!(bodies(&bob).await, [mention.clone(), "answer".to_owned()]);

    let nothing = json!({ "level": "nothing" });
    bob.put(&format!("/channels/{channel}/notifications"), nothing.clone()).await.ok(204);
    assert_eq!(bodies(&bob).await, std::slice::from_ref(&mention));
    bob.put(&format!("/servers/{id}/notifications"), nothing).await.ok(204);
    let all = json!({ "level": "all" });
    bob.put(&format!("/channels/{channel}/notifications"), all).await.ok(204);
    assert_eq!(bodies(&bob).await.len(), 2);
    let follow = json!({ "level": null });
    bob.put(&format!("/channels/{channel}/notifications"), follow).await.ok(204);
    assert_eq!(bodies(&bob).await, std::slice::from_ref(&mention));

    // The same for muting, which leaves the levels alone.
    let level = json!({ "level": "mentions" });
    bob.put(&format!("/servers/{id}/notifications"), level).await.ok(204);
    for place in [format!("/channels/{channel}"), format!("/servers/{id}")] {
        let mute = format!("{place}/notifications/mute");
        assert_eq!(bodies(&bob).await.len(), 2);
        bob.put(&mute, json!({ "on": true })).await.ok(204);
        assert_eq!(bodies(&bob).await, std::slice::from_ref(&mention));
        bob.put(&mute, json!({ "on": false })).await.ok(204);
    }
    assert_eq!(bodies(&bob).await.len(), 2);
}

/// Writes a mention, or a reply if there is a `root`, as if it had been sent `days` ago.
async fn write_old(db: &PgPool, days: u64, from: &Client, to: &Client, root: &Value) -> Uuid {
    let age = Duration::from_secs(days * 24 * 60 * 60);
    let sent = (SystemTime::now() - age).duration_since(UNIX_EPOCH).unwrap();
    let id =
        uuid::Builder::from_unix_timestamp_millis(sent.as_millis() as u64, &[7; 10]).into_uuid();
    let is_mention = root["thread_root_id"].is_string();
    sqlx::query(
        "WITH written AS (
             INSERT INTO messages
                 (id, channel_id, seq, author_id, thread_root_id, body, nonce, created_at)
             SELECT $1, channel_id, seq, $2, CASE WHEN $4 THEN NULL ELSE id END, $1::text, $1,
                 now() - make_interval(days => $5)
             FROM messages WHERE id = $3::uuid RETURNING id, channel_id, seq)
         INSERT INTO mentions (message_id, user_id, channel_id, seq)
         SELECT id, $6, channel_id, seq FROM written WHERE $4",
    )
    .bind(id)
    .bind(from.id.parse::<Uuid>().unwrap())
    .bind(root["id"].as_str().unwrap())
    .bind(is_mention)
    .bind(days as i32)
    .bind(to.id.parse::<Uuid>().unwrap())
    .execute(db)
    .await
    .unwrap();
    id
}

#[sqlx::test]
async fn it_goes_back_30_days_and_forgets_ticks_after_that(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let own = bob.say(&channel, "question").await;
    let answer = reply(&ann, &channel, &own, "answer").await;
    // `answer` is itself in a thread, which makes these mentions.
    let fresh = write_old(&db, 29, &ann, &bob, &answer).await;
    write_old(&db, 31, &ann, &bob, &answer).await;
    write_old(&db, 32, &ann, &bob, &own).await;
    assert_eq!(bodies(&bob).await, ["answer".to_owned(), fresh.to_string()]);
    assert_eq!(entries(&bob).await[0], entry("reply", "answer", 0));

    see_mention(&bob, &json!({ "id": fresh }), true).await;
    let poll = json!({ "answers": ["yes", "no"], "several": false, "minutes": 60 });
    let poll = ann.post_message(&channel, json!({ "body": "?", "poll": poll })).await.ok(201);
    let tick = format!("/me/catch-up/polls/{}", text(&poll["id"]));
    bob.put(&tick, json!({ "seen": true })).await.ok(204);
    see_thread(&bob, &own, json!({ "seq": answer["seq"] })).await;
    see_all(&bob, json!({ &id: { "seq": answer["seq"] } })).await;
    let left = async || -> i64 {
        sqlx::query_scalar(
            "SELECT (SELECT count(*) FROM caught_up_mentions)
                 + (SELECT count(*) FROM caught_up_polls)
                 + (SELECT count(*) FROM caught_up_threads)
                 + (SELECT count(*) FROM caught_up_servers)",
        )
        .fetch_one(&db)
        .await
        .unwrap()
    };
    let age = async |days: i32| {
        for table in
            ["caught_up_mentions", "caught_up_polls", "caught_up_threads", "caught_up_servers"]
        {
            let query = format!("UPDATE {table} SET at = now() - make_interval(days => $1)");
            sqlx::query(sqlx::AssertSqlSafe(query)).bind(days).execute(&db).await.unwrap();
        }
        null9_server::events::clean_up_once(&db).await.unwrap();
    };
    age(29).await;
    assert_eq!(left().await, 4);
    age(31).await;
    assert_eq!(left().await, 0);
}

#[sqlx::test]
async fn it_comes_in_pages(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let roots = [bob.say(&channel, "a").await, bob.say(&channel, "b").await];
    let mut expected = Vec::new();
    for (n, root) in roots.iter().enumerate() {
        ann.say(&channel, &format!("<@{}> {n}", bob.id)).await;
        reply(&ann, &channel, root, &format!("reply {n}")).await;
        expected.extend([format!("<@{}> {n}", bob.id), format!("reply {n}")]);
    }
    expected.reverse();

    let mut found = Vec::new();
    let mut path = "/me/catch-up?limit=3".to_owned();
    loop {
        let page = bob.get(&path).await.ok(200);
        let entries = page["entries"].as_array().unwrap();
        found.extend(entries.iter().map(|e| text(&e["message"]["body"])));
        if page["has_more"] == false {
            assert_eq!(entries.len(), 1);
            break;
        }
        assert_eq!(entries.len(), 3);
        path = format!("/me/catch-up?limit=3&before={}", text(&entries[2]["message"]["id"]));
    }
    assert_eq!(found, expected);
}

#[sqlx::test]
async fn open_polls_stay_until_they_are_answered_or_ticked_off(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let own = bob.say(&channel, "question").await;
    let ask = async |who: &Client, question: &str, root: Value| {
        let poll = json!({ "answers": ["yes", "no"], "several": false, "minutes": 60 });
        let message = json!({ "body": question, "poll": poll, "thread_root_id": root });
        text(&who.post_message(&channel, message).await.ok(201)["id"])
    };
    let polls = async |who: &Client| -> Vec<String> {
        let entries = list(who).await["entries"].clone();
        let entries = entries.as_array().unwrap().iter();
        entries
            .map(|e| {
                assert_eq!(e["kind"], "poll");
                text(&e["message"]["id"])
            })
            .collect()
    };
    let first = ask(&ann, "first", Value::Null).await;
    // Listed once, although it is a mention and a reply as well.
    let second = ask(&ann, &format!("<@{}>?", bob.id), own["id"].clone()).await;
    let third = ask(&ann, "third", own["id"].clone()).await;
    ask(&bob, "bob's own", Value::Null).await;
    assert_eq!(polls(&bob).await, [third.clone(), second.clone(), first.clone()]);

    // Reading does not answer them.
    for path in [format!("/channels/{channel}"), format!("/messages/{}", text(&own["id"]))] {
        bob.put(&format!("{path}/read"), json!({ "seq": 1000 })).await.ok(204);
    }
    assert_eq!(polls(&bob).await.len(), 3);
    let vote = format!("/messages/{first}/vote");
    bob.put(&vote, json!({ "answers": [0] })).await.ok(200);
    assert_eq!(polls(&bob).await, [third.clone(), second.clone()]);
    bob.put(&vote, json!({ "answers": [] })).await.ok(200);
    assert_eq!(polls(&bob).await.len(), 3);
    ann.post(&format!("/messages/{first}/poll/end"), Value::Null).await.ok(200);
    assert_eq!(polls(&bob).await, [third.clone(), second.clone()]);

    let tick = format!("/me/catch-up/polls/{third}");
    bob.put(&tick, json!({ "seen": true })).await.ok(204);
    assert_eq!(polls(&bob).await, std::slice::from_ref(&second));
    bob.put(&tick, json!({ "seen": false })).await.ok(204);
    assert_eq!(polls(&bob).await.len(), 2);
    let marks = list(&bob).await["servers"][&id].clone();
    see_all(&bob, json!({ &id: { "seq": marks["seq"] } })).await;
    assert_eq!(polls(&bob).await.len(), 0);
    let back = json!({ "seq": marks["seen_seq"], "instead_of": marks["seq"] });
    see_all(&bob, json!({ &id: back })).await;
    assert_eq!(polls(&bob).await.len(), 2);

    let mute = format!("/channels/{channel}/notifications/mute");
    bob.put(&mute, json!({ "on": true })).await.ok(204);
    assert_eq!(entries(&bob).await.len(), 0);
    bob.put(&mute, json!({ "on": false })).await.ok(204);
    hide(&ann, &id, &channel).await;
    assert_eq!(entries(&bob).await.len(), 0);
    bob.put(&tick, json!({ "seen": true })).await.ok(404);
}
