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
    // The older ones say who joined.
    let done = &found[..found.len() - started];
    assert!(done.iter().all(|e| e["actor_id"] == json!(ann.id)));
    let whole = json!(found).to_string();
    assert!(!whole.contains("secret words") && !whole.contains(&text(&invite["code"])));
    let updated = entries(&ann, &id, "?action=role_updated").await;
    let expected = json!({ "permissions": { "from": ["kick_members"], "to": [] } });
    assert_eq!((updated.len(), &updated[0]["details"]), (1, &expected));
    let about_bob = entries(&ann, &id, &format!("?user_id={}", bob.id)).await;
    assert!(actions(&about_bob).contains(&"message_deleted".into()));
    let by_bob = entries(&ann, &id, &format!("?actor_id={}", bob.id)).await;
    assert_eq!(actions(&by_bob), ["member_joined"]);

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

#[sqlx::test]
async fn it_keeps_the_details_of_what_people_do(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let only = async |action: &str| {
        let found = entries(&ann, &id, &format!("?action={action}")).await;
        assert_eq!(found.len(), 1, "{action}");
        found[0].clone()
    };
    assert_eq!(only("server_created").await["actor_id"], json!(ann.id));

    let bob = server.join(&ann, &id, "bob").await;
    let joined = only("member_joined").await;
    assert_eq!((&joined["actor_id"], &joined["user_id"]), (&json!(bob.id), &json!(ann.id)));
    let made = only("invite_created").await["details"]["invite_id"].clone();
    assert_eq!(joined["details"], json!({ "invite_id": made }));

    let note = text(&bob.say(&channel, "words").await["id"]);
    let emoji = json!({ "emoji": "👍", "reacted": true });
    bob.put(&format!("/messages/{note}/reactions"), emoji).await.ok(200);
    let take = json!({ "emoji": "👍", "reacted": false, "user_id": bob.id });
    ann.put(&format!("/messages/{note}/reactions"), take).await.ok(200);
    let expected = json!({ "emoji": "👍", "message_id": note });
    assert_eq!(only("reaction_removed").await["details"], expected);
    ann.delete(&format!("/messages/{note}")).await.ok(204);
    let gone = only("message_deleted").await["details"].clone();
    assert_eq!((&gone["message_id"], &gone["files"]), (&json!(note), &json!(0)));
    assert_eq!(gone["is_reply"], false);
    assert!(gone["sent_at"].is_string());

    let timeout = format!("/servers/{id}/timeouts/{}", bob.id);
    ann.put(&timeout, json!({ "minutes": 5, "reason": "one" })).await.ok(200);
    ann.put(&timeout, json!({ "minutes": 9, "reason": "two" })).await.ok(200);
    let given = entries(&ann, &id, "?action=timeout_given").await;
    assert_eq!(given[0]["details"]["old_until"], given[1]["details"]["until"]);
    assert_eq!(given[0]["details"]["old_reason"], "one");
    assert!(given[1]["details"].get("old_until").is_none());
    ann.delete(&timeout).await.ok(204);
    let ended = only("timeout_ended").await["details"].clone();
    assert_eq!(ended, json!({ "reason": "two", "until": given[0]["details"]["until"] }));

    let role = ann.give_role(&id, &bob, json!(["create_invites"])).await;
    bob.post(&format!("/servers/{id}/invites"), json!({})).await.ok(201);
    ann.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    let kicked = only("member_kicked").await["details"].clone();
    let given = only("role_given").await;
    assert_eq!(given["role_name"], given["details"]["name"]);
    assert_eq!(kicked["roles"], json!([given["role_name"]]));
    assert_eq!(kicked["invites_deleted"], 1);
    assert!(kicked["joined_at"].is_string());

    let ban = format!("/servers/{id}/bans/{}", bob.id);
    ann.put(&ban, json!({ "reason": "spam" })).await.ok(204);
    ann.put(&ban, json!({ "reason": "more spam" })).await.ok(204);
    let bans = entries(&ann, &id, "?action=member_banned").await;
    assert_eq!(bans[1]["details"], json!({ "reason": "spam", "was_member": false }));
    let again = json!({ "reason": "more spam", "was_member": false, "old_reason": "spam" });
    assert_eq!(bans[0]["details"], again);
    ann.delete(&ban).await.ok(204);
    let undone = only("member_unbanned").await["details"].clone();
    assert_eq!(undone["reason"], "more spam");
    assert!(undone["banned_at"].is_string());

    let cat = server.join(&ann, &id, "cat").await;
    ann.put(&format!("/servers/{id}/members/{}/roles/{role}", cat.id), json!({})).await.ok(204);
    ann.delete(&format!("/servers/{id}/roles/{role}")).await.ok(204);
    let deleted = only("role_deleted").await["details"].clone();
    assert_eq!((&deleted["people"], &deleted["position"]), (&json!(1), &json!(1)));
    cat.delete(&format!("/servers/{id}/members/{}", cat.id)).await.ok(204);
    let left = only("member_left").await;
    assert_eq!((&left["actor_id"], &left["user_id"]), (&json!(cat.id), &json!(cat.id)));
    assert_eq!(left["details"]["roles"], json!([]));

    let invite = ann.post(&format!("/servers/{id}/invites"), json!({ "max_uses": 3 })).await;
    let invite = text(&invite.ok(201)["id"]);
    ann.delete(&format!("/servers/{id}/invites/{invite}")).await.ok(204);
    let deleted = only("invite_deleted").await["details"].clone();
    assert_eq!((&deleted["uses"], &deleted["max_uses"]), (&json!(0), &json!(3)));
    assert!(deleted["expires_at"].is_string());
}

#[sqlx::test]
async fn it_names_places_as_they_were_and_people_as_they_are(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let note = text(&bob.say(&channel, "one").await["id"]);
    ann.delete(&format!("/messages/{note}")).await.ok(204);
    ann.say(&channel, "two").await;
    ann.patch(&format!("/channels/{channel}"), json!({ "name": "later" })).await.ok(204);
    ann.delete(&format!("/channels/{channel}")).await.ok(204);
    ann.put(&format!("/servers/{id}/bans/{}", bob.id), json!({ "reason": "" })).await.ok(204);

    let here = entries(&ann, &id, &format!("?place_id={channel}")).await;
    assert_eq!(actions(&here), ["message_deleted", "channel_updated", "channel_deleted"]);
    let names: Vec<_> = here.iter().rev().map(|e| text(&e["place_name"])).collect();
    assert_eq!(names, ["general", "later", "later"]);
    assert_eq!(here[0]["details"]["messages"], 1);
    assert_eq!(here[0]["details"]["kind"], "text");

    // Also for someone who is not here any more.
    let page = ann.get(&format!("/servers/{id}/log?user_id={}", bob.id)).await.ok(200);
    let people = page["people"].as_array().unwrap();
    assert!(people.iter().any(|p| p["id"] == json!(bob.id) && p["username"] == "bob"));

    let of = async |query: &str| entries(&ann, &id, query).await.len();
    let all = of("").await;
    assert_eq!(of("?since=2020-01-01T00:00:00Z").await, all);
    assert_eq!(of("?until=2020-01-01T00:00:00Z").await, 0);
    assert_eq!(of("?since=2020-01-01T00:00:00Z&until=2999-01-01T00:00:00Z").await, all);
    ann.get(&format!("/servers/{id}/log?since=yesterday")).await.ok(400);
}

#[sqlx::test]
async fn a_hidden_channel_looks_like_one_that_does_not_exist(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let base = everyone(&ann, &id).await;
    ann.give_role(&id, &bob, json!(["view_log"])).await;
    let hide = json!([{ "role_id": base, "deny": ["view_channel"] }]);
    let hidden = json!({ "name": "hidden", "kind": "text", "overrides": hide });
    let hidden = text(&ann.post(&format!("/servers/{id}/channels"), hidden).await.ok(201)["id"]);
    let look =
        async |place: &str| bob.get(&format!("/servers/{id}/log?place_id={place}")).await.ok(200);
    assert_eq!(look(&hidden).await, look(&bob.id.to_string()).await);
    assert!(!entries(&ann, &id, &format!("?place_id={hidden}")).await.is_empty());
}

#[sqlx::test]
async fn a_new_order_is_noted_only_when_it_changed(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, first) = ann.create_server().await;
    let made = json!({ "name": "x", "kind": "text" });
    let made = text(&ann.post(&format!("/servers/{id}/channels"), made).await.ok(201)["id"]);
    for _ in 0..2 {
        ann.patch(&format!("/channels/{made}"), json!({ "after": null })).await.ok(204);
    }
    let found = entries(&ann, &id, "?action=channel_updated").await;
    assert_eq!(found.len(), 1);
    assert_eq!(found[0]["details"], json!({ "reordered": { "from": false, "to": true } }));
    assert_ne!(first, made);
}
