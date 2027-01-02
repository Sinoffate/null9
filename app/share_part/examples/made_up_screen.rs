//! The share part with a made-up screen that tests/covered.rs finds again in what a viewer sees.
//!
//! `GIVEN` names a file. The program writes down in it when it gave which picture to the share
//! part.
//!
//! `made_up_screen draw 300` prints that many pictures, to make tests/covered/screen.h264 from.

use std::collections::VecDeque;
use std::fs::File;
use std::io::Write;
use std::thread;
use std::time::{Duration, Instant, SystemTime};

use null9_share::capture::{Picture, Show, Source};
use null9_share::obs::h264::{Frame, Rebuilder};
use null9_share::previews::Previews;
use null9_share::protocol::{Encoder, Format, Settings, Why};

#[path = "../tests/covered/pattern.rs"]
mod pattern;

use pattern::{HEIGHT, WIDTH, draw};

/// Pictures 0 to 299, that x264 made. Only the first is a key frame.
const CLIP: &[u8] = include_bytes!("../tests/covered/screen.h264");

struct MadeUp {
    given: File,
    /// How long a graphics card encodes, before it fails.
    encoded_for: Duration,
    /// How many pictures a slow capture is behind.
    behind: usize,
}

impl MadeUp {
    fn write_down(&mut self, number: u16) {
        let now = SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).unwrap();
        // In one piece, because the test reads it meanwhile.
        self.given.write_all(format!("{number} {}\n", now.as_micros()).as_bytes()).unwrap();
    }
}

impl Source for MadeUp {
    fn run(mut self, _: &Settings, mut show: Show, _: &Previews) -> Why {
        let card = if self.encoded_for.is_zero() { vec![] } else { frames() };
        let start = Instant::now();
        let mut waiting = VecDeque::new();
        // Numbers of the card's clip are never used again, so that nobody mixes them up.
        let mut number = card.len() as u16;
        let mut next = 0;
        loop {
            let wanted = if start.elapsed() < self.encoded_for {
                let Frame { data, is_key } = &card[next];
                self.write_down(next as u16);
                let wanted = show(Picture::Encoded {
                    encoder: Encoder::Nvenc,
                    format: Format::H264,
                    frame: Frame { data: data.clone(), is_key: *is_key },
                    size: (WIDTH, HEIGHT),
                    captured: (WIDTH, HEIGHT),
                    time: start.elapsed().as_micros() as i64,
                });
                next = if wanted.key_frame { 0 } else { (next + 1) % card.len() };
                wanted
            } else {
                waiting.push_back((number, draw(number)));
                number += 1;
                if waiting.len() <= self.behind {
                    continue;
                }
                let (number, picture) = waiting.pop_front().unwrap();
                self.write_down(number);
                show(Picture::Plain(picture))
            };
            thread::sleep(Duration::from_secs(1) / wanted.frame_rate);
        }
    }
}

fn frames() -> Vec<Frame> {
    let mut rebuilder = Rebuilder::default();
    let mut starts: Vec<_> =
        (0..CLIP.len() - 3).filter(|at| CLIP[*at..].starts_with(&[0, 0, 1])).collect();
    starts.push(CLIP.len());
    // It remembers the parameter sets, which come before the first picture.
    let units = starts.windows(2).map(|ends| &CLIP[ends[0]..ends[1]]);
    units.filter_map(|unit| rebuilder.rebuild(unit).unwrap()).collect()
}

fn main() {
    let mut words = std::env::args().skip(1);
    if words.next().as_deref() == Some("draw") {
        let count: u16 = words.next().unwrap().parse().unwrap();
        let mut out = std::io::stdout().lock();
        for number in 0..count {
            let picture = draw(number);
            let (y, u, v) = picture.data();
            [y, u, v].into_iter().for_each(|plane| out.write_all(plane).unwrap());
        }
        return;
    }
    let count = |name| std::env::var(name).ok().map_or(0, |text| text.parse().unwrap());
    null9_share::run::run(MadeUp {
        given: File::create(std::env::var_os("GIVEN").expect("GIVEN names a file")).unwrap(),
        encoded_for: Duration::from_secs(count("ENCODED_FOR")),
        behind: count("BEHIND") as usize,
    });
}
