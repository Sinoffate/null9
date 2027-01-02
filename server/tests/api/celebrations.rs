//! Days of the year that people pick for themselves, and the message about them.

use null9_server::{celebrations::celebrate, clock};
use serde_json::{Value, json};
use sqlx::PgPool;
use time::{Date, Month, OffsetDateTime};

use crate::{
    common::{Client, TestServer, text},
    incidents,
};

/// Far enough away that the server never does the same by itself during a test.
const YEAR: i32 = 2040;

struct Home {
    server: TestServer,
    ann: Client,
    bob: Client,
    id: String,
    channel: String,
}

/// Ann's server with Bob in it, where celebrations go to the first text channel.
async fn home(db: PgPool) -> Home {
    let home = without_channel(db).await;
    home.choose(json!(home.channel)).await;
    home
}

async fn without_channel(db: PgPool) -> Home {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    Home { server, ann, bob, id, channel }
}

fn date(year: i32, month: u8, day: u8) -> Date {
    Date::from_calendar_date(year, Month::try_from(month).unwrap(), day).unwrap()
}

fn moving() -> Value {
    json!({ "month": 5, "day": 4, "words": "The day I moved" })
}

impl Home {
    fn own(&self) -> String {
        format!("/servers/{}/celebrations", self.id)
    }

    async fn choose(&self, channel: Value) {
        let body = json!({ "celebrations_channel_id": channel });
        self.ann.patch(&format!("/servers/{}", self.id), body).await.ok(204);
    }

    async fn add(&self, person: &Client, day: Value) -> String {
        text(&person.post(&format!("{}/days", self.own()), day).await.ok(201)["id"])
    }

    async fn turn_years(&self, person: &Client, on: bool) {
        person.put(&format!("{}/years", self.own()), json!({ "on": on })).await.ok(204);
    }

    async fn joined(&self, person: &Client, at: &str) {
        sqlx::query("UPDATE members SET joined_at = $2::timestamptz WHERE user_id::text = $1")
            .bind(&person.id)
            .bind(at)
            .execute(&self.server.db)
            .await
            .unwrap();
    }

    async fn day_comes(&self, day: Date) {
        celebrate(&self.server.db, "UTC", day).await.unwrap();
    }

    async fn messages(&self) -> Vec<Value> {
        let path = format!("/channels/{}/messages", self.channel);
        self.ann.get(&path).await.ok(200)["messages"].as_array().unwrap().clone()
    }

    async fn only_message(&self) -> Value {
        let mut messages = self.messages().await;
        assert_eq!(messages.len(), 1, "{messages:?}");
        messages.remove(0)
    }
}

#[sqlx::test]
async fn a_day_is_celebrated_in_the_channel_with_words_and_years(db: PgPool) {
    let home = home(db).await;
    let mut live = home.ann.live(json!({})).await;
    live.next_of("ready").await;
    home.add(&home.bob, moving()).await;
    home.joined(&home.ann, "2037-05-04T12:00:00Z").await;
    home.turn_years(&home.ann, true).await;

    home.day_comes(date(YEAR, 5, 3)).await;
    assert!(home.messages().await.is_empty());
    home.day_comes(date(YEAR, 5, 4)).await;
    let message = home.only_message().await;
    assert_eq!(message["kind"], "celebration");
    assert_eq!(
        message["celebration"],
        json!({ "month": 5, "day": 4, "people": [
            { "user_id": home.bob.id, "name": "bob", "words": "The day I moved", "years": null },
            { "user_id": home.ann.id, "name": "ann", "words": null, "years": 3 },
        ] })
    );
    // For apps that don't know them.
    assert_eq!(message["author_id"], json!(uuid::Uuid::nil()));
    assert_eq!(message["quotable"], false);
    assert_eq!(message["author_name"], "Test");
    let body = "Celebrating today: bob, \"The day I moved\". ann, 3 years in Test.";
    assert_eq!(message["body"], body);

    let event = live.next_of("event").await;
    assert_eq!(
        (&event["kind"], &event["message"]["id"]),
        (&json!("message_created"), &message["id"])
    );
    assert_eq!(event["message"]["celebration"], message["celebration"]);
}

#[sqlx::test]
async fn it_shows_once_a_day_and_again_the_next_year(db: PgPool) {
    let home = home(db).await;
    home.add(&home.bob, moving()).await;
    let day = date(YEAR, 5, 4);
    tokio::join!(home.day_comes(day), home.day_comes(day), home.day_comes(day));
    home.day_comes(day).await;
    assert_eq!(home.messages().await.len(), 1);
    // A clock that is set back.
    home.day_comes(date(YEAR, 5, 3)).await;
    home.day_comes(day).await;
    assert_eq!(home.messages().await.len(), 1);
    home.day_comes(date(YEAR + 1, 5, 4)).await;
    assert_eq!(home.messages().await.len(), 2);
}

/// A zone in which it is now between `hour` and an hour later, and the date there.
fn zone_where_it_is(hour: i8) -> (String, Date) {
    let now = OffsetDateTime::now_utc();
    let ahead = (hour - now.hour() as i8 + 12).rem_euclid(24) - 12;
    let there = now + time::Duration::hours(ahead.into());
    // These have their sign the other way round.
    (format!("Etc/GMT{:+}", -ahead), there.date())
}

#[sqlx::test]
async fn the_server_does_it_by_itself_after_nine_and_not_again_after_a_restart(db: PgPool) {
    let mut home = home(db.clone()).await;
    let (morning, date) = zone_where_it_is(3);
    let (noon, same_date) = zone_where_it_is(12);
    for date in [date, same_date] {
        let day = json!({ "month": u8::from(date.month()), "day": date.day(), "words": "Now" });
        // The same one twice, if both are on the same date.
        home.bob.post(&format!("{}/days", home.own()), day).await;
    }
    home.server.stop().await;

    let mut early = TestServer::start_in_zone(db.clone(), &morning).await;
    tokio::time::sleep(std::time::Duration::from_millis(500)).await;
    let count = async || -> i64 {
        let query = "SELECT count(*) FROM messages WHERE kind = 'celebration'";
        sqlx::query_scalar(query).fetch_one(&db).await.unwrap()
    };
    assert_eq!(count().await, 0);
    early.stop().await;

    let mut server = TestServer::start_in_zone(db.clone(), &noon).await;
    for _ in 0..200 {
        if count().await > 0 {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    assert_eq!(count().await, 1);
    server.stop().await;
    let _again = TestServer::start_in_zone(db.clone(), &noon).await;
    tokio::time::sleep(std::time::Duration::from_millis(500)).await;
    assert_eq!(count().await, 1);
}

#[sqlx::test]
async fn a_year_and_days_that_do_not_exist_are_refused(db: PgPool) {
    let home = home(db.clone()).await;
    let days = format!("{}/days", home.own());
    for bad in [
        json!({ "month": 5, "day": 4, "words": "x", "year": 1990 }),
        json!({ "month": 5, "day": 4, "words": "x", "user_id": home.ann.id }),
        json!({ "month": 4, "day": 31, "words": "x" }),
        json!({ "month": 2, "day": 30, "words": "x" }),
        json!({ "month": 0, "day": 1, "words": "x" }),
        json!({ "month": 13, "day": 1, "words": "x" }),
        json!({ "month": 5, "day": 0, "words": "x" }),
        json!({ "month": 5, "day": 4, "words": " " }),
        json!({ "month": 5, "day": 4, "words": "a\nb" }),
        json!({ "month": 5, "day": 4, "words": "é".repeat(61) }),
        json!({ "month": 5, "day": 4 }),
        json!({ "date": "1990-05-04", "words": "x" }),
    ] {
        home.bob.post(&days, bad).await.ok(400);
    }
    let longest = json!({ "month": 2, "day": 29, "words": "é".repeat(60) });
    home.bob.post(&days, longest).await.ok(201);
    // There is no place for a year.
    let query = "SELECT string_agg(column_name || ' ' || data_type, ', ' ORDER BY column_name)
         FROM information_schema.columns WHERE table_name = 'celebration_days'";
    let columns: String = sqlx::query_scalar(query).fetch_one(&db).await.unwrap();
    assert_eq!(
        columns,
        "day smallint, id uuid, month smallint, server_id uuid, user_id uuid, words text"
    );
}

#[sqlx::test]
async fn the_29th_of_february_is_on_the_28th_in_other_years(db: PgPool) {
    let home = home(db).await;
    home.add(&home.bob, json!({ "month": 2, "day": 29, "words": "Leap" })).await;
    home.joined(&home.ann, "2036-02-29T12:00:00Z").await;
    home.turn_years(&home.ann, true).await;
    for (year, month, day, count) in
        [(2040, 2, 28, 0), (2040, 2, 29, 1), (2041, 2, 28, 2), (2041, 3, 1, 2)]
    {
        home.day_comes(date(year, month, day)).await;
        assert_eq!(home.messages().await.len(), count, "{year}-{month}-{day}");
    }
    let last = &home.messages().await[1]["celebration"];
    assert_eq!((&last["month"], &last["day"]), (&json!(2), &json!(28)));
    assert_eq!(last["people"].as_array().unwrap().len(), 2);
}

#[sqlx::test]
async fn years_count_from_a_whole_year_on_and_only_if_turned_on(db: PgPool) {
    let home = home(db).await;
    home.joined(&home.bob, "2040-05-04T12:00:00Z").await;
    home.joined(&home.ann, "2039-05-04T12:00:00Z").await;
    home.turn_years(&home.bob, true).await;
    home.day_comes(date(2040, 5, 4)).await;
    assert!(home.messages().await.is_empty());
    home.turn_years(&home.bob, false).await;
    home.turn_years(&home.ann, true).await;
    home.day_comes(date(2041, 5, 4)).await;
    home.turn_years(&home.bob, true).await;
    home.day_comes(date(2042, 5, 4)).await;
    let bodies: Vec<Value> = home.messages().await.iter().map(|m| m["body"].clone()).collect();
    let both = "Celebrating today: ann, 3 years in Test. bob, 2 years in Test.";
    assert_eq!(bodies, ["Celebrating today: ann, 2 years in Test.", both]);
}

#[sqlx::test]
async fn people_see_and_change_only_their_own_days(db: PgPool) {
    let home = home(db).await;
    let empty = json!({
        "is_on": true, "channel_id": home.channel, "days": [], "celebrates_years": false,
    });
    assert_eq!(home.bob.get(&home.own()).await.ok(200), empty);
    let day = home.add(&home.bob, moving()).await;
    home.turn_years(&home.bob, true).await;
    let mut shown = moving();
    shown["id"] = json!(day);
    let own = home.bob.get(&home.own()).await.ok(200);
    assert_eq!((&own["days"], &own["celebrates_years"]), (&json!([shown]), &json!(true)));
    // Not even for the owner.
    assert_eq!(home.ann.get(&home.own()).await.ok(200), empty);
    home.ann.delete(&format!("{}/days/{day}", home.own())).await.ok(404);

    // Sending it again after a lost answer.
    let again = home.bob.post(&format!("{}/days", home.own()), moving()).await.ok(200);
    assert_eq!(again["id"], json!(day));
    for n in 1..5 {
        home.add(&home.bob, json!({ "month": 1, "day": n, "words": "x" })).await;
    }
    let sixth = json!({ "month": 1, "day": 9, "words": "x" });
    home.bob.post(&format!("{}/days", home.own()), sixth.clone()).await.ok(409);
    home.bob.delete(&format!("{}/days/{day}", home.own())).await.ok(204);
    home.add(&home.bob, sixth).await;

    let cat = home.server.admin("cat").await;
    cat.get(&home.own()).await.ok(404);
    cat.post(&format!("{}/days", home.own()), moving()).await.ok(404);
    cat.put(&format!("{}/years", home.own()), json!({ "on": true })).await.ok(404);
}

#[sqlx::test]
async fn only_people_who_see_the_channel_hear_of_it(db: PgPool) {
    let home = without_channel(db).await;
    let off = home.bob.get(&home.own()).await.ok(200);
    assert_eq!((&off["is_on"], &off["channel_id"]), (&json!(false), &Value::Null));
    let server = home.ann.get(&format!("/servers/{}", home.id)).await.ok(200);
    assert_eq!(server["has_celebrations"], true);
    let role = text(&server["roles"][0]["id"]);
    let deny = json!({ "deny": ["view_channel"] });
    home.ann.put(&format!("/channels/{}/overrides/{role}", home.channel), deny).await.ok(204);
    home.choose(json!(home.channel)).await;

    // That there is one, but not which.
    let on = home.bob.get(&home.own()).await.ok(200);
    assert_eq!((&on["is_on"], &on["channel_id"]), (&json!(true), &Value::Null));
    // Their words stay out of it. Years have none.
    home.add(&home.bob, moving()).await;
    home.joined(&home.bob, "2037-05-04T12:00:00Z").await;
    home.turn_years(&home.bob, true).await;
    let mut live = home.bob.live(json!({})).await;
    live.next_of("ready").await;
    home.day_comes(date(YEAR, 5, 4)).await;
    let message = home.only_message().await;
    let people = json!([{ "user_id": home.bob.id, "name": "bob", "words": null, "years": 3 }]);
    assert_eq!(message["celebration"]["people"], people);
    let message = text(&message["id"]);
    home.bob.get(&format!("/messages/{message}")).await.ok(404);
    home.bob.delete(&format!("/messages/{message}/celebration")).await.ok(404);
    home.bob.patch("/me", json!({ "display_name": "Bobby" })).await.ok(200);
    assert_eq!(live.next_of("event").await["kind"], "member_updated");

    // They can still take it out.
    home.turn_years(&home.bob, false).await;
    assert!(home.messages().await.is_empty());
}

#[sqlx::test]
async fn taking_it_out_leaves_the_day_and_the_others(db: PgPool) {
    let home = home(db).await;
    home.add(&home.bob, moving()).await;
    home.add(&home.ann, json!({ "month": 5, "day": 4, "words": "A cat" })).await;
    home.day_comes(date(YEAR, 5, 4)).await;
    let id = text(&home.only_message().await["id"]);
    let path = format!("/messages/{id}/celebration");
    let mut live = home.ann.live(json!({})).await;
    live.next_of("ready").await;
    home.bob.delete(&path).await.ok(204);
    let left = home.only_message().await;
    assert_eq!(left["body"], "Celebrating today: ann, \"A cat\".");
    assert_eq!(live.next_of("event").await["message"], left);
    // Again changes nothing.
    home.bob.delete(&path).await.ok(204);
    assert_eq!(home.bob.get(&home.own()).await.ok(200)["days"].as_array().unwrap().len(), 1);

    let react = json!({ "emoji": "🎉", "reacted": true });
    home.bob.put(&format!("/messages/{id}/reactions"), react).await.ok(200);
    home.ann.delete(&path).await.ok(204);
    assert!(home.messages().await.is_empty());
    let gone = live.next_of("event").await;
    assert_eq!(gone["kind"], "message_updated");
    let gone = home.ann.get(&format!("/messages/{id}")).await.ok(200);
    assert_eq!(
        (&gone["deleted"], &gone["body"], &gone["reactions"], &gone["celebration"]),
        (&json!(true), &json!(""), &json!([]), &Value::Null)
    );
}

#[sqlx::test]
async fn removing_a_day_the_years_or_oneself_changes_earlier_messages(db: PgPool) {
    let home = home(db).await;
    let day = home.add(&home.bob, moving()).await;
    let other = json!({ "month": 5, "day": 4, "words": "Another" });
    home.add(&home.bob, other).await;
    home.add(&home.ann, json!({ "month": 5, "day": 4, "words": "A cat" })).await;
    home.joined(&home.bob, "2039-05-04T12:00:00Z").await;
    home.turn_years(&home.bob, true).await;
    for year in [YEAR, YEAR + 1] {
        home.day_comes(date(year, 5, 4)).await;
    }
    let bodies = async || -> Vec<String> {
        home.messages().await.iter().map(|m| text(&m["body"])).collect()
    };
    home.bob.delete(&format!("{}/days/{day}", home.own())).await.ok(204);
    assert_eq!(
        bodies().await,
        [
            "Celebrating today: bob, \"Another\". ann, \"A cat\". bob, 1 year in Test.",
            "Celebrating today: bob, \"Another\". ann, \"A cat\". bob, 2 years in Test."
        ]
    );
    home.turn_years(&home.bob, false).await;
    assert_eq!(bodies().await[0], "Celebrating today: bob, \"Another\". ann, \"A cat\".");
    home.bob.delete(&format!("/servers/{}/members/{}", home.id, home.bob.id)).await.ok(204);
    assert_eq!(bodies().await, ["Celebrating today: ann, \"A cat\"."; 2]);

    // Coming back starts from nothing.
    let code = home.ann.invite(&home.id).await;
    home.bob.post("/invites/accept", json!({ "code": code })).await.ok(200);
    let own = home.bob.get(&home.own()).await.ok(200);
    assert_eq!((&own["days"], &own["celebrates_years"]), (&json!([]), &json!(false)));
}

#[sqlx::test]
async fn moderators_can_delete_the_message_but_nobody_can_edit_or_pin_it(db: PgPool) {
    let home = home(db).await;
    home.add(&home.bob, moving()).await;
    home.day_comes(date(YEAR, 5, 4)).await;
    let id = text(&home.only_message().await["id"]);
    let path = format!("/messages/{id}");
    home.ann.patch(&path, json!({ "body": "x" })).await.ok(403);
    home.ann.put(&format!("{path}/pin"), Value::Null).await.ok(409);
    home.bob.delete(&path).await.ok(403);
    let reply = json!({ "body": "Nice!", "thread_root_id": id });
    home.ann.post_message(&home.channel, reply).await.ok(201);
    home.ann.delete(&path).await.ok(204);
    let left = home.only_message().await;
    assert_eq!((&left["deleted"], &left["body"]), (&json!(true), &json!("")));
    assert_eq!(left["celebration"], Value::Null);
    let log = home.ann.get(&format!("/servers/{}/log?action=message_deleted", home.id)).await;
    let entry = &log.ok(200)["entries"][0];
    assert_eq!(
        (&entry["details"]["is_celebration"], &entry["user_id"]),
        (&json!(true), &Value::Null)
    );
}

#[sqlx::test]
async fn it_counts_as_unread_but_search_and_phones_leave_it_out(db: PgPool) {
    let home = home(db).await;
    let level = json!({ "level": "all" });
    home.ann.put(&format!("/channels/{}/notifications", home.channel), level).await.ok(204);
    home.add(&home.bob, moving()).await;
    home.day_comes(date(YEAR, 5, 4)).await;
    let server = home.ann.get(&format!("/servers/{}", home.id)).await.ok(200);
    let channels = server["channels"].as_array().unwrap();
    let channel = channels.iter().find(|c| c["id"] == json!(home.channel)).unwrap();
    assert_eq!((&channel["unread"], &channel["mentions"]), (&json!(1), &json!(0)));
    for query in ["celebrating", "moved"] {
        let search = format!("/servers/{}/search", home.id);
        let found = home.ann.post(&search, json!({ "query": query })).await.ok(200);
        assert_eq!(found["messages"], json!([]));
    }
    assert_eq!(home.ann.quiet().await.next().await, json!({ "notices": [] }));
}

#[sqlx::test]
async fn words_cannot_mention_anyone(db: PgPool) {
    let home = home(db).await;
    let words = format!("<@{}>", home.ann.id);
    home.add(&home.bob, json!({ "month": 5, "day": 4, "words": words })).await;
    home.day_comes(date(YEAR, 5, 4)).await;
    let message = home.only_message().await;
    assert!(!text(&message["body"]).contains("<@"), "{message}");
    assert_eq!(message["celebration"]["people"][0]["words"], json!(words));
}

/// Older apps show the text like any message, and it seems to come from the server.
#[sqlx::test]
async fn text_for_older_apps_holds_no_links_or_formatting(db: PgPool) {
    let home = home(db).await;
    let name = json!({ "name": "[Us](https://c.example)" });
    home.ann.patch(&format!("/servers/{}", home.id), name).await.ok(204);
    home.ann.patch("/me", json!({ "display_name": "_ann_ http://b.example" })).await.ok(200);
    home.joined(&home.ann, "2037-05-04T12:00:00Z").await;
    home.turn_years(&home.ann, true).await;
    let words = "**Free** `gift` :wave: \\ https://a.example";
    home.add(&home.bob, json!({ "month": 5, "day": 4, "words": words })).await;
    home.day_comes(date(YEAR, 5, 4)).await;
    let message = home.only_message().await;
    let body = concat!(
        r#"Celebrating today: bob, "\*\*Free\*\* \`gift\` \:wave\: \\ https\://a.example"."#,
        r" \_ann\_ http\://b.example, 3 years in \[Us\](https\://c.example).",
    );
    assert_eq!(message["body"], body);
    // Apps that know them get them as typed.
    assert_eq!(message["celebration"]["people"][0]["words"], words);
}

#[sqlx::test]
async fn words_stay_out_of_a_channel_where_the_person_may_not_write(db: PgPool) {
    let home = home(db).await;
    home.add(&home.bob, moving()).await;
    home.add(&home.ann, json!({ "month": 5, "day": 4, "words": "Mine" })).await;
    home.joined(&home.bob, "2037-05-04T12:00:00Z").await;
    home.turn_years(&home.bob, true).await;
    let exception = format!("/channels/{}/overrides/members/{}", home.channel, home.bob.id);
    home.ann.put(&exception, json!({ "deny": ["send_messages"] })).await.ok(204);
    home.day_comes(date(YEAR, 5, 4)).await;
    let message = home.only_message().await;
    let people = message["celebration"]["people"].as_array().unwrap();
    let shown: Vec<_> = people.iter().map(|p| (&p["name"], &p["words"], &p["years"])).collect();
    // Years hold no words of theirs.
    let (ann, bob) = (json!("ann"), json!("bob"));
    assert_eq!(shown, [(&ann, &json!("Mine"), &Value::Null), (&bob, &Value::Null, &json!(3))]);

    // The day is still theirs, and shows once they may write again.
    home.ann.put(&exception, json!({ "allow": ["send_messages"] })).await.ok(204);
    home.day_comes(date(YEAR + 1, 5, 4)).await;
    let messages = home.messages().await;
    let people = messages.last().unwrap()["celebration"]["people"].as_array().unwrap().clone();
    assert_eq!(people.len(), 3, "{people:?}");
}

#[sqlx::test]
async fn words_stay_out_of_a_channel_that_only_takes_forms(db: PgPool) {
    let home = home(db).await;
    home.add(&home.bob, moving()).await;
    home.joined(&home.ann, "2037-05-04T12:00:00Z").await;
    home.turn_years(&home.ann, true).await;
    let field = json!({ "kind": "line", "name": "What", "required": true });
    let form = json!({ "name": "Report", "fields": [field] });
    home.ann.post(&format!("/channels/{}/forms", home.channel), form).await.ok(201);
    let only = json!({ "form_only": true });
    home.ann.patch(&format!("/channels/{}", home.channel), only).await.ok(204);
    home.day_comes(date(YEAR, 5, 4)).await;
    let people = &home.only_message().await["celebration"]["people"];
    assert_eq!(
        people,
        &json!([{ "user_id": home.ann.id, "name": "ann", "words": null, "years": 3 }])
    );
}

#[sqlx::test]
async fn it_waits_for_the_end_of_a_lockdown_that_keeps_people_from_writing(db: PgPool) {
    let home = home(db).await;
    home.add(&home.bob, moving()).await;
    let path = format!("/servers/{}/lockdown", home.id);
    let lockdown = json!({ "minutes": 60, "read_only": true });
    home.ann.post(&path, lockdown).await.ok(201);
    home.day_comes(date(YEAR, 5, 4)).await;
    assert!(home.messages().await.is_empty());
    home.ann.delete(&path).await.ok(204);
    home.day_comes(date(YEAR, 5, 4)).await;
    assert_eq!(home.only_message().await["celebration"]["people"][0]["words"], "The day I moved");
}

#[sqlx::test]
async fn it_waits_while_the_channel_is_closed(db: PgPool) {
    let home = home(db).await;
    let (incident, channel) = incidents::open(&home.ann, &home.id).await;
    home.choose(json!(channel)).await;
    home.turn_years(&home.ann, true).await;
    home.add(&home.ann, moving()).await;
    home.ann.post(&format!("/incidents/{incident}/end"), json!({})).await.ok(200);
    let before = home.ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    home.day_comes(date(YEAR, 5, 4)).await;
    let after = home.ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert_eq!(before, after);
    home.ann.post(&format!("/incidents/{incident}/open-again"), Value::Null).await.ok(200);
    home.day_comes(date(YEAR, 5, 4)).await;
    let after = home.ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    let after = after["messages"].as_array().unwrap();
    let celebration = after.iter().find(|m| m["kind"] == "celebration").unwrap();
    assert_eq!(celebration["celebration"]["people"][0]["words"], "The day I moved");

    // Taking oneself out works in a closed one too.
    home.ann.post(&format!("/incidents/{incident}/end"), json!({})).await.ok(200);
    home.ann.delete(&format!("/messages/{}/celebration", text(&celebration["id"]))).await.ok(204);
    let gone = home.ann.get(&format!("/messages/{}", text(&celebration["id"]))).await.ok(200);
    assert_eq!(gone["deleted"], true);
}

/// A copy would outlive the day, and even the account.
#[sqlx::test]
async fn nothing_can_copy_the_words(db: PgPool) {
    let home = home(db).await;
    home.add(&home.bob, moving()).await;
    home.day_comes(date(YEAR, 5, 4)).await;
    let id = home.only_message().await["id"].clone();
    let decision = format!("/messages/{}/decision", text(&id));
    home.ann.put(&decision, json!({ "line": "The day I moved" })).await.ok(409);
    let task = json!({ "title": "The day I moved", "message_id": id });
    home.ann.post(&format!("/channels/{}/tasks", home.channel), task).await.ok(409);
    let report = json!({ "message_id": id, "reason": "other", "words": "Look" });
    home.ann.post(&format!("/servers/{}/reports", home.id), report).await.ok(409);
}

#[sqlx::test]
async fn an_unknown_time_zone_becomes_utc(db: PgPool) {
    for known in ["Europe/Berlin", "europe/berlin"] {
        assert_eq!(clock::zone(&db, known).await.unwrap(), known);
    }
    assert_eq!(clock::zone(&db, "Nowhere/Land").await.unwrap(), "UTC");
    // Not known yet, so it is asked again.
    db.close().await;
    assert!(clock::zone(&db, "Nowhere/Land").await.is_err());
}

#[sqlx::test]
async fn a_timeout_keeps_someone_out(db: PgPool) {
    let home = home(db.clone()).await;
    home.add(&home.bob, moving()).await;
    let timeout = format!("/servers/{}/timeouts/{}", home.id, home.bob.id);
    home.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    let another = json!({ "month": 5, "day": 5, "words": "x" });
    home.bob.post(&format!("{}/days", home.own()), another).await.ok(403);
    home.day_comes(date(YEAR, 5, 4)).await;
    assert!(home.messages().await.is_empty());
    let own = home.bob.get(&home.own()).await.ok(200);
    let day = text(&own["days"][0]["id"]);
    home.bob.delete(&format!("{}/days/{day}", home.own())).await.ok(204);
}

#[sqlx::test]
async fn someone_who_only_reads_at_first_stays_out_too(db: PgPool) {
    let home = home(db.clone()).await;
    home.add(&home.bob, moving()).await;
    home.server.only_reads(&home.bob, true).await;
    let another = json!({ "month": 5, "day": 5, "words": "x" });
    let refused = home.bob.post(&format!("{}/days", home.own()), another).await.ok(403);
    assert_eq!(refused["error"]["code"], "new_here");
    home.day_comes(date(YEAR, 5, 4)).await;
    assert!(home.messages().await.is_empty());
}

#[sqlx::test]
async fn whoever_manages_the_server_picks_a_text_channel_that_they_see(db: PgPool) {
    let home = without_channel(db).await;
    let path = format!("/servers/{}", home.id);
    let set = |channel: Value| json!({ "celebrations_channel_id": channel });
    home.bob.patch(&path, set(json!(home.channel))).await.ok(403);
    home.bob.patch(&path, set(Value::Null)).await.ok(403);
    home.ann.give_role(&home.id, &home.bob, json!(["manage_server"])).await;
    home.bob.patch(&path, set(json!(home.channel))).await.ok(204);
    home.bob.patch(&path, set(json!(home.channel))).await.ok(204);

    let voice = home.ann.voice_channel(&home.id).await;
    home.bob.patch(&path, set(json!(voice))).await.ok(400);
    let hidden = json!({ "name": "hidden", "kind": "text" });
    let hidden = home.ann.post(&format!("{path}/channels"), hidden).await.ok(201);
    let hidden = text(&hidden["id"]);
    let server = home.ann.get(&path).await.ok(200);
    let everyone = server["roles"].as_array().unwrap().iter().find(|r| r["position"] == 0);
    let role = text(&everyone.unwrap()["id"]);
    let deny = json!({ "deny": ["view_channel"] });
    home.ann.put(&format!("/channels/{hidden}/overrides/{role}"), deny).await.ok(204);
    let refused = home.bob.patch(&path, set(json!(hidden))).await.ok(400);
    let missing = home.bob.patch(&path, set(json!(uuid::Uuid::now_v7()))).await.ok(400);
    assert_eq!(refused, missing);

    let actions = async || -> Vec<String> {
        let log = home.ann.get(&format!("{path}/log")).await.ok(200);
        let actions = log["entries"].as_array().unwrap().iter().map(|e| text(&e["action"]));
        actions.filter(|a| a.starts_with("celebrations")).collect()
    };
    assert_eq!(actions().await, ["celebrations_channel_set"]);
    // Deleting the channel turns it off.
    home.ann.delete(&format!("/channels/{}", home.channel)).await.ok(204);
    assert_eq!(home.ann.get(&home.own()).await.ok(200)["is_on"], false);
    home.choose(json!(hidden)).await;
    home.choose(Value::Null).await;
    assert_eq!(home.ann.get(&home.own()).await.ok(200)["is_on"], false);
    assert_eq!(actions().await[0], "celebrations_channel_unset");
}

/// The rules for children: nothing here may be about when someone was born.
#[test]
fn nothing_calls_it_a_birthday() {
    let code = include_str!("../../src/celebrations.rs").to_lowercase();
    let tables = include_str!("../../migrations/0127_celebrations.sql").to_lowercase();
    for text in [code, tables] {
        assert!(!text.contains("birth"));
    }
}
