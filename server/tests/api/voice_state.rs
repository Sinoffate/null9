use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, Live, TestServer},
    presence::{Media, device},
};

fn says(channel: &str, muted: bool, deafened: bool) -> Value {
    json!({ "type": "voice_state", "channel_id": channel, "muted": muted, "deafened": deafened })
}

/// Ann in the call, with what else is known about her.
fn in_call(channel: &str, person: &Client, more: Value) -> Value {
    let mut caller = json!({ "sharing_screen": false, "muted": false, "being_removed": false, "priority": false, "recording": false });
    caller.as_object_mut().unwrap().extend(more.as_object().unwrap().clone());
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

impl Scene {
    async fn bob_sees(&mut self, more: Value) {
        let calls = in_call(&self.lounge, &self.ann, more);
        self.bobs.wait_for_presence(&self.id, &[&self.ann, &self.bob], calls).await;
    }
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
    let bobs = bob.live(json!({})).await;
    let mut scene = Scene { media, server, ann, bob, id, lounge, anns, bobs };
    scene.bob_sees(json!({})).await;
    scene
}

#[sqlx::test]
async fn people_who_see_the_channel_see_who_muted_or_deafened_themselves(db: PgPool) {
    let mut scene = scene(db).await;
    let lounge = scene.lounge.clone();
    scene.anns.say(says(&lounge, true, false)).await;
    scene.bob_sees(json!({ "self_muted": true })).await;
    scene.anns.say(says(&lounge, true, true)).await;
    scene.bob_sees(json!({ "self_muted": true, "deafened": true })).await;
    scene.anns.say(says(&lounge, false, false)).await;
    scene.bob_sees(json!({})).await;
}

#[sqlx::test]
async fn it_ends_with_the_connection_that_said_it(db: PgPool) {
    let mut scene = scene(db).await;
    let lounge = scene.lounge.clone();
    scene.anns.say(says(&lounge, true, false)).await;
    scene.bob_sees(json!({ "self_muted": true })).await;
    // Ann stays online with another connection, which says nothing.
    let _other = scene.ann.live(json!({})).await;
    scene.anns = scene.ann.live(json!({})).await;
    scene.bob_sees(json!({})).await;
}

#[sqlx::test]
async fn it_counts_only_from_a_device_in_that_call(db: PgPool) {
    let mut scene = scene(db).await;
    let lounge = scene.lounge.clone();
    let other = scene.ann.voice_channel(&scene.id).await;
    let laptop = scene.server.sign_in("ann").await;
    let mut laptops = laptop.live(json!({})).await;
    laptops.say(says(&lounge, true, true)).await;
    scene.anns.say(says(&other, true, true)).await;
    scene.bobs.say(says(&lounge, true, true)).await;
    // The next news shows that none of those counted.
    scene.media.set(json!({ (lounge.as_str()): [] }));
    let news = scene.bobs.next_presence().await;
    assert_eq!(news["calls"], json!({}), "{news}");
}

#[sqlx::test]
async fn someone_on_two_devices_is_muted_only_if_both_are(db: PgPool) {
    let mut scene = scene(db).await;
    let lounge = scene.lounge.clone();
    let laptop = scene.server.sign_in("ann").await;
    let mut laptops = laptop.live(json!({})).await;
    let both = [device(&scene.ann, json!([])).await, device(&laptop, json!([])).await];
    scene.media.set(json!({ (lounge.as_str()): both }));
    laptops.say(says(&lounge, true, true)).await;
    scene.anns.say(says(&lounge, true, false)).await;
    scene.bob_sees(json!({ "self_muted": true })).await;
    laptops.say(says(&lounge, false, false)).await;
    scene.bob_sees(json!({})).await;
}

#[sqlx::test]
async fn one_device_with_a_voice_effect_is_enough_for_the_sign(db: PgPool) {
    fn with_effect(channel: &str, voice_effect: bool) -> Value {
        let mut said = says(channel, false, false);
        said["voice_effect"] = json!(voice_effect);
        said
    }
    let mut scene = scene(db).await;
    let lounge = scene.lounge.clone();
    let laptop = scene.server.sign_in("ann").await;
    let mut laptops = laptop.live(json!({})).await;
    let both = [device(&scene.ann, json!([])).await, device(&laptop, json!([])).await];
    scene.media.set(json!({ (lounge.as_str()): both }));
    laptops.say(with_effect(&lounge, true)).await;
    scene.anns.say(with_effect(&lounge, false)).await;
    scene.bob_sees(json!({ "voice_effect": true })).await;
    // An older app, or one that leaves the call, leaves it out.
    laptops.say(says(&lounge, false, false)).await;
    scene.bob_sees(json!({})).await;
}
