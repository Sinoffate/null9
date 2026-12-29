//! Reads sound files, and plays sounds into a call.
//!
//! The app calls everything here. [`soundboard_read`] takes a while, so not on the thread
//! that draws the app.

mod player;
mod reader;
mod sound;

use std::ptr;
use std::slice;
use std::sync::{Arc, LazyLock};

use player::{Capture, Player};
use reader::Refusal;

static PLAYER: LazyLock<Player> = LazyLock::new(Player::new);

/// What came of reading a file. The same as `Reading` in Dart.
#[repr(C)]
pub struct Reading {
    /// 0 is fine. The others are in the order of `SoundProblem` in Dart, from 1.
    status: i32,
    /// How long the file says that a sound is that is too long. 0 if it does not say.
    seconds: f64,
    /// Give this back with [`soundboard_free`].
    sound: *mut i16,
    length: usize,
}

/// Reads a whole file.
///
/// # Safety
///
/// `file` must point to `length` bytes that nothing changes during the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn soundboard_read(file: *const u8, length: usize) -> Reading {
    let file = if file.is_null() {
        Vec::new()
    } else {
        // SAFETY: the caller promises this.
        unsafe { slice::from_raw_parts(file, length) }.to_vec()
    };
    let refused = |status, seconds| Reading { status, seconds, sound: ptr::null_mut(), length: 0 };
    match reader::read(file) {
        Ok(sound) => {
            let sound = sound.into_boxed_slice();
            let length = sound.len();
            Reading { status: 0, seconds: 0.0, sound: Box::into_raw(sound).cast(), length }
        }
        Err(Refusal::Unreadable) => refused(1, 0.0),
        Err(Refusal::TooLong(seconds)) => refused(2, seconds.unwrap_or(0.0)),
        Err(Refusal::Silent) => refused(3, 0.0),
    }
}

/// # Safety
///
/// Both must come from one [`Reading`], and this may happen only once for each.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn soundboard_free(sound: *mut i16, length: usize) {
    if !sound.is_null() {
        // SAFETY: `soundboard_read` made it from a box of this length.
        drop(unsafe { Box::from_raw(ptr::slice_from_raw_parts_mut(sound, length)) });
    }
}

/// Takes 10 ms of sound, on any thread.
type CaptureFunction = extern "C" fn(*const i16, usize);

fn into(capture: CaptureFunction) -> Capture {
    Arc::new(move |piece| capture(piece.as_ptr(), piece.len()))
}

/// Hands silence to `capture` for a few seconds, so that a call can check encryption.
#[unsafe(no_mangle)]
pub extern "C" fn soundboard_prepare(capture: CaptureFunction) {
    PLAYER.prepare(into(capture));
}

/// Hands a sound to `capture`, at the pace that it is heard. It takes the place of the one
/// that plays now.
///
/// # Safety
///
/// `sound` must point to `length` samples that nothing changes during the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn soundboard_play(
    sound: *const i16,
    length: usize,
    capture: CaptureFunction,
) {
    if !sound.is_null() {
        // SAFETY: the caller promises this.
        PLAYER.play(unsafe { slice::from_raw_parts(sound, length) }.to_vec(), into(capture));
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn soundboard_stop() {
    PLAYER.stop();
}

/// How many samples were handed over, or -1 when no sound plays.
#[unsafe(no_mangle)]
pub extern "C" fn soundboard_position() -> i64 {
    PLAYER.position().and_then(|position| position.try_into().ok()).unwrap_or(-1)
}
