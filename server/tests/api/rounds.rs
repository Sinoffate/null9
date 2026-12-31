//! Rounds over real connections. How they end is tested in `src/rounds.rs`, and the rules of pick
//! and ban in `src/pick_ban.rs`.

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

/// Bob and Cat are in a team each. One ban, one pick, and the last one.
fn two_teams(first: &Client, second: &Client) -> Value {
    let team = |person: &Client| json!({ "people": [person.id], "decides": person.id });
    json!({
        "names": ["Harbor", "Mall", "Works"],
        "teams": [team(first), team(second)],
        "order": [{ "what": "ban", "team": "begins" }, { "what": "pick", "team": "follows" }],
        "has_last": true,
        "step_seconds": 30,
    })
}

#[sqlx::test]
async fn two_teams_pick_and_ban(db: PgPool) {
    let mut s = Scene::start(db).await;
    let start = s.path("/pick-and-ban");
    let game = two_teams(&s.bob, &s.cat);
    s.ann.post(&start, game.clone()).await.ok(409);
    s.bob.post(&start, two_teams(&s.bob, &s.ann)).await.ok(409);
    let mut short = game.clone();
    short["names"] = json!(["Harbor"]);
    s.bob.post(&start, short).await.ok(400);

    let round = s.bob.post(&start, game).await.ok(201);
    assert_eq!((&round["kind"], &round["current"]), (&json!("pick_and_ban"), &json!(0)));
    assert_eq!(round["text"], "bob started pick and ban. Update Null9 to play.");
    assert_eq!(round["seconds_left"], 30);
    let (first, other) = match round["steps"][0]["team"].as_u64() {
        Some(0) => (&s.bob, &s.cat),
        _ => (&s.cat, &s.bob),
    };
    let path = |what: &str| s.path(&format!("s/{}/{what}", text(&round["id"])));
    let choice = |step: usize, name: usize| json!({ "step": step, "name": name });
    first.put(&path("choice"), choice(0, 1)).await.ok(409);
    while other.get(&s.path("")).await.ok(200)["starts_in"] != 0 {
        tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    }
    // "0 seconds" is there up to one second early.
    tokio::time::sleep(std::time::Duration::from_secs(1)).await;

    first.put(&path("look"), choice(0, 1)).await.ok(204);
    assert_eq!(first.get(&s.path("")).await.ok(200)["looks_at"], 1);
    assert_eq!(other.get(&s.path("")).await.ok(200)["looks_at"], Value::Null);
    other.put(&path("choice"), choice(0, 1)).await.ok(409);
    s.ann.put(&path("choice"), choice(0, 1)).await.ok(409);
    other.put(&path("decider"), Value::Null).await.ok(409);
    first.put(&path("choice"), choice(0, 1)).await.ok(204);
    other.put(&path("choice"), choice(1, 1)).await.ok(409);
    other.put(&path("choice"), choice(1, 2)).await.ok(204);

    for (phone, person) in [(&mut s.bobs, &s.bob), (&mut s.cats, &s.cat)] {
        let mut last = Value::Null;
        while last["round"]["ended"].is_null() {
            last = phone.wait_for("round_changed").await;
            // Nobody hears what the other team looks at.
            assert!(person.id == first.id || last["round"]["looks_at"].is_null(), "{last}");
        }
        let last = &last["round"];
        assert_eq!((&last["ended"], &last["last"]), (&json!("done"), &json!(0)));
        assert_eq!(last["steps"][0]["by"], first.id);
        assert_eq!((&last["steps"][1]["name"], &last["current"]), (&json!(2), &Value::Null));
    }
    // The next thing can start at once.
    s.ask(&s.cat).await;
}

#[sqlx::test]
async fn pick_and_ban_takes_the_permission_to_write(db: PgPool) {
    let s = Scene::start(db).await;
    let quiet = format!("/channels/{}/overrides/members/{}", s.channel, s.cat.id);
    let start = s.path("/pick-and-ban");
    s.ann.put(&quiet, json!({ "deny": ["send_messages"] })).await.ok(204);
    s.cat.post(&start, two_teams(&s.bob, &s.cat)).await.ok(403);
    // Someone who can't press anything decides for nobody.
    s.bob.post(&start, two_teams(&s.bob, &s.cat)).await.ok(409);
    s.ann.put(&quiet, json!({})).await.ok(204);
    let round = s.bob.post(&start, two_teams(&s.bob, &s.cat)).await.ok(201);
    s.ann.put(&quiet, json!({ "deny": ["send_messages"] })).await.ok(204);
    let choice = s.path(&format!("s/{}/choice", text(&round["id"])));
    s.cat.put(&choice, json!({ "step": 0, "name": 0 })).await.ok(403);
    // Watching is fine.
    assert_eq!(s.cat.get(&s.path("")).await.ok(200)["id"], round["id"]);
}
