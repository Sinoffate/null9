//! "Why can they do this?", seeing a server as someone else, and trial runs.

use crate::common::{Client, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;

async fn everyone(client: &Client, server: &str) -> String {
    let roles = client.get(&format!("/servers/{server}")).await.ok(200)["roles"].clone();
    text(&roles.as_array().unwrap().iter().find(|r| r["position"] == 0).unwrap()["id"])
}

async fn group(client: &Client, server: &str) -> String {
    let body = json!({ "name": "Staff" });
    text(&client.post(&format!("/servers/{server}/groups"), body).await.ok(201)["id"])
}

async fn channel(client: &Client, server: &str, group: &str) -> String {
    let body = json!({ "name": "c", "kind": "text", "group_id": group });
    text(&client.post(&format!("/servers/{server}/channels"), body).await.ok(201)["id"])
}

async fn seen(client: &Client, server: &str, channel: &str) -> Value {
    let details = client.get(&format!("/servers/{server}")).await.ok(200);
    let channels = details["channels"].as_array().unwrap();
    channels.iter().find(|c| c["id"] == channel).cloned().unwrap_or_default()
}

#[sqlx::test]
async fn the_reason_names_what_decided_and_matches_what_they_may_do(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let base = everyone(&ann, &id).await;
    let helper = ann.give_role(&id, &bob, json!(["manage_messages"])).await;
    let boss = ann.give_role(&id, &cat, json!(["administrator"])).await;
    let staff = group(&ann, &id).await;
    let made = channel(&ann, &id, &staff).await;
    let rules = format!("/servers/{id}/groups/{staff}/overrides");
    ann.put(&format!("{rules}/{base}"), json!({ "deny": ["speak"] })).await.ok(204);
    ann.put(&format!("{rules}/{helper}"), json!({ "allow": ["connect"] })).await.ok(204);
    let path = format!("{rules}/members/{}", bob.id);
    ann.put(&path, json!({ "deny": ["send_messages"] })).await.ok(204);

    let why =
        async |who: &Client| ann.get(&format!("/channels/{made}/access/{}", who.id)).await.ok(200);
    let of = |answer: &Value, permission: &str| {
        let list = answer["permissions"].as_array().unwrap();
        let one = list.iter().find(|p| p["permission"] == permission).unwrap().clone();
        (one["allowed"].clone(), text(&one["decided_by"]), one["role_ids"].clone())
    };
    let answer = why(&bob).await;
    assert_eq!(answer["group_id"], staff);
    for (permission, allowed, decided_by, roles) in [
        ("view_channel", true, "roles", json!([base])),
        ("manage_messages", true, "roles", json!([helper])),
        ("manage_roles", false, "roles", json!([])),
        ("speak", false, "override_for_everyone", json!([base])),
        ("connect", true, "override_for_roles", json!([helper])),
        ("send_messages", false, "override_for_person", json!([])),
    ] {
        assert_eq!(of(&answer, permission), (json!(allowed), decided_by.into(), roles));
    }
    assert_eq!(of(&why(&ann).await, "speak"), (json!(true), "owner".into(), json!([])));
    let expected = (json!(true), "administrator".into(), json!([boss]));
    assert_eq!(of(&why(&cat).await, "speak"), expected);

    // The answer and what the person is really given agree on every permission.
    for hidden in [false, true] {
        if hidden {
            ann.put(&path, json!({ "deny": ["view_channel"] })).await.ok(204);
            assert_eq!(of(&why(&bob).await, "speak").1, "cannot_view");
        }
        let real = seen(&bob, &id, &made).await["permissions"].clone();
        let real = real.as_array().cloned().unwrap_or_default();
        for one in why(&bob).await["permissions"].as_array().unwrap() {
            assert_eq!(one["allowed"], real.contains(&one["permission"]), "{one}");
        }
    }

    cat.get(&format!("/channels/{made}/access/{}", bob.id)).await.ok(200);
    // Bob cannot see the channel, and Dan may not manage it.
    bob.get(&format!("/channels/{made}/access/{}", cat.id)).await.ok(404);
    let dan = server.join(&ann, &id, "dan").await;
    dan.get(&format!("/channels/{made}/access/{}", dan.id)).await.ok(403);
}

#[sqlx::test]
async fn seeing_as_someone_else_shows_no_more_than_both_can_see(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let base = everyone(&ann, &id).await;
    let high = ann.give_role(&id, &ann, json!([])).await;
    ann.give_role(&id, &bob, json!(["manage_roles"])).await;
    let guest = ann.give_role(&id, &cat, json!([])).await;
    let deny = |who: &str| json!({ "role_id": who, "deny": ["view_channel"] });
    let make = async |overrides: Value| {
        let body = json!({ "name": "x", "kind": "text", "overrides": overrides });
        text(&ann.post(&format!("/servers/{id}/channels"), body).await.ok(201)["id"])
    };
    // One that only Cat can see, and one that only Bob can.
    let cats = make(json!([deny(&base), { "role_id": guest, "allow": ["view_channel"] }])).await;
    let bobs = make(json!([deny(&guest)])).await;

    let preview = format!("/servers/{id}/preview");
    let expect = |answer: Value, channel: &str| {
        answer["channels"].as_array().unwrap().iter().any(|c| c["id"] == channel)
    };
    for whom in [format!("role_id={guest}"), format!("user_id={}", cat.id)] {
        let answer = bob.get(&format!("{preview}?{whom}")).await.ok(200);
        assert!(expect(answer.clone(), &open));
        assert!(!answer.to_string().contains(&cats) && !answer.to_string().contains(&bobs));
        let answer = ann.get(&format!("{preview}?{whom}")).await.ok(200);
        assert!(expect(answer.clone(), &cats) && !expect(answer, &bobs));
    }
    bob.get(&format!("{preview}?role_id={high}")).await.ok(403);
    bob.get(&format!("{preview}?user_id={}", ann.id)).await.ok(403);
    bob.get(&preview).await.ok(400);
    cat.get(&format!("{preview}?role_id={base}")).await.ok(403);
}

#[sqlx::test]
async fn a_trial_run_saves_nothing_and_says_what_would_happen(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let base = everyone(&ann, &id).await;
    let staff = group(&ann, &id).await;
    let follows = channel(&ann, &id, &staff).await;
    let own = channel(&ann, &id, &staff).await;
    ann.patch(&format!("/channels/{own}"), json!({ "follows_group": false })).await.ok(204);

    let path = format!("/servers/{id}/groups/{staff}/overrides/{base}");
    let hide = json!({ "deny": ["view_channel"] });
    let trial = ann.put(&format!("{path}?dry_run=true"), hide.clone()).await.ok(200);
    assert_eq!(trial["channels"], json!([follows]));
    assert_eq!(trial["unchanged_channels"], json!([own]));
    assert_eq!(trial["more_people"], false);
    // Everyone but the owner, who sees every channel anyway.
    assert_eq!(trial["people"].as_array().unwrap().len(), 1);
    assert_eq!(trial["people"][0]["user_id"], bob.id);
    assert_eq!(trial["people"][0]["gained"], json!([]));
    assert_eq!(trial["people"][0]["lost"][0], "view_channel");
    bob.get(&format!("/channels/{follows}/messages")).await.ok(200);

    // Somebody joins in between, so this would now do something else.
    let cat = server.join(&ann, &id, "cat").await;
    let save = |trial: &Value| format!("{path}?expect={}", text(&trial["check"]));
    ann.put(&save(&trial), hide.clone()).await.ok(409);
    cat.get(&format!("/channels/{follows}/messages")).await.ok(200);
    let trial = ann.put(&format!("{path}?dry_run=true"), hide.clone()).await.ok(200);
    assert_eq!(trial["people"].as_array().unwrap().len(), 2);
    ann.put(&save(&trial), hide).await.ok(204);
    cat.get(&format!("/channels/{follows}/messages")).await.ok(404);
    cat.get(&format!("/channels/{own}/messages")).await.ok(200);

    let follow = json!({ "follows_group": true });
    let trial = ann.patch(&format!("/channels/{own}?dry_run=true"), follow).await.ok(200);
    assert_eq!(trial["people"].as_array().unwrap().len(), 2);
    cat.get(&format!("/channels/{own}/messages")).await.ok(200);
}

/// Everything here is about the channels of someone who cannot see all of them.
#[sqlx::test]
async fn refusals_name_what_is_in_the_way_and_trials_hide_private_channels(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let base = everyone(&ann, &id).await;
    let high = ann.give_role(&id, &ann, json!([])).await;
    ann.give_role(&id, &bob, json!(["manage_roles", "manage_channels"])).await;
    let staff = group(&ann, &id).await;
    let made = channel(&ann, &id, &staff).await;
    let hidden = channel(&ann, &id, &staff).await;
    let hide = json!({ "deny": ["view_channel"] });
    ann.put(&format!("/channels/{hidden}/overrides/{base}"), hide).await.ok(204);
    let quiet = json!({ "deny": ["send_messages"] });
    let rules = format!("/servers/{id}/groups/{staff}/overrides/{base}?dry_run=true");
    let trial = bob.put(&rules, quiet.clone()).await.ok(200);
    assert_eq!(trial["channels"], json!([made]));
    assert_eq!(trial["unchanged_channels"], json!([]));

    ann.put(&format!("/channels/{made}/overrides/{high}"), quiet).await.ok(204);
    let follow = json!({ "follows_group": true });
    let refused = bob.patch(&format!("/channels/{made}"), follow).await.ok(403);
    assert_eq!(refused["error"]["role_id"], high);
}

#[sqlx::test]
async fn following_a_hidden_group_is_refused_and_tells_nothing_about_it(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let base = everyone(&ann, &id).await;
    let staff = group(&ann, &id).await;
    let rules = format!("/servers/{id}/groups/{staff}/overrides");
    let hide = json!({ "deny": ["view_channel"] });
    ann.put(&format!("{rules}/{base}"), hide).await.ok(204);
    // Bob runs one channel inside a group that he cannot see.
    let one = channel(&ann, &id, &staff).await;
    let path = format!("/channels/{one}");
    ann.patch(&path, json!({ "follows_group": false })).await.ok(204);
    let run = json!({ "allow": ["view_channel", "manage_channels", "manage_roles"] });
    ann.put(&format!("{path}/overrides/members/{}", bob.id), run).await.ok(204);
    bob.get(&rules).await.ok(404);
    bob.patch(&path, json!({ "topic": "mine" })).await.ok(204);

    let follow = json!({ "follows_group": true });
    for query in ["?dry_run=true", ""] {
        let refused = bob.patch(&format!("{path}{query}"), follow.clone()).await.ok(400);
        assert_eq!(refused["error"]["message"], "There is no such channel group.");
    }
    // A misspelled trial run is refused, not saved.
    ann.patch(&format!("{path}?dryrun=true"), follow.clone()).await.ok(400);
    assert_eq!(seen(&ann, &id, &one).await["follows_group"], false);
    ann.patch(&path, follow).await.ok(204);
}
