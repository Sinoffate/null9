//! What is behind a person on their camera, for the C++ in `native/` and for the app.

use std::sync::Arc;

use background_effect::effect::Effect;
use background_effect::model::Kind;
use background_effect::shared::{Background, Part};

type Behind = Background<Effect>;

/// `choice` is 0 for the room as it is, 1 for the blur, and 0x02RRGGBB for a color. Returns at
/// once, and loads the effect meanwhile.
#[unsafe(no_mangle)]
pub extern "C" fn camera_background_new(choice: u32) -> *const Behind {
    Arc::into_raw(Background::new(choice.into(), || Effect::load(Kind::Wide)))
}

/// # Safety
///
/// `behind` must come from [`camera_background_new`], and nothing may have freed it. This goes
/// for everything below.
unsafe fn borrow(behind: *const Behind) -> Arc<Behind> {
    // SAFETY: the caller promises that it is there. This one counts as another owner.
    unsafe {
        Arc::increment_strong_count(behind);
        Arc::from_raw(behind)
    }
}

/// Counts from the next picture on.
///
/// # Safety
///
/// See [`borrow`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn camera_background_choose(behind: *const Behind, choice: u32) {
    // SAFETY: as the caller promises.
    unsafe { borrow(behind) }.choose(choice.into());
}

/// Tries again after it stopped.
///
/// # Safety
///
/// See [`borrow`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn camera_background_again(behind: *const Behind) {
    // SAFETY: as the caller promises.
    unsafe { borrow(behind) }.again();
}

/// One of `State` in `effect/src/guard.rs`.
///
/// # Safety
///
/// See [`borrow`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn camera_background_state(behind: *const Behind) -> i32 {
    // SAFETY: as the caller promises.
    unsafe { &*behind }.state() as i32
}

/// How many pictures the camera has given, whatever became of them. Starts again after many.
///
/// # Safety
///
/// See [`borrow`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn camera_background_seen(behind: *const Behind) -> u32 {
    // SAFETY: as the caller promises.
    unsafe { &*behind }.seen()
}

/// Writes what others may see to `out` and gives 0. With 1, they may see the picture that came
/// in. With -1, there is none.
///
/// # Safety
///
/// See [`borrow`], and [`Background::picture_at`] for the rest.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn camera_background_picture(
    behind: *const Behind,
    parts: *const Part,
    width: i32,
    height: i32,
    out: *mut u8,
    length: usize,
) -> i32 {
    // SAFETY: as the caller promises.
    unsafe { (*behind).picture_at(parts, width, height, out, length) }
}

/// # Safety
///
/// See [`borrow`]. Nothing may use it any more.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn camera_background_free(behind: *const Behind) {
    // SAFETY: as the caller promises.
    drop(unsafe { Arc::from_raw(behind) });
}
