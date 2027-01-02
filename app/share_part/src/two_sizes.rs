//! What a share needs to know for sending each picture in two sizes: the smaller frames that
//! wait, and whether there is room for both.

use std::collections::VecDeque;
use std::time::{Duration, Instant};

use crate::capture::{KeyFrames, WantedLight};
use crate::obs::h264::Frame;
use crate::protocol::{Light, Limits};

/// What the kit calls the smaller of two sizes.
pub const NAME: &str = "q";

/// The fewest pixels along the longest side of a picture that goes out in two sizes. WebRTC
/// leaves the smaller one out below this.
const LEAST_LENGTH: u32 = 480;

/// How many smaller frames may wait for a larger one. More means that one of the two encoders
/// fell behind, or stopped.
const MOST_WAITING: usize = 3;

/// How long to watch before deciding whether there is room.
const WATCHED: Duration = Duration::from_secs(10);

/// The smaller size to send next to a picture of this size, if that makes sense.
pub fn light_of(limits: Limits, shown: (u32, u32)) -> Option<Light> {
    let is_smaller = |light: &Light| light.height * 4 <= shown.1 * 3;
    limits.light.filter(is_smaller).filter(|_| shown.0.max(shown.1) >= LEAST_LENGTH)
}

/// The least that WebRTC may give the larger size, in kilobits per second. Without this, a size
/// that lost some frames gets less and less, although there is room. With too much, it would not
/// go out at all on a connection that is slower than the limit.
pub fn floor(limits: Limits, light: Light) -> u32 {
    (limits.kbps / 4).min(light.kbps * 2)
}

/// The smaller frames of one connection.
#[derive(Default)]
pub struct LightFrames {
    /// Whether the last one was good, so that the next one can build on it.
    goes_on: bool,
    keys: KeyFrames,
    /// What the media library thinks that the connection can take. Nothing before it says so.
    pub kbps: Option<u32>,
    /// Each goes out together with the next larger one.
    waiting: VecDeque<(Frame, (u32, u32))>,
}

impl LightFrames {
    /// Takes in the next one.
    pub fn add(&mut self, frame: Frame, size: (u32, u32)) {
        if self.waiting.len() == MOST_WAITING {
            self.begin_again();
        }
        self.goes_on |= frame.is_key;
        if !self.goes_on {
            return;
        }
        if frame.is_key {
            self.keys.came();
        }
        self.waiting.push_back((frame, size));
    }

    pub fn next(&mut self) -> Option<(Frame, (u32, u32))> {
        self.waiting.pop_front()
    }

    /// Leaves out everything before the next key frame.
    pub fn begin_again(&mut self) {
        self.goes_on = false;
        self.waiting.clear();
    }

    /// Nothing that the encoder was asked for, or that waits, is of use any more.
    pub fn forget(&mut self) {
        self.begin_again();
        self.keys = KeyFrames::default();
    }

    /// What to want from the encoder. `is_key_due` says whether the media library needs one.
    pub fn wanted(
        &mut self,
        light: Light,
        is_key_due: bool,
        least_kbps: u32,
        now: Instant,
    ) -> WantedLight {
        if is_key_due || !self.goes_on {
            self.keys.need();
        }
        let kbps =
            self.kbps.map_or(light.kbps, |now| now.clamp(least_kbps.min(light.kbps), light.kbps));
        WantedLight { height: light.height, kbps, key_frame: self.keys.ask(now) }
    }
}

/// What the media library has sent on one connection so far.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Sent {
    /// The frames of the larger and the smaller size.
    pub sharp: u32,
    pub light: u32,
    /// What the connection has for the larger one now.
    pub kbps: u32,
}

/// Watches whether the graphics card and the connection have room for two sizes. The sharp one
/// must not get worse for the other.
#[derive(Default)]
pub struct Space {
    /// When it began to watch, and what was sent until then. Nothing while no pictures go out.
    since: Option<(Instant, Sent)>,
    /// The first time, both the encoder and the connection are still getting going.
    has_settled: bool,
    /// The most that the connection had for the larger size.
    most_kbps: u32,
    /// How many pictures were not encoded, because nothing had changed.
    same: u32,
}

impl Space {
    /// Looks at what was sent, and returns whether there is still room.
    pub fn is_enough(&mut self, sent: Sent, limits: Limits, light: Light, now: Instant) -> bool {
        let (since, before) = *self.since.get_or_insert((now, sent));
        self.most_kbps = self.most_kbps.max(sent.kbps);
        let watched = now.saturating_duration_since(since);
        if watched < WATCHED {
            return true;
        }
        let [sharp, small] = [(sent.sharp, before.sharp), (sent.light, before.light)]
            .map(|(now, before)| f64::from(now.saturating_sub(before)));
        let wanted = watched.as_secs_f64() * f64::from(limits.frame_rate) - f64::from(self.same);
        // The card leaves pictures out when it can't keep up, and WebRTC stops the larger size when
        // the connection is too slow for it.
        let goes_on = sharp >= wanted * 0.75 && small >= sharp * 0.5;
        // Only if the smaller size takes a good part of what there is.
        let has_enough = self.most_kbps >= (limits.kbps / 2).min(light.kbps.saturating_mul(4));
        let is_enough = !self.has_settled || goes_on && has_enough;
        *self = Self { since: Some((now, sent)), has_settled: true, ..Self::default() };
        is_enough
    }

    /// Nothing changed, so that one picture less was encoded.
    pub fn same_as_before(&mut self) {
        self.same += 1;
    }

    /// No pictures go out now, so that what was sent means nothing.
    pub fn stopped(&mut self) {
        *self = Self::default();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const LIGHT: Light = Light { height: 540, kbps: 1200 };
    const LIMITS: Limits =
        Limits { frame_rate: 60, height: Some(1080), kbps: 8000, light: Some(LIGHT) };

    fn frame(is_key: bool) -> Frame {
        Frame { data: vec![], is_key }
    }

    #[test]
    fn sends_two_sizes_only_if_one_is_clearly_smaller() {
        assert_eq!(light_of(LIMITS, (1920, 1080)), Some(LIGHT));
        assert_eq!(light_of(LIMITS, (1280, 720)), Some(LIGHT));
        assert_eq!(light_of(LIMITS, (1024, 700)), None);
        let small = Light { height: 90, kbps: 200 };
        assert_eq!(light_of(Limits { light: Some(small), ..LIMITS }, (320, 180)), None);
        assert_eq!(light_of(Limits { light: None, ..LIMITS }, (1920, 1080)), None);
    }

    #[test]
    fn leaves_the_larger_size_enough_but_never_more_than_a_connection_has() {
        assert_eq!(floor(LIMITS, LIGHT), 2000);
        assert_eq!(floor(Limits { kbps: 50_000, ..LIMITS }, LIGHT), 2400);
    }

    #[test]
    fn keeps_the_smaller_frames_in_order_and_begins_with_a_key_frame() {
        let now = Instant::now();
        let mut frames = LightFrames::default();
        assert!(frames.wanted(LIGHT, false, 100, now).key_frame);
        frames.add(frame(false), (960, 540));
        assert!(frames.next().is_none());
        frames.add(frame(true), (960, 540));
        frames.add(frame(false), (960, 540));
        assert!(frames.next().is_some_and(|(frame, size)| frame.is_key && size == (960, 540)));
        assert!(frames.next().is_some_and(|(frame, _)| !frame.is_key));
        assert!(frames.next().is_none());
        let later = now + Duration::from_secs(1);
        assert!(!frames.wanted(LIGHT, false, 100, later).key_frame);
        assert!(frames.wanted(LIGHT, true, 100, later).key_frame);
    }

    #[test]
    fn begins_again_when_too_many_wait() {
        let mut frames = LightFrames::default();
        frames.add(frame(true), (960, 540));
        for _ in 0..MOST_WAITING {
            frames.add(frame(false), (960, 540));
        }
        assert!(frames.next().is_none());
        assert!(frames.wanted(LIGHT, false, 100, Instant::now()).key_frame);
    }

    #[test]
    fn keeps_the_bitrate_between_the_least_and_the_limit() {
        let mut frames = LightFrames::default();
        let mut kbps = |now| {
            frames.kbps = now;
            frames.wanted(LIGHT, false, 100, Instant::now()).kbps
        };
        assert_eq!([None, Some(0), Some(700), Some(9000)].map(&mut kbps), [1200, 100, 700, 1200]);
    }

    /// Sends this many frames of each size in a second. Returns after how many seconds there was no
    /// room any more.
    fn watch(sharp: u32, light: u32, kbps: u32, limits: Limits) -> Option<u64> {
        let (start, mut space) = (Instant::now(), Space::default());
        (0..60)
            .find(|second| {
                let sent = Sent { sharp: sharp * second, light: light * second, kbps };
                let now = start + Duration::from_secs(u64::from(*second));
                !space.is_enough(sent, limits, LIGHT, now)
            })
            .map(u64::from)
    }

    #[test]
    fn notices_when_there_is_no_room() {
        assert_eq!(watch(60, 60, 8000, LIMITS), None);
        assert_eq!(watch(50, 50, 4500, LIMITS), None);
        // The card loses many pictures, or makes only few of the smaller ones.
        assert_eq!(watch(40, 40, 8000, LIMITS), Some(20));
        assert_eq!(watch(60, 20, 8000, LIMITS), Some(20));
        // The larger size does not go out at all.
        assert_eq!(watch(0, 60, 0, LIMITS), Some(20));
        // The connection has little more than what the smaller size takes.
        assert_eq!(watch(60, 60, 3000, LIMITS), Some(20));
        // Far below the limit, but the smaller size is a small part of it.
        assert_eq!(watch(60, 60, 10_000, Limits { kbps: 50_000, ..LIMITS }), None);
    }

    #[test]
    fn expects_fewer_pictures_while_nothing_changes() {
        // The screen is still, and 10 of 60 pictures in a second are encoded.
        let watch = |sharp: u32, same: u32| {
            let (start, mut space) = (Instant::now(), Space::default());
            (0..60u32).all(|second| {
                let sent = Sent { sharp: sharp * second, light: sharp * second, kbps: 8000 };
                let now = start + Duration::from_secs(u64::from(second));
                let is_enough = space.is_enough(sent, LIMITS, LIGHT, now);
                (0..same).for_each(|_| space.same_as_before());
                is_enough
            })
        };
        assert!(watch(10, 50));
        assert!(!watch(10, 0));
        // The card loses half of those that it gets.
        assert!(!watch(20, 20));
    }

    #[test]
    fn does_not_count_while_nothing_goes_out() {
        let (start, mut space) = (Instant::now(), Space::default());
        let mut look = |second| {
            space.is_enough(Sent::default(), LIMITS, LIGHT, start + Duration::from_secs(second))
        };
        assert!(look(0) && look(10));
        space.stopped();
        let mut look = |second| {
            space.is_enough(Sent::default(), LIMITS, LIGHT, start + Duration::from_secs(second))
        };
        assert!(look(60) && look(70) && !look(80));
    }
}
