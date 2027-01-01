use std::{
    fs::{self, File},
    path::PathBuf,
    time::{Duration, SystemTime},
};

use serde_json::json;
use sqlx::PgPool;

use crate::{
    common::{PASSWORD, TestServer},
    two_factor,
};

#[sqlx::test]
async fn only_people_who_run_the_installation_see_its_version(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let ben = server.join(&ann, &id, "ben").await;

    let shown = ann.get("/version").await.ok(200);
    assert_eq!(shown["version"].as_str().unwrap().split('.').count(), 3);
    assert!(shown["released"].is_boolean());

    let error = ben.get("/version").await.ok(403);
    assert!(!error.to_string().contains(shown["version"].as_str().unwrap()));
    server.anyone().get("/version").await.ok(401);
}

/// Stands in for the helper of `deploy/app-updates.sh`.
pub struct Helper(PathBuf);

impl Helper {
    pub fn start(server: &TestServer) -> Self {
        let folder = server.files.join("update");
        fs::create_dir_all(folder.join("request")).unwrap();
        fs::create_dir_all(folder.join("status")).unwrap();
        let helper = Self(folder);
        helper.says("idle", "");
        helper.is_alive_since(SystemTime::now());
        helper
    }

    fn says(&self, state: &str, detail: &str) {
        let status = json!({
            "channel": "test", "state": state, "detail": detail, "version": "", "at": 1_798_000_000,
        });
        fs::write(self.0.join("status/status.json"), status.to_string()).unwrap();
    }

    fn is_alive_since(&self, time: SystemTime) {
        File::create(self.0.join("status/alive")).unwrap().set_modified(time).unwrap();
    }

    /// Takes the request away, as the helper does.
    pub fn was_asked(&self) -> bool {
        let request = self.0.join("request/now");
        let asked = fs::read(&request).ok();
        if let Some(content) = &asked {
            assert!(content.is_empty(), "the server must not say more than that");
            fs::remove_file(request).unwrap();
        }
        asked.is_some()
    }
}

#[sqlx::test]
async fn an_admin_can_ask_for_an_update_with_their_password(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let ben = server.join(&ann, &id, "ben").await;
    let right = || json!({ "password": PASSWORD });

    // The helper is off.
    assert!(ann.get("/version").await.ok(200)["update"].is_null());
    ann.post("/version/update", right()).await.ok(409);

    let helper = Helper::start(&server);
    let update = ann.get("/version").await.ok(200)["update"].take();
    assert_eq!((&update["channel"], &update["state"]), (&json!("test"), &json!("idle")));

    server.anyone().post("/version/update", right()).await.ok(401);
    ben.post("/version/update", right()).await.ok(403);
    ann.post("/version/update", json!({ "password": "not the password" })).await.ok(403);
    assert!(!helper.was_asked());
    ann.post("/version/update", right()).await.ok(204);
    assert!(helper.was_asked());

    helper.says("working", "downloading");
    assert_eq!(ann.get("/version").await.ok(200)["update"]["detail"], "downloading");
    ann.post("/version/update", right()).await.ok(409);
    let update = ann.get("/version").await.ok(200)["update"].take();
    assert!(update.get("change_seconds").is_none());

    // It tried the version on a copy of the database.
    let tried = json!({
        "channel": "test", "state": "working", "detail": "stopping", "version": "0.5.0",
        "at": 1_798_000_000, "change_seconds": 40,
    });
    fs::write(helper.0.join("status/status.json"), tried.to_string()).unwrap();
    assert_eq!(ann.get("/version").await.ok(200)["update"], tried);

    // It stopped a while ago, or says something that this server doesn't know.
    helper.says("idle", "");
    helper.is_alive_since(SystemTime::now() - Duration::from_secs(120));
    assert!(ann.get("/version").await.ok(200)["update"].is_null());
    ann.post("/version/update", right()).await.ok(409);
    helper.is_alive_since(SystemTime::now());
    helper.says("dancing", "");
    assert!(ann.get("/version").await.ok(200)["update"].is_null());
    assert!(!helper.was_asked());
}

#[sqlx::test]
async fn with_two_factor_sign_in_an_update_takes_a_code_too(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let helper = Helper::start(&server);
    let (_, recovery_codes) = two_factor::turn_on(&ann).await;
    let ask =
        |code: &str| ann.post("/version/update", json!({ "password": PASSWORD, "code": code }));
    assert_eq!(ask("").await.ok(403)["error"]["code"], "two_factor_needed");
    assert_eq!(ask("000000").await.ok(403)["error"]["code"], "two_factor_wrong");
    assert!(!helper.was_asked());
    ask(&recovery_codes[0]).await.ok(204);
    assert!(helper.was_asked());
}
