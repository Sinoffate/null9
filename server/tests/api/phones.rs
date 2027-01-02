use std::time::Duration;

use crate::{
    common::{Client, Live, TestServer, text},
    presence::{Media, device},
};
use serde_json::{Value, json};
use sqlx::PgPool;
use tokio::time;

/// The texts to notify about, newest first.
async fn notices(phone: &mut Live) -> Vec<String> {
    let told = phone.next().await;
    told["notices"].as_array().unwrap().iter().map(|n| text(&n["body"])).collect()
}

/// Fails if the phone hears anything in the time that a change takes to reach it.
async fn hears_nothing(phone: &mut Live) {
    let heard = time::timeout(Duration::from_secs(5), phone.next()).await;
    assert!(heard.is_err(), "{heard:?}");
}

struct Setup {
    server: TestServer,
    ann: Client,
    bob: Client,
    id: String,
    channel: String,
    mention: String,
}

async fn setup(db: PgPool) -> Setup {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mention = format!("<@{}>", bob.id);
    Setup { server, ann, bob, id, channel, mention }
}

#[sqlx::test]
async fn a_phone_never_gets_a_spoiler(db: PgPool) {
    let Setup { server: _server, ann, bob, channel, mention, .. } = setup(db).await;
    let mut phone = bob.quiet().await;
    assert_eq!(phone.next().await, json!({ "notices": [] }));

    ann.say(&channel, &format!("{mention} the end: ||he burns the map||!")).await;
    assert_eq!(notices(&mut phone).await, [format!("{mention} the end: [Spoiler]!")]);
    // Its end lies past what a phone gets.
    let long = "he burns it ".repeat(60);
    ann.say(&channel, &format!("{mention} ||{long}|| and more")).await;
    assert_eq!(notices(&mut phone).await, [format!("{mention} [Spoiler] and more")]);
    ann.say(&channel, &format!("{mention} {}", "é".repeat(600))).await;
    assert_eq!(notices(&mut phone).await[0].chars().count(), 500);
}

#[sqlx::test]
async fn a_phone_hears_only_what_to_notify_about(db: PgPool) {
    let Setup { server: _server, ann, bob, id, channel, mention, .. } = setup(db).await;
    let mut phone = bob.quiet().await;
    assert_eq!(phone.next().await, json!({ "notices": [] }));

    ann.say(&channel, "nothing special").await;
    bob.say(&channel, &format!("{mention} by myself")).await;
    hears_nothing(&mut phone).await;

    // A run of messages is one notification.
    ann.say(&channel, &format!("{mention} one")).await;
    let sent = ann.say(&channel, &format!("{mention} two")).await;
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let expected = json!({ "notices": [{
        "message_id": sent["id"], "seq": sent["seq"], "body": sent["body"],
        "server_id": id, "server_name": details["name"],
        "channel_id": channel, "channel_name": details["channels"][0]["name"],
        "thread_root_id": null, "author_name": sent["author_name"],
        "names": { &bob.id: "bob" },
    }] });
    assert_eq!(phone.next().await, expected);

    // It can connect again without missing any.
    assert_eq!(bob.quiet().await.next().await, expected);

    // Reading on another device clears it.
    bob.put(&format!("/channels/{channel}/read"), json!({ "seq": sent["seq"] })).await.ok(204);
    assert_eq!(phone.next().await, json!({ "notices": [] }));
}

#[sqlx::test]
async fn what_is_read_at_once_elsewhere_never_reaches_the_phone(db: PgPool) {
    let Setup { server: _server, ann, bob, channel, mention, .. } = setup(db).await;
    let mut phone = bob.quiet().await;
    phone.next().await;
    let sent = ann.say(&channel, &mention).await;
    bob.put(&format!("/channels/{channel}/read"), json!({ "seq": sent["seq"] })).await.ok(204);
    hears_nothing(&mut phone).await;
}

#[sqlx::test]
async fn followed_threads_notify_apart_from_their_channel(db: PgPool) {
    let Setup { server: _server, ann, bob, channel, mention, .. } = setup(db).await;
    let mut phone = bob.quiet().await;
    phone.next().await;
    let root = text(&bob.say(&channel, "a question").await["id"]);
    let reply = json!({ "body": "an answer", "thread_root_id": root });
    let reply = ann.post_message(&channel, reply).await.ok(201);
    assert_eq!(notices(&mut phone).await, ["an answer"]);
    ann.say(&channel, &mention).await;
    assert_eq!(notices(&mut phone).await, [mention.as_str(), "an answer"]);
    bob.put(&format!("/messages/{root}/read"), json!({ "seq": reply["seq"] })).await.ok(204);
    assert_eq!(notices(&mut phone).await, [mention.as_str()]);

    bob.put(&format!("/messages/{root}/follow"), json!({ "following": false })).await.ok(204);
    let reply = json!({ "body": "one more", "thread_root_id": root });
    ann.post_message(&channel, reply).await.ok(201);
    hears_nothing(&mut phone).await;
}

#[sqlx::test]
async fn the_settings_count_at_once(db: PgPool) {
    let Setup { server: _server, ann, bob, id, channel, mention, .. } = setup(db).await;
    let mut phone = bob.quiet().await;
    phone.next().await;
    ann.say(&channel, "plain").await;
    let level = async |path: &str, level: Value| {
        bob.put(path, json!({ "level": level })).await.ok(204);
    };
    let server = format!("/servers/{id}/notifications");
    let own = format!("/channels/{channel}/notifications");
    level(&server, json!("all")).await;
    assert_eq!(notices(&mut phone).await, ["plain"]);
    ann.say(&channel, "another").await;
    assert_eq!(notices(&mut phone).await, ["another"]);
    level(&own, json!("nothing")).await;
    assert!(notices(&mut phone).await.is_empty());
    ann.say(&channel, &mention).await;
    hears_nothing(&mut phone).await;

    level(&own, Value::Null).await;
    assert_eq!(notices(&mut phone).await, [mention.as_str()]);
    bob.put("/me/do-not-disturb", json!({ "on": true })).await.ok(204);
    assert!(notices(&mut phone).await.is_empty());
}

#[sqlx::test]
async fn a_mute_counts_whatever_the_level_is(db: PgPool) {
    let Setup { server: _server, ann, bob, id, channel, mention } = setup(db).await;
    let mut phone = bob.quiet().await;
    phone.next().await;
    let own = format!("/channels/{channel}/notifications");
    bob.put(&own, json!({ "level": "all" })).await.ok(204);
    ann.say(&channel, &mention).await;
    assert_eq!(notices(&mut phone).await, [mention.as_str()]);
    for path in [format!("/servers/{id}/notifications/mute"), format!("{own}/mute")] {
        bob.put(&path, json!({ "on": true })).await.ok(204);
        assert!(notices(&mut phone).await.is_empty());
        ann.say(&channel, &mention).await;
        hears_nothing(&mut phone).await;
        bob.put(&path, json!({ "on": false })).await.ok(204);
        assert_eq!(notices(&mut phone).await, [mention.as_str()]);
    }
}

#[sqlx::test]
async fn a_lost_or_changed_message_is_taken_back(db: PgPool) {
    let Setup { server: _server, ann, bob, id, channel, mention, .. } = setup(db).await;
    let mut phone = bob.quiet().await;
    phone.next().await;
    let sent = text(&ann.say(&channel, "typo").await["id"]);
    let path = format!("/messages/{sent}");
    ann.patch(&path, json!({ "body": mention })).await.ok(200);
    assert_eq!(notices(&mut phone).await, [mention.as_str()]);
    ann.delete(&path).await.ok(204);
    assert!(notices(&mut phone).await.is_empty());

    // Losing sight of the channel, and what is said there afterwards.
    ann.say(&channel, &mention).await;
    assert_eq!(notices(&mut phone).await, [mention.as_str()]);
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let everyone = text(&details["roles"][0]["id"]);
    let limit = format!("/channels/{channel}/overrides/{everyone}");
    ann.put(&limit, json!({ "deny": ["view_channel"] })).await.ok(204);
    assert!(notices(&mut phone).await.is_empty());
    ann.say(&channel, &format!("{mention} secret")).await;
    hears_nothing(&mut phone).await;
    assert!(notices(&mut bob.quiet().await).await.is_empty());
}

#[sqlx::test]
async fn joining_and_leaving_a_server_count_too(db: PgPool) {
    let Setup { server, ann, id, channel, .. } = setup(db).await;
    let (other, _) = ann.create_server().await;
    let cat = server.join(&ann, &other, "cat").await;
    let mut phone = cat.quiet().await;
    phone.next().await;
    let code = ann.invite(&id).await;
    cat.post("/invites/accept", json!({ "code": code })).await;
    let mention = format!("<@{}>", cat.id);
    ann.say(&channel, &mention).await;
    assert_eq!(notices(&mut phone).await, [mention.as_str()]);
    ann.delete(&format!("/servers/{id}/members/{}", cat.id)).await.ok(204);
    assert!(notices(&mut phone).await.is_empty());
    ann.say(&channel, &mention).await;
    hears_nothing(&mut phone).await;
}

#[sqlx::test]
async fn ending_the_session_closes_it_at_once(db: PgPool) {
    let Setup { server, bob, .. } = setup(db).await;
    let phone = server.sign_in("bob").await;
    let mut quiet = phone.quiet().await;
    quiet.next().await;
    let sessions = bob.get("/me/sessions").await.ok(200);
    let other = sessions.as_array().unwrap().iter().find(|s| s["current"] == false).unwrap();
    bob.delete(&format!("/me/sessions/{}", text(&other["id"]))).await.ok(204);
    assert_eq!(quiet.next().await, 4001);
}

#[sqlx::test]
async fn a_phone_in_a_pocket_is_not_online(db: PgPool) {
    let Setup { server: _server, ann, bob, id, .. } = setup(db).await;
    let mut phone = bob.quiet().await;
    phone.next().await;
    let mut live = ann.live(json!({})).await;
    live.wait_for_presence(&id, &[&ann], json!({})).await;
}

#[sqlx::test]
async fn a_quiet_connection_shows_that_it_is_alive(db: PgPool) {
    let Setup { server: _server, bob, .. } = setup(db).await;
    let mut phone = bob.quiet().await;
    assert_eq!(phone.next().await, json!({ "notices": [] }));
    time::sleep(Duration::from_secs(25)).await;
    assert_eq!(phone.next().await, json!({}));
}

/// Asks who is in the channels, over a new connection, because each answers once a minute.
async fn calls(phone: &Client, channels: &[&str], names: bool) -> Value {
    let mut quiet = phone.quiet().await;
    quiet.next().await;
    quiet.say(json!({ "calls": { "channels": channels, "names": names } })).await;
    quiet.next().await["calls"].take()
}

#[sqlx::test]
async fn a_phone_that_asks_hears_who_is_in_the_channels_it_chose(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, text_channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let lounge = ann.voice_channel(&id).await;
    let make = async |name: &str| {
        let body = json!({ "name": name, "kind": "voice" });
        text(&ann.post(&format!("/servers/{id}/channels"), body).await.ok(201)["id"])
    };
    let (office, nobody_there) = (make("Office").await, make("Empty").await);
    let mut phone = bob.quiet().await;
    phone.next().await;

    let mut anns = ann.live(json!({})).await;
    let mut there = vec![device(&ann, json!([])).await];
    for name in ["dan", "cat", "fay"] {
        there.push(device(&server.join(&ann, &id, name).await, json!([])).await);
    }
    media.set(json!({
        (lounge.as_str()): there,
        (office.as_str()): [device(&bob, json!([])).await],
    }));
    let in_calls = async |live: &mut Live, wanted: &[&str]| {
        let mut wanted: Vec<&str> = wanted.to_vec();
        wanted.sort();
        let wait = async {
            loop {
                let told = live.next_of_any().await;
                if told["type"] != "presence" {
                    continue;
                }
                if told["calls"].as_object().unwrap().keys().eq(wanted.iter()) {
                    return;
                }
            }
        };
        time::timeout(Duration::from_secs(10), wait).await.unwrap();
    };
    in_calls(&mut anns, &[&lounge, &office]).await;
    // Nothing comes to a phone that did not ask.
    hears_nothing(&mut phone).await;

    let all =
        [lounge.as_str(), &nobody_there, &text_channel, "00000000-0000-4000-8000-000000000000"];
    let alone = json!({ (lounge.as_str()): { "count": 4 } });
    assert_eq!(calls(&bob, &all, false).await, alone);
    let named = calls(&bob, &all, true).await;
    assert_eq!(named.as_object().unwrap().len(), 1);
    assert_eq!(named[&lounge]["count"], 4);
    let people = named[&lounge]["people"].as_array().unwrap();
    let names: Vec<_> = people.iter().map(|person| text(&person["name"])).collect();
    assert_eq!(names, ["ann", "cat", "dan"]);
    assert_eq!(people[0], json!({ "user_id": ann.id, "name": "ann" }));

    // Someone from elsewhere learns nothing, and neither does someone it is hidden from.
    assert_eq!(calls(&eve, &all, true).await, json!({}));
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let everyone = text(&details["roles"][0]["id"]);
    let limit = format!("/channels/{lounge}/overrides/{everyone}");
    ann.put(&limit, json!({ "deny": ["view_channel"] })).await.ok(204);
    assert_eq!(calls(&bob, &all, true).await, json!({}));
    ann.put(&limit, json!({})).await.ok(204);

    // Each question gets one answer, which is about that moment, and the next one waits.
    let ask = json!({ "calls": { "channels": [lounge] } });
    phone.say(ask.clone()).await;
    assert_eq!(phone.next().await, json!({ "calls": alone }));
    media.set(json!({}));
    in_calls(&mut anns, &[]).await;
    phone.say(ask).await;
    hears_nothing(&mut phone).await;
    assert_eq!(calls(&bob, &all, true).await, json!({}));
}

#[sqlx::test]
async fn a_phone_hears_who_is_in_a_call_also_while_nobody_is_online(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    media.set(json!({ (lounge.as_str()): [device(&ann, json!([])).await] }));
    let wait = async {
        while calls(&ann, &[&lounge], false).await == json!({}) {
            time::sleep(Duration::from_millis(200)).await;
        }
    };
    time::timeout(Duration::from_secs(10), wait).await.unwrap();
}

#[sqlx::test]
async fn asking_who_is_in_a_channel_makes_nobody_online(db: PgPool) {
    let Setup { server: _server, ann, bob, id, .. } = setup(db).await;
    let lounge = ann.voice_channel(&id).await;
    let mut anns = ann.live(json!({})).await;
    anns.wait_for_presence(&id, &[&ann], json!({})).await;
    let mut phone = bob.quiet().await;
    phone.next().await;
    phone.say(json!({ "calls": { "channels": [lounge], "names": true } })).await;
    assert_eq!(phone.next().await, json!({ "calls": {} }));
    let mut again = ann.live(json!({})).await;
    again.wait_for_presence(&id, &[&ann], json!({})).await;
    // What it does not know is no reason to hang up.
    phone.say(json!({ "something": "else" })).await;
    hears_nothing(&mut phone).await;
    let sent = ann
        .say(
            &text(&ann.get(&format!("/servers/{id}")).await.ok(200)["channels"][0]["id"]),
            &format!("<@{}>", bob.id),
        )
        .await;
    assert_eq!(notices(&mut phone).await, [text(&sent["body"])]);
}
