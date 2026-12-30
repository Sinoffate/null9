//! The address where members ask for films and series.

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{TestServer, text};

const ADDRESS: &str = "https://requests.example.com";

#[sqlx::test]
async fn a_manager_names_the_address_and_every_member_sees_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let dan = server.join(&ann, &id, "dan").await;
    ann.give_role(&id, &cat, json!(["manage_server"])).await;
    let path = format!("/servers/{id}");
    let limits = json!({ "name": "R", "permissions": ["limit_shares"], "knows_parts": true });
    let role = ann.post(&format!("{path}/roles"), limits).await.ok(201);
    let role = text(&role["id"]);
    ann.put(&format!("{path}/members/{}/roles/{role}", dan.id), Value::Null).await.ok(204);
    let seen = async || {
        let one = bob.get(&path).await.ok(200)["seerr_address"].clone();
        assert_eq!(bob.get("/servers").await.ok(200)[0]["seerr_address"], one);
        one
    };
    assert_eq!(seen().await, Value::Null);

    for person in [&bob, &dan] {
        person.patch(&path, json!({ "seerr_address": ADDRESS })).await.ok(403);
    }
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    let typed = json!({ "seerr_address": "https://Requests.example.com:443/" });
    cat.patch(&path, typed).await.ok(204);
    live.next_of("server_updated").await;
    assert_eq!(seen().await, ADDRESS);

    // Other changes leave it alone, also those of someone who may not change it.
    cat.patch(&path, json!({ "name": "New" })).await.ok(204);
    dan.patch(&path, json!({ "max_viewers": 3 })).await.ok(204);
    for wrong in ["http://requests.example.com", "https://requests.example.com/a", ""] {
        cat.patch(&path, json!({ "seerr_address": wrong })).await.ok(400);
    }
    assert_eq!(seen().await, ADDRESS);

    dan.patch(&path, json!({ "seerr_address": null })).await.ok(403);
    cat.patch(&path, json!({ "seerr_address": null })).await.ok(204);
    assert_eq!(seen().await, Value::Null);

    let log = ann.get(&format!("{path}/log")).await.ok(200).to_string();
    for change in [json!({ "from": null, "to": ADDRESS }), json!({ "from": ADDRESS, "to": null })] {
        assert!(log.contains(&format!("\"seerr_address\":{change}")), "{log}");
    }
}
