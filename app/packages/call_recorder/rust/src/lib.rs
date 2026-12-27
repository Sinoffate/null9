//! Mixes the sound of a call, and writes it to a file on this device.
//!
//! The app calls everything here but [`recorder_take`], which WebRTC's threads call. What
//! may be in the file is the app's choice: a source is left out until it has a volume.

mod file;
mod mixer;
mod recorder;

use std::{ffi::c_void, path::Path, slice, str, sync::LazyLock};

use recorder::{Recorder, Status};

/// Samples a second in the file.
const RATE: u32 = 48000;

static RECORDER: LazyLock<Recorder> = LazyLock::new(Recorder::default);

/// # Safety
///
/// `path` must point to `length` bytes that nothing changes while the result is in use.
unsafe fn path_of<'a>(path: *const u8, length: usize) -> Option<&'a Path> {
    if path.is_null() {
        return None;
    }
    // SAFETY: the caller promises this.
    let bytes = unsafe { slice::from_raw_parts(path, length) };
    str::from_utf8(bytes).ok().map(Path::new)
}

/// Starts a new file at a path in UTF-8, and gives a [`Status`].
///
/// # Safety
///
/// `path` must point to `length` bytes that nothing changes during the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn recorder_start(path: *const u8, length: usize) -> i32 {
    // SAFETY: the caller promises this.
    let path = unsafe { path_of(path, length) };
    path.map_or(Status::Failed, |path| RECORDER.start(path)) as i32
}

/// Closes the file. This can take a moment.
#[unsafe(no_mangle)]
pub extern "C" fn recorder_stop() {
    RECORDER.stop();
}

/// How loud a source is in the file. 1 leaves it as it is, and at 0 it is left out.
#[unsafe(no_mangle)]
pub extern "C" fn recorder_set_volume(source: u64, volume: f64) {
    RECORDER.set_volume(source, volume as f32);
}

/// How the recording is doing.
#[repr(C)]
pub struct Progress {
    /// A [`Status`].
    status: i32,
    /// The samples in the file.
    samples: u64,
}

#[unsafe(no_mangle)]
pub extern "C" fn recorder_progress() -> Progress {
    let (status, samples) = RECORDER.status();
    Progress { status: status as i32, samples }
}

/// The bytes that are free for this person in a folder, or -1.
///
/// # Safety
///
/// `path` must point to `length` bytes that nothing changes during the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn recorder_free_space(path: *const u8, length: usize) -> i64 {
    // SAFETY: the caller promises this.
    let path = unsafe { path_of(path, length) };
    // Windows would answer for the disk that a missing folder would be on.
    path.filter(|path| path.is_dir())
        .and_then(|path| fs4::available_space(path).ok())
        .map_or(-1, |space| space.try_into().unwrap_or(i64::MAX))
}

/// Takes a piece of sound from a track. app/native/fix_flutter_webrtc.cmake gets the address
/// of this.
///
/// # Safety
///
/// `sound` must point to `frames` times `channels` samples of 16 bits.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn recorder_take(
    source: u64,
    sound: *const c_void,
    rate: i32,
    channels: usize,
    frames: usize,
) {
    if sound.is_null() {
        return;
    }
    // SAFETY: the caller promises this.
    let samples = unsafe { slice::from_raw_parts(sound.cast::<i16>(), frames * channels) };
    RECORDER.take(source, samples, channels, rate.try_into().unwrap_or(RATE));
}
