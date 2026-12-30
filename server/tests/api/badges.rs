use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, Live, PASSWORD, TestServer, text},
    emoji,
};

struct Scene {
    server: TestServer,
    /// Owns the server.
    ann: Client,
    bob: Client,
    /// Without any role.
    cy: Client,
    id: String,
    channel: String,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let bob = server.join(&ann, &id, "bob").await;
        let cy = server.join(&ann, &id, "cy").await;
        Self { server, ann, bob, cy, id, channel }
    }

    fn badges(&self) -> String {
        format!("/servers/{}/badges", self.id)
    }

    async fn make(&self, name: &str) -> String {
        let body = json!({ "emoji": "🧭", "name": name });
        text(&self.ann.post(&self.badges(), body).await.ok(201)["id"])
    }

    fn of(&self, person: &Client) -> String {
        format!("/servers/{}/members/{}/badges", self.id, person.id)
    }

    async fn give(&self, badge: &str, to: &Client) {
        let path = format!("{}/{badge}", self.of(to));
        self.ann.put(&path, json!({ "reason": "For the exit" })).await.ok(204);
    }

    /// The names and states that `viewer` sees on someone's profile.
    async fn seen(&self, viewer: &Client, person: &Client) -> Vec<(String, String)> {
        let found = viewer.get(&self.of(person)).await.ok(200);
        let badges = found["badges"].as_array().unwrap().iter();
        badges.map(|b| (text(&b["name"]), text(&b["state"]))).collect()
    }

    async fn log(&self) -> Vec<Value> {
        let log = self.ann.get(&format!("/servers/{}/log", self.id)).await.ok(200);
        let entries = log["entries"].as_array().unwrap().iter();
        entries.filter(|e| text(&e["action"]).starts_with("badge_")).cloned().collect()
    }
}

async fn answer(person: &Client, badge: &str, shown: bool) {
    let path = format!("/me/badges/{badge}");
    person.put(&path, json!({ "shown": shown })).await.ok(204);
}

async fn connect(person: &Client) -> Live {
    let mut live = person.live(json!({})).await;
    live.next_of("ready").await;
    live
}

fn pairs(all: &[(&str, &str)]) -> Vec<(String, String)> {
    all.iter().map(|(a, b)| (a.to_string(), b.to_string())).collect()
}

#[sqlx::test]
async fn a_badge_shows_only_after_the_person_agreed(db: PgPool) {
    let s = Scene::start(db).await;
    let badge = s.make(" Lost again ").await;
    s.give(&badge, &s.bob).await;
    assert_eq!(s.seen(&s.bob, &s.bob).await, pairs(&[("Lost again", "waiting")]));
    assert_eq!(s.seen(&s.ann, &s.bob).await, []);
    assert_eq!(s.seen(&s.cy, &s.bob).await, []);

    answer(&s.bob, &badge, true).await;
    let seen = s.cy.get(&s.of(&s.bob)).await.ok(200);
    let mut shown = seen["badges"][0].clone();
    assert!(shown["given_at"].take().is_string());
    let expected = json!({
        "id": badge, "emoji": "🧭", "custom_id": null, "name": "Lost again", "state": "shown",
        "reason": "For the exit", "given_by": s.ann.id, "given_by_name": "ann", "given_at": null
    });
    assert_eq!(shown, expected);
    assert_eq!(seen.get("given_before"), None);

    answer(&s.bob, &badge, false).await;
    assert_eq!(s.seen(&s.bob, &s.bob).await, pairs(&[("Lost again", "hidden")]));
    assert_eq!(s.seen(&s.cy, &s.bob).await, []);
    answer(&s.bob, &badge, true).await;
    assert_eq!(s.seen(&s.cy, &s.bob).await, pairs(&[("Lost again", "shown")]));

    // Nobody answers for someone else.
    let path = format!("/me/badges/{badge}");
    s.cy.put(&path, json!({ "shown": false })).await.ok(404);
    s.ann.delete(&path).await.ok(404);

    // It is only for people of this server.
    let eve = s.server.admin("eve").await;
    eve.get(&s.of(&s.bob)).await.ok(404);
    s.ann.get(&s.of(&eve)).await.ok(404);
    let reason = json!({ "reason": "x" });
    s.ann.put(&format!("{}/{badge}", s.of(&eve)), reason).await.ok(404);
}

/// Whoever gives badges must not learn whether someone refused, hid, or did not answer.
#[sqlx::test]
async fn a_no_looks_like_no_answer(db: PgPool) {
    let s = Scene::start(db).await;
    let badge = s.make("Lost again").await;
    let mut people = Vec::new();
    for name in ["waits", "hides", "refuses", "shows_then_hides", "gives_back", "blocks"] {
        people.push(s.server.join(&s.ann, &s.id, name).await);
    }
    let [_, hides, refuses, shows, gives_back, blocks] = &people[..] else { unreachable!() };
    blocks.put(&format!("/me/whispers/blocked/{}", s.ann.id), Value::Null).await.ok(204);
    for person in &people {
        s.give(&badge, person).await;
    }
    let own = format!("/me/badges/{badge}");
    answer(hides, &badge, false).await;
    refuses.delete(&own).await.ok(204);
    for person in [shows, gives_back] {
        answer(person, &badge, true).await;
    }
    answer(shows, &badge, false).await;
    gives_back.delete(&own).await.ok(204);
    for person in [refuses, gives_back, blocks] {
        assert_eq!(s.seen(person, person).await, []);
        person.put(&own, json!({ "shown": true })).await.ok(404);
        person.delete(&own).await.ok(404);
    }

    let holders = s.ann.get(&format!("{}/{badge}/people", s.badges())).await.ok(200);
    let holders = holders.as_array().unwrap();
    assert_eq!(holders.len(), people.len());
    let before = s.log().await;
    for person in &people {
        let expected = json!({ "user_id": person.id, "shown": false, "given_at": null });
        assert!(holders.contains(&expected), "{holders:?}");
        let profile = s.ann.get(&s.of(person)).await.ok(200);
        assert_eq!(profile, json!({ "badges": [], "given_before": [badge] }));
        let path = format!("{}/{badge}", s.of(person));
        let again = s.ann.put(&path, json!({ "reason": "again" })).await.ok(409);
        assert_eq!(again["error"]["message"], "They were given this badge before.");
        let entry = before.iter().find(|e| e["user_id"] == json!(person.id)).unwrap();
        assert_eq!(entry["details"], json!({ "emoji": "🧭", "name": "Lost again" }));
    }
    // One entry for making it, and one for each person.
    assert_eq!(before.len(), people.len() + 1);
    for person in &people {
        let path = format!("{}/{badge}", s.of(person));
        s.ann.delete(&path).await.ok(204);
        s.ann.delete(&path).await.ok(404);
        assert_eq!(s.seen(person, person).await, []);
        s.ann.put(&path, json!({ "reason": "again" })).await.ok(409);
    }
    let holders = s.ann.get(&format!("{}/{badge}/people", s.badges())).await.ok(200);
    assert_eq!(holders, json!([]));
}

#[sqlx::test]
async fn others_hear_only_of_what_they_can_see(db: PgPool) {
    let s = Scene::start(db).await;
    let badge = s.make("Lost again").await;
    let other = s.make("Torch keeper").await;
    let (mut bob, mut cy) = (connect(&s.bob).await, connect(&s.cy).await);
    let changed = json!({ "type": "badges_changed", "server_id": s.id });

    for badge in [&badge, &other] {
        s.give(badge, &s.bob).await;
        assert_eq!(bob.next_of("badges_changed").await, changed);
    }
    answer(&s.bob, &badge, false).await;
    s.bob.delete(&format!("/me/badges/{other}")).await.ok(204);
    s.ann.delete(&format!("{}/{other}", s.of(&s.bob))).await.ok(204);
    // The next thing that Cy hears of is this.
    s.ann.say(&s.channel, "hello").await;
    assert_eq!(cy.next().await["kind"], "message_created");

    answer(&s.bob, &badge, true).await;
    let told = cy.next().await;
    assert_eq!((&told["kind"], &told["user_id"]), (&json!("member_updated"), &json!(s.bob.id)));
    // Showing it again changes nothing.
    answer(&s.bob, &badge, true).await;
    s.ann.delete(&format!("{}/{badge}", s.of(&s.bob))).await.ok(204);
    assert_eq!(cy.next().await["kind"], "member_updated");
    s.ann.delete(&format!("{}/{badge}", s.badges())).await.ok(204);
    assert_eq!(cy.next().await["kind"], "server_updated");
    s.ann.say(&s.channel, "bye").await;
    assert_eq!(cy.next().await["kind"], "message_created");
}

#[sqlx::test]
async fn a_badge_stays_as_it_was_given(db: PgPool) {
    let s = Scene::start(db).await;
    let badge = s.make("Lost again").await;
    let path = format!("{}/{badge}", s.badges());
    let changed = s.ann.patch(&path, json!({ "name": "Lost", "emoji": "🥕" })).await.ok(200);
    let expected = json!({
        "id": badge, "emoji": "🥕", "custom_id": null, "name": "Lost", "is_given": false
    });
    assert_eq!(changed, expected);
    // Another spelling of its own name is no conflict.
    s.ann.patch(&path, json!({ "name": "LOST" })).await.ok(200);
    s.ann.patch(&path, json!({})).await.ok(200);

    s.give(&badge, &s.bob).await;
    s.ann.patch(&path, json!({ "name": "Rude" })).await.ok(409);
    // Also after they said no, because that would give it away.
    s.bob.delete(&format!("/me/badges/{badge}")).await.ok(204);
    s.ann.patch(&path, json!({ "name": "Rude" })).await.ok(409);
    assert_eq!(s.ann.get(&s.badges()).await.ok(200)[0]["is_given"], true);

    let actions: Vec<Value> =
        s.log().await.iter().map(|e| json!([e["action"], e["details"]])).collect();
    let expected = json!([
        ["badge_given", { "emoji": "🥕", "name": "LOST" }],
        ["badge_updated", { "name": { "from": "Lost", "to": "LOST" } }],
        ["badge_updated", { "emoji": { "from": "🧭", "to": "🥕" },
            "name": { "from": "Lost again", "to": "Lost" } }],
        ["badge_created", { "emoji": "🧭", "name": "Lost again" }],
    ]);
    assert_eq!(json!(actions), expected);
}

#[sqlx::test]
async fn badges_need_an_emoji_a_free_name_and_a_reason(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let badge = s.make("Lost again").await;
    let long = "x".repeat(31);
    for (emoji, name) in [("", "a"), ("a", "a"), ("🧭🧭", "a"), ("🧭", " "), ("🧭", &long)]
    {
        let body = json!({ "emoji": emoji, "name": name });
        s.ann.post(&s.badges(), body.clone()).await.ok(400);
        s.ann.patch(&format!("{}/{badge}", s.badges()), body).await.ok(400);
    }
    let taken = json!({ "emoji": "🥕", "name": "LOST AGAIN" });
    let refused = s.ann.post(&s.badges(), taken.clone()).await.ok(409);
    assert_eq!(refused["error"]["message"], "There is already a badge with this name.");
    let other = s.make("Torch keeper").await;
    s.ann.patch(&format!("{}/{other}", s.badges()), taken.clone()).await.ok(409);
    // Each server has its own.
    let (elsewhere, _) = s.ann.create_server().await;
    let foreign = s.ann.post(&format!("/servers/{elsewhere}/badges"), taken).await.ok(201);
    let foreign = text(&foreign["id"]);

    let path = format!("{}/{badge}", s.of(&s.bob));
    for reason in ["", "  ", "two\nlines", &"x".repeat(151)] {
        s.ann.put(&path, json!({ "reason": reason })).await.ok(400);
    }
    let reason = json!({ "reason": "x" });
    s.ann.put(&format!("{}/{foreign}", s.of(&s.bob)), reason.clone()).await.ok(404);
    s.ann.delete(&format!("{}/{foreign}", s.of(&s.bob))).await.ok(404);
    s.ann.patch(&format!("{}/{foreign}", s.badges()), json!({})).await.ok(404);
    s.ann.delete(&format!("{}/{foreign}", s.badges())).await.ok(404);
    s.ann.get(&format!("{}/{foreign}/people", s.badges())).await.ok(404);

    sqlx::query(
        "INSERT INTO badges (id, server_id, emoji, name)
         SELECT gen_random_uuid(), $1, '🧭', 'b' || n FROM generate_series(1, 48) n",
    )
    .bind(s.id.parse::<uuid::Uuid>().unwrap())
    .execute(&db)
    .await
    .unwrap();
    s.ann.post(&s.badges(), json!({ "emoji": "🧭", "name": "one more" })).await.ok(409);
}

#[sqlx::test]
async fn leaving_forgets_the_badges_and_a_deleted_giver_the_name(db: PgPool) {
    let s = Scene::start(db).await;
    s.ann.give_role(&s.id, &s.cy, json!(["give_badges"])).await;
    let badge = s.make("Lost again").await;
    // One can also give oneself a badge.
    for person in [&s.bob, &s.cy] {
        let path = format!("{}/{badge}", s.of(person));
        s.cy.put(&path, json!({ "reason": "For the map" })).await.ok(204);
        answer(person, &badge, true).await;
    }
    s.cy.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    let seen = s.ann.get(&s.of(&s.bob)).await.ok(200);
    assert_eq!(seen["badges"][0]["given_by"], Value::Null);
    assert_eq!(seen["badges"][0]["given_by_name"], Value::Null);
    assert_eq!(seen["badges"][0]["reason"], "For the map");

    s.bob.delete(&format!("/servers/{}/members/{}", s.id, s.bob.id)).await.ok(204);
    s.bob.put(&format!("/me/badges/{badge}"), json!({ "shown": true })).await.ok(404);
    let code = s.ann.invite(&s.id).await;
    s.bob.post("/invites/accept", json!({ "code": code })).await.ok(200);
    assert_eq!(s.seen(&s.bob, &s.bob).await, []);
    s.give(&badge, &s.bob).await;
}

#[sqlx::test]
async fn a_badge_can_have_an_emoji_of_the_server(db: PgPool) {
    let s = Scene::start(db).await;
    let dance = emoji::add(&s.ann, &s.id, "dance").await;
    let body = json!({ "custom_id": dance, "name": "Dancer" });
    let made = s.ann.post(&s.badges(), body).await.ok(201);
    assert_eq!((&made["emoji"], &made["custom_id"]), (&json!(":dance:"), &json!(dance)));
    let badge = text(&made["id"]);
    let path = format!("{}/{badge}", s.badges());
    let plain = s.ann.patch(&path, json!({ "emoji": "🧭" })).await.ok(200);
    assert_eq!((&plain["emoji"], &plain["custom_id"]), (&json!("🧭"), &Value::Null));
    s.ann.patch(&path, json!({ "custom_id": dance })).await.ok(200);
    s.ann.post(&s.badges(), json!({ "name": "None" })).await.ok(400);

    // Not one of another server.
    let (elsewhere, _) = s.ann.create_server().await;
    let foreign = emoji::add(&s.ann, &elsewhere, "foreign").await;
    let body = json!({ "custom_id": foreign, "name": "Foreign" });
    s.ann.post(&s.badges(), body.clone()).await.ok(409);
    s.ann.patch(&path, body).await.ok(409);

    // The badge outlives the emoji, also when whoever added that deletes their account.
    s.give(&badge, &s.bob).await;
    answer(&s.bob, &badge, true).await;
    s.ann.delete(&format!("/servers/{}/emoji/{dance}", s.id)).await.ok(204);
    s.ann.post(&s.badges(), json!({ "custom_id": dance, "name": "Again" })).await.ok(409);
    sqlx::query("DELETE FROM emoji").execute(&s.server.db).await.unwrap();
    let seen = s.cy.get(&s.of(&s.bob)).await.ok(200);
    let seen = &seen["badges"][0];
    assert_eq!((&seen["emoji"], &seen["custom_id"]), (&json!(":dance:"), &Value::Null));
}

#[sqlx::test]
async fn rank_and_a_timeout_do_not_matter_for_taking_one_away(db: PgPool) {
    let s = Scene::start(db).await;
    let badge = s.make("Lost again").await;
    s.ann.give_role(&s.id, &s.cy, json!(["give_badges"])).await;
    for person in [&s.ann, &s.bob] {
        s.give(&badge, person).await;
        answer(person, &badge, true).await;
    }
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    for person in [&s.ann, &s.bob] {
        s.cy.delete(&format!("{}/{badge}", s.of(person))).await.ok(204);
        assert_eq!(s.seen(person, person).await, []);
    }
    // Nobody gives or takes badges during a timeout of their own.
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.cy.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    s.cy.delete(&format!("{}/{badge}", s.of(&s.bob))).await.ok(403);
}

#[sqlx::test]
async fn of_two_who_give_the_same_badge_at_once_one_is_refused(db: PgPool) {
    let s = Scene::start(db).await;
    let badge = s.make("Lost again").await;
    s.ann.give_role(&s.id, &s.cy, json!(["give_badges"])).await;
    let path = format!("{}/{badge}", s.of(&s.bob));
    let (one, other) = tokio::join!(
        s.ann.put(&path, json!({ "reason": "ann" })),
        s.cy.put(&path, json!({ "reason": "cy" }))
    );
    let mut statuses = [one.status, other.status];
    statuses.sort();
    assert_eq!(statuses, [204, 409]);
    assert_eq!(s.seen(&s.bob, &s.bob).await.len(), 1);
}
