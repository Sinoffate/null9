//! The guard for `library/through.cpp`, which puts it into our media library.

use std::slice;
use std::sync::{Mutex, PoisonError};
use std::time::Duration;

use crate::broken::{Broken, How};
use crate::effect::{Effect, Instead, Picture, Plane, Turn};
use crate::guard::{Guard, Shown};
use crate::model::Kind;

pub struct Shared(Mutex<Guard<Broken>>);

/// One part of a picture, as WebRTC gives it.
#[repr(C)]
#[derive(Clone, Copy)]
pub struct Part {
    dots: *const u8,
    stride: i32,
}

/// Covers everything until [`blur_start`]. A picture may take `limit` milliseconds.
#[unsafe(no_mangle)]
pub extern "C" fn blur_new(limit: u32) -> *mut Shared {
    let guard = Guard::new(Duration::from_millis(limit.into()));
    Box::into_raw(Box::new(Shared(Mutex::new(guard))))
}

/// Loads the effect and starts it. After `after` pictures it breaks: 1 is an error, 2 a panic
/// and 3 is too slow. With 0 it never does.
///
/// # Safety
///
/// `guard` must come from [`blur_new`], and nothing may have freed it.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn blur_start(guard: *const Shared, breaks: i32, after: u32) {
    // SAFETY: the caller promises that it is there.
    let guard = unsafe { &*guard };
    let how = match breaks {
        0 => How::Not,
        1 => How::Error,
        2 => How::Panic,
        _ => How::Slow,
    };
    // Pictures go on, covered, while this loads.
    let change = Effect::load(Kind::Wide).map(|effect| Broken { effect, how, after });
    guard.0.lock().unwrap_or_else(PoisonError::into_inner).start(change);
}

/// Writes what others may see to `out`, and gives a [`Shown`]. If the picture makes no sense,
/// it writes nothing and gives -1. Then there is no picture to send.
///
/// # Safety
///
/// `guard` is as for [`blur_start`]. Each of the three `parts` must have `stride` bytes for each
/// of its lines, and `out` must have room for `length` bytes that nothing else uses.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn blur_picture(
    guard: *const Shared,
    parts: *const Part,
    width: i32,
    height: i32,
    out: *mut u8,
    length: usize,
) -> i32 {
    let (Ok(width), Ok(height)) = (usize::try_from(width), usize::try_from(height)) else {
        return -1;
    };
    if length != Picture::length(width, height) || length == 0 {
        return -1;
    }
    // SAFETY: the caller promises three.
    let parts: [Part; 3] = unsafe { *parts.cast() };
    let sizes = Picture::sizes(width, height);
    if parts.iter().zip(sizes).any(|(part, (width, _))| (part.stride as usize) < width) {
        return -1;
    }
    let planes = std::array::from_fn(|at| {
        let (part, (width, height)) = (parts[at], sizes[at]);
        let stride = part.stride as usize;
        // SAFETY: the caller promises these lines. The last one may end with the picture.
        let dots = unsafe { slice::from_raw_parts(part.dots, stride * (height - 1) + width) };
        Plane { dots, stride }
    });
    // SAFETY: the caller promises these, too.
    let (guard, out) = unsafe { (&*guard, slice::from_raw_parts_mut(out, length)) };
    let picture = Picture { width, height, planes };
    let mut guard = guard.0.lock().unwrap_or_else(PoisonError::into_inner);
    let shown: Shown = guard.picture(&picture, Turn::None, Instead::Blur, out);
    shown as i32
}

/// # Safety
///
/// `guard` is as for [`blur_start`], and nothing may use it any more.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn blur_free(guard: *mut Shared) {
    // SAFETY: it came from a box, and the caller promises that this is the only time.
    drop(unsafe { Box::from_raw(guard) });
}
