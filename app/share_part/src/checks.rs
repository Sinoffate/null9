//! What must be true before a picture may leave.

use std::time::{Duration, Instant};

use crate::protocol::Format;

/// How long pictures may go without proof that they are encrypted.
const PATIENCE: Duration = Duration::from_secs(2);

/// Whether the encryption is known to work with a codec, and it is the one of our pictures. The
/// encryption leaves other bytes readable in each format, so it must never take one for another.
/// Without a `format`, the media library encodes them, and never as H.265 or AV1.
pub fn is_allowed(mime_type: &str, format: Option<Format>) -> bool {
    let allowed: &[_] = match format {
        None => &["video/VP8", "video/H264"],
        Some(Format::H264) => &["video/H264"],
        Some(Format::H265) => &["video/H265"],
        Some(Format::Av1) => &["video/AV1"],
    };
    allowed.iter().any(|codec| codec.eq_ignore_ascii_case(mime_type))
}

/// Whether a codec keeps what is heard out of the sizes of its packets. Our patch to the kit
/// asks for a constant bitrate for this one alone.
pub fn is_allowed_for_sound(mime_type: &str) -> bool {
    mime_type.eq_ignore_ascii_case("audio/opus")
}

/// Follows whether the encryption of one connection works.
///
/// The media library drops every picture that it can't encrypt. This decides which pictures
/// it gets, and notices when it drops them all.
#[derive(Default)]
pub struct Checks {
    slot: Option<u8>,
    may_start: bool,
    /// What the library said last. It speaks up only when this changes.
    works: bool,
    is_announced: bool,
    waiting_since: Option<Instant>,
    /// Set if the pictures are encoded already. Then the proof is due only once there was
    /// something to encrypt.
    is_encoded: bool,
    /// The key frames that were given on while there was no proof.
    keys: u32,
}

impl Checks {
    /// For pictures that are encoded already, whose key frames can be seconds apart.
    pub fn of_encoded() -> Self {
        Self { is_encoded: true, ..Self::default() }
    }

    /// Whether the media library gets encoded pictures from now on, or encodes them itself.
    /// That takes a new connection, so nothing goes out before the next one.
    pub fn change_to(&mut self, is_encoded: bool) {
        self.is_encoded = is_encoded;
        self.disconnected();
    }

    /// Whether the media library has yet to prove that it encrypts what it gets.
    pub fn needs_proof(&self) -> bool {
        self.may_send() && !self.works
    }

    /// An encoded key frame goes to the media library now.
    pub fn gave_key_frame(&mut self, now: Instant) {
        if !self.needs_proof() {
            return;
        }
        self.keys += 1;
        // The library can drop the first one while it is still getting ready.
        if self.keys == 2 {
            self.waiting_since = Some(now);
        }
    }

    /// The slot that the app wants us to use, for this connection and the ones after it.
    /// Like the other two, it returns whether the app should now hear that pictures go out
    /// encrypted.
    pub fn use_slot(&mut self, slot: Option<u8>, now: Instant) -> bool {
        self.slot = slot;
        self.changed(now)
    }

    /// Encryption is attached, and the codec is allowed.
    pub fn may_start(&mut self, now: Instant) -> bool {
        self.may_start = true;
        self.changed(now)
    }

    /// The media library says that encryption works, or does not.
    pub fn reported(&mut self, works: bool, now: Instant) -> bool {
        self.works = works;
        self.changed(now)
    }

    /// The connection is gone. All checks start again with the next one.
    pub fn disconnected(&mut self) {
        *self = Self { slot: self.slot, is_encoded: self.is_encoded, ..Self::default() };
    }

    /// The slot to encrypt with. Nothing means the one without a key.
    pub fn slot(&self) -> Option<u8> {
        self.slot.filter(|_| self.may_start)
    }

    /// Whether to give the encoder the person's pictures.
    pub fn may_send(&self) -> bool {
        self.slot().is_some()
    }

    /// Whether we should have had proof by now, and have not.
    pub fn failed(&self, now: Instant) -> bool {
        self.waiting_since.is_some_and(|since| now.duration_since(since) > PATIENCE)
    }

    fn changed(&mut self, now: Instant) -> bool {
        if self.needs_proof() {
            if !self.is_encoded {
                self.waiting_since.get_or_insert(now);
            }
        } else {
            self.waiting_since = None;
            self.keys = 0;
        }
        let was_announced = self.is_announced;
        self.is_announced = self.may_send() && self.works;
        self.is_announced && !was_announced
    }
}

/// The size to send for a captured size, with no more than `height` lines. Encoders want
/// even numbers.
pub fn shrink(width: u32, height: u32, limit: Option<u32>) -> (u32, u32) {
    let lines = limit.map_or(height, |limit| limit.min(height));
    let columns = u64::from(width) * u64::from(lines) / u64::from(height.max(1));
    ((columns as u32 & !1).max(2), (lines & !1).max(2))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn working(now: Instant) -> Checks {
        let mut checks = Checks::default();
        checks.use_slot(Some(3), now);
        checks.may_start(now);
        assert!(checks.reported(true, now));
        checks
    }

    #[test]
    fn allows_only_the_codec_of_the_pictures() {
        let codecs = ["video/VP8", "video/h264", "video/H265", "video/AV1"];
        for (format, right) in [
            (None, &codecs[..2]),
            (Some(Format::H264), &codecs[1..2]),
            (Some(Format::H265), &codecs[2..3]),
            (Some(Format::Av1), &codecs[3..]),
        ] {
            for codec in codecs {
                assert_eq!(is_allowed(codec, format), right.contains(&codec), "{codec}");
            }
            for codec in ["video/VP9", "video/VP80", "video/AV1X", "audio/opus", ""] {
                assert!(!is_allowed(codec, format), "{codec}");
            }
        }
    }

    #[test]
    fn allows_one_codec_for_sound() {
        assert!(is_allowed_for_sound("audio/opus") && is_allowed_for_sound("audio/OPUS"));
        for codec in ["audio/PCMU", "audio/CN", "audio/red", "audio/opus2", "video/VP8", ""] {
            assert!(!is_allowed_for_sound(codec), "{codec}");
        }
    }

    #[test]
    fn sends_nothing_before_every_check_passed() {
        let now = Instant::now();
        let mut checks = Checks::default();
        assert!(!checks.may_send());
        checks.use_slot(Some(3), now);
        assert!(!checks.may_send());
        assert_eq!(checks.slot(), None);
        checks.may_start(now);
        assert!(checks.may_send());
        assert_eq!(checks.slot(), Some(3));
    }

    #[test]
    fn sends_nothing_without_a_slot() {
        let now = Instant::now();
        let mut checks = Checks::default();
        checks.may_start(now);
        assert!(!checks.may_send());
        let mut checks = working(now);
        checks.use_slot(None, now);
        assert!(!checks.may_send());
        assert_eq!(checks.slot(), None);
    }

    #[test]
    fn says_once_that_pictures_are_encrypted() {
        let now = Instant::now();
        let mut checks = working(now);
        assert!(!checks.reported(true, now));
        checks.use_slot(Some(4), now);
        assert!(!checks.reported(true, now));
        // After a pause it has to be proved again.
        checks.use_slot(None, now);
        assert!(!checks.reported(false, now));
        checks.use_slot(Some(5), now);
        assert!(checks.reported(true, now));
    }

    #[test]
    fn says_it_again_after_a_pause_that_the_library_did_not_notice() {
        let now = Instant::now();
        let mut checks = working(now);
        assert!(!checks.use_slot(None, now));
        assert!(checks.use_slot(Some(4), now));
    }

    #[test]
    fn a_late_report_does_not_count_without_a_slot() {
        let now = Instant::now();
        let mut checks = working(now);
        checks.use_slot(None, now);
        assert!(!checks.reported(true, now));
    }

    #[test]
    fn starts_again_after_a_broken_connection() {
        let now = Instant::now();
        let mut checks = working(now);
        checks.disconnected();
        assert!(!checks.may_send());
        assert!(!checks.failed(now + PATIENCE * 2));
        checks.may_start(now);
        assert_eq!(checks.slot(), Some(3));
        assert!(checks.reported(true, now));
    }

    #[test]
    fn fails_without_proof_in_time() {
        let now = Instant::now();
        let late = now + PATIENCE + Duration::from_millis(1);
        let mut checks = Checks::default();
        checks.use_slot(Some(3), now);
        assert!(!checks.failed(late));
        checks.may_start(now);
        assert!(!checks.failed(now + PATIENCE));
        assert!(checks.failed(late));
        assert!(!working(now).failed(late));

        let mut checks = working(now);
        checks.reported(false, now);
        assert!(!checks.failed(now + PATIENCE));
        assert!(checks.failed(late));

        let mut checks = working(now);
        checks.use_slot(None, now);
        checks.reported(false, now);
        assert!(!checks.failed(late));
        checks.use_slot(Some(4), late);
        assert!(!checks.failed(late + PATIENCE));
        assert!(checks.failed(late + PATIENCE * 2));
    }

    #[test]
    fn encoded_pictures_need_no_proof_before_its_second_key_frame() {
        let now = Instant::now();
        let much_later = now + PATIENCE * 10;
        let mut checks = Checks::of_encoded();
        checks.use_slot(Some(3), now);
        checks.gave_key_frame(now);
        checks.may_start(now);
        assert!(!checks.failed(much_later));
        checks.gave_key_frame(now);
        assert!(!checks.failed(much_later));
        checks.gave_key_frame(now);
        assert!(!checks.failed(now + PATIENCE));
        assert!(checks.failed(much_later));
        // More of them give it no more time.
        checks.gave_key_frame(much_later);
        assert!(checks.failed(much_later));
        assert!(checks.reported(true, much_later));
        assert!(!checks.failed(much_later + PATIENCE * 2));

        checks.disconnected();
        checks.may_start(now);
        assert!(!checks.failed(much_later));
    }

    #[test]
    fn sends_nothing_after_a_change_before_the_next_connection() {
        let now = Instant::now();
        for is_encoded in [true, false] {
            let mut checks = working(now);
            checks.change_to(is_encoded);
            assert!(!checks.may_send());
            // The old connection may still say something.
            assert!(!checks.reported(true, now));
            assert_eq!(checks.slot(), None);
            checks.disconnected();
            checks.may_start(now);
            assert!(checks.needs_proof());
            // Only the library itself makes key frames without being told.
            assert_eq!(checks.failed(now + PATIENCE * 2), !is_encoded);
        }
    }

    #[test]
    fn shrinks_and_keeps_the_shape() {
        assert_eq!(shrink(1920, 1080, None), (1920, 1080));
        assert_eq!(shrink(1920, 1080, Some(2160)), (1920, 1080));
        assert_eq!(shrink(1920, 1080, Some(720)), (1280, 720));
        assert_eq!(shrink(801, 601, None), (800, 600));
        assert_eq!(shrink(1000, 777, Some(333)), (428, 332));
        assert_eq!(shrink(1, 5000, Some(100)), (2, 100));
    }
}
