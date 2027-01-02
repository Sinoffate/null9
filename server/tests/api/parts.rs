//! Each permission that can be given by itself does what it says, and nothing else does it.

use std::sync::atomic::{AtomicU32, Ordering};

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, TestServer, text},
    emoji,
    permissions::claims,
    planned, themes,
};

/// What these do shows only in a call, so the tests of calls look at them.
const TESTED_IN_CALLS: [&str; 2] = ["join_full_channels", "record_calls"];

/// What it takes besides, to get as far as the permission.
fn needed_with(permission: &str) -> &'static [&'static str] {
    match permission {
        "manage_invites" => &["create_invites"],
        "share_themes" | "attach_files" => &["send_messages"],
        "share_screen" | "use_camera" | "invite_guests" => &["connect"],
        "start_streams" => &["connect", "share_screen"],
        "share_sound" => &["connect", "speak", "share_screen"],
        _ => &[],
    }
}

struct Scene {
    server: TestServer,
    ann: Client,
    /// Someone without a role, whom others act on.
    dan: Client,
    /// Not a member.
    eve: Client,
    id: String,
    text: String,
    voice: String,
    everyone: String,
    /// A role that allows nothing, below all the others.
    plain: String,
    count: AtomicU32,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let voice = ann.voice_channel(&id).await;
        let dan = server.join(&ann, &id, "dan").await;
        let eve = server.admin("eve").await;
        let details = ann.get(&format!("/servers/{id}")).await.ok(200);
        let everyone = text(&details["roles"][0]["id"]);
        let body = json!({ "permissions": ["view_channel"], "knows_parts": true });
        ann.patch(&format!("/servers/{id}/roles/{everyone}"), body).await.ok(200);
        let body = json!({ "name": "Plain" });
        let plain = text(&ann.post(&format!("/servers/{id}/roles"), body).await.ok(201)["id"]);
        Self {
            server,
            ann,
            dan,
            eve,
            id,
            text: channel,
            voice,
            everyone,
            plain,
            count: AtomicU32::new(1),
        }
    }

    /// Gives someone a role that allows this, above the plain one.
    async fn allow(&self, who: &Client, permissions: &[&str]) -> String {
        let roles = format!("/servers/{}/roles", self.id);
        let body = json!({ "name": "R", "permissions": permissions, "knows_parts": true });
        let role = text(&self.ann.post(&roles, body).await.ok(201)["id"]);
        self.ann.patch(&format!("{roles}/{role}"), json!({ "position": 2 })).await.ok(200);
        let held = format!("/servers/{}/members/{}/roles/{role}", self.id, who.id);
        self.ann.put(&held, Value::Null).await.ok(204);
        format!("{roles}/{role}")
    }

    async fn new_channel(&self) -> String {
        let body = json!({ "name": "new", "kind": "voice" });
        let made = self.ann.post(&format!("/servers/{}/channels", self.id), body).await.ok(201);
        text(&made["id"])
    }

    /// Whether `who` can do what this permission is for. Leaves things so that the next
    /// person can do it too.
    async fn can(&self, who: &Client, permission: &str) -> bool {
        let Self { ann, dan, eve, id, text: channel, voice, .. } = self;
        let server = format!("/servers/{id}");
        // Another one each time, so that every request changes something.
        let number = self.count.fetch_add(1, Ordering::Relaxed);
        let reply = match permission {
            "view_channel" => who.get(&format!("/channels/{channel}/messages")).await,
            "manage_server" => who.patch(&server, json!({ "name": format!("n{number}") })).await,
            "limit_shares" => {
                let limits = json!({ "max_fps": 30 + number });
                let one = who.patch(&server, json!({ "screen_limits": limits })).await;
                let most = json!({ "max_viewers": number % 90 });
                let other = who.patch(&server, most).await;
                let cameras = json!({ "camera_limits": { "max_cameras": number % 25 } });
                let last = who.patch(&server, cameras).await;
                assert_eq!((one.status, one.status), (other.status, last.status));
                one
            }
            "switch_recording" => {
                let now = ann.get(&server).await.ok(200)["recording_allowed"] == true;
                who.patch(&server, json!({ "recording_allowed": !now })).await
            }
            "set_away_channel" => {
                let away = json!({ "channel_id": voice, "minutes": 5 + number });
                who.patch(&server, json!({ "away": away })).await
            }
            // Dan is not online, which only someone who may poke is told.
            "poke" => who.post(&format!("{server}/members/{}/poke", dan.id), json!({})).await,
            "make_events" => planned::make(who, id, planned::plan(voice, "x", 1)).await,
            // She is no member, which only someone who may open one gets to hear.
            "open_incidents" => {
                let body = json!({ "line": "x", "role_id": self.plain, "in_charge": eve.id,
                    "nonce": Uuid::new_v4() });
                who.post(&format!("{server}/incidents"), body).await
            }
            "create_invites" => who.post(&format!("{server}/invites"), json!({})).await,
            "manage_invites" => {
                let made = ann.post(&format!("{server}/invites"), json!({})).await.ok(201);
                let listed = who.get(&format!("{server}/invites")).await.ok(200);
                let path = format!("{server}/invites/{}", text(&made["id"]));
                let deleted = who.delete(&path).await.status == 204;
                assert_eq!(listed.to_string().contains(&text(&made["id"])), deleted);
                return deleted;
            }
            "invite_guests" => {
                let path = format!("/channels/{voice}/guest-passes");
                let made = who.post(&path, json!({})).await;
                // Those with `manage_invites` see the passes too, and make none.
                if made.status == 201 {
                    who.get(&path).await.ok(200);
                }
                made
            }
            "save_copies" => {
                let path = format!("/channels/{channel}/copy");
                let told = who.post(&path, json!({ "nonce": Uuid::new_v4() })).await;
                assert_eq!(who.get(&path).await.status == 200, told.status == 201);
                told
            }
            "manage_roles" => {
                let made = who.post(&format!("{server}/roles"), json!({ "name": "x" })).await;
                if let Some(role) = made.body["id"].as_str() {
                    ann.delete(&format!("{server}/roles/{role}")).await.ok(204);
                }
                made
            }
            "give_roles" => {
                let path = format!("{server}/members/{}/roles/{}", dan.id, self.plain);
                let given = who.put(&path, Value::Null).await;
                assert_eq!(who.delete(&path).await.status, given.status);
                given
            }
            "change_channel_permissions" => {
                let all = format!("/channels/{channel}/overrides");
                let body = json!({ "allow": ["view_channel"] });
                let set = who.put(&format!("{all}/{}", self.plain), body).await;
                assert_eq!(who.get(&all).await.status == 200, set.status == 204);
                set
            }
            "explain_access" => {
                let preview = format!("{server}/preview?user_id={}", dan.id);
                let why = who.get(&format!("/channels/{channel}/access/{}", dan.id)).await;
                assert_eq!(who.get(&preview).await.status, why.status);
                why
            }
            "manage_channels" => {
                let body = json!({ "topic": format!("t{number}") });
                who.patch(&format!("/channels/{channel}"), body).await
            }
            "make_channels" => {
                let body = json!({ "name": "x", "kind": "text" });
                who.post(&format!("{server}/channels"), body).await
            }
            "delete_channels" => {
                who.delete(&format!("/channels/{}", self.new_channel().await)).await
            }
            "arrange_channels" => {
                let first = json!({ "after": null });
                let placed = who.patch(&format!("/channels/{channel}"), first).await;
                let group = who.post(&format!("{server}/groups"), json!({ "name": "g" })).await;
                let gap = json!({ "style": "gap", "kind": "voice" });
                let gap = who.post(&format!("{server}/spacers"), gap).await;
                assert_eq!(group.status, gap.status);
                assert_eq!(placed.status == 204, group.status == 201);
                placed
            }
            "change_channel_sound" => {
                let sound = json!({ "mode": "voice", "kbps": 100 + number % 100 });
                who.patch(&format!("/channels/{voice}"), json!({ "sound": sound })).await
            }
            "make_temporary_channels" => {
                let group = ann.post(&format!("{server}/groups"), json!({ "name": "g" })).await;
                let body = json!({ "name": "x", "kind": "voice", "temporary": {},
                    "group_id": group.ok(201)["id"] });
                who.post(&format!("{server}/channels"), body).await
            }
            "kick_members" => {
                // She is no member, which only someone who may do it learns.
                return who.delete(&format!("{server}/members/{}", eve.id)).await.status == 404;
            }
            "ban_members" => {
                let path = format!("{server}/bans/{}", eve.id);
                let banned = who.put(&path, json!({})).await;
                ann.delete(&path).await;
                banned
            }
            "restart_game_servers" => {
                // There is none, which only someone who may do it learns.
                let path = format!("{server}/game-servers/none/restart");
                return who.post(&path, Value::Null).await.status == 404;
            }
            "view_bans" => who.get(&format!("{server}/bans")).await,
            "undo_bans" => {
                let path = format!("{server}/bans/{}", eve.id);
                ann.put(&path, json!({})).await.ok(204);
                who.delete(&path).await
            }
            "time_out_members" => {
                let path = format!("{server}/timeouts/{}", dan.id);
                let given = who.put(&path, json!({ "minutes": 5 })).await;
                ann.delete(&path).await;
                given
            }
            "handle_reports" => who.get(&format!("{server}/reports")).await,
            "give_badges" => {
                let badges = format!("{server}/badges");
                let body = json!({ "emoji": "🧭", "name": format!("b{number}") });
                let made = who.post(&badges, body.clone()).await;
                let badge = match made.status {
                    201 => text(&made.body["id"]),
                    _ => text(&ann.post(&badges, body).await.ok(201)["id"]),
                };
                let path = format!("{badges}/{badge}");
                let theirs = format!("{server}/members/{}/badges", dan.id);
                let given = who.put(&format!("{theirs}/{badge}"), json!({ "reason": "x" })).await;
                let may = made.status == 201;
                assert_eq!(given.status == 204, may);
                assert_eq!(who.get(&badges).await.status == 200, may);
                assert_eq!(who.get(&format!("{path}/people")).await.status == 200, may);
                assert_eq!(who.get(&theirs).await.ok(200).get("given_before").is_some(), may);
                assert_eq!(who.delete(&format!("{theirs}/{badge}")).await.status == 204, may);
                assert_eq!(who.patch(&path, json!({})).await.status == 409, may);
                assert_eq!(who.delete(&path).await.status == 204, may);
                made
            }
            "let_in_members" => {
                let waits = "INSERT INTO newcomers
                         (server_id, user_id, skips_approval, asked_at, expires_at)
                     VALUES ($1, $2, false, now(), now() + interval '1 day')
                     ON CONFLICT (server_id, user_id) DO UPDATE SET refused_at = NULL";
                sqlx::query(waits)
                    .bind(self.id.parse::<Uuid>().unwrap())
                    .bind(self.eve.id.parse::<Uuid>().unwrap())
                    .execute(&self.server.db)
                    .await
                    .unwrap();
                let list = format!("{server}/newcomers");
                let seen = who.get(&list).await;
                let refused = who.delete(&format!("{list}/{}", self.eve.id)).await;
                assert_eq!(refused.status == 204, seen.status == 200);
                seen
            }
            "lock_down" => {
                let path = format!("{server}/lockdown");
                let started = who.post(&path, json!({ "minutes": 5 })).await;
                assert_eq!(who.delete(&path).await.status == 204, started.status == 201);
                assert_eq!(
                    who.get(&format!("{server}/joined-lately")).await.status == 200,
                    started.status == 201
                );
                started
            }
            "view_log" => who.get(&format!("{server}/log")).await,
            "mute_members" | "take_out_members" => {
                let what = if permission == "mute_members" { "mute" } else { "removal" };
                let path = format!("/channels/{voice}/call/members/{}/{what}", dan.id);
                let set = who.put(&path, Value::Null).await;
                assert_eq!(who.delete(&path).await.status, set.status);
                set
            }
            "move_members" => {
                let to = json!({ "channel_id": self.new_channel().await });
                let connect = json!({ "allow": ["connect"] });
                let there =
                    format!("/channels/{}/overrides/{}", text(&to["channel_id"]), self.everyone);
                ann.put(&there, connect).await.ok(204);
                who.post(&format!("/channels/{voice}/call/members/{}/move", dan.id), to).await
            }
            "turn_off_join_sounds" => {
                let path = format!("{server}/members/{}/join-sound/off", dan.id);
                let off = who.put(&path, Value::Null).await;
                assert_eq!(who.delete(&path).await.status, off.status);
                off
            }
            "turn_off_banners" => {
                let path = format!("{server}/members/{}/banner/off", dan.id);
                let off = who.put(&path, Value::Null).await;
                assert_eq!(who.delete(&path).await.status, off.status);
                off
            }
            "use_join_sound" => {
                let sound = text(&who.set_join_sound(vec![1, 2]).await.ok(200)["join_sound"]);
                let members = dan.get(&format!("{server}/members")).await.ok(200);
                let mut members = members.as_array().unwrap().iter();
                let seen =
                    members.find(|m| m["id"] == json!(who.id)).unwrap()["join_sound"] == sound;
                let path = format!("/join-sounds/{sound}");
                let loaded = dan.raw(reqwest::Method::GET, &path).send().await.unwrap().status();
                assert_eq!(loaded == 200, seen);
                return seen;
            }
            "send_messages" => who.post_message(channel, json!({ "body": "hi" })).await,
            "manage_messages" => {
                let message = text(&ann.say(channel, "hi").await["id"]);
                who.delete(&format!("/messages/{message}")).await
            }
            "pin_messages" => {
                let message = text(&ann.say(channel, "hi").await["id"]);
                let path = format!("/messages/{message}/pin");
                let set = who.put(&path, Value::Null).await;
                assert_eq!(who.delete(&path).await.status, set.status);
                set
            }
            "add_reactions" | "remove_reactions" => {
                let message = text(&ann.say(channel, "hi").await["id"]);
                let path = format!("/messages/{message}/reactions");
                let mut body = json!({ "emoji": "👍", "reacted": true });
                if permission == "remove_reactions" {
                    ann.put(&path, body).await.ok(200);
                    body = json!({ "emoji": "👍", "reacted": false, "user_id": ann.id });
                }
                who.put(&path, body).await
            }
            "edit_welcome" => {
                let message = json!({ "heading": format!("h{number}") });
                let said = who.put(&format!("{server}/daily-message"), message).await;
                let page = json!({ "is_on": false, "text": "", "channel_ids": [] });
                assert_eq!(who.put(&format!("{server}/welcome"), page).await.status, said.status);
                let none = json!({ "has_rules": false, "needs_approval": false });
                let checks = who.put(&format!("{server}/newcomer-checks"), none).await;
                assert_eq!(checks.status == 204, said.status < 300);
                said
            }
            "manage_emoji" => emoji::send(who, id, &format!("e{number}"), &emoji::image(9)).await,
            "edit_shelf" => {
                who.post(&format!("{server}/shelf/games"), json!({ "name": "x" })).await
            }
            "attach_files" => {
                let file = json!({ "name": "a.txt", "size": 1, "type": "text/plain" });
                who.post(&format!("/channels/{channel}/files"), file).await
            }
            "share_themes" => themes::share(who, id, themes::theme("x").to_string()).await,
            "remove_themes" => {
                let theme = themes::share(ann, id, themes::theme("x").to_string()).await.ok(201);
                let path = format!("{server}/themes/{}", text(&theme["id"]));
                let removed = who.delete(&path).await;
                ann.delete(&path).await;
                removed
            }
            "connect" => who.post(&format!("/channels/{voice}/call"), Value::Null).await,
            "share_screen" => {
                // He is not in the call, which only someone who may share learns.
                who.post(&format!("/channels/{voice}/share"), Value::Null).await
            }
            "start_streams" => {
                let body = json!({ "title": "x", "nonce": Uuid::new_v4() });
                who.post(&format!("/channels/{voice}/streams"), body).await
            }
            "share_sound" | "use_camera" => {
                let source =
                    if permission == "use_camera" { "camera" } else { "screen_share_audio" };
                let call = who.post(&format!("/channels/{voice}/call"), Value::Null).await.ok(200);
                let sources = claims(&call)["video"]["canPublishSources"].clone();
                return sources.as_array().is_some_and(|all| all.contains(&json!(source)));
            }
            _ => panic!("say here what someone with {permission} can do"),
        };
        assert_ne!(reply.status, 404, "{permission}: {}", reply.body);
        reply.status != 403
    }
}

#[sqlx::test]
async fn each_one_is_enough_by_itself_and_no_other_replaces_it(db: PgPool) {
    try_share_of(db, 0).await;
}

/// The other half, because a server answers one person only so many requests at once.
#[sqlx::test]
async fn each_of_the_others_is_enough_by_itself_too(db: PgPool) {
    try_share_of(db, 1).await;
}

async fn try_share_of(db: PgPool, half: usize) {
    let s = Scene::start(db).await;
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_permission_parts"], true);
    assert_eq!(details["deletes_many"], true);
    let all: Vec<String> = details["permissions"].as_array().unwrap().iter().map(text).collect();
    // The other tests have these: they are about speaking, whispering and priority.
    let others = ["administrator", "speak", "whisper", "priority_speaker"];
    let only = s.server.join(&s.ann, &s.id, "only").await;
    let without = s.server.join(&s.ann, &s.id, "without").await;
    let mut tested = 0;
    for (i, permission) in all.iter().map(String::as_str).enumerate() {
        if others.contains(&permission) || TESTED_IN_CALLS.contains(&permission) {
            continue;
        }
        tested += 1;
        if i % 2 != half {
            continue;
        }
        let mut some = needed_with(permission).to_vec();
        some.push(permission);
        let mut roles = vec![s.allow(&only, &some).await];
        if permission == "view_channel" {
            let nobody = json!({ "permissions": [], "knows_parts": true });
            let base = format!("/servers/{}/roles/{}", s.id, s.everyone);
            s.ann.patch(&base, nobody).await.ok(200);
            assert!(s.can(&only, permission).await);
            let messages = without.get(&format!("/channels/{}/messages", s.text)).await;
            messages.ok(404);
            let again = json!({ "permissions": ["view_channel"], "knows_parts": true });
            s.ann.patch(&base, again).await.ok(200);
        } else {
            let rest: Vec<&str> = all
                .iter()
                .map(String::as_str)
                .filter(|other| *other != permission && *other != "administrator")
                .collect();
            roles.push(s.allow(&without, &rest).await);
            assert!(s.can(&only, permission).await, "{permission} is not enough");
            assert!(!s.can(&without, permission).await, "it works without {permission}");
        }
        for role in roles {
            s.ann.delete(&role).await.ok(204);
        }
        // Ann asks for so much that the server would slow her down.
        tokio::time::sleep(std::time::Duration::from_millis(250)).await;
    }
    assert_eq!(tested + others.len() + TESTED_IN_CALLS.len(), 61);
}

/// Following a group shows who can get in, so arranging channels is not enough for it.
#[sqlx::test]
async fn moving_a_channel_is_no_way_around_the_rule_for_following(db: PgPool) {
    let s = Scene::start(db).await;
    let body = json!({ "name": "Games" });
    let made = s.ann.post(&format!("/servers/{}/groups", s.id), body).await.ok(201);
    let group = text(&made["id"]);
    let channel = format!("/channels/{}", s.new_channel().await);
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    s.allow(&bob, &["arrange_channels", "change_channel_permissions"]).await;
    s.allow(&cat, &["arrange_channels", "change_channel_permissions", "manage_channels"]).await;

    let follow = json!({ "group_id": group, "follows_group": true });
    bob.patch(&format!("{channel}?dry_run=true"), follow.clone()).await.ok(403);
    bob.patch(&channel, follow.clone()).await.ok(403);
    bob.patch(&channel, json!({ "group_id": group })).await.ok(204);
    bob.patch(&channel, json!({ "follows_group": true })).await.ok(403);
    bob.patch(&channel, json!({ "group_id": null })).await.ok(204);

    // It takes the permission in the group as well.
    let role = json!({ "deny": ["manage_channels"], "knows_parts": true });
    let rule = format!("/servers/{}/groups/{group}/overrides/{}", s.id, s.everyone);
    s.ann.put(&rule, role).await.ok(204);
    cat.patch(&channel, follow.clone()).await.ok(403);
    s.ann.put(&rule, json!({ "knows_parts": true })).await.ok(204);
    cat.patch(&channel, follow).await.ok(204);
}
