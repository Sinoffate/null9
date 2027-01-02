use std::time::Duration;

use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, Reply, TestServer, text};

/// Sends one message with files of these names. The answer is the message.
async fn post_files(who: &Client, channel: &str, names: &[&str]) -> Value {
    let mut ids = Vec::new();
    for name in names {
        let file = who.announce(channel, name, 5).await;
        assert_eq!(who.upload(&file, b"hello".to_vec()).await, 204);
        ids.push(file);
    }
    who.post_message(channel, json!({ "body": "look", "file_ids": ids })).await.ok(201)
}

async fn change(who: &Client, message: &Value, body: Value) -> Reply {
    who.put(&format!("/messages/{}/wall", text(&message["id"])), body).await
}

async fn put_up(who: &Client, message: &Value) -> Reply {
    change(who, message, json!({ "up": true })).await
}

async fn take_off(who: &Client, message: &Value) -> Reply {
    change(who, message, json!({ "up": false })).await
}

async fn shows_me(who: &Client, message: &Value) -> Reply {
    change(who, message, json!({ "up": false, "shows_me": true })).await
}

/// The names of the files on the wall, as this person sees it.
async fn wall(who: &Client, server: &str) -> Vec<String> {
    let found = who.get(&format!("/servers/{server}/wall")).await.ok(200);
    found["messages"].as_array().unwrap().iter().flat_map(names_up).collect()
}

/// The names of the files of a message that are on the wall.
fn names_up(message: &Value) -> Vec<String> {
    let up: Vec<&Value> =
        message["wall"].as_array().unwrap().iter().filter(|w| w["stays_off"] == false).collect();
    let files = message["files"].as_array().unwrap().iter();
    files.filter(|f| up.iter().any(|w| w["file_id"] == f["id"])).map(|f| text(&f["name"])).collect()
}

/// What the person has not been told yet.
async fn news(who: &Client) -> Vec<Value> {
    who.get("/me/wall").await.ok(200)["pictures"].as_array().unwrap().clone()
}

/// As if everything on the wall had been there for a minute.
async fn a_minute_passes(db: &PgPool) {
    let query = "UPDATE wall SET put_at = put_at - interval '1 minute'";
    sqlx::query(query).execute(db).await.unwrap();
}

struct Group {
    server: TestServer,
    id: String,
    channel: String,
    ann: Client,
    bob: Client,
    eve: Client,
}

/// Ann owns the server. Bob and Eve are members without roles.
async fn group(db: PgPool) -> Group {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.join(&ann, &id, "eve").await;
    Group { server, id, channel, ann, bob, eve }
}

#[sqlx::test]
async fn a_picture_goes_on_the_wall_and_comes_off_again(db: PgPool) {
    let Group { id, channel, bob, eve, ann, server: _server } = group(db).await;
    let message = post_files(&bob, &channel, &["a.png"]).await;
    assert_eq!(message["wall"], json!([]));
    let details = bob.get(&format!("/servers/{id}")).await.ok(200);
    assert_eq!(details["has_wall"], true);
    assert_eq!(wall(&bob, &id).await, [""; 0]);

    let answer = put_up(&eve, &message).await.ok(200);
    let entry = &answer["wall"][0];
    assert_eq!(entry["file_id"], message["files"][0]["id"]);
    assert_eq!((&entry["put_by"], &entry["put_by_name"]), (&json!(eve.id), &json!("eve")));
    assert!(entry["put_at"].is_string());
    assert_eq!(answer["edited_at"], Value::Null);
    assert_eq!(wall(&ann, &id).await, ["a.png"]);

    // Someone else doing it again changes nothing.
    assert_eq!(put_up(&ann, &message).await.ok(200)["wall"][0]["put_by"], json!(eve.id));
    assert_eq!(take_off(&eve, &message).await.ok(200)["wall"], json!([]));
    take_off(&eve, &message).await.ok(200);
    assert_eq!(wall(&ann, &id).await, [""; 0]);
}

#[sqlx::test]
async fn only_pictures_and_clips_go_up_and_one_can_be_chosen(db: PgPool) {
    let Group { id, channel, bob, eve, server: _server, .. } = group(db).await;
    let text_only = bob.say(&channel, "no picture").await;
    put_up(&eve, &text_only).await.ok(400);
    let document = post_files(&bob, &channel, &["notes.txt", "png"]).await;
    put_up(&eve, &document).await.ok(400);

    let names = ["a.PNG", "notes.txt", "b.jpeg", "c.mp4"];
    let message = post_files(&bob, &channel, &names).await;
    let file = |n: usize| message["files"][n]["id"].clone();
    let other = document["files"][0]["id"].clone();
    for wrong in [json!([file(1)]), json!([file(0), other]), json!([])] {
        change(&eve, &message, json!({ "up": true, "file_ids": wrong })).await.ok(400);
    }
    change(&eve, &message, json!({ "up": true, "file_ids": [file(2)] })).await.ok(200);
    assert_eq!(wall(&bob, &id).await, ["b.jpeg"]);
    put_up(&eve, &message).await.ok(200);
    assert_eq!(wall(&bob, &id).await, ["a.PNG", "b.jpeg", "c.mp4"]);
    change(&eve, &message, json!({ "up": false, "file_ids": [file(0)] })).await.ok(200);
    assert_eq!(wall(&bob, &id).await, ["b.jpeg", "c.mp4"]);
}

#[sqlx::test]
async fn nobody_sees_or_changes_pictures_from_a_channel_that_is_hidden_from_them(db: PgPool) {
    let Group { server, id, channel, ann, bob, eve } = group(db).await;
    let body = json!({ "name": "secret", "kind": "text" });
    let hidden = text(&ann.post(&format!("/servers/{id}/channels"), body).await.ok(201)["id"]);
    let open = post_files(&bob, &channel, &["open.png"]).await;
    let secret = post_files(&bob, &hidden, &["secret.png"]).await;
    put_up(&ann, &open).await.ok(200);
    put_up(&ann, &secret).await.ok(200);
    assert_eq!(wall(&eve, &id).await, ["secret.png", "open.png"]);

    for person in [&bob, &eve] {
        let own = format!("/channels/{hidden}/overrides/members/{}", person.id);
        ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
    }
    // Asking for one at a time leaves no gap that would give it away.
    let page = eve.get(&format!("/servers/{id}/wall?limit=1")).await.ok(200);
    assert_eq!(page["has_more"], false);
    assert_eq!(wall(&eve, &id).await, ["open.png"]);
    assert!(!page.to_string().contains("secret"));
    let day = "from=2000-01-01T00:00:00Z&until=2100-01-01T00:00:00Z";
    let first = eve.get(&format!("/servers/{id}/wall/first?{day}")).await.ok(200);
    assert_eq!(first["message"]["id"], open["id"]);
    put_up(&eve, &secret).await.ok(404);
    shows_me(&eve, &secret).await.ok(404);
    take_off(&bob, &secret).await.ok(404);
    // Not even about their own picture.
    a_minute_passes(&server.db).await;
    let told = news(&bob).await;
    assert_eq!((told.len(), &told[0]["message_id"]), (1, &open["id"]));

    let stranger = server.admin("mallory").await;
    for path in ["wall".to_owned(), format!("wall/first?{day}")] {
        stranger.get(&format!("/servers/{id}/{path}")).await.ok(404);
    }
    put_up(&stranger, &open).await.ok(404);
}

#[sqlx::test]
async fn putting_up_needs_the_right_to_write_but_taking_off_does_not(db: PgPool) {
    let Group { id, channel, ann, bob, eve, server: _server } = group(db).await;
    let first = post_files(&bob, &channel, &["a.png"]).await;
    let second = post_files(&bob, &channel, &["b.png"]).await;
    put_up(&eve, &first).await.ok(200);
    put_up(&ann, &second).await.ok(200);
    for person in [&bob, &eve] {
        let why = json!({ "minutes": 5, "reason": "" });
        ann.put(&format!("/servers/{id}/timeouts/{}", person.id), why).await.ok(200);
    }
    take_off(&eve, &first).await.ok(200);
    put_up(&eve, &first).await.ok(403);
    take_off(&bob, &second).await.ok(200);
    put_up(&bob, &second).await.ok(403);
    assert_eq!(wall(&ann, &id).await, [""; 0]);
}

#[sqlx::test]
async fn others_take_a_picture_off_only_with_the_permission(db: PgPool) {
    let Group { server, id, channel, ann, bob, eve } = group(db).await;
    let message = post_files(&bob, &channel, &["a.png"]).await;
    let fay = server.join(&ann, &id, "fay").await;
    put_up(&eve, &message).await.ok(200);
    take_off(&fay, &message).await.ok(403);
    assert_eq!(wall(&ann, &id).await, ["a.png"]);

    ann.give_role(&id, &fay, json!(["manage_messages"])).await;
    take_off(&fay, &message).await.ok(200);
    // A moderator's choice is not the last word: anyone can put it back.
    put_up(&eve, &message).await.ok(200);
    take_off(&eve, &message).await.ok(200);
    // Only what a moderator did to others is in the log.
    let log = ann.get(&format!("/servers/{id}/log?action=picture_taken_off")).await.ok(200);
    let entries = log["entries"].as_array().unwrap();
    assert_eq!(entries.len(), 1);
    assert_eq!((&entries[0]["actor_id"], &entries[0]["user_id"]), (&json!(fay.id), &json!(bob.id)));
    assert_eq!(entries[0]["channel_id"], json!(channel));
    assert_eq!(entries[0]["details"], json!({ "message_id": message["id"], "pictures": 1 }));
}

#[sqlx::test]
async fn what_its_poster_took_off_only_they_can_put_back(db: PgPool) {
    let Group { id, channel, ann, bob, eve, server: _server } = group(db).await;
    let message = post_files(&bob, &channel, &["a.png", "b.png"]).await;
    put_up(&eve, &message).await.ok(200);
    let own = json!({ "up": false, "file_ids": [message["files"][0]["id"]] });
    let answer = change(&bob, &message, own.clone()).await.ok(200);
    let entry = &answer["wall"][0];
    let expected = json!({ "file_id": message["files"][0]["id"], "stays_off": true,
        "for_good": false, "put_by": null, "put_by_name": null, "put_at": null });
    assert_eq!(entry, &expected);

    // Not even the owner of the server.
    let first = json!({ "up": true, "file_ids": [message["files"][0]["id"]] });
    change(&ann, &message, first.clone()).await.ok(409);
    // With all of them, the others still go up.
    take_off(&eve, &message).await.ok(200);
    put_up(&ann, &message).await.ok(200);
    assert_eq!(wall(&ann, &id).await, ["b.png"]);

    change(&bob, &message, first).await.ok(200);
    assert_eq!(wall(&ann, &id).await, ["a.png", "b.png"]);
}

#[sqlx::test]
async fn anyone_in_a_picture_takes_it_off_without_being_named(db: PgPool) {
    let Group { id, channel, ann, bob, eve, server } = group(db).await;
    let message = post_files(&bob, &channel, &["a.png"]).await;
    put_up(&ann, &message).await.ok(200);
    change(&ann, &message, json!({ "up": true, "shows_me": true })).await.ok(400);
    let answer = shows_me(&eve, &message).await.ok(200);
    assert_eq!(answer["wall"][0]["stays_off"], true);
    assert_eq!(answer["wall"][0]["for_good"], true);
    assert!(!answer["wall"].to_string().contains(&eve.id));
    assert_eq!(wall(&ann, &id).await, [""; 0]);
    // Not even the person who posted it.
    for who in [&ann, &bob] {
        put_up(who, &message).await.ok(409);
        take_off(who, &message).await.ok(200);
        put_up(who, &message).await.ok(409);
    }
    let log = ann.get(&format!("/servers/{id}/log?action=picture_taken_off")).await.ok(200);
    // The log says that it happened, and names only the poster.
    let entries = log["entries"].as_array().unwrap();
    assert_eq!(entries.len(), 1);
    assert_eq!((&entries[0]["actor_id"], &entries[0]["user_id"]), (&Value::Null, &json!(bob.id)));
    let expected = json!({ "message_id": message["id"], "pictures": 1, "shows_me": true });
    assert_eq!(entries[0]["details"], expected);
    assert!(!log.to_string().contains(&eve.id));
    let kept: String =
        sqlx::query_scalar("SELECT wall::text FROM wall").fetch_one(&server.db).await.unwrap();
    assert!(!kept.contains(&eve.id), "{kept}");

    // Something that is not up can't be kept off in advance.
    let other = post_files(&bob, &channel, &["b.png"]).await;
    assert_eq!(shows_me(&eve, &other).await.ok(200)["wall"], json!([]));
    put_up(&ann, &other).await.ok(200);
}

#[sqlx::test]
async fn whoever_is_in_a_picture_can_undo_taking_it_off(db: PgPool) {
    let Group { id, channel, ann, bob, eve, server: _server } = group(db).await;
    let message = post_files(&bob, &channel, &["a.png", "b.png"]).await;
    let before = put_up(&ann, &message).await.ok(200)["wall"].clone();
    shows_me(&eve, &message).await.ok(200);
    // It is as it was, and does not say that they had a hand in it.
    assert_eq!(put_up(&eve, &message).await.ok(200)["wall"], before);
    assert_eq!(wall(&bob, &id).await, ["a.png", "b.png"]);

    // Nobody else can undo it meanwhile, and they can't use it twice.
    shows_me(&eve, &message).await.ok(200);
    put_up(&bob, &message).await.ok(409);
    let one = json!({ "up": true, "file_ids": [message["files"][0]["id"]] });
    change(&eve, &message, one).await.ok(200);
    assert_eq!(wall(&bob, &id).await, ["a.png"]);
}

#[sqlx::test]
async fn undoing_it_leaves_the_other_pictures_of_the_message_alone(db: PgPool) {
    let Group { id, channel, ann, bob, eve, server } = group(db).await;
    let fay = server.join(&ann, &id, "fay").await;
    let message = post_files(&bob, &channel, &["a.png", "b.png", "c.png"]).await;
    let file = |n: usize| json!([message["files"][n]["id"]]);
    // The first is off for good, the second is up, and the third never was.
    for n in [0, 1] {
        change(&ann, &message, json!({ "up": true, "file_ids": file(n) })).await.ok(200);
    }
    let gone = json!({ "up": false, "shows_me": true, "file_ids": file(0) });
    change(&fay, &message, gone).await.ok(200);
    let before = change(&ann, &message, json!({ "up": true, "file_ids": file(1) })).await.ok(200);

    shows_me(&eve, &message).await.ok(200);
    assert_eq!(wall(&bob, &id).await, [""; 0]);
    let after = put_up(&eve, &message).await.ok(200);
    assert_eq!(after["wall"], before["wall"]);
    assert_eq!(wall(&bob, &id).await, ["b.png"]);
}

#[sqlx::test]
async fn what_stays_off_still_does_after_a_reported_message_was_hidden(db: PgPool) {
    let Group { id, channel, ann, bob, eve, server: _server } = group(db.clone()).await;
    let message = post_files(&bob, &channel, &["a.png", "b.png", "c.png"]).await;
    put_up(&ann, &message).await.ok(200);
    a_minute_passes(&db).await;
    let shown: Vec<Value> = news(&bob).await.iter().map(|p| p["file"]["id"].clone()).collect();
    bob.put("/me/wall/seen", json!({ "file_ids": shown })).await.ok(204);
    let file = |n: usize| json!([message["files"][n]["id"]]);
    let in_it = json!({ "up": false, "shows_me": true, "file_ids": file(0) });
    change(&eve, &message, in_it).await.ok(200);
    change(&bob, &message, json!({ "up": false, "file_ids": file(1) })).await.ok(200);

    let report = json!({ "message_id": message["id"], "reason": "spam" });
    let reports = format!("/servers/{id}/reports");
    let code = text(&eve.post(&reports, report).await.ok(201)["code"]);
    let hidden = format!("{reports}/{code}/hidden");
    ann.put(&hidden, json!({})).await.ok(204);
    assert_eq!(wall(&bob, &id).await, [""; 0]);
    ann.delete(&hidden).await.ok(204);

    // It was hidden, so it is off the wall. Of what anyone else may put up, only the last is left.
    assert_eq!(wall(&bob, &id).await, [""; 0]);
    put_up(&ann, &message).await.ok(200);
    assert_eq!(wall(&bob, &id).await, ["c.png"]);
    for (who, n) in [(&ann, 0), (&bob, 0), (&ann, 1)] {
        change(who, &message, json!({ "up": true, "file_ids": file(n) })).await.ok(409);
    }
    // Bob knows about this picture already.
    a_minute_passes(&db).await;
    assert_eq!(news(&bob).await, [Value::Null; 0]);
    change(&bob, &message, json!({ "up": true, "file_ids": file(1) })).await.ok(200);
}

#[sqlx::test]
async fn undoing_it_ends_after_a_while(db: PgPool) {
    let Group { channel, ann, bob, eve, server: _server, .. } = group(db).await;
    let message = post_files(&bob, &channel, &["a.png"]).await;
    put_up(&ann, &message).await.ok(200);
    shows_me(&eve, &message).await.ok(200);
    tokio::time::sleep(Duration::from_secs(16)).await;
    put_up(&eve, &message).await.ok(409);
}

#[sqlx::test]
async fn nobody_can_empty_the_wall_by_saying_that_it_shows_them(db: PgPool) {
    let Group { id, channel, ann, bob, eve, server: _server } = group(db).await;
    let names: Vec<String> = (0..7).map(|n| format!("{n}.png")).collect();
    let names: Vec<&str> = names.iter().map(String::as_str).collect();
    let mut messages = Vec::new();
    for _ in 0..3 {
        messages.push(post_files(&bob, &channel, &names).await);
        put_up(&ann, &messages[messages.len() - 1]).await.ok(200);
    }
    shows_me(&eve, &messages[0]).await.ok(200);
    // What is off already does not count.
    shows_me(&eve, &messages[0]).await.ok(200);
    shows_me(&eve, &messages[1]).await.ok(200);
    // Seven more would be 21.
    shows_me(&eve, &messages[2]).await.ok(429);
    assert_eq!(wall(&ann, &id).await.len(), 7);
    // What someone may do without being in it is not limited.
    take_off(&bob, &messages[2]).await.ok(200);
}

#[sqlx::test]
async fn hidden_pictures_do_not_keep_someone_from_being_told(db: PgPool) {
    let Group { channel, ann, bob, eve, server, .. } = group(db).await;
    let message = post_files(&bob, &channel, &["a.png"]).await;
    put_up(&eve, &message).await.ok(200);
    a_minute_passes(&server.db).await;
    a_minute_passes(&server.db).await;
    // A hundred older ones from a server that the person has left.
    let (_, hidden) = ann.create_server().await;
    sqlx::query(
        "WITH m AS (INSERT INTO messages (id, channel_id, author_id, seq, body, nonce)
             SELECT gen_random_uuid(), $2::uuid, author_id, seq, body, gen_random_uuid()
             FROM messages WHERE id::text = $1 RETURNING id, author_id),
         f AS (INSERT INTO files (id, channel_id, uploader_id, message_id, name, size)
             SELECT gen_random_uuid(), $2::uuid, author_id, id, 'b.png', 5
             FROM m, generate_series(1, 100) RETURNING id)
         INSERT INTO wall (file_id, put_at, put_by)
         SELECT f.id, now() - interval '1 hour', u.id FROM f, users u WHERE u.id::text = $3",
    )
    .bind(text(&message["id"]))
    .bind(&hidden)
    .bind(&ann.id)
    .execute(&server.db)
    .await
    .unwrap();
    let told = news(&bob).await;
    assert_eq!(told.len(), 1);
    assert_eq!(told[0]["message_id"], message["id"]);
}

#[sqlx::test]
async fn the_poster_is_told_once_and_not_if_it_was_undone_at_once(db: PgPool) {
    let Group { id, channel, ann, bob, eve, server } = group(db).await;
    let message = post_files(&bob, &channel, &["a.png"]).await;
    put_up(&eve, &message).await.ok(200);
    assert_eq!(news(&bob).await, [Value::Null; 0], "it can still be undone");
    take_off(&eve, &message).await.ok(200);
    a_minute_passes(&server.db).await;
    assert_eq!(news(&bob).await, [Value::Null; 0]);

    put_up(&eve, &message).await.ok(200);
    a_minute_passes(&server.db).await;
    let told = news(&bob).await;
    assert_eq!(told.len(), 1);
    let file = message["files"][0].clone();
    assert_eq!((&told[0]["server_id"], &told[0]["channel_id"]), (&json!(id), &json!(channel)));
    assert_eq!((&told[0]["message_id"], &told[0]["file"]), (&message["id"], &file));
    assert_eq!((&told[0]["put_by"], &told[0]["put_by_name"]), (&json!(eve.id), &json!("eve")));
    assert_eq!(news(&eve).await, [Value::Null; 0], "it is not their picture");

    let seen = json!({ "file_ids": [file["id"]] });
    // Someone else can't answer for them.
    eve.put("/me/wall/seen", seen.clone()).await.ok(204);
    assert_eq!(news(&bob).await.len(), 1);
    bob.put("/me/wall/seen", seen).await.ok(204);
    assert_eq!(news(&bob).await, [Value::Null; 0]);
    take_off(&eve, &message).await.ok(200);
    put_up(&ann, &message).await.ok(200);
    a_minute_passes(&server.db).await;
    assert_eq!(news(&bob).await, [Value::Null; 0], "once for each picture");

    // Nobody is told what they did themselves.
    let own = post_files(&bob, &channel, &["b.png"]).await;
    put_up(&bob, &own).await.ok(200);
    a_minute_passes(&server.db).await;
    assert_eq!(news(&bob).await, [Value::Null; 0]);
}

#[sqlx::test]
async fn changes_arrive_live_and_the_poster_hears_after_ten_seconds(db: PgPool) {
    let Group { channel, bob, eve, server: _server, .. } = group(db).await;
    let message = post_files(&bob, &channel, &["a.png"]).await;
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    put_up(&eve, &message).await.ok(200);
    put_up(&eve, &message).await.ok(200);
    let event = live.next_of("message_updated").await;
    assert_eq!(names_up(&event["message"]), ["a.png"]);
    assert_eq!(live.next().await, json!({ "type": "wall_news" }));
    assert_eq!(news(&bob).await.len(), 1);

    // Their other devices hear that they have seen it.
    let seen = json!({ "file_ids": [message["files"][0]["id"]] });
    bob.put("/me/wall/seen", seen).await.ok(204);
    assert_eq!(live.next().await, json!({ "type": "wall_news" }));
    shows_me(&eve, &message).await.ok(200);
    let event = live.next_of("message_updated").await;
    assert_eq!(names_up(&event["message"]), [""; 0]);
}

#[sqlx::test]
async fn deleting_the_message_takes_its_pictures_off(db: PgPool) {
    let Group { id, channel, bob, eve, server, .. } = group(db).await;
    let message = post_files(&bob, &channel, &["a.png"]).await;
    put_up(&eve, &message).await.ok(200);
    bob.delete(&format!("/messages/{}", text(&message["id"]))).await.ok(204);
    assert_eq!(wall(&eve, &id).await, [""; 0]);
    let left: i64 =
        sqlx::query_scalar("SELECT count(*) FROM wall").fetch_one(&server.db).await.unwrap();
    assert_eq!(left, 0);
    put_up(&eve, &message).await.ok(400);
}

#[sqlx::test]
async fn the_wall_is_paged_by_when_the_message_was_sent(db: PgPool) {
    let Group { id, channel, bob, eve, server: _server, .. } = group(db).await;
    let mut messages = Vec::new();
    for name in ["1.png", "2.png", "3.png"] {
        messages.push(post_files(&bob, &channel, &[name]).await);
    }
    // In another order than they were sent.
    for n in [1, 2, 0] {
        put_up(&eve, &messages[n]).await.ok(200);
    }
    let path = format!("/servers/{id}/wall?limit=2");
    let page = eve.get(&path).await.ok(200);
    let ids = |page: &Value| {
        page["messages"].as_array().unwrap().iter().map(|m| m["id"].clone()).collect::<Vec<_>>()
    };
    assert_eq!(ids(&page), [messages[2]["id"].clone(), messages[1]["id"].clone()]);
    assert_eq!(page["has_more"], true);
    let rest = eve.get(&format!("{path}&before={}", messages[1]["seq"])).await.ok(200);
    assert_eq!((ids(&rest), &rest["has_more"]), (vec![messages[0]["id"].clone()], &json!(false)));
}

#[sqlx::test]
async fn the_first_picture_of_a_day_a_year_ago_is_found(db: PgPool) {
    let Group { id, channel, bob, eve, server, .. } = group(db).await;
    let mut messages = Vec::new();
    let days = ["2025-12-29T22:59:59Z", "2025-12-29T23:00:00Z", "2025-12-30T12:00:00Z"];
    for (day, name) in days.into_iter().zip(["1.png", "2.png", "3.png"]) {
        let message = post_files(&bob, &channel, &[name]).await;
        sqlx::query("UPDATE messages SET created_at = $1::text::timestamptz WHERE id::text = $2")
            .bind(day)
            .bind(text(&message["id"]))
            .execute(&server.db)
            .await
            .unwrap();
        put_up(&eve, &message).await.ok(200);
        messages.push(message);
    }
    // The day as it was where the reader is, an hour ahead of UTC.
    let day = "from=2025-12-30T00:00:00%2B01:00&until=2025-12-31T00:00:00%2B01:00";
    let path = format!("/servers/{id}/wall/first?{day}");
    assert_eq!(eve.get(&path).await.ok(200)["message"]["id"], messages[1]["id"]);
    take_off(&eve, &messages[1]).await.ok(200);
    assert_eq!(eve.get(&path).await.ok(200)["message"]["id"], messages[2]["id"]);
    take_off(&eve, &messages[2]).await.ok(200);
    assert_eq!(eve.get(&path).await.ok(200), json!({ "message": null }));
    eve.get(&format!("/servers/{id}/wall/first?from=yesterday&until=now")).await.ok(400);
    // This is in the year 10000 where the server is.
    let far = "from=9999-12-31T23:59:59-01:00&until=9999-12-31T23:59:59-01:00";
    eve.get(&format!("/servers/{id}/wall/first?{far}")).await.ok(400);
}

#[sqlx::test]
async fn changing_the_wall_too_fast_is_refused(db: PgPool) {
    let Group { channel, bob, eve, server: _server, .. } = group(db).await;
    let message = post_files(&bob, &channel, &["a.png"]).await;
    let mut statuses = Vec::new();
    for n in 0..60 {
        statuses.push(change(&eve, &message, json!({ "up": n % 2 == 0 })).await.status);
    }
    assert_eq!(statuses[..20], [200; 20]);
    assert!(statuses.contains(&429));
}

/// The name of whoever put a picture up goes with their account. The picture is someone else's.
#[sqlx::test]
async fn a_picture_outlives_the_account_of_whoever_put_it_up(db: PgPool) {
    let Group { id, channel, bob, eve, ann, server } = group(db).await;
    let message = post_files(&bob, &channel, &["a.png"]).await;
    put_up(&eve, &message).await.ok(200);
    a_minute_passes(&server.db).await;
    let password = json!({ "password": crate::common::PASSWORD });
    eve.send(Method::POST, "/me/delete", Some(password)).await.ok(204);
    let path = format!("/messages/{}", text(&message["id"]));
    for _ in 0..200 {
        let entry = ann.get(&path).await.ok(200)["wall"][0].clone();
        if entry["put_by"] != json!(eve.id) {
            assert_eq!(entry["put_by"], json!(uuid::Uuid::nil()));
            assert_eq!(entry["put_by_name"], "Deleted account");
            assert_eq!(wall(&ann, &id).await, ["a.png"]);
            assert_eq!(news(&bob).await.len(), 1, "the poster still has to know");
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("the name is still there");
}
