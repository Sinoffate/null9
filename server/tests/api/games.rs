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

async fn shown(client: &Client, id: &str) -> Value {
    client.get(&format!("/servers/{id}/game-servers")).await.ok(200)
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
    assert_eq!(shown(&ben, &id).await["game_servers"], json!([game("island")]));
    assert_eq!(shown(&ann, &other).await["game_servers"], json!([]));
    assert_eq!(
        ann.get(&choices).await.ok(200)["game_servers"],
        json!([
            { "id": "friends-world", "name": "The friends-world", "chosen": false },
            { "id": "island", "name": "The island", "chosen": true },
        ])
    );
    choose(json!(["island", "../island"])).await.ok(400);

    // One that the host took off the list is gone, and the rest stays.
    choose(json!(["island", "friends-world"])).await.ok(204);
    asker.says(json!([game("island")]));
    assert_eq!(shown(&ben, &id).await["game_servers"], json!([game("island")]));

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
    let owner = json!({ "user_id": ben.id });
    ann.put(&format!("/servers/{id}/owner"), owner).await.ok(204);
    ben.get(&choices).await.ok(403);
    ben.put(&choices, body()).await.ok(403);
    // Nor is running the installation and being a member.
    ann.get(&choices).await.ok(403);
    ann.put(&choices, body()).await.ok(403);

    // More of them at once than the database has connections.
    let owner = json!({ "user_id": ann.id });
    ben.put(&format!("/servers/{id}/owner"), owner).await.ok(204);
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
