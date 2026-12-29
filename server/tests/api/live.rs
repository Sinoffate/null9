use crate::{
    common::{TestServer, text},
    presence::{Media, device},
};
use serde_json::json;
use sqlx::PgPool;

#[sqlx::test]
async fn messages_arrive_as_they_happen(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;

    let sent = ann.say(&channel, "hello").await;
    let event = live.next_of("message_created").await;
    assert_eq!((&event["seq"], &event["message"]["body"]), (&sent["seq"], &json!("hello")));
    let path = format!("/messages/{}", text(&sent["id"]));
    ann.patch(&path, json!({ "body": "hello again" })).await.ok(200);
    assert_eq!(live.next_of("message_updated").await["message"]["body"], "hello again");
    ann.delete(&path).await.ok(204);
    assert_eq!(live.next_of("message_updated").await["message"]["deleted"], true);
}

#[sqlx::test]
async fn an_app_catches_up_on_everything_it_missed_in_order(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let seq = ann.get(&format!("/servers/{id}")).await.ok(200)["seq"].as_i64().unwrap();
    // More than one batch, sent by several connections at once.
    let sending = (0..5).map(|_| {
        let (db, id, channel) = (server.db.clone(), id.clone(), channel.clone());
        let author = ann.id.clone();
        tokio::spawn(async move {
            for _ in 0..50 {
                sqlx::query(
                    "WITH s AS (UPDATE servers SET last_event = last_event + 1
                                WHERE id = $1::uuid RETURNING last_event AS seq),
                          m AS (INSERT INTO messages (id, channel_id, seq, author_id, body, nonce)
                                SELECT gen_random_uuid(), $2::uuid, seq, $3::uuid, 'x',
                                    gen_random_uuid() FROM s RETURNING id, seq)
                     INSERT INTO events (server_id, seq, kind, channel_id, subject_id)
                     SELECT $1::uuid, seq, 'message_created', $2::uuid, id FROM m",
                )
                .bind(&id)
                .bind(&channel)
                .bind(&author)
                .execute(&db)
                .await
                .unwrap();
            }
        })
    });
    for task in sending.collect::<Vec<_>>() {
        task.await.unwrap();
    }
    let mut live = ann.live(json!({ (id.as_str()): seq })).await;
    live.next_of("ready").await;
    for expected in seq + 1..=seq + 250 {
        assert_eq!(live.next_of("message_created").await["seq"], expected);
    }
}

#[sqlx::test]
async fn an_app_that_missed_too_much_is_told_to_reload(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let newest = ann.say(&channel, "old").await["seq"].clone();
    sqlx::query("UPDATE events SET created_at = now() - interval '8 days'")
        .execute(&server.db)
        .await
        .unwrap();
    null9_server::events::clean_up_once(&server.db).await.unwrap();

    for lost in [json!(0), json!(999_999)] {
        let mut live = ann.live(json!({ (id.as_str()): lost })).await;
        live.next_of("ready").await;
        assert_eq!(live.next_of("resync").await["seq"], newest);
    }
    let mut live = ann.live(json!({ (id.as_str()): newest })).await;
    live.next_of("ready").await;
    ann.say(&channel, "new").await;
    live.next_of("message_created").await;
}

#[sqlx::test]
async fn hidden_channels_stay_silent(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let roles = ann.get(&format!("/servers/{id}")).await.ok(200)["roles"].clone();
    let deny = json!([{ "role_id": roles[0]["id"], "deny": ["view_channel"] }]);
    let body = json!({ "name": "staff", "kind": "text", "overrides": deny });
    let hidden = text(&ann.post(&format!("/servers/{id}/channels"), body).await.ok(201)["id"]);

    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    ann.say(&hidden, "secret").await;
    ann.say(&open, "public").await;
    assert_eq!(live.next_of("message_created").await["message"]["body"], "public");
}

#[sqlx::test]
async fn joining_and_being_removed_show_up_live(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (first, _) = ann.create_server().await;
    let (second, channel) = ann.create_server().await;
    let bob = server.join(&ann, &first, "bob").await;
    let mut live = bob.live(json!({ (second.as_str()): 1 })).await;
    live.next_of("ready").await;
    assert_eq!(live.next_of("removed").await["server_id"], second);

    let code = ann.invite(&second).await;
    bob.post("/invites/accept", json!({ "code": code })).await.ok(200);
    assert_eq!(live.next_of("joined").await["server_id"], second);
    ann.delete(&format!("/servers/{second}/members/{}", bob.id)).await.ok(204);
    assert_eq!(live.next_of("removed").await["server_id"], second);
    ann.say(&channel, "bob is gone").await;
    ann.delete(&format!("/servers/{first}")).await.ok(204);
    assert_eq!(live.next_of("removed").await["server_id"], first);
}

#[sqlx::test]
async fn ending_a_session_closes_its_connection(db: PgPool) {
    let server = TestServer::start(db).await;
    let laptop = server.admin("ann").await;
    let phone = server.sign_in("ann").await;
    let mut live = phone.live(json!({})).await;
    live.next_of("ready").await;
    let sessions = laptop.get("/me/sessions").await.ok(200);
    let other = sessions.as_array().unwrap().iter().find(|s| s["current"] == false).unwrap();
    laptop.delete(&format!("/me/sessions/{}", text(&other["id"]))).await.ok(204);
    assert_eq!(live.next().await, 4001);
}

#[sqlx::test]
async fn a_restart_closes_connections_politely(db: PgPool) {
    let mut server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;
    server.stop().await;
    assert_eq!(live.next().await, 1012);
}

#[sqlx::test]
async fn nonsense_and_too_many_connections_are_refused(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let mut live = ann.live(json!("nonsense")).await;
    assert_eq!(live.next().await, 4000);
    drop(live);
    let mut open = Vec::new();
    for _ in 0..19 {
        let mut live = ann.live(json!({})).await;
        live.next_of("ready").await;
        open.push(live);
    }
    ann.get("/live").await.ok(400);
}

/// 192 KiB, which is far more than arrives at once.
#[sqlx::test]
async fn a_message_can_be_as_long_as_the_limit_and_no_longer(db: PgPool) {
    let server = TestServer::start(db).await;
    let mut live = server.admin("ann").await.live(json!({})).await;
    live.next_of("ready").await;
    let message = |bytes: usize| {
        let mut message = json!({ "type": "watch_ask", "group_id": uuid::Uuid::nil(), "x": "" });
        message["x"] = json!("x".repeat(bytes - message.to_string().len()));
        assert_eq!(message.to_string().len(), bytes);
        message
    };
    let limit = 192 * 1024;
    live.say(message(limit)).await;
    live.next_of("watch_refused").await;
    live.say(message(limit + 1)).await;
    live.is_dropped().await;
}

#[sqlx::test]
async fn reading_on_one_device_shows_on_the_others_and_to_nobody_else(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let laptop = server.join(&ann, &id, "bob").await;
    let mut phone = server.sign_in("bob").await.live(json!({})).await;
    let mut other = ann.live(json!({})).await;
    phone.next_of("ready").await;
    other.next_of("ready").await;

    let root = ann.say(&channel, "question").await;
    let root_id = text(&root["id"]);
    phone.next_of("message_created").await;
    other.next_of("message_created").await;
    laptop.put(&format!("/channels/{channel}/read"), json!({ "seq": root["seq"] })).await.ok(204);
    let read = phone.next_of("channel_read").await;
    assert_eq!((&read["channel_id"], &read["seq"]), (&json!(channel), &root["seq"]));

    let follow = format!("/messages/{root_id}/follow");
    laptop.put(&follow, json!({ "following": true })).await.ok(204);
    assert_eq!(phone.next_of("thread_followed").await["following"], true);
    let reply = json!({ "body": "answer", "thread_root_id": root_id });
    let reply = ann.post_message(&channel, reply).await.ok(201);
    phone.next_of("message_created").await;
    let read = json!({ "seq": reply["seq"] });
    laptop.put(&format!("/messages/{root_id}/read"), read).await.ok(204);
    assert_eq!(phone.next_of("thread_read").await["root_id"], root_id);

    // Ann hears about her own thread and the reply, but nothing of what Bob read.
    let mut heard = [other.next().await, other.next().await].map(|m| text(&m["type"]));
    heard.sort();
    assert_eq!(heard, ["event", "thread_followed"]);
    ann.say(&channel, "last").await;
    assert_eq!(other.next_of("message_created").await["message"]["body"], "last");
}

#[sqlx::test]
async fn a_reply_tells_nobody_who_cannot_see_the_channel(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let bobs = text(&bob.say(&channel, "from bob").await["id"]);
    let cats = text(&cat.say(&channel, "from cat").await["id"]);
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let everyone = text(&details["roles"][0]["id"]);
    let limit = format!("/channels/{channel}/overrides/{everyone}");
    ann.put(&limit, json!({ "deny": ["view_channel"] })).await.ok(204);
    ann.delete(&format!("/servers/{id}/members/{}", cat.id)).await.ok(204);
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    let mut cats_live = cat.live(json!({})).await;
    cats_live.next_of("ready").await;

    // Bob and Cat each wrote the first message of a thread, and Bob is mentioned too.
    for root in [&bobs, &cats] {
        let body = format!("<@{}> <@{}>", bob.id, cat.id);
        ann.post_message(&channel, json!({ "body": body, "thread_root_id": root })).await.ok(201);
    }
    let follows: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM thread_follows f JOIN users u ON u.id = f.user_id
         WHERE u.username <> 'ann'",
    )
    .fetch_one(&server.db)
    .await
    .unwrap();
    assert_eq!(follows, 0);
    // The next thing they hear is something they are allowed to know.
    ann.put(&limit, json!({})).await.ok(204);
    // On a slow machine the messages may only be looked at now, when Bob may see them again.
    let mut heard = live.next().await;
    while heard["kind"] == "message_created" {
        heard = live.next().await;
    }
    assert_eq!(heard["kind"], "access_changed", "{heard}");
    let next = ann.create_server().await.0;
    let code = ann.invite(&next).await;
    cat.post("/invites/accept", json!({ "code": code })).await;
    cats_live.next_of("joined").await;
}

#[sqlx::test]
async fn a_new_display_name_reaches_people_who_share_a_server(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let seq = ann.get(&format!("/servers/{id}")).await.ok(200)["seq"].clone();
    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;
    let rename = async |name: &str| {
        let account = bob.patch("/me", json!({ "display_name": name })).await.ok(200);
        assert_eq!(account["display_name"], name);
    };
    rename("Bobby").await;
    assert_eq!(live.next_of("member_updated").await["user_id"], bob.id);
    // The same name again is not news.
    rename("Bobby").await;
    rename("Rob").await;
    live.next_of("member_updated").await;
    // An app that was away hears of both changes, and no more.
    let mut away = ann.live(json!({ (id.as_str()): seq })).await;
    away.next_of("ready").await;
    away.next_of("member_updated").await;
    let last = away.next_of("member_updated").await["seq"].clone();
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200)["seq"], last);
}

#[sqlx::test]
async fn a_connection_that_missed_something_reloads(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;
    // Far more at once than a connection can fall behind.
    sqlx::query(
        "SELECT pg_notify('null9', 'user:' || gen_random_uuid()) FROM generate_series(1, 20000)",
    )
    .execute(&server.db)
    .await
    .unwrap();
    assert_eq!(live.next_of("resync").await["server_id"], id);
}

/// An app's permissions are looked up again as soon as there is an event that it has not
/// handled, and not before. The changes here are made behind the server's back, so nothing
/// wakes the app: all it has to go by is the number of the newest event.
#[sqlx::test]
async fn a_new_event_counts_even_before_the_app_has_handled_it(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db.clone(), &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let lounge = ann.voice_channel(&id).await;
    let den = json!({ "name": "den", "kind": "voice" });
    let den = text(&ann.post(&format!("/servers/{id}/channels"), den).await.ok(201)["id"]);
    let mut bobs = bob.live(json!({})).await;
    bobs.wait_for_presence(&id, &[&bob], json!({})).await;
    let person = |sharing| json!({ (ann.id.as_str()): { "sharing_screen": sharing, "muted": false, "being_removed": false, "priority": false, "recording": false } });
    let quiet = device(&ann, json!([])).await;
    let sharing = device(&ann, json!([{ "source": "SCREEN_SHARE" }])).await;

    server.allow_changes_without_event("overrides").await;
    let hide = "INSERT INTO overrides (server_id, channel_id, user_id, allow, deny)
                SELECT server_id, id, $2::uuid, 0, 128 FROM channels WHERE id = $1::uuid";
    sqlx::query(hide).bind(&den).bind(&bob.id).execute(&db).await.unwrap();
    media.set(json!({ (lounge.as_str()): [quiet], (den.as_str()): [quiet] }));
    let calls = json!({ (lounge.as_str()): person(false), (den.as_str()): person(false) });
    bobs.wait_for_presence(&id, &[&bob], calls).await;

    let event = "UPDATE servers SET last_event = last_event + 1 WHERE id = $1::uuid";
    sqlx::query(event).bind(&id).execute(&db).await.unwrap();
    media.set(json!({ (lounge.as_str()): [sharing], (den.as_str()): [sharing] }));
    let calls = json!({ (lounge.as_str()): person(true) });
    bobs.wait_for_presence(&id, &[&bob], calls).await;
}
