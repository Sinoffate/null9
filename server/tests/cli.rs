//! Tests the commands that people run on the machine itself.

use std::{
    io::Write,
    process::{Command, Output, Stdio},
};

use sqlx::{ConnectOptions, PgPool};
use tokio::net::TcpListener;

const PASSWORD: &str = "a long test password";

/// The server's program with only these settings, so that the ones on the machine running
/// the tests make no difference.
fn program(args: &[&str], settings: &[(&str, &str)]) -> Command {
    let mut command = Command::new(env!("CARGO_BIN_EXE_null9-server"));
    command.args(args).env_clear().envs(settings.iter().copied());
    command
}

async fn run(mut command: Command, input: &'static str) -> Output {
    tokio::task::spawn_blocking(move || {
        let mut child = command
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        // A command that stops before it reads the password closes the pipe.
        let _ = child.stdin.take().unwrap().write_all(input.as_bytes());
        child.wait_with_output().unwrap()
    })
    .await
    .unwrap()
}

#[track_caller]
fn fails_with(output: Output, reason: &str) {
    let errors = String::from_utf8(output.stderr).unwrap();
    assert!(!output.status.success() && errors.contains(reason), "{errors}");
}

fn address(db: &PgPool) -> String {
    db.connect_options().to_url_lossy().to_string()
}

async fn stored_hash(db: &PgPool) -> String {
    sqlx::query_scalar("SELECT password_hash FROM users WHERE username = 'ann' AND is_admin")
        .fetch_one(db)
        .await
        .unwrap()
}

#[sqlx::test]
async fn an_admin_is_created_once_and_can_get_a_new_password(db: PgPool) {
    let url = address(&db);
    let command = |args: &[&str]| program(args, &[("DATABASE_URL", &url)]);

    fails_with(run(command(&["create-admin", "ann"]), "short\n").await, "at least 10 characters");
    fails_with(run(command(&["reset-password", "ann"]), PASSWORD).await, "no such account");
    let created = run(command(&["create-admin", "Ann"]), "a long test password\r\n").await;
    assert!(created.status.success(), "{created:?}");
    assert_eq!(created.stdout, b"Created ann.\n");
    fails_with(run(command(&["create-admin", "ann"]), PASSWORD).await, "username is taken");

    sqlx::query(
        "INSERT INTO sessions (id, user_id, token_hash, device_name, expires_at)
         SELECT id, id, 'x', '', now() + interval '1 day' FROM users",
    )
    .execute(&db)
    .await
    .unwrap();
    let before = stored_hash(&db).await;
    let reset = run(command(&["reset-password", "ann"]), "another long password\n").await;
    assert!(reset.status.success(), "{reset:?}");
    assert_ne!(stored_hash(&db).await, before);
    let sessions: i64 =
        sqlx::query_scalar("SELECT count(*) FROM sessions").fetch_one(&db).await.unwrap();
    assert_eq!(sessions, 0);
}

#[sqlx::test]
async fn someone_who_lost_their_authenticator_app_can_be_let_in(db: PgPool) {
    let url = address(&db);
    let command = |args: &[&str]| program(args, &[("DATABASE_URL", &url)]);
    let turn_off = ["turn-off-two-factor", "ann"];
    fails_with(run(command(&turn_off), "").await, "no such account");
    assert!(run(command(&["create-admin", "ann"]), PASSWORD).await.status.success());
    let off = run(command(&turn_off), "").await;
    assert_eq!(off.stdout, b"Two-factor sign-in was not on for ann.\n");

    sqlx::query(
        "INSERT INTO two_factor (user_id, sealed_key, is_on) SELECT id, 'x', true FROM users",
    )
    .execute(&db)
    .await
    .unwrap();
    // A new password alone does not get past it.
    let reset = run(command(&["reset-password", "ann"]), PASSWORD).await;
    let said = String::from_utf8(reset.stdout).unwrap();
    assert!(said.contains("run turn-off-two-factor ann"), "{said}");
    let off = run(command(&turn_off), "").await;
    assert_eq!(off.stdout, b"ann can now sign in with only their password.\n");
    let reset = run(command(&["reset-password", "ann"]), PASSWORD).await;
    assert_eq!(reset.stdout, b"Changed the password for ann.\n");
}

#[sqlx::test]
async fn an_account_is_deleted_only_after_typing_its_name_again(db: PgPool) {
    let url = address(&db);
    let command = |args: &[&str]| program(args, &[("DATABASE_URL", &url)]);
    for name in ["ann", "bob", "cat"] {
        assert!(run(command(&["create-admin", name]), PASSWORD).await.status.success());
    }
    sqlx::raw_sql(
        "INSERT INTO servers (id, name, owner_id)
             SELECT gen_random_uuid(), 'Home', id FROM users WHERE username = 'ann';
         INSERT INTO members (server_id, user_id, joined_seq)
             SELECT s.id, u.id, 0 FROM servers s, users u WHERE username IN ('ann', 'bob');",
    )
    .execute(&db)
    .await
    .unwrap();
    let delete = ["delete-account", "ann"];
    let give = |heir| ["delete-account", "ann", "--give-servers-to", heir];
    let count = async || {
        let query = "SELECT count(*) FROM users WHERE username = 'ann'";
        sqlx::query_scalar::<_, i64>(query).fetch_one(&db).await.unwrap()
    };

    fails_with(run(command(&["delete-account", "dan"]), "dan\n").await, "no such account");
    fails_with(run(command(&delete), "ann\n").await, "owns these servers: Home");
    fails_with(run(command(&give("ann")), "ann\n").await, "someone else");
    fails_with(run(command(&give("cat")), "ann\n").await, "not a member of all");
    for wrong in ["", "\n", "bob\n"] {
        fails_with(run(command(&give("bob")), wrong).await, "Nothing was deleted");
    }
    assert_eq!(count().await, 1);

    let done = run(command(&give("bob")), "Ann\n").await;
    fails_with(done, "Nothing was deleted");
    let done = run(command(&give("bob")), "ann\r\n").await;
    assert!(done.status.success(), "{done:?}");
    assert_eq!(count().await, 0);
    let owner: String =
        sqlx::query_scalar("SELECT username FROM users u JOIN servers s ON s.owner_id = u.id")
            .fetch_one(&db)
            .await
            .unwrap();
    assert_eq!(owner, "bob");

    assert!(run(command(&["delete-account", "cat"]), "cat\n").await.status.success());
    fails_with(run(command(&["delete-account", "bob"]), "bob\n").await, "owns these servers");
}

#[sqlx::test]
async fn the_health_check_follows_the_server_and_its_database(db: PgPool) {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    // In a container the server listens on every address, which is not one to connect to.
    let listen = format!("0.0.0.0:{port}");
    let check = || run(program(&["healthcheck"], &[("NULL9_LISTEN", &listen)]), "");

    let config = null9_server::config::Config {
        time_zone: "UTC".into(),
        listen: listener.local_addr().unwrap(),
        trusted_proxies: vec![],
        calls: None,
        files: None,
        max_emoji_bytes: 0,
        about: Default::default(),
        setup_code: None,
        two_factor_key: None,
        update_dir: None,
        domain: None,
        machine: null9_server::health::Machine::real(None, None, None),
        ai: None,
        steam: None,
    };
    let app = null9_server::App::new(db.clone(), config);
    let server = tokio::spawn(null9_server::serve(app, listener, std::future::pending()));
    let healthy = check().await;
    assert!(healthy.status.success(), "{healthy:?}");
    db.close().await;
    fails_with(check().await, "not healthy");
    server.abort();
    let _ = server.await;
    fails_with(check().await, "Cannot reach the server");
}

#[tokio::test]
async fn wrong_settings_stop_the_server_with_a_reason() {
    let secret = "test-only-secret-that-is-32-chars-or-more";
    let calls = ("LIVEKIT_PUBLIC_URL", "wss://calls.example");
    let key = ("LIVEKIT_API_KEY", "key");
    let ai = ("NULL9_AI_URL", "http://127.0.0.1:11434");
    let model = ("NULL9_AI_MODEL", "llama-test");
    for (settings, reason) in [
        (vec![], "Set DATABASE_URL"),
        (vec![("DATABASE_URL", "nonsense")], "not a valid PostgreSQL address"),
        (vec![("DATABASE_URL", "a"), ("DATABASE_URL_FILE", "b")], "not both"),
        (vec![("DATABASE_URL_FILE", "/nowhere")], "cannot read /nowhere"),
        (vec![("NULL9_LISTEN", "8080")], "NULL9_LISTEN must look like"),
        (vec![("NULL9_TRUSTED_PROXIES", "127.0.0.1, proxy")], "proxy is not an IP address"),
        (vec![("NULL9_YOUNGEST_AGE", "none")], "NULL9_YOUNGEST_AGE must be"),
        (vec![("NULL9_SETUP_CODE", "too-short")], "NULL9_SETUP_CODE must be"),
        (vec![("NULL9_TWO_FACTOR_KEY", "too-short")], "NULL9_TWO_FACTOR_KEY must be 64"),
        (vec![("NULL9_GAME_NEWS", "steam.example")], "NULL9_GAME_NEWS must be on or off"),
        (vec![ai], "Set both or none of NULL9_AI_URL"),
        (vec![ai, model, ("NULL9_AI", "yes")], "NULL9_AI must be on or off"),
        (vec![("NULL9_AI_URL", "127.0.0.1:11434"), model], "NULL9_AI_URL must look like"),
        (vec![ai, model, ("NULL9_AI_KEY_FILE", "/nowhere")], "cannot read /nowhere"),
        // An address on the internet is shown as a problem on the page for the host, and never
        // connected to.
        (vec![("NULL9_AI_URL", "https://ai.example"), model], "Set DATABASE_URL"),
        (vec![calls, key], "Set all or none"),
        (vec![calls, key, ("LIVEKIT_API_SECRET", "short")], "at least 32 characters"),
        // Complete call settings are fine, so the next problem is the missing database.
        (vec![calls, key, ("LIVEKIT_API_SECRET", secret)], "Set DATABASE_URL"),
    ] {
        fails_with(run(program(&[], &settings), "").await, reason);
    }
    fails_with(run(program(&["help"], &[]), "").await, "Usage: null9-server");
}

/// Asks a made-up model through the server's own program, and reads all that it logs.
#[sqlx::test]
async fn no_log_holds_a_question_or_an_answer(db: PgPool) {
    use serde_json::{Value, json};

    // It answers, then fails with a text of its own.
    let model = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let ai = format!("http://{}", model.local_addr().unwrap());
    let replies = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let reply = async move || {
        let is_first = replies.fetch_add(1, std::sync::atomic::Ordering::SeqCst) == 0;
        let message = json!({ "choices": [{ "message": { "content": "secret answer" } }] });
        let status = if is_first { 200 } else { 500 };
        (axum::http::StatusCode::from_u16(status).unwrap(), axum::Json(message))
    };
    let app = axum::Router::new().fallback(reply);
    tokio::spawn(async { axum::serve(model, app).await });

    let url = address(&db);
    let free = TcpListener::bind("127.0.0.1:0").await.unwrap().local_addr().unwrap();
    let listen = free.to_string();
    let settings = [
        ("DATABASE_URL", url.as_str()),
        ("NULL9_LISTEN", &listen),
        ("NULL9_AI_URL", &ai),
        ("NULL9_AI_MODEL", "llama-test"),
        ("NULL9_AI_KEY", "secret-key"),
        ("RUST_LOG", "debug"),
    ];
    let made = run(program(&["create-admin", "ann"], &settings[..1]), PASSWORD).await;
    assert!(made.status.success());
    let mut server = program(&[], &settings).stderr(Stdio::piped()).spawn().unwrap();
    // Read all the time, because the server stops when nobody does.
    let mut log = server.stderr.take().unwrap();
    let log = std::thread::spawn(move || {
        let mut all = String::new();
        std::io::Read::read_to_string(&mut log, &mut all).map(|_| all)
    });

    let http = reqwest::Client::builder().no_proxy().build().unwrap();
    let send = async |method: &str, path: &str, token: &str, body: Value| -> Option<Value> {
        let request =
            http.request(method.parse().unwrap(), format!("http://{listen}/api/v1{path}"));
        let response = request.bearer_auth(token).json(&body).send().await.ok()?;
        assert!(response.status().is_success(), "{method} {path}: {}", response.status());
        Some(response.json().await.unwrap_or_default())
    };
    let sign_in = json!({ "username": "ann", "password": PASSWORD, "device_name": "test" });
    let mut signed_in = None;
    for _ in 0..200 {
        signed_in = send("POST", "/sign-in", "", sign_in.clone()).await;
        if signed_in.is_some() {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    let token = signed_in.unwrap()["token"].as_str().unwrap().to_owned();
    let made = send("POST", "/servers", &token, json!({ "name": "Home" })).await.unwrap();
    let channel = format!("/channels/{}", made["channels"][0]["id"].as_str().unwrap());
    send("PUT", &format!("{channel}/ai"), &token, json!({ "allowed": true })).await.unwrap();
    for wanted in ["answered", "no_answer"] {
        let nonce = made["channels"][usize::from(wanted == "answered")]["id"].clone();
        let question = json!({ "body": "@ai secret question", "ask_ai": true, "nonce": nonce });
        let asked = send("POST", &format!("{channel}/messages"), &token, question).await.unwrap();
        let path = format!("/messages/{}", asked["id"].as_str().unwrap());
        let mut state = Value::Null;
        for _ in 0..100 {
            let message = send("GET", &path, &token, Value::Null).await.unwrap();
            state = message["ai_question"].clone();
            if state != "waiting" {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        }
        assert_eq!(state, wanted);
    }
    server.kill().unwrap();
    server.wait().unwrap();
    let log = log.join().unwrap().unwrap();
    // The log is there, and says that there was a problem.
    assert!(log.contains("/channels/{channel}/messages") && log.contains("NoAnswer"), "{log}");
    assert!(!log.contains("secret"), "{log}");
}
