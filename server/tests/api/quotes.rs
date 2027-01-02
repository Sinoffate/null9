use null9_server::events::clean_up_once;
use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, Live, TestServer, text},
    emoji, free_times,
};

async fn connect(person: &Client) -> Live {
    let mut live = person.live(json!({})).await;
    live.next_of("ready").await;
    live
}

/// Saves a message as a quote.
async fn save(person: &Client, message: &Value) -> Value {
    person.put(&on(message), Value::Null).await.ok(200)
}

fn on(message: &Value) -> String {
    format!("/messages/{}/quote", text(&message["id"]))
}

fn path(quote: &Value) -> String {
    format!("/quotes/{}", text(&quote["id"]))
}

/// Types what the person said themselves, which shows at once.
async fn type_in(person: &Client, server: &str, words: &str) -> Value {
    let body = json!({ "user_id": person.id, "body": words });
    let reply = person.post(&format!("/servers/{server}/quotes"), body).await.ok(201);
    assert_eq!(reply["question_id"], Value::Null);
    reply["quote"].clone()
}

/// Asks someone about a quote of theirs, and returns the id of the question.
async fn ask(person: &Client, server: &str, said_by: &Client, words: &str) -> String {
    let body = json!({ "user_id": said_by.id, "body": words });
    let reply = person.post(&format!("/servers/{server}/quotes"), body).await.ok(201);
    assert_eq!(reply["quote"], Value::Null);
    text(&reply["question_id"])
}

/// The words of every question that waits for this person.
async fn asked(person: &Client, server: &str) -> Vec<String> {
    let page = person.get(&format!("/servers/{server}/quotes/questions")).await.ok(200);
    let questions = page["questions"].as_array().unwrap();
    let details = person.get(&format!("/servers/{server}")).await.ok(200);
    assert_eq!(details["quotes"]["questions"], questions.len());
    questions.iter().map(|question| text(&question["body"])).collect()
}

async fn answer(person: &Client, question: &str, yes: bool) -> u16 {
    person.put(&format!("/quotes/{question}/answer"), json!({ "yes": yes })).await.status
}

/// The words of every quote that this person can see, the newest first.
async fn words(person: &Client, server: &str) -> Vec<String> {
    let page = person.get(&format!("/servers/{server}/quotes")).await.ok(200);
    assert_eq!(page["has_more"], false);
    page["quotes"].as_array().unwrap().iter().map(|quote| text(&quote["body"])).collect()
}

async fn new_quotes(person: &Client, server: &str) -> Value {
    person.get(&format!("/servers/{server}")).await.ok(200)["quotes"]["new"].clone()
}

/// Long enough ago that nobody can undo it any more.
async fn wait_out_undo(db: &PgPool) {
    make_older(db, "10 seconds").await;
}

async fn make_older(db: &PgPool, by: &str) {
    for query in [
        "UPDATE quotes SET saved_at = saved_at - $1::text::interval",
        "UPDATE quote_questions SET asked_at = asked_at - $1::text::interval",
    ] {
        sqlx::query(query).bind(by).execute(db).await.unwrap();
    }
}

/// Makes a channel that only the owner and administrators see.
async fn hide(owner: &Client, server: &str, channel: &str) {
    let details = owner.get(&format!("/servers/{server}")).await.ok(200);
    let everyone = text(&details["roles"][0]["id"]);
    let body = json!({ "allow": [], "deny": ["view_channel"] });
    owner.put(&format!("/channels/{channel}/overrides/{everyone}"), body).await.ok(204);
}

#[sqlx::test]
async fn a_message_can_be_saved_as_a_quote(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = bob.say(&channel, "I never miss").await;

    let quote = save(&ann, &message).await;
    assert_eq!(quote["server_id"], json!(id));
    assert_eq!(quote["message_id"], message["id"]);
    assert_eq!(quote["channel_id"], json!(channel));
    assert_eq!(quote["user_id"], json!(bob.id));
    assert_eq!((&quote["username"], &quote["user_name"]), (&json!("bob"), &json!("bob")));
    assert_eq!(quote["body"], "I never miss");
    assert_eq!(quote["said_at"], message["created_at"]);
    assert_eq!((&quote["saved_by"], &quote["saved_by_name"]), (&json!(ann.id), &json!("ann")));
    assert!(quote["saved_at"].is_string());
    let show = async || ann.get(&format!("/messages/{}", text(&message["id"]))).await.ok(200);
    assert_eq!((&message["quote_id"], &message["quotable"]), (&Value::Null, &json!(true)));
    assert_eq!(
        (&show().await["quote_id"], &show().await["quotable"]),
        (&quote["id"], &json!(true))
    );

    // Again, by anyone, gives the one that is there.
    assert_eq!(save(&bob, &message).await["id"], quote["id"]);
    assert_eq!(words(&bob, &id).await, ["I never miss"]);

    // It is always what the message says now.
    let edit = json!({ "body": "I seldom miss" });
    bob.patch(&format!("/messages/{}", text(&message["id"])), edit).await.ok(200);
    assert_eq!(words(&ann, &id).await, ["I seldom miss"]);
    bob.delete(&format!("/messages/{}", text(&message["id"]))).await.ok(204);
    assert!(words(&ann, &id).await.is_empty());
    assert_eq!(show().await["quote_id"], Value::Null);
    ann.put(&on(&message), Value::Null).await.ok(404);
}

#[sqlx::test]
async fn a_message_without_words_or_with_many_is_no_quote(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    save(&ann, &ann.say(&channel, &"é".repeat(300)).await).await;
    let long = ann.say(&channel, &"é".repeat(301)).await;
    ann.put(&on(&long), Value::Null).await.ok(409);

    let mut messages = Vec::new();
    for body in ["", "look"] {
        let file = ann.announce(&channel, "a.txt", 5).await;
        assert_eq!(ann.upload(&file, b"hello".to_vec()).await, 204);
        let body = json!({ "body": body, "file_ids": [file] });
        messages.push(ann.post_message(&channel, body).await.ok(201));
    }
    ann.put(&on(&messages[0]), Value::Null).await.ok(409);

    // Nor is one that lost them.
    let quote = save(&ann, &messages[1]).await;
    let message = format!("/messages/{}", text(&messages[1]["id"]));
    ann.patch(&message, json!({ "body": "" })).await.ok(200);
    ann.delete(&path(&quote)).await.ok(404);

    // Nor is one that grew too long since.
    let message = ann.say(&channel, "Short").await;
    let quote = save(&ann, &message).await;
    let edit = format!("/messages/{}", text(&message["id"]));
    let same = ann.patch(&edit, json!({ "body": "é".repeat(300) })).await.ok(200);
    assert_eq!(same["quote_id"], quote["id"]);
    let longer = ann.patch(&edit, json!({ "body": "é".repeat(301) })).await.ok(200);
    assert_eq!(longer["quote_id"], Value::Null);
}

#[sqlx::test]
async fn a_quote_keeps_the_emoji_of_its_message(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let party = emoji::add(&ann, &id, "party").await;
    let message = ann.say(&channel, "We won :party:").await;
    let quote = save(&ann, &message).await;
    assert_eq!(quote["emoji"], json!({ "party": party }));
    assert_eq!(quote["emoji"], message["emoji"]);
    assert_eq!(type_in(&ann, &id, "We won").await.get("emoji"), None);
}

#[sqlx::test]
async fn what_someone_said_can_be_typed(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let quotes = format!("/servers/{id}/quotes");
    let said = json!({
        "user_id": ann.id, "body": " Left!\nNo, the other left! ", "said_at": "2026-05-01T20:00:00Z"
    });
    let quote = ann.post(&quotes, said).await.ok(201)["quote"].clone();
    assert_eq!(quote["body"], "Left!\nNo, the other left!");
    assert_eq!(quote["said_at"], "2026-05-01T20:00:00Z");
    assert_eq!((&quote["message_id"], &quote["channel_id"]), (&Value::Null, &Value::Null));
    assert_eq!((&quote["user_id"], &quote["saved_by"]), (&json!(ann.id), &json!(ann.id)));
    // Without a time, it was just now.
    let now = type_in(&bob, &id, "Me too").await;
    assert!(text(&now["said_at"]) > text(&quote["saved_at"]), "{now}");

    for (field, bad) in [
        ("body", json!(" \n ")),
        ("body", json!("a\u{202E}b")),
        ("body", json!("x".repeat(301))),
        ("body", json!("a\n".repeat(11))),
        ("said_at", json!("2999-01-01T00:00:00Z")),
        // The server could store these two, but not read them out again.
        ("said_at", json!("0000-01-01T00:00:00+01:00")),
        ("said_at", json!("9999-12-31T23:59:59-01:00")),
    ] {
        let mut body = json!({ "user_id": bob.id, "body": "Hi" });
        body[field] = bad;
        ann.post(&quotes, body).await.ok(400);
    }
    // By when it was said, not by when it was saved.
    let earlier = json!({ "user_id": ann.id, "body": "Hey", "said_at": "2020-05-01T20:00:00Z" });
    ann.post(&quotes, earlier).await.ok(201);
    assert_eq!(words(&ann, &id).await, ["Me too", "Left!\nNo, the other left!", "Hey"]);
}

#[sqlx::test]
async fn only_members_can_be_quoted_and_see_quotes(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (elsewhere, _) = ann.create_server().await;
    let dee = server.join(&ann, &elsewhere, "dee").await;
    let message = bob.say(&channel, "hello").await;
    let quote = type_in(&bob, &id, "Hi").await;

    // Someone outside could neither be told nor take it out.
    let quotes = format!("/servers/{id}/quotes");
    ann.post(&quotes, json!({ "user_id": dee.id, "body": "Hi" })).await.ok(404);
    ann.post(&quotes, json!({ "user_id": Uuid::new_v4(), "body": "Hi" })).await.ok(404);

    dee.get(&quotes).await.ok(404);
    dee.get(&format!("{quotes}/random")).await.ok(404);
    dee.put(&format!("{quotes}/seen"), Value::Null).await.ok(404);
    dee.post(&quotes, json!({ "user_id": bob.id, "body": "Hi" })).await.ok(404);
    dee.put(&on(&message), Value::Null).await.ok(404);
    dee.get(&format!("{quotes}/questions")).await.ok(404);
    dee.put(&format!("{quotes}/about-me"), json!({ "allowed": true })).await.ok(404);
    dee.delete(&path(&quote)).await.ok(404);
}

#[sqlx::test]
async fn a_quote_follows_who_can_see_its_channel(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let secret = json!({ "name": "secret", "kind": "text" });
    let secret = ann.post(&format!("/servers/{id}/channels"), secret).await.ok(201);
    let secret = text(&secret["id"]);
    let hidden = bob.say(&secret, "hidden").await;
    let quote = save(&ann, &hidden).await;
    save(&ann, &ann.say(&channel, "open").await).await;
    type_in(&ann, &id, "typed").await;
    assert_eq!(words(&bob, &id).await, ["typed", "open", "hidden"]);
    wait_out_undo(&db).await;
    assert_eq!(new_quotes(&bob, &id).await, 1);

    hide(&ann, &id, &secret).await;
    assert_eq!(words(&ann, &id).await, ["typed", "open", "hidden"]);
    assert_eq!(words(&bob, &id).await, ["typed", "open"]);
    assert_eq!(new_quotes(&bob, &id).await, 0);
    let random = format!("/servers/{id}/quotes/random");
    for _ in 0..20 {
        let picked = bob.get(&random).await.ok(200);
        assert_ne!(picked["quote"]["body"], "hidden");
    }
    bob.put(&on(&hidden), Value::Null).await.ok(404);
    bob.delete(&path(&quote)).await.ok(404);
    // A page is not short because of it, which would give it away.
    let page = bob.get(&format!("/servers/{id}/quotes?limit=2")).await.ok(200);
    assert_eq!((page["quotes"].as_array().unwrap().len(), &page["has_more"]), (2, &json!(false)));
}

#[sqlx::test]
async fn the_person_quoted_is_told(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    let message = bob.say(&channel, "I never miss").await;
    let (mut bobs, mut cys) = (connect(&bob).await, connect(&cy).await);

    // Undone right away, it reaches nobody.
    let undone = ask(&ann, &id, &bob, "Slip").await;
    ann.delete(&format!("/quotes/{undone}")).await.ok(204);

    let quote = save(&ann, &message).await;
    // Neither is told of one that was there already, or of quoting yourself.
    save(&cy, &message).await;
    type_in(&bob, &id, "Hm").await;
    let question = ask(&ann, &id, &bob, "Oops").await;
    // Every app can show that the message is in the book now.
    for live in [&mut bobs, &mut cys] {
        let event = live.next_of("message_updated").await;
        assert_eq!(event["message"]["quote_id"], quote["id"]);
        // For what bob typed about themselves.
        live.next_of("server_updated").await;
    }
    assert_eq!(new_quotes(&bob, &id).await, 0);
    assert!(asked(&bob, &id).await.is_empty());
    let told = json!({ "type": "quoted", "server_id": id, "quote_id": quote["id"] });
    assert_eq!(bobs.next().await, told);
    let told = json!({ "type": "quote_question", "server_id": id, "question_id": question });
    assert_eq!(bobs.next().await, told);

    // Someone who was away still finds out.
    assert_eq!(asked(&bob, &id).await, ["Oops"]);
    assert_eq!(new_quotes(&bob, &id).await, 1);
    assert_eq!(new_quotes(&ann, &id).await, 0);
    let news = |page: Value| -> Vec<bool> {
        let quotes = page["quotes"].as_array().unwrap().clone();
        quotes.iter().map(|quote| quote["is_new"].as_bool().unwrap()).collect()
    };
    let quotes = format!("/servers/{id}/quotes");
    assert_eq!(news(bob.get(&quotes).await.ok(200)), [false, true]);
    assert_eq!(news(ann.get(&quotes).await.ok(200)), [false, false]);

    // Also where the new ones are far down in the book.
    let page = bob.get(&format!("{quotes}?only_new=true&limit=1")).await.ok(200);
    assert_eq!((news(page.clone()), &page["has_more"]), (vec![true], &json!(false)));

    // Until one of their devices has shown them.
    ann.put(&format!("{quotes}/seen"), Value::Null).await.ok(204);
    assert_eq!(new_quotes(&bob, &id).await, 1);
    bob.put(&format!("{quotes}/seen"), Value::Null).await.ok(204);
    assert_eq!(bobs.next().await, json!({ "type": "quotes_changed", "server_id": id }));
    assert_eq!(new_quotes(&bob, &id).await, 0);
    assert_eq!(news(bob.get(&quotes).await.ok(200)), [false, false]);

    // Nobody else heard of any of it.
    ann.say(&channel, "hello").await;
    assert_eq!(cys.next().await["kind"], "message_created");
}

#[sqlx::test]
async fn the_person_quoted_can_take_it_out_for_good(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = bob.say(&channel, "I never miss").await;
    let quote = save(&ann, &message).await;
    let typed = type_in(&bob, &id, "Oops").await;
    // Not even a timeout keeps them from it.
    let timeout = format!("/servers/{id}/timeouts/{}", bob.id);
    ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    for quote in [&quote, &typed] {
        bob.delete(&path(quote)).await.ok(204);
        bob.delete(&path(quote)).await.ok(404);
    }
    ann.delete(&timeout).await.ok(204);
    assert!(words(&ann, &id).await.is_empty());

    for person in [&ann, &bob] {
        let refused = person.put(&on(&message), Value::Null).await.ok(409);
        assert!(text(&refused["error"]["message"]).contains("saved as a quote"), "{refused}");
    }
    // The message itself stays, and others of theirs can be saved.
    let left = ann.get(&format!("/messages/{}", text(&message["id"]))).await.ok(200);
    assert_eq!((&left["quote_id"], &left["quotable"]), (&Value::Null, &json!(false)));
    save(&ann, &bob.say(&channel, "Fine").await).await;

    // Undoing what they saved themselves by mistake is not for good. Later it is.
    let own = bob.say(&channel, "Me, me, me").await;
    let quote = save(&bob, &own).await;
    bob.delete(&path(&quote)).await.ok(204);
    let quote = save(&bob, &own).await;
    make_older(&db, "1 minute").await;
    bob.delete(&path(&quote)).await.ok(204);
    ann.put(&on(&own), Value::Null).await.ok(409);
    bob.delete(&format!("/messages/{}", text(&own["id"]))).await.ok(204);

    // An edit does not bring it back, and nothing of it outlives the message.
    let kept = async || {
        sqlx::query_scalar::<_, i64>("SELECT count(*) FROM refused_quotes")
            .fetch_one(&db)
            .await
            .unwrap()
    };
    let message = format!("/messages/{}", text(&message["id"]));
    bob.patch(&message, json!({ "body": "I never miss!" })).await.ok(200);
    assert_eq!(kept().await, 1);
    bob.delete(&message).await.ok(204);
    assert_eq!(kept().await, 0);
}

#[sqlx::test]
async fn others_need_a_reason_to_take_a_quote_out(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    let mo = server.join(&ann, &id, "mo").await;
    let message = bob.say(&channel, "I never miss").await;

    // Whoever saved it can, and then it can be saved again.
    let quote = save(&cy, &message).await;
    mo.delete(&path(&quote)).await.ok(403);
    cy.delete(&path(&quote)).await.ok(204);
    let quote = save(&cy, &message).await;
    let typed = type_in(&bob, &id, "Oops").await;
    mo.delete(&path(&typed)).await.ok(403);

    // A moderator can too, and the log says so without the words.
    ann.give_role(&id, &mo, json!(["manage_messages"])).await;
    mo.delete(&path(&quote)).await.ok(204);
    mo.delete(&path(&typed)).await.ok(204);
    let log = ann.get(&format!("/servers/{id}/log?action=quote_removed")).await.ok(200);
    let entries = log["entries"].as_array().unwrap();
    assert_eq!(entries.len(), 2);
    for (entry, place) in entries.iter().zip([Value::Null, json!(channel)]) {
        assert_eq!((&entry["actor_id"], &entry["user_id"]), (&json!(mo.id), &json!(bob.id)));
        assert_eq!(entry["channel_id"], place);
    }
    assert!(!log.to_string().contains("Oops") && !log.to_string().contains("never miss"));
    save(&cy, &message).await;
}

#[sqlx::test]
async fn people_choose_whether_others_may_quote_them(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = bob.say(&channel, "I never miss").await;
    let mine = async || bob.get(&format!("/servers/{id}")).await.ok(200)["quotes"].clone();
    assert_eq!(
        mine().await,
        json!({ "new": 0, "questions": 0, "any": false, "others_may_quote_me": true })
    );
    let question = ask(&ann, &id, &bob, "Oops").await;
    wait_out_undo(&db).await;
    // So that no app offers what the server would refuse.
    let quotable = async || {
        let members = ann.get(&format!("/servers/{id}/members")).await.ok(200);
        let members = members.as_array().unwrap();
        members.iter().find(|one| one["id"] == bob.id).unwrap()["quotable"].clone()
    };
    assert_eq!(quotable().await, true);
    let (mut live, mut anns) = (connect(&bob).await, connect(&ann).await);
    let switch = format!("/servers/{id}/quotes/about-me");
    bob.put(&switch, json!({ "allowed": false })).await.ok(204);
    live.next_of("quotes_changed").await;
    let told = anns.next_of("event").await;
    assert_eq!((&told["kind"], &told["user_id"]), (&json!("member_updated"), &json!(bob.id)));
    assert_eq!(quotable().await, false);
    assert_eq!(mine().await["others_may_quote_me"], false);

    let quotes = format!("/servers/{id}/quotes");
    let body = json!({ "user_id": bob.id, "body": "Oops" });
    ann.put(&on(&message), Value::Null).await.ok(409);
    ann.post(&quotes, body.clone()).await.ok(409);
    // The questions that waited are gone, and whoever asked hears nothing of it.
    assert!(asked(&bob, &id).await.is_empty());
    assert_eq!(answer(&bob, &question, true).await, 404);
    ann.delete(&format!("/quotes/{question}")).await.ok(204);
    // They still may themselves, and others are not affected.
    save(&bob, &message).await;
    type_in(&bob, &id, "Oops").await;
    ask(&bob, &id, &ann, "Hi").await;

    bob.put(&switch, json!({ "allowed": true })).await.ok(204);
    assert!(asked(&bob, &id).await.is_empty());
    ann.post(&quotes, body).await.ok(201);
}

#[sqlx::test]
async fn whoever_wants_no_quotes_loses_what_others_typed(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    for (by, about, said) in
        [(&ann, &bob, "By Ann"), (&cy, &bob, "By Cy"), (&bob, &ann, "Of Ann by Bob")]
    {
        let question = ask(by, &id, about, said).await;
        wait_out_undo(&db).await;
        assert_eq!(answer(about, &question, true).await, 204);
    }
    type_in(&bob, &id, "Bob's own").await;
    save(&ann, &bob.say(&channel, "From a message").await).await;
    // As after deleting the account of whoever typed it.
    let query = "UPDATE quotes SET saved_by = NULL WHERE body = 'By Cy'";
    assert_eq!(sqlx::query(query).execute(&db).await.unwrap().rows_affected(), 1);

    let mut live = connect(&ann).await;
    let switch = format!("/servers/{id}/quotes/about-me");
    bob.put(&switch, json!({ "allowed": false })).await.ok(204);
    while live.next_of("event").await["kind"] != "server_updated" {}
    let mut left = words(&ann, &id).await;
    left.sort();
    assert_eq!(left, ["Bob's own", "From a message", "Of Ann by Bob"]);

    // They don't come back.
    bob.put(&switch, json!({ "allowed": true })).await.ok(204);
    assert_eq!(words(&ann, &id).await.len(), 3);
}

/// How everyone but the person asked sees the server.
async fn seen_by_others(id: &str, others: &[&Client]) -> Vec<Value> {
    let mut seen = Vec::new();
    for person in others {
        for path in ["", "/quotes", "/quotes/random", "/quotes/questions", "/log"] {
            seen.push(person.get(&format!("/servers/{id}{path}")).await.body);
        }
    }
    seen
}

#[sqlx::test]
async fn a_typed_quote_waits_for_a_yes(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    let before = seen_by_others(&id, &[&ann, &cy]).await;

    let question = ask(&cy, &id, &bob, "Left!").await;
    // It can still be undone, so nobody hears of it yet.
    assert!(asked(&bob, &id).await.is_empty());
    assert_eq!(answer(&bob, &question, true).await, 404);
    wait_out_undo(&db).await;
    let page = bob.get(&format!("/servers/{id}/quotes/questions")).await.ok(200);
    let waiting = &page["questions"][0];
    assert_eq!((&waiting["id"], &waiting["body"]), (&json!(question), &json!("Left!")));
    assert_eq!((&waiting["asked_by"], &waiting["asked_by_name"]), (&json!(cy.id), &json!("cy")));
    assert_eq!(waiting["username"], "cy");
    assert_eq!(asked(&bob, &id).await, ["Left!"]);

    // Not in the book of anyone, and nobody else can do anything with it.
    assert_eq!(seen_by_others(&id, &[&ann, &cy]).await, before);
    assert!(words(&bob, &id).await.is_empty());
    for person in [&ann, &cy] {
        assert_eq!(answer(person, &question, true).await, 404);
    }
    for person in [&ann, &bob] {
        person.delete(&format!("/quotes/{question}")).await.ok(404);
    }

    assert_eq!(answer(&bob, &question, true).await, 204);
    assert!(asked(&bob, &id).await.is_empty());
    assert_eq!(answer(&bob, &question, false).await, 404);
    assert_eq!(words(&ann, &id).await, ["Left!"]);
    let quote = ann.get(&format!("/servers/{id}/quotes")).await.ok(200)["quotes"][0].clone();
    assert_eq!((&quote["user_id"], &quote["saved_by"]), (&json!(bob.id), &json!(cy.id)));
    assert_eq!(new_quotes(&bob, &id).await, 0);
    // They can change their mind.
    bob.delete(&path(&quote)).await.ok(204);
    assert!(words(&ann, &id).await.is_empty());
}

#[sqlx::test]
async fn nobody_learns_of_a_no(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    let (refused, waiting) = (ask(&cy, &id, &bob, "One").await, ask(&cy, &id, &bob, "Two").await);
    wait_out_undo(&db).await;
    let mut live = connect(&cy).await;
    let mut phone = connect(&bob).await;
    let before = seen_by_others(&id, &[&ann, &cy]).await;
    assert_eq!(answer(&bob, &refused, false).await, 204);
    assert_eq!(phone.next().await, json!({ "type": "quotes_changed", "server_id": id }));
    assert_eq!(asked(&bob, &id).await, ["Two"]);
    assert_eq!(answer(&bob, &refused, true).await, 404);
    assert_eq!(seen_by_others(&id, &[&ann, &cy]).await, before);

    // The words are gone at once, and taking the question back looks the same for both.
    let kept: Vec<Option<String>> =
        sqlx::query_scalar("SELECT body FROM quote_questions ORDER BY asked_at")
            .fetch_all(&db)
            .await
            .unwrap();
    assert_eq!(kept, [None, Some("Two".to_owned())]);
    for question in [&refused, &waiting] {
        for _ in 0..2 {
            cy.delete(&format!("/quotes/{question}")).await.ok(204);
        }
    }
    assert!(asked(&bob, &id).await.is_empty());
    ann.say(&channel, "hello").await;
    assert_eq!(live.next().await["kind"], "message_created");
    // Only the question that went away is news, and only once.
    assert_eq!(phone.next().await, json!({ "type": "quotes_changed", "server_id": id }));
    assert_eq!(phone.next().await["kind"], "message_created");
}

#[sqlx::test]
async fn someone_who_is_blocked_reaches_nobody(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    let before = ask(&cy, &id, &bob, "Before").await;
    wait_out_undo(&db).await;
    assert_eq!(asked(&bob, &id).await, ["Before"]);
    let block = format!("/me/whispers/blocked/{}", cy.id);
    let mut live = connect(&bob).await;
    bob.put(&block, json!({})).await.ok(204);
    live.next_of("whispers_changed").await;

    // For cy, everything is as always, also the limit.
    let question = ask(&cy, &id, &bob, "You smell").await;
    ask(&cy, &id, &bob, "Really").await;
    let fourth = json!({ "user_id": bob.id, "body": "Hello?" });
    cy.post(&format!("/servers/{id}/quotes"), fourth).await.ok(409);
    save(&cy, &bob.say(&channel, "Leave me alone").await).await;
    live.next_of("message_created").await;
    live.next_of("message_updated").await;
    // The last thing said comes after all that could have reached bob.
    let fine = ask(&ann, &id, &bob, "Fine").await;
    assert_eq!(live.next_of("quote_question").await["question_id"], fine);
    assert_eq!(asked(&bob, &id).await, ["Fine"]);
    for question in [&before, &question] {
        assert_eq!(answer(&bob, question, true).await, 404);
    }
    cy.delete(&format!("/quotes/{question}")).await.ok(204);
    // They still find the quote from their message in the book, and can take it out.
    assert_eq!(new_quotes(&bob, &id).await, 1);
}

#[sqlx::test]
async fn a_question_ends_after_30_days(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let question = ask(&ann, &id, &bob, "Oops").await;
    make_older(&db, "29 days").await;
    clean_up_once(&db).await.unwrap();
    assert_eq!(asked(&bob, &id).await, ["Oops"]);
    make_older(&db, "1 day").await;
    assert!(asked(&bob, &id).await.is_empty());
    assert_eq!(answer(&bob, &question, true).await, 404);
    ann.delete(&format!("/quotes/{question}")).await.ok(404);
    clean_up_once(&db).await.unwrap();
    let left: i64 =
        sqlx::query_scalar("SELECT count(*) FROM quote_questions").fetch_one(&db).await.unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn three_questions_a_day_to_one_person(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let (other, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    let code = ann.invite(&other).await;
    bob.post("/invites/accept", json!({ "code": code })).await.ok(200);

    // One that was undone at once never reached anyone.
    let undone = ask(&ann, &id, &bob, "Slip").await;
    ann.delete(&format!("/quotes/{undone}")).await.ok(204);
    // The answers make no difference, and neither does the server.
    let mut questions = Vec::new();
    for server in [&id, &id, &other] {
        questions.push(ask(&ann, server, &bob, "Oops").await);
    }
    wait_out_undo(&db).await;
    assert_eq!(answer(&bob, &questions[0], false).await, 204);
    assert_eq!(answer(&bob, &questions[1], true).await, 204);
    ann.delete(&format!("/quotes/{}", questions[2])).await.ok(204);
    let body = json!({ "user_id": bob.id, "body": "Again" });
    for server in [&id, &other] {
        let refused = ann.post(&format!("/servers/{server}/quotes"), body.clone()).await.ok(409);
        assert!(text(&refused["error"]["message"]).contains("tomorrow"), "{refused}");
    }
    ask(&ann, &id, &cy, "Oops").await;
    ask(&cy, &id, &bob, "Oops").await;
    make_older(&db, "1 day").await;
    ask(&ann, &id, &bob, "Again").await;
}

#[sqlx::test]
async fn saving_takes_what_writing_there_takes(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = ann.say(&channel, "news").await;
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let everyone = text(&details["roles"][0]["id"]);
    let body = json!({ "allow": [], "deny": ["send_messages"] });
    ann.put(&format!("/channels/{channel}/overrides/{everyone}"), body).await.ok(204);
    bob.put(&on(&message), Value::Null).await.ok(403);
    // Typed ones belong to no channel.
    ask(&bob, &id, &ann, "Hi").await;
}

#[sqlx::test]
async fn everyone_hears_when_the_book_changes(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let any = async |person: &Client| {
        person.get(&format!("/servers/{id}")).await.ok(200)["quotes"]["any"].clone()
    };
    let mut live = connect(&bob).await;

    let quote = type_in(&ann, &id, "Oops").await;
    live.next_of("server_updated").await;
    assert_eq!(any(&bob).await, true);
    ann.delete(&path(&quote)).await.ok(204);
    live.next_of("server_updated").await;
    assert_eq!(any(&bob).await, false);

    // A question tells nobody but the person asked, and a yes everyone.
    let question = ask(&ann, &id, &bob, "Hi").await;
    wait_out_undo(&db).await;
    assert_eq!((any(&ann).await, any(&bob).await), (json!(false), json!(false)));
    assert_eq!(answer(&bob, &question, true).await, 204);
    live.next_of("server_updated").await;
    live.next_of("quotes_changed").await;
    bob.delete(&format!("/quotes/{question}")).await.ok(204);
    live.next_of("server_updated").await;

    // One from a channel that someone can't see is as if it were not there.
    save(&ann, &ann.say(&channel, "Secret").await).await;
    assert_eq!(any(&bob).await, true);
    hide(&ann, &id, &channel).await;
    assert_eq!((any(&ann).await, any(&bob).await), (json!(true), json!(false)));
}

#[sqlx::test]
async fn someone_in_a_timeout_saves_nothing(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = ann.say(&channel, "hello").await;
    let timeout = format!("/servers/{id}/timeouts/{}", bob.id);
    ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    bob.put(&on(&message), Value::Null).await.ok(403);
    let body = json!({ "user_id": ann.id, "body": "Hi" });
    bob.post(&format!("/servers/{id}/quotes"), body).await.ok(403);
}

#[sqlx::test]
async fn typed_quotes_go_when_the_person_leaves(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    save(&ann, &bob.say(&channel, "written").await).await;
    let unsaved = bob.say(&channel, "written too").await;
    for (from, to, words) in [(&ann, &bob, "typed"), (&bob, &ann, "about ann")] {
        let question = ask(from, &id, to, words).await;
        wait_out_undo(&db).await;
        assert_eq!(answer(to, &question, true).await, 204);
        ask(from, &id, to, "waiting").await;
    }
    wait_out_undo(&db).await;
    // They could not take it out any more. Their messages stay, so those quotes do too.
    ann.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    assert_eq!(words(&ann, &id).await, ["about ann", "written"]);
    // Questions go in both directions.
    assert!(asked(&ann, &id).await.is_empty());
    let waiting: i64 =
        sqlx::query_scalar("SELECT count(*) FROM quote_questions WHERE body IS NOT NULL")
            .fetch_one(&db)
            .await
            .unwrap();
    assert_eq!(waiting, 0);
    // Nor could they do anything about a new one.
    ann.put(&on(&unsaved), Value::Null).await.ok(409);
}

#[sqlx::test]
async fn pages_and_a_random_one(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let quotes = format!("/servers/{id}/quotes");
    let random = format!("{quotes}/random");
    assert_eq!(ann.get(&random).await.ok(200), json!({ "quote": null }));

    for n in 1..=5 {
        type_in(&ann, &id, &n.to_string()).await;
    }
    let bodies = |page: &Value| -> Vec<String> {
        page["quotes"].as_array().unwrap().iter().map(|quote| text(&quote["body"])).collect()
    };
    let first = ann.get(&format!("{quotes}?limit=3")).await.ok(200);
    assert_eq!(
        (bodies(&first), &first["has_more"]),
        (["5", "4", "3"].map(str::to_owned).to_vec(), &json!(true))
    );
    let last = text(&first["quotes"][2]["id"]);
    let said_at = text(&first["quotes"][2]["said_at"]);
    let next = format!("{quotes}?limit=3&before={said_at}&before_id={last}");
    let second = ann.get(&next).await.ok(200);
    assert_eq!(
        (bodies(&second), &second["has_more"]),
        (["2", "1"].map(str::to_owned).to_vec(), &json!(false))
    );
    ann.get(&format!("{quotes}?before={said_at}")).await.ok(400);
    for day in ["9999-12-31T23:59:59-01:00", "0000-01-01T00:00:00%2B01:00"] {
        ann.get(&format!("{quotes}?before={day}&before_id={last}")).await.ok(400);
    }

    let mut seen = std::collections::BTreeSet::new();
    for _ in 0..60 {
        seen.insert(text(&bob.get(&random).await.ok(200)["quote"]["body"]));
    }
    assert!(seen.len() > 1, "always {seen:?}");
    // "Another one" never gives the same again.
    for _ in 0..30 {
        let other = bob.get(&format!("{random}?except={last}")).await.ok(200);
        assert_ne!(other["quote"]["id"], json!(last));
    }
}

#[sqlx::test]
async fn quotes_have_limits(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = bob.say(&channel, "hello").await;
    let quote = save(&bob, &message).await;
    for n in 0..10 {
        type_in(&ann, &id, &n.to_string()).await;
    }
    let quotes = format!("/servers/{id}/quotes");
    let body = json!({ "user_id": bob.id, "body": "One too many" });
    ann.post(&quotes, body.clone()).await.ok(429);

    sqlx::query(
        "INSERT INTO quotes (id, server_id, user_id, body, said_at)
         SELECT gen_random_uuid(), $1, $2, 'x', now() FROM generate_series(1, 4989)",
    )
    .bind(id.parse::<Uuid>().unwrap())
    .bind(bob.id.parse::<Uuid>().unwrap())
    .execute(&db)
    .await
    .unwrap();
    let refused = bob.post(&quotes, body.clone()).await.ok(409);
    assert!(text(&refused["error"]["message"]).contains("5,000"), "{refused}");
    // Asking still works, and then there is no room for a yes.
    let question = ask(&bob, &id, &ann, "Hi").await;
    wait_out_undo(&db).await;
    assert_eq!(answer(&ann, &question, true).await, 409);
    assert_eq!(asked(&ann, &id).await, ["Hi"]);
    // One that is there already is still found.
    assert_eq!(save(&bob, &message).await["id"], quote["id"]);
    bob.delete(&path(&quote)).await.ok(204);
    assert_eq!(answer(&ann, &question, true).await, 204);
}

#[sqlx::test]
async fn what_has_no_words_of_its_own_is_no_quote(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let poll = json!({ "answers": ["Yes", "No"], "several": false, "minutes": 60 });
    let form = json!({ "name": "Bug", "fields": [{ "kind": "line", "name": "What" }] });
    let form = ann.post(&format!("/channels/{channel}/forms"), form).await.ok(201);
    let answer = json!({ "field_id": form["fields"][0]["id"], "value": "It broke" });
    let filled = json!({ "id": form["id"], "version": 1, "answers": [answer] });
    for body in [
        json!({ "roll": "3d6" }),
        json!({ "body": "Raid?", "poll": poll }),
        json!({ "form": filled }),
    ] {
        let sent = ann.post_message(&channel, body).await.ok(201);
        assert_eq!(sent["quotable"], false, "{sent}");
        ann.put(&on(&sent), Value::Null).await.ok(409);
    }
    let question = json!({ "id": free_times::ask(&ann, &channel).await });
    ann.put(&on(&question), Value::Null).await.ok(409);
    let copy = json!({ "nonce": Uuid::new_v4() });
    ann.post(&format!("/channels/{channel}/copy"), copy).await.ok(201);
    let page = ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    let copied = page["messages"].as_array().unwrap().iter().find(|m| m["saved_copy"] == true);
    let copied = copied.unwrap();
    assert_eq!(copied["quotable"], false, "{copied}");
    ann.put(&on(copied), Value::Null).await.ok(409);
}

#[sqlx::test]
async fn deleting_many_takes_their_quotes_and_what_was_refused(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    for selects in [true, false] {
        let (liked, refused) = (bob.say(&channel, "Nice").await, bob.say(&channel, "Oops").await);
        save(&ann, &liked).await;
        bob.delete(&path(&save(&ann, &refused).await)).await.ok(204);
        let delete = json!({ "id": Uuid::new_v4(), "message_ids": [liked["id"], refused["id"]] });
        let (to, body) = if selects {
            (format!("/channels/{channel}/messages/delete"), delete)
        } else {
            let body = json!({ "id": Uuid::new_v4(), "hours": 1 });
            (format!("/servers/{id}/written/{}/delete", bob.id), body)
        };
        assert_eq!(ann.post(&to, body).await.ok(200)["messages"], 2);
        assert_eq!(words(&bob, &id).await, Vec::<String>::new());
        let left: (i64, i64) = sqlx::query_as(
            "SELECT (SELECT count(*) FROM quotes), (SELECT count(*) FROM refused_quotes)",
        )
        .fetch_one(&db)
        .await
        .unwrap();
        assert_eq!(left, (0, 0), "{selects}");
    }
}

#[sqlx::test]
async fn hiding_a_message_takes_its_quote_and_keeps_a_no(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (liked, refused) = (bob.say(&channel, "Nice").await, bob.say(&channel, "Oops").await);
    save(&ann, &liked).await;
    bob.delete(&path(&save(&ann, &refused).await)).await.ok(204);
    let report = async |message: &Value| {
        let body = json!({ "message_id": message["id"], "reason": "spam" });
        let sent = ann.post(&format!("/servers/{id}/reports"), body).await;
        // The open one of before also does.
        assert!([200, 201].contains(&sent.status));
        let sent = sent.body;
        format!("/servers/{id}/reports/{}", text(&sent["code"]))
    };
    for (message, may) in [(&refused, 409), (&liked, 200)] {
        let hidden = format!("{}/hidden", report(message).await);
        ann.put(&hidden, json!({})).await.ok(204);
        assert!(!words(&bob, &id).await.contains(&text(&message["body"])));
        ann.put(&on(message), Value::Null).await.ok(404);
        ann.delete(&hidden).await.ok(204);
        // Shown again, it is no quote until someone saves it, and a no still counts.
        assert!(!words(&bob, &id).await.contains(&text(&message["body"])));
        ann.put(&on(message), Value::Null).await.ok(may);
    }

    // Deleted for good after it was hidden.
    let again = report(&refused).await;
    ann.put(&format!("{again}/hidden"), json!({})).await.ok(204);
    let close = json!({ "outcome": "acted", "hidden": "delete" });
    ann.post(&format!("{again}/close"), close).await.ok(204);
    let left: i64 =
        sqlx::query_scalar("SELECT count(*) FROM refused_quotes").fetch_one(&db).await.unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn a_lockdown_keeps_the_book_as_it_is(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let message = ann.say(&channel, "hello").await;
    let question = ask(&ann, &id, &bob, "Hi").await;
    wait_out_undo(&db).await;
    let lockdown = format!("/servers/{id}/lockdown");
    ann.post(&lockdown, json!({ "minutes": 60, "read_only": true })).await.ok(201);
    bob.put(&on(&message), Value::Null).await.ok(403);
    let body = json!({ "user_id": bob.id, "body": "spam" });
    bob.post(&format!("/servers/{id}/quotes"), body).await.ok(403);
    assert_eq!(answer(&bob, &question, true).await, 403);
    // A no works all the same.
    assert_eq!(answer(&bob, &question, false).await, 204);
}
