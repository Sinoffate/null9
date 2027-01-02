//! The history of one person: which events are in it, and who may see them.

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, TestServer, text};

/// Ann owns the server. Mia ranks above Mo, and Mo above Bob. Mo may only give timeouts.
struct Scene {
    server: TestServer,
    ann: Client,
    mia: Client,
    mo: Client,
    bob: Client,
    id: String,
    channel: String,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let mia = server.join(&ann, &id, "mia").await;
        let mo = server.join(&ann, &id, "mo").await;
        let bob = server.join(&ann, &id, "bob").await;
        let s = Self { server, ann, mia, mo, bob, id, channel };
        let all = ["time_out_members", "kick_members", "ban_members", "view_bans", "undo_bans"];
        let more = ["handle_reports", "create_invites", "manage_invites"];
        s.rank(&s.mo, json!(["time_out_members"]), 1).await;
        s.rank(&s.mia, json!([&all[..], &more[..]].concat()), 2).await;
        s
    }

    /// Gives someone a new role with exactly these permissions.
    async fn allow(&self, who: &Client, permissions: Value) -> String {
        let body = json!({ "name": "Role", "permissions": permissions, "knows_parts": true });
        let role = text(&self.ann.post(&self.path("roles"), body).await.ok(201)["id"]);
        let path = self.path(&format!("members/{}/roles/{role}", who.id));
        self.ann.put(&path, Value::Null).await.ok(204);
        role
    }

    /// The same, for a role in this position.
    async fn rank(&self, who: &Client, permissions: Value, position: i64) -> String {
        let role = self.allow(who, permissions).await;
        let path = self.path(&format!("roles/{role}"));
        self.ann.patch(&path, json!({ "position": position })).await.ok(200);
        role
    }

    fn path(&self, rest: &str) -> String {
        format!("/servers/{}/{rest}", self.id)
    }

    async fn page(&self, by: &Client, about: &Client, query: &str) -> Value {
        by.get(&self.path(&format!("history/{}{query}", about.id))).await.ok(200)
    }

    async fn refused(&self, by: &Client, about: &str, status: u16) -> Value {
        by.get(&self.path(&format!("history/{about}"))).await.ok(status)
    }

    async fn time_out(&self, by: &Client, about: &Client, reason: &str) {
        let body = json!({ "minutes": 60, "reason": reason });
        by.put(&self.path(&format!("timeouts/{}", about.id)), body).await.ok(200);
    }

    async fn ban(&self, by: &Client, about: &Client, reason: &str) {
        let path = self.path(&format!("bans/{}", about.id));
        by.put(&path, json!({ "reason": reason })).await.ok(204);
    }

    async fn leave(&self, who: &Client) {
        who.delete(&self.path(&format!("members/{}", who.id))).await.ok(204);
    }

    /// Returns its code.
    async fn report(&self, by: &Client, body: Value) -> String {
        text(&by.post(&self.path("reports"), body).await.ok(201)["code"])
    }

    async fn sql(&self, query: &str) {
        sqlx::query(sqlx::AssertSqlSafe(query)).execute(&self.server.db).await.unwrap();
    }
}

fn kinds(page: &Value) -> Vec<&str> {
    page["events"].as_array().unwrap().iter().map(|e| e["kind"].as_str().unwrap()).collect()
}

#[sqlx::test]
async fn one_list_has_what_happened_with_someone(db: PgPool) {
    let s = Scene::start(db).await;
    s.time_out(&s.mo, &s.bob, "Cool down, please.").await;
    s.mia.delete(&s.path(&format!("timeouts/{}", s.bob.id))).await.ok(204);
    let message = text(&s.bob.say(&s.channel, "a secret address").await["id"]);
    let body = json!({ "message_id": message, "reason": "threats", "words": "Look at this" });
    let code = s.report(&s.mo, body).await;
    s.ban(&s.mia, &s.bob, "spam").await;
    s.mia.delete(&s.path(&format!("bans/{}", s.bob.id))).await.ok(204);

    let page = s.page(&s.mia, &s.bob, "").await;
    let expected = ["member_unbanned", "member_banned", "report", "timeout_ended", "timeout_given"];
    assert_eq!(kinds(&page), expected);
    let events = page["events"].as_array().unwrap();
    assert_eq!((&events[1]["actor_id"], &events[1]["reason"]), (&json!(s.mia.id), &json!("spam")));
    assert_eq!((&events[1]["minutes"], &events[1]["until"]), (&Value::Null, &Value::Null));
    let given = &events[4];
    assert_eq!((&given["actor_id"], &given["minutes"]), (&json!(s.mo.id), &json!(60)));
    assert_eq!(given["reason"], "Cool down, please.");
    assert_eq!(given["until"], events[3]["until"]);
    assert!(given["until"].is_string() && given["report"].is_null());

    // What was reported stays in the report, and so does that someone reported it.
    let report = json!({ "code": code, "kind": "message", "reasons": ["threats"],
        "channel_id": s.channel, "taken_by": null, "outcome": null });
    assert_eq!((&events[2]["report"], &events[2]["actor_id"]), (&report, &Value::Null));
    assert!(!page.to_string().contains("address") && !page.to_string().contains("Look at"));
    let people = page["people"].as_array().unwrap();
    let mut names: Vec<_> = people.iter().map(|p| p["username"].as_str().unwrap()).collect();
    names.sort_unstable();
    assert_eq!(names, ["bob", "mia", "mo"]);

    let only = async |kind| s.page(&s.mia, &s.bob, &format!("?kind={kind}")).await;
    assert_eq!(kinds(&only("reports").await), ["report"]);
    assert_eq!(kinds(&only("actions").await).len(), 4);
    s.mia.get(&s.path(&format!("history/{}?kind=scores", s.bob.id))).await.ok(400);

    s.mia.put(&s.path(&format!("reports/{code}/taken")), json!({})).await.ok(204);
    assert_eq!(only("reports").await["events"][0]["report"]["taken_by"], json!(s.mia.id));
    let close = json!({ "outcome": "acted", "note": "Talked to them" });
    s.mia.post(&s.path(&format!("reports/{code}/close")), close).await.ok(204);
    let closed = only("reports").await;
    assert_eq!(closed["events"][0]["report"]["outcome"], "acted");
    assert!(!closed.to_string().contains("Talked"));
}

#[sqlx::test]
async fn each_part_takes_its_own_permission(db: PgPool) {
    let s = Scene::start(db).await;
    s.time_out(&s.mia, &s.bob, "one").await;
    s.mia.delete(&s.path(&format!("members/{}", s.bob.id))).await.ok(204);
    let code = s.ann.invite(&s.id).await;
    s.bob.post("/invites/accept", json!({ "code": code })).await.ok(200);
    s.report(&s.mia, json!({ "user_id": s.bob.id, "reason": "spam" })).await;

    assert_eq!(
        kinds(&s.page(&s.mia, &s.bob, "").await),
        ["report", "member_kicked", "timeout_given"]
    );
    let little = s.page(&s.mo, &s.bob, "").await;
    assert_eq!((kinds(&little), &little["has_more"]), (vec!["timeout_given"], &json!(false)));
    assert_eq!(kinds(&s.page(&s.mo, &s.bob, "?kind=reports").await).len(), 0);
    let role = s.allow(&s.mo, json!(["view_bans"])).await;
    assert_eq!(kinds(&s.page(&s.mo, &s.bob, "").await), ["member_kicked", "timeout_given"]);
    s.ann.delete(&s.path(&format!("members/{}/roles/{role}", s.mo.id))).await.ok(204);

    // Nothing else opens the page, not even all the rest together.
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    let rest = json!(["view_log", "view_bans", "handle_reports", "manage_invites"]);
    s.allow(&cat, rest).await;
    s.refused(&cat, &s.bob.id, 403).await;
    let outsider = s.ann.create_server().await.0;
    s.mia.get(&format!("/servers/{outsider}/history/{}", s.ann.id)).await.ok(404);
    // Someone who is timed out moderates nobody.
    s.time_out(&s.mia, &s.mo, "").await;
    s.refused(&s.mo, &s.bob.id, 403).await;
}

#[sqlx::test]
async fn a_report_shows_only_to_those_who_can_read_it(db: PgPool) {
    let s = Scene::start(db).await;
    let body = json!({ "user_id": s.bob.id, "reason": "harm_to_child", "words": "x" });
    s.report(&s.mo, body).await;
    assert_eq!(kinds(&s.page(&s.ann, &s.bob, "").await).len(), 0);

    let message = text(&s.bob.say(&s.channel, "words").await["id"]);
    s.report(&s.mo, json!({ "message_id": message, "reason": "spam" })).await;
    assert_eq!(kinds(&s.page(&s.mia, &s.bob, "").await), ["report"]);
    let hide = json!({ "deny": ["view_channel"] });
    let path = format!("/channels/{}/overrides/members/{}", s.channel, s.mia.id);
    s.ann.put(&path, hide).await.ok(204);
    assert_eq!(kinds(&s.page(&s.mia, &s.bob, "").await).len(), 0);
    assert_eq!(kinds(&s.page(&s.ann, &s.bob, "").await), ["report"]);
}

#[sqlx::test]
async fn nobody_reads_about_someone_at_or_above_their_rank(db: PgPool) {
    let s = Scene::start(db).await;
    s.time_out(&s.ann, &s.mia, "private matter").await;
    s.ann.delete(&s.path(&format!("timeouts/{}", s.mia.id))).await.ok(204);
    for above in [&s.mo, &s.mia, &s.ann] {
        s.refused(&s.mo, &above.id, 403).await;
    }
    s.refused(&s.ann, &s.ann.id, 403).await;
    assert_eq!(kinds(&s.page(&s.ann, &s.mia, "").await).len(), 2);

    // Leaving opens nothing, and Mo can't tell it from someone who was never here.
    s.leave(&s.mia).await;
    let gone = s.refused(&s.mo, &s.mia.id, 404).await;
    assert_eq!(gone, s.refused(&s.mo, &uuid::Uuid::new_v4().to_string(), 404).await);
    assert_eq!(kinds(&s.page(&s.ann, &s.mia, "").await).len(), 2);
    // Banning them later, when they have no role here any more, changes nothing about that.
    s.ban(&s.ann, &s.mia, "").await;
    s.refused(&s.mo, &s.mia.id, 404).await;
}

#[sqlx::test]
async fn deleting_the_role_of_someone_who_left_opens_nothing(db: PgPool) {
    let s = Scene::start(db).await;
    let chief = s.server.join(&s.ann, &s.id, "chief").await;
    let admin = s.server.join(&s.ann, &s.id, "admin").await;
    let old = s.rank(&chief, json!([]), 3).await;
    s.allow(&admin, json!(["administrator"])).await;
    s.time_out(&s.ann, &chief, "private matter").await;
    s.leave(&chief).await;
    s.refused(&s.mia, &chief.id, 404).await;
    s.ann.delete(&s.path(&format!("roles/{old}"))).await.ok(204);
    s.refused(&s.mia, &chief.id, 404).await;
    for by in [&s.ann, &admin] {
        assert_eq!(kinds(&s.page(by, &chief, "").await), ["timeout_given"]);
    }
}

/// Roles that people pick themselves count for nothing here either.
#[sqlx::test]
async fn a_picked_role_hides_no_history(db: PgPool) {
    let s = Scene::start(db).await;
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    let game = s.rank(&s.bob, json!([]), 3).await;
    s.ann.put(&s.path("welcome/roles"), json!({ "role_ids": [game] })).await.ok(200);
    s.ann.put(&s.path(&format!("members/{}/roles/{game}", cat.id)), Value::Null).await.ok(204);
    s.rank(&cat, json!([]), 2).await;
    for who in [&s.bob, &cat] {
        s.time_out(&s.ann, who, "").await;
        s.leave(who).await;
    }
    assert_eq!(kinds(&s.page(&s.mo, &s.bob, "").await), ["timeout_given"]);
    // Cat had another one above Mo.
    s.refused(&s.mo, &cat.id, 404).await;
}

#[sqlx::test]
async fn someone_who_left_is_there_only_with_something_to_see(db: PgPool) {
    let s = Scene::start(db).await;
    s.leave(&s.bob).await;
    s.refused(&s.mia, &s.bob.id, 404).await;
    s.ban(&s.mia, &s.bob, "came back").await;
    let page = s.page(&s.mia, &s.bob, "").await;
    assert_eq!((kinds(&page), &page["member"]), (vec!["member_banned"], &Value::Null));
    // An empty tab is no reason to say that there is nobody.
    assert_eq!(kinds(&s.page(&s.mia, &s.bob, "?kind=reports").await).len(), 0);
    // To Mo, who can't see bans, nothing says that something was left out.
    s.refused(&s.mo, &s.bob.id, 404).await;

    // A ban outlasts its entry in the log. Once it ends or is undone, it is gone too.
    s.sql("UPDATE log SET created_at = now() - interval '91 days'").await;
    s.sql("UPDATE bans SET created_at = now() - interval '91 days'").await;
    let page = s.page(&s.mia, &s.bob, "").await;
    assert_eq!(kinds(&page), ["member_banned"]);
    assert_eq!(page["events"][0]["reason"], "came back");
    s.refused(&s.mo, &s.bob.id, 404).await;
    s.sql("UPDATE bans SET until = now() - interval '1 minute'").await;
    s.refused(&s.mia, &s.bob.id, 404).await;
}

#[sqlx::test]
async fn it_says_since_when_someone_is_here_and_by_whose_invite(db: PgPool) {
    let s = Scene::start(db).await;
    let details = s.mo.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_history"], true);
    let builder = s.allow(&s.bob, json!([])).await;
    let member = async |by: &Client, about: &Client| s.page(by, about, "").await["member"].clone();
    let bob = member(&s.mia, &s.bob).await;
    assert!(bob["joined_at"].is_string());
    assert_eq!((&bob["role_ids"], &bob["invited_by"]), (&json!([builder]), &json!(s.ann.id)));
    let page = s.page(&s.mia, &s.bob, "").await;
    assert!(page["people"].to_string().contains("\"ann\""));
    // Mo may not see the invites of others.
    let page = s.page(&s.mo, &s.bob, "").await;
    assert_eq!(page["member"]["invited_by"], Value::Null);
    assert!(!page["people"].to_string().contains("\"ann\""));
    // But those that Mo made, if Mo may make any.
    s.allow(&s.mo, json!(["create_invites"])).await;
    let cat = s.server.join(&s.mo, &s.id, "cat").await;
    assert_eq!(member(&s.mo, &cat).await["invited_by"], json!(s.mo.id));
    assert_eq!(member(&s.mo, &s.bob).await["invited_by"], Value::Null);
}

#[sqlx::test]
async fn pages_neither_skip_nor_repeat(db: PgPool) {
    let s = Scene::start(db).await;
    s.report(&s.mia, json!({ "user_id": s.bob.id, "reason": "spam" })).await;
    // Many at the same moment, as when several people are timed out at once.
    s.sql(
        "INSERT INTO log (id, server_id, actor_id, action, user_id, details, created_at, by_server)
         SELECT gen_random_uuid(), m.server_id, s.owner_id, 'timeout_given', m.user_id,
             jsonb_build_object('reason', n::text),
             CASE WHEN n > 60 THEN now() + interval '1 second' ELSE now() END, false
         FROM generate_series(1, 119) n, members m JOIN servers s ON s.id = m.server_id
         JOIN users u ON u.id = m.user_id WHERE u.username = 'bob'",
    )
    .await;
    let (mut seen, mut query, mut sizes) = (Vec::new(), String::new(), Vec::new());
    loop {
        let page = s.page(&s.mia, &s.bob, &query).await;
        let events = page["events"].as_array().unwrap();
        sizes.push(events.len());
        seen.extend(events.iter().map(|e| text(&e["id"])));
        if page["has_more"] == false {
            break;
        }
        query = format!("?before={}", seen.last().unwrap());
    }
    assert_eq!(sizes, [50, 50, 20]);
    seen.sort_unstable();
    seen.dedup();
    assert_eq!(seen.len(), 120);
}
