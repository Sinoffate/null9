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

fn channels_of(seen: &Value) -> Vec<&str> {
    seen["channels"].as_array().unwrap().iter().map(|c| c["id"].as_str().unwrap()).collect()
}

fn may(seen: &Value, channel: &str, permission: &str) -> bool {
    let channels = seen["channels"].as_array().unwrap();
    let here = channels.iter().find(|c| c["id"] == channel).expect("they see the channel");
    here["permissions"].as_array().unwrap().iter().any(|p| p == permission)
}

#[sqlx::test]
async fn several_roles_are_seen_as_someone_who_has_all_of_them(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200)["has_role_previews"], true);
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let base = everyone(&ann, &id).await;
    let high = ann.give_role(&id, &ann, json!([])).await;
    ann.give_role(&id, &bob, json!(["manage_roles"])).await;
    let one = ann.give_role(&id, &cat, json!(["manage_messages"])).await;
    let two = ann.give_role(&id, &cat, json!([])).await;
    let deny = |who: &str| json!({ "role_id": who, "deny": ["view_channel"] });
    let allow = |who: &str| json!({ "role_id": who, "allow": ["view_channel"] });
    let make = async |overrides: Value| {
        let body = json!({ "name": "x", "kind": "text", "overrides": overrides });
        text(&ann.post(&format!("/servers/{id}/channels"), body).await.ok(201)["id"])
    };
    let ones = make(json!([deny(&base), allow(&one)])).await;
    let twos = make(json!([deny(&base), allow(&two)])).await;

    let preview = format!("/servers/{id}/preview");
    let both = format!("{preview}?role_ids={one},{two}");
    let seen = ann.get(&both).await.ok(200);
    for channel in [&open, &ones, &twos] {
        assert!(may(&seen, channel, "manage_messages"));
    }
    // It is what someone with these roles really has.
    assert_eq!(seen, ann.get(&format!("{preview}?user_id={}", cat.id)).await.ok(200));
    let alone = ann.get(&format!("{preview}?role_ids={two}")).await.ok(200);
    assert_eq!(alone, ann.get(&format!("{preview}?role_id={two}")).await.ok(200));
    assert!(!channels_of(&alone).contains(&ones.as_str()));

    // Bob sees neither of the two private channels.
    let seen = bob.get(&both).await.ok(200);
    assert!(channels_of(&seen).contains(&open.as_str()));
    assert!(!seen.to_string().contains(&ones) && !seen.to_string().contains(&twos));
    // One role that is too high is enough for a refusal.
    bob.get(&format!("{preview}?role_ids={one},{high}")).await.ok(403);
    cat.get(&format!("{preview}?role_ids={base}")).await.ok(403);

    let (elsewhere, _) = ann.create_server().await;
    let foreign = everyone(&ann, &elsewhere).await;
    ann.get(&format!("{preview}?role_ids={one},{foreign}")).await.ok(404);
    for wrong in [
        "role_ids=".to_owned(),
        format!("role_ids={one},"),
        format!("role_ids={one}&role_id={two}"),
        format!("role_ids={one}&user_id={}", cat.id),
        format!("role_ids={one}&channel_id={open}"),
    ] {
        ann.get(&format!("{preview}?{wrong}")).await.ok(400);
    }
}

#[sqlx::test]
async fn a_trial_run_of_a_role_says_what_someone_with_it_would_see(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, open) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let base = everyone(&ann, &id).await;
    let high = ann.give_role(&id, &ann, json!([])).await;
    let bobs = ann.give_role(&id, &bob, json!(["manage_roles", "manage_messages"])).await;
    let guest = ann.give_role(&id, &ann, json!([])).await;
    let make = async |overrides: Value| {
        let body = json!({ "name": "x", "kind": "text", "overrides": overrides });
        text(&ann.post(&format!("/servers/{id}/channels"), body).await.ok(201)["id"])
    };
    // Bob can't see this one, and a guest can.
    let hidden = make(json!([
        { "role_id": base, "deny": ["view_channel"] },
        { "role_id": guest, "allow": ["view_channel"] },
    ]))
    .await;

    let role = format!("/servers/{id}/roles/{guest}");
    let change = json!({ "permissions": ["manage_messages"], "knows_parts": true });
    let with = format!("{role}?dry_run=true&see_as={guest}");
    let saved = ann.get(&format!("/servers/{id}")).await.ok(200);
    let tried = ann.patch(&with, change.clone()).await.ok(200);
    let (before, after) = (&tried["seen"]["before"], &tried["seen"]["after"]);
    for channel in [&open, &hidden] {
        assert!(!may(before, channel, "manage_messages"));
        assert!(may(after, channel, "manage_messages"));
    }
    // Together with the rest of the answer, and only for those who ask.
    assert_eq!(tried["people"], json!([]), "the owner can do everything already");
    let plain = ann.patch(&format!("{role}?dry_run=true"), change.clone()).await.ok(200);
    assert!(plain.get("seen").is_none());
    // Other roles than the one that changes count too.
    let other = format!("{role}?dry_run=true&see_as={base}");
    let tried_other = ann.patch(&other, change.clone()).await.ok(200);
    assert_eq!(tried_other["seen"]["before"], tried_other["seen"]["after"]);

    let bobs_trial = bob.patch(&with, change.clone()).await.ok(200);
    assert!(may(&bobs_trial["seen"]["after"], &open, "manage_messages"));
    assert!(!bobs_trial.to_string().contains(&hidden));
    for above in [&high, &bobs] {
        let path = format!("{role}?dry_run=true&see_as={guest},{above}");
        bob.patch(&path, change.clone()).await.ok(403);
    }

    // It never goes with saving.
    ann.patch(&format!("{role}?see_as={guest}"), change.clone()).await.ok(400);
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200), saved);

    // Once saved, it is as the trial run said.
    let preview = format!("/servers/{id}/preview?role_ids={guest}");
    assert_eq!(&ann.get(&preview).await.ok(200), before);
    ann.patch(&role, change.clone()).await.ok(200);
    assert_eq!(&ann.get(&preview).await.ok(200), after);

    // Changing roles is not enough to look as one.
    let only = json!({ "permissions": ["manage_roles", "manage_messages"], "knows_parts": true });
    ann.patch(&format!("/servers/{id}/roles/{bobs}"), only).await.ok(200);
    bob.patch(&format!("{role}?dry_run=true"), change.clone()).await.ok(200);
    bob.patch(&with, change).await.ok(403);
}

#[sqlx::test]
async fn a_trial_run_in_a_channel_or_group_says_what_some_roles_would_see(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let base = everyone(&ann, &id).await;
    let high = ann.give_role(&id, &ann, json!([])).await;
    ann.give_role(&id, &bob, json!(["manage_roles", "manage_channels"])).await;
    let guest = ann.give_role(&id, &ann, json!([])).await;
    let staff = group(&ann, &id).await;
    let made = channel(&ann, &id, &staff).await;
    let hidden = channel(&ann, &id, &staff).await;
    let hide = json!({ "deny": ["view_channel"] });
    ann.put(&format!("/channels/{hidden}/overrides/{base}"), hide.clone()).await.ok(204);

    let sees = |tried: &Value, when: &str, channel: &str| {
        channels_of(&tried["seen"][when]).contains(&channel)
    };
    let look = format!("dry_run=true&see_as={guest}");
    let saved = ann.get(&format!("/servers/{id}")).await.ok(200);

    // Everyone loses a group, but one role keeps a channel in it.
    let of_group = format!("/servers/{id}/groups/{staff}/overrides/{base}");
    let tried = ann.put(&format!("{of_group}?{look}"), hide.clone()).await.ok(200);
    assert!(sees(&tried, "before", &made) && !sees(&tried, "after", &made));
    let of_channel = format!("/channels/{hidden}/overrides/{guest}");
    let show = json!({ "allow": ["view_channel"] });
    let tried = ann.put(&format!("{of_channel}?{look}"), show.clone()).await.ok(200);
    assert!(!sees(&tried, "before", &hidden) && sees(&tried, "after", &hidden));
    // Following the group opens the channel again.
    let follow = json!({ "follows_group": true });
    let path = format!("/channels/{hidden}?{look}");
    let tried = ann.patch(&path, follow.clone()).await.ok(200);
    assert!(!sees(&tried, "before", &hidden) && sees(&tried, "after", &hidden));
    // Changing nothing about a group shows the same twice.
    let path = format!("/servers/{id}/groups/{staff}?{look}");
    let tried = ann.patch(&path, json!({ "name": "Crew" })).await.ok(200);
    assert_eq!(tried["seen"]["before"], tried["seen"]["after"]);
    let copy = json!({ "channel_id": hidden });
    let path = format!("/channels/{made}/overrides/copy?{look}");
    let tried = ann.post(&path, copy).await.ok(200);
    assert!(sees(&tried, "before", &made) && !sees(&tried, "after", &made));
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200), saved);

    // Bob learns of no channel that he can't see, and of no role above his own.
    let quiet = json!({ "deny": ["send_messages"] });
    let tried = bob.put(&format!("{of_group}?{look}"), quiet.clone()).await.ok(200);
    assert!(may(&tried["seen"]["before"], &made, "send_messages"));
    assert!(!may(&tried["seen"]["after"], &made, "send_messages"));
    assert!(!tried.to_string().contains(&hidden));
    let path = format!("{of_group}?dry_run=true&see_as={high}");
    bob.put(&path, quiet.clone()).await.ok(403);

    // What the trial run showed can still be saved by its check, and only without looking.
    let check = text(&tried["check"]);
    let path = format!("{of_group}?expect={check}");
    bob.put(&format!("{path}&see_as={guest}"), quiet.clone()).await.ok(400);
    bob.put(&path, quiet).await.ok(204);
    // Someone who gets a role in one place is a person, and these are about roles.
    let path = format!("/channels/{made}/members/{}/roles/{guest}?{look}", bob.id);
    ann.put(&path, json!({})).await.ok(400);
}
