//! What several parts need from Windows.

use std::ffi::c_void;
use std::mem::size_of;

use windows::Win32::Foundation::{COLORREF, CloseHandle, HWND, LPARAM, LRESULT, RECT, WPARAM};
use windows::Win32::Graphics::Gdi::CreateSolidBrush;
use windows::Win32::Security::{
    CreateWellKnownSid, GetLengthSid, PSID, SID_AND_ATTRIBUTES, SetTokenInformation,
    TOKEN_ADJUST_DEFAULT, TOKEN_MANDATORY_LABEL, TOKEN_QUERY, TokenIntegrityLevel,
    WinMediumLabelSid,
};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Performance::{QueryPerformanceCounter, QueryPerformanceFrequency};
use windows::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{PCWSTR, Result};

/// Magenta, which nothing else on the screen has.
pub const CHOSEN: COLORREF = COLORREF(0x00FF_00FF);

/// In microseconds, on the clock that Windows also uses for its pictures.
pub fn now() -> i64 {
    let (mut count, mut in_a_second) = (0, 1);
    // SAFETY: both only write a number. Neither fails on any Windows since XP.
    unsafe {
        let _ = QueryPerformanceCounter(&raw mut count);
        let _ = QueryPerformanceFrequency(&raw mut in_a_second);
    }
    (i128::from(count) * 1_000_000 / i128::from(in_a_second)) as i64
}

/// The main screen, from its corner at 0, 0.
pub fn screen() -> RECT {
    // SAFETY: it only asks for numbers.
    unsafe {
        RECT {
            left: 0,
            top: 0,
            right: GetSystemMetrics(SM_CXSCREEN),
            bottom: GetSystemMetrics(SM_CYSCREEN),
        }
    }
}

pub type Procedure = unsafe extern "system" fn(HWND, u32, WPARAM, LPARAM) -> LRESULT;

/// Makes a kind of window that is filled with one color.
pub fn register(name: PCWSTR, color: COLORREF, procedure: Procedure) -> Result<()> {
    // SAFETY: the name and the procedure live as long as the program.
    unsafe {
        let class = WNDCLASSEXW {
            cbSize: size_of::<WNDCLASSEXW>() as u32,
            lpfnWndProc: Some(procedure),
            hInstance: GetModuleHandleW(None)?.into(),
            hbrBackground: CreateSolidBrush(color),
            hCursor: LoadCursorW(None, IDC_ARROW)?,
            lpszClassName: name,
            ..Default::default()
        };
        if RegisterClassExW(&raw const class) == 0 {
            return Err(windows::core::Error::from_thread());
        }
    }
    Ok(())
}

/// Takes the rights of an administrator from this program and those that it starts. Windows then
/// treats them like any program that an ordinary person starts.
pub fn become_ordinary() -> Result<()> {
    /// From Windows' winnt.h.
    const SE_GROUP_INTEGRITY: u32 = 0x20;

    // SAFETY: the pointers are to things that live until the end of the block.
    unsafe {
        let mut token = Default::default();
        OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_DEFAULT | TOKEN_QUERY, &raw mut token)?;
        let mut space = [0u64; 9];
        let mut length = size_of_val(&space) as u32;
        let sid = PSID(space.as_mut_ptr().cast());
        CreateWellKnownSid(WinMediumLabelSid, None, Some(sid), &raw mut length)?;
        let label = TOKEN_MANDATORY_LABEL {
            Label: SID_AND_ATTRIBUTES { Sid: sid, Attributes: SE_GROUP_INTEGRITY },
        };
        let result = SetTokenInformation(
            token,
            TokenIntegrityLevel,
            (&raw const label).cast::<c_void>(),
            size_of::<TOKEN_MANDATORY_LABEL>() as u32 + GetLengthSid(sid),
        );
        CloseHandle(token)?;
        result
    }
}
