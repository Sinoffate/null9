//! Streams that people plan: events with a mark, which anyone who may stream can make.

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, Live, Reply, text},
    free_times::ask,
    planned::{
        Scene, comes, connect, events, hears_of_no_notice, in_minutes, make, move_start,
        next_notice, plan,
    },
};

fn stream_plan(channel: &str, title: &str, hours: i64) -> Value {
    let mut body = plan(channel, title, hours);
    body["is_stream"] = json!(true);
    body
}

/// Bob plans to stream in the lounge.
async fn planned(s: &Scene, title: &str, hours: i64) -> String {
    text(&make(&s.bob, &s.id, stream_plan(&s.voice, title, hours)).await.ok(201)["id"])
}

async fn go_live(who: &Client, channel: &str, tell_followers: bool) -> Value {
    let body =
        json!({ "title": "Live", "nonce": Uuid::new_v4(), "tell_followers": tell_followers });
    who.post(&format!("/channels/{channel}/streams"), body).await.ok(201)
}

async fn end(who: &Client, stream: &Value) {
    let path = format!("/streams/{}/end", text(&stream["id"]));
    who.post(&path, Value::Null).await.ok(204);
}

async fn follow(from: &Client, to: &Client) {
    from.put(&format!("/me/stream-follows/{}", to.id), Value::Null).await.ok(204);
}

/// What this person may not or may do in the lounge, whatever their roles say.
async fn set_in_voice(s: &Scene, who: &Client, rule: Value) {
    let path = format!("/channels/{}/overrides/members/{}", s.voice, who.id);
    s.ann.put(&path, rule).await.ok(204);
}

/// Everything that a live connection hears of one's streams and events, until a message that
/// is sent now. Notices of events can come after that message: wait for one with `next_notice`.
async fn heard(s: &Scene, live: &mut Live) -> Vec<String> {
    let last = s.ann.say(&s.text, "that was all").await;
    let mut kinds = vec![];
    loop {
        let message = live.next().await;
        if message["message"]["id"] == last["id"] {
            return kinds;
        }
        match message["type"].as_str().unwrap() {
            "event_notice" => kinds.push(text(&message["kind"])),
            "stream_started" => kinds.push("stream_started".to_string()),
            _ => {}
        }
    }
}

async fn hears(live: &mut Live, kind: &str) {
    while live.next().await["type"] != kind {}
}

async fn second_voice(s: &Scene) -> String {
    let body = json!({ "name": "Stage", "kind": "voice" });
    text(&s.ann.post(&format!("/servers/{}/channels", s.id), body).await.ok(201)["id"])
}

async fn call_off(who: &Client, event: &str) -> Reply {
    who.delete(&format!("/events/{event}")).await
}

#[sqlx::test]
async fn whoever_may_stream_plans_their_own(db: PgPool) {
    let s = Scene::start(db).await;
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_stream_plans"], true);

    // Other events still need make_events, also when an app says that it is no stream.
    make(&s.bob, &s.id, plan(&s.voice, "Raid", 1)).await.ok(403);
    let mut body = plan(&s.voice, "Raid", 1);
    body["is_stream"] = json!(false);
    make(&s.bob, &s.id, body).await.ok(403);

    let mut body = stream_plan(&s.voice, "Speedrun", 2);
    body["nonce"] = json!(Uuid::new_v4());
    let made = make(&s.bob, &s.id, body.clone()).await.ok(201);
    assert_eq!((&made["is_stream"], &made["may_change"]), (&json!(true), &json!(true)));
    assert_eq!(make(&s.bob, &s.id, body).await.ok(200)["id"], made["id"]);
    let raid = make(&s.ann, &s.id, plan(&s.voice, "Raid", 1)).await.ok(201);
    assert_eq!(raid["is_stream"], false);

    // They change only their own.
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    assert_eq!(events(&cat, &s.id).await[1]["may_change"], false);
    let path = format!("/events/{}", text(&made["id"]));
    cat.put(&path, plan(&s.voice, "Mine", 3)).await.ok(403);
    call_off(&cat, &text(&made["id"])).await.ok(403);
    let raids = format!("/events/{}", text(&raid["id"]));
    s.bob.put(&raids, plan(&s.voice, "Mine", 3)).await.ok(403);
    // It stays a stream.
    let changed = s.bob.put(&path, plan(&s.voice, "Marathon", 3)).await.ok(200);
    assert_eq!((&changed["is_stream"], &changed["title"]), (&json!(true), &json!("Marathon")));
    // Whoever may make events may change it too, but that doesn't make them its streamer.
    s.ann.put(&path, plan(&s.voice, "Marathon!", 3)).await.ok(200);
    s.ann.give_role(&s.id, &cat, json!(["make_events"])).await;
    call_off(&cat, &text(&made["id"])).await.ok(204);
}

#[sqlx::test]
async fn planning_a_stream_needs_the_right_to_stream_there(db: PgPool) {
    let s = Scene::start(db).await;
    let id = planned(&s, "Speedrun", 2).await;
    let path = format!("/events/{id}");
    set_in_voice(&s, &s.bob, json!({ "deny": ["start_streams"], "knows_parts": true })).await;
    make(&s.bob, &s.id, stream_plan(&s.voice, "x", 1)).await.ok(403);
    // Without the right they can't go on writing here, but they can call it off.
    s.bob.put(&path, plan(&s.voice, "x", 2)).await.ok(403);

    // A stream only goes where the one who streams may do so, whoever moves it.
    let other = second_voice(&s).await;
    s.bob.put(&path, plan(&other, "Speedrun", 2)).await.ok(200);
    s.bob.put(&path, plan(&s.voice, "Speedrun", 2)).await.ok(403);
    s.ann.put(&path, plan(&s.voice, "Speedrun", 2)).await.ok(403);
    let hidden = s.hidden().await;
    s.ann.put(&path, plan(&hidden, "Speedrun", 2)).await.ok(403);
    s.bob.put(&path, plan(&hidden, "Speedrun", 2)).await.ok(404);
    make(&s.bob, &s.id, stream_plan(&hidden, "x", 1)).await.ok(404);
    set_in_voice(&s, &s.bob, json!({ "deny": [], "knows_parts": true })).await;
    make(&s.bob, &s.id, stream_plan(&s.text, "x", 1)).await.ok(400);
    let mut body = stream_plan(&s.voice, "x", 1);
    body["ends_at"] = json!(in_minutes(120));
    make(&s.bob, &s.id, body).await.ok(400);

    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    make(&s.bob, &s.id, stream_plan(&s.voice, "x", 1)).await.ok(403);
    s.ann.delete(&timeout).await.ok(204);
    call_off(&s.bob, &id).await.ok(204);
}

/// Such as a locked channel that people see but may not join.
#[sqlx::test]
async fn nobody_plans_a_stream_that_they_could_not_start(db: PgPool) {
    let s = Scene::start(db).await;
    let other = second_voice(&s).await;
    let elsewhere = stream_plan(&other, "Speedrun", 2);
    let id = text(&make(&s.bob, &s.id, elsewhere).await.ok(201)["id"]);
    let path = format!("/events/{id}");
    for missing in ["connect", "share_screen"] {
        set_in_voice(&s, &s.bob, json!({ "deny": [missing], "knows_parts": true })).await;
        make(&s.bob, &s.id, stream_plan(&s.voice, "x", 1)).await.ok(403);
        s.bob.put(&path, plan(&s.voice, "Speedrun", 2)).await.ok(403);
        s.ann.put(&path, plan(&s.voice, "Speedrun", 2)).await.ok(403);
    }
    set_in_voice(&s, &s.bob, json!({ "deny": [], "knows_parts": true })).await;
    s.ann.put(&path, plan(&s.voice, "Speedrun", 2)).await.ok(200);
}

/// That puts people down as coming, which only those who make events may do.
#[sqlx::test]
async fn a_stream_is_not_planned_from_a_message(db: PgPool) {
    let s = Scene::start(db).await;
    let asked = ask(&s.ann, &s.text).await;
    let mut body = stream_plan(&s.voice, "Speedrun", 1);
    body["from_message"] = json!(asked);
    make(&s.bob, &s.id, body).await.ok(400);
}

#[sqlx::test]
async fn each_person_has_up_to_five(db: PgPool) {
    let s = Scene::start(db).await;
    let first = planned(&s, "1", 1).await;
    for n in 2..=5 {
        planned(&s, &n.to_string(), n).await;
    }
    make(&s.bob, &s.id, stream_plan(&s.voice, "6", 6)).await.ok(409);
    // Those of others don't count, and neither do other events.
    make(&s.ann, &s.id, stream_plan(&s.voice, "Ann's", 1)).await.ok(201);
    s.ann.give_role(&s.id, &s.bob, json!(["make_events"])).await;
    make(&s.bob, &s.id, plan(&s.voice, "Raid", 1)).await.ok(201);
    make(&s.bob, &s.id, stream_plan(&s.voice, "6", 6)).await.ok(409);
    call_off(&s.bob, &first).await.ok(204);
    planned(&s, "6", 6).await;
}

/// Otherwise people who may only stream could keep others from making events.
#[sqlx::test]
async fn streams_take_no_room_from_other_events(db: PgPool) {
    let s = Scene::start(db).await;
    planned(&s, "Speedrun", 1).await;
    sqlx::query(
        "INSERT INTO planned_events
             (id, server_id, channel_id, nonce, title, words, starts_at, streamer_id)
         SELECT gen_random_uuid(), server_id, channel_id, gen_random_uuid(), '', '', starts_at,
             streamer_id FROM planned_events, generate_series(1, 99)",
    )
    .execute(&s.db)
    .await
    .unwrap();
    make(&s.ann, &s.id, plan(&s.voice, "Raid", 1)).await.ok(201);
    make(&s.ann, &s.id, stream_plan(&s.voice, "Ann's", 1)).await.ok(409);
}

#[sqlx::test]
async fn only_people_who_see_the_channel_see_the_plan(db: PgPool) {
    let s = Scene::start(db).await;
    let hidden = s.hidden().await;
    let id = text(&make(&s.ann, &s.id, stream_plan(&hidden, "Surprise", 1)).await.ok(201)["id"]);
    assert_eq!(events(&s.bob, &s.id).await.len(), 0);
    s.bob.put(&format!("/events/{id}/answer"), json!({ "coming": true })).await.ok(404);

    // Someone who loses sight of it hears nothing of the start.
    let id = text(&make(&s.ann, &s.id, stream_plan(&s.voice, "Open", 1)).await.ok(201)["id"]);
    comes(&s.bob, &id).await;
    let mut live = connect(&s.bob).await;
    s.hide_voice(true).await;
    go_live(&s.ann, &s.voice, false).await;
    assert_eq!(heard(&s, &mut live).await, [""; 0]);
    assert_eq!(s.bob.quiet().await.next().await, json!({ "notices": [] }));
}

#[sqlx::test]
async fn those_who_asked_are_told_once_when_it_starts_early(db: PgPool) {
    let s = Scene::start(db).await;
    let id = planned(&s, "Speedrun", 1).await;
    let later = planned(&s, "Tomorrow", 24).await;
    comes(&s.ann, &id).await;
    comes(&s.ann, &later).await;
    comes(&s.bob, &id).await;
    let quiet = s.server.join(&s.ann, &s.id, "cat").await;
    comes(&quiet, &id).await;
    quiet.put(&format!("/events/{id}/reminder"), json!({ "on": false })).await.ok(200);
    let (mut anns, mut bobs) = (connect(&s.ann).await, connect(&s.bob).await);
    let mut quiets = connect(&quiet).await;

    // More than an hour early is something else.
    move_start(&s.db, &id, 62).await;
    let other = go_live(&s.bob, &s.voice, false).await;
    assert_eq!(heard(&s, &mut anns).await, [""; 0]);
    end(&s.bob, &other).await;

    move_start(&s.db, &id, 50).await;
    // Neither someone else's stream nor one in another channel is the planned one.
    let anns_own = go_live(&s.ann, &s.voice, false).await;
    end(&s.ann, &anns_own).await;
    let elsewhere = second_voice(&s).await;
    go_live(&s.bob, &elsewhere, false).await;
    assert_eq!(heard(&s, &mut anns).await, [""; 0]);

    let stream = go_live(&s.bob, &s.voice, false).await;
    let notice = next_notice(&mut anns).await;
    assert_eq!((&notice["kind"], &notice["event_id"]), (&json!("started"), &json!(id)));
    assert_eq!((&notice["stream_id"], &notice["title"]), (&stream["id"], &json!("Speedrun")));
    // The plan has done its work, and the others stay.
    let left = events(&s.ann, &s.id).await;
    assert_eq!((left.len(), &left[0]["id"]), (1, &json!(later)));
    // Not a second time, no reminder either, and nothing for whoever streams or wants none.
    end(&s.bob, &stream).await;
    go_live(&s.bob, &s.voice, false).await;
    move_start(&s.db, &id, 10).await;
    hears_of_no_notice(&mut anns).await;
    assert_eq!(heard(&s, &mut bobs).await, [""; 0]);
    assert_eq!(heard(&s, &mut quiets).await, [""; 0]);
}

#[sqlx::test]
async fn a_reminder_comes_before_and_a_notice_at_the_start(db: PgPool) {
    let s = Scene::start(db).await;
    let id = planned(&s, "Speedrun", 2).await;
    comes(&s.ann, &id).await;
    let mut live = connect(&s.ann).await;
    move_start(&s.db, &id, 14).await;
    let notice = next_notice(&mut live).await;
    assert_eq!((&notice["kind"], &notice["streamer_name"]), (&json!("reminder"), &json!("bob")));
    assert!(notice.get("stream_id").is_none(), "{notice}");
    // It is late, but within the hour.
    move_start(&s.db, &id, -50).await;
    go_live(&s.bob, &s.voice, false).await;
    assert_eq!(next_notice(&mut live).await["kind"], "started");
}

/// They began something else long before, and went on.
#[sqlx::test]
async fn a_stream_that_runs_already_counts_at_the_planned_time(db: PgPool) {
    let s = Scene::start(db).await;
    let id = planned(&s, "Speedrun", 2).await;
    comes(&s.ann, &id).await;
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    comes(&cat, &id).await;
    follow(&cat, &s.bob).await;
    let (mut anns, mut cats) = (connect(&s.ann).await, connect(&cat).await);
    let stream = go_live(&s.bob, &s.voice, true).await;
    hears(&mut cats, "stream_started").await;
    hears_of_no_notice(&mut anns).await;
    move_start(&s.db, &id, 0).await;
    let notice = next_notice(&mut anns).await;
    assert_eq!((&notice["kind"], &notice["stream_id"]), (&json!("started"), &stream["id"]));
    // Cat was told of this very stream when it began.
    assert_eq!(heard(&s, &mut cats).await, [""; 0]);
}

/// They share something else first, and say so.
#[sqlx::test]
async fn a_stream_can_be_another_one_than_the_planned_one(db: PgPool) {
    let s = Scene::start(db).await;
    let id = planned(&s, "Speedrun", 1).await;
    comes(&s.ann, &id).await;
    move_start(&s.db, &id, 30).await;
    let mut live = connect(&s.ann).await;
    let path = format!("/channels/{}/streams", s.voice);
    let body = json!({ "title": "A test", "nonce": Uuid::new_v4(), "is_planned": false });
    let other = s.bob.post(&path, body).await.ok(201);
    assert_eq!(heard(&s, &mut live).await, [""; 0]);
    // Not when the time comes while it still runs, either.
    move_start(&s.db, &id, 0).await;
    hears_of_no_notice(&mut live).await;
    assert_eq!(events(&s.ann, &s.id).await.len(), 1);

    end(&s.bob, &other).await;
    let stream = go_live(&s.bob, &s.voice, false).await;
    assert_eq!(next_notice(&mut live).await["stream_id"], stream["id"]);
}

#[sqlx::test]
async fn a_follower_who_asked_is_not_told_twice(db: PgPool) {
    let s = Scene::start(db).await;
    let id = planned(&s, "Speedrun", 1).await;
    let [both, follows, no_reminder] = [
        s.server.join(&s.ann, &s.id, "both").await,
        s.server.join(&s.ann, &s.id, "follows").await,
        s.server.join(&s.ann, &s.id, "noreminder").await,
    ];
    for person in [&both, &follows, &no_reminder] {
        follow(person, &s.bob).await;
    }
    comes(&both, &id).await;
    comes(&no_reminder, &id).await;
    let path = format!("/events/{id}/reminder");
    no_reminder.put(&path, json!({ "on": false })).await.ok(200);
    let mut lives = [connect(&both).await, connect(&follows).await, connect(&no_reminder).await];
    let first = go_live(&s.bob, &s.voice, true).await;
    hears(&mut lives[1], "stream_started").await;
    // Waits for it, because a message can be faster than a notice.
    assert_eq!(next_notice(&mut lives[0]).await["kind"], "started");
    assert_eq!(heard(&s, &mut lives[0]).await, [""; 0]);
    assert_eq!(heard(&s, &mut lives[2]).await, ["stream_started"]);
    // On a phone it is there once as well.
    let mut phone = both.open("/me/notifications/live?streams=true").await;
    let shown = phone.next().await;
    assert_eq!(shown["events"].as_array().unwrap().len(), 1);
    assert!(
        shown["notices"].as_array().unwrap().iter().all(|n| n["is_stream"].is_null()),
        "{shown}"
    );

    // When it breaks off and starts again, that is no news for any of them.
    end(&s.bob, &first).await;
    go_live(&s.bob, &s.voice, true).await;
    s.ann.say(&s.text, "wait").await;
    tokio::time::sleep(std::time::Duration::from_secs(1)).await;
    for live in &mut lives {
        assert_eq!(heard(&s, live).await, [""; 0]);
    }
}

#[sqlx::test]
async fn a_phone_shows_the_start_while_the_stream_runs(db: PgPool) {
    let s = Scene::start(db).await;
    let ids = [planned(&s, "One", 1).await, planned(&s, "Two", 3).await];
    comes(&s.ann, &ids[0]).await;
    comes(&s.ann, &ids[1]).await;
    let mut phone = s.ann.quiet().await;
    phone.next().await;
    let stream = go_live(&s.bob, &s.voice, false).await;
    assert_eq!(phone.next().await["events"][0]["stream_id"], stream["id"]);
    end(&s.bob, &stream).await;
    assert_eq!(phone.next().await, json!({ "notices": [] }));

    // Someone who opened it on another device needs it no more.
    move_start(&s.db, &ids[1], 5).await;
    let stream = go_live(&s.bob, &s.voice, false).await;
    assert_eq!(phone.next().await["events"][0]["stream_id"], stream["id"]);
    let read = json!({ "seq": stream["seq"] });
    s.ann.put(&format!("/channels/{}/read", s.voice), read).await.ok(204);
    assert_eq!(phone.next().await, json!({ "notices": [] }));
}

#[sqlx::test]
async fn a_plan_without_a_stream_goes_away_without_a_word(db: PgPool) {
    let s = Scene::start(db).await;
    let id = planned(&s, "Speedrun", 1).await;
    comes(&s.ann, &id).await;
    move_start(&s.db, &id, -59).await;
    assert_eq!(events(&s.ann, &s.id).await.len(), 1);
    let mut live = connect(&s.ann).await;
    move_start(&s.db, &id, -61).await;
    assert_eq!(events(&s.ann, &s.id).await.len(), 0);
    go_live(&s.bob, &s.voice, false).await;
    hears_of_no_notice(&mut live).await;
    call_off(&s.bob, &id).await.ok(409);
    // It is forgotten a day after that.
    let count = async || -> i64 {
        null9_server::events::clean_up_once(&s.db).await.unwrap();
        let all = "SELECT count(*) FROM planned_events";
        sqlx::query_scalar(all).fetch_one(&s.db).await.unwrap()
    };
    move_start(&s.db, &id, -24 * 60).await;
    assert_eq!(count().await, 1);
    move_start(&s.db, &id, -26 * 60).await;
    assert_eq!(count().await, 0);
}

/// An event can go on without whoever planned it, but a stream can't.
#[sqlx::test]
async fn plans_go_with_the_one_who_would_stream(db: PgPool) {
    let s = Scene::start(db).await;
    planned(&s, "Speedrun", 1).await;
    s.ann.give_role(&s.id, &s.bob, json!(["make_events"])).await;
    make(&s.bob, &s.id, plan(&s.voice, "Raid", 1)).await.ok(201);
    s.ann.delete(&format!("/servers/{}/members/{}", s.id, s.bob.id)).await.ok(204);
    let left = events(&s.ann, &s.id).await;
    assert_eq!((left.len(), &left[0]["title"]), (1, &json!("Raid")));
}
