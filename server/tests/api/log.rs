//! The log of moderation and permission changes.

use crate::common::{Client, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;

async fn entries(client: &Client, server: &str, query: &str) -> Vec<Value> {
    let page = client.get(&format!("/servers/{server}/log{query}")).await.ok(200);
    page["entries"].as_array().unwrap().clone()
}

fn actions(entries: &[Value]) -> Vec<String> {
    entries.iter().rev().map(|e| text(&e["action"])).collect()
}

async fn everyone(client: &Client, server: &str) -> String {
    let roles = client.get(&format!("/servers/{server}")).await.ok(200)["roles"].clone();
    text(&roles.as_array().unwrap().iter().find(|r| r["position"] == 0).unwrap()["id"])
}

#[sqlx::test]
async fn it_says_who_did_what_and_never_holds_messages_or_codes(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let base = everyone(&ann, &id).await;
    let started = entries(&ann, &id, "").await.len();
    let invite = ann.post(&format!("/servers/{id}/invites"), json!({})).await.ok(201);
    ann.delete(&format!("/servers/{id}/invites/{}", text(&invite["id"]))).await.ok(204);
    ann.patch(&format!("/servers/{id}"), json!({ "name": "New" })).await.ok(204);
    let role = ann.give_role(&id, &bob, json!(["kick_members"])).await;
    let one = format!("/servers/{id}/roles/{role}");
    ann.patch(&one, json!({ "permissions": [], "name": "Role" })).await.ok(200);
    ann.delete(&format!("/servers/{id}/members/{}/roles/{role}", bob.id)).await.ok(204);
    ann.delete(&one).await.ok(204);
    let group = ann.post(&format!("/servers/{id}/groups"), json!({ "name": "g" })).await.ok(201);
    let group = format!("/servers/{id}/groups/{}", text(&group["id"]));
    ann.patch(&group, json!({ "name": "h" })).await.ok(200);
    ann.put(&format!("{group}/overrides/{base}"), json!({ "deny": ["speak"] })).await.ok(204);
    ann.delete(&group).await.ok(204);
    let made = json!({ "name": "x", "kind": "text" });
    let made = text(&ann.post(&format!("/servers/{id}/channels"), made).await.ok(201)["id"]);
    ann.patch(&format!("/channels/{made}"), json!({ "topic": "t" })).await.ok(204);
    ann.delete(&format!("/channels/{made}")).await.ok(204);
    let secret = text(&bob.say(&channel, "the secret words").await["id"]);
    ann.delete(&format!("/messages/{secret}")).await.ok(204);
    ann.put(&format!("/servers/{id}/timeouts/{}", bob.id), json!({ "minutes": 5 })).await.ok(200);
    ann.delete(&format!("/servers/{id}/timeouts/{}", bob.id)).await.ok(204);
    ann.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    let ban = format!("/servers/{id}/bans/{}", bob.id);
    ann.put(&ban, json!({ "reason": "spam" })).await.ok(204);
    ann.delete(&ban).await.ok(204);
    // None of these is moderation, a change, or allowed.
    let all = entries(&ann, &id, "").await.len();
    ann.patch(&format!("/servers/{id}"), json!({ "name": "New" })).await.ok(204);
    ann.put(&format!("/channels/{channel}/overrides/{base}"), json!({})).await.ok(204);
    let trial = format!("/channels/{channel}/overrides/{base}?dry_run=true");
    ann.put(&trial, json!({ "deny": ["speak"] })).await.ok(200);
    cat.delete(&format!("/channels/{channel}")).await.ok(403);
    cat.delete(&format!("/servers/{id}/members/{}", cat.id)).await.ok(204);
    assert_eq!(entries(&ann, &id, "").await.len(), all);

    let found = entries(&ann, &id, "").await;
    assert_eq!(
        actions(&found)[started..],
        [
            "invite_created",
            "invite_deleted",
            "server_updated",
            "role_created",
            "role_given",
            "role_updated",
            "role_taken",
            "role_deleted",
            "group_created",
            "group_updated",
            "override_changed",
            "group_deleted",
            "channel_created",
            "channel_updated",
            "channel_deleted",
            "message_deleted",
            "timeout_given",
            "timeout_ended",
            "member_kicked",
            "member_banned",
            "member_unbanned",
        ]
    );
    assert!(found.iter().all(|e| e["actor_id"] == json!(ann.id)));
    let whole = json!(found).to_string();
    assert!(!whole.contains("secret words") && !whole.contains(&text(&invite["code"])));
    let updated = entries(&ann, &id, "?action=role_updated").await;
    let expected = json!({ "permissions": { "from": ["kick_members"], "to": [] } });
    assert_eq!((updated.len(), &updated[0]["details"]), (1, &expected));
    let about_bob = entries(&ann, &id, &format!("?user_id={}", bob.id)).await;
    assert!(actions(&about_bob).contains(&"message_deleted".into()));
    assert_eq!(entries(&ann, &id, &format!("?actor_id={}", bob.id)).await.len(), 0);

    let old = "UPDATE log SET created_at = now() - interval '91 days'";
    sqlx::query(old).execute(&server.db).await.unwrap();
    assert_eq!(entries(&ann, &id, "").await.len(), 0);
    null9_server::events::clean_up_once(&server.db).await.unwrap();
    let left: i64 =
        sqlx::query_scalar("SELECT count(*) FROM log").fetch_one(&server.db).await.unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn entries_about_hidden_channels_are_left_out_even_after_deletion(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let base = everyone(&ann, &id).await;
    ann.give_role(&id, &bob, json!(["view_log"])).await;
    ann.give_role(&id, &cat, json!(["administrator"])).await;
    cat.get(&format!("/servers/{id}/log")).await.ok(200);
    let hide = json!([{ "role_id": base, "deny": ["view_channel"] }]);
    let hidden = json!({ "name": "hidden", "kind": "text", "overrides": hide });
    let hidden = ann.post(&format!("/servers/{id}/channels"), hidden).await.ok(201);
    let hidden = text(&hidden["id"]);
    let group = ann.post(&format!("/servers/{id}/groups"), json!({ "name": "vault" })).await;
    let group = text(&group.ok(201)["id"]);
    let path = format!("/servers/{id}/groups/{group}");
    let deny = json!({ "deny": ["view_channel"] });
    ann.put(&format!("{path}/overrides/{base}"), deny).await.ok(204);
    let note = text(&bob.say(&open, "x").await["id"]);
    ann.delete(&format!("/messages/{note}")).await.ok(204);

    // More than a page that Bob may not see, on top of what he may.
    for i in 0..60 {
        let topic = json!({ "topic": format!("t{i}") });
        ann.patch(&format!("/channels/{hidden}"), topic).await.ok(204);
    }
    let check = async |deleted: bool| {
        let seen = bob.get(&format!("/servers/{id}/log")).await.ok(200);
        assert_eq!(seen["has_more"], false);
        let seen = seen.to_string();
        for private in [&hidden, &group, "hidden", "vault"] {
            assert!(!seen.contains(private), "{private}");
        }
        assert!(seen.contains(&open) && seen.contains("message_deleted"));
        let last = entries(&cat, &id, "").await;
        assert_eq!(last[0]["group_id"].is_string(), deleted);
    };
    check(false).await;
    ann.delete(&format!("/channels/{hidden}")).await.ok(204);
    ann.delete(&path).await.ok(204);
    check(true).await;

    // What everyone could see stays in view after it is gone.
    ann.delete(&format!("/channels/{open}")).await.ok(204);
    assert_eq!(entries(&bob, &id, "").await[0]["action"], "channel_deleted");

    // Pages follow on from each other.
    let first = ann.get(&format!("/servers/{id}/log")).await.ok(200);
    assert_eq!(
        (first["entries"].as_array().unwrap().len(), &first["has_more"]),
        (50, &json!(true))
    );
    let last = text(&first["entries"][49]["id"]);
    let next = entries(&ann, &id, &format!("?before={last}")).await;
    assert!(!next.is_empty() && next.iter().all(|e| text(&e["id"]) < last));

    let dan = server.join(&ann, &id, "dan").await;
    dan.get(&format!("/servers/{id}/log")).await.ok(403);
    ann.put(&format!("/servers/{id}/timeouts/{}", bob.id), json!({ "minutes": 5 })).await.ok(200);
    bob.get(&format!("/servers/{id}/log")).await.ok(403);

    ann.put(&format!("/servers/{id}/owner"), json!({ "user_id": dan.id })).await.ok(204);
    let handed = entries(&dan, &id, "").await[0].clone();
    assert_eq!(handed["action"], "owner_changed");
    assert_eq!((&handed["actor_id"], &handed["user_id"]), (&json!(ann.id), &json!(dan.id)));
}

#[sqlx::test]
async fn saving_the_same_screen_limits_again_adds_nothing(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let limits = json!({ "max_height": 1080, "max_fps": 30, "max_kbps": null });
    for _ in 0..2 {
        ann.patch(&format!("/servers/{id}"), json!({ "screen_limits": limits })).await.ok(204);
    }
    let found = entries(&ann, &id, "?action=server_updated").await;
    assert_eq!(found.len(), 1);
    let none = json!({ "max_height": null, "max_fps": null, "max_kbps": null });
    assert_eq!(found[0]["details"], json!({ "screen_limits": { "from": none, "to": limits } }));
}
