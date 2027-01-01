//! A lockdown: for a while nobody new gets in, and only moderators write.

use crate::{
    common::{Client, PASSWORD, Reply, TestServer, text},
    free_times, goals, planned, themes,
};
use serde_json::{Value, json};
use sqlx::PgPool;

async fn start(who: &Client, server: &str, read_only: bool) -> Reply {
    let body = json!({ "minutes": 60, "read_only": read_only });
    who.post(&format!("/servers/{server}/lockdown"), body).await
}

async fn end(who: &Client, server: &str) -> Reply {
    who.delete(&format!("/servers/{server}/lockdown")).await
}

async fn details(who: &Client, server: &str) -> Value {
    who.get(&format!("/servers/{server}")).await.ok(200)
}

async fn say(who: &Client, channel: &str) -> Reply {
    who.post_message(channel, json!({ "body": "hi" })).await
}

async fn register(server: &TestServer, invite: &str, username: &str) -> Reply {
    let body = json!({ "invite": invite, "username": username, "password": PASSWORD });
    server.anyone().post("/register", body).await
}

/// As if the lockdown had started this much earlier.
async fn pass(db: &PgPool, minutes: i32) {
    sqlx::query("UPDATE lockdowns SET until = until - make_interval(mins => $1)")
        .bind(minutes)
        .execute(db)
        .await
        .unwrap();
}

/// Checks that it was refused because of the lockdown, with a text that older apps can show.
#[track_caller]
fn refused(reply: Reply, code: &str) {
    let error = &reply.ok(403)["error"];
    assert_eq!(error["code"], code);
    assert!(text(&error["message"]).ends_with('.'));
}

#[sqlx::test]
async fn nobody_new_gets_in_until_it_ends(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let (one, two) = (ann.invite(&id).await, ann.invite(&id).await);
    start(&ann, &id, false).await.ok(201);

    // With an account, and by making one, also with an invite that was opened before.
    refused(eve.post("/invites/accept", json!({ "code": one })).await, "joining_paused");
    refused(register(&server, &two, "dan").await, "joining_paused");
    // Nothing is left of the account.
    let body = json!({ "username": "dan", "password": PASSWORD, "device_name": "x" });
    server.anyone().post("/sign-in", body).await.ok(401);
    // An invite that can't be used anyway gives nothing away.
    let wrong = eve.post("/invites/accept", json!({ "code": "wrong" })).await.ok(403);
    assert_eq!(wrong["error"]["code"], "forbidden");
    // Whoever is in already notices nothing, and only joining is paused.
    bob.post("/invites/accept", json!({ "code": one })).await.ok(200);
    say(&bob, &channel).await.ok(201);

    // The invites were not used up.
    end(&ann, &id).await.ok(204);
    eve.post("/invites/accept", json!({ "code": one })).await.ok(200);
    register(&server, &two, "dan").await.ok(201);
}

#[sqlx::test]
async fn someone_banned_does_not_learn_about_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let eve = server.join(&ann, &id, "eve").await;
    ann.put(&format!("/servers/{id}/bans/{}", eve.id), json!({})).await.ok(204);
    let code = ann.invite(&id).await;
    start(&ann, &id, true).await.ok(201);
    let reply = eve.post("/invites/accept", json!({ "code": code })).await.ok(403);
    assert_eq!(reply["error"]["code"], "forbidden");
}

#[sqlx::test]
async fn joining_at_the_same_moment_is_before_or_refused(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    for i in 0..5 {
        let eve = server.admin(&format!("eve{i}")).await;
        let code = ann.invite(&id).await;
        let (joined, started) = tokio::join!(
            eve.post("/invites/accept", json!({ "code": code })),
            start(&ann, &id, false)
        );
        started.ok(201);
        let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
        let newest = &log["entries"][0]["action"];
        if joined.status == 200 {
            assert_eq!(newest, "lockdown_started");
        } else {
            refused(joined, "joining_paused");
        }
        end(&ann, &id).await.ok(204);
    }
}

#[sqlx::test]
async fn only_moderators_write_while_it_is_read_only(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mod_ = server.join(&ann, &id, "mod").await;
    let boss = server.join(&ann, &id, "boss").await;
    ann.give_role(&id, &mod_, json!(["manage_messages"])).await;
    ann.give_role(&id, &boss, json!(["administrator"])).await;
    // Someone who keeps order in one channel writes in that one.
    let other = json!({ "name": "other", "kind": "text" });
    let other = text(&ann.post(&format!("/servers/{id}/channels"), other).await.ok(201)["id"]);
    let host = server.join(&ann, &id, "host").await;
    let rule = json!({ "allow": ["manage_messages"] });
    ann.put(&format!("/channels/{other}/overrides/members/{}", host.id), rule).await.ok(204);
    let mine = text(&bob.say(&channel, "before").await["id"]);
    let voice = ann.voice_channel(&id).await;
    let before = details(&bob, &id).await;

    start(&ann, &id, true).await.ok(201);
    refused(say(&bob, &channel).await, "read_only");
    let reply = json!({ "body": "x", "thread_root_id": mine });
    refused(bob.post_message(&channel, reply).await, "read_only");
    refused(bob.patch(&format!("/messages/{mine}"), json!({ "body": "x" })).await, "read_only");
    let file = json!({ "name": "a.txt", "size": 1 });
    refused(bob.post(&format!("/channels/{channel}/files"), file).await, "read_only");
    let theme = themes::theme("x").to_string();
    refused(themes::share(&bob, &id, theme.clone()).await, "read_only");
    refused(say(&host, &channel).await, "read_only");
    for who in [&ann, &boss, &mod_] {
        say(who, &channel).await.ok(201);
        themes::share(who, &id, theme.clone()).await.ok(201);
    }
    say(&host, &other).await.ok(201);
    // Reading, reactions, deleting one's own and calls go on.
    bob.get(&format!("/channels/{channel}/messages")).await.ok(200);
    let reaction = json!({ "emoji": "👍", "reacted": true });
    bob.put(&format!("/messages/{mine}/reactions"), reaction).await.ok(200);
    bob.post(&format!("/channels/{voice}/call"), Value::Null).await.ok(200);
    bob.delete(&format!("/messages/{mine}")).await.ok(204);
    // It says why, to whoever may ask.
    let path = format!("/channels/{channel}/access/{}", bob.id);
    let why = ann.get(&path).await.ok(200).to_string();
    assert!(why.contains("\"lockdown\""), "{why}");
    let now = details(&bob, &id).await;
    assert!(!now["permissions"].as_array().unwrap().contains(&json!("send_messages")));

    // Ending it brings back exactly what was there.
    end(&ann, &id).await.ok(204);
    say(&bob, &channel).await.ok(201);
    let after = details(&bob, &id).await;
    assert_eq!(after["permissions"], before["permissions"]);
    assert_eq!(after["roles"], before["roles"]);
}

/// The title of a stream is a message that everyone in the channel sees.
#[sqlx::test]
async fn nobody_writes_through_the_title_of_a_stream(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mod_ = server.join(&ann, &id, "mod").await;
    ann.give_role(&id, &mod_, json!(["manage_messages"])).await;
    let lounge = ann.voice_channel(&id).await;
    let stage = json!({ "name": "stage", "kind": "voice" });
    let stage = text(&ann.post(&format!("/servers/{id}/channels"), stage).await.ok(201)["id"]);
    // In this one, streaming was all that bob could do before.
    let rule = json!({ "deny": ["send_messages"] });
    ann.put(&format!("/channels/{stage}/overrides/members/{}", bob.id), rule).await.ok(204);
    let stream = |title: &str| json!({ "title": title, "nonce": uuid::Uuid::new_v4() });
    let path = format!("/channels/{lounge}/streams");
    let running = stream("before");
    let made = bob.post(&path, running.clone()).await.ok(201);

    start(&ann, &id, true).await.ok(201);
    refused(bob.post(&path, stream("spam")).await, "read_only");
    // The one that runs goes on, also if its answer was lost.
    let again = bob.post(&path, running).await.ok(200);
    assert_eq!(again["id"], made["id"]);
    assert!(again["stream_ended_at"].is_null(), "{again}");
    mod_.post(&path, stream("news")).await.ok(201);
    bob.post(&format!("/channels/{stage}/streams"), stream("game")).await.ok(201);

    // Without stopping writing, everyone streams.
    ann.patch(&format!("/servers/{id}/lockdown"), json!({ "read_only": false })).await.ok(200);
    bob.post(&path, stream("game")).await.ok(201);
}

#[sqlx::test]
async fn only_moderators_vote_while_it_is_read_only(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mod_ = server.join(&ann, &id, "mod").await;
    let reader = server.join(&ann, &id, "reader").await;
    ann.give_role(&id, &mod_, json!(["manage_messages"])).await;
    let rule = json!({ "deny": ["send_messages"] });
    ann.put(&format!("/channels/{channel}/overrides/members/{}", reader.id), rule).await.ok(204);
    let poll = json!({ "answers": ["Yes", "No"], "several": false, "minutes": 60 });
    let poll = ann.post_message(&channel, json!({ "body": "Tonight?", "poll": poll })).await;
    let path = format!("/messages/{}/vote", text(&poll.ok(201)["id"]));
    let vote = |answers: &[i16]| json!({ "answers": answers });
    bob.put(&path, vote(&[0])).await.ok(200);

    start(&ann, &id, true).await.ok(201);
    refused(bob.put(&path, vote(&[1])).await, "read_only");
    // Also someone who reads and votes here, and never writes.
    refused(reader.put(&path, vote(&[1])).await, "read_only");
    for who in [&ann, &mod_] {
        who.put(&path, vote(&[1])).await.ok(200);
    }
    // As in a timeout, a vote can be taken back.
    let after = bob.put(&path, vote(&[])).await.ok(200);
    assert_eq!(after["poll"]["voters"], 2);
    end(&ann, &id).await.ok(204);
    reader.put(&path, vote(&[1])).await.ok(200);
}

#[sqlx::test]
async fn only_moderators_say_when_they_are_free_while_it_is_read_only(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mod_ = server.join(&ann, &id, "mod").await;
    ann.give_role(&id, &mod_, json!(["manage_messages"])).await;
    let question = free_times::ask(&ann, &channel).await;
    let path = format!("/messages/{question}/free-times");
    let evenings = json!(["2222", "0000"]);
    let first = free_times::answer(&bob, &question, evenings.clone(), &Value::Null).await.ok(200);
    let own = json!({ "days": [], "instead_of": first["version"] });

    start(&ann, &id, true).await.ok(201);
    let other = json!(["0000", "2222"]);
    refused(free_times::answer(&bob, &question, other, &first["version"]).await, "read_only");
    free_times::answer(&mod_, &question, evenings, &Value::Null).await.ok(200);
    // Like a vote, an answer can be taken back.
    bob.put(&path, own).await.ok(200);
}

#[sqlx::test]
async fn only_moderators_work_on_a_goal_while_it_is_read_only(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mod_ = server.join(&ann, &id, "mod").await;
    ann.give_role(&id, &mod_, json!(["manage_messages"])).await;
    let alone = goals::set(&bob, &channel, "Beat the boss", None).await;
    let together = goals::set(&ann, &channel, "Rescue villagers", Some(100)).await;
    goals::say(&bob, &alone, "on_the_way").await.ok(200);
    goals::count(&bob, &together, 5).await.ok(200);

    start(&ann, &id, true).await.ok(201);
    refused(goals::say(&bob, &alone, "done").await, "read_only");
    refused(goals::count(&bob, &together, 5).await, "read_only");
    refused(goals::change(&bob, &alone, json!({ "title": "spam" })).await, "read_only");
    refused(bob.post_message(&channel, goals::goal("spam", None)).await, "read_only");
    goals::say(&mod_, &alone, "done").await.ok(200);
    goals::count(&mod_, &together, 5).await.ok(200);
    // Like a vote, it can be taken back.
    for message in [&alone, &together] {
        goals::take_back(&bob, message).await.ok(200);
    }
}

/// Everyone who sees the channel sees what a planned stream is called.
#[sqlx::test]
async fn nobody_writes_through_a_planned_stream(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mod_ = server.join(&ann, &id, "mod").await;
    ann.give_role(&id, &mod_, json!(["manage_messages"])).await;
    let lounge = ann.voice_channel(&id).await;
    let stream = |title: &str| {
        let mut body = planned::plan(&lounge, title, 24);
        body["is_stream"] = json!(true);
        body["nonce"] = json!(uuid::Uuid::new_v4());
        body
    };
    let path = format!("/servers/{id}/events");
    let first = stream("before");
    let made = bob.post(&path, first.clone()).await.ok(201);
    let own = format!("/events/{}", text(&made["id"]));

    start(&ann, &id, true).await.ok(201);
    refused(bob.post(&path, stream("spam")).await, "read_only");
    refused(bob.put(&own, planned::plan(&lounge, "spam", 24)).await, "read_only");
    // Sent again, because the app may not have heard the answer.
    assert_eq!(bob.post(&path, first).await.ok(200)["id"], made["id"]);
    mod_.post(&path, stream("news")).await.ok(201);

    end(&ann, &id).await.ok(204);
    bob.put(&own, planned::plan(&lounge, "after", 24)).await.ok(200);
}

/// What a role says always or never comes before it, and doesn't open or close anything else.
#[sqlx::test]
async fn it_holds_with_roles_that_say_always_or_never(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let role = async |name: &str, body: Value| {
        let who = server.join(&ann, &id, name).await;
        let role = ann.post(&format!("/servers/{id}/roles"), body).await.ok(201);
        let role = text(&role["id"]);
        ann.put(&format!("/servers/{id}/members/{}/roles/{role}", who.id), Value::Null)
            .await
            .ok(204);
        who
    };
    let writer =
        json!({ "name": "a", "permissions": ["send_messages"], "always": ["send_messages"] });
    let writer = role("writer", writer).await;
    let keeper =
        json!({ "name": "b", "permissions": ["manage_messages"], "always": ["manage_messages"] });
    let keeper = role("keeper", keeper).await;
    let silent = json!({ "name": "c", "permissions": [], "never": ["send_messages"] });
    let silent = role("silent", silent).await;
    // Their first role would let them write on.
    let demoted = json!({ "name": "d", "permissions": [], "never": ["manage_messages"] });
    let demoted = role("demoted", demoted).await;
    ann.give_role(&id, &demoted, json!(["manage_messages"])).await;

    start(&ann, &id, true).await.ok(201);
    refused(say(&writer, &channel).await, "read_only");
    refused(say(&demoted, &channel).await, "read_only");
    say(&keeper, &channel).await.ok(201);
    refused(say(&silent, &channel).await, "forbidden");
    end(&ann, &id).await.ok(204);
    say(&writer, &channel).await.ok(201);
    say(&demoted, &channel).await.ok(201);
    refused(say(&silent, &channel).await, "forbidden");
}

/// Someone who may not write anyway hears the usual reason.
#[sqlx::test]
async fn it_is_not_blamed_for_other_limits(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let rule = json!({ "deny": ["send_messages"] });
    ann.put(&format!("/channels/{channel}/overrides/members/{}", bob.id), rule).await.ok(204);
    start(&ann, &id, true).await.ok(201);
    assert_eq!(say(&bob, &channel).await.ok(403)["error"]["code"], "forbidden");
}

#[sqlx::test]
async fn ends_on_time_also_after_a_restart(db: PgPool) {
    let mut server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let code = ann.invite(&id).await;
    start(&ann, &id, true).await.ok(201);
    server.stop().await;
    let server = TestServer::start(db.clone()).await;
    let (ann, bob) = (ann.on(&server), bob.on(&server));
    pass(&db, 59).await;
    refused(say(&bob, &channel).await, "read_only");
    refused(register(&server, &code, "dan").await, "joining_paused");
    pass(&db, 2).await;
    say(&bob, &channel).await.ok(201);
    register(&server, &code, "dan").await.ok(201);
    assert_eq!(details(&ann, &id).await["lockdown"], Value::Null);
    // It is over, so there is nothing to change or end, and a new one can start.
    let path = format!("/servers/{id}/lockdown");
    ann.patch(&path, json!({ "minutes": 5 })).await.ok(404);
    end(&ann, &id).await.ok(404);
    start(&ann, &id, false).await.ok(201);
}

#[sqlx::test]
async fn everyone_sees_it_but_not_who_started_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    ann.give_role(&id, &cat, json!(["lock_down"])).await;
    let without = details(&bob, &id).await;
    assert_eq!(without.get("lockdown"), Some(&Value::Null));

    let started = start(&cat, &id, true).await.ok(201);
    assert_eq!((&started["read_only"], &started["started_by"]), (&json!(true), &json!(cat.id)));
    assert_eq!(details(&ann, &id).await["lockdown"], started);
    let seen = details(&bob, &id).await["lockdown"].clone();
    assert_eq!(seen["until"], started["until"]);
    assert_eq!(seen["read_only"], true);
    assert_eq!(seen["started_by"], Value::Null);
    // The one who comes second gets the first one's.
    start(&ann, &id, false).await.ok(409);
    assert_eq!(details(&ann, &id).await["lockdown"], started);
}

#[sqlx::test]
async fn takes_its_own_permission_and_goes_in_the_log(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let cat = server.join(&ann, &id, "cat").await;
    let dan = server.join(&ann, &id, "dan").await;
    ann.give_role(&id, &cat, json!(["lock_down"])).await;
    ann.give_role(&id, &dan, json!(["manage_server", "manage_messages", "ban_members"])).await;
    let path = format!("/servers/{id}/lockdown");
    start(&dan, &id, true).await.ok(403);
    server.admin("eve").await.post(&path, json!({ "minutes": 5 })).await.ok(404);
    for minutes in [0, 4321] {
        cat.post(&path, json!({ "minutes": minutes })).await.ok(400);
    }

    start(&cat, &id, true).await.ok(201);
    dan.patch(&path, json!({ "read_only": false })).await.ok(403);
    end(&dan, &id).await.ok(403);
    cat.patch(&path, json!({ "minutes": 4321 })).await.ok(400);
    let changed = cat.patch(&path, json!({ "minutes": 4320, "read_only": false })).await.ok(200);
    assert_eq!(changed["read_only"], false);
    // Nothing changes, so nothing is noted.
    cat.patch(&path, json!({ "read_only": false })).await.ok(200);
    end(&ann, &id).await.ok(204);

    let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
    let of = |i: usize| &log["entries"][i];
    let actions = [0, 1, 2].map(|i| text(&of(i)["action"]));
    assert_eq!(actions, ["lockdown_ended", "lockdown_changed", "lockdown_started"]);
    assert_eq!(
        [0, 1, 2].map(|i| text(&of(i)["actor_id"])),
        [&ann.id, &cat.id, &cat.id].map(String::clone)
    );
    assert_eq!(of(2)["details"]["read_only"], true);
    assert!(of(2)["details"]["until"].is_string());
    assert_eq!(of(1)["details"]["read_only"], json!({ "from": true, "to": false }));
    assert_eq!(of(1)["details"]["until"]["to"], changed["until"]);
}

#[sqlx::test]
async fn shows_who_joined_lately_and_how(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    ann.give_role(&id, &bob, json!(["lock_down"])).await;
    let made = ann.post(&format!("/servers/{id}/invites"), json!({ "max_uses": 9 })).await.ok(201);
    let mut people = vec![];
    for name in ["cat", "dan", "eve"] {
        people.push(server.signed_in(register(&server, &text(&made["code"]), name).await.ok(201)));
    }
    let path = format!("/servers/{id}/joined-lately");
    people[0].get(&path).await.ok(403);
    server.admin("zoe").await.get(&path).await.ok(404);

    let list = bob.get(&path).await.ok(200);
    let joined = list["joined"].as_array().unwrap();
    let ids = |all: &[Value]| all.iter().map(|j| text(&j["user_id"])).collect::<Vec<_>>();
    // Newest first, with the owner who made the server last.
    let [cat, dan, eve] = [&people[0].id, &people[1].id, &people[2].id];
    assert_eq!(ids(joined), [eve, dan, cat, &bob.id, &ann.id].map(String::clone));
    assert_eq!(list["has_more"], false);
    assert_eq!(joined[0]["username"], "eve");
    assert_eq!((&joined[0]["invite_id"], &joined[0]["invited_by"]), (&made["id"], &json!(ann.id)));
    assert_eq!(joined[4]["invite_id"], Value::Null);
    // The code would let people in.
    assert!(!list.to_string().contains(&text(&made["code"])));

    // The next page, and only a part of the time.
    let after = format!("{path}?before={}", joined[1]["seq"]);
    let rest = bob.get(&after).await.ok(200);
    assert_eq!(ids(rest["joined"].as_array().unwrap()), [cat, &bob.id, &ann.id].map(String::clone));
    sqlx::query(
        "UPDATE members SET joined_at = joined_at - interval '2 hours' WHERE user_id <> $1",
    )
    .bind(people[2].id.parse::<uuid::Uuid>().unwrap())
    .execute(&db)
    .await
    .unwrap();
    let hour = bob.get(&format!("{path}?hours=1")).await.ok(200);
    assert_eq!(ids(hour["joined"].as_array().unwrap()), std::slice::from_ref(eve));
    for hours in [0, 169] {
        bob.get(&format!("{path}?hours={hours}")).await.ok(400);
    }
    // Whoever has left is not in it.
    people[2].delete(&format!("/servers/{id}/members/{eve}")).await.ok(204);
    let hour = bob.get(&format!("{path}?hours=1")).await.ok(200);
    assert_eq!(hour["joined"], json!([]));
}
