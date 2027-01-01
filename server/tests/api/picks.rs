//! Who picks the next game or film. When a pass ends is tested in `src/picks.rs`.

use serde_json::{Value, json};
use sqlx::PgPool;
use time::{Duration, OffsetDateTime};

use crate::{
    common::{Client, PASSWORD, Reply, TestServer, text},
    keys::Phone,
    table::joined,
};

struct Scene {
    server: TestServer,
    id: String,
    text_channel: String,
    channel: String,
    ann: Client,
    bob: Client,
    cat: Client,
}

impl Scene {
    async fn new(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, text_channel) = ann.create_server().await;
        let channel = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        Self { server, id, text_channel, channel, ann, bob, cat }
    }

    /// Everyone is on the list: Ann, Bob, Cat.
    async fn with_list(db: PgPool) -> Self {
        let s = Self::new(db).await;
        for person in [&s.ann, &s.bob, &s.cat] {
            s.join(person).await.ok(200);
        }
        s
    }

    fn path(&self, what: &str) -> String {
        format!("/channels/{}/picks{what}", self.channel)
    }

    async fn join(&self, person: &Client) -> Reply {
        person.put(&self.path("/me"), Value::Null).await
    }

    async fn pass(&self, person: &Client) -> Reply {
        person.put(&self.path("/me/pass"), Value::Null).await
    }

    async fn people(&self, who: &Client) -> Vec<Value> {
        who.get(&self.path("")).await.ok(200)["people"].as_array().unwrap().clone()
    }

    async fn deny_bob(&self, permissions: Value) {
        let path = format!("/channels/{}/overrides/members/{}", self.channel, self.bob.id);
        let body = json!({ "deny": permissions, "knows_parts": true });
        self.ann.put(&path, body).await.ok(204);
    }
}

fn day(days_from_now: i64) -> String {
    (OffsetDateTime::now_utc() + Duration::days(days_from_now)).date().to_string()
}

pub async fn choose(person: &Client, channel: &str, choice: &str) -> Reply {
    let body = json!({ "choice": choice, "day": day(0) });
    person.post(&format!("/channels/{channel}/picks/me/chosen"), body).await
}

fn names(people: &[Value]) -> Vec<String> {
    people.iter().map(|person| text(&person["name"])).collect()
}

#[sqlx::test]
async fn whoever_waited_longest_comes_first(db: PgPool) {
    let s = Scene::new(db).await;
    assert!(s.people(&s.bob).await.is_empty());
    for person in [&s.ann, &s.bob] {
        s.join(person).await.ok(200);
    }
    let new = json!({ "user_id": s.ann.id, "name": "ann", "last_turn": null, "choice": null,
                      "passed": false });
    assert_eq!(s.people(&s.bob).await[0], new);

    let list = choose(&s.ann, &s.channel, " Alien ").await.ok(200);
    let turn = json!({ "user_id": s.ann.id, "name": "ann", "last_turn": day(0),
                       "choice": "Alien", "passed": false });
    assert_eq!(list["people"][1], turn);
    // New people start at the end, and being on the list already changes nothing.
    s.join(&s.cat).await.ok(200);
    s.join(&s.bob).await.ok(200);
    assert_eq!(names(&s.people(&s.ann).await), ["bob", "ann", "cat"]);

    // Out of turn. Bob, who is away, keeps his place.
    choose(&s.cat, &s.channel, "Heat").await.ok(200);
    choose(&s.ann, &s.channel, "").await.ok(200);
    let people = s.people(&s.ann).await;
    assert_eq!(names(&people), ["bob", "cat", "ann"]);
    // Only the last one is kept, also when nothing was typed.
    assert_eq!(people[2]["choice"], Value::Null);
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_picks"], true);
}

#[sqlx::test]
async fn people_who_press_at_once_all_get_a_place(db: PgPool) {
    let s = Scene::with_list(db).await;
    let all = [&s.ann, &s.bob, &s.cat].map(|person| choose(person, &s.channel, "x"));
    for reply in futures_util::future::join_all(all).await {
        reply.ok(200);
    }
    assert_eq!(s.people(&s.ann).await.len(), 3);
}

#[sqlx::test]
async fn a_pass_keeps_the_place(db: PgPool) {
    let s = Scene::with_list(db).await;
    // Without a call there is no evening.
    s.pass(&s.bob).await.ok(409);
    let mut bobs = Phone::new(&s.bob, &s.channel).await;
    bobs.join().await;
    bobs.create_group().await;
    let _cats = joined(&mut bobs, &s.cat, &s.channel).await;
    s.pass(&s.ann).await.ok(409);

    let passed = async || -> Vec<bool> {
        s.people(&s.ann).await.iter().map(|p| p["passed"].as_bool().unwrap()).collect()
    };
    let list = s.pass(&s.bob).await.ok(200);
    assert_eq!(list["people"][1]["passed"], true);
    s.pass(&s.cat).await.ok(200);
    assert_eq!(names(&s.people(&s.ann).await), ["ann", "bob", "cat"]);
    assert_eq!(passed().await, [false, true, true]);
    // Only one's own pass ends, by taking it back, by choosing and by leaving the list.
    s.bob.delete(&s.path("/me/pass")).await.ok(200);
    assert_eq!(passed().await, [false, false, true]);
    s.pass(&s.bob).await.ok(200);
    choose(&s.bob, &s.channel, "Alien").await.ok(200);
    assert_eq!(passed().await, [false, true, false]);
    s.cat.delete(&s.path("/me")).await.ok(204);
    s.pass(&s.cat).await.ok(409);
    s.join(&s.cat).await.ok(200);
    assert_eq!(passed().await, [false, false, false]);
}

#[sqlx::test]
async fn people_take_themselves_off_and_nothing_stays(db: PgPool) {
    let s = Scene::with_list(db.clone()).await;
    choose(&s.bob, &s.channel, "Alien").await.ok(200);
    s.bob.delete(&s.path("/me")).await.ok(204);
    s.bob.delete(&s.path("/me")).await.ok(204);
    choose(&s.bob, &s.channel, "Alien").await.ok(409);
    assert_eq!(names(&s.people(&s.bob).await), ["ann", "cat"]);
    // Back at the end, with nothing from before.
    s.join(&s.bob).await.ok(200);
    let people = s.people(&s.bob).await;
    assert_eq!(names(&people), ["ann", "cat", "bob"]);
    assert_eq!((&people[2]["last_turn"], &people[2]["choice"]), (&Value::Null, &Value::Null));

    // Also where they may not write, or see the channel any more.
    s.deny_bob(json!(["view_channel"])).await;
    s.bob.delete(&s.path("/me")).await.ok(204);
    assert_eq!(names(&s.people(&s.ann).await), ["ann", "cat"]);

    // Leaving the server and deleting the account.
    s.cat.delete(&format!("/servers/{}/members/{}", s.id, s.cat.id)).await.ok(204);
    assert_eq!(names(&s.people(&s.ann).await), ["ann"]);
    s.deny_bob(json!([])).await;
    s.join(&s.bob).await.ok(200);
    s.bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    assert_eq!(names(&s.people(&s.ann).await), ["ann"]);

    s.ann.delete(&format!("/channels/{}", s.channel)).await.ok(204);
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM picks").fetch_one(&db).await.unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn permissions_decide_who_sees_and_changes_it(db: PgPool) {
    let s = Scene::with_list(db).await;
    let cat = s.path(&format!("/{}", s.cat.id));
    s.bob.delete(&cat).await.ok(403);

    // Whoever may not write can look.
    s.deny_bob(json!(["send_messages"])).await;
    assert_eq!(s.people(&s.bob).await.len(), 3);
    s.join(&s.bob).await.ok(403);
    s.pass(&s.bob).await.ok(403);
    choose(&s.bob, &s.channel, "x").await.ok(403);

    // For whoever can't see the channel, and for strangers, there is nothing.
    s.deny_bob(json!(["view_channel"])).await;
    let zoe = s.server.admin("zoe").await;
    for who in [&s.bob, &zoe] {
        who.get(&s.path("")).await.ok(404);
        s.join(who).await.ok(404);
        s.pass(who).await.ok(404);
        who.delete(&s.path("/me/pass")).await.ok(404);
        choose(who, &s.channel, "x").await.ok(404);
        who.delete(&cat).await.ok(404);
    }
    s.server.anyone().get(&s.path("")).await.ok(401);
    // The same answer for a channel that is hidden and one that never was.
    zoe.delete(&s.path("/me")).await.ok(204);
    zoe.delete(&format!("/channels/{}/picks/me", uuid::Uuid::new_v4())).await.ok(204);
    assert_eq!(s.people(&s.ann).await.len(), 3);

    s.ann.delete(&cat).await.ok(204);
    s.ann.delete(&cat).await.ok(404);
    assert_eq!(names(&s.people(&s.ann).await), ["ann", "bob"]);
    let log = s.ann.get(&format!("/servers/{}/log?action=picker_removed", s.id)).await.ok(200);
    assert_eq!(log["entries"].as_array().unwrap().len(), 1);
    let entry = &log["entries"][0];
    assert_eq!((&entry["user_id"], &entry["details"]), (&json!(s.cat.id), &json!({})));
}

#[sqlx::test]
async fn what_someone_types_has_limits(db: PgPool) {
    let s = Scene::with_list(db.clone()).await;
    for bad in ["two\nlines", "a\u{202E}b", &"é".repeat(101)] {
        choose(&s.bob, &s.channel, bad).await.ok(400);
    }
    let path = s.path("/me/chosen");
    for bad in [day(-3), day(3), "today".into()] {
        s.bob.post(&path, json!({ "day": bad })).await.ok(400);
    }
    // Where it is already tomorrow.
    let list = s.bob.post(&path, json!({ "day": day(1) })).await.ok(200);
    assert_eq!(list["people"][2]["last_turn"], json!(day(1)));
    choose(&s.bob, &s.channel, &"é".repeat(100)).await.ok(200);

    s.ann.put(&format!("/channels/{}/picks/me", s.text_channel), Value::Null).await.ok(409);

    s.cat.delete(&s.path("/me")).await.ok(204);
    sqlx::raw_sql(
        "INSERT INTO users (id, username, display_name, password_hash)
             SELECT gen_random_uuid(), 'crowd' || n, 'x', '' FROM generate_series(1, 98) n",
    )
    .execute(&db)
    .await
    .unwrap();
    s.server.allow_changes_without_event("members").await;
    for query in [
        "INSERT INTO members (server_id, user_id, joined_seq)
             SELECT $1, id, 0 FROM users WHERE username LIKE 'crowd%' AND $2 IS NOT NULL",
        "INSERT INTO picks (server_id, channel_id, user_id, place)
             SELECT $1, $2, id, 100 + row_number() OVER () FROM users
             WHERE username LIKE 'crowd%'",
    ] {
        let id = |id: &str| id.parse::<uuid::Uuid>().unwrap();
        sqlx::query(query).bind(id(&s.id)).bind(id(&s.channel)).execute(&db).await.unwrap();
    }
    s.join(&s.cat).await.ok(409);
    s.join(&s.bob).await.ok(200);
}

#[sqlx::test]
async fn whoever_sees_the_channel_hears_of_it(db: PgPool) {
    let s = Scene::new(db.clone()).await;
    let lounge = json!({ "name": "lounge", "kind": "voice" });
    let lounge = s.ann.post(&format!("/servers/{}/channels", s.id), lounge).await.ok(201);
    let lounge = text(&lounge["id"]);
    let mut bobs = s.bob.live(json!({})).await;
    let mut cats = s.cat.live(json!({})).await;
    bobs.next_of("ready").await;
    cats.next_of("ready").await;
    s.join(&s.ann).await.ok(200);
    let news = bobs.next_of("picks_changed").await;
    assert_eq!(
        news,
        json!({ "type": "picks_changed", "server_id": s.id, "channel_id": s.channel })
    );
    cats.next_of("picks_changed").await;
    // Nothing about it is stored.
    let kinds: Vec<String> =
        sqlx::query_scalar("SELECT kind FROM events").fetch_all(&db).await.unwrap();
    assert!(!kinds.iter().any(|kind| kind.contains("pick")), "{kinds:?}");

    s.deny_bob(json!(["view_channel"])).await;
    bobs.next_of("access_changed").await;
    cats.next_of("access_changed").await;
    choose(&s.ann, &s.channel, "Alien").await.ok(200);
    cats.next_of("picks_changed").await;
    s.ann.put(&format!("/channels/{lounge}/picks/me"), Value::Null).await.ok(200);
    // Bob hears of the second channel, and never heard of the turn in the first.
    assert_eq!(bobs.next_of("picks_changed").await["channel_id"], json!(lounge));
}
