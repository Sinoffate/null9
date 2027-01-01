//! Predictions over real connections. Who gets which points, and when everyone gets theirs
//! back, is tested in `src/predictions.rs` and `src/predictions/rules.rs`.

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, Live, TestServer, text},
    keys::Phone,
    watch::End,
};

/// Ann owns the server and is not in the call. Bob made the call, and Cat joined it.
struct Scene {
    server: TestServer,
    ann: Client,
    bob: Client,
    cat: Client,
    id: String,
    channel: String,
    bobs: Phone,
    cats: Phone,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let channel = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        let mut bobs = Phone::new(&bob, &channel).await;
        bobs.join().await;
        bobs.create_group().await;
        let mut cats = Phone::new(&cat, &channel).await;
        cats.join().await;
        bobs.commit().await;
        cats.wait_for_welcome().await;
        bobs.wait_for("call_everyone_ready").await;
        cats.wait_for("call_everyone_ready").await;
        Self { server, ann, bob, cat, id, channel, bobs, cats }
    }

    fn path(&self) -> String {
        format!("/channels/{}/predictions", self.channel)
    }

    /// Answers with the path of the new one.
    async fn ask(&self, person: &Client, more: Value) -> String {
        let made = person.post(&self.path(), question(more)).await.ok(201);
        format!("{}/{}", self.path(), text(&made["id"]))
    }

    async fn deny(&self, person: &Client, permissions: Value) {
        let path = format!("/channels/{}/overrides/members/{}", self.channel, person.id);
        self.ann.put(&path, json!({ "deny": permissions })).await.ok(204);
    }
}

fn question(mut more: Value) -> Value {
    more["question"] = json!("Who wins?");
    more["answers"] = json!(["Red", "Blue"]);
    more
}

fn on(answer: usize, points: u64) -> Value {
    json!({ "answer": answer, "points": points })
}

async fn hear(live: &mut Live) -> Value {
    loop {
        let message = live.next().await;
        if message["type"] == "prediction_changed" {
            return message;
        }
    }
}

/// Reads up to the new name of the server, and fails if there was news about a prediction.
async fn hears_nothing(live: &mut Live) {
    loop {
        let message = live.next().await;
        assert_ne!(message["type"], "prediction_changed", "{message}");
        if message["kind"] == "server_updated" {
            break;
        }
    }
}

#[sqlx::test]
async fn people_in_a_call_guess_and_share_the_points(db: PgPool) {
    let mut s = Scene::start(db).await;
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_predictions"], true);
    assert_eq!(s.bob.get(&s.path()).await.ok(200), json!([]));
    let path = s.ask(&s.bob, json!({ "seconds": 60 })).await;
    let told = hear(&mut s.cats.live).await;
    assert_eq!((&told["server_id"], &told["channel_id"]), (&json!(s.id), &json!(s.channel)));
    let seen = &told["prediction"];
    assert_eq!((&seen["started_by"], &seen["question"]), (&json!(s.bob.id), &json!("Who wins?")));
    assert_eq!((&seen["in_call"], &seen["points"]), (&json!(true), &json!(100)));
    assert!((50..=60).contains(&seen["seconds_left"].as_u64().unwrap()), "{seen}");
    let mut before = hear(&mut s.bobs.live).await;

    s.cat.put(&format!("{path}/guess"), on(1, 30)).await.ok(204);
    let cats = hear(&mut s.cats.live).await;
    assert_eq!(cats["prediction"]["own"], json!({ "answer": 1, "points": 30 }));
    // Whoever asked learns only that someone guessed.
    let mut bobs = hear(&mut s.bobs.live).await;
    assert_eq!(bobs["prediction"]["guessed"], 1);
    for message in [&mut before, &mut bobs] {
        let seen = message["prediction"].as_object_mut().unwrap();
        seen.remove("seconds_left").unwrap();
        seen.remove("guessed").unwrap();
    }
    assert_eq!(bobs, before);
    // Someone who changes their mind hears of it alone.
    s.cat.put(&format!("{path}/guess"), on(0, 100)).await.ok(204);
    let cats = hear(&mut s.cats.live).await;
    assert_eq!(
        (&cats["prediction"]["points"], &cats["prediction"]["guessed"]),
        (&json!(0), &json!(1))
    );
    s.ann.patch(&format!("/servers/{}", s.id), json!({ "name": "Next" })).await.ok(204);
    hears_nothing(&mut s.bobs.live).await;

    s.bob.put(&format!("{path}/guess"), on(0, 10)).await.ok(403);
    s.cat.put(&format!("{path}/guess"), on(0, 101)).await.ok(409);
    s.cat.put(&format!("{path}/guess"), on(2, 1)).await.ok(400);
    s.cat.put(&format!("{path}/guess"), json!({ "answer": 0, "points": -5 })).await.ok(400);
    // Only whoever asked closes it and says what happened.
    s.cat.post(&format!("{path}/close"), Value::Null).await.ok(403);
    s.bob.post(&format!("{path}/result"), json!({ "answer": 0 })).await.ok(409);
    s.bob.post(&format!("{path}/close"), Value::Null).await.ok(204);
    s.bob.post(&format!("{path}/close"), Value::Null).await.ok(204);
    let closed = hear(&mut s.bobs.live).await;
    let sums = json!({ "text": "Red", "points": 100, "people": 1 });
    assert_eq!(closed["prediction"]["answers"][0], sums);
    assert!(!closed.to_string().contains(&s.cat.id));
    s.cat.put(&format!("{path}/guess"), on(1, 1)).await.ok(409);
    s.cat.post(&format!("{path}/result"), json!({ "answer": 0 })).await.ok(403);
    s.bob.post(&format!("{path}/result"), json!({ "answer": 1 })).await.ok(204);
    let ended = hear(&mut s.bobs.live).await["prediction"]["ended"].take();
    let best = json!([{ "user_id": s.cat.id, "gained": 0 }]);
    let settled =
        json!({ "why": "settled", "by": s.bob.id, "right": 1, "returned": true, "best": best });
    assert_eq!(ended, settled);
    assert_eq!(s.bob.get(&s.path()).await.ok(200), json!([]));
    s.bob.post(&format!("{path}/result"), json!({ "answer": 0 })).await.ok(409);
}

#[sqlx::test]
async fn nobody_outside_the_call_learns_of_it_or_guesses(db: PgPool) {
    let s = Scene::start(db).await;
    let other = s.server.sign_in("cat").await;
    let mut outside = [s.ann.live(json!({})).await, other.live(json!({})).await];
    for live in &mut outside {
        live.next_of("ready").await;
    }
    s.ann.post(&s.path(), question(json!({}))).await.ok(409);
    let path = s.ask(&s.bob, json!({})).await;
    for person in [&s.ann, &other] {
        assert_eq!(person.get(&s.path()).await.ok(200), json!([]));
        person.put(&format!("{path}/guess"), on(0, 10)).await.ok(409);
    }
    // Whoever asked can end it from any device.
    let bobs = s.server.sign_in("bob").await;
    assert_eq!(bobs.get(&s.path()).await.ok(200)[0]["guessed"], 0);
    // Someone who can't see the channel does not even learn that it is there.
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    s.deny(&dan, json!(["view_channel"])).await;
    dan.get(&s.path()).await.ok(404);
    dan.post(&s.path(), question(json!({}))).await.ok(404);
    dan.put(&format!("{path}/guess"), on(0, 10)).await.ok(404);
    dan.delete(&path).await.ok(404);
    s.cat.put(&format!("{path}/guess"), on(0, 10)).await.ok(204);

    // Neither through another channel.
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let mut channels = details["channels"].as_array().unwrap().iter();
    let lobby = text(&channels.find(|one| one["kind"] == "text").unwrap()["id"]);
    let id = path.rsplit('/').next().unwrap();
    s.bob.post(&format!("/channels/{lobby}/predictions/{id}/close"), Value::Null).await.ok(409);
    s.bob.delete(&format!("/channels/{lobby}/predictions/{id}")).await.ok(204);
    assert_eq!(s.cat.get(&s.path()).await.ok(200)[0]["closed"], false);

    s.ann.patch(&format!("/servers/{}", s.id), json!({ "name": "Last" })).await.ok(204);
    for live in &mut outside {
        hears_nothing(live).await;
    }
}

#[sqlx::test]
async fn it_takes_the_right_to_write_there(db: PgPool) {
    let s = Scene::start(db).await;
    let path = s.ask(&s.bob, json!({})).await;
    s.deny(&s.cat, json!(["send_messages"])).await;
    // They see it all the same.
    assert_eq!(s.cat.get(&s.path()).await.ok(200)[0]["question"], "Who wins?");
    s.cat.put(&format!("{path}/guess"), on(0, 10)).await.ok(403);
    s.cat.delete(&path).await.ok(403);
    // One at a time, also after a guess.
    s.bob.post(&s.path(), question(json!({}))).await.ok(409);
    s.bob.delete(&path).await.ok(204);
    s.bob.delete(&path).await.ok(204);
    s.cat.post(&s.path(), question(json!({}))).await.ok(403);

    s.deny(&s.cat, json!([])).await;
    let path = s.ask(&s.bob, json!({})).await;
    s.cat.put(&format!("{path}/guess"), on(0, 70)).await.ok(204);
    // Ann may move people, and need not be in the call.
    s.ann.delete(&path).await.ok(204);
    let path = s.ask(&s.bob, json!({})).await;
    let seen = s.cat.get(&s.path()).await.ok(200)[0].take();
    assert_eq!((&seen["points"], &seen["own"]), (&json!(100), &Value::Null));
    s.bob.delete(&path).await.ok(204);

    for wrong in [
        json!({ "question": "", "answers": ["1", "2"] }),
        json!({ "question": "Who?", "answers": ["1"] }),
        json!({ "question": "Who?", "answers": ["1", "2"], "seconds": 5 }),
    ] {
        s.bob.post(&s.path(), wrong).await.ok(400);
    }
}

#[sqlx::test]
async fn it_ends_with_the_call(db: PgPool) {
    let mut s = Scene::start(db).await;
    let path = s.ask(&s.bob, json!({})).await;
    s.bobs.leave().await;
    let mut seen = hear(&mut s.cats.live).await;
    while seen["prediction"]["away_seconds_left"].is_null() {
        seen = hear(&mut s.cats.live).await;
    }
    s.cat.put(&format!("{path}/guess"), on(0, 10)).await.ok(204);
    s.cats.leave().await;
    while s.bob.get(&s.path()).await.ok(200) != json!([]) {
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    }
}

#[sqlx::test]
async fn people_who_only_watch_a_stream_can_guess(db: PgPool) {
    let mut s = Scene::start(db).await;
    let [dan, eve] =
        [s.server.join(&s.ann, &s.id, "dan").await, s.server.join(&s.ann, &s.id, "eve").await];
    let body = json!({ "title": "", "nonce": Uuid::new_v4() });
    let streams = format!("/channels/{}/streams", s.channel);
    let stream = dan.post(&streams, body).await.ok(201)["id"].take();
    let mut sharer = End::new(&dan, dan.live(json!({})).await).await;
    sharer.start_with(&s.channel, json!({ "stream_id": stream, "outside": true })).await;
    sharer.hear_of("watch_started").await;
    let mut viewer = End::new(&eve, eve.live(json!({})).await).await;
    viewer.ask(&sharer.group).await;
    sharer.let_in().await;
    // Being let in is not enough. The keys are.
    let own = question(json!({ "stream_id": stream }));
    s.bob.post(&s.path(), own.clone()).await.ok(409);
    dan.post(&s.path(), question(json!({}))).await.ok(409);
    let made = dan.post(&s.path(), own).await.ok(201);
    assert_eq!((&made["stream_id"], &made["in_call"]), (&stream, &json!(false)));
    let path = format!("{}/{}", s.path(), text(&made["id"]));
    assert_eq!(eve.get(&s.path()).await.ok(200), json!([]));
    eve.put(&format!("{path}/guess"), on(0, 10)).await.ok(409);
    sharer.commit(false).await;
    viewer.welcome(&sharer).await;

    // The call has a prediction of its own, and neither side learns of the other's.
    let calls = s.ask(&s.bob, json!({})).await;
    let seen = eve.get(&s.path()).await.ok(200);
    assert_eq!((seen.as_array().unwrap().len(), &seen[0]["id"]), (1, &made["id"]));
    eve.put(&format!("{calls}/guess"), on(0, 10)).await.ok(409);
    s.cat.put(&format!("{path}/guess"), on(0, 10)).await.ok(409);
    s.deny(&eve, json!(["send_messages"])).await;
    eve.put(&format!("{path}/guess"), on(0, 10)).await.ok(403);
    s.deny(&eve, json!([])).await;
    eve.put(&format!("{path}/guess"), on(0, 10)).await.ok(204);
    assert_eq!(hear(&mut viewer.live).await["prediction"]["points"], 90);
    let dans = hear(&mut sharer.live).await["prediction"].take();
    assert_eq!((&dans["guessed"], &dans["own"]), (&json!(1), &Value::Null));
    // It gives them nothing in the call.
    eve.post(&format!("/channels/{}/round/ready-check", s.channel), Value::Null).await.ok(409);
    s.ann.patch(&format!("/servers/{}", s.id), json!({ "name": "Next" })).await.ok(204);
    loop {
        let message = s.cats.live.next().await;
        assert_ne!(message["prediction"]["id"], made["id"], "{message}");
        if message["kind"] == "server_updated" {
            break;
        }
    }

    dan.post(&format!("/streams/{}/end", text(&stream)), Value::Null).await.ok(204);
    while dan.get(&s.path()).await.ok(200) != json!([]) {
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    }
    s.bob.delete(&calls).await.ok(204);
}

#[sqlx::test]
async fn one_can_be_for_the_call_and_the_stream(db: PgPool) {
    let mut s = Scene::start(db).await;
    let eve = s.server.join(&s.ann, &s.id, "eve").await;
    let body = json!({ "title": "", "nonce": Uuid::new_v4() });
    let streams = format!("/channels/{}/streams", s.channel);
    let stream = s.bob.post(&streams, body).await.ok(201)["id"].take();
    let mut sharer = End::new(&s.bob, s.bob.live(json!({})).await).await;
    sharer.start_with(&s.channel, json!({ "stream_id": stream, "outside": true })).await;
    sharer.hear_of("watch_started").await;
    let mut viewer = End::new(&eve, eve.live(json!({})).await).await;
    viewer.ask(&sharer.group).await;
    sharer.let_in().await;
    sharer.commit(false).await;
    viewer.welcome(&sharer).await;

    let made = s.bob.post(&s.path(), question(json!({ "stream_id": stream }))).await.ok(201);
    assert_eq!(made["in_call"], true);
    let path = format!("{}/{}", s.path(), text(&made["id"]));
    for (person, live, answer) in [(&s.cat, &mut s.cats.live, 0), (&eve, &mut viewer.live, 1)] {
        assert_eq!(hear(live).await["prediction"]["id"], made["id"]);
        person.put(&format!("{path}/guess"), on(answer, 40)).await.ok(204);
    }
    s.bob.post(&format!("{path}/close"), Value::Null).await.ok(204);
    s.bob.post(&format!("{path}/result"), json!({ "answer": 1 })).await.ok(204);
    for (live, points) in [(&mut s.cats.live, 60), (&mut viewer.live, 140)] {
        let mut last = hear(live).await;
        while last["prediction"]["ended"].is_null() {
            last = hear(live).await;
        }
        assert_eq!(last["prediction"]["points"], points);
        assert_eq!(last["prediction"]["ended"]["best"][0]["user_id"], json!(eve.id));
    }

    // Once the stream is over, so is a prediction for its viewers.
    let path = s.bob.post(&s.path(), question(json!({ "stream_id": stream }))).await.ok(201);
    hear(&mut s.cats.live).await;
    s.bob.post(&format!("/streams/{}/end", text(&stream)), Value::Null).await.ok(204);
    let ended = hear(&mut s.cats.live).await["prediction"].take();
    assert_eq!((&ended["id"], &ended["ended"]["why"]), (&path["id"], &json!("stream_ended")));
}
