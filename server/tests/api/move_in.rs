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
    // A mistake is found before the server is looked up and locked.
    let wrong = json!({ "from": "teamspeak", "groups": [{ "name": "" }] });
    stranger.post(&path, wrong).await.ok(400);
}

/// Someone with every permission that the request needs but one.
#[sqlx::test]
async fn it_takes_each_permission_by_itself(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let path = format!("/servers/{id}/move-in");
    let text_with = |overrides: Value| {
        json!({ "from": "discord", "rows": [
            { "channel": { "name": "x", "kind": "text", "overrides": overrides } },
        ] })
    };
    let sound = json!({ "from": "discord", "rows": [{ "channel": {
        "name": "x", "kind": "voice", "sound": { "mode": "music", "kbps": 96 },
    } }] });
    let spacer = json!({ "from": "discord", "rows": [
        { "spacer": { "style": "line", "kind": "text" } },
    ] });
    let inside = json!({ "from": "discord", "groups": [{ "name": "G", "rows": [
        { "channel": { "name": "x", "kind": "text", "overrides": [] } },
    ] }] });
    let overrides = |rules: Value| {
        let mut rules = rules;
        rules["to"] = json!("everyone");
        text_with(json!([rules]))
    };
    let role = |permissions: Value| json!({ "from": "discord", "roles": [{ "name": "R", "permissions": permissions }] });
    let everyone = |permissions: Value| json!({ "from": "discord", "everyone": permissions });
    let basics = ["view_channel", "send_messages", "connect"];
    let mut people = 0;
    for (missing, others, body) in [
        (
            "make_channels",
            vec![],
            json!({ "from": "discord", "rows": [
            { "channel": { "name": "x", "kind": "text" } },
        ] }),
        ),
        ("arrange_channels", vec![], spacer),
        ("arrange_channels", vec![], json!({ "from": "discord", "groups": [{ "name": "G" }] })),
        ("change_channel_sound", vec!["make_channels"], sound),
        (
            "change_channel_permissions",
            vec!["make_channels"],
            overrides(json!({ "deny": ["send_messages"] })),
        ),
        // A channel that does not follow its group, even without settings of its own.
        ("change_channel_permissions", vec!["make_channels", "arrange_channels"], inside),
        (
            "change_channel_permissions",
            vec!["arrange_channels"],
            json!({ "from": "discord", "groups": [
                { "name": "G", "groups": [{ "name": "H", "overrides": [] }] },
            ] }),
        ),
        ("manage_roles", vec![], role(json!([]))),
        ("manage_roles", vec![], everyone(json!(basics))),
        // Giving something takes having it.
        ("ban_members", vec!["manage_roles"], role(json!(["ban_members"]))),
        (
            "ban_members",
            vec!["manage_roles"],
            everyone(json!(["view_channel", "send_messages", "connect", "ban_members"])),
        ),
        (
            "manage_messages",
            vec!["make_channels", "change_channel_permissions"],
            overrides(json!({ "allow": ["manage_messages"] })),
        ),
        (
            "manage_messages",
            vec!["make_channels", "change_channel_permissions"],
            overrides(json!({ "deny": ["manage_messages"] })),
        ),
    ] {
        people += 1;
        let bob = server.join(&ann, &id, &format!("bob{people}")).await;
        // Ann sets this each time, because one of these replaces it.
        let give = async |permissions: Vec<&str>| {
            let body = json!({ "name": "Role", "permissions": permissions, "knows_parts": true });
            let role = ann.post(&format!("/servers/{id}/roles"), body).await.ok(201);
            let path = format!("/servers/{id}/members/{}/roles/{}", bob.id, text(&role["id"]));
            ann.put(&path, Value::Null).await.ok(204);
        };
        give([others.clone(), basics.to_vec()].concat()).await;
        let before = everything(&db).await;
        let refused = bob.post(&path, body.clone()).await;
        assert_eq!(refused.status, 403, "without {missing}: {body}");
        assert_eq!(everything(&db).await, before);
        give(vec![missing]).await;
        let made = bob.post(&path, body.clone()).await;
        assert_eq!(made.status, 201, "with {missing}: {body}");
    }
}

/// As much of everything as fits.
fn largest(overrides: usize) -> Value {
    let roles: Vec<_> = (0..99)
        .map(|n| json!({ "name": format!("Role {n}"), "permissions": ["view_channel"] }))
        .collect();
    let mut left = overrides;
    let mut some = |most: usize| -> Vec<Value> {
        let count = left.min(most);
        left -= count;
        (0..count)
            .map(|n| json!({ "to": { "role": n }, "allow": ["view_channel"], "deny": ["speak"] }))
            .collect()
    };
    let groups: Vec<_> = (0..100)
        .map(|n| {
            let mut rows: Vec<_> = (0..5)
                .map(|m| {
                    json!({ "channel": {
                        "name": format!("Channel {n} {m}"), "kind": "voice",
                        "topic": "x".repeat(250), "overrides": some(4),
                    } })
                })
                .collect();
            rows.extend(vec![json!({ "spacer": { "style": "line", "kind": "voice" } }); 2]);
            json!({ "name": format!("Group {n}"), "rows": rows })
        })
        .collect();
    json!({ "from": "teamspeak", "roles": roles, "groups": groups })
}

#[sqlx::test]
async fn the_largest_one_fits_and_a_larger_one_does_not(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let path = format!("/servers/{id}/move-in");
    let mut more = largest(2_000);
    more["groups"][0]["overrides"] = json!([{ "to": "everyone", "deny": ["speak"] }]);
    let before = everything(&db).await;
    ann.post(&path, more).await.ok(400);
    assert_eq!(everything(&db).await, before);

    let body = json!({ "name": "Large", "move_in": largest(2_000) });
    let made = ann.post("/servers", body).await.ok(201);
    assert_eq!(names(&made, "channels").len(), 500);
    let count = "SELECT count(*) FROM overrides WHERE server_id = $1::uuid";
    let count: i64 =
        sqlx::query_scalar(count).bind(text(&made["id"])).fetch_one(&db).await.unwrap();
    assert_eq!(count, 2_000);
}

/// The app's own tests check that it writes this file, from the answers of a real server.
#[sqlx::test]
async fn it_takes_what_the_app_sends(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let from_app: Value =
        serde_json::from_str(include_str!("files/move_in_from_app.json")).unwrap();
    // Without this, the app takes it for an older server and offers nothing.
    assert_eq!(ann.get("/me").await.ok(200)["moves_in"], true);
    let body = json!({ "name": "Old home", "move_in": from_app });
    let made = ann.post("/servers", body).await.ok(201);
    let made = details(&ann, &text(&made["id"])).await;
    assert_eq!(names(&made, "roles").len(), 4);
    assert_eq!(names(&made, "groups"), ["Games"]);
    assert_eq!(names(&made, "channels").len(), 9);
}

/// What someone new with this role, or with none, may do in each channel that they see.
async fn seen_with(s: &TestServer, ann: &Client, id: &str, role: &str) -> Vec<(String, Value)> {
    let which = text(&details(ann, id).await["name"]);
    let person = s.join(ann, id, &format!("{which}_{}", role.to_lowercase())).await;
    if !role.is_empty() {
        let role = text(&named(&details(ann, id).await, "roles", role)["id"]);
        let path = format!("/servers/{id}/members/{}/roles/{role}", person.id);
        ann.put(&path, Value::Null).await.ok(204);
    }
    let seen = details(&person, id).await;
    let channels = seen["channels"].as_array().unwrap().iter();
    let mut channels: Vec<_> =
        channels.map(|one| (text(&one["name"]), one["permissions"].clone())).collect();
    channels.sort_by(|a, b| a.0.cmp(&b.0));
    channels
}

/// The app's own tests check that it writes this file.
fn ready_made(which: &str) -> Value {
    let all: Value = serde_json::from_str(include_str!("files/ready_made_from_app.json")).unwrap();
    all[which].clone()
}

#[sqlx::test]
async fn a_ready_made_server_says_so_in_the_log(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    assert_eq!(ann.get("/me").await.ok(200)["moves_in_ready_made"], true);
    let move_in = json!({ "from": "ready_made", "rows": [] });
    let made = ann.post("/servers", json!({ "name": "New", "move_in": move_in })).await.ok(201);
    let path = format!("/servers/{}/log?action=moved_in", text(&made["id"]));
    let log = ann.get(&path).await.ok(200);
    assert_eq!(log["entries"][0]["details"], json!({ "from": "ready_made" }));
}

#[sqlx::test]
async fn each_ready_made_server_opens_only_what_it_says(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let make = async |which: &str| {
        let body = json!({ "name": which, "move_in": ready_made(which) });
        let made = ann.post("/servers", body).await.ok(201);
        for role in made["roles"].as_array().unwrap() {
            let holds = role["permissions"].as_array().unwrap();
            for never in [
                "administrator",
                "manage_roles",
                "give_roles",
                "manage_server",
                "ban_members",
                "kick_members",
                "delete_channels",
            ] {
                assert!(!holds.contains(&json!(never)), "{which}: {} can {never}", role["name"]);
            }
        }
        made
    };
    let writes = json!(["view_channel", "send_messages", "add_reactions"]);
    let all_with = |names: &[&str], permissions: &Value| -> Vec<(String, Value)> {
        names.iter().map(|name| ((*name).to_owned(), permissions.clone())).collect()
    };

    let made = make("gaming").await;
    assert_eq!(names(&made, "roles"), ["Moderator", "Member", "everyone"]);
    let id = text(&made["id"]);
    let channels = ["Away", "Play 1", "Play 2", "chat", "clips", "looking for players", "welcome"];
    assert_eq!(seen_with(&server, &ann, &id, "").await, all_with(&channels, &writes));
    let member = seen_with(&server, &ann, &id, "Member").await;
    assert_eq!(member.len(), channels.len());
    assert!(member[0].1.as_array().unwrap().contains(&json!("speak")));

    let made = make("project").await;
    assert_eq!(names(&made, "roles"), ["Lead", "Member", "Visitor", "everyone"]);
    let id = text(&made["id"]);
    // Someone without a role gets no further than a visitor.
    for role in ["Visitor", ""] {
        let seen = seen_with(&server, &ann, &id, role).await;
        assert_eq!(seen, all_with(&["chat", "questions", "welcome"], &writes), "{role}");
    }
    for role in ["Lead", "Member"] {
        assert_eq!(seen_with(&server, &ann, &id, role).await.len(), 7, "{role}");
    }

    let made = make("family").await;
    assert_eq!(names(&made, "roles"), ["Parent", "Child", "everyone"]);
    let id = text(&made["id"]);
    let channels = ["Living room", "chat", "photos", "shopping"];
    assert_eq!(seen_with(&server, &ann, &id, "").await, all_with(&channels, &writes));
    let child = json!([
        "view_channel",
        "send_messages",
        "connect",
        "speak",
        "attach_files",
        "add_reactions",
    ]);
    assert_eq!(seen_with(&server, &ann, &id, "Child").await, all_with(&channels, &child));

    let made = make("empty").await;
    assert_eq!(names(&made, "roles"), ["everyone"]);
    let mut channels = names(&made, "channels");
    channels.sort();
    assert_eq!(channels, ["Lounge", "general"]);
}

#[sqlx::test]
async fn it_follows_the_rules_for_always_and_never(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let path = format!("/servers/{id}/move-in");
    let everyone = async || {
        let details = details(&ann, &id).await;
        named(&details, "roles", "everyone").clone()
    };
    let role_path = format!("/servers/{id}/roles/{}", text(&everyone().await["id"]));
    let says = json!({
        "permissions": ["view_channel", "send_messages"], "knows_parts": true,
        "always": ["view_channel"], "never": ["record_calls"],
    });
    ann.patch(&role_path, says).await.ok(200);

    // A role that moves in can't say either.
    for word in ["always", "never"] {
        let role = json!({ "name": "R", "permissions": ["speak"], word: ["speak"] });
        ann.post(&path, json!({ "from": "discord", "roles": [role] })).await.ok(400);
    }
    let role = json!({ "name": "R", "permissions": ["speak"] });
    ann.post(&path, json!({ "from": "discord", "roles": [role] })).await.ok(201);
    let moved = details(&ann, &id).await;
    let moved = named(&moved, "roles", "R");
    assert_eq!((&moved["always"], &moved["never"]), (&json!([]), &json!([])));

    // Someone who may manage roles, but is no administrator.
    let bob = server.join(&ann, &id, "bob").await;
    let holds = ["manage_roles", "view_channel", "send_messages", "record_calls"];
    ann.give_role(&id, &bob, json!(holds)).await;
    let before = everything(&db).await;
    let wanted = |permissions: Value| json!({ "from": "discord", "everyone": permissions });
    // It would end what is always allowed.
    bob.post(&path, wanted(json!(["send_messages"]))).await.ok(403);
    // It would lift a "never", which counts for Bob too.
    let lifts = wanted(json!(["view_channel", "record_calls"]));
    bob.post(&path, lifts.clone()).await.ok(403);
    assert_eq!(everything(&db).await, before);
    bob.post(&path, wanted(json!(["view_channel"]))).await.ok(201);
    let now = everyone().await;
    assert_eq!(now["always"], json!(["view_channel"]));
    assert_eq!(now["never"], json!(["record_calls"]));

    ann.post(&path, lifts).await.ok(201);
    assert_eq!(everyone().await["never"], json!([]));
    let log = ann.get(&format!("/servers/{id}/log?action=role_updated")).await.ok(200);
    let change = json!({ "from": ["record_calls"], "to": [] });
    assert_eq!(log["entries"][0]["details"]["never"], change);
}

/// Permissions that are newer than the app come only from someone who picks them here.
#[sqlx::test]
async fn it_gives_nothing_that_was_not_sent(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    // These were split or joined by others later. An older app that sends them gets the parts.
    let broad = json!(["manage_server", "manage_channels", "manage_messages", "manage_roles"]);
    let body = json!({
        "from": "discord", "everyone": ["view_channel"],
        "roles": [{ "name": "Mods", "permissions": broad }],
    });
    let made = ann.post("/servers", json!({ "name": "New", "move_in": body })).await.ok(201);
    let set = |role: &str| {
        let list = named(&made, "roles", role)["permissions"].as_array().unwrap().clone();
        list.iter().map(|p| text(p).to_owned()).collect::<std::collections::BTreeSet<_>>()
    };
    let sent = broad.as_array().unwrap().iter().map(|p| text(p).to_owned()).collect();
    assert_eq!(set("Mods"), sent);
    assert_eq!(set("everyone"), ["view_channel".to_owned()].into());
}

#[sqlx::test]
async fn a_whole_server_moves_into_one_group(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    assert_eq!(ann.get("/me").await.ok(200)["moves_in_inner_groups"], true);
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let path = format!("/servers/{id}/move-in");
    let hidden = json!([{ "to": "everyone", "deny": ["view_channel"] }]);
    let channel = |name: &str| json!([{ "channel": { "name": name, "kind": "text" } }]);
    let body = json!({ "from": "discord", "groups": [{
        "name": "Discord", "rows": channel("loose"),
        "overrides": [{ "to": "everyone", "deny": ["send_messages"] }],
        "groups": [
            { "name": "Follows", "rows": channel("quiet") },
            { "name": "Open", "overrides": [], "rows": channel("loud") },
            { "name": "Closed", "overrides": hidden, "rows": channel("secret") },
        ],
    }] });
    ann.post(&path, body).await.ok(201);

    let all = details(&ann, &id).await;
    assert_eq!(names(&all, "groups"), ["Discord", "Follows", "Open", "Closed"]);
    let outer = named(&all, "groups", "Discord");
    assert_eq!(outer["parent_id"], Value::Null);
    for (name, follows) in [("Follows", true), ("Open", false), ("Closed", false)] {
        let inner = named(&all, "groups", name);
        assert_eq!(inner["parent_id"], outer["id"], "{name}");
        assert_eq!(inner["follows_parent"], follows, "{name}");
    }
    let seen = details(&bob, &id).await;
    let writes = |name: &str| {
        let held = named(&seen, "channels", name)["permissions"].as_array().unwrap();
        held.contains(&json!("send_messages"))
    };
    assert_eq!([writes("loose"), writes("quiet"), writes("loud")], [false, false, true]);
    assert!(!names(&seen, "channels").contains(&"secret".into()));

    // They count like all others, and a mistake inside undoes everything.
    let before = everything(&db).await;
    let inner =
        |groups: Value| json!({ "from": "discord", "groups": [{ "name": "D", "groups": groups }] });
    ann.post(&path, inner(vec![json!({ "name": "x" }); 96].into())).await.ok(409);
    ann.post(&path, inner(json!([{ "name": "" }]))).await.ok(400);
    ann.post(&path, inner(json!([{ "name": "x", "groups": [] }]))).await.ok(400);
    let twice = json!([{ "to": "everyone" }, { "to": "everyone" }]);
    let body = inner(json!([{ "name": "x", "overrides": twice }]));
    ann.post(&path, body).await.ok(400);
    assert_eq!(everything(&db).await, before);
}
