//! Changes how a voice sounds, 10 ms at a time, on the speaker's own device.
//!
//! WebRTC calls [`voice_effects_process`] on its sound thread. Everything else is called by
//! the app. It hides nobody: a changed voice can be changed back.

mod engine;
mod filter;
mod pitch;
mod radio;
mod robot;
mod voice;

use std::slice;

use engine::Engine;
pub use voice::{Effect, Voice};

static ENGINE: Engine = Engine::new();

/// Changes the voice from now on, without a click. See `VoiceEffect` in Dart for `kind`, where 0
/// is the person's own voice. `half_steps` only counts for a higher or lower one. Also the way
/// to try again after a failure.
#[unsafe(no_mangle)]
pub extern "C" fn voice_effects_use(kind: i32, half_steps: i32) {
    ENGINE.choose(engine::effect_from(kind, half_steps));
}

/// See `EffectStatus` in Dart.
#[unsafe(no_mangle)]
pub extern "C" fn voice_effects_status() -> i32 {
    ENGINE.status() as i32
}

/// Keeps the next few seconds in memory, as others would hear them, and gives out silence
/// until the test ends.
#[unsafe(no_mangle)]
pub extern "C" fn voice_effects_start_test() {
    ENGINE.start_test();
}

/// How many samples the test has kept so far, and how many there are in each second.
///
/// # Safety
///
/// `rate` must point to a number that nothing else uses during the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_effects_tested(rate: *mut i32) -> usize {
    let (length, hz) = ENGINE.tested();
    if !rate.is_null() {
        // SAFETY: the caller promises that this number is ours for now.
        unsafe { *rate = hz as i32 };
    }
    length
}

/// Ends the test and forgets what it kept, after copying up to `length` samples of it. Returns
/// how many it copied.
///
/// # Safety
///
/// `sound` must point to `length` samples that nothing else uses during the call, or be null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_effects_end_test(sound: *mut i16, length: usize) -> usize {
    if sound.is_null() {
        ENGINE.end_test(&mut []);
        return 0;
    }
    // SAFETY: the caller promises that these samples are ours for now.
    ENGINE.end_test(unsafe { slice::from_raw_parts_mut(sound, length) })
}

/// Changes 10 ms of mono sound in place, in WebRTC's scale of -32768 to 32767.
///
/// # Safety
///
/// `sound` must point to `length` samples that nothing else uses during the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_effects_process(sound: *mut f32, length: usize) {
    if !sound.is_null() {
        // SAFETY: the caller promises that these samples are ours for now.
        ENGINE.process(unsafe { slice::from_raw_parts_mut(sound, length) });
    }
}
