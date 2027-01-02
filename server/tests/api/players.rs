//! Messages that ask who is up for a game.

use std::time::Duration;

use crate::common::{Client, Live, Reply, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;
use time::{OffsetDateTime, format_description::well_known::Rfc3339};
use uuid::Uuid;

pub struct Scene {
    pub server: TestServer,
    pub id: String,
    /// In `group`.
    pub text: String,
    /// Outside of it, and there for good.
    pub voice: String,
    pub group: String,
    /// The owner.
    pub ann: Client,
    pub bob: Client,
    pub cat: Client,
}

impl Scene {
    pub async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, text_channel) = ann.create_server().await;
        let group = ann.post(&format!("/servers/{id}/groups"), json!({ "name": "Games" })).await;
        let group = text(&group.ok(201)["id"]);
        let place = json!({ "group_id": group, "follows_group": true });
        ann.patch(&format!("/channels/{text_channel}"), place).await.ok(204);
        let voice = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        Self { server, id, text: text_channel, voice, group, ann, bob, cat }
    }

    pub async fn try_ask(&self, who: &Client, players: Value) -> Reply {
        let body = json!({ "body": "Deep Rock Galactic", "players": players });
        who.post_message(&self.text, body).await
    }

    /// Ann asks, for now unless there is a time, and gets the id of the message.
    pub async fn ask(&self, players: Value) -> String {
        text(&self.try_ask(&self.ann, players).await.ok(201)["id"])
    }

    /// What this person's app may do in a place, from an exception for them.
    pub async fn except(&self, who: &Client, place: &str, rule: Value) {
        let path = format!("{place}/overrides/members/{}", who.id);
        self.ann.put(&path, rule).await.ok(204);
    }

    pub async fn except_in_group(&self, who: &Client, rule: Value) {
        self.except(who, &format!("/servers/{}/groups/{}", self.id, self.group), rule).await;
    }

    /// The voice channel as this person's app gets it, or null.
    pub async fn channel(&self, who: &Client, channel: &Value) -> Value {
        let details = who.get(&format!("/servers/{}", self.id)).await.ok(200);
        let channels = details["channels"].as_array().unwrap();
        channels.iter().find(|c| c["id"] == *channel).cloned().unwrap_or(Value::Null)
    }

    /// As if this many minutes had passed since everything about every ask.
    pub async fn let_pass(&self, minutes: i32) {
        sqlx::query("UPDATE player_asks SET starts_at = starts_at - make_interval(mins => $1)")
            .bind(minutes)
            .execute(&self.server.db)
            .await
            .unwrap();
    }
}

pub fn in_minutes(minutes: i64) -> String {
    let at = OffsetDateTime::now_utc() + time::Duration::minutes(minutes);
    at.replace_nanosecond(0).unwrap().format(&Rfc3339).unwrap()
}

pub async fn press(who: &Client, message: &str, is_in: bool) -> Reply {
    who.put(&format!("/messages/{message}/players"), json!({ "in": is_in })).await
}

pub async fn start(who: &Client, message: &str) -> Reply {
    who.post(&format!("/messages/{message}/players/start"), json!({})).await
}

pub async fn take_back(who: &Client, message: &str) -> Reply {
    who.post(&format!("/messages/{message}/players/take-back"), Value::Null).await
}

pub async fn card(who: &Client, message: &str) -> Value {
    who.get(&format!("/messages/{message}")).await.ok(200)["players"].clone()
}

pub fn names(card: &Value) -> Vec<&str> {
    card["people"].as_array().unwrap().iter().map(|p| p["name"].as_str().unwrap()).collect()
}

/// Waits until the server has brought the card into this state by itself.
pub async fn wait_for_state(who: &Client, message: &str, state: &str) -> Value {
    for _ in 0..100 {
        let card = card(who, message).await;
        if card["state"] == state {
            return card;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    panic!("it never was {state}: {}", card(who, message).await);
}

pub async fn connect(who: &Client) -> Live {
    let mut live = who.live(json!({})).await;
    live.next_of("ready").await;
    live
}

pub async fn next_notice(live: &mut Live) -> Value {
    loop {
        let message = live.next().await;
        if message["type"] == "players_notice" {
            return message;
        }
    }
}

/// Longer than the server takes to look for what is due.
pub async fn hears_of_no_notice(live: &mut Live) {
    let notice = tokio::time::timeout(Duration::from_secs(7), next_notice(live)).await;
    assert!(notice.is_err(), "{notice:?}");
}

#[sqlx::test]
async fn people_say_that_they_are_in_and_take_it_back(db: PgPool) {
    let s = Scene::start(db).await;
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_players"], true);
    assert_eq!(s.ann.say(&s.text, "hello").await["players"], Value::Null);

    let message = s.ask(json!({ "places": 4 })).await;
    let shown = card(&s.bob, &message).await;
    assert_eq!(
        (&shown["game"], &shown["places"], &shown["state"], &shown["starts_at"]),
        (&json!("Deep Rock Galactic"), &json!(4), &json!("open"), &Value::Null)
    );
    assert_eq!(
        (&shown["mine"], &shown["may_join"], &shown["new_channel"], &shown["channel_id"]),
        (&json!(false), &json!(true), &json!(true), &Value::Null)
    );
    assert_eq!(shown["people"], json!([{ "user_id": s.ann.id, "name": "ann" }]));

    let mut live = connect(&s.cat).await;
    let shown = press(&s.bob, &message, true).await.ok(200);
    assert_eq!(names(&shown["players"]), ["ann", "bob"]);
    assert_eq!((&shown["players"]["mine"], &shown["edited_at"]), (&json!(true), &Value::Null));
    let heard = live.next_of("message_updated").await["message"]["players"].clone();
    assert_eq!((names(&heard), &heard["mine"]), (vec!["ann", "bob"], &json!(false)));
    // Once more changes nothing, so nobody hears of it.
    press(&s.bob, &message, true).await.ok(200);
    let shown = press(&s.bob, &message, false).await.ok(200);
    assert_eq!(names(&shown["players"]), ["ann"]);
    press(&s.bob, &message, false).await.ok(200);
    assert_eq!(names(&live.next_of("message_updated").await["message"]["players"]), ["ann"]);
    // Whoever asked takes all of it back instead.
    press(&s.ann, &message, false).await.ok(409);

    let plain = text(&s.ann.say(&s.text, "hello").await["id"]);
    press(&s.bob, &plain, true).await.ok(404);
    start(&s.ann, &plain).await.ok(404);
    take_back(&s.ann, &plain).await.ok(404);
}

#[sqlx::test]
async fn two_people_cannot_both_take_the_last_place(db: PgPool) {
    let s = Scene::start(db).await;
    for _ in 0..5 {
        let message = s.ask(json!({ "places": 2, "starts_at": in_minutes(60) })).await;
        let (bob, cat) = tokio::join!(press(&s.bob, &message, true), press(&s.cat, &message, true));
        let (won, lost) = if bob.status == 200 { (bob, cat) } else { (cat, bob) };
        assert_eq!(names(&won.ok(200)["players"]).len(), 2);
        assert_eq!(lost.ok(409)["error"]["code"], "full");
        assert_eq!(names(&card(&s.ann, &message).await).len(), 2);
        take_back(&s.ann, &message).await.ok(200);
    }
}

#[sqlx::test]
async fn it_starts_when_it_is_full_and_opens_a_channel(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(json!({ "places": 2 })).await;
    let (mut ann, mut bob, mut cat) =
        (connect(&s.ann).await, connect(&s.bob).await, connect(&s.cat).await);
    let shown = press(&s.bob, &message, true).await.ok(200)["players"].clone();
    assert_eq!((&shown["state"], &shown["mine"]), (&json!("started"), &json!(true)));
    let channel = s.channel(&s.cat, &shown["channel_id"]).await;
    assert_eq!(
        (&channel["name"], &channel["kind"], &channel["group_id"], &channel["follows_group"]),
        (&json!("Deep Rock Galactic"), &json!("voice"), &json!(s.group), &json!(true))
    );
    assert_eq!(channel["temporary"], json!({ "made_by": s.ann.id, "max_people": null }));

    for live in [&mut ann, &mut bob] {
        let notice = next_notice(live).await;
        assert_eq!(
            (&notice["kind"], &notice["game"], &notice["message_id"], &notice["channel_id"]),
            (&json!("started"), &json!("Deep Rock Galactic"), &json!(message), &json!(s.text))
        );
        assert_eq!(
            (&notice["voice_channel_id"], &notice["voice_channel_name"]),
            (&channel["id"], &channel["name"])
        );
        assert_eq!(names(&notice), ["ann", "bob"]);
    }
    hears_of_no_notice(&mut cat).await;

    // It stays as it is.
    press(&s.cat, &message, true).await.ok(409);
    press(&s.bob, &message, false).await.ok(409);
    take_back(&s.ann, &message).await.ok(409);
    // Sent again because no answer came.
    press(&s.bob, &message, true).await.ok(200);
    start(&s.ann, &message).await.ok(200);
    assert_eq!(names(&card(&s.cat, &message).await), ["ann", "bob"]);
}

#[sqlx::test]
async fn one_for_later_waits_for_its_time(db: PgPool) {
    let s = Scene::start(db).await;
    let at = in_minutes(30);
    let message = s.ask(json!({ "places": 2, "starts_at": at })).await;
    let shown = press(&s.bob, &message, true).await.ok(200)["players"].clone();
    assert_eq!((&shown["state"], &shown["starts_at"]), (&json!("open"), &json!(at)));
    // A place can still be given back.
    press(&s.bob, &message, false).await.ok(200);
    press(&s.cat, &message, true).await.ok(200);
    let mut live = connect(&s.cat).await;
    hears_of_no_notice(&mut live).await;
    s.let_pass(30).await;
    assert_eq!(next_notice(&mut live).await["kind"], "started");
    let shown = card(&s.cat, &message).await;
    assert_eq!((&shown["state"], names(&shown)), (&json!("started"), vec!["ann", "cat"]));
    // Only once, also for another device.
    hears_of_no_notice(&mut connect(&s.cat).await).await;
}

#[sqlx::test]
async fn whoever_asked_can_start_it_with_fewer_and_early(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(json!({ "places": 4, "starts_at": in_minutes(30) })).await;
    start(&s.ann, &message).await.ok(409);
    press(&s.bob, &message, true).await.ok(200);
    start(&s.bob, &message).await.ok(403);
    let shown = start(&s.ann, &message).await.ok(200)["players"].clone();
    assert_eq!((&shown["state"], names(&shown)), (&json!("started"), vec!["ann", "bob"]));
    assert!(shown["channel_id"].is_string() && shown["started_at"].is_string());
}

#[sqlx::test]
async fn whoever_asked_hears_that_it_is_time(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(json!({ "places": 4, "starts_at": in_minutes(30) })).await;
    press(&s.bob, &message, true).await.ok(200);
    let (mut ann, mut bob) = (connect(&s.ann).await, connect(&s.bob).await);
    s.let_pass(30).await;
    let notice = next_notice(&mut ann).await;
    assert_eq!((&notice["kind"], &notice["places"]), (&json!("time"), &json!(4)));
    assert_eq!((names(&notice), &notice["voice_channel_id"]), (vec!["ann", "bob"], &Value::Null));
    hears_of_no_notice(&mut bob).await;
    hears_of_no_notice(&mut ann).await;
    assert_eq!(card(&s.bob, &message).await["state"], "open");
    // It then starts as soon as it is full.
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    press(&s.cat, &message, true).await.ok(200);
    let shown = press(&dan, &message, true).await.ok(200);
    assert_eq!(shown["players"]["state"], "started");
}

#[sqlx::test]
async fn it_ends_two_hours_after_its_time_also_after_a_restart(db: PgPool) {
    let mut s = Scene::start(db.clone()).await;
    let first = s.ask(json!({ "places": 3 })).await;
    let mut live = connect(&s.bob).await;
    s.let_pass(121).await;
    // At once, whenever the server gets to it.
    assert_eq!(card(&s.bob, &first).await["state"], "ended");
    press(&s.bob, &first, true).await.ok(409);
    start(&s.ann, &first).await.ok(409);
    take_back(&s.ann, &first).await.ok(409);
    let heard = live.next_of("message_updated").await;
    assert_eq!(heard["message"]["players"]["state"], "ended");

    let second = s.ask(json!({ "places": 2, "starts_at": in_minutes(10) })).await;
    press(&s.bob, &second, true).await.ok(200);
    s.server.stop().await;
    // It was full, but nobody would come any more.
    s.let_pass(131).await;
    let server = TestServer::start(db).await;
    let (ann, bob) = (s.ann.on(&server), s.bob.on(&server));
    assert_eq!(card(&bob, &second).await["state"], "ended");
    press(&bob, &second, false).await.ok(409);
    tokio::time::sleep(Duration::from_secs(1)).await;
    let details = ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["channels"].as_array().unwrap().len(), 2);
}

#[sqlx::test]
async fn it_starts_after_a_restart(db: PgPool) {
    let mut s = Scene::start(db.clone()).await;
    let message = s.ask(json!({ "places": 2, "starts_at": in_minutes(10) })).await;
    press(&s.bob, &message, true).await.ok(200);
    s.server.stop().await;
    s.let_pass(20).await;
    let server = TestServer::start(db).await;
    let bob = s.bob.on(&server);
    wait_for_state(&bob, &message, "started").await;
    // The notice waited for their first device.
    assert_eq!(next_notice(&mut connect(&bob).await).await["kind"], "started");
}

#[sqlx::test]
async fn only_whoever_asked_takes_it_back(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(json!({ "places": 3 })).await;
    press(&s.bob, &message, true).await.ok(200);
    take_back(&s.bob, &message).await.ok(403);
    let (mut ann, mut bob) = (connect(&s.ann).await, connect(&s.bob).await);
    assert_eq!(take_back(&s.ann, &message).await.ok(200)["players"]["state"], "taken_back");
    take_back(&s.ann, &message).await.ok(200);
    assert_eq!(next_notice(&mut bob).await["kind"], "taken_back");
    hears_of_no_notice(&mut ann).await;
    press(&s.cat, &message, true).await.ok(409);
    start(&s.ann, &message).await.ok(409);
}

#[sqlx::test]
async fn leaving_the_server_gives_the_place_back(db: PgPool) {
    let s = Scene::start(db).await;
    s.except_in_group(&s.bob, json!({ "allow": ["make_temporary_channels"] })).await;
    let anns = s.ask(json!({ "places": 3 })).await;
    let bobs = text(&s.try_ask(&s.bob, json!({ "places": 3 })).await.ok(201)["id"]);
    press(&s.bob, &anns, true).await.ok(200);
    press(&s.cat, &bobs, true).await.ok(200);
    let mut live = connect(&s.cat).await;
    s.bob.delete(&format!("/servers/{}/members/{}", s.id, s.bob.id)).await.ok(204);

    // His own ends as if he had taken it back.
    let mut heard = vec![live.next_of("message_updated").await];
    heard.push(live.next_of("message_updated").await);
    heard.sort_by_key(|event| event["message"]["id"] == json!(bobs));
    assert_eq!(names(&heard[0]["message"]["players"]), ["ann"]);
    assert_eq!(heard[1]["message"]["players"]["state"], "taken_back");
    assert_eq!(names(&card(&s.cat, &bobs).await), ["cat"]);
    assert_eq!(next_notice(&mut live).await["kind"], "taken_back");
}

#[sqlx::test]
async fn it_can_be_in_a_channel_that_exists(db: PgPool) {
    let s = Scene::start(db).await;
    // Bob may not make channels.
    s.try_ask(&s.bob, json!({ "places": 2 })).await.ok(403);
    let asked = json!({ "places": 2, "channel_id": s.voice });
    let message = text(&s.try_ask(&s.bob, asked).await.ok(201)["id"]);
    let shown = card(&s.cat, &message).await;
    assert_eq!((&shown["new_channel"], &shown["channel_id"]), (&json!(false), &json!(s.voice)));
    let shown = press(&s.cat, &message, true).await.ok(200)["players"].clone();
    assert_eq!((&shown["state"], &shown["channel_id"]), (&json!("started"), &json!(s.voice)));
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["channels"].as_array().unwrap().len(), 2);
}

#[sqlx::test]
async fn a_hidden_voice_channel_stays_hidden(db: PgPool) {
    let s = Scene::start(db).await;
    let secret = json!({ "name": "Secret lair", "kind": "voice" });
    let secret = s.ann.post(&format!("/servers/{}/channels", s.id), secret).await.ok(201);
    let secret = text(&secret["id"]);
    let place = format!("/channels/{secret}");
    s.except(&s.bob, &place, json!({ "deny": ["view_channel"] })).await;
    let mut live = connect(&s.bob).await;
    let message = s.ask(json!({ "places": 3, "channel_id": secret })).await;
    let heard = live.next_of("message_created").await;
    assert!(!heard.to_string().contains(&secret), "{heard}");
    let whole = s.bob.get(&format!("/messages/{message}")).await.ok(200);
    assert!(!whole.to_string().contains(&secret), "{whole}");
    let players = &whole["players"];
    assert_eq!((&players["channel_id"], &players["may_join"]), (&Value::Null, &json!(false)));
    press(&s.bob, &message, true).await.ok(403);
    // Asking for one that he can't see does not say that it is there.
    let asked = json!({ "places": 2, "channel_id": secret });
    s.try_ask(&s.bob, asked).await.ok(404);

    // Cat is in, and loses sight of the channel before it starts.
    press(&s.cat, &message, true).await.ok(200);
    let mut cat = connect(&s.cat).await;
    s.except(&s.cat, &place, json!({ "deny": ["view_channel"] })).await;
    start(&s.ann, &message).await.ok(200);
    hears_of_no_notice(&mut cat).await;
    let shown = card(&s.cat, &message).await;
    assert_eq!((&shown["state"], &shown["channel_id"]), (&json!("started"), &Value::Null));
}

#[sqlx::test]
async fn someone_who_may_not_join_voice_there_cannot_be_in(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(json!({ "places": 4 })).await;
    s.except_in_group(&s.bob, json!({ "deny": ["connect"] })).await;
    assert_eq!(card(&s.bob, &message).await["may_join"], false);
    press(&s.bob, &message, true).await.ok(403);
    // Writing is something else.
    s.except_in_group(&s.bob, json!({ "deny": ["send_messages"] })).await;
    press(&s.bob, &message, true).await.ok(200);
    // A timeout only lets them take it back.
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    press(&s.bob, &message, false).await.ok(200);
    press(&s.cat, &message, true).await.ok(200);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    press(&s.bob, &message, true).await.ok(403);
    s.ann.delete(&timeout).await.ok(204);
    press(&s.bob, &message, true).await.ok(200);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    press(&s.bob, &message, false).await.ok(200);
    // The same for someone who has just joined.
    s.ann.delete(&timeout).await.ok(204);
    s.server.only_reads(&s.bob, true).await;
    let refused = press(&s.bob, &message, true).await.ok(403);
    assert_eq!(refused["error"]["code"], "new_here");

    s.except_in_group(&s.cat, json!({ "deny": ["view_channel"] })).await;
    press(&s.cat, &message, false).await.ok(404);
    let eve = s.server.admin("eve").await;
    press(&eve, &message, true).await.ok(404);
    start(&eve, &message).await.ok(404);
}

#[sqlx::test]
async fn without_a_channel_whoever_asked_picks_another(db: PgPool) {
    let s = Scene::start(db).await;
    let made = json!({ "name": "Den", "kind": "voice" });
    let den = s.ann.post(&format!("/servers/{}/channels", s.id), made).await.ok(201);
    let den = text(&den["id"]);
    let asked = json!({ "places": 2, "channel_id": den });
    let message = text(&s.try_ask(&s.bob, asked).await.ok(201)["id"]);
    s.ann.delete(&format!("/channels/{den}")).await.ok(204);
    let mut live = connect(&s.bob).await;
    // Cat gets the place all the same.
    let gone = card(&s.cat, &message).await;
    assert_eq!((&gone["channel_id"], &gone["may_join"]), (&Value::Null, &json!(true)));
    let shown = press(&s.cat, &message, true).await.ok(200)["players"].clone();
    assert_eq!((&shown["state"], &shown["needs_channel"]), (&json!("open"), &json!(true)));
    assert_eq!(next_notice(&mut live).await["kind"], "needs_channel");
    // Once is enough, although the server goes on trying.
    hears_of_no_notice(&mut live).await;

    start(&s.bob, &message).await.ok(409);
    let path = format!("/messages/{message}/players/start");
    s.bob.post(&path, json!({ "channel_id": s.text })).await.ok(400);
    s.bob.post(&path, json!({ "channel_id": Uuid::new_v4() })).await.ok(404);
    let shown = s.bob.post(&path, json!({ "channel_id": s.voice })).await.ok(200);
    let shown = &shown["players"];
    assert_eq!(
        (&shown["state"], &shown["needs_channel"], &shown["channel_id"]),
        (&json!("started"), &json!(false), &json!(s.voice))
    );
    assert_eq!(next_notice(&mut live).await["kind"], "started");
}

#[sqlx::test]
async fn it_never_makes_a_channel_that_whoever_asked_may_not_make(db: PgPool) {
    let s = Scene::start(db).await;
    s.except_in_group(&s.bob, json!({ "allow": ["make_temporary_channels"] })).await;
    let message = text(&s.try_ask(&s.bob, json!({ "places": 2 })).await.ok(201)["id"]);
    s.except_in_group(&s.bob, json!({})).await;
    let shown = press(&s.cat, &message, true).await.ok(200);
    assert_eq!(shown["players"]["needs_channel"], true);
    start(&s.bob, &message).await.ok(403);
    // It starts by itself once he may again.
    s.except_in_group(&s.bob, json!({ "allow": ["make_temporary_channels"] })).await;
    let shown = wait_for_state(&s.cat, &message, "started").await;
    assert_eq!(shown["needs_channel"], false);
    let channel = s.channel(&s.cat, &shown["channel_id"]).await;
    assert_eq!(channel["temporary"]["made_by"], json!(s.bob.id));
}

#[sqlx::test]
async fn an_ask_has_two_to_twenty_five_places_and_a_time_soon(db: PgPool) {
    let s = Scene::start(db).await;
    let status = async |players: Value| s.try_ask(&s.ann, players).await.status;
    assert_eq!(status(json!({ "places": 2 })).await, 201);
    assert_eq!(
        status(json!({ "places": 25, "starts_at": in_minutes(7 * 24 * 60 - 1) })).await,
        201
    );
    for wrong in [
        json!({ "places": 1 }),
        json!({ "places": 26 }),
        json!({ "places": 2, "starts_at": in_minutes(-1) }),
        json!({ "places": 2, "starts_at": in_minutes(7 * 24 * 60 + 1) }),
        json!({ "places": 2, "starts_at": "soon" }),
        json!({ "places": 2, "channel_id": s.text }),
    ] {
        assert_eq!(status(wrong.clone()).await, 400, "{wrong}");
    }
    let send = async |more: Value| {
        let mut body = json!({ "body": "Rust", "players": { "places": 2 } });
        for (name, value) in more.as_object().unwrap() {
            body[name] = value.clone();
        }
        s.ann.post_message(&s.text, body).await.status
    };
    for wrong in [
        json!({ "body": " " }),
        json!({ "body": "x".repeat(101) }),
        json!({ "body": "two\nlines" }),
        json!({ "poll": { "answers": ["a", "b"], "several": false, "minutes": 60 } }),
        json!({ "roll": "d6" }),
        json!({ "file_ids": [Uuid::new_v4()] }),
        json!({ "thread_root_id": s.ann.say(&s.text, "a thread").await["id"] }),
    ] {
        assert_eq!(send(wrong.clone()).await, 400, "{wrong}");
    }

    // A text channel without a group has no place for a new one.
    let made = json!({ "name": "alone", "kind": "text" });
    let alone = s.ann.post(&format!("/servers/{}/channels", s.id), made).await.ok(201);
    let alone = text(&alone["id"]);
    let ask = json!({ "body": "Rust", "players": { "places": 2 } });
    s.ann.post_message(&alone, ask).await.ok(400);
    let ask = json!({ "body": "Rust", "players": { "places": 2, "channel_id": s.voice } });
    s.ann.post_message(&alone, ask).await.ok(201);
}

#[sqlx::test]
async fn one_sent_twice_is_there_once_also_when_its_time_has_passed(db: PgPool) {
    let s = Scene::start(db).await;
    let mut ask = json!({
        "body": "Rust", "nonce": Uuid::new_v4(),
        "players": { "places": 3, "starts_at": in_minutes(1) },
    });
    let first = s.ann.post_message(&s.text, ask.clone()).await.ok(201);
    ask["players"]["starts_at"] = json!(in_minutes(-1));
    let again = s.ann.post_message(&s.text, ask).await.ok(200);
    assert_eq!(again["id"], first["id"]);
}

#[sqlx::test]
async fn one_person_has_ten_open_at_most(db: PgPool) {
    let s = Scene::start(db).await;
    let mut last = String::new();
    for _ in 0..10 {
        last = s.ask(json!({ "places": 2 })).await;
    }
    s.try_ask(&s.ann, json!({ "places": 2 })).await.ok(409);
    take_back(&s.ann, &last).await.ok(200);
    s.ask(json!({ "places": 2 })).await;
}

#[sqlx::test]
async fn an_older_app_gets_it_as_text(db: PgPool) {
    let s = Scene::start(db).await;
    let body = async |message: &str| {
        let shown = s.bob.get(&format!("/messages/{message}")).await.ok(200);
        text(&shown["body"])
    };
    let message = s.ask(json!({ "places": 4 })).await;
    let ask = "Who's up for Deep Rock Galactic? Now, 4 players.\nUpdate Null9 to join in.";
    assert_eq!(body(&message).await, ask);
    let later = s.ask(json!({ "places": 2, "starts_at": in_minutes(9) })).await;
    let ask = "Who's up for Deep Rock Galactic? Later, 2 players.\nUpdate Null9 to join in.";
    assert_eq!(body(&later).await, ask);
    press(&s.bob, &message, true).await.ok(200);
    start(&s.ann, &message).await.ok(200);
    let started = "Who's up for Deep Rock Galactic? Now, 4 players.\nIt has started.";
    assert_eq!(body(&message).await, started);
    take_back(&s.ann, &later).await.ok(200);
    let ended = "Who's up for Deep Rock Galactic? Later, 2 players.\nIt has ended.";
    assert_eq!(body(&later).await, ended);

    // Only the game is searched, and a phone reads a whole sentence.
    let path = format!("/servers/{}/search", s.id);
    let found = s.bob.post(&path, json!({ "query": "galactic" })).await.ok(200);
    assert_eq!(found["messages"].as_array().unwrap().len(), 2);
    let found = s.bob.post(&path, json!({ "query": "update" })).await.ok(200);
    assert!(found["messages"].as_array().unwrap().is_empty());
    let level = json!({ "level": "all" });
    s.cat.put(&format!("/servers/{}/notifications", s.id), level).await.ok(204);
    let notices = s.cat.quiet().await.next().await;
    assert_eq!(notices["notices"][0]["body"], "Who's up for Deep Rock Galactic?");
}

#[sqlx::test]
async fn it_cannot_be_edited_and_goes_with_its_message(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(json!({ "places": 2 })).await;
    let path = format!("/messages/{message}");
    s.ann.patch(&path, json!({ "body": "Rust" })).await.ok(409);
    press(&s.bob, &message, true).await.ok(200);
    let channel = card(&s.ann, &message).await["channel_id"].clone();
    s.ann.delete(&path).await.ok(204);
    let gone = s.ann.get(&path).await.ok(200);
    assert_eq!((&gone["players"], &gone["body"]), (&Value::Null, &json!("")));
    press(&s.cat, &message, true).await.ok(404);
    let left: i64 = sqlx::query_scalar(
        "SELECT (SELECT count(*) FROM player_asks) + (SELECT count(*) FROM player_ask_people)",
    )
    .fetch_one(&s.server.db)
    .await
    .unwrap();
    assert_eq!(left, 0);
    // The voice channel stays.
    assert_eq!(s.channel(&s.ann, &channel).await["id"], channel);
}

#[sqlx::test]
async fn a_phone_gets_the_notice_until_it_is_old(db: PgPool) {
    let s = Scene::start(db).await;
    let mut phone = s.bob.quiet().await;
    phone.next().await;
    let message = s.ask(json!({ "places": 2 })).await;
    press(&s.bob, &message, true).await.ok(200);
    let mut shown = phone.next().await;
    while shown["players"].is_null() {
        shown = phone.next().await;
    }
    let notice = &shown["players"][0];
    assert_eq!((&notice["kind"], &notice["message_id"]), (&json!("started"), &json!(message)));

    let quiet = json!({ "on": true });
    s.bob.put("/me/do-not-disturb", quiet).await.ok(204);
    assert_eq!(s.bob.quiet().await.next().await["players"], Value::Null);
    s.bob.put("/me/do-not-disturb", json!({ "on": false })).await.ok(204);
    assert!(s.bob.quiet().await.next().await["players"].is_array());
    sqlx::query("UPDATE player_ask_people SET notice_at = now() - interval '16 minutes'")
        .execute(&s.server.db)
        .await
        .unwrap();
    assert_eq!(s.bob.quiet().await.next().await["players"], Value::Null);
}

/// A card that arrives live says what counts now, not what counted when the app connected.
#[sqlx::test]
async fn a_live_card_knows_that_a_timeout_ran_out(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(json!({ "places": 4 })).await;
    let path = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    s.ann.put(&path, json!({ "minutes": 1 })).await.ok(200);
    let mut bob = connect(&s.bob).await;
    press(&s.cat, &message, true).await.ok(200);
    let update = bob.next_of("event").await;
    assert_eq!(update["message"]["players"]["may_join"], false);
    // It runs out by itself, so no app hears of it.
    sqlx::query("UPDATE timeouts SET until = now()").execute(&s.server.db).await.unwrap();
    press(&s.cat, &message, false).await.ok(200);
    let update = bob.next_of("event").await;
    assert_eq!(update["message"]["players"]["may_join"], true);
    press(&s.bob, &message, true).await.ok(200);
}

#[sqlx::test]
async fn it_needs_no_channel_while_a_place_is_open(db: PgPool) {
    let s = Scene::start(db).await;
    s.except_in_group(&s.bob, json!({ "allow": ["make_temporary_channels"] })).await;
    let message = text(&s.try_ask(&s.bob, json!({ "places": 3 })).await.ok(201)["id"]);
    s.except_in_group(&s.bob, json!({})).await;
    for who in [&s.ann, &s.cat] {
        press(who, &message, true).await.ok(200);
    }
    assert_eq!(card(&s.bob, &message).await["needs_channel"], true);
    let shown = press(&s.cat, &message, false).await.ok(200)["players"].clone();
    assert_eq!(shown["needs_channel"], false);
    press(&s.cat, &message, true).await.ok(200);
    s.ann.delete(&format!("/servers/{}/members/{}", s.id, s.cat.id)).await.ok(204);
    let shown = card(&s.bob, &message).await;
    assert_eq!((&shown["needs_channel"], names(&shown)), (&json!(false), vec!["bob", "ann"]));
}

/// They could not give it back themselves, and would not hear that it starts.
#[sqlx::test]
async fn whoever_lost_sight_of_the_message_holds_no_place(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(json!({ "places": 2, "starts_at": in_minutes(60) })).await;
    press(&s.bob, &message, true).await.ok(200);
    press(&s.cat, &message, true).await.ok(409);
    s.except(&s.bob, &format!("/channels/{}", s.text), json!({ "deny": ["view_channel"] })).await;
    let shown = press(&s.cat, &message, true).await.ok(200)["players"].clone();
    assert_eq!(names(&shown), ["ann", "cat"]);

    s.except(&s.cat, &format!("/channels/{}", s.text), json!({ "deny": ["view_channel"] })).await;
    let mut live = connect(&s.ann).await;
    s.let_pass(61).await;
    // Its time has come, and it is not full any more.
    assert_eq!(next_notice(&mut live).await["kind"], "time");
    let shown = card(&s.ann, &message).await;
    assert_eq!((&shown["state"], names(&shown)), (&json!("open"), vec!["ann"]));
}

#[sqlx::test]
async fn a_mention_in_the_game_does_not_get_into_the_name_of_the_channel(db: PgPool) {
    let s = Scene::start(db).await;
    for (game, name) in [("Chess with <@$> now", "Chess with now"), ("<@$>", "Game")] {
        let game = game.replace('$', &s.bob.id);
        let body = json!({ "body": game, "players": { "places": 2 } });
        let message = text(&s.ann.post_message(&s.text, body).await.ok(201)["id"]);
        let shown = press(&s.bob, &message, true).await.ok(200)["players"].clone();
        assert_eq!(s.channel(&s.ann, &shown["channel_id"]).await["name"], name);
    }
}

#[sqlx::test]
async fn it_goes_with_its_text_channel_but_the_voice_channel_stays(db: PgPool) {
    let s = Scene::start(db).await;
    let started = s.ask(json!({ "places": 2 })).await;
    let shown = press(&s.bob, &started, true).await.ok(200)["players"].clone();
    let open = s.ask(json!({ "places": 3 })).await;
    press(&s.bob, &open, true).await.ok(200);
    s.ann.delete(&format!("/channels/{}", s.text)).await.ok(204);
    press(&s.cat, &open, true).await.ok(404);
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM player_ask_people")
        .fetch_one(&s.server.db)
        .await
        .unwrap();
    assert_eq!(left, 0);
    assert!(!s.channel(&s.bob, &shown["channel_id"]).await.is_null());
    hears_of_no_notice(&mut connect(&s.bob).await).await;
}

#[sqlx::test]
async fn a_lockdown_leaves_being_in_to_moderators(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(json!({ "places": 4 })).await;
    press(&s.bob, &message, true).await.ok(200);
    let lockdown = json!({ "minutes": 60, "read_only": true });
    s.ann.post(&format!("/servers/{}/lockdown", s.id), lockdown).await.ok(201);
    let refused = press(&s.cat, &message, true).await.ok(403);
    assert_eq!(refused["error"]["code"], "read_only");
    // Taking it back is no writing.
    press(&s.bob, &message, false).await.ok(200);
    press(&s.bob, &message, true).await.ok(403);
    s.ann.give_role(&s.id, &s.cat, json!(["manage_messages"])).await;
    press(&s.cat, &message, true).await.ok(200);
}

#[sqlx::test]
async fn whoever_asked_gets_the_role_for_makers_in_the_new_channel(db: PgPool) {
    let s = Scene::start(db).await;
    let role = json!({ "name": "Host", "permissions": ["mute_members"] });
    let role = text(&s.ann.post(&format!("/servers/{}/roles", s.id), role).await.ok(201)["id"]);
    let chosen = json!({ "temporary_role_id": role });
    s.ann.patch(&format!("/servers/{}", s.id), chosen).await.ok(204);
    s.except_in_group(&s.bob, json!({ "allow": ["make_temporary_channels"] })).await;
    let message = text(&s.try_ask(&s.bob, json!({ "places": 2 })).await.ok(201)["id"]);
    let shown = press(&s.cat, &message, true).await.ok(200)["players"].clone();
    let may_mute = async |who: &Client| {
        let channel = s.channel(who, &shown["channel_id"]).await;
        channel["permissions"].as_array().unwrap().contains(&json!("mute_members"))
    };
    assert!(may_mute(&s.bob).await);
    assert!(!may_mute(&s.cat).await);
}

/// Hides the message because of a report, and returns what shows it again.
pub async fn hide(s: &Scene, message: &str) -> String {
    let report = json!({ "message_id": message, "reason": "spam" });
    let code = s.cat.post(&format!("/servers/{}/reports", s.id), report).await.ok(201);
    let hidden = format!("/servers/{}/reports/{}/hidden", s.id, text(&code["code"]));
    s.ann.put(&hidden, json!({})).await.ok(204);
    hidden
}

#[sqlx::test]
async fn one_that_was_hidden_comes_back_with_only_whoever_asked(db: PgPool) {
    let s = Scene::start(db).await;
    let asked = json!({ "places": 3, "starts_at": in_minutes(60), "channel_id": s.voice });
    let message = text(&s.try_ask(&s.bob, asked).await.ok(201)["id"]);
    let before = card(&s.bob, &message).await;
    press(&s.cat, &message, true).await.ok(200);
    let hidden = hide(&s, &message).await;
    assert_eq!(card(&s.bob, &message).await, Value::Null);
    press(&s.cat, &message, false).await.ok(404);
    s.ann.delete(&hidden).await.ok(204);
    assert_eq!(card(&s.bob, &message).await, before);
    press(&s.cat, &message, true).await.ok(200);

    // Whoever asked left meanwhile, and the voice channel is gone.
    s.ann.put(&hidden, json!({})).await.ok(204);
    s.bob.delete(&format!("/servers/{}/members/{}", s.id, s.bob.id)).await.ok(204);
    s.ann.delete(&format!("/channels/{}", s.voice)).await.ok(204);
    s.ann.delete(&hidden).await.ok(204);
    let shown = card(&s.ann, &message).await;
    assert_eq!((&shown["state"], names(&shown)), (&json!("taken_back"), vec![]));
    assert_eq!((&shown["game"], &shown["channel_id"]), (&before["game"], &Value::Null));
}
