//! Shares a part of a screen, and looks in every picture that a viewer gets for dots from outside.

// Shares of a made-up screen run on Linux only, as in tests/calls.rs.
#![cfg(target_os = "linux")]

mod common;
#[path = "part/wall.rs"]
mod wall;

use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use livekit::webrtc::prelude::*;
use serde_json::{Value, json};
use tokio::time::sleep;

use common::{App, FIRST, NAME, Viewer, example, limits, room};
use wall::{FRAME, IN_FIRST, IN_SECOND, MOVES_BY, OUTSIDE, SECRET};

const SCREEN: (u32, u32) = (641, 361);

/// The darkest and brightest dot of a picture, in the same numbers as the wall.
type Seen = (u8, u8);

/// Encoding changes each dot a little.
const ABOUT: u8 = 12;

fn is_between(seen: Seen, least: u8, most: u8) -> bool {
    seen.0 >= least - ABOUT && seen.1 <= most + MOVES_BY + ABOUT
}

struct Sharer {
    app: App,
    viewer: Viewer,
    wall: PathBuf,
    seen: Arc<Mutex<Vec<Seen>>>,
}

fn area((left, top): (u32, u32), of: (u32, u32)) -> Value {
    json!({ "area": { "left": left, "top": top, "width": FRAME.0, "height": FRAME.1, "of": of } })
}

impl Sharer {
    /// Connects, with someone who watches, before there is a frame.
    async fn start(behind: u32) -> Self {
        let room = room();
        let seen = Arc::new(Mutex::new(vec![]));
        let keeps = seen.clone();
        let look = move |picture: &I420Buffer| {
            let (y, _, _) = picture.data();
            let seen = (*y.iter().min().unwrap(), *y.iter().max().unwrap());
            // The media library sends empty pictures until it gets one. Nothing else is that dark.
            if seen != (0, 0) {
                keeps.lock().unwrap().push(seen);
            }
        };
        let viewer = Viewer::join_and_look(&room, "viewer", &[(0, FIRST)], look).await;
        let wall = PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join(format!("wall-{room}"));
        std::fs::write(&wall, format!("{} {}", SCREEN.0, SCREEN.1)).unwrap();
        let mut app =
            App::run(example("made_up_wall").env("WALL", &wall).env("BEHIND", behind.to_string()));
        app.say(json!({ "start":
            { "name": NAME, "cursor": true, "limits": limits(180), "in_part": true } }));
        app.expect(json!({ "is": "chosen", "width": SCREEN.0, "height": SCREEN.1 }));
        app.join(&room);
        app.say(json!({ "use": { "slot": 0 } }));
        Self { app, viewer, wall, seen }
    }

    fn take(&self) -> Vec<Seen> {
        std::mem::take(&mut self.seen.lock().unwrap())
    }

    fn resize(&self, (width, height): (u32, u32)) {
        // In one piece, because the share part reads it all the time.
        let new = self.wall.with_extension("new");
        std::fs::write(&new, format!("{width} {height}")).unwrap();
        std::fs::rename(new, &self.wall).unwrap();
    }

    /// Everything that the viewer gets for a while shows the cover.
    async fn is_covered(&mut self) {
        // What was on its way before.
        sleep(Duration::from_millis(500)).await;
        self.take();
        self.app.wait(2).await;
        let seen = self.take();
        let is_cover = |seen: &Seen| seen.0.abs_diff(seen.1) < ABOUT;
        assert!(!seen.is_empty() && seen.iter().all(is_cover), "{seen:?}");
    }

    /// Everything that the viewer gets is from this frame.
    async fn shows(&mut self, least: u8, most: u8) {
        self.viewer.sees_more().await;
        self.app.wait(2).await;
        let seen = self.take();
        let wrong: Vec<_> = seen.iter().filter(|seen| !is_between(**seen, least, most)).collect();
        assert!(seen.len() > 20 && wrong.is_empty(), "{wrong:?} of {}", seen.len());
        // And it moves, in all the places that should be there.
        assert!(seen.iter().any(|seen| seen.0 < least + ABOUT && seen.1 > most), "{seen:?}");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn sends_nothing_before_there_is_a_frame_and_only_that_later() {
    let mut sharer = Sharer::start(0).await;
    sharer.app.wait(2).await;
    assert_eq!(sharer.take(), []);
    // The person sees the whole screen meanwhile, to draw the frame on it.
    sharer.app.say(json!({ "look": true }));
    let pictures = sharer.app.look(1920, 1080).await;
    assert!(!pictures.is_empty() && pictures.len() <= 3, "{}", pictures.len());
    assert!(pictures.iter().all(|picture| (picture.width, picture.height) == SCREEN));
    sharer.app.say(json!({ "look": false }));
    sharer.app.say(area(wall::FIRST, SCREEN));
    sharer.app.expect(json!({ "is": "encrypted" }));
    // The second frame reaches into the first one.
    sharer.shows(IN_FIRST, IN_SECOND).await;
    let pictures = sharer.app.look(1920, 1080).await;
    assert!(pictures.iter().all(|picture| (picture.width, picture.height) == FRAME));
}

/// Also from a slow capture, whose pictures come a second after they were cut.
#[tokio::test(flavor = "multi_thread")]
async fn shows_nothing_from_outside_while_the_frame_moves() {
    for behind in [0, 30] {
        let mut sharer = Sharer::start(behind).await;
        sharer.app.say(area(wall::FIRST, SCREEN));
        sharer.app.expect(json!({ "is": "encrypted" }));
        sharer.shows(IN_FIRST, IN_SECOND).await;
        sharer.app.say(json!({ "cover": { "color": [0, 0, 0] } }));
        sharer.app.expect(json!({ "is": "covered" }));
        // Longer than the capture is behind, so that what comes now has the secret in it.
        sharer.is_covered().await;
        sharer.app.say(area(wall::SECOND, SCREEN));
        sharer.app.say(json!({ "cover": null }));
        // From the first moment. The cover can still be on its way.
        sharer.viewer.sees_more().await;
        sharer.app.wait(2).await;
        let seen = sharer.take();
        let wrong: Vec<_> =
            seen.iter().filter(|seen| seen.1 > IN_SECOND + MOVES_BY + ABOUT).collect();
        assert!(wrong.is_empty(), "{behind}: {wrong:?}");
        sharer.shows(IN_SECOND, IN_SECOND).await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn sends_nothing_of_a_screen_that_changed() {
    let mut sharer = Sharer::start(0).await;
    sharer.app.say(area(wall::FIRST, SCREEN));
    sharer.app.expect(json!({ "is": "encrypted" }));
    sharer.shows(IN_FIRST, IN_SECOND).await;
    let now = (800, 600);
    sharer.resize(now);
    sharer.app.expect(json!({ "is": "resized", "width": now.0, "height": now.1 }));
    sleep(Duration::from_millis(500)).await;
    sharer.take();
    // The old frame counts no more, also when the screen is as before.
    sharer.app.say(area(wall::FIRST, SCREEN));
    sharer.app.wait(1).await;
    sharer.resize(SCREEN);
    sharer.app.expect(json!({ "is": "resized", "width": SCREEN.0, "height": SCREEN.1 }));
    sharer.app.wait(1).await;
    assert_eq!(sharer.take(), []);
    // Viewers see the cover until the person has looked again.
    sharer.app.say(json!({ "cover": { "color": [0, 0, 0] } }));
    sharer.app.expect(json!({ "is": "covered" }));
    sharer.is_covered().await;
    sharer.app.say(area(wall::SECOND, SCREEN));
    sharer.app.say(json!({ "cover": null }));
    sharer.viewer.sees_more().await;
    sharer.take();
    sharer.shows(IN_SECOND, IN_SECOND).await;
}

/// Viewers would see it move.
#[tokio::test(flavor = "multi_thread")]
async fn ends_if_the_frame_moves_in_the_open() {
    let mut sharer = Sharer::start(0).await;
    sharer.app.say(area(wall::FIRST, SCREEN));
    sharer.app.expect(json!({ "is": "encrypted" }));
    sharer.app.write(area(wall::SECOND, SCREEN));
    sharer.app.expect(json!({ "is": "ended", "why": "not_understood" }));
}

/// The test would be worth nothing if it missed a few lines from outside.
#[test]
fn finds_dots_from_outside() {
    let least = [IN_FIRST, IN_SECOND, SECRET, OUTSIDE];
    for two in least.windows(2) {
        assert!(!is_between((two[0], two[1]), two[0], two[0]), "{two:?}");
    }
}
