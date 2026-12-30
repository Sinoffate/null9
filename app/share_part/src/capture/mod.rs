//! Captures what the person chose in the desktop's own window.

use std::time::{Duration, Instant};

use livekit::webrtc::prelude::I420Buffer;

use crate::obs::h264::Frame;
use crate::previews::Previews;
use crate::protocol::{Encoder, Settings, Why};

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "windows")]
mod windows;

/// Gets each captured picture, and says what it wants from now on.
pub type Show = Box<dyn FnMut(Picture) -> Wanted + Send>;

/// A captured picture. A source can change from one kind to the other, for example when the
/// graphics card fails. The share then connects again, so this should be rare.
pub enum Picture {
    /// The media library makes it smaller, and encodes it with the processor.
    Plain(I420Buffer),
    /// The graphics card did both already.
    Encoded {
        encoder: Encoder,
        /// From a `Rebuilder`, because nothing else in it would be encrypted.
        frame: Frame,
        size: (u32, u32),
        /// The size before the card made it smaller.
        captured: (u32, u32),
        /// The same picture in the smaller size and that size, if there are two.
        light: Option<(Frame, (u32, u32))>,
        /// When it was captured, in microseconds.
        time: i64,
    },
}

/// What a source should capture and encode.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Wanted {
    /// The most pictures in a second.
    pub frame_rate: u32,
    /// The most lines. Only for encoded pictures, like the ones after it.
    pub height: Option<u32>,
    /// What the connection can take now.
    pub kbps: u32,
    /// The next picture must be a key frame.
    pub key_frame: bool,
    /// The same for the smaller of two sizes.
    pub light: Option<WantedLight>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct WantedLight {
    pub height: u32,
    pub kbps: u32,
    pub key_frame: bool,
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

/// The encoders of graphics cards that work on this computer, best first.
pub fn encoders() -> Vec<Encoder> {
    #[cfg(target_os = "windows")]
    return windows::encoders();
    #[cfg(target_os = "linux")]
    return linux::encoders();
}

#[cfg(test)]
mod tests {
    use super::*;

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
