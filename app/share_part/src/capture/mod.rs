//! Captures what the person chose in the desktop's own window.

use std::collections::VecDeque;
use std::sync::Arc;
use std::time::{Duration, Instant};

use livekit::webrtc::prelude::I420Buffer;

use crate::cover::{Cover, Mark};
use crate::obs::h264::Frame;
use crate::previews::Previews;
use crate::protocol::{Encoder, Format, Limits, Settings, Why};

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "windows")]
mod windows;

/// Gets each captured picture, and says what it wants from now on.
pub type Show = Box<dyn FnMut(Picture) -> Wanted + Send>;

/// A captured picture. A source can change from one kind to the other, for example when the
/// graphics card fails. The share then connects again, so this should be rare.
pub enum Picture {
    /// The media library makes it smaller, and encodes it with the processor. It always shows the
    /// screen, and the share puts the cover in its place.
    Plain(I420Buffer),
    /// The graphics card did both already.
    Encoded {
        encoder: Encoder,
        format: Format,
        /// From a `Rebuilder`, because nothing else in it would be encrypted.
        frame: Frame,
        size: (u32, u32),
        /// The size before the card made it smaller.
        captured: (u32, u32),
        /// When it was captured, in microseconds.
        time: i64,
        /// What it shows.
        mark: Mark,
    },
}

/// What a source should capture and encode.
#[derive(Clone, Debug)]
pub struct Wanted {
    /// The most pictures in a second.
    pub frame_rate: u32,
    /// The most lines. Only for encoded pictures, like the ones after it.
    pub height: Option<u32>,
    /// What the connection can take now.
    pub kbps: u32,
    /// The next picture must be a key frame.
    pub key_frame: bool,
    /// What to encode as, if there is a card that can.
    pub format: Format,
    /// The turn for the marks of encoded pictures from now on.
    pub turn: u64,
    /// Encode this in place of the screen. Whoever can't do that marks what it really gives.
    pub cover: Option<Arc<Cover>>,
}

impl Wanted {
    /// What to begin with.
    fn first(settings: &Settings) -> Self {
        let Limits { frame_rate, height, kbps } = settings.limits;
        let format = settings.format;
        Self { frame_rate, height, kbps, key_frame: false, format, turn: 0, cover: None }
    }

    /// The mark for an encoded picture that shows the cover, if there is one.
    pub fn mark(&self) -> Mark {
        Mark { turn: self.turn, is_cover: self.cover.is_some() }
    }
}

/// Knows what the frames of an encoder show. Some come out long after their picture went in.
#[derive(Default)]
struct Marks {
    /// Since when the pictures that go in have each mark.
    since: VecDeque<(i64, Mark)>,
}

impl Marks {
    /// A picture goes in at this time.
    fn goes_in(&mut self, time: i64, mark: Mark) {
        if self.since.back().is_none_or(|(_, last)| *last != mark) {
            self.since.push_back((time, mark));
        }
    }

    /// What the frame of the picture from this time shows. Frames come out in order.
    fn comes_out(&mut self, time: i64) -> Mark {
        while self.since.get(1).is_some_and(|(since, _)| *since <= time) {
            self.since.pop_front();
        }
        self.since.front().map(|(_, mark)| *mark).unwrap_or_default()
    }
}

/// How each format is called in card.h and card.cc.
fn number_of(format: Format) -> i32 {
    match format {
        Format::H264 => 0,
        Format::H265 => 1,
        Format::Av1 => 2,
    }
}

/// Decides when to ask an encoder for a key frame. It takes a moment to make one, and must
/// not get asked again for every picture until then.
#[derive(Default)]
pub struct KeyFrames {
    is_due: bool,
    asked: Option<Instant>,
}

impl KeyFrames {
    /// How long an encoder may take before it is asked again.
    const PATIENCE: Duration = Duration::from_millis(500);

    pub fn need(&mut self) {
        self.is_due = true;
    }

    /// One goes out.
    pub fn came(&mut self) {
        self.is_due = false;
    }

    /// Whether to ask for one now.
    pub fn ask(&mut self, now: Instant) -> bool {
        let is_early =
            self.asked.is_some_and(|asked| now.saturating_duration_since(asked) < Self::PATIENCE);
        if !self.is_due || is_early {
            return false;
        }
        self.asked = Some(now);
        true
    }
}

/// Where the pictures come from. The tests use a made-up source.
pub trait Source: Send + 'static {
    /// Gives each picture to `show` until the capture ends, and returns why it ended. While it
    /// gives encoded ones, it also gives a small one to `previews` whenever one is due. For
    /// plain ones, the caller makes them.
    fn run(self, settings: &Settings, show: Show, previews: &Previews) -> Why;
}

/// Linux under Wayland: the desktop asks the person what to share. On Windows, the app does.
pub struct Desktop;

/// The encoders of graphics cards that work on this computer, best first, each with every format
/// that it can make. Those that can't make H.264 are left out.
pub fn encoders() -> Vec<(Encoder, Format)> {
    #[cfg(target_os = "windows")]
    return windows::encoders();
    #[cfg(target_os = "linux")]
    return linux::encoders();
}

/// Every encoder of a graphics card with every format that `works` says it can make.
fn encoders_that(works: impl Fn(Encoder, Format) -> bool) -> Vec<(Encoder, Format)> {
    let mut all = vec![];
    for encoder in [Encoder::Nvenc, Encoder::Card] {
        if works(encoder, Format::H264) {
            all.push((encoder, Format::H264));
            let newer = [Format::H265, Format::Av1].into_iter();
            all.extend(newer.filter(|one| works(encoder, *one)).map(|one| (encoder, one)));
        }
    }
    all
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lists_encoders_that_make_h264_with_all_their_formats() {
        use Encoder::{Card, Nvenc};
        use Format::{Av1, H264, H265};
        assert_eq!(encoders_that(|_, _| false), []);
        assert_eq!(encoders_that(|_, format| format != H264), []);
        let works = |encoder, format| encoder == Nvenc && format != H265 || format == H264;
        assert_eq!(encoders_that(works), [(Nvenc, H264), (Nvenc, Av1), (Card, H264)]);
    }

    #[test]
    fn knows_what_late_frames_show() {
        let mark = |turn| Mark { turn, is_cover: turn % 2 == 1 };
        let mut marks = Marks::default();
        for (time, turn) in [(10, 0), (20, 0), (30, 1), (40, 2), (50, 2), (60, 3)] {
            marks.goes_in(time, mark(turn));
        }
        assert_eq!([10, 20, 30].map(|time| marks.comes_out(time)), [mark(0), mark(0), mark(1)]);
        marks.goes_in(70, mark(3));
        // It left one out.
        assert_eq!([50, 60, 70].map(|time| marks.comes_out(time)), [mark(2), mark(3), mark(3)]);
    }

    #[test]
    fn asks_for_a_key_frame_until_one_comes() {
        let start = Instant::now();
        let after = |ms| start + Duration::from_millis(ms);
        let mut keys = KeyFrames::default();
        assert!(!keys.ask(start));
        keys.need();
        assert!(keys.ask(start));
        keys.need();
        assert!(!keys.ask(after(499)));
        assert!(keys.ask(after(500)));
        keys.came();
        assert!(!keys.ask(after(2000)));
        // Many viewers who come at once don't get one each.
        keys.need();
        assert!(keys.ask(after(2100)));
        keys.came();
        keys.need();
        assert!(!keys.ask(after(2200)));
        assert!(keys.ask(after(2600)));
    }
}
