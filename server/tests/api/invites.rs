//! Invites that give a role, the permission to share files, and ready-made roles.

use crate::common::{Client, PASSWORD, TestServer, text};
use serde_json::{Value, json};
use sqlx::{PgPool, raw_sql};

async fn role(client: &Client, server: &str, permissions: Value) -> String {
    let body = json!({ "name": "Role", "permissions": permissions });
    text(&client.post(&format!("/servers/{server}/roles"), body).await.ok(201)["id"])
}

/// An invite that gives a role, usable ten times.
async fn invite(client: &Client, server: &str, role: &str) -> Value {
    let body = json!({ "role_id": role, "max_uses": 10 });
    client.post(&format!("/servers/{server}/invites"), body).await.ok(201)
}

async fn register(server: &TestServer, invite: &Value, username: &str) -> Client {
    let body = json!({ "invite": invite["code"], "username": username, "password": PASSWORD });
    server.signed_in(server.anyone().post("/register", body).await.ok(201))
}

async fn accept(client: &Client, invite: &Value) {
    client.post("/invites/accept", json!({ "code": invite["code"] })).await.ok(200);
}

async fn may(client: &Client, server: &str, permission: &str) -> bool {
    let details = client.get(&format!("/servers/{server}")).await.ok(200);
    details["permissions"].as_array().unwrap().contains(&json!(permission))
}

async fn newest(client: &Client, server: &str) -> Value {
    client.get(&format!("/servers/{server}/log")).await.ok(200)["entries"][0].clone()
}

#[sqlx::test]
async fn an_invite_gives_its_role_only_to_new_members(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let kicker = role(&ann, &id, json!(["kick_members"])).await;
    let made = invite(&ann, &id, &kicker).await;
    assert_eq!(made["role_id"], kicker);

    let cat = register(&server, &made, "cat").await;
    assert!(may(&cat, &id, "kick_members").await);
    let entry = newest(&ann, &id).await;
    assert_eq!(entry["action"], "role_given");
    assert_eq!((&entry["actor_id"], &entry["user_id"]), (&json!(ann.id), &json!(cat.id)));
    assert_eq!(entry["details"]["invite_id"], made["id"]);

    accept(&bob, &made).await;
    assert!(!may(&bob, &id, "kick_members").await);

    // An account from another server gets it as well.
    let dan = server.admin("dan").await;
    accept(&dan, &made).await;
    assert!(may(&dan, &id, "kick_members").await);

    // Without its role, the invite still lets people in.
    ann.delete(&format!("/servers/{id}/roles/{kicker}")).await.ok(204);
    let eve = register(&server, &made, "eve").await;
    assert!(!may(&eve, &id, "kick_members").await);
}

#[sqlx::test]
async fn nobody_gives_more_than_they_could_themselves(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let low = role(&ann, &id, json!([])).await;
    let boss = ann.give_role(&id, &bob, json!(["manage_roles", "create_invites"])).await;
    let base = ann.get(&format!("/servers/{id}")).await.ok(200)["roles"].clone();
    let base = text(&base.as_array().unwrap().iter().find(|r| r["position"] == 0).unwrap()["id"]);
    let equal = json!({ "position": 1 });
    ann.patch(&format!("/servers/{id}/roles/{low}"), equal).await.ok(200);

    // Making one takes the right to give the role.
    let path = format!("/servers/{id}/invites");
    let refuse = async |who: &Client, role: &str, status: u16| {
        who.post(&path, json!({ "role_id": role })).await.ok(status);
    };
    let strong = role(&ann, &id, json!(["ban_members"])).await;
    refuse(&bob, &strong, 403).await;
    refuse(&bob, &boss, 403).await;
    refuse(&ann, &base, 400).await;
    refuse(&ann, &uuid::Uuid::now_v7().to_string(), 404).await;
    let cat = server.join(&ann, &id, "cat").await;
    ann.give_role(&id, &cat, json!(["create_invites"])).await;
    refuse(&cat, &low, 403).await;

    // So does using one. The role is checked as it is by then.
    let made = invite(&bob, &id, &low).await;
    let settings = format!("/servers/{id}/roles/{low}");
    let withheld = async |name: &str| {
        let who = register(&server, &made, name).await;
        let entry = newest(&ann, &id).await;
        assert_eq!((&entry["action"], &entry["actor_id"]), (&json!("role_withheld"), &Value::Null));
        assert_eq!((&entry["role_id"], &entry["user_id"]), (&json!(low), &json!(who.id)));
        assert_eq!(entry["details"]["invite_id"], made["id"]);
        let roles: i64 = sqlx::query_scalar(
            "SELECT count(*) FROM member_roles mr JOIN users u ON u.id = mr.user_id
             WHERE u.username = $1",
        )
        .bind(name)
        .fetch_one(&server.db)
        .await
        .unwrap();
        assert_eq!(roles, 0);
    };
    ann.patch(&settings, json!({ "permissions": ["ban_members"] })).await.ok(200);
    withheld("stronger").await;
    ann.patch(&settings, json!({ "permissions": [] })).await.ok(200);

    // Also when the role has come to open a private channel.
    let place = format!("/channels/{channel}/overrides");
    ann.put(&format!("{place}/{base}"), json!({ "deny": ["view_channel"] })).await.ok(204);
    ann.put(&format!("{place}/{low}"), json!({ "allow": ["view_channel"] })).await.ok(204);
    withheld("private").await;
    ann.put(&format!("{place}/{low}"), json!({})).await.ok(204);

    let timeout = format!("/servers/{id}/timeouts/{}", bob.id);
    ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    withheld("timedout").await;
    ann.delete(&timeout).await.ok(204);
    let member = format!("/servers/{id}/members/{}", bob.id);
    let boss = format!("{member}/roles/{boss}");
    ann.delete(&boss).await.ok(204);
    withheld("demoted").await;
    ann.put(&boss, Value::Null).await.ok(204);
    register(&server, &made, "fine").await;
    assert_eq!(newest(&ann, &id).await["action"], "role_given");

    // An invite goes when its maker does, so it cannot bring them back with a role.
    bob.delete(&member).await.ok(204);
    bob.post("/invites/accept", json!({ "code": made["code"] })).await.ok(403);
}

#[sqlx::test]
async fn a_code_is_shown_only_to_those_who_could_give_its_role(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    ann.give_role(&id, &bob, json!(["manage_server", "create_invites"])).await;
    let strong = role(&ann, &id, json!(["ban_members"])).await;
    let made = invite(&ann, &id, &strong).await;
    let path = format!("/servers/{id}/invites");
    ann.post(&path, json!({})).await.ok(201);

    let find = |list: Value| {
        let list = list.as_array().unwrap().clone();
        list.into_iter().find(|i| i["id"] == made["id"]).unwrap()
    };
    let seen = bob.get(&path).await.ok(200);
    assert!(!seen.to_string().contains(&text(&made["code"])));
    // Bob may still see that it is there, and the codes of ordinary invites.
    assert!(seen.as_array().unwrap().iter().any(|i| i["code"].is_string()));
    assert_eq!(find(seen)["role_id"], strong);
    assert_eq!(find(ann.get(&path).await.ok(200))["code"], made["code"]);
    bob.delete(&format!("{path}/{}", text(&made["id"]))).await.ok(204);
}

#[sqlx::test]
async fn sharing_files_is_a_permission_of_its_own(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let waiting = bob.announce(&channel, "a.txt", 2).await;
    assert_eq!(bob.upload(&waiting, b"hi".to_vec()).await, 204);

    let path = format!("/channels/{channel}/overrides/members/{}", bob.id);
    ann.put(&path, json!({ "deny": ["attach_files"] })).await.ok(204);
    let files = format!("/channels/{channel}/files");
    let file = json!({ "name": "b.txt", "size": 2 });
    bob.post(&files, file.clone()).await.ok(403);
    let message = json!({ "body": "x", "file_ids": [waiting] });
    bob.post_message(&channel, message.clone()).await.ok(403);
    bob.say(&channel, "words are fine").await;

    // Files go in messages, so this alone is not enough.
    ann.put(&path, json!({ "deny": ["send_messages"] })).await.ok(204);
    bob.post(&files, file).await.ok(403);
    ann.put(&path, json!({})).await.ok(204);
    bob.post_message(&channel, message).await.ok(201);
}

#[sqlx::test]
async fn a_ready_made_role_is_added_like_any_other(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let offered = ann.get("/ready-made-roles").await.ok(200)[0].clone();
    assert_eq!(offered["name"], "Moderator");
    let roles = format!("/servers/{id}/roles");
    bob.post(&roles, offered.clone()).await.ok(403);
    let mut new = offered.clone();
    new["knows_parts"] = json!(true);
    let made = ann.post(&roles, new).await.ok(201);
    assert_eq!(made["permissions"], offered["permissions"]);
    let give = format!("/servers/{id}/members/{}/roles/{}", bob.id, text(&made["id"]));
    ann.put(&give, Value::Null).await.ok(204);
    for permission in
        ["kick_members", "time_out_members", "view_log", "create_invites", "manage_emoji"]
    {
        assert!(may(&bob, &id, permission).await, "{permission}");
    }
    assert!(!may(&bob, &id, "manage_roles").await && !may(&bob, &id, "ban_members").await);
}

/// Everyone who could share files before the update still can, and nobody else.
#[sqlx::test(migrations = false)]
async fn the_update_lets_the_same_people_share_files(db: PgPool) {
    crate::common::empty(&db).await;
    let run = async |from: i64, to: i64| {
        for m in null9_server::MIGRATOR.iter().filter(|m| (from..=to).contains(&m.version)) {
            raw_sql(m.sql.clone()).execute(&db).await.unwrap();
        }
    };
    run(1, 9).await;
    raw_sql(
        "INSERT INTO users (id, username, display_name, password_hash)
             VALUES ('00000000-0000-0000-0000-000000000001', 'ann', 'ann', '');
         INSERT INTO servers (id, name, owner_id)
             SELECT '00000000-0000-0000-0000-000000000002', 's', id FROM users;
         INSERT INTO channels (id, server_id, name, topic, position, kind)
             SELECT '00000000-0000-0000-0000-000000000003', id, 'c', '', 0, 'text' FROM servers;
         INSERT INTO roles (id, server_id, name, position, permissions)
             SELECT gen_random_uuid(), s.id, r.name, r.position, r.permissions
             FROM servers s, (VALUES ('may', 0, 384), ('may not', 1, 128)) r (name, position, permissions);
         INSERT INTO overrides (server_id, channel_id, role_id, allow, deny)
             SELECT r.server_id, c.id, r.id, 256 * r.position, 256 * (1 - r.position)
             FROM roles r, channels c;",
    )
    .execute(&db)
    .await
    .unwrap();
    run(10, 10).await;
    let after: Vec<(i64, i64, i64)> = sqlx::query_as(
        "SELECT r.permissions, o.allow, o.deny
         FROM roles r JOIN overrides o ON o.role_id = r.id ORDER BY r.position",
    )
    .fetch_all(&db)
    .await
    .unwrap();
    assert_eq!(after, [(384 + 8192, 0, 256 + 8192), (128, 256 + 8192, 0)]);
}
