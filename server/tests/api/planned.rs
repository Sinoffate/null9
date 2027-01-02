//! Events that people plan, who comes, and what those people are told.

use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;
use time::{OffsetDateTime, format_description::well_known::Rfc3339};
use uuid::Uuid;

use crate::common::{Client, Live, Reply, TestServer, text};

pub fn in_minutes(minutes: i64) -> String {
    let at = OffsetDateTime::now_utc() + time::Duration::minutes(minutes);
    at.replace_nanosecond(0).unwrap().format(&Rfc3339).unwrap()
}

/// An event that starts in so many hours.
pub fn plan(channel: &str, title: &str, hours: i64) -> Value {
    json!({ "title": title, "channel_id": channel, "starts_at": in_minutes(hours * 60) })
}

pub async fn make(who: &Client, server: &str, mut plan: Value) -> Reply {
    if plan["nonce"].is_null() {
        plan["nonce"] = json!(Uuid::new_v4());
    }
    who.post(&format!("/servers/{server}/events"), plan).await
}

pub async fn events(who: &Client, server: &str) -> Vec<Value> {
    let found = who.get(&format!("/servers/{server}/events")).await.ok(200);
    found.as_array().unwrap().clone()
}

pub async fn comes(who: &Client, event: &str) -> Value {
    who.put(&format!("/events/{event}/answer"), json!({ "coming": true })).await.ok(200)
}

/// Lets time pass for one event, by moving its start.
pub async fn move_start(db: &PgPool, event: &str, minutes: i32) {
    sqlx::query(
        "UPDATE planned_events SET starts_at = now() + make_interval(mins => $2) WHERE id = $1",
    )
    .bind(event.parse::<Uuid>().unwrap())
    .bind(minutes)
    .execute(db)
    .await
    .unwrap();
}

pub async fn connect(who: &Client) -> Live {
    let mut live = who.live(json!({})).await;
    live.next_of("ready").await;
    live
}

/// The next notice about an event. Skips changes in the server.
pub async fn next_notice(live: &mut Live) -> Value {
    loop {
        let message = live.next().await;
        if message["type"] == "event_notice" {
            return message;
        }
    }
}

/// Longer than the server takes to look for people to remind.
pub async fn hears_of_no_notice(live: &mut Live) {
    let heard = tokio::time::timeout(Duration::from_secs(7), next_notice(live)).await;
    assert!(heard.is_err(), "{heard:?}");
}

pub struct Scene {
    pub server: TestServer,
    pub db: PgPool,
    pub ann: Client,
    pub bob: Client,
    pub id: String,
    pub text: String,
    pub voice: String,
}

impl Scene {
    pub async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db.clone()).await;
        let ann = server.admin("ann").await;
        let (id, text) = ann.create_server().await;
        let voice = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        Self { server, db, ann, bob, id, text, voice }
    }

    async fn event(&self, hours: i64) -> String {
        text(&make(&self.ann, &self.id, plan(&self.voice, "Raid", hours)).await.ok(201)["id"])
    }

    /// A voice channel that only the owner sees.
    pub async fn hidden(&self) -> String {
        let details = self.ann.get(&format!("/servers/{}", self.id)).await.ok(200);
        let everyone = &details["roles"][0]["id"];
        let rule = json!({ "role_id": everyone, "deny": ["view_channel"] });
        let body = json!({ "name": "secret", "kind": "voice", "overrides": [rule] });
        text(&self.ann.post(&format!("/servers/{}/channels", self.id), body).await.ok(201)["id"])
    }

    pub async fn hide_voice(&self, hide: bool) {
        let path = format!("/channels/{}/overrides/members/{}", self.voice, self.bob.id);
        let deny = if hide { json!(["view_channel"]) } else { json!([]) };
        self.ann.put(&path, json!({ "deny": deny })).await.ok(204);
    }
}

#[sqlx::test]
async fn people_plan_events_and_say_that_they_come(db: PgPool) {
    let s = Scene::start(db).await;
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_events"], true);
    // A start with another offset is the same moment for everyone.
    let start = OffsetDateTime::now_utc().replace_nanosecond(0).unwrap() + time::Duration::hours(5);
    let there = start.to_offset(time::UtcOffset::from_hms(-8, 0, 0).unwrap());
    let nonce = Uuid::new_v4();
    let body = json!({
        "title": " Raid ", "words": "Bring food", "channel_id": s.voice, "nonce": nonce,
        "starts_at": there.format(&Rfc3339).unwrap(), "ends_at": null
    });
    make(&s.bob, &s.id, body.clone()).await.ok(403);
    let made = make(&s.ann, &s.id, body.clone()).await.ok(201);
    let id = text(&made["id"]);
    let expected = json!({
        "id": id, "channel_id": s.voice, "made_by": s.ann.id, "title": "Raid",
        "words": "Bring food", "starts_at": start.format(&Rfc3339).unwrap(), "ends_at": null,
        "old_starts_at": null, "called_off": false, "called_off_by": null, "people": [],
        "post": null, "reminder": null, "may_change": true, "is_stream": false,
        "spots": null, "standing_by_any": []
    });
    assert_eq!(made, expected);
    // Sent again after a lost reply.
    assert_eq!(make(&s.ann, &s.id, body).await.ok(200), expected);
    let sooner = s.event(1).await;
    let titles: Vec<String> = events(&s.bob, &s.id).await.iter().map(|e| text(&e["id"])).collect();
    assert_eq!(titles, [sooner, id.clone()]);

    let mut live = connect(&s.ann).await;
    let answered = comes(&s.bob, &id).await;
    assert_eq!((&answered["people"], &answered["reminder"]), (&json!([s.bob.id]), &json!(true)));
    assert_eq!(answered["may_change"], false);
    let news = live.next().await;
    let seq = &news["seq"];
    let expected = json!({
        "type": "event", "server_id": s.id, "seq": seq, "kind": "planned_events_changed"
    });
    assert_eq!(news, expected);
    // Saying it twice changes nothing.
    comes(&s.bob, &id).await;
    let both = comes(&s.ann, &id).await;
    assert_eq!(both["people"], json!([s.bob.id, s.ann.id]));
    let path = format!("/events/{id}/answer");
    let back = s.bob.put(&path, json!({ "coming": false })).await.ok(200);
    assert_eq!((&back["people"], &back["reminder"]), (&json!([s.ann.id]), &Value::Null));
    s.bob.put(&format!("/events/{id}/reminder"), json!({ "on": true })).await.ok(409);

    // Leaving the server takes someone off the list.
    comes(&s.bob, &id).await;
    let member = format!("/servers/{}/members/{}", s.id, s.bob.id);
    s.bob.delete(&member).await.ok(204);
    assert_eq!(events(&s.ann, &s.id).await[1]["people"], json!([s.ann.id]));
    s.bob.get(&format!("/servers/{}/events", s.id)).await.ok(404);
    s.bob.put(&path, json!({ "coming": true })).await.ok(404);
}

#[sqlx::test]
async fn only_what_makes_sense_can_be_planned(db: PgPool) {
    let s = Scene::start(db).await;
    let with = |key: &str, value: Value| {
        let mut body = plan(&s.voice, "Raid", 1);
        body[key] = value;
        body
    };
    let group = s.ann.post(&format!("/servers/{}/groups", s.id), json!({ "name": "g" })).await;
    let body = json!({ "name": "x", "kind": "voice", "temporary": {},
        "group_id": group.ok(201)["id"] });
    let made = s.ann.post(&format!("/servers/{}/channels", s.id), body).await.ok(201);
    for bad in [
        with("title", json!(" ")),
        with("title", json!("x".repeat(101))),
        with("words", json!("x".repeat(1001))),
        with("starts_at", json!(in_minutes(-1))),
        with("starts_at", json!("tomorrow")),
        with("ends_at", json!(in_minutes(30))),
        with("channel_id", json!(s.text)),
        with("channel_id", made["id"].clone()),
    ] {
        make(&s.ann, &s.id, bad.clone()).await.ok(400);
    }
    make(&s.ann, &s.id, with("channel_id", json!(Uuid::new_v4()))).await.ok(404);

    // It is over 4 hours after its start, or at its end.
    let id = s.event(1).await;
    move_start(&s.db, &id, -239).await;
    assert_eq!(events(&s.bob, &s.id).await.len(), 1);
    comes(&s.bob, &id).await;
    move_start(&s.db, &id, -241).await;
    assert_eq!(events(&s.bob, &s.id).await.len(), 0);
    s.bob.put(&format!("/events/{id}/answer"), json!({ "coming": false })).await.ok(409);
    s.ann.delete(&format!("/events/{id}")).await.ok(409);
    // And forgotten a day later.
    let count = async || -> i64 {
        null9_server::events::clean_up_once(&s.db).await.unwrap();
        let all = "SELECT count(*) FROM planned_events";
        sqlx::query_scalar(all).fetch_one(&s.db).await.unwrap()
    };
    assert_eq!(count().await, 1);
    move_start(&s.db, &id, -29 * 60).await;
    assert_eq!(count().await, 0);
}

/// Not even that hidden events exist, or when.
#[sqlx::test]
async fn whoever_cannot_see_the_channel_gets_nothing_of_the_event(db: PgPool) {
    let s = Scene::start(db).await;
    let hidden = s.hidden().await;
    let planner = s.server.join(&s.ann, &s.id, "planner").await;
    s.ann.give_role(&s.id, &planner, json!(["make_events"])).await;
    let mut live = connect(&planner).await;
    let mut phone = planner.quiet().await;
    phone.next().await;

    let id = text(&make(&s.ann, &s.id, plan(&hidden, "Surprise", 1)).await.ok(201)["id"]);
    comes(&s.ann, &id).await;
    assert_eq!(events(&planner, &s.id).await.len(), 0);
    // The same answers as for one that does not exist.
    for id in [id.clone(), Uuid::new_v4().to_string()] {
        let path = format!("/events/{id}");
        let answers = [
            planner.put(&format!("{path}/answer"), json!({ "coming": true })).await,
            planner.put(&format!("{path}/reminder"), json!({ "on": true })).await,
            planner.put(&path, plan(&s.voice, "x", 1)).await,
            planner.delete(&path).await,
        ];
        for answer in answers {
            assert_eq!(answer.ok(404)["error"]["message"], "Not found.");
        }
    }
    make(&planner, &s.id, plan(&hidden, "x", 1)).await.ok(404);
    let own = text(&make(&planner, &s.id, plan(&s.voice, "x", 1)).await.ok(201)["id"]);
    planner.put(&format!("/events/{own}"), plan(&hidden, "x", 1)).await.ok(404);
    // Of all that, the live connection only heard of the one they can see.
    assert_eq!(live.next().await["kind"], "planned_events_changed");
    s.ann.say(&s.text, "hello").await;
    assert_eq!(live.next().await["kind"], "message_created");

    // It moves to a channel that they see, and back. Both times their list is out of date.
    let there = s.ann.put(&format!("/events/{id}"), plan(&s.voice, "Surprise", 1)).await.ok(200);
    assert_eq!(live.next().await["kind"], "planned_events_changed");
    assert_eq!(events(&planner, &s.id).await.len(), 2);
    comes(&planner, &id).await;
    live.next_of("planned_events_changed").await;
    let mut back = there.clone();
    back["channel_id"] = json!(hidden);
    back["starts_at"] = json!(in_minutes(90));
    s.ann.put(&format!("/events/{id}"), back).await.ok(200);
    live.next_of("planned_events_changed").await;
    assert_eq!(events(&planner, &s.id).await.len(), 1);

    // They said that they come, but hear of no new time, reminder or end.
    move_start(&s.db, &id, 10).await;
    hears_of_no_notice(&mut live).await;
    s.ann.delete(&format!("/events/{id}")).await.ok(204);
    hears_of_no_notice(&mut live).await;
    // The phone heard of the message at most.
    let heard = tokio::time::timeout(Duration::from_secs(1), phone.next()).await;
    assert!(heard.is_err(), "{heard:?}");
}

#[sqlx::test]
async fn a_reminder_comes_once_also_after_a_restart(db: PgPool) {
    let mut s = Scene::start(db.clone()).await;
    let id = s.event(1).await;
    comes(&s.bob, &id).await;
    let mut live = connect(&s.bob).await;
    let mut others = connect(&s.ann).await;
    hears_of_no_notice(&mut live).await;

    // The server is down when it is due, and nobody is connected at first after that.
    drop(live);
    s.server.stop().await;
    move_start(&db, &id, 14).await;
    s.server = TestServer::start(db.clone()).await;
    let (bob, ann) = (s.bob.on(&s.server), s.ann.on(&s.server));
    let laptop = s.server.sign_in("bob").await;
    tokio::time::sleep(Duration::from_secs(1)).await;
    let mut live = connect(&bob).await;
    let notice = next_notice(&mut live).await;
    assert_eq!((&notice["event_id"], &notice["kind"]), (&json!(id), &json!("reminder")));
    assert_eq!((&notice["title"], &notice["channel_name"]), (&json!("Raid"), &json!("Lounge")));
    assert_eq!((&notice["server_id"], &notice["old_starts_at"]), (&json!(s.id), &Value::Null));

    // Not again, on any device, and not after another restart.
    let mut second = connect(&laptop).await;
    hears_of_no_notice(&mut second).await;
    s.server.stop().await;
    s.server = TestServer::start(db.clone()).await;
    let mut live = connect(&s.bob.on(&s.server)).await;
    hears_of_no_notice(&mut live).await;
    // Whoever does not come hears nothing.
    drop(others);
    others = connect(&ann.on(&s.server)).await;
    hears_of_no_notice(&mut others).await;
}

#[sqlx::test]
async fn every_connected_device_is_reminded_and_a_phone_too(db: PgPool) {
    let s = Scene::start(db).await;
    let id = s.event(1).await;
    comes(&s.bob, &id).await;
    let mut devices = [connect(&s.bob).await, connect(&s.server.sign_in("bob").await).await];
    let mut phone = s.server.sign_in("bob").await.quiet().await;
    assert_eq!(phone.next().await, json!({ "notices": [] }));
    move_start(&s.db, &id, 15).await;
    let [first, second] = &mut devices;
    let mut notice = next_notice(first).await;
    assert_eq!(next_notice(second).await, notice);
    notice.as_object_mut().unwrap().remove("type");
    assert_eq!(phone.next().await, json!({ "notices": [], "events": [notice] }));
    // A phone that comes back gets it again, with the same id.
    let mut phone = s.bob.quiet().await;
    assert_eq!(phone.next().await["events"][0]["id"], notice["id"]);
    s.bob.put("/me/do-not-disturb", json!({ "on": true })).await.ok(204);
    assert_eq!(phone.next().await, json!({ "notices": [] }));
}

#[sqlx::test]
async fn people_can_turn_reminders_off(db: PgPool) {
    let s = Scene::start(db).await;
    let (one, other) = (s.event(1).await, s.event(2).await);
    comes(&s.bob, &one).await;
    comes(&s.bob, &other).await;
    let mut live = connect(&s.bob).await;
    let path = format!("/events/{one}/reminder");
    let shown = s.bob.put(&path, json!({ "on": false })).await.ok(200);
    assert_eq!(shown["reminder"], false);
    assert_eq!(live.next_of("event_reminder_changed").await["event_id"], one);
    move_start(&s.db, &one, 10).await;
    hears_of_no_notice(&mut live).await;

    s.bob.put("/me/event-reminders", json!({ "on": false })).await.ok(204);
    live.next_of("notifications_changed").await;
    assert_eq!(s.bob.get("/me/notifications").await.ok(200)["event_reminders"], false);
    move_start(&s.db, &other, 10).await;
    hears_of_no_notice(&mut live).await;
    s.bob.put("/me/event-reminders", json!({ "on": true })).await.ok(204);
    assert_eq!(next_notice(&mut live).await["event_id"], other);

    // Someone who says yes in the last 15 minutes knows when it is.
    let late = s.event(1).await;
    move_start(&s.db, &late, 10).await;
    comes(&s.bob, &late).await;
    hears_of_no_notice(&mut live).await;
}

#[sqlx::test]
async fn people_who_come_hear_of_a_new_time_and_of_the_end(db: PgPool) {
    let s = Scene::start(db).await;
    let id = s.event(2).await;
    let first = events(&s.ann, &s.id).await[0]["starts_at"].clone();
    comes(&s.bob, &id).await;
    comes(&s.ann, &id).await;
    let path = format!("/events/{id}");
    s.bob.put(&path, plan(&s.voice, "Mine", 1)).await.ok(403);
    s.bob.delete(&path).await.ok(403);

    // Other changes tell nobody.
    let mut body = plan(&s.voice, "Big raid", 2);
    body["starts_at"] = first.clone();
    let shown = s.ann.put(&path, body.clone()).await.ok(200);
    assert_eq!((&shown["title"], &shown["old_starts_at"]), (&json!("Big raid"), &Value::Null));
    // Bob is away, and it moves twice. He knows only the first time.
    for minutes in [180, 240] {
        body["starts_at"] = json!(in_minutes(minutes));
        s.ann.put(&path, body.clone()).await.ok(200);
    }
    let shown = events(&s.bob, &s.id).await.remove(0);
    assert_eq!(
        (&shown["starts_at"], &shown["people"]),
        (&body["starts_at"], &json!([s.bob.id, s.ann.id]))
    );
    let mut live = connect(&s.bob).await;
    let notice = next_notice(&mut live).await;
    assert_eq!((&notice["kind"], &notice["title"]), (&json!("moved"), &json!("Big raid")));
    assert_eq!((&notice["old_starts_at"], &notice["starts_at"]), (&first, &body["starts_at"]));
    hears_of_no_notice(&mut live).await;

    // Whoever does it is not told.
    let mut annas = connect(&s.ann).await;
    s.ann.delete(&path).await.ok(204);
    assert_eq!(next_notice(&mut live).await["kind"], "called_off");
    hears_of_no_notice(&mut annas).await;
    let shown = events(&s.bob, &s.id).await.remove(0);
    assert_eq!((&shown["called_off"], &shown["called_off_by"]), (&json!(true), &json!(s.ann.id)));
    // That is final, and it leaves the page after a day.
    s.ann.put(&path, body).await.ok(409);
    s.bob.put(&format!("{path}/answer"), json!({ "coming": false })).await.ok(409);
    sqlx::query("UPDATE planned_events SET called_off_at = now() - interval '25 hours'")
        .execute(&s.db)
        .await
        .unwrap();
    assert_eq!(events(&s.bob, &s.id).await.len(), 0);
}

#[sqlx::test]
async fn whoever_may_plan_can_change_the_events_of_others(db: PgPool) {
    let s = Scene::start(db).await;
    let role = s.ann.give_role(&s.id, &s.bob, json!(["make_events"])).await;
    let anns = s.event(1).await;
    let own = text(&make(&s.bob, &s.id, plan(&s.voice, "Bob's", 1)).await.ok(201)["id"]);
    s.bob.put(&format!("/events/{anns}"), plan(&s.voice, "Raid", 3)).await.ok(200);
    s.bob.put(&format!("/events/{own}"), plan(&s.voice, "Bob's", 3)).await.ok(200);

    // Whoever planned one keeps it, but not during a timeout.
    s.ann.delete(&format!("/servers/{}/roles/{role}", s.id)).await.ok(204);
    s.bob.delete(&format!("/events/{anns}")).await.ok(403);
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    comes(&s.bob, &own).await;
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    s.bob.delete(&format!("/events/{own}")).await.ok(403);
    s.bob.put(&format!("/events/{anns}/answer"), json!({ "coming": true })).await.ok(403);
    s.bob.put(&format!("/events/{own}/answer"), json!({ "coming": false })).await.ok(200);
    s.ann.delete(&timeout).await.ok(204);
    s.ann.delete(&format!("/events/{own}")).await.ok(204);

    // The log has only what they did to each other's, and not what those are called.
    let log = s.ann.get(&format!("/servers/{}/log", s.id)).await.ok(200);
    let entries = log["entries"].as_array().unwrap().iter();
    let about: Vec<_> = entries
        .filter(|e| text(&e["action"]).starts_with("event_"))
        .map(|e| (&e["action"], &e["actor_id"], &e["user_id"], &e["channel_id"]))
        .collect();
    let (ann, bob, voice) = (json!(s.ann.id), json!(s.bob.id), json!(s.voice));
    let (changed, off) = (json!("event_changed"), json!("event_called_off"));
    assert_eq!(about, [(&off, &ann, &bob, &voice), (&changed, &bob, &ann, &voice)]);
    assert!(!log.to_string().contains("Raid"), "{log}");
}

#[sqlx::test]
async fn a_lost_view_holds_back_what_was_waiting(db: PgPool) {
    let s = Scene::start(db).await;
    let id = s.event(1).await;
    comes(&s.bob, &id).await;
    s.hide_voice(true).await;
    move_start(&s.db, &id, 10).await;
    let mut live = connect(&s.bob).await;
    hears_of_no_notice(&mut live).await;
    let mut phone = s.bob.quiet().await;
    assert_eq!(phone.next().await, json!({ "notices": [] }));

    // It is not lost: they hear of it once they can see the channel again.
    drop(live);
    s.hide_voice(false).await;
    let mut live = connect(&s.bob).await;
    assert_eq!(next_notice(&mut live).await["kind"], "reminder");
}

#[sqlx::test]
async fn a_deleted_hidden_channel_does_not_show_that_it_had_events(db: PgPool) {
    let s = Scene::start(db).await;
    let seq = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200)["seq"].clone();
    let hidden = s.hidden().await;
    make(&s.ann, &s.id, plan(&hidden, "Surprise", 1)).await.ok(201);
    s.ann.delete(&format!("/channels/{hidden}")).await.ok(204);
    s.ann.say(&s.text, "hello").await;

    let mut live = s.bob.live(json!({ &s.id: seq })).await;
    let mut kinds = vec![];
    while kinds.last().is_none_or(|kind| kind != "message_created") {
        let message = live.next().await;
        if message["type"] == "event" {
            kinds.push(text(&message["kind"]));
        }
    }
    assert!(kinds.contains(&"channels_changed".to_string()), "{kinds:?}");
    assert!(!kinds.contains(&"planned_events_changed".to_string()), "{kinds:?}");
}

#[sqlx::test]
async fn a_phone_hears_that_an_event_is_back_at_its_old_time(db: PgPool) {
    let s = Scene::start(db).await;
    let id = s.event(2).await;
    comes(&s.bob, &id).await;
    let mut phone = s.bob.quiet().await;
    phone.next().await;
    let path = format!("/events/{id}");
    let first = events(&s.ann, &s.id).await.remove(0);
    let mut later = first.clone();
    later["starts_at"] = json!(in_minutes(240));
    s.ann.put(&path, later.clone()).await.ok(200);
    assert_eq!(phone.next().await["events"][0]["starts_at"], later["starts_at"]);
    s.ann.put(&path, first.clone()).await.ok(200);
    let notice = phone.next().await["events"][0].clone();
    assert_eq!(notice["kind"], "moved");
    assert_eq!(
        (&notice["old_starts_at"], &notice["starts_at"]),
        (&later["starts_at"], &first["starts_at"])
    );
}

#[sqlx::test]
async fn a_reminder_does_not_replace_the_news_of_the_end(db: PgPool) {
    let s = Scene::start(db).await;
    let id = s.event(1).await;
    comes(&s.bob, &id).await;
    // Due in a moment, while someone is calling it off.
    sqlx::query("UPDATE planned_events SET starts_at = now() + interval '15 minutes 3 seconds'")
        .execute(&s.db)
        .await
        .unwrap();
    let mut tx = s.db.begin().await.unwrap();
    for change in [
        "UPDATE planned_events SET called_off_at = now()",
        "INSERT INTO event_notices (event_id, user_id, id, kind)
         SELECT event_id, user_id, gen_random_uuid(), 'called_off' FROM event_people",
    ] {
        sqlx::query(change).execute(&mut *tx).await.unwrap();
    }
    tokio::time::sleep(Duration::from_secs(9)).await;
    tx.commit().await.unwrap();
    // Longer than the server takes to look for people to remind.
    tokio::time::sleep(Duration::from_secs(6)).await;
    let mut live = connect(&s.bob).await;
    assert_eq!(next_notice(&mut live).await["kind"], "called_off");
}

#[sqlx::test]
async fn a_reminder_is_no_news_once_the_event_is_later(db: PgPool) {
    let s = Scene::start(db).await;
    let id = s.event(1).await;
    comes(&s.ann, &id).await;
    let mut live = connect(&s.ann).await;
    move_start(&s.db, &id, 10).await;
    assert_eq!(next_notice(&mut live).await["kind"], "reminder");
    // Whoever moves it gets no notice that takes the place of the reminder.
    let later = plan(&s.voice, "Raid", 3);
    s.ann.put(&format!("/events/{id}"), later).await.ok(200);
    assert_eq!(s.ann.quiet().await.next().await, json!({ "notices": [] }));
}

/// An event of so many hours, posted in the text channel.
async fn posted(s: &Scene, channel: &str, hours: i64) -> Value {
    let mut plan = plan(channel, "Raid", hours);
    plan["post_in"] = json!(s.text);
    make(&s.ann, &s.id, plan).await.ok(201)
}

/// Whether the text channel says that something in it is unread.
async fn unread(who: &Client, s: &Scene) -> Value {
    let details = who.get(&format!("/servers/{}", s.id)).await.ok(200);
    let channels = details["channels"].as_array().unwrap();
    channels.iter().find(|c| c["id"] == s.text.as_str()).unwrap()["unread"].clone()
}

#[sqlx::test]
async fn an_event_is_posted_among_the_messages(db: PgPool) {
    let s = Scene::start(db).await;
    let before = s.ann.say(&s.text, "before").await;
    let mut live = connect(&s.bob).await;
    let made = posted(&s, &s.voice, 5).await;
    live.next_of("planned_events_changed").await;
    let after = s.ann.say(&s.text, "after").await;
    let seq = made["post"]["seq"].as_i64().unwrap();
    assert!(before["seq"].as_i64().unwrap() < seq && seq < after["seq"].as_i64().unwrap());
    assert_eq!(made["post"]["channel_id"], s.text.as_str());

    let seen = events(&s.bob, &s.id).await.remove(0);
    let post = json!({ "channel_id": s.text, "seq": seq, "may_remove": false });
    assert_eq!(seen["post"], post);
    // Only the messages. The app adds the events that it was given.
    assert_eq!(unread(&s.bob, &s).await, 2);
    let read = format!("/channels/{}/read", s.text);
    s.bob.put(&read, json!({ "seq": seq })).await.ok(204);
    assert_eq!(unread(&s.bob, &s).await, 1);

    // A change keeps its place, and makes nothing unread again.
    let path = format!("/events/{}", text(&made["id"]));
    let changed = s.ann.put(&path, plan(&s.voice, "Raid 2", 6)).await.ok(200);
    assert_eq!(changed["post"]["seq"], seq);
    let mut same = plan(&s.voice, "Raid 3", 6);
    same["post_in"] = json!(s.text);
    let changed = s.ann.put(&path, same).await.ok(200);
    assert_eq!(changed["post"]["seq"], seq);
    let mut nobody = plan(&s.voice, "Raid 3", 6);
    nobody["post_in"] = Value::Null;
    assert_eq!(s.ann.put(&path, nobody).await.ok(200)["post"], Value::Null);
    let mut again = plan(&s.voice, "Raid 3", 6);
    again["post_in"] = json!(s.text);
    let changed = s.ann.put(&path, again).await.ok(200);
    assert!(changed["post"]["seq"].as_i64().unwrap() > after["seq"].as_i64().unwrap());

    // The event outlives the channel that it was posted in.
    s.ann.delete(&format!("/channels/{}", s.text)).await.ok(204);
    assert_eq!(events(&s.bob, &s.id).await[0]["post"], Value::Null);
}

#[sqlx::test]
async fn posting_an_event_needs_what_writing_there_needs(db: PgPool) {
    let s = Scene::start(db).await;
    s.ann.give_role(&s.id, &s.bob, json!(["make_events"])).await;
    let in_channel = |channel: &str| {
        let mut plan = plan(&s.voice, "Raid", 5);
        plan["post_in"] = json!(channel);
        plan
    };
    make(&s.bob, &s.id, in_channel(&s.voice)).await.ok(400);
    make(&s.bob, &s.id, in_channel(&s.hidden().await)).await.ok(404);
    make(&s.bob, &s.id, in_channel(&Uuid::new_v4().to_string())).await.ok(404);
    let (_, elsewhere) = s.ann.create_server().await;
    make(&s.bob, &s.id, in_channel(&elsewhere)).await.ok(404);

    let slow = json!({ "slow_mode_seconds": 60 });
    s.ann.patch(&format!("/channels/{}", s.text), slow).await.ok(204);
    make(&s.bob, &s.id, in_channel(&s.text)).await.ok(201);
    make(&s.bob, &s.id, in_channel(&s.text)).await.ok(429);

    let path = format!("/channels/{}/overrides/members/{}", s.text, s.bob.id);
    s.ann.put(&path, json!({ "deny": ["send_messages"] })).await.ok(204);
    make(&s.bob, &s.id, in_channel(&s.text)).await.ok(403);
    let own = text(&make(&s.bob, &s.id, plan(&s.voice, "x", 5)).await.ok(201)["id"]);
    s.bob.put(&format!("/events/{own}"), in_channel(&s.text)).await.ok(403);
    assert_eq!(events(&s.ann, &s.id).await.len(), 2);
}

#[sqlx::test]
async fn whoever_manages_messages_can_take_a_post_away(db: PgPool) {
    let s = Scene::start(db).await;
    let made = posted(&s, &s.voice, 5).await;
    let path = format!("/events/{}/post", text(&made["id"]));
    s.bob.delete(&path).await.ok(403);
    s.ann.give_role(&s.id, &s.bob, json!(["manage_messages"])).await;
    let seen = events(&s.bob, &s.id).await.remove(0);
    assert_eq!((&seen["post"]["may_remove"], &seen["may_change"]), (&json!(true), &json!(false)));
    // Not for one that they can't see.
    s.hide_voice(true).await;
    s.bob.delete(&path).await.ok(404);
    s.hide_voice(false).await;
    let mut live = connect(&s.ann).await;
    s.bob.delete(&path).await.ok(204);
    live.next_of("planned_events_changed").await;
    assert_eq!(events(&s.ann, &s.id).await[0]["post"], Value::Null);
    s.bob.delete(&path).await.ok(404);
    let log = s.ann.get(&format!("/servers/{}/log", s.id)).await.ok(200);
    assert!(log.to_string().contains("event_post_removed"), "{log}");
}

/// Someone who can read the text channel, but not see the event's voice channel, must not even
/// learn that a hidden event exists.
#[sqlx::test]
async fn a_post_gives_nothing_to_those_who_cannot_see_the_event(db: PgPool) {
    let s = Scene::start(db).await;
    let hidden = s.hidden().await;
    let mut live = connect(&s.bob).await;
    let everything = json!({ "level": "all" });
    s.bob.put(&format!("/channels/{}/notifications", s.text), everything).await.ok(204);
    live.next_of("notifications_changed").await;
    let mut phone = s.bob.quiet().await;
    phone.next().await;

    let made = posted(&s, &hidden, 5).await;
    let id = text(&made["id"]);
    comes(&s.ann, &id).await;

    // No card, no message and no gap that the server speaks of.
    assert_eq!(events(&s.bob, &s.id).await.len(), 0);
    let page = s.bob.get(&format!("/channels/{}/messages", s.text)).await.ok(200);
    assert_eq!(page, json!({ "messages": [], "has_more": false }));
    // No unread sign.
    assert_eq!(unread(&s.bob, &s).await, 0);
    // Nothing in the search or the pins.
    let query = json!({ "query": "Raid" });
    let found = s.bob.post(&format!("/servers/{}/search", s.id), query).await.ok(200);
    assert_eq!(found["messages"], json!([]));
    let pins = s.bob.get(&format!("/channels/{}/pins", s.text)).await.ok(200);
    assert!(!pins.to_string().contains(&id), "{pins}");
    s.ann.put(&format!("/messages/{id}/pin"), json!({})).await.ok(404);
    // No request about it says that it is there.
    s.bob.delete(&format!("/events/{id}/post")).await.ok(404);
    // No live update and no notification: the next that they hear of is the message.
    s.ann.say(&s.text, "hello").await;
    let heard = live.next_of("message_created").await;
    assert!(!heard.to_string().contains(&id), "{heard}");
    let notices = phone.next().await;
    assert!(!notices.to_string().contains("Raid"), "{notices}");

    // It goes and comes with the sight of the voice channel, and with the event.
    let path = format!("/events/{id}");
    s.ann.put(&path, plan(&s.voice, "Raid", 5)).await.ok(200);
    live.next_of("planned_events_changed").await;
    assert_eq!(events(&s.bob, &s.id).await[0]["post"]["channel_id"], s.text.as_str());
    s.hide_voice(true).await;
    live.next_of("access_changed").await;
    assert_eq!(events(&s.bob, &s.id).await.len(), 0);
    s.hide_voice(false).await;
    live.next_of("access_changed").await;
    assert_eq!(events(&s.bob, &s.id).await[0]["post"]["channel_id"], s.text.as_str());
    s.ann.put(&path, plan(&hidden, "Raid", 5)).await.ok(200);
    live.next_of("planned_events_changed").await;
    assert_eq!(events(&s.bob, &s.id).await.len(), 0);
}

/// Seeing the event is not enough to hear of the text channel it was posted in.
#[sqlx::test]
async fn a_post_does_not_name_a_text_channel_that_someone_cannot_see(db: PgPool) {
    let s = Scene::start(db).await;
    let made = posted(&s, &s.voice, 5).await;
    let path = format!("/channels/{}/overrides/members/{}", s.text, s.bob.id);
    s.ann.put(&path, json!({ "deny": ["view_channel"] })).await.ok(204);
    let seen = events(&s.bob, &s.id).await.remove(0);
    assert_eq!((&seen["id"], &seen["post"]), (&made["id"], &Value::Null));
    s.bob.delete(&format!("/events/{}/post", text(&made["id"]))).await.ok(404);
}
