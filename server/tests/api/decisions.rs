//! Messages that people marked as decisions.

use crate::common::{Client, Reply, TestServer, text};
use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

async fn mark(who: &Client, message: &str, body: Value) -> Reply {
    who.put(&format!("/messages/{message}/decision"), body).await
}

/// Marks it, with this line, and returns the id of the decision.
async fn decide(who: &Client, message: &str, line: &str) -> String {
    text(&mark(who, message, json!({ "line": line })).await.ok(200)["id"])
}

async fn say(who: &Client, channel: &str, body: &str) -> String {
    text(&who.say(channel, body).await["id"])
}

async fn take_off(who: &Client, decision: &str) -> Reply {
    who.delete(&format!("/decisions/{decision}")).await
}

async fn list(who: &Client, channel: &str) -> Vec<Value> {
    let list = who.get(&format!("/channels/{channel}/decisions")).await.ok(200);
    list["decisions"].as_array().unwrap().clone()
}

async fn lines(who: &Client, channel: &str) -> Vec<String> {
    list(who, channel).await.iter().map(|decision| text(&decision["line"])).collect()
}

async fn deny(ann: &Client, channel: &str, who: &Client, denied: &str) {
    let own = format!("/channels/{channel}/overrides/members/{}", who.id);
    ann.put(&own, json!({ "deny": [denied] })).await.ok(204);
}

#[sqlx::test]
async fn the_list_has_the_newest_first_and_leads_to_the_message(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let first = ann.say(&channel, "ok, let's do that").await;
    assert!(first.get("decision").is_none(), "{first}");
    let first = text(&first["id"]);
    let reply = json!({ "body": "in a thread", "thread_root_id": first });
    let reply = text(&ann.post_message(&channel, reply).await.ok(201)["id"]);

    let marked = mark(&bob, &first, json!({ "line": "  We play on Fridays " })).await.ok(200);
    assert_eq!(marked["line"], "We play on Fridays");
    mark(&ann, &reply, json!({})).await.ok(200);
    let found = list(&ann, &channel).await;
    assert_eq!(found.len(), 2);
    assert_eq!((&found[0]["line"], &found[0]["message"]["id"]), (&json!(""), &json!(reply)));
    let older = &found[1];
    assert_eq!(older["message"]["body"], "ok, let's do that");
    assert_eq!((&older["marked_by"], &older["marked_by_name"]), (&json!(bob.id), &json!("bob")));
    assert_eq!((&older["replaces"], &older["replaced_by"]), (&Value::Null, &Value::Null));
    assert!(older["marked_at"].is_string());
    let sign = json!({
        "id": older["id"], "line": "We play on Fridays", "marked_by": bob.id,
        "marked_by_name": "bob", "replaced_by": null,
    });
    let shown = ann.get(&format!("/messages/{first}")).await.ok(200);
    assert_eq!(shown["decision"], sign);

    let page = format!("/channels/{channel}/decisions?limit=1");
    let newest = ann.get(&page).await.ok(200);
    assert_eq!(newest["has_more"], true);
    let next = format!("{page}&before={}", newest["decisions"][0]["seq"]);
    let next = ann.get(&next).await.ok(200);
    assert_eq!((&next["has_more"], &next["decisions"][0]["id"]), (&json!(false), &older["id"]));
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200)["has_decisions"], true);
}

#[sqlx::test]
async fn only_whoever_marked_it_can_change_the_line(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = say(&ann, &channel, "yes").await;
    let decision = decide(&bob, &message, "Fridays").await;
    say(&ann, &channel, "later").await;
    let before = list(&ann, &channel).await;
    assert_eq!(decide(&bob, &message, "Fridays").await, decision);
    assert_eq!(list(&ann, &channel).await, before);
    assert_eq!(decide(&bob, &message, "Saturdays").await, decision);
    // Not even the owner puts words in someone's mouth.
    mark(&ann, &message, json!({ "line": "Sundays" })).await.ok(409);
    let after = list(&ann, &channel).await;
    assert_eq!(after.len(), 1);
    assert_eq!((&after[0]["line"], &after[0]["seq"]), (&json!("Saturdays"), &before[0]["seq"]));
    mark(&bob, &message, json!({ "line": "x".repeat(201) })).await.ok(400);
    mark(&bob, &message, json!({ "line": "two\nlines" })).await.ok(400);
}

#[sqlx::test]
async fn a_decision_can_replace_an_older_one(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let mut messages = Vec::new();
    let mut ids = Vec::new();
    for line in ["Mondays", "Tuesdays", "Wednesdays"] {
        let message = say(&ann, &channel, "a plan").await;
        ids.push(decide(&ann, &message, line).await);
        messages.push(message);
    }
    let replace = async |new: usize, old: Value| {
        let line = ["Mondays", "Tuesdays", "Wednesdays"][new];
        mark(&ann, &messages[new], json!({ "line": line, "replaces": old })).await
    };
    // The newest first, as the places of what each replaces and is replaced by.
    let links = async || -> Vec<(Option<usize>, Option<usize>)> {
        let place = |id: &Value| ids.iter().position(|known| json!(known) == *id);
        let found = list(&ann, &channel).await;
        found.iter().map(|d| (place(&d["replaces"]), place(&d["replaced_by"]))).collect()
    };
    replace(1, json!(ids[0])).await.ok(200);
    replace(2, json!(ids[1])).await.ok(200);
    assert_eq!(links().await, [(Some(1), None), (Some(0), Some(2)), (None, Some(1))]);
    let shown = ann.get(&format!("/messages/{}", messages[0])).await.ok(200);
    assert_eq!(shown["decision"]["replaced_by"], json!(ids[1]));

    // A newer one, itself, one that is replaced already, and ones that are not in the channel.
    let (other, elsewhere) = ann.create_server().await;
    assert_ne!(other, id);
    let elsewhere = decide(&ann, &say(&ann, &elsewhere, "x").await, "").await;
    let nowhere = Uuid::new_v4().to_string();
    for (new, old) in [(0, &ids[2]), (0, &ids[0]), (2, &ids[0]), (2, &elsewhere), (2, &nowhere)] {
        replace(new, json!(old)).await.ok(409);
    }
    assert_eq!(links().await, [(Some(1), None), (Some(0), Some(2)), (None, Some(1))]);

    // What the one in the middle replaced doesn't hold again because of this.
    take_off(&ann, &ids[1]).await.ok(204);
    assert_eq!(links().await, [(Some(0), None), (None, Some(2))]);
    replace(2, Value::Null).await.ok(200);
    assert_eq!(links().await, [(None, None), (None, None)]);
    replace(2, json!(ids[0])).await.ok(200);
    take_off(&ann, &ids[2]).await.ok(204);
    assert_eq!(links().await, [(None, None)]);
}

#[sqlx::test]
async fn it_takes_writing_to_mark_and_a_moderator_to_take_off_those_of_others(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let message = say(&ann, &channel, "the secret words").await;
    let second = say(&ann, &channel, "x").await;
    let decision = decide(&bob, &message, "secret line").await;
    take_off(&cat, &decision).await.ok(403);
    deny(&ann, &channel, &bob, "send_messages").await;
    mark(&bob, &second, json!({})).await.ok(403);
    mark(&bob, &message, json!({ "line": "new" })).await.ok(403);
    assert_eq!(lines(&bob, &channel).await, ["secret line"]);
    // Like their own message, they can always take this back.
    take_off(&bob, &decision).await.ok(204);
    take_off(&bob, &decision).await.ok(404);
    let log = format!("/servers/{id}/log?action=decision_removed");
    assert_eq!(ann.get(&log).await.ok(200)["entries"], json!([]));

    let decision = decide(&cat, &message, "secret line").await;
    take_off(&ann, &decision).await.ok(204);
    assert!(list(&ann, &channel).await.is_empty());
    assert!(ann.get(&format!("/messages/{message}")).await.ok(200).get("decision").is_none());
    let log = ann.get(&log).await.ok(200);
    let entry = &log["entries"][0];
    assert_eq!((&entry["actor_id"], &entry["user_id"]), (&json!(ann.id), &json!(cat.id)));
    assert_eq!(entry["channel_id"], json!(channel));
    assert_eq!(entry["details"]["message_id"], json!(message));
    assert!(!log.to_string().contains("secret"));
}

#[sqlx::test]
async fn whoever_cannot_see_the_channel_learns_nothing(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let message = say(&bob, &channel, "x").await;
    let decision = decide(&bob, &message, "hidden").await;
    deny(&ann, &channel, &bob, "view_channel").await;
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    decide(&ann, &say(&ann, &channel, "y").await, "hidden too").await;
    for who in [&bob, &eve] {
        who.get(&format!("/channels/{channel}/decisions")).await.ok(404);
        mark(who, &message, json!({})).await.ok(404);
        take_off(who, &decision).await.ok(404);
    }

    // As an app that comes back with the last event it saw, after the channel is gone.
    ann.delete(&format!("/channels/{channel}")).await.ok(204);
    ann.patch(&format!("/servers/{id}"), json!({ "name": "Later" })).await.ok(204);
    let mut back = bob.live(json!({ (id.as_str()): 0 })).await;
    back.next_of("ready").await;
    for live in [&mut live, &mut back] {
        loop {
            let event = live.next_of("event").await;
            let kind = event["kind"].as_str().unwrap();
            assert!(kind != "decisions_changed" && !kind.starts_with("message_"), "{event}");
            if kind == "server_updated" {
                break;
            }
        }
    }
    let left = "SELECT count(*) FROM decisions";
    assert_eq!(sqlx::query_scalar::<_, i64>(left).fetch_one(&server.db).await.unwrap(), 0);
}

#[sqlx::test]
async fn others_see_it_live_and_nothing_becomes_unread(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let old = say(&ann, &channel, "old").await;
    let new = ann.say(&channel, "new").await;
    let older = decide(&ann, &old, "").await;
    let mut live = bob.live(json!({})).await;
    live.next_of("ready").await;
    let read = json!({ "seq": new["seq"] });
    bob.put(&format!("/channels/{channel}/read"), read).await.ok(204);
    live.next_of("channel_read").await;
    let new = text(&new["id"]);

    let body = json!({ "line": "it is <@everyone>", "replaces": older });
    let decision = text(&mark(&ann, &new, body.clone()).await.ok(200)["id"]);
    // Again changes nothing, so nobody hears of it.
    mark(&ann, &new, body).await.ok(200);
    // Who has what sign after each of the two.
    for (is_marked, replaced_by) in [(true, json!(decision)), (false, Value::Null)] {
        if !is_marked {
            // Not before the news of the first was there: it shows a message as it is by then.
            take_off(&ann, &decision).await.ok(204);
        }
        let event = live.next_of("event").await;
        assert_eq!(
            (&event["kind"], &event["message"]["id"]),
            (&json!("message_updated"), &json!(new))
        );
        assert_eq!(event["message"].get("decision").is_some(), is_marked);
        assert_eq!(event["message"]["edited_at"], Value::Null);
        let event = live.next_of("event").await;
        assert_eq!(
            (&event["kind"], &event["message"]["id"]),
            (&json!("message_updated"), &json!(old))
        );
        assert_eq!(event["message"]["decision"]["replaced_by"], replaced_by);
        let event = live.next_of("event").await;
        assert_eq!(event["kind"], "decisions_changed");
        assert_eq!(event["channel_id"], json!(channel));
        assert!(event.get("user_id").is_none() && event.get("message").is_none(), "{event}");
    }
    ann.say(&channel, "end").await;
    let event = live.next_of("event").await;
    assert_eq!((&event["kind"], event.get("channel_id")), (&json!("message_created"), None));

    let details = bob.get(&format!("/servers/{id}")).await.ok(200);
    let channels = details["channels"].as_array().unwrap();
    let shown = channels.iter().find(|c| c["id"] == json!(channel)).unwrap();
    // Only the message at the end.
    assert_eq!((&shown["unread"], &shown["mentions"]), (&json!(1), &json!(0)));
}

#[sqlx::test]
async fn deleting_the_message_takes_its_words_out(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let number = "my number is 555 0100 123";
    let copied = say(&bob, &channel, number).await;
    let own = say(&bob, &channel, number).await;
    let edited = say(&bob, &channel, number).await;
    let first = decide(&ann, &copied, "Number is 555-0100-123").await;
    mark(&ann, &own, json!({ "line": "Call Bob", "replaces": first })).await.ok(200);
    decide(&ann, &edited, "555 0100 123").await;
    // The words stay copied after the message was edited, also in a longer line.
    let nothing = json!({ "body": "never mind" });
    bob.patch(&format!("/messages/{edited}"), nothing).await.ok(200);
    decide(&ann, &edited, "Write down: 555 0100 123").await;
    // The answers of a poll are words of the message too.
    let poll = json!({ "answers": ["Friday at eight", "never"], "several": false, "minutes": 60 });
    let poll = json!({ "body": "When?", "poll": poll });
    let poll = text(&bob.post_message(&channel, poll).await.ok(201)["id"]);
    decide(&ann, &poll, "We play Friday at eight").await;
    let file = bob.announce(&channel, "blueprint of the base.png", 5).await;
    assert_eq!(bob.upload(&file, b"hello".to_vec()).await, 204);
    let file = bob.post_message(&channel, json!({ "file_ids": [file] })).await.ok(201);
    let file = text(&file["id"]);
    decide(&ann, &file, "Blueprint of the base").await;

    let mut live = ann.live(json!({})).await;
    live.next_of("ready").await;
    for message in [&copied, &own, &edited, &poll, &file] {
        bob.delete(&format!("/messages/{message}")).await.ok(204);
        assert_eq!(live.next_of("event").await["kind"], "decisions_changed");
        assert_eq!(live.next_of("event").await["kind"], "message_updated");
        mark(&ann, message, json!({})).await.ok(404);
    }
    let found = list(&ann, &channel).await;
    assert!(found.iter().all(|decision| decision["message"].is_null()));
    assert_eq!(lines(&ann, &channel).await, ["", "", "", "Call Bob", ""]);
    // What it replaced stays crossed out.
    assert_eq!(found[4]["replaced_by"], found[3]["id"]);
    let left = "SELECT count(*) FROM decisions d WHERE is_copied OR message_id IS NOT NULL
                    OR d::text LIKE '%555_0100_123%'";
    assert_eq!(sqlx::query_scalar::<_, i64>(left).fetch_one(&server.db).await.unwrap(), 0);
    // One without a message can still be taken off, and tells people.
    take_off(&ann, &text(&found[0]["id"])).await.ok(204);
    assert_eq!(live.next_of("event").await["kind"], "decisions_changed");
}

#[sqlx::test]
async fn the_chat_of_a_stream_has_no_decisions(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let voice = ann.voice_channel(&id).await;
    let body = json!({ "title": "game", "nonce": Uuid::new_v4() });
    let stream = ann.post(&format!("/channels/{voice}/streams"), body).await.ok(201);
    mark(&ann, &text(&stream["id"]), json!({})).await.ok(409);
    assert!(list(&ann, &voice).await.is_empty());
}
