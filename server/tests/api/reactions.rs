use crate::common::{Client, Reply, TestServer, text};
use serde_json::{Value, json};
use sqlx::{PgPool, raw_sql};

async fn react(who: &Client, message: &str, emoji: &str, reacted: bool) -> Reply {
    let body = json!({ "emoji": emoji, "reacted": reacted });
    who.put(&format!("/messages/{message}/reactions"), body).await
}

async fn reactions(who: &Client, message: &str) -> Value {
    who.get(&format!("/messages/{message}")).await.ok(200)["reactions"].clone()
}

#[sqlx::test]
async fn a_message_shows_how_many_reacted_and_who(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let sent = ann.say(&channel, "hello").await;
    assert_eq!(sent["reactions"], json!([]));
    let message = text(&sent["id"]);

    react(&ann, &message, "🎉", true).await.ok(200);
    react(&bob, &message, "👍", true).await.ok(200);
    let answer = react(&bob, &message, "🎉", true).await.ok(200);
    let person = |who: &Client, name: &str| json!({ "user_id": who.id, "name": name });
    let (a, b) = (person(&ann, "ann"), person(&bob, "bob"));
    // In the order they were first used, seen by bob.
    let expected = json!([
        { "emoji": "🎉", "count": 2, "mine": true, "people": [a, b] },
        { "emoji": "👍", "count": 1, "mine": true, "people": [b] },
    ]);
    assert_eq!(answer["reactions"], expected);
    let list = ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert_eq!(list["messages"][0]["reactions"][0]["mine"], true);
    assert_eq!(list["messages"][0]["reactions"][1]["mine"], false);

    react(&bob, &message, "👍", false).await.ok(200);
    react(&ann, &message, "🎉", false).await.ok(200);
    let left = json!([{ "emoji": "🎉", "count": 1, "mine": false, "people": [b] }]);
    assert_eq!(reactions(&ann, &message).await, left);
}

#[sqlx::test]
async fn a_popular_reaction_names_a_few_people_and_lists_the_rest_on_request(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let message = text(&ann.say(&channel, "hello").await["id"]);
    raw_sql(
        "INSERT INTO users (id, username, display_name, password_hash)
             SELECT gen_random_uuid(), 'u' || n, 'u' || n, '' FROM generate_series(1, 30) n;
         INSERT INTO reactions (message_id, user_id, emoji)
             SELECT m.id, u.id, '🎉' FROM messages m, users u WHERE u.username <> 'ann';",
    )
    .execute(&server.db)
    .await
    .unwrap();
    react(&ann, &message, "🎉", true).await.ok(200);

    let shown = reactions(&ann, &message).await;
    assert_eq!((&shown[0]["count"], &shown[0]["mine"]), (&json!(31), &json!(true)));
    assert_eq!(shown[0]["people"].as_array().unwrap().len(), 10);
    let all = ann.get(&format!("/messages/{message}/reactions")).await.ok(200);
    assert_eq!(all[0]["people"].as_array().unwrap().len(), 31);
    assert_eq!(all[0]["people"][30]["name"], "ann");
}

#[sqlx::test]
async fn reactions_arrive_live_and_after_reconnecting(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let sent = ann.say(&channel, "hello").await;
    let message = text(&sent["id"]);
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;

    react(&ann, &message, "🎉", true).await.ok(200);
    // Doing it again changes nothing, so nobody hears of it.
    react(&ann, &message, "🎉", true).await.ok(200);
    react(&bob, &message, "👍", false).await.ok(200);
    let event = live.next_of("message_updated").await;
    assert_eq!(event["message"]["reactions"][0]["emoji"], "🎉");
    assert_eq!(event["message"]["reactions"][0]["mine"], false);
    assert_eq!(event["message"]["edited_at"], Value::Null);
    react(&bob, &message, "🎉", true).await.ok(200);
    let event = live.next_of("message_updated").await;
    assert_eq!(event["message"]["reactions"][0]["count"], 2);
    assert_eq!(event["message"]["reactions"][0]["mine"], true);
    drop(live);

    react(&ann, &message, "🎉", false).await.ok(200);
    let mut live = bob.live(json!({ (id.as_str()): event["seq"] })).await;
    live.next_of("ready").await;
    let event = live.next_of("message_updated").await;
    assert_eq!(event["message"]["reactions"][0]["count"], 1);
}

/// They share one read of the message, which must not make them share whose reaction it is.
#[sqlx::test]
async fn people_connected_at_once_each_see_which_reactions_are_theirs(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = text(&ann.say(&channel, "hello").await["id"]);
    let (mut anns, mut bobs) = (ann.live(json!({})).await, bob.live(json!({})).await);
    anns.next_of("ready").await;
    bobs.next_of("ready").await;

    let mine = |event: Value| {
        let reactions = event["message"]["reactions"].as_array().unwrap().clone();
        reactions.iter().map(|r| r["mine"].as_bool().unwrap()).collect::<Vec<_>>()
    };
    react(&ann, &message, "🎉", true).await.ok(200);
    assert_eq!(mine(anns.next_of("message_updated").await), [true]);
    assert_eq!(mine(bobs.next_of("message_updated").await), [false]);
    react(&bob, &message, "👍", true).await.ok(200);
    assert_eq!(mine(anns.next_of("message_updated").await), [true, false]);
    assert_eq!(mine(bobs.next_of("message_updated").await), [false, true]);
}

#[sqlx::test]
async fn only_an_emoji_can_be_a_reaction(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let message = text(&ann.say(&channel, "hello").await["id"]);
    for wrong in ["", " ", "a", "1", "ok", "🎉🎉", "🎉 ", "<b>", "\u{202e}", "tada"] {
        react(&ann, &message, wrong, true).await.ok(400);
    }
    // With and without the mark that asks for a colour picture, it is the same heart.
    react(&ann, &message, "\u{2764}", true).await.ok(200);
    react(&ann, &message, "\u{2764}\u{fe0f}", true).await.ok(200);
    react(&ann, &message, "👍🏽", true).await.ok(200);
    react(&ann, &message, "👩‍👩‍👧‍👦", true).await.ok(200);
    let shown = reactions(&ann, &message).await;
    let emoji: Vec<_> = shown.as_array().unwrap().iter().map(|r| &r["emoji"]).collect();
    assert_eq!(emoji, ["\u{2764}\u{fe0f}", "👍🏽", "👩‍👩‍👧‍👦"]);
}

#[sqlx::test]
async fn a_message_holds_a_limited_number_of_kinds(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = text(&ann.say(&channel, "hello").await["id"]);
    let kinds: Vec<char> = ('🍇'..).take(20).collect();
    for kind in &kinds {
        react(&ann, &message, &kind.to_string(), true).await.ok(200);
    }
    react(&bob, &message, "🎉", true).await.ok(409);
    // Joining in with one that is there already is fine.
    react(&bob, &message, &kinds[0].to_string(), true).await.ok(200);
    let shown = reactions(&bob, &message).await;
    assert_eq!(shown.as_array().unwrap().len(), 20);
}

#[sqlx::test]
async fn reacting_too_fast_is_refused(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = text(&ann.say(&channel, "hello").await["id"]);
    let mut statuses = Vec::new();
    for n in 0..60 {
        statuses.push(react(&ann, &message, "🎉", n % 2 == 0).await.status);
    }
    assert_eq!(statuses[..20], [200; 20]);
    assert!(statuses.contains(&429));
    react(&bob, &message, "🎉", true).await.ok(200);
}

#[sqlx::test]
async fn reacting_needs_the_permission_but_taking_back_does_not(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = text(&ann.say(&channel, "hello").await["id"]);
    react(&bob, &message, "🎉", true).await.ok(200);

    let own = format!("/channels/{channel}/overrides/members/{}", bob.id);
    ann.put(&own, json!({ "deny": ["add_reactions"] })).await.ok(204);
    react(&bob, &message, "👍", true).await.ok(403);
    react(&bob, &message, "🎉", false).await.ok(200);
    assert_eq!(reactions(&ann, &message).await, json!([]));

    // Someone who cannot see the channel learns nothing, not even that it exists.
    ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
    react(&bob, &message, "👍", true).await.ok(404);
    react(&bob, &message, "🎉", false).await.ok(404);
    bob.get(&format!("/messages/{message}/reactions")).await.ok(404);
}

#[sqlx::test]
async fn only_moderators_remove_someone_elses_reaction(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.join(&ann, &id, "eve").await;
    let message = text(&ann.say(&channel, "hello").await["id"]);
    react(&eve, &message, "🎉", true).await.ok(200);
    react(&bob, &message, "🎉", true).await.ok(200);

    let path = format!("/messages/{message}/reactions");
    let remove = json!({ "emoji": "🎉", "reacted": false, "user_id": eve.id });
    bob.put(&path, remove.clone()).await.ok(403);
    ann.give_role(&id, &bob, json!(["manage_messages"])).await;
    // Nobody can react in someone else's name.
    let add = json!({ "emoji": "👍", "reacted": true, "user_id": eve.id });
    bob.put(&path, add).await.ok(400);
    bob.put(&path, remove.clone()).await.ok(200);
    // The log says so once. Taking back their own is nobody's business.
    bob.put(&path, remove).await.ok(200);
    react(&ann, &message, "👍", true).await.ok(200);
    react(&ann, &message, "👍", false).await.ok(200);
    let log = ann.get(&format!("/servers/{id}/log?action=reaction_removed")).await.ok(200);
    let entries = log["entries"].as_array().unwrap();
    assert_eq!(entries.len(), 1);
    assert_eq!((&entries[0]["actor_id"], &entries[0]["user_id"]), (&json!(bob.id), &json!(eve.id)));
    assert_eq!(entries[0]["channel_id"], json!(channel));
    let shown = reactions(&bob, &message).await;
    assert_eq!((&shown[0]["count"], &shown[0]["mine"]), (&json!(1), &json!(true)));
}

#[sqlx::test]
async fn deleting_a_message_erases_its_reactions(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let message = text(&ann.say(&channel, "hello").await["id"]);
    react(&ann, &message, "🎉", true).await.ok(200);
    ann.delete(&format!("/messages/{message}")).await.ok(204);
    react(&ann, &message, "👍", true).await.ok(404);
    let left: i64 =
        sqlx::query_scalar("SELECT count(*) FROM reactions").fetch_one(&server.db).await.unwrap();
    assert_eq!(left, 0);
}

/// Whoever could send messages before can also react, and whoever was kept from it cannot.
#[sqlx::test(migrations = false)]
async fn the_update_lets_people_react_where_they_can_write(db: PgPool) {
    crate::common::empty(&db).await;
    let update = null9_server::MIGRATOR.iter().find(|m| m.description == "reactions").unwrap();
    for migration in null9_server::MIGRATOR.iter().filter(|m| m.version < update.version) {
        raw_sql(migration.sql.clone()).execute(&db).await.unwrap();
    }
    // 256 is send_messages, 128 view_channel, 1024 connect.
    raw_sql(
        "INSERT INTO users (id, username, display_name, password_hash)
             VALUES (gen_random_uuid(), 'ann', 'ann', '');
         INSERT INTO servers (id, name, owner_id) SELECT gen_random_uuid(), 's', id FROM users;
         INSERT INTO roles (id, server_id, name, position, permissions)
             SELECT gen_random_uuid(), s.id, r.name, r.position, r.permissions
             FROM servers s, (VALUES ('writes', 0, 384), ('reads', 1, 128))
                 r (name, position, permissions);
         INSERT INTO channels (id, server_id, name, topic, position, kind)
             SELECT gen_random_uuid(), s.id, 'c', '', 0, 'text' FROM servers s;
         INSERT INTO overrides (server_id, channel_id, role_id, allow, deny)
             SELECT r.server_id, c.id, r.id, o.allow, o.deny
             FROM channels c, roles r
             JOIN (VALUES ('writes', 1024, 256), ('reads', 256, 1024)) o (name, allow, deny)
                 ON o.name = r.name;",
    )
    .execute(&db)
    .await
    .unwrap();
    raw_sql(update.sql.clone()).execute(&db).await.unwrap();

    const REACT: i64 = 1 << 18;
    let now: Vec<(String, i64, i64, i64)> = sqlx::query_as(
        "SELECT r.name, r.permissions, o.allow, o.deny
         FROM roles r JOIN overrides o ON o.role_id = r.id ORDER BY r.name",
    )
    .fetch_all(&db)
    .await
    .unwrap();
    let expected = [
        ("reads".into(), 128, 256 | REACT, 1024),
        ("writes".into(), 384 | REACT, 1024, 256 | REACT),
    ];
    assert_eq!(now, expected);
}
