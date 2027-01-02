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
use crate::cover::Mark;
use crate::previews::{Previews, Small};
use crate::protocol::{Encoder, Format, Settings, Why};

mod card;
mod encoding;
mod marks;

/// How long the capture may give no picture before we take it as ended. The media library
/// repeats the last picture of a window that does not change.
const PATIENCE: Duration = Duration::from_secs(3);

pub fn encoders() -> Vec<(Encoder, Format)> {
    super::encoders_that(|encoder, format| {
        let usual = Shape { size: (1920, 1080), frame_rate: 60, format };
        DriverCard::open(encoder, usual, 8000, 5).is_some()
    })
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
    /// The cover as it was drawn last, for this mark and size.
    drawn: Option<(Mark, (u32, u32), Vec<u8>)>,
}

impl<C: Card + Send + 'static> Taker<C> {
    /// Returns how many pictures to capture in a second from now on.
    fn take(&mut self, picture: Captured) -> u32 {
        let asked = self.wanted.clone();
        self.wanted.key_frame = false;
        let mark = asked.mark();
        let shown = match &asked.cover {
            Some(cover) => {
                let drawn = self.drawn.take();
                let is_right = |drawn: &(_, _, _)| (drawn.0, drawn.1) == (mark, picture.size);
                let draw = || (mark, picture.size, cover.draw_as_captured(picture.size));
                let (_, _, data) = self.drawn.insert(drawn.filter(is_right).unwrap_or_else(draw));
                Captured { data, stride: picture.size.0 * 4, size: picture.size }
            }
            None => {
                self.drawn = None;
                picture
            }
        };
        let (show, wanted) = (&mut self.show, &mut self.wanted);
        let mut give = |picture| {
            let now = show(Some(picture));
            // There can be more than one before the encoder hears of it.
            *wanted = Wanted { key_frame: now.key_frame || wanted.key_frame, ..now };
        };
        if self.encoding.encode(shown, mark, &asked, &mut give) {
            if let Some(most) = self.previews.is_due(Instant::now()) {
                self.previews.give(Small::of(&mut shown.to_i420(), most));
            }
        } else {
            // The caller makes the small ones of these, and covers them.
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
            wanted: Wanted::first(settings),
            drawn: None,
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
    use super::encoding::tests::{MadeUp, WANTED, lag, sent, with};
    use super::*;
    use crate::cover::Cover;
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
                drawn: None,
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

    #[test]
    fn encodes_the_cover_and_knows_which_frames_show_it() {
        with(&[Encoder::Nvenc]);
        lag();
        // The screen is black, and the cover white.
        let data = vec![0; 320 * 180 * 4];
        let picture = Captured { data: &data, stride: 320 * 4, size: (320, 180) };
        let (previews, pictures) = Previews::new();
        previews.turn(Some(PreviewSize { width: 320, height: 180 }));
        let screen = |turn| Wanted { turn, ..WANTED };
        let cover = Some(Arc::new(Cover::new([255; 3], None)));
        let covered = Wanted { turn: 1, cover, ..WANTED };
        let (tell, marks) = std::sync::mpsc::channel();
        let mut taker = Taker::<MadeUp> {
            show: Box::new(move |picture| {
                let Some(Picture::Encoded { mark, .. }) = picture else { panic!() };
                tell.send((mark.turn, mark.is_cover)).unwrap();
                WANTED
            }),
            previews,
            encoding: Encoding::new(Encoder::Automatic, 5),
            wanted: WANTED,
            drawn: None,
        };
        for wanted in [screen(0), covered.clone(), covered, screen(2), screen(2)] {
            taker.wanted = wanted;
            taker.take(picture);
            // So that the times differ, and a small picture is due.
            thread::sleep(Duration::from_millis(40));
        }
        assert_eq!(sent(), [16, 235, 235, 16, 16]);
        assert_eq!(
            marks.try_iter().collect::<Vec<_>>(),
            [(0, false), (1, true), (1, true), (2, false)]
        );
        // There is room for one until somebody takes it.
        assert!(pictures.try_iter().all(|small| small.pixels[0] < 5));
        taker.previews.turn(Some(PreviewSize { width: 320, height: 180 }));
        thread::sleep(Duration::from_millis(40));
        taker.wanted = Wanted { cover: Some(Arc::new(Cover::new([255; 3], None))), ..WANTED };
        taker.take(picture);
        assert!(pictures.try_iter().next().unwrap().pixels[0] > 250);
    }
}
