//! Plays the app that must never show. All that it draws is magenta. It does what its input says, one
//! word on each line, and answers with a line when that is done.

use std::cell::Cell;
use std::io::{BufRead, Write, stdin, stdout};
use std::mem::size_of;
use std::process::exit;
use std::thread;

use windows::Win32::Foundation::{HWND, LPARAM, LRESULT, WPARAM};
use windows::Win32::Graphics::Dwm::{DWMWA_CAPTION_COLOR, DwmSetWindowAttribute};
use windows::Win32::Graphics::Gdi::{CreateSolidBrush, UpdateWindow};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{PCWSTR, Result, w};

use crate::sys;

const MAIN: PCWSTR = w!("ChosenApp");
const WIDTH: i32 = 420;
const HEIGHT: i32 = 280;

/// What can be asked for. The number of each goes to the thread that has the windows.
const ORDERS: [&str; 14] = [
    "open", "close", "show", "hide", "minimize", "restore", "out", "in", "nudge", "back", "front",
    "popup", "menu", "endmenu",
];

thread_local! {
    static WINDOW: Cell<HWND> = const { Cell::new(HWND(std::ptr::null_mut())) };
    static POPUP: Cell<HWND> = const { Cell::new(HWND(std::ptr::null_mut())) };
    static STEPS: Cell<i32> = const { Cell::new(0) };
}

pub fn run() -> Result<()> {
    sys::register(MAIN, sys::CHOSEN, procedure)?;
    // SAFETY: ordinary calls about our own windows.
    unsafe {
        let ear = CreateWindowExW(
            Default::default(),
            MAIN,
            w!("ear"),
            WINDOW_STYLE(0),
            0,
            0,
            0,
            0,
            Some(HWND_MESSAGE),
            None,
            None,
            None,
        )?
        .0 as isize;
        thread::spawn(move || {
            for line in stdin().lock().lines().map_while(|line| line.ok()) {
                let Some(order) = ORDERS.iter().position(|order| *order == line) else { exit(0) };
                let ear = HWND(ear as *mut _);
                let _ = PostMessageW(Some(ear), WM_APP, WPARAM(order), LPARAM(0));
            }
            exit(0);
        });
        answer("ready");
        let mut message = MSG::default();
        while GetMessageW(&raw mut message, None, 0, 0).as_bool() {
            DispatchMessageW(&raw const message);
        }
    }
    Ok(())
}

fn answer(word: &str) {
    println!("{word}");
    let _ = stdout().flush();
}

unsafe extern "system" fn procedure(window: HWND, message: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    if message == WM_APP {
        if let Err(error) = follow(window, ORDERS[w.0]) {
            eprintln!("{}: {error}", ORDERS[w.0]);
            exit(1);
        }
        return LRESULT(0);
    }
    // SAFETY: we only pass on what Windows gave us.
    unsafe { DefWindowProcW(window, message, w, l) }
}

/// Where the window goes. Not always to the same place, and always on the screen.
fn place() -> (i32, i32) {
    let step = STEPS.get();
    STEPS.set(step + 1);
    let screen = sys::screen();
    (step * 97 % (screen.right - WIDTH).max(1), step * 61 % (screen.bottom - HEIGHT - 60).max(1))
}

fn follow(ear: HWND, order: &str) -> Result<()> {
    let window = WINDOW.get();
    let same_size = SWP_NOSIZE | SWP_NOACTIVATE;
    // SAFETY: ordinary calls about our own windows, from the thread that made them.
    unsafe {
        match order {
            "open" => {
                let (x, y) = place();
                let window = CreateWindowExW(
                    WS_EX_TOPMOST,
                    MAIN,
                    w!("Chosen app"),
                    WS_OVERLAPPEDWINDOW,
                    x,
                    y,
                    WIDTH,
                    HEIGHT,
                    None,
                    None,
                    None,
                    None,
                )?;
                WINDOW.set(window);
                // Windows 10 doesn't know this, and leaves the title bar as it is.
                let color = sys::CHOSEN;
                let color = (&raw const color).cast();
                let _ = DwmSetWindowAttribute(window, DWMWA_CAPTION_COLOR, color, 4);
                let _ = ShowWindow(window, SW_SHOWNOACTIVATE);
                let _ = UpdateWindow(window);
            }
            "close" => {
                for old in [&WINDOW, &POPUP] {
                    let _ = DestroyWindow(old.replace(HWND::default()));
                }
            }
            "show" => {
                let _ = ShowWindow(window, SW_SHOWNOACTIVATE);
            }
            "hide" => {
                for each in [window, POPUP.get()] {
                    let _ = ShowWindow(each, SW_HIDE);
                }
            }
            "minimize" => {
                let _ = ShowWindow(window, SW_MINIMIZE);
            }
            "restore" => {
                let _ = ShowWindow(window, SW_RESTORE);
            }
            "out" => SetWindowPos(window, None, -3 * WIDTH, 0, 0, 0, same_size | SWP_NOZORDER)?,
            "in" | "nudge" => {
                let (x, y) = place();
                SetWindowPos(window, None, x, y, 0, 0, same_size | SWP_NOZORDER)?;
            }
            "back" => {
                SetWindowPos(window, Some(HWND_BOTTOM), 0, 0, 0, 0, same_size | SWP_NOMOVE)?;
            }
            "front" => {
                SetWindowPos(window, Some(HWND_TOPMOST), 0, 0, 0, 0, same_size | SWP_NOMOVE)?;
            }
            "popup" => {
                let (x, y) = place();
                let popup = CreateWindowExW(
                    WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
                    MAIN,
                    w!(""),
                    WS_POPUP,
                    x,
                    y,
                    160,
                    60,
                    None,
                    None,
                    None,
                    None,
                )?;
                let _ = DestroyWindow(POPUP.replace(popup));
                let _ = ShowWindow(popup, SW_SHOWNOACTIVATE);
                let _ = UpdateWindow(popup);
            }
            "menu" => {
                let menu = CreatePopupMenu()?;
                for i in 1..6 {
                    AppendMenuW(menu, MF_STRING, i, w!("A line of the menu"))?;
                }
                let look = MENUINFO {
                    cbSize: size_of::<MENUINFO>() as u32,
                    fMask: MIM_BACKGROUND,
                    hbrBack: CreateSolidBrush(sys::CHOSEN),
                    ..Default::default()
                };
                SetMenuInfo(menu, &raw const look)?;
                let (x, y) = place();
                answer(order);
                // This returns when the menu is closed, and takes other orders meanwhile.
                let _ = TrackPopupMenu(menu, TPM_LEFTALIGN | TPM_NONOTIFY, x, y, None, ear, None);
                let _ = DestroyMenu(menu);
                return Ok(());
            }
            "endmenu" => {
                let _ = EndMenu();
            }
            _ => unreachable!(),
        }
    }
    answer(order);
    Ok(())
}
