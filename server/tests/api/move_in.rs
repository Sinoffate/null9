//! Moving in from Discord or TeamSpeak: everything at once, or nothing.

use crate::common::{Client, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;

fn whole() -> Value {
    json!({
        "from": "discord",
        "everyone": ["view_channel", "send_messages", "connect"],
        "roles": [
            { "name": "Mods", "permissions": ["kick_members"], "color": "#ff0000" },
            { "name": "Raiders" },
        ],
        "rows": [
            { "channel": { "name": "welcome", "kind": "text", "topic": "Say hi" } },
            { "spacer": { "style": "heading", "kind": "text", "text": "Games" } },
            { "channel": { "name": "loot", "kind": "text", "overrides": [
                { "to": "everyone", "deny": ["send_messages"] },
                { "to": { "role": 0 }, "allow": ["send_messages"] },
            ] } },
        ],
        "groups": [
            {
                "name": "Raids",
                "overrides": [
                    { "to": "everyone", "deny": ["view_channel"] },
                    { "to": { "role": 1 }, "allow": ["view_channel"] },
                ],
                "rows": [
                    { "channel": { "name": "Raid 1", "kind": "voice",
                        "sound": { "mode": "music", "kbps": 128 } } },
                    { "channel": { "name": "raid-results", "kind": "text", "overrides": [] } },
                ],
            },
            { "name": "Empty" },
        ],
    })
}

async fn details(client: &Client, id: &str) -> Value {
    client.get(&format!("/servers/{id}")).await.ok(200)
}

/// The names in a list, in order.
fn names(details: &Value, list: &str) -> Vec<String> {
    details[list].as_array().unwrap().iter().map(|item| text(&item["name"])).collect()
}

fn named<'a>(details: &'a Value, list: &str, name: &str) -> &'a Value {
    details[list].as_array().unwrap().iter().find(|item| item["name"] == name).unwrap()
}

/// All that `move_in` can change, to compare before and after.
async fn everything(db: &PgPool) -> Vec<i64> {
    let mut counts = Vec::new();
    for table in ["roles", "channels", "channel_groups", "spacers", "overrides", "log", "events"] {
        let count = sqlx::AssertSqlSafe(format!("SELECT count(*) FROM {table}"));
        counts.push(sqlx::query_scalar(count).fetch_one(db).await.unwrap());
    }
    let sum = "SELECT sum(permissions + position)::bigint FROM roles";
    counts.push(sqlx::query_scalar(sum).fetch_one(db).await.unwrap());
    counts
}

#[sqlx::test]
async fn a_group_moves_into_a_server_that_exists(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let old = ann.give_role(&id, &bob, json!(["create_invites"])).await;

    let made = ann.post(&format!("/servers/{id}/move-in"), whole()).await.ok(201);
    let all = details(&ann, &id).await;
    // What was there stays, and the new roles come below the old ones.
    assert_eq!(names(&all, "roles"), ["Role", "Mods", "Raiders", "everyone"]);
    assert_eq!(all["roles"][0]["id"], json!(old));
    assert_eq!(made["roles"], json!([all["roles"][1]["id"], all["roles"][2]["id"]]));
    assert_eq!(all["roles"][1]["permissions"], json!(["kick_members"]));
    assert_eq!(all["roles"][1]["color"], "#ff0000");
    assert_eq!(all["roles"][3]["permissions"], json!(["view_channel", "send_messages", "connect"]));
    assert_eq!(names(&all, "groups"), ["Raids", "Empty"]);
    assert_eq!(named(&all, "channels", "Raid 1")["sound"], json!({ "mode": "music", "kbps": 128 }));
    assert_eq!(named(&all, "channels", "Raid 1")["follows_group"], true);
    assert_eq!(named(&all, "channels", "raid-results")["follows_group"], false);
    assert_eq!(named(&all, "channels", "welcome")["topic"], "Say hi");

    // The heading stands between the two channels, after those that were there.
    let place = |list, name| named(&all, list, name)["position"].as_i64().unwrap();
    let heading = all["spacers"][0]["position"].as_i64().unwrap();
    assert!(place("channels", "general") < place("channels", "welcome"));
    assert!(place("channels", "welcome") < heading);
    assert!(heading < place("channels", "loot"));

    // Bob has no role from there: one group is closed to him, and one channel in it is not.
    let seen = details(&bob, &id).await;
    let mut channels = names(&seen, "channels");
    channels.sort();
    assert_eq!(channels, ["Lounge", "general", "loot", "raid-results", "welcome"]);
    let loot = named(&seen, "channels", "loot")["permissions"].clone();
    assert_eq!(loot, json!(["create_invites", "view_channel", "connect"]));

    let log = ann.get(&format!("/servers/{id}/log?action=moved_in")).await.ok(200);
    assert_eq!(log["entries"][0]["details"], json!({ "from": "discord" }));
    assert_eq!(log["entries"][0]["actor_id"], json!(ann.id));
}

#[sqlx::test]
async fn a_new_server_starts_with_what_moves_in(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let made = ann.post("/servers", json!({ "name": "New", "move_in": whole() })).await.ok(201);
    // Without the two channels that other new servers have.
    let mut channels = names(&made, "channels");
    channels.sort();
    assert_eq!(channels, ["Raid 1", "loot", "raid-results", "welcome"]);
    assert_eq!(names(&made, "roles"), ["Mods", "Raiders", "everyone"]);

    let mut bad = whole();
    bad["groups"][1]["name"] = json!("");
    ann.post("/servers", json!({ "name": "Bad", "move_in": bad })).await.ok(400);
    assert_eq!(ann.get("/servers").await.ok(200).as_array().unwrap().len(), 1);
}

#[sqlx::test]
async fn one_mistake_and_nothing_is_made(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let mut people = 0;
    let last = |change: &dyn Fn(&mut Value)| {
        let mut body = whole();
        change(&mut body);
        body
    };
    let channel = |value: Value| last(&|b| b["groups"][1]["rows"] = json!([{ "channel": value }]));
    let to = |to: Value| {
        channel(json!({ "name": "x", "kind": "text", "overrides": [{ "to": to, "deny": [] }] }))
    };
    for (body, status) in [
        (last(&|b| b["roles"][1]["permissions"] = json!(["administrator"])), 400),
        (last(&|b| b["everyone"] = json!(["administrator"])), 400),
        (last(&|b| b["roles"][1]["name"] = json!("a\u{202e}b")), 400),
        (last(&|b| b["roles"][1]["name"] = json!("a".repeat(41))), 400),
        (channel(json!({ "name": "a".repeat(61), "kind": "text" })), 400),
        (channel(json!({ "name": "x", "kind": "text", "topic": "a".repeat(251) })), 400),
        (
            channel(
                json!({ "name": "x", "kind": "text", "sound": { "mode": "voice", "kbps": 64 } }),
            ),
            400,
        ),
        (to(json!({ "role": 2 })), 400),
        // Kicking is not something for a single channel.
        (
            channel(json!({ "name": "x", "kind": "text",
                "overrides": [{ "to": "everyone", "allow": ["kick_members"] }] })),
            400,
        ),
        // The second would replace the first.
        (
            channel(json!({ "name": "x", "kind": "text", "overrides": [
                { "to": "everyone", "deny": ["view_channel"] },
                { "to": "everyone", "allow": ["speak"] },
            ] })),
            400,
        ),
        (
            last(&|b| {
                b["groups"][1]["rows"] =
                    vec![json!({ "channel": { "name": "x", "kind": "text" } }); 500].into()
            }),
            409,
        ),
        (last(&|b| b["roles"] = vec![json!({ "name": "x" }); 101].into()), 409),
    ] {
        // Someone else each time, because one person can only do this a few times.
        people += 1;
        let person = server.join(&ann, &id, &format!("person{people}")).await;
        ann.give_role(&id, &person, json!(["administrator"])).await;
        let before = everything(&db).await;
        person.post(&format!("/servers/{id}/move-in"), body).await.ok(status);
        assert_eq!(everything(&db).await, before);
    }
}

#[sqlx::test]
async fn it_takes_the_permissions_for_all_of_it(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let path = format!("/servers/{id}/move-in");
    let bob = server.join(&ann, &id, "bob").await;
    let channel = json!([{ "channel": { "name": "x", "kind": "text" } }]);
    let only_channel = json!({ "from": "teamspeak", "rows": channel });
    bob.post(&path, only_channel.clone()).await.ok(403);

    let give = async |permissions: Value| {
        let body = json!({ "name": "Role", "permissions": permissions, "knows_parts": true });
        let role = ann.post(&format!("/servers/{id}/roles"), body).await.ok(201);
        let path = format!("/servers/{id}/members/{}/roles/{}", bob.id, text(&role["id"]));
        ann.put(&path, Value::Null).await.ok(204);
    };
    give(json!(["make_channels"])).await;
    bob.post(&path, only_channel).await.ok(201);
    let group = json!({ "from": "teamspeak", "groups": [{ "name": "G", "rows": channel }] });
    bob.post(&path, group.clone()).await.ok(403);

    give(json!(["arrange_channels", "manage_roles"])).await;
    bob.post(&path, group).await.ok(201);
    // Nobody can give a role what they can't do.
    let role =
        json!({ "from": "teamspeak", "roles": [{ "name": "R", "permissions": ["ban_members"] }] });
    bob.post(&path, role).await.ok(403);
    assert_eq!(names(&details(&ann, &id).await, "roles").len(), 3);

    let stranger = server.admin("cat").await;
    stranger.post(&path, json!({ "from": "teamspeak" })).await.ok(404);
}
