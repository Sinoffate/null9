//! Knocking and visits. How long they last is also tested in `src/knocks.rs`.

use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, TestServer, text},
    guests::{self, Guest},
    keys::Phone,
    permissions::claims,
    presence::{Media, device},
};

/// Bob and Cat are in the call of a channel that Dan can see.
struct Scene {
    server: TestServer,
    media: Media,
    ann: Client,
    bob: Client,
    cat: Client,
    dan: Client,
    id: String,
    everyone: String,
    channel: String,
    bobs: Phone,
    cats: Phone,
}

impl Scene {
    /// Dan lacks `connect`, and the channel lets in visitors.
    async fn private(db: PgPool) -> Self {
        let s = Self::start(db, |_| json!({ "name": "Staff", "kind": "voice" })).await;
        s.deny(json!(["connect"])).await;
        s.allow_visitors(true).await.ok(204);
        s
    }

    /// A temporary channel for two people.
    async fn full(db: PgPool) -> Self {
        Self::start(db, |group| {
            json!({ "name": "Match", "kind": "voice", "group_id": group,
                "temporary": { "max_people": 2 } })
        })
        .await
    }

    async fn start(db: PgPool, channel: impl FnOnce(&str) -> Value) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let details = ann.get(&format!("/servers/{id}")).await.ok(200);
        let everyone = text(&details["roles"][0]["id"]);
        let group = ann.post(&format!("/servers/{id}/groups"), json!({ "name": "Games" })).await;
        let channel = channel(&text(&group.ok(201)["id"]));
        let made = ann.post(&format!("/servers/{id}/channels"), channel).await.ok(201);
        let channel = text(&made["id"]);
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        let dan = server.join(&ann, &id, "dan").await;
        let mut bobs = Phone::new(&bob, &channel).await;
        bobs.join().await;
        bobs.create_group().await;
        let cats = joined(&mut bobs, &mut [], &cat, &channel).await;
        let inside = [device(&bob, json!([])).await, device(&cat, json!([])).await];
        media.set(json!({ (channel.as_str()): inside }));
        let s = Self { server, media, ann, bob, cat, dan, id, everyone, channel, bobs, cats };
        s.wait_for_calls(&[]).await;
        s
    }

    fn path(&self, what: &str) -> String {
        format!("/channels/{}{what}", self.channel)
    }

    fn let_in(&self) -> String {
        self.path(&format!("/call/knocks/{}/let-in", self.dan.id))
    }

    /// Takes these from everyone but Bob and Cat.
    async fn deny(&self, permissions: Value) {
        for person in [&self.bob, &self.cat] {
            let own = self.path(&format!("/overrides/members/{}", person.id));
            self.ann.put(&own, json!({ "allow": permissions })).await.ok(204);
        }
        let path = self.path(&format!("/overrides/{}", self.everyone));
        self.ann.put(&path, json!({ "deny": permissions })).await.ok(204);
    }

    async fn allow_visitors(&self, allow: bool) -> crate::common::Reply {
        self.ann.patch(&self.path(""), json!({ "allows_visitors": allow })).await
    }

    async fn knock(&self, message: &str) -> crate::common::Reply {
        self.dan.put(&self.path("/call/knock"), json!({ "message": message })).await
    }

    /// Bob lets Dan in, and Dan joins the call.
    async fn visit(&mut self) -> Phone {
        self.knock("").await.ok(204);
        self.bob.post(&self.let_in(), Value::Null).await.ok(204);
        let channel = self.channel.clone();
        joined(&mut self.bobs, &mut [&mut self.cats], &self.dan, &channel).await
    }

    /// Dan is out, and the others have new keys that he lacks.
    async fn assert_out(&mut self, dans: &mut Phone) {
        assert_eq!(dans.wait_for("call_ended").await["reason"], "removed");
        self.bobs.commit().await;
        self.cats.follow().await;
        self.bobs.wait_for("call_everyone_ready").await;
        assert_eq!(self.bobs.app.tag(), self.cats.app.tag());
        assert_ne!(self.bobs.app.tag(), dans.app.tag());
        assert!(self.bobs.app.epoch() > dans.app.epoch());
        self.dan.post(&self.path("/call"), Value::Null).await.ok(403);
        dans.join().await;
        assert_eq!(dans.wait_for("call_refused").await["code"], "forbidden");
    }

    /// Waits until Ann, who is in no call, sees Bob, Cat and these people inside. Each comes
    /// with who let them in.
    async fn wait_for_calls(&self, visitors: &[(&Client, &Client)]) {
        let person = json!({ "sharing_screen": false, "muted": false, "being_removed": false,
            "priority": false, "recording": false });
        let mut people = json!({ (self.bob.id.as_str()): person, (self.cat.id.as_str()): person });
        for (visitor, by) in visitors {
            people[&visitor.id] = person.clone();
            people[&visitor.id]["let_in_by"] = json!(by.id);
        }
        let mut live = self.ann.live(json!({})).await;
        let online = [&self.ann, &self.bob, &self.cat, &self.dan];
        let online = if visitors.is_empty() { &online[..3] } else { &online[..] };
        let calls = json!({ (self.channel.as_str()): people });
        live.wait_for_presence(&self.id, online, calls).await;
    }

    async fn logged(&self) -> Vec<Value> {
        let page = self.ann.get(&format!("/servers/{}/log", self.id)).await.ok(200);
        let entries = page["entries"].as_array().unwrap().iter();
        entries.filter(|e| e["action"] == "visitor_let_in").cloned().collect()
    }
}

async fn joined(
    host: &mut Phone,
    others: &mut [&mut Phone],
    person: &Client,
    channel: &str,
) -> Phone {
    let mut phone = Phone::new(person, channel).await;
    phone.join().await;
    host.commit().await;
    for other in &mut *others {
        other.follow().await;
    }
    phone.wait_for_welcome().await;
    host.wait_for("call_everyone_ready").await;
    for other in others {
        other.wait_for("call_everyone_ready").await;
    }
    phone.wait_for("call_everyone_ready").await;
    phone
}

#[sqlx::test]
async fn someone_inside_lets_a_person_into_a_full_channel(db: PgPool) {
    let mut s = Scene::full(db).await;
    let mut dans = s.dan.live(json!({})).await;
    dans.next_of("ready").await;
    s.dan.post(&s.path("/call"), Value::Null).await.ok(409);
    s.knock("Room for one more?").await.ok(204);
    for phone in [&mut s.bobs, &mut s.cats] {
        let heard = phone.wait_for("knock").await;
        let wanted = json!({ "type": "knock", "channel_id": s.channel, "user_id": s.dan.id,
            "user_name": "dan", "username": "dan", "message": "Room for one more?",
            "seconds_left": 120 });
        assert_eq!(heard, wanted);
    }
    s.knock("Hello?").await.ok(409);
    // Only devices in the call see who waits.
    let waiting = s.path("/call/knocks");
    let seen = s.cat.get(&waiting).await.ok(200);
    assert_eq!((seen[0]["user_id"].clone(), seen.as_array().unwrap().len()), (json!(s.dan.id), 1));
    s.dan.get(&waiting).await.ok(409);
    s.ann.get(&waiting).await.ok(409);
    s.ann.post(&s.let_in(), Value::Null).await.ok(409);
    s.dan.post(&s.let_in(), Value::Null).await.ok(409);

    // The first one lets them in, and everyone inside hears who it was.
    s.cat.post(&s.let_in(), Value::Null).await.ok(204);
    s.bob.post(&s.let_in(), Value::Null).await.ok(409);
    let told = dans.next_of("knock_let_in").await;
    assert_eq!((&told["channel_id"], &told["by"]), (&json!(s.channel), &json!(s.cat.id)));
    for phone in [&mut s.bobs, &mut s.cats] {
        let ended = phone.wait_for("knock_ended").await;
        assert_eq!((&ended["user_id"], &ended["by"]), (&json!(s.dan.id), &json!(s.cat.id)));
    }
    assert_eq!(s.cat.get(&waiting).await.ok(200), json!([]));
    s.dan.post(&s.path("/call"), Value::Null).await.ok(200);
    // Their own roles open this channel, so there is nothing to log.
    assert!(s.logged().await.is_empty());
}

#[sqlx::test]
async fn an_app_that_lost_its_connection_asks_where_its_knock_stands(db: PgPool) {
    let mut s = Scene::private(db).await;
    let path = s.path("/call/knock");
    s.dan.get(&path).await.ok(404);
    s.knock("").await.ok(204);
    let mine = s.dan.get(&path).await.ok(200);
    assert_eq!(mine["let_in_by"], Value::Null);
    assert!((100..=120).contains(&mine["seconds_left"].as_u64().unwrap()));
    s.cat.get(&path).await.ok(404);

    s.bob.post(&s.let_in(), Value::Null).await.ok(204);
    let mine = s.dan.get(&path).await.ok(200);
    assert_eq!(mine["let_in_by"], s.bob.id.as_str());
    let channel = s.channel.clone();
    joined(&mut s.bobs, &mut [&mut s.cats], &s.dan, &channel).await;
    s.dan.get(&path).await.ok(404);
}

#[sqlx::test]
async fn a_knock_needs_a_reason_and_can_be_taken_back(db: PgPool) {
    let mut s = Scene::full(db).await;
    let own = s.path("/call/knock");
    s.dan.put(&own, json!({ "message": "x".repeat(101) })).await.ok(400);
    s.knock("").await.ok(204);
    s.bobs.wait_for("knock").await;
    s.dan.delete(&own).await.ok(204);
    assert_eq!(s.bobs.wait_for("knock_ended").await["by"], Value::Null);
    s.bob.post(&s.let_in(), Value::Null).await.ok(409);

    // Bob never hears of a person he blocked, who can't tell.
    s.bob.put(&format!("/me/whispers/blocked/{}", s.dan.id), Value::Null).await.ok(204);
    s.knock("Bob?").await.ok(204);
    assert_eq!(s.cats.wait_for("knock").await["message"], "");
    assert_eq!(s.cats.wait_for("knock").await["message"], "Bob?");
    assert_eq!(s.bob.get(&s.path("/call/knocks")).await.ok(200), json!([]));
    s.bob.post(&s.let_in(), Value::Null).await.ok(409);
    assert_eq!(s.cat.get(&s.path("/call/knocks")).await.ok(200)[0]["message"], "Bob?");
    s.dan.delete(&own).await.ok(204);
    assert_eq!(s.cats.wait_for("knock_ended").await["by"], Value::Null);

    // Bob heard of nothing in between.
    s.bob.delete(&format!("/me/whispers/blocked/{}", s.dan.id)).await.ok(204);
    s.knock("Again").await.ok(204);
    assert_eq!(s.bobs.wait_for("knock").await["message"], "Again");
    s.dan.delete(&own).await.ok(204);
    s.knock("").await.ok(429);

    // A channel with room.
    s.ann.patch(&s.path("/temporary"), json!({ "max_people": 5 })).await.ok(204);
    s.knock("").await.ok(409);
}

#[sqlx::test]
async fn a_private_channel_lets_in_visitors_only_when_it_is_switched_on(db: PgPool) {
    let s = Scene::private(db).await;
    s.allow_visitors(false).await.ok(204);
    s.knock("").await.ok(403);
    s.allow_visitors(true).await.ok(204);
    let details = s.dan.get(&format!("/servers/{}", s.id)).await.ok(200);
    let seen = details["channels"].as_array().unwrap().iter().find(|c| c["id"] == s.channel);
    assert_eq!(seen.unwrap()["allows_visitors"], true);

    // Someone in a timeout or taken out of this call can't knock.
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.dan.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    s.knock("").await.ok(403);
    s.ann.delete(&timeout).await.ok(204);
    let removal = s.path(&format!("/call/members/{}/removal", s.dan.id));
    s.ann.put(&removal, Value::Null).await.ok(204);
    s.knock("").await.ok(403);
    s.ann.delete(&removal).await.ok(204);

    // What may have changed since they knocked counts when they are let in.
    s.knock("").await.ok(204);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    s.bob.post(&s.let_in(), Value::Null).await.ok(409);
    s.ann.delete(&timeout).await.ok(204);
    s.allow_visitors(false).await.ok(204);
    s.bob.post(&s.let_in(), Value::Null).await.ok(409);
    assert!(s.logged().await.is_empty());
    s.dan.post(&s.path("/call"), Value::Null).await.ok(403);
    s.allow_visitors(true).await.ok(204);

    // A channel that they can't see is not there for them.
    s.deny(json!(["view_channel"])).await;
    s.knock("").await.ok(404);
    s.bob.post(&s.let_in(), Value::Null).await.ok(409);
}

#[sqlx::test]
async fn the_switch_takes_the_right_to_change_who_gets_in(db: PgPool) {
    let s = Scene::private(db).await;
    s.allow_visitors(false).await.ok(204);
    let path = s.path("");
    let on = json!({ "allows_visitors": true });
    s.cat.patch(&path, on.clone()).await.ok(403);
    s.ann.give_role(&s.id, &s.cat, json!(["manage_channels"])).await;
    s.cat.patch(&path, on.clone()).await.ok(403);
    let own = s.path(&format!("/overrides/members/{}", s.cat.id));
    let set = async |allow: Value, deny: Value| {
        let body = json!({ "allow": allow, "deny": deny, "knows_parts": true });
        s.ann.put(&own, body).await.ok(204);
    };
    // Nobody hands out what they lack. Turning it off takes less.
    set(json!(["change_channel_permissions"]), json!(["connect"])).await;
    s.cat.patch(&path, on.clone()).await.ok(403);
    s.allow_visitors(true).await.ok(204);
    s.cat.patch(&path, json!({ "allows_visitors": false })).await.ok(204);
    set(json!(["change_channel_permissions", "connect"]), json!([])).await;
    s.cat.patch(&path, on.clone()).await.ok(204);

    let (_, words) = s.ann.create_server().await;
    s.ann.patch(&format!("/channels/{words}"), on).await.ok(400);
}

#[sqlx::test]
async fn a_visit_is_for_the_call_and_opens_nothing_else(db: PgPool) {
    let mut s = Scene::private(db).await;
    let mut dans = s.visit().await;
    assert_eq!(s.bobs.app.tag(), dans.app.tag());
    let entry = s.logged().await.pop().unwrap();
    assert_eq!((&entry["actor_id"], &entry["user_id"]), (&json!(s.bob.id), &json!(s.dan.id)));
    assert_eq!(entry["channel_id"], json!(s.channel));

    let call = s.dan.post(&s.path("/call"), Value::Null).await.ok(200);
    assert_eq!(claims(&call)["video"]["canPublishSources"], json!(["microphone", "camera"]));
    let mut devices = Vec::new();
    for person in [&s.bob, &s.cat, &s.dan] {
        devices.push(device(person, json!([])).await);
    }
    devices[2]["permission"]["can_publish_sources"] = json!(["MICROPHONE", "CAMERA"]);
    s.media.set(json!({ (s.channel.as_str()): devices }));
    s.wait_for_calls(&[(&s.dan, &s.bob)]).await;
    // Longer than it takes the server to look around.
    tokio::time::sleep(Duration::from_millis(2500)).await;
    s.media.wait_for(&s.channel, &devices.iter().collect::<Vec<_>>()).await;

    for path in ["/share", "/whisper", "/watch"] {
        s.dan.post(&s.path(path), json!({})).await.ok(403);
    }
    // A visitor can't open the door for the next one.
    s.dan.get(&s.path("/call/knocks")).await.ok(403);
    let eve = s.server.join(&s.ann, &s.id, "eve").await;
    eve.put(&s.path("/call/knock"), json!({})).await.ok(204);
    let let_in = s.path(&format!("/call/knocks/{}/let-in", eve.id));
    s.dan.post(&let_in, Value::Null).await.ok(403);
    eve.delete(&s.path("/call/knock")).await.ok(204);
    eve.post(&s.path("/call"), Value::Null).await.ok(403);

    // It ends with leaving, and coming back takes another knock.
    dans.leave().await;
    s.bobs.commit().await;
    s.dan.post(&s.path("/call"), Value::Null).await.ok(403);
    dans.join().await;
    assert_eq!(dans.wait_for("call_refused").await["code"], "forbidden");
    s.media.wait_for(&s.channel, &[&devices[0], &devices[1]]).await;
}

#[sqlx::test]
async fn switching_it_off_ends_every_visit_and_changes_the_keys(db: PgPool) {
    let mut s = Scene::private(db).await;
    let mut dans = s.visit().await;
    s.ann.patch(&s.path("?dry_run=true"), json!({ "allows_visitors": false })).await.ok(200);
    s.dan.post(&s.path("/call"), Value::Null).await.ok(200);
    s.allow_visitors(false).await.ok(204);
    // Switching it back on at once saves nobody.
    s.allow_visitors(true).await.ok(204);
    s.assert_out(&mut dans).await;
}

#[sqlx::test]
async fn a_timeout_ends_a_visit_and_changes_the_keys(db: PgPool) {
    let mut s = Scene::private(db).await;
    let mut dans = s.visit().await;
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.dan.id);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    s.assert_out(&mut dans).await;
    // The end of the timeout does not bring the visit back.
    s.ann.delete(&timeout).await.ok(204);
    s.dan.post(&s.path("/call"), Value::Null).await.ok(403);
}

#[sqlx::test]
async fn a_visit_that_was_ended_never_comes_back(db: PgPool) {
    let mut s = Scene::private(db).await;
    let look_around = || tokio::time::sleep(Duration::from_millis(2500));
    let timeout = format!("/servers/{}/timeouts/{}", s.id, s.dan.id);
    // On his way in.
    s.knock("").await.ok(204);
    s.bob.post(&s.let_in(), Value::Null).await.ok(204);
    s.dan.post(&s.path("/call"), Value::Null).await.ok(200);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    look_around().await;
    s.ann.delete(&timeout).await.ok(204);
    s.dan.post(&s.path("/call"), Value::Null).await.ok(403);

    // While his connection is lost.
    let mut dans = s.visit().await;
    dans.live = s.cat.live(json!({})).await;
    look_around().await;
    s.dan.post(&s.path("/call"), Value::Null).await.ok(200);
    s.ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    s.bobs.commit().await;
    s.cats.follow().await;
    assert_ne!(s.bobs.app.tag(), dans.app.tag());
    s.ann.delete(&timeout).await.ok(204);
    dans.live = s.dan.live(json!({})).await;
    dans.resume().await;
    assert_eq!(dans.wait_for("call_ended").await["reason"], "removed");
    s.dan.post(&s.path("/call"), Value::Null).await.ok(403);
}

#[sqlx::test]
async fn being_taken_out_ends_a_visit_and_changes_the_keys(db: PgPool) {
    let mut s = Scene::private(db).await;
    let mut dans = s.visit().await;
    let removal = s.path(&format!("/call/members/{}/removal", s.dan.id));
    s.ann.put(&removal, Value::Null).await.ok(204);
    s.assert_out(&mut dans).await;
    s.ann.delete(&removal).await.ok(204);
    s.dan.post(&s.path("/call"), Value::Null).await.ok(403);
}

#[sqlx::test]
async fn a_visit_ends_with_the_right_to_see_the_channel(db: PgPool) {
    let mut s = Scene::private(db).await;
    let mut dans = s.visit().await;
    let own = s.path(&format!("/overrides/members/{}", s.dan.id));
    s.ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
    assert_eq!(dans.wait_for("call_ended").await["reason"], "removed");
    s.bobs.commit().await;
    s.cats.follow().await;
    s.bobs.wait_for("call_everyone_ready").await;
    assert_ne!(s.bobs.app.tag(), dans.app.tag());
}

#[sqlx::test]
async fn a_visitor_does_not_stay_alone_for_long(db: PgPool) {
    let mut s = Scene::private(db).await;
    let mut dans = s.visit().await;
    s.cats.leave().await;
    s.bobs.commit().await;
    dans.follow().await;
    s.bobs.wait_for("call_everyone_ready").await;
    dans.wait_for("call_everyone_ready").await;
    s.bobs.leave().await;
    dans.commit().await;
    let left = std::time::Instant::now();
    tokio::time::sleep(Duration::from_secs(25)).await;
    s.dan.post(&s.path("/call"), Value::Null).await.ok(200);
    let ended = tokio::time::timeout(Duration::from_secs(10), async {
        loop {
            let message = dans.live.next().await;
            if message["type"] == "call_ended" {
                return message;
            }
        }
    });
    assert_eq!(ended.await.unwrap()["reason"], "removed");
    assert!(left.elapsed() >= Duration::from_secs(29));
    s.dan.post(&s.path("/call"), Value::Null).await.ok(403);
}

#[sqlx::test]
async fn a_restart_ends_visits(db: PgPool) {
    let mut s = Scene::private(db.clone()).await;
    let mut dans = s.visit().await;
    s.server.stop().await;
    let server = TestServer::start(db).await;
    let dan = s.dan.on(&server);
    dans.live = dan.live(json!({})).await;
    dans.resume().await;
    assert_eq!(dans.wait_for("call_ended").await["reason"], "removed");
}

/// Someone who came with a guest pass belongs there no more than a visitor does.
#[sqlx::test]
async fn a_guest_is_no_host(db: PgPool) {
    let mut s = Scene::private(db).await;
    let mut dans = s.visit().await;
    let pass = s.ann.post(&s.path("/guest-passes"), json!({})).await.ok(201);
    let gus = guests::join(&s.server, &text(&pass["code"]), "Gus").await.ok(201);
    let gus = Guest::new(&s.server, &gus);
    let mut gust = Phone::on(gus.identity.clone(), gus.live().await, &s.channel);
    gust.join().await;
    s.bobs.commit().await;
    s.cats.follow().await;
    dans.follow().await;
    gust.wait_for_welcome().await;
    for phone in [&mut s.bobs, &mut s.cats, &mut dans, &mut gust] {
        phone.wait_for("call_everyone_ready").await;
    }

    let own = s.path("/call/knock");
    gus.client.put(&own, json!({})).await.ok(401);
    gus.client.get(&s.path("/call/knocks")).await.ok(401);
    gus.client.post(&s.let_in(), Value::Null).await.ok(401);

    s.cats.leave().await;
    s.bobs.commit().await;
    dans.follow().await;
    gust.follow().await;
    for phone in [&mut s.bobs, &mut dans, &mut gust] {
        phone.wait_for("call_everyone_ready").await;
    }
    s.bobs.leave().await;
    let ended = tokio::time::timeout(Duration::from_secs(40), dans.wait_for("call_ended"));
    let ended = ended.await.expect("the guest did not keep the visit going");
    assert_eq!(ended["reason"], "removed");
}

/// Everyone in the call reads the words of a knock.
#[sqlx::test]
async fn a_lockdown_takes_the_words_of_a_knock_and_not_the_knock(db: PgPool) {
    let mut s = Scene::private(db).await;
    let lockdown = json!({ "minutes": 60, "read_only": true });
    s.ann.post(&format!("/servers/{}/lockdown", s.id), lockdown).await.ok(201);
    let refused = s.knock("spam").await.ok(403);
    assert_eq!(refused["error"]["code"], "read_only");
    s.visit().await;
}
