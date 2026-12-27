//! The share part with a made-up picture instead of a screen, for the tests.

use std::thread;
use std::time::{Duration, Instant};

use livekit::webrtc::prelude::I420Buffer;
use null9_share::capture::{Show, Source};
use null9_share::protocol::{Settings, Why};

struct MadeUp {
    chosen_after: Duration,
    ends_after: Duration,
}

impl Source for MadeUp {
    fn run(self, _: &Settings, mut show: Show) -> Why {
        thread::sleep(self.chosen_after);
        let start = Instant::now();
        let mut count = 0_usize;
        while start.elapsed() < self.ends_after {
            let mut picture = I420Buffer::new(640, 360);
            let (y, u, v) = picture.data_mut();
            for (i, light) in y.iter_mut().enumerate() {
                *light = (i / 7 + count * 5) as u8;
            }
            // The tests know the picture by this. A black or blank one has 128 or 0.
            u.fill(40);
            v.fill(count as u8);
            let frame_rate = show(picture);
            count += 1;
            thread::sleep(Duration::from_secs(1) / frame_rate);
        }
        Why::CaptureEnded
    }
}

fn main() {
    let seconds = |name, usual| {
        let given = std::env::var(name).ok().and_then(|text| text.parse().ok());
        Duration::from_secs(given.unwrap_or(usual))
    };
    null9_share::run::run(MadeUp {
        chosen_after: seconds("CHOSEN_AFTER", 0),
        ends_after: seconds("ENDS_AFTER", 600),
    });
}
