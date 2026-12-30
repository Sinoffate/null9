use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, Live, TestServer, text};

async fn connect(person: &Client) -> Live {
    let mut live = person.live(json!({})).await;
    live.next_of("ready").await;
    live
}

fn path(server: &str, person: &Client) -> String {
    format!("/servers/{server}/members/{}/poke", person.id)
}

#[sqlx::test]
async fn a_poke_reaches_every_device_of_one_person(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    let laptop = server.sign_in("bob").await;
    let mut bobs = [connect(&bob).await, connect(&laptop).await];
    let mut others = [connect(&ann).await, connect(&cy).await];

    ann.post(&path(&id, &bob), json!({ "message": "  Raid time " })).await.ok(204);
    let expected = json!({
        "type": "poke", "server_id": id, "user_id": ann.id, "user_name": "ann", "username": "ann",
        "message": "Raid time"
    });
    for live in &mut bobs {
        assert_eq!(live.next_of("poke").await, expected);
    }
    cy.post(&path(&id, &bob), json!({})).await.ok(204);
    assert_eq!(bobs[0].next_of("poke").await["message"], "");

    // The others get the next message without having heard of it.
    ann.say(&channel, "hello").await;
    for live in &mut others {
        assert_eq!(live.next().await["kind"], "message_created");
    }
}

#[sqlx::test]
async fn only_someone_allowed_can_poke_and_only_people_of_the_server(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (elsewhere, _) = ann.create_server().await;
    let dee = server.join(&ann, &elsewhere, "dee").await;
    let _open = [connect(&ann).await, connect(&bob).await, connect(&dee).await];

    bob.post(&path(&id, &bob), json!({})).await.ok(400);
    bob.post(&path(&id, &ann), json!({ "message": "x".repeat(101) })).await.ok(400);
    bob.post(&path(&id, &ann), json!({ "message": "two\nlines" })).await.ok(400);
    bob.post(&path(&id, &dee), json!({})).await.ok(404);
    dee.post(&path(&id, &bob), json!({})).await.ok(404);

    let timeout = format!("/servers/{id}/timeouts/{}", bob.id);
    ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    bob.post(&path(&id, &ann), json!({})).await.ok(403);
    ann.delete(&timeout).await.ok(204);
    bob.post(&path(&id, &ann), json!({})).await.ok(204);

    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let everyone = &details["roles"][0];
    let kept: Vec<&Value> = everyone["permissions"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|name| **name != json!("poke"))
        .collect();
    let role = format!("/servers/{id}/roles/{}", text(&everyone["id"]));
    ann.patch(&role, json!({ "permissions": kept })).await.ok(200);
    bob.post(&path(&id, &ann), json!({})).await.ok(403);
    ann.post(&path(&id, &bob), json!({})).await.ok(204);
}

#[sqlx::test]
async fn people_can_turn_pokes_off_or_block_someone(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;

    let refused = ann.post(&path(&id, &bob), json!({})).await.ok(409);
    assert_eq!(refused["error"]["message"], "They are not online now.");

    let mut bobs = connect(&bob).await;
    bob.put("/me/pokes", json!({ "on": false })).await.ok(204);
    bobs.next_of("notifications_changed").await;
    assert_eq!(bob.get("/me/notifications").await.ok(200)["accepts_pokes"], false);
    let refused = ann.post(&path(&id, &bob), json!({})).await.ok(409);
    assert_eq!(refused["error"]["message"], "They have turned pokes off.");
    bob.put("/me/pokes", json!({ "on": true })).await.ok(204);
    bobs.next_of("notifications_changed").await;

    // Whoever is blocked gets the same answer as always.
    bob.put(&format!("/me/whispers/blocked/{}", ann.id), json!({})).await.ok(204);
    bobs.next_of("whispers_changed").await;
    ann.post(&path(&id, &bob), json!({ "message": "blocked" })).await.ok(204);
    cy.post(&path(&id, &bob), json!({ "message": "welcome" })).await.ok(204);
    assert_eq!(bobs.next_of("poke").await["message"], "welcome");
}

#[sqlx::test]
async fn nobody_can_poke_without_end(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    let _open = [connect(&bob).await, connect(&cy).await];
    for _ in 0..3 {
        ann.post(&path(&id, &bob), json!({})).await.ok(204);
    }
    ann.post(&path(&id, &bob), json!({})).await.ok(429);
    // Someone else can still be reached.
    ann.post(&path(&id, &cy), json!({})).await.ok(204);
}
