//! Covers a share, and looks for the screen in every picture that viewers get meanwhile.
//!
//! What a new way to cover a share has to change here is in the README.

// Shares of a made-up screen run on Linux only, as in tests/calls.rs.
#![cfg(target_os = "linux")]

mod common;
#[path = "covered/judge.rs"]
mod judge;
#[path = "covered/pattern.rs"]
mod pattern;

use std::path::PathBuf;
use std::process::Command;
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime};

use livekit::track::VideoQuality;
use livekit::webrtc::prelude::*;
use serde_json::json;
use tokio::time::sleep;

use common::{
    App, FIRST, SECOND, Viewer, example, hex, limits, room, share_token, to_server, two_sizes,
};
use judge::{Covered, Given, Leak, Seen, delays, leaks, read};
use pattern::draw;

/// What encodes the pictures.
#[derive(Clone, Copy, Debug, PartialEq)]
enum Way {
    Processor,
    /// A made-up graphics card. It goes on giving pictures of the screen whatever happens.
    Card,
    /// The same with two sizes, for someone who watches the smaller one.
    Small,
}

const WAYS: [Way; 3] = [Way::Processor, Way::Card, Way::Small];

/// On top of the longest time that a picture took before.
const MARGIN: Duration = Duration::from_millis(50);

/// It is never more than this, however slow the connection was. A machine that needs longer fails
/// the test, so that nobody mistakes a leak for a slow picture.
const MOST_ON_THE_WAY: Duration = Duration::from_millis(200);

/// The card has one color, because a colorful one could look like a faint rest of the screen.
/// The made-up graphics card has a clip of the same one.
const COLOR: [u8; 3] = [200, 60, 60];
/// Its U and V.
const SHADE: [f64; 2] = [107.0, 189.0];

/// How long a share stays covered, at least.
const WHILE_COVERED: u32 = 3;

/// The time that the made-up screen uses too, in microseconds.
fn now() -> u64 {
    SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).unwrap().as_micros() as u64
}

/// Someone who keeps what they see.
struct Watcher {
    viewer: Viewer,
    since: u64,
    seen: Arc<Mutex<Vec<Seen>>>,
}

impl Watcher {
    async fn join(room: &str, name: &str) -> Self {
        let seen = Arc::new(Mutex::new(vec![]));
        let keeps = seen.clone();
        let look = move |picture: &I420Buffer| {
            let picture = Seen::new(picture, now());
            keeps.lock().unwrap().push(picture);
        };
        let keys = [(0, FIRST), (1, SECOND)];
        let since = now();
        Self { viewer: Viewer::join_and_look(room, name, &keys, look).await, since, seen }
    }

    fn seen(&self) -> Vec<Seen> {
        self.seen.lock().unwrap().clone()
    }
}

/// Someone who shares the made-up screen.
struct Sharer {
    app: App,
    way: Way,
    room: String,
    /// Where the made-up screen writes down what it gave.
    log: PathBuf,
    /// How many pictures of the card everyone must get while the share is covered.
    least_cards: usize,
    /// Set once the smaller of two sizes is gone.
    has_one_size: bool,
}

impl Sharer {
    /// Shares, with someone who watches.
    async fn start(way: Way) -> (Self, Watcher) {
        Self::start_with(way, |part| part).await
    }

    async fn start_with(
        way: Way,
        set: impl FnOnce(&mut Command) -> &mut Command,
    ) -> (Self, Watcher) {
        let room = room();
        let watcher = Watcher::join(&room, "watcher").await;
        let log = PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join(format!("given-{room}"));
        let mut part = example("made_up_screen");
        part.env("GIVEN", &log);
        if way != Way::Processor {
            part.env("ENCODED_FOR", "600");
        }
        let mut app = App::run(set(&mut part));
        match way {
            Way::Processor => {
                app.choose();
                app.join(&room);
            }
            Way::Card => app.join_with_card(&room),
            Way::Small => app.join_with_limits(&room, two_sizes()),
        }
        app.say(json!({ "use": { "slot": 0 } }));
        app.expect(json!({ "is": "encrypted" }));
        let mut sharer = Self { app, way, room, log, least_cards: 20, has_one_size: false };
        sharer.is_seen_by(&watcher).await;
        (sharer, watcher)
    }

    fn given(&self) -> Vec<Given> {
        read(&std::fs::read_to_string(&self.log).unwrap())
    }

    /// Makes sure that this test would find the screen, and lets the connection settle.
    async fn is_seen_by(&mut self, watcher: &Watcher) {
        watcher.viewer.sees_more().await;
        if self.way == Way::Small && !self.has_one_size {
            watcher.viewer.wants(VideoQuality::Low, 180).await;
        }
        let from = now();
        self.app.wait(2).await;
        let mut seen = watcher.seen();
        seen.retain(|seen| seen.at >= from);
        let found = seen.iter().filter(|seen| seen.shows_the_screen()).count();
        assert!(found >= 20 && found == seen.len(), "found it in {found} of {}", seen.len());
        let numbers = seen.iter().filter(|seen| seen.number.is_some()).count();
        assert!(numbers * 10 >= found * 9, "read {numbers} of {found} numbers");
    }

    /// Covers the share. From the moment that this returns, nothing of the screen may go out.
    async fn cover(&mut self, watcher: &Watcher) -> Covered {
        // How long the last pictures took. Measured now, because the machine can be busy.
        let recent = now() - 2_000_000;
        let mut seen = watcher.seen();
        seen.retain(|seen| seen.at >= recent);
        let longest = delays(&seen, &self.given())
            .into_iter()
            .max()
            .expect("there were no pictures before the cover");

        self.app.say(json!({ "cover": { "color": COLOR } }));
        self.app.expect(json!({ "is": "covered" }));
        let from = now();
        let on_the_way = (Duration::from_micros(longest) + MARGIN).min(MOST_ON_THE_WAY);
        Covered { from, to: u64::MAX, on_the_way: on_the_way.as_micros() as u64 }
    }

    /// Lets the screen be seen again.
    fn uncover(&mut self, covered: &mut Covered) {
        covered.to = now();
        self.app.say(json!({ "cover": null }));
    }

    /// Stays covered for a while, and then shows the screen again. Gives what leaked, which the
    /// caller has to look at.
    async fn uncover_later(&mut self, mut covered: Covered, watchers: &[&Watcher]) -> Vec<Leak> {
        self.app.wait(WHILE_COVERED).await;
        self.uncover(&mut covered);
        for watcher in watchers {
            // Otherwise a viewer who gets nothing any more would find no leaks either.
            self.is_seen_by(watcher).await;
        }
        for watcher in watchers {
            // A share that just stops would have no leaks either.
            let mut seen = watcher.seen();
            seen.retain(|seen| (covered.from..covered.to).contains(&seen.at));
            let cards = seen.iter().filter(|seen| seen.is_card(SHADE)).count();
            assert!(cards >= self.least_cards, "only {cards} of {} show the card", seen.len());
        }
        let given = self.given();
        let found = watchers.iter().flat_map(|watcher| {
            // Nothing was on its way to someone who was not there.
            let was_there = watcher.since < covered.from;
            let on_the_way = if was_there { covered.on_the_way } else { 0 };
            leaks(&watcher.seen(), &given, Covered { on_the_way, ..covered })
        });
        found.collect()
    }
}

fn assert_none(leaks: &[Leak], way: Way) {
    let first = &leaks[..leaks.len().min(5)];
    assert!(leaks.is_empty(), "{way:?}: {} pictures of the screen, first {first:#?}", leaks.len());
}

#[tokio::test(flavor = "multi_thread")]
async fn shows_nothing_of_the_screen_while_covered() {
    for way in WAYS {
        let (mut sharer, watcher) = Sharer::start(way).await;
        for _ in 0..2 {
            let covered = sharer.cover(&watcher).await;
            assert_none(&sharer.uncover_later(covered, &[&watcher]).await, way);
        }
    }
}

/// A new viewer needs a whole picture, and it must not be the last one of the screen.
#[tokio::test(flavor = "multi_thread")]
async fn shows_nothing_to_someone_who_comes_while_covered() {
    for way in WAYS {
        let (mut sharer, watcher) = Sharer::start(way).await;
        let covered = sharer.cover(&watcher).await;
        sharer.app.wait(1).await;
        let late = Watcher::join(&sharer.room, "late").await;
        assert_none(&sharer.uncover_later(covered, &[&watcher, &late]).await, way);
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn shows_nothing_with_a_new_key() {
    for way in WAYS {
        let (mut sharer, watcher) = Sharer::start(way).await;
        let covered = sharer.cover(&watcher).await;
        sharer.app.say(json!({ "key": { "slot": 1, "key": hex(SECOND) } }));
        sharer.app.say(json!({ "use": { "slot": 1 } }));
        sharer.app.say(json!({ "forget": { "slot": 0 } }));
        assert_none(&sharer.uncover_later(covered, &[&watcher]).await, way);
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn shows_nothing_after_connecting_again() {
    for way in WAYS {
        let (mut sharer, watcher) = Sharer::start(way).await;
        let covered = sharer.cover(&watcher).await;
        sharer.app.say(to_server(share_token(&sharer.room)));
        sharer.app.expect(json!({ "is": "connected" }));
        sharer.app.expect(json!({ "is": "encrypted" }));
        assert_none(&sharer.uncover_later(covered, &[&watcher]).await, way);
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn shows_nothing_in_another_size() {
    for way in WAYS {
        let (mut sharer, watcher) = Sharer::start(way).await;
        let covered = sharer.cover(&watcher).await;
        sharer.app.say(json!({ "limit": limits(90) }));
        sharer.has_one_size = true;
        if way == Way::Small {
            // The media server takes a while to see that the smaller size is gone.
            sharer.app.wait(4).await;
        }
        assert_none(&sharer.uncover_later(covered, &[&watcher]).await, way);
    }
}

/// Then the connection ends, and the processor goes on in a new one.
#[tokio::test(flavor = "multi_thread")]
async fn shows_nothing_when_the_graphics_card_fails_while_covered() {
    let (mut sharer, watcher) =
        Sharer::start_with(Way::Card, |part| part.env("ENCODED_FOR", "12")).await;
    let covered = sharer.cover(&watcher).await;
    sharer.app.expect(json!({ "is": "encoded_by", "encoder": "processor" }));
    sharer.app.expect(json!({ "is": "lost" }));
    sharer.app.say(to_server(share_token(&sharer.room)));
    sharer.app.expect(json!({ "is": "connected" }));
    sharer.app.expect(json!({ "is": "encrypted" }));
    assert_none(&sharer.uncover_later(covered, &[&watcher]).await, Way::Card);
}

/// Then the picture stops, for old and new viewers.
#[tokio::test(flavor = "multi_thread")]
async fn shows_nothing_when_the_graphics_card_can_not_draw_it() {
    let (mut sharer, watcher) =
        Sharer::start_with(Way::Card, |part| part.env("DRAWS_NO_COVER", "1")).await;
    sharer.least_cards = 0;
    let covered = sharer.cover(&watcher).await;
    let late = Watcher::join(&sharer.room, "late").await;
    assert_none(&sharer.uncover_later(covered, &[&watcher, &late]).await, Way::Card);
    assert!(!watcher.seen().iter().any(|seen| seen.is_card(SHADE)));
}

/// The same with one that gives no pictures at all then, as on Windows.
#[tokio::test(flavor = "multi_thread")]
async fn goes_on_after_a_card_that_could_not_be_made() {
    let (mut sharer, watcher) =
        Sharer::start_with(Way::Card, |part| part.env("GIVES_NO_COVER", "1")).await;
    sharer.least_cards = 0;
    for _ in 0..2 {
        let covered = sharer.cover(&watcher).await;
        // This also waits until the screen is there again.
        assert_none(&sharer.uncover_later(covered, &[&watcher]).await, Way::Card);
    }
    assert!(!watcher.seen().iter().any(|seen| seen.is_card(SHADE)));
}

/// The words come a moment after the command. The key frame that the share asked for meanwhile was one
/// of the screen, so it has to ask for another.
#[tokio::test(flavor = "multi_thread")]
async fn shows_the_card_at_once_when_its_picture_comes_late() {
    let (mut sharer, watcher) = Sharer::start(Way::Card).await;
    let size = json!({ "width": 64, "height": 36 });
    sharer.app.write(json!({ "cover": { "color": COLOR, "picture": size } }));
    sleep(Duration::from_millis(100)).await;
    let from = now();
    sharer.app.write_pixels(COLOR, (64, 36));
    sharer.app.expect(json!({ "is": "covered" }));
    sharer.app.wait(2).await;
    let seen = watcher.seen();
    let first = seen.iter().find(|seen| seen.is_card(SHADE)).expect("nobody saw the card");
    let took = Duration::from_micros(first.at.saturating_sub(from));
    // It would not ask the encoder again before half a second has passed.
    assert!(took < Duration::from_millis(300), "{took:?}");
}

/// The app has a second card ready, and the person changes their mind quickly.
#[tokio::test(flavor = "multi_thread")]
async fn shows_nothing_while_the_card_changes() {
    for way in WAYS {
        let (mut sharer, watcher) = Sharer::start(way).await;
        let covered = sharer.cover(&watcher).await;
        for _ in 0..5 {
            sharer.app.say(json!({ "cover": { "color": [60, 60, 200] } }));
            sharer.app.say(json!({ "cover": { "color": COLOR } }));
        }
        assert_none(&sharer.uncover_later(covered, &[&watcher]).await, way);
        sharer.app.reports.clear();
    }
}

/// The person holds the key for the zoom, and goes on pressing it. A made-up graphics card knows no
/// zoom, so src/capture/linux/mod.rs and tests/windows.rs try that.
#[tokio::test(flavor = "multi_thread")]
async fn shows_nothing_of_an_enlarged_screen() {
    let (mut sharer, watcher) = Sharer::start(Way::Processor).await;
    for _ in 0..2 {
        sharer.app.say(json!({ "zoom": true }));
        sleep(Duration::from_millis(600)).await;
        let last = *watcher.seen().last().unwrap();
        assert!(last.shows_the_screen() && last.number.is_none(), "not enlarged: {last:?}");
        let covered = sharer.cover(&watcher).await;
        for is_wanted in [false, true, false, true, false] {
            sharer.app.say(json!({ "zoom": is_wanted }));
            sleep(Duration::from_millis(200)).await;
        }
        assert_none(&sharer.uncover_later(covered, &[&watcher]).await, Way::Processor);
    }
}

/// It gives pictures from a second ago, so those from before the share was covered come after.
#[tokio::test(flavor = "multi_thread")]
async fn shows_nothing_of_a_slow_capture() {
    let (mut sharer, watcher) =
        Sharer::start_with(Way::Processor, |part| part.env("BEHIND", "30")).await;
    let covered = sharer.cover(&watcher).await;
    assert_none(&sharer.uncover_later(covered, &[&watcher]).await, Way::Processor);
}

/// The tests above would be worth nothing if they missed this: a share that says it is covered,
/// and shows the screen for a moment.
#[tokio::test(flavor = "multi_thread")]
async fn finds_a_leak() {
    for way in WAYS {
        let (mut sharer, watcher) = Sharer::start(way).await;
        let covered = sharer.cover(&watcher).await;
        sharer.app.wait(1).await;
        let mut fault = covered;
        sharer.uncover(&mut fault);
        watcher.viewer.sees_more().await;
        sharer.cover(&watcher).await;
        assert!(!sharer.uncover_later(covered, &[&watcher]).await.is_empty(), "{way:?}");
    }
}

/// A card with one color.
fn card(shade: u8) -> I420Buffer {
    let mut picture = I420Buffer::new(pattern::WIDTH, pattern::HEIGHT);
    let (y, u, v) = picture.data_mut();
    y.fill(shade);
    u.fill(shade);
    v.fill(shade);
    picture
}

#[test]
fn reads_every_number() {
    for number in (0..=u16::MAX).step_by(97) {
        let mut picture = draw(number);
        assert_eq!(Seen::new(&picture, 0).number, Some(number));
        let smaller = Seen::new(&picture.scale(320, 180), 0);
        assert_eq!(smaller.number, Some(number));
        assert!((55.0..65.0).contains(&smaller.screen), "{smaller:?}");
    }
}

#[test]
fn finds_a_faint_rest_of_the_screen_in_a_part_of_a_card() {
    for shade in [0, 16, 128, 200] {
        let mut picture = card(shade);
        assert!(!Seen::new(&picture, 0).shows_the_screen());
        // One twentieth of the screen shines through, in the last quarter of the last lines.
        let screen = draw(7);
        let (width, height) = (pattern::WIDTH as usize / 2, pattern::HEIGHT as usize / 2);
        let (_, from, _) = screen.data();
        let (_, to, _) = picture.data_mut();
        for at in (height * 2 / 3..height).flat_map(|y| (width * 3 / 4..width).map(move |x| (x, y)))
        {
            let at = at.1 * width + at.0;
            to[at] = ((u32::from(to[at]) * 19 + u32::from(from[at])) as f64 / 20.0).round() as u8;
        }
        let seen = Seen::new(&picture, 0);
        assert!(seen.shows_the_screen(), "{seen:?}");
        assert_eq!(seen.number, None);
    }
}

#[test]
fn finds_one_leak_among_many_pictures() {
    let given: Vec<_> = (0..20).map(|i| Given { number: i, at: 100 * u64::from(i) }).collect();
    let on_the_way = 150;
    let covered = Covered { from: 1000, to: 1700, on_the_way };
    let screen = |number, at| Seen { at, screen: 60.0, number: Some(number), shade: [40.0, 128.0] };
    let mut seen: Vec<_> = (0..20)
        .map(|i| Seen { at: 100 * i, screen: 0.5, number: None, shade: [128.0; 2] })
        .collect();
    // Before, still on the way, and after.
    seen.extend([screen(8, 850), screen(9, 1050), screen(17, 1750)]);
    assert!(leaks(&seen, &given, covered).is_empty());
    let faint = Seen { at: 1400, screen: 3.0, number: None, shade: [128.0; 2] };
    for leak in [
        // Given while covered, at any time.
        screen(10, 1050),
        screen(12, 1800),
        // From before, but late, or only shown again afterwards.
        screen(9, 1200),
        screen(9, 1800),
        // Nobody can say from when it is.
        faint,
    ] {
        let mut seen = seen.clone();
        seen.push(leak);
        assert_eq!(leaks(&seen, &given, covered).len(), 1, "{leak:?}");
    }
}
