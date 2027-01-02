//! What a person chose in the app, on all of their devices.

use serde_json::{Map, Value, json};
use sqlx::PgPool;

use crate::common::{Client, Live, TestServer};

async fn connect(person: &Client) -> Live {
    let mut live = person.live(json!({})).await;
    live.next_of("ready").await;
    live
}

async fn change(person: &Client, settings: Value, status: u16) {
    person.patch("/me/settings", json!({ "settings": settings })).await.ok(status);
}

async fn settings(person: &Client) -> Value {
    person.get("/me/settings").await.ok(200)["settings"].clone()
}

fn many(count: usize, name: &str, value: Value) -> Value {
    (0..count).map(|n| (format!("{name}{n}"), value.clone())).collect::<Map<_, _>>().into()
}

#[sqlx::test]
async fn all_devices_of_a_person_get_a_change_and_nobody_else(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let phone = server.sign_in("bob").await;
    assert_eq!(settings(&bob).await, json!({}));
    server.anyone().get("/me/settings").await.ok(401);
    server.anyone().patch("/me/settings", json!({ "settings": {} })).await.ok(401);

    let (mut anns, mut phones) = (connect(&ann).await, connect(&phone).await);
    let first = json!({
        "look": { "name": "Zoë’s night \u{0}" }, "a.b_c-D": 1.5, "on": true, "word": "x"
    });
    change(&bob, first.clone(), 204).await;
    assert_eq!(phones.next_of("settings_changed").await, json!({ "type": "settings_changed" }));
    assert_eq!(settings(&phone).await, first);

    // Only what is named changes. What is back to normal stays known as that.
    change(&phone, json!({ "on": false, "word": null }), 204).await;
    phones.next_of("settings_changed").await;
    let mut both = first;
    both["on"] = json!(false);
    both["word"] = Value::Null;
    assert_eq!(settings(&bob).await, both);

    // Saying the same again wakes nobody.
    change(&bob, json!({ "on": false }), 204).await;
    change(&bob, json!({}), 204).await;
    ann.say(&channel, "hello").await;
    assert_eq!(phones.next().await["kind"], "message_created");
    assert_eq!(anns.next().await["kind"], "message_created");
    assert_eq!(settings(&ann).await, json!({}));
}

#[sqlx::test]
async fn there_is_a_limit_to_what_is_kept(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    for name in ["", "a b", "é", "a/b", &"x".repeat(101)] {
        change(&ann, json!({ "fine": 1, name: 1 }), 400).await;
    }
    change(&ann, json!({ "x": "y".repeat(32 * 1024 - 1) }), 400).await;
    ann.patch("/me/settings", json!({ "settings": [] })).await.ok(400);
    assert_eq!(settings(&ann).await, json!({}));

    // The size of all of them together.
    // A message of 8,000 signs that take three bytes each.
    let large = json!("語".repeat(8000));
    // Put there directly, because changes are slowed down.
    sqlx::query(
        "INSERT INTO settings (user_id, name, value)
         SELECT id, 'large' || n, $1 FROM users, generate_series(1, 64) AS n",
    )
    .bind(large.to_string())
    .execute(&db)
    .await
    .unwrap();
    change(&ann, json!({ "one.more": large }), 204).await;
    change(&ann, json!({ "too.much": large }), 409).await;
    assert_eq!(settings(&ann).await.as_object().unwrap().len(), 65);

    // How many there are.
    let bob = {
        let (id, _) = ann.create_server().await;
        server.join(&ann, &id, "bob").await
    };
    change(&bob, many(1000, "n", json!(1)), 204).await;
    change(&bob, json!({ "one.more": 1 }), 409).await;
    change(&bob, json!({ "n0": 2 }), 204).await;
}

#[sqlx::test]
async fn only_the_last_that_went_back_to_normal_are_remembered(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    change(&ann, json!({ "kept": 1, "old": null }), 204).await;
    change(&ann, many(199, "n", Value::Null), 204).await;
    assert_eq!(settings(&ann).await["old"], Value::Null);
    assert_eq!(settings(&ann).await.as_object().unwrap().len(), 201);
    change(&ann, json!({ "new": null }), 204).await;
    let left = settings(&ann).await;
    let left = left.as_object().unwrap();
    assert_eq!(left.len(), 201);
    assert!(left.contains_key("kept") && left.contains_key("new") && !left.contains_key("old"));
}

#[sqlx::test]
async fn changes_are_slowed_down(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    for n in 0..30 {
        change(&ann, json!({ "n": n }), 204).await;
    }
    change(&ann, json!({ "n": 30 }), 429).await;
}
