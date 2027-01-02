use std::{
    fs::{self, File},
    path::PathBuf,
    process::Command,
    time::{Duration, SystemTime},
};

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, TestServer};

/// Stands in for the program that asks the game servers.
struct Asker(PathBuf);

impl Asker {
    fn start(server: &TestServer) -> Self {
        let folder = server.files.join("games/players");
        fs::create_dir_all(&folder).unwrap();
        let asker = Self(folder.join("game-servers.json"));
        asker.says(json!([game("friends-world"), game("island")]));
        asker
    }

    fn says(&self, list: Value) {
        fs::write(&self.0, list.to_string()).unwrap();
    }

    fn was_there_ago(&self, seconds: u64) {
        let time = SystemTime::now() - Duration::from_secs(seconds);
        File::options().write(true).open(&self.0).unwrap().set_modified(time).unwrap();
    }
}

fn game(id: &str) -> Value {
    json!({
        "id": id, "name": format!("The {id}"), "game": "Rust", "protocol": "valve", "join": "192.0.2.7:28015",
        "state": "up", "last_answer_at": "2026-12-30T11:00:00Z", "players": 3, "most_players": 50, "map": "A map", "player_names": null,
    })
}

/// What members see of it where the host does not let the app restart it.
fn seen(id: &str) -> Value {
    let mut seen = game(id);
    for field in ["container", "restart_again_at", "last_restart"] {
        seen[field] = Value::Null;
    }
    seen
}

/// Stands in for the program that restarts them.
struct Restarter(PathBuf);

impl Restarter {
    fn start(server: &TestServer) -> Self {
        let folder = server.files.join("games");
        for name in ["running", "request"] {
            fs::create_dir_all(folder.join(name)).unwrap();
        }
        Self(folder)
    }

    fn file(&self) -> PathBuf {
        self.0.join("running/containers.json")
    }

    fn says(&self, container: &str, restarted_at: Value, ended: Value) {
        let island = json!({ "id": "island", "container": container,
            "restarted_at": restarted_at, "ended": ended });
        fs::write(self.file(), json!([island]).to_string()).unwrap();
    }

    /// Takes the requests, as the program does.
    fn requests(&self) -> Vec<String> {
        let found = fs::read_dir(self.0.join("request")).unwrap().map(|file| {
            let file = file.unwrap();
            assert_eq!(file.metadata().unwrap().len(), 0);
            fs::remove_file(file.path()).unwrap();
            file.file_name().into_string().unwrap()
        });
        found.collect()
    }
}

fn now() -> i64 {
    SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).unwrap().as_secs() as i64
}

async fn shown(client: &Client, id: &str) -> Value {
    let mut shown = client.get(&format!("/servers/{id}/game-servers")).await.ok(200);
    assert!(shown.as_object_mut().unwrap().remove("now").unwrap().is_string());
    shown
}

#[sqlx::test]
async fn members_see_the_game_servers_chosen_for_their_server(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let (other, _) = ann.create_server().await;
    let ben = server.join(&ann, &id, "ben").await;
    let choices = format!("/servers/{id}/game-servers/choices");
    let choose = |ids: Value| ann.put(&choices, json!({ "ids": ids }));

    // The host has not turned it on.
    let off = json!({ "on": false, "asked_at": null, "game_servers": [] });
    assert_eq!(shown(&ben, &id).await, off);
    choose(json!([])).await.ok(409);

    // Nothing shows by itself.
    let asker = Asker::start(&server);
    let nothing = shown(&ben, &id).await;
    assert!(nothing["on"] == true && nothing["asked_at"].is_string());
    assert_eq!(nothing["game_servers"], json!([]));
    choose(json!(["island", "island"])).await.ok(204);
    assert_eq!(shown(&ben, &id).await["game_servers"], json!([seen("island")]));
    assert_eq!(shown(&ann, &other).await["game_servers"], json!([]));
    assert_eq!(
        ann.get(&choices).await.ok(200)["game_servers"],
        json!([
            { "id": "friends-world", "name": "The friends-world", "game": "Rust", "chosen": false,
                "is_asked": true, "can_restart": false },
            { "id": "island", "name": "The island", "game": "Rust", "chosen": true,
                "is_asked": true, "can_restart": false },
        ])
    );
    choose(json!(["island", "../island"])).await.ok(400);

    // One that the host took off the list is gone, and the rest stays.
    choose(json!(["island", "friends-world"])).await.ok(204);
    asker.says(json!([game("island")]));
    assert_eq!(shown(&ben, &id).await["game_servers"], json!([seen("island")]));

    // The program that asks went silent, so what it said may be wrong by now.
    asker.was_there_ago(200);
    let old = shown(&ben, &id).await["game_servers"][0].take();
    assert_eq!((&old["state"], &old["name"]), (&json!("unknown"), &json!("The island")));
    assert_eq!(old["last_answer_at"], "2026-12-30T11:00:00Z");
    assert!(["players", "most_players", "map", "player_names"].iter().all(|f| old[f].is_null()));
    fs::remove_file(&asker.0).unwrap();
    assert_eq!(shown(&ben, &id).await, off);

    let log = ann.get(&format!("/servers/{id}/log?action=game_servers_chosen")).await.ok(200);
    assert_eq!(log["entries"].as_array().unwrap().len(), 2);
    assert_eq!(
        log["entries"][0]["details"]["game_servers"],
        json!({ "from": ["island"], "to": ["friends-world", "island"] })
    );
}

#[sqlx::test]
async fn only_someone_who_runs_the_installation_and_the_server_chooses(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let ben = server.join(&ann, &id, "ben").await;
    let eve = server.admin("eve").await;
    let asker = Asker::start(&server);
    let choices = format!("/servers/{id}/game-servers/choices");
    let body = || json!({ "ids": ["island"] });

    // Eve runs the installation too, but is not in this server.
    eve.get(&format!("/servers/{id}/game-servers")).await.ok(404);
    eve.put(&choices, body()).await.ok(404);
    server.anyone().get(&choices).await.ok(401);
    ben.get(&choices).await.ok(403);
    // Owning the server is not enough.
    ann.give_server(&id, &ben.id).await.ok(204);
    ben.get(&choices).await.ok(403);
    ben.put(&choices, body()).await.ok(403);
    // Nor is running the installation and being a member.
    ann.get(&choices).await.ok(403);
    ann.put(&choices, body()).await.ok(403);

    // More of them at once than the database has connections.
    ben.give_server(&id, &ann.id).await.ok(204);
    let all = (0..40).map(|_| ann.get(&choices));
    for answer in futures_util::future::join_all(all).await {
        answer.ok(200);
    }

    // Opening a pipe that nobody writes to must not wait.
    fs::remove_file(&asker.0).unwrap();
    assert!(Command::new("mkfifo").arg(&asker.0).status().unwrap().success());
    assert_eq!(shown(&ann, &id).await["on"], false);
}

#[sqlx::test]
async fn a_strange_file_shows_nothing_strange(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let asker = Asker::start(&server);
    let choices = format!("/servers/{id}/game-servers/choices");
    let mut odd = game("island");
    odd["map"] = json!(format!("\u{202E}a{}", "b".repeat(500)));
    odd["name"] = json!("\u{202E}");
    odd["join"] = json!("192.0.2.7:1 +exec");
    odd["player_names"] = json!(vec!["Ann\0"; 500]);
    asker.says(json!([odd, game("../../etc")]));
    ann.put(&choices, json!({ "ids": ["island"] })).await.ok(204);
    let shown_now = shown(&ann, &id).await["game_servers"][0].take();
    assert_eq!(shown_now["map"].as_str().unwrap(), format!("a{}", "b".repeat(59)));
    assert_eq!((&shown_now["name"], &shown_now["join"]), (&json!("island"), &Value::Null));
    assert_eq!(shown_now["player_names"], json!(vec!["Ann"; 100]));
    ann.put(&choices, json!({ "ids": ["../../etc"] })).await.ok(400);

    for nonsense in [json!({}), json!([1]), json!("x".repeat(2_000_000))] {
        asker.says(nonsense);
        assert_eq!(shown(&ann, &id).await["on"], false);
    }
}

#[sqlx::test]
async fn someone_with_the_permission_restarts_a_game_server(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let ben = server.join(&ann, &id, "ben").await;
    let cat = server.join(&ann, &id, "cat").await;
    ann.give_role(&id, &ben, json!(["restart_game_servers"])).await;
    ann.give_role(&id, &cat, json!(["manage_server"])).await;
    let asker = Asker::start(&server);
    let mut unasked = game("island");
    (unasked["protocol"], unasked["state"]) = (Value::Null, json!("unknown"));
    asker.says(json!([game("friends-world"), unasked]));
    let choices = format!("/servers/{id}/game-servers/choices");
    ann.put(&choices, json!({ "ids": ["friends-world"] })).await.ok(204);
    let path = |game: &str| format!("/servers/{id}/game-servers/{game}/restart");
    let restart = async |who: &Client, game: &str, status: u16| {
        who.post(&path(game), Value::Null).await.ok(status);
    };
    let island = async || shown(&ann, &id).await["game_servers"][1].take();

    // Not shown here, not in the list at all, and not one that the app may restart.
    let restarter = Restarter::start(&server);
    restarter.says("running", Value::Null, Value::Null);
    restart(&ben, "island", 404).await;
    restart(&ben, "..%2Fisland", 404).await;
    restart(&ben, "friends-world", 409).await;
    ann.put(&choices, json!({ "ids": ["friends-world", "island"] })).await.ok(204);
    let choice = ann.get(&choices).await.ok(200)["game_servers"][1].take();
    assert_eq!((&choice["is_asked"], &choice["can_restart"]), (&json!(false), &json!(true)));

    for (container, state) in
        [("stopped", "down"), ("missing", "down"), ("restarting", "unknown"), ("running", "up")]
    {
        restarter.says(container, Value::Null, Value::Null);
        let island = island().await;
        assert_eq!((&island["container"], &island["state"]), (&json!(container), &json!(state)));
        if container != "running" {
            restart(&ben, "island", 409).await;
        }
    }
    restart(&cat, "island", 403).await;
    let time = SystemTime::now() - Duration::from_secs(100);
    File::options().write(true).open(restarter.file()).unwrap().set_modified(time).unwrap();
    assert_eq!(island().await["container"], "unknown");
    restart(&ben, "island", 409).await;
    assert!(restarter.requests().is_empty());

    // Two at once end in one.
    restarter.says("running", json!(now() - 700), json!("failed"));
    let last = island().await;
    assert_eq!(last["last_restart"]["ended"], "failed");
    assert_eq!(
        (&last["last_restart"]["by"], &last["restart_again_at"]),
        (&Value::Null, &Value::Null)
    );
    let ask = path("island");
    let (one, two) = tokio::join!(ben.post(&ask, Value::Null), ann.post(&ask, Value::Null));
    let mut both = [one.status, two.status];
    both.sort();
    assert_eq!(both, [204, 409]);
    assert_eq!(island().await["container"], "restarting");
    assert_eq!(restarter.requests(), ["island"]);
    restart(&ben, "island", 409).await;
    let log = ann.get(&format!("/servers/{id}/log?action=game_server_restarted")).await.ok(200);
    assert_eq!(log["entries"].as_array().unwrap().len(), 1);
    assert_eq!(log["entries"][0]["details"], json!({ "game_server": "island" }));
    let who = if one.status == 204 { &ben } else { &ann };
    assert_eq!(log["entries"][0]["actor_id"], json!(who.id));

    // Nothing came of it, as when the program was off. Then it can be asked for again sooner.
    assert!(restarter.requests().is_empty());
    restart(&ben, "island", 409).await;
    sqlx::query("UPDATE game_server_restarts SET asked_at = now() - interval '61 seconds'")
        .execute(&db)
        .await
        .unwrap();
    restart(if one.status == 204 { &ben } else { &ann }, "island", 204).await;
    assert_eq!(restarter.requests(), ["island"]);

    // Members see who it was, but not in another server.
    restarter.says("running", json!(now()), json!("worked"));
    let last = shown(&cat, &id).await["game_servers"][1].take();
    assert_eq!(last["last_restart"]["ended"], "worked");
    assert_eq!(last["last_restart"]["by"]["id"], json!(who.id));
    assert!(last["restart_again_at"].is_string());
    let (other, _) = ann.create_server().await;
    let there = format!("/servers/{other}/game-servers");
    ann.put(&format!("{there}/choices"), json!({ "ids": ["island"] })).await.ok(204);
    let last = shown(&ann, &other).await["game_servers"][0]["last_restart"].take();
    assert_eq!((&last["ended"], &last["by"]), (&json!("worked"), &Value::Null));
    // The program says when it can be again, also if the database does not know.
    sqlx::query("DELETE FROM game_server_restarts").execute(&db).await.unwrap();
    ann.post(&format!("{there}/island/restart"), Value::Null).await.ok(409);
    assert!(restarter.requests().is_empty());

    for nonsense in ["{}", "[1]", r#"[{"id": "../a", "container": "running"}]"#] {
        fs::write(restarter.file(), nonsense).unwrap();
        assert_eq!(island().await["container"], Value::Null);
    }
}
