//! Messages that ask when people are free.

use null9_server::events::clean_up_once;
use serde_json::{Value, json};
use sqlx::PgPool;
use time::{OffsetDateTime, UtcOffset, format_description::well_known::Rfc3339};
use uuid::Uuid;

use crate::common::{Client, Live, Reply, TestServer, text};

/// 18:00 UTC in this many days.
fn evening(days: i64) -> OffsetDateTime {
    let day = OffsetDateTime::now_utc() + time::Duration::days(days);
    day.replace_time(time::Time::from_hms(18, 0, 0).unwrap())
}

fn at(moment: OffsetDateTime) -> String {
    moment.format(&Rfc3339).unwrap()
}

/// Two evenings from 18:00 to 20:00.
pub fn evenings() -> Value {
    json!([
        { "starts_at": at(evening(2)), "half_hours": 4 },
        { "starts_at": at(evening(4)), "half_hours": 4 },
    ])
}

pub fn question(days: Value) -> Value {
    json!({ "body": "Finish the last dungeon", "free_times": { "days": days } })
}

pub async fn ask(who: &Client, channel: &str) -> String {
    text(&who.post_message(channel, question(evenings())).await.ok(201)["id"])
}

pub async fn answer(who: &Client, message: &str, days: Value, instead_of: &Value) -> Reply {
    let body = json!({ "days": days, "instead_of": instead_of });
    who.put(&format!("/messages/{message}/free-times"), body).await
}

async fn everyone(who: &Client, message: &str) -> Value {
    who.get(&format!("/messages/{message}/free-times")).await.ok(200)
}

async fn shown(who: &Client, message: &str) -> Value {
    who.get(&format!("/messages/{message}")).await.ok(200)["free_times"].clone()
}

/// Moves the question into the past, so that its last day ended this many hours ago.
async fn let_time_pass(db: &PgPool, hours: i32) {
    sqlx::query(
        "UPDATE free_times SET ends_at = now() - make_interval(hours => $1),
             starts_at = ARRAY(SELECT at - (ends_at - now()) - make_interval(hours => $1)
                 FROM unnest(starts_at) WITH ORDINALITY AS days (at, number) ORDER BY number)",
    )
    .bind(hours)
    .execute(db)
    .await
    .unwrap();
}

/// What the next change of the question says about its event. Skips everything else.
async fn next_event(live: &mut Live) -> Value {
    loop {
        let next = live.next().await;
        if next["kind"] == "message_updated" {
            return next["message"]["free_times"]["event"].clone();
        }
    }
}

async fn count_answers(db: &PgPool) -> i64 {
    sqlx::query_scalar("SELECT count(*) FROM free_time_answers").fetch_one(db).await.unwrap()
}

struct Scene {
    server: TestServer,
    db: PgPool,
    ann: Client,
    bob: Client,
    id: String,
    channel: String,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db.clone()).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let bob = server.join(&ann, &id, "bob").await;
        Self { server, db, ann, bob, id, channel }
    }

    /// Asks the server to plan an event with whoever is free then.
    async fn plan(&self, who: &Client, message: &str, voice: &str, times: Value) -> Reply {
        let mut body = json!({
            "title": "Dungeon", "channel_id": voice, "nonce": Uuid::new_v4(),
            "from_message": message,
        });
        for (name, value) in times.as_object().unwrap() {
            body[name] = value.clone();
        }
        who.post(&format!("/servers/{}/events", self.id), body).await
    }
}

#[sqlx::test]
async fn people_say_when_they_are_free_and_everyone_sees_it(db: PgPool) {
    let s = Scene::start(db).await;
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_free_times"], true);
    assert_eq!(s.ann.say(&s.channel, "hello").await["free_times"], Value::Null);

    let message = ask(&s.ann, &s.channel).await;
    let new = shown(&s.bob, &message).await;
    assert_eq!(new["title"], "Finish the last dungeon");
    assert_eq!(new["days"], evenings());
    assert_eq!(new["ends_at"], at(evening(4) + time::Duration::hours(2)));
    assert_eq!((&new["answered"], &new["mine"]), (&json!(0), &json!(false)));
    assert_eq!((&new["event"], &new["answers_deleted"]), (&Value::Null, &json!(false)));

    let none = everyone(&s.bob, &message).await;
    assert_eq!((&none["answers"], &none["version"]), (&json!([]), &Value::Null));
    let first = answer(&s.bob, &message, json!(["0012", "2222"]), &Value::Null).await.ok(200);
    assert!(first["version"].is_string());
    answer(&s.ann, &message, json!(["0000", "0000"]), &Value::Null).await.ok(200);
    let all = everyone(&s.ann, &message).await;
    let expected = json!([
        { "user_id": s.bob.id, "name": "bob", "days": ["0012", "2222"] },
        { "user_id": s.ann.id, "name": "ann", "days": ["0000", "0000"] },
    ]);
    assert_eq!(all["answers"], expected);
    let now = shown(&s.bob, &message).await;
    assert_eq!((&now["answered"], &now["mine"]), (&json!(2), &json!(true)));
    assert_eq!(now["people"][0], json!({ "user_id": s.bob.id, "name": "bob" }));

    let changed = json!(["2000", "2222"]);
    let now = answer(&s.bob, &message, changed.clone(), &first["version"]).await.ok(200);
    assert_eq!(now["answers"][0]["days"], changed, "and the first to answer stays first");
    let none = answer(&s.bob, &message, json!([]), &now["version"]).await.ok(200);
    assert_eq!((&none["answered"], &none["version"]), (&json!(1), &Value::Null));
}

#[sqlx::test]
async fn an_answer_from_two_devices_at_once_loses_nothing(db: PgPool) {
    let s = Scene::start(db).await;
    let message = ask(&s.ann, &s.channel).await;
    let phone = s.server.sign_in("ann").await;
    let (a, b) = (json!(["2000", "0000"]), json!(["0000", "0002"]));
    let (one, two) = tokio::join!(
        answer(&s.ann, &message, a.clone(), &Value::Null),
        answer(&phone, &message, b.clone(), &Value::Null),
    );
    let (kept, refused) = if one.status == 200 { ((one, a), two) } else { ((two, b), one) };
    assert_eq!(refused.ok(409)["error"]["code"], "answer_changed");
    let first = kept.0.ok(200)["version"].clone();
    let now = everyone(&s.ann, &message).await;
    assert_eq!(now["answers"][0]["days"], kept.1);
    assert_eq!(now["version"], first);

    // Sent again because no answer came.
    let again = answer(&s.ann, &message, kept.1.clone(), &Value::Null).await.ok(200);
    assert_eq!(again["version"], first);
    // One that was taken back and given again is another one.
    answer(&s.ann, &message, json!([]), &json!(Uuid::new_v4())).await.ok(409);
    answer(&s.ann, &message, json!([]), &first).await.ok(200);
    answer(&phone, &message, json!(["1111", "1111"]), &Value::Null).await.ok(200);
    answer(&s.ann, &message, json!(["0000", "1111"]), &first).await.ok(409);
    let now = everyone(&s.ann, &message).await;
    assert_eq!(now["answers"][0]["days"], json!(["1111", "1111"]));
}

#[sqlx::test]
async fn a_question_has_up_to_14_days_that_are_to_come(db: PgPool) {
    let s = Scene::start(db).await;
    let day = |starts_at: OffsetDateTime, half_hours: i64| json!({ "starts_at": at(starts_at), "half_hours": half_hours });
    let send =
        async |days: Vec<Value>| s.ann.post_message(&s.channel, question(json!(days))).await.status;
    let many = |count: i64| (2..2 + count).map(|n| day(evening(n), 12)).collect::<Vec<_>>();
    let quarter = time::Duration::minutes(15);
    assert_eq!(send(many(14)).await, 201);
    // As in Nepal, and the day on which the clocks go back.
    assert_eq!(send(vec![day(evening(2) + quarter, 50)]).await, 201);
    for (days, why) in [
        (vec![], "none"),
        (many(15), "too many"),
        (vec![day(evening(2), 0)], "empty"),
        (vec![day(evening(2), 51)], "longer than a day"),
        (vec![day(evening(2), 4), day(evening(2) + quarter, 4)], "two at once"),
        (vec![day(evening(2) + quarter / 3, 4)], "odd minutes"),
        (vec![day(evening(2) + time::Duration::SECOND, 4)], "seconds"),
        (vec![day(evening(-2), 4), day(evening(2), 4)], "one that is over"),
        (vec![day(evening(400), 4)], "too far away"),
    ] {
        assert_eq!(send(days).await, 400, "{why}");
    }
    // The same moment has no date in UTC.
    let last = json!([{ "starts_at": "9999-12-31T23:30:00-08:00", "half_hours": 4 }]);
    s.ann.post_message(&s.channel, question(last)).await.ok(400);
    // In any order, and with any offset, they are the same moments.
    let there = UtcOffset::from_hms(-8, 0, 0).unwrap();
    let days = json!([day(evening(4).to_offset(there), 4), day(evening(2), 4)]);
    let sent = s.ann.post_message(&s.channel, question(days)).await.ok(201);
    assert_eq!(sent["free_times"]["days"], evenings());

    let mut others = [question(evenings()), question(evenings()), question(evenings())];
    others[0]["body"] = json!(" ");
    others[1]["body"] = json!("x".repeat(101));
    others[2]["poll"] = json!({ "answers": ["a", "b"], "several": false, "minutes": 60 });
    for body in others {
        s.ann.post_message(&s.channel, body).await.ok(400);
    }
    let file = s.ann.announce(&s.channel, "a.txt", 5).await;
    assert_eq!(s.ann.upload(&file, b"hello".to_vec()).await, 204);
    let mut with_file = question(evenings());
    with_file["file_ids"] = json!([file]);
    s.ann.post_message(&s.channel, with_file).await.ok(400);
}

#[sqlx::test]
async fn an_answer_fits_the_question(db: PgPool) {
    let s = Scene::start(db).await;
    let message = ask(&s.ann, &s.channel).await;
    for wrong in [
        json!(["2222"]),
        json!(["2222", "2222", "2222"]),
        json!(["2222", "222"]),
        json!(["22222", "222"]),
        json!(["2222", "2223"]),
        json!(["2222", "22é"]),
    ] {
        answer(&s.bob, &message, wrong.clone(), &Value::Null).await.ok(400);
    }
    assert_eq!(count_answers(&s.db).await, 0);
    let plain = text(&s.ann.say(&s.channel, "hello").await["id"]);
    answer(&s.bob, &plain, json!([]), &Value::Null).await.ok(404);
    s.bob.get(&format!("/messages/{plain}/free-times")).await.ok(404);
}

#[sqlx::test]
async fn whoever_sees_the_channel_answers_and_nobody_else(db: PgPool) {
    let s = Scene::start(db).await;
    let message = ask(&s.ann, &s.channel).await;
    let own = format!("/channels/{}/overrides/members/{}", s.channel, s.bob.id);
    s.ann.put(&own, json!({ "deny": ["send_messages", "add_reactions"] })).await.ok(204);
    let marks = json!(["2222", "2222"]);
    let mine = answer(&s.bob, &message, marks.clone(), &Value::Null).await.ok(200);

    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    answer(&s.bob, &message, json!(["0000", "0000"]), &mine["version"]).await.ok(403);
    answer(&s.bob, &message, json!([]), &mine["version"]).await.ok(200);
    s.ann.delete(&timeout).await.ok(204);

    s.ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
    let eve = s.server.admin("eve").await;
    for person in [&s.bob, &eve] {
        answer(person, &message, marks.clone(), &Value::Null).await.ok(404);
        person.get(&format!("/messages/{message}/free-times")).await.ok(404);
    }
    assert_eq!(count_answers(&s.db).await, 0);
}

#[sqlx::test]
async fn others_hear_of_an_answer_live(db: PgPool) {
    let s = Scene::start(db).await;
    let mut anns = s.ann.live(json!({})).await;
    let mut bobs = s.bob.live(json!({})).await;
    anns.next_of("ready").await;
    bobs.next_of("ready").await;
    let message = ask(&s.ann, &s.channel).await;
    for live in [&mut anns, &mut bobs] {
        let new = live.next_of("message_created").await;
        assert_eq!(new["message"]["free_times"]["answered"], 0);
    }
    let marks = json!(["2222", "2222"]);
    let first = answer(&s.bob, &message, marks.clone(), &Value::Null).await.ok(200);
    // This changes nothing, so nobody hears of it.
    answer(&s.bob, &message, marks, &first["version"]).await.ok(200);
    answer(&s.bob, &message, json!(["0000", "0000"]), &first["version"]).await.ok(200);
    for (live, own) in [(&mut anns, false), (&mut bobs, true)] {
        for _ in 0..2 {
            let event = live.next().await;
            assert_eq!(event["kind"], "message_updated", "{event}");
            let shown = &event["message"]["free_times"];
            assert_eq!((&shown["answered"], &shown["mine"]), (&json!(1), &json!(own)));
        }
    }
    s.ann.say(&s.channel, "done").await;
    assert_eq!(anns.next().await["kind"], "message_created");
}

#[sqlx::test]
async fn answers_go_a_week_after_the_last_day(db: PgPool) {
    let s = Scene::start(db).await;
    let message = ask(&s.ann, &s.channel).await;
    let marks = json!(["2222", "2222"]);
    let mine = answer(&s.bob, &message, marks.clone(), &Value::Null).await.ok(200);
    answer(&s.ann, &message, marks, &Value::Null).await.ok(200);

    let_time_pass(&s.db, 1).await;
    let changed = json!(["0000", "0000"]);
    answer(&s.bob, &message, changed, &mine["version"]).await.ok(409);
    clean_up_once(&s.db).await.unwrap();
    assert_eq!(everyone(&s.ann, &message).await["answers"].as_array().unwrap().len(), 2);
    // Taking one's own back always works.
    answer(&s.bob, &message, json!([]), &mine["version"]).await.ok(200);

    // Nobody sees them any more, even if the clean-up is late.
    let_time_pass(&s.db, 7 * 24 + 1).await;
    let late = everyone(&s.ann, &message).await;
    assert_eq!((&late["answers"], &late["answers_deleted"]), (&json!([]), &json!(true)));
    let late = shown(&s.ann, &message).await;
    assert_eq!((&late["answered"], &late["mine"]), (&json!(0), &json!(false)));
    assert_eq!(late["title"], "Finish the last dungeon");
    assert_eq!(count_answers(&s.db).await, 1);
    clean_up_once(&s.db).await.unwrap();
    assert_eq!(count_answers(&s.db).await, 0);
}

#[sqlx::test]
async fn an_answer_goes_with_the_person_who_leaves(db: PgPool) {
    let s = Scene::start(db).await;
    let message = ask(&s.ann, &s.channel).await;
    answer(&s.bob, &message, json!(["2222", "2222"]), &Value::Null).await.ok(200);
    s.bob.delete(&format!("/servers/{}/members/{}", s.id, s.bob.id)).await.ok(204);
    assert_eq!(count_answers(&s.db).await, 0);
    assert_eq!(shown(&s.ann, &message).await["answered"], 0);
}

#[sqlx::test]
async fn it_cannot_be_edited_and_goes_with_its_message(db: PgPool) {
    let s = Scene::start(db).await;
    let message = ask(&s.ann, &s.channel).await;
    answer(&s.bob, &message, json!(["2222", "2222"]), &Value::Null).await.ok(200);
    let path = format!("/messages/{message}");
    s.ann.patch(&path, json!({ "body": "Something else" })).await.ok(409);
    s.ann
        .post_message(&s.channel, json!({ "body": "a reply", "thread_root_id": message }))
        .await
        .ok(201);
    s.ann.delete(&path).await.ok(204);
    assert_eq!(shown(&s.ann, &message).await, Value::Null);
    assert_eq!(count_answers(&s.db).await, 0);
}

#[sqlx::test]
async fn an_older_app_gets_it_as_text(db: PgPool) {
    let s = Scene::start(db).await;
    let sent = s.ann.post_message(&s.channel, question(evenings())).await.ok(201);
    let day =
        |moment: OffsetDateTime| format!("{} {} {}", moment.day(), moment.month(), moment.year());
    let (first, last) = (day(evening(2)), day(evening(4)));
    let expected = format!(
        "When are you free? Finish the last dungeon\n\n\
         From {first}, 18:00 UTC to {last}, 20:00 UTC. Update Null9 to answer."
    );
    assert_eq!(sent["body"], expected);
    let path = format!("/servers/{}/search", s.id);
    let found = s.bob.post(&path, json!({ "query": "dungeon" })).await.ok(200);
    assert_eq!(found["messages"][0]["free_times"]["title"], "Finish the last dungeon");
    let found = s.bob.post(&path, json!({ "query": "update" })).await.ok(200);
    assert!(found["messages"].as_array().unwrap().is_empty());
}

#[sqlx::test]
async fn a_message_names_ten_people_and_the_list_everyone(db: PgPool) {
    let s = Scene::start(db).await;
    let message = ask(&s.ann, &s.channel).await;
    s.server.allow_changes_without_event("members").await;
    sqlx::raw_sql(
        "INSERT INTO users (id, username, display_name, password_hash)
             SELECT gen_random_uuid(), 'p' || n, 'P' || n, '' FROM generate_series(1, 12) n;
         INSERT INTO members (server_id, user_id, joined_seq)
             SELECT s.id, u.id, 0 FROM servers s, users u WHERE u.username ~ '^p[0-9]';
         INSERT INTO free_time_answers (message_id, server_id, user_id, marks, version)
             SELECT f.message_id, m.server_id, m.user_id, '22222222', gen_random_uuid()
             FROM free_times f, members m JOIN users u ON u.id = m.user_id
             WHERE u.username ~ '^p[0-9]';",
    )
    .execute(&s.db)
    .await
    .unwrap();
    let now = shown(&s.ann, &message).await;
    assert_eq!((&now["answered"], now["people"].as_array().unwrap().len()), (&json!(12), 10));
    let all = everyone(&s.ann, &message).await;
    assert_eq!(all["answers"].as_array().unwrap().len(), 12);
}

#[sqlx::test]
async fn planning_it_puts_down_everyone_who_is_free(db: PgPool) {
    let s = Scene::start(db).await;
    let voice = s.ann.voice_channel(&s.id).await;
    let message = ask(&s.ann, &s.channel).await;
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    let eve = s.server.join(&s.ann, &s.id, "eve").await;
    for (who, first) in [(&s.ann, "0222"), (&s.bob, "0220"), (&cat, "0221"), (&dan, "2222")] {
        answer(who, &message, json!([first, "0000"]), &Value::Null).await.ok(200);
    }
    answer(&eve, &message, json!(["2222", "0000"]), &Value::Null).await.ok(200);
    // Neither someone who can't see where it is, nor someone in a timeout.
    let hide = format!("/channels/{voice}/overrides/members/{}", dan.id);
    s.ann.put(&hide, json!({ "deny": ["view_channel"] })).await.ok(204);
    let timeout = format!("/servers/{}/timeouts/{}", s.id, eve.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);

    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;
    let half = time::Duration::minutes(30);
    let long = json!({ "starts_at": at(evening(2) + half), "ends_at": at(evening(2) + half * 4) });
    let event = s.plan(&s.ann, &message, &voice, long.clone()).await.ok(201);
    assert_eq!(event["people"], json!([s.ann.id]));
    assert_eq!(event["reminder"], true);
    let expected = json!({ "id": event["id"], "starts_at": long["starts_at"] });
    assert_eq!(next_event(&mut live).await, expected);
    assert_eq!(shown(&dan, &message).await["event"], expected, "it says when, and no more");

    // One event at a time.
    s.plan(&s.ann, &message, &voice, long).await.ok(409);
    let path = format!("/events/{}", text(&event["id"]));
    let later = at(evening(3));
    let moved = json!({ "title": "Dungeon", "channel_id": voice, "starts_at": later });
    s.ann.put(&path, moved).await.ok(200);
    assert_eq!(next_event(&mut live).await["starts_at"], later);
    s.ann.delete(&path).await.ok(204);
    assert_eq!(next_event(&mut live).await, Value::Null);

    // Without an end, whoever is free when it starts.
    let open = json!({ "starts_at": at(evening(2) + half) });
    let event = s.plan(&s.ann, &message, &voice, open).await.ok(201);
    let mut people: Vec<String> = event["people"].as_array().unwrap().iter().map(text).collect();
    let mut wanted = vec![s.ann.id.clone(), s.bob.id.clone(), cat.id.clone()];
    people.sort();
    wanted.sort();
    assert_eq!(people, wanted);
}

#[sqlx::test]
async fn planning_it_takes_a_question_that_the_person_sees(db: PgPool) {
    let s = Scene::start(db).await;
    let voice = s.ann.voice_channel(&s.id).await;
    let message = ask(&s.ann, &s.channel).await;
    let when = json!({ "starts_at": at(evening(2)) });
    s.plan(&s.bob, &message, &voice, when.clone()).await.ok(403);
    s.ann.give_role(&s.id, &s.bob, json!(["make_events"])).await;
    let own = format!("/channels/{}/overrides/members/{}", s.channel, s.bob.id);
    s.ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
    s.plan(&s.bob, &message, &voice, when.clone()).await.ok(404);
    s.ann.put(&own, json!({ "deny": [] })).await.ok(204);

    let plain = text(&s.ann.say(&s.channel, "hello").await["id"]);
    s.plan(&s.bob, &plain, &voice, when.clone()).await.ok(400);
    // Nor one of another server.
    let (_, elsewhere) = s.ann.create_server().await;
    let foreign = ask(&s.ann, &elsewhere).await;
    s.plan(&s.ann, &foreign, &voice, when.clone()).await.ok(400);
    let events = s.ann.get(&format!("/servers/{}/events", s.id)).await.ok(200);
    assert_eq!(events, json!([]));
    // A time that nobody was asked about puts nobody down.
    let other = json!({ "starts_at": at(evening(3)) });
    let event = s.plan(&s.bob, &message, &voice, other).await.ok(201);
    assert_eq!(event["people"], json!([]));
}
