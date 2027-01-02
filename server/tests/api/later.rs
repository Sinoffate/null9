//! Messages that someone keeps to answer later, or marks as unread.

use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;
use tokio::time;
use uuid::Uuid;

use crate::common::{Client, Reply, TestServer, text};

async fn say(who: &Client, channel: &str, body: &str) -> String {
    text(&who.say(channel, body).await["id"])
}

async fn reply(who: &Client, channel: &str, root: &str, body: &str) -> Value {
    who.post_message(channel, json!({ "body": body, "thread_root_id": root })).await.ok(201)
}

async fn keep(who: &Client, message: &str) -> Reply {
    who.put(&format!("/messages/{message}/later"), Value::Null).await
}

async fn done(who: &Client, message: &str) -> Reply {
    who.delete(&format!("/messages/{message}/later")).await
}

/// The texts on the list, the last one kept first.
async fn kept(who: &Client) -> Vec<String> {
    let list = who.get("/me/later").await.ok(200);
    let entries = list["entries"].as_array().unwrap();
    let ids: Vec<&Value> = entries.iter().map(|entry| &entry["message"]["id"]).collect();
    assert_eq!(json!(ids), list["message_ids"], "only the first page is needed in these tests");
    entries.iter().map(|entry| text(&entry["message"]["body"])).collect()
}

/// How many left someone's list without them.
async fn gone(who: &Client) -> i64 {
    who.get("/me/later?limit=1").await.ok(200)["gone"].as_i64().unwrap()
}

/// How many messages the database still names, whether or not anyone can see them.
async fn stored(db: &PgPool) -> i64 {
    sqlx::query_scalar("SELECT count(message_id) FROM later").fetch_one(db).await.unwrap()
}

async fn unread(who: &Client, message: &str) -> Reply {
    who.put(&format!("/messages/{message}/unread"), Value::Null).await
}

async fn read(who: &Client, channel: &str, seq: &Value) {
    who.put(&format!("/channels/{channel}/read"), json!({ "seq": seq })).await.ok(204);
}

/// How far someone has read in the first channel of a server, and how much is unread there.
async fn state(who: &Client, server: &str) -> (i64, i64) {
    let channel = &who.get(&format!("/servers/{server}")).await.ok(200)["channels"][0];
    (channel["read_seq"].as_i64().unwrap(), channel["unread"].as_i64().unwrap())
}

async fn hide(ann: &Client, channel: &str, from: &Client) {
    let own = format!("/channels/{channel}/overrides/members/{}", from.id);
    ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
}

#[sqlx::test]
async fn the_list_has_the_last_one_kept_first_and_leads_to_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let (other, elsewhere) = ann.create_server().await;
    let first = say(&ann, &channel, "first").await;
    let answer = text(&reply(&ann, &channel, &first, "an answer").await["id"]);
    let far = say(&ann, &elsewhere, "far").await;
    assert!(kept(&ann).await.is_empty());
    for message in [&answer, &far, &first] {
        keep(&ann, message).await.ok(204);
    }
    // Again changes nothing, also not the place.
    keep(&ann, &answer).await.ok(204);
    assert_eq!(kept(&ann).await, ["first", "far", "an answer"]);

    let list = ann.get("/me/later?limit=2").await.ok(200);
    assert_eq!(list["has_more"], true);
    assert_eq!(list["message_ids"], json!([first, far, answer]));
    assert_eq!(list["entries"][0]["server_id"], json!(id));
    assert_eq!(list["entries"][1]["server_id"], json!(other));
    let next = format!("/me/later?limit=2&before={}", list["entries"][1]["number"]);
    let next = ann.get(&next).await.ok(200);
    assert_eq!(next["has_more"], false);
    assert_eq!(next["entries"].as_array().unwrap().len(), 1);
    let last = &next["entries"][0]["message"];
    assert_eq!((&last["id"], &last["thread_root_id"]), (&json!(answer), &json!(first)));

    for _ in 0..2 {
        done(&ann, &far).await.ok(204);
    }
    assert_eq!(kept(&ann).await, ["first", "an answer"]);
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200)["has_later"], true);
}

#[sqlx::test]
async fn only_that_persons_devices_learn_of_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = say(&ann, &channel, "a question").await;
    let mut phone = server.sign_in("bob").await.live(json!({})).await;
    let mut other = ann.live(json!({})).await;
    phone.next_of("ready").await;
    other.next_of("ready").await;

    keep(&bob, &message).await.ok(204);
    assert_eq!(phone.next().await, json!({ "type": "later_changed" }));
    // Nothing changed, so there is nothing to tell.
    keep(&bob, &message).await.ok(204);
    done(&ann, &message).await.ok(204);
    done(&bob, &message).await.ok(204);
    assert_eq!(phone.next().await, json!({ "type": "later_changed" }));
    done(&bob, &message).await.ok(204);
    keep(&bob, &message).await.ok(204);
    assert_eq!(phone.next().await, json!({ "type": "later_changed" }));
    assert!(kept(&ann).await.is_empty());
    assert_eq!(kept(&bob).await, ["a question"]);

    say(&ann, &channel, "last").await;
    assert_eq!(phone.next().await["message"]["body"], "last");
    assert_eq!(other.next().await["message"]["body"], "last");
}

#[sqlx::test]
async fn a_deleted_message_leaves_the_list(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let root = say(&ann, &channel, "a question").await;
    // So that an empty record of the question stays in the channel.
    reply(&ann, &channel, &root, "an answer").await;
    let theirs = say(&cat, &channel, "by cat").await;
    for message in [&root, &theirs] {
        keep(&bob, message).await.ok(204);
    }
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    ann.delete(&format!("/messages/{root}")).await.ok(204);
    live.next_of("later_changed").await;
    live.next_of("message_updated").await;
    assert_eq!(kept(&bob).await, ["by cat"]);
    for message in [&root, &Uuid::new_v4().to_string()] {
        keep(&bob, message).await.ok(404);
        unread(&bob, message).await.ok(404);
    }

    // The list says how many went, until the person has seen it. Never which ones.
    assert_eq!((gone(&bob).await, gone(&ann).await), (1, 0));
    bob.delete("/me/later/gone").await.ok(204);
    live.next_of("later_changed").await;
    assert_eq!((gone(&bob).await, kept(&bob).await), (0, vec!["by cat".to_owned()]));

    // With the account of whoever wrote it.
    let password = json!({ "password": crate::common::PASSWORD });
    cat.post("/me/delete", password).await.ok(204);
    while live.next().await["type"] != "resync" {}
    assert!(kept(&bob).await.is_empty());
    assert_eq!(stored(&db).await, 0);

    let last = say(&ann, &channel, "last").await;
    keep(&bob, &last).await.ok(204);
    ann.delete(&format!("/channels/{channel}")).await.ok(204);
    assert!(kept(&bob).await.is_empty());
    assert_eq!((stored(&db).await, gone(&bob).await), (0, 2));
}

#[sqlx::test]
async fn deleting_many_at_once_takes_them_off_every_list(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut messages = Vec::new();
    for body in ["one", "two", "three"] {
        messages.push(say(&ann, &channel, body).await);
        keep(&bob, messages.last().unwrap()).await.ok(204);
    }
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    let body = json!({ "id": Uuid::new_v4(), "message_ids": messages[..2] });
    ann.post(&format!("/channels/{channel}/messages/delete"), body).await.ok(200);
    live.next_of("later_changed").await;
    assert_eq!((kept(&bob).await, gone(&bob).await), (vec!["three".to_owned()], 2));
    assert_eq!(stored(&db).await, 1);
}

#[sqlx::test]
async fn a_channel_out_of_sight_takes_its_messages_off_the_list(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let made = json!({ "name": "secret", "kind": "text" });
    let made = ann.post(&format!("/servers/{id}/channels"), made).await.ok(201);
    let secret = text(&made["id"]);
    let open = say(&ann, &channel, "open").await;
    let hidden = say(&ann, &secret, "hidden").await;
    for message in [&open, &hidden] {
        keep(&bob, message).await.ok(204);
    }
    hide(&ann, &secret, &bob).await;
    assert_eq!(kept(&bob).await, ["open"]);
    assert_eq!((stored(&db).await, gone(&bob).await), (1, 1));
    keep(&bob, &hidden).await.ok(404);
    unread(&bob, &hidden).await.ok(404);
    // Seeing it again doesn't bring it back.
    let own = format!("/channels/{secret}/overrides/members/{}", bob.id);
    ann.put(&own, json!({})).await.ok(204);
    assert_eq!(kept(&bob).await, ["open"]);

    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    ann.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    live.next_of("later_changed").await;
    assert_eq!(stored(&db).await, 0);
    assert!(kept(&bob).await.is_empty());
    assert_eq!(gone(&bob).await, 2);
    keep(&bob, &open).await.ok(404);
}

/// Writes this many messages at once, past the limit for a person.
async fn many(db: &PgPool, who: &Client, channel: &str, count: i32) -> Vec<String> {
    let ids: Vec<Uuid> = sqlx::query_scalar(
        "INSERT INTO messages (id, channel_id, seq, author_id, body, nonce)
         SELECT gen_random_uuid(), $1, -n, $2, 'x', gen_random_uuid()
         FROM generate_series(1, $3) AS n RETURNING id",
    )
    .bind(channel.parse::<Uuid>().unwrap())
    .bind(who.id.parse::<Uuid>().unwrap())
    .bind(count)
    .fetch_all(db)
    .await
    .unwrap();
    ids.iter().map(Uuid::to_string).collect()
}

/// Keeps them without asking the server.
async fn keep_all(db: &PgPool, who: &Client, messages: &[String]) {
    let messages: Vec<Uuid> = messages.iter().map(|id| id.parse().unwrap()).collect();
    sqlx::query(
        "INSERT INTO later (user_id, message_id, number)
         SELECT $1, id, n FROM unnest($2::uuid[]) WITH ORDINALITY AS m (id, n)",
    )
    .bind(who.id.parse::<Uuid>().unwrap())
    .bind(messages)
    .execute(db)
    .await
    .unwrap();
}

#[sqlx::test]
async fn a_full_list_says_so_and_loses_nothing(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let made = json!({ "name": "secret", "kind": "text" });
    let made = ann.post(&format!("/servers/{id}/channels"), made).await.ok(201);
    let secret = text(&made["id"]);
    let mut messages = many(&db, &ann, &channel, 201).await;
    let (another, one_more) = (messages.pop().unwrap(), messages.pop().unwrap());
    messages.extend(many(&db, &ann, &secret, 1).await);
    keep_all(&db, &bob, &messages[1..]).await;
    assert_eq!(stored(&db).await, 199);

    // Two devices at once share the last place.
    let (one, two) = tokio::join!(keep(&bob, &one_more), keep(&bob, &another));
    let mut statuses = [one.status, two.status];
    statuses.sort();
    assert_eq!(statuses, [204, 409]);
    let left_out = if one.status == 409 { &one_more } else { &another };
    let refused = keep(&bob, left_out).await.ok(409);
    assert!(text(&refused["error"]["message"]).contains("200"), "{refused}");
    keep(&bob, &messages[1]).await.ok(204);
    assert_eq!(gone(&bob).await, 0);
    assert_eq!(stored(&db).await, 200);
    // Nobody else's list is full.
    keep(&ann, left_out).await.ok(204);

    // What they can't see any more takes up no place.
    hide(&ann, &secret, &bob).await;
    keep(&bob, left_out).await.ok(204);
    let list = bob.get("/me/later?limit=1").await.ok(200);
    assert_eq!(list["message_ids"].as_array().unwrap().len(), 200);
    assert_eq!(list["message_ids"][0], json!(left_out));
    // Neither does the count of those.
    assert_eq!(list["gone"], 1);
    for message in [&messages[1], left_out] {
        done(&bob, message).await.ok(204);
        keep(&bob, message).await.ok(204);
    }
}

#[sqlx::test]
async fn a_channel_is_unread_from_that_message_on(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let before = say(&ann, &channel, "before bob").await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut sent = Vec::new();
    for body in ["one", "two", "three"] {
        sent.push(ann.say(&channel, body).await);
    }
    let (joined, _) = state(&bob, &id).await;
    read(&bob, &channel, &sent[2]["seq"]).await;
    let mut phone = server.sign_in("bob").await.live(json!({})).await;
    let mut other = ann.live(json!({})).await;
    phone.next_of("ready").await;
    other.next_of("ready").await;

    let seq = |at: usize| sent[at]["seq"].as_i64().unwrap();
    unread(&bob, &text(&sent[1]["id"])).await.ok(204);
    let expected = json!({ "type": "channel_read", "channel_id": channel, "seq": seq(1) - 1 });
    assert_eq!(phone.next().await, expected);
    assert_eq!(state(&bob, &id).await, (seq(1) - 1, 2));

    // A later one is unread already, and nothing before it may count as read because of this.
    unread(&bob, &text(&sent[2]["id"])).await.ok(204);
    assert_eq!(state(&bob, &id).await, (seq(1) - 1, 2));
    // Nothing from before they joined ever counts.
    unread(&bob, &before).await.ok(204);
    assert_eq!(phone.next().await["seq"], json!(joined));
    assert_eq!(state(&bob, &id).await, (joined, 3));

    read(&bob, &channel, &sent[2]["seq"]).await;
    assert_eq!(phone.next().await["seq"], sent[2]["seq"]);
    assert_eq!(state(&bob, &id).await, (seq(2), 0));
    // Ann hears nothing of all this.
    ann.say(&channel, "last").await;
    assert_eq!(other.next().await["message"]["body"], "last");

    // What a voice channel holds outside of threads is never unread.
    let voice = ann.voice_channel(&id).await;
    let stream = json!({ "title": "a game", "nonce": Uuid::new_v4() });
    let stream = ann.post(&format!("/channels/{voice}/streams"), stream).await.ok(201);
    unread(&bob, &text(&stream["id"])).await.ok(409);
}

#[sqlx::test]
async fn a_thread_is_unread_from_that_reply_on(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let root = ann.say(&channel, "a question").await;
    let root_id = text(&root["id"]);
    let one = reply(&ann, &channel, &root_id, "one").await;
    let two = reply(&ann, &channel, &root_id, "two").await;
    read(&bob, &channel, &two["seq"]).await;
    let (read_to, _) = state(&bob, &id).await;
    let mut phone = server.sign_in("bob").await.live(json!({})).await;
    phone.next_of("ready").await;
    let thread = async || {
        let list = bob.get(&format!("/servers/{id}/threads")).await.ok(200);
        let thread = &list["threads"][0];
        (thread["read_seq"].as_i64(), thread["unread"].as_i64())
    };
    let seq = |reply: &Value| reply["seq"].as_i64().unwrap();

    // Only followed threads are ever unread, so this follows it.
    assert_eq!(thread().await, (None, None));
    unread(&bob, &text(&two["id"])).await.ok(204);
    let followed = json!({ "type": "thread_followed", "root_id": root_id, "following": true });
    assert_eq!(phone.next().await, followed);
    assert_eq!(thread().await, (Some(seq(&two) - 1), Some(1)));

    let mark = format!("/messages/{root_id}/read");
    bob.put(&mark, json!({ "seq": two["seq"] })).await.ok(204);
    phone.next_of("thread_read").await;
    unread(&bob, &text(&one["id"])).await.ok(204);
    let expected = json!({ "type": "thread_read", "root_id": root_id, "seq": seq(&one) - 1 });
    assert_eq!(phone.next().await, expected);
    assert_eq!(thread().await, (Some(seq(&one) - 1), Some(2)));
    unread(&bob, &text(&two["id"])).await.ok(204);
    assert_eq!(thread().await, (Some(seq(&one) - 1), Some(2)));

    // The channel is something else, and its message starts the thread.
    assert_eq!(state(&bob, &id).await, (read_to, 0));
    unread(&bob, &root_id).await.ok(204);
    assert_eq!(state(&bob, &id).await, (seq(&root) - 1, 1));
    assert_eq!(thread().await, (Some(seq(&one) - 1), Some(2)));
}

#[sqlx::test]
async fn a_phone_tells_nothing_twice_because_of_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let everything = json!({ "level": "all" });
    bob.put(&format!("/servers/{id}/notifications"), everything).await.ok(204);
    let sent = ann.say(&channel, "a question").await;
    let root = text(&sent["id"]);
    let answer = reply(&ann, &channel, &root, "an answer").await;
    read(&bob, &channel, &sent["seq"]).await;
    unread(&bob, &root).await.ok(204);
    unread(&bob, &text(&answer["id"])).await.ok(204);
    let mut phone = bob.quiet().await;
    assert_eq!(phone.next().await, json!({ "notices": [] }));

    // Again, after the thread was followed and read.
    let mark = format!("/messages/{root}/read");
    bob.put(&mark, json!({ "seq": answer["seq"] })).await.ok(204);
    unread(&bob, &text(&answer["id"])).await.ok(204);
    let heard = time::timeout(Duration::from_secs(5), phone.next()).await;
    assert!(heard.is_err(), "{heard:?}");

    // What comes after that is new.
    reply(&ann, &channel, &root, "another").await;
    assert_eq!(phone.next().await["notices"][0]["body"], "another");
    ann.say(&channel, "news").await;
    let told = phone.next().await;
    let told: Vec<&Value> =
        told["notices"].as_array().unwrap().iter().map(|notice| &notice["body"]).collect();
    assert_eq!(told, ["news", "another"]);
}
