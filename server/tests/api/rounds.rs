//! Ready checks and wheels over real connections. How they end is tested in `src/rounds.rs`.

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, TestServer, text},
    keys::Phone,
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
        let cats = joined(&mut bobs, &cat, &channel).await;
        Self { server, ann, bob, cat, id, channel, bobs, cats }
    }

    fn path(&self, what: &str) -> String {
        format!("/channels/{}/round{what}", self.channel)
    }

    /// Answers with the path of the new round.
    async fn ask(&self, person: &Client) -> String {
        let round = person.post(&self.path("/ready-check"), Value::Null).await.ok(201);
        self.path(&format!("s/{}", text(&round["id"])))
    }
}

async fn joined(host: &mut Phone, person: &Client, channel: &str) -> Phone {
    let mut phone = Phone::new(person, channel).await;
    phone.join().await;
    host.commit().await;
    phone.wait_for_welcome().await;
    host.wait_for("call_everyone_ready").await;
    phone.wait_for("call_everyone_ready").await;
    phone
}

/// Who is ready and who is not, in the order of `people`.
fn answers(round: &Value, people: &[&Client]) -> Vec<Option<bool>> {
    let all = round["people"].as_array().unwrap();
    assert!(all.len() <= people.len(), "{round}");
    let answer = |person: &&Client| {
        all.iter().find(|one| one["user_id"] == person.id).and_then(|one| one["ready"].as_bool())
    };
    people.iter().map(answer).collect()
}

#[sqlx::test]
async fn everyone_in_the_call_is_asked_and_told(db: PgPool) {
    let mut s = Scene::start(db).await;
    assert_eq!(s.bob.get(&s.path("")).await.ok(200), Value::Null);
    let path = s.ask(&s.bob).await;
    for phone in [&mut s.bobs, &mut s.cats] {
        let told = phone.wait_for("round_changed").await;
        let round = &told["round"];
        assert_eq!(
            (&told["channel_id"], &round["kind"]),
            (&json!(s.channel), &json!("ready_check"))
        );
        assert_eq!((&round["started_by"], &round["ended"]), (&json!(s.bob.id), &Value::Null));
        assert_eq!(round["text"], "bob asks if everyone is ready. Update Null9 to answer.");
        assert!((110..=120).contains(&round["seconds_left"].as_u64().unwrap()), "{round}");
        assert_eq!(answers(round, &[&s.bob, &s.cat]), [Some(true), Some(false)]);
    }
    // One at a time.
    s.cat.post(&s.path("/ready-check"), Value::Null).await.ok(409);

    let ready = format!("{path}/ready");
    s.bob.delete(&ready).await.ok(204);
    let seen = s.cat.get(&s.path("")).await.ok(200);
    assert_eq!(answers(&seen, &[&s.bob, &s.cat]), [Some(false), Some(false)]);
    s.cat.put(&ready, Value::Null).await.ok(204);
    s.bob.put(&ready, Value::Null).await.ok(204);
    let mut last = Value::Null;
    while last["round"]["ended"].is_null() {
        last = s.cats.wait_for("round_changed").await;
    }
    assert_eq!(last["round"]["ended"], "everyone_ready");
    assert_eq!(s.bob.get(&s.path("")).await.ok(200), Value::Null);
    s.bob.delete(&ready).await.ok(409);
    s.ask(&s.cat).await;
}

#[sqlx::test]
async fn nobody_outside_the_call_learns_of_it_or_answers(db: PgPool) {
    let s = Scene::start(db).await;
    let other = s.server.sign_in("cat").await;
    let mut outside = [s.ann.live(json!({})).await, other.live(json!({})).await];
    for live in &mut outside {
        live.next_of("ready").await;
    }
    s.ann.post(&s.path("/ready-check"), Value::Null).await.ok(409);
    let path = s.ask(&s.bob).await;
    for person in [&s.ann, &other] {
        person.get(&s.path("")).await.ok(409);
        person.put(&format!("{path}/ready"), Value::Null).await.ok(409);
        person.delete(&format!("{path}/ready")).await.ok(409);
    }
    // Someone who can't see the channel does not even learn that it is there.
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    let hide = format!("/channels/{}/overrides/members/{}", s.channel, dan.id);
    s.ann.put(&hide, json!({ "deny": ["view_channel"] })).await.ok(204);
    dan.get(&s.path("")).await.ok(404);
    dan.post(&s.path("/ready-check"), Value::Null).await.ok(404);
    dan.delete(&path).await.ok(404);

    s.cat.put(&format!("{path}/ready"), Value::Null).await.ok(204);
    // This comes after the news about the round would have.
    s.ann.patch(&format!("/servers/{}", s.id), json!({ "name": "Last" })).await.ok(204);
    for live in &mut outside {
        loop {
            let message = live.next().await;
            assert_ne!(message["type"], "round_changed", "{message}");
            if message["kind"] == "server_updated" {
                break;
            }
        }
    }
}

#[sqlx::test]
async fn only_who_asked_or_may_move_people_can_end_it(db: PgPool) {
    let mut s = Scene::start(db).await;
    let path = s.ask(&s.bob).await;
    s.cat.delete(&path).await.ok(403);
    // Another id ends nothing.
    s.bob.delete(&s.path(&format!("s/{}", Uuid::new_v4()))).await.ok(204);
    assert_ne!(s.bob.get(&s.path("")).await.ok(200), Value::Null);
    s.bob.delete(&path).await.ok(204);
    s.cats.wait_for("round_changed").await;
    let stopped = &s.cats.wait_for("round_changed").await["round"];
    assert_eq!((&stopped["ended"], &stopped["ended_by"]), (&json!("stopped"), &json!(s.bob.id)));
    s.cat.delete(&path).await.ok(204);

    // Ann owns the server, and need not be in the call.
    let path = s.ask(&s.cat).await;
    s.ann.delete(&path).await.ok(204);
    assert_eq!(s.bob.get(&s.path("")).await.ok(200), Value::Null);
}

#[sqlx::test]
async fn people_come_and_go_meanwhile(db: PgPool) {
    let mut s = Scene::start(db).await;
    s.ask(&s.bob).await;
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    let mut dans = joined_as_third(&mut s, &dan).await;
    let everyone = [&s.bob, &s.cat, &dan];
    let seen = dan.get(&s.path("")).await.ok(200);
    assert_eq!(answers(&seen, &everyone), [Some(true), Some(false), Some(false)]);
    // Dan heard of it as soon as he was in.
    let path = s.path(&format!("s/{}/ready", text(&seen["id"])));
    dan.put(&path, Value::Null).await.ok(204);
    while dans.wait_for("round_changed").await["round"]["people"][0]["ready"].is_null() {}

    // Cat was the last one.
    s.cats.leave().await;
    let mut last = Value::Null;
    while last["round"]["ended"].is_null() {
        last = dans.wait_for("round_changed").await;
    }
    assert_eq!(last["round"]["ended"], "everyone_ready");
    assert_eq!(answers(&last["round"], &everyone), [Some(true), None, Some(true)]);
}

async fn joined_as_third(s: &mut Scene, person: &Client) -> Phone {
    let mut phone = Phone::new(person, &s.channel).await;
    phone.join().await;
    s.bobs.commit().await;
    phone.wait_for_welcome().await;
    phone
}

#[sqlx::test]
async fn it_takes_two_and_nobody_can_ask_without_end(db: PgPool) {
    let mut s = Scene::start(db).await;
    s.cats.leave().await;
    s.bobs.commit().await;
    s.bobs.wait_for("call_everyone_ready").await;
    s.bob.post(&s.path("/ready-check"), Value::Null).await.ok(409);
    s.cats = joined(&mut s.bobs, &s.cat, &s.channel).await;
    for asked in 0.. {
        assert!(asked < 20, "no limit");
        let reply = s.bob.post(&s.path("/ready-check"), Value::Null).await;
        if reply.status == 429 {
            break;
        }
        let round = reply.ok(201);
        s.bob.delete(&s.path(&format!("s/{}", text(&round["id"])))).await.ok(204);
    }
    // Someone else still can.
    s.ask(&s.cat).await;
}

#[sqlx::test]
async fn everyone_sees_the_same_wheel(db: PgPool) {
    let mut s = Scene::start(db).await;
    let entries = json!([{ "text": "Valheim" }, { "user_id": s.cat.id }, { "text": "Bingo" }]);
    let wheel = s.path("/wheel");
    // Nobody outside the call starts one, and nobody outside it is on one.
    s.ann.post(&wheel, json!({ "entries": entries })).await.ok(409);
    let with_ann = json!([{ "text": "Valheim" }, { "user_id": s.ann.id }]);
    s.bob.post(&wheel, json!({ "entries": with_ann })).await.ok(409);
    s.bob.post(&wheel, json!({ "entries": [{ "text": "Valheim" }] })).await.ok(400);

    let started = s.bob.post(&wheel, json!({ "entries": entries })).await.ok(201);
    let person = json!({ "text": "cat", "user_id": s.cat.id });
    assert_eq!(started["entries"], json!([{ "text": "Valheim" }, person, { "text": "Bingo" }]));
    assert_eq!((&started["kind"], &started["spins"]), (&json!("wheel"), &json!(1)));
    let chosen = started["chosen"].as_u64().unwrap() as usize;
    let result = format!("The wheel chose {}", text(&started["entries"][chosen]["text"]));
    assert_eq!(started["text"], result);
    for phone in [&mut s.bobs, &mut s.cats] {
        let told = &phone.wait_for("round_changed").await["round"];
        assert_eq!((&told["entries"], &told["chosen"]), (&started["entries"], &json!(chosen)));
        assert!(told["turned_for"].as_u64().unwrap() < 5000, "{told}");
    }
    // One thing at a time.
    s.cat.post(&s.path("/ready-check"), Value::Null).await.ok(409);

    let spin = s.path(&format!("s/{}/spin", text(&started["id"])));
    s.cat.post(&spin, json!({})).await.ok(403);
    s.ann.post(&spin, json!({})).await.ok(409);
    s.bob.post(&spin, json!({})).await.ok(409);
    loop {
        let seen = s.cat.get(&s.path("")).await.ok(200);
        if seen["turned_for"] == 5000 {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    }
    s.bob.post(&spin, json!({ "take_out": true })).await.ok(204);
    let told = &s.cats.wait_for("round_changed").await["round"];
    assert_eq!(told["taken_out"], json!([started["entries"][chosen]]));
    assert_eq!((told["entries"].as_array().unwrap().len(), &told["spins"]), (2, &json!(2)));
}

#[sqlx::test]
async fn whoever_may_not_write_has_no_wheel(db: PgPool) {
    let s = Scene::start(db).await;
    let entries = json!({ "entries": [{ "text": "Valheim" }, { "text": "Bingo" }] });
    let quiet = format!("/channels/{}/overrides/members/{}", s.channel, s.bob.id);
    let deny = json!({ "deny": ["send_messages"] });
    s.ann.put(&quiet, deny.clone()).await.ok(204);
    s.bob.post(&s.path("/wheel"), entries.clone()).await.ok(403);
    s.ann.put(&quiet, json!({})).await.ok(204);
    let round = s.bob.post(&s.path("/wheel"), entries).await.ok(201);
    s.ann.put(&quiet, deny).await.ok(204);
    let path = s.path(&format!("s/{}", text(&round["id"])));
    s.bob.post(&format!("{path}/spin"), json!({})).await.ok(403);
    // They still see it, and can end what is theirs.
    assert_eq!(s.bob.get(&s.path("")).await.ok(200)["id"], round["id"]);
    s.bob.delete(&path).await.ok(204);
}
