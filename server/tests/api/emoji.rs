//! A server's own emoji, in messages and as reactions.

use base64::{Engine, prelude::BASE64_STANDARD};
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, Reply, TestServer, text},
    profiles,
};

/// The outline of a still emoji with this much in it.
pub fn image(size: usize) -> Vec<u8> {
    let mut file = b"\x89PNG\r\n\x1a\n".to_vec();
    let header = [0, 0, 0, 128, 0, 0, 0, 128, 8, 6, 0, 0, 0];
    for (kind, data) in [(b"IHDR", &header[..]), (b"IDAT", &vec![7; size]), (b"IEND", b"")] {
        file.extend((data.len() as u32).to_be_bytes());
        file.extend(kind);
        file.extend(data);
        file.extend([0; 4]);
    }
    file
}

pub async fn send(who: &Client, server: &str, name: &str, image: &[u8]) -> Reply {
    let body = json!({ "name": name, "image": BASE64_STANDARD.encode(image) });
    who.post(&format!("/servers/{server}/emoji"), body).await
}

/// Adds one and returns its id.
pub async fn add(who: &Client, server: &str, name: &str) -> String {
    text(&send(who, server, name, &image(9)).await.ok(201)["id"])
}

async fn names(who: &Client, server: &str) -> Vec<String> {
    let all = who.get(&format!("/servers/{server}/emoji")).await.ok(200);
    all["emoji"].as_array().unwrap().iter().map(|emoji| text(&emoji["name"])).collect()
}

async fn load(who: &Client, id: &str) -> (u16, Vec<u8>) {
    let response = who.raw(Method::GET, &format!("/emoji/{id}")).send().await.unwrap();
    (response.status().as_u16(), response.bytes().await.unwrap().to_vec())
}

async fn react(who: &Client, message: &str, body: Value) -> Reply {
    who.put(&format!("/messages/{message}/reactions"), body).await
}

/// What an app shows that knows nothing of custom emoji, and how many reacted.
fn shown(message: &Value) -> Vec<(String, i64)> {
    let reactions = message["reactions"].as_array().unwrap().iter();
    reactions.map(|r| (text(&r["emoji"]), r["count"].as_i64().unwrap())).collect()
}

#[sqlx::test]
async fn someone_adds_renames_and_removes_one_and_others_hear_of_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let eve = server.admin("eve").await;
    // Older apps know only the permission that this one was split off from.
    let role = ann.give_role(&id, &bob, json!(["manage_server"])).await;
    let only = json!({ "permissions": ["manage_emoji"], "knows_parts": true });
    ann.patch(&format!("/servers/{id}/roles/{role}"), only).await.ok(200);
    let mut live = cat.live(json!({})).await;
    live.next_of("ready").await;
    let all = format!("/servers/{id}/emoji");

    let added = send(&bob, &id, "Party", &image(9)).await.ok(201);
    live.next_of("emoji_changed").await;
    assert_eq!((&added["name"], &added["added_by"]), (&json!("party"), &json!(bob.id)));
    let listed = cat.get(&all).await.ok(200);
    assert_eq!(listed, json!({ "emoji": [added], "max_bytes": 1_000_000 }));
    let party = text(&added["id"]);
    assert_eq!(load(&cat, &party).await, (200, image(9)));
    let response = cat.raw(Method::GET, &format!("/emoji/{party}")).send().await.unwrap();
    assert_eq!(response.headers()["content-type"], "application/octet-stream");
    assert_eq!(response.headers()["content-security-policy"], "default-src 'none'; sandbox");

    // Names are unique, whatever their capitals.
    send(&bob, &id, "PARTY", &image(9)).await.ok(409);
    add(&bob, &id, "dance").await;
    let one = format!("{all}/{party}");
    bob.patch(&one, json!({ "name": "dance" })).await.ok(409);
    bob.patch(&one, json!({ "name": "rave" })).await.ok(204);
    assert_eq!(names(&cat, &id).await, ["dance", "rave"]);

    // It takes the permission, and others learn nothing.
    send(&cat, &id, "mine", &image(9)).await.ok(403);
    cat.patch(&one, json!({ "name": "mine" })).await.ok(403);
    cat.delete(&one).await.ok(403);
    let (hers, _) = eve.create_server().await;
    eve.get(&all).await.ok(404);
    send(&eve, &id, "mine", &image(9)).await.ok(404);
    for path in [&one, &format!("/servers/{hers}/emoji/{party}")] {
        eve.patch(path, json!({ "name": "mine" })).await.ok(404);
        eve.delete(path).await.ok(404);
    }
    assert_eq!(load(&eve, &party).await.0, 404);

    bob.delete(&one).await.ok(204);
    bob.delete(&one).await.ok(404);
    assert_eq!(names(&cat, &id).await, ["dance"]);
    assert_eq!(load(&cat, &party).await.0, 404);
    let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
    let entries: Vec<_> = log["entries"].as_array().unwrap()[..4]
        .iter()
        .map(|entry| (text(&entry["action"]), entry["details"]["name"].clone()))
        .collect();
    assert_eq!(
        entries,
        [
            ("emoji_removed".into(), json!("rave")),
            ("emoji_renamed".into(), json!({ "from": "party", "to": "rave" })),
            ("emoji_added".into(), json!("dance")),
            ("emoji_added".into(), json!("party")),
        ]
    );
}

#[sqlx::test]
async fn only_what_the_app_makes_is_accepted(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    for name in ["", "a", "a b", "a:b", "123", "é_é", "<b>", &"x".repeat(33)] {
        send(&ann, &id, name, &image(9)).await.ok(400);
    }
    for file in [b"GIF89a".to_vec(), vec![], profiles::picture(), image(500_000)] {
        send(&ann, &id, "party", &file).await.ok(400);
    }
    let path = format!("/servers/{id}/emoji");
    for body in [json!({ "name": "party" }), json!({ "name": "party", "image": "%" }), json!([])] {
        ann.post(&path, body).await.ok(400);
    }
    let body = json!({ "name": "party", "image": "x".repeat(700_000) });
    ann.post(&path, body).await.ok(400);
    assert!(names(&ann, &id).await.is_empty());

    // Together they can have 1 MB here. Removing one makes room at once.
    let first = text(&send(&ann, &id, "one", &image(490_000)).await.ok(201)["id"]);
    send(&ann, &id, "two", &image(490_000)).await.ok(201);
    send(&ann, &id, "three", &image(490_000)).await.ok(409);
    ann.delete(&format!("{path}/{first}")).await.ok(204);
    send(&ann, &id, "three", &image(490_000)).await.ok(201);
    // Another server has room of its own.
    let (other, _) = ann.create_server().await;
    send(&ann, &other, "one", &image(490_000)).await.ok(201);
}

#[sqlx::test]
async fn a_message_keeps_the_emoji_it_was_sent_with(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let (other, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let party = add(&ann, &id, "party").await;
    add(&ann, &other, "elsewhere").await;
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;

    let plain = bob.say(&channel, "at 10:30:15, :nothing: and :elsewhere:").await;
    assert!(plain.get("emoji").is_none());
    let sent = bob.say(&channel, "hi :Party: and :party:").await;
    assert_eq!(sent["body"], "hi :Party: and :party:");
    assert_eq!(sent["emoji"], json!({ "party": party }));
    live.next_of("message_created").await;
    assert_eq!(live.next_of("message_created").await["message"]["emoji"], sent["emoji"]);
    let message = format!("/messages/{}", text(&sent["id"]));

    // Another one gets the name. The old message still means the first.
    let one = format!("/servers/{id}/emoji/{party}");
    ann.patch(&one, json!({ "name": "rave" })).await.ok(204);
    let new = add(&ann, &id, "party").await;
    assert_eq!(bob.get(&message).await.ok(200)["emoji"], json!({ "party": party }));
    assert_eq!(bob.say(&channel, ":party:").await["emoji"], json!({ "party": new }));
    let edited = json!({ "body": ":party: :rave: :party:!" });
    let edited = bob.patch(&message, edited).await.ok(200);
    assert_eq!(edited["emoji"], json!({ "party": party, "rave": party }));

    // Once it is gone, its name means what others use it for now.
    ann.delete(&one).await.ok(204);
    assert_eq!(bob.get(&message).await.ok(200)["body"], ":party: :rave: :party:!");
    let edited = bob.patch(&message, json!({ "body": ":party: :rave:" })).await.ok(200);
    assert_eq!(edited["emoji"], json!({ "party": new }));
    let edited = bob.patch(&message, json!({ "body": "party" })).await.ok(200);
    assert!(edited.get("emoji").is_none());

    bob.patch(&message, json!({ "body": ":party:" })).await.ok(200);
    bob.delete(&message).await.ok(204);
    let left: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM messages WHERE deleted_at IS NOT NULL AND emoji IS NOT NULL",
    )
    .fetch_one(&server.db)
    .await
    .unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn people_react_with_one(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let (other, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let party = add(&ann, &id, "party").await;
    let elsewhere = add(&ann, &other, "elsewhere").await;
    let message = text(&ann.say(&channel, "hello").await["id"]);

    let body = json!({ "custom_id": party, "reacted": true });
    let after = react(&ann, &message, body.clone()).await.ok(200);
    assert_eq!(after["reactions"][0]["custom_id"], json!(party));
    assert_eq!(shown(&after), [(":party:".into(), 1)]);
    // An app from 0.4 sends back what it shows. It can also start with a name.
    let by_name = |name: &str, reacted: bool| json!({ "emoji": name, "reacted": reacted });
    let after = react(&bob, &message, by_name(":party:", true)).await.ok(200);
    assert_eq!(shown(&after), [(":party:".into(), 2)]);
    let after = react(&bob, &message, by_name(":party:", false)).await.ok(200);
    assert_eq!(shown(&after), [(":party:".into(), 1)]);

    for wrong in [":nothing:", ":elsewhere:", "party", ":party", ":party~2:"] {
        react(&bob, &message, by_name(wrong, true)).await.ok(400);
    }
    let foreign = json!({ "custom_id": elsewhere, "reacted": true });
    react(&bob, &message, foreign).await.ok(409);
    // Still a standard emoji, without the new field.
    let after = react(&bob, &message, by_name("🎉", true)).await.ok(200);
    assert!(after["reactions"][1].get("custom_id").is_none());

    // It counts as one of the 20 kinds.
    let fill = "INSERT INTO reactions (message_id, emoji, user_id)
         SELECT m.id, n::text, m.author_id FROM messages m, generate_series(1, 18) n";
    sqlx::query(fill).execute(&server.db).await.unwrap();
    add(&ann, &id, "dance").await;
    react(&bob, &message, by_name(":dance:", true)).await.ok(409);
    react(&bob, &message, by_name(":party:", true)).await.ok(200);
}

#[sqlx::test]
async fn a_removed_one_leaves_its_name_and_stays_apart_from_a_new_one(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let old = add(&ann, &id, "party").await;
    let message = text(&ann.say(&channel, "hello").await["id"]);
    let custom = |id: &str, reacted: bool| json!({ "custom_id": id, "reacted": reacted });
    let by_name = |name: &str, reacted: bool| json!({ "emoji": name, "reacted": reacted });
    for person in [&ann, &bob] {
        react(person, &message, custom(&old, true)).await.ok(200);
    }
    ann.delete(&format!("/servers/{id}/emoji/{old}")).await.ok(204);
    let new = add(&ann, &id, "party").await;

    react(&ann, &message, custom(&new, true)).await.ok(200);
    let after = react(&bob, &message, by_name(":party~2:", true)).await.ok(200);
    assert_eq!(shown(&after), [(":party:".into(), 2), (":party~2:".into(), 2)]);
    assert_eq!(after["reactions"][0]["custom_id"], json!(old));
    assert_eq!(after["reactions"][1]["custom_id"], json!(new));

    // Taking it back works. Joining in does not any more.
    react(&bob, &message, by_name(":party:", false)).await.ok(200);
    react(&bob, &message, by_name(":party:", true)).await.ok(409);
    react(&bob, &message, custom(&old, true)).await.ok(409);
    let after = ann.get(&format!("/messages/{message}")).await.ok(200);
    assert_eq!(shown(&after), [(":party:".into(), 1), (":party~2:".into(), 2)]);

    // The name goes with the last reaction that needs it.
    let left = async || -> i64 {
        null9_server::events::clean_up_once(&server.db).await.unwrap();
        let query = "SELECT count(*) FROM emoji";
        sqlx::query_scalar(query).fetch_one(&server.db).await.unwrap()
    };
    assert_eq!(left().await, 2);
    react(&ann, &message, custom(&old, false)).await.ok(200);
    assert_eq!(left().await, 1);
}
