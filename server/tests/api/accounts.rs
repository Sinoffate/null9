use crate::common::{PASSWORD, TestServer, text};
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

#[sqlx::test]
async fn registering_needs_an_invite_that_still_works(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let code = ann.invite(&id).await;
    let form = |invite: &str, username: &str| json!({ "invite": invite, "username": username, "password": PASSWORD });

    server.anyone().post("/register", form("wrong", "bob")).await.ok(403);
    // A failed registration must not use up the invite.
    server.anyone().post("/register", form(&code, "ANN")).await.ok(409);
    let reply = server.anyone().post("/register", form(&code, "Bob")).await.ok(201);
    assert_eq!(reply["account"]["username"], "bob");
    assert_eq!(reply["account"]["is_admin"], false);
    server.anyone().post("/register", form(&code, "cat")).await.ok(403);

    let bob = server.signed_in(reply);
    assert_eq!(bob.get("/servers").await.ok(200)[0]["id"], id);
    bob.post("/servers", json!({ "name": "Mine" })).await.ok(403);
}

#[sqlx::test]
async fn an_expired_invite_is_refused(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let invite = ann.invite(&id).await;
    sqlx::query("UPDATE invites SET expires_at = now()").execute(&server.db).await.unwrap();
    let form = json!({ "invite": invite, "username": "bob", "password": PASSWORD });
    server.anyone().post("/register", form).await.ok(403);
}

#[sqlx::test]
async fn many_people_cannot_share_a_single_use_invite(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let (other, _) = ann.create_server().await;
    let bob = server.join(&ann, &other, "bob").await;
    let cat = server.join(&ann, &other, "cat").await;
    let code = json!({ "code": ann.invite(&id).await });
    let (b, c) = tokio::join!(
        bob.post("/invites/accept", code.clone()),
        cat.post("/invites/accept", code.clone())
    );
    let mut statuses = [b.status, c.status];
    statuses.sort();
    assert_eq!(statuses, [200, 403]);
}

#[sqlx::test]
async fn sign_in_gives_the_same_answer_for_a_wrong_name_or_password(db: PgPool) {
    let server = TestServer::start(db).await;
    server.admin("ann").await;
    let attempt = |username: &str| json!({ "username": username, "password": "not the password" });
    let wrong_password = server.anyone().post("/sign-in", attempt("ann")).await;
    let wrong_name = server.anyone().post("/sign-in", attempt("nobody")).await;
    assert_eq!(wrong_password.ok(401), wrong_name.ok(401));
}

#[sqlx::test]
async fn guessing_passwords_is_cut_off_for_that_address_only(db: PgPool) {
    let server = TestServer::start(db).await;
    server.admin("ann").await;
    let wrong = json!({ "username": "ann", "password": "not the password" });
    let right = json!({ "username": "ann", "password": PASSWORD });
    let anyone = server.anyone();
    for _ in 0..10 {
        anyone.post("/sign-in", wrong.clone()).await.ok(401);
    }
    anyone.post("/sign-in", right.clone()).await.ok(429);
    let elsewhere = anyone.send_from("198.51.100.7", Method::POST, "/sign-in", Some(right)).await;
    elsewhere.ok(200);
}

#[sqlx::test]
async fn new_names_are_slowed_down(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    for n in 0..10 {
        ann.patch("/me", json!({ "display_name": format!("Ann {n}") })).await.ok(200);
    }
    ann.patch("/me", json!({ "display_name": "Ann" })).await.ok(429);
    // Everything else still works.
    assert_eq!(ann.get("/me").await.ok(200)["display_name"], "Ann 9");
}

#[sqlx::test]
async fn sessions_end_when_revoked_expired_or_signed_out(db: PgPool) {
    let server = TestServer::start(db).await;
    let laptop = server.admin("ann").await;
    let phone = server.sign_in("ann").await;

    let sessions = laptop.get("/me/sessions").await.ok(200);
    let other = sessions.as_array().unwrap().iter().find(|s| s["current"] == false).unwrap();
    laptop.delete(&format!("/me/sessions/{}", text(&other["id"]))).await.ok(204);
    phone.get("/me").await.ok(401);

    let phone = server.sign_in("ann").await;
    phone.post("/sign-out", Value::Null).await.ok(204);
    phone.get("/me").await.ok(401);

    sqlx::query("UPDATE sessions SET expires_at = now()").execute(&server.db).await.unwrap();
    laptop.get("/me").await.ok(401);
}

#[sqlx::test]
async fn nobody_can_end_someone_elses_session(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let bob = server.admin("bob").await;
    let session = text(&ann.get("/me/sessions").await.ok(200)[0]["id"]);
    bob.delete(&format!("/me/sessions/{session}")).await.ok(404);
    ann.get("/me").await.ok(200);
}

#[sqlx::test]
async fn changing_the_password_signs_out_other_devices(db: PgPool) {
    let server = TestServer::start(db).await;
    let laptop = server.admin("ann").await;
    let phone = server.sign_in("ann").await;
    let change = |current: &str| json!({ "current": current, "new": "another long password" });
    laptop.put("/me/password", change("wrong password")).await.ok(403);
    laptop.put("/me/password", change(PASSWORD)).await.ok(204);
    laptop.get("/me").await.ok(200);
    phone.get("/me").await.ok(401);
    let old = json!({ "username": "ann", "password": PASSWORD });
    server.anyone().post("/sign-in", old).await.ok(401);
}

#[sqlx::test]
async fn the_database_holds_no_password_or_token(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let stored: String = sqlx::query_scalar(
        "SELECT (SELECT string_agg(u::text, '') FROM users u)
             || (SELECT string_agg(s::text, '') FROM sessions s)",
    )
    .fetch_one(&server.db)
    .await
    .unwrap();
    assert!(!stored.contains(PASSWORD));
    assert!(!stored.contains(ann.token.as_ref().unwrap()));
}

#[sqlx::test]
async fn every_route_but_the_open_ones_needs_a_session(db: PgPool) {
    let server = TestServer::start(db).await;
    let id = uuid::Uuid::nil();
    let mut stranger = server.anyone();
    for token in [None, Some("made-up".to_owned())] {
        stranger.token = token;
        for (method, path) in [
            (Method::GET, "/me".to_owned()),
            (Method::PUT, "/me/picture".to_owned()),
            (Method::GET, format!("/users/{id}")),
            (Method::GET, format!("/pictures/{id}")),
            (Method::GET, "/servers".to_owned()),
            (Method::GET, "/ready-made-roles".to_owned()),
            (Method::GET, format!("/servers/{id}")),
            (Method::GET, format!("/servers/{id}/members")),
            (Method::GET, format!("/channels/{id}/messages")),
            (Method::GET, format!("/messages/{id}/replies")),
            (Method::POST, format!("/channels/{id}/call")),
            (Method::GET, "/live".to_owned()),
        ] {
            stranger.send(method, &path, None).await.ok(401);
        }
    }
}

#[sqlx::test]
async fn strangers_can_read_who_runs_it_and_nothing_else(db: PgPool) {
    let server = TestServer::start(db).await;
    // The same with and without an account.
    let ann = server.admin("ann").await;
    for person in [&server.anyone(), &ann] {
        let about = json!({
            "host_name": "Ann", "host_contact": "ann@example.org",
            "youngest_age": 16, "privacy_url": null, "needs_setup": false,
            "spares": 0, "login_service": null,
        });
        assert_eq!(person.get("/about").await.ok(200), about);
    }
    // 60 at once, and one more each second that this takes.
    let mut asked = 0;
    while server.anyone().get("/about").await.status != 429 {
        asked += 1;
        assert!(asked < 300, "no limit");
    }
    let elsewhere = server.anyone().send_from("198.51.100.7", Method::GET, "/about", None).await;
    elsewhere.ok(200);
}

#[sqlx::test]
async fn malformed_requests_get_the_documented_error(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let error = ann.post("/servers", json!({ "wrong": 1 })).await.ok(400);
    assert_eq!(error["error"]["code"], "invalid");
    ann.post("/invites/accept", json!({ "code": "a\0b" })).await.ok(400);
    ann.get("/servers/not-an-id").await.ok(404);
    ann.get("/nowhere").await.ok(404);
}
