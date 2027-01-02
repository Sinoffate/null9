//! The guard of the app with effects that break, for `library/through.cpp`.

use std::sync::Arc;
use std::thread::sleep;
use std::time::Duration;

use crate::broken::{Broken, How};
use crate::effect::{Effect, Instead};
use crate::model::Kind;
use crate::shared::{Background, Choice, Part};

/// Blurs, once the effect has loaded. That takes 2 seconds, as if the computer was slow. After
/// `after` pictures it breaks: 1 is an error, 2 a panic and 3 is too slow. With 0 it never does,
/// and with 4 it never loads. Nothing frees it, because the program ends soon.
#[unsafe(no_mangle)]
pub extern "C" fn blur_new(breaks: i32, after: u32) -> *const Background<Broken> {
    let how = match breaks {
        1 => How::Error,
        2 => How::Panic,
        3 => How::Slow,
        _ => How::Not,
    };
    Arc::into_raw(Background::new(Choice::Change(Instead::Blur), move || {
        sleep(Duration::from_secs(if breaks == 4 { 600 } else { 2 }));
        Effect::load(Kind::Wide).map(|effect| Broken { effect, how, after })
    }))
}

/// # Safety
///
/// `behind` must come from [`blur_new`].
unsafe fn borrow(behind: *const Background<Broken>) -> Arc<Background<Broken>> {
    // SAFETY: the caller promises that it is there. This one counts as another owner.
    unsafe {
        Arc::increment_strong_count(behind);
        Arc::from_raw(behind)
    }
}

/// See `camera_background_choose` in the app.
///
/// # Safety
///
/// See [`borrow`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn blur_choose(behind: *const Background<Broken>, choice: u32) {
    // SAFETY: as the caller promises.
    unsafe { borrow(behind) }.choose(choice.into());
}

/// See `camera_background_state` in the app.
///
/// # Safety
///
/// See [`borrow`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn blur_state(behind: *const Background<Broken>) -> i32 {
    // SAFETY: as the caller promises.
    unsafe { borrow(behind) }.state() as i32
}

/// See `camera_background_picture` in the app.
///
/// # Safety
///
/// See [`borrow`], and [`Background::picture_at`] for the rest.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn blur_picture(
    behind: *const Background<Broken>,
    parts: *const Part,
    width: i32,
    height: i32,
    out: *mut u8,
    length: usize,
) -> i32 {
    // SAFETY: as the caller promises.
    unsafe { borrow(behind).picture_at(parts, width, height, out, length) }
}
