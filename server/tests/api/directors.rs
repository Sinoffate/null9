//! Directing the streams of a voice channel: who may, what the others hear, and when it ends.

use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    call_signs::joined,
    common::{Client, Live, TestServer, text},
    keys::Phone,
    presence::Media,
    streams::{end, outside, start},
    watch::End,
};

/// Bob made the call, and Cat joined it. Ann streams from two devices without being in it, and
/// Dan only looks at the channel.
struct Scene {
    server: TestServer,
    _media: Media,
    ann: Client,
    bob: Client,
    cat: Client,
    dan: Client,
    id: String,
    lounge: String,
    bobs: Phone,
    cats: Phone,
    /// What is shared goes on for as long as these are there.
    sharers: [End; 2],
    first: Value,
    second: Value,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let lounge = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        let dan = server.join(&ann, &id, "dan").await;
        let mut bobs = Phone::new(&bob, &lounge).await;
        bobs.join().await;
        bobs.create_group().await;
        let cats = joined(&mut bobs, &cat, &lounge).await;
        let (first, one) = stream(&ann, &lounge).await;
        let (second, other) = stream(&server.sign_in("ann").await, &lounge).await;
        let sharers = [one, other];
        Self {
            server,
            _media: media,
            ann,
            bob,
            cat,
            dan,
            id,
            lounge,
            bobs,
            cats,
            sharers,
            first,
            second,
        }
    }

    fn path(&self) -> String {
        format!("/channels/{}/call/director", self.lounge)
    }

    async fn direct(&self, who: &Client) -> u16 {
        who.put(&self.path(), Value::Null).await.status
    }

    async fn stop(&self, who: &Client) {
        who.delete(&self.path()).await.ok(204);
    }

    async fn choose(&self, who: &Client, large: &Value, next: &Value) -> u16 {
        let body = json!({ "large": large["id"], "next": next["id"] });
        who.put(&format!("{}/streams", self.path()), body).await.status
    }

    async fn deny(&self, who: &Client, permissions: Value) {
        let path = format!("/channels/{}/overrides/members/{}", self.lounge, who.id);
        let body = json!({ "deny": permissions, "knows_parts": true });
        self.ann.put(&path, body).await.ok(204);
    }

    /// What everyone is told while this goes on.
    fn news(&self, director: Option<&Client>, large: &Value, next: &Value) -> Value {
        let mut shown = json!({});
        if let Some(director) = director {
            shown["director"] = json!(director.id);
        }
        for (name, stream) in [("large", large), ("next", next)] {
            if !stream.is_null() {
                shown[name] = stream["id"].clone();
            }
        }
        json!({ "type": "stream_directors", "server_id": self.id,
            "channels": { (self.lounge.as_str()): shown } })
    }

    fn no_news(&self) -> Value {
        json!({ "type": "stream_directors", "server_id": self.id, "channels": {} })
    }
}

/// Starts one, and shares something in it.
async fn stream(who: &Client, channel: &str) -> (Value, End) {
    let stream = start(who, channel, "").await;
    let mut sharer = End::new(who, who.live(json!({})).await).await;
    sharer.start_with(channel, outside(&stream)).await;
    sharer.hear_of("watch_started").await;
    (stream, sharer)
}

const NONE: Value = Value::Null;

async fn ready(who: &Client) -> Live {
    let mut live = who.live(json!({})).await;
    live.next_of("ready").await;
    live
}

#[sqlx::test]
async fn everyone_who_sees_the_channel_hears_what_is_large(db: PgPool) {
    let s = Scene::start(db).await;
    // This is how an app knows that it can offer it.
    let call = s.bob.post(&format!("/channels/{}/call", s.lounge), NONE).await.ok(200);
    assert_eq!(call["has_directors"], true);

    let mut lives = Vec::new();
    for _ in 0..5 {
        lives.extend([ready(&s.cat).await, ready(&s.dan).await]);
    }
    assert_eq!(s.direct(&s.bob).await, 204);
    for live in &mut lives {
        assert_eq!(live.next_directors().await, s.news(Some(&s.bob), &NONE, &NONE));
    }
    // Saying it again is no news.
    assert_eq!(s.direct(&s.bob).await, 204);
    assert_eq!(s.choose(&s.bob, &NONE, &s.first).await, 204);
    for live in &mut lives {
        assert_eq!(live.next_directors().await, s.news(Some(&s.bob), &NONE, &s.first));
    }

    let wait = Duration::from_secs(1);
    let switched = s.news(Some(&s.bob), &s.first, &s.second);
    let done = tokio::time::timeout(wait, async {
        assert_eq!(s.choose(&s.bob, &s.first, &s.second).await, 204);
        for live in &mut lives {
            assert_eq!(live.next_directors().await, switched);
        }
    });
    done.await.expect("it took longer than a second");

    // Someone who connects meanwhile hears of it too.
    assert_eq!(s.dan.live(json!({})).await.next_directors().await, switched);
    // What is large already can't be next.
    assert_eq!(s.choose(&s.bob, &s.second, &s.second).await, 204);
    assert_eq!(lives[0].next_directors().await, s.news(Some(&s.bob), &s.second, &NONE));
}

#[sqlx::test]
async fn only_someone_in_the_call_who_may_stream_directs(db: PgPool) {
    let s = Scene::start(db).await;
    let stranger = s.server.admin("eve").await;
    assert_eq!(s.direct(&stranger).await, 404);
    assert_eq!(s.choose(&stranger, &s.first, &NONE).await, 404);
    assert_eq!(s.direct(&s.dan).await, 409);
    // It is this device that has to be in the call.
    assert_eq!(s.direct(&s.server.sign_in("bob").await).await, 409);
    s.deny(&s.bob, json!(["start_streams"])).await;
    assert_eq!(s.direct(&s.bob).await, 403);

    // Nobody chooses without directing.
    assert_eq!(s.choose(&s.cat, &s.first, &NONE).await, 409);
    assert_eq!(s.direct(&s.cat).await, 204);
    s.deny(&s.bob, json!([])).await;
    assert_eq!(s.direct(&s.bob).await, 403);
    assert_eq!(s.choose(&s.bob, &s.first, &NONE).await, 409);
    // Stopping ends only one's own.
    s.stop(&s.bob).await;
    assert_eq!(s.choose(&s.cat, &s.first, &NONE).await, 204);
}

#[sqlx::test]
async fn a_moderator_takes_over_and_the_choice_stays(db: PgPool) {
    let s = Scene::start(db).await;
    assert_eq!(s.direct(&s.bob).await, 204);
    assert_eq!(s.choose(&s.bob, &s.first, &s.second).await, 204);
    let mut live = s.dan.live(json!({})).await;
    assert_eq!(live.next_directors().await, s.news(Some(&s.bob), &s.first, &s.second));

    // Also one who may not stream.
    let role = json!({ "name": "Role", "permissions": ["take_out_members"], "knows_parts": true });
    let role = s.ann.post(&format!("/servers/{}/roles", s.id), role).await.ok(201);
    let given = format!("/servers/{}/members/{}/roles/{}", s.id, s.cat.id, text(&role["id"]));
    s.ann.put(&given, NONE).await.ok(204);
    s.deny(&s.cat, json!(["start_streams"])).await;
    assert_eq!(s.direct(&s.cat).await, 204);
    assert_eq!(live.next_directors().await, s.news(Some(&s.cat), &s.first, &s.second));
    assert_eq!(s.choose(&s.bob, &s.second, &NONE).await, 409);
    live.hears_of_no_directors().await;
}

#[sqlx::test]
async fn only_streams_that_run_in_that_channel_can_be_chosen(db: PgPool) {
    let s = Scene::start(db).await;
    let den = json!({ "name": "den", "kind": "voice" });
    let den = s.ann.post(&format!("/servers/{}/channels", s.id), den).await.ok(201);
    let den = text(&den["id"]);
    let (elsewhere, _sharer) = stream(&s.dan, &den).await;
    // It has a title and a chat, but nobody can watch it yet.
    let empty = start(&s.cat, &s.lounge, "").await;
    assert_eq!(s.direct(&s.bob).await, 204);
    let unknown = json!({ "id": Uuid::new_v4() });
    for wrong in [&elsewhere, &empty, &unknown] {
        assert_eq!(s.choose(&s.bob, wrong, &NONE).await, 409, "{wrong}");
        assert_eq!(s.choose(&s.bob, &s.first, wrong).await, 409);
    }

    assert_eq!(s.choose(&s.bob, &s.first, &s.second).await, 204);
    let mut live = s.dan.live(json!({})).await;
    assert_eq!(live.next_directors().await, s.news(Some(&s.bob), &s.first, &s.second));
    assert_eq!(end(&s.ann, &s.first).await, 204);
    assert_eq!(live.next_directors().await, s.news(Some(&s.bob), &NONE, &s.second));
    assert_eq!(s.choose(&s.bob, &s.first, &NONE).await, 409);
}

#[sqlx::test]
async fn the_last_choice_stays_when_the_director_leaves(db: PgPool) {
    let mut s = Scene::start(db).await;
    assert_eq!(s.direct(&s.bob).await, 204);
    assert_eq!(s.choose(&s.bob, &s.first, &s.second).await, 204);
    let mut live = s.dan.live(json!({})).await;
    assert_eq!(live.next_directors().await, s.news(Some(&s.bob), &s.first, &s.second));
    s.bobs.leave().await;
    assert_eq!(live.next_directors().await, s.news(None, &s.first, &NONE));
    s.cats.commit().await;

    // The next one carries on from there, without being a moderator.
    assert_eq!(s.direct(&s.cat).await, 204);
    assert_eq!(live.next_directors().await, s.news(Some(&s.cat), &s.first, &NONE));
    s.stop(&s.cat).await;
    assert_eq!(live.next_directors().await, s.news(None, &s.first, &NONE));
    assert_eq!(end(&s.ann, &s.first).await, 204);
    assert_eq!(live.next_directors().await, s.no_news());
    // Without a choice, nothing is left of someone who stops.
    assert_eq!(s.direct(&s.cat).await, 204);
    assert_eq!(live.next_directors().await, s.news(Some(&s.cat), &NONE, &NONE));
    s.stop(&s.cat).await;
    assert_eq!(live.next_directors().await, s.no_news());
}

#[sqlx::test]
async fn who_may_not_direct_any_more_stops(db: PgPool) {
    let s = Scene::start(db).await;
    assert_eq!(s.direct(&s.bob).await, 204);
    assert_eq!(s.choose(&s.bob, &s.first, &NONE).await, 204);
    let mut live = s.dan.live(json!({})).await;
    assert_eq!(live.next_directors().await, s.news(Some(&s.bob), &s.first, &NONE));
    s.deny(&s.bob, json!(["start_streams"])).await;
    assert_eq!(live.next_directors().await, s.news(None, &s.first, &NONE));
    assert!([403, 409].contains(&s.choose(&s.bob, &s.second, &NONE).await));
    // Getting the permission back does not start it again.
    s.deny(&s.bob, json!([])).await;
    live.hears_of_no_directors().await;
}

#[sqlx::test]
async fn a_hidden_channel_has_no_director(db: PgPool) {
    let s = Scene::start(db).await;
    let mut live = ready(&s.dan).await;
    s.deny(&s.dan, json!(["view_channel"])).await;
    assert_eq!(s.direct(&s.bob).await, 204);
    assert_eq!(s.choose(&s.bob, &s.first, &NONE).await, 204);
    live.hears_of_no_directors().await;
    s.dan.live(json!({})).await.hears_of_no_directors().await;

    let shown = s.news(Some(&s.bob), &s.first, &NONE);
    s.deny(&s.dan, json!([])).await;
    assert_eq!(live.next_directors().await, shown);
    s.deny(&s.dan, json!(["view_channel"])).await;
    assert_eq!(live.next_directors().await, s.no_news());

    // What hid the channel goes with it, and still nobody hears of it.
    s.ann.delete(&format!("/channels/{}", s.lounge)).await.ok(204);
    live.hears_of_no_directors().await;
}

#[sqlx::test]
async fn a_director_lets_nobody_watch_who_may_not(db: PgPool) {
    let mut s = Scene::start(db).await;
    let max = |max: u32| json!({ "max_viewers": max });
    let path = format!("/servers/{}", s.id);
    assert_eq!(s.direct(&s.bob).await, 204);
    assert_eq!(s.choose(&s.bob, &s.first, &NONE).await, 204);
    let mut viewer = End::new(&s.dan, ready(&s.dan).await).await;

    s.deny(&s.dan, json!(["connect"])).await;
    viewer.ask(&s.sharers[0].group).await;
    assert_eq!(viewer.ended().await, "removed");
    s.deny(&s.dan, json!([])).await;
    s.ann.patch(&path, max(0)).await.ok(204);
    viewer.ask(&s.sharers[0].group).await;
    assert_eq!(viewer.ended().await, "full");

    s.ann.patch(&path, max(1)).await.ok(204);
    viewer.ask(&s.sharers[0].group).await;
    s.sharers[0].let_in().await;
    s.sharers[0].commit(false).await;
    viewer.welcome(&s.sharers[0]).await;
}

#[sqlx::test]
async fn nobody_can_change_it_without_end(db: PgPool) {
    let s = Scene::start(db).await;
    let mut last = 204;
    for _ in 0..40 {
        last = s.direct(&s.bob).await;
        if last != 204 {
            break;
        }
    }
    assert_eq!(last, 429);
    // Stopping always works.
    s.stop(&s.bob).await;
    assert_eq!(s.direct(&s.cat).await, 204);
}

#[sqlx::test]
async fn nothing_of_it_is_stored(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let newest = async || -> i64 {
        sqlx::query_scalar("SELECT last_event FROM servers").fetch_one(&db).await.unwrap()
    };
    let before = newest().await;
    assert_eq!(s.direct(&s.bob).await, 204);
    assert_eq!(s.choose(&s.bob, &s.first, &s.second).await, 204);
    s.stop(&s.bob).await;
    assert_eq!(newest().await, before);
    let log = text(&s.ann.get(&format!("/servers/{}/log", s.id)).await.ok(200).to_string().into());
    assert!(!log.contains("direct"), "{log}");
}
