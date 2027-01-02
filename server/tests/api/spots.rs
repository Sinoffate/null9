//! Spots in asks for players and in events: who plays what.

use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, Live, Reply, text},
    planned,
    players::{Scene, card, connect, hide, names, press, start, take_back},
};

/// Two gunners and a driller. Ann is a gunner.
fn crew() -> Value {
    let spots = json!([{ "name": "Gunner", "places": 2 }, { "name": "Driller", "places": 1 }]);
    json!({ "spots": spots, "spot": 0 })
}

/// The id of the spot with this name in a card or an event.
fn spot(card: &Value, name: &str) -> String {
    text(&named(card, name)["id"])
}

fn named<'a>(card: &'a Value, name: &str) -> &'a Value {
    let spots = card["spots"].as_array().unwrap();
    spots.iter().find(|s| s["name"] == name).unwrap_or_else(|| panic!("no {name} in {card}"))
}

/// Who has each spot, as `Gunner 1/2: ann`.
fn taken(card: &Value) -> Vec<String> {
    let line = |s: &Value| {
        let names = names(s).join(" ");
        format!(
            "{} {}/{}: {names}",
            text(&s["name"]),
            names.split_whitespace().count(),
            s["places"]
        )
    };
    card["spots"].as_array().unwrap().iter().map(line).collect()
}

fn waiting(list: &Value) -> Vec<&str> {
    list.as_array().unwrap().iter().map(|p| p["name"].as_str().unwrap()).collect()
}

async fn take(who: &Client, message: &str, spot: &str) -> Reply {
    let body = json!({ "in": true, "spot_id": spot });
    who.put(&format!("/messages/{message}/players"), body).await
}

/// Without a spot: for any of them.
async fn stand_by(who: &Client, message: &str, spot: Option<&str>, on: bool) -> Reply {
    let body = json!({ "on": on, "spot_id": spot });
    who.put(&format!("/messages/{message}/players/stand-by"), body).await
}

async fn change(who: &Client, message: &str, spots: Value) -> Reply {
    who.put(&format!("/messages/{message}/players/spots"), json!({ "spots": spots })).await
}

async fn next_notice(live: &mut Live) -> Value {
    loop {
        let message = live.next().await;
        if message["type"] == "spot_notice" {
            return message;
        }
    }
}

/// Spots are told of at once, so this need not be long.
async fn hears_nothing(live: &mut Live) {
    let heard = tokio::time::timeout(Duration::from_secs(2), next_notice(live)).await;
    assert!(heard.is_err(), "{heard:?}");
}

async fn answer(who: &Client, event: &str, body: Value) -> Reply {
    who.put(&format!("/events/{event}/answer"), body).await
}

/// An event tomorrow with one tank and two healers, as Ann made it.
async fn raid(s: &Scene) -> Value {
    let mut plan = planned::plan(&s.voice, "Raid", 24);
    plan["spots"] = json!([{ "name": "Tank", "places": 1 }, { "name": "Healer", "places": 2 }]);
    planned::make(&s.ann, &s.id, plan).await.ok(201)
}

async fn the_event(who: &Client, server: &str) -> Value {
    who.get(&format!("/servers/{server}/events")).await.ok(200)[0].clone()
}

#[sqlx::test]
async fn taking_a_spot_is_being_in_and_moving_gives_the_old_one_back(db: PgPool) {
    let s = Scene::start(db).await;
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_spots"], true);
    let message = s.ask(crew()).await;
    let shown = card(&s.bob, &message).await;
    assert_eq!(shown["places"], 3);
    assert_eq!(taken(&shown), ["Gunner 1/2: ann", "Driller 0/1: "]);
    let (gunner, driller) = (spot(&shown, "Gunner"), spot(&shown, "Driller"));

    let shown = take(&s.bob, &message, &gunner).await.ok(200)["players"].clone();
    assert_eq!(shown["mine"], true);
    assert_eq!(taken(&shown), ["Gunner 2/2: ann bob", "Driller 0/1: "]);
    // Again, because no answer came.
    take(&s.bob, &message, &gunner).await.ok(200);
    let shown = take(&s.bob, &message, &driller).await.ok(200)["players"].clone();
    assert_eq!(taken(&shown), ["Gunner 1/2: ann", "Driller 1/1: bob"]);
    assert_eq!(names(&shown), ["ann", "bob"]);
    let refused = take(&s.cat, &message, &driller).await.ok(409);
    assert_eq!(refused["error"]["code"], "spot_full");
    // Whoever asked can move too, but not to a spot of another ask.
    let other = card(&s.ann, &s.ask(crew()).await).await;
    take(&s.ann, &message, &spot(&other, "Gunner")).await.ok(404);
    press(&s.bob, &message, false).await.ok(200);
    take(&s.ann, &message, &driller).await.ok(200);
    let shown = card(&s.ann, &message).await;
    assert_eq!(taken(&shown), ["Gunner 0/2: ", "Driller 1/1: ann"]);
}

#[sqlx::test]
async fn two_people_cannot_both_take_the_last_spot(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(crew()).await;
    let driller = spot(&card(&s.ann, &message).await, "Driller");
    let (one, other) =
        tokio::join!(take(&s.bob, &message, &driller), take(&s.cat, &message, &driller));
    let mut codes = [one.status, other.status];
    codes.sort_unstable();
    assert_eq!(codes, [200, 409]);
    assert_eq!(card(&s.ann, &message).await["people"].as_array().unwrap().len(), 2);

    let event = raid(&s).await;
    let id = text(&event["id"]);
    let tank = json!({ "coming": true, "spot_id": spot(&event, "Tank") });
    let (one, other) =
        tokio::join!(answer(&s.bob, &id, tank.clone()), answer(&s.cat, &id, tank.clone()));
    let mut codes = [one.status, other.status];
    codes.sort_unstable();
    assert_eq!(codes, [200, 409]);
    // Whoever was too late is not coming because of it.
    assert_eq!(the_event(&s.ann, &s.id).await["people"].as_array().unwrap().len(), 1);
}

#[sqlx::test]
async fn it_starts_once_every_spot_is_taken(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(crew()).await;
    let shown = card(&s.ann, &message).await;
    take(&s.bob, &message, &spot(&shown, "Driller")).await.ok(200);
    // Not someone who has just joined and only reads.
    s.server.only_reads(&s.cat, true).await;
    stand_by(&s.cat, &message, Some(&spot(&shown, "Driller")), true).await.ok(403);
    s.server.only_reads(&s.cat, false).await;
    stand_by(&s.cat, &message, Some(&spot(&shown, "Driller")), true).await.ok(200);
    let shown = take(&s.cat, &message, &spot(&shown, "Gunner")).await.ok(200)["players"].clone();
    assert_eq!(shown["state"], "started");
    // Nobody waits for anything any more, and nothing can be taken.
    assert_eq!(waiting(&named(&shown, "Driller")["standing_by"]), [""; 0]);
    take(&s.bob, &message, &spot(&shown, "Gunner")).await.ok(409);
    stand_by(&s.bob, &message, Some(&spot(&shown, "Gunner")), true).await.ok(409);
    change(&s.ann, &message, shown["spots"].clone()).await.ok(409);
}

#[sqlx::test]
async fn everyone_who_stands_by_is_told_and_the_first_press_takes_it(db: PgPool) {
    let s = Scene::start(db).await;
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    let eve = s.server.join(&s.ann, &s.id, "eve").await;
    let crew = json!([{ "name": "Gunner", "places": 1 }, { "name": "Driller", "places": 1 },
        { "name": "Scout", "places": 1 }]);
    let message = s.ask(json!({ "spots": crew, "spot": 0 })).await;
    let shown = card(&s.ann, &message).await;
    let (gunner, driller) = (spot(&shown, "Gunner"), spot(&shown, "Driller"));
    // There is nothing to wait for.
    stand_by(&s.cat, &message, Some(&driller), true).await.ok(409);
    take(&s.bob, &message, &driller).await.ok(200);
    stand_by(&s.bob, &message, Some(&driller), true).await.ok(409);
    // One is still open.
    stand_by(&dan, &message, None, true).await.ok(409);
    for who in [&s.cat, &dan] {
        stand_by(who, &message, Some(&driller), true).await.ok(200);
    }
    let shown = stand_by(&eve, &message, Some(&gunner), true).await.ok(200)["players"].clone();
    assert_eq!(waiting(&named(&shown, "Driller")["standing_by"]), ["cat", "dan"]);
    assert_eq!(waiting(&named(&shown, "Gunner")["standing_by"]), ["eve"]);
    // Standing by is not being in.
    assert_eq!(names(&shown), ["ann", "bob"]);

    let (mut cat, mut dan_live, mut eve_live) =
        (connect(&s.cat).await, connect(&dan).await, connect(&eve).await);
    press(&s.bob, &message, false).await.ok(200);
    for live in [&mut cat, &mut dan_live] {
        let notice = next_notice(live).await;
        assert_eq!(
            (&notice["message_id"], &notice["event_id"], &notice["title"], &notice["channel_id"]),
            (&json!(message), &Value::Null, &json!("Deep Rock Galactic"), &json!(s.text))
        );
        assert_eq!(
            (&notice["spot_id"], &notice["spot_name"], &notice["freed_by"]["name"]),
            (&json!(driller), &json!("Driller"), &json!("bob"))
        );
        assert!(notice["starts_at"].is_null());
    }
    hears_nothing(&mut eve_live).await;
    let shown = take(&dan, &message, &driller).await.ok(200)["players"].clone();
    take(&s.cat, &message, &driller).await.ok(409);
    // Dan has it now, and Cat goes on waiting.
    assert_eq!(waiting(&named(&shown, "Driller")["standing_by"]), ["cat"]);
    press(&dan, &message, false).await.ok(200);
    assert_eq!(next_notice(&mut cat).await["freed_by"]["name"], "dan");
    let shown = stand_by(&s.cat, &message, None, false).await.ok(200)["players"].clone();
    assert_eq!(waiting(&named(&shown, "Driller")["standing_by"]), [""; 0]);
}

#[sqlx::test]
async fn someone_can_stand_by_for_any_spot(db: PgPool) {
    let s = Scene::start(db).await;
    let mut ask = crew();
    ask["starts_at"] = json!(crate::players::in_minutes(60));
    let message = s.ask(ask).await;
    let shown = card(&s.ann, &message).await;
    let (gunner, driller) = (spot(&shown, "Gunner"), spot(&shown, "Driller"));
    take(&s.bob, &message, &gunner).await.ok(200);
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    take(&dan, &message, &driller).await.ok(200);
    // Whoever has one does not wait for just any other.
    stand_by(&s.bob, &message, None, true).await.ok(409);
    stand_by(&s.cat, &message, Some(&gunner), true).await.ok(200);
    // Another choice takes the place of the first.
    let shown = stand_by(&s.cat, &message, None, true).await.ok(200)["players"].clone();
    assert_eq!(waiting(&shown["standing_by_any"]), ["cat"]);
    assert_eq!(waiting(&named(&shown, "Gunner")["standing_by"]), [""; 0]);
    // Bob waits for the other spot, and gets it. His old one opens for Cat.
    stand_by(&s.bob, &message, Some(&driller), true).await.ok(200);
    let (mut bob, mut cat) = (connect(&s.bob).await, connect(&s.cat).await);
    press(&dan, &message, false).await.ok(200);
    assert_eq!(next_notice(&mut bob).await["spot_name"], "Driller");
    assert_eq!(next_notice(&mut cat).await["spot_name"], "Driller");
    take(&s.bob, &message, &driller).await.ok(200);
    let notice = next_notice(&mut cat).await;
    assert_eq!(
        (&notice["spot_name"], &notice["freed_by"]["name"]),
        (&json!("Gunner"), &json!("bob"))
    );
    let shown = take(&s.cat, &message, &gunner).await.ok(200)["players"].clone();
    assert_eq!(waiting(&shown["standing_by_any"]), [""; 0]);
}

#[sqlx::test]
async fn whoever_asked_changes_the_spots_but_takes_none_away(db: PgPool) {
    let s = Scene::start(db).await;
    let mut ask = crew();
    ask["starts_at"] = json!(crate::players::in_minutes(60));
    let message = s.ask(ask).await;
    let shown = card(&s.ann, &message).await;
    let (gunner, driller) = (spot(&shown, "Gunner"), spot(&shown, "Driller"));
    take(&s.bob, &message, &driller).await.ok(200);
    stand_by(&s.cat, &message, Some(&driller), true).await.ok(200);
    let mut cat = connect(&s.cat).await;

    let wider = json!([{ "id": driller, "name": "Drillers", "places": 2 },
        { "id": gunner, "name": "Gunner", "places": 1 }, { "name": "Scout", "places": 1 }]);
    change(&s.bob, &message, wider.clone()).await.ok(403);
    let shown = change(&s.ann, &message, wider).await.ok(200)["players"].clone();
    assert_eq!(shown["places"], 4);
    assert_eq!(taken(&shown), ["Drillers 1/2: bob", "Gunner 1/1: ann", "Scout 0/1: "]);
    let notice = next_notice(&mut cat).await;
    assert_eq!((&notice["spot_name"], &notice["freed_by"]), (&json!("Drillers"), &Value::Null));

    // Bob has one of them.
    for smaller in [
        json!([{ "id": gunner, "name": "Gunner", "places": 3 }]),
        json!([{ "id": gunner, "name": "Gunner", "places": 1 }, { "name": "Drillers", "places": 2 }]),
    ] {
        change(&s.ann, &message, smaller).await.ok(409);
    }
    change(&s.ann, &message, json!([])).await.ok(400);
    let other = json!([{ "id": s.voice, "name": "Gunner", "places": 3 }]);
    change(&s.ann, &message, other).await.ok(404);
    // One without spots gets none later: people are in for just any place.
    let plain = s.ask(json!({ "places": 3 })).await;
    change(&s.ann, &plain, json!([{ "name": "Gunner", "places": 3 }])).await.ok(409);
    assert_eq!(card(&s.ann, &plain).await["spots"], Value::Null);
}

#[sqlx::test]
async fn only_sensible_spots_can_be_made(db: PgPool) {
    let s = Scene::start(db).await;
    let kinds = |count: usize, places: i64| -> Value {
        (0..count).map(|n| json!({ "name": format!("Spot {n}"), "places": places })).collect()
    };
    let named = |name: String| json!([{ "name": name, "places": 2 }]);
    for (spots, code) in [
        (json!([]), 400),
        (kinds(1, 1), 400),
        (kinds(1, 0), 400),
        (kinds(11, 1), 400),
        (kinds(5, 6), 400),
        (named("x".repeat(31)), 400),
        (named(" ".into()), 400),
        (json!([{ "name": "Tank", "places": 1 }, { "name": "tank", "places": 1 }]), 400),
        (kinds(10, 2), 201),
        (kinds(5, 5), 201),
        (named("x".repeat(30)), 201),
    ] {
        s.try_ask(&s.ann, json!({ "spots": spots, "spot": 0 })).await.ok(code);
    }
    let gunner = json!([{ "name": "Gunner", "places": 2 }]);
    // Whoever asks takes one of them, and the number of players is their sum.
    s.try_ask(&s.ann, json!({ "spots": gunner })).await.ok(400);
    s.try_ask(&s.ann, json!({ "spots": gunner, "spot": 1 })).await.ok(400);
    s.try_ask(&s.ann, json!({ "spots": gunner, "spot": 0, "places": 3 })).await.ok(400);
    s.try_ask(&s.ann, json!({ "places": 3, "spot": 0 })).await.ok(400);
    s.try_ask(&s.ann, json!({})).await.ok(400);

    let mut plan = planned::plan(&s.voice, "Raid", 24);
    plan["spots"] = kinds(11, 1);
    planned::make(&s.ann, &s.id, plan.clone()).await.ok(400);
    plan["spots"] = kinds(1, 101);
    planned::make(&s.ann, &s.id, plan).await.ok(400);
}

#[sqlx::test]
async fn an_older_app_gets_the_spots_as_text_and_can_still_be_in(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(crew()).await;
    let shown = s.bob.get(&format!("/messages/{message}")).await.ok(200);
    assert_eq!(
        shown["body"],
        "Who's up for Deep Rock Galactic? Now.\nGunner 2, Driller 1. Update Null9 to take a spot."
    );
    // One that knows only asks without spots gets the first that is open.
    let shown = press(&s.bob, &message, true).await.ok(200)["players"].clone();
    assert_eq!(taken(&shown), ["Gunner 2/2: ann bob", "Driller 0/1: "]);
    let shown = press(&s.bob, &message, true).await.ok(200)["players"].clone();
    assert_eq!(taken(&shown), ["Gunner 2/2: ann bob", "Driller 0/1: "]);
    let shown = press(&s.cat, &message, true).await.ok(200)["players"].clone();
    assert_eq!((&shown["state"], &shown["places"]), (&json!("started"), &json!(3)));

    // Without spots nothing is different.
    let plain = s.ask(json!({ "places": 3 })).await;
    let shown = press(&s.bob, &plain, true).await.ok(200)["players"].clone();
    assert_eq!((&shown["spots"], &shown["standing_by_any"]), (&Value::Null, &json!([])));
    take(&s.cat, &plain, &spot(&card(&s.cat, &message).await, "Gunner")).await.ok(404);
    stand_by(&s.cat, &plain, None, true).await.ok(409);
}

#[sqlx::test]
async fn people_come_to_an_event_with_or_without_a_spot(db: PgPool) {
    let s = Scene::start(db).await;
    let event = raid(&s).await;
    let id = text(&event["id"]);
    let (tank, healer) = (spot(&event, "Tank"), spot(&event, "Healer"));
    let coming = |spot: Value| json!({ "coming": true, "spot_id": spot });
    let shown = answer(&s.bob, &id, coming(json!(tank))).await.ok(200);
    assert_eq!(taken(&shown), ["Tank 1/1: bob", "Healer 0/2: "]);
    assert_eq!(shown["people"], json!([s.bob.id]));
    // An app that does not know spots says only this, and takes nothing away.
    let shown = answer(&s.bob, &id, json!({ "coming": true })).await.ok(200);
    assert_eq!(taken(&shown), ["Tank 1/1: bob", "Healer 0/2: "]);
    let refused = answer(&s.cat, &id, coming(json!(tank))).await.ok(409);
    assert_eq!(refused["error"]["code"], "spot_full");
    let shown = answer(&s.cat, &id, json!({ "coming": true })).await.ok(200);
    assert_eq!(shown["people"], json!([s.bob.id, s.cat.id]));
    assert_eq!(taken(&shown), ["Tank 1/1: bob", "Healer 0/2: "]);

    // Cat comes, and still waits for the tank.
    let path = format!("/events/{id}/stand-by");
    s.cat.put(&path, json!({ "on": true, "spot_id": healer })).await.ok(409);
    let shown = s.cat.put(&path, json!({ "on": true, "spot_id": tank })).await.ok(200);
    assert_eq!(waiting(&named(&shown, "Tank")["standing_by"]), ["cat"]);
    let mut cat = connect(&s.cat).await;
    // Bob comes without a spot now.
    let shown = answer(&s.bob, &id, coming(Value::Null)).await.ok(200);
    assert_eq!(shown["people"], json!([s.bob.id, s.cat.id]));
    let notice = next_notice(&mut cat).await;
    assert_eq!(
        (&notice["event_id"], &notice["message_id"], &notice["title"], &notice["channel_id"]),
        (&json!(id), &Value::Null, &json!("Raid"), &json!(s.voice))
    );
    assert_eq!((&notice["spot_name"], &notice["starts_at"]), (&json!("Tank"), &event["starts_at"]));
    let shown = answer(&s.cat, &id, coming(json!(tank))).await.ok(200);
    assert_eq!(taken(&shown), ["Tank 1/1: cat", "Healer 0/2: "]);
    let shown = answer(&s.cat, &id, json!({ "coming": false })).await.ok(200);
    assert_eq!(taken(&shown), ["Tank 0/1: ", "Healer 0/2: "]);
    answer(&s.cat, &id, coming(json!(s.voice))).await.ok(404);
}

#[sqlx::test]
async fn the_reminder_says_which_spot_someone_has(db: PgPool) {
    let s = Scene::start(db).await;
    let event = raid(&s).await;
    let id = text(&event["id"]);
    let body = json!({ "coming": true, "spot_id": spot(&event, "Tank") });
    answer(&s.bob, &id, body).await.ok(200);
    answer(&s.cat, &id, json!({ "coming": true })).await.ok(200);
    sqlx::query("UPDATE planned_events SET starts_at = now() + interval '10 minutes'")
        .execute(&s.server.db)
        .await
        .unwrap();
    for (who, spot) in [(&s.bob, json!("Tank")), (&s.cat, Value::Null)] {
        let mut live = connect(who).await;
        let notice = live.next_of("event_notice").await;
        assert_eq!((&notice["kind"], &notice["spot_name"]), (&json!("reminder"), &spot));
    }
}

#[sqlx::test]
async fn changing_an_event_keeps_its_spots_unless_it_says_otherwise(db: PgPool) {
    let s = Scene::start(db).await;
    let event = raid(&s).await;
    let id = text(&event["id"]);
    let (tank, healer) = (spot(&event, "Tank"), spot(&event, "Healer"));
    let body = json!({ "coming": true, "spot_id": tank });
    answer(&s.bob, &id, body).await.ok(200);
    let path = format!("/events/{id}");
    // As an app sends it that does not know spots.
    let mut plan = planned::plan(&s.voice, "Big raid", 24);
    plan["starts_at"] = event["starts_at"].clone();
    let shown = s.ann.put(&path, plan.clone()).await.ok(200);
    assert_eq!(taken(&shown), ["Tank 1/1: bob", "Healer 0/2: "]);

    plan["spots"] = json!([]);
    s.ann.put(&path, plan.clone()).await.ok(409);
    plan["spots"] = json!([{ "id": tank, "name": "Tank", "places": 2 }]);
    let shown = s.ann.put(&path, plan.clone()).await.ok(200);
    assert_eq!(taken(&shown), ["Tank 1/2: bob"]);
    answer(&s.cat, &id, json!({ "coming": true, "spot_id": healer })).await.ok(404);
    answer(&s.bob, &id, json!({ "coming": true, "spot_id": null })).await.ok(200);
    plan["spots"] = json!([]);
    assert_eq!(s.ann.put(&path, plan.clone()).await.ok(200)["spots"], Value::Null);
    // An event can get some later.
    plan["spots"] = json!([{ "name": "Tank", "places": 1 }]);
    let shown = s.ann.put(&path, plan).await.ok(200);
    assert_eq!(taken(&shown), ["Tank 0/1: "]);
    assert_eq!(shown["people"], json!([s.bob.id]));
}

#[sqlx::test]
async fn whoever_cannot_see_the_channel_learns_nothing_of_the_spots(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(crew()).await;
    let shown = card(&s.ann, &message).await;
    let driller = spot(&shown, "Driller");
    take(&s.bob, &message, &driller).await.ok(200);
    stand_by(&s.cat, &message, Some(&driller), true).await.ok(200);
    let event = raid(&s).await;
    let id = text(&event["id"]);
    let tank = spot(&event, "Tank");
    answer(&s.bob, &id, json!({ "coming": true, "spot_id": tank })).await.ok(200);
    let path = format!("/events/{id}/stand-by");
    s.cat.put(&path, json!({ "on": true, "spot_id": tank })).await.ok(200);

    let mut cat = connect(&s.cat).await;
    let mut phone = s.cat.quiet().await;
    phone.next().await;
    let hidden = json!({ "deny": ["view_channel"] });
    s.except(&s.cat, &format!("/channels/{}", s.voice), hidden.clone()).await;
    s.except_in_group(&s.cat, hidden).await;
    press(&s.bob, &message, false).await.ok(200);
    answer(&s.bob, &id, json!({ "coming": false })).await.ok(200);
    hears_nothing(&mut cat).await;
    assert_eq!(s.cat.quiet().await.next().await["spots"], Value::Null);
    take(&s.cat, &message, &driller).await.ok(404);
    stand_by(&s.cat, &message, Some(&driller), true).await.ok(404);
    s.cat.put(&path, json!({ "on": true, "spot_id": tank })).await.ok(404);
    change(&s.cat, &message, json!([])).await.ok(404);
}

#[sqlx::test]
async fn whoever_lost_sight_of_an_ask_holds_no_spot(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(crew()).await;
    let driller = spot(&card(&s.ann, &message).await, "Driller");
    take(&s.bob, &message, &driller).await.ok(200);
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    stand_by(&dan, &message, Some(&driller), true).await.ok(200);
    let hidden = json!({ "deny": ["view_channel"] });
    s.except(&s.bob, &format!("/channels/{}", s.text), hidden).await;
    let mut live = connect(&dan).await;
    let gunner = spot(&card(&s.ann, &message).await, "Gunner");
    // One is open, so this alone would not need Bob's.
    let shown = take(&s.cat, &message, &gunner).await.ok(200)["players"].clone();
    assert_eq!(taken(&shown), ["Gunner 2/2: ann cat", "Driller 0/1: "]);
    let notice = next_notice(&mut live).await;
    assert_eq!((&notice["spot_name"], &notice["freed_by"]), (&json!("Driller"), &Value::Null));
}

#[sqlx::test]
async fn a_phone_shows_an_open_spot_until_someone_takes_it(db: PgPool) {
    let s = Scene::start(db).await;
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    let message = s.ask(crew()).await;
    let driller = spot(&card(&s.ann, &message).await, "Driller");
    take(&s.bob, &message, &driller).await.ok(200);
    stand_by(&s.cat, &message, Some(&driller), true).await.ok(200);
    let event = raid(&s).await;
    let (id, tank) = (text(&event["id"]), spot(&event, "Tank"));
    let coming = json!({ "coming": true, "spot_id": tank });
    answer(&s.bob, &id, coming.clone()).await.ok(200);
    let path = format!("/events/{id}/stand-by");
    s.cat.put(&path, json!({ "on": true, "spot_id": tank })).await.ok(200);

    let mut phone = s.cat.quiet().await;
    phone.next().await;
    let count = |shown: &Value| shown["spots"].as_array().map_or(0, Vec::len);
    press(&s.bob, &message, false).await.ok(200);
    answer(&s.bob, &id, json!({ "coming": false })).await.ok(200);
    let mut shown = phone.next().await;
    while count(&shown) < 2 {
        shown = phone.next().await;
    }
    take(&dan, &message, &driller).await.ok(200);
    while count(&shown) != 1 {
        shown = phone.next().await;
    }
    answer(&dan, &id, coming).await.ok(200);
    while count(&shown) != 0 {
        shown = phone.next().await;
    }
}

#[sqlx::test]
async fn a_spot_that_opened_is_told_to_the_first_device_unless_it_is_too_late(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(crew()).await;
    let driller = spot(&card(&s.ann, &message).await, "Driller");
    take(&s.bob, &message, &driller).await.ok(200);
    stand_by(&s.cat, &message, Some(&driller), true).await.ok(200);
    press(&s.bob, &message, false).await.ok(200);
    assert_eq!(next_notice(&mut connect(&s.cat).await).await["spot_name"], "Driller");
    hears_nothing(&mut connect(&s.cat).await).await;

    take(&s.bob, &message, &driller).await.ok(200);
    press(&s.bob, &message, false).await.ok(200);
    take_back(&s.ann, &message).await.ok(200);
    hears_nothing(&mut connect(&s.cat).await).await;
    let shown = card(&s.ann, &message).await;
    assert_eq!(waiting(&named(&shown, "Driller")["standing_by"]), [""; 0]);
}

#[sqlx::test]
async fn leaving_the_server_opens_the_spots_for_others(db: PgPool) {
    let s = Scene::start(db).await;
    let message = s.ask(crew()).await;
    let shown = card(&s.ann, &message).await;
    let (gunner, driller) = (spot(&shown, "Gunner"), spot(&shown, "Driller"));
    take(&s.bob, &message, &driller).await.ok(200);
    stand_by(&s.cat, &message, Some(&driller), true).await.ok(200);
    let event = raid(&s).await;
    let (id, tank) = (text(&event["id"]), spot(&event, "Tank"));
    answer(&s.bob, &id, json!({ "coming": true, "spot_id": tank })).await.ok(200);
    let path = format!("/events/{id}/stand-by");
    s.cat.put(&path, json!({ "on": true, "spot_id": tank })).await.ok(200);
    let mut cat = connect(&s.cat).await;
    s.bob.delete(&format!("/servers/{}/members/{}", s.id, s.bob.id)).await.ok(204);
    let mut opened = [next_notice(&mut cat).await, next_notice(&mut cat).await]
        .map(|notice| text(&notice["spot_name"]));
    opened.sort();
    assert_eq!(opened, ["Driller", "Tank"]);

    // Someone who only stood by is gone from the list too, and everyone's app hears of it.
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    take(&dan, &message, &gunner).await.ok(200);
    let mut ann = connect(&s.ann).await;
    s.cat.delete(&format!("/servers/{}/members/{}", s.id, s.cat.id)).await.ok(204);
    let changed = loop {
        let change = ann.next_of("event").await;
        if change["kind"] == "message_updated" {
            break change["message"]["players"].clone();
        }
    };
    assert_eq!(waiting(&named(&changed, "Driller")["standing_by"]), [""; 0]);
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM spot_standbys")
        .fetch_one(&s.server.db)
        .await
        .unwrap();
    assert_eq!(left, 0);
    start(&s.ann, &message).await.ok(200);
}

#[sqlx::test]
async fn whoever_may_ask_keeps_sets_of_spots_for_a_game(db: PgPool) {
    let s = Scene::start(db).await;
    let path = format!("/servers/{}/spot-sets", s.id);
    let spots = json!([{ "name": "Gunner", "places": 2 }, { "name": "Driller", "places": 1 }]);
    let set = |game: &str, name: &str| json!({ "game": game, "name": name, "spots": spots });
    let made = s.ann.post(&path, set(" Deep Rock Galactic ", "Full crew")).await.ok(201);
    assert_eq!(
        (&made["game"], &made["name"], &made["spots"]),
        (&json!("Deep Rock Galactic"), &json!("Full crew"), &spots)
    );
    for n in 1..5 {
        s.ann.post(&path, set("deep rock galactic", &format!("Set {n}"))).await.ok(201);
    }
    s.ann.post(&path, set("Deep Rock Galactic", "One more")).await.ok(409);
    // The same name replaces it.
    let mut other = set("DEEP ROCK GALACTIC", "full crew");
    other["spots"] = json!([{ "name": "Anyone", "places": 4 }]);
    let again = s.ann.post(&path, other).await.ok(200);
    assert_eq!((&again["id"], &again["spots"][0]["name"]), (&made["id"], &json!("Anyone")));
    s.ann.post(&path, set("Rust", "One more")).await.ok(201);
    for wrong in [set("", "x"), set("Rust", ""), json!({ "game": "x", "name": "x", "spots": [] })] {
        s.ann.post(&path, wrong).await.ok(400);
    }

    // Everyone else who may ask sees and deletes them as well.
    let listed = s.bob.get(&path).await.ok(200);
    assert_eq!(listed.as_array().unwrap().len(), 6);
    s.bob.delete(&format!("/spot-sets/{}", text(&made["id"]))).await.ok(204);
    s.bob.delete(&format!("/spot-sets/{}", text(&made["id"]))).await.ok(404);
    // Someone who may write nowhere, or join no voice channel, can't ask.
    let id = text(&listed[1]["id"]);
    for (place, rule) in [(&s.text, "send_messages"), (&s.voice, "connect")] {
        let place = format!("/channels/{place}");
        s.except(&s.cat, &place, json!({ "deny": [rule] })).await;
        s.cat.get(&path).await.ok(403);
        s.cat.post(&path, set("Rust", "Mine")).await.ok(403);
        s.cat.delete(&format!("/spot-sets/{id}")).await.ok(403);
        s.except(&s.cat, &place, json!({})).await;
        s.cat.get(&path).await.ok(200);
    }
    let outsider = s.server.admin("dan").await;
    outsider.get(&path).await.ok(404);
    outsider.delete(&format!("/spot-sets/{id}")).await.ok(404);
}

#[sqlx::test]
async fn spots_stay_as_they_are_during_a_lockdown(db: PgPool) {
    let s = Scene::start(db).await;
    s.except_in_group(&s.bob, json!({ "allow": ["make_temporary_channels"] })).await;
    let sent = s.try_ask(&s.bob, crew()).await.ok(201);
    let message = text(&sent["id"]);
    let gunner = spot(&sent["players"], "Gunner");
    take(&s.cat, &message, &gunner).await.ok(200);
    let lockdown = json!({ "minutes": 60, "read_only": true });
    s.ann.post(&format!("/servers/{}/lockdown", s.id), lockdown).await.ok(201);
    let spots = json!([{ "id": gunner, "name": "Spam", "places": 3 }]);
    let driller = spot(&sent["players"], "Driller");
    for refused in [
        change(&s.bob, &message, spots).await,
        take(&s.cat, &message, &driller).await,
        stand_by(&s.cat, &message, Some(&gunner), true).await,
    ] {
        assert_eq!(refused.ok(403)["error"]["code"], "read_only");
    }
    press(&s.cat, &message, false).await.ok(200);
}

#[sqlx::test]
async fn a_hidden_ask_comes_back_with_its_spots(db: PgPool) {
    let s = Scene::start(db).await;
    s.except_in_group(&s.bob, json!({ "allow": ["make_temporary_channels"] })).await;
    let sent = s.try_ask(&s.bob, crew()).await.ok(201);
    let message = text(&sent["id"]);
    let before = card(&s.bob, &message).await;
    take(&s.cat, &message, &spot(&before, "Driller")).await.ok(200);
    let hidden = hide(&s, &message).await;
    s.ann.delete(&hidden).await.ok(204);
    assert_eq!(card(&s.bob, &message).await, before);
    take(&s.cat, &message, &spot(&before, "Driller")).await.ok(200);
}

/// The names of spots are words that everyone in the channel reads.
#[sqlx::test]
async fn whoever_may_not_write_renames_no_spots(db: PgPool) {
    let s = Scene::start(db).await;
    s.except_in_group(&s.bob, json!({ "allow": ["make_temporary_channels"] })).await;
    let message = text(&s.try_ask(&s.bob, crew()).await.ok(201)["id"]);
    let before = card(&s.bob, &message).await;
    let mut spots = before["spots"].clone();
    spots[1]["name"] = json!("Anything they like");

    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    change(&s.bob, &message, spots.clone()).await.ok(403);
    s.ann.delete(&timeout).await.ok(204);
    let place = format!("/channels/{}", s.text);
    s.except(&s.bob, &place, json!({ "deny": ["send_messages"] })).await;
    change(&s.bob, &message, spots.clone()).await.ok(403);
    assert_eq!(card(&s.bob, &message).await["spots"], before["spots"]);

    s.except(&s.bob, &place, json!({ "deny": [] })).await;
    change(&s.bob, &message, spots).await.ok(200);
}

#[sqlx::test]
async fn a_report_has_the_names_of_spots_as_they_were(db: PgPool) {
    let s = Scene::start(db).await;
    s.except_in_group(&s.bob, json!({ "allow": ["make_temporary_channels"] })).await;
    let message = text(&s.try_ask(&s.bob, crew()).await.ok(201)["id"]);
    let reports = format!("/servers/{}/reports", s.id);
    let report = json!({ "message_id": message, "reason": "harassment" });
    let first = text(&s.cat.post(&reports, report.clone()).await.ok(201)["code"]);

    let mut spots = card(&s.bob, &message).await["spots"].clone();
    spots[1]["name"] = json!("Cat <@1> is a fool");
    change(&s.bob, &message, spots.clone()).await.ok(200);
    // It says something else now, so the first one does not cover it.
    let second = text(&s.cat.post(&reports, report).await.ok(201)["code"]);
    assert_ne!(first, second);
    spots[1]["name"] = json!("Driller");
    change(&s.bob, &message, spots).await.ok(200);

    let game = text(&card(&s.bob, &message).await["game"]);
    let page = s.ann.get(&reports).await.ok(200);
    let body = |code: &str| {
        let all = page["reports"].as_array().unwrap();
        text(&all.iter().find(|report| report["code"] == code).unwrap()["body"])
    };
    assert_eq!(body(&first), format!("{game}\n\n- Gunner\n- Driller\n"));
    let insult = format!("{game}\n\n- Gunner\n- Cat < @1> is a fool\n");
    assert_eq!(body(&second), insult);
}

#[sqlx::test]
async fn a_planned_stream_has_no_spots(db: PgPool) {
    let s = Scene::start(db).await;
    let plan = |spots: Value| {
        json!({
            "title": "Speedrun", "starts_at": crate::players::in_minutes(60), "is_stream": true,
            "channel_id": s.voice, "spots": spots, "nonce": uuid::Uuid::now_v7(),
        })
    };
    let path = format!("/servers/{}/events", s.id);
    let one = json!([{ "name": "Driller", "places": 1 }]);
    let refused = s.ann.post(&path, plan(one)).await.ok(400);
    assert_eq!(refused["error"]["message"], "A planned stream has no spots.");
}
