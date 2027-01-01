//! Limits with numbers that roles set for their people.

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, TestServer, text},
    gifs,
    presence::Media,
};

struct Scene {
    server: TestServer,
    /// The owner.
    ann: Client,
    /// Runs things with limits: an hour for a timeout, two hours for invites, five uses.
    bob: Client,
    dan: Client,
    id: String,
    text: String,
    everyone: String,
}

const BOBS: [&str; 7] = [
    "manage_roles",
    "give_roles",
    "time_out_members",
    "create_invites",
    "ban_members",
    "attach_files",
    "explain_access",
];

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let bob = server.join(&ann, &id, "bob").await;
        let dan = server.join(&ann, &id, "dan").await;
        let details = ann.get(&format!("/servers/{id}")).await.ok(200);
        let everyone = text(&details["roles"][0]["id"]);
        let scene = Self { server, ann, bob, dan, id, text: channel, everyone };
        // Nothing for everyone, so that each test sees what its roles do.
        let plain =
            json!({ "permissions": ["view_channel", "send_messages"], "knows_parts": true });
        scene.ann.patch(&scene.role(&scene.everyone), plain).await.ok(200);
        let limits = json!({ "timeout_minutes": 60, "invite_hours": 2, "invite_uses": 5 });
        let role = scene.new_role(&BOBS, limits).await;
        scene.give(&scene.bob, &role).await;
        scene
    }

    fn role(&self, role: &str) -> String {
        format!("/servers/{}/roles/{role}", self.id)
    }

    fn held(&self, who: &Client, role: &str) -> String {
        format!("/servers/{}/members/{}/roles/{role}", self.id, who.id)
    }

    /// Ann makes one below all the others.
    async fn new_role(&self, permissions: &[&str], limits: Value) -> String {
        let body = json!({
            "name": "R", "permissions": permissions, "knows_parts": true, "limits": limits,
        });
        text(&self.ann.post(&format!("/servers/{}/roles", self.id), body).await.ok(201)["id"])
    }

    async fn give(&self, who: &Client, role: &str) {
        self.ann.put(&self.held(who, role), Value::Null).await.ok(204);
    }

    async fn take(&self, who: &Client, role: &str) {
        self.ann.delete(&self.held(who, role)).await.ok(204);
    }

    async fn limits_of(&self, who: &Client) -> Value {
        who.get(&format!("/servers/{}", self.id)).await.ok(200)["limits"].clone()
    }

    async fn time_out(&self, who: &Client, whom: &Client, minutes: i64) -> u16 {
        let path = format!("/servers/{}/timeouts/{}", self.id, whom.id);
        who.put(&path, json!({ "minutes": minutes })).await.status
    }

    async fn ban(&self, who: &Client, whom: &Client, minutes: Value) -> u16 {
        let path = format!("/servers/{}/bans/{}", self.id, whom.id);
        who.put(&path, json!({ "minutes": minutes })).await.status
    }

    async fn newest_entry(&self) -> Value {
        let page = self.ann.get(&format!("/servers/{}/log", self.id)).await.ok(200);
        page["entries"][0].clone()
    }
}

#[sqlx::test]
async fn the_most_generous_role_that_sets_a_limit_counts(db: PgPool) {
    let s = Scene::start(db).await;
    assert_eq!(s.time_out(&s.bob, &s.dan, 60).await, 200);
    assert_eq!(s.time_out(&s.bob, &s.dan, 61).await, 403);

    // A role without one changes nothing, and one without the permission still counts.
    let plain = s.new_role(&["time_out_members"], json!({})).await;
    s.give(&s.bob, &plain).await;
    assert_eq!(s.time_out(&s.bob, &s.dan, 61).await, 403);
    let longer = s.new_role(&[], json!({ "timeout_minutes": 90 })).await;
    s.give(&s.bob, &longer).await;
    assert_eq!(s.time_out(&s.bob, &s.dan, 90).await, 200);
    assert_eq!(s.time_out(&s.bob, &s.dan, 91).await, 403);
    let expected = json!({ "timeout_minutes": 90, "invite_hours": 2, "invite_uses": 5 });
    assert_eq!(s.limits_of(&s.bob).await, expected);

    // For the owner and administrators only the server's own limit counts.
    s.give(&s.ann, &longer).await;
    assert_eq!(s.limits_of(&s.ann).await, json!({}));
    assert_eq!(s.time_out(&s.ann, &s.dan, 40_320).await, 200);
    assert_eq!(s.time_out(&s.ann, &s.dan, 40_321).await, 400);
    let admin = s.new_role(&["administrator"], json!({ "timeout_minutes": 1 })).await;
    s.give(&s.bob, &admin).await;
    assert_eq!(s.limits_of(&s.bob).await, json!({}));
}

#[sqlx::test]
async fn an_invite_keeps_to_the_limits_of_whoever_makes_it(db: PgPool) {
    let s = Scene::start(db).await;
    let path = format!("/servers/{}/invites", s.id);
    let make = async |hours: i32, uses: i32| {
        let body = json!({ "expires_in_hours": hours, "max_uses": uses });
        s.bob.post(&path, body).await.status
    };
    assert_eq!(make(2, 5).await, 201);
    assert_eq!(make(3, 5).await, 403);
    assert_eq!(make(2, 6).await, 403);
}

#[sqlx::test]
async fn a_ban_can_end_by_itself(db: PgPool) {
    let s = Scene::start(db).await;
    let undo = s.new_role(&["undo_bans"], json!({ "ban_minutes": 60 })).await;
    let invite = s.ann.post(&format!("/servers/{}/invites", s.id), json!({ "max_uses": 9 })).await;
    let code = invite.ok(201)["code"].clone();
    let bans = format!("/servers/{}/bans", s.id);
    let come_back = async || s.dan.post("/invites/accept", json!({ "code": code })).await.status;

    for minutes in [json!(0), json!(-5), json!(10 * 365 * 24 * 60 + 1)] {
        assert_eq!(s.ban(&s.ann, &s.dan, minutes).await, 400);
    }
    // One that never ends, like all from before. An older app sends no minutes.
    assert_eq!(s.ban(&s.bob, &s.dan, Value::Null).await, 204);
    assert_eq!(s.ann.get(&bans).await.ok(200)[0]["until"], Value::Null);

    // Ending it sooner is undoing it, which takes a permission of its own.
    assert_eq!(s.ban(&s.bob, &s.dan, json!(60)).await, 403);
    assert_eq!(s.ann.get(&bans).await.ok(200)[0]["until"], Value::Null);
    s.give(&s.bob, &undo).await;
    assert_eq!(s.ban(&s.bob, &s.dan, Value::Null).await, 403, "for good is over any limit");
    assert_eq!(s.ban(&s.bob, &s.dan, json!(61)).await, 403);
    assert_eq!(s.ban(&s.bob, &s.dan, json!(60)).await, 204);
    let entry = s.newest_entry().await;
    assert_eq!(entry["action"], "member_banned");
    assert_eq!(entry["details"]["minutes"], 60);
    let until = s.ann.get(&bans).await.ok(200)[0]["until"].clone();
    assert!(until.is_string());
    assert_eq!(come_back().await, 403);
    s.take(&s.bob, &undo).await;
    assert_eq!(s.ban(&s.bob, &s.dan, json!(1)).await, 403);
    assert_eq!(s.ban(&s.bob, &s.dan, json!(120)).await, 204, "longer takes no more");

    let over = "UPDATE bans SET until = now() - interval '1 second'";
    sqlx::query(over).execute(&s.server.db).await.unwrap();
    assert_eq!(s.ann.get(&bans).await.ok(200), json!([]));
    s.ann.delete(&format!("{bans}/{}", s.dan.id)).await.ok(404);
    assert_eq!(come_back().await, 200);

    // A new one starts anew, also before the old one has been cleaned up.
    assert_eq!(s.ban(&s.bob, &s.dan, json!(1)).await, 204);
    assert!(s.newest_entry().await["details"]["old_reason"].is_null());
    sqlx::query(over).execute(&s.server.db).await.unwrap();
    null9_server::events::clean_up_once(&s.server.db).await.unwrap();
    let left: i64 =
        sqlx::query_scalar("SELECT count(*) FROM bans").fetch_one(&s.server.db).await.unwrap();
    assert_eq!(left, 0);
    assert_eq!(s.ban(&s.ann, &s.dan, Value::Null).await, 204);
    null9_server::events::clean_up_once(&s.server.db).await.unwrap();
    assert_eq!(come_back().await, 403, "one without an end stays");
}

#[sqlx::test]
async fn files_keep_to_the_limits_of_their_server(db: PgPool) {
    let s = Scene::start(db).await;
    let limits = json!({ "file_bytes": 1000, "all_files_bytes": 1500 });
    let role = s.new_role(&["attach_files"], limits).await;
    s.give(&s.dan, &role).await;
    let announce = async |channel: &str, size: i64| {
        let body = json!({ "name": "a.txt", "size": size });
        s.dan.post(&format!("/channels/{channel}/files"), body).await.status
    };
    let largest = async |who: &Client| {
        who.get(&format!("/servers/{}", s.id)).await.ok(200)["max_file_bytes"].clone()
    };
    assert_eq!((largest(&s.dan).await, largest(&s.ann).await), (json!(1000), json!(200_000)));
    // Files in another server don't count here.
    let (other, channel) = s.ann.create_server().await;
    let invite = s.ann.invite(&other).await;
    s.dan.post("/invites/accept", json!({ "code": invite })).await.ok(200);
    assert_eq!(announce(&channel, 5000).await, 201);

    // Nor does a GIF that the server keeps.
    let gif = gifs::add(&s.ann, &s.id, "dance").await;
    let body = json!({ "gif_id": gif });
    s.dan.post(&format!("/channels/{}/gifs", s.text), body).await.ok(201);

    assert_eq!(announce(&s.text, 1001).await, 403);
    assert_eq!(announce(&s.text, 1000).await, 201);
    assert_eq!(announce(&s.text, 501).await, 403);
    assert_eq!(announce(&s.text, 500).await, 201);
    assert_eq!(announce(&s.text, 1).await, 403);
    assert_eq!(announce(&channel, 5000).await, 201);

    // The host's limits are never passed.
    let generous = json!({ "limits": { "file_bytes": 900_000, "all_files_bytes": 900_000 } });
    s.ann.patch(&s.role(&role), generous).await.ok(200);
    assert_eq!(largest(&s.dan).await, 200_000);
    assert_eq!(announce(&s.text, 200_001).await, 400);
    assert_eq!(announce(&s.text, 200_000).await, 201);
    assert_eq!(announce(&s.text, 200_000).await, 409);
}

#[sqlx::test]
async fn temporary_channels_and_shares_keep_to_the_limits(db: PgPool) {
    let (_media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let voice = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let group = ann.post(&format!("/servers/{id}/groups"), json!({ "name": "Games" })).await;
    let group = text(&group.ok(201)["id"]);
    let limits = json!({ "temporary_channels": 1, "share_height": 1080, "share_fps": 60 });
    let body = json!({
        "name": "Player", "permissions": ["make_temporary_channels"], "limits": limits,
    });
    let role = text(&ann.post(&format!("/servers/{id}/roles"), body).await.ok(201)["id"]);
    for who in [&bob, &cat] {
        let held = format!("/servers/{id}/members/{}/roles/{role}", who.id);
        ann.put(&held, Value::Null).await.ok(204);
    }
    let make = async |who: &Client| {
        let body = json!({
            "name": "Match", "kind": "voice", "group_id": group, "temporary": {},
        });
        who.post(&format!("/servers/{id}/channels"), body).await
    };
    let first = text(&make(&bob).await.ok(201)["id"]);
    make(&bob).await.ok(403);
    make(&cat).await.ok(201);
    ann.delete(&format!("/channels/{first}")).await.ok(204);
    make(&bob).await.ok(201);

    // The lower of what the server and the person's roles allow.
    let of_server = json!({ "screen_limits": { "max_fps": 30, "max_kbps": 8000 } });
    ann.patch(&format!("/servers/{id}"), of_server).await.ok(204);
    let of_call = async |who: &Client| {
        let call = who.post(&format!("/channels/{voice}/call"), Value::Null).await.ok(200);
        call["screen_limits"].clone()
    };
    let expected = json!({ "max_height": 1080, "max_fps": 30, "max_kbps": 8000 });
    assert_eq!(of_call(&bob).await, expected);
    let expected = json!({ "max_height": null, "max_fps": 30, "max_kbps": 8000 });
    assert_eq!(of_call(&ann).await, expected);
}

#[sqlx::test]
async fn nobody_sets_a_limit_above_their_own(db: PgPool) {
    let s = Scene::start(db).await;
    let roles = format!("/servers/{}/roles", s.id);
    let create = async |permissions: &[&str], limits: Value| {
        let body = json!({
            "name": "New", "permissions": permissions, "knows_parts": true, "limits": limits,
        });
        s.bob.post(&roles, body).await.status
    };
    assert_eq!(create(&["time_out_members"], json!({ "timeout_minutes": 60 })).await, 201);
    assert_eq!(create(&["time_out_members"], json!({ "timeout_minutes": 61 })).await, 403);
    assert_eq!(create(&[], json!({ "timeout_minutes": 61 })).await, 403);
    // Without a limit, whoever gets the role could do more than Bob.
    assert_eq!(create(&["time_out_members"], json!({})).await, 403);
    assert_eq!(create(&["attach_files"], json!({})).await, 201, "he has no limit for files");

    let role = s.new_role(&["ban_members"], json!({ "timeout_minutes": 600 })).await;
    let change = async |body: Value| s.bob.patch(&s.role(&role), body).await.status;
    assert_eq!(change(json!({ "limits": { "timeout_minutes": 61 } })).await, 403);
    assert_eq!(change(json!({ "limits": { "timeout_minutes": null } })).await, 403);
    let allow = json!({ "permissions": ["ban_members", "time_out_members"], "knows_parts": true });
    assert_eq!(change(allow.clone()).await, 403, "allowing it now gives the 600 minutes too");
    assert_eq!(change(json!({ "name": "Renamed" })).await, 200, "the rest stays possible");
    assert_eq!(change(json!({ "limits": { "timeout_minutes": 60 } })).await, 200);
    assert_eq!(change(allow).await, 200);

    // Not his own role either, which is not below him.
    let own = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    let own = text(&own["roles"][0]["id"]);
    let more = json!({ "limits": { "timeout_minutes": null } });
    s.bob.patch(&s.role(&own), more).await.ok(403);
}

#[sqlx::test]
async fn nobody_lifts_someone_above_their_own_limit(db: PgPool) {
    let s = Scene::start(db).await;
    // Dan may time people out with the first role, and the second limits him.
    let gives = s.new_role(&["time_out_members"], json!({})).await;
    let limits = s.new_role(&[], json!({ "timeout_minutes": 30 })).await;
    s.give(&s.dan, &gives).await;
    s.give(&s.dan, &limits).await;
    let refused = async || {
        s.bob.delete(&s.held(&s.dan, &limits)).await.ok(403);
        s.bob.delete(&s.role(&limits)).await.ok(403);
        let lift = json!({ "limits": { "timeout_minutes": null } });
        s.bob.patch(&s.role(&limits), lift).await.ok(403);
        assert_eq!(s.limits_of(&s.dan).await, json!({ "timeout_minutes": 30 }));
    };
    refused().await;

    // Another role would still hold him to 45 minutes, which Bob may give himself.
    let other = s.new_role(&[], json!({ "timeout_minutes": 45 })).await;
    s.give(&s.dan, &other).await;
    s.bob.delete(&s.held(&s.dan, &limits)).await.ok(204);
    assert_eq!(s.limits_of(&s.dan).await, json!({ "timeout_minutes": 45 }));
    s.bob.delete(&s.role(&limits)).await.ok(204);

    // Taking the permission first leaves nothing to lift.
    s.bob.delete(&s.held(&s.dan, &other)).await.ok(403);
    s.bob.delete(&s.held(&s.dan, &gives)).await.ok(204);
    s.bob.delete(&s.held(&s.dan, &other)).await.ok(204);

    // Nor may he give one that has no limit, or let an invite do it.
    s.bob.put(&s.held(&s.dan, &gives), Value::Null).await.ok(403);
    let body = json!({ "role_id": gives, "expires_in_hours": 1 });
    let invites = format!("/servers/{}/invites", s.id);
    s.bob.post(&invites, body.clone()).await.ok(403);
    s.give(&s.dan, &other).await;
    s.bob.put(&s.held(&s.dan, &gives), Value::Null).await.ok(204);

    // An invite from before stops giving a role that has lost its limit.
    s.ann.patch(&s.role(&gives), json!({ "limits": { "timeout_minutes": 60 } })).await.ok(200);
    let code = s.bob.post(&invites, body).await.ok(201)["code"].clone();
    s.ann.patch(&s.role(&gives), json!({ "limits": { "timeout_minutes": 61 } })).await.ok(200);
    assert_eq!(s.bob.get(&invites).await.ok(200)[0]["code"], Value::Null);
    let eve = s.server.admin("eve").await;
    eve.post("/invites/accept", json!({ "code": code })).await.ok(200);
    assert_eq!(s.limits_of(&eve).await, json!({}));
    assert_eq!(s.newest_entry().await["action"], "role_withheld");

    // Ann has no limits, so none of this holds her up.
    s.ann.delete(&s.role(&other)).await.ok(204);
}

#[sqlx::test]
async fn a_limit_on_everyone_counts_for_all_without_a_higher_one(db: PgPool) {
    let s = Scene::start(db).await;
    let body = json!({
        "permissions": ["view_channel", "send_messages", "time_out_members"],
        "knows_parts": true, "limits": { "timeout_minutes": 5 },
    });
    s.ann.patch(&s.role(&s.everyone), body).await.ok(200);
    assert_eq!(s.limits_of(&s.dan).await, json!({ "timeout_minutes": 5 }));
    assert_eq!(s.limits_of(&s.bob).await["timeout_minutes"], 60);
    // Bob may raise it as far as his own, for everyone.
    let raise = async |minutes: i64| {
        let body = json!({ "limits": { "timeout_minutes": minutes } });
        s.bob.patch(&s.role(&s.everyone), body).await.status
    };
    assert_eq!(raise(61).await, 403);
    assert_eq!(raise(60).await, 200);
}

#[sqlx::test]
async fn limits_change_one_by_one_and_not_over_someone_else(db: PgPool) {
    let s = Scene::start(db).await;
    let role = s.new_role(&[], json!({ "ban_minutes": 10, "share_fps": 30 })).await;
    let change = async |body: Value| s.ann.patch(&s.role(&role), body).await;
    // An app that knows no limits, or not this one, leaves it alone.
    let saved = change(json!({ "name": "Other", "permissions": [] })).await.ok(200);
    assert_eq!(saved["limits"], json!({ "ban_minutes": 10, "share_fps": 30 }));
    let body = json!({
        "limits": { "ban_minutes": 20 }, "expected_limits": { "ban_minutes": 10 },
    });
    let saved = change(body.clone()).await.ok(200);
    assert_eq!(saved["limits"], json!({ "ban_minutes": 20, "share_fps": 30 }));
    let entry = s.newest_entry().await;
    let before = json!({ "ban_minutes": 10, "share_fps": 30 });
    assert_eq!(entry["details"], json!({ "limits": { "from": before, "to": saved["limits"] } }));
    change(body).await.ok(409);
    let body =
        json!({ "limits": { "share_kbps": 900 }, "expected_limits": { "share_kbps": null } });
    change(body.clone()).await.ok(200);
    change(body).await.ok(409);

    for limits in [
        json!({ "ban_minutes": 0 }),
        json!({ "share_height": 100 }),
        json!({ "timeout_minutes": 40_321 }),
        json!({ "invite_uses": 1001 }),
        json!({ "invite_hours": 721 }),
        json!({ "temporary_channels": 51 }),
        json!({ "lunch_minutes": 5 }),
        json!({ "ban_minutes": "5" }),
    ] {
        change(json!({ "limits": limits })).await.ok(400);
    }
    s.ann.delete(&s.role(&role)).await.ok(204);
    let entry = s.newest_entry().await;
    let last = json!({ "ban_minutes": 20, "share_fps": 30, "share_kbps": 900 });
    assert_eq!((&entry["action"], &entry["details"]["limits"]), (&json!("role_deleted"), &last));
}

#[sqlx::test]
async fn the_answers_about_access_cover_limits(db: PgPool) {
    let s = Scene::start(db).await;
    let one = s.new_role(&["time_out_members"], json!({ "timeout_minutes": 30 })).await;
    let two = s.new_role(&[], json!({ "timeout_minutes": 20, "ban_minutes": 5 })).await;
    for role in [&one, &two] {
        s.give(&s.dan, role).await;
    }
    let why = async |who: &Client, whom: &Client| {
        let path = format!("/channels/{}/access/{}", s.text, whom.id);
        who.get(&path).await.ok(200)["limits"].as_array().unwrap().clone()
    };
    let limits = why(&s.bob, &s.dan).await;
    assert_eq!(limits.len(), 10);
    let of = |name: &str| limits.iter().find(|l| l["limit"] == json!(name)).unwrap();
    let expected = json!({ "limit": "timeout_minutes", "most": 30, "role_ids": [one] });
    assert_eq!(*of("timeout_minutes"), expected);
    assert_eq!(of("ban_minutes")["role_ids"], json!([two]));
    let none = json!({ "limit": "share_fps", "most": null, "role_ids": [] });
    assert_eq!(*of("share_fps"), none);
    assert!(why(&s.ann, &s.ann).await.iter().all(|l| l["most"].is_null()));

    let preview = async |whom: String| {
        s.bob.get(&format!("/servers/{}/preview?{whom}", s.id)).await.ok(200)["limits"].clone()
    };
    let expected = json!({ "timeout_minutes": 30, "ban_minutes": 5 });
    assert_eq!(preview(format!("user_id={}", s.dan.id)).await, expected);
    let expected = json!({ "timeout_minutes": 20, "ban_minutes": 5 });
    assert_eq!(preview(format!("role_id={two}")).await, expected);

    // A trial run says who it changes something for, and saves nothing.
    let entry = s.newest_entry().await["id"].clone();
    let trial = async |who: &Client, role: &str, body: Value| {
        who.patch(&format!("{}?dry_run=true", s.role(role)), body).await
    };
    let body = json!({ "limits": { "timeout_minutes": 40, "ban_minutes": 7 }, "name": "Gone" });
    let effect = trial(&s.ann, &two, body).await.ok(200);
    let expected = json!({
        "people": [{
            "user_id": s.dan.id, "gained": [], "lost": [],
            "gained_to_give": [], "lost_to_give": [],
            "old_limits": { "timeout_minutes": 30, "ban_minutes": 5 },
            "new_limits": { "timeout_minutes": 40, "ban_minutes": 7 },
        }],
        "opened_channels": [],
        "more_people": false,
        "handed_out": [],
        "handed_out_by": [],
        "protection": {},
    });
    assert_eq!(effect, expected);
    let body = json!({ "limits": { "timeout_minutes": 10 } });
    let effect = trial(&s.ann, &two, body).await.ok(200);
    assert_eq!(effect["people"], json!([]), "his other role allows more");
    let effect = trial(&s.ann, &one, json!({ "permissions": [], "knows_parts": true })).await;
    assert_eq!(effect.ok(200)["people"][0]["lost"], json!(["time_out_members"]));
    assert_eq!(s.newest_entry().await["id"], entry);
    assert_eq!(s.limits_of(&s.dan).await, json!({ "timeout_minutes": 30, "ban_minutes": 5 }));
    // It is refused where saving would be, and a misspelled one saves nothing.
    trial(&s.bob, &two, json!({ "limits": { "timeout_minutes": 90 } })).await.ok(403);
    s.ann.patch(&format!("{}?dryrun=true", s.role(&two)), json!({})).await.ok(400);
}
