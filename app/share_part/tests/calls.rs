//! Runs the share part against a real media server, with real packets.

// On Windows it only takes streams, and tests/obs.rs has calls with those.
#![cfg(target_os = "linux")]

mod common;

use std::io::{self, Read, Write};
use std::net::{Shutdown, TcpListener, TcpStream};
use std::os::unix::process::CommandExt;
use std::process::{Child, Command};
use std::sync::atomic::Ordering::Relaxed;
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use livekit_token::VideoGrants;
use serde_json::json;
use tokio::time::sleep;

use common::{
    App, FIRST, NAME, SECOND, TRACK, Viewer, counts, hex, limits, room, server, share_token,
    to_server, token,
};

#[tokio::test(flavor = "multi_thread")]
async fn sends_nothing_without_a_key() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    let mut app = App::connect(&room);
    app.wait(3).await;
    assert_eq!(watcher.packets().await, 0);
    // A slot that has no key is no better.
    app.say(json!({ "use": { "slot": 5 } }));
    app.expect(json!({ "is": "ended", "why": "not_encrypted" }));
    assert_eq!(watcher.packets().await, 0);
    assert_eq!((watcher.right(), watcher.wrong.load(Relaxed)), (0, 0));
}

#[tokio::test(flavor = "multi_thread")]
async fn only_those_with_the_key_see_the_share() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let stranger = Viewer::join(&room, "stranger", &[(0, SECOND)]).await;
    let mut app = App::connect(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    app.wait(2).await;
    assert!(watcher.packets().await > 0);
    assert_eq!((watcher.right(), stranger.right()), (0, 0));
    // Smaller than what was captured, as the app asked.
    assert_eq!(friend.size.load(Relaxed), 180);
    app.say(json!({ "limit": limits(90) }));
    app.wait(1).await;
    friend.sees_more().await;
    // The encoder may cut a few lines off, to get a size that it likes.
    let lines = friend.size.load(Relaxed);
    assert!((80..=90).contains(&lines), "{lines}");

    app.say(json!("stop"));
    app.expect(json!({ "is": "ended", "why": "stopped" }));
    assert!(app.end() < Duration::from_secs(1));
    friend.sees_it_leave().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn goes_on_with_a_new_key_and_locks_out_the_old_one() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST), (1, SECOND)]).await;
    let removed = Viewer::join(&room, "removed", &[(0, FIRST)]).await;
    let mut app = App::connect(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    removed.sees_more().await;

    app.say(json!({ "key": { "slot": 1, "key": hex(SECOND) } }));
    app.say(json!({ "use": { "slot": 1 } }));
    app.say(json!({ "forget": { "slot": 0 } }));
    // What was on its way may still arrive.
    app.wait(1).await;
    let seen = removed.right();
    friend.sees_more().await;
    app.wait(2).await;
    assert_eq!(removed.right(), seen);

    // Slot 0 again, now with a key that nobody else has.
    let keys = friend.keys.as_ref().unwrap();
    app.say(json!({ "use": { "slot": 0 } }));
    app.wait(1).await;
    let seen = friend.right();
    app.wait(2).await;
    assert_eq!(friend.right(), seen);
    app.say(json!({ "key": { "slot": 0, "key": hex([3; 32]) } }));
    keys.set_key(&NAME.to_string().into(), 0, [3; 32].to_vec());
    friend.sees_more().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn stops_while_the_app_has_no_group() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::connect(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;

    app.say(json!({ "use": { "slot": null } }));
    app.wait(1).await;
    let (seen, packets) = (friend.right(), friend.packets().await);
    app.wait(3).await;
    assert_eq!((friend.right(), friend.packets().await), (seen, packets));

    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn connects_again_and_checks_everything_again() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::connect(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;

    app.say(to_server(share_token(&room)));
    app.expect(json!({ "is": "connected" }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    assert_eq!(watcher.right(), 0);

    // It says so when there is no way in, and can try again.
    app.say(to_server("wrong"));
    app.expect(json!({ "is": "lost" }));
    friend.sees_it_leave().await;
    app.say(to_server(share_token(&room)));
    app.expect(json!({ "is": "connected" }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
}

fn names(viewer: &Viewer) -> Vec<String> {
    viewer.tracks().into_iter().map(|(_, name)| name).collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn only_those_with_the_key_see_what_a_graphics_card_encoded() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let stranger = Viewer::join(&room, "stranger", &[(0, SECOND)]).await;
    let mut app = App::connect_with_card(&room, 600);
    app.wait(1).await;
    assert_eq!(watcher.packets().await, 0);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    app.wait(2).await;
    assert!(watcher.packets().await > 0);
    assert_eq!((watcher.right(), stranger.right()), (0, 0));
    // It is not encoded again.
    assert_eq!(friend.size.load(Relaxed), 360);
    // By itself, the card would make the next key frame after 20 seconds.
    let late = Viewer::join(&room, "late", &[(0, FIRST)]).await;
    late.sees_more().await;

    // The same goes after a pause.
    app.say(json!({ "use": { "slot": null } }));
    app.wait(1).await;
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn only_those_with_the_key_see_av1() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let stranger = Viewer::join(&room, "stranger", &[(0, SECOND)]).await;
    let mut app = App::connect_as(&room, "av1");
    app.wait(1).await;
    assert_eq!(watcher.packets().await, 0);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    let late = Viewer::join(&room, "late", &[(0, FIRST)]).await;
    late.sees_more().await;
    app.wait(2).await;
    assert!(watcher.packets().await > 0);
    assert_eq!((watcher.right(), stranger.right()), (0, 0));
    assert_eq!((watcher.wrong.load(Relaxed), stranger.wrong.load(Relaxed)), (0, 0));
    assert_eq!(friend.size.load(Relaxed), 360);
}

#[tokio::test(flavor = "multi_thread")]
async fn stays_encrypted_when_the_format_changes() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::connect_as(&room, "av1");
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;

    // H.264 goes without a name.
    for format in ["h265", "h264", "av1"] {
        app.say(json!({ "format": format }));
        app.expect(match format {
            "h264" => json!({ "is": "encoded_by", "encoder": "nvenc" }),
            _ => json!({ "is": "encoded_by", "encoder": "nvenc", "format": format }),
        });
        app.expect(json!({ "is": "lost" }));
        friend.sees_it_leave().await;
        app.say(json!({ "use": { "slot": null } }));
        app.say(to_server(share_token(&room)));
        app.expect(json!({ "is": "connected" }));
        app.wait(1).await;
        // The new connection begins without a key, and with nothing sent.
        assert_eq!(watcher.packets().await, 0, "{format}");
        app.say(json!({ "use": { "slot": 0 } }));
        app.expect(json!({ "is": "encrypted" }));
        app.wait(1).await;
        // The media library here has no decoder for H.265, so nobody here can ask for it.
        if format != "h265" {
            assert!(watcher.packets().await > 0, "{format}");
            friend.sees_more().await;
        }
        assert_eq!(watcher.right(), 0, "{format}");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn says_how_sending_av1_goes() {
    says_how_sending_goes(Some("av1"), "AV1").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn says_how_sending_h265_goes() {
    says_how_sending_goes(Some("h265"), "H265").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn says_how_sending_from_the_processor_goes() {
    says_how_sending_goes(None, "VP8").await;
}

/// Only while the app asks, and while pictures go out.
async fn says_how_sending_goes(format: Option<&str>, codec: &str) {
    let room = room();
    let _friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = match format {
        Some(format) => App::connect_as(&room, format),
        None => App::connect(&room),
    };
    app.say(json!({ "measure": true }));
    // Nothing goes out without a key.
    assert!(counts(&mut app, 2).await.is_empty());
    app.say(json!({ "measure": false }));
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    app.say(json!({ "measure": true }));
    let all = counts(&mut app, 6).await;
    assert!((4..=7).contains(&all.len()), "{all:?}");
    let (first, last) = (&all[1], all.last().unwrap());
    assert_eq!((&last["codec"], &last["stream"]), (&json!(codec), &first["stream"]), "{all:?}");
    let more = |name: &str| last[name].as_u64().unwrap() - first[name].as_u64().unwrap();
    assert!(more("bytes") > 0, "{all:?}");
    // Nobody here can ask for H.265, so the media server does not either.
    if format != Some("h265") {
        let frames = more("frames") / (all.len() as u64 - 2);
        assert!((24..=36).contains(&frames), "{frames} in a second: {all:?}");
        assert!(last["lost"].is_number() && last["round_trip"].is_number(), "{all:?}");
    }
    assert_eq!(last["goal_kbps"].is_number(), format.is_some(), "{all:?}");
    assert_eq!(last["most_kbps"], 2000);

    app.say(json!({ "measure": false }));
    assert!(counts(&mut app, 2).await.is_empty());
    app.say(json!({ "measure": true }));
    app.say(json!({ "use": { "slot": null } }));
    // One can have been on its way.
    assert!(counts(&mut app, 3).await.len() <= 1);
}

#[tokio::test(flavor = "multi_thread")]
async fn loses_nothing_when_a_graphics_card_gives_two_at_once() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::start_with(|part| part.env("ENCODED_FOR", "600").env("IN_PAIRS", "1"));
    app.join_with_card(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    let before = friend.right();
    app.wait(5).await;
    let count = friend.right() - before;
    // 30 in a second. With every lost one, the viewer waits for the next key frame.
    assert!(count > 125, "{count} of 150 pictures");
}

#[tokio::test(flavor = "multi_thread")]
async fn goes_on_encrypted_when_the_graphics_card_fails() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::connect_with_card(&room, 8);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;

    app.expect(json!({ "is": "encoded_by", "encoder": "processor" }));
    app.expect(json!({ "is": "lost" }));
    friend.sees_it_leave().await;
    app.say(to_server(share_token(&room)));
    app.expect(json!({ "is": "connected" }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    // Now the media library encodes it, and makes it smaller.
    assert_eq!(friend.size.load(Relaxed), 180);
    assert_eq!((watcher.right(), friend.wrong.load(Relaxed)), (0, 0));
}

#[tokio::test(flavor = "multi_thread")]
async fn closes_a_connection_in_good_order_when_it_is_replaced_early() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::connect(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));

    let slow = SlowServer::start();
    app.say(json!({ "connect":
        { "address": slow.address, "token": share_token(&room), "track": TRACK } }));
    slow.wait_until(|slow| slow.is_asked).await;
    app.say(to_server(share_token(&room)));
    app.expect(json!({ "is": "connected" }));
    app.expect(json!({ "is": "encrypted" }));
    assert!(!slow.state.lock().unwrap().is_left, "it was dropped half open");
    slow.state.lock().unwrap().may_answer = true;
    slow.wait_until(|slow| slow.is_left).await;
    // And that does the new one no harm.
    app.wait(2).await;
    friend.sees_more().await;
    assert!(app.reports.is_empty(), "{:?}", app.reports);
}

/// Stands before the media server, and keeps its answers back until told otherwise.
struct SlowServer {
    address: String,
    state: Arc<Mutex<Slow>>,
}

#[derive(Default)]
struct Slow {
    is_asked: bool,
    may_answer: bool,
    is_left: bool,
}

impl SlowServer {
    /// For one connection.
    fn start() -> Self {
        let door = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = format!("ws://{}", door.local_addr().unwrap());
        let state = Arc::new(Mutex::new(Slow::default()));
        let seen = state.clone();
        thread::spawn(move || {
            let mut part = door.accept().unwrap().0;
            let mut real = TcpStream::connect(server().strip_prefix("ws://").unwrap()).unwrap();
            let (mut to_part, mut from_real) =
                (part.try_clone().unwrap(), real.try_clone().unwrap());
            let answers = seen.clone();
            thread::spawn(move || {
                while !answers.lock().unwrap().may_answer {
                    thread::sleep(Duration::from_millis(10));
                }
                let _ = io::copy(&mut from_real, &mut to_part);
                let _ = to_part.shutdown(Shutdown::Write);
            });
            let mut bytes = [0; 4096];
            while let Ok(count @ 1..) = part.read(&mut bytes) {
                seen.lock().unwrap().is_asked = true;
                let _ = real.write_all(&bytes[..count]);
            }
            seen.lock().unwrap().is_left = true;
        });
        Self { address, state }
    }

    async fn wait_until(&self, is_so: fn(&Slow) -> bool) {
        let start = Instant::now();
        while !is_so(&self.state.lock().unwrap()) {
            assert!(start.elapsed() < Duration::from_secs(10), "it did not happen");
            sleep(Duration::from_millis(10)).await;
        }
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn gives_the_picture_the_name_of_its_keys() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::connect(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    assert_eq!(names(&friend), [TRACK]);

    // The app goes on with another group.
    app.say(json!({ "use": { "slot": null } }));
    app.say(json!({
        "connect": { "address": server(), "token": share_token(&room), "track": "watch:next" }
    }));
    app.expect(json!({ "is": "connected" }));
    app.wait(1).await;
    assert_eq!(names(&friend), ["watch:next"]);
    let seen = friend.right();
    app.wait(1).await;
    assert_eq!(friend.right(), seen);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn ends_when_the_app_dies_or_freezes() {
    for freezes in [false, true] {
        let room = room();
        let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
        let mut app = App::connect(&room);
        app.say(json!({ "use": { "slot": 0 } }));
        app.expect(json!({ "is": "encrypted" }));
        friend.sees_more().await;
        if !freezes {
            app.to_part = None;
        }
        let took = app.end();
        assert!(took < Duration::from_secs(if freezes { 6 } else { 2 }), "{took:?}");
        friend.sees_it_leave().await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn ends_when_the_desktop_ends_the_capture() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::start_with(|command| command.env("ENDS_AFTER", "3"));
    app.choose();
    app.say(to_server(share_token(&room)));
    app.expect(json!({ "is": "connected" }));
    app.expect(json!({ "is": "ended", "why": "capture_ended" }));
    friend.sees_it_leave().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn refuses_a_place_under_another_name() {
    let room = room();
    let mut app = App::start();
    let other = token(&room, "someone:else:share", VideoGrants::default());
    app.say(to_server(other));
    app.expect(json!({ "is": "ended", "why": "not_encrypted" }));
}

#[test]
fn stops_at_what_it_does_not_understand() {
    // Out of order: nothing was started, and nothing was chosen.
    for command in [json!("dance"), json!({ "use": { "slot": 0 } }), json!({ "limit": limits(90) })]
    {
        let mut app = App::start_with(|command| command);
        app.write(command);
        app.expect(json!({ "is": "ended", "why": "not_understood" }));
        app.end();
    }
}

/// Most systems start programs without memory dumps, and then a test shows nothing.
fn allow_dumps(command: &mut Command) -> &mut Command {
    let all = libc::rlimit { rlim_cur: libc::RLIM_INFINITY, rlim_max: libc::RLIM_INFINITY };
    // SAFETY: it only calls the system, and touches no memory that others use.
    unsafe {
        command.pre_exec(move || match libc::setrlimit(libc::RLIMIT_CORE, &all) {
            0 => Ok(()),
            _ => Err(std::io::Error::last_os_error()),
        })
    }
}

/// Whether the system would write its memory to disk after a crash.
fn may_dump(part: &Child) -> bool {
    let limits = std::fs::read_to_string(format!("/proc/{}/limits", part.id())).unwrap();
    let cores = limits.lines().find(|line| line.starts_with("Max core file size")).unwrap();
    cores.split_whitespace().nth(4) != Some("0")
}

#[test]
fn takes_no_key_or_token_before_the_person_has_chosen() {
    let start = json!({ "start": { "name": NAME, "cursor": true, "limits": limits(180) } });
    for command in [
        json!({ "key": { "slot": 0, "key": hex(FIRST) } }),
        json!({ "connect": { "address": "ws://127.0.0.1:1", "token": "token", "track": TRACK } }),
    ] {
        let mut app = App::start_with(|command| command.env("CHOSEN_AFTER", "60"));
        app.say(start.clone());
        app.write(command);
        app.expect(json!({ "is": "ended", "why": "not_understood" }));
        app.end();
    }
}

#[test]
fn hides_its_memory_once_the_person_has_chosen() {
    let mut app = App::start_with(allow_dumps);
    assert!(may_dump(&app.part));
    app.choose();
    assert!(!may_dump(&app.part));
}

#[tokio::test(flavor = "multi_thread")]
async fn shows_no_key_or_token_to_other_programs() {
    let room = room();
    // Even when someone asks the kit to print everything.
    let mut app = App::start_with(|command| allow_dumps(command).env("RUST_LOG", "trace"));
    app.choose();
    let token = share_token(&room);
    app.say(json!({ "key": { "slot": 0, "key": hex(FIRST) } }));
    app.say(to_server(&token));
    app.expect(json!({ "is": "connected" }));
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));

    let part = format!("/proc/{}", app.part.id());
    let mut visible = app.everything.join("\n").into_bytes();
    // The system lets only an administrator look at these now, as the tests may be.
    for file in ["cmdline", "environ"] {
        visible.extend(std::fs::read(format!("{part}/{file}")).unwrap_or_default());
    }
    for file in std::fs::read_dir(format!("{part}/fd")).into_iter().flatten().flatten() {
        let target = std::fs::read_link(file.path()).unwrap_or_default();
        if target.is_file() {
            visible.extend(std::fs::read(target).unwrap_or_default());
        }
    }
    let visible = String::from_utf8_lossy(&visible);
    assert!(!visible.contains(&hex(FIRST)) && !visible.contains(&token));

    // No memory dump, and no reading of its memory by other programs of the same person.
    assert!(!may_dump(&app.part));
    let owner = std::os::unix::fs::MetadataExt::uid(&std::fs::metadata(part + "/mem").unwrap());
    assert_eq!(owner, 0);
}

/// Nobody else is in the call, and there is not even a connection.
#[tokio::test(flavor = "multi_thread")]
async fn shows_the_app_what_it_captures_when_asked() {
    let mut app = App::start();
    app.wait(1).await;
    assert_eq!(app.previews.try_iter().count(), 0);
    let previews = app.look(320, 1080).await;
    assert!((20..=33).contains(&previews.len()), "{} in a second", previews.len());
    for preview in &previews {
        assert_eq!((preview.width, preview.height), (320, 180));
        // The made-up picture is green and yellow.
        let [_, _, blue, opaque] = preview.color();
        assert_eq!(opaque, 255);
        assert!(blue < 90, "{blue}");
    }
    app.wait(1).await;
    assert_eq!(app.previews.try_iter().count(), 0);
}

#[tokio::test(flavor = "multi_thread")]
async fn shows_the_app_what_a_graphics_card_encodes() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::connect_with_card(&room, 600);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    assert!(app.look(320, 1080).await.len() >= 5);
    friend.sees_more().await;
}

/// The app draws the words of a pause card into a picture. The person sees what viewers see.
#[tokio::test(flavor = "multi_thread")]
async fn covers_the_share_with_a_picture_of_the_app() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::connect(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    // As large as it can be. It fills the made-up screen, which has the same shape.
    app.cover_with_picture([[0, 0, 255], [255, 0, 0]], (1920, 1080));
    // What was sent before can still be on its way.
    app.wait(1).await;
    let (right, wrong) = (friend.right(), friend.wrong.load(Relaxed));
    let previews = app.look(320, 180).await;
    assert!(previews.len() >= 20, "{} in a second", previews.len());
    for preview in previews {
        let [red, green, blue, _] = preview.color();
        assert!(red > 245 && green < 10 && blue < 10, "{red} {green} {blue}");
    }
    assert_eq!(friend.right(), right);
    assert!(friend.wrong.load(Relaxed) > wrong + 20);
    app.say(json!({ "cover": null }));
    friend.sees_more().await;
}

/// Previews are more than fits in the pipe, and the others in the call must not wait for them.
#[tokio::test(flavor = "multi_thread")]
async fn a_slow_app_does_not_hold_up_the_share() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::connect(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    app.say(json!({ "preview": { "width": 960, "height": 540 } }));
    app.is_frozen.store(true, Relaxed);
    for _ in 0..2 {
        sleep(Duration::from_secs(1)).await;
        app.write(json!("alive"));
        friend.sees_more().await;
    }
    app.is_frozen.store(false, Relaxed);
    app.say(json!("alive"));
}

/// A preview fills the pipe, so the share part waits in the middle of it when the app freezes.
#[tokio::test(flavor = "multi_thread")]
async fn ends_when_the_app_freezes_during_a_preview() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::connect(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    app.say(json!({ "preview": { "width": 960, "height": 540 } }));
    app.is_frozen.store(true, Relaxed);
    sleep(Duration::from_millis(500)).await;
    // The last that it hears. The answer has to wait for the preview.
    app.write(json!("alive"));
    let took = app.end();
    assert!(took < Duration::from_secs(7), "{took:?}");
    friend.sees_it_leave().await;
}
