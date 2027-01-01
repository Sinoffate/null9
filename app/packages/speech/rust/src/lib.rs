//! Turns text into speech, with the voices of Windows, and on Linux with the voice that is
//! built in. The text goes to that library in this process, and into no file, log or command
//! line.
//!
//! The app calls everything here. [`speech_speak`] takes a while, so not on the thread that
//! draws the app.

mod patience;
#[cfg_attr(not(windows), path = "flite.rs")]
mod voices;
mod wav;
#[cfg(not(windows))]
mod words;

use std::panic::{UnwindSafe, catch_unwind};
use std::ptr;
use std::slice;

/// One channel of 16-bit samples.
pub(crate) struct Sound {
    pub(crate) rate: u32,
    pub(crate) samples: Vec<i16>,
}

pub(crate) struct Voice {
    /// What the system calls it.
    pub(crate) id: String,
    pub(crate) name: String,
    /// Such as `en-US`.
    pub(crate) language: String,
}

pub(crate) enum Failure {
    /// This system has no voice. The one on Linux is always there.
    #[cfg_attr(not(windows), expect(dead_code))]
    NoVoice,
    /// The system had not answered after a long wait.
    #[cfg_attr(not(any(windows, test)), allow(dead_code))]
    TooSlow,
    Other,
}

/// What came of speaking. The same as `Spoken` in Dart.
#[repr(C)]
pub struct Spoken {
    /// 0 is fine, 1 means that there is no voice, 2 is any other fault, and 3
    /// means that the system did not answer in time.
    status: i32,
    /// Samples a second.
    rate: u32,
    /// Give this back with [`speech_free_sound`].
    sound: *mut i16,
    length: usize,
}

impl From<Result<Sound, Failure>> for Spoken {
    fn from(result: Result<Sound, Failure>) -> Self {
        let failed = |status| Self { status, rate: 0, sound: ptr::null_mut(), length: 0 };
        match result {
            Ok(Sound { rate, samples }) => {
                let samples = samples.into_boxed_slice();
                let length = samples.len();
                Self { status: 0, rate, sound: Box::into_raw(samples).cast(), length }
            }
            Err(Failure::NoVoice) => failed(1),
            Err(Failure::Other) => failed(2),
            Err(Failure::TooSlow) => failed(3),
        }
    }
}

/// UTF-8 text. The same as `Words` in Dart.
#[repr(C)]
pub struct Words {
    /// Give this back with [`speech_free_words`].
    text: *mut u8,
    length: usize,
}

/// A fault in here must not end the app.
fn guarded<T>(work: impl FnOnce() -> Result<T, Failure> + UnwindSafe) -> Result<T, Failure> {
    catch_unwind(work).unwrap_or(Err(Failure::Other))
}

/// # Safety
///
/// `text` must be null, or point to `length` bytes that nothing changes during the call.
unsafe fn read(text: *const u8, length: usize) -> String {
    if text.is_null() {
        return String::new();
    }
    // SAFETY: the caller promises this.
    String::from_utf8_lossy(unsafe { slice::from_raw_parts(text, length) }).into_owned()
}

/// Speaks a text, with the voice of that id. Without one, or if it is gone, the system's own
/// choice speaks. `speed` is how many times faster than usual, from 0.5 to 3.
///
/// # Safety
///
/// Each text must be null, or point to that many bytes that nothing changes during the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn speech_speak(
    text: *const u8,
    text_length: usize,
    voice: *const u8,
    voice_length: usize,
    speed: f64,
) -> Spoken {
    // SAFETY: the caller promises this.
    let (text, voice) = unsafe { (read(text, text_length), read(voice, voice_length)) };
    let speed = if speed.is_finite() { speed.clamp(0.5, 3.0) } else { 1.0 };
    guarded(move || voices::speak(&text, &voice, speed)).into()
}

/// The voices of this system, each as three lines: id, name and language.
#[unsafe(no_mangle)]
pub extern "C" fn speech_voices() -> Words {
    let lines: String = guarded(voices::all)
        .unwrap_or_default()
        .iter()
        .flat_map(|voice| [&voice.id, &voice.name, &voice.language])
        .map(|part| part.replace(['\r', '\n'], " ") + "\n")
        .collect();
    let text = lines.into_bytes().into_boxed_slice();
    let length = text.len();
    Words { text: Box::into_raw(text).cast(), length }
}

/// # Safety
///
/// Both must come from one [`Spoken`], and this may happen only once for each.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn speech_free_sound(sound: *mut i16, length: usize) {
    if !sound.is_null() {
        // SAFETY: `speech_speak` made it from a box of this length.
        drop(unsafe { Box::from_raw(ptr::slice_from_raw_parts_mut(sound, length)) });
    }
}

/// # Safety
///
/// Both must come from one [`Words`], and this may happen only once for each.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn speech_free_words(text: *mut u8, length: usize) {
    if !text.is_null() {
        // SAFETY: `speech_voices` made it from a box of this length.
        drop(unsafe { Box::from_raw(ptr::slice_from_raw_parts_mut(text, length)) });
    }
}
