//! Dice, the game master and the list of turns. How dice are read is tested in `src/dice.rs`.

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, PASSWORD, TestServer, text},
    keys::Phone,
};

/// Ann owns the server and is not in the call. Bob made the call, and Cat joined it.
struct Scene {
    server: TestServer,
    ann: Client,
    bob: Client,
    cat: Client,
    channel: String,
    text_channel: String,
    bobs: Phone,
    cats: Phone,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, text_channel) = ann.create_server().await;
        let channel = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        let mut bobs = Phone::new(&bob, &channel).await;
        bobs.join().await;
        bobs.create_group().await;
        let cats = joined(&mut bobs, &cat, &channel).await;
        Self { server, ann, bob, cat, channel, text_channel, bobs, cats }
    }

    fn path(&self, what: &str) -> String {
        format!("/channels/{}/table{what}", self.channel)
    }

    async fn seen_by(&self, person: &Client) -> Value {
        person.get(&self.path("")).await.ok(200)
    }

    async fn roll(&self, person: &Client, hidden: bool) -> Value {
        let body = json!({ "dice": "2d6+3 climbing", "hidden": hidden });
        person.post(&self.path("/rolls"), body).await.ok(201)
    }

    async fn become_master(&self, person: &Client) {
        person.put(&self.path("/game-master"), Value::Null).await.ok(204);
    }
}

pub async fn joined(host: &mut Phone, person: &Client, channel: &str) -> Phone {
    let mut phone = Phone::new(person, channel).await;
    phone.join().await;
    host.commit().await;
    phone.wait_for_welcome().await;
    host.wait_for("call_everyone_ready").await;
    phone.wait_for("call_everyone_ready").await;
    phone
}

fn turn(name: &str, person: Option<&Client>) -> Value {
    let mut turn = json!({ "id": Uuid::new_v4(), "name": name });
    if let Some(person) = person {
        turn["user_id"] = json!(person.id);
    }
    turn
}

#[sqlx::test]
async fn everyone_in_the_call_sees_the_same_roll(db: PgPool) {
    let mut s = Scene::start(db).await;
    let roll = s.roll(&s.bob, false).await;
    assert_eq!((&roll["dice"], &roll["hidden"]), (&json!("2d6+3"), &json!(false)));
    assert_eq!((&roll["user_id"], &roll["what_for"]), (&json!(s.bob.id), &json!("climbing")));
    let faces: Vec<i64> = roll["rolled"][0]["faces"]
        .as_array()
        .unwrap()
        .iter()
        .map(|face| face.as_i64().unwrap())
        .collect();
    assert_eq!((faces.len(), &roll["rolled"][0]["sides"]), (2, &json!(6)));
    assert_eq!(roll["total"], faces.iter().sum::<i64>() + 3);
    for phone in [&mut s.bobs, &mut s.cats] {
        let told = phone.wait_for("dice_rolled").await;
        assert_eq!((&told["channel_id"], &told["roll"]), (&json!(s.channel), &roll));
    }
    assert_eq!(s.seen_by(&s.cat).await["rolls"], json!([roll]));

    // Whoever comes later sees what was rolled before.
    s.cats.leave().await;
    s.bobs.commit().await;
    s.bobs.wait_for("call_everyone_ready").await;
    s.cat.get(&s.path("")).await.ok(409);
    s.cats = joined(&mut s.bobs, &s.cat, &s.channel).await;
    assert_eq!(s.seen_by(&s.cat).await["rolls"], json!([roll]));
}

#[sqlx::test]
async fn text_that_is_not_dice_is_refused(db: PgPool) {
    let s = Scene::start(db).await;
    for dice in ["hello", "101d6", ""] {
        s.bob.post(&s.path("/rolls"), json!({ "dice": dice })).await.ok(400);
    }
    assert_eq!(s.seen_by(&s.bob).await["rolls"], json!([]));
}

#[sqlx::test]
async fn a_hidden_roll_reaches_only_the_game_master(db: PgPool) {
    let mut s = Scene::start(db).await;
    let hidden = json!({ "dice": "d20", "hidden": true });
    s.bob.post(&s.path("/rolls"), hidden.clone()).await.ok(403);
    s.become_master(&s.bob).await;
    for phone in [&mut s.bobs, &mut s.cats] {
        assert_eq!(phone.wait_for("table_changed").await["game_master"], json!(s.bob.id));
    }
    s.cat.post(&s.path("/rolls"), hidden).await.ok(403);

    let secret = s.roll(&s.bob, true).await;
    assert_eq!(secret["hidden"], true);
    let open = s.roll(&s.bob, false).await;
    // The very next message for Cat is the open roll.
    assert_eq!(s.cats.live.next_of("dice_rolled").await["roll"], open);
    assert_eq!(s.bobs.wait_for("dice_rolled").await["roll"], secret);
    assert_eq!(s.bobs.wait_for("dice_rolled").await["roll"], open);
    let (bobs, cats) = (s.seen_by(&s.bob).await, s.seen_by(&s.cat).await);
    assert_eq!(bobs["rolls"], json!([secret, open]));
    assert_eq!(cats["rolls"], json!([open]));
    // Nothing else gives it away.
    assert_eq!(bobs["revision"], cats["revision"]);

    // They end with the part.
    s.bob.delete(&s.path("/game-master")).await.ok(204);
    assert_eq!(s.seen_by(&s.bob).await["rolls"], json!([open]));
    s.become_master(&s.cat).await;
    assert_eq!(s.seen_by(&s.cat).await["rolls"], json!([open]));
}

#[sqlx::test]
async fn nobody_can_roll_without_end(db: PgPool) {
    let s = Scene::start(db).await;
    for _ in 0..200 {
        let reply = s.bob.post(&s.path("/rolls"), json!({ "dice": "d6" })).await;
        if reply.status == 429 {
            // Someone else still can.
            s.roll(&s.cat, false).await;
            return;
        }
    }
    panic!("no limit");
}

#[sqlx::test]
async fn there_is_one_game_master_at_a_time(db: PgPool) {
    let s = Scene::start(db).await;
    s.become_master(&s.bob).await;
    s.become_master(&s.bob).await;
    s.cat.put(&s.path("/game-master"), Value::Null).await.ok(409);
    s.cat.delete(&s.path("/game-master")).await.ok(403);
    assert_eq!(s.seen_by(&s.cat).await["game_master"], json!(s.bob.id));
    // Whoever keeps order can end it, also from outside the call.
    s.ann.delete(&s.path("/game-master")).await.ok(204);
    assert_eq!(s.seen_by(&s.cat).await["game_master"], Value::Null);
    // Ending what has ended is fine.
    s.cat.delete(&s.path("/game-master")).await.ok(204);
    s.become_master(&s.cat).await;
}

#[sqlx::test]
async fn turns_go_round(db: PgPool) {
    let mut s = Scene::start(db).await;
    let (path, next) = (s.path("/turns"), s.path("/turns/next"));
    let mut bobs = turn("Bob the Bard", Some(&s.bob));
    bobs["initiative"] = json!(17);
    let (cats, goblin) = (turn("Cat", Some(&s.cat)), turn("Goblin", None));
    let list = json!([bobs, cats, goblin]);
    s.bob.post(&next, json!({ "revision": 0 })).await.ok(409);
    let set = s.bob.put(&path, json!({ "revision": 0, "turns": list })).await.ok(200);
    assert_eq!((&set["revision"], &set["round"]), (&json!(1), &json!(0)));
    assert_eq!((&set["current"], &set["turns"][0]), (&Value::Null, &bobs));
    let told = s.cats.wait_for("table_changed").await;
    assert_eq!((&told["channel_id"], &told["turns"]), (&json!(s.channel), &set["turns"]));
    // It says nothing about rolls.
    assert!(told.get("rolls").is_none());

    let mut revision = 1;
    for (who, round) in [(&bobs, 1), (&cats, 1), (&goblin, 1), (&bobs, 2)] {
        let now = s.cat.post(&next, json!({ "revision": revision })).await.ok(200);
        assert_eq!((&now["current"], &now["round"]), (&who["id"], &json!(round)));
        // Two people who press at the same time move on once.
        s.bob.post(&next, json!({ "revision": revision })).await.ok(409);
        revision += 1;
    }
    // Someone who changes an old copy would undo what others did.
    s.cat.put(&path, json!({ "revision": 1, "turns": [] })).await.ok(409);
    // The list can change in the middle of a round, and go back a step.
    let body = json!({ "revision": revision, "turns": [cats, bobs], "current": cats["id"],
        "round": 1 });
    let now = s.cat.put(&path, body).await.ok(200);
    assert_eq!((&now["current"], &now["round"]), (&cats["id"], &json!(1)));
}

#[sqlx::test]
async fn the_game_master_keeps_the_list(db: PgPool) {
    let s = Scene::start(db).await;
    let (path, next) = (s.path("/turns"), s.path("/turns/next"));
    s.become_master(&s.bob).await;
    let list = json!([turn("Goblin", None), turn("Cat", Some(&s.cat)), turn("Rat", None)]);
    let body = json!({ "revision": 0, "turns": list });
    s.cat.put(&path, body.clone()).await.ok(403);
    s.bob.put(&path, body).await.ok(200);
    s.bob.post(&next, json!({ "revision": 1 })).await.ok(200);
    // It is the goblin's turn, so Cat can't end it. She can end her own.
    s.cat.post(&next, json!({ "revision": 2 })).await.ok(403);
    s.bob.post(&next, json!({ "revision": 2 })).await.ok(200);
    s.cat.post(&next, json!({ "revision": 3 })).await.ok(200);
    s.cat.post(&next, json!({ "revision": 4 })).await.ok(403);
}

#[sqlx::test]
async fn a_list_that_makes_no_sense_is_refused(db: PgPool) {
    let s = Scene::start(db).await;
    let one = turn("Goblin", None);
    let many: Vec<Value> = (0..51).map(|n| turn(&n.to_string(), None)).collect();
    let mut high = one.clone();
    high["initiative"] = json!(1001);
    for body in [
        json!({ "turns": [turn("", None)] }),
        json!({ "turns": [turn(&"x".repeat(65), None)] }),
        json!({ "turns": [turn("a\u{202E}b", None)] }),
        json!({ "turns": [one, one] }),
        json!({ "turns": many }),
        json!({ "turns": [high] }),
        json!({ "turns": [one], "current": Uuid::new_v4() }),
        json!({ "turns": [one], "current": one["id"], "round": 100_000 }),
        // Ann is in the server, but not in the call.
        json!({ "turns": [turn("Ann", Some(&s.ann))] }),
    ] {
        let mut body = body;
        body["revision"] = json!(0);
        s.bob.put(&s.path("/turns"), body).await.ok(400);
    }
    assert_eq!(s.seen_by(&s.bob).await["turns"], json!([]));
}

#[sqlx::test]
async fn only_devices_in_the_call_have_a_table(db: PgPool) {
    let s = Scene::start(db).await;
    let other = s.server.sign_in("bob").await;
    let stranger = s.server.admin("eve").await;
    for (person, status) in [(&s.ann, 409), (&other, 409), (&stranger, 404)] {
        person.get(&s.path("")).await.ok(status);
        person.post(&s.path("/rolls"), json!({ "dice": "d6" })).await.ok(status);
        person.put(&s.path("/game-master"), Value::Null).await.ok(status);
        let body = json!({ "revision": 0, "turns": [] });
        person.put(&s.path("/turns"), body.clone()).await.ok(status);
        person.post(&s.path("/turns/next"), body).await.ok(status);
    }
    stranger.delete(&s.path("/game-master")).await.ok(404);

    // Nor are they told of anything.
    let mut lives = [s.ann.live(json!({})).await, other.live(json!({})).await];
    for live in &mut lives {
        live.next_of("ready").await;
    }
    s.roll(&s.bob, false).await;
    s.become_master(&s.bob).await;
    s.bob.say(&s.text_channel, "done").await;
    for live in &mut lives {
        live.next_of("message_created").await;
    }
}

/// When it ends is tested in `src/table.rs`.
#[sqlx::test]
async fn the_table_is_still_there_after_a_lost_connection(db: PgPool) {
    let mut s = Scene::start(db).await;
    s.become_master(&s.cat).await;
    s.roll(&s.cat, true).await;
    let list = json!([turn("Cat", Some(&s.cat))]);
    let set = json!({ "revision": 0, "turns": list });
    s.cat.put(&s.path("/turns"), set).await.ok(200);

    s.cats.leave().await;
    s.bobs.commit().await;
    s.bobs.wait_for("call_everyone_ready").await;
    assert_eq!(s.seen_by(&s.bob).await["game_master"], json!(s.cat.id));
    // Whoever may move people can end the part of someone who is away.
    s.ann.delete(&s.path("/game-master")).await.ok(204);
    // The list can be changed with someone in it who left.
    let more = json!([list[0], turn("Goblin", None)]);
    let set = json!({ "revision": 1, "turns": more });
    s.bob.put(&s.path("/turns"), set).await.ok(200);

    s.bobs.leave().await;
    let mut again = Phone::new(&s.bob, &s.channel).await;
    again.join().await;
    again.create_group().await;
    let after = s.seen_by(&s.bob).await;
    assert_eq!((&after["turns"], &after["game_master"]), (&more, &Value::Null));
}

#[sqlx::test]
async fn taking_part_needs_the_permission_to_write(db: PgPool) {
    let s = Scene::start(db).await;
    let list = json!([turn("Cat", Some(&s.cat)), turn("Goblin", None)]);
    let set = json!({ "revision": 0, "turns": list, "current": list[0]["id"], "round": 1 });
    s.bob.put(&s.path("/turns"), set.clone()).await.ok(200);
    let exception = format!("/channels/{}/overrides/members/{}", s.channel, s.cat.id);
    s.ann.put(&exception, json!({ "deny": ["send_messages"] })).await.ok(204);

    s.cat.post(&s.path("/rolls"), json!({ "dice": "d6" })).await.ok(403);
    s.cat.put(&s.path("/game-master"), Value::Null).await.ok(403);
    s.cat.put(&s.path("/turns"), set).await.ok(403);
    assert_eq!(s.seen_by(&s.cat).await["turns"], list);
    // Someone can always end their own turn, but not the goblin's.
    s.cat.post(&s.path("/turns/next"), json!({ "revision": 1 })).await.ok(200);
    s.cat.post(&s.path("/turns/next"), json!({ "revision": 2 })).await.ok(403);
}

#[sqlx::test]
async fn a_deleted_account_leaves_nothing_on_the_table(db: PgPool) {
    let mut s = Scene::start(db).await;
    s.become_master(&s.cat).await;
    s.roll(&s.cat, false).await;
    s.roll(&s.cat, true).await;
    let kept = s.roll(&s.bob, false).await;
    let goblin = turn("Goblin", None);
    let cats = turn("Cat", Some(&s.cat));
    let set = json!({ "revision": 0, "turns": [cats, goblin], "current": cats["id"], "round": 1 });
    s.cat.put(&s.path("/turns"), set).await.ok(200);

    s.cat.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    loop {
        let told = s.bobs.wait_for("table_changed").await;
        if told["turns"] == json!([goblin]) {
            // Whoever comes after them is next.
            assert_eq!(told["current"], goblin["id"]);
            break;
        }
    }
    let table = s.seen_by(&s.bob).await;
    assert_eq!(table["rolls"], json!([kept]));
    assert!(!table.to_string().contains(&s.cat.id), "{table}");
}

#[sqlx::test]
async fn a_message_can_be_a_roll(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    // This is how an app knows that it can offer it.
    assert_eq!(bob.get(&format!("/servers/{id}")).await.ok(200)["has_dice"], true);

    let nonce = Uuid::new_v4();
    let body = json!({ "roll": "2D6 + 3 climbing", "nonce": nonce });
    let sent = bob.post_message(&channel, body.clone()).await.ok(201);
    let roll = &sent["roll"];
    assert_eq!((&roll["dice"], &roll["what_for"]), (&json!("2d6+3"), &json!("climbing")));
    let faces = roll["rolled"][0]["faces"].as_array().unwrap();
    let (one, two) = (faces[0].as_i64().unwrap(), faces[1].as_i64().unwrap());
    assert_eq!(roll["total"], one + two + 3);
    // What older apps show.
    let words = format!("Rolled 2d6+3 climbing: {} ({one}, {two})", one + two + 3);
    assert_eq!(sent["body"], words);
    // Sending it again after a lost connection does not roll again.
    assert_eq!(bob.post_message(&channel, body).await.ok(200), sent);
    let messages = || async {
        ann.get(&format!("/channels/{channel}/messages")).await.ok(200)["messages"].clone()
    };
    assert_eq!(messages().await[0]["roll"], *roll);

    let path = format!("/messages/{}", text(&sent["id"]));
    bob.patch(&path, json!({ "body": "Rolled 2d6+3: 15 (6, 6)" })).await.ok(403);
    assert_eq!(messages().await[0]["body"], words);
    let reply = json!({ "body": "well done", "thread_root_id": sent["id"] });
    let reply = ann.post_message(&channel, reply).await.ok(201);
    assert!(reply.get("roll").is_none());
    bob.delete(&path).await.ok(204);
    let left = messages().await[0].clone();
    assert_eq!((&left["deleted"], &left["body"]), (&json!(true), &json!("")));
    assert!(left.get("roll").is_none());

    for body in [
        json!({ "roll": "hello" }),
        json!({ "roll": "d6", "body": "I rolled a 6" }),
        json!({ "roll": "d6", "file_ids": [Uuid::new_v4()] }),
    ] {
        bob.post_message(&channel, body).await.ok(400);
    }
}
