//! What takes up space, and clearing old large files.

use null9_server::events::clean_up_once;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, TestServer, text},
    files::{on_disk, wait_until_empty},
    gifs,
};

/// Sends one file, and returns its id and that of its message.
async fn send(who: &Client, channel: &str, name: &str, size: usize) -> (String, String) {
    let file = who.announce(channel, name, size).await;
    assert_eq!(who.upload(&file, vec![b'x'; size]).await, 204);
    let sent = who.post_message(channel, json!({ "file_ids": [file] })).await.ok(201);
    (file, text(&sent["id"]))
}

async fn age(db: &PgPool, message: &str, days: i32) {
    sqlx::query(
        "UPDATE messages SET created_at = now() - make_interval(days => $2)
         WHERE id = $1::uuid",
    )
    .bind(message)
    .bind(days)
    .execute(db)
    .await
    .unwrap();
}

/// As if everything had been cleared this long ago.
async fn wait(db: &PgPool, hours: i32) {
    for query in [
        "UPDATE files SET cleared_at = cleared_at - make_interval(hours => $1)",
        "UPDATE clearings SET cleared_at = cleared_at - make_interval(hours => $1)",
    ] {
        sqlx::query(query).bind(hours).execute(db).await.unwrap();
    }
    clean_up_once(db).await.unwrap();
}

async fn space(who: &Client, server: &str) -> Value {
    who.get(&format!("/servers/{server}/space")).await.ok(200)
}

async fn clear(who: &Client, server: &str, files: &[&str], pinned: &[&str]) -> Value {
    let body = json!({ "file_ids": files, "pinned_file_ids": pinned });
    who.post(&format!("/servers/{server}/space/clearings"), body).await.ok(200)
}

/// The names of old files, as someone who may clear them sees them.
async fn old(who: &Client, server: &str, wanted: Value) -> Vec<String> {
    let found = who.post(&format!("/servers/{server}/space/files"), wanted).await.ok(200);
    assert_eq!(found["has_more"], false);
    found["files"].as_array().unwrap().iter().map(|file| text(&file["name"])).collect()
}

async fn files_of(who: &Client, message: &str) -> Value {
    who.get(&format!("/messages/{message}")).await.ok(200)["files"].clone()
}

#[sqlx::test]
async fn old_files_are_cleared_and_come_back(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (film, film_message) = send(&bob, &channel, "film.mp4", 900).await;
    let (map, map_message) = send(&ann, &channel, "map.png", 500).await;
    let (plan, plan_message) = send(&ann, &channel, "plan.pdf", 700).await;
    let (_, small_message) = send(&bob, &channel, "small.txt", 100).await;
    let (_, _) = send(&bob, &channel, "voice-message-0m07s.ogg", 800).await;
    bob.announce(&channel, "waiting.zip", 50).await;
    for message in [&film_message, &map_message, &plan_message, &small_message] {
        age(&db, message, 40).await;
    }
    ann.put(&format!("/messages/{plan_message}/pin"), json!({})).await.ok(200);

    let now = space(&ann, &id).await;
    assert_eq!((&now["files"], &now["size"]), (&json!(5), &json!(3000)));
    assert_eq!(now["channels"], json!([{ "channel_id": channel, "files": 5, "size": 3000 }]));
    assert_eq!(
        now["people"],
        json!([
            { "user_id": bob.id, "username": "bob", "name": "bob", "files": 3, "size": 1800 },
            { "user_id": ann.id, "username": "ann", "name": "ann", "files": 2, "size": 1200 },
        ])
    );
    assert_eq!(
        now["kinds"],
        json!([
            { "kind": "files", "files": 3, "size": 1700 },
            { "kind": "voice_messages", "files": 1, "size": 800 },
            { "kind": "pictures", "files": 1, "size": 500 },
        ])
    );
    assert_eq!(now["cleared"], json!([]));

    let wanted = json!({ "larger_than": 100, "older_than": 30 });
    assert_eq!(old(&ann, &id, wanted.clone()).await, ["film.mp4", "plan.pdf", "map.png"]);
    let none = json!({ "larger_than": 100, "older_than": 41, "channel_id": channel });
    assert!(old(&ann, &id, none).await.is_empty());

    // The plan was pinned, and nobody said that it may go all the same. The film counts once.
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    let done = clear(&ann, &id, &[&film, &film, &map, &plan], &[]).await;
    assert_eq!((&done["files"], &done["size"]), (&json!(2), &json!(1400)));
    for _ in 0..2 {
        let heard = live.next_of("message_updated").await;
        assert_eq!(heard["message"]["files"][0]["cleared"], true);
    }
    let shown = files_of(&bob, &film_message).await;
    let film_there = json!([{ "id": film, "name": "film.mp4", "size": 900, "cleared": true }]);
    assert_eq!(shown, film_there);
    let refused = bob.get(&format!("/files/{film}")).await.ok(410);
    assert_eq!(refused["error"]["message"], "This file was cleared to save space.");
    bob.get(&format!("/files/{plan}")).await.ok(200);
    assert_eq!(old(&ann, &id, wanted.clone()).await, ["plan.pdf"]);
    let listed = bob.post(&format!("/channels/{channel}/shared"), json!({})).await.ok(200);
    assert_eq!(listed["entries"].as_array().unwrap().len(), 3);
    let now = space(&ann, &id).await;
    assert_eq!((&now["files"], &now["size"]), (&json!(3), &json!(1600)));
    let cleared = &now["cleared"][0];
    assert_eq!(cleared["id"], done["id"]);
    assert_eq!(cleared["cleared_by_name"], "ann");
    assert_eq!((&cleared["files"], &cleared["size"]), (&json!(2), &json!(1400)));
    // A second time, there is nothing left to clear.
    let again = clear(&ann, &id, &[&film], &[]).await;
    assert_eq!(again, json!({ "id": null, "files": 0, "size": 0 }));

    let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
    let entry = &log["entries"][0];
    assert_eq!(entry["action"], "files_cleared");
    assert_eq!(entry["details"], json!({ "files": 2, "size": 1400 }));

    wait(&db, 7 * 24 - 1).await;
    let back = format!("/servers/{id}/space/clearings/{}", text(&done["id"]));
    assert_eq!(ann.delete(&back).await.ok(200), json!({ "files": 2, "size": 1400 }));
    assert_eq!(
        live.next_of("message_updated").await["message"]["files"][0]["cleared"],
        json!(null)
    );
    bob.get(&format!("/files/{film}")).await.ok(200);
    assert_eq!(space(&ann, &id).await["cleared"], json!([]));
    ann.delete(&back).await.ok(410);
    let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
    assert_eq!(log["entries"][0]["action"], "files_brought_back");

    // Ticked, so it goes although it is pinned.
    assert_eq!(clear(&ann, &id, &[&plan], &[&plan]).await["files"], 1);
}

#[sqlx::test]
async fn only_channels_where_someone_may_delete_messages_count(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let named = json!({ "name": "b", "kind": "text" });
    let made = ann.post(&format!("/servers/{id}/channels"), named).await.ok(201);
    let other = text(&made["id"]);
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let (here, _) = send(&bob, &open, "here.zip", 300).await;
    let (there, there_message) = send(&ann, &other, "there.zip", 400).await;
    let path = format!("/servers/{id}/space");
    let all = json!({ "larger_than": 0, "older_than": 0 });

    for (who, status) in [(&bob, 403), (&eve, 404)] {
        who.get(&path).await.ok(status);
        who.post(&format!("{path}/files"), all.clone()).await.ok(status);
        who.post(&format!("{path}/clearings"), json!({ "file_ids": [here] })).await.ok(status);
        who.delete(&format!("{path}/clearings/{there}")).await.ok(status);
    }
    let rule = json!({ "allow": ["manage_messages"], "deny": [] });
    let rule_path = format!("/channels/{open}/overrides/members/{}", bob.id);
    let answer = ann.put(&rule_path, rule).await;
    assert!(answer.status < 300, "{}", answer.status);

    let now = space(&bob, &id).await;
    assert_eq!((&now["files"], &now["size"]), (&json!(1), &json!(300)));
    assert_eq!(now["people"][0]["size"], 300);
    assert_eq!(old(&bob, &id, all.clone()).await, ["here.zip"]);
    let elsewhere = json!({ "larger_than": 0, "older_than": 0, "channel_id": other });
    bob.post(&format!("{path}/files"), elsewhere).await.ok(404);
    // A file of the other channel stays, even for someone who knows its id.
    let done = clear(&bob, &id, &[&here, &there], &[&there]).await;
    assert_eq!(done["files"], 1);
    assert_eq!(files_of(&ann, &there_message).await[0]["cleared"], json!(null));

    // Nor does a clearing show or bring back what happened there.
    let theirs = clear(&ann, &id, &[&there], &[]).await;
    assert_eq!(space(&bob, &id).await["cleared"].as_array().unwrap().len(), 1);
    assert_eq!(space(&ann, &id).await["cleared"].as_array().unwrap().len(), 2);
    bob.delete(&format!("{path}/clearings/{}", text(&theirs["id"]))).await.ok(410);

    let too_many: Vec<&str> = vec![&here; 501];
    ann.post(&format!("{path}/clearings"), json!({ "file_ids": too_many })).await.ok(400);
    for (larger, older) in [(-1, 0), (0, -1), (0, 36_501)] {
        let wanted = json!({ "larger_than": larger, "older_than": older });
        ann.post(&format!("{path}/files"), wanted).await.ok(400);
    }
    let oldest = json!({ "larger_than": 0, "older_than": 36_500 });
    assert!(old(&ann, &id, oldest).await.is_empty());
}

#[sqlx::test]
async fn nobody_clears_files_of_people_they_do_not_rank_above(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let mut people = vec![];
    for name in ["top", "mod", "equal", "low", "gone"] {
        people.push(server.join(&ann, &id, name).await);
    }
    let [top, moderator, equal, low, gone] = &people[..] else { unreachable!() };
    // A new role ranks below those before it.
    ann.give_role(&id, top, json!(["manage_messages"])).await;
    let role = ann.give_role(&id, moderator, json!(["manage_messages"])).await;
    let path = format!("/servers/{id}/members/{}/roles/{role}", equal.id);
    ann.put(&path, Value::Null).await.ok(204);
    let mut files = vec![];
    for (who, size) in people.iter().chain([&ann]).zip([600, 500, 400, 300, 200, 100]) {
        files.push(send(who, &channel, &format!("{size}.zip"), size).await.0);
    }
    gone.delete(&format!("/servers/{id}/members/{}", gone.id)).await.ok(204);
    let files: Vec<&str> = files.iter().map(String::as_str).collect();
    let all = json!({ "larger_than": 0, "older_than": 0 });

    // Their own file, and those of people without a role, also of someone who left.
    assert_eq!(old(moderator, &id, all.clone()).await, ["500.zip", "300.zip", "200.zip"]);
    assert_eq!(space(moderator, &id).await["files"], 6);
    let done = clear(moderator, &id, &files, &files).await;
    assert_eq!((&done["files"], &done["size"]), (&json!(3), &json!(1000)));
    // Only whoever cleared them and people above that see it, and can undo it.
    let back = format!("/servers/{id}/space/clearings/{}", text(&done["id"]));
    assert_eq!(space(equal, &id).await["cleared"], json!([]));
    equal.delete(&back).await.ok(410);
    for who in [moderator, top, &ann] {
        assert_eq!(space(who, &id).await["cleared"][0]["files"], 3);
    }
    top.delete(&back).await.ok(200);
    clear(moderator, &id, &files, &files).await;
    assert_eq!(old(top, &id, all.clone()).await, ["600.zip", "400.zip"]);
    assert_eq!(old(&ann, &id, all.clone()).await, ["600.zip", "400.zip", "100.zip"]);

    // A role that someone has only in this channel counts there.
    let here = format!("/channels/{channel}/members/{}/roles/{role}", low.id);
    ann.put(&here, Value::Null).await.ok(204);
    send(low, &channel, "700.zip", 700).await;
    assert!(old(moderator, &id, all.clone()).await.is_empty());
    let done = clear(&ann, &id, &files, &files).await;
    assert_eq!(done["files"], 3);
    top.delete(&format!("/servers/{id}/space/clearings/{}", text(&done["id"]))).await.ok(410);
}

#[sqlx::test]
async fn one_account_clears_only_so_many_files_in_a_day(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let (first, _) = send(&ann, &channel, "a.zip", 10).await;
    let (second, _) = send(&ann, &channel, "b.zip", 10).await;
    let done = clear(&ann, &id, &[&first], &[]).await;
    sqlx::query("UPDATE clearings SET files = 4999").execute(&db).await.unwrap();

    let path = format!("/servers/{id}/space/clearings");
    // Bringing a file back does not make room for more.
    ann.delete(&format!("{path}/{}", text(&done["id"]))).await.ok(200);
    let both = json!({ "file_ids": [first, second] });
    let refused = ann.post(&path, both.clone()).await.ok(429);
    assert_eq!(refused["error"]["code"], "clearing_limit");
    assert_eq!(space(&ann, &id).await["files"], 2);
    clear(&ann, &id, &[&first], &[]).await;
    ann.post(&path, json!({ "file_ids": [second] })).await.ok(429);
    sqlx::query("UPDATE clearings SET cleared_at = now() - interval '25 hours'")
        .execute(&db)
        .await
        .unwrap();
    assert_eq!(clear(&ann, &id, &[&second], &[]).await["files"], 1);
}

#[sqlx::test]
async fn after_a_week_cleared_files_are_gone_from_the_disk(db: PgPool) {
    let mut server = TestServer::start_with_space(db.clone(), 1000).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let (first, message) = send(&ann, &channel, "a.zip", 1000).await;
    let (second, _) = send(&ann, &channel, "b.zip", 1000).await;
    let done = clear(&ann, &id, &[&first, &second], &[]).await;

    // Until then they still take space, for the person too.
    let announce = json!({ "name": "c", "size": 1000 });
    let files = format!("/channels/{channel}/files");
    ann.post(&files, announce.clone()).await.ok(409);
    wait(&db, 7 * 24 - 1).await;
    assert_eq!(on_disk(&server.files).len(), 2);
    // The server may have been off when the week ended.
    wait(&db, 2).await;
    let left: i64 =
        sqlx::query_scalar("SELECT count(*) FROM clearings").fetch_one(&db).await.unwrap();
    assert_eq!(left, 0);
    // Backups and spare servers look for these on the disk, and would call them lost.
    let wanted: i64 = sqlx::query_scalar("SELECT count(*) FROM files WHERE uploaded")
        .fetch_one(&db)
        .await
        .unwrap();
    assert_eq!(wanted, 0);
    let back = format!("/servers/{id}/space/clearings/{}", text(&done["id"]));
    ann.delete(&back).await.ok(410);
    // Every start takes away what is waiting.
    server.restart(1000).await;
    wait_until_empty(&server.files).await;
    let ann = ann.on(&server);
    ann.post(&files, announce).await.ok(201);
    assert_eq!(files_of(&ann, &message).await[0]["cleared"], true);
    ann.get(&format!("/files/{first}")).await.ok(410);
    assert_eq!(space(&ann, &id).await["cleared"], json!([]));
    ann.delete(&format!("/messages/{message}")).await.ok(204);
}

#[sqlx::test]
async fn the_host_sees_totals_and_can_end_the_week_early(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let (large, large_channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (first, _) = send(&bob, &channel, "secret-plan.zip", 300).await;
    let (second, second_message) = send(&bob, &channel, "b.zip", 200).await;
    send(&ann, &large_channel, "c.zip", 700).await;
    bob.get("/space").await.ok(403);
    bob.post("/space/free", json!({ "up_to": first })).await.ok(403);

    clear(&ann, &id, &[&first], &[]).await;
    let now = ann.get("/space").await.ok(200);
    assert_eq!(now["size"], 1200);
    assert_eq!(now["most"], 500_000);
    let sizes: Vec<_> =
        now["servers"].as_array().unwrap().iter().map(|s| (&s["server_id"], &s["size"])).collect();
    assert_eq!(sizes, [(&json!(large), &json!(700)), (&json!(id), &json!(200))]);
    assert_eq!(now["private"], json!({ "files": 0, "size": 0 }));
    let cleared = &now["cleared"];
    assert_eq!(
        (&cleared["files"], &cleared["size"], &cleared["servers"]),
        (&json!(1), &json!(300), &json!(1))
    );
    let words = now.to_string();
    assert!(!words.contains("secret-plan") && !words.contains("bob"), "{words}");

    // Cleared after the host was asked, so it keeps its week.
    clear(&ann, &id, &[&second], &[]).await;
    let freed = ann.post("/space/free", json!({ "up_to": cleared["up_to"] })).await.ok(200);
    assert_eq!(freed, json!({ "files": 1, "size": 300 }));
    for _ in 0..100 {
        if on_disk(&server.files).len() == 2 {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    assert_eq!(on_disk(&server.files).len(), 2);
    assert_eq!(ann.get("/space").await.ok(200)["size"], 900);
    assert_eq!(space(&ann, &id).await["cleared"].as_array().unwrap().len(), 1);
    assert_eq!(files_of(&ann, &second_message).await[0]["cleared"], true);
    let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
    let entry = &log["entries"][0];
    assert_eq!(
        (&entry["action"], &entry["actor_id"]),
        (&json!("cleared_files_freed"), &json!(null))
    );
    let nothing = ann.post("/space/free", json!({ "up_to": cleared["up_to"] })).await.ok(200);
    assert_eq!(nothing, json!({ "files": 0, "size": 0 }));
}

#[sqlx::test]
async fn what_the_rest_of_the_app_does_with_files_fits_it(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let all = json!({ "larger_than": 0, "older_than": 0 });

    // A GIF of the server takes no space of its own.
    let gif = gifs::add(&ann, &id, "Dance").await;
    let gif_file = text(&gifs::choose(&ann, &channel, &gif).await.ok(201)["id"]);
    ann.post_message(&channel, json!({ "file_ids": [gif_file] })).await.ok(201);
    assert_eq!(space(&ann, &id).await["files"], 0);
    assert!(old(&ann, &id, all.clone()).await.is_empty());
    assert_eq!(clear(&ann, &id, &[&gif_file], &[&gif_file]).await["files"], 0);
    assert_eq!(ann.get("/space").await.ok(200)["servers"], json!([]));

    // A file of the game shelf belongs to its server, and nobody clears it here.
    let (cover, cover_message) = send(&ann, &channel, "cover.png", 50).await;
    sqlx::query(
        "INSERT INTO files (id, shelf_of, uploader_id, name, size)
         VALUES (gen_random_uuid(), $1::uuid, $2::uuid, 'mods.zip', 70)",
    )
    .bind(&id)
    .bind(&ann.id)
    .execute(&db)
    .await
    .unwrap();
    let now = ann.get("/space").await.ok(200);
    assert_eq!((&now["servers"][0]["size"], &now["private"]["size"]), (&json!(120), &json!(0)));
    assert_eq!(space(&ann, &id).await["size"], 50);

    // A picture on the wall stays until someone takes it off.
    let wall = format!("/messages/{cover_message}/wall");
    ann.put(&wall, json!({ "up": true })).await.ok(200);
    assert!(old(&ann, &id, all.clone()).await.is_empty());
    assert_eq!(clear(&ann, &id, &[&cover], &[&cover]).await["files"], 0);
    ann.put(&wall, json!({ "up": false })).await.ok(200);
    assert_eq!(clear(&ann, &id, &[&cover], &[]).await["files"], 1);
    ann.put(&wall, json!({ "up": true })).await.ok(400);
    // Nor does a saved copy of the channel wait for it.
    let copy = ann.get(&format!("/channels/{channel}/copy")).await.ok(200);
    assert_eq!(copy["bytes"], gifs::gif().len());

    // Nobody finds a cleared picture by its words, and they go with it.
    let shot = ann.announce(&channel, "shot.png", 5).await;
    assert_eq!(ann.upload(&shot, b"hello".to_vec()).await, 204);
    ann.put(&format!("/files/{shot}/words"), json!({ "words": "victory" })).await.ok(204);
    ann.post_message(&channel, json!({ "file_ids": [shot] })).await.ok(201);
    let search = async || {
        let body = json!({ "query": "victory" });
        ann.post(&format!("/servers/{id}/search"), body).await.ok(200)["messages"].clone()
    };
    assert_eq!(search().await[0]["files"][0]["has_words"], true);
    let done = clear(&ann, &id, &[&shot], &[]).await;
    assert_eq!(search().await, json!([]));
    ann.get(&format!("/files/{shot}/words")).await.ok(404);
    ann.delete(&format!("/servers/{id}/space/clearings/{}", text(&done["id"]))).await.ok(200);
    assert_eq!(search().await.as_array().unwrap().len(), 1);
    clear(&ann, &id, &[&shot], &[]).await;
    wait(&db, 7 * 24 + 1).await;
    let words: i64 =
        sqlx::query_scalar("SELECT count(*) FROM picture_words").fetch_one(&db).await.unwrap();
    assert_eq!(words, 0);
}
