use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::TestServer;

fn at(address: &str, port: i64) -> Value {
    json!({ "at": { "address": address, "port": port } })
}

#[sqlx::test]
async fn members_learn_the_address_while_it_is_on(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let ben = server.join(&ann, &id, "ben").await;
    // Still has an account, but is in no server any more.
    let cat = server.join(&ann, &id, "cat").await;
    cat.delete(&format!("/servers/{id}/members/{}", cat.id)).await.ok(204);

    // Off at first.
    let off = json!({ "at": null, "has_spare": false });
    assert_eq!(ann.get("/home-network").await.ok(200), off);
    let mut bens = ben.live(json!({})).await;
    assert_eq!(bens.next_of("ready").await.get("home_network"), None);
    let mut cats = cat.live(json!({})).await;
    cats.next_of("ready").await;

    // At once for whoever is there, and later for the others.
    let home = at("192.168.1.20", 18443);
    let shown = ann.put("/home-network", home.clone()).await.ok(200);
    assert_eq!(shown, json!({ "at": home["at"], "has_spare": false }));
    assert_eq!(ann.get("/home-network").await.ok(200), shown);
    assert_eq!(bens.next_of("home_network").await["at"], home["at"]);
    assert_eq!(cats.next_of("home_network").await["at"], Value::Null);
    for (client, sees) in [(&ann, Some(&home["at"])), (&ben, Some(&home["at"])), (&cat, None)] {
        let ready = client.live(json!({})).await.next_of("ready").await;
        assert_eq!(ready.get("home_network"), sees);
    }

    let home = at("fd00::20", 443);
    ann.put("/home-network", home.clone()).await.ok(200);
    assert_eq!(bens.next_of("home_network").await["at"], home["at"]);

    assert_eq!(ann.put("/home-network", json!({ "at": null })).await.ok(200), off);
    assert_eq!(bens.next_of("home_network").await["at"], Value::Null);
    let ready = ben.live(json!({})).await.next_of("ready").await;
    assert_eq!(ready.get("home_network"), None);
}

#[sqlx::test]
async fn only_the_host_sets_it_and_only_to_an_address_at_home(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let ben = server.join(&ann, &id, "ben").await;
    let home = at("192.168.1.20", 443);
    server.anyone().get("/home-network").await.ok(401);
    server.anyone().put("/home-network", home.clone()).await.ok(401);
    ben.get("/home-network").await.ok(403);
    ben.put("/home-network", home).await.ok(403);

    for wrong in [
        at("203.0.113.7", 443),
        at("127.0.0.1", 443),
        at("192.168.1.20", 0),
        at("192.168.1.20", 65536),
        at("null9.example", 443),
        at("192.168.1.20:443", 443),
        json!({ "at": { "address": "192.168.1.20" } }),
    ] {
        ann.put("/home-network", wrong).await.ok(400);
    }
    assert_eq!(ann.get("/home-network").await.ok(200)["at"], Value::Null);
}
