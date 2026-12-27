use crate::common::{Client, Live, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;

async fn connect(person: &Client) -> Live {
    let mut live = person.live(json!({})).await;
    live.next_of("ready").await;
    live
}

fn typing(channel: &str) -> Value {
    json!({ "type": "typing", "channel_id": channel, "typing": true })
}

fn seen(person: &Client, channel: &str) -> Value {
    json!({ "type": "typing", "user_id": person.id, "channel_id": channel, "typing": true })
}

/// A channel that only the owner can see, or where only the owner can write.
async fn channel_without(ann: &Client, server: &str, permission: &str) -> String {
    let roles = ann.get(&format!("/servers/{server}")).await.ok(200)["roles"].clone();
    let deny = json!([{ "role_id": roles[0]["id"], "deny": [permission] }]);
    let body = json!({ "name": "staff", "kind": "text", "overrides": deny });
    text(&ann.post(&format!("/servers/{server}/channels"), body).await.ok(201)["id"])
}

#[sqlx::test]
async fn others_see_who_types_and_who_stopped(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (mut anns, mut bobs) = (connect(&ann).await, connect(&bob).await);

    // Whatever else an app adds stays behind.
    let mut message = typing(&channel);
    message["body"] = json!("secret");
    message["user_id"] = json!(ann.id);
    bobs.say(message).await;
    assert_eq!(anns.next().await, seen(&bob, &channel));

    let root = ann.say(&channel, "root").await["id"].clone();
    anns.next_of("message_created").await;
    let mut stopped = typing(&channel);
    stopped["typing"] = json!(false);
    stopped["root_id"] = root.clone();
    bobs.say(stopped).await;
    let news = anns.next().await;
    assert_eq!((&news["typing"], &news["root_id"]), (&json!(false), &root));

    // Bob hears of the message, but never of himself.
    bobs.next_of("message_created").await;
    anns.say(typing(&channel)).await;
    assert_eq!(bobs.next().await, seen(&ann, &channel));
}

#[sqlx::test]
async fn only_people_who_can_see_the_channel_hear_of_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let hidden = channel_without(&ann, &id, "view_channel").await;
    let bob = server.join(&ann, &id, "bob").await;
    let (elsewhere, _) = ann.create_server().await;
    let cy = server.join(&ann, &elsewhere, "cy").await;
    let (mut anns, mut bobs, mut cys) =
        (connect(&ann).await, connect(&bob).await, connect(&cy).await);

    anns.say(typing(&hidden)).await;
    anns.say(typing(&open)).await;
    assert_eq!(bobs.next().await, seen(&ann, &open));

    // Once he loses the channel, he hears of its end and nothing after.
    let roles = ann.get(&format!("/servers/{id}")).await.ok(200)["roles"].clone();
    let path = format!("/channels/{open}/overrides/{}", text(&roles[0]["id"]));
    ann.put(&path, json!({ "allow": [], "deny": ["view_channel"] })).await.ok(204);
    bobs.next_of("access_changed").await;
    anns.say(typing(&open)).await;
    ann.post(&format!("/servers/{id}/channels"), json!({ "name": "new", "kind": "text" }))
        .await
        .ok(201);
    bobs.next_of("channels_changed").await;

    // Someone on another server only hears what happens there.
    ann.post(&format!("/servers/{elsewhere}/channels"), json!({ "name": "new", "kind": "text" }))
        .await
        .ok(201);
    cys.next_of("channels_changed").await;
}

#[sqlx::test]
async fn nobody_can_seem_to_type_where_they_cannot_write(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let hidden = channel_without(&ann, &id, "view_channel").await;
    let read_only = channel_without(&ann, &id, "send_messages").await;
    let voice = ann.voice_channel(&id).await;
    let elsewhere = ann.say(&read_only, "not in the open channel").await["id"].clone();
    let root = ann.say(&open, "root").await["id"].clone();
    let reply = json!({ "body": "reply", "thread_root_id": root });
    let reply = ann.post_message(&open, reply).await.ok(201)["id"].clone();
    let bob = server.join(&ann, &id, "bob").await;
    let (mut anns, mut bobs) = (connect(&ann).await, connect(&bob).await);

    for channel in [&hidden, &read_only, &voice, &bob.id] {
        bobs.say(typing(channel)).await;
    }
    for wrong_root in [elsewhere, reply, json!(bob.id)] {
        let mut message = typing(&open);
        message["root_id"] = wrong_root;
        bobs.say(message).await;
    }
    bobs.say(json!({ "type": "typing" })).await;
    // Neither of them hears of any of that, and the connection goes on.
    bobs.say(typing(&open)).await;
    assert_eq!(anns.next().await, seen(&bob, &open));
    anns.say(typing(&open)).await;
    assert_eq!(bobs.next().await, seen(&ann, &open));
}

#[sqlx::test]
async fn too_much_of_it_is_dropped(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (mut anns, mut bobs) = (connect(&ann).await, connect(&bob).await);
    for _ in 0..100 {
        bobs.say(typing(&channel)).await;
    }
    let mut heard = 0;
    let quiet = std::time::Duration::from_millis(900);
    while tokio::time::timeout(quiet, anns.next()).await.is_ok() {
        heard += 1;
    }
    assert!((10..20).contains(&heard), "{heard}");
}

#[sqlx::test]
async fn the_chat_of_a_stream_works_like_any_thread(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let stream = json!({ "title": "Late raid", "nonce": uuid::Uuid::new_v4() });
    let path = format!("/channels/{lounge}/streams");
    let stream = ann.post(&path, stream).await.ok(201)["id"].clone();
    let (mut anns, mut bobs) = (connect(&ann).await, connect(&bob).await);

    // The channel itself holds no messages.
    bobs.say(typing(&lounge)).await;
    let mut message = typing(&lounge);
    message["root_id"] = stream.clone();
    bobs.say(message).await;
    assert_eq!(anns.next().await["root_id"], stream);
}
