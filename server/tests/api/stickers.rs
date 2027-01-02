//! Stickers of a server, and what the people in them and behind them can do about one.

use std::time::Duration;

use base64::{Engine, prelude::BASE64_STANDARD};
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, Reply, TestServer, text},
    files::wait_until_empty,
    gifs,
    profiles::picture,
};

struct Group {
    server: TestServer,
    id: String,
    channel: String,
    ann: Client,
    bob: Client,
    mo: Client,
}

/// Ann owns the server, and Mo may add emoji. Bob is a member without roles.
async fn group(db: PgPool) -> Group {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mo = server.join(&ann, &id, "mo").await;
    let_add(&ann, &id, &mo).await;
    Group { server, id, channel, ann, bob, mo }
}

/// Lets someone add emoji, GIFs and stickers.
async fn let_add(ann: &Client, server: &str, who: &Client) {
    let role = json!({ "name": "Role", "permissions": ["manage_emoji"], "knows_parts": true });
    let role = text(&ann.post(&format!("/servers/{server}/roles"), role).await.ok(201)["id"]);
    let path = format!("/servers/{server}/members/{}/roles/{role}", who.id);
    ann.put(&path, Value::Null).await.ok(204);
}

async fn send(who: &Client, server: &str, name: &str, image: &[u8], from: Option<&str>) -> Reply {
    let body = json!({ "name": name, "image": BASE64_STANDARD.encode(image), "made_from": from });
    who.post(&format!("/servers/{server}/stickers"), body).await
}

async fn make(who: &Client, server: &str, name: &str, from: Option<&str>) -> Reply {
    send(who, server, name, &picture(), from).await
}

/// Makes one and returns its id.
pub async fn add(who: &Client, server: &str, name: &str, from: Option<&str>) -> String {
    text(&make(who, server, name, from).await.ok(201)["id"])
}

pub async fn choose(who: &Client, channel: &str, sticker: &str) -> Reply {
    who.post(&format!("/channels/{channel}/stickers"), json!({ "sticker_id": sticker })).await
}

/// Sends one alone in a message, which is the answer.
async fn post(who: &Client, channel: &str, sticker: &str) -> Value {
    let file = choose(who, channel, sticker).await.ok(201);
    who.post_message(channel, json!({ "file_ids": [file["id"]] })).await.ok(201)
}

/// Posts a file, and returns its message and its id.
async fn post_file(who: &Client, channel: &str, name: &str) -> (String, String) {
    let file = who.announce(channel, name, 5).await;
    assert_eq!(who.upload(&file, b"hello".to_vec()).await, 204);
    let sent = who.post_message(channel, json!({ "file_ids": [file] })).await.ok(201);
    (text(&sent["id"]), file)
}

async fn shows_me(who: &Client, sticker: &str, off: bool) -> Reply {
    who.put(&format!("/stickers/{sticker}/shows-me"), json!({ "off": off })).await
}

async fn names(who: &Client, server: &str) -> Vec<String> {
    let list = who.get(&format!("/servers/{server}/stickers")).await.ok(200);
    list["stickers"].as_array().unwrap().iter().map(|sticker| text(&sticker["name"])).collect()
}

/// The names of those that the person has not been told about yet.
async fn news(who: &Client) -> Vec<String> {
    let news = who.get("/me/stickers").await.ok(200);
    news["stickers"].as_array().unwrap().iter().map(|sticker| text(&sticker["name"])).collect()
}

async fn status(who: &Client, path: &str) -> u16 {
    who.raw(Method::GET, path).send().await.unwrap().status().as_u16()
}

/// As if nobody could undo what was taken off any more.
async fn erase_taken_off(server: &TestServer, sticker: &str) {
    let query = "UPDATE gifs SET taken_off_at = taken_off_at - interval '1 minute'";
    sqlx::query(query).execute(&server.db).await.unwrap();
    null9_server::stickers::erase_taken_off(&server.db).await.unwrap();
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM gifs WHERE id = $1::uuid")
        .bind(sticker)
        .fetch_one(&server.db)
        .await
        .unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn whoever_adds_emoji_makes_one_and_everyone_can_send_it(db: PgPool) {
    let Group { server, id, channel, ann, bob, mo } = group(db).await;
    let eve = server.admin("eve").await;
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    make(&bob, &id, "GG", None).await.ok(403);
    let made = make(&mo, &id, " GG ", None).await.ok(201);
    live.next_of("stickers_changed").await;
    assert_eq!((&made["name"], &made["added_by"]), (&json!("GG"), &json!(mo.id)));
    assert_eq!((&made["size"], &made["poster_id"]), (&json!(picture().len()), &Value::Null));
    let all = format!("/servers/{id}/stickers");
    assert_eq!(bob.get(&all).await.ok(200), json!({ "stickers": [made], "max": 500 }));
    let gg = text(&made["id"]);
    let response = bob.raw(Method::GET, &format!("/stickers/{gg}")).send().await.unwrap();
    assert_eq!(response.headers()["content-type"], "application/octet-stream");
    assert_eq!(response.bytes().await.unwrap(), picture());

    // It is not among the GIFs, and no request for those reaches it.
    assert_eq!(bob.get(&format!("/servers/{id}/gifs")).await.ok(200)["gifs"], json!([]));
    assert_eq!(status(&bob, &format!("/gifs/{gg}")).await, 404);
    gifs::choose(&bob, &channel, &gg).await.ok(409);
    ann.patch(&format!("/servers/{id}/gifs/{gg}"), json!({ "name": "x" })).await.ok(404);
    ann.delete(&format!("/servers/{id}/gifs/{gg}")).await.ok(404);
    let dance = gifs::add(&ann, &id, "GG").await;
    choose(&bob, &channel, &dance).await.ok(409);
    ann.delete(&format!("{all}/{dance}")).await.ok(404);
    shows_me(&bob, &dance, true).await.ok(404);

    // Strangers learn nothing.
    let (_, her_channel) = eve.create_server().await;
    eve.get(&all).await.ok(404);
    assert_eq!(status(&eve, &format!("/stickers/{gg}")).await, 404);
    choose(&eve, &her_channel, &gg).await.ok(409);
    shows_me(&eve, &gg, true).await.ok(404);

    // In a message it is a file that says which sticker it is.
    let sent = post(&bob, &channel, &gg).await;
    let file = &sent["files"][0];
    assert_eq!((&file["name"], &file["sticker_id"]), (&json!("GG.png"), &json!(gg)));
    let path = format!("/files/{}", text(&file["id"]));
    assert_eq!(status(&ann, &path).await, 200);
    // It doesn't go on the photo wall.
    let wall = format!("/messages/{}/wall", text(&sent["id"]));
    bob.put(&wall, json!({ "up": true })).await.ok(400);
    let (plain, _) = post_file(&bob, &channel, "a.png").await;
    let plain = bob.get(&format!("/messages/{plain}")).await.ok(200);
    assert!(plain["files"][0].get("sticker_id").is_none());

    let one = format!("{all}/{gg}");
    bob.patch(&one, json!({ "name": "x" })).await.ok(403);
    bob.delete(&one).await.ok(403);
    ann.patch(&one, json!({ "name": "Good game" })).await.ok(204);
    assert_eq!(names(&bob, &id).await, ["Good game"]);
    // Taking it out takes it out of messages too. Its name stays there.
    ann.delete(&one).await.ok(204);
    ann.delete(&one).await.ok(404);
    assert_eq!(names(&bob, &id).await, [""; 0]);
    let after = bob.get(&format!("/messages/{}", text(&sent["id"]))).await.ok(200);
    assert_eq!(after["files"], sent["files"]);
    while status(&ann, &path).await != 410 {
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
    let entries = log["entries"].as_array().unwrap().iter();
    let actions: Vec<_> = entries
        .map(|entry| text(&entry["action"]))
        .filter(|action| action.starts_with("sticker_"))
        .collect();
    assert_eq!(actions, ["sticker_removed", "sticker_renamed", "sticker_added"]);
    assert!(!log.to_string().contains("GG") && !log.to_string().contains("Good game"));
}

#[sqlx::test]
async fn only_pictures_that_fit_and_names_that_are_free(db: PgPool) {
    let Group { server, id, mo, .. } = group(db).await;
    for name in ["", "a/b", "a\nb", &"x".repeat(61)] {
        make(&mo, &id, name, None).await.ok(400);
    }
    let page = [&picture()[..], b"<script>"].concat();
    for image in [&b""[..], b"<html>", &page, &gifs::gif(), &picture()[..40]] {
        send(&mo, &id, "a", image, None).await.ok(400);
    }
    let nope = add(&mo, &id, "Nope", None).await;
    make(&mo, &id, "nope", None).await.ok(409);
    let other = add(&mo, &id, "Zoom", None).await;
    let rename = async |sticker: &str, name: &str| {
        mo.patch(&format!("/servers/{id}/stickers/{sticker}"), json!({ "name": name })).await
    };
    rename(&other, "NOPE").await.ok(409);
    // The same one can change its capitals.
    rename(&nope, "NOPE").await.ok(204);

    sqlx::query(
        "INSERT INTO gifs (id, server_id, name, added_by, size, is_sticker)
         SELECT gen_random_uuid(), server_id, 'n' || n, added_by, 1, true
         FROM gifs, generate_series(1, 498) n WHERE id = $1::uuid",
    )
    .bind(&nope)
    .execute(&server.db)
    .await
    .unwrap();
    make(&mo, &id, "One more", None).await.ok(409);
}

#[sqlx::test]
async fn nobody_makes_one_from_a_picture_that_they_cannot_see(db: PgPool) {
    let Group { server, id, channel, ann, bob, mo } = group(db).await;
    let (message, file) = post_file(&bob, &channel, "me.JPG").await;
    let (_, clip) = post_file(&bob, &channel, "me.mp4").await;
    make(&mo, &id, "a", Some(&clip)).await.ok(400);
    let waiting = mo.announce(&channel, "a.png", 5).await;
    make(&mo, &id, "a", Some(&waiting)).await.ok(410);

    // From another server.
    let (other, other_channel) = ann.create_server().await;
    let (_, elsewhere) = post_file(&ann, &other_channel, "a.png").await;
    make(&ann, &id, "a", Some(&elsewhere)).await.ok(410);
    make(&ann, &other, "a", Some(&file)).await.ok(410);

    // From a sticker, which has its own poster already.
    let made = add(&mo, &id, "me", Some(&file)).await;
    let sent = post(&bob, &channel, &made).await;
    make(&mo, &id, "a", Some(&text(&sent["files"][0]["id"]))).await.ok(400);

    let path = format!("/channels/{channel}/overrides/members/{}", mo.id);
    ann.put(&path, json!({ "deny": ["view_channel"] })).await.ok(204);
    let hidden = make(&mo, &id, "a", Some(&file)).await;
    let hidden = hidden.ok(410);
    ann.put(&path, json!({ "deny": [] })).await.ok(204);
    bob.delete(&format!("/messages/{message}")).await.ok(204);
    assert_eq!(make(&mo, &id, "a", Some(&file)).await.ok(410), hidden, "looks the same");
    assert_eq!(names(&bob, &id).await, ["me"]);
    drop(server);
}

#[sqlx::test]
async fn the_poster_is_told_and_can_take_it_back(db: PgPool) {
    let Group { server, id, channel, ann, bob, mo } = group(db).await;
    let (_, file) = post_file(&bob, &channel, "me.png").await;
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    let made = make(&mo, &id, "Bob", Some(&file)).await.ok(201);
    assert_eq!(made["poster_id"], json!(bob.id));
    live.next_of("stickers_changed").await;
    live.next_of("sticker_news").await;
    let told = bob.get("/me/stickers").await.ok(200);
    let expected = json!({ "server_id": id, "id": made["id"], "name": "Bob", "added_by": mo.id,
        "added_by_name": "mo", "created_at": made["created_at"] });
    assert_eq!(told["stickers"], json!([expected]));
    assert_eq!(news(&mo).await, [""; 0]);

    let seen = json!({ "sticker_ids": [made["id"]] });
    mo.put("/me/stickers/seen", seen.clone()).await.ok(204);
    assert_eq!(news(&bob).await, ["Bob"], "someone else can't answer for them");
    bob.put("/me/stickers/seen", seen).await.ok(204);
    live.next_of("sticker_news").await;
    assert_eq!(news(&bob).await, [""; 0]);

    // Also later, without a role.
    let bobs = text(&made["id"]);
    bob.delete(&format!("/servers/{id}/stickers/{bobs}")).await.ok(204);
    assert_eq!(names(&mo, &id).await, [""; 0]);
    let log = ann.get(&format!("/servers/{id}/log?action=sticker_removed")).await.ok(200);
    let entry = &log["entries"][0];
    assert_eq!((&entry["actor_id"], &entry["user_id"]), (&json!(bob.id), &json!(mo.id)));
    assert_eq!(entry["details"], json!({ "taken_back": true }));
    // Then only they can make one from it.
    make(&mo, &id, "Bob", Some(&file)).await.ok(409);
    let_add(&ann, &id, &bob).await;
    add(&bob, &id, "Bob", Some(&file)).await;
    assert_eq!(news(&bob).await, [""; 0], "nobody is told what they did themselves");

    // What a moderator takes out can be made again.
    let (_, other) = post_file(&bob, &channel, "b.png").await;
    let first = add(&mo, &id, "Again", Some(&other)).await;
    mo.delete(&format!("/servers/{id}/stickers/{first}")).await.ok(204);
    add(&mo, &id, "Again", Some(&other)).await;
    drop(server);
}

#[sqlx::test]
async fn someone_in_it_takes_it_off_for_good_and_nobody_learns_who(db: PgPool) {
    let Group { server, id, channel, ann, bob, mo } = group(db).await;
    let eve = server.join(&ann, &id, "eve").await;
    let (_, file) = post_file(&bob, &channel, "us.png").await;
    let us = add(&mo, &id, "Us", Some(&file)).await;
    let sent = post(&mo, &channel, &us).await;
    let path = format!("/files/{}", text(&sent["files"][0]["id"]));
    let waiting = text(&choose(&mo, &channel, &us).await.ok(201)["id"]);

    shows_me(&eve, &us, true).await.ok(204);
    assert_eq!(names(&mo, &id).await, [""; 0]);
    assert_eq!(status(&mo, &path).await, 410, "at once");
    assert_eq!(status(&mo, &format!("/files/{waiting}")).await, 410);
    assert_eq!(status(&mo, &format!("/stickers/{us}")).await, 404);
    choose(&mo, &channel, &us).await.ok(409);
    ann.delete(&format!("/servers/{id}/stickers/{us}")).await.ok(404);
    assert_eq!(news(&bob).await, [""; 0]);
    make(&mo, &id, "Us too", Some(&file)).await.ok(409);
    // Only they can undo it.
    for person in [&ann, &bob, &mo] {
        shows_me(person, &us, false).await.ok(409);
    }
    shows_me(&bob, &us, true).await.ok(204);
    shows_me(&eve, &us, false).await.ok(204);
    shows_me(&eve, &us, false).await.ok(409);
    assert_eq!(names(&mo, &id).await, ["Us"]);
    assert_eq!(status(&mo, &path).await, 200);

    shows_me(&eve, &us, true).await.ok(204);
    let log = ann.get(&format!("/servers/{id}/log?action=sticker_taken_off")).await.ok(200);
    assert_eq!(log["entries"].as_array().unwrap().len(), 2);
    for entry in log["entries"].as_array().unwrap() {
        assert_eq!((&entry["actor_id"], &entry["user_id"]), (&Value::Null, &json!(mo.id)));
    }
    assert!(!log.to_string().contains(&eve.id));
    erase_taken_off(&server, &us).await;
    shows_me(&eve, &us, false).await.ok(404);
    // Not even the person who posted the picture makes another.
    let_add(&ann, &id, &bob).await;
    make(&bob, &id, "Us", Some(&file)).await.ok(409);
}

#[sqlx::test]
async fn one_person_cannot_take_off_everything(db: PgPool) {
    let Group { server: _server, id, bob, ann, .. } = group(db).await;
    for n in 0..21 {
        let sticker = add(&ann, &id, &format!("s{n}"), None).await;
        shows_me(&bob, &sticker, true).await.ok(if n < 20 { 204 } else { 429 });
    }
    assert_eq!(names(&bob, &id).await, ["s20"]);
}

/// What was refused holds while a report hides the message, and after it is shown again.
#[sqlx::test]
async fn a_hidden_message_remembers_what_was_refused(db: PgPool) {
    let Group { server, id, channel, ann, bob, mo } = group(db).await;
    let (message, file) = post_file(&bob, &channel, "us.png").await;
    let (_, walled) = post_file(&bob, &channel, "wall.png").await;
    let us = add(&mo, &id, "Us", Some(&file)).await;
    let reports = format!("/servers/{id}/reports");
    let body = json!({ "message_id": message, "reason": "spam" });
    let code = text(&mo.post(&reports, body).await.ok(201)["code"]);
    let hidden = format!("{reports}/{code}/hidden");
    ann.put(&hidden, json!({})).await.ok(204);
    shows_me(&bob, &us, true).await.ok(204);
    erase_taken_off(&server, &us).await;
    ann.delete(&hidden).await.ok(204);
    make(&mo, &id, "Us", Some(&file)).await.ok(409);

    // So does what someone took off the photo wall.
    let found = bob.get(&format!("/channels/{channel}/messages")).await.ok(200);
    let with_wall = found["messages"].as_array().unwrap().iter();
    let on_wall = with_wall.clone().find(|m| m["files"][0]["id"] == walled.as_str()).unwrap();
    let wall = format!("/messages/{}/wall", text(&on_wall["id"]));
    mo.put(&wall, json!({ "up": true })).await.ok(200);
    ann.put(&wall, json!({ "up": false, "shows_me": true })).await.ok(200);
    make(&mo, &id, "Wall", Some(&walled)).await.ok(409);
}

#[sqlx::test]
async fn nothing_is_left_on_the_disk(db: PgPool) {
    let Group { server, id, channel, ann, mo, .. } = group(db).await;
    let one = add(&mo, &id, "One", None).await;
    let two = add(&mo, &id, "Two", None).await;
    post(&mo, &channel, &one).await;
    shows_me(&mo, &one, true).await.ok(204);
    erase_taken_off(&server, &one).await;
    ann.delete(&format!("/servers/{id}/stickers/{two}")).await.ok(204);
    wait_until_empty(&server.files).await;
}
