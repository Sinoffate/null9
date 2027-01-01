use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, PASSWORD, TestServer, text},
    files::{on_disk, wait_until_empty},
};

/// Uploads a file that is not sent yet.
async fn add(who: &Client, channel: &str, name: &str, content: &str) -> String {
    let file = who.announce(channel, name, content.len()).await;
    assert_eq!(who.upload(&file, content.as_bytes().to_vec()).await, 204);
    file
}

/// Sends a message with one file. Returns the ids of both.
async fn send(who: &Client, channel: &str, name: &str, content: &str) -> (String, String) {
    let file = add(who, channel, name, content).await;
    let sent = who.post_message(channel, json!({ "file_ids": [file] })).await.ok(201);
    (text(&sent["id"]), file)
}

fn put_in(new: &str) -> Value {
    json!({ "file_id": new, "nonce": Uuid::new_v4() })
}

/// Puts in a new version, and returns its id and the line about it.
async fn replace(
    who: &Client,
    channel: &str,
    old: &str,
    name: &str,
    content: &str,
) -> (String, Value) {
    let new = add(who, channel, name, content).await;
    let line = who.post(&format!("/files/{old}/versions"), put_in(&new)).await.ok(201);
    (new, line)
}

/// The numbers and ids in the list of versions.
async fn versions(who: &Client, file: &str) -> Vec<(i64, String)> {
    let list = who.get(&format!("/files/{file}/versions")).await.ok(200);
    let list = list["versions"].as_array().unwrap().iter();
    list.map(|v| (v["version"].as_i64().unwrap(), text(&v["id"]))).collect()
}

#[sqlx::test]
async fn a_message_shows_the_newest_version_and_a_line_says_so(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200)["has_file_versions"], true);
    let bob = server.join(&ann, &id, "bob").await;
    let other = add(&bob, &channel, "map.txt", "map").await;
    let first = add(&bob, &channel, "plan.txt", "one").await;
    let body = json!({ "body": "For the raid", "file_ids": [first, other] });
    let sent = bob.post_message(&channel, body).await.ok(201);
    let message = text(&sent["id"]);
    assert_eq!(sent["files"][0], json!({ "id": first, "name": "plan.txt", "size": 3 }));
    assert_eq!(versions(&ann, &first).await, [(1, first.clone())]);

    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;
    let (second, line) = replace(&bob, &channel, &first, "plan.txt", "two!").await;
    let news = live.next_of("message_created").await;
    assert_eq!(news["message"]["id"], line["id"]);
    let news = live.next_of("message_updated").await;
    assert_eq!(news["message"]["files"][0]["id"], json!(second));
    let (third, line) = replace(&bob, &channel, &second, "plan v3.txt", "three").await;

    // What an older app shows, and what a newer one needs for its own line.
    assert_eq!(line["body"], "Put in version 3 of plan v3.txt");
    let says = json!({ "message_id": message, "version": 3, "name": "plan v3.txt" });
    assert_eq!(line["new_version"], says);
    assert_eq!((&line["author_id"], &line["files"]), (&json!(bob.id), &json!([])));
    assert_eq!(line["thread_root_id"], Value::Null);
    let listed = ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    let listed = listed["messages"].as_array().unwrap();
    assert_eq!(listed.len(), 3);
    assert_eq!(listed[2], line);
    assert_eq!(listed[0].get("new_version"), None);
    let newest = json!({ "id": third, "name": "plan v3.txt", "size": 5, "version": 3 });
    let map = json!({ "id": other, "name": "map.txt", "size": 3 });
    assert_eq!(listed[0]["files"], json!([newest, map]));
    assert_eq!(listed[0]["edited_at"], Value::Null);

    // The same list, whichever of them one asks with.
    let all = [(3, third.clone()), (2, second.clone()), (1, first.clone())];
    for file in [&first, &second, &third] {
        assert_eq!(versions(&ann, file).await, all);
    }
    let list = ann.get(&format!("/files/{third}/versions")).await.ok(200);
    let oldest = &list["versions"][2];
    assert_eq!((&oldest["name"], &oldest["size"]), (&json!("plan.txt"), &json!(3)));
    assert_eq!(oldest["created_at"], sent["created_at"]);
    assert!(text(&list["versions"][0]["created_at"]) > text(&oldest["created_at"]));
    assert_eq!(ann.get(&format!("/files/{first}")).await.ok(200), "one");
    assert_eq!(ann.get(&format!("/files/{third}")).await.ok(200), "three");
    assert_eq!(versions(&ann, &other).await, [(1, other)]);
}

#[sqlx::test]
async fn sending_a_version_again_adds_it_once(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let (_, first) = send(&ann, &channel, "a", "one").await;
    let second = add(&ann, &channel, "a", "two").await;
    let path = format!("/files/{first}/versions");
    let body = put_in(&second);
    let line = ann.post(&path, body.clone()).await.ok(201);
    assert_eq!(ann.post(&path, body.clone()).await.ok(200), line);
    assert_eq!(versions(&ann, &first).await.len(), 2);
    // A nonce that an ordinary message had.
    let said = ann.say(&channel, "hi").await;
    let third = add(&ann, &channel, "a", "three").await;
    let used = json!({ "file_id": third, "nonce": said["nonce"] });
    ann.post(&format!("/files/{second}/versions"), used).await.ok(409);
    // Another device was faster.
    ann.post(&path, put_in(&third)).await.ok(409);
    assert_eq!(versions(&ann, &first).await.len(), 2);
}

#[sqlx::test]
async fn only_the_sender_adds_versions_while_they_may_send_files(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let (_, first) = send(&bob, &channel, "a", "one").await;
    let path = format!("/files/{first}/versions");

    // Not even the owner, and nobody with someone else's upload.
    let anns = add(&ann, &channel, "a", "ann").await;
    ann.post(&path, put_in(&anns)).await.ok(403);
    bob.post(&path, put_in(&anns)).await.ok(400);
    eve.post(&path, put_in(&anns)).await.ok(404);
    let announced = bob.announce(&channel, "a", 3).await;
    bob.post(&path, put_in(&announced)).await.ok(400);
    bob.post(&path, put_in(&first)).await.ok(400);
    let other = json!({ "name": "b", "kind": "text" });
    let other = ann.post(&format!("/servers/{id}/channels"), other).await.ok(201);
    let elsewhere = add(&bob, &text(&other["id"]), "a", "two").await;
    bob.post(&path, put_in(&elsewhere)).await.ok(400);
    // Nor is one that waits a file with versions.
    let waiting = add(&bob, &channel, "a", "two").await;
    bob.post(&format!("/files/{waiting}/versions"), put_in(&elsewhere)).await.ok(404);
    bob.get(&format!("/files/{waiting}/versions")).await.ok(404);

    let roles = ann.get(&format!("/servers/{id}")).await.ok(200)["roles"].clone();
    let limit = format!("/channels/{channel}/overrides/{}", text(&roles[0]["id"]));
    for denied in ["attach_files", "send_messages"] {
        ann.put(&limit, json!({ "deny": [denied] })).await.ok(204);
        bob.post(&path, put_in(&waiting)).await.ok(403);
    }
    ann.put(&limit, json!({ "deny": [] })).await.ok(204);
    assert_eq!(versions(&bob, &first).await.len(), 1);
    let slow = json!({ "slow_mode_seconds": 600 });
    ann.patch(&format!("/channels/{channel}"), slow).await.ok(204);
    let line = bob.post(&path, put_in(&waiting)).await.ok(201);
    assert!(line["new_version"].is_object());
    // It was something they wrote.
    bob.post_message(&channel, json!({ "body": "hi" })).await.ok(429);

    // Who can't see the channel gets none of them, by any id.
    ann.put(&limit, json!({ "deny": ["view_channel"] })).await.ok(204);
    for who in [&bob, &eve] {
        for file in [&first, &waiting] {
            who.get(&format!("/files/{file}")).await.ok(404);
            who.get(&format!("/files/{file}/versions")).await.ok(404);
        }
    }
    bob.delete(&format!("/files/{first}")).await.ok(404);
}

#[sqlx::test]
async fn nobody_can_take_back_that_they_put_in_a_version(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let mo = server.join(&ann, &id, "mo").await;
    ann.give_role(&id, &mo, json!(["manage_messages"])).await;
    for who in [&ann, &mo] {
        let (_, first) = send(who, &channel, "a", "one").await;
        let (_, line) = replace(who, &channel, &first, "a", "two").await;
        let line = format!("/messages/{}", text(&line["id"]));
        who.patch(&line, json!({ "body": "nothing" })).await.ok(403);
        who.delete(&line).await.ok(403);
        // Someone else who keeps order there can, and the log says so.
        let other = if who.id == ann.id { &mo } else { &ann };
        other.delete(&line).await.ok(204);
        let gone = who.get(&line).await.ok(200);
        assert_eq!((&gone["body"], gone.get("new_version")), (&json!(""), None));
    }
    // A message can't claim it either.
    let claim = json!({ "message_id": Uuid::new_v4(), "version": 2, "name": "a" });
    let sent = ann.post_message(&channel, json!({ "body": "x", "new_version": claim })).await;
    assert_eq!(sent.ok(201).get("new_version"), None);
}

#[sqlx::test]
async fn the_last_ten_versions_stay_and_single_ones_can_go(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (message, first) = send(&ann, &channel, "a", "1").await;
    let mut all = vec![first.clone()];
    for version in 2..=11 {
        let old = all.last().unwrap();
        all.push(replace(&ann, &channel, old, "a", &version.to_string()).await.0);
    }
    let left = versions(&bob, &all[10]).await;
    assert_eq!(
        left.iter().map(|(n, _)| *n).collect::<Vec<_>>(),
        (2..=11).rev().collect::<Vec<_>>()
    );
    ann.get(&format!("/files/{first}")).await.ok(404);

    let fifth = format!("/files/{}", all[4]);
    bob.delete(&fifth).await.ok(404);
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    ann.delete(&fifth).await.ok(204);
    assert_eq!(live.next_of("message_updated").await["message"]["id"], json!(message));
    ann.delete(&fifth).await.ok(404);
    bob.get(&fifth).await.ok(404);
    // The newest goes only with the message, or an older one would come back without a word.
    ann.delete(&format!("/files/{}", all[10])).await.ok(404);
    assert_eq!(versions(&bob, &all[10]).await.len(), 9);
    for _ in 0..100 {
        if on_disk(&server.files).len() == 9 {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    assert_eq!(on_disk(&server.files).len(), 9);

    // Numbers are never used twice.
    let (_, line) = replace(&ann, &channel, &all[10], "a", "12").await;
    assert_eq!(line["new_version"]["version"], 12);

    // With the message go all versions, and the lines about them.
    ann.delete(&format!("/messages/{message}")).await.ok(204);
    wait_until_empty(&server.files).await;
    let listed = ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert_eq!(listed["messages"], json!([]));
    let gone = ann.get(&format!("/messages/{}", text(&line["id"]))).await.ok(200);
    assert_eq!((&gone["deleted"], &gone["body"]), (&json!(true), &json!("")));
    for file in &all {
        ann.get(&format!("/files/{file}")).await.ok(404);
        ann.get(&format!("/files/{file}/versions")).await.ok(404);
    }
}

#[sqlx::test]
async fn all_versions_go_with_their_channel_and_their_sender(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let other = json!({ "name": "b", "kind": "text" });
    let other = ann.post(&format!("/servers/{id}/channels"), other).await.ok(201);
    let other = text(&other["id"]);
    let (_, first) = send(&bob, &other, "a", "one").await;
    replace(&bob, &other, &first, "a", "two").await;
    assert_eq!(on_disk(&server.files).len(), 2);
    ann.delete(&format!("/channels/{other}")).await.ok(204);
    wait_until_empty(&server.files).await;

    let (_, first) = send(&bob, &channel, "secret.txt", "one").await;
    replace(&bob, &channel, &first, "secret.txt", "two").await;
    bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    wait_until_empty(&server.files).await;
    let listed = ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert_eq!(listed["messages"], json!([]));
}

#[sqlx::test]
async fn every_version_takes_up_space(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    // There is space for two of these for each person.
    let large = "x".repeat(200_000);
    let (_, first) = send(&ann, &channel, "a", &large).await;
    replace(&ann, &channel, &first, "a", &large).await;
    let more = json!({ "name": "a", "size": 1 });
    let path = format!("/channels/{channel}/files");
    ann.post(&path, more.clone()).await.ok(409);
    ann.delete(&format!("/files/{first}")).await.ok(204);
    ann.post(&path, more).await.ok(201);
}

#[sqlx::test]
async fn the_line_stays_in_the_thread_of_the_file(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let root = text(&ann.say(&channel, "Plans").await["id"]);
    let first = add(&ann, &channel, "a", "one").await;
    let reply = json!({ "file_ids": [first], "thread_root_id": root });
    ann.post_message(&channel, reply).await.ok(201);
    let (second, line) = replace(&ann, &channel, &first, "a", "two").await;
    assert_eq!(line["thread_root_id"], json!(root));
    let listed = ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert_eq!(listed["messages"].as_array().unwrap().len(), 1);
    // As with any reply.
    ann.delete(&format!("/messages/{root}")).await.ok(204);
    let third = add(&ann, &channel, "a", "three").await;
    ann.post(&format!("/files/{second}/versions"), put_in(&third)).await.ok(409);
}

#[sqlx::test]
async fn a_form_keeps_its_file_and_a_channel_for_forms_takes_no_line(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let (message, loose) = send(&ann, &channel, "a", "one").await;
    let form = json!({ "name": "Bug", "fields": [{ "kind": "file", "name": "Log" }] });
    let form = ann.post(&format!("/channels/{channel}/forms"), form).await.ok(201);
    let log = add(&ann, &channel, "log", "one").await;
    let answer = json!({ "field_id": form["fields"][0]["id"], "value": log });
    let filled = json!({ "form": { "id": form["id"], "version": 1, "answers": [answer] } });
    ann.post_message(&channel, filled).await.ok(201);
    let new = add(&ann, &channel, "log", "two").await;
    ann.post(&format!("/files/{log}/versions"), put_in(&new)).await.ok(409);

    let only = json!({ "form_only": true });
    ann.patch(&format!("/channels/{channel}"), only).await.ok(204);
    let refused = ann.post(&format!("/files/{loose}/versions"), put_in(&new)).await;
    let said = ann.post_message(&channel, json!({ "body": "hi" })).await;
    assert_eq!((refused.status, &refused.body), (said.status, &said.body));
    assert!(refused.status >= 400);
    // Talking about a message goes on, and so do files there.
    let reply = json!({ "file_ids": [new], "thread_root_id": message });
    ann.post_message(&channel, reply).await.ok(201);
    let newer = add(&ann, &channel, "log", "three").await;
    ann.post(&format!("/files/{new}/versions"), put_in(&newer)).await.ok(201);
}

#[sqlx::test]
async fn a_search_finds_only_the_words_in_the_newest_picture(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let words = async |file: &str, words: &str| {
        ann.put(&format!("/files/{file}/words"), json!({ "words": words })).await.ok(204);
    };
    let first = add(&ann, &channel, "a.png", "one").await;
    words(&first, "dragon").await;
    ann.post_message(&channel, json!({ "file_ids": [first] })).await.ok(201);
    let second = add(&ann, &channel, "a.png", "two").await;
    words(&second, "castle").await;
    ann.post(&format!("/files/{first}/versions"), put_in(&second)).await.ok(201);
    let found = async |query: &str| {
        let found = ann.post(&format!("/servers/{id}/search"), json!({ "query": query })).await;
        found.ok(200)["found_in_pictures"].clone()
    };
    assert_eq!(found("dragon").await, json!([]));
    assert_eq!(found("castle").await, json!([second]));
}

#[sqlx::test]
async fn hiding_a_message_hides_every_version_and_showing_it_brings_them_back(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (message, first) = send(&bob, &channel, "a", "one").await;
    let (second, _) = replace(&bob, &channel, &first, "a", "two").await;
    let report = json!({ "message_id": message, "reason": "spam" });
    let report = ann.post(&format!("/servers/{id}/reports"), report).await.ok(201);
    // After the report, so that it isn't about this one yet.
    let (third, line) = replace(&bob, &channel, &second, "a", "three").await;
    let before = bob.get(&format!("/channels/{channel}/messages")).await.ok(200);
    let all = versions(&bob, &third).await;

    let hidden = format!("/servers/{id}/reports/{}/hidden", text(&report["code"]));
    for _ in 0..2 {
        ann.put(&hidden, json!({})).await.ok(204);
        let listed = bob.get(&format!("/channels/{channel}/messages")).await.ok(200);
        assert_eq!(listed["messages"], json!([]));
        for file in [&first, &second, &third] {
            bob.get(&format!("/files/{file}")).await.ok(404);
        }
        ann.delete(&hidden).await.ok(204);
        let after = bob.get(&format!("/channels/{channel}/messages")).await.ok(200);
        assert_eq!(after, before);
        assert_eq!(versions(&bob, &first).await, all);
        assert_eq!(bob.get(&format!("/files/{third}")).await.ok(200), "three");
    }

    // A line that was reported by itself comes back too, unless its message is gone by then.
    let line = format!("/messages/{}", text(&line["id"]));
    let report = json!({ "message_id": line.rsplit('/').next(), "reason": "spam" });
    let report = ann.post(&format!("/servers/{id}/reports"), report).await.ok(201);
    let hidden = format!("/servers/{id}/reports/{}/hidden", text(&report["code"]));
    ann.put(&hidden, json!({})).await.ok(204);
    ann.delete(&hidden).await.ok(204);
    assert_eq!(bob.get(&line).await.ok(200)["new_version"]["version"], 3);
    ann.put(&hidden, json!({})).await.ok(204);
    bob.delete(&format!("/messages/{message}")).await.ok(204);
    ann.delete(&hidden).await.ok(204);
    assert_eq!(bob.get(&line).await.ok(200)["deleted"], true);
}

/// The ids of the files that someone could clear.
async fn old(who: &Client, server: &str, days: i32) -> Vec<String> {
    let wanted = json!({ "larger_than": 0, "older_than": days });
    let found = who.post(&format!("/servers/{server}/space/files"), wanted).await.ok(200);
    found["files"].as_array().unwrap().iter().map(|f| text(&f["id"])).collect()
}

#[sqlx::test]
async fn clearing_old_files_starts_with_older_versions(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let (message, first) = send(&ann, &channel, "a", "1").await;
    let (_, large) = send(&ann, &channel, "b", "a larger one").await;
    sqlx::query("UPDATE messages SET created_at = created_at - interval '30 days'")
        .execute(&db)
        .await
        .unwrap();
    let (second, _) = replace(&ann, &channel, &first, "a", "two").await;
    assert_eq!(old(&ann, &id, 0).await, [first.clone(), large.clone(), second.clone()]);
    // The newest was put in today, although its message is old.
    assert_eq!(old(&ann, &id, 7).await, [first.clone(), large]);

    let clearings = format!("/servers/{id}/space/clearings");
    ann.post(&clearings, json!({ "file_ids": [first] })).await.ok(200);
    let list = ann.get(&format!("/files/{second}/versions")).await.ok(200);
    assert_eq!(list["versions"][1]["cleared"], true);
    assert_eq!(list["versions"][0].get("cleared"), None);
    ann.get(&format!("/files/{first}")).await.ok(410);
    let shown = ann.get(&format!("/messages/{message}")).await.ok(200);
    assert_eq!(shown["files"][0].get("cleared"), None);

    // A new version can take the place of one that was cleared.
    ann.post(&clearings, json!({ "file_ids": [second] })).await.ok(200);
    let (third, _) = replace(&ann, &channel, &second, "a", "three").await;
    assert_eq!(ann.get(&format!("/files/{third}")).await.ok(200), "three");
}

#[sqlx::test]
async fn a_picture_on_the_wall_stays_as_it_was(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (message, first) = send(&bob, &channel, "a.png", "one").await;
    let wall = format!("/messages/{message}/wall");
    ann.put(&wall, json!({ "up": true })).await.ok(200);
    let (second, _) = replace(&bob, &channel, &first, "b.png", "two").await;
    let shown = ann.get(&format!("/servers/{id}/wall")).await.ok(200);
    let shown = &shown["messages"][0];
    assert_eq!(shown["wall"].as_array().unwrap().len(), 1);
    assert_eq!(shown["wall"][0]["file_id"], json!(first));
    assert_eq!(shown["wall"][0]["file"], json!({ "id": first, "name": "a.png", "size": 3 }));
    assert_eq!(shown["files"][0]["id"], json!(second));
    assert_eq!(old(&ann, &id, 0).await, std::slice::from_ref(&second));

    // Someone is in it. Then a new version does not get around that.
    ann.put(&wall, json!({ "up": true })).await.ok(200);
    let off = ann.put(&wall, json!({ "up": false, "shows_me": true })).await.ok(200);
    assert_eq!(off["wall"].as_array().unwrap().len(), 1);
    assert_eq!(off["wall"][0]["for_good"], true);
    let (third, _) = replace(&bob, &channel, &second, "c.png", "three").await;
    bob.put(&wall, json!({ "up": true })).await.ok(409);
    bob.put(&wall, json!({ "up": true, "file_ids": [third] })).await.ok(409);
}

#[sqlx::test]
async fn deleting_many_at_once_takes_the_lines_along(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let (message, first) = send(&ann, &channel, "a", "one").await;
    let (_, line) = replace(&ann, &channel, &first, "a", "two").await;
    let line = text(&line["id"]);
    let path = format!("/channels/{channel}/messages/delete");
    let select = async |ids: Value| {
        let body = json!({ "id": Uuid::new_v4(), "message_ids": ids });
        ann.post(&path, body).await.ok(200)
    };
    // Not one's own line alone.
    let done = select(json!([line])).await;
    assert_eq!((&done["messages"], &done["kept_ids"]), (&json!(0), &json!([line])));
    let done = select(json!([message])).await;
    assert_eq!((&done["messages"], &done["files"]), (&json!(2), &json!(2)));
    let line = ann.get(&format!("/messages/{line}")).await.ok(200);
    assert_eq!((&line["deleted"], &line["body"]), (&json!(true), &json!("")));
    assert_eq!(line.get("new_version"), None);
    wait_until_empty(&server.files).await;
}

#[sqlx::test]
async fn lists_of_files_have_only_the_newest_version(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let (_, first) = send(&ann, &channel, "old", "one").await;
    let (second, line) = replace(&ann, &channel, &first, "new", "two!").await;
    let path = format!("/channels/{channel}/shared");
    let shared = ann.post(&path, json!({})).await.ok(200);
    assert_eq!(shared["entries"][0]["file_ids"], json!([second]));
    assert_eq!(ann.post(&path, json!({ "name": "old" })).await.ok(200)["entries"], json!([]));
    let size = ann.get(&format!("/channels/{channel}/copy")).await.ok(200);
    assert_eq!((&size["others"], &size["bytes"]), (&json!(1), &json!(4)));
    // Nobody said this, so nobody can quote it.
    assert_eq!(line["quotable"], false);
}
