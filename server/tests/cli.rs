//! Tests the commands that people run on the machine itself.

use std::{
    fs,
    io::Write,
    process::{Command, Output, Stdio},
};

use sqlx::{ConnectOptions, PgPool};
use tokio::net::TcpListener;
use uuid::Uuid;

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
async fn the_host_gives_a_server_away_after_typing_its_name(db: PgPool) {
    let url = address(&db);
    let command = |args: &[&str]| program(args, &[("DATABASE_URL", &url)]);
    for name in ["ann", "bob", "cat", "dan"] {
        assert!(run(command(&["create-admin", name]), PASSWORD).await.status.success());
    }
    // Dan could take it back from Ann, and Bob is asked to stand in.
    sqlx::raw_sql(
        "INSERT INTO servers (id, name, owner_id)
             SELECT gen_random_uuid(), name, id FROM users, (VALUES ('Home'), ('Twin'), ('Twin')) n
                 (name) WHERE username = 'ann';
         INSERT INTO members (server_id, user_id, joined_seq)
             SELECT s.id, u.id, 0 FROM servers s, users u WHERE username <> 'cat';
         INSERT INTO owner_changes (server_id, old_owner_id, new_owner_id, by_host)
             SELECT s.id, u.id, s.owner_id, false FROM servers s, users u
             WHERE name = 'Home' AND username = 'dan';
         INSERT INTO stand_ins (server_id, owner_id, stand_in_id, phase, days)
             SELECT s.id, s.owner_id, u.id, 'asked', 30 FROM servers s, users u
             WHERE name = 'Home' AND username = 'bob';",
    )
    .execute(&db)
    .await
    .unwrap();
    let owners = async || {
        let query = "SELECT name || ' ' || username FROM servers s JOIN users u
             ON u.id = s.owner_id ORDER BY 1";
        sqlx::query_scalar::<_, String>(query).fetch_all(&db).await.unwrap()
    };
    let before = owners().await;
    let give = ["give-server", "Home", "bob"];
    fails_with(run(command(&["give-server", "Nowhere", "bob"]), "").await, "no server with");
    fails_with(run(command(&["give-server", "Home", "eve"]), "Home\n").await, "no such account");
    fails_with(run(command(&["give-server", "Home", "cat"]), "Home\n").await, "not a member");
    fails_with(run(command(&["give-server", "Home", "ann"]), "Home\n").await, "owns it already");
    let twins = run(command(&["give-server", "Twin", "bob"]), "Twin\n").await;
    fails_with(twins, "Use the id of one of them");
    for wrong in ["", "\n", "home\n", "bob\n"] {
        fails_with(run(command(&give), wrong).await, "Nothing was changed");
    }
    assert_eq!(owners().await, before);

    let done = run(command(&give), "Home\r\n").await;
    let said = String::from_utf8(done.stdout).unwrap();
    assert!(done.status.success(), "{said}");
    for part in ["ann owns it", "bob is no longer the stand-in", "dan can then no longer take"] {
        assert!(said.contains(part), "{part}: {said}");
    }
    assert_eq!(owners().await, ["Home bob", "Twin ann", "Twin ann"]);
    let left: (i64, i64, bool) = sqlx::query_as(
        "SELECT (SELECT count(*) FROM stand_ins), (SELECT count(*) FROM owner_changes),
             (SELECT bool_and(by_host AND way_back_id IS NULL) FROM owner_changes)",
    )
    .fetch_one(&db)
    .await
    .unwrap();
    assert_eq!(left, (0, 1, true));
    let log: String = sqlx::query_scalar(
        "SELECT details->>'how' FROM log WHERE action = 'owner_changed' AND by_server",
    )
    .fetch_one(&db)
    .await
    .unwrap();
    assert_eq!(log, "by_host");

    let twin: String = sqlx::query_scalar("SELECT min(id::text) FROM servers WHERE name = 'Twin'")
        .fetch_one(&db)
        .await
        .unwrap();
    assert!(run(command(&["give-server", &twin, "dan"]), "Twin\n").await.status.success());
    assert_eq!(owners().await, ["Home bob", "Twin ann", "Twin dan"]);
}

const LOGIN: [(&str, &str); 6] = [
    ("NULL9_LOGIN_SERVICE", "https://127.0.0.1:9/realm"),
    ("NULL9_LOGIN_CLIENT_ID", "null9"),
    ("NULL9_LOGIN_CLIENT_SECRET", "made-up-secret"),
    ("NULL9_ADDRESS", "https://voice.example.org:443"),
    ("NULL9_TWO_FACTOR_KEY", "0707070707070707070707070707070707070707070707070707070707070707"),
    ("NULL9_LOGIN_NEW_PEOPLE", "invited"),
];

#[sqlx::test]
async fn a_login_service_needs_all_its_settings(db: PgPool) {
    let url = address(&db);
    let test = |change: &[(&str, &str)]| {
        let mut settings = vec![("DATABASE_URL", url.as_str())];
        settings.extend(LOGIN);
        settings.retain(|(name, _)| !change.iter().any(|(changed, _)| changed == name));
        settings.extend(change);
        run(program(&["test-own-login"], &settings), "")
    };
    fails_with(test(&[]).await, "did not answer");
    // What setup.sh makes for those who don't use this.
    fails_with(test(&[("NULL9_LOGIN_SERVICE", "")]).await, "Set NULL9_LOGIN_SERVICE first");
    for (name, _) in &LOGIN[1..5] {
        fails_with(test(&[(name, "")]).await, name);
    }
    for wrong in ["http://login.example.org", "https://me:pass@login.example.org", "login"] {
        fails_with(test(&[("NULL9_LOGIN_SERVICE", wrong)]).await, "https");
    }
    fails_with(test(&[("NULL9_LOGIN_NEW_PEOPLE", "all")]).await, "invited or everyone");
    fails_with(test(&[("NULL9_LOGIN_CA", "nothing")]).await, "certificate authority");
}

#[sqlx::test]
async fn people_get_back_in_without_the_login_service(db: PgPool) {
    let url = address(&db);
    let command = |args: &[&str]| program(args, &[("DATABASE_URL", &url)]);
    let untie = ["untie-all"];
    let none = run(command(&untie), "untie-all\n").await;
    assert!(String::from_utf8(none.stdout).unwrap().ends_with("No account was tied.\n"));
    for name in ["ann", "bob"] {
        assert!(run(command(&["create-admin", name]), PASSWORD).await.status.success());
    }
    sqlx::raw_sql(
        "UPDATE users SET password_hash = '';
         INSERT INTO login_ties (user_id, issuer, subject)
             SELECT id, 'https://login.example.org', username FROM users;",
    )
    .execute(&db)
    .await
    .unwrap();
    for wrong in ["", "\n", "yes\n"] {
        fails_with(run(command(&untie), wrong).await, "Nothing was changed");
    }

    let reset = run(command(&["reset-password", "ann"]), PASSWORD).await;
    let said = String::from_utf8(reset.stdout).unwrap();
    assert!(said.contains("no longer tied to your login service"), "{said}");
    let codes = run(command(&untie), "untie-all\n").await;
    let said = String::from_utf8(codes.stdout).unwrap();
    let last = said.lines().last().unwrap().trim();
    let (name, code) = last.split_once("  ").unwrap();
    // Only for bob, and with 128 random bits.
    assert_eq!((name, code.replace('-', "").len()), ("bob", 32), "{said}");
    let kept: Vec<Vec<u8>> =
        sqlx::query_scalar("SELECT code_hash FROM tie_codes").fetch_all(&db).await.unwrap();
    assert_eq!(kept.len(), 1);
    let ties: i64 =
        sqlx::query_scalar("SELECT count(*) FROM login_ties").fetch_one(&db).await.unwrap();
    assert_eq!(ties, 0);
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
        max_gif_bytes: 0,
        about: Default::default(),
        setup_code: None,
        two_factor_key: None,
        update_dir: None,
        games_dir: None,
        domain: None,
        guests: true,
        own_login: None,
        machine: null9_server::health::Machine::real(None, None, None, None),
        spare: None,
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

/// Asks about a restored backup as `deploy/backup.sh` does, and waits for the answer.
async fn ask_about_backup(db: &PgPool) -> String {
    sqlx::raw_sql(
        "CREATE SCHEMA backup_check; CREATE TABLE backup_check.answer (said text NOT NULL)",
    )
    .execute(db)
    .await
    .unwrap();
    for _ in 0..300 {
        let said: Option<String> = sqlx::query_scalar("SELECT said FROM backup_check.answer")
            .fetch_optional(db)
            .await
            .unwrap();
        if let Some(said) = said {
            sqlx::raw_sql("DROP SCHEMA backup_check CASCADE").execute(db).await.unwrap();
            return said;
        }
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    }
    panic!("no answer");
}

#[sqlx::test]
async fn a_restored_backup_is_checked_when_asked(db: PgPool) {
    struct Stop(std::process::Child);
    impl Drop for Stop {
        fn drop(&mut self) {
            let _ = self.0.kill();
            let _ = self.0.wait();
        }
    }
    let url = address(&db);
    let _checker = Stop(program(&["check-backups"], &[("DATABASE_URL", &url)]).spawn().unwrap());

    assert_eq!(ask_about_backup(&db).await, "ok");
    // Updated since this program was started.
    sqlx::raw_sql(
        "INSERT INTO _sqlx_migrations (version, description, success, checksum, execution_time)
         VALUES (99999, 'later', true, '', 0)",
    )
    .execute(&db)
    .await
    .unwrap();
    assert_eq!(ask_about_backup(&db).await, "older");
    sqlx::raw_sql(
        "DELETE FROM _sqlx_migrations WHERE version = 99999;
         UPDATE _sqlx_migrations SET checksum = 'x' WHERE version = 1",
    )
    .execute(&db)
    .await
    .unwrap();
    assert_eq!(ask_about_backup(&db).await, "failed");
}

/// Another machine may be in charge. Until the server can read who it is, it opens no door.
#[tokio::test]
async fn a_record_that_cannot_be_read_keeps_the_server_shut() {
    let dir = std::env::temp_dir().join(format!("null9-record-{}", Uuid::new_v4()));
    fs::create_dir(&dir).unwrap();
    let list = dir.join("machines.json");
    let group = r#"{"group": "0190a000-0000-7000-8000-000000000000", "machines": []}"#;
    fs::write(&list, group).unwrap();
    let secret = "ab".repeat(32);
    let all = [
        ("NULL9_SPARE_DIR", dir.to_str().unwrap()),
        ("NULL9_MACHINE_NUMBER", "1"),
        ("NULL9_SPARE_KEY", secret.as_str()),
        ("NULL9_MACHINES", list.to_str().unwrap()),
    ];
    let start = |missing: &'static str| {
        let settings: Vec<_> = all.into_iter().filter(|(name, _)| *name != missing).collect();
        run(program(&[], &settings), "")
    };

    // Without a record it goes on, so the next problem is the missing database. A folder that
    // isn't there holds none either.
    fails_with(run(program(&[], &all[..1]), "").await, "Set DATABASE_URL");
    let nowhere = [("NULL9_SPARE_DIR", "/nowhere")];
    fails_with(run(program(&[], &nowhere), "").await, "Set DATABASE_URL");

    fs::write(dir.join("record"), "not-for-the-log").unwrap();
    for (missing, reason) in [
        ("NULL9_MACHINE_NUMBER", "keeps a record of who is in charge"),
        ("NULL9_SPARE_KEY", "Set NULL9_SPARE_KEY"),
        ("NULL9_MACHINES", "Set NULL9_MACHINES"),
        ("", "is not from this group of machines"),
    ] {
        let output = start(missing).await;
        assert!(!String::from_utf8_lossy(&output.stderr).contains("not-for-the-log"));
        fails_with(output, reason);
    }
    fails_with(run(program(&[], &all[..1]), "").await, "Set NULL9_MACHINE_NUMBER");
    fs::remove_dir_all(dir).unwrap();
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

#[sqlx::test]
async fn only_the_host_reads_the_most_serious_reports(db: PgPool) {
    let url = address(&db);
    let files = std::env::temp_dir().join(format!("null9-cli-{}", uuid::Uuid::new_v4()));
    let dir = files.to_str().unwrap();
    let command =
        |args: &[&str]| program(args, &[("DATABASE_URL", &url), ("NULL9_FILES_DIR", dir)]);
    let out = |output: Output| {
        assert!(output.status.success(), "{output:?}");
        String::from_utf8(output.stdout).unwrap()
    };
    assert_eq!(out(run(command(&["reports"]), "").await), "There are no reports for you.\n");

    assert!(run(command(&["create-admin", "ann"]), PASSWORD).await.status.success());
    // Not valid as text, to see that it comes out unchanged.
    let picture = [0x89, b'P', 0xff, 0, b'\n'];
    let id = uuid::Uuid::from_u128(7);
    std::fs::create_dir_all(files.join("kept")).unwrap();
    std::fs::write(files.join("kept").join(id.to_string()), picture).unwrap();
    sqlx::raw_sql(
        "INSERT INTO servers (id, name, owner_id) SELECT gen_random_uuid(), 'Home', id FROM users;
         INSERT INTO reports (id, code, for_host, kind, username, keep_until, body, excerpt)
             VALUES (gen_random_uuid(), 'AB23', true, 'message', 'eve', now(), '', '{}');
         INSERT INTO reports (id, code, server_id, for_host, kind, body, excerpt)
             SELECT gen_random_uuid(), 'CD45', id, false, 'message', '', '{}' FROM servers;
         INSERT INTO report_files (report_id, file_id, position, name, size, kept)
             SELECT id, '00000000-0000-0000-0000-000000000007', 0, E'a\\x1b[2J.png', 5, true
             FROM reports WHERE code = 'AB23';",
    )
    .execute(&db)
    .await
    .unwrap();
    let listed = out(run(command(&["reports"]), "").await);
    assert!(listed.starts_with("AB23  OPEN") && !listed.contains("CD45"), "{listed}");
    let shown = out(run(command(&["report", "ab23"]), "").await);
    assert!(shown.contains("eve") && shown.contains("\\u{1b}[2J.png"), "{shown}");
    let copy = run(command(&["report", "AB23", "file", "1"]), "").await;
    assert_eq!(copy.stdout, picture);

    fails_with(run(command(&["report", "CD45"]), "").await, "no such report");
    fails_with(run(command(&["report", "AB23", "file", "2"]), "").await, "have that file");
    fails_with(run(command(&["report", "AB23", "hide"]), "").await, "no message to hide");
    fails_with(run(command(&["report", "AB23", "keep", "soon"]), "").await, "days");
    let kept = out(run(command(&["report", "AB23", "keep", "30"]), "").await);
    assert!(kept.starts_with("It is kept until"), "{kept}");
    assert!(out(run(command(&["report", "AB23", "close"]), "").await).starts_with("Closed."));
    std::fs::remove_dir_all(files).unwrap();
}

#[tokio::test]
async fn the_commands_for_moving_need_a_machine_with_a_number() {
    let newest = run(program(&["newest-migration"], &[]), "").await;
    let newest: i64 = String::from_utf8(newest.stdout).unwrap().trim().parse().unwrap();
    assert!(newest >= 111);
    let url = "https://voice.example";
    for command in [
        &["standing"][..],
        &["sign-move", "2"],
        &["keep-record"],
        &["arrive", "1", url, "203.0.113.5:443"],
        &["who-answers"],
    ] {
        fails_with(run(program(command, &[]), "a record").await, "has no number");
    }
    fails_with(run(program(&["take-back"], &[]), "").await, "Set NULL9_SPARE_DIR");
    for wrong in
        [&["sign-move", "two"][..], &["arrive", "1", url, "nowhere"], &["open-door", "now"]]
    {
        fails_with(run(program(wrong, &[]), "").await, "Usage:");
    }
}
