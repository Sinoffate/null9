//! What a role always allows, and what it never does.

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, TestServer, text};

struct Scene {
    server: TestServer,
    /// The owner.
    ann: Client,
    /// Changes and gives roles, but is no administrator.
    bob: Client,
    dan: Client,
    id: String,
    text: String,
    /// Only the owner and administrators see it.
    hidden: String,
    everyone: String,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let bob = server.join(&ann, &id, "bob").await;
        let dan = server.join(&ann, &id, "dan").await;
        let details = ann.get(&format!("/servers/{id}")).await.ok(200);
        let everyone = text(&details["roles"][0]["id"]);
        let deny = json!([{ "role_id": everyone, "deny": ["view_channel"], "knows_parts": true }]);
        let body = json!({ "name": "hidden", "kind": "text", "overrides": deny });
        let hidden = ann.post(&format!("/servers/{id}/channels"), body).await.ok(201);
        let hidden = text(&hidden["id"]);
        let scene = Self { server, ann, bob, dan, id, text: channel, hidden, everyone };
        let staff = ["manage_roles", "give_roles", "explain_access", "kick_members"];
        let role = scene.new_role(json!({ "permissions": staff })).await;
        scene.give(&scene.bob, &role).await;
        scene
    }

    fn role(&self, role: &str) -> String {
        format!("/servers/{}/roles/{role}", self.id)
    }

    fn held(&self, who: &Client, role: &str) -> String {
        format!("/servers/{}/members/{}/roles/{role}", self.id, who.id)
    }

    async fn make(&self, who: &Client, mut body: Value) -> crate::common::Reply {
        body["name"] = json!("R");
        body["knows_parts"] = json!(true);
        who.post(&format!("/servers/{}/roles", self.id), body).await
    }

    /// Ann makes one below all the others.
    async fn new_role(&self, body: Value) -> String {
        text(&self.make(&self.ann, body).await.ok(201)["id"])
    }

    async fn give(&self, who: &Client, role: &str) {
        self.ann.put(&self.held(who, role), Value::Null).await.ok(204);
    }

    async fn sees(&self, who: &Client, channel: &str) -> bool {
        let details = who.get(&format!("/servers/{}", self.id)).await.ok(200);
        details["channels"].as_array().unwrap().iter().any(|c| c["id"] == channel)
    }

    async fn sends(&self, who: &Client) -> bool {
        who.post_message(&self.text, json!({ "body": "hello" })).await.status == 201
    }

    /// How a permission of someone in a channel is settled.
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
async fn never_beats_everything_but_the_owner_and_administrators(db: PgPool) {
    let s = Scene::start(db).await;
    assert!(s.sends(&s.dan).await);
    let muted = s.new_role(json!({ "never": ["send_messages"] })).await;
    let loud = json!({ "permissions": ["send_messages"], "always": ["send_messages"] });
    let loud = s.new_role(loud).await;
    let allow = json!({ "allow": ["send_messages"], "knows_parts": true });
    for person in [&s.ann, &s.dan] {
        s.give(person, &muted).await;
        s.give(person, &loud).await;
        let path = format!("/channels/{}/overrides/members/{}", s.text, person.id);
        s.ann.put(&path, allow.clone()).await.ok(204);
    }
    assert!(!s.sends(&s.dan).await);
    assert!(s.sends(&s.ann).await, "the owner");
    let expected = (false, json!("never"), json!([muted]));
    assert_eq!(s.why(&s.text, &s.dan, "send_messages").await, expected);
    // The preview of the role shows it too.
    let path = format!("/servers/{}/preview?role_id={muted}", s.id);
    let seen = s.ann.get(&path).await.ok(200);
    assert!(!seen["permissions"].as_array().unwrap().contains(&json!("send_messages")));

    let admin = s.new_role(json!({ "permissions": ["administrator"] })).await;
    s.give(&s.dan, &admin).await;
    assert!(s.sends(&s.dan).await);
    assert_eq!(s.why(&s.text, &s.dan, "send_messages").await.1, "administrator");
    s.ann.delete(&s.held(&s.dan, &admin)).await.ok(204);
    assert!(!s.sends(&s.dan).await);
    s.ann.delete(&s.held(&s.dan, &muted)).await.ok(204);
    assert!(s.sends(&s.dan).await);
}

#[sqlx::test]
async fn never_seeing_channels_hides_all_of_them(db: PgPool) {
    let s = Scene::start(db).await;
    let blind = s.new_role(json!({ "never": ["view_channel"] })).await;
    let path = format!("/channels/{}/overrides/members/{}", s.hidden, s.dan.id);
    let allow = json!({ "allow": ["view_channel"], "knows_parts": true });
    s.ann.put(&path, allow).await.ok(204);
    assert!(s.sees(&s.dan, &s.hidden).await);
    s.give(&s.dan, &blind).await;
    assert!(!s.sees(&s.dan, &s.hidden).await && !s.sees(&s.dan, &s.text).await);
    let viewers = s.ann.get(&format!("/channels/{}/people", s.text)).await.ok(200);
    assert!(!viewers.as_array().unwrap().contains(&json!(s.dan.id)));
}

#[sqlx::test]
async fn never_seeing_channels_hides_deleted_ones_in_the_log_too(db: PgPool) {
    let s = Scene::start(db).await;
    let reader = s.new_role(json!({ "permissions": ["view_log"] })).await;
    for who in [&s.bob, &s.dan] {
        s.give(who, &reader).await;
    }
    let blind = s.new_role(json!({ "never": ["view_channel"] })).await;
    let inner = async |name: &str| {
        let group = json!({ "name": name });
        let group = s.ann.post(&format!("/servers/{}/groups", s.id), group).await.ok(201);
        let body = json!({ "name": name, "kind": "text", "group_id": group["id"] });
        let channel = s.ann.post(&format!("/servers/{}/channels", s.id), body).await.ok(201);
        (text(&group["id"]), text(&channel["id"]))
    };
    let seen = async |who: &Client, channel: &str| {
        let log = who.get(&format!("/servers/{}/log", s.id)).await.ok(200);
        log.to_string().contains(channel)
    };

    // Everyone could see the first. Of the second, a role held only in its group kept Cat out.
    let (_, open) = inner("open").await;
    let (group, closed) = inner("closed").await;
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    s.give(&cat, &reader).await;
    let held = format!("/servers/{}/groups/{group}/members/{}/roles/{blind}", s.id, cat.id);
    s.ann.put(&held, Value::Null).await.ok(204);
    assert!(!seen(&cat, &closed).await && seen(&cat, &open).await);
    s.give(&s.dan, &blind).await;
    for channel in [&open, &closed] {
        s.ann.delete(&format!("/channels/{channel}")).await.ok(204);
    }
    assert!(seen(&s.ann, &open).await && seen(&s.ann, &closed).await);
    assert!(seen(&s.bob, &open).await && seen(&cat, &open).await);
    assert!(!seen(&s.dan, &open).await && !seen(&s.dan, &closed).await);
    assert!(!seen(&cat, &closed).await);
}

#[sqlx::test]
async fn no_channel_can_deny_what_a_role_always_allows(db: PgPool) {
    let s = Scene::start(db).await;
    let role = json!({ "permissions": ["view_channel"], "always": ["view_channel"] });
    let role = s.new_role(role).await;
    s.give(&s.dan, &role).await;
    let path = format!("/channels/{}/overrides/members/{}", s.hidden, s.dan.id);
    let deny = json!({ "deny": ["view_channel", "send_messages"], "knows_parts": true });
    s.ann.put(&path, deny).await.ok(204);
    assert!(s.sees(&s.dan, &s.hidden).await);
    let expected = (true, json!("always"), json!([role]));
    assert_eq!(s.why(&s.hidden, &s.dan, "view_channel").await, expected);
    assert!(!s.why(&s.hidden, &s.dan, "send_messages").await.0, "it gives nothing else");
    let viewers = s.ann.get(&format!("/channels/{}/people", s.hidden)).await.ok(200);
    assert!(viewers.as_array().unwrap().contains(&json!(s.dan.id)));

    // A timeout still comes last.
    let speaker = json!({ "permissions": ["send_messages"], "always": ["send_messages"] });
    s.give(&s.dan, &s.new_role(speaker).await).await;
    assert!(s.sends(&s.dan).await);
    let path = format!("/servers/{}/timeouts/{}", s.id, s.dan.id);
    s.ann.put(&path, json!({ "minutes": 5 })).await.ok(200);
    assert!(!s.sends(&s.dan).await);
}

#[sqlx::test]
async fn only_administrators_change_what_a_role_always_allows(db: PgPool) {
    let s = Scene::start(db).await;
    let always = json!({ "permissions": ["view_channel"], "always": ["view_channel"] });
    s.make(&s.bob, always.clone()).await.ok(403);
    let role = s.new_role(always.clone()).await;
    let plain = s.new_role(json!({ "permissions": ["view_channel"] })).await;
    let change = async |role: &str, body: Value| s.bob.patch(&s.role(role), body).await.status;
    assert_eq!(change(&plain, always.clone()).await, 403);
    assert_eq!(change(&role, json!({ "always": [] })).await, 403);
    // Neither by leaving it out, as an app does that knows nothing of it.
    let without = json!({ "permissions": [], "knows_parts": true });
    assert_eq!(change(&role, without.clone()).await, 403);
    assert_eq!(change(&role, json!({ "name": "Still possible" })).await, 200);

    // The role opens channels that Bob does not see, so he can't hand it out either.
    s.bob.put(&s.held(&s.dan, &role), Value::Null).await.ok(403);
    s.bob.delete(&s.role(&role)).await.ok(403);
    s.give(&s.dan, &role).await;
    s.bob.delete(&s.held(&s.dan, &role)).await.ok(403);
    // Once his own roles say the same, he can.
    let own = s.new_role(always).await;
    s.give(&s.bob, &own).await;
    s.bob.delete(&s.held(&s.dan, &role)).await.ok(204);
    s.bob.put(&s.held(&s.dan, &role), Value::Null).await.ok(204);
    assert_eq!(change(&role, json!({ "always": [] })).await, 403, "changing it stays theirs");

    let changed = s.ann.patch(&s.role(&role), without).await.ok(200);
    assert_eq!((&changed["permissions"], &changed["always"]), (&json!([]), &json!([])));
}

#[sqlx::test]
async fn an_invite_gives_no_more_than_its_maker_could(db: PgPool) {
    let s = Scene::start(db).await;
    let role = json!({ "permissions": ["view_channel"], "always": ["view_channel"] });
    let role = s.new_role(role).await;
    let body = json!({ "role_id": role });
    let inviter = s.new_role(json!({ "permissions": ["create_invites"] })).await;
    s.give(&s.bob, &inviter).await;
    s.bob.post(&format!("/servers/{}/invites", s.id), body.clone()).await.ok(403);
    s.ann.post(&format!("/servers/{}/invites", s.id), body).await.ok(201);
}

#[sqlx::test]
async fn never_takes_what_taking_away_takes(db: PgPool) {
    let s = Scene::start(db).await;
    let say = |never: &[&str]| json!({ "never": never });
    s.make(&s.bob, say(&["send_messages"])).await.ok(201);
    s.make(&s.bob, say(&["ban_members"])).await.ok(403);
    let banless = s.new_role(say(&["ban_members"])).await;
    let quiet = s.new_role(say(&["send_messages"])).await;
    let change = async |role: &str, body: Value| s.bob.patch(&s.role(role), body).await.status;
    assert_eq!(change(&banless, say(&[])).await, 403);
    assert_eq!(change(&banless, json!({ "name": "Still possible" })).await, 200);
    s.bob.put(&s.held(&s.dan, &banless), Value::Null).await.ok(403);
    s.bob.delete(&s.role(&banless)).await.ok(403);
    s.give(&s.dan, &banless).await;
    s.bob.delete(&s.held(&s.dan, &banless)).await.ok(403);
    s.bob.put(&s.held(&s.dan, &quiet), Value::Null).await.ok(204);
    assert!(!s.sends(&s.dan).await);
    assert_eq!(change(&quiet, say(&[])).await, 200);
    assert!(s.sends(&s.dan).await);

    // Someone held back by a role can't free themselves, or anyone else.
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let roles = details["roles"].as_array().unwrap();
    let everyone = roles.iter().find(|role| role["id"] == s.everyone.as_str()).unwrap();
    let mut allowed = everyone["permissions"].as_array().unwrap().clone();
    allowed.retain(|name| name != "send_messages");
    let body = json!({
        "permissions": allowed, "never": ["send_messages"], "knows_parts": true,
    });
    s.bob.patch(&s.role(&s.everyone), body).await.ok(200);
    assert!(!s.sends(&s.bob).await && s.sends(&s.ann).await);
    assert_eq!(change(&s.everyone, say(&[])).await, 403);
}

#[sqlx::test]
async fn a_role_says_one_thing_about_each_permission(db: PgPool) {
    let s = Scene::start(db).await;
    let refused = [
        json!({ "permissions": ["speak"], "never": ["speak"] }),
        json!({ "always": ["speak"] }),
        json!({ "permissions": ["kick_members"], "always": ["kick_members"] }),
        json!({ "permissions": ["administrator"], "always": ["administrator"] }),
        json!({ "never": ["administrator"] }),
    ];
    for body in refused {
        s.make(&s.ann, body).await.ok(400);
    }
    let says = json!({ "permissions": ["speak"], "always": ["speak"], "never": ["connect"] });
    let role = s.new_role(says).await;
    let change = async |body: Value| s.ann.patch(&s.role(&role), body).await;
    change(json!({ "never": ["speak"] })).await.ok(400);

    // An app that knows neither shows both by their effect, and what it sends counts.
    let kept = change(json!({ "permissions": ["speak", "whisper"] })).await.ok(200);
    assert_eq!((&kept["always"], &kept["never"]), (&json!(["speak"]), &json!(["connect"])));
    let old = change(json!({ "permissions": ["connect", "whisper"] })).await.ok(200);
    assert_eq!((&old["always"], &old["never"]), (&json!([]), &json!([])));

    // Two people who change the role at the same time.
    change(json!({ "expected_never": ["speak"], "never": [] })).await.ok(409);
    change(json!({ "expected_always": ["speak"], "always": [] })).await.ok(409);
    let body = json!({
        "expected_never": [], "expected_always": [], "never": ["poke"], "always": ["connect"],
    });
    change(body).await.ok(200);
    let entry = s.newest_entry().await;
    assert_eq!(entry["details"]["never"], json!({ "from": [], "to": ["poke"] }));
    assert_eq!(entry["details"]["always"], json!({ "from": [], "to": ["connect"] }));
    s.ann.delete(&s.role(&role)).await.ok(204);
    let entry = s.newest_entry().await;
    assert_eq!(entry["details"]["never"], json!(["poke"]));
    assert_eq!(entry["details"]["always"], json!(["connect"]));
}

#[sqlx::test]
async fn a_trial_run_says_who_gains_and_which_channels_open(db: PgPool) {
    let s = Scene::start(db).await;
    let role = s.new_role(json!({ "permissions": ["view_channel"] })).await;
    s.give(&s.dan, &role).await;
    let try_it = async |who: &Client, role: &str, body: Value| {
        who.patch(&format!("{}?dry_run=true", s.role(role)), body).await.ok(200)
    };
    let opened = try_it(&s.ann, &role, json!({ "always": ["view_channel"] })).await;
    assert_eq!(opened["opened_channels"], json!([s.hidden]));
    assert_eq!(opened["people"].as_array().unwrap().len(), 1);
    assert_eq!(opened["people"][0]["user_id"], s.dan.id.as_str());
    let gained = opened["people"][0]["gained"].as_array().unwrap();
    assert!(gained.contains(&json!("view_channel")));
    assert!(!s.sees(&s.dan, &s.hidden).await, "nothing was saved");

    // Someone who can see it only by an exception loses it. Bob does not see that channel, so
    // nothing tells him about it.
    let path = format!("/channels/{}/overrides/members/{}", s.hidden, s.dan.id);
    let allow = json!({ "allow": ["view_channel", "whisper"], "knows_parts": true });
    s.ann.put(&path, allow).await.ok(204);
    let everyone = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let everyone = everyone["roles"].as_array().unwrap().last().unwrap()["permissions"].clone();
    let mut fewer = everyone.as_array().unwrap().clone();
    fewer.retain(|name| name != "whisper");
    let fewer = json!({ "permissions": fewer, "knows_parts": true });
    s.ann.patch(&s.role(&s.everyone), fewer).await.ok(200);
    let whisperer = s.new_role(json!({ "permissions": ["whisper"] })).await;
    s.give(&s.bob, &whisperer).await;
    let never = json!({ "never": ["whisper"] });
    let lost = try_it(&s.ann, &role, never.clone()).await;
    assert_eq!(lost["people"][0]["lost"], json!(["whisper"]));
    assert_eq!(lost["opened_channels"], json!([]));
    assert_eq!(try_it(&s.bob, &role, never).await["people"], json!([]));
}

#[sqlx::test]
async fn never_silences_a_join_sound(db: PgPool) {
    let s = Scene::start(db).await;
    let may = async |who: &Client| -> bool {
        sqlx::query_scalar(
            "SELECT may_use_join_sound(m) FROM members m WHERE server_id = $1::uuid
             AND user_id = $2::uuid",
        )
        .bind(&s.id)
        .bind(&who.id)
        .fetch_one(&s.server.db)
        .await
        .unwrap()
    };
    assert!(may(&s.dan).await && may(&s.ann).await);
    let silent = s.new_role(json!({ "never": ["use_join_sound"] })).await;
    for who in [&s.ann, &s.dan] {
        s.give(who, &silent).await;
    }
    assert!(!may(&s.dan).await && may(&s.ann).await && may(&s.bob).await);
    let admin = s.new_role(json!({ "permissions": ["administrator"] })).await;
    s.give(&s.dan, &admin).await;
    assert!(may(&s.dan).await);
}
