use std::{
    env, fs,
    process::Command,
    sync::{
        Arc,
        atomic::{AtomicU64, Ordering::Relaxed},
    },
    time::Duration,
};

use null9_server::health::Machine;
use serde_json::{Value, json};
use sqlx::PgPool;
use tokio::time;
use uuid::Uuid;

use crate::common::{Client, TestServer, machine_with};

/// The first look at the machine takes a moment.
async fn health(client: &Client) -> Value {
    for _ in 0..50 {
        let reply = client.get("/health").await;
        if reply.status != 503 {
            return reply.ok(200);
        }
        time::sleep(Duration::from_millis(100)).await;
    }
    panic!("the server never looked at its machine");
}

async fn warned_before(db: &PgPool) -> Value {
    sqlx::query(
        "INSERT INTO health_warnings (about, id, level, at)
         VALUES ('memory', '01890000-0000-7000-8000-000000000001', 'watch', '2026-12-30 12:00Z')",
    )
    .execute(db)
    .await
    .unwrap();
    json!([{
        "about": "memory", "id": "01890000-0000-7000-8000-000000000001", "level": "watch",
        "at": "2026-12-30T12:00:00Z",
    }])
}

#[sqlx::test]
async fn only_people_who_run_the_machine_see_how_it_does(db: PgPool) {
    let disk = env::temp_dir();
    let machine = Machine::real(Some(disk.clone()), Some(disk.clone()), None, None);
    let server = TestServer::start_on(db, machine).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let ben = server.join(&ann, &id, "ben").await;
    for path in ["/health", "/health/history"] {
        server.anyone().get(path).await.ok(401);
        ben.get(path).await.ok(403);
    }

    let shown = health(&ann).await;
    assert_eq!(shown["calls"], json!({ "people": 0, "streams": 0 }));
    assert_eq!(shown["same_disk"], true);
    assert!(shown["memory"]["free"].as_i64().unwrap() > 0);

    // The same as the machine's own tool says, give or take what other programs do meanwhile.
    let df = Command::new("df").args(["-B1", "--output=used,avail"]).arg(&disk).output();
    let df = String::from_utf8(df.unwrap().stdout).unwrap();
    let df: Vec<i64> = df.split_whitespace().skip(2).map(|n| n.parse().unwrap()).collect();
    for (name, theirs) in [("used", df[0]), ("free", df[1])] {
        let ours = shown["files"][name].as_i64().unwrap();
        assert!((ours - theirs).abs() < 2_000_000_000, "{name}: {ours}, df says {theirs}");
    }
}

#[sqlx::test]
async fn the_numbers_are_kept_for_seven_days(db: PgPool) {
    sqlx::query(
        "INSERT INTO health (at, files_free, people, streams)
         VALUES (now() - interval '8 days', 1, 0, 0), (now() - interval '6 days', 2, 3, 1)",
    )
    .execute(&db)
    .await
    .unwrap();
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let history = ann.get("/health/history").await.ok(200);
    let first = &history.as_array().unwrap()[0];
    assert_eq!((&first["files_free"], &first["people"]), (&json!(2), &json!(3)));
    assert!(first["processor_used"].is_null());
}

#[sqlx::test]
async fn a_warning_reaches_every_device_of_the_host_and_nobody_else(db: PgPool) {
    let warnings = warned_before(&db).await;
    // This machine can't tell its memory. Looked at as often as usual in tests, that would end
    // the warning after half a second.
    let machine = Machine { every: Duration::from_secs(60), ..machine_with(|| 50) };
    let server = TestServer::start_on(db, machine).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let ben = server.join(&ann, &id, "ben").await;
    // A restart keeps the warning, with its id, so that apps don't repeat it.
    assert_eq!(health(&ann).await["warnings"], warnings);

    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;
    assert_eq!(live.next().await, json!({ "type": "health", "warnings": warnings }));
    let mut quiet = ann.quiet().await;
    assert_eq!(quiet.next().await, json!({ "notices": [], "warnings": warnings }));

    let mut live = ben.live(json!({})).await;
    live.next_of("ready").await;
    assert!(time::timeout(Duration::from_secs(2), live.next()).await.is_err());
    assert_eq!(ben.quiet().await.next().await, json!({ "notices": [] }));
}

#[sqlx::test]
async fn do_not_disturb_keeps_warnings_from_the_phone(db: PgPool) {
    warned_before(&db).await;
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    health(&ann).await;
    ann.put("/me/do-not-disturb", json!({ "on": true })).await.ok(204);
    assert_eq!(ann.quiet().await.next().await, json!({ "notices": [] }));
}

#[sqlx::test]
async fn a_disk_that_fills_up_is_told_at_once_and_only_once(db: PgPool) {
    let free = Arc::new(AtomicU64::new(50));
    let machine = {
        let free = Arc::clone(&free);
        machine_with(move || free.load(Relaxed))
    };
    let mut server = TestServer::start_on(db.clone(), machine.clone()).await;
    let ann = server.admin("ann").await;
    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;

    free.store(10, Relaxed);
    let told = live.next_of("health").await["warnings"].take();
    assert_eq!((&told[0]["about"], &told[0]["level"]), (&json!("database"), &json!("watch")));
    assert_eq!(told.as_array().unwrap().len(), 1);

    // Wait until it is saved, and more: 11 looks make a row of the history.
    let rows = async || ann.get("/health/history").await.ok(200).as_array().unwrap().clone();
    while rows().await.is_empty() {
        time::sleep(Duration::from_millis(50)).await;
    }
    assert_eq!(rows().await[0]["people"], 0);
    server.stop().await;
    let server = TestServer::start_on(db, machine).await;
    let ann = ann.on(&server);
    assert_eq!(health(&ann).await["warnings"], told);

    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;
    assert_eq!(live.next_of("health").await["warnings"], told);
    free.store(50, Relaxed);
    assert_eq!(live.next_of("health").await["warnings"], json!([]));
    free.store(10, Relaxed);
    let again = live.next_of("health").await["warnings"].take();
    assert_ne!(again[0]["id"], told[0]["id"]);
}

#[sqlx::test]
async fn the_host_hears_of_a_backup_that_failed(db: PgPool) {
    let dir = env::temp_dir().join(format!("null9-backups-{}", Uuid::now_v7()));
    fs::create_dir(&dir).unwrap();
    let every = Duration::from_millis(50);
    let machine = Machine { every, ..Machine::real(None, None, Some(dir.clone()), None) };
    let server = TestServer::start_on(db, machine).await;
    let ann = server.admin("ann").await;
    // Until someone turns them on.
    assert!(health(&ann).await["backups"].is_null());
    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;

    let now = time_now();
    let write = |state: &str| {
        // As backup.sh does, so that nobody reads half of it.
        fs::write(dir.join("state.new"), state).unwrap();
        fs::rename(dir.join("state.new"), dir.join("state")).unwrap();
    };
    write(&format!("backup_at={now}\nbackup_problem=space\ntest_problem=restore\n"));
    fs::write(dir.join("on"), now.to_string()).unwrap();
    let told = live.next_of("health").await["warnings"].take();
    let told: Vec<_> =
        told.as_array().unwrap().iter().map(|it| (&it["about"], &it["level"])).collect();
    assert_eq!(told, [(&json!("backup"), &json!("watch")), (&json!("backup_test"), &json!("act"))]);
    let shown = health(&ann).await["backups"].take();
    assert_eq!((&shown["problem"], &shown["test_problem"]), (&json!("space"), &json!("restore")));
    assert!(shown["last"].is_string());

    write(&format!("backup_at={now}\nbackup_problem=\ntest_problem=\n"));
    assert_eq!(live.next_of("health").await["warnings"], json!([]));
    // Turned off.
    fs::remove_file(dir.join("on")).unwrap();
    time::sleep(Duration::from_millis(300)).await;
    assert!(health(&ann).await["backups"].is_null());
    fs::remove_dir_all(dir).unwrap();
}

fn time_now() -> u64 {
    let since = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH);
    since.unwrap().as_secs()
}
