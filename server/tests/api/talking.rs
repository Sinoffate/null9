use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, Live, TestServer},
    presence::{Media, device},
};

fn says(channel: &str, talking: bool) -> Value {
    json!({ "type": "talking", "channel_id": channel, "talking": talking })
}

fn news(server: &str, channels: Value) -> Value {
    json!({ "type": "talking", "server_id": server, "channels": channels })
}

fn in_call(channel: &str, person: &Client) -> Value {
    let caller = json!({ "sharing_screen": false, "muted": false, "being_removed": false, "priority": false, "recording": false });
    json!({ (channel): { (person.id.as_str()): caller } })
}

/// Ann is in a call. Bob is not, but can see its channel.
struct Scene {
    media: Media,
    server: TestServer,
    ann: Client,
    bob: Client,
    id: String,
    lounge: String,
    anns: Live,
    bobs: Live,
}

async fn scene(db: PgPool) -> Scene {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let lounge = ann.voice_channel(&id).await;
    media.set(json!({ (lounge.as_str()): [device(&ann, json!([])).await] }));
    let anns = ann.live(json!({})).await;
    let mut bobs = bob.live(json!({})).await;
    bobs.wait_for_presence(&id, &[&ann, &bob], in_call(&lounge, &ann)).await;
    Scene { media, server, ann, bob, id, lounge, anns, bobs }
}

#[sqlx::test]
async fn people_outside_a_call_see_who_is_talking_in_it(db: PgPool) {
    let Scene { media, ann, bob, id, lounge, mut anns, mut bobs, server: _server } =
        scene(db).await;
    let talks = news(&id, json!({ (lounge.as_str()): [ann.id.as_str()] }));
    let quiet = news(&id, json!({}));

    anns.say(says(&lounge, true)).await;
    assert_eq!(bobs.next_talking().await, talks);
    // Saying it again is no news.
    anns.say(says(&lounge, true)).await;
    bobs.hears_of_no_talking().await;
    // Someone who connects meanwhile hears of it too.
    let mut phone = bob.live(json!({})).await;
    assert_eq!(phone.next_talking().await, talks);
    anns.say(says(&lounge, false)).await;
    assert_eq!(bobs.next_talking().await, quiet);

    // Leaving the call ends it, and so does losing the connection.
    anns.say(says(&lounge, true)).await;
    assert_eq!(bobs.next_talking().await, talks);
    media.set(json!({ (lounge.as_str()): [] }));
    assert_eq!(bobs.next_talking().await, quiet);
    media.set(json!({ (lounge.as_str()): [device(&ann, json!([])).await] }));
    assert_eq!(bobs.next_talking().await, talks);
    drop(anns);
    assert_eq!(bobs.next_talking().await, quiet);
}

#[sqlx::test]
async fn nobody_can_say_it_from_outside_the_call(db: PgPool) {
    let Scene { ann, lounge, mut bobs, server, .. } = scene(db).await;
    bobs.say(says(&lounge, true)).await;
    // The same person, on a device that is not the one in the call.
    let laptop = server.sign_in("ann").await;
    let mut laptops = laptop.live(json!({})).await;
    laptops.say(says(&lounge, true)).await;
    bobs.hears_of_no_talking().await;
    assert_eq!(laptop.id, ann.id);
}

#[sqlx::test]
async fn only_people_who_can_see_the_channel_hear_of_it(db: PgPool) {
    let Scene { media: _media, ann, id, lounge, mut anns, mut bobs, server: _server, .. } =
        scene(db).await;
    let talks = news(&id, json!({ (lounge.as_str()): [ann.id.as_str()] }));
    let quiet = news(&id, json!({}));
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let everyone = details["roles"][0]["id"].as_str().unwrap();
    let limit = format!("/channels/{lounge}/overrides/{everyone}");

    // Hiding the channel hides it at once, and showing the channel brings it back.
    anns.say(says(&lounge, true)).await;
    assert_eq!(bobs.next_talking().await, talks);
    ann.put(&limit, json!({ "deny": ["view_channel"] })).await.ok(204);
    assert_eq!(bobs.next_talking().await, quiet);
    anns.say(says(&lounge, false)).await;
    bobs.hears_of_no_talking().await;
    anns.say(says(&lounge, true)).await;
    bobs.hears_of_no_talking().await;
    ann.put(&limit, json!({})).await.ok(204);
    assert_eq!(bobs.next_talking().await, talks);
}

#[sqlx::test]
async fn someone_muted_by_a_moderator_does_not_show_as_talking(db: PgPool) {
    let Scene { media, ann, bob, id, lounge, mut anns, mut bobs, server: _server } =
        scene(db).await;
    media.set(json!({ (lounge.as_str()): [device(&bob, json!([])).await] }));
    bobs.say(says(&lounge, true)).await;
    let talks = news(&id, json!({ (lounge.as_str()): [bob.id.as_str()] }));
    assert_eq!(anns.next_talking().await, talks);
    let mute = format!("/channels/{lounge}/call/members/{}/mute", bob.id);
    ann.put(&mute, json!({})).await.ok(204);
    assert_eq!(anns.next_talking().await, news(&id, json!({})));
}
