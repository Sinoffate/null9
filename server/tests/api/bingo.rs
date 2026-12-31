//! Bingo over real connections. Its rules are tested in `src/bingo.rs`.

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, text},
    keys::Phone,
    rounds::{Scene, joined_as_third},
};

/// Bob deals cards of 3 by 3 from 12 things. Answers with the path of the round.
async fn deal(s: &Scene) -> String {
    let round = s.bob.post(&s.path("/bingo"), list()).await.ok(201);
    s.path(&format!("s/{}", text(&round["id"])))
}

fn list() -> Value {
    let things: Vec<String> = (0..12).map(|n| format!("thing {n}")).collect();
    json!({ "title": "Bad films", "size": 3, "things": things })
}

async fn see(s: &Scene, person: &Client) -> Value {
    person.get(&s.path("")).await.ok(200)
}

/// Marks the first line of someone's card.
async fn fill_line(s: &Scene, path: &str, person: &Client) {
    let seen = see(s, person).await;
    let line = &seen["your_card"]["fields"].as_array().unwrap()[..3];
    let marks = json!({ "deal": seen["deal"], "set": line });
    person.patch(&format!("{path}/bingo/card"), marks).await.ok(204);
}

/// The first round that this phone is told of and `is_it` is true for.
async fn hear(phone: &mut Phone, is_it: impl Fn(&Value) -> bool) -> Value {
    loop {
        let told = phone.wait_for("round_changed").await;
        if is_it(&told["round"]) {
            return told["round"].clone();
        }
    }
}

#[sqlx::test]
async fn a_game_from_the_first_card_to_the_winner(db: PgPool) {
    let mut s = Scene::start(db).await;
    s.bob.post(&s.path("/bingo"), json!({ "size": 5, "things": ["one"] })).await.ok(400);
    let path = deal(&s).await;
    let asked = hear(&mut s.cats, |_| true).await;
    assert_eq!((&asked["kind"], &asked["started_by"]), (&json!("bingo"), &json!(s.bob.id)));
    assert_eq!(asked["text"], "bob started bingo. Update Null9 to play.");
    assert_eq!((&asked["title"], &asked["count"]), (&json!("Bad films"), &json!(12)));
    // Nobody gets a card without asking.
    assert_eq!((asked.get("your_card"), asked.get("things")), (None, None));
    assert_eq!(asked["players"], json!([s.bob.id]));
    let card = format!("{path}/bingo/card");
    s.cat.patch(&card, json!({ "deal": 1, "set": [0] })).await.ok(409);
    s.cat.put(&card, Value::Null).await.ok(204);
    s.cat.put(&card, Value::Null).await.ok(204);

    fill_line(&s, &path, &s.cat).await;
    s.bob.post(&format!("{path}/bingo/call"), Value::Null).await.ok(409);
    s.cat.post(&format!("{path}/bingo/call"), Value::Null).await.ok(204);
    let called = hear(&mut s.bobs, |round| round["called"][0].is_object()).await;
    assert_eq!(called["called"][0]["user_id"], s.cat.id);
    assert_eq!(called["called"][0]["line"].as_array().unwrap().len(), 3);

    let verdict = format!("{path}/bingo/verdict");
    let counts = json!({ "user_id": s.cat.id, "counts": true });
    s.cat.post(&verdict, counts.clone()).await.ok(403);
    s.bob.post(&verdict, counts.clone()).await.ok(204);
    s.bob.post(&verdict, counts).await.ok(409);
    let won = hear(&mut s.cats, |round| round["winners"][0].is_string()).await;
    assert_eq!((&won["winners"], &won["called"]), (&json!([s.cat.id]), &json!([])));

    s.cat.post(&format!("{path}/bingo/deal"), Value::Null).await.ok(403);
    s.bob.post(&format!("{path}/bingo/deal"), Value::Null).await.ok(204);
    let again = hear(&mut s.cats, |round| round["deal"] == 2).await;
    assert_eq!(again["your_card"]["marked"], json!(vec![false; 9]));
    s.cat.delete(&path).await.ok(403);
    s.bob.delete(&path).await.ok(204);
    assert_eq!(see(&s, &s.cat).await, Value::Null);
}

#[sqlx::test]
async fn nobody_is_sent_the_card_of_someone_else(db: PgPool) {
    let mut s = Scene::start(db).await;
    let path = deal(&s).await;
    s.cat.put(&format!("{path}/bingo/card"), Value::Null).await.ok(204);
    fill_line(&s, &path, &s.bob).await;
    let bobs = see(&s, &s.bob).await["your_card"].clone();
    let told = hear(&mut s.cats, |round| {
        round["things"].as_array().is_some_and(|all| all.iter().any(|thing| thing["marks"] == 1))
    })
    .await;
    let loaded = see(&s, &s.cat).await;
    for round in [&told, &loaded] {
        assert_eq!(round["your_card"]["marked"], json!(vec![false; 9]));
        assert_ne!(round["your_card"]["fields"], bobs["fields"]);
        assert_eq!(round["called"], json!([]), "Bob has not called yet");
        // Bob is in it as the one who started it, the judge and a player, and not at a mark.
        let marked = round["things"].as_array().unwrap().iter().filter(|one| one["marks"] == 1);
        assert_eq!(marked.count(), 3);
        for thing in round["things"].as_array().unwrap() {
            let keys: Vec<&String> = thing.as_object().unwrap().keys().collect();
            assert_eq!(keys, ["marks", "text"]);
        }
    }
}

#[sqlx::test]
async fn whoever_may_not_write_there_can_only_look_on(db: PgPool) {
    let s = Scene::start(db).await;
    let hide = format!("/channels/{}/overrides/members/{}", s.channel, s.cat.id);
    s.ann.put(&hide, json!({ "deny": ["send_messages"] })).await.ok(204);
    s.cat.post(&s.path("/bingo"), list()).await.ok(403);
    let path = deal(&s).await;
    let seen = see(&s, &s.cat).await;
    assert_eq!((&seen["kind"], seen.get("things")), (&json!("bingo"), None));
    s.cat.put(&format!("{path}/bingo/card"), Value::Null).await.ok(403);
    s.cat.put(&format!("{path}/bingo/judge"), Value::Null).await.ok(403);

    // Losing it during the game counts at once.
    s.ann.put(&hide, json!({ "deny": [] })).await.ok(204);
    s.cat.put(&format!("{path}/bingo/card"), Value::Null).await.ok(204);
    s.ann.put(&hide, json!({ "deny": ["send_messages"] })).await.ok(204);
    s.cat.patch(&format!("{path}/bingo/card"), json!({ "deal": 1 })).await.ok(403);
    s.cat.post(&format!("{path}/bingo/call"), Value::Null).await.ok(403);
}

#[sqlx::test]
async fn nobody_outside_the_call_plays(db: PgPool) {
    let mut s = Scene::start(db).await;
    s.ann.post(&s.path("/bingo"), list()).await.ok(409);
    let path = deal(&s).await;
    s.ann.get(&s.path("")).await.ok(409);
    let card = format!("{path}/bingo/card");
    s.ann.put(&card, Value::Null).await.ok(409);
    s.ann.patch(&card, json!({ "deal": 1 })).await.ok(409);
    s.ann.post(&format!("{path}/bingo/call"), Value::Null).await.ok(409);
    s.ann.put(&format!("{path}/bingo/judge"), Value::Null).await.ok(409);
    // Someone who can't see the channel does not even learn that it is there.
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    let hide = format!("/channels/{}/overrides/members/{}", s.channel, dan.id);
    s.ann.put(&hide, json!({ "deny": ["view_channel"] })).await.ok(204);
    dan.put(&card, Value::Null).await.ok(404);

    // Someone who comes later can still get a card.
    let eve = s.server.join(&s.ann, &s.id, "eve").await;
    joined_as_third(&mut s, &eve).await;
    eve.put(&card, Value::Null).await.ok(204);
    assert_eq!(see(&s, &eve).await["your_card"]["marked"], json!(vec![false; 9]));
    // Bob is still there, so nobody else judges.
    eve.put(&format!("{path}/bingo/judge"), Value::Null).await.ok(409);
    // The ready check is another kind of round.
    eve.put(&format!("{path}/ready"), Value::Null).await.ok(409);
}
