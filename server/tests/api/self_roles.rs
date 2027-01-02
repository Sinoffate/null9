//! Roles that people give themselves on the welcome page.

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, TestServer, text};

struct Scene {
    server: TestServer,
    /// The owner.
    ann: Client,
    bob: Client,
    id: String,
    everyone: String,
    /// A channel that only `rust` opens.
    hidden: String,
    rust: String,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let bob = server.join(&ann, &id, "bob").await;
        let details = ann.get(&format!("/servers/{id}")).await.ok(200);
        let everyone = text(&details["roles"][0]["id"]);
        let made = json!({ "name": "rust", "kind": "text" });
        let hidden = ann.post(&format!("/servers/{id}/channels"), made).await.ok(201);
        let hidden = text(&hidden["id"]);
        let mut s = Self { server, ann, bob, id, everyone, hidden, rust: String::new() };
        s.rust = s.role("Rust", json!([])).await;
        s.say(&s.everyone, json!({ "deny": ["view_channel"] })).await.ok(204);
        let opens = json!({ "allow": ["view_channel", "send_messages"] });
        s.say(&s.rust, opens).await.ok(204);
        s
    }

    fn path(&self, rest: &str) -> String {
        format!("/servers/{}{rest}", self.id)
    }

    async fn role(&self, name: &str, permissions: Value) -> String {
        let role = json!({ "name": name, "permissions": permissions, "knows_parts": true });
        text(&self.ann.post(&self.path("/roles"), role).await.ok(201)["id"])
    }

    /// Changes what the hidden channel says about a role.
    async fn say(&self, role: &str, mut rules: Value) -> crate::common::Reply {
        rules["knows_parts"] = json!(true);
        self.ann.put(&format!("/channels/{}/overrides/{role}", self.hidden), rules).await
    }

    async fn give(&self, person: &Client, role: &str) {
        let path = self.path(&format!("/members/{}/roles/{role}", person.id));
        self.ann.put(&path, Value::Null).await.ok(204);
    }

    async fn mark(&self, who: &Client, roles: &[&str]) -> crate::common::Reply {
        who.put(&self.path("/welcome/roles"), json!({ "role_ids": roles })).await
    }

    /// Marks these roles, and asks about them on a page that is on.
    async fn offer(&self, roles: &[&str]) {
        self.mark(&self.ann, roles).await.ok(200);
        self.ask(roles, true).await;
    }

    async fn ask(&self, roles: &[&str], is_on: bool) {
        let answers: Vec<_> =
            roles.iter().map(|id| json!({ "text": "One", "role_id": id })).collect();
        let questions = json!([{ "text": "What?", "answers": answers }]);
        let page = json!({ "is_on": is_on, "text": "", "channel_ids": [], "questions": questions });
        self.ann.put(&self.path("/welcome"), page).await.ok(204);
    }

    async fn choose(&self, who: &Client, pick: &[&str], drop: &[&str]) -> Value {
        let choice = json!({ "pick": pick, "drop": drop });
        who.put(&self.path("/welcome/choice"), choice).await.ok(200)
    }

    async fn opens_for(&self, who: &Client) -> bool {
        who.get(&format!("/channels/{}/messages", self.hidden)).await.status == 200
    }
}

fn outcome(picked: &[&str], dropped: &[&str], refused: &[&str]) -> Value {
    json!({ "picked": picked, "dropped": dropped, "refused": refused })
}

#[sqlx::test]
async fn a_picked_role_opens_its_channels_and_can_be_dropped(db: PgPool) {
    let s = Scene::start(db).await;
    let plain = s.role("Plain", json!([])).await;
    s.offer(&[&s.rust]).await;
    let new = s.server.join(&s.ann, &s.id, "new").await;
    assert_eq!(new.get(&s.path("/welcome")).await.ok(200)["is_due"], true);
    assert!(!s.opens_for(&new).await);
    let mut live = new.live(json!({})).await;
    live.next_of("ready").await;

    // The others count, whatever is wrong with some.
    let nobody = "00000000-0000-0000-0000-000000000000";
    let done = s.choose(&new, &[&s.rust, &plain, &s.everyone, nobody], &[]).await;
    assert_eq!(done, outcome(&[&s.rust], &[], &[&plain, &s.everyone, nobody]));
    assert!(s.opens_for(&new).await);
    assert_eq!(live.next().await["kind"], "access_changed");
    assert_eq!(live.next().await["type"], "welcome_seen");
    assert_eq!(new.get(&s.path("/welcome")).await.ok(200)["is_due"], false);
    // Again changes nothing.
    assert_eq!(s.choose(&new, &[&s.rust], &[]).await, outcome(&[], &[], &[]));

    s.give(&new, &plain).await;
    assert_eq!(s.choose(&new, &[], &[&s.rust, &plain]).await, outcome(&[], &[&s.rust], &[&plain]));
    assert!(!s.opens_for(&new).await);

    let log = s.ann.get(&s.path(&format!("/log?actor_id={}", new.id))).await.ok(200);
    for (entry, action) in [(0, "role_dropped"), (1, "role_picked")] {
        let entry = &log["entries"][entry];
        assert_eq!((&entry["action"], &entry["role_id"]), (&json!(action), &json!(s.rust)));
        assert_eq!(
            (&entry["user_id"], &entry["details"]),
            (&json!(new.id), &json!({ "name": "Rust" }))
        );
    }
}

#[sqlx::test]
async fn only_what_the_page_offers_now_can_be_picked(db: PgPool) {
    let s = Scene::start(db).await;
    let refused = outcome(&[], &[], &[&s.rust]);
    assert_eq!(s.choose(&s.bob, &[&s.rust], &[]).await, refused, "neither marked nor asked");
    s.mark(&s.ann, &[&s.rust]).await.ok(200);
    assert_eq!(s.choose(&s.bob, &[&s.rust], &[]).await, refused, "not asked");
    s.ask(&[&s.rust], false).await;
    assert_eq!(s.choose(&s.bob, &[&s.rust], &[]).await, refused, "the page is off");
    s.ask(&[&s.rust], true).await;

    let eve = s.server.admin("eve").await;
    let choice = json!({ "pick": [s.rust] });
    eve.put(&s.path("/welcome/choice"), choice.clone()).await.ok(404);
    let timeout = s.path(&format!("/timeouts/{}", s.bob.id));
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    s.bob.put(&s.path("/welcome/choice"), choice).await.ok(403);
    s.ann.delete(&timeout).await.ok(204);

    // An exception for one person wins over the role, so it keeps them out.
    let path = format!("/channels/{}/overrides/members/{}", s.hidden, s.bob.id);
    s.ann.put(&path, json!({ "deny": ["view_channel"] })).await.ok(204);
    assert_eq!(s.choose(&s.bob, &[&s.rust], &[]).await, outcome(&[&s.rust], &[], &[]));
    assert!(!s.opens_for(&s.bob).await);
    s.ann.put(&path, json!({})).await.ok(204);
    assert!(s.opens_for(&s.bob).await);

    // Taking the mark away takes its answers off the page. Whoever has the role keeps it.
    s.mark(&s.ann, &[]).await.ok(200);
    let page = s.bob.get(&s.path("/welcome")).await.ok(200);
    assert_eq!(page["page"]["questions"], json!([]));
    assert_eq!(s.choose(&s.bob, &[], &[&s.rust]).await, refused);
    assert!(s.opens_for(&s.bob).await);
}

/// Every permission but those to take part keeps a role from being marked, and can't be
/// added to one that is, neither in the role itself nor in a channel.
#[sqlx::test]
async fn a_marked_role_never_gets_more_than_taking_part(db: PgPool) {
    let s = Scene::start(db).await;
    let taking_part = [
        "view_channel",
        "send_messages",
        "add_reactions",
        "attach_files",
        "connect",
        "speak",
        "use_camera",
        "share_screen",
        "share_sound",
    ];
    let all = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200)["permissions"].clone();
    let all: Vec<&str> = all.as_array().unwrap().iter().map(|p| p.as_str().unwrap()).collect();
    assert!(taking_part.iter().all(|p| all.contains(p)));

    let role = s.path(&format!("/roles/{}", s.rust));
    s.offer(&[&s.rust]).await;
    let allow = |permissions: Value| json!({ "permissions": permissions, "knows_parts": true });
    for permission in &all {
        let is_fine = taking_part.contains(permission);
        let reply = s.ann.patch(&role, allow(json!([permission]))).await;
        assert_eq!(reply.status, if is_fine { 200 } else { 403 }, "{permission}");
        let there = s.say(&s.rust, json!({ "allow": [permission] })).await.status;
        // Some can't be set for a channel at all.
        assert!(if is_fine { there == 204 } else { [400, 403].contains(&there) }, "{permission}");
    }
    s.ann.patch(&format!("{role}?dry_run=true"), allow(json!(["kick_members"]))).await.ok(403);
    s.ann.patch(&role, json!({ "limits": { "file_bytes": 5 } })).await.ok(403);
    s.ann.patch(&role, json!({ "position": 1 })).await.ok(200);
    s.role("Other", json!([])).await;
    s.ann.patch(&role, json!({ "position": 1 })).await.ok(403);
    s.ann.patch(&role, json!({ "name": "Oxide", "color": "#ff0000" })).await.ok(200);
    s.say(&s.rust, json!({ "deny": ["speak"] })).await.ok(403);
    let group = s.ann.post(&s.path("/groups"), json!({ "name": "g" })).await.ok(201);
    let group = s.path(&format!("/groups/{}/overrides/{}", text(&group["id"]), s.rust));
    s.ann.put(&group, json!({ "allow": ["mute_members"] })).await.ok(403);

    // The other way round: each of these keeps it from being marked.
    s.mark(&s.ann, &[]).await.ok(200);
    let rust = async || {
        let list = s.ann.get(&s.path("/welcome/roles")).await.ok(200);
        list.as_array().unwrap().iter().find(|r| r["role_id"] == json!(s.rust)).unwrap().clone()
    };
    let fine = json!({ "role_id": s.rust, "is_marked": false, "may_change": true,
        "permissions": [], "denies": false, "always": false, "own_only": false,
        "limits": false, "protects": false, "named": false });
    s.ann.patch(&role, allow(json!(["speak"]))).await.ok(200);
    assert_eq!(rust().await, fine);
    let with = |name: &str, value: Value| {
        let mut one = fine.clone();
        one[name] = value;
        one
    };
    let refused = async || {
        let reply = s.mark(&s.ann, &[&s.rust]).await;
        assert_eq!(reply.body["error"]["role_id"], json!(s.rust));
        reply.ok(403);
    };
    s.ann.patch(&role, allow(json!(["speak", "poke"]))).await.ok(200);
    assert_eq!(rust().await, with("permissions", json!(["poke"])));
    refused().await;
    s.ann.patch(&role, allow(json!([]))).await.ok(200);
    s.ann.put(&group, json!({ "allow": ["mute_members"], "knows_parts": true })).await.ok(204);
    assert_eq!(rust().await, with("permissions", json!(["mute_members"])));
    refused().await;
    s.ann.put(&group, json!({ "deny": ["speak"] })).await.ok(204);
    assert_eq!(rust().await, with("denies", json!(true)));
    refused().await;
    s.ann.put(&group, json!({})).await.ok(204);
    s.ann.patch(&role, json!({ "limits": { "file_bytes": 5 } })).await.ok(200);
    assert_eq!(rust().await, with("limits", json!(true)));
    refused().await;
    s.ann.patch(&role, json!({ "limits": { "file_bytes": null } })).await.ok(200);

    // What only the role itself can say, and what other roles say about it.
    let other = s.path(&format!("/roles/{}", s.role("Another", json!([])).await));
    for (fault, path, change, back) in [
        ("denies", &role, json!({ "never": ["speak"] }), json!({ "never": [] })),
        (
            "always",
            &role,
            json!({ "permissions": ["speak"], "always": ["speak"], "knows_parts": true }),
            json!({ "always": [] }),
        ),
        (
            "own_only",
            &role,
            json!({ "permissions": ["speak"], "own_only": ["speak"], "knows_parts": true }),
            json!({ "own_only": [] }),
        ),
        (
            "protects",
            &role,
            json!({ "protection": { "mute": [] } }),
            json!({ "protection": { "mute": null } }),
        ),
        ("named", &other, json!({ "givers": [s.rust] }), json!({ "givers": [] })),
        (
            "named",
            &other,
            json!({ "protection": { "mute": [s.rust] } }),
            json!({ "protection": { "mute": null } }),
        ),
    ] {
        s.ann.patch(path, change.clone()).await.ok(200);
        assert_eq!(rust().await[fault], true, "{change}");
        refused().await;
        s.ann.patch(path, back).await.ok(200);
        assert_eq!(rust().await[fault], false, "{change}");
        s.mark(&s.ann, &[&s.rust]).await.ok(200);
        s.ann.patch(path, change).await.ok(403);
        s.mark(&s.ann, &[]).await.ok(200);
    }
    s.mark(&s.ann, &[&s.rust]).await.ok(200);

    // A new channel can say something about roles at once.
    let made = |rules: Value| {
        let mut rules = rules;
        rules["role_id"] = json!(s.rust);
        rules["knows_parts"] = json!(true);
        json!({ "name": "new", "kind": "text", "overrides": [rules] })
    };
    let channels = s.path("/channels");
    s.ann.post(&channels, made(json!({ "allow": ["pin_messages"] }))).await.ok(403);
    s.ann.post(&channels, made(json!({ "allow": ["send_messages"] }))).await.ok(201);
    s.mark(&s.ann, &[&s.everyone]).await.ok(400);
}

/// Even if something got past the other checks.
#[sqlx::test]
async fn picking_checks_the_role_once_more(db: PgPool) {
    let s = Scene::start(db).await;
    s.offer(&[&s.rust]).await;
    s.server.allow_changes_without_event("roles").await;
    // Kicking people.
    sqlx::query("UPDATE roles SET permissions = 16 WHERE self_pick")
        .execute(&s.server.db)
        .await
        .unwrap();
    assert_eq!(s.choose(&s.bob, &[&s.rust], &[]).await, outcome(&[], &[], &[&s.rust]));
}

#[sqlx::test]
async fn a_marked_role_gives_no_rank(db: PgPool) {
    let s = Scene::start(db).await;
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    let moderator = s.role("Moderator", json!(["kick_members"])).await;
    s.give(&cat, &moderator).await;
    s.give(&s.bob, &s.rust).await;
    let above = json!({ "position": 2 });
    s.ann.patch(&s.path(&format!("/roles/{}", s.rust)), above).await.ok(200);
    let kick = s.path(&format!("/members/{}", s.bob.id));
    cat.delete(&kick).await.ok(403);
    s.offer(&[&s.rust]).await;
    cat.delete(&kick).await.ok(204);
}

#[sqlx::test]
async fn marking_takes_what_giving_the_role_takes(db: PgPool) {
    let s = Scene::start(db).await;
    let (cat, dan) =
        (s.server.join(&s.ann, &s.id, "cat").await, s.server.join(&s.ann, &s.id, "dan").await);
    let open = s.role("Open", json!([])).await;
    // Cat may edit the page but not give roles. Dan may do both, but can't see the channel.
    let editor = s.role("Editor", json!(["edit_welcome"])).await;
    let giver = s.role("Giver", json!(["edit_welcome", "give_roles"])).await;
    let top = json!({ "position": 4 });
    for (person, role) in [(&cat, &editor), (&dan, &giver)] {
        s.ann.patch(&s.path(&format!("/roles/{role}")), top.clone()).await.ok(200);
        s.give(person, role).await;
    }
    s.bob.get(&s.path("/welcome/roles")).await.ok(403);
    s.mark(&s.bob, &[&open]).await.ok(403);
    s.mark(&cat, &[&open]).await.ok(403);
    s.mark(&dan, &[&open]).await.ok(200);
    let refused = s.mark(&dan, &[&open, &s.rust]).await;
    assert_eq!(refused.body["error"]["role_id"], json!(s.rust));
    refused.ok(403);
    // What it does in a channel that is hidden from him is not said.
    s.say(&s.rust, json!({ "allow": ["view_channel"], "deny": ["speak"] })).await.ok(204);
    let list = dan.get(&s.path("/welcome/roles")).await.ok(200);
    let rust = list.as_array().unwrap().iter().find(|r| r["role_id"] == json!(s.rust)).unwrap();
    assert_eq!((&rust["may_change"], &rust["denies"]), (&json!(false), &json!(false)));
    // Taking a mark away takes the same.
    s.mark(&cat, &[]).await.ok(403);
    let left = s.mark(&dan, &[]).await.ok(200);
    assert_eq!(left, json!([]));
}

#[sqlx::test]
async fn the_page_asks_what_was_saved(db: PgPool) {
    let s = Scene::start(db).await;
    let valheim = s.role("Valheim", json!([])).await;
    s.mark(&s.ann, &[&s.rust, &valheim]).await.ok(200);
    let answer = |text: &str, role: Option<&str>| json!({ "text": text, "role_id": role });
    let page = |questions: Value| json!({ "is_on": true, "text": "Hi", "channel_ids": [], "questions": questions });
    let first = json!([
        { "text": "What do you play?", "answers": [
            answer("Rust", Some(&s.rust)), answer("Valheim", Some(&valheim)), answer("Nothing", None)] },
        { "text": "And else?", "answers": [answer("Valheim again", Some(&valheim))] },
    ]);
    let path = s.path("/welcome");
    s.ann.put(&path, page(first.clone())).await.ok(204);
    assert_eq!(s.bob.get(&path).await.ok(200)["page"], page(first.clone()));
    // An app that knows no questions leaves them alone.
    let without = json!({ "is_on": true, "text": "Hi", "channel_ids": [] });
    s.ann.put(&path, without).await.ok(204);
    assert_eq!(s.bob.get(&path).await.ok(200)["page"], page(first.clone()));

    let one = |answers: Value| json!([{ "text": "a", "answers": answers }]);
    let many = |count| (0..count).map(|_| answer("a", None)).collect::<Vec<_>>();
    let six: Vec<_> = (0..6).map(|_| one(json!(many(1)))[0].clone()).collect();
    for wrong in [
        one(json!([])),
        one(json!([answer(" ", None)])),
        one(json!([answer(&"a".repeat(61), None)])),
        one(json!([answer("a", Some(&s.everyone))])),
        one(json!(many(11))),
        json!([{ "text": "", "answers": many(1) }]),
        json!(six),
    ] {
        s.ann.put(&path, page(wrong)).await.ok(400);
    }
    assert_eq!(s.bob.get(&path).await.ok(200)["page"], page(first));

    // A deleted role takes its answers along, and a question that is left without any.
    s.ann.delete(&s.path(&format!("/roles/{valheim}"))).await.ok(204);
    let rest = json!([{ "text": "What do you play?", "answers": [
        answer("Rust", Some(&s.rust)), answer("Nothing", None)] }]);
    assert_eq!(s.bob.get(&path).await.ok(200)["page"], page(rest));
    s.ann.put(&path, page(json!([]))).await.ok(204);
    assert_eq!(s.bob.get(&path).await.ok(200)["page"], page(json!([])));
}

/// Otherwise anyone could free themselves from it.
#[sqlx::test]
async fn a_picked_role_does_not_lift_own_only(db: PgPool) {
    let s = Scene::start(db).await;
    // Everyone's role would lift it too.
    let nothing = json!({ "permissions": [], "knows_parts": true });
    s.ann.patch(&s.path(&format!("/roles/{}", s.everyone)), nothing).await.ok(200);
    let staff = json!({
        "name": "Staff", "permissions": ["view_channel", "change_channel_permissions"],
        "own_only": ["view_channel"], "knows_parts": true,
    });
    let staff = text(&s.ann.post(&s.path("/roles"), staff).await.ok(201)["id"]);
    s.say(&staff, json!({ "allow": ["view_channel"] })).await.ok(204);
    s.give(&s.bob, &staff).await;
    let reader = s.role("Reader", json!(["view_channel"])).await;
    s.offer(&[&reader]).await;
    let new = s.server.join(&s.ann, &s.id, "new").await;
    let path = format!("/channels/{}/overrides/members/{}", s.hidden, new.id);
    let lets_in = json!({ "allow": ["view_channel"], "knows_parts": true });
    s.bob.put(&path, lets_in.clone()).await.ok(403);
    s.choose(&s.bob, &[&reader], &[]).await;
    s.bob.put(&path, lets_in.clone()).await.ok(403);
    assert!(!s.opens_for(&new).await);
    // The same role without the mark lifts it, as any other does.
    s.mark(&s.ann, &[]).await.ok(200);
    s.bob.put(&path, lets_in).await.ok(204);
    assert!(s.opens_for(&new).await);
}

#[sqlx::test]
async fn an_old_list_takes_no_mark_away(db: PgPool) {
    let s = Scene::start(db).await;
    let other = s.role("Other", json!([])).await;
    s.mark(&s.ann, &[&s.rust]).await.ok(200);
    let path = s.path("/welcome/roles");
    let old = json!({ "role_ids": [other], "expected_role_ids": [] });
    s.ann.put(&path, old).await.ok(409);
    let now = json!({ "role_ids": [s.rust, other], "expected_role_ids": [s.rust] });
    assert_eq!(s.ann.put(&path, now).await.ok(200).as_array().unwrap().len(), 2);
}

/// Someone who is named to hand a role out may not give it to themselves, so they can't put it
/// on the welcome page either.
#[sqlx::test]
async fn handing_a_role_out_is_not_enough_to_mark_it(db: PgPool) {
    let s = Scene::start(db).await;
    let editor = s.role("Editor", json!(["edit_welcome"])).await;
    s.ann.patch(&s.path(&format!("/roles/{editor}")), json!({ "position": 2 })).await.ok(200);
    s.give(&s.bob, &editor).await;
    let givers = json!({ "givers": [editor] });
    s.ann.patch(&s.path(&format!("/roles/{}", s.rust)), givers).await.ok(200);
    let new = s.server.join(&s.ann, &s.id, "new").await;
    let hand_out = s.path(&format!("/members/{}/roles/{}", new.id, s.rust));
    s.bob.put(&hand_out, Value::Null).await.ok(204);
    s.mark(&s.bob, &[&s.rust]).await.ok(403);
}

#[sqlx::test]
async fn a_lockdown_for_moderators_stops_picking(db: PgPool) {
    let s = Scene::start(db).await;
    s.offer(&[&s.rust]).await;
    let lockdown = json!({ "minutes": 60, "read_only": true });
    s.ann.post(&s.path("/lockdown"), lockdown).await.ok(201);
    let choice = json!({ "pick": [s.rust] });
    let refused = s.bob.put(&s.path("/welcome/choice"), choice).await;
    assert_eq!(refused.body["error"]["code"], "read_only");
    refused.ok(403);
    // Skipping the page still works.
    s.bob.put(&s.path("/welcome/done"), Value::Null).await.ok(204);
}

/// A role that is held in one place only gives no rank there either, and the page leaves it
/// alone.
#[sqlx::test]
async fn a_marked_role_in_one_place_gives_no_rank_there(db: PgPool) {
    let s = Scene::start(db).await;
    let here = format!("/channels/{}/members/{}/roles/{}", s.hidden, s.bob.id, s.rust);
    s.ann.put(&here, Value::Null).await.ok(204);
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    let moderator = s.role("Moderator", json!(["change_channel_permissions"])).await;
    s.give(&cat, &moderator).await;
    s.ann.patch(&s.path(&format!("/roles/{}", s.rust)), json!({ "position": 2 })).await.ok(200);
    let sees = json!({ "allow": ["view_channel"], "knows_parts": true });
    s.ann
        .put(&format!("/channels/{}/overrides/members/{}", s.hidden, cat.id), sees.clone())
        .await
        .ok(204);

    let about_bob = format!("/channels/{}/overrides/members/{}", s.hidden, s.bob.id);
    cat.put(&about_bob, sees.clone()).await.ok(403);
    s.offer(&[&s.rust]).await;
    cat.put(&about_bob, sees).await.ok(204);
    assert_eq!(s.choose(&s.bob, &[], &[&s.rust]).await, outcome(&[], &[], &[]));
}

/// Whoever picks a role high up can still be reported to the same moderators.
#[sqlx::test]
async fn a_picked_role_hides_no_report(db: PgPool) {
    let s = Scene::start(db).await;
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    let moderator = s.role("Moderator", json!(["handle_reports"])).await;
    s.give(&cat, &moderator).await;
    s.ann.patch(&s.path(&format!("/roles/{}", s.rust)), json!({ "position": 2 })).await.ok(200);
    s.give(&s.bob, &s.rust).await;
    let readers = s.path(&format!("/reports/readers?user_id={}", s.bob.id));
    assert_eq!(s.ann.get(&readers).await.ok(200)["readers"], "above");
    s.offer(&[&s.rust]).await;
    assert_eq!(s.ann.get(&readers).await.ok(200)["readers"], "moderators");
}

#[sqlx::test]
async fn newcomers_pick_while_they_can_only_read(db: PgPool) {
    let s = Scene::start(db).await;
    s.offer(&[&s.rust]).await;
    let checks = json!({ "has_rules": false, "needs_approval": true, "wait_minutes": 10 });
    s.ann.put(&s.path("/newcomer-checks"), checks).await.ok(204);
    let new = s.server.admin("new").await;
    let code = s.ann.invite(&s.id).await;
    let accept = json!({ "code": code, "knows_checks": true });
    new.post("/invites/accept", accept).await.ok(200);
    new.post(&s.path("/joining/request"), json!({})).await.ok(200);
    let choice = json!({ "pick": [s.rust] });
    new.put(&s.path("/welcome/choice"), choice).await.ok(404);

    s.ann.put(&s.path(&format!("/newcomers/{}", new.id)), Value::Null).await.ok(204);
    assert_eq!(s.choose(&new, &[&s.rust], &[]).await, outcome(&[&s.rust], &[], &[]));
    assert!(s.opens_for(&new).await);
    let refused = new.post_message(&s.hidden, json!({ "body": "hi" })).await;
    assert_eq!(refused.body["error"]["code"], "new_here");
}
