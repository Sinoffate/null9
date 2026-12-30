use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, Live, TestServer},
    presence::{Media, device},
};

fn says(channel: &str, ping: u32) -> Value {
    json!({ "type": "connection", "channel_id": channel, "ping": ping, "lost_sent": 12 })
}

fn news(server: &str, channels: Value) -> Value {
    json!({ "type": "connections", "server_id": server, "channels": channels })
}

fn has(channel: &str, person: &Client, ping: u32) -> Value {
    json!({ (channel): { (person.id.as_str()): { "ping": ping, "lost_sent": 12 } } })
}

/// Ann owns the server. Bob is in a call there, and Cat is not.
struct Scene {
    media: Media,
    server: TestServer,
    ann: Client,
    bob: Client,
    cat: Client,
    id: String,
    lounge: String,
    anns: Live,
    bobs: Live,
    cats: Live,
}

async fn scene(db: PgPool) -> Scene {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let lounge = ann.voice_channel(&id).await;
    media.set(json!({ (lounge.as_str()): [device(&bob, json!([])).await] }));
    let anns = ann.live(json!({})).await;
    let bobs = bob.live(json!({})).await;
    let cats = cat.live(json!({})).await;
    Scene { media, server, ann, bob, cat, id, lounge, anns, bobs, cats }
}

#[sqlx::test]
async fn the_owner_sees_how_connections_do_while_a_call_lasts(db: PgPool) {
    let Scene { media, ann, bob, id, lounge, mut anns, mut bobs, server: _server, .. } =
        scene(db).await;
    bobs.say(says(&lounge, 40)).await;
    assert_eq!(anns.next_connections().await, news(&id, has(&lounge, &bob, 40)));
    // Saying the same again is no news.
    bobs.say(says(&lounge, 40)).await;
    anns.hears_of_no_connections().await;
    bobs.say(says(&lounge, 90)).await;
    assert_eq!(anns.next_connections().await, news(&id, has(&lounge, &bob, 90)));
    // Someone who connects meanwhile hears of it too.
    let mut phone = ann.live(json!({})).await;
    assert_eq!(phone.next_connections().await, news(&id, has(&lounge, &bob, 90)));

    // Leaving the call ends it.
    media.set(json!({ (lounge.as_str()): [] }));
    assert_eq!(anns.next_connections().await, news(&id, json!({})));
}

#[sqlx::test]
async fn it_ends_with_the_live_connection(db: PgPool) {
    let Scene { media: _media, bob, id, lounge, mut anns, mut bobs, server: _server, .. } =
        scene(db).await;
    bobs.say(says(&lounge, 40)).await;
    assert_eq!(anns.next_connections().await, news(&id, has(&lounge, &bob, 40)));
    drop(bobs);
    assert_eq!(anns.next_connections().await, news(&id, json!({})));
}

#[sqlx::test]
async fn only_administrators_hear_of_it_for_as_long_as_they_are_one(db: PgPool) {
    let Scene {
        media: _media, server: _server, ann, bob, cat, id, lounge, mut bobs, mut cats, ..
    } = scene(db).await;
    // Every permission but the one that counts is not enough.
    let role = |permissions: Value| json!({ "name": "Helper", "permissions": permissions });
    let nearly =
        json!(["manage_server", "manage_roles", "mute_members", "move_members", "view_log"]);
    let helper = ann.post(&format!("/servers/{id}/roles"), role(nearly)).await.ok(201);
    let admin = ann.post(&format!("/servers/{id}/roles"), role(json!(["administrator"]))).await;
    let admin = admin.ok(201);
    let given = |role: &Value| {
        format!("/servers/{id}/members/{}/roles/{}", cat.id, role["id"].as_str().unwrap())
    };
    ann.put(&given(&helper), json!({})).await.ok(204);
    bobs.say(says(&lounge, 40)).await;
    cats.hears_of_no_connections().await;

    ann.put(&given(&admin), json!({})).await.ok(204);
    assert_eq!(cats.next_connections().await, news(&id, has(&lounge, &bob, 40)));
    ann.delete(&given(&admin)).await.ok(204);
    assert_eq!(cats.next_connections().await, news(&id, json!({})));
    bobs.say(says(&lounge, 90)).await;
    cats.hears_of_no_connections().await;
    // Not even one's own.
    bobs.hears_of_no_connections().await;
}

#[sqlx::test]
async fn nobody_can_say_it_from_outside_the_call(db: PgPool) {
    let Scene { media: _media, server, bob, lounge, mut anns, mut cats, .. } = scene(db).await;
    cats.say(says(&lounge, 40)).await;
    // The same person, on a device that is not the one in the call.
    let laptop = server.sign_in("bob").await;
    let mut laptops = laptop.live(json!({})).await;
    laptops.say(says(&lounge, 40)).await;
    anns.hears_of_no_connections().await;
    assert_eq!(laptop.id, bob.id);
}
