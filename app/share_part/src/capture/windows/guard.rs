//! Looks for windows of the apps that cover the screen. apps.rs has the rules, and tests/never_show/ the
//! trial that they come from.
//!
//! It only asks Windows about windows. It never opens, reads or changes another program, and no name
//! of one leaves this process.

use std::cell::RefCell;
use std::collections::hash_map::Entry;
use std::collections::{HashMap, HashSet};
use std::marker::PhantomData;
use std::ptr::{null, null_mut};

use windows_sys::Win32::Foundation::{
    CloseHandle, ERROR_INVALID_WINDOW_HANDLE, GetLastError, HANDLE, HWND, LPARAM, RECT,
    SetLastError, WAIT_TIMEOUT,
};
use windows_sys::Win32::Graphics::Dwm::{
    DWMWA_CLOAKED, DWMWA_EXTENDED_FRAME_BOUNDS, DwmGetWindowAttribute,
};
use windows_sys::Win32::Graphics::Gdi::IntersectRect;
use windows_sys::Win32::System::Threading::{
    GetProcessIdOfThread, OpenProcess, OpenThread, PROCESS_NAME_WIN32,
    PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_SYNCHRONIZE, QueryFullProcessImageNameW,
    THREAD_QUERY_LIMITED_INFORMATION, WaitForSingleObject,
};
use windows_sys::Win32::UI::Accessibility::{HWINEVENTHOOK, SetWinEventHook, UnhookWinEvent};
use windows_sys::Win32::UI::HiDpi::{
    DPI_AWARENESS_CONTEXT, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, SetThreadDpiAwarenessContext,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    CHILDID_SELF, DispatchMessageW, EVENT_OBJECT_CLOAKED, EVENT_OBJECT_HIDE,
    EVENT_OBJECT_LOCATIONCHANGE, EVENT_OBJECT_SHOW, EVENT_OBJECT_UNCLOAKED,
    EVENT_SYSTEM_MINIMIZEEND, EVENT_SYSTEM_MINIMIZESTART, EnumChildWindows, EnumWindows,
    FindWindowExW, GA_ROOT, GetAncestor, GetClassNameW, GetWindowRect, GetWindowThreadProcessId,
    IsIconic, IsWindowVisible, MSG, OBJID_WINDOW, PM_REMOVE, PeekMessageW, WINEVENT_OUTOFCONTEXT,
};
use windows_sys::core::BOOL;

use crate::apps::{CoveringApp, Failed, Now, Sign, Told};

/// What Windows tells about by itself: a window shows, hides, moves, or comes back from another
/// desktop or the taskbar. Some are there for less time than one picture.
const EVENTS: [(u32, u32); 4] = [
    (EVENT_OBJECT_SHOW, EVENT_OBJECT_HIDE),
    (EVENT_OBJECT_LOCATIONCHANGE, EVENT_OBJECT_LOCATIONCHANGE),
    (EVENT_OBJECT_CLOAKED, EVENT_OBJECT_UNCLOAKED),
    (EVENT_SYSTEM_MINIMIZESTART, EVENT_SYSTEM_MINIMIZEEND),
];

/// The windows of explorer.exe that never show another app. Any other counts as a view that can, such
/// as the one for switching windows.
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

/// More windows than any desktop has. So the walk ends even if it goes in a circle.
const MOST_WINDOWS: usize = 20_000;

/// How often the walk through all windows may begin anew, because one of them went away meanwhile.
const MOST_WALKS: u32 = 5;

/// How many checks may pass until we look which programs ended.
const FORGET_AFTER: u32 = 100;

/// What Windows told about a window, and the thread that it belongs to.
struct Event {
    window: HWND,
    thread: u32,
    has_moved: bool,
}

thread_local! {
    static TOLD: RefCell<Vec<Event>> = const { RefCell::new(Vec::new()) };
}

/// Whose a window is.
#[derive(Clone, Copy, PartialEq)]
enum Whose {
    App(usize),
    /// The desktop's own, which shows windows of others in its views.
    Desktop,
    Other,
    /// Windows doesn't say.
    Unknown,
}

impl Whose {
    fn sign(self) -> Option<Sign> {
        match self {
            Whose::App(app) => Some(Sign::App(app)),
            Whose::Unknown => Some(Sign::Unknown),
            Whose::Desktop | Whose::Other => None,
        }
    }
}

struct Program {
    /// While it is open, Windows gives the number of the process to no other.
    handle: HANDLE,
    /// The name of the file that it runs, in small letters.
    name: String,
}

/// Stays on the thread that made it, because Windows hands the events to that one.
pub struct Guard {
    /// The names of their files, in small letters.
    files: Vec<String>,
    hooks: Vec<HWINEVENTHOOK>,
    programs: HashMap<u32, Program>,
    /// Whose the windows of each thread were at the last check.
    threads: HashMap<u32, Whose>,
    /// The windows of the apps that were open beside the screen then.
    beside: HashSet<isize>,
    checks: u32,
    stays_here: PhantomData<*const ()>,
}

/// Until it is dropped, all places are in real pixels, as in the picture.
struct RealPixels(DPI_AWARENESS_CONTEXT);

impl RealPixels {
    fn new() -> Self {
        // SAFETY: it only changes this thread.
        Self(unsafe { SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) })
    }
}

impl Drop for RealPixels {
    fn drop(&mut self) {
        // SAFETY: it was so before.
        unsafe { SetThreadDpiAwarenessContext(self.0) };
    }
}

impl Guard {
    /// Looks for windows of these.
    pub fn new(apps: &[CoveringApp]) -> Result<Self, Failed> {
        let mut guard = Self {
            files: apps.iter().map(|app| app.file.to_lowercase()).collect(),
            hooks: vec![],
            programs: HashMap::new(),
            threads: HashMap::new(),
            beside: HashSet::new(),
            checks: 0,
            stays_here: PhantomData,
        };
        TOLD.take();
        for (first, last) in EVENTS {
            // SAFETY: `tell` lives as long as the program.
            let hook = unsafe {
                SetWinEventHook(first, last, null_mut(), Some(tell), 0, 0, WINEVENT_OUTOFCONTEXT)
            };
            if hook.is_null() {
                return Err(Failed);
            }
            guard.hooks.push(hook);
        }
        Ok(guard)
    }

    /// Whether anything speaks against a picture of this screen that was there before this call. Without
    /// a screen, all of them count.
    pub fn look(&mut self, screen: Option<RECT>) -> Result<Option<Sign>, Failed> {
        let _real = RealPixels::new();
        self.checks += 1;
        if self.checks.is_multiple_of(FORGET_AFTER) {
            // SAFETY: the handle is open until `drop`.
            self.programs.retain(|_, program| unsafe {
                WaitForSingleObject(program.handle, 0) == WAIT_TIMEOUT
            });
        }
        let told = self.listen(screen.as_ref());
        let seen = self.walk(screen.as_ref())?;
        Ok(seen.or(told))
    }

    /// Takes in what Windows told since the last time.
    fn listen(&mut self, screen: Option<&RECT>) -> Option<Sign> {
        let mut message = MSG::default();
        // SAFETY: the message lives until the end. Windows calls `tell` while this runs.
        unsafe {
            while PeekMessageW(&raw mut message, null_mut(), 0, 0, PM_REMOVE) != 0 {
                DispatchMessageW(&raw const message);
            }
        }
        let mut sign = None;
        for Event { window, thread, has_moved } in TOLD.take() {
            let (process, _) = owner(window);
            let (whose, now) = if process == 0 {
                let known = self.threads.get(&thread).copied();
                (known.unwrap_or_else(|| self.whose(process_of(thread))), Now::Gone)
            // SAFETY: it only asks.
            } else if unsafe { GetAncestor(window, GA_ROOT) } != window {
                // It is inside of another one.
                continue;
            } else {
                let is_on = place_of(window).is_none_or(|place| is_on(screen, &place));
                let now = if is_on { Now::OnScreen } else { Now::Beside };
                (self.whose_window(window, process), now)
            };
            let was_beside = self.beside.contains(&(window as isize));
            let told = Told { has_moved, was_beside, now };
            if told.counts() {
                sign = sign.or(whose.sign());
            }
        }
        sign
    }

    /// Looks at all windows that are there now.
    fn walk(&mut self, screen: Option<&RECT>) -> Result<Option<Sign>, Failed> {
        let windows = all_windows()?;
        self.threads.clear();
        self.beside.clear();
        let mut sign = None;
        let mut first = None;
        let mut has_view = false;
        for window in windows {
            let (process, thread) = owner(window);
            if process == 0 {
                // It has just gone. Windows will tell of it.
                continue;
            }
            let whose = self.whose_window(window, process);
            self.threads.insert(thread, whose);
            // SAFETY: it only asks, and any number may be asked about.
            if whose == Whose::Other || unsafe { IsWindowVisible(window) } == 0 {
                continue;
            }
            if let Whose::App(app) = whose {
                first = first.or(Some(Sign::App(app)));
            }
            if !is_shown(window) {
                continue;
            }
            // A window whose place is not known counts as if it were here.
            let place = place_of(window);
            if let Some(place) = &place
                && !is_on(screen, place)
            {
                if place.left < place.right && place.top < place.bottom {
                    self.beside.insert(window as isize);
                }
                continue;
            }
            if whose == Whose::Desktop {
                has_view |= !HARMLESS.contains(&class_of(window).as_str());
            } else {
                // The name of an app says more than that there is something.
                sign = match (sign, whose.sign()) {
                    (Some(Sign::App(app)), _) => Some(Sign::App(app)),
                    (before, now) => now.or(before),
                };
            }
        }
        // Without a window of an app, there is nothing that a view could show.
        Ok(sign.or(if has_view { first } else { None }))
    }

    fn whose_window(&mut self, window: HWND, process: u32) -> Whose {
        if self.name_of(process) != Some("applicationframehost.exe") {
            return self.whose(process);
        }
        // Apps from Microsoft's store show their window inside one of this program.
        match guest(window, process) {
            Some(guest) => self.whose(guest),
            // It is not there yet, and nobody knows whose it will be.
            None => Whose::Unknown,
        }
    }

    fn whose(&mut self, process: u32) -> Whose {
        let Some(name) = self.name_of(process) else { return Whose::Unknown };
        if name == "explorer.exe" {
            return Whose::Desktop;
        }
        let name = name.to_owned();
        self.files.iter().position(|app| *app == name).map_or(Whose::Other, Whose::App)
    }

    /// Nothing if Windows doesn't say.
    fn name_of(&mut self, process: u32) -> Option<&str> {
        let program = match self.programs.entry(process) {
            Entry::Occupied(known) => known.into_mut(),
            // Without a handle, another program could get the number. Then we ask again each time.
            Entry::Vacant(place) => place.insert(Program::find(process)?),
        };
        Some(&program.name)
    }
}

impl Drop for Guard {
    fn drop(&mut self) {
        for hook in &self.hooks {
            // SAFETY: this thread set it, and nobody took it away yet.
            unsafe { UnhookWinEvent(*hook) };
        }
    }
}

impl Program {
    fn find(process: u32) -> Option<Self> {
        if process == 0 {
            return None;
        }
        // Windows allows this for programs of an administrator too.
        let access = PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_SYNCHRONIZE;
        // SAFETY: it only asks.
        let handle = unsafe { OpenProcess(access, 0, process) };
        if handle.is_null() {
            return None;
        }
        let mut program = Self { handle, name: String::new() };
        // Longer than any path that Windows gives.
        let mut path = vec![0u16; 32_768];
        let mut length = path.len() as u32;
        // SAFETY: Windows writes at most `length` letters.
        let is_known = unsafe {
            QueryFullProcessImageNameW(
                handle,
                PROCESS_NAME_WIN32,
                path.as_mut_ptr(),
                &raw mut length,
            )
        };
        if is_known == 0 {
            return None;
        }
        let path = String::from_utf16_lossy(&path[..length as usize]);
        program.name = path.rsplit('\\').next().filter(|name| !name.is_empty())?.to_lowercase();
        Some(program)
    }
}

impl Drop for Program {
    fn drop(&mut self) {
        // SAFETY: it is open, and nobody else has it.
        unsafe { CloseHandle(self.handle) };
    }
}

/// Every window of the desktop that is not inside another one.
fn all_windows() -> Result<Vec<HWND>, Failed> {
    let mut windows: Vec<HWND> = Vec::with_capacity(256);
    // SAFETY: `collect` gets the list only while this runs.
    if unsafe { EnumWindows(Some(collect), &raw mut windows as LPARAM) } == 0 {
        return Err(Failed);
    }
    // Windows leaves out of that list what belongs to its own desktop, such as Windows+Tab.
    for _ in 0..MOST_WALKS {
        let mut last = null_mut();
        loop {
            // SAFETY: it only asks.
            let next = unsafe {
                SetLastError(0);
                FindWindowExW(null_mut(), last, null(), null())
            };
            if next.is_null() {
                break;
            }
            windows.push(next);
            last = next;
            if windows.len() > MOST_WINDOWS {
                return Err(Failed);
            }
        }
        // SAFETY: it only asks.
        if last.is_null() || unsafe { GetLastError() } != ERROR_INVALID_WINDOW_HANDLE {
            windows.sort_unstable();
            windows.dedup();
            return Ok(windows);
        }
        // The last one went away, and we can't tell what comes after it.
    }
    Err(Failed)
}

/// Windows calls this with everything that it tells about.
unsafe extern "system" fn tell(
    _: HWINEVENTHOOK,
    event: u32,
    window: HWND,
    object: i32,
    child: i32,
    thread: u32,
    _: u32,
) {
    // Not the mouse, the text cursor or something inside a window.
    if object == OBJID_WINDOW && child == CHILDID_SELF as i32 {
        let has_moved = event != EVENT_OBJECT_SHOW && event != EVENT_OBJECT_HIDE;
        TOLD.with_borrow_mut(|told| told.push(Event { window, thread, has_moved }));
    }
}

unsafe extern "system" fn collect(window: HWND, windows: LPARAM) -> BOOL {
    // SAFETY: whoever calls it gave its own list, and waits for the end.
    unsafe { &mut *(windows as *mut Vec<HWND>) }.push(window);
    1
}

/// The process and the thread. Both are 0 if the window is gone.
fn owner(window: HWND) -> (u32, u32) {
    let mut process = 0;
    // SAFETY: it only asks.
    let thread = unsafe { GetWindowThreadProcessId(window, &raw mut process) };
    (process, thread)
}

/// The process whose window is inside this one of `host`.
fn guest(window: HWND, host: u32) -> Option<u32> {
    let mut inside: Vec<HWND> = Vec::new();
    // SAFETY: as in `all_windows`.
    unsafe { EnumChildWindows(window, Some(collect), &raw mut inside as LPARAM) };
    inside.into_iter().map(|window| owner(window).0).find(|process| ![0, host].contains(process))
}

/// 0 if the thread is gone.
fn process_of(thread: u32) -> u32 {
    // SAFETY: the handle is closed again, and used only here.
    unsafe {
        let handle = OpenThread(THREAD_QUERY_LIMITED_INFORMATION, 0, thread);
        if handle.is_null() {
            return 0;
        }
        let process = GetProcessIdOfThread(handle);
        CloseHandle(handle);
        process
    }
}

/// Whether a visible window really shows, and is not small in the taskbar or on another desktop. If
/// Windows doesn't say, it does.
fn is_shown(window: HWND) -> bool {
    let mut cloaked = 0u32;
    // SAFETY: Windows writes as many bytes as it is told.
    unsafe {
        DwmGetWindowAttribute(
            window,
            DWMWA_CLOAKED as u32,
            (&raw mut cloaked).cast(),
            size_of::<u32>() as u32,
        );
        cloaked == 0 && IsIconic(window) == 0
    }
}

/// Where the window is, together with its frame.
fn place_of(window: HWND) -> Option<RECT> {
    let (mut place, mut frame) = (RECT::default(), RECT::default());
    // SAFETY: Windows writes as many bytes as it is told, into things that live here.
    unsafe {
        if GetWindowRect(window, &raw mut place) == 0 {
            return None;
        }
        let size = size_of::<RECT>() as u32;
        let to = (&raw mut frame).cast();
        if DwmGetWindowAttribute(window, DWMWA_EXTENDED_FRAME_BOUNDS as u32, to, size) == 0
            && frame.left < frame.right
        {
            place.left = place.left.min(frame.left);
            place.top = place.top.min(frame.top);
            place.right = place.right.max(frame.right);
            place.bottom = place.bottom.max(frame.bottom);
        }
    }
    Some(place)
}

/// Whether anything of this place is on the screen. An empty place never is.
fn is_on(screen: Option<&RECT>, place: &RECT) -> bool {
    let Some(screen) = screen else { return place.left < place.right && place.top < place.bottom };
    let mut common = RECT::default();
    // SAFETY: it only counts.
    unsafe { IntersectRect(&raw mut common, place, screen) != 0 }
}

fn class_of(window: HWND) -> String {
    let mut name = [0u16; 256];
    // SAFETY: it gets the length with the space.
    let length = unsafe { GetClassNameW(window, name.as_mut_ptr(), name.len() as i32) };
    String::from_utf16_lossy(&name[..length.max(0) as usize])
}
