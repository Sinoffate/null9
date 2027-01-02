//! What people get to see of the stats, and what is left when they go. How time is counted
//! has its tests in `src/stats.rs`.

use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;
use time::{Date, OffsetDateTime};
use uuid::Uuid;

use crate::{
    common::{Client, TestServer, text},
    presence::{Media, device},
};

const HOUR: i64 = 3600;

fn stats(server: &str) -> String {
    format!("/servers/{server}/stats")
}

pub async fn join_in(person: &Client, server: &str) {
    person.put(&format!("{}/me", stats(server)), json!({ "terms": 1 })).await.ok(204);
}

async fn leave(person: &Client, server: &str) {
    person.delete(&format!("{}/me", stats(server))).await.ok(204);
}

async fn see(person: &Client, server: &str) -> Value {
    person.get(&stats(server)).await.ok(200)
}

pub fn this_month() -> Date {
    OffsetDateTime::now_utc().date().replace_day(1).unwrap()
}

fn month_before(month: Date) -> Date {
    month.previous_day().unwrap().replace_day(1).unwrap()
}

fn written(month: Date) -> String {
    month.to_string()[..7].to_owned()
}

fn uuid(id: &str) -> Uuid {
    id.parse().unwrap()
}

pub async fn add_own(db: &PgPool, person: &Client, month: Date, seconds: i64) {
    let added = sqlx::query(
        "INSERT INTO stats_own (person_id, month, seconds)
         SELECT id, $2, $3 FROM stats_people WHERE user_id = $1",
    );
    let added = added.bind(uuid(&person.id)).bind(month).bind(seconds).execute(db).await.unwrap();
    assert_eq!(added.rows_affected(), 1);
}

pub async fn add_game(
    db: &PgPool,
    server: &str,
    month: Date,
    name: &str,
    seconds: i64,
    players: &[&Client],
) {
    sqlx::query("INSERT INTO stats_games VALUES ($1, $2, $3, $4, $5)")
        .bind(uuid(server))
        .bind(month)
        .bind(name)
        .bind(seconds)
        .bind(players.len() as i32)
        .execute(db)
        .await
        .unwrap();
    sqlx::query(
        "INSERT INTO stats_players SELECT $1, $2, $3, id FROM stats_people
         WHERE server_id = $1 AND user_id = ANY($4)",
    )
    .bind(uuid(server))
    .bind(month)
    .bind(name)
    .bind(players.iter().map(|person| uuid(&person.id)).collect::<Vec<_>>())
    .execute(db)
    .await
    .unwrap();
}

pub async fn add_call(db: &PgPool, channel: &str, seconds: i64, people: &[&Client]) {
    let id = Uuid::now_v7();
    sqlx::query("INSERT INTO stats_calls VALUES ($1, $2, $3, $4)")
        .bind(id)
        .bind(uuid(channel))
        .bind(this_month())
        .bind(seconds)
        .execute(db)
        .await
        .unwrap();
    sqlx::query(
        "INSERT INTO stats_call_people SELECT $1, p.id FROM stats_people p
         JOIN channels c ON c.server_id = p.server_id AND c.id = $2 WHERE p.user_id = ANY($3)",
    )
    .bind(id)
    .bind(uuid(channel))
    .bind(people.iter().map(|person| uuid(&person.id)).collect::<Vec<_>>())
    .execute(db)
    .await
    .unwrap();
}

pub async fn count(db: &PgPool, table: &str) -> i64 {
    let query = sqlx::AssertSqlSafe(format!("SELECT count(*) FROM {table}"));
    sqlx::query_scalar(query).fetch_one(db).await.unwrap()
}

#[sqlx::test]
async fn only_those_who_joined_in_see_anything(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let stranger = server.admin("eve").await;
    let nothing = json!({ "joined": false });
    assert_eq!(see(&ann, &id).await, nothing);
    assert_eq!(count(&db, "stats_people").await, 0);

    join_in(&bob, &id).await;
    // Again changes nothing.
    join_in(&bob, &id).await;
    // The owner is not told that anyone joined.
    assert_eq!(see(&ann, &id).await, nothing);
    assert_eq!(
        see(&bob, &id).await,
        json!({
            "joined": true, "month": written(this_month()), "months": [written(this_month())],
            "own_minutes": 0, "hours": null, "games": [], "calls": [],
        })
    );
    let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
    assert!(!log.to_string().contains("stats"));

    stranger.get(&stats(&id)).await.ok(404);
    stranger.put(&format!("{}/me", stats(&id)), json!({ "terms": 1 })).await.ok(404);
    server.anyone().get(&stats(&id)).await.ok(401);
}

/// An older app shows older words about what is counted, and a yes to those is no yes to these.
#[sqlx::test]
async fn joining_in_takes_a_yes_to_what_is_counted_now(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let me = format!("{}/me", stats(&id));
    ann.put(&me, json!({})).await.ok(400);
    ann.put(&me, json!({ "terms": 0 })).await.ok(409);
    ann.put(&me, json!({ "terms": 2 })).await.ok(409);
    assert_eq!(see(&ann, &id).await, json!({ "joined": false }));
}

#[sqlx::test]
async fn hours_of_others_show_from_three_people_on_and_rounded(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    for person in [&ann, &bob, &cat] {
        join_in(person, &id).await;
    }
    let month = this_month();
    add_own(&db, &ann, month, 20 * HOUR + 90).await;
    add_own(&db, &bob, month, 21 * HOUR).await;
    add_game(&db, &id, month, "Two of us", 90 * HOUR, &[&ann, &bob]).await;
    let page = see(&ann, &id).await;
    assert_eq!(page["own_minutes"], 20 * 60 + 1);
    // Two people, one of whom could work out the other's.
    assert_eq!((&page["hours"], &page["games"]), (&Value::Null, &json!([])));
    assert!(!page.to_string().contains("Two of us"));

    // Three people, of whom two play that game.
    add_own(&db, &cat, month, 5 * HOUR).await;
    let everyone = [&ann, &bob, &cat];
    for (name, hours) in [("b", 14), ("A", 9), ("c", 15), ("a", 5), ("d", 24), ("e", 40), ("f", 3)]
    {
        add_game(&db, &id, month, name, hours * HOUR, &everyone).await;
    }
    let page = see(&ann, &id).await;
    assert_eq!(page["hours"], 50);
    // The most hours first and then by name, so the order doesn't tell what rounding hides. 0
    // is under 10.
    let game = |name: &str, hours: i64| json!({ "name": name, "hours": hours });
    let games = [game("e", 40), game("c", 20), game("d", 20), game("b", 10), game("A", 0)];
    assert_eq!(page["games"], json!(games));
    assert!(!page.to_string().contains("Two of us"));
}

#[sqlx::test]
async fn months_can_be_looked_at_one_by_one(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    for person in [&ann, &bob, &cat] {
        join_in(person, &id).await;
    }
    let now = this_month();
    let last = month_before(now);
    let before = month_before(last);
    add_own(&db, &ann, before, 60).await;
    for person in [&bob, &cat] {
        add_own(&db, person, last, HOUR).await;
    }
    // Bob and Cat know about last month. To Ann it would tell that two others were in a call.
    assert_eq!(see(&ann, &id).await["months"], json!([written(now), written(before)]));
    assert_eq!(see(&bob, &id).await["months"], json!([written(now), written(last)]));

    let of = async |month: &str| ann.get(&format!("{}?month={month}", stats(&id))).await;
    let page = of(&written(before)).await.ok(200);
    assert_eq!((&page["month"], &page["own_minutes"]), (&json!(written(before)), &json!(1)));
    for bad in ["2026", "2026-13", "2026-1", "2026-01-01", "x"] {
        of(bad).await.ok(400);
    }
}

#[sqlx::test]
async fn a_long_call_shows_only_to_those_who_see_its_channel(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let open = ann.voice_channel(&id).await;
    let made = json!({ "name": "closed", "kind": "voice" });
    let closed = text(&ann.post(&format!("/servers/{id}/channels"), made).await.ok(201)["id"]);
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let rule = format!("/channels/{closed}/overrides/{}", text(&details["roles"][0]["id"]));
    ann.put(&rule, json!({ "deny": ["view_channel"] })).await.ok(204);
    for person in [&ann, &bob] {
        join_in(person, &id).await;
    }
    for number in 0..10 {
        add_call(&db, &open, HOUR + number, &[&ann, &bob]).await;
        add_call(&db, &closed, 2 * HOUR + number, &[&ann, &bob]).await;
    }
    let channels = async |person: &Client| -> Vec<Value> {
        let page = see(person, &id).await;
        page["calls"].as_array().unwrap().iter().map(|call| call["channel_id"].clone()).collect()
    };
    assert_eq!(channels(&ann).await, vec![json!(closed); 10]);
    // All ten, so nothing is missing from the list that could tell about the closed channel.
    assert_eq!(channels(&bob).await, vec![json!(open); 10]);
    let first = see(&bob, &id).await["calls"][0].clone();
    let mut people = [json!(ann.id), json!(bob.id)];
    people.sort_by_key(Value::to_string);
    let month = written(this_month());
    let wanted = json!({ "channel_id": open, "month": month, "minutes": 60, "people": people });
    assert_eq!(first, wanted);

    ann.delete(&format!("/channels/{closed}")).await.ok(204);
    assert_eq!(channels(&ann).await, vec![json!(open); 10]);
}

#[sqlx::test]
async fn leaving_deletes_what_names_the_person_at_once(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let channel = ann.voice_channel(&id).await;
    let everyone = [&ann, &bob, &cat];
    let month = this_month();
    for person in everyone {
        join_in(person, &id).await;
        add_own(&db, person, month, 10 * HOUR).await;
    }
    add_game(&db, &id, month, "Trains", 30 * HOUR, &everyone).await;
    add_call(&db, &channel, 3 * HOUR, &everyone).await;
    add_call(&db, &channel, 2 * HOUR, &[&ann, &bob]).await;

    leave(&bob, &id).await;
    leave(&bob, &id).await;
    assert_eq!(see(&bob, &id).await, json!({ "joined": false }));
    let page = see(&ann, &id).await;
    assert_eq!(page["hours"], Value::Null);
    // The total of a game stays, because nobody can tell whose it was.
    assert_eq!(page["games"], json!([{ "name": "Trains", "hours": 30 }]));
    assert_eq!(page["calls"].as_array().unwrap().len(), 1);
    assert_eq!(page["calls"][0]["people"].as_array().unwrap().len(), 2);
    // Not only out of sight.
    assert_eq!(count(&db, "stats_calls").await, 1);
    assert_eq!((count(&db, "stats_own").await, count(&db, "stats_players").await), (2, 2));

    join_in(&bob, &id).await;
    assert_eq!(see(&bob, &id).await["own_minutes"], 0);

    // Leaving the server, or being removed from it, does the same.
    ann.delete(&format!("/servers/{id}/members/{}", cat.id)).await.ok(204);
    for (table, left) in
        [("stats_people", 2), ("stats_own", 1), ("stats_players", 1), ("stats_calls", 0)]
    {
        assert_eq!(count(&db, table).await, left, "{table}");
    }
}

/// From the media server to the page. Only here does the test wait for the real clock.
#[sqlx::test]
async fn time_together_in_a_call_is_counted(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db.clone(), &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let lounge = ann.voice_channel(&id).await;
    for person in [&ann, &bob] {
        join_in(person, &id).await;
    }
    let mut lives = Vec::new();
    for person in [&ann, &bob, &cat] {
        let mut live = person.live(json!({})).await;
        let game = json!({ "name": format!("Game of {}", person.id), "since": 1 });
        live.say(json!({ "type": "activity", "activity": game })).await;
        lives.push(live);
    }
    let none = json!([]);
    let devices = [
        device(&ann, none.clone()).await,
        device(&bob, none.clone()).await,
        device(&cat, none).await,
    ];
    media.set(json!({ (lounge.as_str()): devices }));
    for _ in 0..400 {
        if count(&db, "stats_calls").await == 1 {
            let mut games: Vec<String> =
                sqlx::query_scalar("SELECT name FROM stats_games").fetch_all(&db).await.unwrap();
            games.sort();
            let mut wanted = [&ann, &bob].map(|person| format!("Game of {}", person.id));
            wanted.sort();
            assert_eq!(games, wanted);
            assert_eq!(count(&db, "stats_own").await, 2);
            // Cat did not join in, so nothing knows that they were there.
            let cats = crate::deletion::holding(&db, &[&cat.id]).await;
            assert!(!cats.iter().any(|column| column.starts_with("stats_")), "{cats:?}");
            return;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    panic!("nothing was counted");
}
