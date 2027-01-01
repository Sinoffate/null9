//! Who may act on the people with a role, who may hand the role out, and which of its
//! permissions its people may not give to others.

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, PASSWORD, Reply, TestServer, text};

/// The roles, from the highest: `lead`, `host`, `builder`.
struct Scene {
    server: TestServer,
    /// The owner.
    ann: Client,
    /// Has `lead`, which may do all that is tried here, but is no administrator.
    bob: Client,
    /// Has `host`, which may do nothing of its own.
    cat: Client,
    dan: Client,
    eve: Client,
    id: String,
    text: String,
    voice: String,
    lead: String,
    host: String,
    builder: String,
}

const LEAD: [&str; 12] = [
    "manage_roles",
    "give_roles",
    "change_channel_permissions",
    "kick_members",
    "ban_members",
    "time_out_members",
    "mute_members",
    "move_members",
    "take_out_members",
    "make_channels",
    "create_invites",
    "view_bans",
];

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let voice = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        let dan = server.join(&ann, &id, "dan").await;
        let eve = server.join(&ann, &id, "eve").await;
        let empty = String::new;
        let mut s = Self {
            server,
            ann,
            bob,
            cat,
            dan,
            eve,
            id,
            text: channel,
            voice,
            lead: empty(),
            host: empty(),
            builder: empty(),
        };
        // Each new one goes below the others.
        s.lead = s.new_role("Lead", json!({ "permissions": LEAD })).await;
        s.host = s.new_role("Host", json!({})).await;
        s.builder = s.new_role("Builder", json!({ "permissions": ["make_channels"] })).await;
        s.give(&s.bob, &s.lead).await;
        s.give(&s.cat, &s.host).await;
        s
    }

    async fn new_role(&self, name: &str, mut body: Value) -> String {
        body["name"] = json!(name);
        body["knows_parts"] = json!(true);
        let made = self.ann.post(&format!("/servers/{}/roles", self.id), body).await;
        text(&made.ok(201)["id"])
    }

    async fn change(&self, who: &Client, role: &str, body: Value) -> Reply {
        who.patch(&format!("/servers/{}/roles/{role}", self.id), body).await
    }

    async fn set(&self, role: &str, body: Value) -> Value {
        self.change(&self.ann, role, body).await.ok(200)
    }

    fn held(&self, who: &Client, role: &str) -> String {
        format!("/servers/{}/members/{}/roles/{role}", self.id, who.id)
    }

    async fn give(&self, who: &Client, role: &str) {
        self.ann.put(&self.held(who, role), Value::Null).await.ok(204);
    }

    async fn take(&self, who: &Client, role: &str) {
        self.ann.delete(&self.held(who, role)).await.ok(204);
    }

    async fn gives(&self, by: &Client, to: &Client, role: &str) -> u16 {
        by.put(&self.held(to, role), Value::Null).await.status
    }

    async fn may(&self, who: &Client, permission: &str) -> bool {
        let details = who.get(&format!("/servers/{}", self.id)).await.ok(200);
        details["permissions"].as_array().unwrap().contains(&json!(permission))
    }

    async fn mutes(&self, by: &Client, target: &Client) -> u16 {
        let path = format!("/channels/{}/call/members/{}/mute", self.voice, target.id);
        let status = by.put(&path, Value::Null).await.status;
        if status == 204 {
            by.delete(&path).await.ok(204);
        }
        status
    }

    async fn takes_out(&self, by: &Client, target: &Client) -> u16 {
        let path = format!("/channels/{}/call/members/{}/removal", self.voice, target.id);
        let status = by.put(&path, Value::Null).await.status;
        if status == 204 {
            by.delete(&path).await.ok(204);
        }
        status
    }

    async fn times_out(&self, by: &Client, target: &Client) -> u16 {
        let path = format!("/servers/{}/timeouts/{}", self.id, target.id);
        let status = by.put(&path, json!({ "minutes": 5 })).await.status;
        if status == 204 || status == 200 {
            self.ann.delete(&path).await.ok(204);
            return 204;
        }
        status
    }

    async fn kicks(&self, by: &Client, target: &Client) -> u16 {
        by.delete(&format!("/servers/{}/members/{}", self.id, target.id)).await.status
    }

    async fn bans(&self, by: &Client, target: &Client) -> u16 {
        let path = format!("/servers/{}/bans/{}", self.id, target.id);
        by.put(&path, json!({ "reason": "" })).await.status
    }

    async fn explained(&self, who: &Client) -> Value {
        let path = format!("/channels/{}/access/{}", self.voice, who.id);
        self.ann.get(&path).await.ok(200)
    }

    async fn newest_entry(&self) -> Value {
        let page = self.ann.get(&format!("/servers/{}/log", self.id)).await.ok(200);
        page["entries"][0].clone()
    }
}

#[sqlx::test]
async fn a_role_says_who_may_act_on_its_people(db: PgPool) {
    let s = Scene::start(db).await;
    s.give(&s.dan, &s.builder).await;
    for status in [
        s.mutes(&s.bob, &s.dan).await,
        s.takes_out(&s.bob, &s.dan).await,
        s.times_out(&s.bob, &s.dan).await,
    ] {
        assert_eq!(status, 204);
    }
    // Nobody, until Bob has the role that is named.
    let by_host = json!([s.host]);
    let all = json!({ "remove": by_host, "time_out": by_host, "mute": by_host, "move": by_host });
    let role = s.set(&s.builder, json!({ "protection": all })).await;
    assert_eq!(role["protection"], all);
    let all_acts = async || {
        [
            s.mutes(&s.bob, &s.dan).await,
            s.takes_out(&s.bob, &s.dan).await,
            s.times_out(&s.bob, &s.dan).await,
            s.bans(&s.bob, &s.dan).await,
        ]
    };
    assert_eq!(all_acts().await, [403; 4]);
    assert_eq!(s.kicks(&s.bob, &s.dan).await, 403);
    // It protects only those who have the role.
    assert_eq!(s.mutes(&s.bob, &s.eve).await, 204);

    // Being named is not enough: it takes the permission, and the rank.
    assert_eq!(s.mutes(&s.cat, &s.dan).await, 403);
    s.give(&s.bob, &s.host).await;
    s.give(&s.eve, &s.host).await;
    s.give(&s.eve, &s.lead).await;
    s.set(&s.lead, json!({ "protection": { "mute": by_host } })).await;
    assert_eq!(s.mutes(&s.bob, &s.eve).await, 403, "his own rank");
    assert_eq!(s.mutes(&s.bob, &s.ann).await, 403, "the owner");
    assert_eq!(s.kicks(&s.bob, &s.ann).await, 403);
    s.take(&s.eve, &s.lead).await;

    // Each role that says so counts. An empty list means nobody.
    s.give(&s.dan, &s.host).await;
    s.set(&s.host, json!({ "protection": { "mute": [] } })).await;
    assert_eq!(s.mutes(&s.bob, &s.dan).await, 403);
    assert_eq!(s.takes_out(&s.bob, &s.dan).await, 204);
    // It does not bind the owner, or administrators.
    assert_eq!(s.mutes(&s.ann, &s.dan).await, 204);
    let admin = s.new_role("Admin", json!({ "permissions": ["administrator"] })).await;
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let top = details["roles"][0]["position"].clone();
    s.set(&admin, json!({ "position": top })).await;
    s.give(&s.eve, &admin).await;
    assert_eq!(s.mutes(&s.eve, &s.dan).await, 204);
    // Null lets everyone above do it again. The others stay.
    let role = s.set(&s.host, json!({ "protection": { "mute": null } })).await;
    assert_eq!(role["protection"], json!({}));
    assert_eq!(s.mutes(&s.bob, &s.dan).await, 204);
    assert_eq!(s.bans(&s.bob, &s.dan).await, 204);
}

#[sqlx::test]
async fn protection_counts_for_roles_held_in_one_channel(db: PgPool) {
    let s = Scene::start(db).await;
    s.set(&s.builder, json!({ "protection": { "mute": [s.host], "remove": [] } })).await;
    let here =
        |who: &Client, role: &str| format!("/channels/{}/members/{}/roles/{role}", s.voice, who.id);
    s.ann.put(&here(&s.dan, &s.builder), Value::Null).await.ok(204);
    assert_eq!(s.mutes(&s.bob, &s.dan).await, 403);
    s.ann.put(&here(&s.bob, &s.host), Value::Null).await.ok(204);
    assert_eq!(s.mutes(&s.bob, &s.dan).await, 204);
    // Removing someone is not about one channel.
    assert_eq!(s.kicks(&s.bob, &s.dan).await, 204);
}

#[sqlx::test]
async fn protection_counts_for_roles_held_in_a_group_around_the_group(db: PgPool) {
    let s = Scene::start(db).await;
    s.set(&s.builder, json!({ "protection": { "mute": [s.host] } })).await;
    let groups = format!("/servers/{}/groups", s.id);
    let outer = text(&s.ann.post(&groups, json!({ "name": "outer" })).await.ok(201)["id"]);
    let body = json!({ "name": "inner", "parent_id": outer });
    let inner = text(&s.ann.post(&groups, body).await.ok(201)["id"]);
    let moved = json!({ "group_id": inner, "follows_group": true });
    s.ann.patch(&format!("/channels/{}", s.voice), moved).await.ok(204);

    let here =
        |who: &Client, role: &str| format!("{groups}/{outer}/members/{}/roles/{role}", who.id);
    s.ann.put(&here(&s.dan, &s.builder), Value::Null).await.ok(204);
    assert_eq!(s.mutes(&s.bob, &s.dan).await, 403);
    s.ann.put(&here(&s.bob, &s.host), Value::Null).await.ok(204);
    assert_eq!(s.mutes(&s.bob, &s.dan).await, 204);
}

#[sqlx::test]
async fn changing_who_may_act_takes_having_the_permission(db: PgPool) {
    let s = Scene::start(db).await;
    s.set(
        &s.lead,
        json!({ "permissions": ["manage_roles", "kick_members", "mute_members"],
        "knows_parts": true }),
    )
    .await;
    let try_it = async |protection: Value| {
        s.change(&s.bob, &s.builder, json!({ "protection": protection })).await.status
    };
    assert_eq!(try_it(json!({ "mute": [] })).await, 200);
    assert_eq!(try_it(json!({ "time_out": [] })).await, 403);
    // Removing is kicking and banning.
    assert_eq!(try_it(json!({ "remove": [] })).await, 403);
    assert_eq!(try_it(json!({ "juggle": [] })).await, 400);
    let nobody = "00000000-0000-4000-8000-000000000000";
    assert_eq!(try_it(json!({ "mute": [nobody] })).await, 400);
    let everyone = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let everyone = everyone["roles"].as_array().unwrap().last().unwrap()["id"].clone();
    assert_eq!(try_it(json!({ "mute": [everyone] })).await, 400);
    // Not for a role at his own rank.
    s.change(&s.bob, &s.lead, json!({ "protection": { "mute": [] } })).await.ok(403);

    // Someone else was faster.
    let late = json!({ "protection": { "mute": null }, "expected_protection": { "mute": null } });
    s.change(&s.bob, &s.builder, late).await.ok(409);
    // A role that is gone is on no list, and an empty list still means nobody.
    s.set(&s.builder, json!({ "protection": { "mute": [s.host] } })).await;
    s.ann.delete(&format!("/servers/{}/roles/{}", s.id, s.host)).await.ok(204);
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let roles = details["roles"].as_array().unwrap();
    let builder = roles.iter().find(|r| r["id"] == s.builder).unwrap();
    assert_eq!(builder["protection"], json!({ "mute": [] }));
}

#[sqlx::test]
async fn having_a_permission_is_not_giving_it(db: PgPool) {
    let s = Scene::start(db).await;
    let allow = |names: Value| json!({ "permissions": names, "knows_parts": true });
    // At first everyone gives what they have.
    s.change(&s.bob, &s.builder, allow(json!(["make_channels", "kick_members"]))).await.ok(200);
    let role = s.set(&s.lead, json!({ "own_only": ["kick_members", "mute_members"] })).await;
    assert_eq!(role["own_only"].as_array().unwrap().len(), 2);
    assert!(s.may(&s.bob, "kick_members").await);

    // Not by allowing it, taking it away, saying never, or keeping others from giving it.
    for body in [
        allow(json!(["make_channels"])),
        json!({ "never": ["mute_members"] }),
        json!({ "own_only": ["kick_members"] }),
    ] {
        s.change(&s.bob, &s.builder, body).await.ok(403);
    }
    let roles = format!("/servers/{}/roles", s.id);
    let body = json!({ "name": "x", "permissions": ["kick_members"], "knows_parts": true });
    s.bob.post(&roles, body).await.ok(403);
    // Not by giving a role that has it, with an invite either.
    assert_eq!(s.gives(&s.bob, &s.dan, &s.builder).await, 403);
    let invites = format!("/servers/{}/invites", s.id);
    s.bob.post(&invites, json!({ "role_id": s.builder })).await.ok(403);
    // Not in a channel, nor in one that he makes.
    let own = format!("/channels/{}/overrides/{}", s.voice, s.builder);
    let allow_here = json!({ "allow": ["mute_members"], "knows_parts": true });
    s.bob.put(&own, allow_here.clone()).await.ok(403);
    s.bob.put(&own, json!({ "allow": ["move_members"], "knows_parts": true })).await.ok(204);
    let mut with = allow_here;
    with["role_id"] = json!(s.builder);
    let body = json!({ "name": "new", "kind": "voice", "overrides": [with] });
    s.bob.post(&format!("/servers/{}/channels", s.id), body).await.ok(403);

    // What they may not give is no longer there once the role doesn't allow it. An app that
    // does not know this setting changes only what it knows.
    s.set(&s.lead, allow(json!(["manage_roles", "mute_members"]))).await;
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let lead = details["roles"].as_array().unwrap().iter().find(|r| r["id"] == s.lead).unwrap();
    assert_eq!(lead["own_only"], json!(["mute_members"]));
    s.change(&s.ann, &s.lead, json!({ "own_only": ["kick_members"] })).await.ok(400);
    let boss = json!({ "permissions": ["administrator"], "own_only": ["administrator"],
        "knows_parts": true });
    s.change(&s.ann, &s.host, boss).await.ok(400);

    // Another role that lets them give it is enough, and then it can be lifted here too.
    let free = s.new_role("Free", json!({ "permissions": ["mute_members"] })).await;
    s.give(&s.bob, &free).await;
    s.change(&s.bob, &s.builder, json!({ "never": ["mute_members"] })).await.ok(200);
}

#[sqlx::test]
async fn a_role_names_others_that_may_hand_it_out(db: PgPool) {
    let s = Scene::start(db).await;
    assert_eq!(s.gives(&s.cat, &s.dan, &s.builder).await, 403);
    let role = s.set(&s.builder, json!({ "givers": [s.host] })).await;
    assert_eq!(role["givers"], json!([s.host]));

    // Cat has nothing that the role allows, and still gives it to others, but not to herself.
    assert!(!s.may(&s.cat, "make_channels").await);
    assert_eq!(s.gives(&s.cat, &s.dan, &s.builder).await, 204);
    assert!(s.may(&s.dan, "make_channels").await);
    assert_eq!(s.gives(&s.cat, &s.cat, &s.builder).await, 403);
    // Only this role, and only with the named one.
    assert_eq!(s.gives(&s.cat, &s.dan, &s.host).await, 403);
    assert_eq!(s.gives(&s.dan, &s.eve, &s.builder).await, 403);
    // She takes it only from people below her, and not from herself.
    s.cat.delete(&s.held(&s.dan, &s.builder)).await.ok(204);
    s.give(&s.bob, &s.builder).await;
    s.cat.delete(&s.held(&s.bob, &s.builder)).await.ok(403);
    s.give(&s.cat, &s.builder).await;
    s.cat.delete(&s.held(&s.cat, &s.builder)).await.ok(403);

    // Not during a timeout, or with a role that says never.
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.cat.id);
    let _ = s.ann.put(&timeout, json!({ "minutes": 5 })).await;
    assert_eq!(s.gives(&s.cat, &s.dan, &s.builder).await, 403);
    s.ann.delete(&timeout).await.ok(204);
    s.set(&s.host, json!({ "never": ["give_roles"] })).await;
    assert_eq!(s.gives(&s.cat, &s.dan, &s.builder).await, 403);
    s.set(&s.host, json!({ "never": [] })).await;
    // Not at or above her own rank.
    s.set(&s.builder, json!({ "position": 2 })).await;
    assert_eq!(s.gives(&s.cat, &s.dan, &s.builder).await, 403);
    s.set(&s.builder, json!({ "position": 1 })).await;
    assert_eq!(s.gives(&s.cat, &s.dan, &s.builder).await, 204);
}

#[sqlx::test]
async fn only_someone_who_could_give_a_role_says_who_else_may(db: PgPool) {
    let s = Scene::start(db).await;
    let name_host = json!({ "givers": [s.host] });
    s.change(&s.bob, &s.builder, name_host.clone()).await.ok(200);
    s.change(&s.bob, &s.builder, json!({ "givers": [] })).await.ok(200);
    // Without all that it allows, also in a channel, or without the permission to give roles.
    s.set(
        &s.builder,
        json!({ "permissions": ["make_channels", "view_log"],
        "knows_parts": true }),
    )
    .await;
    s.change(&s.bob, &s.builder, name_host.clone()).await.ok(403);
    s.set(&s.builder, json!({ "permissions": ["make_channels"], "knows_parts": true })).await;
    let own = format!("/channels/{}/overrides/{}", s.text, s.builder);
    let allow = |name: &str| json!({ "allow": [name], "knows_parts": true });
    s.ann.put(&own, allow("manage_messages")).await.ok(204);
    s.change(&s.bob, &s.builder, name_host.clone()).await.ok(403);
    s.ann.put(&own, json!({})).await.ok(204);
    let less: Vec<_> = LEAD.iter().filter(|name| **name != "give_roles").collect();
    s.set(&s.lead, json!({ "permissions": less, "knows_parts": true })).await;
    s.change(&s.bob, &s.builder, name_host.clone()).await.ok(403);
    // Being named does not let Cat name others. She can't change roles at all.
    s.set(&s.builder, name_host.clone()).await;
    s.change(&s.cat, &s.builder, json!({ "givers": [] })).await.ok(403);

    let late = json!({ "givers": [], "expected_givers": [] });
    s.change(&s.ann, &s.builder, late).await.ok(409);
    s.change(&s.ann, &s.builder, json!({ "givers": [s.builder] })).await.ok(400);
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let everyone = text(&details["roles"].as_array().unwrap().last().unwrap()["id"]);
    s.change(&s.ann, &s.builder, json!({ "givers": [everyone] })).await.ok(400);
    s.change(&s.ann, &everyone, name_host).await.ok(400);
}

#[sqlx::test]
async fn a_role_that_others_hand_out_never_changes_roles(db: PgPool) {
    let s = Scene::start(db).await;
    let strong = ["administrator", "manage_roles", "give_roles", "change_channel_permissions"];
    let allow = |name: &str| json!({ "permissions": ["make_channels", name], "knows_parts": true });
    for name in strong {
        // First the permission and then the others, the other way around, and both at once.
        s.set(&s.builder, allow(name)).await;
        s.change(&s.ann, &s.builder, json!({ "givers": [s.host] })).await.ok(400);
        s.set(&s.builder, allow("view_log")).await;
        s.set(&s.builder, json!({ "givers": [s.host] })).await;
        s.change(&s.ann, &s.builder, allow(name)).await.ok(400);
        s.set(&s.builder, json!({ "givers": [] })).await;
        let mut both = allow(name);
        both["givers"] = json!([s.host]);
        s.change(&s.ann, &s.builder, both).await.ok(400);
    }
    // The same through a channel or a group, one that is new too.
    let own = format!("/channels/{}/overrides/{}", s.text, s.builder);
    let here = json!({ "allow": ["give_roles"], "knows_parts": true });
    s.ann.put(&own, here.clone()).await.ok(204);
    s.change(&s.ann, &s.builder, json!({ "givers": [s.host] })).await.ok(400);
    s.ann.put(&own, json!({ "knows_parts": true })).await.ok(204);
    s.set(&s.builder, json!({ "givers": [s.host] })).await;
    s.ann.put(&own, here.clone()).await.ok(400);
    let mut with = here;
    with["role_id"] = json!(s.builder);
    let body = json!({ "name": "new", "kind": "text", "overrides": [with] });
    s.ann.post(&format!("/servers/{}/channels", s.id), body).await.ok(400);

    // No chains, in either direction.
    s.change(&s.ann, &s.host, json!({ "givers": [s.lead] })).await.ok(400);
    let low = s.new_role("Low", json!({})).await;
    s.change(&s.ann, &low, json!({ "givers": [s.builder] })).await.ok(400);
}

/// Bob may give the host role, which allows nothing. Cat would get more from it than Bob has,
/// and could pass it back to him.
#[sqlx::test]
async fn nobody_gets_around_it_with_the_help_of_a_friend(db: PgPool) {
    let s = Scene::start(db).await;
    s.take(&s.cat, &s.host).await;
    assert_eq!(s.gives(&s.bob, &s.cat, &s.host).await, 204);
    s.take(&s.cat, &s.host).await;
    s.set(
        &s.builder,
        json!({ "permissions": ["view_log"], "givers": [s.host],
        "knows_parts": true }),
    )
    .await;
    assert_eq!(s.gives(&s.bob, &s.cat, &s.host).await, 403);
    let invites = format!("/servers/{}/invites", s.id);
    s.bob.post(&invites, json!({ "role_id": s.host })).await.ok(403);
    // Whoever could give both may.
    s.set(&s.builder, json!({ "permissions": ["make_channels"], "knows_parts": true })).await;
    assert_eq!(s.gives(&s.bob, &s.cat, &s.host).await, 204);

    // A role for whoever makes a temporary channel would reach the one who chooses it.
    let strong = json!({ "permissions": ["manage_server"], "knows_parts": true });
    s.set(&s.host, strong).await;
    let choose = json!({ "temporary_role_id": s.builder });
    s.cat.patch(&format!("/servers/{}", s.id), choose).await.ok(403);
}

#[sqlx::test]
async fn in_one_channel_they_give_only_what_they_have_there(db: PgPool) {
    let s = Scene::start(db).await;
    s.set(
        &s.builder,
        json!({ "permissions": ["speak", "mute_members"], "givers": [s.host],
        "knows_parts": true }),
    )
    .await;
    let here =
        |who: &Client| format!("/channels/{}/members/{}/roles/{}", s.voice, who.id, s.builder);
    s.cat.put(&here(&s.dan), Value::Null).await.ok(403);
    s.set(&s.builder, json!({ "permissions": ["speak"], "knows_parts": true })).await;
    s.cat.put(&here(&s.dan), Value::Null).await.ok(204);
    s.cat.put(&here(&s.cat), Value::Null).await.ok(403);
    s.eve.put(&here(&s.dan), Value::Null).await.ok(403);
    s.cat.delete(&here(&s.dan)).await.ok(204);
    s.ann.put(&here(&s.bob), Value::Null).await.ok(204);
    s.cat.delete(&here(&s.bob)).await.ok(403);
    // Someone who holds the named role only there does it only there.
    let host = format!("/channels/{}/members/{}/roles/{}", s.voice, s.eve.id, s.host);
    s.ann.put(&host, Value::Null).await.ok(204);
    s.eve.put(&here(&s.dan), Value::Null).await.ok(204);
    assert_eq!(s.gives(&s.eve, &s.dan, &s.builder).await, 403);
}

#[sqlx::test]
async fn an_invite_follows_the_same_rules(db: PgPool) {
    let s = Scene::start(db).await;
    s.set(&s.host, json!({ "permissions": ["create_invites"], "knows_parts": true })).await;
    let invites = format!("/servers/{}/invites", s.id);
    let wanted = json!({ "role_id": s.builder, "max_uses": 5 });
    s.cat.post(&invites, wanted.clone()).await.ok(403);
    s.set(&s.builder, json!({ "givers": [s.host] })).await;
    let invite = s.cat.post(&invites, wanted).await.ok(201);
    let code = text(&invite["code"]);
    let listed = s.cat.get(&invites).await.ok(200);
    assert_eq!(listed[0]["code"], json!(code));

    let sign_up = async |name: &str| {
        let body = json!({ "username": name, "password": PASSWORD,
            "invite": code });
        let reply = s.server.anyone().post("/register", body).await;
        s.server.signed_in(reply.ok(201))
    };
    let fay = sign_up("fay").await;
    assert!(s.may(&fay, "make_channels").await);
    // What counts is whether Cat may still give it when someone joins.
    s.set(&s.builder, json!({ "givers": [] })).await;
    let gus = sign_up("gus").await;
    assert!(!s.may(&gus, "make_channels").await);
    assert_eq!(s.cat.get(&invites).await.ok(200)[0]["code"], Value::Null);
}

#[sqlx::test]
async fn the_answers_and_the_log_show_it(db: PgPool) {
    let s = Scene::start(db).await;
    s.give(&s.dan, &s.builder).await;
    // A trial run says who can hand out more, and who can no longer act.
    let path = format!("/servers/{}/roles/{}?dry_run=true", s.id, s.builder);
    let trial = async |body: Value| s.ann.patch(&path, body).await.ok(200);
    let named = json!({ "givers": [s.host], "protection": { "mute": [s.host], "whisper": [] } });
    let effect = trial(named.clone()).await;
    assert_eq!(effect["handed_out_by"], json!([s.host]));
    assert_eq!(effect["handed_out"], json!(["make_channels"]));
    let stopped = &effect["protection"]["mute"]["stopped"];
    assert_eq!(stopped, &json!([s.bob.id]));
    // Whispers don't go by rank, and everyone may whisper at first.
    assert_eq!(effect["protection"]["whisper"]["stopped"].as_array().unwrap().len(), 4);
    assert_eq!(s.mutes(&s.bob, &s.dan).await, 204, "nothing was saved");

    s.set(&s.builder, named).await;
    let entry = s.newest_entry().await;
    assert_eq!(entry["action"], "role_updated");
    assert_eq!(entry["details"]["givers"], json!({ "from": [], "to": ["Host"] }));
    assert_eq!(
        entry["details"]["protection"],
        json!({ "from": {}, "to": { "mute": ["Host"], "whisper": [] } })
    );
    let more = json!({ "permissions": ["make_channels", "view_log"], "knows_parts": true });
    let effect = trial(more).await;
    assert_eq!(effect["handed_out_by"], json!([s.host]));
    assert_eq!(effect["handed_out"], json!(["view_log"]));
    assert_eq!(effect["people"][0]["gained_to_give"], json!(["view_log"]));

    let dan = s.explained(&s.dan).await;
    assert_eq!(
        dan["protected_by"],
        json!([{ "role_id": s.builder, "protection": { "mute": [s.host], "whisper": [] } }])
    );
    assert_eq!(dan["hands_out"], json!([]));
    assert_eq!(s.explained(&s.cat).await["hands_out"], json!([s.builder]));
    s.set(&s.lead, json!({ "own_only": ["mute_members"] })).await;
    let bob = s.explained(&s.bob).await;
    let mute = bob["permissions"].as_array().unwrap().iter();
    let mute = mute.clone().find(|one| one["permission"] == "mute_members").unwrap();
    assert_eq!((&mute["allowed"], &mute["may_give"]), (&json!(true), &json!(false)));

    let preview = format!("/servers/{}/preview?user_id={}", s.id, s.bob.id);
    let seen = s.ann.get(&preview).await.ok(200);
    assert_eq!(seen["own_only"], json!(["mute_members"]));
    let preview = format!("/servers/{}/preview?role_id={}", s.id, s.host);
    assert_eq!(s.ann.get(&preview).await.ok(200)["hands_out"], json!([s.builder]));
}
