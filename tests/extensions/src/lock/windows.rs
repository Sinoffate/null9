use std::{ffi::c_void, mem, ptr};

use windows_sys::Win32::{
    Foundation::{CloseHandle, HANDLE},
    Security::{GetTokenInformation, TOKEN_QUERY, TokenIsAppContainer},
    System::Threading::{GetCurrentProcess, OpenProcessToken},
};

/// Windows locks a program in from outside, when the app starts it. So this only makes sure
/// that it did. False if this program is free.
pub fn lock() -> bool {
    let mut token: HANDLE = ptr::null_mut();
    let mut is_locked = 0_u32;
    let mut size = 0;
    // SAFETY: every pointer is to something above, and the size is that of `is_locked`.
    unsafe {
        if OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) == 0 {
            return false;
        }
        let known = GetTokenInformation(
            token,
            TokenIsAppContainer,
            ptr::from_mut(&mut is_locked).cast::<c_void>(),
            mem::size_of::<u32>() as u32,
            &mut size,
        );
        CloseHandle(token);
        known != 0 && is_locked != 0
    }
}

pub fn end() -> ! {
    std::process::exit(0)
}
