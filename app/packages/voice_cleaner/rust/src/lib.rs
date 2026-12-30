//! Takes noise out of the microphone with DeepFilterNet3's low-delay model.
//!
//! WebRTC calls [`voice_cleaner_process`] on its sound thread every 10 ms. Everything else
//! is called by the app.

mod cleaner;
mod model;

use std::slice;

use cleaner::Cleaner;
use model::Model;

static CLEANER: Cleaner = Cleaner::new();

/// Starts loading the model, which takes a second or two. Sound passes unchanged until then.
#[unsafe(no_mangle)]
pub extern "C" fn voice_cleaner_start() {
    CLEANER.start(|| Model::load().map_err(|e| e.to_string()));
}

/// Lets sound pass unchanged again, and frees the model.
#[unsafe(no_mangle)]
pub extern "C" fn voice_cleaner_stop() {
    CLEANER.stop();
}

/// Gives out silence instead of the microphone while `rests`, which costs much less. Call it
/// only while nobody hears the microphone and nothing needs to know how loud it is. A start
/// ends it.
#[unsafe(no_mangle)]
pub extern "C" fn voice_cleaner_rest(rests: bool) {
    CLEANER.rest(rests);
}

/// See `CleanerStatus` in Dart.
#[unsafe(no_mangle)]
pub extern "C" fn voice_cleaner_status() -> i32 {
    CLEANER.status() as i32
}

/// The longest that one piece of 10 ms has taken since the start, in microseconds.
#[unsafe(no_mangle)]
pub extern "C" fn voice_cleaner_slowest() -> i32 {
    CLEANER.slowest().as_micros().try_into().unwrap_or(i32::MAX)
}

/// Cleans 10 ms of mono sound in place, in WebRTC's scale of -32768 to 32767.
///
/// # Safety
///
/// `sound` must point to `length` samples that nothing else uses during the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_cleaner_process(sound: *mut f32, length: usize) {
    if !sound.is_null() {
        // SAFETY: the caller promises that these samples are ours for now.
        CLEANER.process(unsafe { slice::from_raw_parts_mut(sound, length) });
    }
}
