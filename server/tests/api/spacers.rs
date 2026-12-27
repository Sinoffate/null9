//! Rows between the channels, and how a channel looks in the list.

use crate::common::{Client, text};
use crate::order::Scene;
use serde_json::{Value, json};
use sqlx::PgPool;

impl Scene {
    fn spacers(&self) -> String {
        format!("/servers/{}/spacers", self.id)
    }

    async fn heading(&self, says: &str, group: Option<&String>, after: Value) -> String {
        let mut body = json!({ "style": "heading", "kind": "text", "text": says });
        body["group_id"] = json!(group);
        if !after.is_null() {
            body["after"] = after;
        }
        text(&self.ann.post(&self.spacers(), body).await.ok(201)["id"])
    }

    /// What `client` sees in one place, channels and spacers together. Checks that no number
    /// is left out in the whole list.
    async fn rows(&self, client: &Client, group: Option<&String>) -> String {
        let details = client.get(&format!("/servers/{}", self.id)).await.ok(200);
        let mut rows: Vec<Value> = details["channels"].as_array().unwrap().clone();
        rows.extend(details["spacers"].as_array().unwrap().clone());
        rows.sort_by_key(|row| row["position"].as_i64());
        for (place, row) in rows.iter().enumerate() {
            assert_eq!(row["position"], place);
        }
        let rows = rows.iter().filter(|row| row["group_id"] == json!(group));
        let says = |row: &Value| match row.get("style") {
            None => text(&row["name"]),
            Some(style) if style == "heading" => format!("[{}]", text(&row["text"])),
            Some(style) => format!("<{}>", text(style)),
        };
        rows.map(says).collect::<Vec<_>>().join(" ")
    }

    /// Lets someone do more or less in a group.
    async fn rule(&self, group: &str, person: &Client, rule: Value) {
        let path = format!("/servers/{}/groups/{group}/overrides/members/{}", self.id, person.id);
        self.ann.put(&path, rule).await.ok(204);
    }
}

#[sqlx::test]
async fn spacers_share_one_order_with_channels(db: PgPool) {
    let s = Scene::start(db).await;
    let a = s.channel("a", None).await;
    let b = s.channel("b", None).await;
    let games = s.heading("Games", None, json!(a)).await;
    let line = json!({ "style": "line", "kind": "voice", "text": "left out", "align": "center" });
    let line = s.ann.post(&s.spacers(), line).await.ok(201);
    assert_eq!((&line["text"], &line["position"]), (&json!(""), &json!(3)));
    s.channel("c", None).await;
    assert_eq!(s.rows(&s.ann, None).await, "a [Games] b <line> c");

    // A channel after a spacer, and a spacer first.
    s.ann.patch(&format!("/channels/{a}"), json!({ "after": games })).await.ok(204);
    let path = format!("{}/{}", s.spacers(), text(&line["id"]));
    let moved = s.ann.patch(&path, json!({ "after": null, "style": "gap" })).await.ok(200);
    assert_eq!(moved["position"], 0);
    assert_eq!(s.rows(&s.ann, None).await, "<gap> [Games] a b c");
    s.ann.patch(&path, json!({ "after": line["id"] })).await.ok(400);

    // Into a group, and gone with it.
    let staff = s.group("Staff").await;
    s.channel("x", Some(&staff)).await;
    s.ann.patch(&path, json!({ "group_id": staff, "after": b })).await.ok(400);
    s.ann.patch(&path, json!({ "group_id": staff })).await.ok(200);
    assert_eq!(s.rows(&s.ann, Some(&staff)).await, "x <gap>");
    s.ann.delete(&format!("/servers/{}/groups/{staff}", s.id)).await.ok(204);
    assert_eq!(s.rows(&s.ann, None).await, "[Games] a b c x");

    s.ann.delete(&format!("{}/{games}", s.spacers())).await.ok(204);
    s.ann.delete(&format!("{}/{games}", s.spacers())).await.ok(404);
    assert_eq!(s.rows(&s.ann, None).await, "a b c x");
}

#[sqlx::test]
async fn a_heading_is_one_short_line(db: PgPool) {
    let s = Scene::start(db).await;
    let new = |says: &str| json!({ "style": "heading", "kind": "text", "text": says });
    // Forty characters, however many bytes each takes.
    s.ann.post(&s.spacers(), new(&"é".repeat(40))).await.ok(201);
    let accents = "e\u{301}".repeat(21);
    for bad in ["", "  ", "a\nb", "a\0b", "a\u{202E}b", "\u{3164}", &"é".repeat(41), &accents] {
        s.ann.post(&s.spacers(), new(bad)).await.ok(400);
    }
    let gap = s.ann.post(&s.spacers(), json!({ "style": "gap", "kind": "text" })).await.ok(201);
    let path = format!("{}/{}", s.spacers(), text(&gap["id"]));
    s.ann.patch(&path, json!({ "style": "heading" })).await.ok(400);
    let body = json!({ "style": "heading", "text": " News ", "align": "right" });
    let heading = s.ann.patch(&path, body).await.ok(200);
    assert_eq!((&heading["text"], &heading["align"]), (&json!("News"), &json!("right")));
}

#[sqlx::test]
async fn spacers_in_a_group_are_for_those_who_see_the_group(db: PgPool) {
    let s = Scene::start(db).await;
    let (staff, plans) = (s.group("staff").await, s.group("plans").await);
    s.hide_group(&staff).await;
    let desk = s.channel("desk", Some(&staff)).await;
    s.heading("Layoffs", Some(&staff), json!(null)).await;
    s.channel("rest", Some(&staff)).await;
    // Everyone may see this group, but nothing in it can be opened by them.
    let secret = s.channel("secret", Some(&plans)).await;
    let merger = s.heading("Merger", Some(&plans), json!(null)).await;
    s.hide(&secret).await;
    s.channel("open", None).await;
    s.heading("Hello", None, json!(null)).await;

    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    let one = format!("/channels/{desk}/overrides/members/{}", bob.id);
    s.ann.put(&one, json!({ "allow": ["view_channel"] })).await.ok(204);
    // He sees one channel in the group, but not the group.
    assert_eq!(s.rows(&bob, Some(&staff)).await, "desk");
    assert_eq!(s.rows(&bob, Some(&plans)).await, "");
    assert_eq!(s.rows(&bob, None).await, "open [Hello]");
    assert_eq!(s.rows(&s.ann, Some(&staff)).await, "desk [Layoffs] rest");

    s.rule(&staff, &bob, json!({ "allow": ["view_channel"] })).await;
    assert_eq!(s.rows(&bob, Some(&staff)).await, "desk [Layoffs] rest");
    // Whoever manages a group always has it in the list, with its spacers.
    s.rule(&plans, &bob, json!({ "allow": ["manage_channels"] })).await;
    assert_eq!(s.rows(&bob, Some(&plans)).await, "[Merger]");
    s.rule(&plans, &bob, json!({ "deny": ["view_channel"] })).await;
    let path = format!("{}/{merger}", s.spacers());
    bob.patch(&path, json!({ "text": "x" })).await.ok(404);
    bob.delete(&path).await.ok(404);
}

#[sqlx::test]
async fn only_those_who_manage_channels_there_change_spacers(db: PgPool) {
    let s = Scene::start(db).await;
    let (open, hidden) = (s.group("open").await, s.group("hidden").await);
    s.hide_group(&hidden).await;
    let a = s.channel("a", Some(&open)).await;
    let outside = s.heading("Outside", None, json!(null)).await;
    let inside = s.heading("Inside", Some(&open), json!(null)).await;
    let secret = s.heading("Secret", Some(&hidden), json!(null)).await;
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    let path = |id: &str| format!("{}/{id}", s.spacers());
    let new = |group: Value| json!({ "style": "gap", "kind": "text", "group_id": group });

    bob.post(&s.spacers(), new(json!(open))).await.ok(403);
    bob.patch(&path(&inside), json!({ "text": "x" })).await.ok(403);
    bob.delete(&path(&inside)).await.ok(403);

    // Someone who runs one group.
    s.rule(&open, &bob, json!({ "allow": ["manage_channels"] })).await;
    bob.post(&s.spacers(), new(json!(open))).await.ok(201);
    bob.post(&s.spacers(), new(json!(null))).await.ok(403);
    bob.patch(&path(&inside), json!({ "text": "In", "after": null })).await.ok(200);
    bob.patch(&path(&inside), json!({ "group_id": null })).await.ok(403);
    bob.patch(&path(&outside), json!({ "group_id": open })).await.ok(403);
    assert_eq!(s.rows(&bob, Some(&open)).await, "[In] a <gap>");

    // What is hidden answers like what does not exist.
    let gone = "00000000-0000-7000-8000-000000000000";
    let one = bob.post(&s.spacers(), new(json!(hidden))).await.ok(400);
    assert_eq!(one, bob.post(&s.spacers(), new(json!(gone))).await.ok(400));
    let one = bob.patch(&path(&secret), json!({ "text": "x" })).await.ok(404);
    assert_eq!(one, bob.patch(&path(gone), json!({ "text": "x" })).await.ok(404));
    let one = bob.patch(&format!("/channels/{a}"), json!({ "after": secret })).await.ok(400);
    assert_eq!(one, bob.patch(&format!("/channels/{a}"), json!({ "after": gone })).await.ok(400));

    // Another server's administrator gets nowhere either.
    let (other, _) = s.ann.create_server().await;
    let elsewhere = format!("/servers/{other}/spacers/{outside}");
    s.ann.delete(&elsewhere).await.ok(404);
}

#[sqlx::test]
async fn the_log_tells_what_changed_only_to_those_who_see_the_group(db: PgPool) {
    let s = Scene::start(db).await;
    let staff = s.group("staff").await;
    s.hide_group(&staff).await;
    let id = s.heading("Layoffs", Some(&staff), json!(null)).await;
    let path = format!("{}/{id}", s.spacers());
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    s.ann.give_role(&s.id, &bob, json!(["view_log"])).await;
    let log = async |who: &Client| {
        let page = who.get(&format!("/servers/{}/log", s.id)).await.ok(200);
        let ours = |e: &&Value| text(&e["action"]).starts_with("spacer");
        page["entries"].as_array().unwrap().iter().filter(ours).cloned().collect::<Vec<_>>()
    };
    s.ann.patch(&path, json!({ "text": "Cuts" })).await.ok(200);
    s.ann.patch(&path, json!({ "text": "Cuts" })).await.ok(200);
    assert_eq!(log(&s.ann).await.len(), 2);
    assert!(log(&bob).await.is_empty());

    // Out of the group, with other words. Everyone sees it from now on, but not what it said.
    s.ann.patch(&path, json!({ "group_id": null, "text": "News" })).await.ok(200);
    let seen = log(&bob).await;
    assert_eq!(seen.len(), 1);
    let moved = json!({ "from": false, "to": true });
    assert_eq!(seen[0]["details"], json!({ "style": "heading", "text": "News", "moved": moved }));
    s.ann.delete(&path).await.ok(204);
    assert_eq!(log(&bob).await[0]["action"], "spacer_deleted");
}

#[sqlx::test]
async fn a_channel_can_have_an_emoji_and_a_color(db: PgPool) {
    let s = Scene::start(db).await;
    let path = format!("/channels/{}", s.channel("a", None).await);
    let look = async || {
        let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
        (details["channels"][0]["emoji"].clone(), details["channels"][0]["color"].clone())
    };
    assert_eq!(look().await, (json!(null), json!(null)));
    s.ann.patch(&path, json!({ "emoji": "🎮", "color": "#5AA9E6" })).await.ok(204);
    assert_eq!(look().await, (json!("🎮"), json!("#5aa9e6")));
    // Other changes leave it alone.
    s.ann.patch(&path, json!({ "name": "games" })).await.ok(204);
    s.ann.patch(&path, json!({ "color": null })).await.ok(204);
    assert_eq!(look().await, (json!("🎮"), json!(null)));
    for bad in [
        json!({ "emoji": "" }),
        json!({ "emoji": "ab" }),
        json!({ "emoji": "🎮🎮" }),
        json!({ "color": "red" }),
    ] {
        s.ann.patch(&path, bad).await.ok(400);
    }
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    bob.patch(&path, json!({ "emoji": null })).await.ok(403);

    let log = s.ann.get(&format!("/servers/{}/log?action=channel_updated", s.id)).await.ok(200);
    let details = &log["entries"][2]["details"];
    assert_eq!(details["emoji"], json!({ "from": null, "to": "🎮" }));
    assert_eq!(details["color"], json!({ "from": null, "to": "#5aa9e6" }));
}
