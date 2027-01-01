//! What a message said before it was changed.

use crate::common::{Client, Reply, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

/// Long enough after sending that a change keeps the text before it.
pub async fn make_older(db: &PgPool, message: &str, seconds: i32) {
    let older = "UPDATE messages SET created_at = created_at - make_interval(secs => $2)
         WHERE id = $1";
    let id: Uuid = message.parse().unwrap();
    sqlx::query(older).bind(id).bind(seconds).execute(db).await.unwrap();
}

async fn edit(who: &Client, message: &str, body: &str) -> Value {
    who.patch(&format!("/messages/{message}"), json!({ "body": body })).await.ok(200)
}

async fn show(who: &Client, message: &str) -> Value {
    who.get(&format!("/messages/{message}")).await.ok(200)
}

async fn ask(who: &Client, message: &str) -> Reply {
    who.get(&format!("/messages/{message}/earlier-texts")).await
}

async fn earlier(who: &Client, message: &str) -> Vec<Value> {
    ask(who, message).await.ok(200)["texts"].as_array().unwrap().clone()
}

async fn bodies(who: &Client, message: &str) -> Vec<String> {
    earlier(who, message).await.iter().map(|earlier| text(&earlier["body"])).collect()
}

async fn take_out(who: &Client, message: &str, earlier: &Value) -> Reply {
    who.delete(&format!("/messages/{message}/earlier-texts/{}", text(&earlier["id"]))).await
}

/// A message of this person that said the first of these, then the next, and now the last.
async fn changed(server: &TestServer, who: &Client, channel: &str, bodies: &[&str]) -> String {
    let message = text(&who.say(channel, bodies[0]).await["id"]);
    make_older(&server.db, &message, 61).await;
    for body in &bodies[1..] {
        edit(who, &message, body).await;
    }
    message
}

/// What the database holds, whatever the server says.
async fn stored(db: &PgPool) -> Vec<String> {
    let all = "SELECT coalesce(body, '-') FROM earlier_texts ORDER BY seq";
    sqlx::query_scalar(all).fetch_all(db).await.unwrap()
}

#[sqlx::test]
async fn everyone_who_can_read_a_message_sees_what_it_said(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let party = crate::emoji::add(&ann, &id, "party").await;
    let message = text(&ann.say(&channel, "at seven :party:").await["id"]);
    make_older(&server.db, &message, 61).await;
    let sent = show(&bob, &message).await;
    assert!(sent.get("has_earlier_texts").is_none(), "{sent}");
    assert!(earlier(&bob, &message).await.is_empty());

    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    let second = edit(&ann, &message, "at eight").await;
    assert_eq!(second["has_earlier_texts"], true);
    assert_eq!(live.next_of("event").await["message"]["has_earlier_texts"], true);
    edit(&ann, &message, "at nine").await;

    let found = earlier(&bob, &message).await;
    assert_eq!(found.len(), 2);
    let newest = json!({
        "id": found[0]["id"], "body": "at eight", "written_at": second["edited_at"],
        "removed": false,
    });
    assert_eq!(found[0], newest);
    let oldest = json!({
        "id": found[1]["id"], "body": "at seven :party:", "emoji": { "party": party },
        "written_at": sent["created_at"], "removed": false,
    });
    assert_eq!(found[1], oldest);
    let page = bob.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert_eq!(page["messages"][0]["has_earlier_texts"], true);
}

#[sqlx::test]
async fn a_change_in_the_first_minute_keeps_nothing(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let message = text(&ann.say(&channel, "helo").await["id"]);
    make_older(&server.db, &message, 50).await;
    let quick = edit(&ann, &message, "hello").await;
    assert!(quick["edited_at"].is_string() && quick.get("has_earlier_texts").is_none());
    assert!(stored(&server.db).await.is_empty());

    // What it said after that is an earlier text like any other.
    make_older(&server.db, &message, 11).await;
    edit(&ann, &message, "bye").await;
    let found = earlier(&ann, &message).await;
    assert_eq!(found.len(), 1);
    assert_eq!(
        (&found[0]["body"], &found[0]["written_at"]),
        (&json!("hello"), &quick["edited_at"])
    );
    // Nothing changed here.
    edit(&ann, &message, "bye").await;
    assert_eq!(stored(&server.db).await, ["hello"]);
}

#[sqlx::test]
async fn the_last_20_are_kept(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let other = changed(&server, &ann, &channel, &["other", "x"]).await;
    let message = changed(&server, &ann, &channel, &["0", "1"]).await;
    for number in 2..=22 {
        // Waits for the limit on how fast someone may write.
        while ann
            .patch(&format!("/messages/{message}"), json!({ "body": number.to_string() }))
            .await
            .status
            == 429
        {
            tokio::time::sleep(std::time::Duration::from_millis(200)).await;
        }
    }
    let expected: Vec<String> = (2..=21).rev().map(|number| number.to_string()).collect();
    assert_eq!(bodies(&ann, &message).await, expected);
    assert_eq!(stored(&server.db).await.len(), 21);
    assert_eq!(bodies(&ann, &other).await, ["other"]);
}

#[sqlx::test]
async fn whoever_cannot_see_the_message_learns_nothing(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let eve = server.admin("eve").await;
    let message = changed(&server, &bob, &channel, &["secret", "fine"]).await;
    let plain = text(&bob.say(&channel, "never changed").await["id"]);
    let text_of = earlier(&cat, &message).await.remove(0);
    let own = format!("/channels/{channel}/overrides/members/{}", bob.id);
    ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
    cat.delete(&format!("/servers/{id}/members/{}", cat.id)).await.ok(204);

    // The author lost the channel, Cat left, and Eve never was there.
    for who in [&bob, &cat, &eve] {
        let nowhere = ask(who, &Uuid::new_v4().to_string()).await;
        for asked in [&message, &plain] {
            let answer = ask(who, asked).await;
            assert_eq!((answer.status, &answer.body), (404, &nowhere.body));
        }
        take_out(who, &message, &text_of).await.ok(404);
    }
    assert_eq!(ask(&server.anyone(), &message).await.status, 401);
    assert_eq!(stored(&server.db).await, ["secret"]);
    ann.put(&own, json!({})).await.ok(204);
    assert_eq!(bodies(&bob, &message).await, ["secret"]);
}

#[sqlx::test]
async fn the_author_and_moderators_can_take_one_out(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    crate::emoji::add(&ann, &id, "party").await;
    let message = changed(&server, &bob, &channel, &["password :party:", "b", "c", "now"]).await;
    let other = changed(&server, &bob, &channel, &["elsewhere", "x"]).await;
    let found = earlier(&bob, &message).await;
    take_out(&cat, &message, &found[0]).await.ok(403);
    // Only as a part of its own message.
    take_out(&bob, &other, &found[0]).await.ok(404);
    assert_eq!(stored(&server.db).await, ["password :party:", "b", "c", "elsewhere"]);

    // Writing isn't needed, as for deleting a message.
    let own = format!("/channels/{channel}/overrides/members/{}", bob.id);
    ann.put(&own, json!({ "deny": ["send_messages"] })).await.ok(204);
    let mut live = cat.live(json!({})).await;
    live.next_of("ready").await;
    take_out(&bob, &message, &found[2]).await.ok(204);
    let event = live.next_of("event").await;
    assert_eq!(
        (&event["kind"], &event["message"]["id"]),
        (&json!("message_updated"), &json!(message))
    );
    assert_eq!(event["message"]["has_earlier_texts"], true);
    let log = format!("/servers/{id}/log?action=earlier_text_removed");
    assert_eq!(ann.get(&log).await.ok(200)["entries"], json!([]));
    take_out(&ann, &message, &found[1]).await.ok(204);
    assert_eq!(live.next_of("event").await["kind"], "message_updated");
    // Again changes nothing, so nobody hears of it.
    take_out(&ann, &message, &found[1]).await.ok(204);
    ann.say(&channel, "end").await;
    assert_eq!(live.next_of("event").await["kind"], "message_created");

    let gone = |old: &Value| json!({ "id": old["id"], "body": "", "written_at": old["written_at"], "removed": true });
    let left = earlier(&cat, &message).await;
    assert_eq!(left, [found[0].clone(), gone(&found[1]), gone(&found[2])]);
    assert_eq!(stored(&server.db).await, ["-", "-", "c", "elsewhere"]);
    let emoji = "SELECT count(*) FROM earlier_texts WHERE emoji IS NOT NULL";
    assert_eq!(sqlx::query_scalar::<_, i64>(emoji).fetch_one(&server.db).await.unwrap(), 0);

    let log = ann.get(&log).await.ok(200);
    assert_eq!(log["entries"].as_array().unwrap().len(), 1);
    let entry = &log["entries"][0];
    assert_eq!((&entry["actor_id"], &entry["user_id"]), (&json!(ann.id), &json!(bob.id)));
    assert_eq!(entry["channel_id"], json!(channel));
    assert_eq!(entry["details"], json!({ "message_id": message }));
}

#[sqlx::test]
async fn deleting_the_message_or_the_channel_deletes_them(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let message = changed(&server, &ann, &channel, &["one", "x"]).await;
    let root = changed(&server, &ann, &channel, &["two", "x"]).await;
    let reply = json!({ "body": "in a thread", "thread_root_id": root });
    ann.post_message(&channel, reply).await.ok(201);
    assert_eq!(stored(&server.db).await, ["one", "two"]);

    let found = earlier(&ann, &root).await;
    // This one stays as an empty record, because of the reply.
    ann.delete(&format!("/messages/{root}")).await.ok(204);
    assert_eq!(stored(&server.db).await, ["one"]);
    let shown = show(&ann, &root).await;
    assert!(shown["deleted"] == true && shown.get("has_earlier_texts").is_none(), "{shown}");
    ask(&ann, &root).await.ok(404);
    take_out(&ann, &root, &found[0]).await.ok(404);

    let (_, elsewhere) = ann.create_server().await;
    changed(&server, &ann, &elsewhere, &["three", "x"]).await;
    ann.delete(&format!("/channels/{channel}")).await.ok(204);
    assert_eq!(stored(&server.db).await, ["three"]);
    ask(&ann, &message).await.ok(404);
}

#[sqlx::test]
async fn turning_it_off_deletes_all_of_the_server(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let (_, elsewhere) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = changed(&server, &bob, &channel, &["one", "two"]).await;
    changed(&server, &ann, &elsewhere, &["elsewhere", "x"]).await;
    let path = format!("/servers/{id}");
    assert_eq!(bob.get(&path).await.ok(200)["earlier_texts_kept"], true);
    bob.patch(&path, json!({ "earlier_texts_kept": false })).await.ok(403);
    // Another change leaves it alone.
    ann.patch(&path, json!({ "name": "Later" })).await.ok(204);
    assert_eq!(stored(&server.db).await, ["one", "elsewhere"]);

    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    ann.patch(&path, json!({ "earlier_texts_kept": false })).await.ok(204);
    assert_eq!(live.next_of("event").await["kind"], "server_updated");
    assert_eq!(stored(&server.db).await, ["elsewhere"]);
    assert_eq!(bob.get(&path).await.ok(200)["earlier_texts_kept"], false);
    let mut servers = bob.get("/servers").await.ok(200);
    assert_eq!(servers.as_array_mut().unwrap().remove(0)["earlier_texts_kept"], false);
    edit(&bob, &message, "three").await;
    assert!(earlier(&bob, &message).await.is_empty());
    assert!(show(&bob, &message).await.get("has_earlier_texts").is_none());
    assert_eq!(stored(&server.db).await, ["elsewhere"]);
    let log = ann.get(&format!("{path}/log?action=server_updated")).await.ok(200);
    let details = json!({ "earlier_texts_kept": { "from": true, "to": false } });
    assert_eq!(log["entries"][0]["details"], details);

    // From then on again.
    ann.patch(&path, json!({ "earlier_texts_kept": true })).await.ok(204);
    edit(&bob, &message, "four").await;
    assert_eq!(bodies(&bob, &message).await, ["three"]);
}

#[sqlx::test]
async fn they_are_nowhere_else(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = changed(&server, &bob, &channel, &["zebra", "horse"]).await;
    let search = json!({ "query": "zebra" });
    let found = ann.post(&format!("/servers/{id}/search"), search).await.ok(200);
    assert_eq!(found["messages"], json!([]));

    ann.put(&format!("/messages/{message}/pin"), Value::Null).await.ok(200);
    let reply = json!({ "body": "yes", "thread_root_id": message });
    bob.post_message(&channel, reply).await.ok(201);
    let report = json!({ "message_id": message, "reason": "spam" });
    let report = ann.post(&format!("/servers/{id}/reports"), report).await;
    let hidden = format!("/servers/{id}/reports/{}/hidden", text(&report.ok(201)["code"]));
    for path in [
        format!("/messages/{message}"),
        format!("/channels/{channel}/messages"),
        format!("/channels/{channel}/pins"),
        format!("/servers/{id}/threads"),
        format!("/servers/{id}/reports"),
        format!("/servers/{id}/log"),
    ] {
        let answer = ann.get(&path).await.ok(200).to_string();
        assert!(!answer.contains("zebra"), "{path}: {answer}");
    }
    let tables: Vec<String> = sqlx::query_scalar(
        "SELECT table_name::text FROM information_schema.tables
         WHERE table_schema = 'public' AND table_type = 'BASE TABLE'",
    )
    .fetch_all(&server.db)
    .await
    .unwrap();
    let holding = async || {
        let mut holding = Vec::new();
        for table in &tables {
            let query =
                format!("SELECT EXISTS (SELECT FROM \"{table}\" t WHERE t::text LIKE '%zebra%')");
            let query = sqlx::query_scalar::<_, bool>(sqlx::AssertSqlSafe(query));
            if query.fetch_one(&server.db).await.unwrap() {
                holding.push(table.as_str());
            }
        }
        holding
    };
    assert_eq!(holding().await, ["earlier_texts"]);

    // Hiding it because of the report deletes them, and showing it again brings none back.
    ann.put(&hidden, json!({})).await.ok(204);
    assert!(holding().await.is_empty());
    ann.delete(&hidden).await.ok(204);
    assert_eq!(show(&bob, &message).await["body"], "horse");
    assert!(earlier(&bob, &message).await.is_empty());
}

#[sqlx::test]
async fn the_title_of_a_stream_has_none(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let voice = ann.voice_channel(&id).await;
    let body = json!({ "title": "game", "nonce": Uuid::new_v4() });
    let stream = ann.post(&format!("/channels/{voice}/streams"), body).await.ok(201);
    let stream = text(&stream["id"]);
    make_older(&server.db, &stream, 61).await;
    edit(&ann, &stream, "another game").await;
    assert!(stored(&server.db).await.is_empty());
}
