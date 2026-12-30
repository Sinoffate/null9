//! The share part with a made-up picture instead of a screen, for the tests.

use std::thread;
use std::time::{Duration, Instant};

use livekit::webrtc::prelude::I420Buffer;
use null9_share::capture::{Picture, Show, Source};
use null9_share::obs::h264::{Frame, Rebuilder};
use null9_share::previews::{Previews, Small};
use null9_share::protocol::{Encoder, Settings, Why};

/// 600 times the same picture of 640x360, that x264 made. Only the first is a key frame.
const STILL: &[u8] = include_bytes!("../tests/still.h264");

struct MadeUp {
    chosen_after: Duration,
    ends_after: Duration,
    /// How long a graphics card encodes, before it fails.
    encoded_for: Duration,
    /// Whether every tenth picture comes late, together with the next one. A graphics card
    /// that is busy with a game does that.
    in_pairs: bool,
}

impl Source for MadeUp {
    fn run(self, _: &Settings, mut show: Show, previews: &Previews) -> Why {
        thread::sleep(self.chosen_after);
        let card = if self.encoded_for.is_zero() { vec![] } else { frames() };
        let start = Instant::now();
        let mut count = 0_usize;
        let mut next = 0;
        while start.elapsed() < self.ends_after {
            let wanted = if start.elapsed() < self.encoded_for {
                if let Some(most) = previews.is_due(Instant::now()) {
                    previews.give(Small::of(&mut draw(count), most));
                }
                let Frame { data, is_key } = &card[next % card.len()];
                show(Picture::Encoded {
                    encoder: Encoder::Nvenc,
                    frame: Frame { data: data.clone(), is_key: *is_key },
                    size: (640, 360),
                    light: None,
                    captured: (640, 360),
                    time: start.elapsed().as_micros() as i64,
                })
            } else {
                show(Picture::Plain(draw(count)))
            };
            count += 1;
            next = if wanted.key_frame { 0 } else { next + 1 };
            let turn = Duration::from_secs(1) / wanted.frame_rate;
            match count % 10 {
                0 if self.in_pairs => {}
                1 if self.in_pairs => thread::sleep(turn * 2),
                _ => thread::sleep(turn),
            }
        }
        Why::CaptureEnded
    }
}

fn draw(count: usize) -> I420Buffer {
    let mut picture = I420Buffer::new(640, 360);
    let (y, u, v) = picture.data_mut();
    for (i, light) in y.iter_mut().enumerate() {
        *light = (i / 7 + count * 5) as u8;
    }
    // The tests know the picture by this. A black or blank one has 128 or 0.
    u.fill(40);
    v.fill(count as u8);
    picture
}

fn frames() -> Vec<Frame> {
    let mut rebuilder = Rebuilder::default();
    let mut starts: Vec<_> =
        (0..STILL.len() - 3).filter(|at| STILL[*at..].starts_with(&[0, 0, 1])).collect();
    starts.push(STILL.len());
    // It remembers the parameter sets, which come before the first picture.
    let units = starts.windows(2).map(|ends| &STILL[ends[0]..ends[1]]);
    units.filter_map(|unit| rebuilder.rebuild(unit).unwrap()).collect()
}

fn main() {
    let seconds = |name, usual| {
        let given = std::env::var(name).ok().and_then(|text| text.parse().ok());
        Duration::from_secs(given.unwrap_or(usual))
    };
    null9_share::run::run(MadeUp {
        chosen_after: seconds("CHOSEN_AFTER", 0),
        ends_after: seconds("ENDS_AFTER", 600),
        encoded_for: seconds("ENCODED_FOR", 0),
        in_pairs: std::env::var_os("IN_PAIRS").is_some(),
    });
}
