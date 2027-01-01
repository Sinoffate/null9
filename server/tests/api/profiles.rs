//! Names, pictures and what people say about themselves.

use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, TestServer, text};

/// The outline of a still picture as the app makes it. The server does not look at what it
/// shows.
pub fn picture() -> Vec<u8> {
    let mut file = b"\x89PNG\r\n\x1a\n".to_vec();
    let header = [0, 0, 1, 0, 0, 0, 1, 0, 8, 6, 0, 0, 0];
    for (kind, data) in [(b"IHDR", &header[..]), (b"IDAT", b"dots"), (b"IEND", b"")] {
        file.extend((data.len() as u32).to_be_bytes());
        file.extend(kind);
        file.extend(data);
        file.extend([0; 4]);
    }
    file
}

async fn load(person: &Client, id: &str) -> (u16, Vec<u8>) {
    let response = person.raw(Method::GET, &format!("/pictures/{id}")).send().await.unwrap();
    (response.status().as_u16(), response.bytes().await.unwrap().to_vec())
}

#[sqlx::test]
async fn people_who_share_a_server_see_each_others_profile(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;

    let me = bob.patch("/me", json!({ "about": " I fix bikes. \r\nAsk me! " })).await.ok(200);
    assert_eq!(
        (&me["about"], &me["display_name"]),
        (&json!("I fix bikes.\nAsk me!"), &json!("bob"))
    );
    let me = bob.set_picture(picture()).await.ok(200);
    let shown = text(&me["picture"]);
    assert_eq!(bob.get("/me").await.ok(200), me);
    assert_eq!(server.sign_in("bob").await.get("/me").await.ok(200), me);

    let profile = format!("/users/{}", bob.id);
    let wanted = json!({
        "id": bob.id, "username": "bob", "display_name": "bob",
        "about": "I fix bikes.\nAsk me!", "picture": shown, "status": null,
        "name_effect": null, "frame": null, "banner": null,
    });
    for person in [&ann, &bob] {
        assert_eq!(person.get(&profile).await.ok(200), wanted);
        assert_eq!(load(person, &shown).await, (200, picture()));
    }
    let members = ann.get(&format!("/servers/{id}/members")).await.ok(200);
    let pictures: Vec<&Value> = members.as_array().unwrap().iter().map(|m| &m["picture"]).collect();
    assert_eq!(pictures, [&Value::Null, &json!(shown)]);

    // The same answer as for someone who does not exist.
    let nobody = eve.get(&format!("/users/{}", uuid::Uuid::new_v4())).await.ok(404);
    assert_eq!(eve.get(&profile).await.ok(404), nobody);
    assert_eq!(load(&eve, &shown).await.0, 404);
    // Nor after they part.
    bob.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    ann.get(&profile).await.ok(404);
    assert_eq!(load(&ann, &shown).await.0, 404);
    assert_eq!(load(&bob, &shown).await.0, 200);
}

#[sqlx::test]
async fn others_hear_of_every_change_at_once(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let seq = ann.get(&format!("/servers/{id}")).await.ok(200)["seq"].clone();
    let mut live = ann.live(json!({ &id: seq })).await;
    live.next_of("ready").await;

    let first = text(&bob.set_picture(picture()).await.ok(200)["picture"]);
    assert_eq!(live.next_of("member_updated").await["user_id"], bob.id);
    let second = text(&bob.set_picture(picture()).await.ok(200)["picture"]);
    live.next_of("member_updated").await;
    assert_ne!(first, second);
    assert_eq!(load(&ann, &first).await.0, 404);
    assert_eq!(bob.delete("/me/picture").await.ok(200)["picture"], Value::Null);
    live.next_of("member_updated").await;
    assert_eq!(load(&ann, &second).await.0, 404);
    // Nothing changed, so nobody hears of it.
    bob.delete("/me/picture").await.ok(200);
    bob.patch("/me", json!({ "display_name": "bob" })).await.ok(200);
    bob.patch("/me", json!({})).await.ok(200);
    bob.patch("/me", json!({ "about": "Hi" })).await.ok(200);
    let last = live.next_of("member_updated").await;
    let now = ann.get(&format!("/servers/{id}")).await.ok(200)["seq"].as_i64();
    assert_eq!(now, seq.as_i64().map(|seq| seq + 4), "{last}");
}

#[sqlx::test]
async fn only_the_apps_own_kind_of_picture_is_taken(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let mut with_more = picture();
    with_more.extend(b"<script>");
    for bad in [vec![], b"GIF89a".to_vec(), with_more] {
        ann.set_picture(bad).await.ok(400);
    }
    // Refused before it is read.
    for _ in 0..20 {
        ann.set_picture(vec![0; 1_000_001]).await.ok(400);
    }
    let shown = text(&ann.set_picture(picture()).await.ok(200)["picture"]);

    let response = ann.raw(Method::GET, &format!("/pictures/{shown}")).send().await.unwrap();
    for (name, value) in [
        ("content-type", "application/octet-stream"),
        ("x-content-type-options", "nosniff"),
        ("content-security-policy", "default-src 'none'; sandbox"),
        ("content-disposition", "attachment"),
    ] {
        assert_eq!(response.headers()[name], value);
    }
    ann.patch("/me", json!({ "about": "a".repeat(301) })).await.ok(400);
}

#[sqlx::test]
async fn new_pictures_are_slowed_down(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    for _ in 0..10 {
        ann.set_picture(picture()).await.ok(200);
    }
    ann.set_picture(picture()).await.ok(429);
    // Taking one away always works.
    ann.delete("/me/picture").await.ok(200);
}
