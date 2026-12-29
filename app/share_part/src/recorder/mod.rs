//! Records what this computer plays, without Null9. `app/native/share_sound` does the work.

use std::ffi::c_void;
use std::ptr::{NonNull, null_mut};
use std::slice;

use crate::obs::sound::TURN;
use crate::protocol::{Settings, What, WhyNoSound};

// As in share_sound.h.
const STARTED: i32 = 0;
const IS_OURS: i32 = 2;
const UNKNOWN_WINDOW: i32 = 3;

#[repr(C)]
struct RawSound {
    _private: [u8; 0],
}

unsafe extern "C" {
    fn null9_recorder_start(
        window: u64,
        except: u32,
        take: extern "C" fn(*mut c_void, *const i16),
        context: *mut c_void,
        started: *mut *mut RawSound,
    ) -> i32;
    fn null9_recorder_stop(sound: *mut RawSound);
}

/// Gets 10 ms of both sides, 100 times a second, always on the same thread.
type Take = Box<dyn FnMut(&[i16]) + Send>;

/// Records until it is dropped.
pub struct Recorder {
    sound: NonNull<RawSound>,
    take: *mut Take,
}

extern "C" fn take(context: *mut c_void, samples: *const i16) {
    // SAFETY: `context` is the `Take` of a recorder that still runs, and only this thread uses
    // it. There are `TURN` samples until we return.
    let (take, samples) =
        unsafe { (&mut *context.cast::<Take>(), slice::from_raw_parts(samples, TURN)) };
    take(samples);
}

impl Recorder {
    /// Records what the settings share, or nothing if the app does not want that.
    pub fn start(settings: &Settings, take_sound: Take) -> Result<Option<Self>, WhyNoSound> {
        let Some(app) = settings.sound_without else { return Ok(None) };
        let window = match settings.what {
            // 0 would record everything.
            Some(What::Window(0)) => return Err(WhyNoSound::UnknownWindow),
            Some(What::Window(window)) => window as u64,
            _ => 0,
        };
        let taker = Box::into_raw(Box::new(take_sound));
        let mut sound = null_mut();
        // SAFETY: the taker stays until the recorder has stopped.
        let answer =
            unsafe { null9_recorder_start(window, app.get(), take, taker.cast(), &raw mut sound) };
        if let (STARTED, Some(sound)) = (answer, NonNull::new(sound)) {
            return Ok(Some(Self { sound, take: taker }));
        }
        // SAFETY: nothing was started that could use it.
        drop(unsafe { Box::from_raw(taker) });
        Err(match answer {
            IS_OURS => WhyNoSound::IsOurs,
            UNKNOWN_WINDOW => WhyNoSound::UnknownWindow,
            _ => WhyNoSound::Failed,
        })
    }
}

impl Drop for Recorder {
    fn drop(&mut self) {
        // SAFETY: it is stopped once, and after that nothing uses the taker.
        unsafe {
            null9_recorder_stop(self.sound.as_ptr());
            drop(Box::from_raw(self.take));
        }
    }
}
