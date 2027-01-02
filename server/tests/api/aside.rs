//! Stepping aside. The rules without a database are also tested in `src/aside.rs`.

use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, Reply, TestServer, text},
    keys::Phone,
    presence::{Media, device},
};

/// Ann owns the server and is in no call. Bob, Cat and Dan are in one.
struct Scene {
    _server: TestServer,
    media: Media,
    ann: Client,
    bob: Client,
    cat: Client,
    dan: Client,
    everyone: String,
    channel: String,
    bobs: Phone,
    cats: Phone,
    dans: Phone,
}

impl Scene {
    async fn new(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let details = ann.get(&format!("/servers/{id}")).await.ok(200);
        let everyone = text(&details["roles"][0]["id"]);
        let lounge = json!({ "name": "Lounge", "kind": "voice" });
        let made = ann.post(&format!("/servers/{id}/channels"), lounge).await.ok(201);
        let channel = text(&made["id"]);
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        let dan = server.join(&ann, &id, "dan").await;
        let allow = json!({ "allow": ["whisper"] });
        let path = format!("/channels/{channel}/overrides/{everyone}");
        ann.put(&path, allow).await.ok(204);

        let mut bobs = Phone::new(&bob, &channel).await;
        bobs.join().await;
        bobs.create_group().await;
        let mut cats = Phone::new(&cat, &channel).await;
        cats.join().await;
        bobs.commit().await;
        cats.wait_for_welcome().await;
        for phone in [&mut bobs, &mut cats] {
            phone.hear_of("call_everyone_ready").await;
        }
        let mut dans = Phone::new(&dan, &channel).await;
        dans.join().await;
        bobs.commit().await;
        cats.follow().await;
        dans.wait_for_welcome().await;
        for phone in [&mut bobs, &mut cats, &mut dans] {
            phone.hear_of("call_everyone_ready").await;
        }
        let mut inside = Vec::new();
        for person in [&bob, &cat, &dan] {
            inside.push(device(person, json!([])).await);
        }
        media.set(json!({ (channel.as_str()): inside }));
        Self { _server: server, media, ann, bob, cat, dan, everyone, channel, bobs, cats, dans }
    }

    fn path(&self, what: &str) -> String {
        format!("/channels/{}/call/aside{what}", self.channel)
    }

    async fn ask(&self, by: &Client, people: &[&Client]) -> Reply {
        let people: Vec<&str> = people.iter().map(|person| person.id.as_str()).collect();
        by.post(&self.path(""), json!({ "people": people })).await
    }

    async fn answer(&self, who: &Client, id: &Value, yes: bool) -> Reply {
        let id = id.as_str().unwrap();
        who.post(&self.path(&format!("/{id}/answer")), json!({ "yes": yes })).await
    }

    async fn come_back(&self, who: &Client) {
        who.delete(&self.path("")).await.ok(204);
    }

    /// Who the others see aside.
    async fn wait_until_aside(&self, people: &[&Client]) {
        let mut wanted: Vec<&str> = people.iter().map(|person| person.id.as_str()).collect();
        wanted.sort_unstable();
        let mut live = self.ann.live(json!({})).await;
        let look = async {
            loop {
                let news = live.next_presence().await;
                let calls = &news["calls"][&self.channel];
                let Some(calls) = calls.as_object() else { continue };
                let aside = calls.iter().filter(|(_, person)| person["aside"] == true);
                if aside.map(|(id, _)| id.as_str()).collect::<Vec<_>>() == wanted {
                    return;
                }
            }
        };
        tokio::time::timeout(Duration::from_secs(10), look).await.expect("nobody saw that");
    }
}

fn sorted(people: &[&Client]) -> Value {
    let mut ids: Vec<&str> = people.iter().map(|person| person.id.as_str()).collect();
    ids.sort_unstable();
    json!(ids)
}

/// The first news after which the person is in a corner with just these, themselves included.
async fn wait_until_with(phone: &mut Phone, people: &[&Client]) -> Value {
    loop {
        let news = phone.wait_for("aside").await;
        if news["mine"]["inside"] == sorted(people) {
            return news;
        }
    }
}

#[sqlx::test]
async fn those_who_say_yes_step_aside_and_everyone_sees_it(db: PgPool) {
    let mut s = Scene::new(db).await;
    let asked = s.ask(&s.bob, &[&s.cat, &s.dan]).await.ok(201);
    assert_eq!(asked["not_asked"], json!([]));
    let id = asked["id"].clone();
    let news = s.cats.wait_for("aside").await;
    assert_eq!((&news["channel_id"], &news["mine"]), (&json!(s.channel), &Value::Null));
    let question = &news["asks"][0];
    assert_eq!((&question["id"], &question["by"]), (&id, &json!(s.bob.id)));
    assert_eq!(question["people"], sorted(&[&s.bob, &s.cat, &s.dan]));
    assert!((50..=60).contains(&question["seconds_left"].as_u64().unwrap()));
    // Nobody is aside before someone says yes.
    s.wait_until_aside(&[]).await;

    s.answer(&s.cat, &id, true).await.ok(204);
    let news = wait_until_with(&mut s.bobs, &[&s.bob, &s.cat]).await;
    assert_eq!(news["mine"]["waiting"], sorted(&[&s.dan]));
    let news = wait_until_with(&mut s.cats, &[&s.bob, &s.cat]).await;
    assert_eq!(news["asks"], json!([]));
    s.wait_until_aside(&[&s.bob, &s.cat]).await;

    s.answer(&s.dan, &id, true).await.ok(204);
    for phone in [&mut s.bobs, &mut s.cats, &mut s.dans] {
        let news = wait_until_with(phone, &[&s.bob, &s.cat, &s.dan]).await;
        assert_eq!(news["mine"]["waiting"], json!([]));
    }

    // The one who asked can go back, and the others stay.
    s.come_back(&s.bob).await;
    wait_until_with(&mut s.cats, &[&s.cat, &s.dan]).await;
    s.wait_until_aside(&[&s.cat, &s.dan]).await;
    // The last one is told that nobody else is left.
    s.come_back(&s.cat).await;
    let ended = s.dans.wait_for("aside_ended").await;
    assert_eq!((&ended["id"], &ended["reason"]), (&id, &json!("alone")));
    assert_eq!(s.dans.wait_for("aside").await["mine"], Value::Null);
    s.wait_until_aside(&[]).await;
}

#[sqlx::test]
async fn nobody_steps_aside_without_a_yes(db: PgPool) {
    let mut s = Scene::new(db).await;
    let id = s.ask(&s.bob, &[&s.cat, &s.dan]).await.ok(201)["id"].clone();
    s.answer(&s.cat, &id, false).await.ok(204);
    // Once is enough, and a question is only for those who were asked.
    s.answer(&s.cat, &id, true).await.ok(409);
    s.answer(&s.bob, &id, true).await.ok(409);
    s.answer(&s.dan, &id, false).await.ok(204);
    assert_eq!(s.bobs.wait_for("aside_ended").await["reason"], "nobody_came");
    s.answer(&s.dan, &id, true).await.ok(409);

    // Taking it back takes the question away.
    let id = s.ask(&s.bob, &[&s.dan]).await.ok(201)["id"].clone();
    s.ask(&s.bob, &[&s.cat]).await.ok(409);
    s.come_back(&s.bob).await;
    s.answer(&s.dan, &id, true).await.ok(409);
    assert_eq!(s.dan.get(&s.path("")).await.ok(200), json!({ "mine": null, "asks": [] }));
}

#[sqlx::test]
async fn one_who_is_aside_answers_nobody_else(db: PgPool) {
    let s = Scene::new(db).await;
    let bobs = s.ask(&s.bob, &[&s.cat]).await.ok(201)["id"].clone();
    let dans = s.ask(&s.dan, &[&s.cat]).await.ok(201)["id"].clone();
    assert_eq!(s.cat.get(&s.path("")).await.ok(200)["asks"].as_array().unwrap().len(), 2);
    s.answer(&s.cat, &bobs, true).await.ok(204);
    // That was a no to the other one.
    s.answer(&s.cat, &dans, true).await.ok(409);
    assert_eq!(s.dan.get(&s.path("")).await.ok(200)["mine"], Value::Null);
    // Someone who is aside can be asked when they are back.
    let asked = s.ask(&s.dan, &[&s.cat]).await;
    asked.ok(409);
    s.ask(&s.cat, &[&s.dan]).await.ok(409);
}

#[sqlx::test]
async fn it_takes_the_right_to_whisper_and_someone_who_can_be_asked(db: PgPool) {
    let s = Scene::new(db).await;
    s.ask(&s.ann, &[&s.bob]).await.ok(409);
    s.ask(&s.bob, &[]).await.ok(400);
    s.ask(&s.bob, &[&s.bob]).await.ok(400);
    // Everyone who can't be asked gives the same answer, whatever the reason.
    s.ask(&s.bob, &[&s.ann]).await.ok(409);
    let whispers = |on: bool| json!({ "on": on });
    s.cat.put("/me/whispers", whispers(false)).await.ok(204);
    let refused = s.ask(&s.bob, &[&s.cat]).await.ok(409);
    s.cat.put("/me/whispers", whispers(true)).await.ok(204);
    let block = format!("/me/whispers/blocked/{}", s.bob.id);
    s.cat.put(&block, Value::Null).await.ok(204);
    assert_eq!(s.ask(&s.bob, &[&s.cat]).await.ok(409), refused);
    // Dan can still come, and hears nothing of Cat.
    let asked = s.ask(&s.bob, &[&s.cat, &s.dan]).await.ok(201);
    assert_eq!(asked["not_asked"], sorted(&[&s.cat]));
    let seen = s.dan.get(&s.path("")).await.ok(200);
    assert_eq!(seen["asks"][0]["people"], sorted(&[&s.bob, &s.dan]));
    s.come_back(&s.bob).await;
    s.cat.delete(&block).await.ok(204);

    // Two who don't get along are not asked together.
    s.dan.put(&format!("/me/whispers/blocked/{}", s.cat.id), Value::Null).await.ok(204);
    let asked = s.ask(&s.bob, &[&s.cat, &s.dan]).await.ok(201);
    assert_eq!(asked["not_asked"], sorted(&[&s.dan]));
    s.come_back(&s.bob).await;

    let mute = format!("/channels/{}/call/members/{}/mute", s.channel, s.bob.id);
    s.ann.put(&mute, Value::Null).await.ok(204);
    s.ask(&s.bob, &[&s.cat]).await.ok(403);
    s.ann.delete(&mute).await.ok(204);
    let path = format!("/channels/{}/overrides/{}", s.channel, s.everyone);
    s.ann.put(&path, json!({ "deny": ["whisper"] })).await.ok(204);
    s.ask(&s.bob, &[&s.cat]).await.ok(403);
}

#[sqlx::test]
async fn someone_who_may_not_any_more_is_taken_out_and_told(db: PgPool) {
    let mut s = Scene::new(db).await;
    let id = s.ask(&s.bob, &[&s.cat, &s.dan]).await.ok(201)["id"].clone();
    s.answer(&s.cat, &id, true).await.ok(204);
    s.answer(&s.dan, &id, true).await.ok(204);
    wait_until_with(&mut s.cats, &[&s.bob, &s.cat, &s.dan]).await;
    let mute = format!("/channels/{}/call/members/{}/mute", s.channel, s.bob.id);
    s.ann.put(&mute, Value::Null).await.ok(204);
    assert_eq!(s.bobs.wait_for("aside_ended").await["reason"], "removed");
    wait_until_with(&mut s.cats, &[&s.cat, &s.dan]).await;

    // Whoever blocks someone in there goes, so that the other one learns nothing.
    s.cat.put(&format!("/me/whispers/blocked/{}", s.dan.id), Value::Null).await.ok(204);
    assert_eq!(s.cats.wait_for("aside_ended").await["reason"], "removed");
    assert_eq!(s.dans.wait_for("aside_ended").await["reason"], "alone");
}

#[sqlx::test]
async fn leaving_the_call_ends_it_for_that_person(db: PgPool) {
    let mut s = Scene::new(db).await;
    let id = s.ask(&s.bob, &[&s.cat]).await.ok(201)["id"].clone();
    s.answer(&s.cat, &id, true).await.ok(204);
    wait_until_with(&mut s.bobs, &[&s.bob, &s.cat]).await;
    s.cats.leave().await;
    assert_eq!(s.bobs.wait_for("aside_ended").await["reason"], "alone");
    s.media.set(json!({ (s.channel.as_str()): [device(&s.bob, json!([])).await] }));
    s.wait_until_aside(&[]).await;
}
