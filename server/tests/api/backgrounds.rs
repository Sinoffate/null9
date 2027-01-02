//! What stands behind the messages of a channel: a drawing of the app, or a picture.

use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, PASSWORD, Reply, TestServer, text},
    looks::banner as picture,
    profiles,
};

pub async fn set_picture(person: &Client, channel: &str, image: Vec<u8>) -> Reply {
    let request = person.raw(Method::PUT, &format!("/channels/{channel}/background/picture"));
    let response = request.body(image).send().await.unwrap();
    let status = response.status().as_u16();
    let body = response.text().await.unwrap();
    Reply { status, body: serde_json::from_str(&body).unwrap_or(Value::String(body)) }
}

async fn set_scene(person: &Client, channel: &str, scene: &str) -> Reply {
    person.put(&format!("/channels/{channel}/background"), json!({ "scene": scene })).await
}

async fn load(person: &Client, id: &str) -> (u16, Vec<u8>) {
    let path = format!("/channel-backgrounds/{id}");
    let response = person.raw(Method::GET, &path).send().await.unwrap();
    (response.status().as_u16(), response.bytes().await.unwrap().to_vec())
}

/// What the list of channels says about the background.
async fn shown(person: &Client, server: &str, channel: &str) -> Value {
    let details = person.get(&format!("/servers/{server}")).await.ok(200);
    let channels = details["channels"].as_array().unwrap();
    channels.iter().find(|c| c["id"] == channel).unwrap()["background"].clone()
}

async fn new_channel(person: &Client, server: &str, more: Value) -> String {
    let mut body = json!({ "name": "other", "kind": "text" });
    body.as_object_mut().unwrap().extend(more.as_object().unwrap().clone());
    let channel = person.post(&format!("/servers/{server}/channels"), body).await.ok(201);
    assert_eq!(channel["background"], Value::Null);
    text(&channel["id"])
}

async fn hidden(ann: &Client, server: &str) -> Value {
    let roles = ann.get(&format!("/servers/{server}")).await.ok(200)["roles"].clone();
    let everyone = roles.as_array().unwrap().iter().find(|r| r["position"] == 0).unwrap().clone();
    json!({ "overrides": [{ "role_id": everyone["id"], "deny": ["view_channel"] }] })
}

#[sqlx::test]
async fn a_channel_has_a_drawing_or_a_picture_or_neither(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let seq = ann.get(&format!("/servers/{id}")).await.ok(200)["seq"].clone();
    let mut live = bob.live(json!({ &id: seq })).await;
    live.next_of("ready").await;
    assert_eq!(shown(&bob, &id, &channel).await, Value::Null);

    set_scene(&ann, &channel, "city").await.ok(204);
    live.next_of("channels_changed").await;
    assert_eq!(shown(&bob, &id, &channel).await, json!({ "scene": "city", "picture": null }));

    set_picture(&ann, &channel, picture()).await.ok(204);
    live.next_of("channels_changed").await;
    let first = shown(&bob, &id, &channel).await;
    assert_eq!(first["scene"], Value::Null);
    let first = text(&first["picture"]);
    assert_eq!(load(&bob, &first).await, (200, picture()));

    // A new one has a new id, so that apps can keep what they have loaded.
    set_picture(&ann, &channel, picture()).await.ok(204);
    let second = text(&shown(&bob, &id, &channel).await["picture"]);
    assert_eq!((load(&bob, &first).await.0, load(&bob, &second).await.0), (404, 200));

    set_scene(&ann, &channel, "rain").await.ok(204);
    assert_eq!(shown(&bob, &id, &channel).await, json!({ "scene": "rain", "picture": null }));
    assert_eq!(load(&bob, &second).await.0, 404);

    let path = format!("/channels/{channel}/background");
    ann.delete(&path).await.ok(204);
    assert_eq!(shown(&bob, &id, &channel).await, Value::Null);
    // An app can safely try again.
    ann.delete(&path).await.ok(204);
}

#[sqlx::test]
async fn only_what_the_app_makes_is_accepted(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let path = format!("/channels/{channel}/background");
    for bad in [
        json!({}),
        json!({ "scene": null }),
        json!({ "scene": "none" }),
        json!({ "scene": "City" }),
        json!({ "scene": "https://example.org/x.png" }),
        json!({ "scene": "city", "color": "#102030" }),
    ] {
        ann.put(&path, bad).await.ok(400);
    }
    // Larger than allowed, a profile picture, not a picture, and one with something after it.
    let long = [picture(), b"x".to_vec()].concat();
    for bad in [vec![0; 1_000_001], profiles::picture(), b"GIF89a".to_vec(), long, vec![]] {
        set_picture(&ann, &channel, bad).await.ok(400);
    }
    // A voice channel has no messages of its own to stand behind.
    let voice = ann.voice_channel(&id).await;
    set_scene(&ann, &voice, "city").await.ok(400);
    set_picture(&ann, &voice, picture()).await.ok(400);
    for channel in [&channel, &voice] {
        assert_eq!(shown(&ann, &id, channel).await, Value::Null);
    }
}

#[sqlx::test]
async fn it_takes_managing_the_channel(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let path = format!("/channels/{channel}/background");
    set_scene(&ann, &channel, "city").await.ok(204);
    for (person, status) in [(&bob, 403), (&eve, 404)] {
        set_scene(person, &channel, "rain").await.ok(status);
        set_picture(person, &channel, picture()).await.ok(status);
        person.delete(&path).await.ok(status);
    }
    assert_eq!(shown(&ann, &id, &channel).await["scene"], "city");

    // In one channel is enough, and only there.
    let allow = json!({ "allow": ["manage_channels"], "knows_parts": true });
    ann.put(&format!("/channels/{channel}/overrides/members/{}", bob.id), allow).await.ok(204);
    set_picture(&bob, &channel, picture()).await.ok(204);
    set_scene(&bob, &channel, "rain").await.ok(204);
    bob.delete(&path).await.ok(204);
    let other = new_channel(&ann, &id, json!({})).await;
    set_scene(&bob, &other, "rain").await.ok(403);
}

#[sqlx::test]
async fn only_people_who_see_the_channel_can_load_the_picture(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let secret = new_channel(&ann, &id, hidden(&ann, &id).await).await;
    set_picture(&ann, &secret, picture()).await.ok(204);
    let image = text(&shown(&ann, &id, &secret).await["picture"]);
    for person in [&bob, &eve] {
        assert_eq!(load(person, &image).await.0, 404);
        set_picture(person, &secret, picture()).await.ok(404);
    }
    let allow = json!({ "allow": ["view_channel"], "knows_parts": true });
    ann.put(&format!("/channels/{secret}/overrides/members/{}", bob.id), allow).await.ok(204);
    assert_eq!(load(&bob, &image).await, (200, picture()));

    // A browser would save it and not open it.
    let path = format!("/channel-backgrounds/{image}");
    let response = ann.raw(Method::GET, &path).send().await.unwrap();
    for (name, value) in [
        ("content-type", "application/octet-stream"),
        ("x-content-type-options", "nosniff"),
        ("content-security-policy", "default-src 'none'; sandbox"),
        ("content-disposition", "attachment"),
    ] {
        assert_eq!(response.headers()[name], value);
    }

    bob.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    assert_eq!(load(&bob, &image).await.0, 404);
    ann.delete(&format!("/channels/{secret}")).await.ok(204);
    assert_eq!(load(&ann, &image).await.0, 404);
}

#[sqlx::test]
async fn each_change_is_in_the_log(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    set_scene(&ann, &channel, "city").await.ok(204);
    // Nothing changed, so nobody hears of it.
    let before = ann.get(&format!("/servers/{id}")).await.ok(200)["seq"].clone();
    set_scene(&ann, &channel, "city").await.ok(204);
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200)["seq"], before);
    set_picture(&ann, &channel, picture()).await.ok(204);
    // One picture for another is a change too.
    set_picture(&ann, &channel, picture()).await.ok(204);
    ann.delete(&format!("/channels/{channel}/background")).await.ok(204);
    ann.delete(&format!("/channels/{channel}/background")).await.ok(204);

    let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
    let entries: Vec<&Value> =
        log["entries"].as_array().unwrap().iter().filter(|e| e["channel_id"] == channel).collect();
    let changes: Vec<Value> = entries.iter().map(|e| e["details"]["background"].clone()).collect();
    assert_eq!(
        changes,
        [
            json!({ "from": "picture", "to": null }),
            json!({ "from": "picture", "to": "picture" }),
            json!({ "from": "city", "to": "picture" }),
            json!({ "from": null, "to": "city" }),
        ]
    );
    assert!(entries.iter().all(|e| e["action"] == "channel_updated" && e["actor_id"] == ann.id));
}

#[sqlx::test]
async fn the_limit_counts_only_channels_that_the_person_sees(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    ann.give_role(&id, &bob, json!(["manage_channels"])).await;
    // As if the pictures had come in over a longer time.
    let add = "WITH made AS (
             INSERT INTO channels (id, server_id, name, topic, position, kind)
             SELECT gen_random_uuid(), $1::uuid, 'x', '', 5, 'text' FROM generate_series(1, 100)
             RETURNING id),
         kept AS (
             INSERT INTO channel_backgrounds (id, channel_id, image, set_by)
             SELECT gen_random_uuid(), id, 'x', $2::uuid FROM made)
         INSERT INTO overrides (server_id, channel_id, role_id, allow, deny)
         SELECT $1::uuid, made.id, r.id, 0, 1::bigint << 7
         FROM made JOIN roles r ON r.server_id = $1::uuid AND r.position = 0";
    for table in ["channels", "overrides"] {
        server.allow_changes_without_event(table).await;
    }
    sqlx::query(add).bind(&id).bind(&ann.id).execute(&server.db).await.unwrap();

    set_picture(&ann, &channel, picture()).await.ok(409);
    // Bob can't see those, so an answer that counts them would give them away.
    set_picture(&bob, &channel, picture()).await.ok(204);
    // Replacing one takes no more room, and a drawing takes none.
    set_picture(&ann, &channel, picture()).await.ok(204);
    set_scene(&ann, &channel, "city").await.ok(204);
}

#[sqlx::test]
async fn a_picture_goes_with_the_account_of_whoever_chose_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let drawn = new_channel(&ann, &id, json!({})).await;
    let bob = server.join(&ann, &id, "bob").await;
    ann.give_role(&id, &bob, json!(["manage_channels"])).await;
    set_picture(&bob, &channel, picture()).await.ok(204);
    set_scene(&bob, &drawn, "city").await.ok(204);
    // It stays when they only leave.
    bob.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    let image = text(&shown(&ann, &id, &channel).await["picture"]);

    let seq = ann.get(&format!("/servers/{id}")).await.ok(200)["seq"].clone();
    let mut live = ann.live(json!({ &id: seq })).await;
    live.next_of("ready").await;
    bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    // This makes apps load the channels again.
    live.next_of("resync").await;
    assert_eq!(shown(&ann, &id, &channel).await, Value::Null);
    assert_eq!(load(&ann, &image).await.0, 404);
    // A drawing is the app's own, and says nothing about them.
    assert_eq!(shown(&ann, &id, &drawn).await["scene"], "city");
}

#[sqlx::test]
async fn nobody_sends_pictures_without_end(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    for _ in 0..10 {
        set_picture(&ann, &channel, picture()).await.ok(204);
    }
    set_picture(&ann, &channel, picture()).await.ok(429);
}

#[sqlx::test]
async fn nobody_changes_drawings_without_end(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let path = format!("/channels/{channel}/background");
    // 30 at once, and one more every 2 seconds that this takes.
    let mut changes = 0;
    loop {
        if ann.put(&path, json!({ "scene": "city" })).await.status == 429 {
            break;
        }
        if ann.delete(&path).await.status == 429 {
            break;
        }
        changes += 2;
        assert!(changes < 150, "no limit");
    }
    assert!(changes >= 30, "{changes}");
}
