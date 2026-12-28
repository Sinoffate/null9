use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, Live, TestServer};

fn playing(name: &str) -> Value {
    json!({ "name": name, "details": "Ranked", "party": [2, 4], "since": 1_700_000_000 })
}

fn says(activity: Value) -> Value {
    json!({ "type": "activity", "activity": activity })
}

/// Waits until this is what everyone in the server is said to play.
async fn wait_for(live: &mut Live, server: &str, activities: Value) {
    loop {
        let news = live.next_presence().await;
        if news["server_id"] == server && news["activities"] == activities {
            return;
        }
    }
}

fn only(person: &Client, activity: Value) -> Value {
    json!({ (person.id.as_str()): activity })
}

#[sqlx::test]
async fn people_who_share_a_server_see_what_someone_plays(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (elsewhere, _) = ann.create_server().await;
    let cy = server.join(&ann, &elsewhere, "cy").await;
    let (mut anns, mut cys) = (ann.live(json!({})).await, cy.live(json!({})).await);
    let mut bobs = bob.live(json!({})).await;

    // Whatever else an app adds stays behind.
    let mut game = playing("Hollow Hills");
    game["secret"] = json!("join me");
    bobs.say(says(game)).await;
    wait_for(&mut anns, &id, only(&bob, playing("Hollow Hills"))).await;

    // Cy shares a server with Ann only.
    anns.say(says(playing("Tiny Trains"))).await;
    loop {
        let news = cys.next_presence().await;
        assert!(news["activities"].get(&bob.id).is_none());
        if news["activities"] == only(&ann, playing("Tiny Trains")) {
            break;
        }
    }

    anns.say(says(Value::Null)).await;
    wait_for(&mut anns, &id, only(&bob, playing("Hollow Hills"))).await;
    // Losing the connection ends it too.
    drop(bobs);
    wait_for(&mut anns, &id, Value::Null).await;
}

#[sqlx::test]
async fn the_end_always_counts_and_what_is_not_allowed_shows_nothing(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let mut anns = ann.live(json!({})).await;

    anns.say(says(playing("a"))).await;
    wait_for(&mut anns, &id, only(&ann, playing("a"))).await;
    anns.say(says(playing("a\u{202E}b"))).await;
    wait_for(&mut anns, &id, Value::Null).await;

    for number in 0..20 {
        anns.say(says(playing(&format!("game {number}")))).await;
    }
    // The first few came through, and the rest were too many.
    wait_for(&mut anns, &id, only(&ann, playing("game 2"))).await;
    anns.say(says(Value::Null)).await;
    wait_for(&mut anns, &id, Value::Null).await;
}
