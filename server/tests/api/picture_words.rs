use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, TestServer, text};

/// Uploads a picture that shows these words, without sending it.
async fn picture(person: &Client, channel: &str, words: &str) -> String {
    let file = person.announce(channel, "shot.png", 5).await;
    assert_eq!(person.upload(&file, b"hello".to_vec()).await, 204);
    put(person, &file, words, 204).await;
    file
}

async fn put(person: &Client, file: &str, words: &str, status: u16) {
    person.put(&format!("/files/{file}/words"), json!({ "words": words })).await.ok(status);
}

async fn search(person: &Client, server: &str, query: &str) -> Value {
    let path = format!("/servers/{server}/search");
    person.post(&path, json!({ "query": query })).await.ok(200)
}

async fn rows(db: &PgPool) -> i64 {
    sqlx::query_scalar("SELECT count(*) FROM picture_words").fetch_one(db).await.unwrap()
}

#[sqlx::test]
async fn search_finds_a_picture_by_its_words(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let other = picture(&ann, &channel, "Victory").await;
    let shot = picture(&ann, &channel, "Error 1603\nInstallation failed").await;
    let sent = ann.post_message(&channel, json!({ "file_ids": [other, shot] })).await.ok(201);
    let said = ann.say(&channel, "The installation went well").await;

    let found = search(&bob, &id, "installation").await;
    assert_eq!(found["messages"][0]["id"], said["id"]);
    assert_eq!(found["messages"][1]["id"], sent["id"]);
    assert_eq!(found["messages"].as_array().unwrap().len(), 2);
    assert_eq!(found["found_in_pictures"], json!([shot]));

    // Words of two pictures don't add up, and those of a message alone name no picture.
    assert_eq!(search(&bob, &id, "victory failed").await["messages"], json!([]));
    assert_eq!(search(&bob, &id, "well").await["found_in_pictures"], json!([]));
}

/// The app covers it in what was found too, so the answer has to say that it is hidden.
#[sqlx::test]
async fn search_finds_a_hidden_picture_and_says_so(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let shape = json!({ "width": 1600, "height": 900 });
    let body = json!({ "name": "a.png", "size": 5, "spoiler": shape });
    let file = ann.post(&format!("/channels/{channel}/files"), body).await.ok(201);
    let shot = text(&file["id"]);
    assert_eq!(ann.upload(&shot, b"hello".to_vec()).await, 204);
    put(&ann, &shot, "the ghost", 204).await;
    ann.post_message(&channel, json!({ "file_ids": [shot] })).await.ok(201);

    let found = search(&ann, &id, "ghost").await;
    assert_eq!(found["found_in_pictures"], json!([shot]));
    let file = &found["messages"][0]["files"][0];
    assert_eq!(file["spoiler"], shape);
    assert_eq!(file["has_words"], true);
}

#[sqlx::test]
async fn filters_and_pages_hold_for_words_in_pictures(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let mut sent = Vec::new();
    for _ in 0..3 {
        // Found three times over, but still one message.
        let shots =
            [picture(&ann, &channel, "timeout").await, picture(&ann, &channel, "timeout").await];
        let message = json!({ "body": "timeout", "file_ids": shots });
        sent.push(ann.post_message(&channel, message).await.ok(201));
    }
    let ask = async |more: Value| {
        let mut body = json!({ "query": "timeout" });
        body.as_object_mut().unwrap().extend(more.as_object().unwrap().clone());
        ann.post(&format!("/servers/{id}/search"), body).await.ok(200)
    };
    let ids = |found: &Value| -> Vec<Value> {
        found["messages"].as_array().unwrap().iter().map(|m| m["id"].clone()).collect()
    };
    let first = ask(json!({ "limit": 2 })).await;
    assert_eq!(ids(&first), [sent[2]["id"].clone(), sent[1]["id"].clone()]);
    assert_eq!(first["has_more"], true);
    // Only pictures of this page.
    assert_eq!(first["found_in_pictures"].as_array().unwrap().len(), 4);
    let rest = ask(json!({ "limit": 2, "before": sent[1]["seq"] })).await;
    assert_eq!(ids(&rest), [sent[0]["id"].clone()]);
    assert_eq!(rest["has_more"], false);
    let nobody = uuid::Uuid::nil();
    assert_eq!(ids(&ask(json!({ "author_id": nobody })).await).len(), 0);
    assert_eq!(ids(&ask(json!({ "channel_id": nobody })).await).len(), 0);
}

#[sqlx::test]
async fn parts_of_paths_and_file_names_are_found(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let words = "cannot open C:\\game\\compass.jpg\nGET /registry/services max_players=12";
    let shot = picture(&ann, &channel, words).await;
    ann.post_message(&channel, json!({ "file_ids": [shot] })).await.ok(201);
    for query in
        ["compass", "compass.jpg", "services", "/registry/services", "players", "\"cannot open\""]
    {
        assert_eq!(search(&ann, &id, query).await["found_in_pictures"], json!([shot]), "{query}");
    }
}

#[sqlx::test]
async fn only_people_who_see_the_channel_find_or_read_the_words(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let shot = picture(&ann, &channel, "secret plan").await;
    let path = format!("/files/{shot}/words");

    // Before it is sent, only for whoever uploaded it.
    assert_eq!(ann.get(&path).await.ok(200), json!({ "words": "secret plan" }));
    bob.get(&path).await.ok(404);
    assert_eq!(search(&ann, &id, "secret").await["messages"], json!([]));
    ann.post_message(&channel, json!({ "file_ids": [shot] })).await.ok(201);
    assert_eq!(bob.get(&path).await.ok(200), json!({ "words": "secret plan" }));
    assert_eq!(search(&bob, &id, "secret").await["found_in_pictures"], json!([shot]));

    let roles = ann.get(&format!("/servers/{id}")).await.ok(200)["roles"].clone();
    let limit = format!("/channels/{channel}/overrides/{}", text(&roles[0]["id"]));
    ann.put(&limit, json!({ "deny": ["view_channel"] })).await.ok(204);
    bob.get(&path).await.ok(404);
    eve.get(&path).await.ok(404);
    let nothing = json!({ "messages": [], "has_more": false, "found_in_pictures": [] });
    assert_eq!(search(&bob, &id, "secret").await, nothing);
    eve.post(&format!("/servers/{id}/search"), json!({ "query": "secret" })).await.ok(404);
}

#[sqlx::test]
async fn words_can_change_only_until_the_picture_is_sent(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let shot = picture(&ann, &channel, "my password").await;
    put(&bob, &shot, "nonsense", 404).await;
    put(&ann, &shot, "other", 204).await;
    let path = format!("/files/{shot}/words");
    assert_eq!(ann.get(&path).await.ok(200), json!({ "words": "other" }));
    // Taking them out.
    put(&ann, &shot, " \n", 204).await;
    ann.get(&path).await.ok(404);
    assert_eq!(rows(&db).await, 0);

    let sent = ann.post_message(&channel, json!({ "file_ids": [shot] })).await.ok(201);
    assert_eq!(sent["files"][0], json!({ "id": shot, "name": "shot.png", "size": 5 }));
    put(&ann, &shot, "too late", 404).await;
    assert_eq!(rows(&db).await, 0);
}

#[sqlx::test]
async fn whoever_sent_a_picture_can_take_its_words_out(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let shot = picture(&bob, &channel, "my password").await;
    let sent = bob.post_message(&channel, json!({ "file_ids": [shot] })).await.ok(201);
    let mut live = ann.live(json!({ (id.as_str()): sent["seq"] })).await;
    let path = format!("/files/{shot}/words");

    // Not even an admin does it for someone else. They can delete the message.
    ann.delete(&path).await.ok(404);
    assert_eq!(rows(&db).await, 1);
    bob.delete(&path).await.ok(204);
    assert_eq!(rows(&db).await, 0);
    assert_eq!(search(&ann, &id, "password").await["messages"], json!([]));
    let mut news = live.next().await;
    while news["kind"] != "message_updated" {
        news = live.next().await;
    }
    assert_eq!(news["message"]["files"], json!([{ "id": shot, "name": "shot.png", "size": 5 }]));
    // Once more is fine, as is a picture that is not sent yet.
    bob.delete(&path).await.ok(204);
    let other = picture(&bob, &channel, "one").await;
    bob.delete(&format!("/files/{other}/words")).await.ok(204);
    assert_eq!(rows(&db).await, 0);
}

#[sqlx::test]
async fn words_stay_where_their_sender_can_no_longer_look(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let shot = picture(&bob, &channel, "plan").await;
    bob.post_message(&channel, json!({ "file_ids": [shot] })).await.ok(201);
    let roles = ann.get(&format!("/servers/{id}")).await.ok(200)["roles"].clone();
    let limit = format!("/channels/{channel}/overrides/{}", text(&roles[0]["id"]));
    ann.put(&limit, json!({ "deny": ["view_channel"] })).await.ok(204);
    bob.delete(&format!("/files/{shot}/words")).await.ok(404);
    assert_eq!(rows(&db).await, 1);
}

#[sqlx::test]
async fn words_have_a_limit_and_hide_nothing(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let shot = picture(&ann, &channel, &"é".repeat(8_000)).await;
    put(&ann, &shot, &"é".repeat(8_001), 400).await;
    // Misread signs are no reason to lose the rest.
    put(&ann, &shot, " a\0b\u{202E}c\td\r\ne\u{1b}[31m ", 204).await;
    let words = ann.get(&format!("/files/{shot}/words")).await.ok(200);
    assert_eq!(words, json!({ "words": "abc d\ne[31m" }));
}

#[sqlx::test]
async fn words_notify_nobody_and_stay_out_of_messages(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut live = bob.live(json!({ (id.as_str()): 0 })).await;
    let words = format!("<@{}> look at https://example.com zebra", bob.id);
    let shot = picture(&ann, &channel, &words).await;
    let sent = ann.post_message(&channel, json!({ "file_ids": [shot] })).await.ok(201);
    // Apps learn that there are words, and ask for them when someone wants them.
    assert_eq!(sent["files"][0]["has_words"], true);
    assert_eq!(sent["body"], "");
    let mut news = live.next().await;
    while news["kind"] != "message_created" {
        news = live.next().await;
    }
    assert_eq!(news["message"]["files"][0]["has_words"], true);
    assert!(!news.to_string().contains("zebra"), "{news}");
    assert!(!search(&bob, &id, "zebra").await.to_string().contains("example.com"));
    let mentions: i64 =
        sqlx::query_scalar("SELECT count(*) FROM mentions").fetch_one(&db).await.unwrap();
    assert_eq!(mentions, 0);
}

#[sqlx::test]
async fn words_go_with_their_picture(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let cancelled = picture(&ann, &channel, "one").await;
    ann.delete(&format!("/files/{cancelled}")).await.ok(204);
    assert_eq!(rows(&db).await, 0);

    let shot = picture(&ann, &channel, "two").await;
    let sent = ann.post_message(&channel, json!({ "file_ids": [shot] })).await.ok(201);
    assert_eq!(rows(&db).await, 1);
    ann.delete(&format!("/messages/{}", text(&sent["id"]))).await.ok(204);
    assert_eq!(rows(&db).await, 0);
    assert_eq!(search(&ann, &id, "two").await["messages"], json!([]));
}
