//! Giving a server to someone else and deleting it. Both ask who is there.

use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;
use tokio::time::timeout;
use uuid::Uuid;

use crate::{
    common::{Client, PASSWORD, Reply, TestServer, text},
    two_factor::turn_on,
};

/// Like the app, with whatever `proof` has on top.
async fn give(from: &Client, server: &str, to: &Client, proof: Value) -> Reply {
    let mut body = json!({ "user_id": to.id });
    body.as_object_mut().unwrap().extend(proof.as_object().unwrap().clone());
    from.put(&format!("/servers/{server}/owner"), body).await
}

async fn owner(person: &Client, server: &str) -> Value {
    person.get(&format!("/servers/{server}")).await.ok(200)["owner_id"].clone()
}

fn is_refused(reply: Reply, code: &str) {
    assert_eq!(reply.ok(403)["error"]["code"], code);
}

#[sqlx::test]
async fn it_takes_the_password(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;

    // What an app from before this sends.
    let old = give(&ann, &id, &bob, json!({})).await.ok(400);
    assert!(text(&old["error"]["message"]).contains("Update Null9"), "{old}");
    let wrong = json!({ "password": "not the password" });
    is_refused(give(&ann, &id, &bob, wrong).await, "forbidden");
    // Their own password helps nobody who is not the owner.
    is_refused(bob.give_server(&id, &bob.id).await, "forbidden");
    assert_eq!(owner(&ann, &id).await, json!(ann.id));

    ann.give_server(&id, &bob.id).await.ok(204);
    assert_eq!(owner(&ann, &id).await, json!(bob.id));
    is_refused(ann.give_server(&id, &ann.id).await, "forbidden");
}

#[sqlx::test]
async fn it_takes_the_second_step_of_an_account_that_has_one(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let stranger = server.admin("cat").await;
    let (_, codes) = turn_on(&ann).await;
    let with = |code: &str| json!({ "password": PASSWORD, "code": code });

    is_refused(ann.give_server(&id, &bob.id).await, "two_factor_needed");
    is_refused(give(&ann, &id, &bob, with("aaaa-aaaa-aaaa-aaaa")).await, "two_factor_wrong");
    let no_password = json!({ "code": codes[0] });
    give(&ann, &id, &bob, no_password).await.ok(400);
    // Only a member can get it, and a try that changes nothing uses up no code.
    give(&ann, &id, &stranger, with(&codes[0])).await.ok(404);
    assert_eq!(owner(&ann, &id).await, json!(ann.id));

    give(&ann, &id, &bob, with(&codes[0])).await.ok(204);
    assert_eq!(owner(&ann, &id).await, json!(bob.id));
}

#[sqlx::test]
async fn wrong_tries_are_limited(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    for _ in 0..5 {
        let wrong = json!({ "password": "not the password" });
        give(&ann, &id, &bob, wrong).await.ok(403);
    }
    ann.give_server(&id, &bob.id).await.ok(429);
    // The tries are the same ones as for every other change that takes the password.
    ann.post("/me/two-factor", json!({ "password": PASSWORD })).await.ok(429);
    assert_eq!(owner(&ann, &id).await, json!(ann.id));
}

/// Deleting an account locks its servers first, and then the account. The other way round
/// here, each could wait for the other.
#[sqlx::test]
async fn it_locks_the_server_before_the_account(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;

    let mut other = db.begin().await.unwrap();
    sqlx::query("SELECT 1 FROM servers WHERE id = $1 FOR UPDATE")
        .bind(id.parse::<Uuid>().unwrap())
        .execute(&mut *other)
        .await
        .unwrap();
    let giving = ann.give_server(&id, &bob.id);
    tokio::pin!(giving);
    // Long enough to check the password and get to the lock.
    assert!(timeout(Duration::from_secs(3), &mut giving).await.is_err());
    sqlx::query("SELECT 1 FROM users WHERE id = $1 FOR UPDATE NOWAIT")
        .bind(ann.id.parse::<Uuid>().unwrap())
        .execute(&mut *other)
        .await
        .expect("the account is free while the server is not");
    other.rollback().await.unwrap();
    giving.await.ok(204);
}

#[sqlx::test]
async fn deleting_takes_the_password(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (path, delete) = (format!("/servers/{id}"), format!("/servers/{id}/delete"));

    // What an app from before this sends.
    let old = ann.delete(&path).await.ok(400);
    assert!(text(&old["error"]["message"]).contains("Update Null9"), "{old}");
    is_refused(bob.delete(&path).await, "forbidden");
    is_refused(ann.post(&delete, json!({ "password": "not the password" })).await, "forbidden");
    // Their own password helps nobody who is not the owner.
    is_refused(bob.delete_server(&id).await, "forbidden");
    ann.get(&path).await.ok(200);

    ann.delete_server(&id).await.ok(204);
    ann.get(&path).await.ok(404);
}

#[sqlx::test]
async fn deleting_takes_the_second_step_of_an_account_that_has_one(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let (_, codes) = turn_on(&ann).await;
    let delete = async |code: &str| {
        let body = json!({ "password": PASSWORD, "code": code });
        ann.post(&format!("/servers/{id}/delete"), body).await
    };
    is_refused(ann.delete_server(&id).await, "two_factor_needed");
    is_refused(delete("aaaa-aaaa-aaaa-aaaa").await, "two_factor_wrong");
    ann.get(&format!("/servers/{id}")).await.ok(200);
    delete(&codes[0]).await.ok(204);
    ann.get(&format!("/servers/{id}")).await.ok(404);
}
