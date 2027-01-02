//! Two machines with the same data. The tests have no real copy that PostgreSQL keeps in step:
//! a second database plays it, which says that it is one and takes no changes until it is
//! promoted. `deploy/test_spare.py` does the same with real ones.

use std::{
    fs,
    net::TcpListener,
    path::PathBuf,
    sync::Arc,
    time::{Duration, Instant, SystemTime},
};

use base64::{Engine, prelude::BASE64_URL_SAFE_NO_PAD};
use ed25519_dalek::{SigningKey, pkcs8::EncodePrivateKey};
use jsonwebtoken::{Algorithm, EncodingKey, Header, encode};
use null9_server::{
    config::Config,
    spare::{
        OldMachine, OldSays, Settings, Spare, Verdict, arrive, keep_record, open_door, sign_again,
        sign_move, standing_of, take_back, take_over, who_answers,
    },
};
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::{
    AssertSqlSafe, PgPool,
    postgres::{PgConnectOptions, PgPoolOptions},
};
use tokio::{sync::oneshot, task::JoinHandle, time::sleep};
use uuid::Uuid;

use crate::{
    common::{Client, PASSWORD, Reply, TestServer, config, roomy, text},
    two_factor::{Authenticator, turn_on},
};

const KEY: [u8; 32] = [5; 32];
const GROUP: Uuid = Uuid::from_u128(77);

/// The database "spares" of `deploy/spares.sql`, with what only a real copy can say played.
const PLAYED: &str = "
    CREATE TABLE sign_of_life (at timestamptz NOT NULL);
    INSERT INTO sign_of_life VALUES (now());
    CREATE TABLE played_copies (number int, place pg_lsn);
    CREATE FUNCTION copies(place pg_lsn) RETURNS TABLE (number int, has boolean) LANGUAGE sql
        AS 'SELECT number, played_copies.place >= copies.place FROM played_copies';
    CREATE FUNCTION follows() RETURNS boolean LANGUAGE sql AS 'SELECT true';";

struct Machine {
    address: std::net::SocketAddr,
    listener: TcpListener,
    dir: PathBuf,
    number: i32,
    /// The names of its two databases.
    data: String,
    spares: String,
    options: PgConnectOptions,
    running: Option<Running>,
}

type Running = (oneshot::Sender<()>, JoinHandle<Result<(), String>>);

/// Machine 1 has the data of the test, and the others a copy of it from this moment.
struct Machines {
    all: Vec<Machine>,
    /// To look into and change what a server has, past any of its limits.
    options: PgConnectOptions,
    /// Runs the server, and was signed in when the copies were made. So was Bob, who may not.
    ann: Client,
    bob: Client,
    server: String,
    channel: String,
}

/// What an old copy must not bring back.
const OLD: &str = "
    INSERT INTO call_groups (channel_id, state)
        SELECT id, '\\x01' FROM channels WHERE kind = 'voice';
    INSERT INTO direct_devices (session_id, user_id, device_key)
        SELECT id, user_id, sha256(id::text::bytea) FROM sessions;
    INSERT INTO conversations (id, kind, last_number) VALUES (gen_random_uuid(), 'own', 7);";

/// A stand-in whose last day runs, and a change of owner from almost 30 days ago.
const STAND_IN: &str = "
    INSERT INTO stand_ins (server_id, owner_id, stand_in_id, phase, days, hours)
        SELECT s.id, s.owner_id, u.id, 'stepping', 30, 336 FROM servers s, users u
        WHERE username = 'bob';
    INSERT INTO owner_changes (server_id, old_owner_id, new_owner_id, by_host, hours)
        SELECT s.id, u.id, s.owner_id, true, 719 FROM servers s, users u
        WHERE username = 'bob';";

type SecondStep = Option<(Authenticator, Vec<String>)>;

async fn sql(options: &PgConnectOptions, database: &str, statements: String) {
    let db = open(options, database).await;
    sqlx::raw_sql(AssertSqlSafe(statements)).execute(&db).await.unwrap();
    db.close().await;
}

async fn open(options: &PgConnectOptions, database: &str) -> PgPool {
    let options = options.clone().database(database).options([
        ("default_transaction_read_only", "off"),
        ("search_path", "public"),
        ("client_min_messages", "error"),
    ]);
    PgPoolOptions::new().max_connections(1).connect_with(options).await.unwrap()
}

impl Machines {
    async fn new(db: PgPool, count: i32) -> Self {
        Self::with_second_step(db, count, false).await.0
    }

    /// Also returns what Ann signs in with, if she has a second step.
    async fn with_second_step(db: PgPool, count: i32, wanted: bool) -> (Self, SecondStep) {
        let options = db.connect_options().as_ref().clone();
        let original = options.get_database().unwrap().to_owned();
        let mut server = TestServer::start(db.clone()).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let bob = server.join(&ann, &id, "bob").await;
        let second_step = if wanted { Some(turn_on(&ann).await) } else { None };
        server.stop().await;
        sqlx::raw_sql(OLD).execute(&db).await.unwrap();
        // Only one that nobody uses can be copied, and the last connections may take a moment.
        db.close().await;
        let end = format!(
            "SELECT pg_terminate_backend(pid, 5000) FROM pg_stat_activity
             WHERE datname = '{original}'"
        );
        sql(&options, "postgres", end).await;
        // The name of the original is as long as names can be.
        let prefix = format!("null9_{}", Uuid::new_v4().simple());
        let mut all = Vec::new();
        for number in 1..=count {
            let data = if number == 1 { original.clone() } else { format!("{prefix}_{number}") };
            let spares = format!("{prefix}_spares_{number}");
            if number > 1 {
                let copy = format!("CREATE DATABASE \"{data}\" TEMPLATE \"{original}\"");
                sql(&options, "postgres", copy).await;
            }
            sql(&options, "postgres", format!("CREATE DATABASE \"{spares}\"")).await;
            sql(&options, &spares, PLAYED.into()).await;
            let dir = std::env::temp_dir().join(format!("null9-spare-{}", Uuid::new_v4()));
            fs::create_dir(&dir).unwrap();
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let address = listener.local_addr().unwrap();
            let options = options.clone();
            let running = None;
            all.push(Machine { address, listener, dir, number, data, spares, options, running });
        }
        let list: Vec<Value> = all
            .iter()
            .map(|machine| {
                json!({
                    "number": machine.number,
                    "address": format!("https://m{}.example", machine.number),
                    "ask": format!("http://{}", machine.address),
                })
            })
            .collect();
        for machine in &all {
            let list = json!({ "group": GROUP, "machines": list });
            fs::write(machine.dir.join("list"), list.to_string()).unwrap();
        }
        let machines = Self { all, options, ann, bob, server: id, channel };
        for number in 2..=count {
            machines.on(number).pretend_copy().await;
        }
        (machines, second_step)
    }

    fn on(&self, number: i32) -> &Machine {
        &self.all[number as usize - 1]
    }

    fn change(&mut self, number: i32) -> &mut Machine {
        &mut self.all[number as usize - 1]
    }

    async fn end(mut self) {
        for machine in &mut self.all {
            machine.stop().await;
            let _ = fs::remove_dir_all(&machine.dir);
        }
        for machine in &self.all {
            let mut drop = format!("DROP DATABASE \"{}\" WITH (FORCE)", machine.spares);
            sql(&self.options, "postgres", drop).await;
            if machine.number > 1 {
                drop = format!("DROP DATABASE \"{}\" WITH (FORCE)", machine.data);
                sql(&self.options, "postgres", drop).await;
            }
        }
    }
}

impl Machine {
    /// From the next connection on, the database says that it only follows.
    async fn pretend_copy(&self) {
        let data = &self.data;
        let play = "
            CREATE SCHEMA played;
            CREATE FUNCTION played.pg_is_in_recovery() RETURNS boolean LANGUAGE sql
                AS $$ SELECT current_setting('test.is_copy') = 'on' $$;
            CREATE FUNCTION played.pg_last_wal_replay_lsn() RETURNS pg_lsn LANGUAGE sql
                AS 'SELECT pg_current_wal_insert_lsn()';";
        sql(&self.options, data, play.into()).await;
        let on = format!(
            "ALTER DATABASE \"{data}\" SET search_path = public, played, pg_catalog;
             ALTER DATABASE \"{data}\" SET test.is_copy = on;
             ALTER DATABASE \"{data}\" SET default_transaction_read_only = on;"
        );
        sql(&self.options, "postgres", on).await;
        let promote = format!(
            "CREATE FUNCTION promote() RETURNS boolean LANGUAGE sql AS $$
                 ALTER DATABASE \"{data}\" SET test.is_copy = off;
                 ALTER DATABASE \"{data}\" RESET default_transaction_read_only;
                 SELECT true $$"
        );
        sql(&self.options, &self.spares, promote).await;
    }

    async fn copy_is_from(&self, ago: &str) {
        let change = format!("UPDATE sign_of_life SET at = now() - interval '{ago}'");
        sql(&self.options, &self.spares, change).await;
    }

    fn settings(&self) -> Settings {
        Settings {
            machine: self.number,
            key: KEY,
            dir: self.dir.clone(),
            list: self.dir.join("list"),
            database: self.spares.clone(),
            roots: None,
        }
    }

    fn spare(&self) -> Result<Spare, String> {
        Spare::open(self.settings())
    }

    /// Runs its server, without waiting for anything.
    fn start(&mut self) {
        let spare = Arc::new(self.spare().unwrap());
        let config = Config {
            spare: Some(spare.clone()),
            calls: None,
            ..config(self.dir.join("files"), 200_000, roomy())
        };
        let (stop, stopped) = oneshot::channel();
        let options = self.options.clone().database(&self.data);
        let listener = self.listener.try_clone().unwrap();
        let running = tokio::spawn(spare.run(options, config, listener, async {
            let _ = stopped.await;
        }));
        self.running = Some((stop, running));
    }

    async fn stop(&mut self) {
        if let Some((stop, running)) = self.running.take() {
            let _ = stop.send(());
            running.await.unwrap().unwrap();
        }
    }

    fn anyone(&self) -> Client {
        Client { address: self.address, token: None, id: String::new() }
    }

    fn with(&self, client: &Client) -> Client {
        Client { address: self.address, ..client.clone() }
    }

    async fn status(&self) -> Value {
        self.anyone().get("/takeover").await.ok(200)
    }

    async fn is(&self, state: &str) {
        let started = Instant::now();
        loop {
            let status = self.status().await;
            // The status says so a little before the door is open.
            let is_open = self.anyone().get("/me").await.status == 401;
            if status["state"] == state && is_open == (state == "in_charge") {
                return;
            }
            let seconds = started.elapsed().as_secs();
            assert!(seconds < 50, "machine {} is not {state}: {status}", self.number);
            // Asking all the time would run into the limit for strangers.
            sleep(Duration::from_millis(if seconds < 5 { 100 } else { 1000 })).await;
        }
    }

    async fn sign_in(&self, username: &str) -> Client {
        let body = json!({ "username": username, "password": PASSWORD, "device_name": "test" });
        let reply = self.anyone().post("/sign-in", body).await.ok(200);
        Client {
            token: Some(text(&reply["token"])),
            id: text(&reply["account"]["id"]),
            ..self.anyone()
        }
    }

    async fn press(&self, more: Value) -> Reply {
        let mut body = json!({ "username": "ann", "password": PASSWORD });
        body.as_object_mut().unwrap().extend(more.as_object().unwrap().clone());
        self.anyone().post("/takeover/start", body).await
    }

    async fn number<T>(&self, query: &'static str) -> T
    where
        T: Send + Unpin + for<'a> sqlx::Decode<'a, sqlx::Postgres> + sqlx::Type<sqlx::Postgres>,
    {
        let db = open(&self.options, &self.data).await;
        let found = sqlx::query_scalar(query).fetch_one(&db).await.unwrap();
        db.close().await;
        found
    }
}

/// A record as another machine signs it, written down here once more, because machines with
/// different versions have to understand each other.
fn record(term: i64, machine: i32) -> String {
    record_of(KEY, GROUP, term, machine)
}

fn record_of(key: [u8; 32], group: Uuid, term: i64, machine: i32) -> String {
    let claims = json!({ "group": group, "term": term, "machine": machine, "iat": 1_800_000_000 });
    signed(key, "null9-takeover+jwt", &claims)
}

fn signed(key: [u8; 32], kind: &str, claims: &Value) -> String {
    let key = SigningKey::from_bytes(&key).to_pkcs8_der().unwrap();
    let mut header = Header::new(Algorithm::EdDSA);
    header.typ = Some(kind.into());
    encode(&header, claims, &EncodingKey::from_ed_der(key.as_bytes())).unwrap()
}

/// What a spare signs to ask the main to stop.
fn hand_over(machine: i32, nonce: Uuid) -> String {
    let claims = json!({ "group": GROUP, "machine": machine, "nonce": nonce });
    signed(KEY, "null9-hand-over+jwt", &claims)
}

/// The name of the change and the spares that have it, from the answer to a request that has
/// to work or to be refused.
async fn changed(
    person: &Client,
    method: Method,
    path: &str,
    body: Value,
) -> (Option<String>, Option<String>) {
    let reply = person.raw(method, path).json(&body).send().await.unwrap();
    let header = |name| reply.headers().get(name).map(|v| v.to_str().unwrap().to_owned());
    (header("null9-change"), header("null9-copied-to"))
}

fn code(reply: &Value) -> String {
    text(&reply["error"]["code"])
}

const CALL_GROUPS: &str = "SELECT count(*) FROM call_groups";
const DEVICES: &str = "SELECT count(*) FROM direct_devices";
const LAST_EVENT: &str = "SELECT last_event FROM servers";
const EVENTS: &str = "SELECT count(*) FROM events";
const LAST_NUMBER: &str = "SELECT last_number FROM conversations";
/// Nobody gets a server because of days that were counted on another machine.
const STAND_IN_IS_ANEW: &str = "SELECT (SELECT phase = 'waiting' AND hours = 0 AND ask_again
        AND ended = 'started_anew' FROM stand_ins) AND (SELECT hours = 0 FROM owner_changes)";
const TAKEOVERS: &str = "SELECT count(*) FROM takeovers";
const SESSIONS: &str = "SELECT count(*) FROM sessions";

#[sqlx::test]
async fn a_spare_answers_little_while_it_waits(db: PgPool) {
    let mut machines = Machines::new(db, 2).await;
    machines.change(2).start();
    let spare = machines.on(2);
    spare.is("waiting").await;
    let status = spare.status().await;
    assert_eq!(status["machine"], 2);
    assert_eq!(status["record"], Value::Null);
    assert_eq!(status["follows"], true);
    assert_eq!(status["nonce"], Value::Null);
    assert!(status["copied_until"].is_string());
    assert_eq!(spare.anyone().get("/about").await.ok(200)["spares"], 1);

    // Also for someone who was signed in, and for what needs no account.
    let ann = spare.with(&machines.ann);
    for reply in [
        ann.get("/me").await,
        ann.get("/servers").await,
        ann.get("/live").await,
        ann.get("/machines").await,
        ann.post("/sign-out", json!({})).await,
        ann.post("/sign-in", json!({ "username": "ann", "password": PASSWORD })).await,
        ann.post("/guest/look", json!({})).await,
    ] {
        assert_eq!(code(&reply.ok(503)), "not_in_charge");
    }
    machines.end().await;
}

#[sqlx::test]
async fn the_button_needs_a_host_and_a_fresh_copy(db: PgPool) {
    let mut machines = Machines::new(db, 2).await;
    machines.change(2).start();
    let spare = machines.on(2);
    spare.is("waiting").await;
    // The main is not there, so nothing but the question whether it is off comes after these.
    let wrong = spare.press(json!({ "password": "not my password" })).await;
    assert_eq!(code(&wrong.ok(401)), "unauthorized");
    let nobody = spare.press(json!({ "username": "carol" })).await;
    assert_eq!(code(&nobody.ok(401)), "unauthorized");
    let bob = spare.press(json!({ "username": "bob", "main_is_off": true })).await;
    assert_eq!(code(&bob.ok(403)), "forbidden");
    assert_eq!(code(&spare.press(json!({})).await.ok(409)), "main_not_reached");

    for ago in ["61 minutes", "-6 minutes"] {
        spare.copy_is_from(ago).await;
        let old = spare.press(json!({ "main_is_off": true })).await;
        assert_eq!(code(&old.ok(409)), "copy_too_old", "{ago}");
    }
    spare.is("waiting").await;
    assert_eq!(spare.number::<i64>(TAKEOVERS).await, 0);

    // With one from just before, five wrong tries in an hour are all.
    spare.copy_is_from("59 minutes").await;
    for status in [401, 401, 401, 401, 429] {
        spare.press(json!({ "password": "not my password" })).await.ok(status);
    }
    spare.press(json!({ "main_is_off": true })).await.ok(429);
    machines.end().await;
}

#[sqlx::test]
async fn a_spare_takes_the_place_of_a_main_that_is_off(db: PgPool) {
    let mut machines = Machines::new(db, 2).await;
    sql(&machines.options, &machines.on(2).data, STAND_IN.into()).await;
    machines.change(2).start();
    let spare = machines.on(2);
    spare.is("waiting").await;
    let before: i64 = spare.number(LAST_EVENT).await;
    assert!(spare.number::<i64>(EVENTS).await > 0);
    assert!(spare.number::<i64>(CALL_GROUPS).await > 0);
    spare.copy_is_from("10 minutes").await;
    // A proxy keeps its connection, and must not go on talking to the part that waited.
    let proxy = reqwest::Client::builder().no_proxy().build().unwrap();
    let ask = async || {
        let answer = proxy.get(format!("http://{}/api/v1/me", spare.address)).send().await;
        answer.map_or(0, |answer| answer.status().as_u16())
    };
    assert_eq!(ask().await, 503);
    let started = spare.press(json!({ "main_is_off": true })).await.ok(200);
    while spare.status().await["state"] != "in_charge" {
        ask().await;
        sleep(Duration::from_millis(100)).await;
    }
    spare.is("in_charge").await;
    assert_eq!(ask().await, 401);
    assert_eq!(spare.status().await["record"], started["record"]);

    assert!(spare.number::<bool>(STAND_IN_IS_ANEW).await);
    assert_eq!(spare.number::<i64>(CALL_GROUPS).await, 0);
    assert_eq!(spare.number::<i64>(DEVICES).await, 0);
    assert_eq!(spare.number::<i64>(LAST_EVENT).await, before + 1_000_000);
    assert_eq!(spare.number::<i64>(EVENTS).await, 0);
    assert_eq!(spare.number::<i64>(LAST_NUMBER).await, 1_000_007);

    // The sign-ins from before go on, and people can write.
    let (ann, bob) = (spare.with(&machines.ann), spare.with(&machines.bob));
    let last = ann.get("/machines/last-takeover").await.ok(200)["takeover"].take();
    assert_eq!((&last["machine"], &last["planned"]), (&json!(2), &json!(false)));
    assert_eq!(last["name"], "ann");
    let last = bob.get("/machines/last-takeover").await.ok(200)["takeover"].take();
    assert!(last["copied_until"].is_string() && last.get("name").is_none(), "{last}");
    let message = bob.say(&machines.channel, "hello").await;
    assert!(message["seq"].as_i64().unwrap() > before + 1_000_000, "{message}");

    // A restart changes nothing more.
    machines.change(2).stop().await;
    machines.change(2).start();
    // It asks for the main for half a minute first.
    assert_eq!(machines.on(2).status().await["state"], "starting");
    machines.change(1).start();
    machines.on(1).is("closed").await;
    machines.on(2).is("in_charge").await;
    assert_eq!(machines.on(2).number::<i64>(LAST_EVENT).await, before + 1_000_001);
    // The old main has the data from before, and touches none of it.
    let refused = machines.on(1).with(&machines.ann).get("/me").await.ok(503);
    assert_eq!(code(&refused), "not_in_charge");
    assert!(machines.on(1).number::<i64>(CALL_GROUPS).await > 0);
    machines.end().await;
}

#[sqlx::test]
async fn the_second_step_counts_once_on_a_copy(db: PgPool) {
    let (mut machines, second_step) = Machines::with_second_step(db, 2, true).await;
    let (app, codes) = second_step.unwrap();
    machines.change(2).start();
    let spare = machines.on(2);
    spare.is("waiting").await;
    let needed = spare.press(json!({})).await.ok(403);
    assert_eq!(code(&needed), "two_factor_needed");
    assert_eq!(needed["error"]["second_step"]["has_app"], true);
    let wrong = spare.press(json!({ "code": "aaaa bbbb cccc dddd" })).await;
    assert_eq!(code(&wrong.ok(403)), "two_factor_wrong");

    let now = app.code(0);
    // Each is right, and then asks whether the main is off.
    for proof in [&now, &codes[0]] {
        let right = spare.press(json!({ "code": proof })).await;
        assert_eq!(code(&right.ok(409)), "main_not_reached");
        let again = spare.press(json!({ "code": proof, "main_is_off": true })).await;
        assert_eq!(code(&again.ok(403)), "two_factor_wrong");
    }
    spare.press(json!({ "code": &codes[1], "main_is_off": true })).await.ok(200);
    spare.is("in_charge").await;
    // None of them works after the takeover either.
    for proof in [&now, &codes[0], &codes[1]] {
        let body = json!({ "username": "ann", "password": PASSWORD, "code": proof });
        let used = spare.anyone().post("/sign-in", body).await;
        assert_eq!(code(&used.ok(403)), "two_factor_wrong");
    }
    let body = json!({ "username": "ann", "password": PASSWORD, "code": &codes[2] });
    spare.anyone().post("/sign-in", body).await.ok(200);
    machines.end().await;
}

#[sqlx::test]
async fn the_command_works_with_an_old_copy_and_ends_all_sign_ins(db: PgPool) {
    let mut machines = Machines::new(db, 2).await;
    machines.change(2).start();
    let spare = machines.on(2);
    spare.is("waiting").await;
    spare.copy_is_from("61 minutes").await;
    let problem = null9_server::spare::take_over(&spare.dir, false).await.unwrap_err();
    assert!(problem.contains("can't be reached"), "{problem}");
    null9_server::spare::take_over(&spare.dir, true).await.unwrap();
    spare.is("in_charge").await;
    assert_eq!(spare.number::<i64>(SESSIONS).await, 0);
    spare.with(&machines.ann).get("/me").await.ok(401);
    let ann = spare.sign_in("ann").await;
    let last = ann.get("/machines/last-takeover").await.ok(200)["takeover"].take();
    assert!(last["machine"] == 2 && last.get("name").is_none(), "{last}");
    machines.end().await;
}

/// A machine that gave its place away for a planned change, and takes it back within the minute
/// that it would have waited for the record of the other.
#[sqlx::test]
async fn a_place_can_be_taken_back_at_once(db: PgPool) {
    let mut machines = Machines::new(db, 2).await;
    fs::write(machines.on(2).dir.join("handing-over"), "").unwrap();
    machines.change(2).start();
    machines.on(2).is("waiting").await;
    take_over(&machines.on(2).dir, true).await.unwrap();
    machines.on(2).is("in_charge").await;
    machines.end().await;
}

#[sqlx::test]
async fn a_planned_change_loses_nothing(db: PgPool) {
    let mut machines = Machines::new(db, 2).await;
    sql(&machines.options, &machines.on(2).data, STAND_IN.into()).await;
    machines.change(1).start();
    machines.change(2).start();
    let (main, spare) = (machines.on(1), machines.on(2));
    main.is("in_charge").await;
    spare.is("waiting").await;
    let before: i64 = spare.number(LAST_EVENT).await;
    // Nobody else can make the main stop.
    let nonce = text(&main.status().await["nonce"]);
    for request in ["", &nonce, &record(1, 2)] {
        let body = json!({ "request": request });
        main.anyone().post("/takeover/hand-over", body).await.ok(403);
    }
    main.is("in_charge").await;

    // Whether the main is off is not asked, because it answers.
    spare.press(json!({ "main_is_off": true })).await.ok(200);
    spare.is("in_charge").await;
    main.is("closed").await;
    assert_eq!(main.status().await["record"], spare.status().await["record"]);
    // But for this, which starts anew on any other machine.
    assert!(spare.number::<bool>(STAND_IN_IS_ANEW).await);
    assert_eq!(spare.number::<i64>(CALL_GROUPS).await, 0);
    assert_eq!(spare.number::<i64>(LAST_EVENT).await, before);
    assert!(spare.number::<i64>(EVENTS).await > 0);
    assert!(spare.number::<i64>(DEVICES).await > 0);
    assert_eq!(spare.number::<i64>(LAST_NUMBER).await, 7);
    let ann = spare.with(&machines.ann);
    let last = ann.get("/machines/last-takeover").await.ok(200)["takeover"].take();
    assert_eq!(last["planned"], true);
    machines.end().await;
}

#[sqlx::test]
async fn a_main_goes_on_if_the_spare_never_signs(db: PgPool) {
    let mut machines = Machines::new(db, 2).await;
    machines.change(1).start();
    machines.change(2).start();
    machines.on(1).is("in_charge").await;
    machines.on(2).is("waiting").await;
    let ann = machines.on(1).with(&machines.ann);
    let mut live = ann.live(json!({})).await;
    live.next().await;
    let nonce: Uuid = text(&machines.on(1).status().await["nonce"]).parse().unwrap();
    let request = hand_over(2, nonce);
    let body = json!({ "request": request });
    let main = machines.on(1).anyone();
    let said = main.post("/takeover/hand-over", body.clone()).await.ok(200);
    assert_eq!(said["place"], Value::Null);
    // From this moment on, it does nothing for anyone.
    assert_eq!(code(&ann.get("/me").await.ok(503)), "not_in_charge");
    let closed = loop {
        // What came before it may still be on its way.
        let next = live.next().await;
        if next.is_number() {
            break next;
        }
    };
    assert!(closed == 1012 || closed == 1013, "{closed}");
    machines.on(1).is("closed").await;
    let started = Instant::now();
    while main.post("/takeover/hand-over", body.clone()).await.ok(200)["place"].is_null() {
        assert!(started.elapsed() < Duration::from_secs(10));
        sleep(Duration::from_millis(100)).await;
    }

    // Also not after a restart.
    machines.change(1).stop().await;
    machines.change(1).start();
    sleep(Duration::from_secs(3)).await;
    assert_eq!(machines.on(1).status().await["state"], "closed");
    let past = SystemTime::now() - Duration::from_secs(61);
    let file = fs::File::open(machines.on(1).dir.join("handing-over")).unwrap();
    file.set_modified(past).unwrap();
    machines.on(1).is("in_charge").await;
    // The request from before is worth nothing now.
    machines.on(1).anyone().post("/takeover/hand-over", body).await.ok(403);
    machines.on(1).is("in_charge").await;
    machines.end().await;
}

#[sqlx::test]
async fn a_main_that_is_about_to_go_on_is_never_passed_over(db: PgPool) {
    let mut machines = Machines::new(db, 2).await;
    machines.change(1).start();
    machines.change(2).start();
    let (main, spare) = (machines.on(1), machines.on(2));
    main.is("in_charge").await;
    spare.is("waiting").await;
    let behind = "CREATE OR REPLACE FUNCTION played.pg_last_wal_replay_lsn() RETURNS pg_lsn
        LANGUAGE sql AS $$ SELECT '0/1'::pg_lsn $$;";
    let writes = format!("SET default_transaction_read_only = off; {behind}");
    sql(&spare.options, &spare.data, writes).await;
    assert_eq!(code(&spare.press(json!({})).await.ok(409)), "copy_behind");
    // The main is closed now, and has what the copy is missing.
    main.is("closed").await;
    for body in [json!({}), json!({ "main_is_off": true })] {
        assert_eq!(code(&spare.press(body).await.ok(409)), "taking_over");
    }
    assert!(take_over(&spare.dir, true).await.unwrap_err().contains("already taking over"));
    assert_eq!(spare.status().await["record"], Value::Null);
    main.is("in_charge").await;
    machines.end().await;
}

#[sqlx::test]
async fn only_the_command_goes_past_a_machine_that_hangs(db: PgPool) {
    let mut machines = Machines::new(db, 3).await;
    machines.change(2).start();
    machines.change(3).start();
    let (hangs, spare) = (machines.on(2), machines.on(3));
    hangs.is("waiting").await;
    spare.is("waiting").await;
    sql(&hangs.options, &hangs.spares, "DROP FUNCTION promote()".into()).await;
    hangs.press(json!({ "main_is_off": true })).await.ok(200);
    hangs.is("opening").await;
    for body in [json!({}), json!({ "main_is_off": true })] {
        assert_eq!(code(&spare.press(body).await.ok(409)), "taking_over");
    }
    assert!(take_over(&spare.dir, false).await.is_err());
    take_over(&spare.dir, true).await.unwrap();
    spare.is("in_charge").await;
    // Its database never took a change, so it can just wait again.
    hangs.is("waiting").await;
    machines.end().await;
}

#[sqlx::test]
async fn only_a_higher_record_of_the_group_shuts_a_main(db: PgPool) {
    let mut machines = Machines::new(db, 3).await;
    for number in 1..=3 {
        machines.change(number).start();
    }
    let main = machines.on(1);
    main.is("in_charge").await;
    let show = async |record: String| {
        main.anyone().post("/takeover/record", json!({ "record": record })).await
    };
    for made_up in [
        "a.b.c".into(),
        record_of([6; 32], GROUP, 9, 2),
        record_of(KEY, Uuid::from_u128(78), 9, 2),
        // A machine that is not in the list.
        record(9, 4),
        record(0, 2),
    ] {
        show(made_up).await.ok(400);
    }
    main.with(&machines.ann).get("/me").await.ok(200);

    // Two spares took over without knowing of each other. The lower number counts, whichever
    // comes first.
    assert_eq!(show(record(3, 3)).await.ok(200)["record"], record(3, 3));
    main.is("closed").await;
    assert_eq!(show(record(3, 2)).await.ok(200)["record"], record(3, 2));
    for lower in [record(3, 3), record(2, 1)] {
        assert_eq!(show(lower).await.ok(200)["record"], record(3, 2));
    }
    // Machines tell each other, and a restart changes nothing.
    let started = Instant::now();
    while machines.on(3).status().await["record"] != record(3, 2) {
        assert!(started.elapsed() < Duration::from_secs(30));
        sleep(Duration::from_millis(200)).await;
    }
    machines.change(1).stop().await;
    machines.change(1).start();
    sleep(Duration::from_secs(2)).await;
    assert_eq!(machines.on(1).status().await["state"], "closed");
    machines.on(1).with(&machines.ann).get("/me").await.ok(503);
    machines.end().await;
}

#[sqlx::test]
async fn a_main_asks_the_others_before_it_opens_the_door(db: PgPool) {
    let mut machines = Machines::new(db, 2).await;
    // Only the spare knows of the record. The main was off then.
    fs::write(machines.on(2).dir.join("record"), record(1, 2)).unwrap();
    machines.change(2).start();
    machines.on(2).is("waiting").await;
    machines.change(1).start();
    let started = Instant::now();
    while machines.on(1).status().await["state"] != "closed" {
        machines.on(1).with(&machines.ann).get("/me").await.ok(503);
        assert!(started.elapsed() < Duration::from_secs(20));
    }
    machines.end().await;
}

#[sqlx::test]
async fn a_power_cut_between_the_steps_changes_nothing(db: PgPool) {
    let mut machines = Machines::new(db, 2).await;
    let before: i64 = machines.on(2).number(LAST_EVENT).await;
    // Only the term was on the disk. Everything else comes from the next start.
    let takeover = json!({
        "term": 4, "at": "2026-12-30T12:00:00Z", "planned": false,
        "copied_until": "2026-12-30T10:00:00Z", "place": "0/5", "ends_sign_ins": true,
        "user_id": machines.ann.id, "used": [],
    });
    let dir = machines.on(2).dir.clone();
    fs::write(dir.join("term"), "4").unwrap();
    fs::write(dir.join("takeover"), takeover.to_string()).unwrap();
    machines.change(2).start();
    machines.on(2).is("in_charge").await;
    let check = async |machines: &Machines| {
        let spare = machines.on(2);
        assert_eq!(spare.number::<i64>(LAST_EVENT).await, before + 1_000_000);
        assert_eq!(spare.number::<i64>(CALL_GROUPS).await, 0);
        assert_eq!(spare.number::<i64>(TAKEOVERS).await, 1);
        assert_eq!(spare.number::<i64>(LAST_NUMBER).await, 1_000_007);
        assert!(!spare.dir.join("takeover").exists());
    };
    check(&machines).await;
    assert_eq!(machines.on(2).number::<i64>(SESSIONS).await, 0);
    let own = fs::read_to_string(dir.join("record")).unwrap();

    // The database was done, but the note of it was not gone yet.
    machines.change(2).stop().await;
    fs::write(dir.join("takeover"), takeover.to_string()).unwrap();
    machines.change(2).start();
    machines.on(2).is("in_charge").await;
    check(&machines).await;
    assert_eq!(fs::read_to_string(dir.join("record")).unwrap(), own);

    // The database takes changes already, but none of the steps after that was done.
    machines.change(2).stop().await;
    let undo = "DELETE FROM takeovers; UPDATE servers SET last_event = last_event - 1000000;
        UPDATE conversations SET last_number = 7;
        INSERT INTO call_groups (channel_id, state) SELECT id, '\\x01' FROM channels LIMIT 1;";
    sql(&machines.options, &machines.on(2).data, undo.into()).await;
    fs::write(dir.join("takeover"), takeover.to_string()).unwrap();
    machines.change(2).start();
    machines.on(2).is("in_charge").await;
    check(&machines).await;

    // Another machine took over with the same term meanwhile, and has the lower number.
    machines.change(2).stop().await;
    fs::write(dir.join("takeover"), takeover.to_string()).unwrap();
    fs::write(dir.join("record"), record(4, 1)).unwrap();
    machines.change(2).start();
    sleep(Duration::from_secs(2)).await;
    machines.on(2).is("closed").await;
    // Its next term is one that it never signed for.
    assert_eq!(fs::read_to_string(dir.join("term")).unwrap(), "4");
    machines.end().await;
}

#[sqlx::test]
async fn a_machine_does_not_start_with_a_record_it_cannot_read(db: PgPool) {
    let machines = Machines::new(db, 2).await;
    let main = machines.on(1);
    for broken in [String::new(), record_of([6; 32], GROUP, 1, 2)] {
        fs::write(main.dir.join("record"), broken).unwrap();
        assert!(main.spare().err().unwrap().contains("not from this group"));
    }
    machines.end().await;
}

#[sqlx::test]
async fn a_new_key_signs_the_same_record_again(db: PgPool) {
    const NEW: [u8; 32] = [6; 32];
    let claims = |token: &str| -> Value {
        let middle = BASE64_URL_SAFE_NO_PAD.decode(token.split('.').nth(1).unwrap());
        serde_json::from_slice(&middle.unwrap()).unwrap()
    };
    let machines = Machines::new(db, 1).await;
    let main = machines.on(1);
    let again = || sign_again(main.settings(), &NEW);
    assert!(!again().unwrap(), "there is no record yet");
    let kept = main.dir.join("record");
    fs::write(&kept, record(3, 2)).unwrap();
    // The second time is after a power cut.
    for _ in 0..2 {
        assert!(again().unwrap());
        assert_eq!(claims(&fs::read_to_string(&kept).unwrap()), claims(&record(3, 2)));
    }
    // The new key may not be in its place yet when the server starts again.
    assert!(Spare::open(main.settings()).is_ok());
    assert!(Spare::open(Settings { key: NEW, ..main.settings() }).is_ok());
    assert!(Spare::open(Settings { key: [7; 32], ..main.settings() }).is_err());
    let made_up = record_of([7; 32], GROUP, 4, 1);
    fs::write(&kept, &made_up).unwrap();
    assert!(again().is_err());
    assert_eq!(fs::read_to_string(&kept).unwrap(), made_up);
    machines.end().await;
}

#[sqlx::test]
async fn a_removal_says_which_spare_has_it(db: PgPool) {
    let mut machines = Machines::new(db, 3).await;
    for number in 1..=3 {
        machines.change(number).start();
    }
    let main = machines.on(1);
    main.is("in_charge").await;
    let copies = async |rows: &str| {
        let change = format!("DELETE FROM played_copies; INSERT INTO played_copies {rows}");
        sql(&machines.options, &main.spares, change).await;
    };
    let ann = main.with(&machines.ann);
    let roles = format!("/servers/{}/roles", machines.server);
    let role = text(&ann.post(&roles, json!({ "name": "x" })).await.ok(201)["id"]);
    let path = format!("/servers/{}/roles/{role}", machines.server);

    // No spare follows. The answer comes at once.
    let started = Instant::now();
    let (_, copied) = changed(&ann, Method::PATCH, &path, json!({ "name": "a" })).await;
    assert_eq!(copied.unwrap(), "");
    assert!(started.elapsed() < Duration::from_secs(2));

    // One has it and one is behind.
    copies("VALUES (2, 'FFFFFFFF/0'), (3, '0/1')").await;
    let (change, copied) = changed(&ann, Method::PATCH, &path, json!({ "name": "b" })).await;
    assert_eq!(copied.unwrap(), "2");
    let change = change.unwrap();
    let has = ann.get(&format!("/machines/has?change={change}")).await.ok(200);
    assert_eq!(has, json!({ "in_charge": true, "machines": [2] }));

    // Both are behind. The person hears of it after 5 seconds, and nobody else waits.
    copies("VALUES (2, '0/1'), (3, '0/1')").await;
    let started = Instant::now();
    let slow = tokio::spawn({
        let (ann, path) = (ann.clone(), path.clone());
        async move { changed(&ann, Method::PATCH, &path, json!({ "name": "c" })).await }
    });
    sleep(Duration::from_millis(500)).await;
    let messages = format!("/channels/{}/messages", machines.channel);
    let bob = main.with(&machines.bob);
    bob.say(&machines.channel, "hello").await;
    assert!(!slow.is_finished());
    let (_, copied) = slow.await.unwrap();
    assert_eq!(copied.unwrap(), "");
    assert!((5..9).contains(&started.elapsed().as_secs()), "{:?}", started.elapsed());

    // Also a role that someone holds in one place only.
    copies("VALUES (2, 'FFFFFFFF/0'), (3, '0/1')").await;
    let groups = format!("/servers/{}/groups", machines.server);
    let group = text(&ann.post(&groups, json!({ "name": "g" })).await.ok(201)["id"]);
    for place in [format!("/channels/{}", machines.channel), format!("{groups}/{group}")] {
        let held = format!("{place}/members/{}/roles/{role}", machines.bob.id);
        ann.put(&held, json!({})).await.ok(204);
        let (_, copied) = changed(&ann, Method::DELETE, &held, json!({})).await;
        assert_eq!(copied.unwrap(), "2", "{place}");
    }

    // Nothing that takes nothing away has this, and nothing that was refused.
    let message = json!({ "body": "hi", "nonce": Uuid::new_v4() });
    let (change, _) = changed(&ann, Method::POST, &messages, message).await;
    assert_eq!(change, None);
    let (change, _) = changed(&bob, Method::PATCH, &path, json!({ "name": "d" })).await;
    assert_eq!(change, None);
    ann.get("/machines/has?change=1.2").await.ok(400);
    machines.end().await;
}

/// What is closed or taken off must not be back after a takeover without anyone hearing of it.
#[sqlx::test]
async fn closing_something_on_the_shelf_says_which_spare_has_it(db: PgPool) {
    let mut machines = Machines::new(db, 2).await;
    for number in 1..=2 {
        machines.change(number).start();
    }
    let main = machines.on(1);
    main.is("in_charge").await;
    let copies = "DELETE FROM played_copies; INSERT INTO played_copies VALUES (2, 'FFFFFFFF/0')";
    sql(&machines.options, &main.spares, copies.into()).await;
    let ann = main.with(&machines.ann);
    let games = format!("/servers/{}/shelf/games", machines.server);
    let game = ann.post(&games, json!({ "name": "Valheim" })).await.ok(201);
    let game_path = format!("/shelf/games/{}", text(&game["id"]));
    let sections = format!("{game_path}/sections");
    let section = ann.post(&sections, json!({ "title": "Join" })).await.ok(201);
    let section_path = format!("/shelf/sections/{}", text(&section["id"]));
    let world = json!({ "name": "Winter" });
    let world = ann.post(&format!("{game_path}/worlds"), world).await.ok(201);
    let world_path = format!("/shelf/worlds/{}", text(&world["id"]));
    for (method, path, revision) in [
        (Method::PATCH, &world_path, &world["revision"]),
        (Method::DELETE, &world_path, &Value::Null),
        (Method::PATCH, &section_path, &section["revision"]),
        (Method::PATCH, &game_path, &game["revision"]),
        (Method::DELETE, &section_path, &Value::Null),
        (Method::DELETE, &game_path, &Value::Null),
    ] {
        let body = json!({ "revision": revision, "role_ids": [] });
        let (_, copied) = changed(&ann, method.clone(), path, body).await;
        assert_eq!(copied.as_deref(), Some("2"), "{method} {path}");
    }
    machines.end().await;
}

/// A spare that takes over without the lockdown lets whoever it shuts out back in.
#[sqlx::test]
async fn a_lockdown_says_which_spare_has_it(db: PgPool) {
    let mut machines = Machines::new(db, 2).await;
    for number in 1..=2 {
        machines.change(number).start();
    }
    let main = machines.on(1);
    main.is("in_charge").await;
    let copies = "DELETE FROM played_copies; INSERT INTO played_copies VALUES (2, 'FFFFFFFF/0')";
    sql(&machines.options, &main.spares, copies.into()).await;
    let ann = main.with(&machines.ann);
    let path = format!("/servers/{}/lockdown", machines.server);

    let (_, copied) = changed(&ann, Method::POST, &path, json!({ "minutes": 10 })).await;
    assert_eq!(copied.as_deref(), Some("2"));
    let (_, copied) = changed(&ann, Method::PATCH, &path, json!({ "read_only": true })).await;
    assert_eq!(copied.as_deref(), Some("2"));
    // Ending it takes nothing away.
    let (change, _) = changed(&ann, Method::DELETE, &path, json!({})).await;
    assert_eq!(change, None);
    machines.end().await;
}

#[sqlx::test]
async fn members_learn_where_the_machines_are(db: PgPool) {
    let mut machines = Machines::new(db, 2).await;
    machines.change(2).start();
    machines.on(2).is("waiting").await;
    machines.change(1).start();
    let main = machines.on(1);
    main.is("in_charge").await;
    main.anyone().get("/machines").await.ok(401);
    let seen = main.with(&machines.bob).get("/machines").await.ok(200);
    let key = SigningKey::from_bytes(&KEY).verifying_key().to_bytes();
    let list = json!([
        { "number": 1, "address": "https://m1.example" },
        { "number": 2, "address": "https://m2.example" },
    ]);
    assert_eq!(
        seen,
        json!({ "group": GROUP, "key": BASE64_URL_SAFE_NO_PAD.encode(key), "machines": list })
    );
    let seen = main.with(&machines.ann).get("/machines").await.ok(200);
    let spare = &seen["machines"][1];
    assert!(spare["is_reached"] == true && spare["follows"] == true, "{spare}");
    assert!(spare["copied_until"].is_string());
    let nothing = main.with(&machines.bob).get("/machines/last-takeover").await.ok(200);
    assert_eq!(nothing, json!({ "takeover": null }));
    machines.end().await;
}

/// What `deploy/move.sh` does on both machines, up to where the host has to say yes.
impl Machines {
    /// Two machines that know each other only from a move.
    async fn apart(db: PgPool) -> Self {
        let machines = Self::new(db, 2).await;
        for machine in &machines.all {
            let list: Vec<Value> = (1..=2)
                .map(|number| {
                    json!({
                        "number": number,
                        "address": "https://voice.example",
                        "moved": number != machine.number,
                    })
                })
                .collect();
            let list = json!({ "group": GROUP, "machines": list });
            fs::write(machine.dir.join("list"), list.to_string()).unwrap();
        }
        let new = machines.on(2);
        let data = &new.data;
        let whole = format!(
            "ALTER DATABASE \"{data}\" SET test.is_copy = off;
             ALTER DATABASE \"{data}\" RESET default_transaction_read_only;"
        );
        sql(&machines.options, "postgres", whole).await;
        machines
    }

    async fn pack(&mut self) -> String {
        let old = self.change(1);
        let record = sign_move(old.settings(), 2).unwrap();
        keep_record(old.settings(), &record).unwrap();
        // Doing it again after a power cut changes nothing.
        keep_record(old.settings(), &record).unwrap();
        old.start();
        old.is("closed").await;
        record
    }

    async fn unpack(&mut self, record: &str) {
        let at = self.on(1).address;
        let old = OldMachine {
            number: 1,
            url: "https://voice.example".into(),
            at: Some(at),
            until: None,
        };
        let new = self.change(2);
        arrive(new.settings(), record, old.clone()).unwrap();
        arrive(new.settings(), record, old).unwrap();
        // The servers of these tests have no certificate. `deploy/test_move.py` has some.
        let kept = new.dir.join("old-machine");
        let plain = fs::read_to_string(&kept).unwrap().replace("https:", "http:");
        fs::write(kept, plain).unwrap();
        new.start();
        new.says("held").await;
    }
}

impl Machine {
    async fn standing(&self) -> Vec<String> {
        let said = standing_of(self.settings(), self.address).await.unwrap();
        said.split(' ').map(str::to_owned).collect()
    }

    async fn says(&self, state: &str) {
        for _ in 0..100 {
            if self.standing().await[0] == state {
                return;
            }
            sleep(Duration::from_millis(300)).await;
        }
        panic!("machine {} is not {state}", self.number);
    }

    async fn open_door(&self, said: OldSays) -> Result<(), String> {
        open_door(&self.dir, said).await
    }
}

#[sqlx::test]
async fn a_server_moves_to_another_machine(db: PgPool) {
    let mut machines = Machines::apart(db).await;
    machines.change(1).start();
    machines.on(1).is("in_charge").await;
    let about = machines.on(1).anyone().get("/about").await.ok(200);
    assert_eq!(about["spares"], 0, "one that it moves to is no spare");
    machines.change(1).stop().await;

    let record = machines.pack().await;
    let refused = machines.on(1).anyone().get("/me").await.ok(503);
    assert_eq!(code(&refused), "not_in_charge");
    assert_eq!(refused["error"]["message"], "This server moved to another machine.");

    machines.unpack(&record).await;
    let new = machines.on(2);
    assert_eq!(new.status().await["state"], "opening");
    assert_eq!(who_answers(new.settings()).await.unwrap(), Verdict::Off);
    new.open_door(OldSays::Nothing).await.unwrap();
    new.is("in_charge").await;

    // Nobody signs in again, private messages go on, and nobody is in an old call.
    let ann = new.with(&machines.ann);
    ann.get("/me").await.ok(200);
    assert_eq!(new.number::<i64>(CALL_GROUPS).await, 0);
    assert!(new.number::<i64>(DEVICES).await > 0);
    assert_eq!(new.number::<i64>(LAST_NUMBER).await, 7);
    let last = ann.get("/machines/last-takeover").await.ok(200);
    assert_eq!(last["takeover"]["moved"], true);
    assert_eq!(last["takeover"]["planned"], true);
    assert_eq!(ann.get("/about").await.ok(200)["spares"], 0);
    let shown = ann.get("/machines").await.ok(200);
    assert_eq!(shown["machines"][0]["moved"], true);
    assert!(!shown.to_string().contains(&machines.on(1).address.to_string()));
    let changed = changed(&ann, Method::PATCH, "/me", json!({ "display_name": "Anna" })).await;
    assert_eq!(changed, (None, None), "there is no spare to wait for");

    // It doesn't arrive a second time, and opens by itself from now on.
    let old = OldMachine { number: 1, url: "https://voice.example".into(), at: None, until: None };
    assert!(arrive(new.settings(), &record, old).unwrap_err().contains("open already"));
    machines.change(2).stop().await;
    machines.change(2).start();
    machines.on(2).is("in_charge").await;
    machines.end().await;
}

#[sqlx::test]
async fn a_move_can_be_taken_back_before_the_new_door_opens(db: PgPool) {
    let mut machines = Machines::apart(db).await;
    let record = machines.pack().await;
    machines.unpack(&record).await;
    let (old, new) = (machines.on(1), machines.on(2));
    let (back, opened) = tokio::join!(take_back(&old.dir, false), async {
        old.is("in_charge").await;
        new.open_door(OldSays::Gone).await
    });
    back.unwrap();
    assert!(opened.is_err(), "both are open");
    new.is("closed").await;
    assert_eq!(old.number::<i64>(DEVICES).await, 2);
    old.with(&machines.ann).get("/me").await.ok(200);
    assert_eq!(old.status().await["machine"], 1);
    // The next one is a move of its own.
    machines.change(1).stop().await;
    let again = sign_move(machines.on(1).settings(), 2).unwrap();
    assert_ne!(again, record);
    machines.end().await;
}

#[sqlx::test]
async fn two_after_a_move_end_as_one(db: PgPool) {
    let mut machines = Machines::apart(db).await;
    let record = machines.pack().await;
    machines.unpack(&record).await;
    machines.on(2).open_door(OldSays::Nothing).await.unwrap();
    machines.on(2).is("in_charge").await;
    // The host insists, though the new one was open. It doesn't answer at the server's name.
    take_back(&machines.on(1).dir, true).await.unwrap();
    machines.on(1).is("in_charge").await;
    machines.on(2).is("closed").await;
    let old = machines.on(1);
    assert_eq!(old.number::<i64>(SESSIONS).await, 0);
    assert_eq!(old.number::<i64>(DEVICES).await, 0);
    assert_eq!(old.number::<i64>(LAST_NUMBER).await, 1_000_007);
    machines.end().await;
}

#[sqlx::test]
async fn without_the_old_machine_the_host_has_to_say_more(db: PgPool) {
    let mut machines = Machines::apart(db).await;
    machines.change(1).start();
    machines.on(1).is("in_charge").await;
    machines.change(1).stop().await;
    let record = machines.pack().await;
    let word = machines.on(1).standing().await[3].clone();
    machines.change(1).stop().await;
    // The listener of the test is still open, but nobody answers there.
    machines.unpack(&record).await;
    let new = machines.on(2);
    assert_eq!(who_answers(new.settings()).await.unwrap(), Verdict::Nobody);
    let nothing = new.open_door(OldSays::Nothing).await.unwrap_err();
    assert!(nothing.contains("doesn't answer"), "{nothing}");
    let word_for_on = new.standing().await[3].clone();
    assert_ne!(word, word_for_on);
    for wrong in [&word_for_on, "", "off"] {
        let wrong = new.open_door(OldSays::Word(wrong.into())).await.unwrap_err();
        assert!(wrong.contains("not the word"), "{wrong}");
    }
    // A power cut doesn't open it either.
    machines.change(2).stop().await;
    machines.change(2).start();
    machines.on(2).says("held").await;
    machines.on(2).open_door(OldSays::Word(word.to_uppercase())).await.unwrap();
    machines.on(2).is("in_charge").await;
    machines.end().await;
}

#[sqlx::test]
async fn only_the_right_record_moves_a_server(db: PgPool) {
    let mut machines = Machines::apart(db).await;
    let (old, new) = (machines.on(1), machines.on(2));
    assert!(sign_move(old.settings(), 3).is_err());
    assert!(sign_move(old.settings(), 1).is_err());
    assert!(sign_move(new.settings(), 1).unwrap_err().contains("not in charge"));
    for wrong in [record(1, 1), record(1, 3), record_of([6; 32], GROUP, 1, 2), "x".into()] {
        assert!(keep_record(old.settings(), &wrong).is_err());
    }
    let from = |number, url: &str| OldMachine { number, url: url.into(), at: None, until: None };
    let right = record(1, 2);
    let url = "https://voice.example";
    assert!(arrive(new.settings(), &right, from(3, url)).is_err());
    assert!(arrive(new.settings(), &right, from(1, "http://voice.example")).is_err());
    assert!(arrive(new.settings(), &record(1, 1), from(1, url)).is_err());
    assert!(!new.dir.join("record").exists());
    // A term is used up as soon as it was signed for.
    sign_move(old.settings(), 2).unwrap();
    assert_eq!(fs::read_to_string(old.dir.join("term")).unwrap(), "1");
    sign_move(old.settings(), 2).unwrap();
    assert_eq!(fs::read_to_string(old.dir.join("term")).unwrap(), "2");
    assert!(!old.dir.join("record").exists());

    machines.change(1).start();
    machines.on(1).is("in_charge").await;
    let nobody = open_door(&machines.on(1).dir, OldSays::Gone).await;
    assert!(nobody.unwrap_err().contains("doesn't wait for that"));
    machines.end().await;
}
