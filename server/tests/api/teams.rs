//! Splitting a voice channel into teams and bringing everyone back. When the channels go is
//! also tested in `src/temporary.rs`.

use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, Live, TestServer, text},
    keys::Phone,
    presence::{Media, device},
};

struct Scene {
    server: TestServer,
    media: Media,
    url: String,
    id: String,
    lounge: String,
    /// The owner.
    ann: Client,
    /// May move people.
    max: Client,
    bob: Client,
    cat: Client,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let lounge = ann.voice_channel(&id).await;
        let max = server.join(&ann, &id, "max").await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        ann.give_role(&id, &max, json!(["move_members", "view_log"])).await;
        Self { server, media, url, id, lounge, ann, max, bob, cat }
    }

    fn path(&self, more: &str) -> String {
        format!("/channels/{}/teams{more}", self.lounge)
    }

    /// Max splits the lounge with Bob in one team and Cat in the other.
    async fn split(&self) -> (Value, String, String) {
        let done = self.max.post(&self.path(""), two_teams(&[&self.bob], &[&self.cat])).await;
        let done = done.ok(200);
        (done["people"].clone(), text(&done["teams"][0]), text(&done["teams"][1]))
    }

    async fn channels(&self, who: &Client) -> Vec<Value> {
        let details = who.get(&format!("/servers/{}", self.id)).await.ok(200);
        // Apps rely on this order too.
        details["channels"].as_array().unwrap().clone()
    }

    async fn everyone(&self) -> String {
        let details = self.ann.get(&format!("/servers/{}", self.id)).await.ok(200);
        let roles = details["roles"].as_array().unwrap();
        text(&roles.iter().find(|role| role["position"] == 0).unwrap()["id"])
    }

    /// What this person's app is told about the split, once `is_right` agrees.
    async fn wait_for_split(&self, who: &Client, is_right: impl Fn(&Value) -> bool) -> Value {
        wait(&mut who.live(json!({})).await, |now| is_right(&now["splits"][&self.lounge])).await
            ["splits"][&self.lounge]
            .clone()
    }

    async fn logged(&self) -> Vec<(String, Value)> {
        let page = self.max.get(&format!("/servers/{}/log", self.id)).await.ok(200);
        let entries = page["entries"].as_array().unwrap().iter().rev();
        let about = entries.map(|e| (text(&e["action"]), e["user_id"].clone()));
        about.filter(|entry| entry.0.starts_with("member_moved")).collect()
    }
}

async fn wait(live: &mut Live, is_right: impl Fn(&Value) -> bool) -> Value {
    for _ in 0..20 {
        let now = live.next_presence().await;
        if is_right(&now) {
            return now;
        }
    }
    panic!("it never came");
}

fn two_teams(first: &[&Client], second: &[&Client]) -> Value {
    let ids = |people: &[&Client]| people.iter().map(|p| p.id.clone()).collect::<Vec<_>>();
    json!({ "teams": [
        { "name": "Team 1", "people": ids(first) },
        { "name": "Team 2", "people": ids(second) },
    ] })
}

fn result(who: &Client, result: &str) -> Value {
    json!({ "user_id": who.id, "result": result })
}

#[sqlx::test]
async fn a_call_is_split_and_comes_back_together(db: PgPool) {
    let mut s = Scene::start(db).await;
    // One more below it.
    let group =
        s.channels(&s.ann).await.iter().find(|c| c["id"] == json!(s.lounge)).unwrap()["group_id"]
            .clone();
    let den = json!({ "name": "Den", "kind": "voice", "group_id": group });
    s.ann.post(&format!("/servers/{}/channels", s.id), den).await.ok(201);
    let maxs = device(&s.max, json!([])).await;
    let bobs = device(&s.bob, json!([])).await;
    let cats = device(&s.cat, json!([])).await;
    s.media.set(json!({ (s.lounge.as_str()): [maxs, bobs, cats] }));
    let call = s.bob.post(&format!("/channels/{}/call", s.lounge), Value::Null).await.ok(200);
    assert_eq!(call["has_teams"], true);
    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;

    // Max plays too, which takes no permission over himself.
    let teams = two_teams(&[&s.bob, &s.max], &[&s.cat]);
    let done = s.max.post(&s.path(""), teams).await.ok(200);
    let moved = json!([result(&s.bob, "moved"), result(&s.max, "moved"), result(&s.cat, "moved")]);
    assert_eq!(done["people"], moved);
    let (one, two) = (text(&done["teams"][0]), text(&done["teams"][1]));
    s.media.wait_for(&s.lounge, &[]).await;
    let news = live.next_of("call_moved").await;
    assert_eq!((&news["channel_id"], &news["by"]), (&json!(s.lounge), &json!(s.max.id)));
    assert_eq!(news["to_channel_id"], json!(one));
    // Their channels stand right below the one that was split.
    let channels = s.channels(&s.bob).await;
    let at = channels.iter().position(|c| c["id"] == json!(s.lounge)).unwrap();
    for (channel, (id, name)) in channels[at + 1..].iter().zip([(&one, "Team 1"), (&two, "Team 2")])
    {
        assert_eq!((&channel["id"], &channel["name"]), (&json!(id), &json!(name)));
        let temporary = json!({ "made_by": null, "max_people": null, "split_from": s.lounge });
        assert_eq!(channel["temporary"], temporary);
    }
    let split = s.wait_for_split(&s.bob, |split| !split.is_null()).await;
    assert_eq!(split, json!({ "teams": [one, two], "is_ending": false }));

    // It is all still known after a restart. Cat has gone home, and Ann walked in.
    s.server.stop().await;
    let db = s.server.db.clone();
    s.server = TestServer::start_with_media(db, &s.url).await;
    for who in [&mut s.ann, &mut s.max, &mut s.bob, &mut s.cat] {
        *who = who.on(&s.server);
    }
    let anns = device(&s.ann, json!([])).await;
    s.media
        .set(json!({ (s.lounge.as_str()): [], (one.as_str()): [maxs, bobs], (two.as_str()): [] }));
    s.bob.post(&s.path("/end"), Value::Null).await.ok(403);
    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;
    let back = s.max.post(&s.path("/end"), Value::Null).await.ok(200);
    let result_of = |who: &Client| {
        let people = back.as_array().unwrap();
        people.iter().find(|p| p["user_id"] == json!(who.id)).unwrap()["result"].clone()
    };
    assert_eq!([result_of(&s.bob), result_of(&s.max)], ["moved", "moved"]);
    assert_eq!(result_of(&s.cat), "elsewhere");
    s.media.wait_for(&one, &[]).await;
    assert_eq!(live.next_of("call_moved").await["to_channel_id"], json!(s.lounge));
    s.media.set(json!({ (s.lounge.as_str()): [maxs, bobs, anns] }));
    // What was last sent to everyone may be from a second ago.
    s.wait_for_split(&s.bob, |split| split["is_ending"] == true).await;
    // The channels are gone soon after, and not only after 5 minutes.
    let mut left = 0;
    for _ in 0..100 {
        left = s.channels(&s.bob).await.iter().filter(|c| !c["temporary"].is_null()).count();
        if left == 0 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
    assert_eq!(left, 0);
    s.max.post(&s.path("/end"), Value::Null).await.ok(409);

    // Nobody is logged as moving themselves.
    let logged = s.logged().await;
    let about = |who: &Client| {
        logged.iter().filter(|e| e.1 == json!(who.id)).map(|e| e.0.clone()).collect::<Vec<_>>()
    };
    let there = ["member_moved_out", "member_moved_in"];
    assert_eq!(about(&s.bob), [there, there].concat());
    assert_eq!(about(&s.cat), there);
    assert!(about(&s.max).is_empty());
}

#[sqlx::test]
async fn splitting_takes_the_right_to_move_people_on_both_sides(db: PgPool) {
    let s = Scene::start(db).await;
    let all = [device(&s.max, json!([])).await, device(&s.bob, json!([])).await];
    let cats = device(&s.cat, json!([])).await;
    s.media.set(json!({ (s.lounge.as_str()): [all[0], all[1], cats] }));
    let teams = two_teams(&[&s.bob], &[&s.cat]);
    s.bob.post(&s.path(""), teams.clone()).await.ok(403);
    s.server.admin("eve").await.post(&s.path(""), teams.clone()).await.ok(404);

    // What does not add up changes nothing.
    let missing = Uuid::now_v7();
    for (status, wrong) in [
        (400, two_teams(&[&s.bob], &[])),
        (400, two_teams(&[&s.bob], &[&s.bob])),
        (400, json!({ "teams": [{ "name": "One", "people": [s.bob.id] }] })),
        (
            400,
            json!({ "teams": [{ "people": [s.bob.id] }, { "name": "2", "people": [s.cat.id] }] }),
        ),
        (404, json!({ "teams": [{ "channel_id": missing, "people": [s.bob.id] }] })),
    ] {
        s.max.post(&s.path(""), wrong).await.ok(status);
    }
    s.media.fail();
    s.max.post(&s.path(""), teams.clone()).await.ok(503);
    s.media.set(json!({ (s.lounge.as_str()): [all[0], all[1], cats] }));
    assert!(s.channels(&s.ann).await.iter().all(|c| c["temporary"].is_null()));
    assert!(s.logged().await.is_empty());

    let (_, one, _) = s.split().await;
    // A team can't be split again.
    let deeper = format!("/channels/{one}/teams");
    s.max.post(&deeper, two_teams(&[&s.bob], &[&s.cat])).await.ok(409);
    // Its permissions are normally those of the lounge, so this writes to the database.
    s.server.allow_changes_without_event("overrides").await;
    sqlx::query(
        "INSERT INTO overrides (server_id, channel_id, user_id, allow, deny)
         SELECT server_id, id, $2, 0, $3 FROM channels WHERE id = $1",
    )
    .bind(one.parse::<Uuid>().unwrap())
    .bind(s.max.id.parse::<Uuid>().unwrap())
    .bind(1_i64 << 15)
    .execute(&s.server.db)
    .await
    .unwrap();
    s.max.post(&s.path("/end"), Value::Null).await.ok(403);
}

#[sqlx::test]
async fn whoever_shares_or_ranks_higher_is_asked_first(db: PgPool) {
    let s = Scene::start(db).await;
    let anns = device(&s.ann, json!([])).await;
    let bobs = device(&s.bob, json!([{ "source": "SCREEN_SHARE" }])).await;
    let cats = device(&s.cat, json!([{ "source": "CAMERA" }])).await;
    s.media.set(json!({ (s.lounge.as_str()): [anns, bobs, cats] }));
    let teams = two_teams(&[&s.bob, &s.ann], &[&s.cat]);
    let done = s.max.post(&s.path(""), teams).await.ok(200);
    let asked = json!([result(&s.bob, "asked"), result(&s.ann, "asked"), result(&s.cat, "moved")]);
    assert_eq!(done["people"], asked);
    let one = text(&done["teams"][0]);
    s.media.wait_for(&s.lounge, &[&anns, &bobs]).await;

    // Each of them hears the question, and only who may move people learns who is waiting.
    let question = json!({ "to_channel_id": one, "by": s.max.id });
    let split = s.wait_for_split(&s.bob, |split| !split.is_null()).await;
    assert_eq!((&split["question"], &split["waiting"]), (&question, &Value::Null));
    let split = s.wait_for_split(&s.max, |split| !split.is_null()).await;
    let mut both = [s.bob.id.clone(), s.ann.id.clone()];
    both.sort();
    assert_eq!((&split["question"], &split["waiting"]), (&Value::Null, &json!(both)));

    // Cat was asked nothing.
    s.cat.post(&s.path("/answer"), json!({ "go": true })).await.ok(409);
    s.ann.post(&s.path("/answer"), json!({ "go": false })).await.ok(204);
    s.ann.post(&s.path("/answer"), json!({ "go": true })).await.ok(409);
    let split = s.wait_for_split(&s.max, |split| split["waiting"] == json!([s.bob.id])).await;
    assert_eq!(split["is_ending"], false);
    let mut live = s.bob.live(json!({})).await;
    live.next_of("ready").await;
    s.bob.post(&s.path("/answer"), json!({ "go": true })).await.ok(204);
    let news = live.next_of("call_moved").await;
    assert_eq!((&news["to_channel_id"], &news["by"]), (&json!(one), &json!(s.max.id)));
    s.media.wait_for(&s.lounge, &[&anns]).await;
    s.wait_for_split(&s.max, |split| split["waiting"].is_null()).await;

    // Bob shares in his team's channel, so he is asked again before he is brought back. An
    // answer that comes too late counts for nothing.
    s.media.set(json!({ (s.lounge.as_str()): [anns], (one.as_str()): [bobs] }));
    let back = s.max.post(&s.path("/end"), Value::Null).await.ok(200);
    assert!(back.as_array().unwrap().contains(&result(&s.bob, "asked")));
    let split = s.wait_for_split(&s.bob, |split| !split["question"].is_null()).await;
    assert_eq!(split["question"]["to_channel_id"], json!(s.lounge));
    sqlx::query("UPDATE team_people SET asked_until = now() WHERE asked_until IS NOT NULL")
        .execute(&s.server.db)
        .await
        .unwrap();
    s.wait_for_split(&s.bob, |split| split["question"].is_null()).await;
    s.bob.post(&s.path("/answer"), json!({ "go": true })).await.ok(409);
    s.media.wait_for(&one, &[&bobs]).await;
}

#[sqlx::test]
async fn people_can_be_shuffled_again_while_the_call_is_split(db: PgPool) {
    let s = Scene::start(db).await;
    let maxs = device(&s.max, json!([])).await;
    let bobs = device(&s.bob, json!([])).await;
    let cats = device(&s.cat, json!([])).await;
    s.media.set(json!({ (s.lounge.as_str()): [maxs, bobs, cats] }));
    let (_, one, two) = s.split().await;
    s.media.set(json!({
        (s.lounge.as_str()): [maxs], (one.as_str()): [bobs], (two.as_str()): [cats],
    }));
    let teams = json!({ "teams": [
        { "channel_id": one, "people": [s.cat.id, s.ann.id] },
        { "channel_id": two, "people": [s.max.id] },
    ] });
    let done = s.max.post(&s.path(""), teams).await.ok(200);
    assert_eq!(done["teams"], json!([one, two]));
    let people = [result(&s.cat, "moved"), result(&s.ann, "elsewhere"), result(&s.max, "moved")];
    assert_eq!(done["people"], json!(people));
    s.media.wait_for(&two, &[]).await;
    s.media.wait_for(&one, &[&bobs]).await;
    s.media.set(json!({ (one.as_str()): [bobs, cats], (two.as_str()): [maxs] }));
    let teams = json!({ "teams": [{ "channel_id": one, "people": [s.bob.id] }] });
    let done = s.max.post(&s.path(""), teams).await.ok(200);
    assert_eq!(done["people"], json!([result(&s.bob, "there")]));

    // Who is muted in the first channel by now is muted in the teams from the next split on.
    let mute = format!("/channels/{}/call/members/{}/mute", s.lounge, s.bob.id);
    s.ann.put(&mute, Value::Null).await.ok(204);
    let teams = json!({ "teams": [{ "channel_id": two, "people": [s.bob.id] }] });
    s.max.post(&s.path(""), teams).await.ok(200);
    let seen = s.channels(&s.bob).await;
    let seen = seen.iter().find(|c| c["id"] == json!(two)).unwrap();
    assert_eq!(seen["muted"], true);
}

#[sqlx::test]
async fn a_team_lets_in_nobody_whom_the_channel_keeps_out(db: PgPool) {
    let s = Scene::start(db).await;
    let everyone = s.everyone().await;
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    let own = |who: &str| format!("/channels/{}/overrides/{who}", s.lounge);
    for who in [&s.max, &s.bob, &s.cat] {
        let allow = json!({ "allow": ["view_channel"] });
        s.ann.put(&own(&format!("members/{}", who.id)), allow).await.ok(204);
    }
    s.ann.put(&own(&everyone), json!({ "deny": ["view_channel"] })).await.ok(204);
    let limits =
        |who: &Client, kind: &str| format!("/channels/{}/call/members/{}/{kind}", s.lounge, who.id);
    s.ann.put(&limits(&s.bob, "mute"), Value::Null).await.ok(204);
    s.ann.put(&limits(&s.cat, "removal"), Value::Null).await.ok(204);
    let bobs = device(&s.bob, json!([])).await;
    let maxs = device(&s.max, json!([])).await;
    s.media.set(json!({ (s.lounge.as_str()): [maxs, bobs] }));
    let teams = two_teams(&[&s.bob], &[&s.max]);
    let (one, two) = {
        let done = s.max.post(&s.path(""), teams).await.ok(200);
        (text(&done["teams"][0]), text(&done["teams"][1]))
    };

    let seen = s.channels(&dan).await;
    assert!(seen.iter().all(|c| ![&s.lounge, &one, &two].contains(&&text(&c["id"]))));
    dan.post(&format!("/channels/{one}/call"), Value::Null).await.ok(404);
    let mut live = dan.live(json!({})).await;
    assert_eq!(live.next_presence().await["splits"], Value::Null);
    // A mute and a removal count there too, or splitting would be a way around them.
    let seen = s.channels(&s.bob).await;
    let seen = seen.iter().find(|c| c["id"] == json!(one)).unwrap();
    assert_eq!(seen["muted"], true);
    s.cat.post(&format!("/channels/{two}/call"), Value::Null).await.ok(403);

    // Without the first channel, those of the teams are ordinary temporary ones.
    s.ann.delete(&format!("/channels/{}", s.lounge)).await.ok(204);
    let seen = s.channels(&s.bob).await;
    let seen = seen.iter().find(|c| c["id"] == json!(one)).unwrap();
    assert_eq!(seen["temporary"], json!({ "made_by": null, "max_people": null }));
    dan.post(&format!("/channels/{one}/call"), Value::Null).await.ok(404);
}

#[sqlx::test]
async fn a_role_held_only_in_the_channel_counts_in_its_teams(db: PgPool) {
    let s = Scene::start(db).await;
    let dan = s.server.join(&s.ann, &s.id, "dan").await;
    let body = json!({ "name": "Not tonight", "permissions": [], "never": ["connect"] });
    let role = s.ann.post(&format!("/servers/{}/roles", s.id), body).await.ok(201);
    let role = text(&role["id"]);
    let held = format!("/channels/{}/members/{}/roles/{role}", s.lounge, dan.id);
    s.ann.put(&held, Value::Null).await.ok(204);
    let join = |channel: &str| format!("/channels/{channel}/call");
    dan.post(&join(&s.lounge), Value::Null).await.ok(403);

    let all = [device(&s.bob, json!([])).await, device(&s.cat, json!([])).await];
    s.media.set(json!({ (s.lounge.as_str()): all }));
    let (_, one, _) = s.split().await;
    dan.post(&join(&one), Value::Null).await.ok(403);
    s.bob.post(&join(&one), Value::Null).await.ok(200);
}

#[sqlx::test]
async fn whom_one_may_not_move_alone_is_asked_in_a_split_too(db: PgPool) {
    let s = Scene::start(db).await;
    let roles = format!("/servers/{}/roles", s.id);
    // Nobody but the owner may move Bob.
    let role = s.ann.give_role(&s.id, &s.bob, json!([])).await;
    let guarded = json!({ "protection": { "move": [] } });
    s.ann.patch(&format!("{roles}/{role}"), guarded).await.ok(200);
    // Cat ranks above Max in the lounge, and nowhere else.
    let role = json!({ "name": "Host", "permissions": [] });
    let role = text(&s.ann.post(&roles, role).await.ok(201)["id"]);
    s.ann.patch(&format!("{roles}/{role}"), json!({ "position": 3 })).await.ok(200);
    let held = format!("/channels/{}/members/{}/roles/{role}", s.lounge, s.cat.id);
    s.ann.put(&held, Value::Null).await.ok(204);

    let maxs = device(&s.max, json!([])).await;
    let bobs = device(&s.bob, json!([])).await;
    let cats = device(&s.cat, json!([])).await;
    s.media.set(json!({ (s.lounge.as_str()): [maxs, bobs, cats] }));
    for who in [&s.bob, &s.cat] {
        let path = format!("/channels/{}/call/members/{}/removal", s.lounge, who.id);
        s.max.put(&path, Value::Null).await.ok(403);
    }
    let (people, one, _) = s.split().await;
    assert_eq!(people, json!([result(&s.bob, "asked"), result(&s.cat, "asked")]));
    s.media.wait_for(&s.lounge, &[&maxs, &bobs, &cats]).await;

    // The same when everyone is brought back.
    s.bob.post(&s.path("/answer"), json!({ "go": true })).await.ok(204);
    s.media.set(json!({ (s.lounge.as_str()): [maxs, cats], (one.as_str()): [bobs] }));
    let back = s.max.post(&s.path("/end"), Value::Null).await.ok(200);
    assert_eq!(back, json!([result(&s.bob, "asked")]));
    // The owner may move him.
    let back = s.ann.post(&s.path("/end"), Value::Null).await.ok(200);
    assert_eq!(back, json!([result(&s.bob, "moved")]));
}

#[sqlx::test]
async fn teams_can_be_shown_without_moving_anyone(db: PgPool) {
    let s = Scene::start(db).await;
    let mut bobs = Phone::new(&s.bob, &s.lounge).await;
    bobs.join().await;
    bobs.create_group().await;
    let inside = [device(&s.bob, json!([])).await, device(&s.cat, json!([])).await];
    s.media.set(json!({ (s.lounge.as_str()): inside }));
    let teams = two_teams(&[&s.bob, &s.ann], &[&s.cat]);
    let own = s.path("/shown");
    s.cat.put(&own, teams.clone()).await.ok(409);
    s.bob.put(&own, json!({ "teams": [{ "name": "1", "people": [s.bob.id] }] })).await.ok(400);
    wait(&mut s.cat.live(json!({})).await, |now| !now["calls"][&s.lounge][&s.bob.id].is_null())
        .await;
    s.bob.put(&own, teams).await.ok(204);

    // Ann is not in the call, so she is in no team and is not shown them.
    let mut live = s.cat.live(json!({})).await;
    let now = wait(&mut live, |now| !now["shown_teams"].is_null()).await;
    let shown = json!({ "by": s.bob.id, "teams": [
        { "name": "Team 1", "people": [s.bob.id] }, { "name": "Team 2", "people": [s.cat.id] } ] });
    assert_eq!(now["shown_teams"][&s.lounge], shown);
    let mut anns = s.ann.live(json!({})).await;
    let now = wait(&mut anns, |now| !now["calls"][&s.lounge].is_null()).await;
    assert_eq!(now["shown_teams"], Value::Null);

    s.cat.delete(&own).await.ok(403);
    s.max.delete(&own).await.ok(204);
    wait(&mut live, |now| now["shown_teams"].is_null()).await;
    s.media.wait_for(&s.lounge, &[&inside[0], &inside[1]]).await;

    // The names are words, which a lockdown can leave to moderators.
    let lockdown = json!({ "minutes": 5, "read_only": true });
    s.ann.post(&format!("/servers/{}/lockdown", s.id), lockdown).await.ok(201);
    s.bob.put(&own, two_teams(&[&s.bob], &[&s.cat])).await.ok(403);
}
