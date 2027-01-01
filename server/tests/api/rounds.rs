//! Rounds over real connections. How they end is tested in `src/rounds.rs`.

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, TestServer, text},
    keys::Phone,
};

/// Ann owns the server and is not in the call. Bob made the call, and Cat joined it.
pub struct Scene {
    pub server: TestServer,
    pub ann: Client,
    pub bob: Client,
    pub cat: Client,
    pub id: String,
    pub channel: String,
    pub bobs: Phone,
    pub cats: Phone,
}

impl Scene {
    pub async fn start(db: PgPool) -> Self {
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

    pub fn path(&self, what: &str) -> String {
        format!("/channels/{}/round{what}", self.channel)
    }

    /// Answers with the path of the new round.
    async fn ask(&self, person: &Client) -> String {
        let round = person.post(&self.path("/ready-check"), Value::Null).await.ok(201);
        self.path(&format!("s/{}", text(&round["id"])))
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

pub async fn joined_as_third(s: &mut Scene, person: &Client) -> Phone {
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

/// Skips to the first news in which `is_it` is true, and answers with its round.
async fn hear(phone: &mut Phone, is_it: impl Fn(&Value) -> bool) -> Value {
    loop {
        let mut told = phone.wait_for("round_changed").await;
        if is_it(&told["round"]) {
            return told["round"].take();
        }
    }
}

#[sqlx::test]
async fn two_play_four_in_a_row_and_the_server_decides(db: PgPool) {
    let mut s = Scene::start(db).await;
    let start = s.path("/four-in-a-row");
    s.ann.post(&start, Value::Null).await.ok(409);
    let game = s.bob.post(&start, Value::Null).await.ok(201);
    assert_eq!(game["kind"], "four_in_a_row");
    assert_eq!(game["text"], "bob started four in a row. Update Null9 to play.");
    assert_eq!(game["places"][0]["user_id"], json!(s.bob.id));
    assert!((590..=600).contains(&game["seconds_left"].as_u64().unwrap()), "{game}");
    s.cat.post(&start, Value::Null).await.ok(409);

    let path = |what: &str| s.path(&format!("s/{}/four-in-a-row/{what}", text(&game["id"])));
    let (play, pieces, again) = (path("place"), path("pieces"), path("again"));
    let give_up = path("give-up");
    let column = |column: usize| json!({ "column": column });
    s.bob.post(&pieces, column(0)).await.ok(409);
    s.ann.put(&play, Value::Null).await.ok(409);
    s.cat.put(&play, Value::Null).await.ok(204);
    s.cat.post(&pieces, column(0)).await.ok(409);
    s.bob.post(&pieces, column(7)).await.ok(400);
    for turn in 0..7 {
        let who = if turn % 2 == 0 { &s.bob } else { &s.cat };
        who.post(&pieces, column(turn % 2)).await.ok(204);
    }
    let won = hear(&mut s.cats, |round| !round["over"].is_null()).await;
    assert_eq!((&won["over"]["how"], &won["over"]["user_id"]), (&json!("won"), &json!(s.bob.id)));
    assert_eq!(won["columns"][0], json!(["first", "first", "first", "first"]));
    // The round goes on for another game, in which the other one begins.
    assert_eq!(won["ended"], Value::Null);
    s.bob.post(&again, Value::Null).await.ok(204);
    assert_eq!(s.cat.get(&s.path("")).await.ok(200)["turn"], "second");
    s.cat.post(&give_up, Value::Null).await.ok(204);
    let over = s.cat.get(&s.path("")).await.ok(200);
    assert_eq!(over["over"]["winner_id"], json!(s.bob.id));

    // It is neither a ready check nor a quiz.
    let id = text(&game["id"]);
    s.cat.put(&s.path(&format!("s/{id}/ready")), Value::Null).await.ok(409);
    s.bob.post(&s.path(&format!("s/{id}/spin")), json!({})).await.ok(409);
    s.bob.post(&s.path(&format!("s/{id}/quiz/next")), Value::Null).await.ok(409);
    s.bob.delete(&s.path(&format!("s/{id}"))).await.ok(204);
    s.cat.put(&play, Value::Null).await.ok(409);
}

fn questions() -> Value {
    let question = |n: u32, answers: Value| json!({ "text": format!("Question {n}?"), "answers": answers, "right": 1 });
    json!({ "seconds": 10, "questions": [
        question(1, json!(["north", "south"])), question(2, json!(["east", "west", "up"]))
    ] })
}

#[sqlx::test]
async fn a_quiz_tells_the_right_answer_only_when_the_time_is_up(db: PgPool) {
    let mut s = Scene::start(db).await;
    let start = s.path("/quiz");
    s.ann.post(&start, questions()).await.ok(409);
    s.bob.post(&start, json!({ "seconds": 10, "questions": [] })).await.ok(400);
    let quiz = s.bob.post(&start, questions()).await.ok(201);
    assert_eq!((&quiz["kind"], &quiz["right"]), (&json!("quiz"), &json!(1)));
    assert_eq!(quiz["text"], "bob started a quiz. Update Null9 to play.");
    let path = s.path(&format!("s/{}/quiz", text(&quiz["id"])));
    let (answer, next) = (format!("{path}/answer"), format!("{path}/next"));
    let open = hear(&mut s.cats, |_| true).await;
    assert_eq!(open["question"], json!({ "text": "Question 1?", "answers": ["north", "south"] }));
    // One is the time for the question, the other the time without a move.
    assert!(open["time_left"].as_u64().unwrap() <= 10, "{open}");
    assert!(open["seconds_left"].as_u64().unwrap() > 500, "{open}");
    assert!(!open.to_string().contains("Question 2"));

    let say = |question: u32, answer: u32| json!({ "question": question, "answer": answer });
    s.bob.put(&answer, say(1, 1)).await.ok(403);
    s.ann.put(&answer, say(1, 1)).await.ok(409);
    s.cat.put(&answer, say(2, 1)).await.ok(409);
    s.cat.put(&answer, say(1, 5)).await.ok(400);
    s.bob.post(&next, Value::Null).await.ok(409);
    s.cat.put(&answer, say(1, 0)).await.ok(204);
    s.cat.put(&answer, say(1, 1)).await.ok(204);
    // Everyone has answered, so it closes after 5 seconds.
    loop {
        let round = hear(&mut s.cats, |_| true).await;
        if !round["took"].is_null() {
            assert_eq!((&round["right"], &round["took"]), (&json!(1), &json!([0, 1])));
            assert_eq!(round["your_points"], 1);
            break;
        }
        assert_eq!(round["right"], Value::Null);
    }
    s.cat.put(&answer, say(1, 0)).await.ok(409);
    s.cat.post(&next, Value::Null).await.ok(403);
    s.bob.post(&next, Value::Null).await.ok(204);
    let second = hear(&mut s.cats, |round| round["number"] == 2).await;
    assert_eq!((&second["right"], &second["answered"]), (&Value::Null, &json!(0)));

    s.bob.delete(&s.path(&format!("s/{}", text(&quiz["id"])))).await.ok(204);
    let end = hear(&mut s.cats, |round| !round["ended"].is_null()).await;
    assert_eq!((&end["ended"], &end["counted"]), (&json!("stopped"), &json!(1)));
    assert_eq!(end["points"], json!([{ "user_id": s.cat.id, "points": 1 }]));
    assert_eq!((&end["right"], &end["question"]), (&Value::Null, &Value::Null));
}

#[sqlx::test]
async fn whoever_may_not_write_only_watches_the_games(db: PgPool) {
    let s = Scene::start(db).await;
    let hush = format!("/channels/{}/overrides/members/{}", s.channel, s.cat.id);
    s.ann.put(&hush, json!({ "deny": ["send_messages"] })).await.ok(204);
    s.cat.post(&s.path("/four-in-a-row"), Value::Null).await.ok(403);
    s.cat.post(&s.path("/quiz"), questions()).await.ok(403);

    let game = s.bob.post(&s.path("/four-in-a-row"), Value::Null).await.ok(201);
    let round = s.path(&format!("s/{}", text(&game["id"])));
    s.cat.put(&format!("{round}/four-in-a-row/place"), Value::Null).await.ok(403);
    s.bob.delete(&round).await.ok(204);

    let quiz = s.bob.post(&s.path("/quiz"), questions()).await.ok(201);
    let seen = s.cat.get(&s.path("")).await.ok(200);
    assert_eq!(
        (&seen["may_answer"], &seen["question"]["text"]),
        (&json!(false), &json!("Question 1?"))
    );
    let answer = s.path(&format!("s/{}/quiz/answer", text(&quiz["id"])));
    s.cat.put(&answer, json!({ "question": 1, "answer": 1 })).await.ok(403);
}

/// The longest one that is allowed, in letters that take the most bytes.
#[sqlx::test]
async fn the_longest_quiz_fits(db: PgPool) {
    let s = Scene::start(db).await;
    let long = |chars| "𐐨".repeat(chars);
    let question = json!({ "text": long(200), "answers": vec![long(80); 4], "right": 3 });
    let quiz = json!({ "seconds": 60, "questions": vec![question; 30] });
    s.bob.post(&s.path("/quiz"), quiz).await.ok(201);
}

#[sqlx::test]
async fn a_game_needs_someone_else(db: PgPool) {
    let mut s = Scene::start(db).await;
    s.cats.leave().await;
    s.bobs.commit().await;
    s.bobs.wait_for("call_everyone_ready").await;
    s.bob.post(&s.path("/four-in-a-row"), Value::Null).await.ok(409);
    s.bob.post(&s.path("/quiz"), questions()).await.ok(409);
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
    let path = |what: &str| s.path(&format!("s/{}/pick-and-ban/{what}", text(&round["id"])));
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
        assert_eq!((&last["ended"], &last["last"]), (&json!("finished"), &json!(0)));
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
    let choice = s.path(&format!("s/{}/pick-and-ban/choice", text(&round["id"])));
    s.cat.put(&choice, json!({ "step": 0, "name": 0 })).await.ok(403);
    // Watching is fine.
    assert_eq!(s.cat.get(&s.path("")).await.ok(200)["id"], round["id"]);
}

#[sqlx::test]
async fn in_a_quiz_with_a_buzzer_the_first_press_to_arrive_counts(db: PgPool) {
    let mut s = Scene::start(db).await;
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    let _dans = joined_as_third(&mut s, &dan).await;
    let start = s.path("/buzzer-quiz");
    s.ann.post(&start, json!({})).await.ok(409);
    s.bob.post(&start, json!({ "questions": 0 })).await.ok(400);
    let quiz = s.bob.post(&start, json!({ "questions": 1 })).await.ok(201);
    assert_eq!((&quiz["kind"], &quiz["buzzers"]), (&json!("buzzer_quiz"), &json!("closed")));
    assert_eq!(quiz["text"], "bob started a quiz. Update Null9 to play.");
    let round = s.path(&format!("s/{}", text(&quiz["id"])));
    let path = |what: &str| format!("{round}/buzzer-quiz/{what}");
    let at = json!({ "question": 1 });

    for person in [&s.cat, &dan] {
        person.post(&path("press"), at.clone()).await.ok(409);
    }
    s.cat.post(&path("open"), at.clone()).await.ok(403);
    s.bob.post(&path("open"), at.clone()).await.ok(204);
    s.cat.post(&path("press"), at.clone()).await.ok(204);
    // Dan's app says that it was long before. Nobody asks it.
    let long_ago = json!({ "question": 1, "pressed_at": "2001-01-01T00:00:00Z", "at": 0 });
    dan.post(&path("press"), long_ago).await.ok(409);
    let pressed = hear(&mut s.cats, |round| round["buzzers"] == "pressed").await;
    assert_eq!(pressed["first"], s.cat.id);
    assert!(!pressed.to_string().contains(&dan.id), "{pressed}");

    let verdict = |who: &Client, right: bool| json!({ "question": 1, "user_id": who.id, "right": right, "points": 2 });
    s.cat.post(&path("verdict"), verdict(&s.cat, true)).await.ok(403);
    s.bob.post(&path("verdict"), verdict(&s.cat, false)).await.ok(204);
    s.cat.post(&path("press"), at.clone()).await.ok(409);
    let open = s.cat.get(&s.path("")).await.ok(200);
    assert_eq!((&open["buzzers"], &open["wrong"]), (&json!("open"), &json!(s.cat.id)));
    assert_eq!(open["waits"], json!([s.cat.id]));
    dan.post(&path("press"), at.clone()).await.ok(204);
    s.bob.post(&path("verdict"), verdict(&dan, true)).await.ok(204);

    // The question reaches the others only now.
    let shown = json!({ "question": 1, "text": "Who came last?" });
    s.cat.put(&path("question"), shown.clone()).await.ok(403);
    s.bob.put(&path("question"), shown).await.ok(204);
    let told = hear(&mut s.cats, |round| !round["question"].is_null()).await;
    assert_eq!((&told["question"], &told["buzzers"]), (&json!("Who came last?"), &json!("right")));
    assert_eq!((&told["first"], &told["worth"]), (&json!(dan.id), &json!(2)));

    s.cat.post(&path("points"), json!({ "user_id": s.cat.id, "by": 9 })).await.ok(403);
    s.bob.post(&path("points"), json!({ "user_id": s.cat.id, "by": 1 })).await.ok(204);
    s.bob.post(&path("points"), json!({ "user_id": s.ann.id, "by": 1 })).await.ok(409);
    s.bob.post(&path("next"), at.clone()).await.ok(204);
    let end = hear(&mut s.cats, |round| !round["ended"].is_null()).await;
    assert_eq!(end["ended"], "finished");
    let points = [(&dan, 2), (&s.cat, 1)];
    let points = points.map(|(who, points)| json!({ "user_id": who.id, "points": points }));
    assert_eq!(end["points"], json!(points));
    assert_eq!(s.bob.get(&s.path("")).await.ok(200), Value::Null);
}

#[sqlx::test]
async fn a_quiz_with_a_buzzer_takes_the_permission_to_write(db: PgPool) {
    let s = Scene::start(db).await;
    let quiet = format!("/channels/{}/overrides/members/{}", s.channel, s.cat.id);
    s.ann.put(&quiet, json!({ "deny": ["send_messages"] })).await.ok(204);
    let start = s.path("/buzzer-quiz");
    s.cat.post(&start, json!({})).await.ok(403);
    let teams = json!({ "teams": [[s.cat.id], [s.ann.id]] });
    s.bob.post(&start, teams).await.ok(409);
    let quiz = s.bob.post(&start, json!({})).await.ok(201);
    let path = s.path(&format!("s/{}/buzzer-quiz", text(&quiz["id"])));
    let at = json!({ "question": 1 });
    s.bob.post(&format!("{path}/open"), at.clone()).await.ok(204);
    s.cat.post(&format!("{path}/press"), at.clone()).await.ok(403);
    assert_eq!(s.cat.get(&s.path("")).await.ok(200)["buzzers"], "open");
    // It is not the other kind of quiz.
    s.bob.post(&s.path(&format!("s/{}/quiz/next", text(&quiz["id"]))), at).await.ok(409);
}
