use crate::common::{CALL_SECRET, TestServer, text};
use jsonwebtoken::{Algorithm, DecodingKey, Validation, decode, get_current_timestamp};
use serde_json::{Value, json};
use sqlx::PgPool;

/// The id of the role that every member has.
async fn everyone(client: &crate::common::Client, server: &str) -> String {
    let roles = client.get(&format!("/servers/{server}")).await.ok(200)["roles"].clone();
    text(&roles.as_array().unwrap().iter().find(|r| r["position"] == 0).unwrap()["id"])
}

#[sqlx::test]
async fn outsiders_cannot_tell_that_a_server_exists(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let message = text(&ann.say(&channel, "secret").await["id"]);
    let eve = server.admin("eve").await;

    for path in [
        format!("/servers/{id}"),
        format!("/servers/{id}/members"),
        format!("/servers/{id}/bans"),
        format!("/servers/{id}/invites"),
        format!("/channels/{channel}/messages"),
        format!("/channels/{channel}/overrides"),
        format!("/messages/{message}"),
        format!("/messages/{message}/replies"),
    ] {
        eve.get(&path).await.ok(404);
    }
    eve.post_message(&channel, json!({ "body": "hi" })).await.ok(404);
    eve.post(&format!("/channels/{channel}/call"), Value::Null).await.ok(404);
    eve.post(&format!("/servers/{id}/search"), json!({ "query": "secret" })).await.ok(404);
    eve.put(&format!("/channels/{channel}/read"), json!({ "seq": 1 })).await.ok(404);
    eve.patch(&format!("/messages/{message}"), json!({ "body": "x" })).await.ok(404);
    eve.delete(&format!("/messages/{message}")).await.ok(404);
    eve.delete(&format!("/channels/{channel}")).await.ok(404);
    eve.delete(&format!("/servers/{id}")).await.ok(404);
    eve.put(&format!("/servers/{id}/members/{}/roles/{id}", eve.id), Value::Null).await.ok(404);
}

#[sqlx::test]
async fn members_cannot_do_what_their_roles_do_not_allow(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let message = text(&ann.say(&channel, "hello").await["id"]);

    bob.patch(&format!("/servers/{id}"), json!({ "name": "Bob's" })).await.ok(403);
    bob.delete(&format!("/servers/{id}")).await.ok(403);
    bob.put(&format!("/servers/{id}/owner"), json!({ "user_id": bob.id })).await.ok(403);
    bob.post(&format!("/servers/{id}/roles"), json!({ "name": "x" })).await.ok(403);
    bob.post(&format!("/servers/{id}/invites"), json!({})).await.ok(403);
    bob.post(&format!("/servers/{id}/channels"), json!({ "name": "x", "kind": "text" }))
        .await
        .ok(403);
    bob.post(&format!("/servers/{id}/groups"), json!({ "name": "x" })).await.ok(403);
    bob.patch(&format!("/channels/{channel}"), json!({ "name": "x" })).await.ok(403);
    bob.delete(&format!("/channels/{channel}")).await.ok(403);
    bob.delete(&format!("/servers/{id}/members/{}", cat.id)).await.ok(403);
    bob.put(&format!("/servers/{id}/bans/{}", cat.id), json!({})).await.ok(403);
    bob.patch(&format!("/messages/{message}"), json!({ "body": "x" })).await.ok(403);
    bob.delete(&format!("/messages/{message}")).await.ok(403);
}

#[sqlx::test]
async fn a_role_manager_cannot_raise_their_own_power(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    // Each new role goes below the ones before it.
    let high = ann.give_role(&id, &ann, json!(["ban_members"])).await;
    let managers = ann.give_role(&id, &bob, json!(["manage_roles", "kick_members"])).await;
    let low = ann.give_role(&id, &ann, json!(["ban_members"])).await;

    let roles = format!("/servers/{id}/roles");
    bob.post(&roles, json!({ "name": "x", "permissions": ["administrator"] })).await.ok(403);
    bob.post(&roles, json!({ "name": "x", "permissions": ["kick_members"] })).await.ok(201);
    // Not their own role, nor one above, nor one below that holds more than they do.
    let grant = json!({ "permissions": ["manage_roles", "ban_members"] });
    bob.patch(&format!("{roles}/{managers}"), grant.clone()).await.ok(403);
    bob.patch(&format!("{roles}/{high}"), json!({ "name": "x" })).await.ok(403);
    bob.patch(&format!("{roles}/{low}"), json!({ "permissions": [] })).await.ok(403);
    bob.patch(&format!("{roles}/{low}"), json!({ "position": 4 })).await.ok(403);
    bob.delete(&format!("{roles}/{high}")).await.ok(403);
    for role in [&high, &low] {
        let path = format!("/servers/{id}/members/{}/roles/{role}", bob.id);
        bob.put(&path, Value::Null).await.ok(403);
    }
    let base = everyone(&ann, &id).await;
    bob.patch(&format!("{roles}/{base}"), grant).await.ok(403);
    let change = json!({ "allow": ["manage_messages"] });
    bob.put(&format!("/channels/{channel}/overrides/{base}"), change).await.ok(403);
}

#[sqlx::test]
async fn a_role_manager_cannot_use_roles_to_change_their_own_channel_access(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    // Each new role goes below the ones before it, so Bob outranks the other three.
    ann.give_role(&id, &bob, json!(["manage_roles"])).await;
    let staff = ann.give_role(&id, &cat, json!([])).await;
    let muted = ann.give_role(&id, &bob, json!([])).await;
    let bans = ann.give_role(&id, &cat, json!(["ban_members"])).await;

    let base = everyone(&ann, &id).await;
    let hide = json!([
        { "role_id": base, "deny": ["view_channel"] },
        { "role_id": staff, "allow": ["view_channel"] },
    ]);
    let body = json!({ "name": "staff", "kind": "text", "overrides": hide });
    let hidden = text(&ann.post(&format!("/servers/{id}/channels"), body).await.ok(201)["id"]);
    let mute = json!({ "deny": ["send_messages"] });
    ann.put(&format!("/channels/{open}/overrides/{muted}"), mute).await.ok(204);

    let held = |who: &crate::common::Client, role: &str| {
        format!("/servers/{id}/members/{}/roles/{role}", who.id)
    };
    bob.put(&held(&bob, &staff), Value::Null).await.ok(403);
    bob.get(&format!("/channels/{hidden}/messages")).await.ok(404);
    bob.delete(&held(&bob, &muted)).await.ok(403);
    bob.post_message(&open, json!({ "body": "hi" })).await.ok(403);
    for role in [&staff, &muted, &bans] {
        bob.delete(&format!("/servers/{id}/roles/{role}")).await.ok(403);
    }
    bob.delete(&held(&cat, &bans)).await.ok(403);

    // Someone who has the access themselves can pass it on.
    ann.put(&held(&bob, &staff), Value::Null).await.ok(204);
    bob.delete(&held(&cat, &staff)).await.ok(204);
    bob.put(&held(&cat, &staff), Value::Null).await.ok(204);
}

#[sqlx::test]
async fn moving_and_deleting_roles_keeps_them_in_order(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let mut roles = Vec::new();
    for name in ["d", "c", "b", "a"] {
        let role = ann.post(&format!("/servers/{id}/roles"), json!({ "name": name })).await;
        roles.push(text(&role.ok(201)["id"]));
    }
    let order = async || {
        let details = ann.get(&format!("/servers/{id}")).await.ok(200);
        let list = details["roles"].as_array().unwrap().clone();
        for (i, role) in list.iter().rev().enumerate() {
            assert_eq!(role["position"], i);
        }
        list.iter().map(|r| text(&r["name"])).collect::<Vec<_>>().join(" ")
    };
    assert_eq!(order().await, "d c b a everyone");
    let role = |i: usize| format!("/servers/{id}/roles/{}", roles[i]);
    ann.patch(&role(3), json!({ "position": 3 })).await.ok(200);
    assert_eq!(order().await, "d a c b everyone");
    ann.patch(&role(0), json!({ "position": 1 })).await.ok(200);
    assert_eq!(order().await, "a c b d everyone");
    ann.patch(&role(0), json!({ "position": 0 })).await.ok(400);
    ann.patch(&role(0), json!({ "position": 5 })).await.ok(400);
    ann.delete(&role(1)).await.ok(204);
    assert_eq!(order().await, "a b d everyone");
}

#[sqlx::test]
async fn roles_and_groups_from_another_server_are_refused(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let eve = server.admin("eve").await;
    let (hers, her_channel) = eve.create_server().await;
    let foreign = everyone(&eve, &hers).await;
    let group = eve.post(&format!("/servers/{hers}/groups"), json!({ "name": "g" })).await.ok(201);
    ann.put(&format!("/channels/{channel}/overrides/{foreign}"), json!({})).await.ok(404);
    ann.patch(&format!("/channels/{channel}"), json!({ "group_id": group["id"] })).await.ok(400);
    eve.patch(&format!("/channels/{her_channel}"), json!({ "group_id": group["id"] }))
        .await
        .ok(204);
}

#[sqlx::test]
async fn a_private_channel_is_hidden_until_a_role_opens_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let base = everyone(&ann, &id).await;
    let group =
        ann.post(&format!("/servers/{id}/groups"), json!({ "name": "Staff" })).await.ok(201);
    let body = json!({
        "name": "staff", "kind": "text", "group_id": group["id"],
        "overrides": [{ "role_id": base, "deny": ["view_channel"] }],
    });
    let channel = text(&ann.post(&format!("/servers/{id}/channels"), body).await.ok(201)["id"]);
    let message = text(&ann.say(&channel, "the plan").await["id"]);

    let details = bob.get(&format!("/servers/{id}")).await.ok(200);
    // Only the two that every server starts with.
    assert_eq!(details["channels"].as_array().unwrap().len(), 2);
    assert_eq!(details["groups"], json!([]));
    bob.get(&format!("/channels/{channel}/messages")).await.ok(404);
    bob.get(&format!("/messages/{message}")).await.ok(404);
    bob.get(&format!("/messages/{message}/replies")).await.ok(404);
    bob.post_message(&channel, json!({ "body": "hi" })).await.ok(404);
    bob.post(&format!("/channels/{channel}/call"), Value::Null).await.ok(404);
    let search = json!({ "query": "plan" });
    let found = bob.post(&format!("/servers/{id}/search"), search.clone()).await.ok(200);
    assert_eq!(found["messages"], json!([]));
    let asked = json!({ "query": "plan", "channel_id": channel });
    let found = bob.post(&format!("/servers/{id}/search"), asked).await.ok(200);
    assert_eq!(found["messages"], json!([]));

    let staff = ann.give_role(&id, &bob, json!([])).await;
    let open = json!({ "allow": ["view_channel"], "deny": ["send_messages"] });
    ann.put(&format!("/channels/{channel}/overrides/{staff}"), open).await.ok(204);
    let details = bob.get(&format!("/servers/{id}")).await.ok(200);
    assert_eq!(details["groups"][0]["name"], "Staff");
    let found = bob.post(&format!("/servers/{id}/search"), search).await.ok(200);
    assert_eq!(found["messages"][0]["id"], message);
    bob.post_message(&channel, json!({ "body": "hi" })).await.ok(403);
}

#[sqlx::test]
async fn kicks_and_bans_respect_rank_and_a_ban_lasts(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let dan = server.join(&ann, &id, "dan").await;
    let powers = json!(["kick_members", "ban_members", "create_invites"]);
    let role = ann.give_role(&id, &bob, powers).await;
    ann.put(&format!("/servers/{id}/members/{}/roles/{role}", cat.id), Value::Null).await.ok(204);

    let member = |who: &crate::common::Client| format!("/servers/{id}/members/{}", who.id);
    let ban = |who: &crate::common::Client| format!("/servers/{id}/bans/{}", who.id);
    for target in [&ann, &cat] {
        bob.delete(&member(target)).await.ok(403);
        bob.put(&ban(target), json!({})).await.ok(403);
    }
    bob.put(&ban(&dan), json!({ "reason": "spam" })).await.ok(204);
    dan.get(&format!("/channels/{channel}/messages")).await.ok(404);
    let code = json!({ "code": ann.invite(&id).await });
    dan.post("/invites/accept", code.clone()).await.ok(403);
    bob.delete(&ban(&dan)).await.ok(204);
    dan.post("/invites/accept", code).await.ok(200);

    // Someone kicked cannot come back with an invite they made earlier.
    let own = json!({ "code": cat.invite(&id).await });
    ann.delete(&member(&cat)).await.ok(204);
    cat.post("/invites/accept", own).await.ok(403);

    ann.delete(&member(&ann)).await.ok(409);
    ann.put(&format!("/servers/{id}/owner"), json!({ "user_id": bob.id })).await.ok(204);
    ann.delete(&member(&ann)).await.ok(204);
    bob.delete(&format!("/servers/{id}")).await.ok(204);
}

#[sqlx::test]
async fn screen_limits_are_off_until_a_manager_sets_them(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let channel = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let limits = async || {
        let details = bob.get(&format!("/servers/{id}")).await.ok(200);
        let call = bob.post(&format!("/channels/{channel}/call"), Value::Null).await.ok(200);
        assert_eq!(details["screen_limits"], call["screen_limits"]);
        call["screen_limits"].clone()
    };
    let path = format!("/servers/{id}");
    assert_eq!(limits().await, json!({ "max_height": null, "max_fps": null, "max_kbps": null }));

    let change = json!({ "screen_limits": { "max_height": 1080, "max_kbps": 8000 } });
    bob.patch(&path, change.clone()).await.ok(403);
    ann.patch(&path, change).await.ok(204);
    let set = json!({ "max_height": 1080, "max_fps": null, "max_kbps": 8000 });
    assert_eq!(limits().await, set);
    // Renaming leaves the limits alone.
    ann.patch(&path, json!({ "name": "New name" })).await.ok(204);
    assert_eq!(limits().await, set);
    ann.patch(&path, json!({ "screen_limits": { "max_fps": 0 } })).await.ok(400);
    ann.patch(&path, json!({ "screen_limits": {} })).await.ok(204);
    assert_eq!(limits().await["max_height"], Value::Null);
}

/// What a call token says, once its signature and times are checked.
pub fn claims(call: &Value) -> Value {
    claims_for(&call["token"], 300)
}

/// The same for a token that lasts so many seconds.
pub fn claims_for(token: &Value, seconds: u64) -> Value {
    let token = text(token);
    let key = DecodingKey::from_secret(CALL_SECRET.as_bytes()).unwrap();
    let rules = Validation::new(Algorithm::HS256);
    let claims = decode::<Value>(&token, &key, &rules).unwrap().claims;
    let left = claims["exp"].as_u64().unwrap() - get_current_timestamp();
    assert!((seconds * 4 / 5..=seconds).contains(&left), "{left}");
    claims
}

#[sqlx::test]
async fn call_tokens_carry_only_what_the_person_may_do(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let text_channel = channel;
    let channel = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let path = format!("/channels/{channel}/call");

    let call = bob.post(&path, Value::Null).await.ok(200);
    assert_eq!((&call["url"], &call["room"]), (&json!("wss://calls.example"), &json!(channel)));
    let session = text(&bob.get("/me/sessions").await.ok(200)[0]["id"]);
    let all = claims(&call);
    assert_eq!(all["iss"], "test-key");
    assert_eq!(all["sub"], format!("{}:{session}", bob.id));
    let sources = json!(["microphone", "camera", "screen_share", "screen_share_audio"]);
    assert_eq!(all["video"]["canPublishSources"], sources);
    assert_eq!(all["video"]["roomJoin"], true);
    assert_eq!(all["video"]["canPublishData"], false);

    let mute = format!("/channels/{channel}/call/members/{}/mute", bob.id);
    ann.put(&mute, Value::Null).await.ok(204);
    let muted = claims(&bob.post(&path, Value::Null).await.ok(200));
    assert_eq!(muted["video"]["canPublishSources"], json!(["camera", "screen_share"]));
    ann.delete(&mute).await.ok(204);

    let base = everyone(&ann, &id).await;
    let limit = format!("/channels/{channel}/overrides/{base}");
    ann.put(
        &limit,
        json!({ "deny": ["speak", "use_camera", "share_screen"], "knows_parts": true }),
    )
    .await
    .ok(204);
    assert_eq!(claims(&bob.post(&path, Value::Null).await.ok(200))["video"]["canPublish"], false);
    ann.put(&limit, json!({ "deny": ["connect"] })).await.ok(204);
    bob.post(&path, Value::Null).await.ok(403);
    ann.put(&limit, json!({})).await.ok(204);

    // Each kind of channel does one thing.
    bob.post(&format!("/channels/{text_channel}/call"), Value::Null).await.ok(403);
    bob.post_message(&channel, json!({ "body": "hi" })).await.ok(403);
}

#[sqlx::test]
async fn a_role_is_not_saved_over_a_change_by_someone_else(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    ann.give_role(&id, &bob, json!(["administrator"])).await;
    let body = json!({ "name": "Helper", "permissions": ["kick_members", "ban_members"] });
    let role = ann.post(&format!("/servers/{id}/roles"), body).await.ok(201);
    let path = format!("/servers/{id}/roles/{}", text(&role["id"]));
    // Both have loaded the role, with the parts of `ban_members`. The order of the names does
    // not matter.
    let mut loaded = role["permissions"].clone();
    loaded.as_array_mut().unwrap().reverse();
    assert_eq!(loaded, json!(["undo_bans", "view_bans", "ban_members", "kick_members"]));

    let without_bans =
        json!({ "permissions": ["kick_members"], "expected_permissions": loaded.clone() });
    ann.patch(&path, without_bans).await.ok(200);
    // Bob only adds something, but his list still has what Ann took away.
    let more = json!({
        "name": "Bob's", "permissions": ["kick_members", "ban_members", "view_log"],
        "expected_permissions": loaded,
    });
    let refused = bob.patch(&path, more).await.ok(409);
    assert_eq!(refused["error"]["code"], "conflict");
    let roles = ann.get(&format!("/servers/{id}")).await.ok(200)["roles"].clone();
    let now = roles.as_array().unwrap().iter().find(|r| r["id"] == role["id"]).unwrap().clone();
    assert_eq!((&now["name"], &now["permissions"]), (&json!("Helper"), &json!(["kick_members"])));

    let again = json!({
        "permissions": ["kick_members", "view_log"], "expected_permissions": ["kick_members"],
    });
    bob.patch(&path, again).await.ok(200);
}

#[sqlx::test]
async fn a_role_can_have_a_color(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let roles = format!("/servers/{id}/roles");
    let body = json!({ "name": "Green", "color": "#00FF7f" });
    let role = ann.post(&roles, body).await.ok(201);
    assert_eq!(role["color"], "#00ff7f");
    let path = format!("{roles}/{}", text(&role["id"]));

    // Leaving it out keeps it, and every member can see it.
    assert_eq!(ann.patch(&path, json!({ "name": "Mint" })).await.ok(200)["color"], "#00ff7f");
    let seen = bob.get(&format!("/servers/{id}")).await.ok(200)["roles"].clone();
    assert_eq!((&seen[0]["color"], &seen[1]["color"]), (&json!("#00ff7f"), &Value::Null));
    bob.patch(&path, json!({ "color": "#000000" })).await.ok(403);

    for wrong in [json!("green"), json!("#fff"), json!("#+12345"), json!("#ééé"), json!(255)] {
        ann.patch(&path, json!({ "color": wrong })).await.ok(400);
    }
    assert_eq!(ann.patch(&path, json!({ "color": "#000000" })).await.ok(200)["color"], "#000000");
    assert_eq!(ann.patch(&path, json!({ "color": null })).await.ok(200)["color"], Value::Null);
    let log = ann.get(&format!("/servers/{id}/log?action=role_updated")).await.ok(200);
    assert!(log.to_string().contains(r##""color":{"from":"#000000","to":null}"##), "{log}");

    let base = format!("{roles}/{}", everyone(&ann, &id).await);
    ann.patch(&base, json!({ "color": "#000000" })).await.ok(400);
    ann.patch(&base, json!({ "color": null })).await.ok(200);
}

#[sqlx::test]
async fn a_role_can_be_hidden_in_the_list_of_people(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let roles = format!("/servers/{id}/roles");
    let role = ann.post(&roles, json!({ "name": "Quiet" })).await.ok(201);
    assert_eq!(role["hidden_in_list"], false);
    let path = format!("{roles}/{}", text(&role["id"]));

    let hide = json!({ "hidden_in_list": true });
    bob.patch(&path, hide.clone()).await.ok(403);
    assert_eq!(ann.patch(&path, hide.clone()).await.ok(200)["hidden_in_list"], true);
    // Leaving it out keeps it, and every member still sees the role.
    assert_eq!(ann.patch(&path, json!({ "name": "Calm" })).await.ok(200)["hidden_in_list"], true);
    let seen = bob.get(&format!("/servers/{id}")).await.ok(200)["roles"].clone();
    assert_eq!((&seen[0]["name"], &seen[0]["hidden_in_list"]), (&json!("Calm"), &json!(true)));
    let log = ann.get(&format!("/servers/{id}/log?action=role_updated")).await.ok(200);
    assert!(log.to_string().contains(r#""hidden_in_list":{"from":false,"to":true}"#), "{log}");
    ann.patch(&path, json!({ "hidden_in_list": false })).await.ok(200);

    let base = format!("{roles}/{}", everyone(&ann, &id).await);
    ann.patch(&base, hide).await.ok(400);
    ann.patch(&base, json!({ "hidden_in_list": false })).await.ok(200);
}

#[sqlx::test]
async fn the_people_of_a_channel_are_those_who_can_see_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let mut people = vec![];
    for name in ["bob", "cat", "dan", "eve", "fay"] {
        people.push(server.join(&ann, &id, name).await);
    }
    let [bob, cat, dan, eve, fay] = &people[..] else { unreachable!() };
    let base = everyone(&ann, &id).await;
    let staff = ann.give_role(&id, bob, json!([])).await;
    ann.put(&format!("/servers/{id}/members/{}/roles/{staff}", eve.id), Value::Null).await.ok(204);
    ann.give_role(&id, fay, json!(["administrator"])).await;

    // Staff only, but also Cat, and not Eve.
    let view = json!(["view_channel"]);
    let group = ann.post(&format!("/servers/{id}/groups"), json!({ "name": "staff" })).await;
    let group = text(&group.ok(201)["id"]);
    let rules = format!("/servers/{id}/groups/{group}/overrides");
    ann.put(&format!("{rules}/{base}"), json!({ "deny": view })).await.ok(204);
    ann.put(&format!("{rules}/{staff}"), json!({ "allow": view })).await.ok(204);
    ann.put(&format!("{rules}/members/{}", cat.id), json!({ "allow": view })).await.ok(204);
    ann.put(&format!("{rules}/members/{}", eve.id), json!({ "deny": view })).await.ok(204);
    let body = json!({ "name": "plans", "kind": "text", "group_id": group, "follows_group": true });
    let closed = ann.post(&format!("/servers/{id}/channels"), body).await.ok(201);
    let closed = text(&closed["id"]);
    // A timeout hides nothing.
    let timeout = format!("/servers/{id}/timeouts/{}", bob.id);
    ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);

    let mut everybody: Vec<_> = people.iter().collect();
    everybody.push(&ann);
    for (channel, count) in [(&open, 6), (&closed, 4)] {
        let path = format!("/channels/{channel}/people");
        let listed = ann.get(&path).await.ok(200);
        assert_eq!(listed.as_array().unwrap().len(), count);
        for person in &everybody {
            // The list and the way in to the messages must always agree.
            let sees = listed.as_array().unwrap().contains(&json!(person.id));
            person.get(&format!("/channels/{channel}/messages")).await.ok(if sees {
                200
            } else {
                404
            });
            person.get(&path).await.ok(if sees { 200 } else { 404 });
        }
    }
    assert!(
        !ann.get(&format!("/channels/{closed}/people")).await.ok(200).to_string().contains(&dan.id)
    );
    let bob_leaves = format!("/servers/{id}/members/{}", bob.id);
    bob.delete(&bob_leaves).await.ok(204);
    let left = ann.get(&format!("/channels/{closed}/people")).await.ok(200);
    assert_eq!(left.as_array().unwrap().len(), 3);
}

#[sqlx::test]
async fn an_administrator_who_is_not_the_owner_makes_channels(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let channels = format!("/servers/{id}/channels");
    let lounge = json!({ "name": "Raids", "kind": "voice" });
    bob.post(&channels, lounge.clone()).await.ok(403);

    ann.give_role(&id, &bob, json!(["administrator"])).await;
    // The app offers it to whoever has this.
    let held = bob.get(&format!("/servers/{id}")).await.ok(200)["permissions"].clone();
    assert!(held.as_array().unwrap().contains(&json!("manage_channels")));
    bob.post(&channels, lounge).await.ok(201);
    let group = bob.post(&format!("/servers/{id}/groups"), json!({ "name": "Staff" })).await;
    let group = group.ok(201);
    let notes = json!({ "name": "notes", "kind": "text", "group_id": group["id"] });
    bob.post(&channels, notes).await.ok(201);
}
