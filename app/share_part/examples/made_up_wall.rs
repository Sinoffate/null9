//! The share part with a made-up screen of which only a part may be seen, for tests/part.rs.
//!
//! `WALL` names a file with the size of the screen, which can change. `BEHIND` says how many pictures
//! a slow capture is behind.

use std::collections::VecDeque;
use std::thread;
use std::time::{Duration, Instant};

use null9_share::capture::{Picture, Show, Source};
use null9_share::previews::{Previews, Small};
use null9_share::protocol::{Settings, Why};

#[path = "../tests/part/wall.rs"]
mod wall;

struct MadeUp {
    wall: String,
    behind: usize,
}

impl Source for MadeUp {
    fn run(self, _: &Settings, mut show: Show, previews: &Previews) -> Why {
        let mut waiting = VecDeque::new();
        let mut was_covered = false;
        let mut wanted = show(None);
        for number in 0..u32::MAX {
            let size = std::fs::read_to_string(&self.wall).unwrap();
            let (width, height) = size.split_once(' ').unwrap();
            let size = (width.parse().unwrap(), height.parse().unwrap());
            was_covered |= wanted.cover.is_some();
            let mut screen = wall::draw(size, number, was_covered);
            if let Some(most) = previews.is_whole_due(Instant::now()) {
                previews.give(Small::of(&mut screen, most));
            }
            let scope = wanted.scope;
            waiting.push_back(match scope.cut(screen) {
                Some(picture) => Picture::Plain { picture, scope },
                None => Picture::Withheld { screen: size },
            });
            if waiting.len() > self.behind {
                wanted = show(waiting.pop_front());
            }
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
