//! Shares a real window on Windows, with the real share part.
//!
//! GitHub's machines have no graphics card. With the feature `test_encoder`, Windows' own
//! encoder stands in for that of a card.

#![cfg(all(windows, feature = "test_encoder"))]

mod common;

use std::process::Command;
use std::ptr::{null, null_mut};
use std::sync::atomic::{AtomicBool, Ordering::Relaxed};
use std::sync::{Arc, Mutex, mpsc};
use std::thread;
use std::time::{Duration, Instant};

use livekit::track::VideoQuality;
use livekit::webrtc::prelude::{I420Buffer, VideoBuffer};
use serde_json::{Value, json};
use windows_sys::Win32::Foundation::{HWND, RECT};
use windows_sys::Win32::Graphics::Gdi::{
    CreateSolidBrush, DeleteObject, FillRect, GetDC, ReleaseDC,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    CURSOR_SHOWING, CURSORINFO, CreateWindowExW, DefWindowProcW, DispatchMessageW, FindWindowW,
    GetCursorInfo, GetMessageW, GetWindowRect, HWND_TOPMOST, MSG, PostMessageW, RegisterClassW,
    SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SWP_NOZORDER, SetCursorPos, SetWindowPos, WM_CLOSE,
    WNDCLASSW, WS_POPUP, WS_VISIBLE,
};
use windows_sys::w;

use common::{App, FIRST, NAME, SECOND, Viewer, limits, room, two_sizes};

/// The tests run side by side. One that counts the pictures of each second can't do so while another
/// one takes and reads a whole screen, which a machine without a card has hardly time for.
static BUSY: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

/// A window of one color, which the viewers know.
struct Window(isize);

impl Window {
    fn open() -> Self {
        let (tell, opened) = mpsc::channel();
        thread::spawn(move || {
            // SAFETY: the texts end with a zero, and the window stays on this thread.
            unsafe {
                let class = WNDCLASSW {
                    lpfnWndProc: Some(DefWindowProcW),
                    hInstance: GetModuleHandleW(null()),
                    // Its U is 40. Windows writes blue first.
                    hbrBackground: CreateSolidBrush(0x0000_c8c8),
                    lpszClassName: w!("Null9 test"),
                    ..WNDCLASSW::default()
                };
                // It fails for all but the first window, and does not matter then.
                RegisterClassW(&raw const class);
                let window = CreateWindowExW(
                    0,
                    class.lpszClassName,
                    w!("Null9 test"),
                    WS_POPUP | WS_VISIBLE,
                    50,
                    50,
                    640,
                    360,
                    null_mut(),
                    null_mut(),
                    class.hInstance,
                    null(),
                );
                tell.send(window as isize).unwrap();
                let mut message = MSG::default();
                while GetMessageW(&raw mut message, null_mut(), 0, 0) > 0 {
                    DispatchMessageW(&raw const message);
                }
            }
        });
        let window = opened.recv().unwrap();
        assert_ne!(window, 0);
        Self(window)
    }

    /// Moves it to where no other window of these tests is, above everything else.
    fn stand_alone(&self, (left, top): (i32, i32)) {
        let flags = SWP_NOSIZE | SWP_NOACTIVATE;
        // SAFETY: the window is open.
        let done = unsafe { SetWindowPos(self.0 as HWND, HWND_TOPMOST, left, top, 0, 0, flags) };
        assert_ne!(done, 0);
    }

    fn resize(&self, width: i32, height: i32) {
        let flags = SWP_NOMOVE | SWP_NOZORDER;
        // SAFETY: the window is open.
        let done = unsafe { SetWindowPos(self.0 as HWND, null_mut(), 0, 0, width, height, flags) };
        assert_ne!(done, 0);
    }

    /// Changes how bright it is 100 times in a second, until `stop`. Viewers still know it.
    fn flicker(&self, stop: Arc<AtomicBool>) -> thread::JoinHandle<()> {
        let window = self.0;
        thread::spawn(move || {
            let whole = RECT { left: 0, top: 0, right: 640, bottom: 360 };
            let mut turn = 0;
            while !stop.load(Relaxed) {
                turn += 1;
                let light = 195 + turn % 11;
                // SAFETY: the window is open, and what this makes it also gives back.
                unsafe {
                    let paper = GetDC(window as HWND);
                    let brush = CreateSolidBrush((light << 8) | light);
                    FillRect(paper, &raw const whole, brush);
                    DeleteObject(brush);
                    ReleaseDC(window as HWND, paper);
                }
                thread::sleep(Duration::from_millis(10));
            }
        })
    }

    /// Paints a part of it, and everything else blue.
    fn show_only(&self, part: RECT) {
        let whole = RECT { left: 0, top: 0, right: 640, bottom: 360 };
        // SAFETY: the window is open, and what this makes it also gives back.
        unsafe {
            let paper = GetDC(self.0 as HWND);
            for (place, color) in [(whole, 0x00c8_0000), (part, 0x0000_c8c8)] {
                let brush = CreateSolidBrush(color);
                FillRect(paper, &raw const place, brush);
                DeleteObject(brush);
            }
            ReleaseDC(self.0 as HWND, paper);
        }
    }

    fn close(&self) {
        // SAFETY: the window is open. Its own thread closes it.
        assert_ne!(unsafe { PostMessageW(self.0 as HWND, WM_CLOSE, 0, 0) }, 0);
    }
}

/// Runs the share part as the app does, which passes on nothing else of its environment.
fn run() -> App {
    App::run(&mut command())
}

fn command() -> Command {
    let root = std::env::var_os("SystemRoot").unwrap();
    let mut command = Command::new(env!("CARGO_BIN_EXE_null9-share"));
    command.env_clear().env("SystemRoot", root);
    command
}

fn start(window: &Window, encoder: &str) -> App {
    let mut app = run();
    app.say(start_with(json!({ "window": window.0 }), encoder));
    app
}

fn start_with(what: Value, encoder: &str) -> Value {
    json!({ "start": { "name": NAME, "cursor": false, "limits": limits(180),
        "what": what, "encoder": encoder, "may_zoom": true } })
}

#[test]
fn knows_which_encoders_work() {
    let mut app = run();
    app.write(json!("encoders"));
    app.expect(json!({ "is": "encoders", "work": ["card"], "newer": [], "zooms": true }));
    app.expect(json!({ "is": "done", "n": 1 }));
    app.expect(json!({ "is": "ended", "why": "stopped" }));
    app.end();
}

/// GitHub's machines have no speaker, so nothing here can hear a share.
#[tokio::test(flavor = "multi_thread")]
async fn takes_no_sound_of_a_window_that_belongs_to_the_app() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let window = Window::open();
    let mut app = run();
    let mut command = start_with(json!({ "window": window.0 }), "card");
    // The window is ours, and we started the share part as the app does.
    command["start"]["sound_without"] = json!(std::process::id());
    app.say(command);
    app.expect(json!({ "is": "no_sound", "why": "is_ours" }));
    app.expect(json!({ "is": "encoded_by", "encoder": "card" }));
    app.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
    app.join(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn shares_a_window_that_the_card_encodes() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let stranger = Viewer::join(&room, "stranger", &[(0, SECOND)]).await;
    let window = Window::open();
    // There is no NVIDIA card, so the next best has to do it.
    let mut app = start(&window, "nvenc");
    app.expect(json!({ "is": "encoded_by", "encoder": "card" }));
    app.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
    app.join(&room);
    app.wait(1).await;
    assert_eq!(watcher.packets().await, 0);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    // The card made it smaller.
    assert_eq!(friend.size.load(Relaxed), 180);
    // Nothing moves in the window. Whoever comes now needs a key frame.
    let late = Viewer::join(&room, "late", &[(0, FIRST)]).await;
    late.sees_more().await;
    // Much fewer than the 30 in a second that it could be.
    app.wait(1).await;
    let before = friend.right();
    app.wait(3).await;
    let count = friend.right() - before;
    assert!((15..=45).contains(&count), "{count} pictures in 3 seconds");

    let previews = app.look(1920, 1080).await;
    assert!(previews.len() >= 10, "{} in a second", previews.len());
    for preview in &previews {
        assert_eq!((preview.width, preview.height), (640, 360));
        // The window is yellow.
        assert_eq!(preview.color(), [200, 200, 0, 255]);
    }

    // The card draws what covers the share, and the app sees it too. The window has a U of 40.
    app.cover_with_picture([[0, 0, 255], [255, 0, 0]], (320, 180));
    app.wait(1).await;
    let (right, wrong) = (friend.right(), friend.wrong.load(Relaxed));
    let previews = app.look(1920, 1080).await;
    assert!(previews.len() >= 10, "{} in a second", previews.len());
    for preview in &previews {
        assert_eq!((preview.width, preview.height), (640, 360));
        let [red, green, blue, _] = preview.color();
        assert!(red > 245 && green < 10 && blue < 10, "{red} {green} {blue}");
    }
    assert_eq!(friend.right(), right);
    // The cover does not move, so it comes only 10 times in a second.
    assert!(friend.wrong.load(Relaxed) > wrong + 5);
    app.say(json!({ "cover": null }));
    friend.sees_more().await;

    app.say(json!({ "limit": limits(90) }));
    app.wait(2).await;
    friend.sees_more().await;
    assert_eq!(friend.size.load(Relaxed), 90);
    window.resize(480, 480);
    app.wait(3).await;
    friend.sees_more().await;
    assert_eq!(friend.size.load(Relaxed), 90);
    assert!(watcher.packets().await > 0);
    assert_eq!((watcher.right(), stranger.right()), (0, 0));

    window.close();
    app.expect(json!({ "is": "ended", "why": "capture_ended" }));
    app.end();
    friend.sees_it_leave().await;
}

/// A game can fill the memory of the graphics card. The picture stops while the share is covered, and
/// must come back afterwards.
#[tokio::test(flavor = "multi_thread")]
async fn goes_on_after_a_cover_that_the_card_can_not_draw() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let window = Window::open();
    let mut app = App::run(command().env("DRAWS_NO_COVER", "1"));
    app.say(start_with(json!({ "window": window.0 }), "card"));
    app.expect(json!({ "is": "encoded_by", "encoder": "card" }));
    app.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
    app.join(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    app.cover_with_picture([[0, 0, 255], [255, 0, 0]], (320, 180));
    // What was sent before can still be on its way.
    app.wait(1).await;
    let seen = || (friend.right(), friend.wrong.load(Relaxed));
    let before = seen();
    // Longer than the capture may fail before the share ends.
    app.wait(5).await;
    assert_eq!(seen(), before);
    app.say(json!({ "cover": null }));
    friend.sees_more().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn shows_a_moving_window_without_pauses() {
    let _alone = BUSY.lock().await;
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let window = Window::open();
    let stop = Arc::new(AtomicBool::new(false));
    let flickers = window.flicker(stop.clone());
    let mut app = run();
    let mut command = start_with(json!({ "window": window.0 }), "card");
    command["start"]["limits"] = json!({ "frame_rate": 60, "height": 360, "kbps": 8000 });
    app.say(command);
    app.expect(json!({ "is": "encoded_by", "encoder": "card" }));
    app.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
    app.join(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    let mut counts = vec![];
    for _ in 0..8 {
        let before = friend.right();
        app.wait(1).await;
        counts.push(friend.right() - before);
    }
    stop.store(true, Relaxed);
    flickers.join().unwrap();
    println!("pictures in each second: {counts:?}");
    // GitHub's machine has other work too. Without a pause, it gets close to 60.
    assert!(counts.iter().sum::<u32>() > 8 * 45, "{counts:?}");
}

/// As for viewers with a slow connection.
#[tokio::test(flavor = "multi_thread")]
async fn shares_a_window_in_two_sizes() {
    let room = room();
    let stranger = Viewer::join(&room, "stranger", &[(0, SECOND)]).await;
    let viewers = [
        Viewer::join(&room, "a", &[(0, FIRST)]).await,
        Viewer::join(&room, "b", &[(0, FIRST)]).await,
    ];
    let window = Window::open();
    let stop = Arc::new(AtomicBool::new(false));
    let flickers = window.flicker(stop.clone());
    let mut app = run();
    let mut command = start_with(json!({ "window": window.0 }), "card");
    command["start"]["limits"] = two_sizes();
    app.say(command);
    app.expect(json!({ "is": "encoded_by", "encoder": "card" }));
    app.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
    app.join(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    for (viewer, (quality, height)) in
        viewers.iter().zip([(VideoQuality::High, 360), (VideoQuality::Low, 180)])
    {
        viewer.sees_more().await;
        viewer.wants(quality, height).await;
    }
    let before = viewers.each_ref().map(Viewer::right);
    app.wait(3).await;
    for (viewer, before) in viewers.iter().zip(before) {
        let count = viewer.right() - before;
        assert!(count > 60, "{count} of 90 pictures with {} lines", viewer.size.load(Relaxed));
    }

    // Once nothing moves, both get fewer, and both sizes go on.
    stop.store(true, Relaxed);
    flickers.join().unwrap();
    app.wait(2).await;
    let before = viewers.each_ref().map(Viewer::right);
    app.wait(21).await;
    for (viewer, (before, height)) in viewers.iter().zip(before.into_iter().zip([360, 180])) {
        let count = viewer.right() - before;
        assert!((105..=300).contains(&count), "{count} pictures in 21 seconds");
        assert_eq!(viewer.size.load(Relaxed), height);
    }

    // Both show the cover, and nothing else. The window has a U of 40.
    app.cover_with_picture([[0, 0, 255], [255, 0, 0]], (320, 180));
    app.wait(1).await;
    let seen = || viewers.each_ref().map(|viewer| (viewer.right(), viewer.wrong.load(Relaxed)));
    let before = seen();
    app.wait(1).await;
    for (before, after) in before.into_iter().zip(seen()) {
        assert_eq!(after.0, before.0);
        assert!(after.1 > before.1 + 5);
    }
    app.say(json!({ "cover": null }));
    for (viewer, height) in viewers.iter().zip([360, 180]) {
        viewer.sees_more().await;
        assert_eq!(viewer.size.load(Relaxed), height);
    }
    assert_eq!(stranger.right(), 0);
}

/// Zooming shows the part around the mouse, in the picture and in the preview.
#[tokio::test(flavor = "multi_thread")]
async fn enlarges_the_part_around_the_mouse() {
    let room = room();
    // How bright the four corners are, for each picture.
    let corners = Arc::new(Mutex::new([0; 4]));
    let keeps = corners.clone();
    let look = move |picture: &I420Buffer| {
        let (width, height) = (picture.width(), picture.height());
        let (y, _, _) = picture.data();
        let at = |x: u32, line: u32| y[(line * picture.strides().0 + x) as usize];
        let (right, bottom) = (width - 9, height - 9);
        *keeps.lock().unwrap() = [at(8, 8), at(right, 8), at(8, bottom), at(right, bottom)];
    };
    let _friend = Viewer::join_and_look(&room, "friend", &[(0, FIRST)], look).await;
    let window = Window::open();
    // Three quarters across and one quarter down. GitHub's machine may have no mouse, and then it is
    // the middle.
    let mut mouse = CURSORINFO { cbSize: size_of::<CURSORINFO>() as u32, ..CURSORINFO::default() };
    // SAFETY: it knows its size.
    let is_there = unsafe {
        SetCursorPos(50 + 480, 50 + 90);
        GetCursorInfo(&raw mut mouse) != 0 && mouse.flags == CURSOR_SHOWING
    };
    println!("there is a mouse: {is_there}");
    let (left, top) = if is_there { (240, 45) } else { (160, 90) };
    window.show_only(RECT { left, top, right: left + 320, bottom: top + 180 });

    let mut app = start(&window, "card");
    app.expect(json!({ "is": "encoded_by", "encoder": "card" }));
    app.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
    app.join(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    app.wait(2).await;
    let yellow = [200, 200, 0, 255];
    for is_zoomed in [false, true, false] {
        app.say(json!({ "zoom": is_zoomed }));
        app.wait(1).await;
        // Nothing moves in the window, but viewers must see it at once.
        let now = *corners.lock().unwrap();
        assert!(now.iter().all(|light| (*light > 120) == is_zoomed), "{is_zoomed}: {now:?}");
        let previews = app.look(640, 360).await;
        assert!(previews.len() >= 10, "{} in a second", previews.len());
        for preview in previews.iter().skip(1) {
            assert_eq!((preview.width, preview.height), (640, 360));
            let color = preview.color();
            let is_yellow = color.iter().zip(yellow).all(|(one, other)| one.abs_diff(other) < 3);
            assert_eq!(is_yellow, is_zoomed, "{color:?}");
        }
    }

    // The cover is shown whole, and the zoom goes on behind it.
    app.say(json!({ "zoom": true }));
    app.cover_with_picture([[0, 0, 255], [255, 0, 0]], (320, 180));
    app.wait(1).await;
    for preview in app.look(640, 360).await.iter().skip(1) {
        let [red, green, blue, _] = preview.color();
        assert!(red > 245 && green < 10 && blue < 10, "{red} {green} {blue}");
    }
    app.say(json!({ "cover": null }));
    app.wait(1).await;
    assert!(corners.lock().unwrap().iter().all(|light| *light > 120));
}

#[tokio::test(flavor = "multi_thread")]
async fn shares_only_a_part_of_a_screen() {
    let _alone = BUSY.lock().await;
    for encoder in ["card", "processor"] {
        let room = room();
        // The darkest dot of each picture. Inside the frame it is yellow, and around it blue.
        let darkest = Arc::new(Mutex::new(vec![]));
        let keeps = darkest.clone();
        let look = move |picture: &I420Buffer| {
            let least = *picture.data().0.iter().min().unwrap();
            // The media library sends empty pictures until it gets one.
            if least > 0 {
                keeps.lock().unwrap().push(least);
            }
        };
        let friend = Viewer::join_and_look(&room, "friend", &[(0, FIRST)], look).await;
        let (left, top) = (50, 410);
        let window = Window::open();
        window.stand_alone((left, top));
        let mut app = run();
        let mut command = start_with(json!({ "screen": 0 }), encoder);
        command["start"]["in_part"] = json!(true);
        app.say(command);
        while app.reports.is_empty() {
            assert!(app.read(Instant::now() + Duration::from_secs(5)));
        }
        let chosen = app.reports.pop_front().unwrap();
        assert_eq!(chosen["is"], "chosen");
        let of = json!([chosen["width"], chosen["height"]]);
        app.say(json!({ "look": true }));
        let previews = app.look(1920, 1080).await;
        assert!(!previews.is_empty() && previews.len() < 4, "{}", previews.len());
        app.say(json!({ "look": false }));
        // The first picture says how it is encoded, and there is none before the frame.
        assert!(app.reports.is_empty(), "{encoder}: {:?}", app.reports);

        for (turn, (across, down)) in [(160, 90), (40, 30)].into_iter().enumerate() {
            let (right, bottom) = (across + 320, down + 180);
            window.show_only(RECT { left: across, top: down, right, bottom });
            app.wait(1).await;
            app.say(json!({ "area": { "left": left + across, "top": top + down,
                "width": 320, "height": 180, "of": of } }));
            if turn == 0 {
                // As the app does. What is encoded decides what the connection takes.
                if encoder == "card" {
                    app.expect(json!({ "is": "encoded_by", "encoder": "card" }));
                }
                app.join(&room);
                app.say(json!({ "use": { "slot": 0 } }));
            }
            app.say(json!({ "cover": null }));
            friend.sees_more().await;
            app.wait(1).await;
            let all = std::mem::take(&mut *darkest.lock().unwrap());
            assert!(all.len() > 3 && all.iter().all(|light| *light > 120), "{encoder}: {all:?}");
            // SAFETY: the name ends with a zero, and there is room for the place.
            let (line, place) = unsafe {
                let mut place = RECT::default();
                let line = FindWindowW(w!("Null9PartLine"), null());
                GetWindowRect(line, &raw mut place);
                (line, place)
            };
            assert!(!line.is_null() && place.right > place.left, "there is no line");
            // A bright cover, so that it is no dark dot either.
            app.say(json!({ "cover": { "color": [255, 255, 255] } }));
            app.wait(1).await;
            darkest.lock().unwrap().clear();
        }
        app.write(json!("stop"));
        app.end();
        window.close();
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn shares_a_window_without_a_card() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let window = Window::open();
    let mut app = start(&window, "processor");
    app.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
    app.join(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    assert_eq!(friend.size.load(Relaxed), 180);
    assert_eq!(watcher.right(), 0);
    let previews = app.look(1920, 1080).await;
    assert!(previews.len() >= 10, "{} in a second", previews.len());
    assert!(previews.iter().all(|one| (one.width, one.height) == (640, 360)));
}

#[test]
fn shares_a_screen() {
    let mut app = run();
    app.say(start_with(json!({ "screen": 0 }), "automatic"));
    app.expect(json!({ "is": "encoded_by", "encoder": "card" }));
    // It can be there already, from before the program confirmed the start.
    if app.reports.is_empty() {
        assert!(app.read(Instant::now() + Duration::from_secs(5)));
    }
    assert_eq!(app.reports[0]["is"], "chosen");
}

#[test]
fn says_when_it_can_not_capture() {
    let mut app = run();
    app.say(start_with(json!({ "window": 1 }), "automatic"));
    app.expect(json!({ "is": "ended", "why": "cannot_capture" }));
}
