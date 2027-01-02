//! Votes on the game and the time of a game night.

use std::time::Duration;

use crate::common::{Client, Live, PASSWORD, Reply, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;
use time::{OffsetDateTime, format_description::well_known::Rfc3339};
use uuid::Uuid;

struct Scene {
    server: TestServer,
    id: String,
    text: String,
    voice: String,
    /// The owner.
    ann: Client,
    bob: Client,
    cat: Client,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, text) = ann.create_server().await;
        let voice = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        Self { server, id, text, voice, ann, bob, cat }
    }

    /// Two games and two times, in one and two days. It ends in an hour.
    fn vote(&self) -> Value {
        json!({
            "games": ["Valheim", "Rust"], "times": [in_hours(24), in_hours(48)],
            "channel_id": self.voice, "ends_at": in_hours(1),
        })
    }

    async fn send(&self, who: &Client, vote: Value) -> Reply {
        who.post_message(&self.text, json!({ "game_vote": vote })).await
    }

    /// Ann's vote, and the id of its message.
    async fn ask(&self) -> String {
        text(&self.send(&self.ann, self.vote()).await.ok(201)["id"])
    }

    /// The same from Bob. Nobody sees reports about themselves, so Ann can hide this one.
    async fn ask_as_bob(&self) -> String {
        self.ann.give_role(&self.id, &self.bob, json!(["make_events"])).await;
        text(&self.send(&self.bob, self.vote()).await.ok(201)["id"])
    }

    async fn hide_voice(&self, from: &Client) {
        let path = format!("/channels/{}/overrides/members/{}", self.voice, from.id);
        self.ann.put(&path, json!({ "deny": ["view_channel"] })).await.ok(204);
    }

    async fn events(&self, who: &Client) -> Vec<Value> {
        let found = who.get(&format!("/servers/{}/events", self.id)).await.ok(200);
        found.as_array().unwrap().clone()
    }

    /// As if this many hours had passed for every vote.
    async fn let_pass(&self, hours: i32) {
        for query in [
            "UPDATE game_vote_options SET starts_at = starts_at - make_interval(hours => $1)",
            "UPDATE game_votes SET ends_at = ends_at - make_interval(hours => $1),
                 decide_by = decide_by - make_interval(hours => $1)",
        ] {
            sqlx::query(query).bind(hours).execute(&self.server.db).await.unwrap();
        }
    }
}

fn in_hours(hours: i64) -> String {
    let at = OffsetDateTime::now_utc() + time::Duration::hours(hours);
    at.replace_nanosecond(0).unwrap().format(&Rfc3339).unwrap()
}

async fn choose(who: &Client, message: &str, games: Value, times: Value) -> Reply {
    let body = json!({ "games": games, "times": times });
    who.put(&format!("/messages/{message}/game-vote"), body).await
}

async fn end(who: &Client, message: &str) -> Reply {
    who.post(&format!("/messages/{message}/game-vote/end"), Value::Null).await
}

async fn decide(who: &Client, message: &str, choice: Value) -> Reply {
    who.post(&format!("/messages/{message}/game-vote/decide"), choice).await
}

async fn card(who: &Client, message: &str) -> Value {
    who.get(&format!("/messages/{message}")).await.ok(200)["game_vote"].clone()
}

fn each(card: &Value, list: &str, field: &str) -> Value {
    card[list].as_array().unwrap().iter().map(|option| option[field].clone()).collect()
}

/// Waits until the server has brought the card into this state by itself.
async fn wait_for_state(who: &Client, message: &str, state: &str) -> Value {
    for _ in 0..100 {
        let card = card(who, message).await;
        if card["state"] == state {
            return card;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    panic!("it never was {state}: {}", card(who, message).await);
}

async fn connect(who: &Client) -> Live {
    let mut live = who.live(json!({})).await;
    live.next_of("ready").await;
    live
}

async fn skip_to(live: &mut Live, kind: &str) -> Value {
    loop {
        let message = live.next().await;
        if message["type"] == kind || message["kind"] == kind {
            return message;
        }
    }
}

async fn next_notice(live: &mut Live) -> Value {
    skip_to(live, "game_vote_notice").await
}

/// Longer than the server takes to look for what is due.
async fn hears_of_no_notice(live: &mut Live) {
    let notice = tokio::time::timeout(Duration::from_secs(7), next_notice(live)).await;
    assert!(notice.is_err(), "{notice:?}");
}

#[sqlx::test]
async fn people_choose_all_that_suit_them(db: PgPool) {
    let s = Scene::start(db).await;
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_game_votes"], true);
    assert_eq!(s.ann.say(&s.text, "hello").await["game_vote"], Value::Null);

    let vote = s.vote();
    let message = text(&s.send(&s.ann, vote.clone()).await.ok(201)["id"]);
    let shown = card(&s.bob, &message).await;
    assert_eq!(each(&shown, "games", "name"), vote["games"]);
    assert_eq!(each(&shown, "times", "starts_at"), vote["times"]);
    assert_eq!(
        (&shown["state"], &shown["ends_at"], &shown["voters"], &shown["channel_id"]),
        (&json!("open"), &vote["ends_at"], &json!(0), &json!(s.voice))
    );

    let mut live = connect(&s.cat).await;
    let shown = choose(&s.bob, &message, json!([0, 1]), json!([1])).await.ok(200);
    assert_eq!(shown["edited_at"], Value::Null);
    let shown = &shown["game_vote"];
    assert_eq!(each(shown, "games", "votes"), json!([1, 1]));
    assert_eq!(each(shown, "times", "votes"), json!([0, 1]));
    assert_eq!(each(shown, "times", "mine"), json!([false, true]));
    assert_eq!(shown["times"][1]["people"], json!([{ "user_id": s.bob.id, "name": "bob" }]));
    let heard = live.next_of("message_updated").await["message"]["game_vote"].clone();
    assert_eq!(each(&heard, "times", "votes"), json!([0, 1]));
    assert_eq!(each(&heard, "times", "mine"), json!([false, false]));

    // Another choice replaces all of it, and nothing takes it back.
    choose(&s.cat, &message, json!([0]), json!([])).await.ok(200);
    let shown = choose(&s.bob, &message, json!([0]), json!([0])).await.ok(200);
    let shown = &shown["game_vote"];
    assert_eq!(each(shown, "games", "votes"), json!([2, 0]));
    assert_eq!((each(shown, "times", "votes"), &shown["voters"]), (json!([1, 0]), &json!(2)));
    let everyone = s.cat.get(&format!("/messages/{message}/game-vote")).await.ok(200);
    assert_eq!(each(&everyone, "games", "mine"), json!([true, false]));
    assert_eq!(everyone["games"][0]["people"].as_array().unwrap().len(), 2);
    choose(&s.bob, &message, json!([]), json!([])).await.ok(200);
    assert_eq!(card(&s.bob, &message).await["voters"], 1);

    for (games, times) in [([2], [0]), ([0], [2]), ([-1], [0])] {
        choose(&s.bob, &message, json!(games), json!(times)).await.ok(400);
    }
    let plain = text(&s.ann.say(&s.text, "hello").await["id"]);
    choose(&s.bob, &plain, json!([0]), json!([0])).await.ok(404);
    end(&s.ann, &plain).await.ok(404);
    s.bob.get(&format!("/messages/{plain}/game-vote")).await.ok(404);
}

#[sqlx::test]
async fn the_winners_become_an_event(db: PgPool) {
    let s = Scene::start(db).await;
    let vote = s.vote();
    let message = text(&s.send(&s.ann, vote.clone()).await.ok(201)["id"]);
    choose(&s.bob, &message, json!([0, 1]), json!([1])).await.ok(200);
    choose(&s.cat, &message, json!([1]), json!([0, 1])).await.ok(200);
    let (mut ann, mut bob) = (connect(&s.ann).await, connect(&s.bob).await);
    s.let_pass(1).await;
    let shown = wait_for_state(&s.bob, &message, "won").await;
    assert_eq!((&shown["game"], &shown["time"]), (&json!(1), &json!(1)));

    let events = s.events(&s.bob).await;
    let event = &events[0];
    assert_eq!((events.len(), &event["id"]), (1, &shown["event_id"]));
    assert_eq!(
        (&event["title"], &event["starts_at"], &event["channel_id"], &event["made_by"]),
        (&json!("Rust"), &shown["times"][1]["starts_at"], &json!(s.voice), &json!(s.ann.id))
    );
    // A vote is not a promise.
    assert_eq!(event["people"], json!([]));

    let notice = next_notice(&mut bob).await;
    assert_eq!(
        (&notice["kind"], &notice["game"], &notice["starts_at"], &notice["event_id"]),
        (&json!("won"), &json!("Rust"), &event["starts_at"], &event["id"])
    );
    assert_eq!(
        (&notice["message_id"], &notice["channel_id"], &notice["voice_channel_id"]),
        (&json!(message), &json!(s.text), &json!(s.voice))
    );
    // It waits for the first device, and only that one is told.
    let first = next_notice(&mut connect(&s.cat).await).await;
    assert_eq!(first["kind"], "won");
    let mut second = connect(&s.cat).await;
    // She did not vote.
    tokio::join!(hears_of_no_notice(&mut ann), hears_of_no_notice(&mut second));

    choose(&s.cat, &message, json!([0]), json!([0])).await.ok(409);
    decide(&s.ann, &message, json!({ "game": 0 })).await.ok(409);
    // Sent again because no answer came.
    end(&s.ann, &message).await.ok(200);
    assert_eq!(s.events(&s.ann).await.len(), 1);
}

#[sqlx::test]
async fn nobody_votes_after_the_end_also_after_a_restart(db: PgPool) {
    let mut s = Scene::start(db.clone()).await;
    let message = s.ask().await;
    choose(&s.bob, &message, json!([0]), json!([1])).await.ok(200);
    s.server.stop().await;
    s.let_pass(1).await;
    let server = TestServer::start(db).await;
    let (bob, cat) = (s.bob.on(&server), s.cat.on(&server));
    choose(&cat, &message, json!([1]), json!([0])).await.ok(409);
    choose(&bob, &message, json!([]), json!([])).await.ok(409);
    let shown = wait_for_state(&bob, &message, "won").await;
    assert_eq!((&shown["game"], &shown["time"]), (&json!(0), &json!(1)));
    let events = bob.get(&format!("/servers/{}/events", s.id)).await.ok(200);
    assert_eq!(events.as_array().unwrap().len(), 1);
}

#[sqlx::test]
async fn whoever_made_it_can_end_it_early(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask().await;
    choose(&s.ann, &message, json!([0]), json!([0])).await.ok(200);
    choose(&s.bob, &message, json!([0]), json!([0])).await.ok(200);
    end(&s.bob, &message).await.ok(403);
    let (mut ann, mut bob) = (connect(&s.ann).await, connect(&s.bob).await);
    let shown = end(&s.ann, &message).await.ok(200)["game_vote"].clone();
    assert_eq!((&shown["state"], &shown["game"]), (&json!("won"), &json!(0)));
    let ended = OffsetDateTime::parse(shown["ends_at"].as_str().unwrap(), &Rfc3339).unwrap();
    assert!(ended <= OffsetDateTime::now_utc());
    choose(&s.bob, &message, json!([1]), json!([0])).await.ok(409);
    assert_eq!(next_notice(&mut bob).await["kind"], "won");
    // She sees it already.
    hears_of_no_notice(&mut ann).await;
}

#[sqlx::test]
async fn whoever_made_it_decides_a_tie(db: PgPool) {
    let s = Scene::start(db).await;
    let mut vote = s.vote();
    vote["games"] = json!(["Valheim", "Rust", "Factorio"]);
    let message = text(&s.send(&s.ann, vote).await.ok(201)["id"]);
    choose(&s.bob, &message, json!([0]), json!([0, 1])).await.ok(200);
    choose(&s.cat, &message, json!([2]), json!([0, 1])).await.ok(200);
    decide(&s.ann, &message, json!({ "game": 0, "time": 0 })).await.ok(409);
    let (mut ann, mut bob) = (connect(&s.ann).await, connect(&s.bob).await);
    s.let_pass(1).await;
    let shown = wait_for_state(&s.bob, &message, "tie").await;
    assert_eq!((&shown["game"], &shown["time"]), (&Value::Null, &Value::Null));
    assert_eq!(
        shown["tie"],
        json!({ "games": [0, 2], "times": [0, 1], "until": shown["times"][0]["starts_at"] })
    );
    assert!(s.events(&s.ann).await.is_empty());
    let notice = next_notice(&mut ann).await;
    assert_eq!(
        (&notice["kind"], &notice["message_id"], &notice["event_id"]),
        (&json!("tie"), &json!(message), &Value::Null)
    );

    decide(&s.bob, &message, json!({ "game": 0, "time": 1 })).await.ok(403);
    for wrong in [
        json!({ "game": 1, "time": 1 }),
        json!({ "game": 9, "time": 1 }),
        json!({ "game": 0 }),
        json!({ "time": 1 }),
    ] {
        decide(&s.ann, &message, wrong).await.ok(400);
    }
    let choice = json!({ "game": 2, "time": 1 });
    let shown = decide(&s.ann, &message, choice.clone()).await.ok(200)["game_vote"].clone();
    assert_eq!(
        (&shown["state"], &shown["game"], &shown["time"], &shown["tie"]),
        (&json!("won"), &json!(2), &json!(1), &Value::Null)
    );
    assert_eq!(s.events(&s.bob).await[0]["title"], "Factorio");
    let notice = next_notice(&mut bob).await;
    assert_eq!((&notice["kind"], &notice["game"]), (&json!("won"), &json!("Factorio")));
    hears_of_no_notice(&mut ann).await;
    // Sent again because no answer came. Another choice is too late.
    decide(&s.ann, &message, choice).await.ok(200);
    decide(&s.ann, &message, json!({ "game": 0, "time": 1 })).await.ok(409);
    assert_eq!(s.events(&s.ann).await.len(), 1);
}

#[sqlx::test]
async fn only_what_is_tied_has_to_be_decided(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask().await;
    choose(&s.bob, &message, json!([0, 1]), json!([1])).await.ok(200);
    let shown = end(&s.ann, &message).await.ok(200)["game_vote"].clone();
    let until = &shown["times"][1]["starts_at"];
    assert_eq!(shown["tie"], json!({ "games": [0, 1], "times": [1], "until": until }));
    decide(&s.ann, &message, json!({ "game": 1, "time": 0 })).await.ok(400);
    let shown = decide(&s.ann, &message, json!({ "game": 1 })).await.ok(200);
    assert_eq!(shown["game_vote"]["time"], 1);
}

#[sqlx::test]
async fn a_tie_that_nobody_decides_ends_without_an_event(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask().await;
    choose(&s.bob, &message, json!([0]), json!([0, 1])).await.ok(200);
    end(&s.ann, &message).await.ok(200);
    let mut live = connect(&s.bob).await;
    // The first of the two times has come. The other one is a day away.
    s.let_pass(24).await;
    let shown = card(&s.bob, &message).await;
    assert_eq!((&shown["state"], &shown["reason"]), (&json!("no_event"), &json!("too_late")));
    decide(&s.ann, &message, json!({ "time": 1 })).await.ok(409);
    let heard = live.next_of("message_updated").await["message"]["game_vote"].clone();
    assert_eq!((&heard["state"], &heard["tie"]), (&json!("no_event"), &Value::Null));
    assert!(s.events(&s.ann).await.is_empty());
}

#[sqlx::test]
async fn a_vote_that_ended_while_the_server_was_off_plans_nothing_in_the_past(db: PgPool) {
    let mut s = Scene::start(db.clone()).await;
    let message = s.ask().await;
    choose(&s.bob, &message, json!([0]), json!([0])).await.ok(200);
    s.server.stop().await;
    s.let_pass(25).await;
    let server = TestServer::start(db).await;
    let bob = s.bob.on(&server);
    let shown = wait_for_state(&bob, &message, "no_event").await;
    assert_eq!(shown["reason"], "too_late");
}

#[sqlx::test]
async fn without_votes_for_a_game_or_a_time_there_is_no_event(db: PgPool) {
    let s = Scene::start(db).await;
    let (first, second, third) = (s.ask().await, s.ask().await, s.ask().await);
    choose(&s.bob, &first, json!([0]), json!([])).await.ok(200);
    choose(&s.bob, &second, json!([]), json!([0])).await.ok(200);
    for message in [first, second, third] {
        let shown = end(&s.ann, &message).await.ok(200)["game_vote"].clone();
        assert_eq!((&shown["state"], &shown["reason"]), (&json!("no_event"), &json!("no_votes")));
    }
    assert!(s.events(&s.ann).await.is_empty());
}

#[sqlx::test]
async fn the_only_game_needs_no_votes(db: PgPool) {
    let s = Scene::start(db).await;
    let mut vote = s.vote();
    vote["games"] = json!(["Valheim"]);
    let message = text(&s.send(&s.ann, vote).await.ok(201)["id"]);
    // There is nothing to choose.
    choose(&s.bob, &message, json!([0]), json!([1])).await.ok(400);
    choose(&s.bob, &message, json!([]), json!([1])).await.ok(200);
    let shown = end(&s.ann, &message).await.ok(200)["game_vote"].clone();
    assert_eq!((&shown["state"], &shown["game"]), (&json!("won"), &json!(0)));
    assert_eq!(s.events(&s.ann).await[0]["title"], "Valheim");
}

#[sqlx::test]
async fn a_hidden_voice_channel_stays_hidden(db: PgPool) {
    let s = Scene::start(db).await;
    s.hide_voice(&s.bob).await;
    let (mut bob, mut cat) = (connect(&s.bob).await, connect(&s.cat).await);
    let message = s.ask().await;
    choose(&s.bob, &message, json!([0]), json!([0])).await.ok(200);
    choose(&s.cat, &message, json!([0]), json!([0])).await.ok(200);
    end(&s.ann, &message).await.ok(200);
    assert_eq!(next_notice(&mut cat).await["kind"], "won");
    let event = text(&card(&s.cat, &message).await["event_id"]);

    // He reads what won, and nothing else. No notice either.
    let whole = s.bob.get(&format!("/messages/{message}")).await.ok(200);
    let everyone = s.bob.get(&format!("/messages/{message}/game-vote")).await.ok(200);
    for shown in [&whole["game_vote"], &everyone] {
        assert_eq!(
            (&shown["state"], &shown["game"], &shown["time"]),
            (&json!("won"), &json!(0), &json!(0))
        );
        assert_eq!((&shown["channel_id"], &shown["event_id"]), (&Value::Null, &Value::Null));
    }
    let mut heard = whole.to_string();
    let listen = async {
        loop {
            heard += &bob.next().await.to_string();
        }
    };
    let _ = tokio::time::timeout(Duration::from_secs(7), listen).await;
    assert!(heard.contains("Valheim") && !heard.contains("game_vote_notice"), "{heard}");
    assert!(!heard.contains(&s.voice) && !heard.contains(&event), "{heard}");
    assert_eq!(s.bob.quiet().await.next().await["game_votes"], Value::Null);

    // Nobody starts one in a channel that they can't see, and it does not say so.
    let mut vote = s.vote();
    s.ann.give_role(&s.id, &s.bob, json!(["make_events"])).await;
    s.send(&s.bob, vote.clone()).await.ok(404);
    vote["channel_id"] = json!(Uuid::new_v4());
    s.send(&s.bob, vote).await.ok(404);
}

#[sqlx::test]
async fn an_event_that_moves_to_a_hidden_channel_is_hidden_on_the_card(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask().await;
    choose(&s.bob, &message, json!([0]), json!([0])).await.ok(200);
    let shown = end(&s.ann, &message).await.ok(200)["game_vote"].clone();
    let other = json!({ "name": "other", "kind": "voice" });
    let other = s.ann.post(&format!("/servers/{}/channels", s.id), other).await.ok(201);
    let plan = json!({
        "title": "Valheim", "starts_at": shown["times"][0]["starts_at"], "channel_id": other["id"],
    });
    let event = text(&shown["event_id"]);
    let mut live = connect(&s.cat).await;
    s.ann.put(&format!("/events/{event}"), plan).await.ok(200);
    let heard = skip_to(&mut live, "message_updated").await;
    assert_eq!(heard["message"]["game_vote"]["channel_id"], other["id"]);
    assert_eq!(card(&s.bob, &message).await["channel_id"], other["id"]);
    let path = format!("/channels/{}/overrides/members/{}", text(&other["id"]), s.bob.id);
    s.ann.put(&path, json!({ "deny": ["view_channel"] })).await.ok(204);
    let shown = card(&s.bob, &message).await;
    assert_eq!((&shown["channel_id"], &shown["event_id"]), (&Value::Null, &Value::Null));
    hears_of_no_notice(&mut connect(&s.bob).await).await;
}

#[sqlx::test]
async fn it_takes_the_permission_to_plan_events(db: PgPool) {
    let s = Scene::start(db).await;
    s.send(&s.bob, s.vote()).await.ok(403);
    let role = s.ann.give_role(&s.id, &s.bob, json!(["make_events"])).await;
    let (first, second) = (
        text(&s.send(&s.bob, s.vote()).await.ok(201)["id"]),
        text(&s.send(&s.bob, s.vote()).await.ok(201)["id"]),
    );
    choose(&s.cat, &first, json!([0]), json!([0])).await.ok(200);
    choose(&s.cat, &second, json!([0, 1]), json!([0])).await.ok(200);
    end(&s.bob, &second).await.ok(200);
    // He may not do so any more when it ends.
    s.ann.delete(&format!("/servers/{}/roles/{role}", s.id)).await.ok(204);
    let shown = end(&s.bob, &first).await.ok(200)["game_vote"].clone();
    assert_eq!((&shown["state"], &shown["reason"]), (&json!("no_event"), &json!("cannot_plan")));
    assert_eq!((&shown["game"], &shown["time"]), (&json!(0), &json!(0)));
    // A tie waits for him to get it back.
    decide(&s.bob, &second, json!({ "game": 0 })).await.ok(403);
    assert_eq!(card(&s.cat, &second).await["state"], "tie");
    s.ann.give_role(&s.id, &s.bob, json!(["make_events"])).await;
    decide(&s.bob, &second, json!({ "game": 0 })).await.ok(200);
}

#[sqlx::test]
async fn without_its_voice_channel_there_is_no_event(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask().await;
    choose(&s.bob, &message, json!([0]), json!([0])).await.ok(200);
    s.ann.delete(&format!("/channels/{}", s.voice)).await.ok(204);
    let shown = card(&s.bob, &message).await;
    assert_eq!((&shown["state"], &shown["channel_id"]), (&json!("open"), &Value::Null));
    let shown = end(&s.ann, &message).await.ok(200)["game_vote"].clone();
    assert_eq!((&shown["state"], &shown["reason"]), (&json!("no_event"), &json!("cannot_plan")));
}

#[sqlx::test]
async fn once_whoever_made_it_has_left_nobody_decides(db: PgPool) {
    let s = Scene::start(db).await;
    s.ann.give_role(&s.id, &s.bob, json!(["make_events"])).await;
    let (tied, open) = (
        text(&s.send(&s.bob, s.vote()).await.ok(201)["id"]),
        text(&s.send(&s.bob, s.vote()).await.ok(201)["id"]),
    );
    choose(&s.cat, &tied, json!([0, 1]), json!([0])).await.ok(200);
    choose(&s.cat, &open, json!([0]), json!([0])).await.ok(200);
    end(&s.bob, &tied).await.ok(200);
    let mut live = connect(&s.cat).await;
    s.bob.delete(&format!("/servers/{}/members/{}", s.id, s.bob.id)).await.ok(204);
    let heard = live.next_of("message_updated").await["message"].clone();
    assert_eq!(heard["id"], json!(tied));
    let heard = &heard["game_vote"];
    assert_eq!((&heard["state"], &heard["reason"]), (&json!("no_event"), &json!("cannot_plan")));
    // The others can go on voting, for what it is worth.
    choose(&s.ann, &open, json!([0]), json!([0])).await.ok(200);
    s.let_pass(1).await;
    assert_eq!(wait_for_state(&s.cat, &open, "no_event").await["reason"], "cannot_plan");
}

#[sqlx::test]
async fn once_the_event_is_gone_the_card_names_no_channel(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask().await;
    choose(&s.bob, &message, json!([0]), json!([0])).await.ok(200);
    end(&s.ann, &message).await.ok(200);
    // As the clean-up does a day after it.
    sqlx::query("DELETE FROM planned_events").execute(&s.server.db).await.unwrap();
    let shown = card(&s.bob, &message).await;
    assert_eq!((&shown["state"], &shown["game"]), (&json!("won"), &json!(0)));
    assert_eq!((&shown["channel_id"], &shown["event_id"]), (&Value::Null, &Value::Null));
}

#[sqlx::test]
async fn votes_go_with_an_account_and_apps_hear_of_it(db: PgPool) {
    let s = Scene::start(db).await;
    let (open, alone, tied) = (s.ask().await, s.ask().await, s.ask().await);
    choose(&s.bob, &open, json!([0]), json!([0])).await.ok(200);
    // Only he voted here, and without him the other one has a winner.
    choose(&s.bob, &alone, json!([0, 1]), json!([0])).await.ok(200);
    choose(&s.bob, &tied, json!([0]), json!([1])).await.ok(200);
    choose(&s.cat, &tied, json!([1]), json!([1])).await.ok(200);
    for message in [&alone, &tied] {
        assert_eq!(end(&s.ann, message).await.ok(200)["game_vote"]["state"], "tie");
    }
    let mut live = connect(&s.cat).await;
    s.bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    skip_to(&mut live, "resync").await;
    // An app loads it again at this moment, and only then.
    let shown = card(&s.cat, &open).await;
    assert_eq!((&shown["voters"], each(&shown, "games", "votes")), (&json!(0), json!([0, 0])));
    assert!(!shown.to_string().contains(&s.bob.id), "{shown}");
    let shown = card(&s.cat, &alone).await;
    assert_eq!((&shown["state"], &shown["reason"]), (&json!("no_event"), &json!("no_votes")));
    let shown = card(&s.cat, &tied).await;
    assert_eq!((&shown["state"], &shown["game"]), (&json!("won"), &json!(1)));
}

#[sqlx::test]
async fn a_timeout_only_lets_people_take_their_vote_back(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask().await;
    choose(&s.bob, &message, json!([0]), json!([0])).await.ok(200);
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    choose(&s.bob, &message, json!([1]), json!([0])).await.ok(403);
    choose(&s.bob, &message, json!([]), json!([])).await.ok(200);
    // Someone who has just joined can't vote yet either.
    s.ann.delete(&timeout).await.ok(204);
    s.server.only_reads(&s.bob, true).await;
    let refused = choose(&s.bob, &message, json!([1]), json!([0])).await.ok(403);
    assert_eq!(refused["error"]["code"], "new_here");

    // Whoever can't see the channel finds nothing.
    let path = format!("/channels/{}/overrides/members/{}", s.text, s.cat.id);
    s.ann.put(&path, json!({ "deny": ["view_channel"] })).await.ok(204);
    let eve = s.server.admin("eve").await;
    for who in [&s.cat, &eve] {
        choose(who, &message, json!([0]), json!([0])).await.ok(404);
        end(who, &message).await.ok(404);
        decide(who, &message, json!({})).await.ok(404);
        who.get(&format!("/messages/{message}/game-vote")).await.ok(404);
    }
}

#[sqlx::test]
async fn a_vote_keeps_to_the_rules(db: PgPool) {
    let s = Scene::start(db).await;
    let with = |change: Value| {
        let mut vote = s.vote();
        for (name, value) in change.as_object().unwrap() {
            vote[name] = value.clone();
        }
        vote
    };
    let names = |count: usize| (0..count).map(|n| format!("Game {n}")).collect::<Vec<_>>();
    let times = |count: i64| (2..count + 2).map(in_hours).collect::<Vec<_>>();
    for right in [
        json!({ "games": names(10), "times": times(10) }),
        json!({ "games": ["x".repeat(100)] }),
        json!({ "times": [in_hours(24)] }),
        json!({ "times": times(2), "ends_at": in_hours(1) }),
        json!({ "times": [in_hours(365 * 24)], "ends_at": in_hours(14 * 24 - 1) }),
    ] {
        s.send(&s.ann, with(right)).await.ok(201);
    }
    let text_channel = json!({ "channel_id": s.text });
    for wrong in [
        json!({ "games": [] }),
        json!({ "times": [] }),
        json!({ "games": names(11) }),
        json!({ "times": times(11) }),
        json!({ "games": ["Rust"], "times": [in_hours(24)] }),
        json!({ "games": ["Rust", " Rust "] }),
        json!({ "games": ["Rust", " "] }),
        json!({ "games": ["Rust", "x".repeat(101)] }),
        json!({ "times": [in_hours(24), in_hours(24)] }),
        json!({ "times": [in_hours(24), in_hours(367 * 24)] }),
        json!({ "ends_at": in_hours(25) }),
        json!({ "ends_at": in_hours(-1) }),
        json!({ "times": [in_hours(20 * 24), in_hours(21 * 24)], "ends_at": in_hours(15 * 24) }),
        text_channel,
    ] {
        assert_eq!(s.send(&s.ann, with(wrong.clone())).await.status, 400, "{wrong}");
    }
}

#[sqlx::test]
async fn a_message_with_a_vote_holds_nothing_else(db: PgPool) {
    let s = Scene::start(db).await;
    let thread = s.ann.say(&s.text, "a thread").await["id"].clone();
    for more in [
        json!({ "body": "Vote!" }),
        json!({ "roll": "d6" }),
        json!({ "file_ids": [Uuid::new_v4()] }),
        json!({ "thread_root_id": thread }),
        json!({ "body": "Rust", "players": { "places": 2 } }),
        json!({ "body": "a poll", "poll": { "answers": ["a", "b"], "several": false,
            "minutes": 60 } }),
    ] {
        let mut body = json!({ "body": "", "game_vote": s.vote() });
        for (name, value) in more.as_object().unwrap() {
            body[name] = value.clone();
        }
        assert_eq!(s.ann.post_message(&s.text, body).await.status, 400, "{more}");
    }
}

#[sqlx::test]
async fn one_sent_twice_is_there_once_also_when_it_has_ended(db: PgPool) {
    let s = Scene::start(db).await;
    let mut body = json!({ "nonce": Uuid::new_v4(), "game_vote": s.vote() });
    let first = s.ann.post_message(&s.text, body.clone()).await.ok(201);
    body["game_vote"]["ends_at"] = json!(in_hours(-1));
    let again = s.ann.post_message(&s.text, body).await.ok(200);
    assert_eq!(again["id"], first["id"]);
}

#[sqlx::test]
async fn one_person_has_ten_open_at_most(db: PgPool) {
    let s = Scene::start(db).await;
    let mut last = String::new();
    for _ in 0..10 {
        last = s.ask().await;
    }
    s.send(&s.ann, s.vote()).await.ok(409);
    end(&s.ann, &last).await.ok(200);
    s.ask().await;
}

#[sqlx::test]
async fn an_older_app_gets_it_as_text(db: PgPool) {
    let s = Scene::start(db).await;
    let mut vote = s.vote();
    // A year away, so that the times stay later than now.
    let year = OffsetDateTime::now_utc().year() + 1;
    let day = OffsetDateTime::now_utc().date().replace_year(year).unwrap_or_else(|_| {
        time::Date::from_calendar_date(year, time::Month::February, 28).unwrap()
    }) - time::Duration::days(3);
    let at = |hour: u8| day.with_hms(hour, 5, 0).unwrap().assume_utc();
    vote["games"] = json!(["Valheim", "Rust, <@me>"]);
    vote["times"] = json!([at(9).format(&Rfc3339).unwrap(), at(21).format(&Rfc3339).unwrap()]);
    let message = text(&s.send(&s.ann, vote).await.ok(201)["id"]);
    let body = async || {
        let shown = s.bob.get(&format!("/messages/{message}")).await.ok(200);
        text(&shown["body"])
    };
    let date = format!("{} {}", day.day(), day.month());
    let asked = format!(
        "Game night vote. Games: Valheim, Rust, < @me>. \
         Times: {date} 09:05 UTC, {date} 21:05 UTC."
    );
    assert_eq!(body().await, format!("{asked}\nUpdate Null9 to vote."));

    // The games are searched, and a phone reads a whole sentence.
    let search = async |words: &str| {
        let path = format!("/servers/{}/search", s.id);
        let found = s.bob.post(&path, json!({ "query": words })).await.ok(200);
        found["messages"].as_array().unwrap().len()
    };
    assert_eq!((search("valheim").await, search("update").await), (1, 0));
    let level = json!({ "level": "all" });
    s.cat.put(&format!("/servers/{}/notifications", s.id), level).await.ok(204);
    let notices = s.cat.quiet().await.next().await;
    assert_eq!(notices["notices"][0]["body"], "Game night vote: Valheim, Rust, < @me>");

    choose(&s.bob, &message, json!([0, 1]), json!([1])).await.ok(200);
    end(&s.ann, &message).await.ok(200);
    assert_eq!(body().await, format!("{asked}\nThe vote has ended."));
    decide(&s.ann, &message, json!({ "game": 0 })).await.ok(200);
    let won = format!("{asked}\nThe vote has ended: Valheim, {date} 21:05 UTC.");
    assert_eq!(body().await, won);
}

#[sqlx::test]
async fn it_cannot_be_edited_and_goes_with_its_message(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask().await;
    let path = format!("/messages/{message}");
    s.ann.patch(&path, json!({ "body": "Rust" })).await.ok(409);
    choose(&s.bob, &message, json!([0]), json!([0])).await.ok(200);
    end(&s.ann, &message).await.ok(200);
    s.ann.delete(&path).await.ok(204);
    let gone = s.ann.get(&path).await.ok(200);
    assert_eq!((&gone["game_vote"], &gone["body"]), (&Value::Null, &json!("")));
    choose(&s.cat, &message, json!([0]), json!([0])).await.ok(404);
    let left: i64 = sqlx::query_scalar(
        "SELECT (SELECT count(*) FROM game_votes) + (SELECT count(*) FROM game_vote_options)
             + (SELECT count(*) FROM game_vote_choices) + (SELECT count(*) FROM game_vote_notices)",
    )
    .fetch_one(&s.server.db)
    .await
    .unwrap();
    assert_eq!(left, 0);
    // The event stays.
    assert_eq!(s.events(&s.ann).await.len(), 1);
}

#[sqlx::test]
async fn a_phone_gets_the_result_until_the_person_comes(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask().await;
    choose(&s.bob, &message, json!([0]), json!([0])).await.ok(200);
    let mut phone = s.bob.quiet().await;
    phone.next().await;
    end(&s.ann, &message).await.ok(200);
    let mut shown = phone.next().await;
    while shown["game_votes"].is_null() {
        shown = phone.next().await;
    }
    let notice = &shown["game_votes"][0];
    assert_eq!((&notice["kind"], &notice["message_id"]), (&json!("won"), &json!(message)));

    s.bob.put("/me/do-not-disturb", json!({ "on": true })).await.ok(204);
    assert_eq!(s.bob.quiet().await.next().await["game_votes"], Value::Null);
    s.bob.put("/me/do-not-disturb", json!({ "on": false })).await.ok(204);
    assert!(s.bob.quiet().await.next().await["game_votes"].is_array());

    let event = text(&notice["event_id"]);
    let mut phone = s.bob.quiet().await;
    phone.next().await;
    s.bob.put(&format!("/events/{event}/answer"), json!({ "coming": true })).await.ok(200);
    assert_eq!(phone.next().await["game_votes"], Value::Null);
}

#[sqlx::test]
async fn the_result_is_not_told_once_the_event_is_called_off(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask().await;
    choose(&s.bob, &message, json!([0]), json!([0])).await.ok(200);
    let shown = end(&s.ann, &message).await.ok(200)["game_vote"].clone();
    s.ann.delete(&format!("/events/{}", text(&shown["event_id"]))).await.ok(204);
    hears_of_no_notice(&mut connect(&s.bob).await).await;
}

#[sqlx::test]
async fn a_lockdown_leaves_voting_to_moderators(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask().await;
    choose(&s.bob, &message, json!([0]), json!([0])).await.ok(200);
    let lockdown = json!({ "minutes": 60, "read_only": true });
    s.ann.post(&format!("/servers/{}/lockdown", s.id), lockdown).await.ok(201);
    let refused = choose(&s.cat, &message, json!([0]), json!([])).await.ok(403);
    assert_eq!(refused["error"]["code"], "read_only");
    // Taking it back is no writing.
    choose(&s.bob, &message, json!([]), json!([])).await.ok(200);
    choose(&s.bob, &message, json!([0]), json!([0])).await.ok(403);
    s.ann.give_role(&s.id, &s.cat, json!(["manage_messages"])).await;
    choose(&s.cat, &message, json!([0]), json!([])).await.ok(200);
}

/// Hides the message because of a report, and returns what shows it again.
async fn hide(s: &Scene, message: &str) -> String {
    let report = json!({ "message_id": message, "reason": "spam" });
    let code = s.cat.post(&format!("/servers/{}/reports", s.id), report).await.ok(201);
    let hidden = format!("/servers/{}/reports/{}/hidden", s.id, text(&code["code"]));
    s.ann.put(&hidden, json!({})).await.ok(204);
    hidden
}

#[sqlx::test]
async fn one_that_was_hidden_comes_back_without_votes(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask_as_bob().await;
    let before = card(&s.ann, &message).await;
    choose(&s.cat, &message, json!([0]), json!([0])).await.ok(200);
    let hidden = hide(&s, &message).await;
    assert_eq!(card(&s.ann, &message).await, Value::Null);
    choose(&s.cat, &message, json!([0]), json!([])).await.ok(404);
    s.ann.delete(&hidden).await.ok(204);
    assert_eq!(card(&s.ann, &message).await, before);

    // The games and times are at the same places, and people can vote again.
    choose(&s.cat, &message, json!([1]), json!([0])).await.ok(200);
    let won = end(&s.bob, &message).await.ok(200)["game_vote"].clone();
    assert_eq!((&won["state"], &won["game"]), (&json!("won"), &json!(1)));
    s.ann.put(&hidden, json!({})).await.ok(204);
    s.ann.delete(&hidden).await.ok(204);
    let shown = card(&s.ann, &message).await;
    for field in ["state", "game", "time", "event_id", "channel_id"] {
        assert_eq!(shown[field], won[field], "{field}");
    }

    // The voice channel went meanwhile, and the event with it.
    s.ann.put(&hidden, json!({})).await.ok(204);
    s.ann.delete(&format!("/channels/{}", s.voice)).await.ok(204);
    s.ann.delete(&hidden).await.ok(204);
    let shown = card(&s.ann, &message).await;
    assert_eq!((&shown["state"], &shown["event_id"]), (&json!("won"), &Value::Null));
}

#[sqlx::test]
async fn a_tie_that_was_hidden_has_nothing_left_to_decide(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask_as_bob().await;
    choose(&s.cat, &message, json!([0, 1]), json!([0])).await.ok(200);
    let tied = end(&s.bob, &message).await.ok(200);
    assert_eq!(tied["game_vote"]["state"], "tie");
    let hidden = hide(&s, &message).await;
    s.ann.delete(&hidden).await.ok(204);
    let shown = card(&s.ann, &message).await;
    assert_eq!(
        (&shown["state"], &shown["reason"], &shown["tie"]),
        (&json!("no_event"), &json!("no_votes"), &Value::Null)
    );
}
