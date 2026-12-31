//! The check: is a window of a chosen app visible on the screen now, or was it a moment ago?
//!
//! It only asks Windows about windows. It never opens, reads or changes another program.

use std::cell::RefCell;
use std::collections::{HashMap, HashSet};
use std::mem::size_of;

use windows::Win32::Foundation::{CloseHandle, E_FAIL, HANDLE, HWND, LPARAM, RECT};
use windows::Win32::Graphics::Dwm::{
    DWMWA_CLOAKED, DWMWA_EXTENDED_FRAME_BOUNDS, DwmGetWindowAttribute,
};
use windows::Win32::Graphics::Gdi::IntersectRect;
use windows::Win32::System::Threading::*;
use windows::Win32::UI::Accessibility::{HWINEVENTHOOK, SetWinEventHook};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{BOOL, Error, PWSTR, Result};

/// What Windows tells about by itself: a window shows, hides, moves, or comes back from another
/// desktop or the taskbar.
const EVENTS: [(u32, u32); 4] = [
    (EVENT_OBJECT_SHOW, EVENT_OBJECT_HIDE),
    (EVENT_OBJECT_LOCATIONCHANGE, EVENT_OBJECT_LOCATIONCHANGE),
    (EVENT_OBJECT_CLOAKED, EVENT_OBJECT_UNCLOAKED),
    (EVENT_SYSTEM_MINIMIZESTART, EVENT_SYSTEM_MINIMIZEEND),
];

/// The windows of explorer.exe that never show another app. Any other counts as a view that can.
const HARMLESS: [&str; 9] = [
    "Shell_TrayWnd",
    "Shell_SecondaryTrayWnd",
    "Progman",
    "WorkerW",
    "CabinetWClass",
    "tooltips_class32",
    "NotifyIconOverflowWindow",
    "TopLevelWindowForOverflowXamlIsland",
    "#32768",
];

thread_local! {
    /// The window, and the thread that it belongs to.
    static TOLD: RefCell<Vec<(HWND, u32)>> = const { RefCell::new(Vec::new()) };
}

#[derive(Default)]
pub struct Found {
    pub window: bool,
    pub view: bool,
    pub told: bool,
    pub unknown: bool,
    /// Where the visible windows of the app are.
    pub places: Vec<RECT>,
}

struct Program {
    /// While it is open, Windows gives the number of the process to no other.
    handle: Option<HANDLE>,
    /// The file that it runs, in small letters. Empty if Windows doesn't say.
    path: String,
}

pub struct Guard {
    chosen: String,
    screen: RECT,
    programs: HashMap<u32, Program>,
    /// The threads that have windows of the app.
    threads: HashSet<u32>,
    /// Views and other windows of the desktop that were seen, for the log.
    pub seen_views: HashSet<String>,
    pub events: u64,
}

impl Guard {
    /// The thread that calls this must also be the one that looks, because Windows hands the events
    /// to it.
    pub fn new(chosen: &str, screen: RECT) -> Result<Self> {
        for (first, last) in EVENTS {
            // SAFETY: `tell` lives as long as the program.
            let hook = unsafe {
                SetWinEventHook(first, last, None, Some(tell), 0, 0, WINEVENT_OUTOFCONTEXT)
            };
            if hook.is_invalid() {
                return Err(Error::from_thread());
            }
        }
        Ok(Self {
            chosen: chosen.to_lowercase(),
            screen,
            programs: HashMap::new(),
            threads: HashSet::new(),
            seen_views: HashSet::new(),
            events: 0,
        })
    }

    /// Looks at all windows. If this fails, nothing may be sent.
    pub fn look(&mut self) -> Result<Found> {
        let mut found = Found::default();
        self.listen(&mut found);
        let mut windows: Vec<HWND> = Vec::with_capacity(256);
        // SAFETY: `collect` gets the list only while this runs.
        unsafe { EnumWindows(Some(collect), LPARAM(&raw mut windows as isize))? };
        // Windows leaves out of that list what belongs to its own desktop, such as Windows+Tab.
        let mut last = None;
        // SAFETY: it only asks. A window that is gone ends the walk, and those that programs made
        // are in the list anyway.
        while let Ok(window) = unsafe { FindWindowExW(None, last, None, None) } {
            windows.push(window);
            last = Some(window);
            if windows.len() > 20_000 {
                return Err(Error::from_hresult(E_FAIL));
            }
        }
        windows.sort_unstable_by_key(|window| window.0);
        windows.dedup();
        let mut exists = false;
        let mut has_view = false;
        for window in windows {
            // SAFETY: it only asks, and any number may be asked about.
            if !unsafe { IsWindowVisible(window) }.as_bool() {
                continue;
            }
            let (process, thread) = owner(window);
            let is_chosen = self.is_chosen(process)
                || (self.path_of(process).ends_with("\\applicationframehost.exe")
                    && self.is_chosen(guest(window, process)));
            if is_chosen {
                exists = true;
                self.threads.insert(thread);
            } else if !self.path_of(process).ends_with("\\explorer.exe") {
                continue;
            }
            let Some(place) = self.place_on_screen(window) else { continue };
            if is_chosen {
                found.window = true;
                found.places.push(place);
            } else {
                let class = class_of(window);
                has_view |= !HARMLESS.contains(&class.as_str());
                self.seen_views.insert(class);
            }
        }
        // Without a window of the app, there is nothing that a view could show.
        found.view = has_view && exists;
        Ok(found)
    }

    /// Takes in what Windows told since the last time.
    fn listen(&mut self, found: &mut Found) {
        let mut message = MSG::default();
        // SAFETY: the message lives until the end. Windows calls `tell` while this runs.
        while unsafe { PeekMessageW(&raw mut message, None, 0, 0, PM_REMOVE) }.as_bool() {
            // SAFETY: the same.
            unsafe { DispatchMessageW(&raw const message) };
        }
        for (window, thread) in TOLD.take() {
            self.events += 1;
            let (mut process, _) = owner(window);
            if process == 0 {
                if self.threads.contains(&thread) {
                    found.told = true;
                    continue;
                }
                process = process_of(thread);
                if process == 0 {
                    found.unknown = true;
                    continue;
                }
            // SAFETY: it only asks.
            } else if unsafe { GetAncestor(window, GA_ROOT) } != window {
                continue;
            }
            found.told |= self.is_chosen(process);
        }
    }

    fn is_chosen(&mut self, process: u32) -> bool {
        self.path_of(process);
        self.programs[&process].path == self.chosen
    }

    fn path_of(&mut self, process: u32) -> &str {
        &self.programs.entry(process).or_insert_with(|| Program::find(process)).path
    }

    /// Where the window is, if it is on the screen.
    fn place_on_screen(&self, window: HWND) -> Option<RECT> {
        let (mut place, mut frame, mut common) = <(RECT, RECT, RECT)>::default();
        let mut cloaked = 0u32;
        // SAFETY: Windows writes as many bytes as it is told, into things that live here.
        unsafe {
            if IsIconic(window).as_bool() {
                return None;
            }
            // A window whose state is not known counts as visible.
            let _ = DwmGetWindowAttribute(
                window,
                DWMWA_CLOAKED,
                (&raw mut cloaked).cast(),
                size_of::<u32>() as u32,
            );
            if cloaked != 0 || GetWindowRect(window, &raw mut place).is_err() {
                return None;
            }
            let size = size_of::<RECT>() as u32;
            let to = (&raw mut frame).cast();
            if DwmGetWindowAttribute(window, DWMWA_EXTENDED_FRAME_BOUNDS, to, size).is_ok() {
                place.left = place.left.min(frame.left);
                place.top = place.top.min(frame.top);
                place.right = place.right.max(frame.right);
                place.bottom = place.bottom.max(frame.bottom);
            }
            IntersectRect(&raw mut common, &raw const place, &raw const self.screen)
                .as_bool()
                .then_some(common)
        }
    }

    /// The programs that ended may have given their number to others.
    pub fn forget_ended(&mut self) {
        self.programs.retain(|_, program| {
            // SAFETY: the handle is open until `drop`.
            program.handle.is_some_and(|handle| unsafe { WaitForSingleObject(handle, 0) }.0 != 0)
        });
    }
}

impl Program {
    fn find(process: u32) -> Self {
        let mut path = [0u16; 1024];
        let mut length = path.len() as u32;
        // SAFETY: Windows writes at most `length` letters.
        unsafe {
            // This is allowed for programs of an administrator too.
            let access = PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_SYNCHRONIZE;
            let handle = OpenProcess(access, false, process)
                .or_else(|_| OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, process))
                .ok();
            let text = PWSTR(path.as_mut_ptr());
            let is_known = handle.is_some_and(|handle| {
                QueryFullProcessImageNameW(handle, PROCESS_NAME_WIN32, text, &raw mut length)
                    .is_ok()
            });
            let length = if is_known { length as usize } else { 0 };
            Self { handle, path: String::from_utf16_lossy(&path[..length]).to_lowercase() }
        }
    }
}

impl Drop for Program {
    fn drop(&mut self) {
        if let Some(handle) = self.handle.take() {
            // SAFETY: it is open, and nobody else has it.
            let _ = unsafe { CloseHandle(handle) };
        }
    }
}

/// Windows calls this with everything that it tells about.
unsafe extern "system" fn tell(
    _: HWINEVENTHOOK,
    _: u32,
    window: HWND,
    object: i32,
    child: i32,
    thread: u32,
    _: u32,
) {
    // Not the mouse, the text cursor or something inside a window.
    if object == OBJID_WINDOW.0 && child == 0 {
        TOLD.with_borrow_mut(|told| told.push((window, thread)));
    }
}

unsafe extern "system" fn collect(window: HWND, windows: LPARAM) -> BOOL {
    // SAFETY: `look` gave us its list.
    unsafe { &mut *(windows.0 as *mut Vec<HWND>) }.push(window);
    true.into()
}

/// The process and the thread. Both are 0 if the window is gone.
fn owner(window: HWND) -> (u32, u32) {
    let mut process = 0;
    // SAFETY: it only asks.
    let thread = unsafe { GetWindowThreadProcessId(window, Some(&raw mut process)) };
    (process, thread)
}

/// Apps from Microsoft's store show their window inside one of another program.
fn guest(window: HWND, host: u32) -> u32 {
    let mut inside: Vec<HWND> = Vec::new();
    // SAFETY: as in `look`.
    let _ =
        unsafe { EnumChildWindows(Some(window), Some(collect), LPARAM(&raw mut inside as isize)) };
    inside.into_iter().map(|window| owner(window).0).find(|process| *process != host).unwrap_or(0)
}

/// 0 if the thread is gone.
fn process_of(thread: u32) -> u32 {
    // SAFETY: the handle is closed again, and used only here.
    unsafe {
        let Ok(handle) = OpenThread(THREAD_QUERY_LIMITED_INFORMATION, false, thread) else {
            return 0;
        };
        let process = GetProcessIdOfThread(handle);
        let _ = CloseHandle(handle);
        process
    }
}

fn class_of(window: HWND) -> String {
    let mut name = [0u16; 256];
    // SAFETY: it gets the length with the space.
    let length = unsafe { GetClassNameW(window, &mut name) };
    String::from_utf16_lossy(&name[..length.max(0) as usize])
}
