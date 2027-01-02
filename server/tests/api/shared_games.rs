use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, TestServer, text};

async fn share(person: &Client, names: &[&str]) {
    let games: Vec<Value> = names.iter().map(|name| json!({ "name": name })).collect();
    person.patch("/me/games", json!({ "add": games })).await.ok(204);
}

async fn shared(person: &Client) -> Vec<String> {
    let reply = person.get("/me/games").await.ok(200);
    reply["games"].as_array().unwrap().iter().map(|game| text(&game["name"])).collect()
}

fn ids(people: &[&Client]) -> Value {
    let mut ids: Vec<&str> = people.iter().map(|person| person.id.as_str()).collect();
    ids.sort_unstable();
    json!(ids)
}

async fn compare(person: &Client, server: &str, people: &[&Client]) -> Value {
    let body = json!({ "user_ids": ids(people) });
    person.post(&format!("/servers/{server}/games/compare"), body).await.ok(200)
}

#[sqlx::test]
async fn a_group_finds_what_it_has_in_common(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    let dan = server.join(&ann, &id, "dan").await;
    share(&ann, &["Rocket League", "Zoo", "Only Ann"]).await;
    share(&bob, &["ROCKET LEAGUE™", "Zoo", "Only Bob"]).await;
    share(&cy, &["Rocket-League", "Only Cy"]).await;

    let found = compare(&ann, &id, &[&bob, &cy, &dan]).await;
    assert_eq!(found["not_sharing"], ids(&[&dan]));
    let games = found["games"].as_array().unwrap();
    let who: Vec<&Value> = games.iter().map(|game| &game["user_ids"]).collect();
    // Nothing is said about games that only one of them has.
    assert_eq!(who, [&ids(&[&ann, &bob, &cy]), &ids(&[&ann, &bob])]);
    assert_eq!(games[1]["name"], "Zoo");
    // Which store a game is from is nobody's business.
    ann.patch("/me/games", json!({ "add": [{ "name": "Zoo", "steam_app": 9 }] })).await.ok(204);
    let found = compare(&bob, &id, &[&ann]).await;
    assert!(found["games"].as_array().unwrap().iter().all(|game| game.get("steam_app").is_none()));
}

#[sqlx::test]
async fn only_those_who_share_can_compare(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    share(&bob, &["Zoo"]).await;
    let path = format!("/servers/{id}/games/compare");
    let body = json!({ "user_ids": ids(&[&bob]) });
    ann.post(&path, body.clone()).await.ok(409);
    assert_eq!(ann.get("/me").await.ok(200)["shares_games"], false);

    share(&ann, &["Zoo"]).await;
    assert_eq!(ann.get("/me").await.ok(200)["shares_games"], true);
    assert_eq!(compare(&ann, &id, &[&bob]).await["games"][0]["name"], "Zoo");
    // Whoever stops sharing is out at once, and so is their list.
    ann.delete("/me/games").await.ok(204);
    assert!(shared(&ann).await.is_empty());
    ann.post(&path, body).await.ok(409);
    assert_eq!(compare(&bob, &id, &[&ann]).await["not_sharing"], ids(&[&ann]));
}

#[sqlx::test]
async fn people_of_other_servers_and_blocked_ones_look_like_not_sharing(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    let (other, _) = ann.create_server().await;
    let eve = server.join(&ann, &other, "eve").await;
    for person in [&ann, &bob, &cy, &eve] {
        share(person, &["Zoo"]).await;
    }
    let nobody = |people: &[&Client]| json!({ "games": [], "not_sharing": ids(people) });

    assert_eq!(compare(&bob, &id, &[&eve]).await, nobody(&[&eve]));
    let body = json!({ "user_ids": ids(&[&eve]) });
    bob.post(&format!("/servers/{other}/games/compare"), body).await.ok(404);

    cy.put(&format!("/me/whispers/blocked/{}", bob.id), Value::Null).await.ok(204);
    assert_eq!(compare(&bob, &id, &[&cy]).await, nobody(&[&cy]));
    assert_eq!(compare(&cy, &id, &[&bob]).await, nobody(&[&bob]));
    // Others can still compare with both.
    assert_eq!(
        compare(&ann, &id, &[&bob, &cy]).await["games"][0]["user_ids"],
        ids(&[&ann, &bob, &cy])
    );

    // Someone who left can't be compared with any more.
    ann.delete(&format!("/servers/{id}/members/{}", cy.id)).await.ok(204);
    assert_eq!(compare(&ann, &id, &[&cy]).await, nobody(&[&cy]));
}

#[sqlx::test]
async fn devices_add_to_one_list_and_take_out_of_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    share(&ann, &["Zoo", "Portal 2"]).await;
    let change = json!({
        "add": [{ "name": "ZOO", "steam_app": 9 }, { "name": "zoo!", "steam_app": null }],
        "remove": ["portal 2", "Never there"],
    });
    ann.patch("/me/games", change).await.ok(204);
    // Another device that doesn't know Steam's number does not take it away.
    share(&ann, &["Zoo"]).await;
    let list = ann.get("/me/games").await.ok(200);
    assert_eq!(list["games"].as_array().unwrap().len(), 1);
    assert_eq!(list["games"][0], json!({ "name": "Zoo", "steam_app": 9 }));
}

#[sqlx::test]
async fn a_list_has_limits(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let add = |games: Value| ann.patch("/me/games", json!({ "add": games }));
    add(json!([{ "name": "a\u{202E}b" }])).await.ok(400);
    add(json!([{ "name": "x".repeat(129) }])).await.ok(400);
    add(json!([{ "name": "Zoo", "steam_app": -1 }])).await.ok(400);
    let games = |from: usize, count: usize| -> Value {
        (from..from + count).map(|n| json!({ "name": format!("Game {n}") })).collect()
    };
    add(games(0, 1001)).await.ok(400);
    assert!(shared(&ann).await.is_empty());
    for part in 0..5 {
        add(games(part * 1000, 1000)).await.ok(204);
    }
    add(games(5000, 1)).await.ok(400);
    assert_eq!(shared(&ann).await.len(), 5000);
}

#[sqlx::test]
async fn comparing_over_and_over_is_slowed_down(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    share(&ann, &["Zoo"]).await;
    for _ in 0..10 {
        compare(&ann, &id, &[]).await;
    }
    ann.post(&format!("/servers/{id}/games/compare"), json!({ "user_ids": [] })).await.ok(429);
    let many: Vec<_> = (0..50).map(|_| uuid::Uuid::new_v4()).collect();
    let body = json!({ "user_ids": many });
    ann.post(&format!("/servers/{id}/games/compare"), body).await.ok(400);
}
