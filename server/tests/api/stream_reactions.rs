use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, Live, TestServer, text},
    emoji,
    watch::End,
};

/// Bob streams to Ann. Cy can see that, and doesn't watch.
struct Scene {
    server: TestServer,
    id: String,
    lounge: String,
    ann: Client,
    stream: String,
    sharer: End,
    viewer: End,
    other: Live,
}

impl Scene {
    async fn new(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let lounge = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let cy = server.join(&ann, &id, "cy").await;
        let body = json!({ "title": "Late raid", "nonce": Uuid::new_v4() });
        let made = bob.post(&format!("/channels/{lounge}/streams"), body).await.ok(201);
        let stream = text(&made["id"]);
        let mut sharer = End::new(&bob, bob.live(json!({})).await).await;
        sharer.start_with(&lounge, json!({ "stream_id": stream, "outside": true })).await;
        sharer.hear_of("watch_started").await;
        let mut viewer = End::new(&ann, ann.live(json!({})).await).await;
        viewer.ask(&sharer.group).await;
        sharer.let_in().await;
        sharer.commit(false).await;
        viewer.welcome(&sharer).await;
        let other = cy.live(json!({})).await;
        Self { server, id, lounge, ann, stream, sharer, viewer, other }
    }

    /// Bob watches Ann from now on, because nothing can be taken from an owner. He is still the
    /// `sharer`, and she the `viewer`.
    async fn ann_streams(&mut self) {
        let body = json!({ "title": "", "nonce": Uuid::new_v4() });
        let path = format!("/channels/{}/streams", self.lounge);
        self.stream = text(&self.ann.post(&path, body).await.ok(201)["id"]);
        let about = json!({ "stream_id": self.stream, "outside": true });
        self.viewer.start_with(&self.lounge, about).await;
        self.viewer.hear_of("watch_started").await;
        self.sharer.ask(&self.viewer.group).await;
        self.viewer.let_in().await;
        self.viewer.commit(false).await;
        self.sharer.welcome(&self.viewer).await;
    }

    fn press(&self, emoji: &str) -> Value {
        json!({ "type": "stream_reaction", "stream_id": self.stream, "emoji": emoji })
    }

    fn press_own(&self, id: &str) -> Value {
        json!({ "type": "stream_reaction", "stream_id": self.stream, "custom_id": id })
    }

    fn news(&self, reactions: Value) -> Value {
        json!({ "type": "stream_reactions", "stream_id": self.stream, "reactions": reactions })
    }
}

/// The next reactions that someone hears of, or null if there are none for a while.
pub async fn heard(live: &mut Live) -> Value {
    let wait = async {
        loop {
            let message = live.next().await;
            if message["type"] == "stream_reactions" {
                return message;
            }
        }
    };
    tokio::time::timeout(Duration::from_millis(1200), wait).await.unwrap_or_default()
}

#[sqlx::test]
async fn whoever_watches_and_whoever_streams_see_them_together(db: PgPool) {
    let mut s = Scene::new(db).await;
    let mut fire = s.press("🔥");
    // Nobody is told who it was, whatever an app adds.
    fire["user_id"] = json!(s.ann.id);
    for press in [fire.clone(), s.press("👍"), fire] {
        s.viewer.live.say(press).await;
    }
    let news = s.news(json!([{ "emoji": "🔥", "count": 2 }, { "emoji": "👍", "count": 1 }]));
    assert_eq!(heard(&mut s.sharer.live).await, news);
    assert_eq!(heard(&mut s.viewer.live).await, news);
    assert_eq!(heard(&mut s.other).await, Value::Null);
}

#[sqlx::test]
async fn only_people_who_watch_can_react(db: PgPool) {
    let mut s = Scene::new(db).await;
    let fire = s.press("🔥");
    s.other.say(fire.clone()).await;
    s.sharer.live.say(fire.clone()).await;
    let mut unknown = fire.clone();
    unknown["stream_id"] = json!(Uuid::new_v4());
    s.viewer.live.say(unknown).await;
    for wrong in ["", "fire", ":fire:", "🔥🔥"] {
        s.viewer.live.say(s.press(wrong)).await;
    }
    assert_eq!(heard(&mut s.sharer.live).await, Value::Null);

    s.viewer.live.say(fire.clone()).await;
    assert_eq!(heard(&mut s.sharer.live).await["reactions"][0]["count"], 1);
    s.viewer.say("watch_leave", json!({})).await;
    s.viewer.live.say(fire).await;
    assert_eq!(heard(&mut s.sharer.live).await, Value::Null);
}

#[sqlx::test]
async fn it_takes_the_permission_to_react(db: PgPool) {
    let mut s = Scene::new(db).await;
    s.ann_streams().await;
    s.sharer.live.say(s.press("🔥")).await;
    assert_eq!(heard(&mut s.viewer.live).await["reactions"][0]["count"], 1);
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_stream_reactions"], true);
    let roles = &details["roles"];
    let path = format!("/channels/{}/overrides/{}", s.lounge, text(&roles[0]["id"]));
    s.ann.put(&path, json!({ "allow": [], "deny": ["add_reactions"] })).await.ok(204);
    s.sharer.live.say(s.press("🔥")).await;
    assert_eq!(heard(&mut s.viewer.live).await, Value::Null);
}

#[sqlx::test]
async fn an_emoji_has_to_be_of_that_server(db: PgPool) {
    let mut s = Scene::new(db).await;
    let (elsewhere, _) = s.ann.create_server().await;
    let mut ids = Vec::new();
    for server in [&s.id, &s.id, &elsewhere] {
        ids.push(emoji::add(&s.ann, server, &format!("party_{}", ids.len())).await);
    }
    let path = format!("/servers/{}/emoji/{}", s.id, ids[1]);
    s.ann.delete(&path).await.ok(204);
    for id in &ids {
        s.viewer.live.say(s.press_own(id)).await;
    }
    let party = json!({ "emoji": ":party_0:", "custom_id": ids[0], "count": 1 });
    assert_eq!(heard(&mut s.sharer.live).await, s.news(json!([party])));
    assert_eq!(heard(&mut s.sharer.live).await, Value::Null);
}

#[sqlx::test]
async fn pressing_fast_makes_a_number_and_not_more_messages(db: PgPool) {
    let mut s = Scene::new(db).await;
    for _ in 0..100 {
        s.viewer.live.say(s.press("🔥")).await;
    }
    let (mut messages, mut count) = (0, 0);
    loop {
        let news = heard(&mut s.sharer.live).await;
        if news.is_null() {
            break;
        }
        messages += 1;
        count += news["reactions"][0]["count"].as_u64().unwrap();
    }
    assert!((5..15).contains(&count), "{count}");
    assert!(messages <= 5, "{messages}");
    // The connection is still good for the picture's keys.
    s.viewer.say("watch_leave", json!({})).await;
    s.sharer.hear_of("watch_proposals").await;
    drop(s.server);
}

/// Like reactions to messages. Only words are left to moderators.
#[sqlx::test]
async fn a_lockdown_that_stops_writing_leaves_them(db: PgPool) {
    let mut s = Scene::new(db).await;
    s.ann_streams().await;
    let body = json!({ "minutes": 60, "read_only": true });
    s.ann.post(&format!("/servers/{}/lockdown", s.id), body).await.ok(201);
    s.sharer.live.say(s.press("🔥")).await;
    assert_eq!(heard(&mut s.viewer.live).await["reactions"][0]["count"], 1);
}
