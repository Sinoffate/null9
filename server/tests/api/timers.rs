//! The countdown of a voice channel. When it goes because everyone left is tested in
//! `src/timers.rs`.

use std::time::{SystemTime, UNIX_EPOCH};

use serde_json::{Value, json};
use sqlx::PgPool;

use crate::{
    common::{Client, Live, TestServer, text},
    keys::Phone,
    presence::{Media, device},
};

/// Bob and Cat are in the lounge. Ann, the owner, and Max, who may move people, are not.
struct Scene {
    server: TestServer,
    media: Media,
    id: String,
    lounge: String,
    ann: Client,
    max: Client,
    bob: Client,
    cat: Client,
    _phone: Phone,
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
        ann.give_role(&id, &max, json!(["move_members"])).await;
        let mut phone = Phone::new(&bob, &lounge).await;
        phone.join().await;
        phone.create_group().await;
        let inside = [device(&bob, json!([])).await, device(&cat, json!([])).await];
        media.set(json!({ (lounge.as_str()): inside }));
        Self { server, media, id, lounge, ann, max, bob, cat, _phone: phone }
    }

    fn path(&self) -> String {
        format!("/channels/{}/timer", self.lounge)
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

fn now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_millis() as i64
}

#[sqlx::test]
async fn everyone_in_the_call_has_the_same_timer(db: PgPool) {
    let s = Scene::start(db).await;
    let answer = s.bob.post(&format!("/channels/{}/call", s.lounge), Value::Null).await.ok(200);
    assert_eq!(answer["has_timer"], true);
    let clock = s.bob.get("/clock").await.ok(200)["now"].as_i64().unwrap();
    assert!((now() - clock).abs() < 5000);

    let rounds = json!({ "name": " Round ", "round_seconds": 900, "break_seconds": 300,
        "rounds": 4 });
    // Whoever is not in the call can't start one.
    s.max.put(&s.path(), rounds.clone()).await.ok(409);
    s.bob.put(&s.path(), rounds.clone()).await.ok(204);
    s.bob.put(&s.path(), rounds).await.ok(409);

    // Cat's app connects only now, and gets the moment that it began.
    let mut live = s.cat.live(json!({})).await;
    let seen = wait(&mut live, |now| !now["timers"].is_null()).await;
    let mut timer = seen["timers"][&s.lounge].clone();
    let started = timer.as_object_mut().unwrap().remove("started_at").unwrap().as_i64().unwrap();
    assert!((clock..=clock + 5000).contains(&started));
    assert_eq!(
        timer,
        json!({ "by": s.bob.id, "name": "Round", "round_seconds": 900, "break_seconds": 300,
            "rounds": 4 })
    );
    // Ann sees who is in the call, but not its timer.
    let mut anns = s.ann.live(json!({})).await;
    let seen = wait(&mut anns, |now| !now["calls"][&s.lounge].is_null()).await;
    assert_eq!(seen["timers"], Value::Null);

    s.cat.delete(&s.path()).await.ok(403);
    s.max.delete(&s.path()).await.ok(204);
    let seen = wait(&mut live, |now| now["timers"][&s.lounge]["stopped"] == true).await;
    assert_eq!(seen["timers"][&s.lounge]["stopped_by"], json!(s.max.id));
    // Once it is stopped, nobody needs a permission any more, and there can be another.
    s.cat.delete(&s.path()).await.ok(204);
    s.bob.put(&s.path(), json!({ "round_seconds": 60 })).await.ok(204);
    let seen = wait(&mut live, |now| now["timers"][&s.lounge]["round_seconds"] == 60).await;
    let timer = &seen["timers"][&s.lounge];
    assert_eq!((&timer["rounds"], &timer["name"]), (&json!(1), &Value::Null));
    assert_eq!((&timer["stopped"], &timer["stopped_by"]), (&Value::Null, &Value::Null));
    s.bob.delete(&s.path()).await.ok(204);
}

#[sqlx::test]
async fn one_that_is_over_makes_room_and_goes(db: PgPool) {
    let s = Scene::start(db).await;
    let minute = json!({ "round_seconds": 60 });
    s.bob.put(&s.path(), minute.clone()).await.ok(204);
    let end = async |seconds: f64| {
        sqlx::query("UPDATE timers SET ends_at = now() - make_interval(secs => $1)")
            .bind(seconds)
            .execute(&s.server.db)
            .await
            .unwrap();
    };
    end(1.0).await;
    s.bob.put(&s.path(), minute).await.ok(204);
    let mut live = s.cat.live(json!({})).await;
    wait(&mut live, |now| !now["timers"].is_null()).await;
    end(61.0).await;
    wait(&mut live, |now| now["timers"].is_null()).await;
}

#[sqlx::test]
async fn a_lockdown_can_leave_starting_one_to_moderators(db: PgPool) {
    let s = Scene::start(db).await;
    let minute = json!({ "round_seconds": 60, "name": "Round" });
    s.bob.put(&s.path(), minute.clone()).await.ok(204);
    let lockdown = json!({ "minutes": 5, "read_only": true });
    s.ann.post(&format!("/servers/{}/lockdown", s.id), lockdown).await.ok(201);
    s.bob.delete(&s.path()).await.ok(204);
    let refused = s.bob.put(&s.path(), minute).await.ok(403);
    assert_eq!(refused["error"]["code"], "read_only");
}

#[sqlx::test]
async fn what_makes_no_sense_is_refused(db: PgPool) {
    let s = Scene::start(db).await;
    for wrong in [
        json!({}),
        json!({ "round_seconds": 59 }),
        json!({ "round_seconds": 14401 }),
        json!({ "round_seconds": 60, "break_seconds": -1 }),
        json!({ "round_seconds": 60, "break_seconds": 3601 }),
        json!({ "round_seconds": 60, "rounds": 0 }),
        json!({ "round_seconds": 60, "rounds": 21 }),
        json!({ "round_seconds": 60, "name": "n".repeat(41) }),
    ] {
        let status = s.bob.put(&s.path(), wrong.clone()).await.status;
        assert!((400..500).contains(&status), "{wrong}");
    }
    let count: i64 =
        sqlx::query_scalar("SELECT count(*) FROM timers").fetch_one(&s.server.db).await.unwrap();
    assert_eq!(count, 0);
}

#[sqlx::test]
async fn it_goes_with_the_teams(db: PgPool) {
    let s = Scene::start(db).await;
    s.bob.put(&s.path(), json!({ "round_seconds": 900 })).await.ok(204);
    let teams = json!({ "teams": [
        { "name": "Team 1", "people": [s.bob.id] }, { "name": "Team 2", "people": [s.cat.id] } ] });
    let split = format!("/channels/{}/teams", s.lounge);
    let done = s.max.post(&split, teams).await.ok(200);
    let (one, two) = (text(&done["teams"][0]), text(&done["teams"][1]));
    s.media.set(json!({
        (s.lounge.as_str()): [],
        (one.as_str()): [device(&s.bob, json!([])).await],
        (two.as_str()): [device(&s.cat, json!([])).await],
    }));
    let mut live = s.cat.live(json!({})).await;
    let seen = wait(&mut live, |now| !now["timers"][&two].is_null()).await;
    // Only for the call that this person is in.
    assert_eq!(seen["timers"].as_object().unwrap().len(), 1);
    assert_eq!(seen["timers"][&two]["by"], json!(s.bob.id));

    // There is one timer for all of them, and Bob can stop it from his team.
    let mut phone = Phone::new(&s.cat, &two).await;
    phone.join().await;
    phone.create_group().await;
    let of = |team: &str| format!("/channels/{team}/timer");
    s.cat.put(&of(&two), json!({ "round_seconds": 60 })).await.ok(409);
    s.cat.delete(&of(&two)).await.ok(403);
    s.bob.delete(&of(&one)).await.ok(204);
    wait(&mut live, |now| now["timers"][&two]["stopped"] == true).await;
    // One that is started in a team is for everyone too.
    s.cat.put(&of(&two), json!({ "round_seconds": 60 })).await.ok(204);
    let mut bobs = s.bob.live(json!({})).await;
    wait(&mut bobs, |now| now["timers"][&one]["by"] == json!(s.cat.id)).await;
}
