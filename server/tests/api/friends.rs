use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, Live, TestServer, text};

async fn connect(person: &Client) -> Live {
    let mut live = person.live(json!({})).await;
    live.next_of("ready").await;
    live
}

fn path(person: &Client) -> String {
    format!("/me/friends/{}", person.id)
}

async fn add(from: &Client, to: &Client) {
    from.put(&path(to), json!({})).await.ok(204);
}

async fn list(person: &Client) -> Value {
    person.get("/me/friends").await.ok(200)
}

/// The names of the person's friends, of those who asked, and of those they asked.
async fn names(person: &Client) -> [Vec<String>; 3] {
    let all = list(person).await;
    ["friends", "received", "sent"]
        .map(|kind| all[kind].as_array().unwrap().iter().map(|p| text(&p["username"])).collect())
}

fn only(kind: usize, name: &str) -> [Vec<String>; 3] {
    let mut expected = [vec![], vec![], vec![]];
    expected[kind].push(name.to_owned());
    expected
}

const NOTHING: [Vec<String>; 3] = [vec![], vec![], vec![]];

/// Passes over what this device hears about its own friends. Connect it before the changes, and
/// call this after each: news that is still on its way would be taken for the next one.
async fn heard(live: &mut Live) {
    live.next_of("friends_changed").await;
}

/// The next thing that this device hears is the message, and so nothing came before it.
async fn heard_nothing(live: &mut Live, ann: &Client, channel: &str) {
    ann.say(channel, "hello").await;
    assert_eq!(live.next().await["kind"], "message_created");
}

#[sqlx::test]
async fn two_people_become_friends_once_both_agree(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    let [mut anns, mut bobs, mut cys] =
        [connect(&ann).await, connect(&bob).await, connect(&cy).await];

    add(&ann, &bob).await;
    anns.next_of("friends_changed").await;
    assert_eq!(bobs.next_of("friends_changed").await, json!({ "type": "friends_changed" }));
    assert_eq!(names(&ann).await, only(2, "bob"));
    assert_eq!(names(&bob).await, only(1, "ann"));

    add(&bob, &ann).await;
    anns.next_of("friends_changed").await;
    bobs.next_of("friends_changed").await;
    assert_eq!(names(&ann).await, only(0, "bob"));
    assert_eq!(names(&bob).await, only(0, "ann"));
    let friend = &list(&ann).await["friends"][0];
    assert_eq!(friend["id"], bob.id);
    assert_eq!(friend["display_name"], "bob");
    assert_eq!(friend["server_ids"], json!([id]));
    // Doing it once more changes nothing.
    add(&ann, &bob).await;
    assert_eq!(names(&ann).await, only(0, "bob"));

    ann.delete(&path(&bob)).await.ok(204);
    anns.next_of("friends_changed").await;
    bobs.next_of("friends_changed").await;
    assert_eq!(names(&ann).await, NOTHING);
    assert_eq!(names(&bob).await, NOTHING);

    // Nobody else hears or sees anything of it.
    heard_nothing(&mut cys, &ann, &channel).await;
    assert_eq!(names(&cy).await, NOTHING);
}

#[sqlx::test]
async fn a_request_can_be_taken_back(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut bobs = connect(&bob).await;
    add(&ann, &bob).await;
    bobs.next_of("friends_changed").await;
    ann.delete(&path(&bob)).await.ok(204);
    bobs.next_of("friends_changed").await;
    assert_eq!(names(&ann).await, NOTHING);
    assert_eq!(names(&bob).await, NOTHING);
    // Then it can't be accepted any more. This is a new one, the other way around.
    add(&bob, &ann).await;
    assert_eq!(names(&bob).await, only(2, "ann"));
}

#[sqlx::test]
async fn a_deleted_request_looks_unanswered_and_can_not_be_repeated(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let [mut anns, mut bobs] = [connect(&ann).await, connect(&bob).await];
    add(&ann, &bob).await;
    heard(&mut anns).await;
    heard(&mut bobs).await;
    let before = list(&ann).await;
    bob.delete(&path(&ann)).await.ok(204);
    heard(&mut bobs).await;
    assert_eq!(names(&bob).await, NOTHING);
    assert_eq!(list(&ann).await, before);
    heard_nothing(&mut anns, &ann, &channel).await;
    bobs.next_of("message_created").await;

    // Asking again, or taking it back and asking again, does not reach them.
    add(&ann, &bob).await;
    assert_eq!(list(&ann).await, before);
    ann.delete(&path(&bob)).await.ok(204);
    assert_eq!(names(&ann).await, NOTHING);
    add(&ann, &bob).await;
    assert_eq!(names(&ann).await, only(2, "bob"));
    assert_eq!(names(&bob).await, NOTHING);
    heard_nothing(&mut bobs, &ann, &channel).await;

    // Whoever deleted it can change their mind.
    add(&bob, &ann).await;
    assert_eq!(names(&bob).await, only(0, "ann"));
    assert_eq!(names(&ann).await, only(0, "bob"));
}

#[sqlx::test]
async fn someone_who_took_back_a_deleted_request_has_to_agree_again(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    add(&ann, &bob).await;
    bob.delete(&path(&ann)).await.ok(204);
    ann.delete(&path(&bob)).await.ok(204);
    add(&bob, &ann).await;
    assert_eq!(names(&bob).await, only(2, "ann"));
    assert_eq!(names(&ann).await, only(1, "bob"));
    add(&ann, &bob).await;
    assert_eq!(names(&ann).await, only(0, "bob"));
}

#[sqlx::test]
async fn blocking_ends_a_friendship_and_hides_requests(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    let [mut bobs, mut cys] = [connect(&bob).await, connect(&cy).await];
    for (from, to) in [(&ann, &bob), (&bob, &ann), (&cy, &bob)] {
        add(from, to).await;
        heard(&mut bobs).await;
    }
    heard(&mut cys).await;
    let waiting = list(&cy).await;
    for person in [&ann, &cy] {
        bob.put(&format!("/me/whispers/blocked/{}", person.id), json!({})).await.ok(204);
        heard(&mut bobs).await;
        bobs.next_of("whispers_changed").await;
    }
    assert_eq!(names(&bob).await, NOTHING);
    assert_eq!(names(&ann).await, NOTHING);
    // A request that was waiting still looks the same.
    assert_eq!(list(&cy).await, waiting);
    heard_nothing(&mut cys, &ann, &channel).await;
    bobs.next_of("message_created").await;

    // So does a new one, and it reaches nobody.
    add(&ann, &bob).await;
    assert_eq!(names(&ann).await, only(2, "bob"));
    assert_eq!(names(&bob).await, NOTHING);
    heard_nothing(&mut bobs, &ann, &channel).await;

    let refused = bob.put(&path(&ann), json!({})).await.ok(409);
    assert_eq!(refused["error"]["message"], "You blocked them. Undo that first.");
    bob.delete(&format!("/me/whispers/blocked/{}", ann.id)).await.ok(204);
    assert_eq!(names(&bob).await, NOTHING);
    add(&bob, &ann).await;
    assert_eq!(names(&bob).await, only(0, "ann"));
}

#[sqlx::test]
async fn only_people_who_share_a_server_can_be_asked(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let (elsewhere, _) = ann.create_server().await;
    let dee = server.join(&ann, &elsewhere, "dee").await;
    bob.put(&path(&bob), json!({})).await.ok(400);
    // The same answer as for an account that never was.
    let stranger = bob.put(&path(&dee), json!({})).await.ok(404);
    let nobody = format!("/me/friends/{}", uuid::Uuid::new_v4());
    assert_eq!(bob.put(&nobody, json!({})).await.ok(404), stranger);
    bob.delete(&nobody).await.ok(204);

    // Friends stay friends without a server in common, and see only each other's names.
    add(&ann, &bob).await;
    add(&bob, &ann).await;
    bob.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    let friend = &list(&ann).await["friends"][0];
    assert_eq!(friend["username"], "bob");
    assert_eq!(friend["server_ids"], json!([]));
    assert_eq!(friend["picture"], Value::Null);
}

#[sqlx::test]
async fn both_asking_at_once_makes_them_friends(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    for _ in 0..5 {
        tokio::join!(add(&ann, &bob), add(&bob, &ann));
        assert_eq!(names(&ann).await, only(0, "bob"));
        ann.delete(&path(&bob)).await.ok(204);
    }
}

#[sqlx::test]
async fn deleting_an_account_tells_its_friends(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    let [mut anns, mut cys] = [connect(&ann).await, connect(&cy).await];
    for (from, to) in [(&ann, &bob), (&bob, &ann)] {
        add(from, to).await;
        heard(&mut anns).await;
    }
    add(&cy, &bob).await;
    heard(&mut cys).await;
    let body = json!({ "password": crate::common::PASSWORD });
    bob.post("/me/delete", body).await.ok(204);
    // They also hear that bob left the server.
    for live in [&mut anns, &mut cys] {
        while live.next().await["type"] != "friends_changed" {}
    }
    assert_eq!(names(&ann).await, NOTHING);
    assert_eq!(names(&cy).await, NOTHING);
}

#[sqlx::test]
async fn nobody_can_ask_without_end(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    for _ in 0..15 {
        add(&ann, &bob).await;
        ann.delete(&path(&bob)).await.ok(204);
    }
    ann.put(&path(&bob), json!({})).await.ok(429);
}
