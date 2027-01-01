//! Roles that someone holds in one channel or group only.

use crate::{
    common::{Client, Reply, TestServer, text},
    presence::{Media, device},
};
use serde_json::{Value, json};
use sqlx::PgPool;

struct Scene {
    server: TestServer,
    media: Media,
    id: String,
    /// Voice channels. The first two follow the group.
    arena: String,
    second: String,
    lounge: String,
    group: String,
    everyone: String,
    /// The ready-made roles, below `staff`. From the highest: `staff`, `admin`, `operator`,
    /// `voice`.
    staff: String,
    admin: String,
    operator: String,
    voice: String,
    /// The owner.
    ann: Client,
    bob: Client,
    cat: Client,
    dan: Client,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        let dan = server.join(&ann, &id, "dan").await;
        let details = ann.get(&format!("/servers/{id}")).await.ok(200);
        let everyone = text(&details["roles"][0]["id"]);
        let ready = ann.get("/ready-made-roles").await.ok(200);
        let mut roles = Vec::new();
        // Each new one goes below the others.
        let staff = json!({ "name": "Staff", "permissions": ["kick_members"] });
        for mut role in [&staff, &ready[1], &ready[2], &ready[3]].map(Clone::clone) {
            role["knows_parts"] = json!(true);
            let made = ann.post(&format!("/servers/{id}/roles"), role).await.ok(201);
            roles.push(text(&made["id"]));
        }
        let [staff, admin, operator, voice] = <[String; 4]>::try_from(roles).unwrap();
        let body = json!({ "name": "Games" });
        let group = text(&ann.post(&format!("/servers/{id}/groups"), body).await.ok(201)["id"]);
        let lounge = ann.voice_channel(&id).await;
        let mut scene = Self {
            server,
            media,
            id,
            arena: String::new(),
            second: String::new(),
            lounge,
            group,
            everyone,
            staff,
            admin,
            operator,
            voice,
            ann,
            bob,
            cat,
            dan,
        };
        scene.arena = scene.make("arena").await;
        scene.second = scene.make("second").await;
        scene
    }

    async fn make(&self, name: &str) -> String {
        let body = json!({ "name": name, "kind": "voice", "group_id": self.group });
        text(&self.ann.post(&format!("/servers/{}/channels", self.id), body).await.ok(201)["id"])
    }

    fn role(&self, role: &str) -> String {
        format!("/servers/{}/roles/{role}", self.id)
    }

    /// Where someone holds a role in the whole server, in a channel, or in the group.
    fn everywhere(&self, who: &Client, role: &str) -> String {
        format!("/servers/{}/members/{}/roles/{role}", self.id, who.id)
    }

    fn here(&self, channel: &str, who: &Client, role: &str) -> String {
        format!("/channels/{channel}/members/{}/roles/{role}", who.id)
    }

    fn in_group(&self, who: &Client, role: &str) -> String {
        format!("/servers/{}/groups/{}/members/{}/roles/{role}", self.id, self.group, who.id)
    }

    async fn give(&self, path: &str) {
        self.ann.put(path, Value::Null).await.ok(204);
    }

    async fn deny_everyone(&self, channel: &str, permission: &str) {
        let body = json!({ "deny": [permission], "knows_parts": true });
        let path = format!("/channels/{channel}/overrides/{}", self.everyone);
        self.ann.put(&path, body).await.ok(204);
    }

    /// None when they can't see the channel.
    async fn permissions(&self, who: &Client, channel: &str) -> Option<Vec<String>> {
        let details = who.get(&format!("/servers/{}", self.id)).await.ok(200);
        let all = details["channels"].as_array().unwrap();
        let found = all.iter().find(|c| c["id"] == channel)?;
        Some(found["permissions"].as_array().unwrap().iter().map(text).collect())
    }

    async fn may(&self, who: &Client, channel: &str, permission: &str) -> bool {
        let all = self.permissions(who, channel).await;
        all.is_some_and(|all| all.iter().any(|name| name == permission))
    }

    async fn mute(&self, who: &Client, channel: &str, target: &Client) -> u16 {
        let path = format!("/channels/{channel}/call/members/{}/mute", target.id);
        let status = who.put(&path, Value::Null).await.status;
        if status == 204 {
            who.delete(&path).await.ok(204);
        }
        status
    }

    async fn move_there(&self, who: &Client, from: &str, target: &Client, to: &str) -> Reply {
        let path = format!("/channels/{from}/call/members/{}/move", target.id);
        who.post(&path, json!({ "channel_id": to })).await
    }

    async fn listed(&self, who: &Client) -> Vec<Value> {
        let all = who.get(&format!("/servers/{}/place-roles", self.id)).await.ok(200);
        all.as_array().unwrap().clone()
    }

    async fn why(&self, channel: &str, who: &Client, permission: &str) -> (bool, Value, Value) {
        let path = format!("/channels/{channel}/access/{}", who.id);
        let all = self.ann.get(&path).await.ok(200);
        let all = all["permissions"].as_array().unwrap();
        let one = all.iter().find(|one| one["permission"] == permission).unwrap();
        (one["allowed"] == true, one["decided_by"].clone(), one["role_ids"].clone())
    }

    async fn newest_entry(&self) -> Value {
        let page = self.ann.get(&format!("/servers/{}/log", self.id)).await.ok(200);
        page["entries"][0].clone()
    }
}

#[sqlx::test]
async fn it_counts_after_the_roles_and_before_the_person(db: PgPool) {
    let s = Scene::start(db).await;
    let mixed = json!({ "name": "Mixed", "knows_parts": true,
        "permissions": ["speak", "kick_members", "manage_server"] });
    let mixed = text(&s.ann.post(&format!("/servers/{}/roles", s.id), mixed).await.ok(201)["id"]);
    s.deny_everyone(&s.lounge, "speak").await;
    assert!(!s.may(&s.bob, &s.lounge, "speak").await);
    s.give(&s.here(&s.lounge, &s.bob, &mixed)).await;

    // It beats what the channel denies to everyone, and gives only what fits a channel.
    let here = s.permissions(&s.bob, &s.lounge).await.unwrap();
    assert!(here.contains(&"speak".to_owned()) && !here.contains(&"kick_members".to_owned()));
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    let server = details["permissions"].as_array().unwrap();
    assert!(!server.contains(&json!("kick_members")) && !server.contains(&json!("manage_server")));
    let kick = format!("/servers/{}/members/{}", s.id, s.cat.id);
    s.bob.delete(&kick).await.ok(403);
    assert_eq!(
        s.why(&s.lounge, &s.bob, "speak").await,
        (true, json!("role_held_here"), json!([mixed]))
    );

    // What the channel says about the role is for those who have it in the whole server.
    let own = format!("/channels/{}/overrides", s.lounge);
    let deny = json!({ "deny": ["speak"], "allow": ["share_sound"], "knows_parts": true });
    s.ann.put(&format!("{own}/{mixed}"), deny.clone()).await.ok(204);
    assert!(s.may(&s.bob, &s.lounge, "speak").await);
    // The exception for the person beats it.
    s.ann.put(&format!("{own}/members/{}", s.bob.id), deny).await.ok(204);
    assert!(!s.may(&s.bob, &s.lounge, "speak").await);
    assert_eq!(s.why(&s.lounge, &s.bob, "speak").await.1, "override_for_person");

    // A mute and a timeout come last.
    s.ann.put(&format!("{own}/members/{}", s.bob.id), json!({})).await.ok(204);
    let muted = format!("/channels/{}/call/members/{}/mute", s.lounge, s.bob.id);
    s.ann.put(&muted, Value::Null).await.ok(204);
    assert!(!s.may(&s.bob, &s.lounge, "speak").await);
    s.ann.delete(&muted).await.ok(204);
    s.ann.delete(&s.here(&s.lounge, &s.bob, &mixed)).await.ok(204);
    assert!(!s.may(&s.bob, &s.lounge, "speak").await);
}

#[sqlx::test]
async fn never_and_always_count_only_there(db: PgPool) {
    let s = Scene::start(db).await;
    let make = async |body: Value| -> String {
        text(&s.ann.post(&format!("/servers/{}/roles", s.id), body).await.ok(201)["id"])
    };
    let silent = make(json!({ "name": "Silent", "never": ["speak", "kick_members"] })).await;
    let host = json!({ "name": "Host", "permissions": ["speak"], "always": ["speak"],
        "knows_parts": true });
    let host = make(host).await;
    s.give(&s.here(&s.arena, &s.bob, &silent)).await;
    assert!(!s.may(&s.bob, &s.arena, "speak").await);
    assert!(s.may(&s.bob, &s.lounge, "speak").await);
    let why = s.why(&s.arena, &s.bob, "speak").await;
    assert_eq!(why, (false, json!("never"), json!([silent])));

    s.give(&s.here(&s.lounge, &s.cat, &host)).await;
    let deny = json!({ "deny": ["speak"], "knows_parts": true });
    let own = format!("/channels/{}/overrides/members/{}", s.lounge, s.cat.id);
    s.ann.put(&own, deny).await.ok(204);
    let why = s.why(&s.lounge, &s.cat, "speak").await;
    assert_eq!(why, (true, json!("always"), json!([host])));

    // Giving one with always takes having the same always there. Bob is allowed the same, but
    // the channel could deny it.
    s.ann.delete(&s.here(&s.arena, &s.bob, &silent)).await.ok(204);
    s.give(&s.here(&s.arena, &s.bob, &s.admin)).await;
    s.give(&s.here(&s.lounge, &s.bob, &s.admin)).await;
    let path = s.here(&s.lounge, &s.dan, &host);
    s.bob.put(&path, Value::Null).await.ok(403);
    let above = make(json!({ "name": "Above", "permissions": ["speak"], "always": ["speak"],
        "knows_parts": true }))
    .await;
    s.give(&s.here(&s.lounge, &s.bob, &above)).await;
    s.bob.put(&path, Value::Null).await.ok(204);
}

#[sqlx::test]
async fn a_channel_admin_acts_only_there_and_only_on_lower_ranks(db: PgPool) {
    let s = Scene::start(db).await;
    s.give(&s.here(&s.arena, &s.bob, &s.admin)).await;
    assert_eq!(s.mute(&s.bob, &s.arena, &s.cat).await, 204);
    assert_eq!(s.mute(&s.bob, &s.lounge, &s.cat).await, 403);
    assert_eq!(s.mute(&s.bob, &s.second, &s.cat).await, 403);

    // The same role, there or everywhere, and one above it.
    s.give(&s.here(&s.arena, &s.cat, &s.admin)).await;
    assert_eq!(s.mute(&s.bob, &s.arena, &s.cat).await, 403);
    s.give(&s.everywhere(&s.dan, &s.staff)).await;
    assert_eq!(s.mute(&s.bob, &s.arena, &s.dan).await, 403);
    assert_eq!(s.mute(&s.bob, &s.arena, &s.ann).await, 403);
    // A lower one does not protect.
    s.ann.delete(&s.here(&s.arena, &s.cat, &s.admin)).await.ok(204);
    s.give(&s.here(&s.arena, &s.cat, &s.operator)).await;
    assert_eq!(s.mute(&s.bob, &s.arena, &s.cat).await, 204);
    assert_eq!(s.mute(&s.cat, &s.arena, &s.bob).await, 403);

    // Nothing for the whole server follows from the rank or the role.
    let server = format!("/servers/{}", s.id);
    let timeout = format!("{server}/timeouts/{}", s.cat.id);
    s.bob.put(&timeout, json!({ "minutes": 5 })).await.ok(403);
    s.bob.put(&s.everywhere(&s.cat, &s.voice), Value::Null).await.ok(403);
    s.bob.post(&format!("{server}/roles"), json!({ "name": "x" })).await.ok(403);
    s.bob.post(&format!("{server}/channels"), json!({ "name": "x", "kind": "text" })).await.ok(403);

    // An administrator has everything, but does not outrank a higher role held there.
    let low = json!({ "name": "Low", "permissions": ["administrator"], "knows_parts": true });
    let low = text(&s.ann.post(&format!("{server}/roles"), low).await.ok(201)["id"]);
    s.give(&s.everywhere(&s.dan, &low)).await;
    s.ann.delete(&s.everywhere(&s.dan, &s.staff)).await.ok(204);
    assert_eq!(s.mute(&s.dan, &s.arena, &s.bob).await, 403);
    assert_eq!(s.mute(&s.dan, &s.lounge, &s.bob).await, 204);
    // And an administrator is as high there as the role that they hold there.
    assert_eq!(s.mute(&s.bob, &s.arena, &s.dan).await, 204);
    s.give(&s.here(&s.arena, &s.dan, &s.staff)).await;
    assert_eq!(s.mute(&s.bob, &s.arena, &s.dan).await, 403);
    assert_eq!(s.mute(&s.dan, &s.arena, &s.bob).await, 204);
}

#[sqlx::test]
async fn moving_someone_takes_the_rank_in_both_channels(db: PgPool) {
    let s = Scene::start(db).await;
    let set = |channel: &str, devices: Value| s.media.set(json!({ (channel): devices }));
    let cats = device(&s.cat, json!([])).await;
    set(&s.arena, json!([cats]));
    s.give(&s.here(&s.arena, &s.bob, &s.admin)).await;
    s.move_there(&s.bob, &s.arena, &s.cat, &s.lounge).await.ok(403);
    s.give(&s.here(&s.lounge, &s.bob, &s.operator)).await;
    // Bob outranks Cat where she is, but not where she would go.
    s.give(&s.here(&s.lounge, &s.cat, &s.operator)).await;
    s.move_there(&s.bob, &s.arena, &s.cat, &s.lounge).await.ok(403);
    s.ann.delete(&s.here(&s.lounge, &s.cat, &s.operator)).await.ok(204);
    s.give(&s.here(&s.lounge, &s.cat, &s.voice)).await;
    s.move_there(&s.bob, &s.arena, &s.cat, &s.lounge).await.ok(204);
}

#[sqlx::test]
async fn giving_one_takes_the_permission_the_rank_and_all_it_allows(db: PgPool) {
    let s = Scene::start(db).await;
    s.give(&s.here(&s.arena, &s.bob, &s.admin)).await;
    let give = async |who: &Client, channel: &str, role: &str| {
        let path = s.here(channel, &s.cat, role);
        let given = who.put(&path, Value::Null).await.status;
        assert_eq!(who.delete(&path).await.status, given);
        given
    };
    assert_eq!(give(&s.bob, &s.arena, &s.operator).await, 204);
    assert_eq!(give(&s.bob, &s.arena, &s.voice).await, 204);
    assert_eq!(give(&s.bob, &s.arena, &s.admin).await, 403, "his own rank");
    assert_eq!(give(&s.bob, &s.arena, &s.staff).await, 403);
    assert_eq!(give(&s.bob, &s.lounge, &s.voice).await, 403, "another channel");
    s.bob.put(&s.in_group(&s.cat, &s.voice), Value::Null).await.ok(403);
    assert_eq!(give(&s.ann, &s.arena, &s.everyone).await, 400);

    // Rank and permission without everything that the role allows.
    let own = format!("/channels/{}/overrides/members/{}", s.arena, s.bob.id);
    let deny = json!({ "deny": ["join_full_channels"], "knows_parts": true });
    s.ann.put(&own, deny).await.ok(204);
    assert_eq!(give(&s.bob, &s.arena, &s.operator).await, 403);
    assert_eq!(give(&s.bob, &s.arena, &s.voice).await, 204);
    // Everything but the permission to give.
    let deny = json!({ "deny": ["give_roles"], "knows_parts": true });
    s.ann.put(&own, deny).await.ok(204);
    assert_eq!(give(&s.bob, &s.arena, &s.voice).await, 403);
    s.ann.put(&own, json!({})).await.ok(204);

    // A role that is held there can't be given more than whoever changes it has there. Dan may
    // change roles, but the channel denies him one thing.
    let editor = json!({ "permissions": ["kick_members", "manage_roles", "add_reactions",
        "whisper", "use_camera"], "knows_parts": true });
    s.ann.patch(&s.role(&s.staff), editor).await.ok(200);
    s.give(&s.everywhere(&s.dan, &s.staff)).await;
    s.give(&s.here(&s.lounge, &s.cat, &s.voice)).await;
    let own = format!("/channels/{}/overrides/members/{}", s.lounge, s.dan.id);
    s.ann.put(&own, json!({ "deny": ["whisper"], "knows_parts": true })).await.ok(204);
    let voice = json!(["view_channel", "send_messages", "connect", "speak"]);
    let with = |more: &str| {
        let mut all = voice.as_array().unwrap().clone();
        all.push(json!(more));
        json!({ "permissions": all, "knows_parts": true })
    };
    s.dan.patch(&s.role(&s.voice), with("whisper")).await.ok(403);
    s.dan.patch(&s.role(&s.voice), with("use_camera")).await.ok(200);
    s.ann.patch(&s.role(&s.voice), with("whisper")).await.ok(200);
    s.dan.delete(&s.role(&s.voice)).await.ok(403);

    // Strangers hold nothing, and other servers' roles and channels do not exist here.
    let stranger = s.server.admin("eve").await;
    s.ann.put(&s.here(&s.arena, &stranger, &s.voice), Value::Null).await.ok(404);
    let (other, _) = stranger.create_server().await;
    let foreign =
        format!("/servers/{other}/groups/{}/members/{}/roles/{}", s.group, stranger.id, s.voice);
    stranger.put(&foreign, Value::Null).await.ok(404);
    stranger.put(&s.here(&s.arena, &s.cat, &s.voice), Value::Null).await.ok(404);
}

#[sqlx::test]
async fn a_role_in_a_group_counts_in_the_channels_that_follow_it(db: PgPool) {
    let s = Scene::start(db).await;
    s.give(&s.in_group(&s.bob, &s.admin)).await;
    for channel in [&s.arena, &s.second] {
        assert_eq!(s.mute(&s.bob, channel, &s.cat).await, 204);
    }
    assert_eq!(s.mute(&s.bob, &s.lounge, &s.cat).await, 403);
    let third = s.make("third").await;
    assert_eq!(s.mute(&s.bob, &third, &s.cat).await, 204);

    // Someone who ranks higher in one of those channels is safe from a change in the group.
    let own =
        |who: &Client| format!("/servers/{}/groups/{}/overrides/members/{}", s.id, s.group, who.id);
    let deny = json!({ "deny": ["speak"], "knows_parts": true });
    s.give(&s.here(&s.second, &s.cat, &s.staff)).await;
    s.bob.put(&own(&s.cat), deny.clone()).await.ok(403);
    s.ann.delete(&s.here(&s.second, &s.cat, &s.staff)).await.ok(204);
    s.bob.put(&own(&s.cat), deny).await.ok(204);
    s.bob.put(&own(&s.cat), json!({})).await.ok(204);

    // A channel that gets settings of its own keeps those who hold a role.
    let channel = format!("/channels/{}", s.arena);
    s.ann.patch(&channel, json!({ "follows_group": false })).await.ok(204);
    s.ann.delete(&s.in_group(&s.bob, &s.admin)).await.ok(204);
    assert_eq!(s.mute(&s.bob, &s.arena, &s.cat).await, 204);
    assert_eq!(s.mute(&s.bob, &s.second, &s.cat).await, 403);

    // Following again drops them, and a trial says so first.
    let follow = json!({ "follows_group": true });
    let trial = s.ann.patch(&format!("{channel}?dry_run=true"), follow.clone()).await.ok(200);
    assert_eq!(trial["people"][0]["user_id"], s.bob.id.as_str());
    assert!(trial["people"][0]["lost"].as_array().unwrap().contains(&json!("mute_members")));
    // Dan manages the channels, but could not take that role.
    s.give(&s.everywhere(&s.dan, &s.operator)).await;
    let more = json!({ "allow": ["manage_channels", "change_channel_permissions",
        "arrange_channels", "give_roles"], "knows_parts": true });
    for path in [
        format!("/channels/{}/overrides/members/{}", s.arena, s.dan.id),
        format!("/servers/{}/groups/{}/overrides/members/{}", s.id, s.group, s.dan.id),
    ] {
        s.ann.put(&path, more.clone()).await.ok(204);
    }
    let refused = s.dan.patch(&channel, follow.clone()).await.ok(403);
    assert_eq!(refused["error"]["user_id"], s.bob.id.as_str());
    assert_eq!(refused["error"]["role_id"], s.admin.as_str());
    s.ann.patch(&channel, follow).await.ok(204);
    assert_eq!(s.mute(&s.bob, &s.arena, &s.cat).await, 403);

    // The channels keep them when the group goes.
    s.give(&s.in_group(&s.bob, &s.admin)).await;
    s.ann.delete(&format!("/servers/{}/groups/{}", s.id, s.group)).await.ok(204);
    for channel in [&s.arena, &s.second] {
        assert_eq!(s.mute(&s.bob, channel, &s.cat).await, 204);
    }
}

#[sqlx::test]
async fn a_role_in_an_outer_group_counts_in_the_groups_that_follow_it(db: PgPool) {
    let s = Scene::start(db).await;
    let groups = format!("/servers/{}/groups", s.id);
    let body = json!({ "name": "Discord" });
    let outer = text(&s.ann.post(&groups, body).await.ok(201)["id"]);
    let (outer, inner) = (format!("{groups}/{outer}"), format!("{groups}/{}", s.group));
    let outer_id = outer.rsplit('/').next().unwrap();
    let held =
        |group: &str, who: &Client, role: &str| format!("{group}/members/{}/roles/{role}", who.id);
    let place = json!({ "parent_id": outer_id, "follows_parent": true });
    s.ann.patch(&inner, place).await.ok(200);

    // A trial names the channels of the inner group, and then it counts there.
    s.deny_everyone(&s.second, "speak").await;
    let give = held(&outer, &s.bob, &s.admin);
    let trial = s.ann.put(&format!("{give}?dry_run=true"), Value::Null).await.ok(200);
    let gained = trial["people"][0]["gained"].as_array().unwrap();
    assert!(gained.contains(&json!("mute_members")));
    assert_eq!(s.mute(&s.bob, &s.arena, &s.cat).await, 403);
    s.give(&give).await;
    assert_eq!(s.mute(&s.bob, &s.arena, &s.cat).await, 204);
    // The second channel has its own settings by now.
    assert_eq!(s.mute(&s.bob, &s.second, &s.cat).await, 403);
    let why = s.why(&s.arena, &s.bob, "mute_members").await;
    assert_eq!(why, (true, json!("role_held_here"), json!([s.admin])));
    let people = s.ann.get(&format!("/channels/{}/people", s.arena)).await.ok(200);
    assert!(people.as_array().unwrap().contains(&json!(s.bob.id)));

    // Whoever ranks higher in the inner group, or in a channel there, is safe from a change in
    // the outer one.
    let rule = format!("{outer}/overrides/members/{}", s.cat.id);
    let deny = json!({ "deny": ["speak"], "knows_parts": true });
    for higher in [held(&inner, &s.cat, &s.staff), s.here(&s.arena, &s.cat, &s.staff)] {
        s.give(&higher).await;
        s.bob.put(&rule, deny.clone()).await.ok(403);
        s.ann.delete(&higher).await.ok(204);
    }
    s.bob.put(&rule, deny).await.ok(204);
    s.bob.put(&rule, json!({})).await.ok(204);

    // An inner group with settings of its own keeps those who hold a role.
    s.ann.patch(&inner, json!({ "follows_parent": false })).await.ok(200);
    s.ann.delete(&give).await.ok(204);
    assert_eq!(s.mute(&s.bob, &s.arena, &s.cat).await, 204);

    // Following again drops them. A trial says so, and it takes being allowed to.
    let follow = json!({ "follows_parent": true });
    let trial = s.ann.patch(&format!("{inner}?dry_run=true"), follow.clone()).await.ok(200);
    assert_eq!(trial["people"][0]["user_id"], s.bob.id.as_str());
    assert!(trial["people"][0]["lost"].as_array().unwrap().contains(&json!("mute_members")));
    s.give(&s.everywhere(&s.dan, &s.operator)).await;
    let more = json!({ "allow": ["manage_channels", "change_channel_permissions",
        "arrange_channels", "give_roles"], "knows_parts": true });
    for group in [&outer, &inner] {
        let path = format!("{group}/overrides/members/{}", s.dan.id);
        s.ann.put(&path, more.clone()).await.ok(204);
    }
    let refused = s.dan.patch(&inner, follow.clone()).await.ok(403);
    assert_eq!(refused["error"]["user_id"], s.bob.id.as_str());
    assert_eq!(refused["error"]["role_id"], s.admin.as_str());
    s.ann.patch(&inner, follow).await.ok(200);
    assert_eq!(s.mute(&s.bob, &s.arena, &s.cat).await, 403);

    // A channel takes along what it had by way of both groups.
    s.give(&give).await;
    s.ann.patch(&format!("/channels/{}", s.arena), json!({ "group_id": null })).await.ok(204);
    assert_eq!(s.mute(&s.bob, &s.arena, &s.cat).await, 204);
    // The inner group and what is in it keep them when the outer one goes.
    let third = s.make("third").await;
    s.ann.delete(&outer).await.ok(204);
    assert_eq!(s.mute(&s.bob, &third, &s.cat).await, 204);
    let kept = json!({ "group_id": s.group, "user_id": s.bob.id, "role_id": s.admin });
    assert!(s.listed(&s.ann).await.contains(&kept));
}

#[sqlx::test]
async fn a_role_in_an_outer_group_is_listed_for_whoever_sees_what_follows_it(db: PgPool) {
    let s = Scene::start(db).await;
    let groups = format!("/servers/{}/groups", s.id);
    let outer = text(&s.ann.post(&groups, json!({ "name": "Discord" })).await.ok(201)["id"]);
    let place = json!({ "parent_id": outer, "follows_parent": true });
    s.ann.patch(&format!("{groups}/{}", s.group), place).await.ok(200);
    s.give(&format!("{groups}/{outer}/members/{}/roles/{}", s.bob.id, s.admin)).await;
    let hide = json!({ "deny": ["view_channel"] });
    s.ann.put(&format!("{groups}/{outer}/overrides/{}", s.everyone), hide).await.ok(204);
    let show = json!({ "allow": ["view_channel"] });
    assert_eq!(s.listed(&s.cat).await, Vec::<Value>::new());
    // Seeing a channel that follows the inner group is enough.
    s.ann.put(&format!("{groups}/{outer}/overrides/members/{}", s.cat.id), show).await.ok(204);
    let held = json!({ "group_id": outer, "user_id": s.bob.id, "role_id": s.admin });
    assert_eq!(s.listed(&s.cat).await, [held]);
}

#[sqlx::test]
async fn it_ends_with_the_membership_the_role_or_the_channel(db: PgPool) {
    let s = Scene::start(db).await;
    for path in [
        s.here(&s.arena, &s.bob, &s.admin),
        s.here(&s.lounge, &s.bob, &s.voice),
        s.in_group(&s.bob, &s.operator),
        s.here(&s.arena, &s.cat, &s.voice),
    ] {
        s.give(&path).await;
        // Giving it again changes nothing.
        s.give(&path).await;
    }
    assert_eq!(s.listed(&s.ann).await.len(), 4);
    let logged = async |action: &str| {
        let page = s.ann.get(&format!("/servers/{}/log?action={action}", s.id)).await.ok(200);
        page["entries"].as_array().unwrap().clone()
    };
    assert_eq!(logged("role_given").await.len(), 4);
    let leave = format!("/servers/{}/members/{}", s.id, s.bob.id);
    s.bob.delete(&leave).await.ok(204);
    assert_eq!(s.newest_entry().await["details"]["held_in_places"], 3);
    let code = s.ann.invite(&s.id).await;
    s.bob.post("/invites/accept", json!({ "code": code })).await.ok(200);
    assert_eq!(s.listed(&s.ann).await.len(), 1);
    assert_eq!(s.mute(&s.bob, &s.arena, &s.cat).await, 403);

    s.ann.delete(&s.role(&s.voice)).await.ok(204);
    assert_eq!(s.newest_entry().await["details"]["held_in_places"], 1);
    assert_eq!(s.listed(&s.ann).await.len(), 0);
    s.give(&s.here(&s.arena, &s.cat, &s.operator)).await;
    s.ann.delete(&format!("/channels/{}", s.arena)).await.ok(204);
    assert_eq!(s.listed(&s.ann).await.len(), 0);
}

#[sqlx::test]
async fn nothing_tells_about_a_channel_that_is_hidden(db: PgPool) {
    let s = Scene::start(db).await;
    s.give(&s.here(&s.lounge, &s.bob, &s.voice)).await;
    s.give(&s.in_group(&s.bob, &s.voice)).await;
    assert_eq!(s.listed(&s.cat).await.len(), 2);
    let held = s.listed(&s.cat).await;
    assert!(
        held.contains(&json!({ "channel_id": s.lounge, "user_id": s.bob.id, "role_id": s.voice }))
    );
    assert!(
        held.contains(&json!({ "group_id": s.group, "user_id": s.bob.id, "role_id": s.voice }))
    );

    s.deny_everyone(&s.lounge, "view_channel").await;
    let hide = json!({ "deny": ["view_channel"], "knows_parts": true });
    let group = format!("/servers/{}/groups/{}/overrides/{}", s.id, s.group, s.everyone);
    s.ann.put(&group, hide).await.ok(204);
    assert_eq!(s.listed(&s.cat).await.len(), 0);
    assert_eq!(s.listed(&s.bob).await.len(), 2, "the role lets him see both");
    // The same answer as for a channel that does not exist.
    s.cat.put(&s.here(&s.lounge, &s.cat, &s.voice), Value::Null).await.ok(404);

    // Who can see it, and what someone else would see, count the role.
    let viewers = s.ann.get(&format!("/channels/{}/people", s.lounge)).await.ok(200);
    let viewers = viewers.as_array().unwrap();
    assert!(viewers.contains(&json!(s.bob.id)) && !viewers.contains(&json!(s.cat.id)));
    let preview = async |who: &Client, query: String| {
        who.get(&format!("/servers/{}/preview?{query}", s.id)).await
    };
    let seen = |preview: Value| -> Vec<String> {
        preview["channels"].as_array().unwrap().iter().map(|c| text(&c["id"])).collect()
    };
    let as_bob = seen(preview(&s.ann, format!("user_id={}", s.bob.id)).await.ok(200));
    assert!(as_bob.contains(&s.lounge) && as_bob.contains(&s.arena));
    let role = format!("role_id={}", s.voice);
    let only = |place: &str| format!("{role}&{place}");
    let here = seen(preview(&s.ann, only(&format!("channel_id={}", s.lounge))).await.ok(200));
    assert!(here.contains(&s.lounge) && !here.contains(&s.arena));
    let here = seen(preview(&s.ann, only(&format!("group_id={}", s.group))).await.ok(200));
    assert!(here.contains(&s.arena) && here.contains(&s.second) && !here.contains(&s.lounge));

    // Dan may preview, but not see that channel.
    let staff = json!({ "permissions": ["explain_access"], "knows_parts": true });
    s.ann.patch(&s.role(&s.staff), staff).await.ok(200);
    s.give(&s.everywhere(&s.dan, &s.staff)).await;
    preview(&s.dan, only(&format!("channel_id={}", s.lounge))).await.ok(404);
    preview(&s.dan, format!("user_id={}&channel_id={}", s.bob.id, s.lounge)).await.ok(400);
}

#[sqlx::test]
async fn a_trial_run_saves_nothing_and_the_log_names_the_place(db: PgPool) {
    let s = Scene::start(db).await;
    s.deny_everyone(&s.lounge, "view_channel").await;
    let path = s.here(&s.lounge, &s.bob, &s.voice);
    let trial = s.ann.put(&format!("{path}?dry_run=true"), Value::Null).await.ok(200);
    assert_eq!(trial["opened_channels"], json!([s.lounge]));
    assert_eq!(trial["people"][0]["user_id"], s.bob.id.as_str());
    assert!(trial["people"][0]["gained"].as_array().unwrap().contains(&json!("view_channel")));
    assert!(s.listed(&s.ann).await.is_empty());
    s.ann.put(&format!("{path}?dryrun=true"), Value::Null).await.ok(400);

    s.give(&path).await;
    let entry = s.newest_entry().await;
    assert_eq!(entry["action"], "role_given");
    assert_eq!(entry["channel_id"], s.lounge.as_str());
    assert_eq!(entry["role_id"], s.voice.as_str());
    let lost = s.ann.delete(&format!("{path}?dry_run=true")).await.ok(200);
    assert!(lost["people"][0]["lost"].as_array().unwrap().contains(&json!("view_channel")));
    s.ann.delete(&path).await.ok(204);
    assert_eq!(s.newest_entry().await["action"], "role_taken");

    // Changing a role shows what happens to those who hold it in one place only.
    s.give(&path).await;
    let less = json!({ "permissions": ["connect", "speak"], "knows_parts": true });
    let trial = s.ann.patch(&format!("{}?dry_run=true", s.role(&s.voice)), less).await.ok(200);
    assert_eq!(trial["people"][0]["user_id"], s.bob.id.as_str());
}

#[sqlx::test]
async fn whoever_makes_a_temporary_channel_can_get_a_role_in_it(db: PgPool) {
    let s = Scene::start(db).await;
    let server = format!("/servers/{}", s.id);
    let allow = json!({ "allow": ["make_temporary_channels"], "knows_parts": true });
    let own = format!("{server}/groups/{}/overrides/members/{}", s.group, s.bob.id);
    s.ann.put(&own, allow).await.ok(204);
    let make = async |name: &str| {
        let body = json!({ "name": name, "kind": "voice", "group_id": s.group, "temporary": {} });
        s.bob.post(&format!("{server}/channels"), body).await.ok(201)
    };
    assert_eq!(s.ann.get(&server).await.ok(200)["temporary_role_id"], Value::Null);
    let plain = text(&make("one").await["id"]);
    assert_eq!(s.mute(&s.bob, &plain, &s.cat).await, 403);

    // Choosing the role takes the same as giving it.
    let manager = json!({ "permissions": ["manage_server", "give_roles"], "knows_parts": true });
    s.ann.patch(&s.role(&s.staff), manager).await.ok(200);
    s.give(&s.everywhere(&s.dan, &s.staff)).await;
    let choose = |role: Value| json!({ "temporary_role_id": role });
    s.dan.patch(&server, choose(json!(s.admin))).await.ok(403);
    s.cat.patch(&server, choose(json!(s.voice))).await.ok(403);
    s.dan.patch(&server, choose(json!(s.voice))).await.ok(204);
    s.ann.patch(&server, choose(json!(s.everyone))).await.ok(400);
    s.ann.patch(&server, choose(json!(s.admin))).await.ok(204);
    assert_eq!(s.ann.get(&server).await.ok(200)["temporary_role_id"], s.admin.as_str());

    let made = make("two").await;
    assert!(made["permissions"].as_array().unwrap().contains(&json!("mute_members")));
    let made = text(&made["id"]);
    assert_eq!(s.mute(&s.bob, &made, &s.cat).await, 204);
    assert_eq!(s.mute(&s.bob, &made, &s.dan).await, 403, "staff ranks higher");
    assert_eq!(s.mute(&s.bob, &plain, &s.cat).await, 403);
    assert_eq!(s.mute(&s.bob, &s.arena, &s.cat).await, 403);
    // It follows its group whatever its maker may do there.
    let own = format!("/channels/{made}/overrides/{}", s.everyone);
    s.bob.put(&own, json!({ "deny": ["view_channel"] })).await.ok(409);

    s.ann.delete(&s.role(&s.admin)).await.ok(204);
    assert_eq!(s.ann.get(&server).await.ok(200)["temporary_role_id"], Value::Null);
    let three = text(&make("three").await["id"]);
    assert_eq!(s.mute(&s.bob, &three, &s.cat).await, 403);
}

/// A limit still holds when the permission comes from a role held in one place.
#[sqlx::test]
async fn nobody_is_lifted_above_the_limits_of_who_gives_it(db: PgPool) {
    let s = Scene::start(db).await;
    s.deny_everyone(&s.lounge, "attach_files").await;
    let everyone = json!({ "permissions": ["view_channel", "connect", "speak", "send_messages"],
        "knows_parts": true });
    s.ann.patch(&s.role(&s.everyone), everyone).await.ok(200);
    let limited = json!({ "permissions": ["give_roles", "attach_files"], "knows_parts": true,
        "limits": { "file_bytes": 1000 } });
    s.ann.patch(&s.role(&s.staff), limited).await.ok(200);
    s.give(&s.everywhere(&s.dan, &s.staff)).await;
    let files = json!({ "permissions": ["attach_files"], "knows_parts": true });
    s.ann.patch(&s.role(&s.voice), files).await.ok(200);
    s.dan.put(&s.here(&s.arena, &s.cat, &s.voice), Value::Null).await.ok(403);
    s.ann.put(&s.here(&s.arena, &s.cat, &s.voice), Value::Null).await.ok(204);
}

#[sqlx::test(migrations = false)]
async fn who_was_denied_a_channels_settings_gives_no_roles_there(db: PgPool) {
    crate::common::empty(&db).await;
    let run = async |from: i64, to: i64| {
        for m in null9_server::MIGRATOR.iter().filter(|m| (from..=to).contains(&m.version)) {
            sqlx::raw_sql(m.sql.clone()).execute(&db).await.unwrap();
        }
    };
    run(1, 82).await;
    let id = "'00000000-0000-0000-0000-00000000000";
    let start = format!(
        "INSERT INTO users (id, username, display_name, password_hash) VALUES ({id}1', 'a', 'a', '');
         INSERT INTO servers (id, name, owner_id) VALUES ({id}2', 's', {id}1');
         INSERT INTO channel_groups (id, server_id, name, position)
             SELECT ('00000000-0000-0000-0000-00000000001' || n)::uuid, {id}2', 'g', n
             FROM generate_series(1, 3) n;
         INSERT INTO overrides (server_id, group_id, user_id, allow, deny)
             SELECT server_id, id, {id}1',
                 CASE position WHEN 3 THEN 1 << 27 ELSE 0 END,
                 CASE position WHEN 1 THEN 1 << 27 WHEN 2 THEN 1 << 2 ELSE 1 << 7 END
             FROM channel_groups"
    );
    sqlx::raw_sql(sqlx::AssertSqlSafe(start)).execute(&db).await.unwrap();
    run(83, i64::MAX).await;
    let denied: Vec<(bool, bool)> = sqlx::query_as(
        "SELECT o.deny & (1 << 26) <> 0, o.allow & (1 << 26) <> 0
         FROM overrides o JOIN channel_groups g ON g.id = o.group_id ORDER BY g.position",
    )
    .fetch_all(&db)
    .await
    .unwrap();
    assert_eq!(denied, [(true, false), (true, false), (false, false)]);
}
