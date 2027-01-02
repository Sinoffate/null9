//! Shares a made-up screen on which an app comes and goes, and looks for that app in every picture that a
//! viewer gets. tests/windows.rs does the same with a real one.

// Shares of a made-up screen run on Linux only, as in tests/calls.rs.
#![cfg(target_os = "linux")]

mod common;
#[path = "part/wall.rs"]
mod wall;

use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use livekit::webrtc::prelude::*;
use serde_json::{Value, json};

use common::{App, FIRST, NAME, Viewer, example, limits, room};

const SIZE: &str = "641 361";

struct Sharer {
    app: App,
    viewer: Viewer,
    wall: PathBuf,
    /// The brightest dot of each picture, and when it came.
    seen: Arc<Mutex<Vec<(u8, Instant)>>>,
}

impl Sharer {
    /// Starts to share with this on the screen, and with someone who watches.
    async fn start(found: &str, behind: u32) -> Self {
        let room = room();
        let seen = Arc::new(Mutex::new(vec![]));
        let keeps = seen.clone();
        let look = move |picture: &I420Buffer| {
            let brightest = *picture.data().0.iter().max().unwrap();
            // The media library sends empty pictures until it gets one.
            if brightest > 0 {
                keeps.lock().unwrap().push((brightest, Instant::now()));
            }
        };
        let viewer = Viewer::join_and_look(&room, "viewer", &[(0, FIRST)], look).await;
        let wall = PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join(format!("apps-{room}"));
        std::fs::write(&wall, format!("{SIZE}{found}")).unwrap();
        let app =
            App::run(example("made_up_wall").env("WALL", &wall).env("BEHIND", behind.to_string()));
        let mut sharer = Self { app, viewer, wall, seen };
        sharer.app.say(json!({ "start": { "name": NAME, "cursor": true, "limits": limits(180),
            "what": { "screen": 0 }, "apps": [{ "file": "olk.exe", "name": "Mail" }] } }));
        if !found.is_empty() {
            sharer.app.expect(json!({ "is": "app_open", "app": 0 }));
        }
        sharer.app.expect(json!({ "is": "chosen", "width": 641, "height": 361 }));
        sharer.app.join(&room);
        sharer.app.say(json!({ "use": { "slot": 0 } }));
        sharer
    }

    fn find(&self, found: &str) {
        // In one piece, because the share part reads it all the time.
        let new = self.wall.with_extension("new");
        std::fs::write(&new, format!("{SIZE}{found}")).unwrap();
        std::fs::rename(new, &self.wall).unwrap();
    }

    /// The brightest dot of each picture since the last call. The app is in none of them.
    fn take(&self) -> Vec<(u8, Instant)> {
        let seen = std::mem::take(&mut *self.seen.lock().unwrap());
        assert!(seen.iter().all(|(light, _)| *light < 235), "{seen:?}");
        seen
    }

    fn cover(&mut self, cover: Value) {
        self.app.say(json!({ "cover": cover }));
    }
}

/// Darker than the brightest dots of the screen, and with the U that `Viewer` knows.
fn yellow() -> Value {
    json!({ "color": [200, 200, 0] })
}

fn is_yellow((light, _): &(u8, Instant)) -> bool {
    (155..=180).contains(light)
}

/// Also from a slow capture, which still has pictures of the app when it is long gone.
#[tokio::test(flavor = "multi_thread")]
async fn never_shows_an_app_that_comes_and_goes() {
    for behind in [0, 30] {
        let mut sharer = Sharer::start("", behind).await;
        sharer.app.expect(json!({ "is": "encrypted" }));
        for _ in 0..3 {
            sharer.viewer.sees_more().await;
            assert!(sharer.take().len() > 1);
            sharer.find(" app");
            sharer.app.expect(json!({ "is": "app_open", "app": 0 }));
            sharer.app.wait(1).await;
            // Before it goes, because this test can be held up too.
            let goes = Instant::now();
            sharer.find("");
            sharer.app.expect(json!({ "is": "apps_gone" }));
            // The pictures first: they are what this is about.
            let rested = goes.elapsed();
            sharer.take();
            assert!(rested >= Duration::from_secs(1), "{rested:?}");
        }
        sharer.viewer.sees_more().await;
        sharer.take();
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn shows_the_cover_while_an_app_is_open_from_the_start() {
    let mut sharer = Sharer::start(" app", 0).await;
    sharer.app.wait(1).await;
    assert_eq!(sharer.take().len(), 0, "nothing goes out without a cover");
    sharer.cover(yellow());
    sharer.viewer.sees_more().await;
    sharer.app.wait(1).await;
    let covered = sharer.take();
    assert!(!covered.is_empty() && covered.iter().all(is_yellow), "{covered:?}");
    // The app may not take it away too early.
    sharer.cover(json!(null));
    sharer.app.wait(2).await;
    assert!(sharer.take().iter().all(is_yellow));
}

#[tokio::test(flavor = "multi_thread")]
async fn stops_when_the_check_fails_until_the_person_goes_on() {
    let mut sharer = Sharer::start("", 0).await;
    sharer.app.expect(json!({ "is": "encrypted" }));
    sharer.viewer.sees_more().await;
    sharer.find(" failed");
    sharer.app.expect(json!({ "is": "unchecked" }));
    sharer.find("");
    sharer.app.wait(1).await;
    sharer.take();
    sharer.app.wait(2).await;
    assert!(sharer.take().is_empty(), "it went on by itself");
    sharer.app.say(json!("check_again"));
    // There was no clean check for a while yet.
    sharer.app.expect(json!({ "is": "app_open", "app": null }));
    sharer.app.expect(json!({ "is": "apps_gone" }));
    sharer.viewer.sees_more().await;
    sharer.take();
}

#[tokio::test(flavor = "multi_thread")]
async fn takes_another_list_at_any_time() {
    let mut sharer = Sharer::start("", 0).await;
    sharer.app.expect(json!({ "is": "encrypted" }));
    sharer.find(" unknown");
    sharer.app.expect(json!({ "is": "app_open", "app": null }));
    sharer.find("");
    sharer.app.expect(json!({ "is": "apps_gone" }));
    sharer.app.say(json!({ "apps": [] }));
    sharer.find(" unknown");
    sharer.viewer.sees_more().await;
    sharer.app.say(json!({ "apps": [{ "file": "other.exe", "name": "Other" }] }));
    sharer.app.expect(json!({ "is": "app_open", "app": null }));
    sharer.app.write(json!({ "apps": [{ "file": "C:\\other.exe", "name": "Other" }] }));
    sharer.app.expect(json!({ "is": "ended", "why": "not_understood" }));
}
