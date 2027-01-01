//! Raised hands and breaks. How they count and end is also tested in `src/call_signs.rs`.

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, TestServer},
    keys::Phone,
    presence::{Media, device},
};

/// Ann watches from outside. Bob made the call, and Cat joined it.
struct Scene {
    server: TestServer,
    media: Media,
    ann: Client,
    bob: Client,
    cat: Client,
    id: String,
    channel: String,
    text_channel: String,
    bobs: Phone,
    cats: Phone,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, text_channel) = ann.create_server().await;
        let channel = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        let mut bobs = Phone::new(&bob, &channel).await;
        bobs.join().await;
        bobs.create_group().await;
        let cats = joined(&mut bobs, &cat, &channel).await;
        let inside = [device(&bob, json!([])).await, device(&cat, json!([])).await];
        media.set(json!({ (channel.as_str()): inside }));
        Self { server, media, ann, bob, cat, id, channel, text_channel, bobs, cats }
    }

    fn path(&self, what: &str) -> String {
        format!("/channels/{}/call/{what}", self.channel)
    }

    /// Waits until everyone is told this about Bob and Cat, also someone who comes only now.
    async fn wait_until(&self, bob: Value, cat: Value) {
        let with = |more: Value| {
            let mut person = json!({ "sharing_screen": false, "muted": false,
                "being_removed": false, "priority": false, "recording": false });
            person.as_object_mut().unwrap().extend(more.as_object().unwrap().clone());
            person
        };
        let people =
            json!({ (self.bob.id.as_str()): with(bob), (self.cat.id.as_str()): with(cat) });
        let calls = json!({ (self.channel.as_str()): people });
        let mut live = self.ann.live(json!({})).await;
        let online = [&self.ann, &self.bob, &self.cat];
        live.wait_for_presence(&self.id, &online, calls).await;
    }

    async fn bob_says(&mut self, muted: bool) {
        let state = json!({ "type": "voice_state", "channel_id": self.channel,
            "muted": muted, "deafened": false });
        self.bobs.live.say(state).await;
    }
}

pub async fn joined(host: &mut Phone, person: &Client, channel: &str) -> Phone {
    let mut phone = Phone::new(person, channel).await;
    phone.join().await;
    host.commit().await;
    phone.wait_for_welcome().await;
    host.wait_for("call_everyone_ready").await;
    phone.wait_for("call_everyone_ready").await;
    phone
}

fn hand(place: u32) -> Value {
    json!({ "raised_hand": place })
}

#[sqlx::test]
async fn everyone_sees_raised_hands_in_the_same_order(db: PgPool) {
    let s = Scene::start(db).await;
    let own = s.path("hand");
    s.cat.put(&own, Value::Null).await.ok(204);
    s.bob.put(&own, Value::Null).await.ok(204);
    // Raising it again keeps the place.
    s.cat.put(&own, Value::Null).await.ok(204);
    s.wait_until(hand(2), hand(1)).await;

    s.cat.delete(&own).await.ok(204);
    s.wait_until(hand(1), json!({})).await;
    s.cat.put(&own, Value::Null).await.ok(204);
    s.wait_until(hand(1), hand(2)).await;

    // Only someone who may mute people lowers the hand of another.
    let bobs = s.path(&format!("members/{}/hand", s.bob.id));
    s.cat.delete(&bobs).await.ok(403);
    s.ann.give_role(&s.id, &s.cat, json!(["mute_members"])).await;
    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;
    s.cat.delete(&bobs).await.ok(204);
    let told = live.next_of("hand_lowered").await;
    assert_eq!((&told["channel_id"], &told["by"]), (&json!(s.channel), &json!(s.cat.id)));
    s.wait_until(json!({}), hand(1)).await;
    // Nobody hears of a hand that was down already.
    s.cat.delete(&bobs).await.ok(204);
    s.cat.delete(&s.path(&format!("members/{}/hand", s.cat.id))).await.ok(204);
    s.wait_until(json!({}), json!({})).await;
    s.bob.say(&s.text_channel, "next").await;
    live.next_of("message_created").await;
}

#[sqlx::test]
async fn both_are_only_for_devices_in_the_call(db: PgPool) {
    let s = Scene::start(db).await;
    // This is how an app knows that it can offer them.
    let call = s.ann.post(&format!("/channels/{}/call", s.channel), Value::Null).await.ok(200);
    assert_eq!(call["has_signs"], true);
    let other = s.server.sign_in("bob").await;
    let stranger = s.server.admin("dan").await;
    for what in ["hand", "break"] {
        s.ann.put(&s.path(what), Value::Null).await.ok(409);
        other.put(&s.path(what), Value::Null).await.ok(409);
        // Someone who can't see the channel does not learn that it is there.
        stranger.put(&s.path(what), Value::Null).await.ok(404);
    }
    stranger.delete(&s.path(&format!("members/{}/hand", s.bob.id))).await.ok(404);
    // Any of his devices can end them, because everyone sees one person.
    s.bob.put(&s.path("hand"), Value::Null).await.ok(204);
    s.wait_until(hand(1), json!({})).await;
    other.delete(&s.path("hand")).await.ok(204);
    s.wait_until(json!({}), json!({})).await;
}

#[sqlx::test]
async fn both_end_when_the_person_leaves(db: PgPool) {
    let mut s = Scene::start(db).await;
    let muted = json!({ "type": "voice_state", "channel_id": s.channel,
        "muted": true, "deafened": false });
    s.cats.live.say(muted).await;
    s.cat.put(&s.path("hand"), Value::Null).await.ok(204);
    s.cat.put(&s.path("break"), Value::Null).await.ok(204);
    let both = json!({ "self_muted": true, "raised_hand": 1, "break_minutes": 0 });
    s.wait_until(json!({}), both).await;

    // The media server still has her, so only leaving the keys can have ended them.
    s.cats.leave().await;
    s.wait_until(json!({}), json!({ "self_muted": true })).await;
    s.bobs.commit().await;
    s.bobs.wait_for("call_everyone_ready").await;
    s.cats = joined(&mut s.bobs, &s.cat, &s.channel).await;
    s.wait_until(json!({}), json!({})).await;
}

#[sqlx::test]
async fn a_break_ends_when_the_person_can_be_heard(db: PgPool) {
    let mut s = Scene::start(db).await;
    let own = s.path("break");
    let away = || json!({ "self_muted": true, "break_minutes": 0 });
    s.bob_says(true).await;
    s.bob.put(&own, Value::Null).await.ok(204);
    s.wait_until(away(), json!({})).await;
    s.bob.delete(&own).await.ok(204);
    s.wait_until(json!({ "self_muted": true }), json!({})).await;

    s.bob.put(&own, Value::Null).await.ok(204);
    s.wait_until(away(), json!({})).await;
    s.bob_says(false).await;
    s.wait_until(json!({}), json!({})).await;
    // Muting is not a break by itself.
    s.bob_says(true).await;
    s.wait_until(json!({ "self_muted": true }), json!({})).await;

    // It does not show while another device of his may be heard.
    s.bob.put(&own, Value::Null).await.ok(204);
    s.wait_until(away(), json!({})).await;
    let laptop = s.server.sign_in("bob").await;
    let people = [&s.bob, &s.cat, &laptop];
    let mut inside = Vec::new();
    for person in people {
        inside.push(device(person, json!([])).await);
    }
    s.media.set(json!({ (s.channel.as_str()): inside }));
    s.wait_until(json!({}), json!({})).await;
}

#[sqlx::test]
async fn nobody_can_raise_a_hand_without_end(db: PgPool) {
    let s = Scene::start(db).await;
    for _ in 0..10 {
        s.bob.put(&s.path("hand"), Value::Null).await.ok(204);
    }
    s.bob.put(&s.path("hand"), Value::Null).await.ok(429);
    // It can always go down.
    s.bob.delete(&s.path("hand")).await.ok(204);
    s.wait_until(json!({}), json!({})).await;
}

#[sqlx::test]
async fn an_old_break_never_comes_up_when_someone_mutes_later(db: PgPool) {
    let mut s = Scene::start(db).await;
    // He is back already when the server hears of his break.
    s.bob_says(false).await;
    s.bob.put(&s.path("break"), Value::Null).await.ok(204);
    tokio::time::sleep(std::time::Duration::from_secs(8)).await;
    s.bob_says(true).await;
    s.wait_until(json!({ "self_muted": true }), json!({})).await;
}
