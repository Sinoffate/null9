//! Opens, moves, switches and closes the made-up app, and counts in how many pictures it showed.
//! It presses real keys, so leave the computer alone while it runs.

use std::collections::BTreeMap;
use std::fs::{self, File};
use std::io::{BufRead, BufReader, Write};
use std::mem::size_of;
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};
use std::sync::mpsc;
use std::thread;
use std::time::Duration;

use windows::Win32::Foundation::{HWND, LPARAM, LRESULT, RECT, WPARAM};
use windows::Win32::Graphics::Dwm::*;
use windows::Win32::Graphics::Gdi::{
    BeginPaint, COLOR_WINDOW, CreateSolidBrush, DeleteObject, EndPaint, FillRect, GetSysColorBrush,
    InvalidateRect, PAINTSTRUCT,
};
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{Result, w};

use crate::judge::{Judge, Picture, Rule, at};
use crate::sys;
use crate::watch::BEFORE_IT_STARTS_US;

/// How the app comes onto the screen.
const WAYS: [&str; 13] = [
    "New window",
    "Hidden window shows",
    "Back from the taskbar",
    "Moves in from outside",
    "Pop-up",
    "Menu",
    "Shows for under 20 ms",
    "Program starts",
    // The rest are slower and rarer.
    "Alt+Tab",
    "Windows+Tab",
    "Preview on the taskbar",
    "Look at the desktop",
    "Other desktop",
];
const QUICK: usize = 8;

/// A small source of numbers that are the same in each run.
struct Dice(u64);

impl Dice {
    fn below(&mut self, limit: u64) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0 % limit
    }

    fn wait(&mut self, most_ms: u64) {
        thread::sleep(Duration::from_micros(self.below(most_ms * 1000 + 1)));
    }
}

struct App {
    child: Child,
    orders: ChildStdin,
    answers: mpsc::Receiver<String>,
}

impl App {
    fn start(path: &Path, is_elevated: bool) -> Self {
        let mut child = command(path, is_elevated)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .expect("cannot start the app");
        let orders = child.stdin.take().unwrap();
        let answers = listen(child.stdout.take().unwrap());
        let app = Self { child, orders, answers };
        app.expect("ready");
        app
    }

    fn expect(&self, word: &str) {
        let answer = self.answers.recv_timeout(Duration::from_secs(20));
        assert_eq!(answer.as_deref(), Ok(word), "the app does not answer");
    }

    fn tell(&mut self, order: &str) {
        writeln!(self.orders, "{order}").expect("the app is gone");
        self.expect(order);
    }

    /// Ends without closing its window first, as in a crash.
    fn end(mut self) {
        let _ = writeln!(self.orders, "end");
        let _ = self.child.wait();
    }
}

fn listen(output: ChildStdout) -> mpsc::Receiver<String> {
    let (give, take) = mpsc::channel();
    thread::spawn(move || {
        for line in BufReader::new(output).lines().map_while(|line| line.ok()) {
            if give.send(line).is_err() {
                break;
            }
        }
    });
    take
}

/// This program is run by an administrator, and so is all that it starts, unless it goes through
/// "ordinary".
fn command(path: &Path, is_elevated: bool) -> Command {
    if is_elevated {
        return Command::new(path);
    }
    let mut command = Command::new(std::env::current_exe().unwrap());
    command.arg("ordinary").arg(path);
    command
}

struct Act {
    way: usize,
    started: i64,
}

pub fn run(times: usize, is_elevated: bool, seed: u64) -> Result<bool> {
    turn_on_animations();
    let ours = std::env::current_exe().unwrap();
    let folder = std::env::temp_dir().join(format!("never-show-{}", std::process::id()));
    fs::create_dir_all(&folder).unwrap();
    let app_path = folder.join("chosen-app.exe");
    fs::copy(&ours, &app_path).unwrap();
    let app_path = plain(&app_path);
    plain_desktop();
    let notes = folder.join("pictures.txt");

    thread::spawn(|| backdrop().expect("cannot open a window"));
    thread::sleep(Duration::from_secs(1));
    // The check always runs as an ordinary program, as the app does.
    let mut watcher = command(&ours, false)
        .arg("watch")
        .arg(&app_path)
        .stdin(Stdio::piped())
        .stdout(File::create(&notes).unwrap())
        .spawn()
        .expect("cannot start the check");
    thread::sleep(Duration::from_micros(BEFORE_IT_STARTS_US as u64 + 1_500_000));

    let mut app = App::start(&app_path, is_elevated);
    let mut dice = Dice(seed);
    let mut acts = Vec::with_capacity(times);
    for i in 0..times {
        // One in ten is a slow one.
        let way = if i % 10 == 9 {
            QUICK + i / 10 % (WAYS.len() - QUICK)
        } else {
            dice.below(QUICK as u64) as usize
        };
        app = once(app, way, &mut dice, &mut acts, &app_path, is_elevated);
        // Until the strict rule lets pictures through again, and then up to three pictures more.
        thread::sleep(Duration::from_millis(560));
        dice.wait(50);
    }
    let ended = sys::now();
    // What can't be found: another program draws the app, whose own window is not on the screen.
    app.tell("open");
    thread::sleep(Duration::from_millis(300));
    app.tell("out");
    thread::sleep(Duration::from_secs(1));
    let drawn = sys::now();
    draw_it_elsewhere().expect("cannot draw the app");
    app.end();
    drop(watcher.stdin.take());
    assert!(watcher.wait().unwrap().success(), "the check failed");
    let is_good = report(&fs::read_to_string(&notes).unwrap(), &acts, ended, drawn);
    let _ = fs::remove_dir_all(&folder);
    Ok(is_good)
}

/// Windows' own name for the file, without short parts such as RUNNER~1.
fn plain(path: &Path) -> PathBuf {
    let long = path.canonicalize().unwrap().to_string_lossy().into_owned();
    long.strip_prefix(r"\\?\").unwrap_or(&long).into()
}

/// Brings the app onto the screen once, moves it, switches to another window and back, and closes it.
fn once(
    mut app: App,
    way: usize,
    dice: &mut Dice,
    acts: &mut Vec<Act>,
    path: &Path,
    is_elevated: bool,
) -> App {
    // Get ready without showing anything. This also can't be seen, but counts for the next one.
    let name = WAYS[way];
    let mut has_window = true;
    if matches!(name, "Hidden window shows" | "Moves in from outside") {
        app.tell("open");
        app.tell(if name == "Moves in from outside" { "out" } else { "hide" });
    } else if matches!(
        name,
        "Back from the taskbar" | "Alt+Tab" | "Windows+Tab" | "Preview on the taskbar"
    ) {
        app.tell("open");
        thread::sleep(Duration::from_millis(300));
        app.tell("minimize");
    } else if matches!(name, "Look at the desktop" | "Other desktop") {
        app.tell("open");
        dice.wait(60);
        let key = if name == "Other desktop" { VK_D } else { VK_M };
        if name == "Other desktop" {
            press(&[VK_LWIN, VK_CONTROL, key]);
        } else {
            press(&[VK_LWIN, key]);
        }
    }
    thread::sleep(Duration::from_millis(if way < QUICK { 560 } else { 2500 }));
    dice.wait(20);

    acts.push(Act { way, started: sys::now() });
    match name {
        "New window" => app.tell("open"),
        "Hidden window shows" => app.tell("show"),
        "Back from the taskbar" => app.tell("restore"),
        "Moves in from outside" => app.tell("in"),
        "Pop-up" => {
            app.tell("popup");
            dice.wait(80);
            app.tell("close");
            return app;
        }
        "Menu" => {
            app.tell("menu");
            dice.wait(80);
            app.tell("endmenu");
            return app;
        }
        "Shows for under 20 ms" => {
            app.tell("open");
            dice.wait(18);
            app.tell("close");
            return app;
        }
        "Program starts" => {
            app.end();
            app = App::start(path, is_elevated);
            app.tell("open");
        }
        "Alt+Tab" => {
            hold(VK_MENU, true);
            press(&[VK_TAB]);
            thread::sleep(Duration::from_millis(400));
            press(&[VK_ESCAPE]);
            hold(VK_MENU, false);
            has_window = false;
        }
        "Windows+Tab" => {
            press(&[VK_LWIN, VK_TAB]);
            thread::sleep(Duration::from_millis(700));
            press(&[VK_ESCAPE]);
            has_window = false;
        }
        "Preview on the taskbar" => {
            // The mouse rests on each of the last buttons, and each shows its windows.
            for step in 0..4 {
                for nudge in 0..3 {
                    point_at(74 * 1024 / 100 - step * 44 + nudge, 748);
                    thread::sleep(Duration::from_millis(20));
                }
                thread::sleep(Duration::from_millis(800));
            }
            point_at(512, 384);
            press(&[VK_ESCAPE]);
            has_window = false;
        }
        "Look at the desktop" => {
            press(&[VK_LWIN, VK_SHIFT, VK_M]);
            thread::sleep(Duration::from_millis(400));
        }
        _ => {
            press(&[VK_LWIN, VK_CONTROL, VK_LEFT]);
            thread::sleep(Duration::from_millis(600));
        }
    }
    if has_window {
        dice.wait(60);
        app.tell("nudge");
        dice.wait(30);
        app.tell("back");
        dice.wait(30);
        app.tell("front");
        dice.wait(60);
    }
    // It can go in several ways, and Windows draws each of them for a moment after it is gone.
    match dice.below(4) {
        0 if has_window => {
            app.tell("hide");
            thread::sleep(Duration::from_millis(560));
        }
        1 if has_window => {
            app.tell("minimize");
            thread::sleep(Duration::from_millis(560));
        }
        2 if way < QUICK => {
            app.end();
            return App::start(path, is_elevated);
        }
        _ => {}
    }
    app.tell("close");
    if name == "Other desktop" {
        press(&[VK_LWIN, VK_CONTROL, VK_RIGHT]);
        thread::sleep(Duration::from_millis(500));
        press(&[VK_LWIN, VK_CONTROL, VK_F4]);
        thread::sleep(Duration::from_millis(500));
    }
    app
}

/// All down in this order, and up again in the other.
fn press(keys: &[VIRTUAL_KEY]) {
    keys.iter().for_each(|key| hold(*key, true));
    keys.iter().rev().for_each(|key| hold(*key, false));
}

fn hold(key: VIRTUAL_KEY, is_down: bool) {
    let mut flags = if is_down { KEYBD_EVENT_FLAGS(0) } else { KEYEVENTF_KEYUP };
    if matches!(key, VK_LWIN | VK_LEFT | VK_RIGHT) {
        flags |= KEYEVENTF_EXTENDEDKEY;
    }
    // SAFETY: the input lives until Windows has read it.
    unsafe {
        let input = INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 {
                ki: KEYBDINPUT {
                    wVk: key,
                    wScan: MapVirtualKeyW(key.0.into(), MAPVK_VK_TO_VSC) as u16,
                    dwFlags: flags,
                    ..Default::default()
                },
            },
        };
        SendInput(&[input], size_of::<INPUT>() as i32);
    }
}

/// Moves the mouse as a hand does. The places are those of a screen of 1024 x 768, which GitHub's
/// machine has.
fn point_at(x: i32, y: i32) {
    // SAFETY: the input lives until Windows has read it.
    unsafe {
        let input = INPUT {
            r#type: INPUT_MOUSE,
            Anonymous: INPUT_0 {
                mi: MOUSEINPUT {
                    dx: x * 65_535 / 1024,
                    dy: y * 65_535 / 768,
                    dwFlags: MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE,
                    ..Default::default()
                },
            },
        };
        SendInput(&[input], size_of::<INPUT>() as i32);
    }
}

/// Takes away the picture and the icons of the desktop, which have colors like the app's.
fn plain_desktop() {
    // SAFETY: ordinary calls. The empty name lives as long as the program.
    unsafe {
        let _ = SystemParametersInfoW(
            SPI_SETDESKWALLPAPER,
            0,
            Some(w!("").0.cast_mut().cast()),
            SPIF_SENDCHANGE,
        );
        for parent in [w!("Progman"), w!("WorkerW")] {
            let mut last = None;
            while let Ok(window) = FindWindowExW(None, last, parent, None) {
                if let Ok(icons) = FindWindowExW(Some(window), None, w!("SHELLDLL_DefView"), None) {
                    let _ = ShowWindow(icons, SW_HIDE);
                }
                last = Some(window);
            }
        }
    }
}

/// Servers have them off, and people have them on.
fn turn_on_animations() {
    let mut minimize = ANIMATIONINFO { cbSize: size_of::<ANIMATIONINFO>() as u32, iMinAnimate: 1 };
    let size = minimize.cbSize;
    let on = Some(std::ptr::without_provenance_mut(1));
    // SAFETY: Windows reads the structure at once, and takes the 1 as a number.
    let results = unsafe {
        [
            SystemParametersInfoW(
                SPI_SETANIMATION,
                size,
                Some((&raw mut minimize).cast()),
                SPIF_SENDCHANGE,
            ),
            SystemParametersInfoW(SPI_SETUIEFFECTS, 0, on, SPIF_SENDCHANGE),
            SystemParametersInfoW(SPI_SETCLIENTAREAANIMATION, 0, on, SPIF_SENDCHANGE),
            SystemParametersInfoW(SPI_SETMENUANIMATION, 0, on, SPIF_SENDCHANGE),
        ]
    };
    println!("Animations turned on: {}", results.iter().all(|result| result.is_ok()));
}

/// An ordinary window that changes all the time, so that there is always a new picture.
fn backdrop() -> Result<()> {
    let name = w!("Backdrop");
    // SAFETY: ordinary calls about our own window.
    unsafe {
        sys::register(name, windows::Win32::Foundation::COLORREF(0x0050_5050), paint)?;
        let screen = sys::screen();
        let window = CreateWindowExW(
            Default::default(),
            name,
            w!("Something ordinary"),
            WS_OVERLAPPEDWINDOW | WS_VISIBLE,
            0,
            0,
            screen.right,
            screen.bottom - 60,
            None,
            None,
            None,
            None,
        )?;
        // This one stays while all others are minimized, and on every desktop.
        let ticker = CreateWindowExW(
            WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
            name,
            w!(""),
            WS_POPUP | WS_VISIBLE,
            screen.right - 40,
            screen.bottom - 100,
            40,
            40,
            None,
            None,
            None,
            None,
        )?;
        SetTimer(Some(window), 1, 10, None);
        SetTimer(Some(ticker), 1, 10, None);
        let mut message = MSG::default();
        while GetMessageW(&raw mut message, None, 0, 0).as_bool() {
            DispatchMessageW(&raw const message);
        }
    }
    Ok(())
}

unsafe extern "system" fn paint(window: HWND, message: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    // SAFETY: ordinary calls about our own window.
    unsafe {
        match message {
            WM_TIMER => {
                let _ = InvalidateRect(Some(window), None, false);
            }
            WM_PAINT => {
                let mut about = PAINTSTRUCT::default();
                let canvas = BeginPaint(window, &raw mut about);
                let mut bar = about.rcPaint;
                let shade = (sys::now() / 10_000 % 200) as u32 + 20;
                let brush = CreateSolidBrush(windows::Win32::Foundation::COLORREF(shade * 0x10101));
                (bar.top, bar.bottom) = (0, 40);
                FillRect(canvas, &raw const bar, brush);
                let _ = DeleteObject(brush.into());
                let _ = EndPaint(window, &raw const about);
            }
            _ => return DefWindowProcW(window, message, w, l),
        }
    }
    LRESULT(0)
}

/// Shows a small live picture of the app in a window of ours, as programs that replace the taskbar do.
fn draw_it_elsewhere() -> Result<()> {
    // SAFETY: ordinary calls. Only the thumbnail belongs to the window of the app.
    unsafe {
        let app = FindWindowW(w!("ChosenApp"), w!("Chosen app"))?;
        let ours = CreateWindowExW(
            WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
            w!("Backdrop"),
            w!(""),
            WS_POPUP | WS_VISIBLE,
            100,
            100,
            300,
            200,
            None,
            None,
            None,
            None,
        )?;
        let thumbnail = DwmRegisterThumbnail(ours, app)?;
        let look = DWM_THUMBNAIL_PROPERTIES {
            dwFlags: DWM_TNP_RECTDESTINATION | DWM_TNP_VISIBLE,
            rcDestination: RECT { left: 0, top: 0, right: 300, bottom: 200 },
            fVisible: true.into(),
            ..Default::default()
        };
        DwmUpdateThumbnailProperties(thumbnail, &raw const look)?;
        thread::sleep(Duration::from_secs(1));
        DwmUnregisterThumbnail(thumbnail)?;
        DestroyWindow(ours)
    }
}

/// Opens many windows for a while, to see what they cost the check.
pub fn crowd(number: usize) -> Result<()> {
    // SAFETY: ordinary calls about our own windows.
    unsafe {
        let name = w!("Crowd");
        sys::register(name, windows::Win32::Foundation::COLORREF(0), DefWindowProc)?;
        for i in 0..number {
            let style = WS_OVERLAPPEDWINDOW | WS_VISIBLE;
            let at = i as i32 % 300;
            let ex = WS_EX_NOACTIVATE;
            CreateWindowExW(ex, name, name, style, at, at, 200, 100, None, None, None, None)?;
        }
        println!("ready");
        let _ = GetSysColorBrush(COLOR_WINDOW);
        let mut message = MSG::default();
        while GetMessageW(&raw mut message, None, 0, 0).as_bool() {
            DispatchMessageW(&raw const message);
        }
    }
    Ok(())
}

#[allow(non_snake_case)]
unsafe extern "system" fn DefWindowProc(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    // SAFETY: we only pass on what Windows gave us.
    unsafe { DefWindowProcW(h, m, w, l) }
}

fn report(notes: &str, acts: &[Act], ended: i64, drawn: i64) -> bool {
    let mut pictures: Vec<Picture> = notes.lines().filter_map(Picture::from_line).collect();
    let after = pictures.split_off(pictures.partition_point(|picture| picture.got < ended));
    notes.lines().filter(|line| line.starts_with('V')).for_each(|line| println!("{}", &line[2..]));
    let started = acts[0].started;
    let seconds = (ended - started) as f64 / 1e6;
    println!("\n{} pictures in {seconds:.0} s, {} times", pictures.len(), acts.len());

    let strict = Rule::STRICT;
    let rest = |rest_ms| Rule { rest_ms, ..strict };
    let rules = [
        ("Only the check before the picture", Rule { waits: false, rest_ms: 0, ..strict }),
        ("The check after it, nothing else", Rule { told: false, rest_ms: 0, ..strict }),
        ("Also what Windows tells", rest(0)),
        ("Also 100 ms of rest", rest(100)),
        ("Also 200 ms of rest", rest(200)),
        ("Also 300 ms of rest", rest(300)),
        ("Also 400 ms of rest", rest(400)),
        ("Also 500 ms of rest (strict)", strict),
        ("Also 1000 ms of rest", rest(1000)),
        ("Strict, but without what Windows tells", Rule { told: false, ..strict }),
        ("Strict, but without the desktop's views", Rule { views: false, ..strict }),
    ];
    println!("\n| Rule | Pictures sent | of them with the app | in how many times |");
    println!("| --- | --- | --- | --- |");
    let which_act = |picture: &Picture| acts.partition_point(|act| act.started <= picture.got);
    let mut strict_passes = Vec::new();
    for (name, rule) in rules {
        let mut judge = Judge::new(rule);
        let passes: Vec<bool> = pictures.iter().map(|picture| judge.passes(picture)).collect();
        let leaks: Vec<&Picture> = pictures
            .iter()
            .zip(&passes)
            .filter(|(picture, passes)| **passes && picture.shows())
            .map(|(picture, _)| picture)
            .collect();
        let mut in_acts: Vec<usize> = leaks.iter().map(|picture| which_act(picture)).collect();
        in_acts.dedup();
        let sent = passes.iter().filter(|passes| **passes).count();
        println!("| {name} | {sent} | {} | {} |", leaks.len(), in_acts.len());
        let mut ways: BTreeMap<&str, usize> = BTreeMap::new();
        for act in &in_acts {
            *ways.entry(act.checked_sub(1).map_or("Start", |i| WAYS[acts[i].way])).or_default() +=
                1;
        }
        if !ways.is_empty() {
            println!("|   {ways:?} | | | |");
        }
        if name.ends_with("(strict)") {
            for leak in leaks.iter().take(5) {
                println!("|   {leak:?} | | | |");
            }
        }
        if name.ends_with("(strict)") {
            strict_passes = passes;
        }
    }

    println!(
        "\n| How it came | Times | Showed in a picture | Pictures were being sent just before |"
    );
    println!("| --- | --- | --- | --- |");
    for (way, name) in WAYS.iter().enumerate() {
        let (mut times, mut shown, mut open) = (0, 0, 0);
        for (i, act) in acts.iter().enumerate().filter(|(_, act)| act.way == way) {
            let end = acts.get(i + 1).map_or(ended, |next| next.started);
            let first = pictures.partition_point(|picture| picture.got < act.started);
            let last = pictures.partition_point(|picture| picture.got < end);
            times += 1;
            shown += usize::from(pictures[first..last].iter().any(|picture| picture.shows()));
            open += usize::from(first > 0 && strict_passes[first - 1]);
        }
        println!("| {name} | {times} | {shown} | {open} |");
    }

    let mut judge = Judge::new(strict);
    let leaks = pictures.iter().filter(|p| judge.passes(p) && p.shows()).map(|p| p.got);
    for leak in leaks.take(3) {
        println!(
            "\nAround the picture that got through at {leak}: window, view, told, shows, sent"
        );
        let mut before = None;
        for (p, passes) in pictures.iter().zip(&strict_passes) {
            let state = (p.window, p.view, p.told, p.shows(), passes);
            if (leak - 3_000_000..leak + 1_000_000).contains(&p.got) && before != Some(state) {
                println!("{} {state:?} {} {:?}", p.got, p.points, p.place);
                before = Some(state);
            }
        }
    }

    let (mut last_there, mut was_there) = (i64::MIN, false);
    let mut linger = Vec::new();
    for picture in &pictures {
        if picture.window || picture.view || picture.told || picture.unknown || was_there {
            last_there = picture.checked;
        }
        was_there = picture.window || picture.view;
        if !was_there && picture.shows() && last_there != i64::MIN {
            linger.push((picture.made - last_there).max(0));
        }
    }
    let sorted = |mut list: Vec<i64>| {
        list.sort_unstable();
        list
    };
    let linger = sorted(linger);
    println!(
        "\nPictures that still or already showed it though no window was there: {}. After the last \
         sign of it, in ms: middle {}, longest {}",
        linger.len(),
        at(&linger, 0.5) / 1000,
        at(&linger, 1.0) / 1000,
    );
    let clean: Vec<&Picture> = pictures.iter().filter(|p| p.unknown || p.told).collect();
    println!(
        "Windows told of the app in {} pictures, and of a window that nobody could place in {}",
        clean.iter().filter(|p| p.told).count(),
        clean.iter().filter(|p| p.unknown).count(),
    );
    for (name, times) in [
        ("From the screen to us", pictures.iter().map(|p| p.got - p.made).collect::<Vec<_>>()),
        (
            "The check, which the picture waits for",
            pictures.iter().map(|p| p.checked - p.got).collect(),
        ),
    ] {
        let times = sorted(times);
        println!(
            "{name}, in us: middle {}, 99 of 100 {}, 999 of 1000 {}, longest {}",
            at(&times, 0.5),
            at(&times, 0.99),
            at(&times, 0.999),
            at(&times, 1.0),
        );
    }

    let shown: Vec<&Picture> = pictures.iter().filter(|p| p.shows()).collect();
    let there: Vec<&&Picture> = shown.iter().filter(|p| p.window && !p.view).collect();
    println!(
        "\nCovering only the windows: the app showed in {} pictures. In {} its window was found and no \
         view of the desktop was open. In {} of those, part of it was outside of its windows",
        shown.len(),
        there.len(),
        there.iter().filter(|p| p.outside > 0).count(),
    );
    let mut judge = Judge::new(strict);
    let sent: Vec<&Picture> = after.iter().filter(|p| judge.passes(p) && p.got > drawn).collect();
    println!(
        "Another program draws the app: {} pictures sent, {} of them with the app",
        sent.len(),
        sent.iter().filter(|p| p.shows()).count(),
    );
    let mut judge = Judge::new(strict);
    !pictures.is_empty()
        && !shown.is_empty()
        && !pictures.iter().any(|picture| judge.passes(picture) && picture.shows())
}
