//! The waiting list for a full team. Who comes in when is tested in `src/waiting.rs`.

use futures_util::future::join_all;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, PASSWORD, TestServer, text},
    keys::Phone,
    table::joined,
};

/// Ann owns the server and is not in the call. Bob, Cat and Dan are.
struct Scene {
    server: TestServer,
    server_id: String,
    ann: Client,
    bob: Client,
    cat: Client,
    dan: Client,
    channel: String,
    text_channel: String,
    bobs: Phone,
    cats: Phone,
    dans: Phone,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (server_id, text_channel) = ann.create_server().await;
        let channel = ann.voice_channel(&server_id).await;
        let bob = server.join(&ann, &server_id, "bob").await;
        let cat = server.join(&ann, &server_id, "cat").await;
        let dan = server.join(&ann, &server_id, "dan").await;
        let mut bobs = Phone::new(&bob, &channel).await;
        bobs.join().await;
        bobs.create_group().await;
        let mut cats = joined(&mut bobs, &cat, &channel).await;
        let dans = joined_as_third(&mut bobs, &mut cats, &dan, &channel).await;
        Self { server, server_id, ann, bob, cat, dan, channel, text_channel, bobs, cats, dans }
    }

    /// Bob plays, Cat is next and Dan comes after her.
    async fn with_list(db: PgPool) -> Self {
        let s = Self::start(db).await;
        s.bob.post(&s.path(""), json!({ "seats": 1, "change": 1 })).await.ok(201);
        for person in [&s.cat, &s.dan] {
            person.put(&s.path("/me"), Value::Null).await.ok(204);
        }
        s
    }

    fn path(&self, what: &str) -> String {
        format!("/channels/{}/waiting-list{what}", self.channel)
    }

    async fn seen_by(&self, person: &Client) -> Value {
        person.get(&self.path("")).await.ok(200)
    }

    /// Who plays and who waits, in order.
    async fn order(&self) -> (Vec<String>, Vec<String>) {
        let list = self.seen_by(&self.bob).await;
        (ids(&list["playing"]), ids(&list["waiting"]))
    }

    async fn step(&self) -> Value {
        json!({ "step": self.seen_by(&self.bob).await["step"] })
    }
}

async fn joined_as_third(
    host: &mut Phone,
    other: &mut Phone,
    person: &Client,
    channel: &str,
) -> Phone {
    let mut phone = Phone::new(person, channel).await;
    phone.join().await;
    host.commit().await;
    other.follow().await;
    phone.wait_for_welcome().await;
    for each in [host, other, &mut phone] {
        each.wait_for("call_everyone_ready").await;
    }
    phone
}

fn ids(people: &Value) -> Vec<String> {
    people.as_array().unwrap().iter().map(|person| text(&person["user_id"])).collect()
}

fn of(people: &[&Client]) -> Vec<String> {
    people.iter().map(|person| person.id.clone()).collect()
}

#[sqlx::test]
async fn a_round_that_is_over_brings_in_the_next(db: PgPool) {
    let mut s = Scene::with_list(db).await;
    let details = s.bob.get(&format!("/servers/{}", s.server_id)).await.ok(200);
    assert_eq!(details["has_waiting_list"], true);
    let before = s.seen_by(&s.dan).await;
    assert_eq!((&before["round"], &before["seats"]), (&json!(1), &json!(1)));
    assert_eq!((&before["change"], &before["next"]), (&json!(1), &json!([s.cat.id])));
    assert_eq!(before["last_step"], Value::Null);
    assert_eq!(s.order().await, (of(&[&s.bob]), of(&[&s.cat, &s.dan])));

    // Someone who waits can press too.
    s.dan.post(&s.path("/round-over"), s.step().await).await.ok(204);
    assert_eq!(s.order().await, (of(&[&s.cat]), of(&[&s.dan, &s.bob])));
    for (phone, is_next) in [(&mut s.bobs, false), (&mut s.cats, true), (&mut s.dans, false)] {
        let told = loop {
            let told = phone.wait_for("waiting_list_changed").await;
            if told["waiting_list"]["round"] == 2 {
                break told;
            }
            // Nobody is told that they come in because they pressed "join".
            assert!(told.get("your_turn").is_none());
        };
        assert_eq!(told["channel_id"], json!(s.channel));
        let playing = json!({ "user_id": s.cat.id, "rounds": 0, "answered": false });
        assert_eq!(told["waiting_list"]["playing"], json!([playing]));
        let step = json!({ "kind": "round_over", "user_id": s.dan.id });
        assert_eq!(told["waiting_list"]["last_step"], step);
        assert_eq!(told.get("your_turn"), is_next.then_some(&json!(true)));
    }
}

#[sqlx::test]
async fn two_presses_at_the_same_moment_count_once(db: PgPool) {
    let s = Scene::with_list(db).await;
    let (path, step) = (s.path("/round-over"), s.step().await);
    let presses = [&s.bob, &s.cat, &s.dan].map(|person| person.post(&path, step.clone()));
    let mut answers: Vec<u16> = join_all(presses).await.iter().map(|reply| reply.status).collect();
    answers.sort();
    assert_eq!(answers, [204, 409, 409]);
    assert_eq!(s.order().await, (of(&[&s.cat]), of(&[&s.dan, &s.bob])));
}

#[sqlx::test]
async fn the_last_step_can_be_taken_back_once(db: PgPool) {
    let mut s = Scene::with_list(db).await;
    s.bob.post(&s.path("/take-back"), s.step().await).await.ok(409);
    let old = s.step().await;
    s.bob.post(&s.path("/round-over"), old.clone()).await.ok(204);
    assert_eq!(s.seen_by(&s.cat).await["can_take_back"], true);
    // Dan left since, and stays away.
    s.dan.delete(&s.path("/me")).await.ok(204);
    s.cat.post(&s.path("/take-back"), s.step().await).await.ok(204);
    assert_eq!(s.order().await, (of(&[&s.bob]), of(&[&s.cat])));
    let list = s.seen_by(&s.bob).await;
    assert_eq!((&list["round"], &list["can_take_back"]), (&json!(1), &json!(false)));
    assert_eq!(list["last_step"], json!({ "kind": "taken_back", "user_id": s.cat.id }));
    s.cat.post(&s.path("/take-back"), s.step().await).await.ok(409);
    // A press from before does not count for the round that is played again.
    s.bob.post(&s.path("/round-over"), old).await.ok(409);
    // It is no news to Bob that he plays.
    loop {
        let told = s.bobs.wait_for("waiting_list_changed").await;
        assert!(told.get("your_turn").is_none());
        if told["waiting_list"]["last_step"]["kind"] == "taken_back" {
            break;
        }
    }
}

#[sqlx::test]
async fn people_can_sit_out_and_keep_their_place(db: PgPool) {
    let s = Scene::with_list(db).await;
    s.cat.put(&s.path("/me/sit-out"), Value::Null).await.ok(204);
    let list = s.seen_by(&s.cat).await;
    assert_eq!(list["waiting"][0], json!({ "user_id": s.cat.id, "sits_out": true }));
    assert_eq!(list["next"], json!([s.dan.id]));
    s.cat.delete(&s.path("/me/sit-out")).await.ok(204);
    assert_eq!(s.seen_by(&s.cat).await["next"], json!([s.cat.id]));
    s.cat.put(&s.path("/me/sit-out"), Value::Null).await.ok(204);
    s.bob.post(&s.path("/round-over"), s.step().await).await.ok(204);
    assert_eq!(s.order().await, (of(&[&s.dan]), of(&[&s.cat, &s.bob])));
    // "Not now" holds until they are back.
    s.bob.post(&s.path("/round-over"), s.step().await).await.ok(204);
    assert_eq!(s.order().await, (of(&[&s.bob]), of(&[&s.cat, &s.dan])));
    s.cat.delete(&s.path("/me/sit-out")).await.ok(204);
    s.bob.post(&s.path("/round-over"), s.step().await).await.ok(204);
    assert_eq!(s.order().await, (of(&[&s.cat]), of(&[&s.dan, &s.bob])));
}

#[sqlx::test]
async fn whoever_plays_can_take_the_next_one_instead(db: PgPool) {
    let mut s = Scene::with_list(db).await;
    let body = json!({ "step": s.step().await["step"], "seats": 2, "change": 1 });
    s.bob.patch(&s.path(""), body).await.ok(204);
    assert_eq!(s.order().await, (of(&[&s.bob, &s.cat]), of(&[&s.dan])));
    let instead = |person: &Client| s.path(&format!("/people/{}/replace", person.id));
    // Dan does not play, and is not in a seat either.
    s.dan.post(&instead(&s.cat), s.step().await).await.ok(403);
    s.bob.post(&instead(&s.dan), s.step().await).await.ok(409);
    s.bob.post(&instead(&s.cat), s.step().await).await.ok(204);
    assert_eq!(s.order().await, (of(&[&s.bob, &s.dan]), of(&[&s.cat])));
    // Cat sits out now, so there is nobody else.
    s.bob.post(&instead(&s.dan), s.step().await).await.ok(409);
    // Once she is back, Dan could be passed over too, but not after he said that he is in.
    s.cat.delete(&s.path("/me/sit-out")).await.ok(204);
    assert_eq!(s.seen_by(&s.bob).await["playing"][1]["answered"], false);
    s.dan.put(&s.path("/me/in"), Value::Null).await.ok(204);
    assert_eq!(s.seen_by(&s.bob).await["playing"][1]["answered"], true);
    s.bob.post(&instead(&s.dan), s.step().await).await.ok(409);
    loop {
        let told = s.dans.wait_for("waiting_list_changed").await;
        if told.get("your_turn").is_some() {
            assert_eq!(told["waiting_list"]["last_step"]["kind"], "replaced");
            break;
        }
    }
}

#[sqlx::test]
async fn numbers_that_make_no_sense_are_refused(db: PgPool) {
    let s = Scene::start(db).await;
    for (seats, change) in [(0, 1), (1, 0), (2, 3), (100, 1)] {
        let body = json!({ "seats": seats, "change": change });
        s.bob.post(&s.path(""), body).await.ok(400);
    }
    assert_eq!(s.seen_by(&s.bob).await, Value::Null);
    let body = json!({ "seats": 5, "change": 5 });
    s.bob.post(&s.path(""), body.clone()).await.ok(201);
    s.cat.post(&s.path(""), body).await.ok(409);
    let body = json!({ "step": s.step().await["step"], "seats": 4, "change": 5 });
    s.bob.patch(&s.path(""), body).await.ok(400);
}

#[sqlx::test]
async fn only_people_on_the_list_may_press(db: PgPool) {
    let s = Scene::with_list(db).await;
    s.dan.delete(&s.path("/me")).await.ok(204);
    let step = s.step().await;
    s.dan.post(&s.path("/round-over"), step.clone()).await.ok(403);
    s.dan.post(&s.path("/take-back"), step.clone()).await.ok(403);
    let body = json!({ "step": step["step"], "seats": 2, "change": 1 });
    s.dan.patch(&s.path(""), body).await.ok(403);
    s.dan.put(&s.path("/me/sit-out"), Value::Null).await.ok(409);
    s.dan.delete(&s.path("")).await.ok(403);
    assert_eq!(s.order().await, (of(&[&s.bob]), of(&[&s.cat])));
}

#[sqlx::test]
async fn people_outside_the_call_can_only_read(db: PgPool) {
    let mut s = Scene::start(db).await;
    let other = s.server.sign_in("bob").await;
    let stranger = s.server.admin("eve").await;
    let new = json!({ "seats": 1, "change": 1 });
    let mut lives = [s.ann.live(json!({})).await, other.live(json!({})).await];
    for live in &mut lives {
        live.next_of("ready").await;
    }
    s.bob.post(&s.path(""), new.clone()).await.ok(201);
    let step = s.step().await;
    for live in &mut lives {
        let told = live.next_of("waiting_list_changed").await;
        assert_eq!(ids(&told["waiting_list"]["playing"]), of(&[&s.bob]));
    }
    for person in [&s.ann, &other] {
        assert_eq!(ids(&s.seen_by(person).await["playing"]), of(&[&s.bob]));
    }
    stranger.get(&s.path("")).await.ok(404);
    for (person, status) in [(&s.ann, 409), (&other, 409), (&stranger, 404)] {
        person.post(&s.path(""), new.clone()).await.ok(status);
        person.put(&s.path("/me"), Value::Null).await.ok(status);
        person.post(&s.path("/round-over"), step.clone()).await.ok(status);
    }
    stranger.delete(&s.path("")).await.ok(404);

    // Only the device in the call asks whether Bob is in.
    s.cat.put(&s.path("/me"), Value::Null).await.ok(204);
    for _ in 0..2 {
        s.bob.post(&s.path("/round-over"), s.step().await).await.ok(204);
    }
    loop {
        let told = s.bobs.wait_for("waiting_list_changed").await;
        if told["waiting_list"]["round"] == 3 {
            assert_eq!(told["your_turn"], true);
            break;
        }
    }
    loop {
        let told = lives[1].next_of("waiting_list_changed").await;
        assert!(told.get("your_turn").is_none());
        if told["waiting_list"]["round"] == 3 {
            break;
        }
    }
}

#[sqlx::test]
async fn someone_who_cannot_see_the_channel_any_more_gets_nothing(db: PgPool) {
    let mut s = Scene::with_list(db).await;
    let exception = format!("/channels/{}/overrides/members/{}", s.channel, s.dan.id);
    s.ann.put(&exception, json!({ "deny": ["view_channel"] })).await.ok(204);
    s.dan.get(&s.path("")).await.ok(404);
    s.dan.post(&s.path("/round-over"), s.step().await).await.ok(404);
    s.bob.post(&s.path("/round-over"), s.step().await).await.ok(204);
    s.bob.say(&s.text_channel, "done").await;
    loop {
        let told = s.dans.live.next().await;
        assert_ne!(told["waiting_list"]["round"], 2, "{told}");
        if told["message"]["body"] == "done" {
            break;
        }
    }
    // They can still take themselves off.
    s.dan.delete(&s.path("/me")).await.ok(204);
    assert_eq!(s.order().await, (of(&[&s.cat]), of(&[&s.bob])));
}

#[sqlx::test]
async fn a_list_that_ended_says_nothing_about_who_was_on_it(db: PgPool) {
    let mut s = Scene::with_list(db).await;
    s.bob.post(&s.path("/round-over"), s.step().await).await.ok(204);
    // Whoever may move people can end it, also from outside the call.
    s.ann.delete(&s.path("")).await.ok(204);
    let told = loop {
        let told = s.cats.wait_for("waiting_list_changed").await;
        if told["waiting_list"].is_null() {
            break told;
        }
    };
    let only = json!({
        "type": "waiting_list_changed", "channel_id": s.channel, "waiting_list": null,
    });
    assert_eq!(told, only);
    assert_eq!(s.seen_by(&s.bob).await, Value::Null);
    s.ann.delete(&s.path("")).await.ok(204);
    s.cat.put(&s.path("/me"), Value::Null).await.ok(409);

    // A new one knows nothing of the old one, and goes with the last person on it.
    let new = s.dan.post(&s.path(""), json!({ "seats": 1, "change": 1 })).await.ok(201);
    assert_eq!((&new["round"], &new["can_take_back"]), (&json!(1), &json!(false)));
    assert_eq!((ids(&new["playing"]), &new["waiting"]), (of(&[&s.dan]), &json!([])));
    s.dan.delete(&s.path("/me")).await.ok(204);
    assert_eq!(s.seen_by(&s.bob).await, Value::Null);
}

/// How long is tested in `src/waiting.rs`.
#[sqlx::test]
async fn someone_who_lost_their_connection_keeps_their_place(db: PgPool) {
    let mut s = Scene::with_list(db).await;
    s.cats.leave().await;
    s.bobs.commit().await;
    s.dans.follow().await;
    s.bobs.wait_for("call_everyone_ready").await;
    s.dans.wait_for("call_everyone_ready").await;
    assert_eq!(s.order().await, (of(&[&s.bob]), of(&[&s.cat, &s.dan])));
    // They are not there to play.
    assert_eq!(s.seen_by(&s.bob).await["next"], json!([s.dan.id]));
    s.cats = joined_as_third(&mut s.bobs, &mut s.dans, &s.cat, &s.channel).await;
    assert_eq!(s.seen_by(&s.cat).await["next"], json!([s.cat.id]));
}

#[sqlx::test]
async fn taking_part_needs_the_permission_to_write(db: PgPool) {
    let s = Scene::with_list(db).await;
    let exception = format!("/channels/{}/overrides/members/{}", s.channel, s.cat.id);
    s.ann.put(&exception, json!({ "deny": ["send_messages"] })).await.ok(204);
    s.cat.post(&s.path("/round-over"), s.step().await).await.ok(403);
    s.cat.put(&s.path("/me"), Value::Null).await.ok(403);
    // What only concerns themselves always works.
    s.cat.put(&s.path("/me/sit-out"), Value::Null).await.ok(204);
    s.cat.delete(&s.path("/me")).await.ok(204);
    assert_eq!(s.order().await, (of(&[&s.bob]), of(&[&s.dan])));
}

#[sqlx::test]
async fn a_deleted_account_leaves_nothing_on_the_list(db: PgPool) {
    let mut s = Scene::with_list(db).await;
    s.cat.post(&s.path("/round-over"), s.step().await).await.ok(204);
    s.cat.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    loop {
        let told = s.bobs.wait_for("waiting_list_changed").await;
        if !told.to_string().contains(&s.cat.id) && told["waiting_list"]["round"] == 2 {
            break;
        }
    }
    assert_eq!(s.order().await, (of(&[&s.dan]), of(&[&s.bob])));
    // Nor is she in what can be taken back.
    s.bob.post(&s.path("/take-back"), s.step().await).await.ok(204);
    assert_eq!(s.order().await, (of(&[&s.bob]), of(&[&s.dan])));
}
