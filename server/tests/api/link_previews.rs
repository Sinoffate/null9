//! Previews of links in messages, which the author's app finds.

use base64::{Engine, prelude::BASE64_STANDARD};
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, Reply, TestServer, text},
    free_times,
};

const LINK: &str = "https://maps.example/peaks";

/// The outline of a picture of this size.
fn picture(width: u32, height: u32) -> Vec<u8> {
    let mut file = b"\x89PNG\r\n\x1a\n".to_vec();
    let mut header = [width.to_be_bytes(), height.to_be_bytes()].concat();
    header.extend([8, 2, 0, 0, 0]);
    for (kind, data) in [(b"IHDR", &header[..]), (b"IDAT", &[7; 9]), (b"IEND", b"")] {
        file.extend((data.len() as u32).to_be_bytes());
        file.extend(kind);
        file.extend(data);
        file.extend([0; 4]);
    }
    file
}

fn preview(url: &str) -> Value {
    json!({
        "url": url,
        "title": "Snow peaks",
        "description": "A map for 24 players",
        "picture": BASE64_STANDARD.encode(picture(420, 200)),
    })
}

async fn add(who: &Client, message: &str, preview: Value) -> Reply {
    who.post(&format!("/messages/{message}/previews"), preview).await
}

async fn show(who: &Client, message: &str) -> Value {
    who.get(&format!("/messages/{message}")).await.ok(200)
}

async fn load(who: &Client, id: &str) -> (u16, Vec<u8>) {
    let response = who.raw(Method::GET, &format!("/link-previews/{id}")).send().await.unwrap();
    (response.status().as_u16(), response.bytes().await.unwrap().to_vec())
}

#[sqlx::test]
async fn the_author_adds_one_and_everyone_sees_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let body = format!("see https://b.example and {LINK}");
    let sent = bob.say(&channel, &body).await;
    let message = text(&sent["id"]);
    // An app that knows none finds a message without any as it always was.
    assert!(sent.get("previews").is_none());
    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;

    let answer = add(&bob, &message, preview(LINK)).await.ok(201);
    live.next_of("message_updated").await;
    let one = &answer["previews"][0];
    let preview_id = text(&one["id"]);
    assert_eq!(
        *one,
        json!({
            "id": preview_id,
            "url": LINK,
            "title": "Snow peaks",
            "description": "A map for 24 players",
            "picture": { "width": 420, "height": 200 },
        })
    );
    let seen = show(&ann, &message).await;
    assert_eq!(seen["previews"], answer["previews"]);
    // The author did not change what they wrote.
    assert_eq!((&seen["edited_at"], &seen["body"]), (&Value::Null, &json!(body)));

    // They stand in the order of the links.
    let plain = json!({ "url": "https://b.example", "title": " B " });
    let answer = add(&bob, &message, plain).await.ok(201);
    let urls: Vec<_> = answer["previews"].as_array().unwrap().iter().map(|p| &p["url"]).collect();
    assert_eq!(urls, [&json!("https://b.example"), &json!(LINK)]);
    let first = &answer["previews"][0];
    assert_eq!((&first["title"], &first["description"]), (&json!("B"), &json!("")));
    assert_eq!(first["picture"], Value::Null);

    // Only people who can read the message get the picture.
    assert_eq!(load(&ann, &preview_id).await, (200, picture(420, 200)));
    let response = ann.raw(Method::GET, &format!("/link-previews/{preview_id}"));
    let response = response.send().await.unwrap();
    assert_eq!(response.headers()["content-type"], "application/octet-stream");
    assert_eq!(response.headers()["content-security-policy"], "default-src 'none'; sandbox");
    assert_eq!(load(&eve, &preview_id).await.0, 404);
    assert_eq!(load(&ann, &text(&first["id"])).await.0, 404);
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let everyone = text(&details["roles"][0]["id"]);
    let deny = json!({ "deny": ["view_channel"] });
    ann.put(&format!("/channels/{channel}/overrides/{everyone}"), deny).await.ok(204);
    assert_eq!(load(&bob, &preview_id).await.0, 404);
    assert_eq!(load(&ann, &preview_id).await.0, 200);
}

#[sqlx::test]
async fn only_the_author_soon_and_for_links_in_the_text(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let links: Vec<String> = (0..4).map(|n| format!("https://{n}.example")).collect();
    let message = text(&bob.say(&channel, &links.join(" ")).await["id"]);

    // Not even the owner can put words in someone else's message.
    add(&ann, &message, preview(&links[0])).await.ok(403);
    add(&eve, &message, preview(&links[0])).await.ok(404);
    add(&bob, &message, preview("https://elsewhere.example")).await.ok(400);
    for link in &links[..3] {
        add(&bob, &message, preview(link)).await.ok(201);
    }
    add(&bob, &message, preview(&links[3])).await.ok(409);
    let other = text(&bob.say(&channel, LINK).await["id"]);
    add(&bob, &other, preview(LINK)).await.ok(201);
    add(&bob, &other, preview(LINK)).await.ok(409);

    let old = text(&bob.say(&channel, LINK).await["id"]);
    sqlx::query("UPDATE messages SET created_at = created_at - interval '6 minutes' WHERE id = $1")
        .bind(old.parse::<uuid::Uuid>().unwrap())
        .execute(&db)
        .await
        .unwrap();
    add(&bob, &old, preview(LINK)).await.ok(409);
    let gone = text(&bob.say(&channel, LINK).await["id"]);
    bob.delete(&format!("/messages/{gone}")).await.ok(204);
    add(&bob, &gone, preview(LINK)).await.ok(404);

    // The question of a poll is only text.
    let poll = json!({ "body": LINK,
        "poll": { "answers": ["yes", "no"], "several": false, "minutes": 60 } });
    let poll = text(&bob.post_message(&channel, poll).await.ok(201)["id"]);
    add(&bob, &poll, preview(LINK)).await.ok(400);
    // The same goes for a form and for a question about free times.
    let form = json!({ "name": "Report", "fields": [{ "kind": "line", "name": "Where" }] });
    let form = ann.post(&format!("/channels/{channel}/forms"), form).await.ok(201);
    let answer = json!({ "field_id": form["fields"][0]["id"], "value": LINK });
    let form = json!({ "form": { "id": form["id"], "version": 1, "answers": [answer] } });
    let form = text(&bob.post_message(&channel, form).await.ok(201)["id"]);
    add(&bob, &form, preview(LINK)).await.ok(400);
    let mut question = free_times::question(free_times::evenings());
    question["body"] = json!(LINK);
    let question = text(&bob.post_message(&channel, question).await.ok(201)["id"]);
    add(&bob, &question, preview(LINK)).await.ok(400);
}

#[sqlx::test]
async fn a_hidden_message_loses_its_previews(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let message = text(&bob.say(&channel, LINK).await["id"]);
    let added = add(&bob, &message, preview(LINK)).await.ok(201);
    let picture = text(&added["previews"][0]["id"]);
    let report = json!({ "message_id": message, "reason": "spam" });
    let report = cat.post(&format!("/servers/{id}/reports"), report).await.ok(201);
    let hidden = format!("/servers/{id}/reports/{}/hidden", text(&report["code"]));
    ann.put(&hidden, json!({})).await.ok(204);
    let left: i64 =
        sqlx::query_scalar("SELECT count(*) FROM link_previews").fetch_one(&db).await.unwrap();
    assert_eq!(left, 0);
    assert_eq!(load(&cat, &picture).await.0, 404);

    // Showing it again brings back the link alone.
    ann.delete(&hidden).await.ok(204);
    let shown = show(&cat, &message).await;
    assert_eq!((&shown["body"], shown.get("previews")), (&json!(LINK), None));
}

/// The app looks at the page while its person may already take the message back.
#[sqlx::test]
async fn none_is_left_on_a_message_that_changes_at_that_moment(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    for (change, answer) in [("body = '', deleted_at = now()", 404), ("body = 'never mind'", 400)] {
        let message = text(&ann.say(&channel, LINK).await["id"]);
        // Holds the server's lock, as the change does, until the preview waits for it.
        let mut held = server.db.begin().await.unwrap();
        sqlx::query("SELECT FROM servers WHERE id = $1::uuid FOR NO KEY UPDATE")
            .bind(&id)
            .execute(&mut *held)
            .await
            .unwrap();
        let adding = tokio::spawn({
            let (ann, message) = (ann.clone(), message.clone());
            async move { add(&ann, &message, preview(LINK)).await.status }
        });
        while !sqlx::query_scalar::<_, bool>(
            "SELECT EXISTS (SELECT FROM pg_stat_activity
             WHERE datname = current_database() AND wait_event_type = 'Lock')",
        )
        .fetch_one(&server.db)
        .await
        .unwrap()
        {
            tokio::time::sleep(std::time::Duration::from_millis(10)).await;
        }
        sqlx::query(sqlx::AssertSqlSafe(format!(
            "UPDATE messages SET {change} WHERE id = $1::uuid"
        )))
        .bind(&message)
        .execute(&mut *held)
        .await
        .unwrap();
        held.commit().await.unwrap();
        assert_eq!(adding.await.unwrap(), answer, "{change}");
        let left: i64 = sqlx::query_scalar("SELECT count(*) FROM link_previews")
            .fetch_one(&server.db)
            .await
            .unwrap();
        assert_eq!(left, 0, "{change}");
    }
}

#[sqlx::test]
async fn refuses_what_no_app_makes(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let body = format!("{LINK} javascript:alert(1) file:///etc/passwd");
    let message = text(&ann.say(&channel, &body).await["id"]);
    let with = |name: &str, value: Value| {
        let mut changed = preview(LINK);
        changed[name] = value;
        changed
    };
    let encoded = |file: Vec<u8>| json!(BASE64_STANDARD.encode(file));
    let hidden = [picture(9, 9), b"<script>".to_vec()].concat();
    for bad in [
        with("url", json!("javascript:alert(1)")),
        with("url", json!("file:///etc/passwd")),
        with("title", json!(" ")),
        with("title", json!("x".repeat(201))),
        with("title", json!("a\u{202E}b")),
        with("description", json!("x".repeat(301))),
        with("description", json!("two\nlines")),
        with("picture", json!("not base64")),
        with("picture", encoded(b"GIF89a".to_vec())),
        with("picture", encoded(picture(421, 9))),
        with("picture", encoded(picture(9, 241))),
        with("picture", encoded(hidden)),
        json!({ "url": LINK }),
        with("picture", json!("x".repeat(500_000))),
    ] {
        add(&ann, &message, bad).await.ok(400);
    }
    assert!(show(&ann, &message).await.get("previews").is_none());
}

#[sqlx::test]
async fn one_that_is_taken_away_is_gone_for_everyone(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let message = text(&bob.say(&channel, &format!("{LINK} https://b.example")).await["id"]);
    let path = |preview: &Value| format!("/messages/{message}/previews/{}", text(&preview["id"]));
    add(&bob, &message, preview(LINK)).await.ok(201);
    let all = add(&bob, &message, preview("https://b.example")).await.ok(201);
    let (first, second) = (path(&all["previews"][0]), path(&all["previews"][1]));

    cat.delete(&first).await.ok(403);
    let mut live = cat.live(json!({})).await;
    live.next_of("ready").await;
    bob.delete(&first).await.ok(204);
    live.next_of("message_updated").await;
    bob.delete(&first).await.ok(404);
    // An edit brings none back, and keeps the ones whose links are still there.
    let edit = json!({ "body": format!("again {LINK} https://b.example") });
    let edited = bob.patch(&format!("/messages/{message}"), edit).await.ok(200);
    assert_eq!(edited["previews"], json!([all["previews"][1]]));

    // Someone who may delete the message can, and the log says so without the link.
    ann.delete(&second).await.ok(204);
    assert!(show(&cat, &message).await.get("previews").is_none());
    let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
    let entry = &log["entries"][0];
    assert_eq!(
        (&entry["action"], &entry["user_id"]),
        (&json!("link_preview_removed"), &json!(bob.id))
    );
    assert_eq!(entry["details"], json!({ "message_id": message }));

    // Without its link, or without its message, a preview goes too.
    let longer = format!("{LINK}/other");
    for change in ["never mind", &longer, "delete"] {
        let message = text(&bob.say(&channel, LINK).await["id"]);
        add(&bob, &message, preview(LINK)).await.ok(201);
        let path = format!("/messages/{message}");
        if change == "delete" {
            bob.delete(&path).await.ok(204);
        } else {
            bob.patch(&path, json!({ "body": change })).await.ok(200);
        }
        let left: i64 =
            sqlx::query_scalar("SELECT count(*) FROM link_previews").fetch_one(&db).await.unwrap();
        assert_eq!(left, 0, "{change}");
    }
}

#[sqlx::test]
async fn a_host_turns_them_off(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let path = format!("/servers/{id}");
    assert_eq!(bob.get(&path).await.ok(200)["link_previews"], json!(true));
    let message = text(&bob.say(&channel, LINK).await["id"]);
    let added = add(&bob, &message, preview(LINK)).await.ok(201);
    let picture = text(&added["previews"][0]["id"]);

    bob.patch(&path, json!({ "link_previews": false })).await.ok(403);
    ann.patch(&path, json!({ "link_previews": false })).await.ok(204);
    assert_eq!(bob.get(&path).await.ok(200)["link_previews"], json!(false));
    let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
    let change = json!({ "link_previews": { "from": true, "to": false } });
    assert_eq!(log["entries"][0]["details"], change);
    // Also those that are there.
    assert!(show(&bob, &message).await.get("previews").is_none());
    assert_eq!(load(&bob, &picture).await.0, 404);
    let other = text(&bob.say(&channel, LINK).await["id"]);
    add(&bob, &other, preview(LINK)).await.ok(403);

    // Another setting leaves it alone.
    ann.patch(&path, json!({ "name": "Peaks" })).await.ok(204);
    assert_eq!(bob.get(&path).await.ok(200)["link_previews"], json!(false));
    ann.patch(&path, json!({ "link_previews": true })).await.ok(204);
    assert_eq!(show(&bob, &message).await["previews"], added["previews"]);
}

#[sqlx::test]
async fn only_the_newest_pictures_stay(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    // Older than whatever comes next.
    let fill = async |who: &Client, from: i32, to: i32| {
        let message = text(&who.say(&channel, LINK).await["id"]);
        sqlx::query(
            "INSERT INTO link_previews
                 (id, message_id, server_id, url, title, description, picture, width, height)
             SELECT ('00000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, $1::uuid,
                 $2::uuid, 'https://' || n, 'x', '', '\\x00', 1, 1
             FROM generate_series($3, $4) AS n",
        )
        .bind(message)
        .bind(&id)
        .bind(from)
        .bind(to)
        .execute(&db)
        .await
        .unwrap();
    };
    let without = async || -> Vec<String> {
        sqlx::query_scalar("SELECT url FROM link_previews WHERE picture IS NULL ORDER BY id")
            .fetch_all(&db)
            .await
            .unwrap()
    };
    // Someone with as many as fit for one person loses their own oldest.
    fill(&ann, 1, 10).await;
    fill(&bob, 11, 210).await;
    let newest = text(&bob.say(&channel, LINK).await["id"]);
    add(&bob, &newest, preview(LINK)).await.ok(201);
    assert_eq!(without().await, ["https://11"]);

    // With as many as fit for the server, its oldest one goes.
    fill(&ann, 211, 1000).await;
    sqlx::query("UPDATE link_previews SET picture = '\\x00'").execute(&db).await.unwrap();
    let cat = server.join(&ann, &id, "cat").await;
    let newest = text(&cat.say(&channel, LINK).await["id"]);
    add(&cat, &newest, preview(LINK)).await.ok(201);
    assert_eq!(without().await, ["https://1", "https://2"]);
}

#[sqlx::test]
async fn a_closed_talk_of_a_game_club_keeps_them_to_itself(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let club = json!({ "title": "Lantern Road", "parts": [{ "name": "The harbor" }] });
    let club = ann.post(&format!("/channels/{channel}/clubs"), club).await.ok(201);
    let part = text(&club["parts"][0]["id"]);
    let url = "https://a.example/dragon";
    let said = json!({ "body": url, "club_part_id": part });
    let said = ann.post_message(&channel, said).await.ok(201);
    let message = text(&said["id"]);
    let added = add(&ann, &message, preview(url)).await.ok(201);
    let picture = text(&added["previews"][0]["id"]);

    assert!(show(&bob, &message).await.get("previews").is_none());
    assert_eq!(load(&bob, &picture).await.0, 404);
    // Its author sees it without having finished the part.
    assert_eq!(load(&ann, &picture).await.0, 200);

    let talk = format!("/messages/{}/talk", text(&said["thread_root_id"]));
    bob.put(&talk, json!({ "open": true })).await.ok(204);
    assert_eq!(show(&bob, &message).await["previews"][0]["title"], "Snow peaks");
    assert_eq!(load(&bob, &picture).await.0, 200);
}
