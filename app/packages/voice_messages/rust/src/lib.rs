//! Turns recorded speech into Ogg Opus files, and checks and plays such files.
//!
//! The app calls everything here. Nothing here opens a microphone, a speaker or a file.

mod message;
mod opus;
mod recorder;
mod speed;

#[cfg(test)]
mod tests;

use std::panic::{self, AssertUnwindSafe};
use std::ptr;
use std::slice;
use std::sync::Arc;

use message::{Message, Player};
use opus::Failed;
use recorder::Recorder;
use speed::Fast;

/// A message that plays, as it is or faster.
pub enum Playing {
    Plain(Player),
    Fast(Fast),
}

impl Playing {
    fn new(message: Arc<Message>, from: u64, percent: u32) -> Result<Self, Failed> {
        let player = Player::new(message, from)?;
        Ok(if percent > 100 { Self::Fast(Fast::new(player, percent)) } else { Self::Plain(player) })
    }

    fn read(&mut self, sound: &mut [i16]) -> Result<usize, Failed> {
        match self {
            Self::Plain(player) => player.read(sound),
            Self::Fast(fast) => fast.read(sound),
        }
    }

    fn left(&self) -> u64 {
        match self {
            Self::Plain(player) => player.left(),
            Self::Fast(fast) => fast.left(),
        }
    }
}

/// A file in memory. The same as `Bytes` in Dart.
#[repr(C)]
pub struct Bytes {
    /// Null if there is none. Give it back with [`voice_messages_free_file`].
    bytes: *mut u8,
    length: usize,
}

/// A mistake in here must cost no more than the message.
fn guarded<T>(work: impl FnOnce() -> Option<T>) -> Option<T> {
    panic::catch_unwind(AssertUnwindSafe(work)).ok().flatten()
}

fn boxed<T>(made: Option<T>) -> *mut T {
    made.map_or(ptr::null_mut(), |made| Box::into_raw(Box::new(made)))
}

/// # Safety
///
/// `made` must be null, or come from [`boxed`] and not be used again.
unsafe fn unboxed<T>(made: *mut T) -> Option<T> {
    // SAFETY: the caller promises this.
    (!made.is_null()).then(|| *unsafe { Box::from_raw(made) })
}

/// Starts a recording. Null if that failed.
#[unsafe(no_mangle)]
pub extern "C" fn voice_messages_record() -> *mut Recorder {
    boxed(guarded(|| Recorder::new().ok()))
}

/// Adds sound to a recording. Answers how many bytes it has now, or -1 if it can't go on.
///
/// # Safety
///
/// `recorder` must be a recording that was not ended, and that no other thread uses.
/// `sound` must point to `length` samples.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_messages_take(
    recorder: *mut Recorder,
    sound: *const i16,
    length: usize,
) -> i64 {
    // SAFETY: the caller promises this.
    let (recorder, sound) = unsafe { (&mut *recorder, slice::from_raw_parts(sound, length)) };
    guarded(|| {
        recorder.take(sound).ok()?;
        recorder.size().try_into().ok()
    })
    .unwrap_or(-1)
}

/// Ends a recording, and gives its file. That is null if nothing was recorded.
///
/// # Safety
///
/// `recorder` must be a recording that was not ended. This ends it.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_messages_finish(recorder: *mut Recorder) -> Bytes {
    // SAFETY: the caller promises this.
    let recorder = unsafe { unboxed(recorder) };
    match guarded(|| recorder?.finish().ok()) {
        Some(file) => {
            let file = file.into_boxed_slice();
            let length = file.len();
            Bytes { bytes: Box::into_raw(file).cast(), length }
        }
        None => Bytes { bytes: ptr::null_mut(), length: 0 },
    }
}

/// Ends a recording that nobody wants.
///
/// # Safety
///
/// As for [`voice_messages_finish`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_messages_drop_recording(recorder: *mut Recorder) {
    // SAFETY: the caller promises this.
    drop(unsafe { unboxed(recorder) });
}

/// # Safety
///
/// Both must come from one [`Bytes`], and this may happen only once for each.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_messages_free_file(bytes: *mut u8, length: usize) {
    if !bytes.is_null() {
        // SAFETY: `voice_messages_finish` made it from a box of this length.
        drop(unsafe { Box::from_raw(ptr::slice_from_raw_parts_mut(bytes, length)) });
    }
}

/// Checks a file. Null if it is no voice message, or one that is too long.
///
/// # Safety
///
/// `file` must point to `length` bytes that nothing changes during the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_messages_open(file: *const u8, length: usize) -> *mut Arc<Message> {
    // SAFETY: the caller promises this.
    let file = unsafe { slice::from_raw_parts(file, length) };
    boxed(guarded(|| Message::read(file).ok().map(Arc::new)))
}

/// How many samples a message has.
///
/// # Safety
///
/// `message` must be one that was not closed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_messages_length(message: *const Arc<Message>) -> i64 {
    // SAFETY: the caller promises this.
    unsafe { &*message }.length().try_into().unwrap_or(0)
}

/// Those that play it can go on.
///
/// # Safety
///
/// `message` must be one that was not closed. This closes it.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_messages_close(message: *mut Arc<Message>) {
    // SAFETY: the caller promises this.
    drop(unsafe { unboxed(message) });
}

/// Gets ready to play a message from the sample with the number `from`, at a speed in percent
/// from 100 to 300. Null if that failed.
///
/// # Safety
///
/// `message` must be one that was not closed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_messages_play(
    message: *const Arc<Message>,
    from: u64,
    percent: u32,
) -> *mut Playing {
    // SAFETY: the caller promises this.
    let message = Arc::clone(unsafe { &*message });
    boxed(guarded(|| Playing::new(message, from, percent).ok()))
}

/// Puts the next samples into `sound`, which has room for `length`. Answers how many there
/// are: fewer only at the end, and -1 if the rest is damaged.
///
/// # Safety
///
/// `player` must be one that was not ended, and that no other thread uses. `sound` must
/// point to `length` samples.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_messages_next(
    player: *mut Playing,
    sound: *mut i16,
    length: usize,
) -> i64 {
    // SAFETY: the caller promises this.
    let (player, sound) = unsafe { (&mut *player, slice::from_raw_parts_mut(sound, length)) };
    guarded(|| player.read(sound).ok()?.try_into().ok()).unwrap_or(-1)
}

/// How many samples of the message are still to come.
///
/// # Safety
///
/// `player` must be one that was not ended, and that no other thread uses.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_messages_left(player: *const Playing) -> i64 {
    // SAFETY: the caller promises this.
    unsafe { &*player }.left().try_into().unwrap_or(0)
}

/// # Safety
///
/// `player` must be one that was not ended. This ends it.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn voice_messages_end(player: *mut Playing) {
    // SAFETY: the caller promises this.
    drop(unsafe { unboxed(player) });
}
