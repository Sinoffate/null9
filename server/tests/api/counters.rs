//! Numbers that people in a channel count together.

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::common::{Client, Reply, TestServer, text};

struct Scene {
    server: TestServer,
    id: String,
    channel: String,
    ann: Client,
    bob: Client,
}

impl Scene {
    async fn new(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let bob = server.join(&ann, &id, "bob").await;
        Self { server, id, channel, ann, bob }
    }

    /// Adds one, and returns its id.
    async fn add(&self, who: &Client, name: &str) -> String {
        text(&add(who, &self.channel, json!({ "name": name })).await.ok(201)["id"])
    }

    async fn deny(&self, permissions: Value) {
        let path = format!("/channels/{}/overrides/members/{}", self.channel, self.bob.id);
        let body = json!({ "deny": permissions, "knows_parts": true });
        self.ann.put(&path, body).await.ok(204);
    }

    async fn list(&self, who: &Client) -> Vec<Value> {
        list(who, &self.channel).await
    }
}

async fn add(who: &Client, channel: &str, body: Value) -> Reply {
    who.post(&format!("/channels/{channel}/counters"), body).await
}

async fn list(who: &Client, channel: &str) -> Vec<Value> {
    let all = who.get(&format!("/channels/{channel}/counters")).await.ok(200);
    all["counters"].as_array().unwrap().clone()
}

async fn step(who: &Client, counter: &str, step: &str) -> Reply {
    who.post(&format!("/counters/{counter}/count"), json!({ "step": step })).await
}

async fn change(who: &Client, counter: &str, body: Value) -> Reply {
    who.patch(&format!("/counters/{counter}"), body).await
}

/// Lets someone press as often as the test needs.
async fn rest() {
    tokio::time::sleep(std::time::Duration::from_secs(3)).await;
}

#[sqlx::test]
async fn people_who_press_at_once_all_count(db: PgPool) {
    let s = Scene::new(db).await;
    let deaths = s.add(&s.ann, " Deaths ").await;
    let presses = (0..16).map(|i| {
        let who = if i % 2 == 0 { &s.ann } else { &s.bob };
        step(who, &deaths, "more")
    });
    for reply in futures_util::future::join_all(presses).await {
        reply.ok(200);
    }
    let counter = step(&s.bob, &deaths, "less").await.ok(200);
    assert_eq!(
        counter,
        json!({ "id": deaths, "name": "Deaths", "number": 15, "changed_by": s.bob.id,
                "changed_by_name": "bob", "can_undo": true })
    );
    assert_eq!(s.list(&s.ann).await, [counter]);
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_counters"], true);
}

#[sqlx::test]
async fn only_the_last_change_can_be_taken_back_and_only_by_who_made_it(db: PgPool) {
    let s = Scene::new(db).await;
    let deaths = s.add(&s.ann, "Deaths").await;
    step(&s.ann, &deaths, "more").await.ok(200);
    step(&s.bob, &deaths, "more").await.ok(200);
    step(&s.ann, &deaths, "undo").await.ok(409);

    // Ann's own change before stays.
    let counter = step(&s.bob, &deaths, "undo").await.ok(200);
    assert_eq!((&counter["number"], &counter["can_undo"]), (&json!(1), &json!(false)));
    assert_eq!(counter["changed_by"], json!(s.ann.id));
    step(&s.bob, &deaths, "undo").await.ok(409);
    step(&s.ann, &deaths, "undo").await.ok(409);

    // Also a name and a number that were typed in.
    let new = json!({ "name": "Falls", "number": 500 });
    let counter = change(&s.ann, &deaths, new).await.ok(200);
    assert_eq!((&counter["name"], &counter["number"]), (&json!("Falls"), &json!(500)));
    let counter = step(&s.ann, &deaths, "undo").await.ok(200);
    assert_eq!((&counter["name"], &counter["number"]), (&json!("Deaths"), &json!(1)));

    // Right after adding one, it goes.
    let wins = s.add(&s.bob, "Wins").await;
    assert_eq!(step(&s.bob, &wins, "undo").await.ok(200), Value::Null);
    step(&s.bob, &wins, "more").await.ok(404);
    assert_eq!(s.list(&s.ann).await.len(), 1);
}

#[sqlx::test]
async fn a_restart_forgets_what_could_be_taken_back(db: PgPool) {
    let mut s = Scene::new(db.clone()).await;
    let deaths = s.add(&s.bob, "Deaths").await;
    step(&s.bob, &deaths, "more").await.ok(200);
    s.server.stop().await;
    let server = TestServer::start(db).await;
    let bob = s.bob.on(&server);
    let all = list(&bob, &s.channel).await;
    assert_eq!((&all[0]["number"], &all[0]["can_undo"]), (&json!(1), &json!(false)));
    step(&bob, &deaths, "undo").await.ok(409);
}

#[sqlx::test]
async fn names_numbers_and_how_many_there_are_have_limits(db: PgPool) {
    let s = Scene::new(db).await;
    for bad in ["", "  ", "two\nlines", "a\u{202E}b", &"é".repeat(41)] {
        add(&s.ann, &s.channel, json!({ "name": bad })).await.ok(400);
    }
    for bad in [-1, 1_000_000] {
        add(&s.ann, &s.channel, json!({ "name": "x", "number": bad })).await.ok(400);
    }
    let full = json!({ "name": "é".repeat(40), "number": 999_999 });
    let full = text(&add(&s.bob, &s.channel, full).await.ok(201)["id"]);
    step(&s.bob, &full, "more").await.ok(409);
    let empty = s.add(&s.bob, "Eggs").await;
    step(&s.bob, &empty, "less").await.ok(409);
    step(&s.bob, &empty, "two").await.ok(400);
    // A refused press leaves the last change as it was.
    step(&s.bob, &empty, "undo").await.ok(200);
    change(&s.ann, &full, json!({ "number": -1 })).await.ok(400);
    change(&s.ann, &full, json!({ "name": "" })).await.ok(400);

    rest().await;
    for i in 1..20 {
        let who = if i % 2 == 0 { &s.ann } else { &s.bob };
        s.add(who, &format!("Number {i}")).await;
    }
    add(&s.bob, &s.channel, json!({ "name": "One more" })).await.ok(409);
    let names: Vec<_> = s.list(&s.bob).await.iter().map(|c| text(&c["name"])).collect();
    assert_eq!(names.len(), 20);
    assert_eq!(names[1..3], ["Number 1", "Number 2"]);
    // Another channel has its own.
    let lounge = s.ann.voice_channel(&s.id).await;
    add(&s.ann, &lounge, json!({ "name": "One more" })).await.ok(201);
}

#[sqlx::test]
async fn someone_can_only_press_so_fast(db: PgPool) {
    let s = Scene::new(db).await;
    let deaths = s.add(&s.bob, "Deaths").await;
    let presses = (0..40).map(|_| step(&s.bob, &deaths, "more"));
    let replies = futures_util::future::join_all(presses).await;
    let refused = replies.iter().filter(|r| r.status == 429).count();
    assert!(refused > 0 && refused < 40, "{refused}");
    step(&s.ann, &deaths, "more").await.ok(200);
}

#[sqlx::test]
async fn permissions_decide_who_sees_counts_and_changes(db: PgPool) {
    let s = Scene::new(db.clone()).await;
    let deaths = s.add(&s.ann, "Deaths").await;
    let path = format!("/counters/{deaths}");
    // Not without `manage_messages`, not even one's own.
    change(&s.bob, &deaths, json!({ "number": 3 })).await.ok(403);
    s.bob.delete(&path).await.ok(403);
    let own = s.add(&s.bob, "Wins").await;
    s.bob.delete(&format!("/counters/{own}")).await.ok(403);

    // Whoever may not write can look.
    let may_only_look = async || {
        assert_eq!(s.list(&s.bob).await.len(), 2);
        add(&s.bob, &s.channel, json!({ "name": "x" })).await.ok(403);
        for press in ["more", "less", "undo"] {
            step(&s.bob, &own, press).await.ok(403);
        }
    };
    s.deny(json!(["send_messages"])).await;
    may_only_look().await;
    s.deny(json!([])).await;
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    may_only_look().await;
    s.ann.delete(&timeout).await.ok(204);

    // For whoever can't see the channel, and for strangers, there is nothing.
    s.deny(json!(["view_channel"])).await;
    rest().await;
    let other = s.server.admin("zoe").await;
    for who in [&s.bob, &other] {
        who.get(&format!("/channels/{}/counters", s.channel)).await.ok(404);
        add(who, &s.channel, json!({ "name": "x" })).await.ok(404);
        step(who, &deaths, "more").await.ok(404);
        change(who, &deaths, json!({ "number": 3 })).await.ok(404);
        who.delete(&path).await.ok(404);
    }
    s.server.anyone().get(&format!("/channels/{}/counters", s.channel)).await.ok(401);

    change(&s.ann, &deaths, json!({ "number": 3 })).await.ok(200);
    // This changes nothing, so it is not in the log.
    change(&s.ann, &deaths, json!({ "name": "Deaths" })).await.ok(200);
    s.ann.delete(&path).await.ok(204);
    s.ann.delete(&path).await.ok(404);
    let log = s.ann.get(&format!("/servers/{}/log", s.id)).await.ok(200);
    let ours: Vec<&Value> = log["entries"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|e| text(&e["action"]).starts_with("counter"))
        .collect();
    let actions: Vec<_> = ours.iter().map(|e| text(&e["action"])).collect();
    assert_eq!(actions, ["counter_removed", "counter_changed"]);
    for entry in ours {
        assert_eq!((&entry["channel_id"], &entry["details"]), (&json!(s.channel), &json!({})));
    }
}

#[sqlx::test]
async fn whoever_sees_the_channel_hears_of_it_at_once(db: PgPool) {
    let s = Scene::new(db.clone()).await;
    let eve = s.server.join(&s.ann, &s.id, "eve").await;
    let mut bobs = s.bob.live(json!({})).await;
    let mut eves = eve.live(json!({})).await;
    bobs.next_of("ready").await;
    eves.next_of("ready").await;

    let deaths = s.add(&s.ann, "Deaths").await;
    let news = bobs.next_of("counters").await;
    assert_eq!(news["server_id"], json!(s.id));
    assert_eq!(news["channel_id"], json!(s.channel));
    assert_eq!(news["counters"], json!(s.list(&s.bob).await));
    eves.next_of("counters").await;

    // Many at once: the newest number comes last.
    let presses = (0..10).map(|_| step(&s.ann, &deaths, "more"));
    futures_util::future::join_all(presses).await;
    let mut last = Value::Null;
    for _ in 0..10 {
        last = bobs.next_of("counters").await["counters"][0]["number"].clone();
        eves.next_of("counters").await;
    }
    assert_eq!(last, 10);
    // Nothing about it is stored.
    let kinds: Vec<String> =
        sqlx::query_scalar("SELECT kind FROM events").fetch_all(&db).await.unwrap();
    assert!(!kinds.iter().any(|kind| kind.contains("counter")), "{kinds:?}");

    s.deny(json!(["view_channel"])).await;
    bobs.next_of("access_changed").await;
    eves.next_of("access_changed").await;
    step(&s.ann, &deaths, "more").await.ok(200);
    eves.next_of("counters").await;
    let lounge = s.ann.voice_channel(&s.id).await;
    add(&s.ann, &lounge, json!({ "name": "Wins" })).await.ok(201);
    // Bob hears of the second channel, and never heard of the press in the first.
    assert_eq!(bobs.next_of("counters").await["channel_id"], json!(lounge));
    eves.next_of("counters").await;

    s.ann.delete(&format!("/counters/{deaths}")).await.ok(204);
    assert_eq!(eves.next_of("counters").await["counters"], json!([]));
}

#[sqlx::test]
async fn deleting_an_account_clears_the_name_at_once(db: PgPool) {
    let s = Scene::new(db).await;
    let mut live = s.ann.live(json!({})).await;
    live.next_of("ready").await;
    let deaths = s.add(&s.ann, "Deaths").await;
    step(&s.bob, &deaths, "more").await.ok(200);
    step(&s.ann, &deaths, "more").await.ok(200);
    let wins = s.add(&s.bob, "Wins").await;
    // Each change is told once. The next news after these can only be about the account.
    for _ in 0..4 {
        live.next_of("counters").await;
    }
    let password = json!({ "password": crate::common::PASSWORD });
    s.bob.post("/me/delete", password).await.ok(204);
    let mut news = live.next().await;
    while news["type"] != "counters" {
        news = live.next().await;
    }
    assert_eq!(news["counters"][1]["id"], json!(wins));
    assert_eq!(news["counters"][1]["changed_by"], Value::Null);
    assert_eq!(news["counters"][1]["changed_by_name"], Value::Null);
    // Taking back a change does not bring back the name from before it.
    let counter = step(&s.ann, &deaths, "undo").await.ok(200);
    assert_eq!((&counter["number"], &counter["changed_by"]), (&json!(1), &Value::Null));
}

async fn show(who: &Client, stream: &str, counter: &str, corner: &str) -> Reply {
    let body = json!({ "counter_id": counter, "corner": corner });
    who.put(&format!("/streams/{stream}/counter"), body).await
}

#[sqlx::test]
async fn a_stream_shows_one_counter_of_its_own_channel(db: PgPool) {
    let s = Scene::new(db).await;
    let lounge = s.ann.voice_channel(&s.id).await;
    let mut ids = vec![];
    for name in ["Deaths", "Wins"] {
        ids.push(text(&add(&s.ann, &lounge, json!({ "name": name })).await.ok(201)["id"]));
    }
    let elsewhere = s.add(&s.ann, "Elsewhere").await;
    let start = async || {
        let body = json!({ "title": "Raid", "nonce": Uuid::new_v4() });
        s.bob.post(&format!("/channels/{lounge}/streams"), body).await.ok(201)
    };
    let made = start().await;
    assert!(made.get("stream_counter").is_none());
    let stream = text(&made["id"]);
    let mut live = s.ann.live(json!({})).await;
    live.next_of("ready").await;

    let shown = json!({ "counter_id": ids[0], "corner": "top_right" });
    let message = show(&s.bob, &stream, &ids[0], "top_right").await.ok(200);
    assert_eq!(message["stream_counter"], shown);
    assert_eq!(live.next_of("message_updated").await["message"]["stream_counter"], shown);
    // Another one takes its place.
    show(&s.bob, &stream, &ids[1], "bottom_left").await.ok(200);
    let heard = live.next_of("message_updated").await;
    assert_eq!(heard["message"]["stream_counter"]["counter_id"], json!(ids[1]));

    show(&s.bob, &stream, &elsewhere, "top_left").await.ok(400);
    show(&s.bob, &stream, &Uuid::new_v4().to_string(), "top_left").await.ok(400);
    show(&s.bob, &stream, &ids[0], "middle").await.ok(400);
    show(&s.ann, &stream, &ids[0], "top_left").await.ok(403);
    s.ann.delete(&format!("/streams/{stream}/counter")).await.ok(403);
    let said = text(&s.ann.say(&s.channel, "hello").await["id"]);
    live.next_of("message_created").await;
    show(&s.ann, &said, &elsewhere, "top_left").await.ok(404);

    let message = s.bob.delete(&format!("/streams/{stream}/counter")).await.ok(200);
    assert!(message.get("stream_counter").is_none());
    live.next_of("message_updated").await;
    // It goes with the counter, and with the stream.
    show(&s.bob, &stream, &ids[1], "top_left").await.ok(200);
    s.ann.delete(&format!("/counters/{}", ids[1])).await.ok(204);
    let message = s.ann.get(&format!("/messages/{stream}")).await.ok(200);
    assert!(message.get("stream_counter").is_none());
    show(&s.bob, &stream, &ids[0], "top_left").await.ok(200);
    s.bob.post(&format!("/streams/{stream}/end"), Value::Null).await.ok(204);
    let message = s.ann.get(&format!("/messages/{stream}")).await.ok(200);
    assert!(message.get("stream_counter").is_none());
    show(&s.bob, &stream, &ids[0], "top_left").await.ok(409);
    assert!(start().await.get("stream_counter").is_none());
}
