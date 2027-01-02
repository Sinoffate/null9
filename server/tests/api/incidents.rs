//! "Something broke": two channels for sorting it out, with a timeline.

use std::{collections::BTreeSet, time::Duration};

use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;
use time::{OffsetDateTime, format_description::well_known::Rfc3339};
use uuid::Uuid;

use crate::{
    common::{Client, Live, Reply, TestServer, text},
    free_times, planned,
    presence::Media,
};

struct Scene {
    server: TestServer,
    /// Answers for as long as it lives.
    _media: Media,
    /// The owner.
    ann: Client,
    /// Has the role that is told.
    bob: Client,
    /// May open one, and nothing else that members may not.
    cat: Client,
    /// An ordinary member.
    dan: Client,
    id: String,
    /// The channel that a new server starts with.
    general: String,
    ops: String,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, general) = ann.create_server().await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        let dan = server.join(&ann, &id, "dan").await;
        let ops = ann.give_role(&id, &bob, json!([])).await;
        ann.give_role(&id, &cat, json!(["open_incidents"])).await;
        Self { server, _media: media, ann, bob, cat, dan, id, general, ops }
    }

    async fn ask(&self, who: &Client, change: Value) -> Reply {
        let mut body = json!({
            "line": "The game server is down", "role_id": self.ops, "in_charge": who.id,
            "nonce": Uuid::new_v4(),
        });
        for (name, value) in change.as_object().unwrap() {
            body[name] = value.clone();
        }
        who.post(&format!("/servers/{}/incidents", self.id), body).await
    }

    async fn open(&self, who: &Client) -> Thing {
        Thing::new(&self.ask(who, json!({})).await.ok(201))
    }

    async fn channels(&self, who: &Client) -> Vec<Value> {
        let details = who.get(&format!("/servers/{}", self.id)).await.ok(200);
        details["channels"].as_array().unwrap().clone()
    }

    async fn channel(&self, who: &Client, id: &str) -> Option<Value> {
        self.channels(who).await.into_iter().find(|c| c["id"] == json!(id))
    }

    async fn message(&self, who: &Client, id: &str) -> Value {
        who.get(&format!("/messages/{id}")).await.ok(200)
    }

    async fn log(&self, who: &Client, action: &str) -> Vec<Value> {
        let path = format!("/servers/{}/log?action={action}", self.id);
        who.get(&path).await.ok(200)["entries"].as_array().unwrap().clone()
    }

    /// Waits until the server has deleted this channel by itself. It first watches the calls
    /// for 30 seconds.
    async fn wait_until_gone(&self, channel: &str) {
        for _ in 0..450 {
            if self.channel(&self.ann, channel).await.is_none() {
                return;
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        panic!("the channel is still there");
    }

    /// As if everyone who was let into a call had connected long ago.
    async fn nobody_is_joining(&self) {
        sqlx::query("UPDATE incident_calls SET last_joined_at = now() - interval '1 hour'")
            .execute(&self.server.db)
            .await
            .unwrap();
    }
}

struct Thing {
    id: String,
    text: String,
    voice: String,
}

impl Thing {
    fn new(answer: &Value) -> Self {
        Self {
            id: text(&answer["id"]),
            text: text(&answer["channel_id"]),
            voice: text(&answer["voice_channel_id"]),
        }
    }

    async fn show(&self, who: &Client) -> Value {
        who.get(&format!("/incidents/{}", self.id)).await.ok(200)
    }

    async fn kinds(&self, who: &Client) -> Vec<String> {
        let shown = self.show(who).await;
        shown["entries"].as_array().unwrap().iter().map(|e| text(&e["kind"])).collect()
    }

    async fn add(&self, who: &Client, body: Value) -> Reply {
        who.post(&format!("/incidents/{}/entries", self.id), body).await
    }

    async fn remove(&self, who: &Client, entry: &Value) -> Reply {
        who.delete(&format!("/incidents/{}/entries/{}", self.id, text(&entry["id"]))).await
    }

    async fn take_over(&self, who: &Client, from: Value) -> Reply {
        who.put(&format!("/incidents/{}/in-charge", self.id), json!({ "instead_of": from })).await
    }

    async fn end(&self, who: &Client, body: Value) -> Reply {
        who.post(&format!("/incidents/{}/end", self.id), body).await
    }

    async fn open_again(&self, who: &Client) -> Reply {
        who.post(&format!("/incidents/{}/open-again", self.id), json!({})).await
    }
}

fn names(channel: &Value) -> BTreeSet<String> {
    channel["permissions"].as_array().unwrap().iter().map(text).collect()
}

/// The role that every member has, which is the last one.
fn everyone(details: &Value) -> String {
    text(&details["roles"].as_array().unwrap().last().unwrap()["id"])
}

fn at(offset: time::Duration) -> String {
    (OffsetDateTime::now_utc() + offset).format(&Rfc3339).unwrap()
}

/// The next message of this type. Skips events, and fails on any other type.
async fn told(live: &mut Live, kind: &str) -> Value {
    loop {
        let next = live.next().await;
        if next["type"] != "event" {
            assert_eq!(next["type"], kind, "{next}");
            return next;
        }
    }
}

/// Everything until a message with this text arrives.
async fn heard_until(live: &mut Live, last: &str) -> Vec<Value> {
    let mut heard = Vec::new();
    loop {
        let next = live.next().await;
        if next["message"]["body"] == last {
            return heard;
        }
        heard.push(next);
    }
}

#[sqlx::test]
async fn opening_makes_two_channels_for_the_right_people_only(db: PgPool) {
    let s = Scene::start(db).await;
    let eve = s.server.join(&s.ann, &s.id, "eve").await;
    let line = "  The game server is down since the update of last night, and nobody can join ";
    let made = s.ask(&s.cat, json!({ "line": line, "in_charge": eve.id })).await.ok(201);
    let it = Thing::new(&made);
    assert_eq!((&made["in_charge"], &made["in_charge_name"]), (&json!(eve.id), &json!("eve")));
    assert_eq!((&made["ended_at"], &made["is_new"]), (&Value::Null, &json!(false)));

    for who in [&s.ann, &s.bob, &s.cat, &eve] {
        let shown = s.channel(who, &it.text).await.unwrap();
        assert_eq!((&shown["kind"], &shown["group_id"]), (&json!("text"), &Value::Null));
        assert_eq!(shown["topic"], line.trim());
        assert!(text(&shown["name"]).chars().count() <= 60);
        assert!(line.contains(text(&shown["name"]).trim_end_matches('…')));
        assert_eq!(shown["incident"]["id"], json!(it.id));
        assert_eq!(shown["incident"]["voice_channel_id"], json!(it.voice));
        assert_eq!(shown["incident"]["began_at"], made["began_at"]);
        let voice = s.channel(who, &it.voice).await.unwrap();
        assert_eq!((&voice["kind"], &voice["name"]), (&json!("voice"), &shown["name"]));
        assert!(voice["temporary"].is_null());
        who.post(&format!("/channels/{}/call", it.voice), Value::Null).await.ok(200);
    }
    for channel in [&it.text, &it.voice] {
        assert!(s.channel(&s.dan, channel).await.is_none());
    }
    // Having the permission is not a way in either.
    let fay = s.server.join(&s.ann, &s.id, "fay").await;
    s.ann.give_role(&s.id, &fay, json!(["open_incidents"])).await;
    fay.get(&format!("/incidents/{}", it.id)).await.ok(404);
    it.take_over(&fay, json!(eve.id)).await.ok(404);

    // With the role that everyone has, everyone sees them.
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_incidents"], true);
    let all = s.ask(&s.ann, json!({ "role_id": everyone(&details) })).await.ok(201);
    assert!(s.channel(&s.dan, &text(&all["channel_id"])).await.is_some());
}

#[sqlx::test]
async fn opening_needs_the_permission_and_everything_it_names(db: PgPool) {
    let s = Scene::start(db).await;
    let eve = s.server.admin("eve").await;
    let (elsewhere, _) = eve.create_server().await;
    let there = everyone(&eve.get(&format!("/servers/{elsewhere}")).await.ok(200));
    s.ask(&s.dan, json!({})).await.ok(403);
    s.ask(&eve, json!({})).await.ok(404);
    for wrong in [
        json!({ "line": " " }),
        json!({ "line": "x".repeat(201) }),
        json!({ "line": "two\nlines" }),
        json!({ "role_id": there }),
        json!({ "role_id": Uuid::new_v4() }),
        json!({ "in_charge": eve.id }),
    ] {
        s.ask(&s.cat, wrong).await.ok(400);
    }
    assert_eq!(s.channels(&s.ann).await.len(), 2, "nothing is left of those");
    // None of them counts towards how often one person can.
    for _ in 0..3 {
        s.open(&s.cat).await;
    }
    s.ask(&s.cat, json!({})).await.ok(429);
}

/// The channels are made by the server, without the rules on rank. So they must give nobody
/// anything but a look at them and the way into the call.
#[sqlx::test]
async fn opening_gives_nobody_more_than_seeing_and_joining(db: PgPool) {
    let s = Scene::start(db).await;
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let everyone = everyone(&details);
    // Members can do little by themselves, and one role is stronger than whoever opens.
    let base = json!({ "permissions": ["add_reactions"], "knows_parts": true });
    s.ann.patch(&format!("/servers/{}/roles/{everyone}", s.id), base).await.ok(200);
    let strong = json!({ "permissions": ["send_messages", "manage_messages", "manage_channels"], "knows_parts": true });
    s.ann.patch(&format!("/servers/{}/roles/{}", s.id, s.ops), strong).await.ok(200);
    let everywhere = async |who: &Client| {
        let details = who.get(&format!("/servers/{}", s.id)).await.ok(200);
        names(&details)
    };
    let others = async |who: &Client| s.channels(who).await;
    let people = [&s.bob, &s.cat, &s.dan];
    let mut before = Vec::new();
    for who in people {
        before.push((everywhere(who).await, others(who).await));
    }

    let it = Thing::new(&s.ask(&s.cat, json!({ "in_charge": s.dan.id })).await.ok(201));
    for (who, (held, seen)) in people.into_iter().zip(&before) {
        assert_eq!(&everywhere(who).await, held);
        let mut now = s.channels(who).await;
        now.retain(|c| c["id"] != json!(it.text) && c["id"] != json!(it.voice));
        assert_eq!(now.len(), seen.len());
        for (channel, more) in
            [(&it.text, vec!["view_channel"]), (&it.voice, vec!["view_channel", "connect"])]
        {
            let mut wanted = held.clone();
            wanted.extend(more.into_iter().map(str::to_owned));
            assert_eq!(names(&s.channel(who, channel).await.unwrap()), wanted);
        }
    }
    // Only these two, and only those who should see them.
    let rules: Vec<(Uuid, Option<Uuid>, Option<Uuid>, i64)> = sqlx::query_as(
        "SELECT channel_id, role_id, user_id, allow FROM overrides WHERE server_id = $1",
    )
    .bind(s.id.parse::<Uuid>().unwrap())
    .fetch_all(&s.server.db)
    .await
    .unwrap();
    assert_eq!(rules.len(), 8, "everyone, the role and two people, in each");
    let (view, connect) = (1 << 7, 1 << 10);
    assert!(rules.iter().all(|(.., allow)| allow & !(view | connect) == 0), "{rules:?}");
}

#[sqlx::test]
async fn it_is_two_channels_or_none(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let fill = "INSERT INTO channels (id, server_id, name, topic, position, kind)
        SELECT gen_random_uuid(), $1, 'x', '', 9, 'text' FROM generate_series(1, $2)";
    let id: Uuid = s.id.parse().unwrap();
    s.server.allow_changes_without_event("channels").await;
    sqlx::query(fill).bind(id).bind(497).execute(&db).await.unwrap();
    let count = async || -> i64 {
        let query = "SELECT count(*) FROM channels WHERE server_id = $1";
        sqlx::query_scalar(query).bind(id).fetch_one(&db).await.unwrap()
    };
    assert_eq!(count().await, 499, "room for one");
    s.ask(&s.cat, json!({})).await.ok(409);
    assert_eq!(count().await, 499);
    sqlx::query(
        "DELETE FROM channels WHERE id = (SELECT id FROM channels WHERE name = 'x' LIMIT 1)",
    )
    .execute(&db)
    .await
    .unwrap();
    let it = s.open(&s.cat).await;
    assert_eq!(count().await, 500);

    // Opening again needs a channel too, and otherwise changes nothing.
    it.end(&s.cat, json!({})).await.ok(200);
    s.ann.delete(&format!("/channels/{}", it.voice)).await.ok(204);
    sqlx::query(fill).bind(id).bind(1).execute(&db).await.unwrap();
    it.open_again(&s.cat).await.ok(409);
    assert!(it.show(&s.cat).await["ended_at"].is_string());
    s.cat.post_message(&it.text, json!({ "body": "x" })).await.ok(403);
}

#[sqlx::test]
async fn without_calls_nothing_is_opened(db: PgPool) {
    let server = TestServer::start_without_calls(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let body = json!({ "line": "x", "role_id": everyone(&details), "in_charge": ann.id,
        "nonce": Uuid::new_v4() });
    ann.post(&format!("/servers/{id}/incidents"), body).await.ok(503);
    let after = ann.get(&format!("/servers/{id}")).await.ok(200);
    assert_eq!(after["channels"].as_array().unwrap().len(), 2);
}

#[sqlx::test]
async fn asking_again_opens_nothing_twice(db: PgPool) {
    let s = Scene::start(db).await;
    let nonce = json!({ "nonce": Uuid::new_v4() });
    let (one, other) = tokio::join!(s.ask(&s.cat, nonce.clone()), s.ask(&s.cat, nonce.clone()));
    let mut statuses = [one.status, other.status];
    statuses.sort();
    assert_eq!(statuses, [200, 201]);
    assert_eq!(one.body, other.body);
    assert_eq!(s.channels(&s.cat).await.len(), 4);
    for _ in 0..4 {
        s.ask(&s.cat, nonce.clone()).await.ok(200);
    }
    // Someone else can use the same one, and it is not one of another server.
    s.ask(&s.ann, nonce.clone()).await.ok(201);
    let (other, _) = s.ann.create_server().await;
    let role = everyone(&s.ann.get(&format!("/servers/{other}")).await.ok(200));
    let mut body = json!({ "line": "x", "role_id": role, "in_charge": s.ann.id });
    body["nonce"] = nonce["nonce"].clone();
    s.ann.post(&format!("/servers/{other}/incidents"), body).await.ok(409);
}

#[sqlx::test]
async fn at_most_five_are_open_at_once(db: PgPool) {
    let s = Scene::start(db).await;
    let fay = s.server.join(&s.ann, &s.id, "fay").await;
    let role = s.ann.give_role(&s.id, &fay, json!(["open_incidents"])).await;
    let mut all = Vec::new();
    for who in [&s.ann, &s.ann, &s.ann, &s.cat, &s.cat] {
        all.push(s.open(who).await);
    }
    // Ann sees everything, and so all five. The refusal comes before the limit for one person.
    s.ask(&s.ann, json!({})).await.ok(409);
    // For someone who sees none, that would give away that they are there.
    s.ask(&fay, json!({ "role_id": role })).await.ok(201);
    let gus = s.server.join(&s.ann, &s.id, "gus").await;
    s.ann.give_role(&s.id, &gus, json!(["administrator"])).await;
    s.ask(&gus, json!({})).await.ok(409);
    for it in &all[..2] {
        it.end(&s.ann, json!({})).await.ok(200);
    }
    s.ask(&gus, json!({})).await.ok(201);
    all[0].open_again(&s.ann).await.ok(409);
}

#[sqlx::test]
async fn the_role_and_whoever_is_in_charge_are_told_once(db: PgPool) {
    let s = Scene::start(db).await;
    let eve = s.server.join(&s.ann, &s.id, "eve").await;
    let mut lives = Vec::new();
    for who in [&s.bob, &s.bob, &eve, &s.cat, &s.dan] {
        let mut live = who.live(json!({})).await;
        live.next_of("ready").await;
        lives.push(live);
    }
    let mut phone = s.bob.quiet().await;
    assert_eq!(phone.next().await, json!({ "notices": [] }));
    // The opener has the role too.
    s.ann
        .put(&format!("/servers/{}/members/{}/roles/{}", s.id, s.cat.id, s.ops), Value::Null)
        .await
        .ok(204);
    let it = Thing::new(&s.ask(&s.cat, json!({ "in_charge": eve.id })).await.ok(201));
    let news = json!({ "type": "incident_opened", "server_id": s.id, "channel_id": it.text,
        "incident_id": it.id });
    for live in &mut lives[..3] {
        assert_eq!(told(live, "incident_opened").await, news);
    }
    let notice = phone.next().await["incidents"][0].clone();
    assert_eq!((&notice["incident_id"], &notice["channel_id"]), (&json!(it.id), &json!(it.text)));
    assert_eq!(
        (&notice["opened_by_name"], &notice["server_name"]),
        (&json!("cat"), &json!("Test"))
    );
    assert_eq!(notice["line"], "The game server is down");
    // Whoever was away finds it here.
    let is_new = async |who: &Client| it.show(who).await["is_new"].clone();
    assert_eq!(s.channel(&s.bob, &it.text).await.unwrap()["incident"]["is_new"], true);
    assert_eq!((is_new(&eve).await, is_new(&s.cat).await), (json!(true), json!(false)));

    // Someone who gets the role later sees it, and is not told.
    s.ann
        .put(&format!("/servers/{}/members/{}/roles/{}", s.id, s.dan.id, s.ops), Value::Null)
        .await
        .ok(204);
    assert_eq!(is_new(&s.dan).await, false);
    for _ in 0..2 {
        s.bob.put(&format!("/incidents/{}/seen", it.id), Value::Null).await.ok(204);
    }
    assert_eq!((is_new(&s.bob).await, is_new(&eve).await), (json!(false), json!(true)));
    let seen = json!({ "type": "incident_seen", "incident_id": it.id });
    for live in &mut lives[..2] {
        assert_eq!(told(live, "incident_seen").await, seen);
    }
    assert_eq!(phone.next().await, json!({ "notices": [] }));

    // It goes for everyone else once the thing is over, and does not come back.
    it.end(&s.cat, json!({})).await.ok(200);
    assert_eq!(told(&mut lives[2], "incident_seen").await, seen);
    it.open_again(&s.cat).await.ok(200);
    assert_eq!(is_new(&eve).await, false);
    s.ann.say(&s.general, "end").await;
    for live in &mut lives {
        let heard = heard_until(live, "end").await;
        assert!(heard.iter().all(|m| m["type"] == "event"), "{heard:?}");
    }
}

#[sqlx::test]
async fn a_phone_stays_quiet_where_its_owner_wants_that(db: PgPool) {
    let s = Scene::start(db).await;
    let eve = s.server.join(&s.ann, &s.id, "eve").await;
    // Bob has the role. Eve is only put in charge, by someone whom she blocked.
    for who in [&s.bob, &eve] {
        who.put(&format!("/me/blocks/{}", s.cat.id), Value::Null).await.ok(204);
    }
    let it = Thing::new(&s.ask(&s.cat, json!({ "in_charge": eve.id })).await.ok(201));
    let notices = async |who: &Client| who.quiet().await.next().await["incidents"].clone();
    assert_eq!(notices(&eve).await, Value::Null);
    let bob = &s.bob;
    let is_told = async || notices(bob).await.as_array().is_some_and(|all| all.len() == 1);
    assert!(is_told().await);
    let level = format!("/channels/{}/notifications", it.text);
    bob.put(&level, json!({ "level": "nothing" })).await.ok(204);
    assert!(!is_told().await);
    bob.put(&level, json!({ "level": null })).await.ok(204);
    for path in [format!("/servers/{}/notifications/mute", s.id), format!("{level}/mute")] {
        bob.put(&path, json!({ "on": true })).await.ok(204);
        assert!(!is_told().await);
        bob.put(&path, json!({ "on": false })).await.ok(204);
    }
    bob.put("/me/do-not-disturb", json!({ "on": true })).await.ok(204);
    assert!(!is_told().await);
    bob.put("/me/do-not-disturb", json!({ "on": false })).await.ok(204);
    assert!(is_told().await);
    let role = format!("/servers/{}/members/{}/roles/{}", s.id, bob.id, s.ops);
    s.ann.delete(&role).await.ok(204);
    assert!(!is_told().await, "he can't see it any more");
}

#[sqlx::test]
async fn the_timeline_holds_messages_and_typed_lines_in_order(db: PgPool) {
    let s = Scene::start(db).await;
    let it = s.open(&s.cat).await;
    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;
    let first = text(&s.cat.say(&it.text, "it stopped at eight").await["id"]);
    let linked = it.add(&s.bob, json!({ "message_id": first })).await.ok(201);
    assert_eq!((&linked["kind"], &linked["added_by"]), (&json!("message"), &json!(s.bob.id)));
    assert_eq!(linked["message"]["body"], "it stopped at eight");
    assert_eq!(linked["at"], linked["message"]["created_at"]);
    // Once each.
    let again = it.add(&s.cat, json!({ "message_id": first })).await.ok(200);
    assert_eq!(again["id"], linked["id"]);
    let shown = s.message(&s.bob, &first).await;
    assert_eq!(shown["in_timeline"], true);

    let earlier = at(-time::Duration::HOUR);
    let body = json!({ "words": " An update ran ", "at": earlier });
    let typed = it.add(&s.cat, body).await.ok(201);
    assert_eq!(
        (&typed["words"], &typed["added_by_name"]),
        (&json!("An update ran"), &json!("cat"))
    );
    it.add(&s.cat, json!({ "words": "Now" })).await.ok(201);
    assert_eq!(it.kinds(&s.bob).await, ["words", "opened", "message", "words"]);

    for (wrong, status) in [
        (json!({}), 400),
        (json!({ "words": "x", "message_id": first }), 400),
        (json!({ "words": " " }), 400),
        (json!({ "words": "x".repeat(201) }), 400),
        (json!({ "words": "x", "at": at(time::Duration::HOUR) }), 400),
        (json!({ "words": "x", "at": at(-time::Duration::days(8)) }), 400),
        (json!({ "message_id": first, "at": earlier }), 400),
        (json!({ "message_id": Uuid::new_v4() }), 409),
        (json!({ "message_id": s.ann.say(&s.general, "elsewhere").await["id"] }), 409),
    ] {
        it.add(&s.cat, wrong).await.ok(status);
    }
    it.add(&s.cat, json!({ "words": "x", "at": at(-time::Duration::days(6)) })).await.ok(201);
    // A clock that is a little ahead is no reason to refuse.
    let ahead = it.add(&s.cat, json!({ "words": "x", "at": at(time::Duration::seconds(20)) }));
    let ahead = OffsetDateTime::parse(&text(&ahead.await.ok(201)["at"]), &Rfc3339).unwrap();
    assert!(ahead <= OffsetDateTime::now_utc());

    // An edit shows, and a deleted message leaves nothing of itself.
    let edited = json!({ "body": "it stopped at nine" });
    s.cat.patch(&format!("/messages/{first}"), edited).await.ok(200);
    let found = async || {
        let shown = it.show(&s.bob).await;
        let entries = shown["entries"].as_array().unwrap().clone();
        entries.into_iter().find(|e| e["kind"] == "message").unwrap()
    };
    assert_eq!(found().await["message"]["body"], "it stopped at nine");
    s.cat.delete(&format!("/messages/{first}")).await.ok(204);
    let gone = found().await;
    assert_eq!((&gone["message"]["deleted"], &gone["message"]["body"]), (&json!(true), &json!("")));
    assert!(!it.show(&s.bob).await.to_string().contains("it stopped"));
    it.add(&s.bob, json!({ "message_id": first })).await.ok(200);

    // Everyone hears of each change.
    s.ann.say(&s.general, "end").await;
    let heard = heard_until(&mut live, "end").await;
    let changes: Vec<_> = heard.iter().filter(|m| m["kind"] == "incident_changed").collect();
    assert_eq!(changes.len(), 6, "five entries and the deleted message: {heard:?}");
    for change in changes {
        assert_eq!(
            (&change["incident_id"], &change["channel_id"]),
            (&json!(it.id), &json!(it.text))
        );
        assert!(change["user_id"].is_null() && change["message"].is_null());
    }
    let flagged =
        |m: &&Value| m["kind"] == "message_updated" && m["message"]["in_timeline"] == true;
    assert!(heard.iter().any(|m| flagged(&m)));
}

#[sqlx::test]
async fn deleting_many_at_once_changes_the_timeline_too(db: PgPool) {
    let s = Scene::start(db).await;
    let it = s.open(&s.cat).await;
    let mut messages = Vec::new();
    for words in ["it stopped at eight", "it runs again"] {
        let message = text(&s.cat.say(&it.text, words).await["id"]);
        it.add(&s.cat, json!({ "message_id": message })).await.ok(201);
        messages.push(message);
    }
    let mut live = s.bob.live_with(json!({ "knows_messages_deleted": true })).await;
    live.next_of("ready").await;
    let selected = json!({ "id": Uuid::now_v7(), "message_ids": messages });
    s.ann.post(&format!("/channels/{}/messages/delete", it.text), selected).await.ok(200);
    let changed = live.next().await;
    assert_eq!(
        (&changed["kind"], &changed["incident_id"]),
        (&json!("incident_changed"), &json!(it.id))
    );
    assert_eq!(live.next().await["kind"], "messages_deleted");
    let shown = it.show(&s.bob).await.to_string();
    assert!(!shown.contains("it stopped") && !shown.contains("it runs"), "{shown}");
}

#[sqlx::test]
async fn entries_can_be_taken_out_but_not_those_of_the_server(db: PgPool) {
    let s = Scene::start(db).await;
    let it = s.open(&s.cat).await;
    let message = text(&s.bob.say(&it.text, "secret words").await["id"]);
    let linked = it.add(&s.bob, json!({ "message_id": message })).await.ok(201);
    let typed = it.add(&s.bob, json!({ "words": "secret line" })).await.ok(201);
    let own = it.add(&s.bob, json!({ "words": "own" })).await.ok(201);
    it.remove(&s.cat, &typed).await.ok(403);
    it.remove(&s.dan, &typed).await.ok(404);
    it.remove(&s.bob, &own).await.ok(204);
    it.remove(&s.bob, &own).await.ok(404);
    // Who may only read there adds nothing, and can still take out their own.
    let rule = json!({ "allow": ["view_channel"], "deny": ["send_messages"] });
    s.ann.put(&format!("/channels/{}/overrides/{}", it.text, s.ops), rule).await.ok(204);
    it.add(&s.bob, json!({ "words": "x" })).await.ok(403);
    it.remove(&s.bob, &linked).await.ok(204);
    assert_eq!(s.message(&s.bob, &message).await["in_timeline"], Value::Null);
    // The owner has `manage_messages`.
    it.remove(&s.ann, &typed).await.ok(204);
    let opened = it.show(&s.ann).await["entries"][0].clone();
    for who in [&s.ann, &s.cat] {
        it.remove(who, &opened).await.ok(403);
    }
    // One of another incident is not found by way of this one.
    let other = s.open(&s.cat).await;
    let there = other.add(&s.cat, json!({ "words": "x" })).await.ok(201);
    it.remove(&s.ann, &there).await.ok(404);

    // The log says that someone else's was taken out, and never what it said.
    let removed = s.log(&s.ann, "timeline_entry_removed").await;
    assert_eq!(removed.len(), 1);
    assert_eq!(removed[0]["user_id"], json!(s.bob.id));
    let log = s.ann.get(&format!("/servers/{}/log", s.id)).await.ok(200);
    assert!(!log.to_string().contains("secret"));
}

#[sqlx::test]
async fn a_timeline_has_room_for_500_entries(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let it = s.open(&s.cat).await;
    sqlx::query(
        "INSERT INTO incident_entries (id, incident_id, kind, words)
         SELECT gen_random_uuid(), $1, 'words', 'x' FROM generate_series(1, 498)",
    )
    .bind(it.id.parse::<Uuid>().unwrap())
    .execute(&db)
    .await
    .unwrap();
    it.add(&s.cat, json!({ "words": "last" })).await.ok(201);
    it.add(&s.cat, json!({ "words": "one more" })).await.ok(409);
    // What the server adds by itself always fits.
    it.take_over(&s.ann, json!(s.cat.id)).await.ok(200);
    it.end(&s.ann, json!({})).await.ok(200);
}

#[sqlx::test]
async fn only_one_of_two_takes_over(db: PgPool) {
    let s = Scene::start(db).await;
    let it = s.open(&s.cat).await;
    it.take_over(&s.bob, json!(s.cat.id)).await.ok(403);
    it.take_over(&s.dan, json!(s.cat.id)).await.ok(404);
    s.ann.give_role(&s.id, &s.bob, json!(["open_incidents"])).await;
    let from = json!(s.cat.id);
    let (one, other) =
        tokio::join!(it.take_over(&s.ann, from.clone()), it.take_over(&s.bob, from.clone()));
    let mut statuses = [one.status, other.status];
    statuses.sort();
    assert_eq!(statuses, [200, 409]);
    let winner = if one.status == 200 { &s.ann } else { &s.bob };
    assert_eq!(it.show(&s.cat).await["in_charge"], json!(winner.id));
    assert_eq!(it.kinds(&s.cat).await, ["opened", "taken_over"]);
    // The same again changes nothing.
    it.take_over(winner, from.clone()).await.ok(200);
    assert_eq!(it.kinds(&s.cat).await.len(), 2);
    let entry = &s.log(&s.ann, "incident_taken_over").await[0];
    assert_eq!((&entry["actor_id"], &entry["user_id"]), (&json!(winner.id), &from));

    // Nobody is in charge once they are gone.
    let eve = s.server.join(&s.ann, &s.id, "eve").await;
    let it = Thing::new(&s.ask(&s.cat, json!({ "in_charge": eve.id })).await.ok(201));
    let mut live = s.cat.live(json!({})).await;
    live.next_of("ready").await;
    s.ann.delete(&format!("/servers/{}/members/{}", s.id, eve.id)).await.ok(204);
    let mut kinds = BTreeSet::new();
    while kinds.len() < 2 {
        kinds.insert(text(&live.next_of("event").await["kind"]));
    }
    assert_eq!(kinds, ["incident_changed", "member_left"].map(str::to_owned).into());
    let shown = it.show(&s.cat).await;
    assert_eq!((&shown["in_charge"], &shown["in_charge_name"]), (&Value::Null, &Value::Null));
    it.take_over(&s.ann, from).await.ok(409);
    it.take_over(&s.ann, Value::Null).await.ok(200);
    it.end(&s.ann, json!({})).await.ok(200);
    it.take_over(&s.cat, json!(s.ann.id)).await.ok(409);
}

#[sqlx::test]
async fn whoever_is_in_charge_ends_it_or_opens_it_again(db: PgPool) {
    let s = Scene::start(db).await;
    let eve = s.server.join(&s.ann, &s.id, "eve").await;
    let it = Thing::new(&s.ask(&s.cat, json!({ "in_charge": eve.id })).await.ok(201));
    it.end(&s.bob, json!({})).await.ok(403);
    it.end(&s.dan, json!({})).await.ok(404);
    it.open_again(&eve).await.ok(409);
    // During a timeout, being in charge is not enough.
    let timeout = format!("/servers/{}/timeouts/{}", s.id, eve.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    it.end(&eve, json!({})).await.ok(403);
    s.ann.delete(&timeout).await.ok(204);
    // The same for someone who has just joined.
    s.server.only_reads(&eve, true).await;
    it.end(&eve, json!({})).await.ok(403);
    s.server.only_reads(&eve, false).await;

    // Two at the same moment.
    let (one, other) = tokio::join!(it.end(&eve, json!({})), it.end(&s.cat, json!({})));
    let mut statuses = [one.status, other.status];
    statuses.sort();
    assert_eq!(statuses, [200, 409]);
    assert_eq!(it.kinds(&s.bob).await, ["opened", "ended"]);
    let closed = s.channel(&s.bob, &it.text).await.unwrap();
    assert!(closed["incident"]["ended_at"].is_string());
    assert!(!names(&closed).contains("send_messages"));

    // People can still be in the call at that moment, so that channel stays.
    it.open_again(&s.bob).await.ok(403);
    let (one, other) = tokio::join!(it.open_again(&eve), it.open_again(&s.cat));
    let mut statuses = [one.status, other.status];
    statuses.sort();
    assert_eq!(statuses, [200, 409]);
    let shown = it.show(&s.bob).await;
    assert_eq!((&shown["ended_at"], &shown["voice_channel_id"]), (&Value::Null, &json!(it.voice)));
    s.bob.say(&it.text, "again").await;
    let actions = ["incident_opened", "incident_ended", "incident_reopened"];
    for (action, count) in actions.into_iter().zip([1, 1, 1]) {
        assert_eq!(s.log(&s.ann, action).await.len(), count, "{action}");
    }
}

#[sqlx::test]
async fn the_voice_channel_goes_only_once_it_is_over_and_empty(db: PgPool) {
    let s = Scene::start(db).await;
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let everyone = everyone(&details);
    let it = s.open(&s.cat).await;
    s.nobody_is_joining().await;
    it.end(&s.cat, json!({})).await.ok(200);
    s.wait_until_gone(&it.voice).await;
    assert_eq!(it.show(&s.bob).await["voice_channel_id"], Value::Null);
    assert!(s.channel(&s.bob, &it.text).await.is_some());

    let again = it.open_again(&s.cat).await.ok(200);
    let voice = text(&again["voice_channel_id"]);
    assert_ne!(voice, it.voice);
    let shown = s.channel(&s.bob, &voice).await.unwrap();
    assert_eq!(shown["kind"], "voice");
    assert!(s.channel(&s.dan, &voice).await.is_none(), "it is as private as the first");
    // It never takes over more than who can see the text channel.
    let rule = format!("/channels/{}/overrides/{everyone}", it.text);
    s.ann.put(&rule, json!({ "allow": ["view_channel", "manage_messages"] })).await.ok(204);
    s.nobody_is_joining().await;
    it.end(&s.cat, json!({})).await.ok(200);
    s.wait_until_gone(&voice).await;
    let voice = text(&it.open_again(&s.cat).await.ok(200)["voice_channel_id"]);
    let shown = names(&s.channel(&s.dan, &voice).await.unwrap());
    assert!(shown.contains("connect") && !shown.contains("manage_messages"));

    // Deleted by hand, the rest goes on.
    s.ann.delete(&format!("/channels/{voice}")).await.ok(204);
    let shown = it.show(&s.bob).await;
    assert_eq!((&shown["voice_channel_id"], &shown["ended_at"]), (&Value::Null, &Value::Null));
    it.end(&s.cat, json!({})).await.ok(200);
    let voice = text(&it.open_again(&s.cat).await.ok(200)["voice_channel_id"]);
    // Without the text channel, the voice channel is nobody's.
    s.nobody_is_joining().await;
    s.ann.delete(&format!("/channels/{}", it.text)).await.ok(204);
    s.wait_until_gone(&voice).await;
    s.cat.get(&format!("/incidents/{}", it.id)).await.ok(404);
}

/// Opens one, for tests of what else comes to its text channel. `who` has to own the server. Answers
/// with its id and that channel.
pub async fn open(who: &Client, server: &str) -> (String, String) {
    let role = who.give_role(server, who, json!([])).await;
    let body = json!({
        "line": "The door is stuck", "role_id": role, "in_charge": who.id, "nonce": Uuid::new_v4(),
    });
    let it = who.post(&format!("/servers/{server}/incidents"), body).await.ok(201);
    (text(&it["id"]), text(&it["channel_id"]))
}

/// What an address is for, when nobody can use it in a closed channel or everybody still can.
const REFUSED: &[&str] = &[
    "POST /channels/{channel}/messages",
    "PATCH /messages/{message}",
    "PUT /messages/{message}/reactions",
    "PUT /messages/{message}/pin",
    "DELETE /messages/{message}/pin",
    "PUT /messages/{message}/wall",
    "POST /channels/{channel}/tasks",
    "PATCH /tasks/{task}",
    "POST /channels/{channel}/counters",
    "PATCH /counters/{counter}",
    "POST /counters/{counter}/count",
    "POST /channels/{channel}/tournaments",
    "PATCH /tournaments/{tournament}",
    "PUT /tournaments/{tournament}/matches/{number}",
    "POST /channels/{channel}/files",
    "PUT /files/{file}/content",
    "POST /channels/{channel}/gifs",
    "PUT /channels/{channel}/ai",
    "PATCH /game-news/{game}",
    "POST /messages/{message}/ask",
    "PUT /messages/{message}/decision",
    "PUT /messages/{message}/quote",
    "POST /messages/{message}/previews",
    "PUT /messages/{message}/vote",
    "POST /messages/{message}/poll/end",
    "PUT /messages/{message}/free-times",
    "PUT /messages/{message}/players",
    "PUT /messages/{message}/players/spots",
    "PUT /messages/{message}/players/stand-by",
    "POST /messages/{message}/players/start",
    "PUT /messages/{message}/game-vote",
    "POST /messages/{message}/game-vote/end",
    "POST /messages/{message}/game-vote/decide",
    "POST /channels/{channel}/clubs",
    "PUT /clubs/{club}",
    "PUT /clubs/{club}/me",
    "PUT /club-parts/{part}/finished",
    "POST /channels/{channel}/costs",
    "PATCH /costs/{list}",
    "PUT /costs/{list}/people/{user}",
    "POST /costs/{list}/entries",
    "PUT /costs/{list}/entries/{entry}",
    "POST /incidents/{incident}/entries",
    "PUT /incidents/{incident}/in-charge",
];
/// Add an address here only if it writes nothing that others in the channel see, or if it takes
/// something away.
const STILL_WORKS: &[&str] = &[
    // Deleting.
    "DELETE /messages/{message}",
    "POST /channels/{channel}/messages/delete",
    "POST /messages/{message}/players/take-back",
    "DELETE /clubs/{club}",
    "DELETE /clubs/{club}/me",
    "DELETE /messages/{message}/previews/{preview}",
    "DELETE /messages/{message}/celebration",
    "DELETE /game-news/{game}",
    "DELETE /messages/{message}/ask",
    "DELETE /counters/{counter}",
    "DELETE /tournaments/{tournament}",
    "DELETE /tournaments/{tournament}/me",
    "DELETE /files/{file}",
    "DELETE /files/{file}/words",
    "DELETE /tasks/{task}",
    "DELETE /decisions/{decision}",
    "DELETE /quotes/{quote}",
    "DELETE /incidents/{incident}/entries/{entry}",
    // Managing the channel itself.
    "PATCH /channels/{channel}",
    "DELETE /channels/{channel}",
    "PUT /channels/{channel}/background",
    "DELETE /channels/{channel}/background",
    "PUT /channels/{channel}/background/picture",
    "POST /channels/{channel}/overrides/copy",
    "PUT /channels/{channel}/overrides/{role}",
    "PUT /channels/{channel}/overrides/members/{user}",
    "PUT /channels/{channel}/members/{user}/roles/{role}",
    "DELETE /channels/{channel}/members/{user}/roles/{role}",
    "POST /channels/{channel}/forms",
    "PUT /forms/{form}",
    "DELETE /forms/{form}",
    // The channel has to learn of every copy that someone saves.
    "POST /channels/{channel}/copy",
    // Only for the person, who sees or hears of it alone.
    "POST /channels/{channel}/shared",
    "PUT /channels/{channel}/read",
    "PUT /channels/{channel}/notifications",
    "PUT /channels/{channel}/notifications/mute",
    "PUT /messages/{message}/follow",
    "PUT /messages/{message}/talk",
    "PUT /messages/{message}/read",
    "PUT /tasks/{task}/seen",
    "PUT /incidents/{incident}/seen",
    "POST /channels/{channel}/ai/answers",
    // Only for a picture that is not sent yet.
    "PUT /files/{file}/words",
    // Only for private messages.
    "POST /files/{file}/have",
    // Only for what was said out loud, which is in no channel.
    "PUT /quotes/{quote}/answer",
    // Only for the people on a list of costs, so that they can settle it. Nobody can write words
    // this way: an objection with words is refused, as `costs.rs` tests.
    "DELETE /costs/{list}",
    "PUT /costs/{list}/join",
    "DELETE /costs/{list}/people/{user}",
    "POST /costs/{list}/let-go",
    "DELETE /costs/{list}/entries/{entry}",
    "PUT /costs/{list}/entries/{entry}/objection",
    "DELETE /costs/{list}/entries/{entry}/objection",
    "POST /costs/{list}/payments",
    "PUT /costs/{list}/payments/{payment}/received",
    "DELETE /costs/{list}/payments/{payment}",
    // Whether it is over.
    "POST /incidents/{incident}/end",
    "POST /incidents/{incident}/open-again",
    // Only in voice channels.
    "PUT /channels/{channel}/pet",
    "DELETE /channels/{channel}/pet",
    "PATCH /channels/{channel}/temporary",
    "POST /channels/{channel}/call",
    "POST /channels/{channel}/whisper",
    "POST /channels/{channel}/share",
    "POST /channels/{channel}/share-voice",
    "POST /channels/{channel}/watch",
    "PUT /channels/{channel}/call/priority",
    "DELETE /channels/{channel}/call/priority",
    "POST /channels/{channel}/table/rolls",
    "PUT /channels/{channel}/table/game-master",
    "DELETE /channels/{channel}/table/game-master",
    "PUT /channels/{channel}/table/turns",
    "POST /channels/{channel}/table/turns/next",
    "PUT /channels/{channel}/call/hand",
    "DELETE /channels/{channel}/call/hand",
    "DELETE /channels/{channel}/call/members/{user}/hand",
    "PUT /channels/{channel}/call/break",
    "DELETE /channels/{channel}/call/break",
    "PUT /channels/{channel}/call/members/{user}/mute",
    "DELETE /channels/{channel}/call/members/{user}/mute",
    "PUT /channels/{channel}/call/members/{user}/camera-stop",
    "DELETE /channels/{channel}/call/members/{user}/camera-stop",
    "PUT /channels/{channel}/call/members/{user}/removal",
    "DELETE /channels/{channel}/call/members/{user}/removal",
    "POST /channels/{channel}/call/members/{user}/move",
    "POST /channels/{channel}/streams",
    "POST /channels/{channel}/videos",
    "PUT /videos/{video}/playback",
    "PUT /videos/{video}/control",
    "PUT /channels/{channel}/timer",
    "DELETE /channels/{channel}/timer",
    "POST /channels/{channel}/teams",
    "POST /channels/{channel}/teams/end",
    "POST /channels/{channel}/teams/answer",
    "PUT /channels/{channel}/teams/shown",
    "DELETE /channels/{channel}/teams/shown",
    "POST /channels/{channel}/round/ready-check",
    "POST /channels/{channel}/round/wheel",
    "POST /channels/{channel}/round/four-in-a-row",
    "POST /channels/{channel}/round/quiz",
    "DELETE /channels/{channel}/rounds/{round}",
    "PUT /channels/{channel}/rounds/{round}/four-in-a-row/place",
    "POST /channels/{channel}/rounds/{round}/four-in-a-row/pieces",
    "POST /channels/{channel}/rounds/{round}/four-in-a-row/give-up",
    "POST /channels/{channel}/rounds/{round}/four-in-a-row/again",
    "PUT /channels/{channel}/rounds/{round}/quiz/answer",
    "POST /channels/{channel}/rounds/{round}/quiz/next",
    "POST /channels/{channel}/round/bingo",
    "PUT /channels/{channel}/rounds/{round}/bingo/card",
    "PATCH /channels/{channel}/rounds/{round}/bingo/card",
    "POST /channels/{channel}/rounds/{round}/bingo/call",
    "POST /channels/{channel}/rounds/{round}/bingo/verdict",
    "PUT /channels/{channel}/rounds/{round}/bingo/judge",
    "POST /channels/{channel}/rounds/{round}/bingo/deal",
    "POST /channels/{channel}/round/pick-and-ban",
    "PUT /channels/{channel}/rounds/{round}/pick-and-ban/look",
    "PUT /channels/{channel}/rounds/{round}/pick-and-ban/choice",
    "PUT /channels/{channel}/rounds/{round}/pick-and-ban/decider",
    "POST /channels/{channel}/round/buzzer-quiz",
    "POST /channels/{channel}/rounds/{round}/buzzer-quiz/press",
    "POST /channels/{channel}/rounds/{round}/buzzer-quiz/open",
    "POST /channels/{channel}/rounds/{round}/buzzer-quiz/verdict",
    "POST /channels/{channel}/rounds/{round}/buzzer-quiz/next",
    "PUT /channels/{channel}/rounds/{round}/buzzer-quiz/question",
    "POST /channels/{channel}/rounds/{round}/buzzer-quiz/points",
    "POST /channels/{channel}/round/secret-roles",
    "PUT /channels/{channel}/rounds/{round}/roles",
    "POST /channels/{channel}/rounds/{round}/deal",
    "PUT /channels/{channel}/rounds/{round}/night",
    "DELETE /channels/{channel}/rounds/{round}/night",
    "PUT /channels/{channel}/rounds/{round}/pick",
    "PUT /channels/{channel}/rounds/{round}/player",
    "DELETE /channels/{channel}/rounds/{round}/player",
    "DELETE /channels/{channel}/rounds/{round}/players/{user}",
    "PUT /channels/{channel}/rounds/{round}/players/{user}/out",
    "DELETE /channels/{channel}/rounds/{round}/players/{user}/out",
    "POST /channels/{channel}/rounds/{round}/spin",
    "PUT /channels/{channel}/rounds/{round}/ready",
    "DELETE /channels/{channel}/rounds/{round}/ready",
    "POST /channels/{channel}/predictions",
    "DELETE /channels/{channel}/predictions/{prediction}",
    "PUT /channels/{channel}/predictions/{prediction}/guess",
    "POST /channels/{channel}/predictions/{prediction}/close",
    "POST /channels/{channel}/predictions/{prediction}/result",
    "POST /channels/{channel}/waiting-list",
    "PATCH /channels/{channel}/waiting-list",
    "DELETE /channels/{channel}/waiting-list",
    "PUT /channels/{channel}/waiting-list/me",
    "DELETE /channels/{channel}/waiting-list/me",
    "PUT /channels/{channel}/waiting-list/me/sit-out",
    "DELETE /channels/{channel}/waiting-list/me/sit-out",
    "PUT /channels/{channel}/waiting-list/me/in",
    "POST /channels/{channel}/waiting-list/round-over",
    "POST /channels/{channel}/waiting-list/take-back",
    "POST /channels/{channel}/waiting-list/people/{user}/replace",
    "PUT /channels/{channel}/call/line",
    "DELETE /channels/{channel}/call/line",
    "PUT /channels/{channel}/call/knock",
    "DELETE /channels/{channel}/call/knock",
    "POST /channels/{channel}/call/knocks/{user}/let-in",
    "POST /channels/{channel}/guest-passes",
    "DELETE /channels/{channel}/guest-passes/{pass}",
    "PUT /channels/{channel}/picks/me",
    "DELETE /channels/{channel}/picks/me",
    "POST /channels/{channel}/picks/me/chosen",
    "PUT /channels/{channel}/picks/me/pass",
    "DELETE /channels/{channel}/picks/me/pass",
    "DELETE /channels/{channel}/picks/{user}",
    "POST /channels/{channel}/boards",
    "PATCH /boards/{board}",
    "DELETE /boards/{board}",
    "PUT /boards/{board}/background",
    "DELETE /boards/{board}/background",
    "POST /boards/{board}/open",
    "POST /boards/{board}/close",
];

/// Every address that can change something, from the list in `lib.rs`.
fn addresses() -> BTreeSet<String> {
    let source = include_str!("../../src/lib.rs");
    let mut found = BTreeSet::new();
    for route in source.split(".route(").skip(1) {
        let mut parts = route.splitn(3, '"');
        let (path, rest) = (parts.nth(1).unwrap(), parts.next().unwrap());
        let path = path.trim_start_matches("/api/v1");
        for method in ["post", "put", "patch", "delete"] {
            let call = format!("{method}(");
            let is_call = |(at, _): (usize, &str)| {
                !rest[..at].ends_with(|c: char| c.is_alphanumeric() || c == '_' || c == ':')
            };
            if rest.match_indices(&call).any(is_call) {
                found.insert(format!("{} {path}", method.to_uppercase()));
            }
        }
    }
    found
}

#[test]
fn every_address_that_writes_to_a_channel_is_known_here() {
    let known: BTreeSet<&str> = REFUSED.iter().chain(STILL_WORKS).copied().collect();
    let all = addresses();
    assert!(all.len() > 100, "{all:?}");
    // What else an address starts with is not in one channel.
    let elsewhere = [
        "me",
        "ai",
        "servers",
        "conversations",
        "events",
        "streams",
        "invites",
        "version",
        "guest",
        "own-login",
        "takeover",
        "shelf",
        "spot-sets",
        "space",
    ];
    let others = ["register", "setup", "sign-in", "sign-out"];
    for address in &all {
        let place = address.split(['/', ' ']).nth(2).unwrap();
        if !elsewhere.contains(&place) && !others.contains(&place) {
            assert!(known.contains(address.as_str()), "does a closed channel refuse {address}?");
        }
    }
    for address in known {
        assert!(all.contains(address), "there is no {address} any more");
    }
}

/// Sends a message with a picture, and answers with its id.
async fn with_picture(who: &Client, channel: &str) -> String {
    let file = who.announce(channel, "a.png", 5).await;
    assert_eq!(who.upload(&file, b"hello".to_vec()).await, 204);
    let message = json!({ "body": "x", "file_ids": [file] });
    text(&who.post_message(channel, message).await.ok(201)["id"])
}

/// A cost that someone paid for themselves.
fn pizza(who: &Client) -> Value {
    let day = time::OffsetDateTime::now_utc().date().to_string();
    json!({ "what": "x", "amount": 5, "paid_by": who.id, "shared_by": [{ "user_id": who.id }],
        "day": day })
}

#[sqlx::test]
async fn a_closed_channel_refuses_every_way_to_write_from_everyone(db: PgPool) {
    let s = Scene::start(db).await;
    let ann = &s.ann;
    let gus = s.server.join(ann, &s.id, "gus").await;
    ann.give_role(&s.id, &gus, json!(["administrator"])).await;
    let it = s.open(ann).await;
    let channel = &it.text;
    let form = json!({ "name": "Bug", "fields": [
        { "kind": "line", "name": "What is wrong", "required": true }] });
    let form = ann.post(&format!("/channels/{channel}/forms"), form).await.ok(201);
    let answer = json!({ "field_id": form["fields"][0]["id"], "value": "x" });
    let report = json!({ "nonce": Uuid::new_v4(), "form": {
        "id": form["id"], "version": form["version"], "answers": [answer] } });
    let voice = ann.voice_channel(&s.id).await;
    // Something of each kind to change, for the owner and an administrator.
    let mut sets = Vec::new();
    for who in [ann, &gus] {
        let message = with_picture(who, channel).await;
        let reaction = json!({ "emoji": "👍", "reacted": true });
        who.put(&format!("/messages/{message}/reactions"), reaction).await.ok(200);
        let pinned = with_picture(who, channel).await;
        who.put(&format!("/messages/{pinned}/wall"), json!({ "up": true })).await.ok(200);
        who.put(&format!("/messages/{pinned}/pin"), Value::Null).await.ok(200);
        let body = json!({ "title": "x", "assigned_to": who.id });
        let task = who.post(&format!("/channels/{channel}/tasks"), body).await.ok(201);
        let counters = format!("/channels/{channel}/counters");
        let counter = text(&who.post(&counters, json!({ "name": "x" })).await.ok(201)["id"]);
        let entrants = json!([{ "user_ids": [who.id] }, { "name": "Guest" }]);
        let cup = json!({ "title": "x", "kind": "knockout", "entrants": entrants });
        let cup = who.post(&format!("/channels/{channel}/tournaments"), cup).await.ok(201);
        let file = who.announce(channel, "a.txt", 5).await;
        let entry = it.add(who, json!({ "words": "x" })).await.ok(201);
        let poll = json!({ "body": "x", "poll": { "answers": ["a", "b"], "several": false,
            "minutes": 60 } });
        let poll = text(&who.post_message(channel, poll).await.ok(201)["id"]);
        let vote = json!({ "answers": [0] });
        who.put(&format!("/messages/{poll}/vote"), vote).await.ok(200);
        let times = free_times::ask(who, channel).await;
        let other = if who.id == ann.id { &gus } else { ann };
        let asks = json!({ "body": "x", "players": { "places": 3, "channel_id": voice } });
        let theirs = text(&other.post_message(channel, asks).await.ok(201)["id"]);
        let spots = json!([{ "name": "a", "places": 2 }]);
        let asks =
            json!({ "body": "x", "players": { "spots": spots, "spot": 0, "channel_id": voice } });
        let asks = text(&who.post_message(channel, asks).await.ok(201)["id"]);
        let ends_at = OffsetDateTime::now_utc() + time::Duration::hours(1);
        let starts_at = OffsetDateTime::now_utc() + time::Duration::hours(2);
        let night = json!({ "games": ["a", "b"], "times": [starts_at.format(&Rfc3339).unwrap()],
            "channel_id": voice, "ends_at": ends_at.format(&Rfc3339).unwrap() });
        let night = who.post_message(channel, json!({ "game_vote": night })).await.ok(201);
        let club = json!({ "title": "x", "parts": [{ "name": "x" }] });
        let clubs = format!("/channels/{channel}/clubs");
        // One that they are not in yet.
        let new = text(&other.post(&clubs, club.clone()).await.ok(201)["id"]);
        let club = who.post(&clubs, club).await.ok(201);
        let costs = json!({ "name": "x", "currency": "EUR" });
        let costs = who.post(&format!("/channels/{channel}/costs"), costs).await.ok(201);
        let costs = text(&costs["id"]);
        let cost = who.post(&format!("/costs/{costs}/entries"), pizza(who)).await.ok(201);
        let nights = [asks, theirs, text(&night["id"]), new, costs, text(&cost["id"])];
        sets.push((
            who, message, pinned, task, counter, cup, file, entry, poll, times, nights, club,
        ));
    }
    let game = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO game_news (id, server_id, channel_id, app_id, name, only_updates)
         SELECT $1, server_id, id, 1, 'x', true FROM channels WHERE id::text = $2",
    )
    .bind(game)
    .bind(channel)
    .execute(&s.server.db)
    .await
    .unwrap();
    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;
    it.end(ann, json!({})).await.ok(200);

    for (who, message, pinned, task, counter, cup, file, _, poll, times, nights, club) in &sets {
        let [asks, theirs, night, new, costs, cost] = nights;
        let mut changed_cost = pizza(who);
        changed_cost["version"] = json!(1);
        let (club, part) = (text(&club["id"]), text(&club["parts"][0]["id"]));
        let shown = s.channel(who, channel).await.unwrap();
        let gone = ["send_messages", "attach_files", "add_reactions", "pin_messages"];
        assert!(gone.iter().all(|name| !names(&shown).contains(*name)), "{shown}");
        assert!(names(&shown).contains("manage_messages"));
        let (task, version) = (text(&task["id"]), &task["version"]);
        let cup = text(&cup["id"]);
        let reaction = |on: bool| json!({ "emoji": "🎉", "reacted": on });
        let mut tried = BTreeSet::new();
        for (address, path, body) in [
            (
                "POST /channels/{channel}/messages",
                format!("/channels/{channel}/messages"),
                json!({ "body": "x", "nonce": Uuid::new_v4() }),
            ),
            (
                "POST /channels/{channel}/messages",
                format!("/channels/{channel}/messages"),
                json!({ "body": "x", "nonce": Uuid::new_v4(), "thread_root_id": message }),
            ),
            (
                "POST /channels/{channel}/messages",
                format!("/channels/{channel}/messages"),
                json!({ "roll": "d6", "nonce": Uuid::new_v4() }),
            ),
            (
                "POST /channels/{channel}/messages",
                format!("/channels/{channel}/messages"),
                report.clone(),
            ),
            (
                "POST /channels/{channel}/gifs",
                format!("/channels/{channel}/gifs"),
                json!({ "gif_id": Uuid::new_v4() }),
            ),
            (
                "PUT /channels/{channel}/ai",
                format!("/channels/{channel}/ai"),
                json!({ "allowed": true }),
            ),
            ("PATCH /game-news/{game}", format!("/game-news/{game}"), json!({ "name": "y" })),
            ("POST /messages/{message}/ask", format!("/messages/{message}/ask"), Value::Null),
            (
                "PUT /messages/{message}/decision",
                format!("/messages/{message}/decision"),
                json!({ "line": "y" }),
            ),
            ("PUT /messages/{message}/quote", format!("/messages/{message}/quote"), Value::Null),
            (
                "POST /messages/{message}/previews",
                format!("/messages/{message}/previews"),
                json!({ "url": "https://a.example", "title": "y" }),
            ),
            (
                "PUT /messages/{message}/vote",
                format!("/messages/{poll}/vote"),
                json!({ "answers": [1] }),
            ),
            (
                "POST /messages/{message}/poll/end",
                format!("/messages/{poll}/poll/end"),
                Value::Null,
            ),
            (
                "PUT /messages/{message}/free-times",
                format!("/messages/{times}/free-times"),
                json!({ "days": ["2222", "0000"], "instead_of": null }),
            ),
            (
                "PUT /messages/{message}/players",
                format!("/messages/{theirs}/players"),
                json!({ "in": true }),
            ),
            (
                "PUT /messages/{message}/players/spots",
                format!("/messages/{asks}/players/spots"),
                json!({ "spots": [{ "name": "b", "places": 3 }] }),
            ),
            (
                "PUT /messages/{message}/players/stand-by",
                format!("/messages/{theirs}/players/stand-by"),
                json!({ "on": true }),
            ),
            (
                "POST /messages/{message}/players/start",
                format!("/messages/{asks}/players/start"),
                json!({}),
            ),
            (
                "PUT /messages/{message}/game-vote",
                format!("/messages/{night}/game-vote"),
                json!({ "games": [0], "times": [] }),
            ),
            (
                "POST /messages/{message}/game-vote/end",
                format!("/messages/{night}/game-vote/end"),
                Value::Null,
            ),
            (
                "POST /messages/{message}/game-vote/decide",
                format!("/messages/{night}/game-vote/decide"),
                json!({ "game": 0 }),
            ),
            (
                "POST /channels/{channel}/clubs",
                format!("/channels/{channel}/clubs"),
                json!({ "title": "y", "parts": [{ "name": "y" }] }),
            ),
            (
                "PUT /clubs/{club}",
                format!("/clubs/{club}"),
                json!({ "version": 1, "title": "y", "parts": [{ "name": "y" }] }),
            ),
            ("PUT /clubs/{club}/me", format!("/clubs/{new}/me"), json!({ "shares": false })),
            (
                "PUT /club-parts/{part}/finished",
                format!("/club-parts/{part}/finished"),
                json!({ "finished": true }),
            ),
            (
                "POST /channels/{channel}/costs",
                format!("/channels/{channel}/costs"),
                json!({ "name": "y", "currency": "EUR" }),
            ),
            ("PATCH /costs/{list}", format!("/costs/{costs}"), json!({ "name": "y" })),
            (
                "PUT /costs/{list}/people/{user}",
                format!("/costs/{costs}/people/{}", s.bob.id),
                Value::Null,
            ),
            ("POST /costs/{list}/entries", format!("/costs/{costs}/entries"), pizza(who)),
            (
                "PUT /costs/{list}/entries/{entry}",
                format!("/costs/{costs}/entries/{cost}"),
                changed_cost,
            ),
            ("PATCH /messages/{message}", format!("/messages/{message}"), json!({ "body": "y" })),
            (
                "PUT /messages/{message}/reactions",
                format!("/messages/{message}/reactions"),
                reaction(true),
            ),
            ("PUT /messages/{message}/pin", format!("/messages/{message}/pin"), Value::Null),
            ("DELETE /messages/{message}/pin", format!("/messages/{pinned}/pin"), Value::Null),
            (
                "PUT /messages/{message}/wall",
                format!("/messages/{message}/wall"),
                json!({ "up": true }),
            ),
            (
                "POST /channels/{channel}/tasks",
                format!("/channels/{channel}/tasks"),
                json!({ "title": "y" }),
            ),
            (
                "PATCH /tasks/{task}",
                format!("/tasks/{task}"),
                json!({ "version": version, "done": true }),
            ),
            (
                "PATCH /tasks/{task}",
                format!("/tasks/{task}"),
                json!({ "version": version, "assigned_to": null }),
            ),
            (
                "POST /channels/{channel}/counters",
                format!("/channels/{channel}/counters"),
                json!({ "name": "y" }),
            ),
            ("PATCH /counters/{counter}", format!("/counters/{counter}"), json!({ "name": "y" })),
            (
                "POST /counters/{counter}/count",
                format!("/counters/{counter}/count"),
                json!({ "step": "more" }),
            ),
            (
                "POST /counters/{counter}/count",
                format!("/counters/{counter}/count"),
                json!({ "step": "undo" }),
            ),
            (
                "POST /channels/{channel}/tournaments",
                format!("/channels/{channel}/tournaments"),
                json!({ "title": "y", "kind": "knockout", "entrants": [{ "name": "a" }, { "name": "b" }] }),
            ),
            (
                "PATCH /tournaments/{tournament}",
                format!("/tournaments/{cup}"),
                json!({ "players_report": true }),
            ),
            (
                "PUT /tournaments/{tournament}/matches/{number}",
                format!("/tournaments/{cup}/matches/0"),
                json!({ "version": 0, "result": { "winner": 0 } }),
            ),
            (
                "POST /channels/{channel}/files",
                format!("/channels/{channel}/files"),
                json!({ "name": "b.txt", "size": 5 }),
            ),
            ("PUT /files/{file}/content", format!("/files/{file}/content"), json!("abc")),
            (
                "POST /incidents/{incident}/entries",
                format!("/incidents/{}/entries", it.id),
                json!({ "words": "x" }),
            ),
            (
                "POST /incidents/{incident}/entries",
                format!("/incidents/{}/entries", it.id),
                json!({ "message_id": message }),
            ),
            (
                "PUT /incidents/{incident}/in-charge",
                format!("/incidents/{}/in-charge", it.id),
                json!({ "instead_of": ann.id }),
            ),
        ] {
            let method = address.split(' ').next().unwrap();
            let reply =
                who.send(Method::from_bytes(method.as_bytes()).unwrap(), &path, Some(body)).await;
            if address.ends_with("/in-charge") {
                assert_eq!(reply.status, 409, "{address}: {}", reply.body);
            } else {
                assert_eq!(reply.status, 403, "{address}: {}", reply.body);
                assert_eq!(reply.body["error"]["code"], "closed", "{address}");
            }
            tried.insert(address);
        }
        assert_eq!(tried, REFUSED.iter().copied().collect());
    }
    // Saying that someone types gets no answer, and nobody hears it.
    let mut typing = ann.live(json!({})).await;
    typing.next_of("ready").await;
    typing.say(json!({ "type": "typing", "channel_id": channel })).await;

    // Deleting still works. What was tried above used up what one person may do at once.
    tokio::time::sleep(Duration::from_secs(5)).await;
    for (who, message, pinned, task, counter, cup, file, entry, poll, ..) in &sets {
        who.put(&format!("/messages/{pinned}/wall"), json!({ "up": false })).await.ok(200);
        let no_vote = json!({ "answers": [] });
        who.put(&format!("/messages/{poll}/vote"), no_vote).await.ok(200);
        who.delete(&format!("/tasks/{}", text(&task["id"]))).await.ok(204);
        let undo = json!({ "emoji": "👍", "reacted": false });
        who.put(&format!("/messages/{message}/reactions"), undo).await.ok(200);
        who.delete(&format!("/messages/{message}")).await.ok(204);
        who.delete(&format!("/counters/{counter}")).await.ok(204);
        who.delete(&format!("/tournaments/{}", text(&cup["id"]))).await.ok(204);
        who.delete(&format!("/files/{file}")).await.ok(204);
        it.remove(who, entry).await.ok(204);
    }
    ann.say(&s.general, "end").await;
    let heard = heard_until(&mut live, "end").await;
    assert!(heard.iter().all(|m| m["type"] != "typing"), "{heard:?}");

    // Why, for someone who asks.
    let why = ann.get(&format!("/channels/{channel}/access/{}", ann.id)).await.ok(200);
    let reasons = why["permissions"].as_array().unwrap();
    let reason = reasons.iter().find(|p| p["permission"] == "send_messages").unwrap();
    assert_eq!((&reason["allowed"], &reason["decided_by"]), (&json!(false), &json!("closed")));

    it.open_again(ann).await.ok(200);
    gus.say(channel, "open again").await;
}

#[sqlx::test]
async fn the_write_up_shows_when_it_began_and_leads_only_some_to_the_timeline(db: PgPool) {
    let s = Scene::start(db).await;
    let it = s.open(&s.cat).await;
    let mut lives = Vec::new();
    for who in [&s.bob, &s.dan] {
        let mut live = who.live(json!({})).await;
        live.next_of("ready").await;
        lives.push(live);
    }
    let post = text(&s.cat.say(&s.general, "It was the update").await["id"]);
    let others = text(&s.dan.say(&s.general, "mine").await["id"]);
    let gone = text(&s.cat.say(&s.general, "gone").await["id"]);
    s.cat.delete(&format!("/messages/{gone}")).await.ok(204);
    let (elsewhere, away) = s.ann.create_server().await;
    let code = s.ann.invite(&elsewhere).await;
    s.cat.post("/invites/accept", json!({ "code": code })).await.ok(200);
    let far = text(&s.cat.say(&away, "x").await["id"]);
    for wrong in [&others, &gone, &far, &Uuid::new_v4().to_string()] {
        it.end(&s.cat, json!({ "write_up_id": wrong })).await.ok(409);
    }
    assert_eq!(it.show(&s.cat).await["ended_at"], Value::Null);
    let ended = it.end(&s.cat, json!({ "write_up_id": post })).await.ok(200);

    let card = |inside: bool| {
        let mut card = json!({ "began_at": ended["began_at"], "ended_at": ended["ended_at"] });
        if inside {
            card["incident_id"] = json!(it.id);
        }
        card
    };
    for (who, inside) in [(&s.bob, true), (&s.dan, false)] {
        let page = who.get(&format!("/channels/{}/messages", s.general)).await.ok(200);
        let messages = page["messages"].as_array().unwrap();
        let found = messages.iter().find(|m| m["id"] == json!(post)).unwrap();
        assert_eq!(found["write_up"], card(inside));
        assert_eq!(s.message(who, &post).await["write_up"], card(inside));
        let search = json!({ "query": "update" });
        let search = who.post(&format!("/servers/{}/search", s.id), search).await.ok(200);
        assert_eq!(search["messages"][0]["write_up"], card(inside));
    }
    s.ann.say(&s.general, "end").await;
    for (live, inside) in lives.iter_mut().zip([true, false]) {
        let heard = heard_until(live, "end").await;
        let last = heard.iter().rfind(|m| m["message"]["id"] == json!(post)).unwrap();
        assert_eq!(last["message"]["write_up"], card(inside));
    }
    // It keeps the times when the thing is opened again, and after its channel is gone.
    it.open_again(&s.cat).await.ok(200);
    assert_eq!(s.message(&s.bob, &post).await["write_up"], card(true));
    s.ann.delete(&format!("/channels/{}", it.text)).await.ok(204);
    for who in [&s.ann, &s.dan] {
        assert_eq!(s.message(who, &post).await["write_up"], card(false));
    }
    s.cat.delete(&format!("/messages/{post}")).await.ok(204);
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM incident_write_ups")
        .fetch_one(&s.server.db)
        .await
        .unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn someone_who_cannot_see_it_learns_nothing(db: PgPool) {
    let s = Scene::start(db).await;
    // He may read the log, and may even open one himself.
    s.ann.give_role(&s.id, &s.dan, json!(["view_log", "open_incidents", "explain_access"])).await;
    let mut live = s.dan.live(json!({})).await;
    live.next_of("ready").await;
    let mut phone = s.dan.quiet().await;
    assert_eq!(phone.next().await, json!({ "notices": [] }));

    let it = Thing::new(&s.ask(&s.cat, json!({ "line": "hush hush" })).await.ok(201));
    let message = text(&s.cat.say(&it.text, "hush").await["id"]);
    let entry = it.add(&s.cat, json!({ "message_id": message })).await.ok(201);
    it.add(&s.cat, json!({ "words": "hush" })).await.ok(201);
    it.take_over(&s.ann, json!(s.cat.id)).await.ok(200);
    let post = text(&s.cat.say(&s.general, "all is well").await["id"]);
    it.end(&s.cat, json!({ "write_up_id": post })).await.ok(200);
    it.open_again(&s.cat).await.ok(200);

    let path = format!("/incidents/{}", it.id);
    s.dan.get(&path).await.ok(404);
    s.dan.put(&format!("{path}/seen"), Value::Null).await.ok(204);
    for reply in [
        it.add(&s.dan, json!({ "words": "x" })).await,
        it.remove(&s.dan, &entry).await,
        it.take_over(&s.dan, json!(s.ann.id)).await,
        it.end(&s.dan, json!({})).await,
        it.open_again(&s.dan).await,
    ] {
        // The same as for one that was never there.
        let reply = reply.ok(404);
        let nowhere = format!("/incidents/{}", Uuid::new_v4());
        assert_eq!(reply, s.dan.get(&nowhere).await.ok(404));
    }
    let traces = [&it.id, &it.text, &it.voice, &message, "hush", "incident"];
    let details = s.dan.get(&format!("/servers/{}", s.id)).await.ok(200);
    let shown = details["channels"].to_string();
    let log = s.dan.get(&format!("/servers/{}/log", s.id)).await.ok(200).to_string();
    let page = s.dan.get(&format!("/channels/{}/messages", s.general)).await.ok(200).to_string();
    s.ann.say(&s.general, "end").await;
    let heard = heard_until(&mut live, "end").await;
    assert!(heard.iter().all(|m| m["type"] == "event"), "{heard:?}");
    let heard = json!(heard).to_string();
    // Waits longer than changes are held back, so that anything for him would have come.
    let notice = tokio::time::timeout(Duration::from_secs(5), phone.next()).await;
    let notice = notice.map(|n| n.to_string()).unwrap_or_default();
    for trace in traces {
        for (place, text) in [
            ("list", &shown),
            ("log", &log),
            ("messages", &page),
            ("live", &heard),
            ("phone", &notice),
        ] {
            // The name of the permission is no secret.
            let text = text.replace("open_incidents", "");
            assert!(!text.contains(trace), "{trace} is in the {place}: {text}");
        }
    }
}

#[sqlx::test]
async fn an_app_from_before_sees_two_ordinary_channels(db: PgPool) {
    let s = Scene::start(db).await;
    let it = s.open(&s.cat).await;
    let ordinary = s.channel(&s.bob, &s.general).await.unwrap();
    for id in [&it.text, &it.voice] {
        let mut shown = s.channel(&s.bob, id).await.unwrap();
        shown.as_object_mut().unwrap().remove("incident");
        let fields = |channel: &Value| -> Vec<String> {
            channel.as_object().unwrap().keys().cloned().collect()
        };
        assert_eq!(fields(&shown), fields(&ordinary));
    }
    // Everything that such an app does still works.
    let message = text(&s.bob.say(&it.text, "hi").await["id"]);
    let message = s.message(&s.bob, &message).await;
    assert!(message.get("in_timeline").is_none() && message.get("write_up").is_none());
    s.bob.post(&format!("/channels/{}/call", it.voice), Value::Null).await.ok(200);
    // It has no place for things that count on the channel staying.
    let away = json!({ "away": { "channel_id": it.voice, "minutes": 5 } });
    s.ann.patch(&format!("/servers/{}", s.id), away).await.ok(400);
    let event = crate::planned::plan(&it.voice, "x", 1);
    crate::planned::make(&s.ann, &s.id, event).await.ok(400);
}

/// A group can use the overrides of the group around it, and then has none of its own.
#[sqlx::test]
async fn a_new_voice_channel_is_as_private_as_the_group_of_the_text_channel(db: PgPool) {
    let s = Scene::start(db).await;
    let it = s.open(&s.ann).await;
    let groups = format!("/servers/{}/groups", s.id);
    let outer = s.ann.post(&groups, json!({ "name": "outer" })).await.ok(201)["id"].clone();
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    for (role, rule) in [
        (everyone(&details), json!({ "deny": ["view_channel"] })),
        (s.ops.clone(), json!({ "allow": ["view_channel"] })),
    ] {
        s.ann.put(&format!("{groups}/{}/overrides/{role}", text(&outer)), rule).await.ok(204);
    }
    let inner = json!({ "name": "inner", "parent_id": outer });
    let inner = s.ann.post(&groups, inner).await.ok(201);
    assert_eq!(inner["follows_parent"], true);
    let follow = json!({ "group_id": inner["id"], "follows_group": true });
    s.ann.patch(&format!("/channels/{}", it.text), follow).await.ok(204);
    s.ann.delete(&format!("/channels/{}", it.voice)).await.ok(204);
    it.end(&s.ann, json!({})).await.ok(200);
    let voice = text(&it.open_again(&s.ann).await.ok(200)["voice_channel_id"]);
    assert!(s.channel(&s.dan, &voice).await.is_none());
    let shown = names(&s.channel(&s.bob, &voice).await.unwrap());
    assert!(shown.contains("connect"));
}

/// Moderators can show a message again that they hid because of a report.
#[sqlx::test]
async fn a_hidden_message_gets_its_write_up_back(db: PgPool) {
    let s = Scene::start(db).await;
    let it = s.open(&s.cat).await;
    let post = text(&s.cat.say(&s.general, "It was the update").await["id"]);
    it.end(&s.cat, json!({ "write_up_id": post })).await.ok(200);
    let before = s.message(&s.ann, &post).await["write_up"].clone();
    assert!(before["began_at"].is_string());
    let reports = format!("/servers/{}/reports", s.id);
    let report = json!({ "message_id": post, "reason": "spam" });
    let code = text(&s.bob.post(&reports, report).await.ok(201)["code"]);
    let hidden = format!("{reports}/{code}/hidden");
    s.ann.put(&hidden, json!({})).await.ok(204);
    assert_eq!(s.message(&s.ann, &post).await["write_up"], Value::Null);
    s.ann.delete(&hidden).await.ok(204);
    assert_eq!(s.message(&s.ann, &post).await["write_up"], before);
}

/// Nothing says any more what a message was once nobody can show it again.
#[sqlx::test]
async fn a_write_up_goes_with_its_message_however_that_goes(db: PgPool) {
    let s = Scene::start(db).await;
    // Nobody may open four in a row.
    s.ann.give_role(&s.id, &s.bob, json!(["open_incidents"])).await;
    let left = async || -> i64 {
        let query = "SELECT count(*) FROM incident_write_ups";
        sqlx::query_scalar(query).fetch_one(&s.server.db).await.unwrap()
    };
    let posted = async |who: &Client| {
        let it = s.open(who).await;
        let post = text(&who.say(&s.general, "It was the update").await["id"]);
        it.end(who, json!({ "write_up_id": post })).await.ok(200);
        post
    };
    let reports = format!("/servers/{}/reports", s.id);
    let hide = async |post: &str| {
        let report = json!({ "message_id": post, "reason": "spam" });
        let code = text(&s.dan.post(&reports, report).await.ok(201)["code"]);
        s.ann.put(&format!("{reports}/{code}/hidden"), json!({})).await.ok(204);
        code
    };
    let select = format!("/channels/{}/messages/delete", s.general);
    let written = format!("/servers/{}/written/{}/delete", s.id, s.bob.id);

    let code = hide(&posted(&s.cat).await).await;
    assert_eq!(left().await, 1);
    let close = json!({ "outcome": "acted", "hidden": "delete" });
    s.ann.post(&format!("{reports}/{code}/close"), close).await.ok(204);
    assert_eq!(left().await, 0);

    for is_hidden in [false, true] {
        let post = posted(&s.cat).await;
        if is_hidden {
            hide(&post).await;
        }
        let body = json!({ "id": Uuid::new_v4(), "message_ids": [post] });
        s.ann.post(&select, body).await.ok(200);
        assert_eq!(left().await, 0, "one by one, hidden: {is_hidden}");

        let post = posted(&s.bob).await;
        if is_hidden {
            hide(&post).await;
        }
        s.ann.post(&written, json!({ "id": Uuid::new_v4(), "hours": 1 })).await.ok(200);
        assert_eq!(left().await, 0, "all of a person, hidden: {is_hidden}");
    }
}

#[sqlx::test]
async fn an_event_cannot_be_posted_in_a_closed_channel(db: PgPool) {
    let s = Scene::start(db).await;
    let it = s.open(&s.ann).await;
    it.end(&s.ann, json!({})).await.ok(200);

    let mut plan = planned::plan(&s.ann.voice_channel(&s.id).await, "Raid", 2);
    plan["post_in"] = json!(it.text);
    let refused = planned::make(&s.ann, &s.id, plan.clone()).await;
    assert_eq!((refused.status, &refused.body["error"]["code"]), (403, &json!("closed")));
    plan["post_in"] = json!(s.general);
    planned::make(&s.ann, &s.id, plan).await.ok(201);
}
