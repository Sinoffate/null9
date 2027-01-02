//! Messages that give away game keys. The server draws who wins, and never has a key.

use std::collections::BTreeSet;

use null9_server::events::clean_up_once;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, Live, Reply, TestServer, text};

pub fn offer(keys: i16) -> Value {
    json!({ "body": "Lethal Company", "giveaway": { "keys": keys, "minutes": 60 } })
}

pub async fn give(who: &Client, channel: &str, keys: i16) -> String {
    text(&who.post_message(channel, offer(keys)).await.ok(201)["id"])
}

pub async fn enter(who: &Client, message: &str, entered: bool) -> Reply {
    who.put(&format!("/messages/{message}/giveaway/entry"), json!({ "entered": entered })).await
}

pub async fn act(who: &Client, message: &str, what: &str, body: Value) -> Reply {
    who.post(&format!("/messages/{message}/giveaway/{what}"), body).await
}

async fn shown(who: &Client, message: &str) -> Value {
    who.get(&format!("/messages/{message}")).await.ok(200)["giveaway"].clone()
}

fn winners(giveaway: &Value) -> BTreeSet<String> {
    let all = giveaway["winners"].as_array().unwrap();
    all.iter().map(|one| text(&one["user_id"])).collect()
}

async fn told(live: &mut Live, kind: &str) -> Value {
    loop {
        let next = live.next().await;
        if next["kind"] == kind || next["type"] == kind {
            return next;
        }
    }
}

/// Lets its time run out, and waits for the server to draw.
async fn run_out(db: &PgPool, who: &Client, message: &str) -> Value {
    sqlx::query("UPDATE giveaways SET ends_at = now() - interval '1 second'")
        .execute(db)
        .await
        .unwrap();
    for _ in 0..100 {
        let now = shown(who, message).await;
        if now["state"] != "open" {
            return now;
        }
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    }
    panic!("nothing was drawn");
}

struct Scene {
    server: TestServer,
    db: PgPool,
    ann: Client,
    bob: Client,
    cat: Client,
    id: String,
    channel: String,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db.clone()).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        Self { server, db, ann, bob, cat, id, channel }
    }

    async fn override_for(&self, who: &Client, rule: Value) {
        let path = format!("/channels/{}/overrides/members/{}", self.channel, who.id);
        self.ann.put(&path, rule).await.ok(204);
    }

    /// As the app of whoever gives something away asks for it.
    async fn own(&self, who: &Client) -> Value {
        who.get(&format!("/servers/{}/giveaways", self.id)).await.ok(200)
    }
}

#[sqlx::test]
async fn people_enter_and_the_server_draws_at_the_end(db: PgPool) {
    let s = Scene::start(db).await;
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_giveaways"], true);
    assert_eq!(s.ann.say(&s.channel, "hello").await.get("giveaway"), None);

    let message = give(&s.ann, &s.channel, 1).await;
    let new = shown(&s.bob, &message).await;
    assert_eq!((&new["game"], &new["keys"]), (&json!("Lethal Company"), &json!(1)));
    assert_eq!((&new["state"], &new["by_hand"]), (&json!("open"), &json!(false)));
    assert_eq!(
        (&new["entered"], &new["mine"], &new["left"]),
        (&json!(0), &json!(false), &json!(1))
    );
    assert_eq!((&new["winners"], &new["won"]), (&json!([]), &Value::Null));
    let body = s.bob.get(&format!("/messages/{message}")).await.ok(200)["body"].clone();
    let body = text(&body);
    assert!(body.starts_with("I give away a key for Lethal Company, until "), "{body}");
    assert!(body.ends_with(" UTC. Update Null9 to join in."), "{body}");

    // A second press takes someone out, and the same press twice counts once.
    for _ in 0..2 {
        let now = enter(&s.bob, &message, true).await.ok(200)["giveaway"].clone();
        assert_eq!((&now["entered"], &now["mine"]), (&json!(1), &json!(true)));
    }
    let now = enter(&s.bob, &message, false).await.ok(200);
    assert_eq!(now["giveaway"]["entered"], 0);
    enter(&s.bob, &message, true).await.ok(200);

    let now = run_out(&s.db, &s.cat, &message).await;
    assert_eq!((&now["state"], &now["left"]), (&json!("drawn"), &json!(0)));
    assert_eq!(now["winners"], json!([{ "user_id": s.bob.id, "name": "bob" }]));
    assert_eq!(now["won"], Value::Null, "only bob is told that");
    assert_eq!(shown(&s.bob, &message).await["won"], json!({ "got": false }));
    enter(&s.cat, &message, true).await.ok(409);
    enter(&s.bob, &message, false).await.ok(409);
}

/// Nobody learns who entered, not even whoever gives it away.
#[sqlx::test]
async fn who_entered_stays_secret(db: PgPool) {
    let s = Scene::start(db).await;
    let message = give(&s.ann, &s.channel, 1).await;
    let mut live = s.ann.live(json!({})).await;
    live.next_of("ready").await;
    enter(&s.bob, &message, true).await.ok(200);
    let news = told(&mut live, "message_updated").await;
    assert_eq!(news["message"]["giveaway"]["entered"], 1);
    assert_eq!(news["message"]["giveaway"]["mine"], false);
    for seen in [news, shown(&s.ann, &message).await, s.own(&s.ann).await] {
        assert!(!seen.to_string().contains(&s.bob.id), "{seen}");
    }
    let log = s.ann.get(&format!("/servers/{}/log", s.id)).await.ok(200);
    assert!(!log.to_string().contains("Lethal"), "{log}");
}

#[sqlx::test]
async fn a_giveaway_keeps_to_its_rules(db: PgPool) {
    let s = Scene::start(db).await;
    for (keys, minutes) in [(0, 60), (6, 60), (1, 4), (1, 14 * 24 * 60 + 1)] {
        let body = json!({ "body": "Game", "giveaway": { "keys": keys, "minutes": minutes } });
        s.ann.post_message(&s.channel, body).await.ok(400);
    }
    for body in ["", " ", &"x".repeat(101), "two\nlines"] {
        let mut new = offer(1);
        new["body"] = json!(body);
        s.ann.post_message(&s.channel, new).await.ok(400);
    }
    let mut both = offer(1);
    both["poll"] = json!({ "answers": ["a", "b"], "several": false, "minutes": 60 });
    s.ann.post_message(&s.channel, both).await.ok(400);

    let message = give(&s.ann, &s.channel, 1).await;
    enter(&s.ann, &message, true).await.ok(403);
    let edit = json!({ "body": "Another game" });
    s.ann.patch(&format!("/messages/{message}"), edit).await.ok(409);
    for what in ["draw", "end"] {
        act(&s.bob, &message, what, Value::Null).await.ok(403);
    }
    act(&s.bob, &message, "again", json!({ "minutes": 60 })).await.ok(403);
    act(&s.bob, &message, "draw-instead", json!({ "user_id": s.cat.id })).await.ok(403);
    // Not before the draw.
    act(&s.ann, &message, "again", json!({ "minutes": 60 })).await.ok(409);
    act(&s.ann, &message, "draw-instead", json!({ "user_id": s.cat.id })).await.ok(409);
    let plain = text(&s.ann.say(&s.channel, "hello").await["id"]);
    enter(&s.bob, &plain, true).await.ok(404);

    // Reading is not enough, and a timeout stops it too. Out is always possible.
    enter(&s.cat, &message, true).await.ok(200);
    s.override_for(&s.cat, json!({ "deny": ["send_messages"] })).await;
    enter(&s.cat, &message, true).await.ok(403);
    enter(&s.cat, &message, false).await.ok(200);
    enter(&s.bob, &message, true).await.ok(200);
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    enter(&s.bob, &message, true).await.ok(403);
    enter(&s.bob, &message, false).await.ok(200);
    // Whoever can't see the channel finds nothing.
    s.override_for(&s.cat, json!({ "deny": ["view_channel"] })).await;
    enter(&s.cat, &message, true).await.ok(404);
}

#[sqlx::test]
async fn only_someone_who_is_here_and_sees_the_channel_can_win(db: PgPool) {
    let s = Scene::start(db).await;
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    let message = give(&s.ann, &s.channel, 5).await;
    for who in [&s.bob, &s.cat, &dan] {
        enter(who, &message, true).await.ok(200);
    }
    s.ann.delete(&format!("/servers/{}/members/{}", s.id, s.bob.id)).await.ok(204);
    s.override_for(&s.cat, json!({ "deny": ["view_channel"] })).await;
    let now = act(&s.ann, &message, "draw", Value::Null).await.ok(200)["giveaway"].clone();
    assert_eq!(winners(&now), [dan.id.clone()].into());
    assert_eq!((&now["state"], &now["left"]), (&json!("drawn"), &json!(4)));
    act(&s.ann, &message, "draw", Value::Null).await.ok(409);
}

#[sqlx::test]
async fn several_keys_go_to_as_many_people(db: PgPool) {
    let s = Scene::start(db).await;
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    let message = give(&s.ann, &s.channel, 2).await;
    for who in [&s.bob, &s.cat, &dan] {
        enter(who, &message, true).await.ok(200);
    }
    let now = run_out(&s.db, &s.ann, &message).await;
    let first = winners(&now);
    assert_eq!((first.len(), &now["left"]), (2, &json!(0)));

    // One key was used up: the third one is drawn, and then nobody is left.
    let gone = first.first().unwrap().clone();
    let instead = json!({ "user_id": gone });
    for _ in 0..2 {
        let now = act(&s.ann, &message, "draw-instead", instead.clone()).await.ok(200);
        let now = winners(&now["giveaway"]);
        assert_eq!((now.len(), now.contains(&gone)), (2, false));
    }
    let next = first.last().unwrap();
    let now = act(&s.ann, &message, "draw-instead", json!({ "user_id": next })).await.ok(200);
    let now = now["giveaway"].clone();
    assert_eq!((winners(&now).len(), &now["left"]), (1, &json!(1)));
}

#[sqlx::test]
async fn what_nobody_won_can_be_given_away_once_more(db: PgPool) {
    let s = Scene::start(db).await;
    let message = give(&s.ann, &s.channel, 2).await;
    let now = run_out(&s.db, &s.ann, &message).await;
    assert_eq!((&now["state"], &now["left"]), (&json!("drawn"), &json!(2)));

    act(&s.ann, &message, "again", json!({ "minutes": 1 })).await.ok(400);
    let now = act(&s.ann, &message, "again", json!({ "minutes": 60 })).await.ok(200);
    assert_eq!(now["giveaway"]["state"], "open");
    enter(&s.bob, &message, true).await.ok(200);
    let now = run_out(&s.db, &s.ann, &message).await;
    assert_eq!((winners(&now), &now["left"]), ([s.bob.id.clone()].into(), &json!(1)));

    // The other key. Bob has one, so he doesn't win again and can't enter.
    act(&s.ann, &message, "again", json!({ "minutes": 60 })).await.ok(200);
    enter(&s.bob, &message, true).await.ok(409);
    enter(&s.cat, &message, true).await.ok(200);
    let now = act(&s.ann, &message, "draw", Value::Null).await.ok(200)["giveaway"].clone();
    assert_eq!(winners(&now), [s.bob.id.clone(), s.cat.id.clone()].into());
    act(&s.ann, &message, "again", json!({ "minutes": 60 })).await.ok(409);
}

#[sqlx::test]
async fn whoever_gives_it_away_can_end_it(db: PgPool) {
    let s = Scene::start(db).await;
    let off = give(&s.ann, &s.channel, 1).await;
    enter(&s.bob, &off, true).await.ok(200);
    for _ in 0..2 {
        let now = act(&s.ann, &off, "end", Value::Null).await.ok(200);
        assert_eq!(now["giveaway"]["state"], "called_off");
    }
    act(&s.ann, &off, "draw", Value::Null).await.ok(409);
    act(&s.ann, &off, "again", json!({ "minutes": 60 })).await.ok(409);
    enter(&s.cat, &off, true).await.ok(409);

    let nobody = give(&s.ann, &s.channel, 1).await;
    act(&s.ann, &nobody, "draw", Value::Null).await.ok(200);
    let now = act(&s.ann, &nobody, "end", Value::Null).await.ok(200);
    assert_eq!(now["giveaway"]["state"], "ended");
}

/// The app of whoever gives it away learns what it has to do, in whatever channel it is. The
/// winner is told without the game.
#[sqlx::test]
async fn the_apps_of_both_are_told(db: PgPool) {
    let s = Scene::start(db).await;
    let sent = s.ann.post_message(&s.channel, offer(1)).await.ok(201);
    let message = text(&sent["id"]);
    let own = s.own(&s.ann).await;
    assert_eq!((&own[0]["message_id"], &own[0]["nonce"]), (&json!(message), &sent["nonce"]));
    assert_eq!(own[0]["giveaway"]["state"], "open");
    assert_eq!(s.own(&s.bob).await, json!([]));
    enter(&s.bob, &message, true).await.ok(200);

    let (mut giver, mut winner) = (s.ann.live(json!({})).await, s.bob.live(json!({})).await);
    for live in [&mut giver, &mut winner] {
        live.next_of("ready").await;
    }
    let mut phone = s.bob.quiet().await;
    phone.next().await;
    act(&s.ann, &message, "draw", Value::Null).await.ok(200);
    assert_eq!(told(&mut giver, "giveaways_changed").await["server_id"], json!(s.id));
    let won = told(&mut winner, "giveaway_won").await;
    assert_eq!(won["message_id"], json!(message));
    assert_eq!((&won["server_id"], &won["channel_id"]), (&json!(s.id), &json!(s.channel)));
    assert!(!won.to_string().contains("Lethal"), "{won}");
    let notice = loop {
        let next = phone.next().await;
        if next["won"].is_array() {
            break next["won"].clone();
        }
    };
    assert_eq!(notice.as_array().unwrap().len(), 1);
    assert_eq!(notice[0]["message_id"], json!(message));
    assert!(!notice.to_string().contains("Lethal"), "{notice}");

    // Anyone else says nothing with this.
    let seen = format!("/messages/{message}/giveaway/seen");
    s.cat.put(&seen, json!({ "got": true })).await.ok(204);
    assert_eq!(shown(&s.bob, &message).await["won"], json!({ "got": false }));
    s.bob.put(&seen, json!({ "got": false })).await.ok(204);
    assert_eq!(s.bob.quiet().await.next().await["won"], Value::Null);
    assert_eq!(shown(&s.bob, &message).await["won"], json!({ "got": false }));
    for got in [true, false] {
        s.bob.put(&seen, json!({ "got": got })).await.ok(204);
        assert_eq!(shown(&s.bob, &message).await["won"], json!({ "got": true }));
    }
}

#[sqlx::test]
async fn a_deleted_one_tells_whoever_has_the_keys(db: PgPool) {
    let s = Scene::start(db).await;
    let message = give(&s.ann, &s.channel, 1).await;
    enter(&s.bob, &message, true).await.ok(200);
    let mut live = s.ann.live(json!({})).await;
    live.next_of("ready").await;
    s.ann.delete(&format!("/messages/{message}")).await.ok(204);
    told(&mut live, "giveaways_changed").await;
    assert_eq!(s.own(&s.ann).await, json!([]));
    let left: i64 = sqlx::query_scalar(
        "SELECT (SELECT count(*) FROM giveaways) + (SELECT count(*) FROM giveaway_entries)",
    )
    .fetch_one(&s.db)
    .await
    .unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn nobody_wins_from_someone_who_left(db: PgPool) {
    let s = Scene::start(db).await;
    let message = give(&s.cat, &s.channel, 1).await;
    enter(&s.bob, &message, true).await.ok(200);
    s.ann.delete(&format!("/servers/{}/members/{}", s.id, s.cat.id)).await.ok(204);
    let now = run_out(&s.db, &s.bob, &message).await;
    assert_eq!((&now["state"], &now["winners"]), (&json!("called_off"), &json!([])));
}

#[sqlx::test]
async fn who_entered_is_forgotten_a_week_after_the_end(db: PgPool) {
    let s = Scene::start(db).await;
    let message = give(&s.ann, &s.channel, 1).await;
    for who in [&s.bob, &s.cat] {
        enter(who, &message, true).await.ok(200);
    }
    act(&s.ann, &message, "draw", Value::Null).await.ok(200);
    for (days, left) in [(6, 2), (8, 0)] {
        sqlx::query("UPDATE giveaways SET ends_at = now() - make_interval(days => $1)")
            .bind(days)
            .execute(&s.db)
            .await
            .unwrap();
        clean_up_once(&s.db).await.unwrap();
        let count: i64 = sqlx::query_scalar("SELECT count(*) FROM giveaway_entries")
            .fetch_one(&s.db)
            .await
            .unwrap();
        assert_eq!(count, left);
    }
    assert_eq!(winners(&shown(&s.ann, &message).await).len(), 1, "that stays on the card");
}
