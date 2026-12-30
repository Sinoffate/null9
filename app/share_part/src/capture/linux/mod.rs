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
use crate::previews::{Previews, Small};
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

fn captured_of(frame: &DesktopFrame) -> Captured<'_> {
    Captured {
        data: frame.data(),
        stride: frame.stride(),
        size: (frame.width().unsigned_abs(), frame.height().unsigned_abs()),
    }
}

/// Takes in the pictures.
struct Taker<C> {
    show: Show,
    previews: Previews,
    encoding: Encoding<C>,
    wanted: Wanted,
}

impl<C: Card + Send + 'static> Taker<C> {
    /// Returns how many pictures to capture in a second from now on.
    fn take(&mut self, picture: Captured) -> u32 {
        let asked = self.wanted;
        self.wanted.key_frame = false;
        let (show, wanted) = (&mut self.show, &mut self.wanted);
        let mut give = |picture| {
            let now = show(picture);
            // There can be more than one before the encoder hears of it.
            *wanted = Wanted { key_frame: now.key_frame || wanted.key_frame, ..now };
        };
        if self.encoding.encode(picture, asked, &mut give) {
            if let Some(most) = self.previews.is_due(Instant::now()) {
                self.previews.give(Small::of(&mut picture.to_i420(), most));
            }
        } else {
            // The caller makes the small ones of these.
            give(Picture::Plain(picture.to_i420()));
        }
        self.wanted.frame_rate
    }
}

impl super::Source for super::Desktop {
    fn run(self, settings: &Settings, show: Show, previews: &Previews) -> Why {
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
            previews: previews.clone(),
            encoding: Encoding::<DriverCard>::new(settings.encoder, settings.preset),
            wanted: Wanted {
                frame_rate: settings.limits.frame_rate,
                height: settings.limits.height,
                kbps: settings.limits.kbps,
                key_frame: false,
                light: None,
            },
        };
        capturer.start_capture(None, move |captured| {
            let now = match captured {
                Ok(frame) => {
                    let frame_rate = taker.take(captured_of(&frame));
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

#[cfg(test)]
mod tests {
    use super::encoding::tests::{MadeUp, WANTED, with};
    use super::*;
    use crate::protocol::PreviewSize;

    #[test]
    fn makes_the_small_pictures_only_while_the_card_encodes() {
        // Red. The desktop gives blue first.
        let data = [0, 0, 255, 255].repeat(320 * 180);
        let picture = Captured { data: &data, stride: 320 * 4, size: (320, 180) };
        let most = Some(PreviewSize { width: 160, height: 1080 });
        for (works, size, count) in
            [(&[Encoder::Nvenc][..], most, 1), (&[Encoder::Nvenc], None, 0), (&[], most, 0)]
        {
            with(works);
            let (previews, pictures) = Previews::new();
            previews.turn(size);
            let mut taker = Taker::<MadeUp> {
                show: Box::new(|_| WANTED),
                previews,
                encoding: Encoding::new(Encoder::Automatic, 5),
                wanted: WANTED,
            };
            taker.take(picture);
            let small: Vec<_> = pictures.try_iter().collect();
            assert_eq!(small.len(), count);
            for small in small {
                assert_eq!((small.width, small.height), (160, 90));
                assert!(small.pixels[0] > 250 && small.pixels[1] < 5 && small.pixels[2] < 5);
            }
        }
    }
}
