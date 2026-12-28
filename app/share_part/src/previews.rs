//! Small pictures of what is shared, so that the person who shares can see it too. They go to
//! the app through its pipe, and nowhere else.

use std::sync::atomic::{AtomicBool, Ordering::Relaxed};
use std::sync::mpsc::{Receiver, SyncSender, sync_channel};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use livekit::webrtc::native::yuv_helper;
use livekit::webrtc::prelude::{I420Buffer, VideoBuffer};

/// The largest small picture. card.h has the same, and share_part.dart takes no more.
pub const LONGEST: (u32, u32) = (960, 540);

/// Ten in a second are enough to see what goes out, and leave the computer to the share.
const EVERY: Duration = Duration::from_millis(100);

/// A picture with four bytes for each pixel: red, green, blue, and one that is always 255.
pub struct Small {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

impl Small {
    pub fn of(picture: &mut I420Buffer) -> Self {
        let (width, height) = fit(picture.width(), picture.height());
        let scaled = picture.scale(width as i32, height as i32);
        let (y, u, v) = scaled.data();
        let (stride_y, stride_u, stride_v) = scaled.strides();
        let mut pixels = vec![0; (width * height * 4) as usize];
        // The library names the bytes from the last to the first.
        yuv_helper::i420_to_abgr(
            y,
            stride_y,
            u,
            stride_u,
            v,
            stride_v,
            &mut pixels,
            width * 4,
            width as i32,
            height as i32,
        );
        Self { width, height, pixels }
    }
}

/// The size of the small picture of one with this size. It keeps the shape.
fn fit(width: u32, height: u32) -> (u32, u32) {
    let (width, height) = (f64::from(width), f64::from(height));
    let scale = (f64::from(LONGEST.0) / width).min(f64::from(LONGEST.1) / height).min(1.0);
    let of = |length: f64| ((length * scale).round() as u32).max(1);
    (of(width), of(height))
}

/// Decides when the app gets a small picture. Whoever captures never waits for the app: a
/// picture is left out while the one before it is still on its way. A clone is another way to the
/// same ones.
#[derive(Clone)]
pub struct Previews {
    is_on: Arc<AtomicBool>,
    last: Arc<Mutex<Option<Instant>>>,
    to_app: SyncSender<Small>,
}

impl Previews {
    /// The pictures come out of the second part. It is up to the caller to pass them on, as
    /// long as [`Previews::is_on`].
    pub fn new() -> (Self, Receiver<Small>) {
        let (to_app, pictures) = sync_channel(1);
        (Self { is_on: Arc::default(), last: Arc::default(), to_app }, pictures)
    }

    pub fn turn(&self, is_on: bool) {
        self.is_on.store(is_on, Relaxed);
    }

    pub fn is_on(&self) -> bool {
        self.is_on.load(Relaxed)
    }

    /// Whether to make one now. If so, the next is not due before some time has passed.
    pub fn is_due(&self, now: Instant) -> bool {
        if !self.is_on() {
            return false;
        }
        let mut last = self.last.lock().unwrap_or_else(PoisonError::into_inner);
        if last.is_some_and(|last| now.saturating_duration_since(last) < EVERY) {
            return false;
        }
        *last = Some(now);
        true
    }

    pub fn give(&self, small: Small) {
        let _ = self.to_app.try_send(small);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keeps_the_shape_and_never_grows() {
        assert_eq!(fit(3840, 2160), (960, 540));
        assert_eq!(fit(640, 360), (640, 360));
        assert_eq!(fit(1080, 1920), (304, 540));
        assert_eq!(fit(5120, 1440), (960, 270));
        assert_eq!(fit(10000, 1), (960, 1));
    }

    #[test]
    fn makes_a_small_picture_in_the_right_colors() {
        // Pure red, as everything that we capture has it.
        let mut picture = I420Buffer::new(1920, 1080);
        let (y, u, v) = picture.data_mut();
        y.fill(82);
        u.fill(90);
        v.fill(240);
        let small = Small::of(&mut picture);
        assert_eq!((small.width, small.height), (960, 540));
        assert_eq!(small.pixels.len(), 960 * 540 * 4);
        for pixel in small.pixels.chunks(4) {
            assert!(pixel[0] > 250 && pixel[1] < 5 && pixel[2] < 5 && pixel[3] == 255);
        }
    }

    #[test]
    fn is_due_only_while_on_and_not_all_the_time() {
        let start = Instant::now();
        let after = |ms| start + Duration::from_millis(ms);
        let (previews, _pictures) = Previews::new();
        assert!(!previews.is_due(start));
        previews.turn(true);
        assert!(previews.is_due(start));
        assert!(!previews.is_due(after(99)));
        assert!(previews.is_due(after(100)));
        previews.turn(false);
        assert!(!previews.is_due(after(300)));
    }

    #[test]
    fn never_waits_for_the_app() {
        let (previews, pictures) = Previews::new();
        for width in 1..=3 {
            previews.give(Small { width, height: 1, pixels: vec![] });
        }
        assert_eq!(pictures.try_iter().map(|small| small.width).collect::<Vec<_>>(), [1]);
    }
}
