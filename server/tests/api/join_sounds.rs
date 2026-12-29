//! The sounds that people choose for joining a call.

use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, TestServer, text};

async fn load(person: &Client, id: &str) -> (u16, Vec<u8>) {
    let response = person.raw(Method::GET, &format!("/join-sounds/{id}")).send().await.unwrap();
    (response.status().as_u16(), response.bytes().await.unwrap().to_vec())
}

/// What `viewer` sees of `person`: the sound, and whether it was turned off.
async fn seen(viewer: &Client, server: &str, person: &Client) -> (Value, Value) {
    let members = viewer.get(&format!("/servers/{server}/members")).await.ok(200);
    let member = members.as_array().unwrap().iter().find(|m| m["id"] == json!(person.id)).unwrap();
    (member["join_sound"].clone(), member["join_sound_off"].clone())
}

#[sqlx::test]
async fn people_who_share_a_server_get_each_others_sound(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let seq = ann.get(&format!("/servers/{id}")).await.ok(200)["seq"].clone();
    let mut live = ann.live(json!({ &id: seq })).await;
    live.next_of("ready").await;
    assert_eq!(bob.get("/me").await.ok(200)["join_sound"], Value::Null);

    let samples: Vec<u8> = (0..960_000).map(|i| i as u8).collect();
    let me = bob.set_join_sound(samples.clone()).await.ok(200);
    let first = text(&me["join_sound"]);
    assert_eq!(bob.get("/me").await.ok(200), me);
    assert_eq!(live.next_of("member_updated").await["user_id"], bob.id);
    assert_eq!(seen(&ann, &id, &bob).await, (json!(first), json!(false)));
    for person in [&ann, &bob] {
        assert_eq!(load(person, &first).await, (200, samples.clone()));
    }
    assert_eq!(load(&eve, &first).await.0, 404);
    let response = ann.raw(Method::GET, &format!("/join-sounds/{first}")).send().await.unwrap();
    assert_eq!(response.headers()["content-type"], "application/octet-stream");
    assert_eq!(response.headers()["content-disposition"], "attachment");

    let second = text(&bob.set_join_sound(vec![1, 2]).await.ok(200)["join_sound"]);
    assert_eq!((load(&ann, &first).await.0, load(&ann, &second).await.0), (404, 200));
    for _ in 0..2 {
        assert_eq!(bob.delete("/me/join-sound").await.ok(200)["join_sound"], Value::Null);
    }
    assert_eq!(load(&ann, &second).await.0, 404);
}

#[sqlx::test]
async fn only_ten_seconds_of_whole_samples_are_taken(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    // Refused before it is read, so it does not count towards the limit.
    for _ in 0..20 {
        ann.set_join_sound(vec![0; 960_002]).await.ok(400);
    }
    ann.set_join_sound(vec![]).await.ok(400);
    ann.set_join_sound(vec![0; 3]).await.ok(400);
    for _ in 0..8 {
        ann.set_join_sound(vec![0; 2]).await.ok(200);
    }
    ann.set_join_sound(vec![0; 2]).await.ok(429);
    ann.delete("/me/join-sound").await.ok(200);
}

#[sqlx::test]
async fn moderators_turn_a_sound_off_on_their_server(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let dan = server.join(&ann, &id, "dan").await;
    ann.give_role(&id, &cat, json!(["mute_members"])).await;
    let path = |who: &Client| format!("/servers/{id}/members/{}/join-sound/off", who.id);
    let sound = text(&bob.set_join_sound(vec![0; 2]).await.ok(200)["join_sound"]);

    for (who, target) in [(&dan, &bob), (&bob, &bob), (&cat, &ann), (&cat, &cat)] {
        who.put(&path(target), Value::Null).await.ok(403);
    }
    for _ in 0..2 {
        cat.put(&path(&bob), Value::Null).await.ok(204);
    }
    for (viewer, is_told) in [(&ann, true), (&bob, true), (&cat, true), (&dan, false)] {
        assert_eq!(seen(viewer, &id, &bob).await, (Value::Null, json!(is_told)));
    }
    assert_eq!(load(&dan, &sound).await.0, 404);
    assert_eq!(load(&bob, &sound).await.0, 200);
    // Another sound does not get around it.
    let next = text(&bob.set_join_sound(vec![1; 2]).await.ok(200)["join_sound"]);
    assert_eq!(load(&dan, &next).await.0, 404);
    // It is about this server only.
    let (other, _) = ann.create_server().await;
    for person in [&dan, &bob] {
        let code = ann.invite(&other).await;
        person.post("/invites/accept", json!({ "code": code })).await.ok(200);
    }
    assert_eq!(seen(&dan, &other, &bob).await, (json!(next), json!(false)));
    assert_eq!(load(&dan, &next).await.0, 200);

    bob.delete(&path(&bob)).await.ok(403);
    cat.delete(&path(&bob)).await.ok(204);
    assert_eq!(seen(&dan, &id, &bob).await, (json!(next), json!(false)));
    let log = ann.get(&format!("/servers/{id}/log?user_id={}", bob.id)).await.ok(200);
    let actions: Vec<&Value> =
        log["entries"].as_array().unwrap().iter().map(|e| &e["action"]).take(2).collect();
    assert_eq!(actions, ["join_sound_allowed", "join_sound_turned_off"]);
}
