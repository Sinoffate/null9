//! The page for people who have just joined, and the message of the day.

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, PASSWORD, TestServer, text};

async fn seen_by(person: &Client, server: &str) -> Value {
    person.get(&format!("/servers/{server}/welcome")).await.ok(200)
}

async fn set_page(person: &Client, server: &str, page: Value) -> u16 {
    person.put(&format!("/servers/{server}/welcome"), page).await.status
}

#[sqlx::test]
async fn everyone_sees_a_new_message_once_on_all_their_devices(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let laptop = server.sign_in("bob").await;
    let eve = server.admin("eve").await;
    let path = format!("/servers/{id}/daily-message");
    assert_eq!(seen_by(&bob, &id).await, json!({ "page": null, "is_due": false, "message": null }));

    let mut lives = [bob.live(json!({})).await, laptop.live(json!({})).await];
    for live in &mut lives {
        live.next_of("ready").await;
    }
    let first = json!({ "heading": " Game night ", "text": "Saturday.\nBring snacks. " });
    bob.put(&path, first.clone()).await.ok(403);
    ann.put(&path, first.clone()).await.ok(204);
    for live in &mut lives {
        assert_eq!(live.next().await["kind"], "welcome_changed");
    }
    let message = seen_by(&laptop, &id).await["message"].clone();
    assert_eq!(message["heading"], "Game night");
    assert_eq!(message["text"], "Saturday.\nBring snacks.");
    assert_eq!((&message["author_id"], &message["author_name"]), (&json!(ann.id), &json!("ann")));
    assert_eq!((&message["is_new"], &message["ends_at"]), (&json!(true), &Value::Null));
    assert_eq!(seen_by(&ann, &id).await["message"]["is_new"], false, "she wrote it");

    let seen = format!("{path}/seen");
    let this = json!({ "id": message["id"] });
    for _ in 0..2 {
        bob.put(&seen, this.clone()).await.ok(204);
    }
    let told = json!({ "type": "welcome_seen", "server_id": id });
    assert_eq!(lives[1].next().await, told);
    assert_eq!(seen_by(&laptop, &id).await["message"]["is_new"], false);

    // Another last day is no new message. Other words are.
    let mut later = first;
    later["ends_at"] = json!("2100-01-01T00:00:00Z");
    ann.put(&path, later).await.ok(204);
    assert_eq!(lives[1].next().await["kind"], "welcome_changed", "told once only");
    let message = seen_by(&bob, &id).await["message"].clone();
    assert_eq!((&message["id"], &message["is_new"]), (&this["id"], &json!(false)));
    assert_eq!(message["ends_at"], "2100-01-01T00:00:00Z");
    ann.put(&path, json!({ "heading": "Moved" })).await.ok(204);
    // The laptop still showed the old one.
    laptop.put(&seen, this.clone()).await.ok(204);
    let message = seen_by(&bob, &id).await["message"].clone();
    assert_eq!((&message["heading"], &message["is_new"]), (&json!("Moved"), &json!(true)));

    eve.get(&format!("/servers/{id}/welcome")).await.ok(404);
    eve.put(&seen, this).await.ok(404);
    bob.delete(&path).await.ok(403);
    ann.delete(&path).await.ok(204);
    ann.delete(&path).await.ok(404);
    assert_eq!(seen_by(&bob, &id).await["message"], Value::Null);
}

#[sqlx::test]
async fn a_message_ends_on_its_day(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let path = format!("/servers/{id}/daily-message");
    for wrong in [
        json!({ "heading": " " }),
        json!({ "heading": "a".repeat(101) }),
        json!({ "heading": "a", "text": "a".repeat(2001) }),
        json!({ "heading": "a", "text": "a\n".repeat(41) + "a" }),
        json!({ "heading": "a", "text": "a\u{202E}b" }),
        json!({ "heading": "a", "ends_at": "2020-01-01T00:00:00Z" }),
    ] {
        ann.put(&path, wrong).await.ok(400);
    }
    let words = json!({ "heading": "a" });
    ann.put(&path, words.clone()).await.ok(204);
    let old = seen_by(&ann, &id).await["message"]["id"].clone();
    sqlx::query("UPDATE daily_messages SET ends_at = now() - interval '1 second'")
        .execute(&server.db)
        .await
        .unwrap();
    assert_eq!(seen_by(&ann, &id).await["message"], Value::Null);
    // The same words later are a new message, also while the old one is still stored.
    ann.put(&path, words).await.ok(204);
    assert_ne!(seen_by(&ann, &id).await["message"]["id"], old);

    sqlx::query("UPDATE daily_messages SET ends_at = now() - interval '1 second'")
        .execute(&server.db)
        .await
        .unwrap();
    null9_server::events::clean_up_once(&server.db).await.unwrap();
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM daily_messages")
        .fetch_one(&server.db)
        .await
        .unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn only_people_who_join_get_the_page_and_only_once(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let old = server.join(&ann, &id, "old").await;
    let page = |is_on: bool| json!({ "is_on": is_on, "text": "Hi", "channel_ids": [channel], "questions": [] });

    assert_eq!(set_page(&old, &id, page(true)).await, 403);
    assert_eq!(set_page(&ann, &id, page(false)).await, 204);
    // One that is off is there only for those who may change it.
    assert_eq!(seen_by(&ann, &id).await["page"], page(false));
    let early = server.join(&ann, &id, "early").await;
    assert_eq!(seen_by(&early, &id).await["page"], Value::Null);

    assert_eq!(set_page(&ann, &id, page(true)).await, 204);
    for person in [&ann, &old, &early] {
        let seen = seen_by(person, &id).await;
        assert_eq!((&seen["page"], &seen["is_due"]), (&page(true), &json!(false)));
    }
    let new = server.join(&ann, &id, "new").await;
    assert_eq!(seen_by(&new, &id).await["is_due"], true);
    let phone = server.sign_in("new").await;
    let mut live = phone.live(json!({})).await;
    live.next_of("ready").await;
    let done = format!("/servers/{id}/welcome/done");
    new.put(&done, Value::Null).await.ok(204);
    new.put(&done, Value::Null).await.ok(204);
    assert_eq!(live.next().await, json!({ "type": "welcome_seen", "server_id": id }));
    let seen = seen_by(&phone, &id).await;
    assert_eq!((&seen["page"], &seen["is_due"]), (&page(true), &json!(false)), "still readable");

    // Nobody has to see a page that was turned off.
    let late = server.join(&ann, &id, "late").await;
    assert_eq!(set_page(&ann, &id, page(false)).await, 204);
    assert_eq!(
        seen_by(&late, &id).await,
        json!({ "page": null, "is_due": false, "message": null })
    );
}

#[sqlx::test]
async fn the_page_names_no_channel_that_is_hidden(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let voice = ann.voice_channel(&id).await;
    let made = json!({ "name": "secret", "kind": "text" });
    let secret = ann.post(&format!("/servers/{id}/channels"), made).await.ok(201);
    let secret = text(&secret["id"]);
    let everyone = ann.get(&format!("/servers/{id}")).await.ok(200);
    let everyone = text(&everyone["roles"][0]["id"]);
    let hide = json!({ "deny": ["view_channel"] });
    ann.put(&format!("/channels/{secret}/overrides/{everyone}"), hide).await.ok(204);
    let bob = server.join(&ann, &id, "bob").await;
    let only = json!({ "name": "R", "permissions": ["edit_welcome"], "knows_parts": true });
    let role = text(&ann.post(&format!("/servers/{id}/roles"), only).await.ok(201)["id"]);
    ann.put(&format!("/servers/{id}/members/{}/roles/{role}", bob.id), Value::Null).await.ok(204);

    let page =
        |ids: &[&str]| json!({ "is_on": true, "text": "Hi", "channel_ids": ids, "questions": [] });
    assert_eq!(set_page(&ann, &id, page(&[&secret, &open])).await, 204);
    assert_eq!(seen_by(&bob, &id).await["page"], page(&[&open]));
    for wrong in [
        page(&[&secret]),
        page(&[&open, &open]),
        page(&["00000000-0000-0000-0000-000000000000"]),
        page(&[open.as_str(); 11]),
        json!({ "is_on": true, "text": "a".repeat(1001), "channel_ids": [] }),
    ] {
        assert_eq!(set_page(&bob, &id, wrong).await, 400);
    }
    // Bob doesn't know of the secret one, so saving can't drop it.
    assert_eq!(set_page(&bob, &id, page(&[&voice, &open])).await, 204);
    assert_eq!(seen_by(&bob, &id).await["page"], page(&[&voice, &open]));
    assert_eq!(seen_by(&ann, &id).await["page"], page(&[&voice, &open, &secret]));
    ann.delete(&format!("/channels/{voice}")).await.ok(204);
    assert_eq!(seen_by(&bob, &id).await["page"], page(&[&open]));

    // The log says what changed, and never the words.
    let daily = json!({ "heading": "Quiet please" });
    bob.put(&format!("/servers/{id}/daily-message"), daily).await.ok(204);
    bob.delete(&format!("/servers/{id}/daily-message")).await.ok(204);
    let log = ann.get(&format!("/servers/{id}/log?actor_id={}", bob.id)).await.ok(200);
    let entries: Vec<_> = log["entries"].as_array().unwrap().iter().take(3).collect();
    let said: Vec<_> = entries.iter().map(|e| (&e["action"], &e["details"])).collect();
    let nothing = json!({});
    assert_eq!(
        said,
        [
            (&json!("daily_message_removed"), &nothing),
            (&json!("daily_message_set"), &nothing),
            (&json!("welcome_updated"), &json!({ "channels": true })),
        ]
    );
}

#[sqlx::test]
async fn a_message_goes_with_the_account_of_its_author(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    ann.give_role(&id, &bob, json!(["administrator"])).await;
    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;
    let path = format!("/servers/{id}/daily-message");
    bob.put(&path, json!({ "heading": "I am Bob" })).await.ok(204);
    bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    assert_eq!(seen_by(&ann, &id).await["message"], Value::Null);
    // So that her app forgets the message too.
    while live.next().await["type"] != "resync" {}
}

#[sqlx::test]
async fn only_moderators_change_them_while_the_server_is_read_only(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    for (person, permissions) in
        [(&bob, json!(["edit_welcome"])), (&cat, json!(["edit_welcome", "manage_messages"]))]
    {
        let role = json!({ "name": "R", "permissions": permissions, "knows_parts": true });
        let role = text(&ann.post(&format!("/servers/{id}/roles"), role).await.ok(201)["id"]);
        let path = format!("/servers/{id}/members/{}/roles/{role}", person.id);
        ann.put(&path, Value::Null).await.ok(204);
    }
    let lockdown = json!({ "minutes": 60, "read_only": true });
    ann.post(&format!("/servers/{id}/lockdown"), lockdown).await.ok(201);

    let daily = format!("/servers/{id}/daily-message");
    let changes = [
        (format!("/servers/{id}/welcome"), json!({ "is_on": true, "text": "", "channel_ids": [] })),
        (daily.clone(), json!({ "heading": "Back soon" })),
    ];
    for (path, body) in changes {
        let refused = bob.put(&path, body.clone()).await.ok(403);
        assert_eq!(refused["error"]["code"], "read_only");
        cat.put(&path, body).await.ok(204);
    }
    // Taking words away is fine.
    bob.delete(&daily).await.ok(204);
}

/// The new permission follows the one to change the server in all that a role says, so that
/// nobody gets around a "never" or hands on what a role keeps for its people.
#[sqlx::test(migrations = false)]
async fn the_update_keeps_what_roles_say_about_changing_the_server(db: PgPool) {
    crate::common::empty(&db).await;
    for migration in null9_server::MIGRATOR.iter().filter(|m| m.version < 121) {
        sqlx::raw_sql(migration.sql.clone()).execute(&db).await.unwrap();
    }
    const CHANGES: i64 = 1 << 1;
    const NEW: i64 = 1 << 55;
    const OTHER: i64 = 1 << 9;
    // What a role allows, never allows and keeps.
    let before = [
        (OTHER, 0, OTHER),
        (CHANGES | OTHER, 0, 0),
        (CHANGES | OTHER, 0, CHANGES),
        (OTHER, CHANGES, 0),
    ];
    sqlx::query(
        "WITH someone AS (
             INSERT INTO users (id, username, display_name, password_hash)
             VALUES (gen_random_uuid(), 'ann', 'Ann', '') RETURNING id)
         INSERT INTO servers (id, name, owner_id) SELECT gen_random_uuid(), 'x', id FROM someone",
    )
    .execute(&db)
    .await
    .unwrap();
    for (position, (allowed, never, kept)) in (0..).zip(before) {
        sqlx::query(
            "INSERT INTO roles (id, server_id, name, position, permissions, never, own_only)
             SELECT gen_random_uuid(), id, 'r', $1, $2, $3, $4 FROM servers",
        )
        .bind::<i32>(position)
        .bind(allowed)
        .bind(never)
        .bind(kept)
        .execute(&db)
        .await
        .unwrap();
    }
    for migration in null9_server::MIGRATOR.iter().filter(|m| m.version == 121) {
        sqlx::raw_sql(migration.sql.clone()).execute(&db).await.unwrap();
    }
    let after: Vec<(i64, i64, i64)> =
        sqlx::query_as("SELECT permissions, never, own_only FROM roles ORDER BY position")
            .fetch_all(&db)
            .await
            .unwrap();
    assert_eq!(
        after,
        [
            (OTHER, 0, OTHER),
            (CHANGES | OTHER | NEW, 0, 0),
            (CHANGES | OTHER | NEW, 0, CHANGES | NEW),
            (OTHER, CHANGES | NEW, 0),
        ]
    );
}
