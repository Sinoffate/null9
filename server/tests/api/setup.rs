//! Making the first account on a new installation.

use crate::common::{PASSWORD, SETUP_CODE, TestServer};
use serde_json::{Value, json};
use sqlx::PgPool;

fn form(code: &str, username: &str) -> Value {
    json!({ "code": code, "username": username, "password": PASSWORD, "display_name": "Ann B" })
}

async fn needs_setup(server: &TestServer) -> bool {
    server.anyone().get("/about").await.ok(200)["needs_setup"].as_bool().unwrap()
}

#[sqlx::test]
async fn the_code_makes_the_first_account_and_nothing_after_it(db: PgPool) {
    let server = TestServer::start(db).await;
    assert!(needs_setup(&server).await);
    for wrong in ["", "test-setup-code-1235"] {
        let refused = server.anyone().post("/setup", form(wrong, "ann")).await.ok(403);
        assert_eq!(refused["error"]["code"], "forbidden");
    }
    let mut short = form(SETUP_CODE, "ann");
    short["password"] = json!("short");
    server.anyone().post("/setup", short).await.ok(400);
    assert!(needs_setup(&server).await);

    let reply = server.anyone().post("/setup", form(SETUP_CODE, "Ann")).await.ok(201);
    assert_eq!(reply["account"]["username"], "ann");
    assert_eq!(reply["account"]["display_name"], "Ann B");
    assert_eq!(reply["account"]["is_admin"], true);
    server.signed_in(reply).create_server().await;

    assert!(!needs_setup(&server).await);
    server.anyone().post("/setup", form(SETUP_CODE, "bob")).await.ok(409);
    server.sign_in("ann").await;
}

#[sqlx::test]
async fn an_account_from_the_command_line_ends_the_setup(db: PgPool) {
    let server = TestServer::start(db).await;
    server.admin("ann").await;
    assert!(!needs_setup(&server).await);
    server.anyone().post("/setup", form(SETUP_CODE, "bob")).await.ok(409);
}

#[sqlx::test]
async fn only_one_of_two_people_becomes_the_first(db: PgPool) {
    let server = TestServer::start(db).await;
    let (ann, bob) = (server.anyone(), server.anyone());
    let (a, b) = tokio::join!(
        ann.post("/setup", form(SETUP_CODE, "ann")),
        bob.post("/setup", form(SETUP_CODE, "bob")),
    );
    let mut statuses = [a.status, b.status];
    statuses.sort();
    assert_eq!(statuses, [201, 409]);
    let accounts: i64 =
        sqlx::query_scalar("SELECT count(*) FROM users").fetch_one(&server.db).await.unwrap();
    assert_eq!(accounts, 1);
}

#[sqlx::test]
async fn guessing_the_code_is_cut_off(db: PgPool) {
    let server = TestServer::start(db).await;
    for _ in 0..20 {
        server.anyone().post("/setup", form("not the setup code", "ann")).await.ok(403);
    }
    server.anyone().post("/setup", form(SETUP_CODE, "ann")).await.ok(429);
}
