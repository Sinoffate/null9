//! Timeouts: reading goes on, everything else stops until the time is up.

use crate::common::{Client, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;

#[sqlx::test]
async fn someone_timed_out_can_read_and_nothing_else(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let voice = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    ann.give_role(&id, &bob, json!(["administrator"])).await;
    // An exception for the person does not get around it either.
    let own = format!("/channels/{channel}/overrides/members/{}", bob.id);
    ann.put(&own, json!({ "allow": ["send_messages"] })).await.ok(204);
    let note = text(&bob.say(&channel, "before").await["id"]);
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;

    let path = format!("/servers/{id}/timeouts/{}", bob.id);
    for minutes in [0, -1, 40_321] {
        ann.put(&path, json!({ "minutes": minutes })).await.ok(400);
    }
    let given = ann.put(&path, json!({ "minutes": 40_320, "reason": "spam" })).await.ok(200);
    live.next_of("access_changed").await;

    let details = bob.get(&format!("/servers/{id}")).await.ok(200);
    assert_eq!(details["timed_out_until"], given["until"]);
    assert_eq!(details["permissions"], json!(["view_channel"]));
    for channel in details["channels"].as_array().unwrap() {
        assert_eq!(channel["permissions"], json!(["view_channel"]));
    }
    bob.get(&format!("/channels/{channel}/messages")).await.ok(200);
    bob.put(&format!("/channels/{channel}/read"), json!({ "seq": 1 })).await.ok(204);
    ann.say(&channel, "still arrives").await;
    live.next_of("channel_read").await;
    live.next_of("message_created").await;

    bob.post_message(&channel, json!({ "body": "hi" })).await.ok(403);
    bob.patch(&format!("/messages/{note}"), json!({ "body": "x" })).await.ok(403);
    let reaction = json!({ "emoji": "🎉", "reacted": true });
    bob.put(&format!("/messages/{note}/reactions"), reaction).await.ok(403);
    let file = json!({ "name": "a", "size": 1 });
    bob.post(&format!("/channels/{channel}/files"), file).await.ok(403);
    bob.post(&format!("/channels/{voice}/call"), Value::Null).await.ok(403);
    bob.post(&format!("/servers/{id}/invites"), json!({})).await.ok(403);
    bob.post(&format!("/servers/{id}/roles"), json!({ "name": "x" })).await.ok(403);
    bob.patch(&format!("/servers/{id}"), json!({ "name": "x" })).await.ok(403);
    bob.patch(&format!("/channels/{channel}"), json!({ "name": "x" })).await.ok(403);
    bob.put(&own, json!({})).await.ok(403);
    bob.delete(&format!("/servers/{id}/members/{}", cat.id)).await.ok(403);
    bob.put(&format!("/servers/{id}/bans/{}", cat.id), json!({})).await.ok(403);
    bob.delete(&path).await.ok(403);

    let why = ann.get(&format!("/channels/{channel}/access/{}", bob.id)).await.ok(200);
    for one in why["permissions"].as_array().unwrap() {
        let view = one["permission"] == "view_channel";
        assert_eq!(one["allowed"], view);
        assert_eq!(one["decided_by"], if view { "administrator" } else { "timeout" });
    }

    ann.delete(&path).await.ok(204);
    bob.post_message(&channel, json!({ "body": "hi" })).await.ok(201);
    ann.delete(&path).await.ok(404);
}

#[sqlx::test]
async fn a_timeout_outlasts_leaving_and_ends_by_itself(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let path = format!("/servers/{id}/timeouts/{}", bob.id);
    ann.put(&path, json!({ "minutes": 1 })).await.ok(200);

    bob.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    ann.put(&path, json!({ "minutes": 1 })).await.ok(404);
    bob.post("/invites/accept", json!({ "code": ann.invite(&id).await })).await.ok(200);
    bob.post_message(&channel, json!({ "body": "hi" })).await.ok(403);

    // Rather than wait for a minute.
    sqlx::query("UPDATE timeouts SET until = now()").execute(&server.db).await.unwrap();
    bob.post_message(&channel, json!({ "body": "hi" })).await.ok(201);
    let details = bob.get(&format!("/servers/{id}")).await.ok(200);
    assert_eq!(details["timed_out_until"], Value::Null);
    assert_eq!(ann.get(&format!("/servers/{id}/timeouts")).await.ok(200), json!([]));
    null9_server::events::clean_up_once(&server.db).await.unwrap();
    let left: i64 =
        sqlx::query_scalar("SELECT count(*) FROM timeouts").fetch_one(&server.db).await.unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn timeouts_go_by_rank_when_they_are_given(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let dan = server.join(&ann, &id, "dan").await;
    // Bob ranks above Cat, and Dan has no role.
    let high = ann.give_role(&id, &bob, json!(["time_out_members"])).await;
    ann.give_role(&id, &cat, json!(["time_out_members", "administrator"])).await;
    let path = |who: &Client| format!("/servers/{id}/timeouts/{}", who.id);
    let minutes = json!({ "minutes": 5 });

    for (who, target) in [(&bob, &ann), (&bob, &bob), (&cat, &bob), (&dan, &cat), (&dan, &dan)] {
        who.put(&path(target), minutes.clone()).await.ok(403);
    }
    dan.get(&format!("/servers/{id}/timeouts")).await.ok(403);
    bob.put(&path(&cat), minutes.clone()).await.ok(200);
    // During her own timeout she can neither end it nor give one.
    cat.delete(&path(&cat)).await.ok(403);
    cat.put(&path(&dan), minutes).await.ok(403);

    // It stays when Bob loses the role that let him give it, and he can no longer end it.
    ann.delete(&format!("/servers/{id}/members/{}/roles/{high}", bob.id)).await.ok(204);
    cat.post_message(&channel, json!({ "body": "hi" })).await.ok(403);
    bob.delete(&path(&cat)).await.ok(403);
    let listed = ann.get(&format!("/servers/{id}/timeouts")).await.ok(200);
    assert_eq!((&listed[0]["user_id"], &listed[0]["given_by"]), (&json!(cat.id), &json!(bob.id)));

    // The owner is never held by one, also if they had it before.
    ann.put(&format!("/servers/{id}/owner"), json!({ "user_id": cat.id })).await.ok(204);
    cat.post_message(&channel, json!({ "body": "hi" })).await.ok(201);
}

#[sqlx::test]
async fn a_ban_shows_who_gave_its_reason(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    ann.give_role(&id, &bob, json!(["ban_members"])).await;
    let ban = format!("/servers/{id}/bans/{}", cat.id);
    ann.put(&ban, json!({ "reason": "first" })).await.ok(204);
    bob.put(&ban, json!({ "reason": "second" })).await.ok(204);
    let bans = ann.get(&format!("/servers/{id}/bans")).await.ok(200);
    assert_eq!((&bans[0]["reason"], &bans[0]["banned_by"]), (&json!("second"), &json!(bob.id)));
}

/// Managing a group does not always take seeing it, but it does take not being timed out.
#[sqlx::test]
async fn a_timeout_covers_groups_that_someone_cannot_see(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let roles = ann.get(&format!("/servers/{id}")).await.ok(200)["roles"].clone();
    let base = text(&roles[0]["id"]);
    let blind = json!({ "permissions": [] });
    ann.patch(&format!("/servers/{id}/roles/{base}"), blind).await.ok(200);
    let group = json!({ "name": "g" });
    let group = text(&ann.post(&format!("/servers/{id}/groups"), group).await.ok(201)["id"]);
    let path = format!("/servers/{id}/groups/{group}");
    let own = format!("{path}/overrides/members/{}", bob.id);
    ann.put(&own, json!({ "allow": ["manage_channels"] })).await.ok(204);
    bob.patch(&path, json!({ "name": "x" })).await.ok(200);

    let timeout = format!("/servers/{id}/timeouts/{}", bob.id);
    ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    bob.patch(&path, json!({ "name": "y" })).await.ok(404);
    bob.delete(&path).await.ok(404);
}
