use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;
use tokio::time;
use uuid::Uuid;

use crate::{
    common::{Client, TestServer},
    keys::Phone,
    presence::{Media, device},
};

/// Ann and Bob are in a call. Ann owns the server.
struct Scene {
    media: Media,
    server: TestServer,
    ann: Client,
    bob: Client,
    id: String,
    channel: String,
    anns: Phone,
    bobs: Phone,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let channel = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let mut anns = Phone::new(&ann, &channel).await;
        anns.join().await;
        anns.create_group().await;
        let mut bobs = Phone::new(&bob, &channel).await;
        bobs.join().await;
        anns.commit().await;
        bobs.wait_for_welcome().await;
        Self { media, server, ann, bob, id, channel, anns, bobs }
    }
}

/// Starts a recording by Ann, and waits until her app may go on.
async fn record(phone: &mut Phone) -> String {
    let id = Uuid::new_v4().to_string();
    phone.say("call_record", json!({ "recording_id": id })).await;
    assert_eq!(phone.wait_for("call_record_seen").await["seen"], json!([]));
    id
}

fn signs(phone: &Phone, id: &str) -> Value {
    let (user, session) = phone.identity.split_once(':').unwrap();
    json!([{ "recording_id": id, "user_id": user, "session_id": session }])
}

async fn saw(phone: &mut Phone, id: &str) {
    phone.say("call_record_seen", json!({ "recording_id": id })).await;
}

async fn refusal(phone: &mut Phone, about: &str) -> Value {
    let refused = phone.wait_for("call_refused").await;
    assert_eq!(refused["about"], about);
    refused["code"].clone()
}

#[sqlx::test]
async fn everyone_is_told_and_the_recorder_learns_who_shows_the_sign(db: PgPool) {
    let mut s = Scene::start(db).await;
    let id = record(&mut s.anns).await;
    let sign = signs(&s.anns, &id);
    assert_eq!(s.bobs.wait_for("call_recordings").await["recordings"], sign);
    saw(&mut s.bobs, &id).await;
    let seen = json!([s.bobs.identity]);
    assert_eq!(s.anns.wait_for("call_record_seen").await["seen"], seen);
    // It says so again whenever her app says that it still records.
    s.anns.say("call_record", json!({ "recording_id": id })).await;
    assert_eq!(s.anns.wait_for("call_record_seen").await["seen"], seen);

    // Bob can't end or take over what Ann started.
    s.bobs.say("call_record_stop", json!({ "recording_id": id })).await;
    s.bobs.say("call_record", json!({ "recording_id": id })).await;
    assert_eq!(refusal(&mut s.bobs, "call_record").await, "invalid");
    // Both can record at once.
    let bobs = record(&mut s.bobs).await;
    s.anns.say("call_record_stop", json!({ "recording_id": id })).await;
    loop {
        let recordings = s.bobs.wait_for("call_recordings").await["recordings"].clone();
        if recordings == signs(&s.bobs, &bobs) {
            break;
        }
    }
}

#[sqlx::test]
async fn someone_who_joins_sees_the_sign_before_they_get_keys(db: PgPool) {
    let mut s = Scene::start(db).await;
    let id = record(&mut s.anns).await;
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    let mut cats = Phone::new(&cat, &s.channel).await;
    // Nothing is accepted from someone outside the call.
    saw(&mut cats, &id).await;
    assert_eq!(refusal(&mut cats, "call_record_seen").await, "not_in_call");
    cats.join().await;
    let first = loop {
        let message = cats.live.next().await;
        if message["type"].as_str().is_some_and(|kind| kind.starts_with("call_")) {
            break message;
        }
    };
    assert_eq!(first["type"], "call_recordings");
    assert_eq!(first["recordings"], signs(&s.anns, &id));
    saw(&mut cats, &id).await;
    let seen = json!([cats.identity]);
    assert_eq!(s.anns.wait_for("call_record_seen").await["seen"], seen);

    // An app that joins again was closed, and has to show it again.
    cats.join().await;
    assert_eq!(s.anns.wait_for("call_record_seen").await["seen"], json!([]));
    assert_eq!(cats.wait_for("call_recordings").await["recordings"], signs(&s.anns, &id));
    saw(&mut cats, &id).await;
    assert_eq!(s.anns.wait_for("call_record_seen").await["seen"], seen);
    cats.leave().await;
    assert_eq!(s.anns.wait_for("call_record_seen").await["seen"], json!([]));
}

#[sqlx::test]
async fn a_recording_that_ends_while_someone_joins_leaves_no_sign(db: PgPool) {
    let mut s = Scene::start(db).await;
    let id = record(&mut s.bobs).await;
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    let mut cats = Phone::new(&cat, &s.channel).await;
    cats.join().await;
    cats.wait_for("call_recordings").await;
    saw(&mut cats, &id).await;
    let seen = json!([cats.identity]);
    assert_eq!(s.bobs.wait_for("call_record_seen").await["seen"], seen);

    // While the server can't save Ann's commit, nobody else gets into the call.
    let mut lock = s.server.db.begin().await.unwrap();
    sqlx::query("SELECT 1 FROM call_groups FOR UPDATE").fetch_one(&mut *lock).await.unwrap();
    let meanwhile = async {
        let is_held = "SELECT count(*) > 0 FROM pg_stat_activity
             WHERE datname = current_database() AND wait_event_type = 'Lock'";
        while !sqlx::query_scalar::<_, bool>(is_held).fetch_one(&s.server.db).await.unwrap() {
            time::sleep(Duration::from_millis(10)).await;
        }
        // Cat joins on a new connection. Once the list is empty, that one was told of Bob.
        cats.live = cat.live(json!({})).await;
        cats.join().await;
        assert_eq!(s.bobs.wait_for("call_record_seen").await["seen"], json!([]));
        s.bobs.say("call_record_stop", json!({ "recording_id": id })).await;
        while s.bobs.wait_for("call_recordings").await["recordings"] != json!([]) {}
        lock.rollback().await.unwrap();
    };
    s.anns.wait_for("call_everyone_ready").await;
    let both = async { tokio::join!(s.anns.commit(), meanwhile) };
    time::timeout(Duration::from_secs(20), both).await.unwrap();
    assert_eq!(cats.wait_for("call_recordings").await["recordings"], signs(&s.bobs, &id));
    let ended = time::timeout(Duration::from_secs(5), cats.wait_for("call_recordings"));
    assert_eq!(ended.await.unwrap()["recordings"], json!([]));
}

#[sqlx::test]
async fn a_recording_ends_with_the_connection_and_the_call(db: PgPool) {
    let mut s = Scene::start(db).await;
    record(&mut s.anns).await;
    s.bobs.wait_for("call_recordings").await;
    // Her connection breaks, and she comes back. That does not start it again.
    s.anns.live = s.ann.live(json!({})).await;
    assert_eq!(s.bobs.wait_for("call_recordings").await["recordings"], json!([]));
    s.anns.resume().await;
    assert_eq!(s.anns.wait_for("call_recordings").await["recordings"], json!([]));
    s.anns.wait_for("call_resumed").await;

    record(&mut s.anns).await;
    s.bobs.wait_for("call_recordings").await;
    s.anns.leave().await;
    assert_eq!(s.bobs.wait_for("call_recordings").await["recordings"], json!([]));
    s.anns.say("call_record", json!({ "recording_id": Uuid::new_v4() })).await;
    assert_eq!(refusal(&mut s.anns, "call_record").await, "not_in_call");
}

#[sqlx::test]
async fn a_recording_ends_when_its_app_goes_quiet(db: PgPool) {
    let mut s = Scene::start(db).await;
    record(&mut s.anns).await;
    s.bobs.wait_for("call_recordings").await;
    let ended = time::timeout(Duration::from_secs(25), s.bobs.wait_for("call_recordings"));
    assert_eq!(ended.await.unwrap()["recordings"], json!([]));
}

#[sqlx::test]
async fn the_owner_can_ask_people_not_to_record(db: PgPool) {
    let mut s = Scene::start(db).await;
    let path = format!("/servers/{}", s.id);
    let allowed =
        async |person: &Client| person.get(&path).await.ok(200)["recording_allowed"].clone();
    assert_eq!(allowed(&s.bob).await, true);
    record(&mut s.anns).await;
    s.bobs.wait_for("call_recordings").await;

    s.bob.patch(&path, json!({ "recording_allowed": false })).await.ok(403);
    s.ann.patch(&path, json!({ "recording_allowed": false })).await.ok(204);
    assert_eq!(allowed(&s.bob).await, false);
    // One that goes on ends, also the owner's own.
    assert_eq!(s.bobs.wait_for("call_recordings").await["recordings"], json!([]));
    s.anns.say("call_record", json!({ "recording_id": Uuid::new_v4() })).await;
    assert_eq!(refusal(&mut s.anns, "call_record").await, "forbidden");

    // Other changes leave it alone.
    s.ann.patch(&path, json!({ "name": "New name" })).await.ok(204);
    assert_eq!(allowed(&s.bob).await, false);
    let log = s.ann.get(&format!("{path}/log")).await.ok(200);
    let change = json!({ "recording_allowed": { "from": true, "to": false } });
    assert!(log.to_string().contains(&change.to_string()[1..change.to_string().len() - 1]));
    s.ann.patch(&path, json!({ "recording_allowed": true })).await.ok(204);
    record(&mut s.anns).await;
}

#[sqlx::test]
async fn people_outside_the_call_see_who_records(db: PgPool) {
    let mut s = Scene::start(db).await;
    s.media.set(json!({ (s.channel.as_str()): [device(&s.ann, json!([])).await] }));
    record(&mut s.anns).await;
    let ann = json!({ "sharing_screen": false, "muted": false, "being_removed": false,
        "priority": false, "recording": true });
    let calls = json!({ (s.channel.as_str()): { (s.ann.id.as_str()): ann } });
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    let mut live = cat.live(json!({})).await;
    live.wait_for_presence(&s.id, &[&s.ann, &s.bob, &cat], calls).await;
}

#[sqlx::test]
async fn recording_takes_a_permission_and_ends_without_it(db: PgPool) {
    let mut s = Scene::start(db).await;
    let set = async |deny: Value| {
        let path = format!("/channels/{}/overrides/members/{}", s.channel, s.bob.id);
        s.ann.put(&path, json!({ "deny": deny, "knows_parts": true })).await.ok(204);
    };
    let anns = record(&mut s.anns).await;
    s.bobs.wait_for("call_recordings").await;
    record(&mut s.bobs).await;
    s.anns.wait_for("call_recordings").await;
    set(json!(["record_calls"])).await;
    // Only his ends.
    loop {
        let recordings = s.anns.wait_for("call_recordings").await["recordings"].clone();
        if recordings == signs(&s.anns, &anns) {
            break;
        }
    }
    s.bobs.say("call_record", json!({ "recording_id": Uuid::new_v4() })).await;
    assert_eq!(refusal(&mut s.bobs, "call_record").await, "forbidden");
    set(json!([])).await;
    record(&mut s.bobs).await;
}
