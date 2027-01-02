//! Takes noise out of the microphone with DeepFilterNet3's low-delay model.
//!
//! WebRTC calls [`voice_cleaner_process`] on its sound thread every 10 ms. Everything else
//! is called by the app.
//!
//! It can also listen for trouble with the open microphone, and lift a soft voice, whether it
//! cleans or not.

mod cleaner;
mod listener;
mod model;
mod night;

use std::slice;

use cleaner::Cleaner;
use listener::Listener;
use model::Model;
use night::Night;

static CLEANER: Cleaner = Cleaner::new();
static LISTENER: Listener = Listener::new();
static NIGHT: Night = Night::new();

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
    if rests {
        LISTENER.listen(false);
    }
    CLEANER.rest(rests);
}

/// Listens for trouble with the microphone, or stops. Call it with true only while the person
/// has the microphone open. Resting ends it.
#[unsafe(no_mangle)]
pub extern "C" fn voice_cleaner_listen(listens: bool) {
    LISTENER.listen(listens);
}

/// How many pieces of 20 ms were loud since the app started, while it listened.
#[unsafe(no_mangle)]
pub extern "C" fn voice_cleaner_loud() -> u32 {
    LISTENER.heard().loud
}

/// How many of those had their tops cut off.
#[unsafe(no_mangle)]
pub extern "C" fn voice_cleaner_flat() -> u32 {
    LISTENER.heard().flat
}

/// How many pieces sounded like a voice.
#[unsafe(no_mangle)]
pub extern "C" fn voice_cleaner_voiced() -> u32 {
    LISTENER.heard().voiced
}

/// Lifts a soft voice, or stops. Turning it on forgets what it noticed before.
#[unsafe(no_mangle)]
pub extern "C" fn voice_cleaner_night(is_on: bool) {
    NIGHT.turn(is_on);
}

/// Says whether the person has the microphone open. Nothing is lifted or noticed otherwise.
#[unsafe(no_mangle)]
pub extern "C" fn voice_cleaner_night_open(is_open: bool) {
    NIGHT.open(is_open);
}

/// See `NightStatus` in Dart.
#[unsafe(no_mangle)]
pub extern "C" fn voice_cleaner_night_status() -> i32 {
    NIGHT.status() as i32
}

/// Whether others hear the room, because it is lifted too.
#[unsafe(no_mangle)]
pub extern "C" fn voice_cleaner_night_room() -> bool {
    NIGHT.is_room_loud()
}

/// How many times louder the sound became lately, at least 1.
#[unsafe(no_mangle)]
pub extern "C" fn voice_cleaner_night_lift() -> f32 {
    NIGHT.most_lately()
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
        let sound = unsafe { slice::from_raw_parts_mut(sound, length) };
        // First, because cleaning hides the trouble.
        LISTENER.hear(sound);
        CLEANER.process(sound);
        NIGHT.process(sound);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The only test that uses the one of the whole app.
    #[test]
    fn listens_before_cleaning_and_never_while_it_rests() {
        let play = || {
            for piece in 0..100 {
                let mut sound: Vec<f32> = (piece * 480..(piece + 1) * 480)
                    .map(|i| if i / 160 % 2 == 0 { 9000.0 } else { -9000.0 })
                    .collect();
                // SAFETY: the samples are in a vector that nothing else uses.
                unsafe { voice_cleaner_process(sound.as_mut_ptr(), sound.len()) };
            }
            (voice_cleaner_loud(), voice_cleaner_flat(), voice_cleaner_voiced())
        };
        assert_eq!(play(), (0, 0, 0));
        voice_cleaner_listen(true);
        let heard = play();
        assert!(heard.0 > 45 && heard.1 > 45 && heard.2 > 45, "{heard:?}");
        voice_cleaner_rest(true);
        assert_eq!(play(), heard);
        voice_cleaner_rest(false);
        assert_eq!(play(), heard, "waking alone does not start it again");
    }
}
