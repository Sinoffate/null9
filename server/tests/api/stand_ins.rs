//! A stand-in for an owner who is away. The numbers are those of "How it is tested" in
//! `docs/stepping-in.md`.

use std::{
    collections::{BTreeMap, BTreeSet},
    time::Duration,
};

use null9_server::stand_ins::{an_hour_passed, give, look_up_gift};
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;
use tokio::time::timeout;
use uuid::Uuid;

use crate::{
    common::{Client, Live, PASSWORD, Reply, TestServer, text},
    guests::addresses,
    two_factor::turn_on,
};

/// Ann owns a server, Bob has a second step, Dan is an administrator, and Eve is a member.
struct Group {
    server: TestServer,
    id: String,
    channel: String,
    ann: Client,
    bob: Client,
    dan: Client,
    eve: Client,
    codes: Vec<String>,
}

impl Group {
    async fn new(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let bob = server.join(&ann, &id, "bob").await;
        let dan = server.join(&ann, &id, "dan").await;
        let eve = server.join(&ann, &id, "eve").await;
        ann.give_role(&id, &dan, json!(["administrator"])).await;
        let (_, codes) = turn_on(&bob).await;
        ann.post("/me/here", Value::Null).await.ok(204);
        Self { server, id, channel, ann, bob, dan, eve, codes }
    }

    /// With Bob as the stand-in.
    async fn waiting(db: PgPool) -> Self {
        let mut group = Self::new(db).await;
        group.pick(&group.bob).await.ok(204);
        group.accept().await.ok(204);
        group
    }

    /// In the last 14 days.
    async fn stepping(db: PgPool) -> Self {
        let mut group = Self::waiting(db).await;
        group.hours(30 * 24 + 1).await;
        group.step_in().await.ok(204);
        group
    }

    /// Bob owns the server, and Ann can take it back.
    async fn changed(db: PgPool) -> Self {
        let group = Self::stepping(db).await;
        group.hours(14 * 24 + 1).await;
        assert_eq!(group.owner().await, group.bob.id);
        group
    }

    fn path(&self, rest: &str) -> String {
        format!("/servers/{}{rest}", self.id)
    }

    fn proof(&mut self) -> Value {
        json!({ "password": PASSWORD, "code": self.codes.pop().unwrap() })
    }

    async fn pick(&self, who: &Client) -> Reply {
        let body = json!({ "user_id": who.id, "days": 30, "password": PASSWORD });
        self.ann.put(&self.path("/stand-in"), body).await
    }

    async fn accept(&mut self) -> Reply {
        let proof = self.proof();
        self.bob.post(&self.path("/stand-in/accept"), proof).await
    }

    async fn step_in(&mut self) -> Reply {
        let proof = self.proof();
        self.bob.post(&self.path("/stand-in/step-in"), proof).await
    }

    /// Once Bob owns it.
    async fn delete_server(&mut self) -> Reply {
        let proof = self.proof();
        self.bob.post(&self.path("/delete"), proof).await
    }

    async fn take_back(&self) -> Reply {
        self.ann.post(&self.path("/take-back"), json!({ "password": PASSWORD })).await
    }

    /// As if the server had run this long since the last change.
    async fn hours(&self, hours: i32) {
        for table in ["stand_ins", "owner_changes"] {
            let query = format!("UPDATE {table} SET hours = $1");
            sqlx::query(sqlx::AssertSqlSafe(query))
                .bind(hours - 1)
                .execute(&self.server.db)
                .await
                .unwrap();
        }
        an_hour_passed(&self.server.db).await.unwrap();
    }

    async fn count(&self) -> Option<i32> {
        let query = "SELECT hours FROM stand_ins";
        sqlx::query_scalar(query).fetch_optional(&self.server.db).await.unwrap()
    }

    async fn phase(&self) -> Option<String> {
        let query = "SELECT phase FROM stand_ins";
        sqlx::query_scalar(query).fetch_optional(&self.server.db).await.unwrap()
    }

    async fn has_way_back(&self) -> bool {
        let query = "SELECT EXISTS (SELECT FROM owner_changes WHERE NOT by_host)";
        sqlx::query_scalar(query).fetch_one(&self.server.db).await.unwrap()
    }

    async fn owner(&self) -> String {
        let query = "SELECT owner_id FROM servers WHERE id = $1";
        let id = self.id.parse::<Uuid>().unwrap();
        let owner: Uuid =
            sqlx::query_scalar(query).bind(id).fetch_one(&self.server.db).await.unwrap();
        owner.to_string()
    }

    async fn is_a_member(&self, who: &Client) -> bool {
        let query = "SELECT EXISTS (SELECT FROM members WHERE user_id = $1)";
        let id = who.id.parse::<Uuid>().unwrap();
        sqlx::query_scalar(query).bind(id).fetch_one(&self.server.db).await.unwrap()
    }

    /// The newest first: what was done, why or how, and whether the server did it by itself.
    async fn log(&self) -> Vec<(String, String, bool)> {
        let log = self.dan.get(&self.path("/log")).await.ok(200);
        let about = ["stand_in_", "step_in_", "owner_changed", "way_back_"];
        let entries = log["entries"].as_array().unwrap().iter();
        let ours = entries.filter(|entry| {
            about.iter().any(|start| entry["action"].as_str().unwrap().starts_with(start))
        });
        ours.map(|entry| {
            let details = &entry["details"];
            let why = details["why"].as_str().or(details["how"].as_str()).unwrap_or_default();
            (text(&entry["action"]), why.to_owned(), entry["by_server"] == true)
        })
        .collect()
    }

    /// The same people on a new start of the server, which has forgotten all tries.
    async fn restart(&mut self) {
        let server = TestServer::start(self.server.db.clone()).await;
        for person in [&mut self.ann, &mut self.bob, &mut self.dan, &mut self.eve] {
            *person = person.on(&server);
        }
        self.server = server;
    }
}

async fn shown(person: &Client) -> Value {
    person.get("/me/stand-ins").await.ok(200)
}

#[track_caller]
fn code(reply: Reply, status: u16) -> String {
    text(&reply.ok(status)["error"]["code"])
}

/// Everything from the question to the way back, and what each side reads meanwhile.
#[sqlx::test]
async fn a_stand_in_gets_the_server_and_the_old_owner_can_take_it_back(db: PgPool) {
    let mut g = Group::new(db).await;
    let has = g.ann.get(&g.path("")).await.ok(200);
    assert_eq!((&has["has_stand_ins"], &has["owner_change"]), (&json!(true), &Value::Null));

    g.pick(&g.bob).await.ok(204);
    let asked = &shown(&g.bob).await["stand_ins"][0];
    assert_eq!((&asked["part"], &asked["phase"]), (&json!("stand_in"), &json!("asked")));
    assert_eq!((&asked["owner"]["username"], &asked["days_left"]), (&json!("ann"), &json!(14)));
    assert!(asked.get("days").is_none(), "{asked}");
    g.accept().await.ok(204);
    assert_eq!(shown(&g.ann).await["stand_ins"][0]["phase"], "waiting");

    g.hours(10 * 24 + 1).await;
    let count = &shown(&g.ann).await["stand_ins"][0];
    assert_eq!((&count["days"], &count["days_gone"]), (&json!(30), &json!(10)));
    assert!(shown(&g.dan).await["stand_ins"].as_array().unwrap().is_empty());

    g.hours(30 * 24 + 1).await;
    assert_eq!(shown(&g.bob).await["stand_ins"][0]["can_step_in"], true);
    g.step_in().await.ok(204);
    for (person, part) in [(&g.ann, "owner"), (&g.bob, "stand_in"), (&g.dan, "administrator")] {
        let runs = &shown(person).await["stand_ins"][0];
        assert_eq!((&runs["part"], &runs["phase"]), (&json!(part), &json!("stepping")));
        assert_eq!(runs["days_left"], 14);
    }
    assert!(shown(&g.eve).await["stand_ins"].as_array().unwrap().is_empty());

    g.hours(14 * 24).await;
    assert_eq!(g.owner().await, g.ann.id);
    an_hour_passed(&g.server.db).await.unwrap();
    assert_eq!(g.owner().await, g.bob.id);
    let line = &g.eve.get(&g.path("")).await.ok(200)["owner_change"];
    assert_eq!(line["old_owner"]["username"], "ann");
    assert_eq!((&line["new_owner"]["username"], &line["by_host"]), (&json!("bob"), &json!(false)));
    for person in [&g.ann, &g.bob] {
        let back = shown(person).await;
        assert_eq!(back["stand_ins"], json!([]));
        assert_eq!(back["ways_back"][0]["days_left"], 30);
        assert_eq!(back["ways_back"][0]["is_news"], true);
        person.post(&g.path("/stand-in/seen"), Value::Null).await.ok(204);
        assert_eq!(shown(person).await["ways_back"][0]["is_news"], false);
    }
    assert_eq!(shown(&g.eve).await, json!({ "stand_ins": [], "ways_back": [] }));
    g.eve.post(&g.path("/stand-in/seen"), Value::Null).await.ok(404);

    // Neither a timeout nor the lack of any role stops the old owner.
    let minutes = json!({ "minutes": 60 });
    g.bob.put(&g.path(&format!("/timeouts/{}", g.ann.id)), minutes).await.ok(200);
    g.eve.post(&g.path("/take-back"), json!({ "password": PASSWORD })).await.ok(404);
    let wrong = json!({ "password": "not the password" });
    g.ann.post(&g.path("/take-back"), wrong).await.ok(403);
    g.take_back().await.ok(204);
    assert_eq!(g.owner().await, g.ann.id);
    g.take_back().await.ok(404);
    assert_eq!(g.phase().await, None);
    assert!(g.is_a_member(&g.bob).await);
    assert_eq!(g.ann.get(&g.path("")).await.ok(200)["owner_change"], Value::Null);

    let entry = |action: &str, why: &str, by_server| (action.into(), why.into(), by_server);
    let wanted = [
        entry("owner_changed", "taken_back", false),
        entry("owner_changed", "stepped_in", true),
        entry("stand_in_ended", "stepped_in", true),
        entry("step_in_started", "", false),
        entry("stand_in_accepted", "", false),
        entry("stand_in_asked", "", false),
    ];
    assert_eq!(g.log().await, wanted);
}

/// Number 1.
#[sqlx::test]
async fn only_a_sign_of_the_owner_sets_the_count_to_zero(db: PgPool) {
    let g = Group::waiting(db.clone()).await;
    // Another server of the same owner, and one of someone else with the same stand-in.
    let (other, _) = g.ann.create_server().await;
    let host = g.server.admin("host").await;
    let (foreign, _) = host.create_server().await;
    for (owner, id) in [(&g.ann, &other), (&host, &foreign)] {
        let invite = json!({ "code": owner.invite(id).await });
        g.bob.post("/invites/accept", invite).await.ok(200);
        sqlx::query(
            "INSERT INTO stand_ins (server_id, owner_id, stand_in_id, phase, days)
             VALUES ($1, $2, $3, 'waiting', 30)",
        )
        .bind(id.parse::<Uuid>().unwrap())
        .bind(owner.id.parse::<Uuid>().unwrap())
        .bind(g.bob.id.parse::<Uuid>().unwrap())
        .execute(&db)
        .await
        .unwrap();
    }
    let counts = async || {
        let query = "SELECT (SELECT sum(hours) FROM stand_ins WHERE owner_id = $1),
                 (SELECT sum(hours) FROM stand_ins WHERE owner_id <> $1)";
        let owner = g.ann.id.parse::<Uuid>().unwrap();
        sqlx::query_as::<_, (i64, i64)>(query).bind(owner).fetch_one(&db).await.unwrap()
    };
    g.hours(100).await;

    // A phone and an open window, which both ask the server for a lot.
    let mut phone = g.ann.quiet().await;
    phone.next().await;
    let mut live = g.ann.live(json!({})).await;
    live.next_of("ready").await;
    g.eve.say(&g.channel, "hello").await;
    live.next_of("message_created").await;
    sqlx::query("UPDATE sessions SET last_used_at = now() - interval '2 hours'")
        .execute(&db)
        .await
        .unwrap();
    let voice = g.ann.voice_channel(&g.id).await;
    let mut asked = 0;
    for (path, methods) in addresses() {
        if !methods.contains(&Method::GET) || path.starts_with("/guest") {
            continue;
        }
        let path = path
            .replace("{server}", &g.id)
            .replace("{channel}", &g.channel)
            .replace("{user}", &g.bob.id);
        let path: Vec<_> = path.split('/').collect();
        let nobody = Uuid::new_v4().to_string();
        let path: Vec<_> =
            path.iter().map(|part| if part.starts_with('{') { &*nobody } else { part }).collect();
        g.ann.get(&path.join("/")).await;
        asked += 1;
    }
    assert!(asked > 60, "{asked}");
    // Wrong passwords could be anyone's, and a setting is not on the list.
    let wrong = json!({ "username": "ann", "password": "not the password" });
    g.server.anyone().post("/sign-in", wrong).await.ok(401);
    let wrong = json!({ "password": "not the password" });
    g.ann.post("/me/two-factor", wrong).await.ok(403);
    g.ann.put("/me/do-not-disturb", json!({ "on": true })).await.ok(204);
    // What others do, and what the owner of another server does.
    g.bob.post("/me/here", Value::Null).await.ok(204);
    g.eve.post("/me/here", Value::Null).await.ok(204);
    assert_eq!(counts().await, (200, 100));

    let nonce = json!(Uuid::new_v4());
    let message = json!({ "body": "back", "nonce": nonce });
    let messages = format!("/channels/{}/messages", g.channel);
    let change = json!({ "current": PASSWORD, "new": PASSWORD });
    let signs = [
        (Method::POST, "/me/here".to_owned(), Value::Null, 204),
        (Method::POST, messages.clone(), message.clone(), 201),
        // The app had not heard back.
        (Method::POST, messages, message, 200),
        (Method::POST, format!("/channels/{voice}/call"), json!({}), 200),
        (Method::POST, "/me/two-factor".into(), json!({ "password": PASSWORD }), 200),
        (Method::PUT, "/me/password".into(), change, 204),
    ];
    for (method, path, body, status) in signs {
        g.hours(100).await;
        g.ann.send(method, &path, Some(body)).await.ok(status);
        assert_eq!(counts().await, (0, 100), "{path}");
    }
    g.hours(100).await;
    g.server.sign_in("ann").await;
    assert_eq!(counts().await, (0, 100));
}

/// The only places where a sign is noted. Whoever adds one has to say so in `stand_ins.rs` and
/// in `docs/stepping-in.md`.
#[test]
fn a_list_names_what_counts_as_a_sign() {
    let sources = Sources::read();
    let wanted = [
        "accounts::change_password",
        "accounts::sign_in",
        // Joining a call, in a channel and in a private conversation.
        "calls::join",
        "direct/calls::join",
        "messages::create",
        "own_login::confirm",
        "own_login::sign_in",
        "stand_ins::here",
        "two_factor::with_proof",
    ];
    let found = sources.callers_of("stand_ins", "owner_is_here");
    assert_eq!(found, wanted.map(str::to_owned).into());
    // Whatever checks a password is one of these. A spare that takes over starts all counts anew.
    let wanted = [
        "accounts::change_password",
        "accounts::sign_in",
        "spare/taking_over::who_asks",
        "two_factor::with_proof",
    ];
    let found = sources.callers_of("auth", "verify_password");
    assert_eq!(found, wanted.map(str::to_owned).into());
}

/// Number 3, without the takeovers, which are in `spare.rs`.
#[sqlx::test]
async fn a_backup_starts_every_time_anew(db: PgPool) {
    let anew = async || {
        sqlx::query("SELECT stand_ins_start_anew()").execute(&db).await.unwrap();
    };
    let mut g = Group::new(db.clone()).await;
    // The owner may have taken the question back since.
    g.pick(&g.bob).await.ok(204);
    g.hours(24).await;
    anew().await;
    assert_eq!((g.phase().await.as_deref(), g.count().await), (Some("asked"), Some(0)));
    assert_eq!(shown(&g.ann).await["stand_ins"][0]["ask_again"], true);
    // Saying yes is no answer to that.
    g.accept().await.ok(204);
    assert_eq!(shown(&g.ann).await["stand_ins"][0]["ask_again"], true);
    g.ann.post(&g.path("/stand-in/seen"), Value::Null).await.ok(204);

    g.hours(30 * 24 + 1).await;
    anew().await;
    assert_eq!((g.phase().await.as_deref(), g.count().await), (Some("waiting"), Some(0)));
    let owner = &shown(&g.ann).await["stand_ins"][0];
    assert_eq!((&owner["ask_again"], &owner["is_news"]), (&json!(true), &json!(false)));
    assert!(shown(&g.bob).await["stand_ins"][0].get("ask_again").is_none());
    g.ann.post(&g.path("/stand-in/seen"), Value::Null).await.ok(204);
    assert!(shown(&g.ann).await["stand_ins"][0].get("ask_again").is_none());

    g.hours(30 * 24 + 1).await;
    g.step_in().await.ok(204);
    g.hours(13 * 24).await;
    anew().await;
    assert_eq!((g.phase().await.as_deref(), g.count().await), (Some("waiting"), Some(0)));
    assert_eq!(code(g.step_in().await, 409), "not_yet");
    for person in [&g.ann, &g.bob, &g.dan] {
        assert_eq!(shown(person).await["stand_ins"][0]["ended"], "started_anew");
    }
    // The server says so once it runs, and only once.
    for _ in 0..2 {
        g.restart().await;
        for _ in 0..50 {
            let untold = "SELECT is_untold FROM stand_ins";
            if !sqlx::query_scalar::<_, bool>(untold).fetch_one(&db).await.unwrap() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
    }
    let log = g.log().await;
    assert_eq!(log[0], ("step_in_called_off".into(), "started_anew".into(), true));
    assert_eq!(log[1].0, "step_in_started");

    g.hours(30 * 24 + 1).await;
    g.step_in().await.ok(204);
    g.hours(14 * 24 + 1).await;
    g.hours(29 * 24).await;
    assert_eq!(shown(&g.ann).await["ways_back"][0]["days_left"], 2);
    anew().await;
    assert_eq!(shown(&g.ann).await["ways_back"][0]["days_left"], 30);
}

/// Number 4.
#[sqlx::test]
async fn stepping_in_takes_the_time_the_person_and_the_proof(db: PgPool) {
    let mut g = Group::waiting(db.clone()).await;
    let path = g.path("/stand-in/step-in");
    // An hour too early, and before any password is checked.
    g.hours(30 * 24).await;
    for _ in 0..10 {
        let wrong = json!({ "password": "not the password" });
        let refused = g.bob.post(&path, wrong).await.ok(409);
        assert_eq!(refused["error"]["code"], "not_yet");
        assert!(!refused.to_string().contains(|c: char| c.is_ascii_digit()), "{refused}");
    }
    g.hours(30 * 24 + 1).await;
    for other in [&g.ann, &g.dan, &g.eve] {
        other.post(&path, json!({ "password": PASSWORD })).await.ok(404);
    }
    let only_password = json!({ "password": PASSWORD });
    assert_eq!(code(g.bob.post(&path, only_password.clone()).await, 403), "two_factor_needed");
    let wrong = json!({ "password": PASSWORD, "code": "aaaa-aaaa-aaaa-aaaa" });
    assert_eq!(code(g.bob.post(&path, wrong).await, 403), "two_factor_wrong");
    sqlx::query("DELETE FROM two_factor").execute(&db).await.unwrap();
    assert_eq!(code(g.bob.post(&path, only_password).await, 409), "second_step_first");
    assert_eq!(g.phase().await.as_deref(), Some("waiting"));

    // Someone who was replaced.
    let (_, codes) = turn_on(&g.bob).await;
    g.codes = codes;
    g.ann.delete(&g.path("/stand-in")).await.ok(204);
    g.pick(&g.eve).await.ok(204);
    g.hours(30 * 24 + 1).await;
    g.step_in().await.ok(404);
}

/// An answer to a question of one step counts for no other, which `challenges.rs` holds to.
#[test]
fn each_step_has_a_purpose_of_its_own() {
    let sources = Sources::read();
    for (handler, purpose) in [
        ("servers::change_owner", "Purpose::GiveServer"),
        ("servers::delete", "Purpose::DeleteServer"),
        ("stand_ins::pick", "Purpose::PickStandIn"),
        ("stand_ins::accept", "Purpose::AcceptStandIn"),
        ("stand_ins::step_in", "Purpose::StepIn"),
        ("stand_ins::take_back", "Purpose::TakeBack"),
    ] {
        let body = &sources.functions[handler];
        let wanted = format!("{purpose} {{ session_id: caller.session_id, server_id: id }}");
        assert!(body.contains(&wanted) && body.contains("with_proof("), "{handler}");
        assert_eq!(body.matches("Purpose::").count(), 1, "{handler}");
    }
}

#[sqlx::test]
async fn picking_takes_the_owner_a_member_and_a_new_app(db: PgPool) {
    let mut g = Group::new(db).await;
    let path = g.path("/stand-in");
    let with = |who: &str, days: i32| json!({ "user_id": who, "days": days, "password": PASSWORD });
    g.ann.put(&path, with(&g.bob.id, 1)).await.ok(400);
    g.ann.put(&path, with(&g.ann.id, 30)).await.ok(400);
    let stranger = g.server.admin("stranger").await;
    g.ann.put(&path, with(&stranger.id, 30)).await.ok(404);
    g.dan.put(&path, with(&g.bob.id, 30)).await.ok(403);
    stranger.put(&path, with(&g.bob.id, 30)).await.ok(404);

    // A device whose app never said that someone is there.
    let old = g.server.sign_in("ann").await;
    assert_eq!(code(old.put(&path, with(&g.bob.id, 30)).await, 409), "app_too_old");
    let sessions = g.ann.get("/me/sessions").await.ok(200);
    let says = sessions.as_array().unwrap().iter().filter(|s| s["says_here"] == true).count();
    assert_eq!((says, sessions.as_array().unwrap().len()), (1, 2));

    let wrong = json!({ "user_id": g.bob.id, "days": 30, "password": "not the password" });
    g.ann.put(&path, wrong).await.ok(403);
    g.restart().await;
    // Five questions a day, and one at a time.
    for asked in 0..5 {
        g.pick(&g.eve).await.ok(204);
        g.pick(&g.bob).await.ok(409);
        let by = if asked == 0 { &g.eve } else { &g.ann };
        by.delete(&path).await.ok(204);
        by.delete(&path).await.ok(404);
    }
    g.pick(&g.eve).await.ok(429);
    let log = g.log().await;
    assert_eq!(log.iter().filter(|(action, ..)| action == "stand_in_asked").count(), 5);
    assert_eq!(log[8].1, "declined");
    assert_eq!(log[0].1, "by_owner");

    // No answer in 14 days. What the owner does meanwhile is no answer.
    g.restart().await;
    g.pick(&g.bob).await.ok(204);
    g.hours(14 * 24).await;
    g.ann.post("/me/here", Value::Null).await.ok(204);
    assert_eq!(g.count().await, Some(14 * 24));
    an_hour_passed(&g.server.db).await.unwrap();
    assert_eq!((g.phase().await, &*g.log().await[0].1), (None, "no_answer"));

    // Nobody says yes without a second step, or for someone else.
    g.pick(&g.eve).await.ok(204);
    let yes = json!({ "password": PASSWORD });
    let accept = g.path("/stand-in/accept");
    assert_eq!(code(g.eve.post(&accept, yes.clone()).await, 409), "second_step_first");
    g.dan.post(&accept, yes).await.ok(404);
    g.accept().await.ok(404);
}

/// Number 5, and the other ways in which it ends.
async fn goes_in_the_last_hour(db: PgPool, how: &str) {
    let mut g = Group::new(db.clone()).await;
    g.pick(&g.bob).await.ok(204);
    g.accept().await.ok(204);
    g.hours(30 * 24 + 1).await;
    g.step_in().await.ok(204);
    g.hours(14 * 24).await;
    let member = g.path(&format!("/members/{}", g.bob.id));
    match how {
        "leaves" => g.bob.delete(&member).await.ok(204),
        "kicked" => g.dan.delete(&member).await.ok(204),
        "banned" => {
            let ban = g.path(&format!("/bans/{}", g.bob.id));
            g.dan.put(&ban, json!({})).await.ok(204)
        }
        _ => g.bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204),
    };
    assert_eq!(g.phase().await, None, "{how}");
    for _ in 0..3 {
        an_hour_passed(&db).await.unwrap();
    }
    assert_eq!(g.owner().await, g.ann.id, "{how}");
    let ended = ("stand_in_ended".to_owned(), "not_a_member".to_owned(), true);
    assert!(g.log().await.contains(&ended), "{how}");
}

#[sqlx::test]
async fn a_stand_in_who_leaves_gets_nothing(db: PgPool) {
    goes_in_the_last_hour(db, "leaves").await;
}

#[sqlx::test]
async fn a_stand_in_who_is_kicked_gets_nothing(db: PgPool) {
    goes_in_the_last_hour(db, "kicked").await;
}

#[sqlx::test]
async fn a_stand_in_who_is_banned_gets_nothing(db: PgPool) {
    goes_in_the_last_hour(db, "banned").await;
}

#[sqlx::test]
async fn a_stand_in_who_deletes_their_account_gets_nothing(db: PgPool) {
    goes_in_the_last_hour(db, "deletes").await;
}

/// The other half of number 5: what can come back makes it wait.
#[sqlx::test]
async fn the_server_waits_for_a_second_step_a_sign_in_and_the_end_of_a_timeout(db: PgPool) {
    let g = Group::stepping(db.clone()).await;
    let run = async |query: &'static str| {
        sqlx::raw_sql(query).execute(&db).await.unwrap();
    };
    run("CREATE TABLE kept_steps AS SELECT * FROM two_factor;
         CREATE TABLE kept_sessions AS SELECT * FROM sessions")
    .await;
    g.hours(14 * 24).await;
    let bob = "(SELECT id FROM users WHERE username = 'bob')";
    let parts = [
        ("DELETE FROM two_factor", "INSERT INTO two_factor SELECT * FROM kept_steps".to_owned()),
        (
            "DELETE FROM sessions WHERE user_id = (SELECT id FROM users WHERE username = 'bob')",
            format!(
                "INSERT INTO sessions (id, user_id, token_hash, device_name, expires_at)
                 SELECT id, user_id, token_hash, device_name, expires_at FROM kept_sessions
                 WHERE user_id = {bob}"
            ),
        ),
        (
            "INSERT INTO timeouts (server_id, user_id, reason, until)
             SELECT s.id, u.id, '', now() + interval '1 day' FROM servers s, users u
             WHERE username = 'bob'",
            "DELETE FROM timeouts".to_owned(),
        ),
    ];
    for (take, _) in &parts {
        run(take).await;
    }
    for (_, give) in &parts {
        an_hour_passed(&db).await.unwrap();
        assert_eq!(
            (g.phase().await.as_deref(), g.owner().await),
            (Some("stepping"), g.ann.id.clone())
        );
        let give = give.clone();
        sqlx::raw_sql(sqlx::AssertSqlSafe(give)).execute(&db).await.unwrap();
    }
    an_hour_passed(&db).await.unwrap();
    assert_eq!(g.owner().await, g.bob.id);
}

#[sqlx::test]
async fn the_owner_is_back_or_the_stand_in_calls_it_off(db: PgPool) {
    let mut g = Group::stepping(db).await;
    g.hours(5 * 24).await;
    g.dan.delete(&g.path("/stand-in/step-in")).await.ok(404);
    g.ann.say(&g.channel, "I was on a boat").await;
    assert_eq!((g.phase().await.as_deref(), g.count().await), (Some("waiting"), Some(0)));
    for (person, is_news) in [(&g.ann, true), (&g.bob, true), (&g.dan, false)] {
        let shown = &shown(person).await["stand_ins"][0];
        assert_eq!(
            (&shown["ended"], &shown["is_news"]),
            (&json!("owner_is_back"), &json!(is_news))
        );
    }
    assert_eq!(g.log().await[0], ("step_in_called_off".into(), "owner_is_back".into(), true));
    g.bob.post(&g.path("/stand-in/seen"), Value::Null).await.ok(204);
    assert_eq!(shown(&g.bob).await["stand_ins"][0]["is_news"], false);
    assert_eq!(shown(&g.ann).await["stand_ins"][0]["is_news"], true);

    g.restart().await;
    g.hours(30 * 24 + 1).await;
    g.step_in().await.ok(204);
    assert_eq!(code(g.step_in().await, 409), "conflict");
    g.bob.delete(&g.path("/stand-in/step-in")).await.ok(204);
    g.bob.delete(&g.path("/stand-in/step-in")).await.ok(404);
    assert_eq!(g.log().await[0], ("step_in_called_off".into(), "called_off".into(), false));
    assert_eq!(code(g.step_in().await, 409), "not_yet");
}

/// Number 6.
#[sqlx::test]
async fn a_sign_and_the_change_of_owner_come_one_after_the_other(db: PgPool) {
    let g = Group::stepping(db.clone()).await;
    let (mut stayed, mut changed) = (0, 0);
    for n in 0..60 {
        sqlx::query("UPDATE stand_ins SET phase = 'stepping', hours = 14 * 24")
            .execute(&db)
            .await
            .unwrap();
        // So that each of them is first sometimes.
        let wait = |is_later: bool| Duration::from_micros(if is_later { n * 150 } else { 0 });
        let sign = async {
            tokio::time::sleep(wait(n % 2 == 0)).await;
            null9_server::stand_ins::owner_is_here(&db, g.ann.id.parse().unwrap()).await.unwrap();
        };
        let change = async {
            tokio::time::sleep(wait(n % 2 == 1)).await;
            an_hour_passed(&db).await.unwrap();
        };
        tokio::join!(sign, change);
        if g.owner().await == g.ann.id {
            stayed += 1;
            assert_eq!(g.phase().await.as_deref(), Some("waiting"));
            assert!(!g.has_way_back().await);
            continue;
        }
        changed += 1;
        assert!(g.has_way_back().await);
        // As if Ann had taken it back and picked Bob again.
        let mut tx = db.begin().await.unwrap();
        sqlx::raw_sql(
            "ALTER TABLE servers DISABLE TRIGGER needs_event;
             UPDATE servers SET owner_id = (SELECT id FROM users WHERE username = 'ann');
             ALTER TABLE servers ENABLE TRIGGER needs_event;
             DELETE FROM owner_changes;
             INSERT INTO stand_ins (server_id, owner_id, stand_in_id, phase, days)
                 SELECT s.id, s.owner_id, u.id, 'stepping', 30 FROM servers s, users u
                 WHERE username = 'bob'",
        )
        .execute(&mut *tx)
        .await
        .unwrap();
        tx.commit().await.unwrap();
    }
    assert!(stayed > 0 && changed > 0, "{stayed} {changed}");
}

/// Deleting an account locks its servers first, and then the account. See `owner.rs`.
#[sqlx::test]
async fn nobody_waits_for_a_server_with_an_account_locked(db: PgPool) {
    let g = Group::stepping(db.clone()).await;
    g.hours(10).await;
    let mut other = db.begin().await.unwrap();
    sqlx::query("SELECT 1 FROM servers FOR UPDATE").execute(&mut *other).await.unwrap();
    let signs = async {
        tokio::join!(g.ann.post("/me/two-factor", json!({ "password": PASSWORD })), async {
            an_hour_passed(&db).await.unwrap()
        })
    };
    tokio::pin!(signs);
    assert!(timeout(Duration::from_secs(3), &mut signs).await.is_err());
    sqlx::query("SELECT 1 FROM users FOR UPDATE NOWAIT")
        .execute(&mut *other)
        .await
        .expect("the accounts are free while the server is not");
    other.rollback().await.unwrap();
    signs.await.0.ok(200);
}

/// Number 7, from the code: what can remove a member or an account, delete a server or change
/// its owner. Each is tried below.
const DANGEROUS_ROUTES: [&str; 6] = [
    // These kick and ban. Leaving oneself is the first one too.
    "DELETE /servers/{server}/members/{user}",
    "PUT /servers/{server}/bans/{user}",
    "POST /servers/{server}/delete",
    "PUT /servers/{server}/owner",
    "POST /servers/{server}/take-back",
    // Only one's own.
    "POST /me/delete",
];
const DANGEROUS_COMMANDS: [&str; 2] = ["delete_account", "give_server"];
/// What runs by itself: the count of hours, and erasing what deleted accounts wrote.
const DANGEROUS_WATCHERS: [&str; 2] = ["deletion::watch", "stand_ins::watch"];

/// The functions of the server, read from its code.
struct Sources {
    /// By file and name, such as `reports/handling::close`.
    functions: BTreeMap<String, String>,
    /// What each file takes from others by name.
    uses: BTreeMap<String, String>,
}

impl Sources {
    fn read() -> Self {
        let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("src");
        let (mut functions, mut uses) = (BTreeMap::new(), BTreeMap::new());
        let mut folders = vec![root.clone()];
        while let Some(folder) = folders.pop() {
            for entry in std::fs::read_dir(folder).unwrap() {
                let path = entry.unwrap().path();
                if path.is_dir() {
                    folders.push(path);
                    continue;
                }
                let name = path.strip_prefix(&root).unwrap().with_extension("");
                let name = name.to_str().unwrap().to_owned();
                let code = std::fs::read_to_string(&path).unwrap();
                let code = code.split("#[cfg(test)]\nmod ").next().unwrap();
                let code: Vec<&str> =
                    code.lines().filter(|line| !line.trim_start().starts_with("//")).collect();
                let mut current: Option<(String, String)> = None;
                let mut rest = String::new();
                for line in code {
                    if let Some(start) = name_of_function(line) {
                        if let Some((old, body)) = current.take() {
                            add(&mut functions, &name, old, body);
                        }
                        current = Some((start, String::new()));
                    }
                    let text = current.as_mut().map_or(&mut rest, |(_, body)| body);
                    text.push_str(line.trim());
                    text.push(' ');
                }
                if let Some((old, body)) = current {
                    add(&mut functions, &name, old, body);
                }
                uses.insert(name, rest);
            }
        }
        Self { functions, uses }
    }

    /// The functions that call this one directly.
    fn callers_of(&self, file: &str, function: &str) -> BTreeSet<String> {
        let module = file.rsplit('/').next().unwrap();
        let outside = format!("{module}::{function}");
        let callers = self.functions.iter().filter(|(name, body)| {
            let (its_file, its_name) = name.rsplit_once("::").unwrap();
            let by_name = its_file == file || is_word_in(&self.uses[its_file], function);
            let calls = is_word_in(body, &outside) || (by_name && is_called_in(body, function));
            calls && (its_file, its_name) != (file, function)
        });
        callers.map(|(name, _)| name.clone()).collect()
    }

    /// Everything that gets to one of these in the end, without what only starts the server.
    fn all_that_reach(&self, start: BTreeSet<String>) -> BTreeSet<String> {
        let (mut found, mut new) = (start.clone(), Vec::from_iter(start));
        while let Some(name) = new.pop() {
            let (file, function) = name.rsplit_once("::").unwrap();
            for caller in self.callers_of(file, function) {
                let starts = ["lib::serve", "lib::router"].contains(&&*caller);
                if !starts && found.insert(caller.clone()) {
                    new.push(caller);
                }
            }
        }
        found
    }
}

/// A file can have several functions of one name, in different types.
fn add(all: &mut BTreeMap<String, String>, file: &str, name: String, body: String) {
    all.entry(format!("{file}::{name}")).or_default().push_str(&body);
}

fn name_of_function(line: &str) -> Option<String> {
    let line = line.trim_start();
    let (before, after) = line.split_once("fn ")?;
    let words = before.split_whitespace();
    let is_start =
        words.into_iter().all(|w| w.starts_with("pub") || ["async", "const"].contains(&w));
    let name: String = after.chars().take_while(|c| c.is_alphanumeric() || *c == '_').collect();
    (is_start && !name.is_empty()).then_some(name)
}

fn is_letter(c: char) -> bool {
    c.is_alphanumeric() || c == '_'
}

fn is_word_in(text: &str, word: &str) -> bool {
    text.match_indices(word).any(|(at, _)| {
        !text[..at].ends_with(is_letter) && !text[at + word.len()..].starts_with(is_letter)
    })
}

/// Called by its name alone, or handed on by it. Not as a method or from another file.
fn is_called_in(text: &str, name: &str) -> bool {
    text.match_indices(name).any(|(at, _)| {
        let (before, after) = (&text[..at], &text[at + name.len()..]);
        !before.ends_with(is_letter)
            && !before.ends_with('.')
            && !before.ends_with("::")
            && !before.ends_with("fn ")
            && after.starts_with('(')
    })
}

/// A new way to do any of it makes this fail. Add it to the list, and try it below.
#[test]
fn everything_that_could_shut_the_old_owner_out_is_on_a_list() {
    let sources = Sources::read();
    let changes = |body: &str| {
        let body = body.to_lowercase();
        let sets_owner = body
            .match_indices("update servers")
            .any(|(at, _)| body[at..].split("where").next().unwrap().contains("owner_id ="));
        sets_owner
            || ["members", "servers", "users"].iter().any(|table| {
                is_word_in(&body, &format!("delete from {table}"))
                    || is_word_in(&body, &format!("truncate {table}"))
            })
    };
    let start: BTreeSet<String> = sources
        .functions
        .iter()
        .filter(|(_, body)| changes(body))
        .map(|(name, _)| name.clone())
        .collect();
    let wanted =
        ["deletion::erase", "members::remove_member", "servers::delete", "servers::set_owner"];
    assert_eq!(start, wanted.map(str::to_owned).into(), "only these change who is there");

    let found = sources.all_that_reach(start);
    let router = &sources.functions["lib::router"];
    let mut routes = BTreeSet::new();
    for route in router.split(".route(").skip(1) {
        let path = route.split('"').nth(1).unwrap();
        for method in ["get", "post", "put", "patch", "delete"] {
            for (at, _) in route.match_indices(&format!("{method}(")) {
                if route[..at].ends_with(|c| is_letter(c) || c == ':') {
                    continue;
                }
                let handler = route[at + method.len() + 1..].split(')').next().unwrap();
                let is_it =
                    |name: &String| *name == handler || name.ends_with(&format!("/{handler}"));
                if found.iter().any(is_it) {
                    routes.insert(format!("{} {path}", method.to_uppercase()));
                }
            }
        }
    }
    let wanted: BTreeSet<String> = DANGEROUS_ROUTES.map(str::to_owned).into();
    assert_eq!(routes, wanted);

    let of = |file: &str| -> BTreeSet<&str> {
        found.iter().filter_map(|name| name.strip_prefix(file)).collect()
    };
    assert_eq!(of("main::"), [&DANGEROUS_COMMANDS[..], &["main"]].concat().into_iter().collect());
    let serve = &sources.functions["lib::serve"];
    let watchers: BTreeSet<&str> = found
        .iter()
        .map(String::as_str)
        .filter(|name| is_word_in(serve, name.rsplit('/').next().unwrap()))
        .collect();
    assert_eq!(watchers, DANGEROUS_WATCHERS.into());
}

/// The other half of number 7.
#[sqlx::test]
async fn nobody_shuts_the_old_owner_out_for_30_days(db: PgPool) {
    let mut g = Group::changed(db.clone()).await;
    g.restart().await;
    g.hours(30 * 24).await;
    let ann = g.ann.id.clone();
    let to_eve = json!({ "user_id": g.eve.id, "password": PASSWORD });
    for path in DANGEROUS_ROUTES {
        let (method, path) = path.split_once(' ').unwrap();
        let path = path.replace("{server}", &g.id).replace("{user}", &ann);
        let method: Method = method.parse().unwrap();
        for person in [&g.bob, &g.dan] {
            let mut body = to_eve.clone();
            if ["/owner", "/delete"].iter().any(|end| path.ends_with(end)) && person.id == g.bob.id
            {
                body["code"] = json!(g.codes[0]);
            }
            // What is one's own is below.
            if path == "/me/delete" {
                continue;
            }
            let reply = person.send(method.clone(), &path, Some(body)).await;
            assert!([403, 404, 409].contains(&reply.status), "{path}: {}", reply.body);
            if person.id == g.bob.id && !path.ends_with("/take-back") {
                assert_eq!(reply.body["error"]["code"], "way_back", "{path}");
            }
        }
    }
    let body = json!({ "user_id": g.eve.id, "days": 30, "password": PASSWORD });
    g.bob.post("/me/here", Value::Null).await.ok(204);
    assert_eq!(code(g.bob.put(&g.path("/stand-in"), body).await, 409), "way_back");
    assert_eq!(g.owner().await, g.bob.id);
    assert!(g.is_a_member(&g.ann).await && g.has_way_back().await);
    // Not even by going past the code: the database refuses it too.
    let mut tx = db.begin().await.unwrap();
    let gone = sqlx::query("DELETE FROM members WHERE user_id = $1")
        .bind(ann.parse::<Uuid>().unwrap())
        .execute(&mut *tx)
        .await;
    assert!(gone.is_err());
    tx.rollback().await.unwrap();

    // Others can be kicked, and the old owner leaves if they want to.
    g.bob.delete(&g.path(&format!("/members/{}", g.eve.id))).await.ok(204);
    an_hour_passed(&db).await.unwrap();
    assert!(!g.has_way_back().await);
    assert_eq!(g.bob.get(&g.path("")).await.ok(200)["owner_change"], Value::Null);
    g.take_back().await.ok(404);
    g.bob.delete(&g.path(&format!("/members/{ann}"))).await.ok(204);
    g.delete_server().await.ok(204);
}

/// Number 8.
#[sqlx::test]
async fn the_new_owner_goes_and_the_server_comes_back(db: PgPool) {
    let mut g = Group::changed(db.clone()).await;
    g.restart().await;
    g.bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    assert_eq!((g.owner().await, g.has_way_back().await), (g.ann.id.clone(), false));
    assert!(g.log().await.contains(&("owner_changed".into(), "returned".into(), true)));
    // Then it is theirs, as before.
    g.ann.post("/me/delete", json!({ "password": PASSWORD })).await.ok(409);
}

async fn the_old_owner_goes(db: PgPool, how: &str) {
    let mut g = Group::changed(db.clone()).await;
    g.restart().await;
    match how {
        "leaves" => g.ann.delete(&g.path(&format!("/members/{}", g.ann.id))).await.ok(204),
        _ => {
            // Or nobody could host any more.
            g.server.admin("host").await;
            g.ann.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204)
        }
    };
    assert_eq!((g.owner().await, g.has_way_back().await), (g.bob.id.clone(), false));
    assert_eq!(g.log().await[0].0, "way_back_ended");
    g.bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(409);
    g.delete_server().await.ok(204);
}

#[sqlx::test]
async fn the_way_back_ends_if_the_old_owner_leaves(db: PgPool) {
    the_old_owner_goes(db, "leaves").await;
}

#[sqlx::test]
async fn the_way_back_ends_if_the_old_owner_deletes_their_account(db: PgPool) {
    the_old_owner_goes(db, "deletes").await;
}

/// Number 8 too, and number 9.
#[sqlx::test]
async fn the_new_owner_gives_it_back_and_nobody_gets_the_right_to_host(db: PgPool) {
    let mut g = Group::changed(db).await;
    g.restart().await;
    assert_eq!(g.ann.get("/me").await.ok(200)["is_admin"], true);
    assert_eq!(g.bob.get("/me").await.ok(200)["is_admin"], false);
    g.bob.post("/servers", json!({ "name": "Mine" })).await.ok(403);
    g.ann.create_server().await;

    let mut body = g.proof();
    body["user_id"] = json!(g.ann.id);
    g.bob.put(&g.path("/owner"), body).await.ok(204);
    assert_eq!((g.owner().await, g.has_way_back().await), (g.ann.id.clone(), false));
    g.ann.delete(&g.path(&format!("/members/{}", g.bob.id))).await.ok(204);
}

/// Number 10.
#[sqlx::test]
async fn the_new_owner_reads_nothing_of_the_old_one(db: PgPool) {
    let mut g = Group::new(db).await;
    g.ann.give_role(&g.id, &g.bob, json!(["administrator"])).await;
    g.pick(&g.bob).await.ok(204);
    g.accept().await.ok(204);
    g.restart().await;
    let sessions = g.ann.get("/me/sessions").await.ok(200);
    let asked: Vec<String> = addresses()
        .into_iter()
        .filter(|(path, methods)| {
            // What someone may do in a channel has to change: one of them is the owner now. So does
            // whose messages they may delete many of at once, which only counts those they can
            // read, and whose history they may read, which is checked below.
            methods.contains(&Method::GET)
                && !path.contains("/access/")
                && !path.contains("/written/")
                && !path.contains("/history/")
                && ["{user}", "{session}", "{conversation}", "{part}"]
                    .iter()
                    .any(|p| path.contains(p))
        })
        .map(|(path, _)| {
            path.replace("{server}", &g.id)
                .replace("{user}", &g.ann.id)
                .replace("{channel}", &g.channel)
                .replace("{session}", sessions[0]["id"].as_str().unwrap())
                .replace("{conversation}", &Uuid::new_v4().to_string())
                .replace("{part}", &Uuid::new_v4().to_string())
        })
        .collect();
    assert!(asked.len() >= 5, "{asked:?}");
    let read = async || {
        let mut answers = Vec::new();
        for path in &asked {
            let reply = g.bob.get(path).await;
            answers.push((path.clone(), reply.status, reply.body));
        }
        answers
    };
    let before = read().await;
    g.hours(30 * 24 + 1).await;
    let proof = json!({ "password": PASSWORD, "code": g.codes[0] });
    g.bob.post(&g.path("/stand-in/step-in"), proof).await.ok(204);
    g.hours(14 * 24 + 1).await;
    assert_eq!(g.owner().await, g.bob.id);
    assert_eq!(read().await, before);
    // Bob ranks above Ann now. Her history has what moderators did, as the log had before.
    let history = g.bob.get(&g.path(&format!("/history/{}", g.ann.id))).await.ok(200);
    assert_eq!(history["events"], json!([]));
    let member = history["member"].as_object().unwrap();
    assert_eq!(member.keys().collect::<Vec<_>>(), ["invited_by", "joined_at", "role_ids"]);
}

/// Number 11: whatever the owner did, the others read the same until the time is over.
#[sqlx::test]
async fn nobody_else_learns_when_the_owner_was_there(db: PgPool) {
    let mut g = Group::new(db).await;
    let mut live = [g.bob.live(json!({})).await, g.dan.live(json!({})).await];
    for live in &mut live {
        live.next_of("ready").await;
    }
    g.pick(&g.bob).await.ok(204);
    g.accept().await.ok(204);
    // On a slow machine, this news would otherwise come later and look like a sign of Ann.
    for _ in ["picked", "accepted"] {
        live[0].next_of("stand_ins_changed").await;
    }
    let read = async || {
        let mut answers = Vec::new();
        for person in [&g.bob, &g.dan, &g.eve] {
            for path in ["/me/stand-ins", &g.path(""), &g.path("/members"), &g.path("/log")] {
                answers.push(person.get(path).await.body);
            }
        }
        answers
    };
    g.hours(1).await;
    let before = read().await;
    for hours in [2, 24, 29 * 24, 30 * 24] {
        g.hours(hours).await;
        assert_eq!(read().await, before, "{hours}");
    }
    g.ann.post("/me/here", Value::Null).await.ok(204);
    assert_eq!(read().await, before);
    let log = before.iter().map(Value::to_string).collect::<String>();
    for secret in ["\"days\"", "\"hours\"", "days_gone", "ask_again"] {
        assert!(!log.contains(secret), "{secret}");
    }
    for live in &mut live {
        let news = timeout(Duration::from_secs(1), live.next()).await;
        assert!(news.is_err(), "{news:?}");
    }
}

/// The owner's devices hear at once, then every 3 days and on the last one. The stand-in hears
/// too, in case it wasn't them.
#[sqlx::test]
async fn phones_and_open_apps_are_told(db: PgPool) {
    let mut g = Group::new(db).await;
    // The owner has to hear of this in any case.
    g.ann.put("/me/do-not-disturb", json!({ "on": true })).await.ok(204);
    let (mut anns, mut bobs) = (g.ann.quiet().await, g.bob.quiet().await);
    anns.next().await;
    bobs.next().await;
    let mut live = g.dan.live(json!({})).await;
    live.next_of("ready").await;
    let notice = async |phone: &mut Live| loop {
        let mut told = phone.next().await;
        // On a slow machine, a sign of life comes in between. That one is empty.
        if told.get("notices").is_some() {
            return told["stand_ins"].take();
        }
    };

    g.pick(&g.bob).await.ok(204);
    let asked = notice(&mut bobs).await;
    assert_eq!((&asked[0]["kind"], &asked[0]["name"]), (&json!("asked"), &json!("ann")));
    g.accept().await.ok(204);
    assert_eq!(notice(&mut bobs).await, Value::Null);
    g.hours(30 * 24 + 1).await;
    g.step_in().await.ok(204);
    assert_eq!(live.next_of("stand_ins_changed").await["server_id"], json!(g.id));
    assert_eq!(notice(&mut bobs).await[0]["kind"], "stepping_in");
    for (day, left) in [(0, 14), (3, 11), (6, 8), (9, 5), (12, 2), (13, 1)] {
        if day > 0 {
            // The day before brings nothing new, or this would be the wrong notice.
            g.hours((day - 1) * 24 + 1).await;
            g.hours(day * 24 + 1).await;
        }
        let wanted = json!([{
            "server_id": g.id, "server_name": "Test", "kind": "owner_wanted", "name": "bob",
            "days_left": left,
        }]);
        assert_eq!(notice(&mut anns).await, wanted);
    }
    g.hours(14 * 24 + 1).await;
    assert_eq!(notice(&mut anns).await[0]["kind"], "owner_changed");
    assert_eq!(notice(&mut bobs).await[0]["kind"], "you_own_it");
    g.ann.post(&g.path("/stand-in/seen"), Value::Null).await.ok(204);
    assert_eq!(notice(&mut anns).await, Value::Null);
}

/// The host may take a while to type the name.
#[sqlx::test]
async fn the_host_gives_nothing_away_that_changed_since_they_looked(db: PgPool) {
    let g = Group::stepping(db.clone()).await;
    let look = async || {
        let mut looking = db.acquire().await.unwrap();
        look_up_gift(&mut looking, &g.id, "eve").await.unwrap_or_else(|_| panic!("no gift"))
    };
    let shown = look().await;
    g.hours(14 * 24 + 1).await;
    assert!(give(&db, &shown).await.is_err());
    assert_eq!((g.owner().await, g.has_way_back().await), (g.bob.id.clone(), true));
    let shown = look().await;
    assert_eq!(shown.way_back.as_deref(), Some("ann"));
    assert!(give(&db, &shown).await.is_ok());
    assert_eq!((g.owner().await, g.has_way_back().await), (g.eve.id.clone(), false));
}

#[sqlx::test]
async fn giving_the_server_away_ends_the_stand_in(db: PgPool) {
    let g = Group::waiting(db).await;
    g.ann.give_server(&g.id, &g.eve.id).await.ok(204);
    assert_eq!((g.phase().await, g.has_way_back().await), (None, false));
    assert_eq!(g.eve.get(&g.path("")).await.ok(200)["owner_change"], Value::Null);
    assert_eq!(g.log().await[1], ("stand_in_ended".into(), "new_owner".into(), true));
}
