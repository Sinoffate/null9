//! The voice on Linux: Flite, with its voice "slt". It is part of the app, so it needs no
//! network and nothing installed. It speaks only English, and sounds like a robot.

use std::ffi::{CString, c_char, c_float, c_int};
use std::ptr::NonNull;
use std::slice;
use std::sync::{Mutex, PoisonError};

use crate::{Failure, Sound, Voice, words};

/// Samples a second. Flite says so with each sound too.
const RATE: u32 = 16_000;

/// Flite keeps things that belong to no text in particular, so only one text at a time.
static ONE_AT_A_TIME: Mutex<()> = Mutex::new(());

/// Flite's own kind of sound. Only a place in memory here.
#[repr(C)]
struct Wave {
    _hidden: [u8; 0],
}

// In flite.c.
unsafe extern "C" {
    fn null9_flite_speak(text: *const c_char, stretch: c_float) -> *mut Wave;
    fn null9_flite_samples(sound: *const Wave, length: *mut c_int, rate: *mut c_int) -> *const i16;
    fn null9_flite_free(sound: *mut Wave);
}

pub(crate) fn speak(text: &str, _voice: &str, speed: f64) -> Result<Sound, Failure> {
    let mut whole = Sound { rate: RATE, samples: Vec::new() };
    for piece in words::pieces(text) {
        let sound = speak_piece(&piece, 1.0 / speed)?;
        whole.rate = sound.rate;
        whole.samples.extend(sound.samples);
    }
    Ok(whole)
}

pub(crate) fn all() -> Result<Vec<Voice>, Failure> {
    Ok(vec![Voice { id: "slt".into(), name: "Flite".into(), language: "en-US".into() }])
}

/// Only for text from [`words::pieces`]. Flite reads the wrong memory with some others.
fn speak_piece(piece: &str, stretch: f64) -> Result<Sound, Failure> {
    let piece = CString::new(piece).map_err(|_| Failure::Other)?;
    let _turn = ONE_AT_A_TIME.lock().unwrap_or_else(PoisonError::into_inner);

    // SAFETY: the text ends with a zero and outlives the call, and no other thread is in Flite.
    let sound = unsafe { null9_flite_speak(piece.as_ptr(), stretch as c_float) };
    let sound = NonNull::new(sound).ok_or(Failure::Other)?;
    let (mut length, mut rate) = (0, 0);
    // SAFETY: the sound is whole until it is given back below, which happens once. Flite says
    // how many samples are there.
    let samples = unsafe {
        let start = null9_flite_samples(sound.as_ptr(), &mut length, &mut rate);
        let length = usize::try_from(length).unwrap_or(0);
        let samples = if start.is_null() || length == 0 {
            Vec::new()
        } else {
            slice::from_raw_parts(start, length).to_vec()
        };
        null9_flite_free(sound.as_ptr());
        samples
    };
    let rate = u32::try_from(rate).ok().filter(|rate| *rate > 0).ok_or(Failure::Other)?;
    Ok(Sound { rate, samples })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn spoken(text: &str, speed: f64) -> Sound {
        speak(text, "", speed).unwrap_or_else(|_| panic!("could not speak"))
    }

    #[test]
    fn speaks() {
        let sound = spoken("Watch the door on the left, I will go right.", 1.0);
        assert_eq!(sound.rate, RATE);
        let seconds = sound.samples.len() as f64 / f64::from(sound.rate);
        assert!((2.0..5.0).contains(&seconds), "{seconds}");
        assert!(sound.samples.iter().any(|sample| sample.unsigned_abs() > 3000));
    }

    #[test]
    fn speaks_faster_and_slower() {
        let length = |speed| spoken("Watch the door on the left", speed).samples.len();
        assert!(length(2.0) * 10 < length(1.0) * 7);
        assert!(length(0.5) * 10 > length(1.0) * 15);
    }

    #[test]
    fn has_nothing_to_say() {
        assert!(spoken("", 1.0).samples.is_empty());
        assert!(spoken("🎉 ... привет", 1.0).samples.is_empty());
    }

    #[test]
    fn takes_any_text() {
        let long = "a".repeat(5000);
        for text in ["$1,000.50.77", "%s%n", "12345678901234567890.6L", "\0", "'''--..", &long] {
            spoken(text, 3.0);
        }
    }

    #[test]
    fn takes_many_at_once() {
        // Flite puts chance into the breath of the voice, so only the length stays the same.
        let alone = spoken("Go left now", 1.0).samples.len();
        std::thread::scope(|scope| {
            for _ in 0..8 {
                scope.spawn(|| assert!(spoken("Go left now", 1.0).samples.len() == alone));
            }
        });
    }
}
