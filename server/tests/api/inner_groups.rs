//! Groups in other groups: where they are, who sees them, and whose overrides they use.

use crate::{
    common::{Client, text},
    order::Scene,
};
use serde_json::{Value, json};
use sqlx::PgPool;

impl Scene {
    fn at(&self, group: &str) -> String {
        format!("/servers/{}/groups/{group}", self.id)
    }

    async fn inner(&self, name: &str, parent: &str) -> String {
        let body = json!({ "name": name, "parent_id": parent });
        let made = self.ann.post(&format!("/servers/{}/groups", self.id), body).await.ok(201);
        assert_eq!((&made["parent_id"], &made["follows_parent"]), (&json!(parent), &json!(true)));
        text(&made["id"])
    }

    async fn base(&self) -> String {
        let details = self.ann.get(&format!("/servers/{}", self.id)).await.ok(200);
        let roles = details["roles"].as_array().unwrap();
        text(&roles.iter().find(|r| r["position"] == 0).unwrap()["id"])
    }

    /// The groups that `client` sees, in order, those in another one in brackets.
    async fn tree(&self, client: &Client) -> String {
        let details = client.get(&format!("/servers/{}", self.id)).await.ok(200);
        let groups = details["groups"].as_array().unwrap();
        let mut outer = Value::Null;
        let mut names = Vec::new();
        for (place, group) in groups.iter().enumerate() {
            assert_eq!(group["position"], place);
            if group["parent_id"].is_null() {
                outer = group["id"].clone();
                names.push(text(&group["name"]));
            } else {
                assert_eq!(group["parent_id"], outer, "it comes after the group it is in");
                names.push(format!("({})", text(&group["name"])));
            }
        }
        names.join(" ")
    }

    async fn sees(&self, client: &Client, channel: &str) -> bool {
        let status = client.get(&format!("/channels/{channel}/messages")).await.status;
        assert!(status == 200 || status == 404);
        status == 200
    }
}

#[sqlx::test]
async fn groups_go_in_and_out_of_other_groups(db: PgPool) {
    let s = Scene::start(db).await;
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_inner_groups"], true);
    let (a, b) = (s.group("a").await, s.group("b").await);
    let (x, y) = (s.inner("x", &a).await, s.inner("y", &a).await);
    let z = s.inner("z", &b).await;
    assert_eq!(s.tree(&s.ann).await, "a (x) (y) b (z)");

    // The order counts within one place.
    s.ann.patch(&s.at(&y), json!({ "after": null })).await.ok(200);
    s.ann.patch(&s.at(&b), json!({ "after": null })).await.ok(200);
    assert_eq!(s.tree(&s.ann).await, "b (z) a (y) (x)");
    for (group, after) in [(&x, &z), (&x, &a), (&a, &x)] {
        s.ann.patch(&s.at(group), json!({ "after": after })).await.ok(400);
    }

    // Into another group, to a place there or last, and out again.
    let moved = s.ann.patch(&s.at(&z), json!({ "parent_id": a, "after": y })).await.ok(200);
    assert_eq!((&moved["position"], &moved["follows_parent"]), (&json!(3), &json!(false)));
    s.ann.patch(&s.at(&b), json!({ "parent_id": a })).await.ok(200);
    assert_eq!(s.tree(&s.ann).await, "a (y) (z) (x) (b)");
    s.ann.patch(&s.at(&x), json!({ "parent_id": null, "after": null })).await.ok(200);
    s.ann.patch(&s.at(&z), json!({ "parent_id": null })).await.ok(200);
    assert_eq!(s.tree(&s.ann).await, "x a (y) (b) z");

    // One level deep, whichever way someone tries it.
    let groups = format!("/servers/{}/groups", s.id);
    s.ann.post(&groups, json!({ "name": "deep", "parent_id": y })).await.ok(400);
    for (group, parent) in [(&x, &y), (&a, &x), (&a, &a), (&z, &z)] {
        s.ann.patch(&s.at(group), json!({ "parent_id": parent })).await.ok(400);
    }
    s.ann.patch(&s.at(&x), json!({ "follows_parent": true })).await.ok(400);
    let gone = "00000000-0000-7000-8000-000000000000";
    s.ann.patch(&s.at(&x), json!({ "parent_id": gone })).await.ok(400);
    let (elsewhere, _) = s.ann.create_server().await;
    let there = format!("/servers/{elsewhere}/groups");
    s.ann.post(&there, json!({ "name": "w", "parent_id": x })).await.ok(400);
    assert_eq!(s.tree(&s.ann).await, "x a (y) (b) z");

    // Everything goes with the server.
    s.ann.delete(&format!("/servers/{}", s.id)).await.ok(204);
}

#[sqlx::test]
async fn an_inner_group_follows_the_outer_one_until_it_is_changed(db: PgPool) {
    let s = Scene::start(db).await;
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    let base = s.base().await;
    let outer = s.group("outer").await;
    let (one, two) = (s.inner("one", &outer).await, s.inner("two", &outer).await);
    let top = s.channel("top", Some(&outer)).await;
    let (a, b) = (s.channel("a", Some(&one)).await, s.channel("b", Some(&two)).await);
    let own = s.channel("own", Some(&two)).await;
    s.ann.patch(&format!("/channels/{own}"), json!({ "follows_group": false })).await.ok(204);
    let rule = format!("{}/overrides/{base}", s.at(&outer));
    let hide = json!({ "deny": ["view_channel"] });
    let seen = async || {
        let mut seen = String::new();
        for (name, channel) in [("top", &top), ("a", &a), ("b", &b), ("own", &own)] {
            if s.sees(&bob, channel).await {
                seen = format!("{seen}{name} ");
            }
        }
        seen
    };

    // Closing the outer group closes all that follows it, and a trial says so.
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    let trial = s.ann.put(&format!("{rule}?dry_run=true"), hide.clone()).await.ok(200);
    let mut reached = [&top, &a, &b];
    reached.sort();
    assert_eq!(trial["channels"], json!(reached));
    assert_eq!(trial["unchanged_channels"], json!([own]));
    assert_eq!(seen().await, "top a b own ");
    s.ann.put(&rule, hide.clone()).await.ok(204);
    live.next_of("access_changed").await;
    assert_eq!(seen().await, "own ");
    // The outer group is only there because of what is in it.
    assert_eq!(s.tree(&bob).await, "outer (two)");

    // The reason names the group where the rule is.
    let why = format!("/channels/{a}/access/{}", bob.id);
    assert_eq!(s.ann.get(&why).await.ok(200)["group_id"], json!(outer));

    // Changing one group starts from the outer one's overrides and keeps the rest.
    let show = json!({ "allow": ["view_channel"] });
    let person = format!("{}/overrides/members/{}", s.at(&one), bob.id);
    s.ann.put(&person, show).await.ok(204);
    assert_eq!(seen().await, "a own ");
    let rules = s.ann.get(&format!("{}/overrides", s.at(&one))).await.ok(200);
    assert_eq!(rules.as_array().unwrap().len(), 2);
    assert_eq!(s.ann.get(&why).await.ok(200)["group_id"], json!(one));

    // Opening the outer one no longer reaches it.
    s.ann.put(&person, json!({})).await.ok(204);
    s.ann.put(&rule, json!({})).await.ok(204);
    assert_eq!(seen().await, "top b own ");

    // Until it follows again, which can be tried first.
    let follow = json!({ "follows_parent": true });
    let trial = s.ann.patch(&format!("{}?dry_run=true", s.at(&one)), follow.clone()).await;
    let trial = trial.ok(200);
    assert_eq!(trial["people"][0]["user_id"], bob.id);
    assert_eq!(seen().await, "top b own ");
    let save = |check: &str| format!("{}?expect={check}", s.at(&one));
    s.ann.patch(&save("other"), follow.clone()).await.ok(409);
    s.ann.patch(&save(&text(&trial["check"])), follow).await.ok(200);
    assert_eq!(seen().await, "top a b own ");
    assert_eq!(s.ann.get(&format!("{}/overrides", s.at(&one))).await.ok(200), json!([]));
}

#[sqlx::test]
async fn moving_or_deleting_groups_never_opens_a_channel(db: PgPool) {
    let s = Scene::start(db).await;
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    let (private, open) = (s.group("private").await, s.group("open").await);
    let mut channels = Vec::new();
    let mut groups = Vec::new();
    for name in ["a", "b", "c", "d"] {
        let group = s.inner(name, &private).await;
        channels.push(s.channel(name, Some(&group)).await);
        groups.push(group);
    }
    s.hide_group(&private).await;

    let follow = json!({ "parent_id": open, "follows_parent": true });
    s.ann.patch(&s.at(&groups[0]), json!({ "parent_id": open })).await.ok(200);
    s.ann.patch(&s.at(&groups[1]), json!({ "parent_id": null })).await.ok(200);
    s.ann.patch(&s.at(&groups[2]), follow).await.ok(200);
    s.ann.delete(&s.at(&private)).await.ok(204);
    assert_eq!(s.tree(&s.ann).await, "open (a) (c) b d");
    // Only the one that was asked to follow the open group has opened.
    for (channel, expected) in channels.iter().zip([false, false, true, false]) {
        assert_eq!(s.sees(&bob, channel).await, expected);
        assert!(s.sees(&s.ann, channel).await);
    }

    // What is in a deleted inner group goes to the group around it, with what it had.
    s.hide_group(&open).await;
    s.ann.delete(&s.at(&groups[2])).await.ok(204);
    s.ann.delete(&s.at(&groups[0])).await.ok(204);
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    for (channel, name) in [(&channels[2], "c"), (&channels[0], "a")] {
        let of = |c: &&Value| c["id"] == json!(channel);
        let found = details["channels"].as_array().unwrap().iter().find(of).unwrap();
        assert_eq!((&found["group_id"], &found["name"]), (&json!(open), &json!(name)));
        assert_eq!(found["follows_group"], false);
        assert!(!s.sees(&bob, channel).await);
    }
}

#[sqlx::test]
async fn a_hidden_group_stays_hidden(db: PgPool) {
    let s = Scene::start(db).await;
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    let (secret, open) = (s.group("secret").await, s.group("open").await);
    let (dark, light) = (s.inner("dark", &open).await, s.inner("light", &open).await);
    s.inner("deep", &secret).await;
    s.channel("x", Some(&dark)).await;
    let y = s.channel("y", Some(&light)).await;
    s.hide_group(&secret).await;
    s.hide_group(&dark).await;
    assert_eq!(s.tree(&bob).await, "open (light)");

    // Bob runs one group, and gets the same answer for a hidden one as for none.
    let gone = "00000000-0000-7000-8000-000000000000";
    let person = format!("overrides/members/{}", bob.id);
    let run = json!({ "allow": ["arrange_channels", "manage_channels",
                                "change_channel_permissions"] });
    s.ann.put(&format!("{}/{person}", s.at(&light)), run.clone()).await.ok(204);
    for field in ["parent_id", "after"] {
        let one = bob.patch(&s.at(&light), json!({ field: secret })).await.ok(400);
        assert_eq!(one, bob.patch(&s.at(&light), json!({ field: gone })).await.ok(400));
    }
    let after = bob.patch(&s.at(&light), json!({ "after": dark })).await.ok(400);
    assert_eq!(after, bob.patch(&s.at(&light), json!({ "after": gone })).await.ok(400));

    // Neither can they do anything in the outer group, or in the server.
    let groups = format!("/servers/{}/groups", s.id);
    bob.post(&groups, json!({ "name": "z" })).await.ok(403);
    bob.post(&groups, json!({ "name": "z", "parent_id": open })).await.ok(403);
    bob.patch(&s.at(&light), json!({ "follows_parent": true })).await.ok(403);
    bob.patch(&s.at(&open), json!({ "name": "z" })).await.ok(403);

    // Someone who runs the outer group makes groups there and nowhere else.
    s.ann.put(&format!("{}/{person}", s.at(&open)), run).await.ok(204);
    let made = bob.post(&groups, json!({ "name": "z", "parent_id": open })).await.ok(201);
    assert_eq!(made["position"], 2);
    bob.post(&groups, json!({ "name": "z" })).await.ok(403);
    assert_eq!(s.tree(&bob).await, "open (light) (z)");
    assert!(s.sees(&bob, &y).await);
}

#[sqlx::test]
async fn following_lifts_nobody_above_their_own_power(db: PgPool) {
    let s = Scene::start(db).await;
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    let outer = s.group("outer").await;
    let inner = s.inner("inner", &outer).await;
    s.ann.patch(&s.at(&inner), json!({ "follows_parent": false })).await.ok(200);
    let role = s.ann.give_role(&s.id, &s.ann, json!([])).await;
    s.ann.give_role(&s.id, &bob, json!(["manage_roles", "manage_channels"])).await;
    // It would drop a rule about a role above Bob's.
    let rule = format!("{}/overrides/{role}", s.at(&inner));
    s.ann.put(&rule, json!({ "deny": ["send_messages"] })).await.ok(204);
    let follow = json!({ "follows_parent": true });
    let refused = bob.patch(&s.at(&inner), follow.clone()).await.ok(403);
    assert_eq!(refused["error"]["role_id"], role);
    // Nor by way of a channel, when the group it follows gets its rules from the outer one.
    s.ann.put(&rule, json!({})).await.ok(204);
    s.ann
        .put(&format!("{}/overrides/{role}", s.at(&outer)), json!({ "deny": ["speak"] }))
        .await
        .ok(204);
    bob.patch(&s.at(&inner), follow.clone()).await.ok(403);
    s.ann.patch(&s.at(&inner), follow).await.ok(200);
    let channel = s.channel("own", Some(&inner)).await;
    let path = format!("/channels/{channel}");
    s.ann.patch(&path, json!({ "group_id": null })).await.ok(204);
    s.ann.put(&format!("{path}/overrides/{role}"), json!({})).await.ok(204);
    let join = json!({ "group_id": inner, "follows_group": true });
    bob.patch(&path, join).await.ok(403);
}

#[sqlx::test]
async fn the_log_tells_that_a_group_moved(db: PgPool) {
    let s = Scene::start(db).await;
    let (a, b) = (s.group("a").await, s.group("b").await);
    let inner = s.inner("inner", &a).await;
    s.ann.patch(&s.at(&inner), json!({ "parent_id": b })).await.ok(200);
    // The same again changes nothing.
    s.ann.patch(&s.at(&inner), json!({ "parent_id": b })).await.ok(200);
    let log = format!("/servers/{}/log?action=group_updated", s.id);
    let log = s.ann.get(&log).await.ok(200);
    let entries = log["entries"].as_array().unwrap();
    assert_eq!(entries.len(), 1);
    let expected = json!({ "moved": { "from": false, "to": true },
                           "follows_parent": { "from": true, "to": false } });
    assert_eq!(entries[0]["details"], expected);
}
