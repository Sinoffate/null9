//! Turns the sound that OBS sends into plain samples, and gives them on at an even pace.

use std::collections::VecDeque;
use std::ffi::{c_int, c_uchar};
use std::ptr;

pub const SAMPLE_RATE: u32 = 48_000;
pub const SIDES: u32 = 2;

/// What goes on every 10 ms.
pub const TURN: usize = (SAMPLE_RATE / 100 * SIDES) as usize;

/// The longest that one packet of Opus can last, 120 ms.
const LONGEST: usize = TURN * 12;

/// How much has to wait here before any goes on, so that a packet that is a little late
/// leaves no hole.
const START: usize = TURN * 4;

/// With more than this waiting, the sound would be noticeably behind the picture.
const MOST: usize = TURN * 20;

/// Part of Opus. Its size is not known here.
#[repr(C)]
struct OpusDecoder {
    _private: [u8; 0],
}

// WebRTC holds a whole copy of Opus, and is linked in already. These are from its `opus.h`,
// which never changes them.
unsafe extern "C" {
    fn opus_decoder_create(rate: i32, channels: c_int, error: *mut c_int) -> *mut OpusDecoder;
    fn opus_decode(
        decoder: *mut OpusDecoder,
        data: *const c_uchar,
        length: i32,
        samples: *mut i16,
        room: c_int,
        repair: c_int,
    ) -> c_int;
    fn opus_decoder_destroy(decoder: *mut OpusDecoder);
}

/// Decodes the sound of one stream.
pub struct Decoder(ptr::NonNull<OpusDecoder>);

impl Decoder {
    pub fn new() -> Option<Self> {
        let mut error = 0;
        // SAFETY: Opus writes only the error, and we own what it returns.
        let made =
            unsafe { opus_decoder_create(SAMPLE_RATE as i32, SIDES as c_int, &raw mut error) };
        ptr::NonNull::new(made).filter(|_| error == 0).map(Self)
    }

    /// The samples of a packet, or nothing if it is none of Opus.
    pub fn decode(&mut self, packet: &[u8]) -> Option<Vec<i16>> {
        let length = i32::try_from(packet.len()).ok().filter(|length| *length > 0)?;
        let mut samples = vec![0; LONGEST];
        let room = (LONGEST / SIDES as usize) as c_int;
        // SAFETY: the decoder is ours alone, `packet` has `length` bytes, and `samples` has
        // room for `room` of them on each side.
        let count = unsafe {
            opus_decode(self.0.as_ptr(), packet.as_ptr(), length, samples.as_mut_ptr(), room, 0)
        };
        samples.truncate(usize::try_from(count).ok()? * SIDES as usize);
        Some(samples)
    }
}

impl Drop for Decoder {
    fn drop(&mut self) {
        // SAFETY: nothing else has it, and it is not used any more.
        unsafe { opus_decoder_destroy(self.0.as_ptr()) }
    }
}

/// Gives sound on without a pause, whatever comes in, so that nobody can tell from the packets
/// when there is any.
#[derive(Default)]
pub struct Pace {
    waiting: VecDeque<i16>,
    goes_on: bool,
}

impl Pace {
    pub fn add(&mut self, samples: &[i16]) {
        self.waiting.extend(samples);
        if self.waiting.len() > MOST {
            self.waiting.drain(..self.waiting.len() - START);
        }
        self.goes_on |= self.waiting.len() >= START;
    }

    /// The next 10 ms. Silence if there is nothing.
    pub fn turn(&mut self) -> Vec<i16> {
        if self.waiting.len() < TURN {
            self.goes_on = false;
        }
        if !self.goes_on {
            return vec![0; TURN];
        }
        self.waiting.drain(..TURN).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn survives_what_is_no_sound() {
        let mut decoder = Decoder::new().unwrap();
        assert_eq!(decoder.decode(&[]), None);
        // It says that it has more frames than fit in the longest packet.
        assert_eq!(decoder.decode(&[0xff, 0x3f, 0, 0]), None);
        for first in 0..=255 {
            for length in [1, 2, 3, 100, 2000] {
                if let Some(samples) = decoder.decode(&vec![first; length]) {
                    assert!(samples.len() <= LONGEST);
                }
            }
        }
        // One frame of 20 ms with nothing in it.
        assert_eq!(decoder.decode(&[0xfc]).map(|samples| samples.len()), Some(TURN * 2));
    }

    #[test]
    fn waits_for_a_little_sound_before_it_begins() {
        let mut pace = Pace::default();
        pace.add(&[1; START - 1]);
        assert_eq!(pace.turn(), [0; TURN]);
        pace.add(&[1]);
        for _ in 0..START / TURN {
            assert_eq!(pace.turn(), [1; TURN]);
        }
        // Then it has run out, and waits again.
        assert_eq!(pace.turn(), [0; TURN]);
        pace.add(&[2; TURN]);
        assert_eq!(pace.turn(), [0; TURN]);
        pace.add(&[2; START]);
        assert_eq!(pace.turn(), [2; TURN]);
    }

    #[test]
    fn catches_up_when_it_is_far_behind() {
        let mut pace = Pace::default();
        pace.add(&[1; MOST]);
        pace.add(&[2; START]);
        assert_eq!(pace.waiting.len(), START);
        assert_eq!(pace.turn(), [2; TURN]);
    }
}
