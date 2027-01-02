//! Small pictures of what is shared, so that the person who shares can see it too. They go to
//! the app through its pipe, and nowhere else.

use std::sync::mpsc::{Receiver, SyncSender, sync_channel};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use livekit::webrtc::native::yuv_helper;
use livekit::webrtc::prelude::{I420Buffer, VideoBuffer};

use crate::cover::Cover;
use crate::protocol::PreviewSize;

/// The largest that the app may ask for. small_picture.h has the same, and share_part.dart
/// takes no more.
pub const LONGEST: (u32, u32) = (1920, 1080);

/// 30 in a second look smooth, and cost less than what goes out at 60.
const EVERY: Duration = Duration::from_nanos(1_000_000_000 / 30);

/// How often there is one of the whole screen, for drawing a frame on it. It stands still so long that
/// a picture of itself in it doesn't flicker.
const EVERY_WHOLE: Duration = Duration::from_secs(1);

/// How much too early one may be. Pictures are captured at times of their own, and waiting for
/// the next one would often leave a gap twice as long.
const SLACK: Duration = Duration::from_millis(5);

/// A picture with four bytes for each pixel: red, green, blue, and one that is always 255.
#[derive(Clone)]
pub struct Small {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

impl Small {
    pub fn of(picture: &mut I420Buffer, most: PreviewSize) -> Self {
        let (width, height) = fit((picture.width(), picture.height()), most);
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
pub fn fit((width, height): (u32, u32), most: PreviewSize) -> (u32, u32) {
    let (width, height) = (f64::from(width), f64::from(height));
    let scale = (f64::from(most.width) / width).min(f64::from(most.height) / height).min(1.0);
    let of = |length: f64| ((length * scale).round() as u32).max(1);
    (of(width), of(height))
}

/// The small picture of what covers the share. It stays the same, so it is only drawn once.
#[derive(Default)]
pub struct SmallCover(Option<(Arc<Cover>, (u32, u32), Small)>);

impl SmallCover {
    /// Of this cover, for a share with pictures of this size.
    pub fn of(&mut self, cover: Arc<Cover>, captured: (u32, u32), most: PreviewSize) -> Small {
        let size = fit(captured, most);
        let is_right = |(before, at, _): &(_, _, _)| Arc::ptr_eq(before, &cover) && *at == size;
        let last = self.0.take().filter(is_right).unwrap_or_else(|| {
            let small = Small::of(&mut cover.draw(size), most);
            (cover, size, small)
        });
        self.0.insert(last).2.clone()
    }
}

#[derive(Default)]
struct Wanted {
    size: Option<PreviewSize>,
    /// Of the whole screen, and not of what viewers see.
    is_whole: bool,
    next: Option<Instant>,
}

/// Decides when the app gets a small picture. Whoever captures never waits for the app: a
/// picture is left out while the one before it is still on its way. A clone is another way to the
/// same ones.
#[derive(Clone)]
pub struct Previews {
    wanted: Arc<Mutex<Wanted>>,
    to_app: SyncSender<Small>,
}

impl Previews {
    /// The pictures come out of the second part. It is up to the caller to pass them on, as
    /// long as [`Previews::is_on`].
    pub fn new() -> (Self, Receiver<Small>) {
        let (to_app, pictures) = sync_channel(1);
        (Self { wanted: Arc::default(), to_app }, pictures)
    }

    fn wanted(&self) -> MutexGuard<'_, Wanted> {
        self.wanted.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// Gives pictures of at most this size from now on, or none.
    pub fn turn(&self, size: Option<PreviewSize>) {
        self.wanted().size = size;
    }

    /// Gives the whole screen as it was captured from now on, or what viewers see. The next one is
    /// due at once.
    pub fn look(&self, is_whole: bool) {
        let mut wanted = self.wanted();
        wanted.is_whole = is_whole;
        wanted.next = None;
    }

    pub fn is_on(&self) -> bool {
        self.wanted().size.is_some()
    }

    /// How large one of what viewers see may be, if it is time to make one. Then the next is not due
    /// before some time has passed.
    pub fn is_due(&self, now: Instant) -> Option<PreviewSize> {
        self.is_any_due(false, now)
    }

    /// The same for one of the whole screen. Only whoever captures can make it.
    pub fn is_whole_due(&self, now: Instant) -> Option<PreviewSize> {
        self.is_any_due(true, now)
    }

    fn is_any_due(&self, is_whole: bool, now: Instant) -> Option<PreviewSize> {
        let mut wanted = self.wanted();
        let size = wanted.size.filter(|_| wanted.is_whole == is_whole)?;
        let every = if is_whole { EVERY_WHOLE } else { EVERY };
        let next = wanted.next.unwrap_or(now);
        if now + SLACK < next {
            return None;
        }
        // After a pause, go on from now instead of catching up.
        wanted.next = Some((next + every).max(now + every - SLACK));
        Some(size)
    }

    pub fn give(&self, small: Small) {
        let _ = self.to_app.try_send(small);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const HD: PreviewSize = PreviewSize { width: 1920, height: 1080 };
    const PANEL: PreviewSize = PreviewSize { width: 480, height: 270 };

    #[test]
    fn keeps_the_shape_and_never_grows() {
        assert_eq!(fit((3840, 2160), HD), (1920, 1080));
        assert_eq!(fit((640, 360), HD), (640, 360));
        assert_eq!(fit((1080, 1920), PANEL), (152, 270));
        assert_eq!(fit((3440, 1440), HD), (1920, 804));
        assert_eq!(fit((10000, 1), PANEL), (480, 1));
    }

    #[test]
    fn makes_a_small_picture_in_the_right_colors() {
        // Pure red, as everything that we capture has it.
        let mut picture = I420Buffer::new(1920, 1080);
        let (y, u, v) = picture.data_mut();
        y.fill(82);
        u.fill(90);
        v.fill(240);
        let small = Small::of(&mut picture, PANEL);
        assert_eq!((small.width, small.height), (480, 270));
        assert_eq!(small.pixels.len(), 480 * 270 * 4);
        for pixel in small.pixels.chunks(4) {
            assert!(pixel[0] > 250 && pixel[1] < 5 && pixel[2] < 5 && pixel[3] == 255);
        }
    }

    #[test]
    fn draws_the_cover_again_only_for_a_change() {
        let color = |small: &Small| [small.pixels[0], small.pixels[1], small.pixels[2]];
        let [white, black] = [255, 0].map(|light| Arc::new(Cover::new([light; 3], None)));
        let mut last = SmallCover::default();
        let mut of = |cover: &Arc<Cover>, size, most| {
            let small = last.of(cover.clone(), size, most);
            (small.width, small.height, color(&small))
        };
        assert_eq!(of(&white, (1920, 1080), PANEL), (480, 270, [255; 3]));
        assert_eq!(of(&white, (1920, 1080), PANEL), (480, 270, [255; 3]));
        assert_eq!(of(&black, (1920, 1080), PANEL), (480, 270, [0; 3]));
        assert_eq!(of(&black, (1080, 1920), PANEL), (152, 270, [0; 3]));
        assert_eq!(of(&black, (1080, 1920), HD), (608, 1080, [0; 3]));
        // The one from before is still there, unless something changed.
        let kept = Arc::strong_count(&black);
        assert_eq!((kept, Arc::strong_count(&white)), (2, 1));
    }

    /// How many are due in two seconds of captures at this rate.
    fn due_at(rate: u32) -> usize {
        let start = Instant::now();
        let (previews, _pictures) = Previews::new();
        previews.turn(Some(HD));
        // Each capture is a little early or late.
        let late = |i: u32| Duration::from_millis(u64::from(i * 7 % 3));
        let captures = (0..2 * rate).map(|i| start + Duration::from_secs(1) * i / rate + late(i));
        captures.filter(|now| previews.is_due(*now).is_some()).count()
    }

    #[test]
    fn is_smooth_whatever_the_rate_of_the_share() {
        for rate in [30, 60, 144] {
            assert!((57..=62).contains(&due_at(rate)), "{} at {rate}", due_at(rate));
        }
        assert_eq!(due_at(15), 30);
    }

    #[test]
    fn is_due_only_while_on_and_catches_up_with_nothing() {
        let start = Instant::now();
        let after = |ms| start + Duration::from_millis(ms);
        let (previews, _pictures) = Previews::new();
        assert_eq!(previews.is_due(start), None);
        previews.turn(Some(HD));
        assert_eq!(previews.is_due(start), Some(HD));
        assert_eq!(previews.is_due(after(20)), None);
        previews.turn(Some(PANEL));
        assert_eq!(previews.is_due(after(1000)), Some(PANEL));
        assert_eq!(previews.is_due(after(1010)), None);
        previews.turn(None);
        assert_eq!(previews.is_due(after(2000)), None);
    }

    #[test]
    fn is_of_the_whole_screen_only_when_asked_for() {
        let start = Instant::now();
        let after = |ms| start + Duration::from_millis(ms);
        let (previews, _pictures) = Previews::new();
        previews.look(true);
        assert_eq!(previews.is_whole_due(start), None);
        previews.turn(Some(HD));
        assert_eq!(previews.is_due(start), None);
        assert_eq!(previews.is_whole_due(start), Some(HD));
        assert_eq!(previews.is_whole_due(after(900)), None);
        assert_eq!(previews.is_whole_due(after(1000)), Some(HD));
        previews.look(false);
        assert_eq!(previews.is_whole_due(after(1001)), None);
        assert_eq!(previews.is_due(after(1001)), Some(HD));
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
