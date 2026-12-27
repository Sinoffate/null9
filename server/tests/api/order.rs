//! The order of channels and groups, and who may change it.

use crate::common::{Client, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;

pub struct Scene {
    pub server: TestServer,
    pub ann: Client,
    pub id: String,
}

impl Scene {
    /// A server without its first channels.
    pub async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let details = ann.get(&format!("/servers/{id}")).await.ok(200);
        for channel in details["channels"].as_array().unwrap() {
            ann.delete(&format!("/channels/{}", text(&channel["id"]))).await.ok(204);
        }
        Self { server, ann, id }
    }

    pub async fn group(&self, name: &str) -> String {
        let path = format!("/servers/{}/groups", self.id);
        text(&self.ann.post(&path, json!({ "name": name })).await.ok(201)["id"])
    }

    pub async fn channel(&self, name: &str, group: Option<&String>) -> String {
        let path = format!("/servers/{}/channels", self.id);
        let body = json!({ "name": name, "kind": "text", "group_id": group });
        text(&self.ann.post(&path, body).await.ok(201)["id"])
    }

    pub async fn hide(&self, channel: &str) {
        self.close(&format!("/channels/{channel}")).await;
    }

    pub async fn hide_group(&self, group: &str) {
        self.close(&format!("/servers/{}/groups/{group}", self.id)).await;
    }

    async fn close(&self, place: &str) {
        let path = format!("/servers/{}", self.id);
        let roles = self.ann.get(&path).await.ok(200)["roles"].clone();
        let base = roles.as_array().unwrap().iter().find(|r| r["position"] == 0).unwrap().clone();
        let path = format!("{place}/overrides/{}", text(&base["id"]));
        self.ann.put(&path, json!({ "deny": ["view_channel"] })).await.ok(204);
    }

    /// The names that `client` sees, in order. Checks that no number is left out.
    async fn names(&self, client: &Client, list: &str, group: Option<&String>) -> String {
        let details = client.get(&format!("/servers/{}", self.id)).await.ok(200);
        let list = details[list].as_array().unwrap();
        for (place, item) in list.iter().enumerate() {
            assert_eq!(item["position"], place);
        }
        let of = |item: &&Value| item.get("group_id").is_none_or(|id| *id == json!(group));
        let names: Vec<_> = list.iter().filter(of).map(|item| text(&item["name"])).collect();
        names.join(" ")
    }
}

#[sqlx::test]
async fn channels_go_where_they_are_put(db: PgPool) {
    let s = Scene::start(db).await;
    let staff = s.group("Staff").await;
    let a = s.channel("a", None).await;
    let b = s.channel("b", None).await;
    let c = s.channel("c", None).await;
    let x = s.channel("x", Some(&staff)).await;
    let y = s.channel("y", Some(&staff)).await;
    let path = |id: &str| format!("/channels/{id}");
    assert_eq!(s.names(&s.ann, "channels", None).await, "a b c");

    s.ann.patch(&path(&c), json!({ "after": null })).await.ok(204);
    assert_eq!(s.names(&s.ann, "channels", None).await, "c a b");
    s.ann.patch(&path(&c), json!({ "after": a })).await.ok(204);
    assert_eq!(s.names(&s.ann, "channels", None).await, "a c b");

    // Into a group: to a place there, or last.
    s.ann.patch(&path(&b), json!({ "group_id": staff, "after": x })).await.ok(204);
    s.ann.patch(&path(&a), json!({ "group_id": staff })).await.ok(204);
    assert_eq!(s.names(&s.ann, "channels", Some(&staff)).await, "x b y a");

    // Not after itself, one elsewhere, or one that is gone. Then nothing else changes either.
    for after in [&y, &c, &staff] {
        s.ann.patch(&path(&y), json!({ "after": after, "name": "z" })).await.ok(400);
    }
    // Trying a move out does not save it.
    let trial = format!("{}?dry_run=true", path(&y));
    s.ann.patch(&trial, json!({ "after": null })).await.ok(200);
    assert_eq!(s.names(&s.ann, "channels", Some(&staff)).await, "x b y a");

    // A deleted group's channels stay together.
    s.ann.delete(&format!("/servers/{}/groups/{staff}", s.id)).await.ok(204);
    assert_eq!(s.names(&s.ann, "channels", None).await, "c x b y a");
}

#[sqlx::test]
async fn groups_go_where_they_are_put(db: PgPool) {
    let s = Scene::start(db).await;
    let (a, b, c) = (s.group("a").await, s.group("b").await, s.group("c").await);
    let path = |id: &str| format!("/servers/{}/groups/{id}", s.id);
    let moved = s.ann.patch(&path(&c), json!({ "after": a })).await.ok(200);
    assert_eq!((&moved["position"], &moved["name"]), (&json!(1), &json!("c")));
    assert_eq!(s.names(&s.ann, "groups", None).await, "a c b");
    s.ann.patch(&path(&b), json!({ "after": null, "name": "B" })).await.ok(200);
    assert_eq!(s.names(&s.ann, "groups", None).await, "B a c");
    s.ann.patch(&path(&b), json!({ "after": b })).await.ok(400);
}

#[sqlx::test]
async fn two_people_can_arrange_channels_at_once(db: PgPool) {
    let s = Scene::start(db).await;
    let mut ids = Vec::new();
    for name in ["a", "b", "c", "d", "e", "f"] {
        ids.push(s.channel(name, None).await);
    }
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    s.ann.give_role(&s.id, &bob, json!(["manage_channels"])).await;
    let (a, f) = (format!("/channels/{}", ids[0]), format!("/channels/{}", ids[5]));
    let (one, two) = tokio::join!(
        s.ann.patch(&a, json!({ "after": ids[2] })),
        bob.patch(&f, json!({ "after": ids[3] })),
    );
    one.ok(204);
    two.ok(204);
    assert_eq!(s.names(&bob, "channels", None).await, "b c a d f e");
}

#[sqlx::test]
async fn the_order_gives_no_hidden_channel_away(db: PgPool) {
    let s = Scene::start(db).await;
    let (secret, open) = (s.group("secret").await, s.group("open").await);
    let a = s.channel("a", Some(&open)).await;
    let hidden = s.channel("hidden", Some(&open)).await;
    let b = s.channel("b", Some(&open)).await;
    s.hide(&hidden).await;
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    assert_eq!(s.names(&bob, "channels", Some(&open)).await, "a b");
    assert_eq!(s.names(&bob, "groups", None).await, "open");

    let path = |id: &str| format!("/channels/{id}");
    bob.patch(&path(&a), json!({ "after": b })).await.ok(403);

    // Someone who runs the open group, but sees neither the hidden channel nor the other group.
    let rules = format!("/servers/{}/groups/{open}/overrides/members/{}", s.id, bob.id);
    s.ann.put(&rules, json!({ "allow": ["manage_channels"] })).await.ok(204);
    let gone = "00000000-0000-7000-8000-000000000000";
    let one = bob.patch(&path(&a), json!({ "after": hidden })).await.ok(400);
    assert_eq!(one, bob.patch(&path(&a), json!({ "after": gone })).await.ok(400));
    let group = format!("/servers/{}/groups/{open}", s.id);
    let one = bob.patch(&group, json!({ "after": secret })).await.ok(400);
    assert_eq!(one, bob.patch(&group, json!({ "after": gone })).await.ok(400));

    // What they get back after a change counts only what they see.
    assert_eq!(bob.patch(&group, json!({ "name": "Open" })).await.ok(200)["position"], 0);
    let new = json!({ "name": "c", "kind": "text", "group_id": open });
    let new = bob.post(&format!("/servers/{}/channels", s.id), new).await.ok(201);
    assert_eq!(new["position"], 2);
    bob.patch(&path(&b), json!({ "after": null })).await.ok(204);
    assert_eq!(s.names(&bob, "channels", Some(&open)).await, "b a c");
    assert_eq!(s.names(&s.ann, "channels", Some(&open)).await, "b a hidden c");
}
