//! The sign at the top of the shared screen, for the person who shares. sign.cc draws it.

use std::iter::once;
use std::ptr::NonNull;

use windows_sys::Win32::Foundation::RECT;

use crate::apps::{CoveringApp, Sign, words_for};

#[repr(C)]
struct RawSign {
    _private: [u8; 0],
}

unsafe extern "C" {
    fn null9_sign_show(first: *const u16, second: *const u16, edges: *const i32) -> *mut RawSign;
    fn null9_sign_hide(sign: *mut RawSign);
}

/// It shows until this is dropped.
pub struct Shown {
    sign: Sign,
    edges: [i32; 4],
    raw: NonNull<RawSign>,
}

impl Shown {
    /// Keeps the one from before if it says the same.
    pub fn next(
        before: Option<Self>,
        sign: Sign,
        apps: &[CoveringApp],
        screen: RECT,
    ) -> Option<Self> {
        let edges = [screen.left, screen.top, screen.right, screen.bottom];
        if before.as_ref().is_some_and(|shown| (shown.sign, shown.edges) == (sign, edges)) {
            return before;
        }
        drop(before);
        let [first, second] = words_for(sign, apps)
            .map(|words| words.encode_utf16().chain(once(0)).collect::<Vec<_>>());
        // SAFETY: both texts end with a zero, there are four edges, and it copies all of them.
        let raw = unsafe { null9_sign_show(first.as_ptr(), second.as_ptr(), edges.as_ptr()) };
        Some(Self { sign, edges, raw: NonNull::new(raw)? })
    }
}

impl Drop for Shown {
    fn drop(&mut self) {
        // SAFETY: it is there, and nobody else has it.
        unsafe { null9_sign_hide(self.raw.as_ptr()) }
    }
}
