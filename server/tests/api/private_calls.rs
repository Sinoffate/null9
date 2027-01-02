//! Calls in private conversations. How the keys of a call work is in `keys.rs`, and when it
//! stops ringing in `src/direct/ringing.rs`.

use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, Live, TestServer, text},
    direct::{Device, Setup, accept, count, next_of, setup, wait_until},
    keys::Phone,
    permissions::claims,
    presence::{Media, device},
};

/// Ann and Tess, who have a conversation that both accepted.
struct Pair {
    server: TestServer,
    ann: Client,
    tess: Client,
    anns: Device,
    hers: Device,
    id: String,
}

impl Pair {
    async fn on(setup: Setup) -> Self {
        let Setup { server, ann, tess, .. } = setup;
        let mut anns = Device::first(ann.clone()).await;
        let hers = Device::first(tess.clone()).await;
        let id = anns.pair_with(&tess).await;
        accept(&hers, &id).await;
        Self { server, ann, tess, anns, hers, id }
    }

    async fn start(db: PgPool) -> Self {
        Self::on(setup(db).await).await
    }

    /// The same, when Tess also has a computer.
    async fn with_two_devices(db: PgPool) -> (Self, Device) {
        let Setup { server, ann, tess, .. } = setup(db).await;
        let mut anns = Device::first(ann.clone()).await;
        let mut hers = Device::first(tess.clone()).await;
        let desk = hers.approve(server.sign_in("tess").await).await;
        let id = anns.pair_with(&tess).await;
        accept(&hers, &id).await;
        (Self { server, ann, tess, anns, hers, id }, desk)
    }

    fn path(&self, what: &str) -> String {
        format!("/conversations/{}/{what}", self.id)
    }
}

/// The next that a device hears of a call, which has to be in this state. A device that connects
/// just before a call can hear twice that it rings: as news, and with all that goes on.
async fn hears(live: &mut Live, state: &str) -> Value {
    loop {
        let call = next_of(live, "direct_call").await;
        if call["state"] == state {
            return call;
        }
        assert_eq!(call["state"], "ringing", "wanted {state}: {call}");
    }
}

/// Starts the call, alone.
async fn call(person: &Client, id: &str) -> Phone {
    let mut phone = Phone::private(person, id).await;
    phone.join().await;
    phone.create_group().await;
    phone
}

/// Lets a second one into it.
async fn answer(first: &mut Phone, second: &mut Phone) {
    second.join().await;
    first.commit().await;
    second.wait_for_welcome().await;
    for phone in [first, second] {
        assert_eq!(phone.hear_of("call_everyone_ready").await["epoch"], 1);
    }
}

/// Nothing about a call comes for a while.
async fn stays_quiet(live: &mut Live) {
    let news = tokio::time::timeout(Duration::from_millis(1500), next_of(live, "direct_call"));
    if let Ok(call) = news.await {
        panic!("heard of {call}");
    }
}

#[sqlx::test]
async fn a_call_rings_until_someone_answers_and_both_hear_how_it_goes(db: PgPool) {
    let p = Pair::start(db.clone()).await;
    let mut her_live = p.tess.live(json!({})).await;
    let mut ann_live = p.ann.live(json!({})).await;
    let mut anns = call(&p.ann, &p.id).await;
    let rings = hears(&mut her_live, "ringing").await;
    assert_eq!((&rings["conversation_id"], &rings["from"]), (&json!(p.id), &json!(p.ann.id)));
    assert!(rings["ends_at"].is_string() && rings["people"].is_null());
    assert_eq!(hears(&mut ann_live, "ringing").await, rings);
    // A device that connects now rings as well.
    assert_eq!(hears(&mut p.tess.live(json!({})).await, "ringing").await, rings);

    let mut hers = Phone::private(&p.tess, &p.id).await;
    answer(&mut anns, &mut hers).await;
    assert_eq!(anns.app.tag(), hers.app.tag());
    for live in [&mut her_live, &mut ann_live] {
        let answered = hears(live, "answered").await;
        assert_eq!(answered["call_id"], rings["call_id"]);
        let people = answered["people"].as_object().unwrap();
        assert!(people.contains_key(&p.ann.id) && people.contains_key(&p.tess.id));
    }
    // Nobody missed it.
    assert_eq!(count(&db, "direct_missed_calls").await, 0);

    // Each hears what the other does, also without the media server.
    let muted = json!({
        "type": "voice_state", "conversation_id": p.id, "muted": true, "deafened": false,
        "voice_effect": true,
    });
    hers.live.say(muted).await;
    let news = hears(&mut ann_live, "answered").await;
    assert_eq!(news["people"][&p.tess.id]["self_muted"], true);
    assert_eq!(news["people"][&p.tess.id]["voice_effect"], true);
    assert!(news["people"][&p.ann.id]["self_muted"].is_null());

    anns.leave().await;
    hers.leave().await;
    loop {
        let news = next_of(&mut ann_live, "direct_call").await;
        if news["state"] == "over" {
            assert_eq!(news["call_id"], rings["call_id"]);
            break;
        }
    }
    wait_until(async || count(&db, "direct_call_groups").await == 0).await;
}

#[sqlx::test]
async fn a_missed_call_waits_for_every_device(db: PgPool) {
    let (p, desk) = Pair::with_two_devices(db.clone()).await;
    let mut her_live = p.tess.live(json!({})).await;
    let mut anns = call(&p.ann, &p.id).await;
    let rings = hears(&mut her_live, "ringing").await;
    // Not while it rings.
    let have = json!({ "call_id": rings["call_id"] });
    p.tess.post(&p.path("call/have"), have.clone()).await.ok(204);
    anns.leave().await;
    let missed = hears(&mut her_live, "missed").await;
    assert_eq!((&missed["call_id"], &missed["from"]), (&rings["call_id"], &json!(p.ann.id)));

    // Again with each connection, until the device has stored it.
    assert_eq!(hears(&mut p.tess.live(json!({})).await, "missed").await, missed);
    p.tess.post(&p.path("call/have"), have).await.ok(204);
    stays_quiet(&mut p.tess.live(json!({})).await).await;
    assert_eq!(hears(&mut desk.client.live(json!({})).await, "missed").await, missed);
    assert_eq!(count(&db, "direct_missed_calls").await, 1);
    // The caller has nothing to fetch.
    stays_quiet(&mut p.ann.live(json!({})).await).await;
}

#[sqlx::test]
async fn declining_stops_every_device_and_leaves_no_missed_call(db: PgPool) {
    let (p, desk) = Pair::with_two_devices(db.clone()).await;
    let mut lives = [p.tess.live(json!({})).await, desk.client.live(json!({})).await];
    let mut ann_live = p.ann.live(json!({})).await;
    // Nothing rings yet.
    p.tess.post(&p.path("call/decline"), Value::Null).await.ok(204);
    let mut anns = call(&p.ann, &p.id).await;
    for live in &mut lives {
        hears(live, "ringing").await;
    }
    hears(&mut ann_live, "ringing").await;
    // The caller has nothing to decline.
    p.ann.post(&p.path("call/decline"), Value::Null).await.ok(204);
    p.tess.post(&p.path("call/decline"), Value::Null).await.ok(204);
    for live in &mut lives {
        hears(live, "over").await;
    }
    hears(&mut ann_live, "over").await;
    assert_eq!(count(&db, "direct_missed_calls").await, 0);
    anns.leave().await;
    stays_quiet(&mut lives[0]).await;
}

#[sqlx::test]
async fn some_calls_never_ring_and_the_caller_is_not_told(db: PgPool) {
    let Setup { server, ann, tess, .. } = setup(db.clone()).await;
    let mut desk = Device::first(ann.clone()).await;
    let hers = Device::first(tess.clone()).await;
    let id = desk.pair_with(&tess).await;
    // She hasn't accepted yet.
    let (mut her_live, mut ann_live) = (tess.live(json!({})).await, ann.live(json!({})).await);
    let mut anns = call(&ann, &id).await;
    hears(&mut ann_live, "ringing").await;
    stays_quiet(&mut her_live).await;
    assert_eq!(count(&db, "direct_missed_calls").await, 0);
    let path = format!("/conversations/{id}/call");
    tess.post(&path, Value::Null).await.ok(403);
    let mut early = Phone::private(&tess, &id).await;
    early.join().await;
    assert_eq!(early.hear_of("call_refused").await["code"], "forbidden");
    anns.leave().await;
    hears(&mut ann_live, "over").await;

    // "Do not disturb" counts as missed. So does a muted conversation.
    accept(&hers, &id).await;
    tess.put("/me/do-not-disturb", json!({ "on": true })).await.ok(204);
    let mut anns = call(&ann, &id).await;
    hears(&mut ann_live, "ringing").await;
    stays_quiet(&mut her_live).await;
    tess.post(&format!("/conversations/{id}/call/decline"), Value::Null).await.ok(204);
    stays_quiet(&mut ann_live).await;
    anns.leave().await;
    hears(&mut her_live, "missed").await;
    drop(server);
}

#[sqlx::test]
async fn only_devices_in_the_conversation_get_in(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (community, _) = ann.create_server().await;
    let tess = server.join(&ann, &community, "tess").await;
    let bob = server.join(&ann, &community, "bob").await;
    let mut p = Pair::on(Setup { server, id: community, ann, tess }).await;
    let bobs = Device::first(bob.clone()).await;
    // Tess at a computer that nobody has let in yet.
    let waiting = p.server.sign_in("tess").await;

    let mut anns = call(&p.ann, &p.id).await;
    for (stranger, status) in [(&bob, 404), (&waiting, 403)] {
        for what in ["call", "share", "share-voice", "watch"] {
            stranger.post(&p.path(what), Value::Null).await.ok(status);
        }
        stranger.post(&p.path("call/decline"), Value::Null).await.ok(404);
        let mut phone = Phone::private(stranger, &p.id).await;
        phone.join().await;
        assert_eq!(phone.hear_of("call_refused").await["code"], "forbidden");
        phone.group = json!(uuid::Uuid::new_v4());
        phone.say("call_resume", json!({ "epoch": 1, "confirmation_tag": "AA==" })).await;
        assert_eq!(phone.hear_of("call_ended").await["reason"], "removed");
        // Nor by calling it a channel.
        let mut phone = Phone::new(stranger, &p.id).await;
        phone.join().await;
        assert_eq!(phone.hear_of("call_refused").await["code"], "forbidden");
    }
    // Nobody calls themselves.
    let own = &p.anns.own;
    p.ann.post(&format!("/conversations/{own}/call"), Value::Null).await.ok(404);
    let mut alone = Phone::private(&p.ann, own).await;
    alone.join().await;
    assert_eq!(alone.hear_of("call_refused").await["code"], "forbidden");
    drop(bobs);

    let mut hers = Phone::private(&p.tess, &p.id).await;
    answer(&mut anns, &mut hers).await;
    let token = p.tess.post(&p.path("call"), Value::Null).await.ok(200);
    let rights = json!({
        "room": p.id, "roomJoin": true, "canSubscribe": true, "canPublish": true,
        "canPublishData": false,
        "canPublishSources": ["microphone", "camera", "screen_share", "screen_share_audio"],
    });
    assert_eq!(claims(&token)["video"], rights);
    p.tess.post(&p.path("share"), Value::Null).await.ok(200);
    p.tess.post(&p.path("share-voice"), Value::Null).await.ok(409);
    p.tess.post(&p.path("watch"), Value::Null).await.ok(409);

    // The media server keeps those who may be there, and nobody else.
    let mut sends = [device(&p.ann, json!([])).await, device(&p.tess, json!([])).await];
    for one in &mut sends {
        one["permission"] = json!({
            "can_subscribe": true, "can_publish": true,
            "can_publish_sources": ["MICROPHONE", "CAMERA", "SCREEN_SHARE", "SCREEN_SHARE_AUDIO"],
        });
    }
    let intruder = device(&bob, json!([])).await;
    media.set(json!({ (p.id.as_str()): [sends[0], sends[1], intruder] }));
    media.wait_for(&p.id, &[&sends[0], &sends[1]]).await;
    tokio::time::sleep(Duration::from_millis(2500)).await;
    media.wait_for(&p.id, &[&sends[0], &sends[1]]).await;

    // Whoever leaves the conversation is out of its call.
    let id = p.id.clone();
    p.hers.sync(&id).await;
    p.hers.leave(&id).await.ok(200);
    assert_eq!(hers.hear_of("call_ended").await["reason"], "removed");
    // A pair is over for both then.
    media.wait_for(&p.id, &[]).await;
}

/// As in a channel, so that the sound of a check is never for the call.
#[sqlx::test]
async fn joining_a_call_ends_a_sound_check(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let tess = server.join(&ann, &id, "tess").await;
    let p = Pair::on(Setup { server, id, ann, tess }).await;
    p.ann.post("/me/sound-check", Value::Null).await.ok(200);
    p.ann.post(&p.path("call"), Value::Null).await.ok(200);
    media.wait_for_rooms(&[]).await;
}

#[sqlx::test]
async fn a_removal_changes_the_keys_of_a_group_call(db: PgPool) {
    let Setup { server, id: community, ann, tess } = setup(db.clone()).await;
    let bob = server.join(&ann, &community, "bob").await;
    let mut anns = Device::first(ann.clone()).await;
    let (hers, his) = (Device::first(tess.clone()).await, Device::first(bob.clone()).await);
    let id = text(&anns.write_to("group", &[&tess, &bob]).await.ok(201)["id"]);
    accept(&hers, &id).await;
    accept(&his, &id).await;
    let mut her_live = tess.live(json!({})).await;

    let mut first = call(&ann, &id).await;
    hears(&mut her_live, "ringing").await;
    let mut second = Phone::private(&bob, &id).await;
    answer(&mut first, &mut second).await;
    // It stops everywhere, and nobody missed it.
    hears(&mut her_live, "answered").await;
    assert_eq!(count(&db, "direct_missed_calls").await, 0);

    // Ann takes him out of the conversation.
    let mut commit = anns.commit(&id, &json!([]), &[his.me]);
    commit["taken_out"] = json!([bob.id]);
    anns.send_commit(&id, commit).await.ok(200);
    assert_eq!(second.hear_of("call_ended").await["reason"], "removed");
    first.commit().await;
    assert_eq!(first.hear_of("call_everyone_ready").await["epoch"], 2);
    assert_ne!(first.app.tag(), second.app.tag());
    second.join().await;
    assert_eq!(second.hear_of("call_refused").await["code"], "forbidden");
    bob.post(&format!("/conversations/{id}/call"), Value::Null).await.ok(404);
}

#[sqlx::test]
async fn a_block_ends_the_call_of_two(db: PgPool) {
    let p = Pair::start(db.clone()).await;
    let mut anns = call(&p.ann, &p.id).await;
    let mut hers = Phone::private(&p.tess, &p.id).await;
    answer(&mut anns, &mut hers).await;
    p.tess.put(&format!("/me/blocks/{}", p.ann.id), Value::Null).await.ok(204);
    for phone in [&mut anns, &mut hers] {
        loop {
            let news = phone.hear().await;
            if news["type"] == "call_ended" {
                assert_eq!(news["reason"], "removed");
                break;
            }
        }
    }
    let refused = p.ann.post(&p.path("call"), Value::Null).await.ok(403);
    assert_eq!(refused["error"]["code"], "not_reachable");
    wait_until(async || count(&db, "direct_call_groups").await == 0).await;
}

#[sqlx::test]
async fn a_restart_does_not_end_a_call(db: PgPool) {
    let mut p = Pair::start(db.clone()).await;
    let mut anns = call(&p.ann, &p.id).await;
    let mut hers = Phone::private(&p.tess, &p.id).await;
    answer(&mut anns, &mut hers).await;
    p.server.stop().await;
    let server = TestServer::start(db).await;
    let (ann, tess) = (p.ann.on(&server), p.tess.on(&server));
    (anns.live, hers.live) = (ann.live(json!({})).await, tess.live(json!({})).await);
    for phone in [&mut anns, &mut hers] {
        phone.resume().await;
        assert_eq!(phone.hear_of("call_resumed").await["epoch"], 1);
    }
    let mut her_live = tess.live(json!({})).await;
    assert_eq!(next_of(&mut her_live, "direct_call").await["state"], "answered");
    anns.leave().await;
    hers.leave().await;
    while next_of(&mut her_live, "direct_call").await["state"] != "over" {}
}

#[sqlx::test]
async fn a_restart_while_it_rings_makes_it_a_missed_call(db: PgPool) {
    let mut p = Pair::start(db.clone()).await;
    let anns = call(&p.ann, &p.id).await;
    hears(&mut p.tess.live(json!({})).await, "ringing").await;
    p.server.stop().await;
    drop(anns);
    let server = TestServer::start(db).await;
    let tess = p.tess.on(&server);
    let is_told = async || {
        let mut live = tess.live(json!({})).await;
        let told = tokio::time::timeout(Duration::from_secs(1), next_of(&mut live, "direct_call"));
        told.await.is_ok_and(|call| call["state"] == "missed")
    };
    wait_until(is_told).await;
}

#[sqlx::test]
async fn a_phone_rings_at_once_and_shows_what_was_missed(db: PgPool) {
    let p = Pair::start(db).await;
    let mut phone = p.tess.quiet().await;
    assert_eq!(phone.next().await, json!({ "notices": [] }));
    let mut anns = call(&p.ann, &p.id).await;
    // Sooner than the 3 seconds that everything else waits.
    let told = tokio::time::timeout(Duration::from_millis(1500), phone.next()).await.unwrap();
    let rings = &told["calls"][0];
    assert_eq!(
        (&rings["from_name"], &rings["state"], &rings["kind"], &rings["conversation_id"]),
        (&json!("ann"), &json!("ringing"), &json!("pair"), &json!(p.id))
    );
    assert!(rings["ends_at"].is_string());
    anns.leave().await;
    let told = phone.next().await;
    assert_eq!(told["calls"][0]["state"], "missed");
    assert!(told["calls"][0]["ends_at"].is_null());
    // She opens the conversation on any device.
    p.tess.put(&p.path("read"), json!({ "number": 0 })).await.ok(204);
    assert_eq!(phone.next().await, json!({ "notices": [] }));
    // The device still has to store it.
    hears(&mut p.tess.live(json!({})).await, "missed").await;
}

#[sqlx::test]
async fn nobody_can_ring_someone_over_and_over(db: PgPool) {
    let p = Pair::start(db).await;
    let mut anns = Phone::private(&p.ann, &p.id).await;
    for _ in 0..5 {
        anns.join().await;
        anns.create_group().await;
        anns.leave().await;
    }
    anns.join().await;
    assert_eq!(anns.hear_of("call_refused").await["code"], "slow_down");
}
