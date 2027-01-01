use std::process::Command;
use std::ptr::null;

use windows_sys::Win32::Foundation::{
    HANDLE, HANDLE_FLAG_INHERIT, SetHandleInformation, WAIT_TIMEOUT,
};
use windows_sys::Win32::System::ProcessStatus::{K32GetProcessMemoryInfo, PROCESS_MEMORY_COUNTERS};
use windows_sys::Win32::System::Threading::{
    CreateEventW, OpenProcess, PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_SYNCHRONIZE,
    WaitForSingleObject,
};

/// It keeps the handle, so the number can't become that of another process.
pub struct Process(HANDLE);

impl Process {
    pub fn new(id: u32) -> Process {
        // SAFETY: it only returns a handle, or none.
        let process =
            unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_SYNCHRONIZE, 0, id) };
        assert!(!process.is_null());
        Process(process)
    }

    pub fn is_alive(&self) -> bool {
        // SAFETY: the handle is ours.
        unsafe { WaitForSingleObject(self.0, 0) == WAIT_TIMEOUT }
    }

    /// In bytes, or 0 if it has ended. This is what the limit counts.
    pub fn memory(&self) -> usize {
        let mut sizes = PROCESS_MEMORY_COUNTERS::default();
        // SAFETY: there is room for what it writes.
        unsafe { K32GetProcessMemoryInfo(self.0, &mut sizes, size_of_val(&sizes) as u32) };
        sizes.PagefileUsage
    }
}

pub fn is_administrator() -> bool {
    null9_terminal::process::is_administrator()
}

/// An event that the program gets, as if C code in the app had made it that way.
pub struct Given(HANDLE);

impl Given {
    pub fn new() -> Given {
        // SAFETY: it makes an event that nobody else knows, and changes only that.
        unsafe {
            let event = CreateEventW(null(), 1, 0, null());
            assert!(!event.is_null());
            assert_ne!(SetHandleInformation(event, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT), 0);
            Given(event)
        }
    }

    pub fn to(&self, command: &mut Command) {
        command.env("TEST_EVENT", (self.0 as usize).to_string());
    }

    /// The shell tried to set it.
    pub fn was_used(&self) -> bool {
        // SAFETY: the handle is ours.
        unsafe { WaitForSingleObject(self.0, 0) != WAIT_TIMEOUT }
    }
}
