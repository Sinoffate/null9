//! Captures what the person chose in the desktop's own window, and encodes it on the graphics
//! card if there is an encoder that works.

use std::sync::{Arc, Mutex, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use livekit::webrtc::desktop_capturer::{
    CaptureError, DesktopCaptureSourceType, DesktopCapturer, DesktopCapturerOptions, DesktopFrame,
};

use self::card::{Card, DriverCard, Shape};
use self::encoding::{Captured, Encoding};
use super::{Picture, Show, Wanted};
use crate::protocol::{Encoder, Settings, Why};

mod card;
mod encoding;

/// How long the capture may give no picture before we take it as ended. The media library
/// repeats the last picture of a window that does not change.
const PATIENCE: Duration = Duration::from_secs(3);

pub fn encoders() -> Vec<Encoder> {
    let usual = Shape { size: (1920, 1080), frame_rate: 60 };
    [Encoder::Nvenc, Encoder::Card]
        .into_iter()
        .filter(|encoder| DriverCard::open(*encoder, usual, 8000, 5).is_some())
        .collect()
}

/// How the capture is going.
enum State {
    /// The person is still choosing.
    Waiting,
    Running {
        since: Instant,
        frame_rate: u32,
    },
    Failed,
}

/// Takes in the pictures.
struct Taker {
    show: Show,
    encoding: Encoding<DriverCard>,
    wanted: Wanted,
}

impl Taker {
    /// Returns how many pictures to capture in a second from now on.
    fn take(&mut self, frame: &DesktopFrame) -> u32 {
        let picture = Captured {
            data: frame.data(),
            stride: frame.stride(),
            size: (frame.width().unsigned_abs(), frame.height().unsigned_abs()),
        };
        let asked = self.wanted;
        self.wanted.key_frame = false;
        let (show, wanted) = (&mut self.show, &mut self.wanted);
        let mut give = |picture| {
            let now = show(picture);
            // There can be more than one before the encoder hears of it.
            *wanted = Wanted { key_frame: now.key_frame || wanted.key_frame, ..now };
        };
        if !self.encoding.encode(picture, asked, &mut give) {
            give(Picture::Plain(picture.to_i420()));
        }
        self.wanted.frame_rate
    }
}

impl super::Source for super::Desktop {
    fn run(self, settings: &Settings, show: Show) -> Why {
        // This kind lets the desktop offer both screens and windows.
        let mut options = DesktopCapturerOptions::new(DesktopCaptureSourceType::Generic);
        options.set_include_cursor(settings.cursor);
        let Some(mut capturer) = DesktopCapturer::new(options) else {
            return Why::CannotCapture;
        };
        let state = Arc::new(Mutex::new(State::Waiting));
        let result = state.clone();
        let mut taker = Taker {
            show,
            encoding: Encoding::new(settings.encoder, settings.preset),
            wanted: Wanted {
                frame_rate: settings.limits.frame_rate,
                height: settings.limits.height,
                kbps: settings.limits.kbps,
                key_frame: false,
            },
        };
        capturer.start_capture(None, move |captured| {
            let now = match captured {
                Ok(frame) => {
                    let frame_rate = taker.take(&frame);
                    State::Running { since: Instant::now(), frame_rate }
                }
                // The desktop has nothing new, or is still asking.
                Err(CaptureError::Temporary) => return,
                Err(CaptureError::Permanent) => State::Failed,
            };
            *result.lock().unwrap_or_else(PoisonError::into_inner) = now;
        });
        let mut wanted = settings.limits.frame_rate;
        let mut next = Instant::now();
        let mut has_started = false;
        loop {
            capturer.capture_frame();
            match *state.lock().unwrap_or_else(PoisonError::into_inner) {
                State::Waiting => {}
                State::Running { since, .. } if since.elapsed() > PATIENCE => {
                    return Why::CaptureEnded;
                }
                State::Running { frame_rate, .. } => {
                    has_started = true;
                    wanted = frame_rate;
                }
                State::Failed if has_started => return Why::CaptureEnded,
                State::Failed => return Why::NothingChosen,
            }
            // After a slow picture, carry on from now instead of catching up.
            next = (next + Duration::from_secs(1) / wanted).max(Instant::now());
            thread::sleep(next.saturating_duration_since(Instant::now()));
        }
    }
}
