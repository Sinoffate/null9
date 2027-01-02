//! The share part with a made-up screen of which only a part may be seen, for tests/part.rs and
//! tests/apps.rs.
//!
//! `WALL` names a file with the size of the screen, which can change. After the size can come what is found
//! on it: `app`, `unknown`, or `failed` if the check does not work. An app fades out. `BEHIND` says how many pictures
//! a slow capture is behind.

use std::collections::VecDeque;
use std::thread;
use std::time::{Duration, Instant};

use livekit::webrtc::prelude::VideoBuffer;
use null9_share::apps::{Apps, Failed, Gate, Sign};
use null9_share::capture::{Picture, Show, Source};
use null9_share::previews::{Previews, Small};
use null9_share::protocol::{Settings, Why};

#[path = "../tests/part/wall.rs"]
mod wall;

/// How long an app still shows after Windows says that it is gone.
const FADES_FOR: Duration = Duration::from_millis(500);

struct MadeUp {
    wall: String,
    behind: usize,
}

impl Source for MadeUp {
    fn run(self, _: &Settings, mut show: Show, previews: &Previews, apps: &Apps) -> Why {
        let mut waiting = VecDeque::new();
        let mut was_covered = false;
        let mut gate = Gate::default();
        let mut watched = vec![];
        let mut seen: Option<Instant> = None;
        let mut wanted = show(None);
        for number in 0..u32::MAX {
            let now = Instant::now();
            let wall = std::fs::read_to_string(&self.wall).unwrap();
            let mut words = wall.split(' ');
            let mut side = || words.next().unwrap().parse().unwrap();
            let size = (side(), side());
            let found = words.next();
            if found.is_some() {
                seen = Some(now);
            }
            was_covered |= wanted.cover.is_some();
            let mut screen = wall::draw(size, number, was_covered);
            if seen.is_some_and(|seen| now < seen + FADES_FOR) {
                wall::show_app(&mut screen);
            }
            if let Some(most) = previews.is_whole_due(now) {
                previews.give(Small::of(&mut screen, most));
            }

            // As on Windows.
            if let Some(new) = apps.list.changed() {
                watched = new;
                gate.list_changed();
                gate.try_again(now);
            }
            if apps.list.wants_again() {
                gate.try_again(now);
            }
            if gate.is_over(now) {
                waiting.clear();
                gate.open();
            }
            waiting.push_back(screen);
            if waiting.len() <= self.behind {
                continue;
            }
            let found = match found {
                _ if watched.is_empty() => Ok(None),
                Some("app") => Ok(Some(Sign::App(0))),
                Some("unknown") => Ok(Some(Sign::Unknown)),
                Some(_) => Err(Failed),
                None => Ok(None),
            };
            let passes = gate.passes(found, now);
            if let Some(news) = gate.news(passes) {
                (apps.tell)(news);
            }
            let scope = wanted.scope;
            let screen = waiting.pop_front().unwrap();
            let size = (screen.width(), screen.height());
            wanted = show(Some(if !passes {
                Picture::Hidden { screen: size }
            } else if let Some(picture) = scope.cut(screen) {
                Picture::Plain { picture, scope }
            } else {
                Picture::Withheld { screen: size }
            }));
            thread::sleep(Duration::from_secs(1) / wanted.frame_rate);
        }
        Why::CaptureEnded
    }
}

fn main() {
    null9_share::run::run(MadeUp {
        wall: std::env::var("WALL").expect("WALL names a file"),
        behind: std::env::var("BEHIND").ok().map_or(0, |count| count.parse().unwrap()),
    });
}
