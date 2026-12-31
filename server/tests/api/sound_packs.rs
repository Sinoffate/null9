//! Sets of the app's own sounds that people share with a server.

use base64::{Engine, prelude::BASE64_STANDARD};
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, Reply, TestServer, text};

pub fn pack(name: &str) -> Value {
    json!({
        "null9_sounds": 1,
        "name": name,
        "sounds": { "mute": BASE64_STANDARD.encode([7; 200]) },
    })
}

pub async fn share(person: &Client, server: &str, file: impl Into<reqwest::Body>) -> Reply {
    let request = person.raw(Method::POST, &format!("/servers/{server}/sound-packs"));
    let response = request.body(file).send().await.unwrap();
    Reply { status: response.status().as_u16(), body: response.json().await.unwrap() }
}

fn names(packs: &Value) -> Vec<String> {
    packs.as_array().unwrap().iter().map(|pack| text(&pack["name"])).collect()
}

#[sqlx::test]
async fn members_share_sound_packs_with_everyone_on_the_server(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let all = format!("/servers/{id}/sound-packs");

    // Kept as it was sent, to the last space.
    let file = format!("{:#}\n", pack("Frogs"));
    let shared = share(&bob, &id, file.clone()).await.ok(201);
    assert_eq!(
        (&shared["name"], &shared["size"], &shared["shared_by"]),
        (&json!("Frogs"), &json!(file.len()), &json!(bob.id))
    );
    share(&ann, &id, pack("Bells").to_string()).await.ok(201);
    let listed = ann.get(&all).await.ok(200);
    assert_eq!(names(&listed), ["Bells", "Frogs"]);
    assert_eq!(listed[1], shared);

    let one = format!("{all}/{}", text(&shared["id"]));
    let response = ann.raw(Method::GET, &one).send().await.unwrap();
    for (name, value) in [
        ("content-type", "application/octet-stream"),
        ("x-content-type-options", "nosniff"),
        ("content-security-policy", "default-src 'none'; sandbox"),
        ("content-disposition", "attachment"),
    ] {
        assert_eq!(response.headers()[name], value);
    }
    assert_eq!(response.text().await.unwrap(), file);

    // For others there is nothing, not even through a server of their own.
    let (hers, _) = eve.create_server().await;
    eve.get(&all).await.ok(404);
    eve.get(&one).await.ok(404);
    eve.delete(&one).await.ok(404);
    share(&eve, &id, pack("Eve").to_string()).await.ok(404);
    let through = format!("/servers/{hers}/sound-packs/{}", text(&shared["id"]));
    eve.get(&through).await.ok(404);
    eve.delete(&through).await.ok(404);
}

#[sqlx::test]
async fn only_the_sharer_and_moderators_take_one_out(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let all = format!("/servers/{id}/sound-packs");
    let mut packs = Vec::new();
    for name in ["One", "Two"] {
        let shared = share(&bob, &id, pack(name).to_string()).await.ok(201);
        packs.push(format!("{all}/{}", text(&shared["id"])));
    }

    cat.delete(&packs[0]).await.ok(403);
    bob.delete(&packs[0]).await.ok(204);
    bob.delete(&packs[0]).await.ok(404);
    ann.give_role(&id, &cat, json!(["manage_messages"])).await;
    cat.delete(&packs[1]).await.ok(204);
    assert_eq!(names(&ann.get(&all).await.ok(200)).len(), 0);

    // The log says so only for someone else's, and does not repeat the name.
    let log = ann.get(&format!("/servers/{id}/log?action=sound_pack_removed")).await.ok(200);
    let entries = log["entries"].as_array().unwrap();
    assert_eq!(entries.len(), 1);
    assert_eq!(
        (&entries[0]["actor_id"], &entries[0]["user_id"], &entries[0]["details"]),
        (&json!(cat.id), &json!(bob.id), &json!({}))
    );
}

#[sqlx::test]
async fn someone_in_a_timeout_shares_nothing_and_can_take_back(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let shared = share(&bob, &id, pack("Before").to_string()).await.ok(201);
    let why = json!({ "minutes": 5, "reason": "" });
    ann.put(&format!("/servers/{id}/timeouts/{}", bob.id), why).await.ok(200);
    share(&bob, &id, pack("During").to_string()).await.ok(403);
    let all = format!("/servers/{id}/sound-packs");
    assert_eq!(names(&bob.get(&all).await.ok(200)), ["Before"]);
    bob.delete(&format!("{all}/{}", text(&shared["id"]))).await.ok(204);
}

#[sqlx::test]
async fn only_sound_packs_are_taken_and_not_too_many(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    // Refused before it is read, and without counting.
    for _ in 0..20 {
        share(&ann, &id, vec![b' '; 1_000_001]).await.ok(400);
    }
    let mut recording = pack("Quiet");
    recording["sounds"]["recording"] = json!("AAAA");
    for bad in [recording.to_string().into_bytes(), vec![0xff], vec![b' '; 1_000_000]] {
        share(&ann, &id, bad).await.ok(400);
    }
    for _ in 0..5 {
        share(&ann, &id, pack("Mine").to_string()).await.ok(201);
    }
    let full = share(&ann, &id, pack("Mine").to_string()).await.ok(409);
    assert!(full.to_string().contains("You share 5 sound packs"), "{full}");

    let bob = server.join(&ann, &id, "bob").await;
    share(&bob, &id, pack("His").to_string()).await.ok(201);
    sqlx::query(
        "INSERT INTO sound_packs (id, server_id, shared_by, name, file)
         SELECT gen_random_uuid(), $1::uuid, $2::uuid, 'x', '{}' FROM generate_series(1, 44)",
    )
    .bind(&id)
    .bind(&ann.id)
    .execute(&db)
    .await
    .unwrap();
    let full = share(&bob, &id, pack("His").to_string()).await.ok(409);
    assert!(full.to_string().contains("too many sound packs"), "{full}");
}
