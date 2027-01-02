//! Shares in two sizes, as for viewers with a slow connection, with a made-up graphics card.

// The made-up picture runs on Linux only, as in tests/calls.rs.
#![cfg(target_os = "linux")]

mod common;

use std::sync::atomic::Ordering::Relaxed;
use std::time::Duration;

use livekit::track::VideoQuality::{High, Low};
use serde_json::json;
use tokio::time::sleep;

use common::{App, FIRST, SECOND, Viewer, counts, limits, room, share_token, to_server, two_sizes};

/// Shares in two sizes, encrypted with the first key.
fn share(room: &str, name: &str, value: &str) -> App {
    let mut app = App::start_with(|part| part.env("ENCODED_FOR", "600").env(name, value));
    app.join_with_limits(room, two_sizes());
    app
}

fn encrypt(app: &mut App) {
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
}

#[tokio::test(flavor = "multi_thread")]
async fn only_those_with_the_key_see_either_size() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let other = Viewer::join(&room, "other", &[(0, FIRST)]).await;
    let stranger = Viewer::join(&room, "stranger", &[(0, SECOND)]).await;
    let mut app = share(&room, "LIGHT_FOR", "600");
    app.wait(1).await;
    assert_eq!(watcher.packets().await, 0);
    encrypt(&mut app);
    friend.sees_more().await;
    friend.wants(High, 360).await;
    for (quality, height) in [(Low, 180), (High, 360), (Low, 180)] {
        other.sees_more().await;
        other.wants(quality, height).await;
        for viewer in [&watcher, &stranger] {
            viewer.ask_for(quality);
        }
        app.wait(1).await;
        // What one of them wants changes nothing for the others.
        assert_eq!(friend.size.load(Relaxed), 360);
    }
    assert!(watcher.packets().await > 0);
    assert_eq!((watcher.right(), stranger.right()), (0, 0));

    // A new key goes for both sizes, and so does a pause.
    for slot in [json!(null), json!(0)] {
        app.say(json!({ "use": { "slot": slot } }));
        app.wait(1).await;
    }
    for viewer in [&friend, &other] {
        viewer.sees_more().await;
    }
    assert_eq!((friend.size.load(Relaxed), other.size.load(Relaxed)), (360, 180));
}

#[tokio::test(flavor = "multi_thread")]
async fn loses_nothing_of_either_size() {
    let room = room();
    let viewers = [
        Viewer::join(&room, "a", &[(0, FIRST)]).await,
        Viewer::join(&room, "b", &[(0, FIRST)]).await,
    ];
    // A card that is busy with a game gives two at once.
    let mut app = share(&room, "IN_PAIRS", "1");
    encrypt(&mut app);
    for (viewer, (quality, height)) in viewers.iter().zip([(High, 360), (Low, 180)]) {
        viewer.sees_more().await;
        viewer.wants(quality, height).await;
    }
    app.wait(1).await;
    let before = viewers.each_ref().map(Viewer::right);
    app.wait(5).await;
    for (viewer, before) in viewers.iter().zip(before) {
        let count = viewer.right() - before;
        assert!(count > 125, "{count} of 150 pictures with {} lines", viewer.size.load(Relaxed));
    }
}

/// The media server takes AV1 for one stream with both sizes in it, unless it is told otherwise.
#[tokio::test(flavor = "multi_thread")]
async fn does_the_same_with_av1() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let other = Viewer::join(&room, "other", &[(0, FIRST)]).await;
    let stranger = Viewer::join(&room, "stranger", &[(0, SECOND)]).await;
    let mut app = App::start_with(|part| part.env("ENCODED_FOR", "600"));
    app.choose_with("av1", two_sizes());
    app.join(&room);
    app.wait(1).await;
    assert_eq!(watcher.packets().await, 0);
    encrypt(&mut app);
    friend.sees_more().await;
    friend.wants(High, 360).await;
    for (quality, height) in [(Low, 180), (High, 360), (Low, 180)] {
        other.sees_more().await;
        other.wants(quality, height).await;
        for viewer in [&watcher, &stranger] {
            viewer.ask_for(quality);
        }
        app.wait(1).await;
        assert_eq!(friend.size.load(Relaxed), 360);
    }
    let before = [friend.right(), other.right()];
    app.wait(4).await;
    for (viewer, before) in [&friend, &other].into_iter().zip(before) {
        let count = viewer.right() - before;
        assert!(count > 100, "{count} of 120 pictures with {} lines", viewer.size.load(Relaxed));
    }
    assert!(watcher.packets().await > 0);
    assert_eq!((watcher.right(), stranger.right()), (0, 0));
}

/// The media library works out the lines of the smaller size anew, and may round them.
#[tokio::test(flavor = "multi_thread")]
async fn tells_sizes_apart_that_are_as_close_as_allowed() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::start_with(|part| part.env("ENCODED_FOR", "600").env("LIGHT_FOR", "600"));
    let mut limits = two_sizes();
    limits["light"]["height"] = json!(270);
    app.join_with_limits(&room, limits);
    encrypt(&mut app);
    friend.sees_more().await;
    // The made-up card always gives 180 lines.
    friend.wants(Low, 180).await;
    friend.wants(High, 360).await;
}

/// When there is no room for two, whoever watched the small size gets the large one.
#[tokio::test(flavor = "multi_thread")]
async fn goes_on_with_one_size_when_the_card_can_not_make_two() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = share(&room, "LIGHT_FOR", "8");
    encrypt(&mut app);
    friend.sees_more().await;
    friend.wants(Low, 180).await;
    for _ in 0..25 {
        app.wait(1).await;
    }
    friend.gets(360).await;
    friend.sees_more().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn goes_on_with_one_size_when_the_app_wants_that() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = share(&room, "LIGHT_FOR", "600");
    encrypt(&mut app);
    friend.sees_more().await;
    friend.wants(Low, 180).await;
    app.say(json!({ "limit": limits(360) }));
    friend.gets(360).await;
    // It must not come back: nobody knows then whether a nonce does too.
    app.say(json!({ "limit": two_sizes() }));
    app.wait(3).await;
    friend.sees_more().await;
    assert_eq!(friend.size.load(Relaxed), 360);
    // A new connection has a new encryptor, and begins with both.
    app.say(to_server(share_token(&room)));
    app.expect(json!({ "is": "connected" }));
    app.expect(json!({ "is": "encrypted" }));
    sleep(Duration::from_secs(1)).await;
    friend.sees_more().await;
    friend.wants(Low, 180).await;
}

/// How much goes out is about both, and the rest about the larger one.
#[tokio::test(flavor = "multi_thread")]
async fn says_how_sending_both_goes() {
    let room = room();
    let _friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = share(&room, "LIGHT_FOR", "600");
    encrypt(&mut app);
    app.say(json!({ "measure": true }));
    let both = counts(&mut app, 5).await;
    let last = both.last().unwrap();
    assert_eq!((&last["height"], &last["most_kbps"]), (&json!(360), &json!(2500)), "{both:?}");
    assert!(last["goal_kbps"].as_u64().unwrap() <= 2500, "{both:?}");
    app.say(json!({ "limit": limits(360) }));
    let one = counts(&mut app, 4).await;
    assert_eq!(one.last().unwrap()["most_kbps"], 2000, "{one:?}");
    let all: Vec<_> = both.iter().chain(&one).collect();
    assert!(all.iter().all(|report| report["stream"] == last["stream"]), "{all:?}");
    assert!(all.is_sorted_by_key(|report| report["bytes"].as_u64()), "{all:?}");
}
