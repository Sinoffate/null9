//! Channel groups that share permissions, and exceptions for one person.

use crate::common::{Client, PASSWORD, TestServer, text};
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::{PgPool, raw_sql};

async fn everyone(client: &Client, server: &str) -> String {
    let roles = client.get(&format!("/servers/{server}")).await.ok(200)["roles"].clone();
    text(&roles.as_array().unwrap().iter().find(|r| r["position"] == 0).unwrap()["id"])
}

async fn group(client: &Client, server: &str) -> String {
    let body = json!({ "name": "Staff" });
    text(&client.post(&format!("/servers/{server}/groups"), body).await.ok(201)["id"])
}

/// Makes a text channel in a group.
async fn channel(client: &Client, server: &str, group: &str) -> String {
    let body = json!({ "name": "c", "kind": "text", "group_id": group });
    text(&client.post(&format!("/servers/{server}/channels"), body).await.ok(201)["id"])
}

async fn status(client: &Client, channel: &str) -> u16 {
    client.get(&format!("/channels/{channel}/messages")).await.status
}

/// What `client` sees of one channel, or null.
async fn seen(client: &Client, server: &str, channel: &str) -> Value {
    let details = client.get(&format!("/servers/{server}")).await.ok(200);
    let channels = details["channels"].as_array().unwrap();
    channels.iter().find(|c| c["id"] == channel).cloned().unwrap_or_default()
}

fn hide() -> Value {
    json!({ "deny": ["view_channel"] })
}

fn show() -> Value {
    json!({ "allow": ["view_channel"] })
}

#[sqlx::test]
async fn channels_follow_their_group_until_they_are_changed(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let base = everyone(&ann, &id).await;
    let staff = group(&ann, &id).await;
    let rules = format!("/servers/{id}/groups/{staff}/overrides");
    let (one, two) = (channel(&ann, &id, &staff).await, channel(&ann, &id, &staff).await);
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;

    // One change reaches both channels, and apps hear about it at once.
    ann.put(&format!("{rules}/{base}"), hide()).await.ok(204);
    live.next_of("access_changed").await;
    assert_eq!((status(&bob, &one).await, status(&bob, &two).await), (404, 404));
    assert_eq!(bob.get(&format!("/servers/{id}")).await.ok(200)["groups"], json!([]));

    // Changing one channel starts from the group's overrides and keeps the rest.
    let own = format!("/channels/{one}/overrides");
    ann.put(&format!("{own}/members/{}", bob.id), show()).await.ok(204);
    assert_eq!((status(&bob, &one).await, status(&bob, &two).await), (200, 404));
    assert_eq!(ann.get(&own).await.ok(200).as_array().unwrap().len(), 2);
    assert_eq!(seen(&ann, &id, &one).await["follows_group"], false);
    assert_eq!(seen(&ann, &id, &two).await["follows_group"], true);

    // Opening the group no longer reaches the first channel.
    ann.put(&format!("{own}/members/{}", bob.id), json!({})).await.ok(204);
    ann.put(&format!("{rules}/{base}"), json!({})).await.ok(204);
    assert_eq!((status(&bob, &one).await, status(&bob, &two).await), (404, 200));

    let follow = json!({ "follows_group": true });
    ann.patch(&format!("/channels/{one}"), follow.clone()).await.ok(204);
    assert_eq!(status(&bob, &one).await, 200);
    assert_eq!(ann.get(&own).await.ok(200), json!([]));

    let alone = json!({ "name": "c", "kind": "text" });
    let alone = text(&ann.post(&format!("/servers/{id}/channels"), alone).await.ok(201)["id"]);
    ann.patch(&format!("/channels/{alone}"), follow).await.ok(400);
}

#[sqlx::test]
async fn a_new_channel_can_start_from_its_group(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let [bob, cat] = [server.join(&ann, &id, "bob").await, server.join(&ann, &id, "cat").await];
    let base = everyone(&ann, &id).await;
    let staff = group(&ann, &id).await;
    let rules = format!("/servers/{id}/groups/{staff}/overrides");
    ann.put(&format!("{rules}/{base}"), hide()).await.ok(204);
    ann.put(&format!("{rules}/members/{}", bob.id), show()).await.ok(204);

    // What the list leaves out stays as in the group, so it is private from the start.
    let quiet = json!({ "role_id": base, "deny": ["view_channel", "send_messages"] });
    let channels = format!("/servers/{id}/channels");
    let body = |group: Option<&str>| {
        json!({ "name": "news", "kind": "text", "group_id": group, "follows_group": true,
                "overrides": [quiet] })
    };
    let made = ann.post(&channels, body(Some(&staff))).await.ok(201);
    let news = text(&made["id"]);
    assert_eq!(made["follows_group"], false);
    assert_eq!((status(&bob, &news).await, status(&cat, &news).await), (200, 404));
    bob.post(&format!("/channels/{news}/messages"), json!({ "body": "hi", "nonce": id }))
        .await
        .ok(403);
    let own = ann.get(&format!("/channels/{news}/overrides")).await.ok(200);
    assert_eq!(own.as_array().unwrap().len(), 2);

    // The group itself did not change, and a later change to it does not reach the channel.
    assert_eq!(ann.get(&rules).await.ok(200)[0]["deny"], json!(["view_channel"]));
    ann.put(&format!("{rules}/members/{}", bob.id), json!({})).await.ok(204);
    assert_eq!(status(&bob, &news).await, 200);

    // Without a group there is nothing to start from.
    ann.post(&channels, body(None)).await.ok(400);
}

#[sqlx::test]
async fn a_new_channel_never_opens_what_its_group_closed(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let [bob, cat] = [server.join(&ann, &id, "bob").await, server.join(&ann, &id, "cat").await];
    let base = everyone(&ann, &id).await;
    let staff = group(&ann, &id).await;
    let rules = format!("/servers/{id}/groups/{staff}/overrides");
    let closed = json!({ "deny": ["view_channel", "send_messages"] });
    ann.put(&format!("{rules}/{base}"), closed).await.ok(204);
    ann.put(&format!("{rules}/members/{}", bob.id), show()).await.ok(204);
    let powers = json!(["manage_channels", "manage_roles"]);
    ann.give_role(&id, &bob, powers).await;

    let channels = format!("/servers/{id}/channels");
    let body = |follows: Option<bool>, overrides: Value| {
        let mut body = json!({ "name": "news", "kind": "text", "group_id": staff,
                               "overrides": overrides });
        if let Some(follows) = follows {
            body["follows_group"] = json!(follows);
        }
        body
    };
    let other = json!([{ "role_id": base, "deny": ["view_channel", "send_messages",
                                                   "manage_channels"] }]);
    for (follows, overrides) in [
        (Some(false), json!([])),
        (Some(false), other.clone()),
        (None, other.clone()),
        (Some(true), other),
    ] {
        let made = bob.post(&channels, body(follows, overrides)).await.ok(201);
        let news = text(&made["id"]);
        assert_eq!(made["follows_group"], false);
        assert_eq!((status(&bob, &news).await, status(&cat, &news).await), (200, 404));
        let say = json!({ "body": "hi", "nonce": id });
        bob.post(&format!("/channels/{news}/messages"), say).await.ok(403);
    }

    // Opening it is a change like any other: bob can't give what they lack in the group.
    let open = json!([{ "role_id": base, "deny": ["view_channel"] }]);
    for follows in [None, Some(false), Some(true)] {
        bob.post(&channels, body(follows, open.clone())).await.ok(403);
    }
    let made = ann.post(&channels, body(None, json!([{ "role_id": base }]))).await.ok(201);
    assert_eq!(status(&cat, &text(&made["id"])).await, 200);
}

#[sqlx::test]
async fn moving_a_channel_or_deleting_its_group_never_opens_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let base = everyone(&ann, &id).await;
    let (private, open) = (group(&ann, &id).await, group(&ann, &id).await);
    let hidden = format!("/servers/{id}/groups/{private}");
    ann.put(&format!("{hidden}/overrides/{base}"), hide()).await.ok(204);
    let mut channels = Vec::new();
    for _ in 0..4 {
        channels.push(channel(&ann, &id, &private).await);
    }

    let path = |i: usize| format!("/channels/{}", channels[i]);
    ann.patch(&path(0), json!({ "group_id": open })).await.ok(204);
    ann.patch(&path(1), json!({ "group_id": null })).await.ok(204);
    ann.patch(&path(2), json!({ "group_id": open, "follows_group": true })).await.ok(204);
    ann.delete(&hidden).await.ok(204);

    // Only the one that was asked to follow the open group has opened.
    for (channel, expected) in channels.iter().zip([404, 404, 200, 404]) {
        assert_eq!(status(&bob, channel).await, expected);
        assert_eq!(status(&ann, channel).await, 200);
    }
}

#[sqlx::test]
async fn an_exception_beats_roles_and_only_its_denials_outlast_a_kick(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let base = everyone(&ann, &id).await;
    let role = ann.give_role(&id, &bob, json!([])).await;
    let body = json!({
        "name": "staff", "kind": "text",
        "overrides": [
            { "role_id": base, "deny": ["view_channel"] },
            { "role_id": role, "deny": ["view_channel"] },
            { "user_id": bob.id, "allow": ["view_channel"], "deny": ["send_messages"] },
        ],
    });
    let staff = text(&ann.post(&format!("/servers/{id}/channels"), body).await.ok(201)["id"]);
    let own = |channel: &str| format!("/channels/{channel}/overrides/members/{}", bob.id);
    ann.put(&own(&open), json!({ "deny": ["send_messages"] })).await.ok(204);
    assert_eq!(status(&bob, &staff).await, 200);
    for channel in [&staff, &open] {
        bob.post_message(channel, json!({ "body": "hi" })).await.ok(403);
    }

    ann.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    // Someone who left cannot be given anything new.
    ann.put(&own(&open), show()).await.ok(404);
    bob.post("/invites/accept", json!({ "code": ann.invite(&id).await })).await.ok(200);
    assert_eq!(status(&bob, &staff).await, 404);
    bob.post_message(&open, json!({ "body": "hi" })).await.ok(403);
    ann.put(&own(&open), json!({})).await.ok(204);
    bob.post_message(&open, json!({ "body": "hi" })).await.ok(201);

    let both = json!({ "name": "x", "kind": "text", "overrides": [
        { "role_id": base, "user_id": bob.id, "deny": ["view_channel"] }] });
    ann.post(&format!("/servers/{id}/channels"), both).await.ok(400);
    let stranger = server.admin("eve").await;
    ann.put(&format!("/channels/{open}/overrides/members/{}", stranger.id), show()).await.ok(404);
}

#[sqlx::test]
async fn nobody_raises_their_own_power_with_groups_or_exceptions(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let dan = server.join(&ann, &id, "dan").await;
    // Each new role goes below the ones before it: Cat, then Bob, then the key.
    ann.give_role(&id, &cat, json!([])).await;
    let managers = ann.give_role(&id, &bob, json!(["manage_roles", "manage_channels"])).await;
    let key = ann.post(&format!("/servers/{id}/roles"), json!({ "name": "key" })).await.ok(201);
    let key = text(&key["id"]);
    let base = everyone(&ann, &id).await;

    // Exceptions: not for himself, those above him, or with what he lacks.
    let exception =
        |who: &Client, channel: &str| format!("/channels/{channel}/overrides/members/{}", who.id);
    for who in [&bob, &cat, &ann] {
        bob.put(&exception(who, &open), show()).await.ok(403);
    }
    bob.put(&exception(&dan, &open), json!({ "allow": ["manage_messages"] })).await.ok(403);
    bob.put(&exception(&dan, &open), json!({ "deny": ["send_messages"] })).await.ok(204);
    dan.put(&exception(&cat, &open), show()).await.ok(403);

    // A role that opens a private group counts as a way in, although no channel names it.
    let private = group(&ann, &id).await;
    let rules = format!("/servers/{id}/groups/{private}/overrides");
    ann.put(&format!("{rules}/{base}"), hide()).await.ok(204);
    ann.put(&format!("{rules}/{key}"), show()).await.ok(204);
    let secret = channel(&ann, &id, &private).await;
    for who in [&bob, &dan] {
        let path = format!("/servers/{id}/members/{}/roles/{key}", who.id);
        bob.put(&path, Value::Null).await.ok(403);
    }
    bob.delete(&format!("/servers/{id}/roles/{key}")).await.ok(403);

    // Nor can he touch the group, or learn that it is there.
    bob.get(&rules).await.ok(404);
    bob.put(&format!("{rules}/{base}"), json!({})).await.ok(404);
    bob.patch(&format!("/servers/{id}/groups/{private}"), json!({ "name": "x" })).await.ok(404);
    bob.delete(&format!("/servers/{id}/groups/{private}")).await.ok(404);
    let into = json!({ "name": "x", "kind": "text", "group_id": private });
    bob.post(&format!("/servers/{id}/channels"), into).await.ok(400);
    bob.patch(&format!("/channels/{open}"), json!({ "group_id": private })).await.ok(400);
    bob.patch(&format!("/channels/{secret}"), json!({ "group_id": null })).await.ok(404);

    // Following a group must not lift a denial on himself or on his own rank.
    let public = group(&ann, &id).await;
    let follow = json!({ "group_id": public, "follows_group": true });
    for path in [format!("members/{}", bob.id), managers] {
        let made = channel(&ann, &id, &public).await;
        let deny = json!({ "deny": ["send_messages"] });
        ann.put(&format!("/channels/{made}/overrides/{path}"), deny).await.ok(204);
        bob.patch(&format!("/channels/{made}"), follow.clone()).await.ok(403);
        bob.post_message(&made, json!({ "body": "hi" })).await.ok(403);
        ann.patch(&format!("/channels/{made}"), follow.clone()).await.ok(204);
        bob.post_message(&made, json!({ "body": "hi" })).await.ok(201);
    }
    // What he may change himself, he may also change by following.
    bob.patch(&format!("/channels/{open}"), follow).await.ok(204);
    dan.post_message(&open, json!({ "body": "hi" })).await.ok(201);
}

#[sqlx::test]
async fn someone_can_run_one_group_and_nothing_else(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mine = group(&ann, &id).await;
    let allow = json!({ "allow": ["manage_channels", "manage_messages"] });
    let path = format!("/servers/{id}/groups/{mine}/overrides/members/{}", bob.id);
    ann.put(&path, allow).await.ok(204);

    let made = channel(&bob, &id, &mine).await;
    let note = text(&ann.say(&made, "hello").await["id"]);
    bob.delete(&format!("/messages/{note}")).await.ok(204);
    let channels = format!("/servers/{id}/channels");
    bob.post(&channels, json!({ "name": "x", "kind": "text" })).await.ok(403);
    // Choosing other permissions than the group's needs manage_roles.
    let own = json!({ "name": "x", "kind": "text", "group_id": mine, "follows_group": false });
    bob.post(&channels, own).await.ok(403);
    bob.patch(&format!("/channels/{made}"), json!({ "follows_group": false })).await.ok(403);
    bob.patch(&format!("/channels/{open}"), json!({ "name": "x" })).await.ok(403);
    bob.post(&format!("/servers/{id}/groups"), json!({ "name": "x" })).await.ok(403);
}

/// Servers made before groups had permissions must keep exactly the access they had.
#[sqlx::test(migrations = false)]
async fn the_update_changes_nobodys_access(db: PgPool) {
    crate::common::empty(&db).await;
    let (before, after): (Vec<_>, Vec<_>) =
        null9_server::MIGRATOR.iter().filter(|m| m.version <= 6).partition(|m| m.version < 6);
    for migration in before {
        raw_sql(migration.sql.clone()).execute(&db).await.unwrap();
    }
    raw_sql(
        "INSERT INTO users (id, username, display_name, password_hash)
             VALUES ('00000000-0000-0000-0000-000000000001', 'ann', 'ann', '');
         INSERT INTO servers (id, name, owner_id)
             SELECT '00000000-0000-0000-0000-000000000002', 's', id FROM users;
         INSERT INTO roles (id, server_id, name, position, permissions)
             SELECT '00000000-0000-0000-0000-000000000003', id, 'everyone', 0, 0 FROM servers;
         INSERT INTO channel_groups (id, server_id, name, position)
             SELECT '00000000-0000-0000-0000-000000000004', id, 'g', 0 FROM servers;
         INSERT INTO channels (id, server_id, group_id, name, topic, position, kind)
             SELECT gen_random_uuid(), s.id, g.id, c.name, '', 0, 'text'
             FROM servers s, channel_groups g, (VALUES ('open'), ('private')) c (name);
         INSERT INTO channels (id, server_id, name, topic, position, kind)
             SELECT gen_random_uuid(), id, 'alone', '', 0, 'text' FROM servers;
         INSERT INTO channel_overrides (server_id, channel_id, role_id, allow, deny)
             SELECT c.server_id, c.id, r.id, 256, 128 FROM channels c, roles r
             WHERE c.name = 'private';",
    )
    .execute(&db)
    .await
    .unwrap();
    for migration in after {
        raw_sql(migration.sql.clone()).execute(&db).await.unwrap();
    }
    let kept: Vec<(String, bool, Option<i64>, Option<i64>)> = sqlx::query_as(
        "SELECT c.name, c.follows_group, o.allow, o.deny
         FROM channels c LEFT JOIN overrides o ON o.channel_id = c.id ORDER BY c.name",
    )
    .fetch_all(&db)
    .await
    .unwrap();
    let expected = [
        ("alone".into(), false, None, None),
        ("open".into(), true, None, None),
        ("private".into(), false, Some(256), Some(128)),
    ];
    assert_eq!(kept, expected);
}

/// Someone without a ranked role cannot lift a denial, and waiting until the person has
/// left does not help.
#[sqlx::test]
async fn leaving_does_not_make_a_denial_easier_to_lift(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.join(&ann, &id, "eve").await;
    let public = group(&ann, &id).await;
    let made = channel(&ann, &id, &public).await;
    let own = |who: &Client| format!("/channels/{made}/overrides/members/{}", who.id);
    ann.put(&own(&eve), json!({ "deny": ["send_messages"] })).await.ok(204);
    let run = json!({ "allow": ["manage_roles", "manage_channels"] });
    ann.put(&own(&bob), run.clone()).await.ok(204);
    let in_group = format!("/servers/{id}/groups/{public}/overrides/members/{}", bob.id);
    ann.put(&in_group, run).await.ok(204);

    let follow = json!({ "follows_group": true });
    for left in [false, true] {
        if left {
            eve.delete(&format!("/servers/{id}/members/{}", eve.id)).await.ok(204);
        }
        bob.put(&own(&eve), json!({})).await.ok(403);
        let refused = bob.patch(&format!("/channels/{made}"), follow.clone()).await.ok(403);
        assert_eq!(refused["error"]["user_id"], eve.id);
    }
    eve.post("/invites/accept", json!({ "code": ann.invite(&id).await })).await.ok(200);
    eve.post_message(&made, json!({ "body": "hi" })).await.ok(403);
}

/// Before groups had rules, managing channels was enough to manage any group.
#[sqlx::test]
async fn managing_groups_does_not_take_seeing_every_channel(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let base = everyone(&ann, &id).await;
    let role = format!("/servers/{id}/roles/{base}");
    ann.patch(&role, json!({ "permissions": ["send_messages"] })).await.ok(200);
    ann.give_role(&id, &bob, json!(["manage_channels", "manage_roles"])).await;

    let managing = json!([
        "manage_channels",
        "make_channels",
        "delete_channels",
        "arrange_channels",
        "change_channel_sound"
    ]);
    let made = group(&bob, &id).await;
    let path = format!("/servers/{id}/groups/{made}");
    let groups = bob.get(&format!("/servers/{id}")).await.ok(200)["groups"].clone();
    assert_eq!((&groups[0]["id"], &groups[0]["permissions"]), (&json!(made), &managing));
    let renamed = bob.patch(&path, json!({ "name": "x" })).await.ok(200);
    assert_eq!(renamed["permissions"], managing);
    let inside = channel(&bob, &id, &made).await;
    assert_eq!(status(&bob, &inside).await, 404);

    // Its rules stay closed to him, also through a channel that he runs.
    bob.get(&format!("{path}/overrides")).await.ok(404);
    let own = format!("/channels/{inside}/overrides/members/{}", bob.id);
    ann.put(&own, show()).await.ok(204);
    let follow = json!({ "follows_group": true });
    bob.patch(&format!("/channels/{inside}?dry_run=true"), follow).await.ok(400);

    // A group whose own rules keep him out is hidden, as for everybody else.
    ann.put(&format!("{path}/overrides/{base}"), hide()).await.ok(204);
    assert_eq!(
        bob.get(&format!("/servers/{id}")).await.ok(200)["groups"][0]["permissions"],
        json!([])
    );
    bob.patch(&path, json!({ "name": "y" })).await.ok(404);
    bob.delete(&path).await.ok(404);
    ann.put(&format!("{path}/overrides/{base}"), json!({})).await.ok(204);
    bob.delete(&path).await.ok(204);
}

/// Live connections remember what a person may do, so every kind of change must reach them
/// before the next message does.
#[sqlx::test]
async fn a_change_applies_to_the_very_next_live_message(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (staff, other) = (group(&ann, &id).await, group(&ann, &id).await);
    let tested = channel(&ann, &id, &staff).await;
    let role = ann.give_role(&id, &bob, json!([])).await;
    let base = everyone(&ann, &id).await;
    let in_group = format!("/servers/{id}/groups/{staff}");
    ann.put(&format!("/servers/{id}/groups/{other}/overrides/{base}"), hide()).await.ok(204);
    ann.put(&format!("/channels/{open}/overrides/{base}"), show()).await.ok(204);

    let held = format!("/servers/{id}/members/{}/roles/{role}", bob.id);
    let owner = format!("/servers/{id}/owner");
    let to = |person: &Client| json!({ "user_id": person.id, "password": PASSWORD });
    let (channel, nothing) = (format!("/channels/{tested}"), json!({}));
    let see_all = json!({ "permissions": ["view_channel", "send_messages"] });
    let see_none = json!({ "permissions": ["send_messages"] });
    let steps = [
        (&ann, Method::PUT, format!("{in_group}/overrides/{base}"), hide(), false),
        (&ann, Method::PUT, format!("{in_group}/overrides/{role}"), show(), true),
        (&ann, Method::DELETE, held.clone(), Value::Null, false),
        (&ann, Method::PUT, held, Value::Null, true),
        (&ann, Method::PUT, format!("{in_group}/overrides/members/{}", bob.id), hide(), false),
        (&ann, Method::PUT, owner.clone(), to(&bob), true),
        (&bob, Method::PUT, owner, to(&ann), false),
        (&ann, Method::PUT, format!("{channel}/overrides/members/{}", bob.id), nothing, true),
        (&ann, Method::PUT, format!("{channel}/overrides/{role}"), hide(), false),
        (&ann, Method::DELETE, format!("/servers/{id}/roles/{role}"), Value::Null, false),
        (&ann, Method::PUT, format!("{channel}/overrides/{base}"), json!({}), true),
        (&ann, Method::PATCH, format!("/servers/{id}/roles/{base}"), see_none, false),
        (&ann, Method::PATCH, format!("/servers/{id}/roles/{base}"), see_all, true),
        (&ann, Method::PATCH, channel, json!({ "group_id": other, "follows_group": true }), false),
    ];

    let (mut bobs, mut anns) = (bob.live(json!({})).await, ann.live(json!({})).await);
    bobs.next_of("ready").await;
    anns.next_of("ready").await;
    for (number, (client, method, path, body, visible)) in steps.into_iter().enumerate() {
        let reply = client.send(method.clone(), &path, Some(body)).await;
        assert!([200, 204].contains(&reply.status), "{number}: {method} {path}: {}", reply.body);
        // The owner speaks, because the owner always sees the channel.
        let speaker = if number == 5 { &bob } else { &ann };
        speaker.say(&tested, "tested").await;
        bob.say(&open, "after").await;
        let mut heard = Vec::new();
        for live in [&mut bobs, &mut anns] {
            let mut bodies = Vec::new();
            while bodies.last().is_none_or(|last| last != "after") {
                let message = live.next().await["message"]["body"].clone();
                bodies.extend(message.as_str().map(str::to_owned));
            }
            heard.push(bodies);
        }
        let expected = if visible { vec!["tested", "after"] } else { vec!["after"] };
        assert_eq!(heard[0], expected, "{number}: {method} {path}");
        // Ann shares what is read for Bob, but owns the server or sees all of it.
        if number != 5 {
            assert_eq!(heard[1], ["tested", "after"], "{number}: {method} {path}");
        }
    }
}

#[sqlx::test]
async fn the_settings_of_a_channel_are_copied_in_one_step(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let base = everyone(&ann, &id).await;
    let helpers = ann.give_role(&id, &cat, json!([])).await;
    let private = group(&ann, &id).await;
    let rules = format!("/servers/{id}/groups/{private}/overrides");
    let part = json!({ "allow": ["view_channel", "remove_reactions"], "knows_parts": true });
    ann.put(&format!("{rules}/{helpers}"), part).await.ok(204);
    ann.put(&format!("{rules}/{base}"), hide()).await.ok(204);
    ann.put(&format!("{rules}/members/{}", bob.id), show()).await.ok(204);
    let own = format!("/channels/{open}/overrides");
    let quiet = json!({ "deny": ["send_messages"] });
    ann.put(&format!("{own}/members/{}", cat.id), quiet.clone()).await.ok(204);
    let before = ann.get(&own).await.ok(200);

    // The trial run saves nothing, and says who loses access.
    let copy = format!("{own}/copy");
    let from = json!({ "group_id": private });
    let effect = ann.post(&format!("{copy}?dry_run=true"), from.clone()).await.ok(200);
    assert_eq!(ann.get(&own).await.ok(200), before);
    let of = |who: &Client| {
        let people = effect["people"].as_array().unwrap();
        people.iter().find(|p| p["user_id"] == json!(who.id)).cloned().unwrap()
    };
    assert!(of(&bob)["lost"].as_array().unwrap().contains(&json!("view_channel")));
    assert_eq!(
        (&of(&cat)["lost"], &of(&cat)["gained"]),
        (&json!([]), &json!(["remove_reactions"]))
    );
    let stale = format!("{copy}?expect=something");
    ann.post(&stale, from.clone()).await.ok(409);
    let expect = format!("{copy}?expect={}", text(&effect["check"]));
    ann.post(&expect, from.clone()).await.ok(204);
    // The exceptions for people stay, unless those are copied too.
    assert_eq!((status(&bob, &open).await, status(&cat, &open).await), (404, 200));
    cat.post_message(&open, json!({ "body": "hi" })).await.ok(403);
    ann.post(&copy, json!({ "group_id": private, "people": true })).await.ok(204);
    assert_eq!((status(&bob, &open).await, status(&cat, &open).await), (200, 200));
    cat.post_message(&open, json!({ "body": "hi" })).await.ok(201);
    assert_eq!(ann.get(&own).await.ok(200), ann.get(&rules).await.ok(200));

    // Whoever left keeps what the target has for them, unless the source has nothing.
    let dan = server.join(&ann, &id, "dan").await;
    let eve = server.join(&ann, &id, "eve").await;
    let of = |who: &Client| format!("members/{}", who.id);
    ann.put(&format!("{own}/{}", of(&dan)), quiet.clone()).await.ok(204);
    ann.put(&format!("{rules}/{}", of(&dan)), hide()).await.ok(204);
    ann.put(&format!("{own}/{}", of(&eve)), quiet.clone()).await.ok(204);
    let theirs = |all: &Value, who: &Client| {
        all.as_array().unwrap().iter().find(|o| o["user_id"] == json!(who.id)).cloned()
    };
    let kept = theirs(&ann.get(&own).await.ok(200), &dan);
    for who in [&dan, &eve] {
        ann.delete(&format!("/servers/{id}/members/{}", who.id)).await.ok(204);
    }
    ann.post(&copy, json!({ "group_id": private, "people": true })).await.ok(204);
    let now = ann.get(&own).await.ok(200);
    assert_eq!((theirs(&now, &dan), theirs(&now, &eve)), (kept, None));

    // Each change takes what it would take by itself, and all of them are refused together.
    let other = text(
        &ann.post(&format!("/servers/{id}/channels"), json!({ "name": "o", "kind": "text" }))
            .await
            .ok(201)["id"],
    );
    let to = format!("/channels/{other}/overrides/copy");
    bob.post(&to, from.clone()).await.ok(403);
    let may = json!({ "allow": ["change_channel_permissions"], "knows_parts": true });
    ann.put(&format!("/channels/{other}/overrides/members/{}", bob.id), may).await.ok(204);
    // He may not see the settings of the group.
    bob.post(&to, from.clone()).await.ok(403);
    let may = json!({ "allow": ["view_channel", "change_channel_permissions"],
        "knows_parts": true });
    ann.put(&format!("{rules}/members/{}", bob.id), may).await.ok(204);
    bob.post(&to, from).await.ok(403);
    let left = ann.get(&format!("/channels/{other}/overrides")).await.ok(200);
    assert_eq!(left.as_array().unwrap().len(), 1);

    let (elsewhere, theirs) = ann.create_server().await;
    ann.post(&copy, json!({ "channel_id": theirs })).await.ok(404);
    let theirs = group(&ann, &elsewhere).await;
    ann.post(&copy, json!({ "group_id": theirs })).await.ok(404);
    ann.post(&copy, json!({})).await.ok(400);
}

/// Older apps send back all the names they got, and know only the broad ones.
#[sqlx::test]
async fn an_older_app_keeps_the_parts_it_does_not_know(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let base = everyone(&ann, &id).await;
    let roles = format!("/servers/{id}/roles");
    let make = json!({ "name": "Makers", "permissions": ["make_channels"], "knows_parts": true });
    let made = ann.post(&roles, make).await.ok(201);
    assert_eq!(made["permissions"], json!(["make_channels"]));
    let role = format!("{roles}/{}", text(&made["id"]));

    let save = async |permissions: Value, expected: &Value| {
        let body = json!({ "permissions": permissions, "expected_permissions": expected });
        ann.patch(&role, body).await
    };
    let mut now = made["permissions"].clone();
    for (sent, saved) in [
        // It changes something else, with and without the name it does not know.
        (json!(["kick_members", "make_channels"]), json!(["kick_members", "make_channels"])),
        (json!(["view_log"]), json!(["view_log", "make_channels"])),
        // It gives the broad one, and takes it away.
        (
            json!(["manage_channels", "make_channels"]),
            json!([
                "manage_channels",
                "make_channels",
                "delete_channels",
                "arrange_channels",
                "change_channel_sound"
            ]),
        ),
        (json!(["make_channels", "delete_channels"]), json!([])),
    ] {
        let stale = json!(["ban_members"]);
        save(sent.clone(), &stale).await.ok(409);
        now = save(sent, &now).await.ok(200)["permissions"].clone();
        assert_eq!(now, saved);
    }

    let own = format!("/channels/{open}/overrides");
    let part = json!({ "deny": ["share_sound"], "knows_parts": true });
    ann.put(&format!("{own}/{base}"), part).await.ok(204);
    ann.put(&format!("{own}/{base}"), json!({ "deny": ["speak"] })).await.ok(204);
    assert_eq!(ann.get(&own).await.ok(200)[0]["deny"], json!(["speak", "share_sound"]));
    ann.put(&format!("{own}/{base}"), json!({ "allow": ["share_screen"] })).await.ok(204);
    let saved = ann.get(&own).await.ok(200)[0].clone();
    assert_eq!(saved["allow"], json!(["share_screen", "start_streams", "share_sound"]));
    assert_eq!(saved["deny"], json!([]));
    // Some parts are only for the whole server.
    let everywhere = json!({ "allow": ["manage_invites"], "knows_parts": true });
    ann.put(&format!("{own}/{base}"), everywhere).await.ok(400);
}
