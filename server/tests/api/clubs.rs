//! A game that a group finishes together, with a place to talk about each part.

use std::time::Duration;

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, Live, Reply, TestServer, text},
    free_times,
};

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

    /// Ann starts one with three parts.
    async fn start(&self) -> Club {
        let club = start(&self.ann, &self.channel, "Lantern Road").await.ok(201);
        let parts = club["parts"].as_array().unwrap().iter().map(|p| text(&p["id"])).collect();
        Club { id: text(&club["id"]), parts }
    }

    async fn more(&self, names: &[&str]) -> Vec<Client> {
        let mut people = Vec::new();
        for name in names {
            people.push(self.server.join(&self.ann, &self.id, name).await);
        }
        people
    }

    async fn deny(&self, who: &Client, permissions: Value) {
        let path = format!("/channels/{}/overrides/members/{}", self.channel, who.id);
        let body = json!({ "deny": permissions, "knows_parts": true });
        self.ann.put(&path, body).await.ok(204);
    }

    /// Lets someone do in the whole server what they could not before.
    async fn allow(&self, who: &Client, permissions: Value) {
        let body = json!({ "name": "Role", "permissions": permissions, "knows_parts": true });
        let role = self.ann.post(&format!("/servers/{}/roles", self.id), body).await.ok(201);
        let path = format!("/servers/{}/members/{}/roles/{}", self.id, who.id, text(&role["id"]));
        self.ann.put(&path, Value::Null).await.ok(204);
    }

    /// Writes in the talk about a part, and returns the message.
    async fn talk(&self, who: &Client, part: &str, words: &str) -> Value {
        let body = json!({ "body": words, "club_part_id": part });
        who.post_message(&self.channel, body).await.ok(201)
    }

    async fn message(&self, who: &Client, id: &Value) -> Value {
        who.get(&format!("/messages/{}", text(id))).await.ok(200)
    }

    async fn search(&self, who: &Client, query: &str) -> Vec<Value> {
        let path = format!("/servers/{}/search", self.id);
        let found = who.post(&path, json!({ "query": query })).await.ok(200);
        found["messages"].as_array().unwrap().clone()
    }

    async fn live(&self, who: &Client) -> Live {
        let mut live = who.live(json!({})).await;
        live.next_of("ready").await;
        live
    }
}

struct Club {
    id: String,
    parts: Vec<String>,
}

impl Club {
    async fn get(&self, who: &Client) -> Value {
        who.get(&format!("/clubs/{}", self.id)).await.ok(200)
    }

    async fn join(&self, who: &Client, shares: bool) -> Value {
        who.put(&format!("/clubs/{}/me", self.id), json!({ "shares": shares })).await.ok(200)
    }

    async fn leave(&self, who: &Client) {
        who.delete(&format!("/clubs/{}/me", self.id)).await.ok(204);
    }

    async fn finish(&self, who: &Client, part: usize, finished: bool) -> Value {
        finish(who, &self.parts[part], finished).await.ok(200)
    }

    async fn change(&self, who: &Client, body: Value) -> Reply {
        who.put(&format!("/clubs/{}", self.id), body).await
    }

    async fn end(&self, who: &Client) -> Reply {
        who.delete(&format!("/clubs/{}", self.id)).await
    }
}

async fn start(who: &Client, channel: &str, title: &str) -> Reply {
    let parts = json!([{ "name": "The harbor" }, { "name": "The long bridge" }, { "name": " " }]);
    let body = json!({ "title": title, "parts": parts });
    who.post(&format!("/channels/{channel}/clubs"), body).await
}

async fn finish(who: &Client, part: &str, finished: bool) -> Reply {
    who.put(&format!("/club-parts/{part}/finished"), json!({ "finished": finished })).await
}

async fn open(who: &Client, root: &Value, open: bool) -> Reply {
    who.put(&format!("/messages/{}/talk", text(root)), json!({ "open": open })).await
}

/// Nothing in `value` may give away what the talk is about.
#[track_caller]
fn tells_nothing(value: &Value) {
    let all = value.to_string().to_lowercase();
    for word in ["dragon", "harbor", "part 1"] {
        assert!(!all.contains(word), "{word} is in {value}");
    }
}

/// Waits a moment, and fails if anything about a club arrives.
async fn hears_nothing_of_clubs(live: &mut Live) {
    while let Ok(news) = tokio::time::timeout(Duration::from_secs(1), live.next()).await {
        let kind = format!("{} {}", news["type"], news["kind"]);
        assert!(!kind.contains("club"), "{news}");
    }
}

#[sqlx::test]
async fn a_group_goes_through_a_game_together(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    let seen = club.get(&s.bob).await;
    assert_eq!((&seen["title"], &seen["steps"]), (&json!("Lantern Road"), &json!(0)));
    assert_eq!((&seen["people"], &seen["started_by"]), (&json!([s.ann.id]), &json!(s.ann.id)));
    assert_eq!((&seen["me"], &seen["may_change"]), (&Value::Null, &json!(false)));
    assert_eq!(seen["parts"][1]["name"], "The long bridge");
    assert_eq!((&seen["parts"][2]["name"], &seen["parts"][2]["talk"]), (&json!(""), &Value::Null));

    // Whoever starts one is in it, and shares nothing until they say so.
    let seen = club.get(&s.ann).await;
    assert_eq!((&seen["me"]["shares"], &seen["may_change"]), (&json!(false), &json!(true)));

    // Only someone who plays along can finish a part.
    finish(&s.bob, &club.parts[0], true).await.ok(409);
    club.join(&s.bob, true).await;
    let seen = club.finish(&s.bob, 0, true).await;
    assert_eq!(seen["parts"][0]["finished"], true);
    let seen = club.get(&s.ann).await;
    assert_eq!(seen["parts"][0]["finished_by"], json!([s.bob.id]));
    assert_eq!(seen["parts"][0]["finished"], false);
    // One of Bob's three. Ann doesn't share, and there are too few people to hide among.
    assert_eq!((&seen["steps"], &seen["me"]["counts"]), (&json!(3), &json!(false)));
    let seen = club.finish(&s.bob, 0, false).await;
    assert_eq!((&seen["steps"], &seen["parts"][0]["finished_by"]), (&json!(0), &json!([])));

    let list = s.bob.get(&format!("/servers/{}/clubs", s.id)).await.ok(200);
    let wanted = json!({ "id": club.id, "channel_id": s.channel, "title": "Lantern Road",
                         "people": 2 });
    assert_eq!(list, json!([wanted]));
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_clubs"], true);
}

#[sqlx::test]
async fn the_bar_never_tells_how_far_someone_is_who_does_not_share(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    let [cy, dee]: [Client; 2] = s.more(&["cy", "dee"]).await.try_into().ok().unwrap();
    club.join(&s.bob, true).await;
    club.join(&cy, false).await;
    for part in 0..3 {
        club.finish(&s.ann, part, true).await;
        club.finish(&cy, part, true).await;
    }
    // Three people, two of whom don't share.
    let seen = club.get(&s.bob).await;
    assert_eq!((&seen["steps"], &seen["parts"][0]["finished_by"]), (&json!(0), &json!([])));
    assert_eq!(club.get(&cy).await["me"]["counts"], false);

    // Four people: those two count as someone.
    club.join(&dee, true).await;
    let seen = club.get(&s.bob).await;
    assert_eq!((&seen["steps"], &seen["parts"][0]["finished_by"]), (&json!(5), &json!([])));
    assert_eq!(club.get(&cy).await["me"], json!({ "shares": false, "counts": true }));

    // Cy shares, and Ann is the only one left who doesn't.
    club.join(&cy, true).await;
    let seen = club.get(&s.bob).await;
    assert_eq!((&seen["steps"], &seen["parts"][0]["finished_by"]), (&json!(3), &json!([cy.id])));
    let all = seen.to_string();
    assert!(!all.contains("shares\":false") && !all.contains("counts\":false"), "{all}");
    assert_eq!(club.get(&s.ann).await["me"], json!({ "shares": false, "counts": false }));
}

#[sqlx::test]
async fn others_hear_nothing_when_someone_who_does_not_share_goes_on(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    club.join(&s.bob, true).await;
    let mut bobs = s.live(&s.bob).await;
    let mut anns = s.live(&s.ann).await;
    club.finish(&s.ann, 0, true).await;
    // Her own devices do.
    let news = anns.next_of("club_marked").await;
    assert_eq!(news["club_id"], json!(club.id));
    hears_nothing_of_clubs(&mut bobs).await;
    // The number of the server's last event would give it away as well.
    club.finish(&s.ann, 0, false).await;
    club.join(&s.ann, true).await;
    hears_nothing_of_clubs(&mut bobs).await;

    club.finish(&s.ann, 0, true).await;
    let news = bobs.next_of("club_changed").await;
    assert_eq!((&news["club_id"], &news["channel_id"]), (&json!(club.id), &json!(s.channel)));
    club.finish(&s.ann, 0, true).await;
    hears_nothing_of_clubs(&mut bobs).await;
}

#[sqlx::test]
async fn a_talk_is_a_thread_that_opens_once_its_part_is_finished(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    club.join(&s.bob, false).await;
    let page = format!("/channels/{}/messages", s.channel);
    assert_eq!(s.ann.get(&page).await.ok(200)["messages"], json!([]));

    let said = s.talk(&s.ann, &club.parts[0], "the dragon dies").await;
    let root = &said["thread_root_id"];
    // The writer sees their own words, also in a talk that is closed for them.
    assert_eq!(said["body"], "the dragon dies");
    let again = s.talk(&s.ann, &club.parts[0], "a dragon!").await;
    assert_eq!(&again["thread_root_id"], root);

    // Nothing of it reaches Bob, whichever way he looks at it.
    let replies = format!("/messages/{}/replies", text(root));
    let closed = s.bob.get(&replies).await.ok(200);
    assert_eq!(closed["messages"].as_array().unwrap().len(), 2);
    let first = &closed["messages"][0];
    assert_eq!(first["talk"]["club_id"], json!(club.id));
    assert_eq!((&first["talk"]["closed"], &first["talk"]["part_id"]), (&json!(true), &Value::Null));
    assert_eq!(first["body"], "In the game club Lantern Road, in a talk that is closed for you.");
    let found = s.search(&s.bob, "dragon").await;
    assert_eq!(found.len(), 2);
    let channel = s.bob.get(&page).await.ok(200);
    assert_eq!(channel["messages"].as_array().unwrap().len(), 1);
    for seen in [&closed, &json!(found), &channel, &s.message(&s.bob, root).await] {
        tells_nothing(seen);
    }
    let part = &club.get(&s.bob).await["parts"][0];
    assert_eq!(part["talk"], json!({ "root_id": root, "replies": null, "unread": null }));

    let seen = club.finish(&s.bob, 0, true).await;
    assert_eq!(seen["parts"][0]["talk"]["replies"], 2);
    let page = s.bob.get(&replies).await.ok(200);
    assert_eq!(page["messages"][0]["body"], "the dragon dies");
    assert_eq!(page["messages"][0]["talk"]["part_id"], json!(club.parts[0]));
    let start = s.message(&s.bob, root).await;
    assert_eq!(start["body"], "Part 1: The harbor");
    assert_eq!(
        (&start["author_name"], &start["author_id"]),
        (&json!("Game club"), &json!(Uuid::nil()))
    );

    club.finish(&s.bob, 0, false).await;
    tells_nothing(&s.bob.get(&replies).await.ok(200));
}

#[sqlx::test]
async fn a_closed_talk_can_be_opened_anyway_and_nobody_learns_of_it(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    let said = s.talk(&s.ann, &club.parts[0], "the dragon dies").await;
    let root = &said["thread_root_id"];
    let before = club.get(&s.ann).await;
    let mut anns = s.live(&s.ann).await;
    // Bob does not even play along.
    open(&s.bob, root, true).await.ok(204);
    assert_eq!(s.message(&s.bob, &said["id"]).await["body"], "the dragon dies");
    let part = club.get(&s.bob).await["parts"][0].clone();
    assert_eq!((&part["finished"], &part["opened"]), (&json!(false), &json!(true)));
    hears_nothing_of_clubs(&mut anns).await;
    assert_eq!(club.get(&s.ann).await, before);

    open(&s.bob, root, false).await.ok(204);
    tells_nothing(&s.message(&s.bob, &said["id"]).await);
    // Something else than the start of a talk.
    open(&s.bob, &said["id"], true).await.ok(404);
    open(&s.bob, &s.ann.say(&s.channel, "hi").await["id"], true).await.ok(404);
}

#[sqlx::test]
async fn everything_around_a_message_in_a_closed_talk_is_hidden_too(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    let file = s.ann.announce(&s.channel, "dragon.png", 5).await;
    assert_eq!(s.ann.upload(&file, b"hello".to_vec()).await, 204);
    let part = &club.parts[0];
    let with_file = json!({ "club_part_id": part, "file_ids": [file] });
    let with_file = s.ann.post_message(&s.channel, with_file).await.ok(201);
    let poll = json!({ "answers": ["dragon", "knight"], "several": false, "minutes": 60 });
    let poll = json!({ "body": "who won?", "club_part_id": part, "poll": poll });
    let poll = s.ann.post_message(&s.channel, poll).await.ok(201);
    let roll = json!({ "roll": "d6 dragon", "club_part_id": part });
    let roll = s.ann.post_message(&s.channel, roll).await.ok(201);
    for message in [&with_file, &poll, &roll] {
        let path = format!("/messages/{}", text(&message["id"]));
        let reaction = json!({ "emoji": "🐉", "reacted": true });
        s.ann.put(&format!("{path}/reactions"), reaction).await.ok(200);
        s.ann.put(&format!("{path}/pin"), Value::Null).await.ok(200);
        let seen = s.bob.get(&path).await.ok(200);
        tells_nothing(&seen);
        assert_eq!((&seen["files"], &seen["reactions"]), (&json!([]), &json!([])));
        assert_eq!((&seen["poll"], &seen["roll"]), (&Value::Null, &Value::Null));
        assert_eq!(s.bob.get(&format!("{path}/reactions")).await.ok(200), json!([]));
    }
    let mut question = free_times::question(free_times::evenings());
    question["body"] = json!("Beat the dragon");
    question["club_part_id"] = json!(part);
    let question = s.ann.post_message(&s.channel, question).await.ok(201);
    let seen = s.message(&s.bob, &question["id"]).await;
    tells_nothing(&seen);
    assert_eq!(seen["free_times"], Value::Null);
    let path = format!("/messages/{}/free-times", text(&question["id"]));
    s.bob.get(&path).await.ok(404);

    let path = format!("/messages/{}", text(&poll["id"]));
    s.bob.get(&format!("{path}/votes")).await.ok(404);
    // Someone who votes or reacts blindly is told nothing either.
    let seen = s.bob.put(&format!("{path}/vote"), json!({ "answers": [0] })).await.ok(200);
    tells_nothing(&seen);
    assert_eq!(seen["poll"], Value::Null);
    let reaction = json!({ "emoji": "👍", "reacted": true });
    let seen = s.bob.put(&format!("{path}/reactions"), reaction).await.ok(200);
    tells_nothing(&seen);
    assert_eq!((&seen["poll"], &seen["reactions"]), (&Value::Null, &json!([])));
    let pins = s.bob.get(&format!("/channels/{}/pins", s.channel)).await.ok(200);
    assert_eq!(pins["pins"].as_array().unwrap().len(), 3);
    tells_nothing(&pins);

    // A task and a decision would show its words to everyone.
    let decided = format!("/messages/{}/decision", text(&with_file["id"]));
    s.ann.put(&decided, json!({ "line": "beat the dragon" })).await.ok(409);
    let task = json!({ "title": "beat the dragon", "message_id": with_file["id"] });
    s.ann.post(&format!("/channels/{}/tasks", s.channel), task).await.ok(409);

    // A moderator who has not been there yet can still delete one, and the log is right.
    s.allow(&s.bob, json!(["manage_messages"])).await;
    s.bob.delete(&format!("/messages/{}", text(&with_file["id"]))).await.ok(204);
    let log = s.ann.get(&format!("/servers/{}/log?action=message_deleted", s.id)).await.ok(200);
    assert_eq!(log["entries"][0]["details"]["files"], 1);
}

#[sqlx::test]
async fn live_updates_and_mentions_give_nothing_away(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    let cy = s.more(&["cy"]).await.remove(0);
    club.join(&cy, false).await;
    club.finish(&cy, 0, true).await;
    let mut bobs = s.live(&s.bob).await;
    let mut cys = s.live(&cy).await;
    let words = format!("<@{}> the dragon dies", s.bob.id);
    let said = s.talk(&s.ann, &club.parts[0], &words).await;

    // First the message that starts the talk, then what Ann wrote. Not as a new message, which
    // apps would announce, also to Ann.
    let start = bobs.next_of("message_updated").await;
    assert_eq!(start["message"]["id"], said["thread_root_id"]);
    tells_nothing(&start);
    loop {
        let news = bobs.next().await;
        tells_nothing(&news);
        if news["message"]["id"] == said["id"] {
            assert_eq!(news["message"]["talk"]["mentions_you"], true);
            assert_eq!(news["message"]["author_name"], "ann");
            break;
        }
    }
    loop {
        let news = cys.next().await;
        if news["message"]["id"] == said["id"] {
            assert_eq!(news["message"]["body"], json!(words));
            assert_eq!(news["message"]["talk"]["mentions_you"], false);
            // Who else has finished it stays on the server.
            assert!(!news["message"]["talk"].to_string().contains(&cy.id), "{news}");
            break;
        }
    }

    // The same when she changes it.
    let path = format!("/messages/{}", text(&said["id"]));
    let edited = format!("{words} twice");
    s.ann.patch(&path, json!({ "body": edited })).await.ok(200);
    loop {
        let news = bobs.next().await;
        tells_nothing(&news);
        if news["message"]["id"] == said["id"] && !news["message"]["edited_at"].is_null() {
            assert_eq!(news["message"]["talk"]["closed"], true);
            break;
        }
    }

    // On a phone, and in the list of threads that the mention brought it into.
    let notices = s.bob.quiet().await.next().await;
    let notice = &notices["notices"][0];
    assert_eq!(notice["message_id"], said["id"]);
    assert_eq!(notice["closed_in"], json!({ "club_id": club.id, "title": "Lantern Road" }));
    assert_eq!((&notice["author_name"], &notice["names"]), (&json!("ann"), &json!({})));
    tells_nothing(&notices);
    let threads = s.bob.get(&format!("/servers/{}/threads", s.id)).await.ok(200);
    assert_eq!(threads["threads"][0]["mentions"], 1);
    tells_nothing(&threads);

    open(&s.bob, &said["thread_root_id"], true).await.ok(204);
    let notices = s.bob.quiet().await.next().await;
    assert_eq!(notices["notices"][0]["body"], json!(edited));
    assert!(notices["notices"][0].get("closed_in").is_none());
}

#[sqlx::test]
async fn whoever_cannot_see_the_channel_learns_nothing(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    club.join(&s.bob, true).await;
    let said = s.talk(&s.ann, &club.parts[0], "hello").await;
    s.deny(&s.bob, json!(["view_channel"])).await;
    let mut bobs = s.live(&s.bob).await;
    let path = format!("/clubs/{}", club.id);
    s.bob.get(&path).await.ok(404);
    s.bob.put(&format!("{path}/me"), json!({ "shares": true })).await.ok(404);
    finish(&s.bob, &club.parts[0], true).await.ok(404);
    open(&s.bob, &said["thread_root_id"], true).await.ok(404);
    club.end(&s.bob).await.ok(404);
    club.change(&s.bob, json!({ "version": 1, "title": "x", "parts": [{}] })).await.ok(404);
    start(&s.bob, &s.channel, "x").await.ok(404);
    assert_eq!(s.bob.get(&format!("/servers/{}/clubs", s.id)).await.ok(200), json!([]));
    let part = json!({ "body": "x", "club_part_id": club.parts[0] });
    s.bob.post_message(&s.channel, part).await.ok(404);

    // Something that everyone else hears of.
    club.join(&s.ann, true).await;
    club.finish(&s.ann, 0, true).await;
    hears_nothing_of_clubs(&mut bobs).await;

    // They can still get out, and an id that never was gives the same answer.
    club.leave(&s.bob).await;
    s.bob.delete(&format!("/clubs/{}/me", Uuid::new_v4())).await.ok(204);
    assert_eq!(club.get(&s.ann).await["people"], json!([s.ann.id]));

    // Someone from outside.
    let eve = s.server.admin("eve").await;
    eve.get(&path).await.ok(404);
    club.leave(&eve).await;
}

#[sqlx::test]
async fn leaving_deletes_how_far_someone_is(db: PgPool) {
    let s = Scene::new(db.clone()).await;
    let club = s.start().await;
    club.join(&s.bob, true).await;
    club.finish(&s.bob, 0, true).await;
    let said = s.talk(&s.ann, &club.parts[1], "hello").await;
    open(&s.bob, &said["thread_root_id"], true).await.ok(204);
    assert_eq!(stages(&db).await, (2, 1, 1));
    club.leave(&s.bob).await;
    assert_eq!(stages(&db).await, (1, 0, 0));
    let seen = club.join(&s.bob, true).await;
    assert_eq!((&seen["parts"][0]["finished"], &seen["steps"]), (&json!(false), &json!(0)));

    // Leaving the server is leaving the club.
    club.finish(&s.bob, 0, true).await;
    open(&s.bob, &said["thread_root_id"], true).await.ok(204);
    s.bob.delete(&format!("/servers/{}/members/{}", s.id, s.bob.id)).await.ok(204);
    assert_eq!(stages(&db).await, (1, 0, 0));
}

/// How many people, finished parts and opened talks are stored.
async fn stages(db: &PgPool) -> (i64, i64, i64) {
    sqlx::query_as(
        "SELECT (SELECT count(*) FROM club_people), (SELECT count(*) FROM club_marks),
             (SELECT count(*) FROM club_opens)",
    )
    .fetch_one(db)
    .await
    .unwrap()
}

#[sqlx::test]
async fn ending_a_club_deletes_every_stage_and_closes_its_talks(db: PgPool) {
    let s = Scene::new(db.clone()).await;
    let club = s.start().await;
    club.join(&s.bob, true).await;
    club.finish(&s.bob, 0, true).await;
    let said = s.talk(&s.bob, &club.parts[0], "the dragon dies").await;
    let root = &said["thread_root_id"];
    s.talk(&s.ann, &club.parts[0], "that dragon").await;
    // The start of a talk goes only once the club doesn't need it.
    s.ann.delete(&format!("/messages/{}", text(root))).await.ok(409);
    club.end(&s.bob).await.ok(403);
    club.end(&s.ann).await.ok(204);
    assert_eq!(stages(&db).await, (0, 0, 0));
    s.bob.get(&format!("/clubs/{}", club.id)).await.ok(404);
    assert_eq!(s.bob.get(&format!("/servers/{}/clubs", s.id)).await.ok(200), json!([]));
    finish(&s.bob, &club.parts[0], true).await.ok(404);
    let late = json!({ "body": "x", "club_part_id": club.parts[1] });
    s.bob.post_message(&s.channel, late).await.ok(404);

    // Also for Bob, who had finished it. A press still opens it, and people can go on there.
    let replies = format!("/messages/{}/replies", text(root));
    let page = s.bob.get(&replies).await.ok(200);
    assert_eq!(page["messages"][1]["talk"]["closed"], true);
    tells_nothing(&page["messages"][1]);
    open(&s.bob, root, true).await.ok(204);
    let page = s.bob.get(&replies).await.ok(200);
    assert_eq!(page["messages"][1]["body"], "that dragon");
    let more = json!({ "body": "yes", "thread_root_id": root });
    s.bob.post_message(&s.channel, more).await.ok(201);
    s.ann.delete(&format!("/messages/{}", text(root))).await.ok(204);
    let kept: Vec<String> =
        sqlx::query_scalar("SELECT name FROM club_parts").fetch_all(&db).await.unwrap();
    assert_eq!(kept, [""]);
    // What is left of the thread stays closed.
    s.ann.delete(&format!("/messages/{}", text(&said["id"]))).await.ok(204);
    open(&s.bob, root, false).await.ok(204);
    tells_nothing(&s.bob.get(&replies).await.ok(200)["messages"][0]);

    let title: String = sqlx::query_scalar("SELECT title FROM clubs").fetch_one(&db).await.unwrap();
    assert_eq!(title, "", "it goes with the start of the last talk");
    // Once every message is deleted, nothing is left of the club.
    for message in page["messages"].as_array().unwrap() {
        s.ann.delete(&format!("/messages/{}", text(&message["id"]))).await.ok(204);
    }
    let last = s.bob.get(&replies).await.ok(200)["messages"][0].clone();
    s.ann.delete(&format!("/messages/{}", text(&last["id"]))).await.ok(204);
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM clubs").fetch_one(&db).await.unwrap();
    assert_eq!(left, 0);

    // One where nobody wrote leaves nothing behind.
    let quiet = s.start().await;
    quiet.end(&s.ann).await.ok(204);
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM clubs").fetch_one(&db).await.unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn a_club_goes_with_its_channel(db: PgPool) {
    let s = Scene::new(db.clone()).await;
    let club = s.start().await;
    let said = s.talk(&s.ann, &club.parts[0], "hello").await;
    open(&s.bob, &said["thread_root_id"], true).await.ok(204);
    club.join(&s.bob, true).await;
    club.finish(&s.bob, 1, true).await;
    s.ann.delete(&format!("/channels/{}", s.channel)).await.ok(204);
    s.bob.get(&format!("/clubs/{}", club.id)).await.ok(404);
    club.leave(&s.bob).await;
    assert_eq!(stages(&db).await, (0, 0, 0));
}

#[sqlx::test]
async fn the_parts_can_be_changed_later(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    club.join(&s.bob, true).await;
    for part in 0..3 {
        club.finish(&s.bob, part, true).await;
    }
    let said = s.talk(&s.ann, &club.parts[0], "the dragon dies").await;
    let [first, second, third] = &club.parts[..] else { unreachable!() };
    // The first part goes, a new one comes, and the others change places.
    let parts = json!([{ "id": third, "name": "The hill" }, { "name": "New" },
                       { "id": second, "name": "The long bridge" }]);
    let body = json!({ "version": 1, "title": "Lantern Road 2", "parts": parts });
    club.change(&s.bob, body.clone()).await.ok(403);
    let mut bobs = s.live(&s.bob).await;
    let seen = club.change(&s.ann, body.clone()).await.ok(200);
    assert_eq!((&seen["title"], &seen["version"]), (&json!("Lantern Road 2"), &json!(2)));
    let names: Vec<_> = seen["parts"].as_array().unwrap().iter().map(|p| &p["name"]).collect();
    assert_eq!(names, ["The hill", "New", "The long bridge"]);
    bobs.next_of("club_changed").await;
    let seen = club.get(&s.bob).await;
    let done: Vec<_> = seen["parts"].as_array().unwrap().iter().map(|p| &p["finished"]).collect();
    assert_eq!(done, [&json!(true), &json!(false), &json!(true)]);
    // Its talk stays, and is closed for everyone.
    let old = s.message(&s.bob, &said["id"]).await;
    assert_eq!(old["talk"]["closed"], true);
    tells_nothing(&old);
    finish(&s.bob, first, true).await.ok(404);

    // Someone else was faster, a part of another club, one twice, and nothing new.
    club.change(&s.ann, body).await.ok(409);
    let other = s.start().await;
    let with = |parts: Value| json!({ "version": 2, "title": "Lantern Road 2", "parts": parts });
    club.change(&s.ann, with(json!([{ "id": other.parts[0] }]))).await.ok(400);
    club.change(&s.ann, with(json!([{ "id": first }]))).await.ok(400);
    club.change(&s.ann, with(json!([{ "id": second }, { "id": second }]))).await.ok(400);
    let now = club.get(&s.ann).await;
    let same: Vec<_> = now["parts"]
        .as_array()
        .unwrap()
        .iter()
        .map(|p| json!({ "id": p["id"], "name": p["name"] }))
        .collect();
    let same = club.change(&s.ann, with(json!(same))).await.ok(200);
    assert_eq!(same["version"], 2);
}

#[sqlx::test]
async fn who_may_start_change_and_end_one(db: PgPool) {
    let s = Scene::new(db).await;
    start(&s.bob, &s.channel, "x").await.ok(403);
    s.allow(&s.bob, json!(["make_events"])).await;
    let made = start(&s.bob, &s.channel, "Bob's").await.ok(201);
    let club = Club { id: text(&made["id"]), parts: vec![] };
    // Nor where they can't write.
    s.deny(&s.bob, json!(["send_messages"])).await;
    start(&s.bob, &s.channel, "x").await.ok(403);
    start(&s.ann, &s.ann.voice_channel(&s.id).await, "x").await.ok(409);

    // Reading and finishing still work there.
    let part = text(&made["parts"][0]["id"]);
    finish(&s.bob, &part, true).await.ok(200);

    // A moderator can change someone else's, which is in the log without its name.
    let cy = s.more(&["cy"]).await.remove(0);
    club.end(&cy).await.ok(403);
    s.allow(&cy, json!(["manage_messages"])).await;
    let body = json!({ "version": 1, "title": "Better", "parts": [{ "id": part }] });
    club.change(&cy, body).await.ok(200);
    club.end(&cy).await.ok(204);
    let log = s.ann.get(&format!("/servers/{}/log?actor_id={}", s.id, cy.id)).await.ok(200);
    let actions: Vec<_> =
        log["entries"].as_array().unwrap().iter().map(|e| text(&e["action"])).collect();
    assert_eq!(actions[..2], ["club_ended", "club_changed"]);
    assert_eq!(log["entries"][0]["user_id"], json!(s.bob.id));
    assert!(!log.to_string().contains("Better") && !log.to_string().contains("Bob's"));

    // During a timeout nobody joins or changes one.
    let club = s.start().await;
    let path = format!("/servers/{}/timeouts/{}", s.id, s.bob.id);
    s.ann.put(&path, json!({ "minutes": 5 })).await.ok(200);
    let me = format!("/clubs/{}/me", club.id);
    s.bob.put(&me, json!({ "shares": false })).await.ok(403);
    // Nor while they are new and only read.
    s.ann.delete(&path).await.ok(204);
    s.server.only_reads(&s.bob, true).await;
    let refused = s.bob.put(&me, json!({ "shares": false })).await.ok(403);
    assert_eq!(refused["error"]["code"], "new_here");
}

#[sqlx::test]
async fn titles_names_and_how_many_there_are_have_limits(db: PgPool) {
    let s = Scene::new(db).await;
    let path = format!("/channels/{}/clubs", s.channel);
    let many = |count: usize| json!(vec![json!({ "name": "é".repeat(60) }); count]);
    for (title, parts) in [
        ("", many(1)),
        ("two\nlines", many(1)),
        (&*"é".repeat(101), many(1)),
        ("x", many(0)),
        ("x", many(31)),
        ("x", json!([{ "name": "é".repeat(61) }])),
        ("x", json!([{ "name": "a\u{202E}b" }])),
    ] {
        s.ann.post(&path, json!({ "title": title, "parts": parts })).await.ok(400);
    }
    let most = json!({ "title": "é".repeat(100), "parts": many(30) });
    s.ann.post(&path, most).await.ok(201);
    sqlx::query(
        "INSERT INTO clubs (id, server_id, channel_id, title)
         SELECT gen_random_uuid(), server_id, channel_id, 'x' FROM clubs, generate_series(1, 9)",
    )
    .execute(&s.server.db)
    .await
    .unwrap();
    start(&s.ann, &s.channel, "one more").await.ok(409);

    // A part and a thread at once.
    let club: String = sqlx::query_scalar("SELECT id::text FROM club_parts LIMIT 1")
        .fetch_one(&s.server.db)
        .await
        .unwrap();
    let root = s.ann.say(&s.channel, "hi").await;
    let both = json!({ "body": "x", "club_part_id": club, "thread_root_id": root["id"] });
    s.ann.post_message(&s.channel, both).await.ok(400);
}

#[sqlx::test]
async fn sending_again_does_not_write_twice(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    let body = json!({ "body": "x", "club_part_id": club.parts[0], "nonce": Uuid::new_v4() });
    let first = s.ann.post_message(&s.channel, body.clone()).await.ok(201);
    let second = s.ann.post_message(&s.channel, body).await.ok(200);
    assert_eq!(first["id"], second["id"]);
    // Two who write first at the same moment meet in one talk.
    let say = |who: Client| {
        let (part, channel) = (club.parts[1].clone(), s.channel.clone());
        async move {
            let body = json!({ "body": "x", "club_part_id": part });
            who.post_message(&channel, body).await.ok(201)
        }
    };
    let (a, b) = tokio::join!(say(s.ann.clone()), say(s.bob.clone()));
    assert_eq!(a["thread_root_id"], b["thread_root_id"]);
    // Nobody is told of the message that starts it, and it makes nothing unread.
    let details = s.bob.get(&format!("/servers/{}", s.id)).await.ok(200);
    let channel = details["channels"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["id"] == json!(s.channel))
        .unwrap()
        .clone();
    assert_eq!((&channel["unread"], &channel["mentions"]), (&json!(0), &json!(0)));
}

#[sqlx::test]
async fn a_search_names_no_picture_in_a_closed_talk(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    let file = s.ann.announce(&s.channel, "shot.png", 5).await;
    assert_eq!(s.ann.upload(&file, b"hello".to_vec()).await, 204);
    let words = json!({ "words": "You beat the dragon" });
    s.ann.put(&format!("/files/{file}/words"), words).await.ok(204);
    let sent = json!({ "club_part_id": club.parts[0], "file_ids": [file] });
    s.ann.post_message(&s.channel, sent).await.ok(201);
    let path = format!("/servers/{}/search", s.id);
    let search = json!({ "query": "dragon" });

    let found = s.bob.post(&path, search.clone()).await.ok(200);
    assert_eq!(found["messages"].as_array().unwrap().len(), 1);
    assert_eq!(found["found_in_pictures"], json!([]));
    tells_nothing(&found);
    let found = s.ann.post(&path, search).await.ok(200);
    assert_eq!(found["found_in_pictures"], json!([file]));
}

#[sqlx::test]
async fn a_talk_holds_only_what_a_thread_can_hold(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    let fields = json!([{ "kind": "line", "name": "What", "required": true }]);
    let form = json!({ "name": "Report", "fields": fields });
    let form = s.ann.post(&format!("/channels/{}/forms", s.channel), form).await.ok(201);
    let answers = json!([{ "field_id": form["fields"][0]["id"], "value": "x" }]);
    let form = json!({ "id": form["id"], "version": form["version"], "answers": answers });
    for mut body in [
        json!({ "form": form }),
        json!({ "body": "Chess", "players": { "places": 2 } }),
        json!({ "game_vote": {
            "games": ["Chess", "Go"],
            "times": ["2099-01-02T18:00:00Z"],
            "channel_id": s.channel,
            "ends_at": "2099-01-01T18:00:00Z",
        } }),
    ] {
        body["club_part_id"] = json!(club.parts[0]);
        let error = s.ann.post_message(&s.channel, body).await.ok(400);
        // The same as in a thread, and not something wrong inside of it.
        let why = text(&error["error"]["message"]);
        assert!(why.contains("channel itself") || why.contains("outside of threads"), "{why}");
    }
    // Like a thread, it is also open where only forms start one.
    let only = json!({ "form_only": true });
    s.ann.patch(&format!("/channels/{}", s.channel), only).await.ok(204);
    s.talk(&s.bob, &club.parts[0], "the dragon dies").await;
}

#[sqlx::test]
async fn only_moderators_go_on_while_a_lockdown_is_read_only(db: PgPool) {
    let s = Scene::new(db).await;
    s.allow(&s.bob, json!(["make_events"])).await;
    let club = s.start().await;
    club.join(&s.bob, true).await;
    club.finish(&s.bob, 1, true).await;
    let own = start(&s.bob, &s.channel, "Moss").await.ok(201);
    let cara = &s.more(&["cara"]).await[0];
    let lockdown = json!({ "minutes": 60, "read_only": true });
    s.ann.post(&format!("/servers/{}/lockdown", s.id), lockdown).await.ok(201);

    let own_path = format!("/clubs/{}", text(&own["id"]));
    let changed = json!({ "version": own["version"], "title": "Hello", "parts": own["parts"] });
    for refused in [
        start(&s.bob, &s.channel, "Hello").await,
        s.bob.put(&own_path, changed).await,
        cara.put(&format!("/clubs/{}/me", club.id), json!({ "shares": true })).await,
        finish(&s.bob, &club.parts[0], true).await,
    ] {
        assert_eq!(refused.ok(403)["error"]["code"], "read_only");
    }
    // What takes something back still works, and so does reading.
    club.finish(&s.bob, 1, false).await;
    club.join(&s.bob, false).await;
    club.leave(&s.bob).await;
    s.bob.delete(&own_path).await.ok(204);
    club.finish(&s.ann, 0, true).await;
}

#[sqlx::test]
async fn a_report_takes_a_message_out_of_a_talk_and_back(db: PgPool) {
    let s = Scene::new(db.clone()).await;
    let club = s.start().await;
    let more = s.more(&["cara", "dan", "eve"]).await;
    let (cara, dan, eve) = (&more[0], &more[1], &more[2]);
    let said = s.talk(cara, &club.parts[0], "the dragon dies").await;
    let root = &said["thread_root_id"];
    let body = json!({ "message_id": said["id"], "reason": "harassment" });
    let reports = format!("/servers/{}/reports", s.id);

    // There is nothing to report in what the server wrote, or while it is closed.
    s.bob.post(&reports, body.clone()).await.ok(409);
    open(&s.bob, root, true).await.ok(204);
    let of_root = json!({ "message_id": root, "reason": "harassment" });
    s.bob.post(&reports, of_root).await.ok(409);
    let code = text(&s.bob.post(&reports, body).await.ok(201)["code"]);

    // While it is hidden, everything else in the talk goes, and the club too.
    let hidden = format!("{reports}/{code}/hidden");
    let mods = json!(["handle_reports", "manage_messages"]);
    s.allow(dan, mods).await;
    dan.put(&hidden, json!({})).await.ok(204);
    club.end(&s.ann).await.ok(204);
    s.ann.delete(&format!("/messages/{}", text(root))).await.ok(204);
    dan.delete(&hidden).await.ok(204);

    let seen = s.message(eve, &said["id"]).await;
    tells_nothing(&seen);
    assert_eq!(seen["talk"]["closed"], true);
    assert_eq!(s.message(cara, &said["id"]).await["body"], "the dragon dies");
    s.ann.delete(&format!("/messages/{}", text(&said["id"]))).await.ok(204);
    assert_eq!(stages(&db).await, (0, 0, 0));
}

#[sqlx::test]
async fn deleting_many_at_once_keeps_what_a_running_club_needs(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    let said = s.talk(&s.bob, &club.parts[0], "the dragon").await;
    let root = said["thread_root_id"].clone();
    let delete = async || {
        let body = json!({ "id": Uuid::new_v4(), "message_ids": [said["id"], root] });
        let path = format!("/channels/{}/messages/delete", s.channel);
        s.ann.post(&path, body).await.ok(200)
    };
    let done = delete().await;
    assert_eq!((&done["messages"], &done["kept_ids"]), (&json!(1), &json!([root])));
    assert_eq!(s.message(&s.ann, &root).await["deleted"], false);

    // Once it has ended, nothing needs it any more, and nothing of the club stays.
    club.end(&s.ann).await.ok(204);
    assert_eq!(delete().await["messages"], 1);
    let left = "SELECT (SELECT count(*) FROM clubs) + (SELECT count(*) FROM club_parts)";
    let left: i64 = sqlx::query_scalar(left).fetch_one(&s.server.db).await.unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn a_saved_copy_has_no_talk(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    s.ann.say(&s.channel, "hello").await;
    let file = s.ann.announce(&s.channel, "dragon.png", 5).await;
    assert_eq!(s.ann.upload(&file, b"hello".to_vec()).await, 204);
    let said = json!({ "club_part_id": club.parts[0], "file_ids": [file] });
    s.ann.post_message(&s.channel, said).await.ok(201);
    let size = s.ann.get(&format!("/channels/{}/copy", s.channel)).await.ok(200);
    assert_eq!((&size["messages"], &size["pictures"]), (&json!(1), &json!(0)));
}

#[sqlx::test]
async fn no_picture_of_a_talk_gets_on_the_wall(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    let file = s.ann.announce(&s.channel, "dragon.png", 5).await;
    assert_eq!(s.ann.upload(&file, b"hello".to_vec()).await, 204);
    let said = json!({ "club_part_id": club.parts[0], "file_ids": [file] });
    let said = s.ann.post_message(&s.channel, said).await.ok(201);
    let path = format!("/messages/{}/wall", text(&said["id"]));
    s.ann.put(&path, json!({ "up": true })).await.ok(409);
    let wall = s.bob.get(&format!("/servers/{}/wall", s.id)).await.ok(200);
    assert_eq!(wall["messages"], json!([]));
}

#[sqlx::test]
async fn files_and_links_of_a_closed_talk_are_in_no_list(db: PgPool) {
    let s = Scene::new(db).await;
    let cat = s.more(&["cat"]).await.pop().unwrap();
    let club = s.start().await;
    s.ann.say(&s.channel, "https://a.example/hello").await;
    let file = cat.announce(&s.channel, "dragon.png", 5).await;
    assert_eq!(cat.upload(&file, b"hello".to_vec()).await, 204);
    let said = json!({ "club_part_id": club.parts[0], "file_ids": [file] });
    let root = cat.post_message(&s.channel, said).await.ok(201)["thread_root_id"].clone();
    s.talk(&cat, &club.parts[0], "https://a.example/dragon").await;
    let path = format!("/channels/{}/shared", s.channel);
    let list = async |who: &Client, filter: Value| {
        let found = who.post(&path, filter).await.ok(200);
        found["entries"].as_array().unwrap().len()
    };
    let sharers = async |who: &Client| {
        let found = who.get(&format!("{path}/people")).await.ok(200);
        found["people"].as_array().unwrap().len()
    };
    assert_eq!((list(&s.bob, json!({})).await, sharers(&s.bob).await), (1, 1));
    for filter in [json!({ "kind": "pictures" }), json!({ "name": "dragon" })] {
        assert_eq!(list(&s.bob, filter).await, 0);
    }
    // Nobody is kept from their own.
    assert_eq!((list(&cat, json!({})).await, sharers(&cat).await), (3, 2));
    open(&s.bob, &root, true).await.ok(204);
    assert_eq!((list(&s.bob, json!({})).await, sharers(&s.bob).await), (3, 2));
}

#[sqlx::test]
async fn nobody_can_quote_from_a_talk_or_what_is_only_for_older_apps(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    let said = s.talk(&s.ann, &club.parts[0], "the dragon wins").await;
    let voice = s.ann.voice_channel(&s.id).await;
    let asks = json!({ "body": "chess", "players": { "places": 3, "channel_id": voice } });
    let asks = s.ann.post_message(&s.channel, asks).await.ok(201);
    for message in [said, asks] {
        assert_eq!(message["quotable"], false);
        s.ann.put(&format!("/messages/{}/quote", text(&message["id"])), json!({})).await.ok(409);
    }
    let quotes = s.bob.get(&format!("/servers/{}/quotes", s.id)).await.ok(200);
    assert!(!quotes.to_string().contains("dragon"), "{quotes}");
}

#[sqlx::test]
async fn nobody_sees_or_clears_a_file_of_a_closed_talk_to_make_space(db: PgPool) {
    let s = Scene::new(db).await;
    let cat = s.more(&["cat"]).await.pop().unwrap();
    s.ann.give_role(&s.id, &s.bob, json!(["manage_messages"])).await;
    let club = s.start().await;
    let file = cat.announce(&s.channel, "dragon.png", 5).await;
    assert_eq!(cat.upload(&file, b"hello".to_vec()).await, 204);
    let said = json!({ "club_part_id": club.parts[0], "file_ids": [file] });
    let root = cat.post_message(&s.channel, said).await.ok(201)["thread_root_id"].clone();

    let path = format!("/servers/{}/space", s.id);
    let found = async || {
        let all = json!({ "larger_than": 0, "older_than": 0 });
        let files = s.bob.post(&format!("{path}/files"), all).await.ok(200)["files"].clone();
        let now = s.bob.get(&path).await.ok(200);
        let lists = ["channels", "people", "kinds"].map(|list| now[list].as_array().unwrap().len());
        (files.as_array().unwrap().len(), now["files"].clone(), lists)
    };
    let clear = async || {
        let body = json!({ "file_ids": [file], "pinned_file_ids": [file] });
        s.bob.post(&format!("{path}/clearings"), body).await.ok(200)["files"].clone()
    };
    assert_eq!(found().await, (0, json!(0), [0, 0, 0]));
    assert_eq!(clear().await, 0);
    open(&s.bob, &root, true).await.ok(204);
    assert_eq!(found().await, (1, json!(1), [1, 1, 1]));
    assert_eq!(clear().await, 1);
}

#[sqlx::test]
async fn nothing_from_a_closed_talk_is_kept_for_later_or_unread(db: PgPool) {
    let s = Scene::new(db).await;
    let club = s.start().await;
    let said = text(&s.talk(&s.ann, &club.parts[0], "the dragon dies").await["id"]);
    let own = s.talk(&s.bob, &club.parts[0], "no spoilers").await;
    let (root, own) = (own["thread_root_id"].clone(), text(&own["id"]));
    let keep =
        async |message: &str| s.bob.put(&format!("/messages/{message}/later"), Value::Null).await;
    let unread =
        async |message: &str| s.bob.put(&format!("/messages/{message}/unread"), Value::Null).await;
    let list = async || s.bob.get("/me/later").await.ok(200);
    for message in [said.clone(), text(&root)] {
        keep(&message).await.ok(409);
        unread(&message).await.ok(409);
    }
    // Nobody is kept from their own words.
    keep(&own).await.ok(204);
    unread(&own).await.ok(204);

    open(&s.bob, &root, true).await.ok(204);
    keep(&said).await.ok(204);
    unread(&said).await.ok(204);
    assert_eq!(list().await["message_ids"], json!([said, own]));

    // Once it closes again, the list doesn't hold it any more.
    open(&s.bob, &root, false).await.ok(204);
    let left = list().await;
    tells_nothing(&left);
    assert_eq!((&left["message_ids"], &left["gone"]), (&json!([own]), &json!(1)));
    open(&s.bob, &root, true).await.ok(204);
    assert_eq!(list().await["message_ids"], json!([own]));
}
