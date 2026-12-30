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
    let page = |is_on: bool| json!({ "is_on": is_on, "text": "Hi", "channel_ids": [channel] });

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

    let page = |ids: &[&str]| json!({ "is_on": true, "text": "Hi", "channel_ids": ids });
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
