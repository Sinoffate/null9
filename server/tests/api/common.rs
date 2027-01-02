//! Runs a real server on a free port, against a real database.

use std::{
    net::SocketAddr,
    path::PathBuf,
    sync::Arc,
    time::{Duration, Instant},
};

use futures_util::{SinkExt, StreamExt};
use null9_server::{
    App,
    about::About,
    accounts, ai, auth,
    config::{CallConfig, Config, FileConfig},
    game_news::Steam,
    health::{Counters, Look, Machine, Space},
    own_login::service::Settings,
    serve,
    setup::Code,
};
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;
use tokio::{net::TcpListener, sync::oneshot, task::JoinHandle};
use tokio_tungstenite::{
    MaybeTlsStream, WebSocketStream, connect_async,
    tungstenite::{self, Message, client::IntoClientRequest},
};

pub const PASSWORD: &str = "a long test password";
pub const CALL_SECRET: &str = "test-only-secret-that-is-32-chars-or-more";
/// Security keys are bound to it.
pub const DOMAIN: &str = "voice.example.org";
pub const SETUP_CODE: &str = "test-setup-code-1234";
/// Nothing listens there, as when the media server is down.
const NO_MEDIA: &str = "http://127.0.0.1:9";

pub struct TestServer {
    pub address: SocketAddr,
    pub db: PgPool,
    pub files: PathBuf,
    stop: Option<oneshot::Sender<()>>,
    running: Option<JoinHandle<std::io::Result<()>>>,
}

/// Refuses to save a change to what people can see unless there is an event for it, which
/// `events::emit` asks for. Live connections go on trusting what they know until there is one.
/// It looks at what the server saves in every test, so new code is held to it as well.
const EVENTS_ARE_NEEDED: &str = "
    CREATE OR REPLACE FUNCTION require_event() RETURNS trigger LANGUAGE plpgsql AS $$
    DECLARE
        changed jsonb := to_jsonb(CASE TG_OP WHEN 'DELETE' THEN OLD ELSE NEW END);
        server uuid := changed ->> CASE TG_TABLE_NAME WHEN 'servers' THEN 'id' ELSE 'server_id' END;
        now_at xid := pg_current_xact_id()::xid;
    BEGIN
        -- Nobody is connected to a server that is new or gone.
        IF EXISTS (SELECT FROM events
                WHERE server_id = server AND channel_id IS NULL AND xmin = now_at)
            OR NOT EXISTS (SELECT FROM servers WHERE id = server) THEN
            RETURN NULL;
        END IF;
        RAISE EXCEPTION '% on % without an event', TG_OP, TG_TABLE_NAME;
    END $$;
    DO $$
    DECLARE
        change text[];
    BEGIN
        FOREACH change SLICE 1 IN ARRAY ARRAY[
            ['overrides', 'INSERT OR UPDATE OR DELETE'],
            ['members', 'INSERT OR DELETE'],
            ['member_roles', 'INSERT OR UPDATE OR DELETE'],
            ['place_roles', 'INSERT OR UPDATE OR DELETE'],
            ['roles', 'INSERT OR DELETE OR UPDATE OF permissions, always, never,
                own_only, givers, protect_remove, protect_time_out, protect_mute, protect_move,
                protect_whisper, position, self_pick,
                limit_timeout_minutes, limit_ban_minutes, limit_file_bytes, limit_all_files_bytes,
                limit_temporary_channels, limit_invite_uses, limit_invite_hours,
                limit_share_height, limit_share_fps, limit_share_kbps'],
            ['channels', 'INSERT OR DELETE OR UPDATE OF group_id, follows_group'],
            ['channel_groups', 'INSERT OR DELETE'],
            ['servers', 'UPDATE OF owner_id']]
        LOOP
            -- After a restart they are there. Making them again could wait for a query of the server
            -- before, which in turn waits for this.
            CONTINUE WHEN EXISTS (SELECT FROM pg_trigger
                WHERE tgname = 'needs_event' AND tgrelid = change[1]::regclass);
            EXECUTE format('CREATE CONSTRAINT TRIGGER needs_event AFTER %s ON %I
                DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION require_event()',
                change[2], change[1]);
        END LOOP;
    END $$";

/// For tests that build the tables themselves, with `migrations = false`. On GitHub a new
/// database has all tables already, because building them for each test takes too long.
pub async fn empty(db: &PgPool) {
    let sql = "DROP SCHEMA public CASCADE; CREATE SCHEMA public";
    sqlx::raw_sql(sql).execute(db).await.unwrap();
}

/// A machine with this much free space, in percent. It never changes by itself, so that the
/// real one can be as full as it likes.
pub fn machine_with(free: impl Fn() -> u64 + Send + Sync + 'static) -> Machine {
    let look = move || {
        let free = free();
        let disk = Some(Space { used: 100 - free, free });
        let counters = Counters { at: Instant::now(), processor: None, network: None };
        Look { files: disk, database: disk, same_disk: true, memory: None, counters, backups: None }
    };
    Machine { look: Arc::new(look), every: Duration::from_millis(50), upload_mbps: None }
}

fn calls_at(url: &str) -> CallConfig {
    CallConfig {
        public_url: "wss://calls.example".into(),
        url: url.into(),
        api_key: "test-key".into(),
        api_secret: CALL_SECRET.into(),
        signing_key: Some([7; 32]),
    }
}

/// The settings of a server for a test.
pub fn config(files: PathBuf, max_file_bytes: i64, machine: Machine) -> Config {
    Config {
        listen: ([127, 0, 0, 1], 0).into(),
        trusted_proxies: vec![[127, 0, 0, 1].into()],
        calls: Some(calls_at(NO_MEDIA)),
        files: Some(FileConfig {
            dir: files.clone(),
            max_file_bytes,
            max_total_bytes: max_file_bytes * 5 / 2,
            max_person_bytes: max_file_bytes * 2,
        }),
        max_emoji_bytes: 1_000_000,
        max_gif_bytes: 300,
        about: About {
            host_name: Some("Ann".into()),
            host_contact: Some("ann@example.org".into()),
            ..Default::default()
        },
        setup_code: Code::choose(SETUP_CODE),
        two_factor_key: Some([8; 32]),
        update_dir: Some(files.join("update")),
        games_dir: Some(files.join("games")),
        domain: Some(DOMAIN.into()),
        guests: true,
        own_login: None,
        machine,
        spare: None,
        time_zone: "UTC".into(),
        ai: None,
        steam: None,
    }
}

pub fn roomy() -> Machine {
    machine_with(|| 50)
}

impl TestServer {
    pub async fn start(db: PgPool) -> Self {
        Self::start_with(db, 200_000, NO_MEDIA, true, roomy()).await
    }

    pub async fn start_without_two_factor_key(db: PgPool) -> Self {
        Self::start_with(db, 200_000, NO_MEDIA, false, roomy()).await
    }

    pub async fn start_with_space(db: PgPool, max_file_bytes: i64) -> Self {
        Self::start_with(db, max_file_bytes, NO_MEDIA, true, roomy()).await
    }

    pub async fn start_with_media(db: PgPool, url: &str) -> Self {
        Self::start_with(db, 200_000, url, true, roomy()).await
    }

    pub async fn start_without_guests(db: PgPool, url: &str) -> Self {
        Self::start_as(db, 200_000, url, true, roomy(), false).await
    }

    pub async fn start_on(db: PgPool, machine: Machine) -> Self {
        Self::start_with(db, 200_000, NO_MEDIA, true, machine).await
    }

    pub async fn start_with_ai(db: PgPool, ai: Option<ai::Setup>) -> Self {
        Self::start_changed(db, |config| Config { ai, ..config }).await
    }

    pub async fn start_without_calls(db: PgPool) -> Self {
        Self::start_changed(db, |config| Config { calls: None, ..config }).await
    }

    pub async fn start_with_login(db: PgPool, settings: Settings) -> Self {
        let own_login = Some(settings);
        Self::start_changed(db, |config| Config { own_login, ..config }).await
    }

    pub async fn start_with_steam(db: PgPool, steam: Steam) -> Self {
        let steam = Some(steam);
        Self::start_changed(db, |config| Config { steam, ..config }).await
    }

    pub async fn start_in_zone(db: PgPool, time_zone: &str) -> Self {
        let time_zone = time_zone.into();
        Self::start_changed(db, |config| Config { time_zone, ..config }).await
    }

    async fn start_with(
        db: PgPool,
        max_file_bytes: i64,
        url: &str,
        two_factor: bool,
        machine: Machine,
    ) -> Self {
        Self::start_as(db, max_file_bytes, url, two_factor, machine, true).await
    }

    async fn start_as(
        db: PgPool,
        max_file_bytes: i64,
        url: &str,
        two_factor: bool,
        machine: Machine,
        guests: bool,
    ) -> Self {
        let change = |config: Config| Config {
            calls: Some(calls_at(url)),
            two_factor_key: two_factor.then_some([8; 32]),
            guests,
            machine,
            files: config.files.map(|files| FileConfig {
                max_file_bytes,
                max_total_bytes: max_file_bytes * 5 / 2,
                max_person_bytes: max_file_bytes * 2,
                ..files
            }),
            ..config
        };
        Self::start_changed(db, change).await
    }

    async fn start_changed(db: PgPool, change: impl FnOnce(Config) -> Config) -> Self {
        crate::server_log::listen();
        sqlx::raw_sql(EVENTS_ARE_NEEDED).execute(&db).await.unwrap();
        let files = std::env::temp_dir().join(format!("null9-test-{}", uuid::Uuid::new_v4()));
        let config = change(config(files.clone(), 200_000, roomy()));
        let (address, stop, running) = Self::run(db.clone(), config).await;
        Self { address, db, files, stop: Some(stop), running: Some(running) }
    }

    /// Stops it, and starts it again with the same files, and with this space for them.
    pub async fn restart(&mut self, max_file_bytes: i64) {
        self.stop().await;
        let config = config(self.files.clone(), max_file_bytes, roomy());
        let (address, stop, running) = Self::run(self.db.clone(), config).await;
        self.address = address;
        self.stop = Some(stop);
        self.running = Some(running);
    }

    async fn run(
        db: PgPool,
        config: Config,
    ) -> (SocketAddr, oneshot::Sender<()>, JoinHandle<std::io::Result<()>>) {
        let listener = TcpListener::bind(config.listen).await.unwrap();
        let address = listener.local_addr().unwrap();
        let (stop, stopped) = oneshot::channel();
        let app = App::new(db, config);
        let running = tokio::spawn(serve(app, listener, async {
            let _ = stopped.await;
        }));
        (address, stop, running)
    }

    /// Lets the test change this table by itself without an event.
    pub async fn allow_changes_without_event(&self, table: &str) {
        let drop = format!("DROP TRIGGER needs_event ON {table}");
        sqlx::raw_sql(sqlx::AssertSqlSafe(drop)).execute(&self.db).await.unwrap();
    }

    /// Makes someone a member who can only read for now, or ends that.
    pub async fn only_reads(&self, who: &Client, only_reads: bool) {
        sqlx::query(
            "UPDATE members SET writes_at = CASE WHEN $2 THEN now() + interval '1 hour' END
             WHERE user_id::text = $1",
        )
        .bind(&who.id)
        .bind(only_reads)
        .execute(&self.db)
        .await
        .unwrap();
    }

    pub async fn stop(&mut self) {
        self.stop.take().unwrap().send(()).unwrap();
        self.running.take().unwrap().await.unwrap().unwrap();
    }

    /// Someone with this id, signed out.
    pub fn person(&self, id: &str) -> Client {
        Client { id: id.into(), ..self.anyone() }
    }

    pub fn anyone(&self) -> Client {
        Client { address: self.address, token: None, id: String::new() }
    }

    /// Creates an account that can create servers, as the command line does.
    pub async fn admin(&self, username: &str) -> Client {
        let hash = auth::hash_password_now(PASSWORD).unwrap();
        let mut db = self.db.acquire().await.unwrap();
        accounts::insert(&mut db, username, username, &hash, true).await.unwrap();
        self.sign_in(username).await
    }

    pub async fn sign_in(&self, username: &str) -> Client {
        let body = json!({ "username": username, "password": PASSWORD, "device_name": "test" });
        self.signed_in(self.anyone().post("/sign-in", body).await.ok(200))
    }

    /// Registers a new person with an invite made by `host`.
    pub async fn join(&self, host: &Client, server: &str, username: &str) -> Client {
        let invite = host.invite(server).await;
        let body = json!({ "invite": invite, "username": username, "password": PASSWORD });
        self.signed_in(self.anyone().post("/register", body).await.ok(201))
    }

    pub fn signed_in(&self, reply: Value) -> Client {
        Client {
            address: self.address,
            token: Some(text(&reply["token"])),
            id: text(&reply["account"]["id"]),
        }
    }
}

impl Drop for TestServer {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.files);
    }
}

pub fn text(value: &Value) -> String {
    value.as_str().unwrap_or_else(|| panic!("not text: {value}")).to_owned()
}

#[derive(Clone)]
pub struct Client {
    pub address: SocketAddr,
    pub token: Option<String>,
    pub id: String,
}

pub struct Reply {
    pub status: u16,
    pub body: Value,
}

impl Reply {
    #[track_caller]
    pub fn ok(self, status: u16) -> Value {
        assert_eq!(self.status, status, "{}", self.body);
        self.body
    }
}

impl Client {
    /// The same signed-in device, after the server came back at another address.
    pub fn on(&self, server: &TestServer) -> Self {
        Self { address: server.address, ..self.clone() }
    }

    pub async fn send(&self, method: Method, path: &str, body: Option<Value>) -> Reply {
        self.send_from("192.0.2.1", method, path, body).await
    }

    pub async fn send_from(
        &self,
        address: &str,
        method: Method,
        path: &str,
        body: Option<Value>,
    ) -> Reply {
        let mut request = reqwest::Client::builder()
            .no_proxy()
            .build()
            .unwrap()
            .request(method, format!("http://{}/api/v1{path}", self.address))
            .header("x-forwarded-for", address);
        if let Some(token) = &self.token {
            request = request.bearer_auth(token);
        }
        if let Some(body) = body {
            request = request.json(&body);
        }
        let response = request.send().await.unwrap();
        let status = response.status().as_u16();
        let body = response.text().await.unwrap();
        Reply { status, body: serde_json::from_str(&body).unwrap_or(Value::String(body)) }
    }

    pub async fn get(&self, path: &str) -> Reply {
        self.send(Method::GET, path, None).await
    }
    pub async fn post(&self, path: &str, body: Value) -> Reply {
        self.send(Method::POST, path, Some(body)).await
    }
    pub async fn put(&self, path: &str, body: Value) -> Reply {
        self.send(Method::PUT, path, Some(body)).await
    }
    pub async fn patch(&self, path: &str, body: Value) -> Reply {
        self.send(Method::PATCH, path, Some(body)).await
    }
    pub async fn delete(&self, path: &str) -> Reply {
        self.send(Method::DELETE, path, None).await
    }

    /// Creates a server and returns its id and the id of its text channel.
    pub async fn create_server(&self) -> (String, String) {
        let server = self.post("/servers", json!({ "name": "Test" })).await.ok(201);
        (text(&server["id"]), text(&server["channels"][0]["id"]))
    }

    /// For an account without a second step.
    pub async fn give_server(&self, server: &str, to: &str) -> Reply {
        let body = json!({ "user_id": to, "password": PASSWORD });
        self.put(&format!("/servers/{server}/owner"), body).await
    }

    /// For an account without a second step.
    pub async fn delete_server(&self, server: &str) -> Reply {
        self.post(&format!("/servers/{server}/delete"), json!({ "password": PASSWORD })).await
    }

    /// The id of the voice channel that a new server starts with.
    pub async fn voice_channel(&self, server: &str) -> String {
        let details = self.get(&format!("/servers/{server}")).await.ok(200);
        let channels = details["channels"].as_array().unwrap();
        text(&channels.iter().find(|c| c["kind"] == "voice").unwrap()["id"])
    }

    pub async fn invite(&self, server: &str) -> String {
        let path = format!("/servers/{server}/invites");
        text(&self.post(&path, json!({})).await.ok(201)["code"])
    }

    pub async fn say(&self, channel: &str, body: &str) -> Value {
        self.post_message(channel, json!({ "body": body })).await.ok(201)
    }

    pub async fn post_message(&self, channel: &str, mut message: Value) -> Reply {
        if message["nonce"].is_null() {
            message["nonce"] = json!(uuid::Uuid::new_v4());
        }
        self.post(&format!("/channels/{channel}/messages"), message).await
    }

    /// Creates a role with these permissions and gives it to `member`.
    pub async fn give_role(&self, server: &str, member: &Client, permissions: Value) -> String {
        let body = json!({ "name": "Role", "permissions": permissions });
        let role = text(&self.post(&format!("/servers/{server}/roles"), body).await.ok(201)["id"]);
        let path = format!("/servers/{server}/members/{}/roles/{role}", member.id);
        self.put(&path, Value::Null).await.ok(204);
        role
    }

    /// Announces a file, and returns its id.
    pub async fn announce(&self, channel: &str, name: &str, size: usize) -> String {
        let body = json!({ "name": name, "size": size });
        text(&self.post(&format!("/channels/{channel}/files"), body).await.ok(201)["id"])
    }

    pub async fn upload(&self, file: &str, content: Vec<u8>) -> u16 {
        let request = self.raw(Method::PUT, &format!("/files/{file}/content")).body(content);
        request.send().await.unwrap().status().as_u16()
    }

    pub async fn set_picture(&self, image: Vec<u8>) -> Reply {
        let response = self.raw(Method::PUT, "/me/picture").body(image).send().await.unwrap();
        Reply { status: response.status().as_u16(), body: response.json().await.unwrap() }
    }

    pub async fn set_banner(&self, image: Vec<u8>) -> Reply {
        let response = self.raw(Method::PUT, "/me/banner").body(image).send().await.unwrap();
        Reply { status: response.status().as_u16(), body: response.json().await.unwrap() }
    }

    pub async fn set_join_sound(&self, samples: Vec<u8>) -> Reply {
        let request = self.raw(Method::PUT, "/me/join-sound").body(samples);
        let response = request.send().await.unwrap();
        Reply { status: response.status().as_u16(), body: response.json().await.unwrap() }
    }

    pub fn raw(&self, method: Method, path: &str) -> reqwest::RequestBuilder {
        let client = reqwest::Client::builder().no_proxy().build().unwrap();
        let request = client.request(method, format!("http://{}/api/v1{path}", self.address));
        request.bearer_auth(self.token.as_ref().unwrap())
    }

    pub async fn live(&self, cursors: Value) -> Live {
        self.live_with(json!({ "cursors": cursors })).await
    }

    /// Says more than that when it connects.
    pub async fn live_with(&self, mut hello: Value) -> Live {
        let mut live = self.open("/live").await;
        hello["type"] = json!("resume");
        live.say(hello).await;
        live
    }

    /// The quiet connection for phones.
    pub async fn quiet(&self) -> Live {
        // As often as the server allows.
        self.open("/me/notifications/live?ping_seconds=30").await
    }

    pub async fn open(&self, path: &str) -> Live {
        Live(self.connect(path).await.unwrap(), Instant::now())
    }

    /// A WebSocket, or the status that the server answers instead.
    pub async fn connect(&self, path: &str) -> Result<Socket, u16> {
        let mut request =
            format!("ws://{}/api/v1{path}", self.address).into_client_request().unwrap();
        let header = format!("Bearer {}", self.token.as_ref().unwrap()).parse().unwrap();
        request.headers_mut().insert("authorization", header);
        match connect_async(request).await {
            Ok((socket, _)) => Ok(socket),
            Err(tungstenite::Error::Http(answer)) => Err(answer.status().as_u16()),
            Err(error) => panic!("{error}"),
        }
    }
}

pub type Socket = WebSocketStream<MaybeTlsStream<tokio::net::TcpStream>>;

/// With when it began.
pub struct Live(Socket, Instant);

impl Live {
    pub async fn say(&mut self, message: Value) {
        self.0.send(Message::text(message.to_string())).await.unwrap();
    }

    /// The next message, or the close code as a number. Skips who is present
    /// and who is talking, which can arrive at any time.
    pub async fn next(&mut self) -> Value {
        loop {
            let message = self.next_of_any().await;
            if !["presence", "talking", "connections"].iter().any(|kind| message["type"] == *kind) {
                return message;
            }
        }
    }

    /// Waits until the app is told exactly this.
    pub async fn wait_for_presence(&mut self, server: &str, online: &[&Client], calls: Value) {
        let mut online: Vec<&str> = online.iter().map(|c| c.id.as_str()).collect();
        online.sort();
        let wanted =
            json!({ "type": "presence", "server_id": server, "online": online, "calls": calls });
        let mut last = Value::Null;
        let wait = async {
            while last != wanted {
                last = self.next_of_any().await;
            }
        };
        let done = tokio::time::timeout(std::time::Duration::from_secs(15), wait).await;
        assert!(done.is_ok(), "wanted {wanted}, last was {last}");
    }

    pub async fn next_presence(&mut self) -> Value {
        loop {
            let message = self.next_of_any().await;
            if message["type"] == "presence" {
                return message;
            }
        }
    }

    /// Waits for the next news about who is talking.
    pub async fn next_talking(&mut self) -> Value {
        loop {
            let message = self.next_of_any().await;
            if message["type"] == "talking" {
                return message;
            }
        }
    }

    /// Like `next_talking`, but there must be none for a second.
    pub async fn hears_of_no_talking(&mut self) {
        let wait = std::time::Duration::from_secs(1);
        let news = tokio::time::timeout(wait, self.next_talking()).await;
        assert!(news.is_err(), "{news:?}");
    }

    /// Waits for the next news about how the connections of people in calls do.
    pub async fn next_connections(&mut self) -> Value {
        loop {
            let message = self.next_of_any().await;
            if message["type"] == "connections" {
                return message;
            }
        }
    }

    /// Like `next_connections`, but there must be none for a while.
    pub async fn hears_of_no_connections(&mut self) {
        let wait = std::time::Duration::from_secs(5);
        let news = tokio::time::timeout(wait, self.next_connections()).await;
        assert!(news.is_err(), "{news:?}");
    }

    pub async fn next_of_any(&mut self) -> Value {
        // Longer than the 10 seconds in which calls change nothing after a restart.
        let wait = std::time::Duration::from_secs(20);
        loop {
            // Other messages and pings can go on forever while a test waits for one that never
            // comes. No test takes nearly as long as this.
            assert!(self.1.elapsed().as_secs() < 300, "waited in vain");
            let frame = tokio::time::timeout(wait, self.0.next()).await.expect("nothing arrived");
            match frame {
                Some(Ok(Message::Text(text))) => return serde_json::from_str(&text).unwrap(),
                Some(Ok(Message::Close(Some(close)))) => return json!(u16::from(close.code)),
                Some(Ok(Message::Ping(_))) => {}
                other => panic!("unexpected {other:?}"),
            }
        }
    }

    /// Waits until the server drops the connection without a word.
    pub async fn is_dropped(&mut self) {
        let wait = std::time::Duration::from_secs(20);
        let dropped = async {
            while let Some(Ok(frame)) = self.0.next().await {
                assert!(!frame.is_close(), "{frame:?}");
            }
        };
        tokio::time::timeout(wait, dropped).await.expect("still connected");
    }

    pub async fn next_of(&mut self, kind: &str) -> Value {
        let message = self.next().await;
        assert!(message["type"] == kind || message["kind"] == kind, "wanted {kind}: {message}");
        message
    }
}
