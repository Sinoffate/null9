//! Runs the share part against a real media server, with real packets.
//!
//! `LIVEKIT_SERVER` names the server program. Without it, the one on the path is used.

use std::collections::VecDeque;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::process::CommandExt;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::atomic::{AtomicU16, AtomicU32, Ordering::Relaxed};
use std::sync::{Arc, OnceLock, mpsc};
use std::thread;
use std::time::{Duration, Instant};

use futures_util::StreamExt;
use livekit::e2ee::key_provider::{KeyDerivationAlgorithm, KeyProvider, KeyProviderOptions};
use livekit::e2ee::{E2eeOptions, EncryptionType};
use livekit::prelude::*;
use livekit::webrtc::prelude::*;
use livekit::webrtc::stats::RtcStats;
use livekit::webrtc::video_stream::native::NativeVideoStream;
use livekit_token::{AccessToken, VideoGrants};
use serde_json::{Value, json};
use tokio::time::sleep;

const NAME: &str = "user:session:share";
/// What the picture must be called, so that viewers know its key.
const TRACK: &str = "watch:group";
const FIRST: [u8; 32] = [1; 32];
const SECOND: [u8; 32] = [2; 32];

/// One media server for all tests, each with its own room. It ends after the tests.
#[allow(clippy::zombie_processes)]
fn server() -> &'static str {
    static ADDRESS: OnceLock<String> = OnceLock::new();
    ADDRESS.get_or_init(|| {
        let program = std::env::var("LIVEKIT_SERVER").unwrap_or("livekit-server".into());
        let [port, tcp, udp] = [27880, 27881, 27882].map(|port: u16| port.to_string());
        let server = Command::new(program)
            .args(["--dev", "--bind", "127.0.0.1", "--port", &port])
            .args(["--rtc.tcp_port", &tcp, "--udp-port", &udp])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .expect("no media server: set LIVEKIT_SERVER");
        // It must not outlive the tests, however they end.
        Command::new("sh")
            .args(["-c", "while kill -0 $1 2>/dev/null; do sleep 0.5; done; kill -9 $2", "sh"])
            .args([std::process::id().to_string(), server.id().to_string()])
            .spawn()
            .unwrap();
        let start = Instant::now();
        while std::net::TcpStream::connect(format!("127.0.0.1:{port}")).is_err() {
            assert!(start.elapsed() < Duration::from_secs(20), "the media server did not start");
            thread::sleep(Duration::from_millis(50));
        }
        format!("ws://127.0.0.1:{port}")
    })
}

/// The command to connect, with a picture that has the name `TRACK`.
fn to_server(token: impl Into<String>) -> Value {
    json!({ "connect": { "address": server(), "token": token.into(), "track": TRACK } })
}

fn room() -> String {
    static NEXT: AtomicU16 = AtomicU16::new(0);
    format!("room-{}", NEXT.fetch_add(1, Relaxed))
}

fn token(room: &str, name: &str, grants: VideoGrants) -> String {
    AccessToken::with_api_key("devkey", "secret")
        .with_identity(name)
        .with_grants(VideoGrants { room_join: true, room: room.into(), ..grants })
        .to_jwt()
        .unwrap()
}

/// What the Null9 server gives a share part.
fn share_token(room: &str) -> String {
    let grants = VideoGrants {
        can_publish: Some(true),
        can_subscribe: Some(false),
        can_publish_data: Some(false),
        can_publish_sources: vec!["screen_share".into()],
        ..VideoGrants::default()
    };
    token(room, NAME, grants)
}

fn hex(key: [u8; 32]) -> String {
    key.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn limits(height: u32) -> Value {
    json!({ "frame_rate": 30, "height": height, "kbps": 2000 })
}

/// The app's side of the pipes.
struct App {
    part: Child,
    to_part: Option<ChildStdin>,
    from_part: mpsc::Receiver<String>,
    reports: VecDeque<Value>,
    everything: Vec<String>,
    n: u64,
}

impl App {
    fn start_with(set: impl FnOnce(&mut Command) -> &mut Command) -> Self {
        let mut test = std::env::current_exe().unwrap();
        while !test.join("examples").is_dir() {
            assert!(test.pop(), "build the examples first");
        }
        let mut command = Command::new(test.join("examples/made_up_picture"));
        let mut part =
            set(&mut command).stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().unwrap();
        let output = BufReader::new(part.stdout.take().unwrap());
        let (to_test, from_part) = mpsc::channel();
        thread::spawn(move || {
            for line in output.lines().map_while(Result::ok) {
                let _ = to_test.send(line);
            }
        });
        let to_part = part.stdin.take();
        Self { part, to_part, from_part, reports: [].into(), everything: vec![], n: 0 }
    }

    /// Starts the share part and waits until something is chosen.
    fn start() -> Self {
        let mut app = Self::start_with(|command| command);
        app.choose();
        app
    }

    fn choose(&mut self) {
        self.say(json!({ "start":
            { "name": NAME, "cursor": true, "limits": limits(180) } }));
        self.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
    }

    /// Starts it and connects, with the first key in slot 0 but not in use.
    fn connect(room: &str) -> Self {
        let mut app = Self::start();
        app.say(json!({ "key": { "slot": 0, "key": hex(FIRST) } }));
        app.say(to_server(share_token(room)));
        app.expect(json!({ "is": "connected" }));
        app
    }

    /// Says something and waits until it is confirmed.
    fn say(&mut self, command: Value) {
        self.write(command);
        let done = json!({ "is": "done", "n": self.n });
        let deadline = Instant::now() + Duration::from_secs(1);
        while !self.reports.contains(&done) {
            assert!(self.read(deadline), "{done} is missing");
        }
        self.reports.retain(|report| *report != done);
    }

    fn write(&mut self, command: Value) {
        self.n += 1;
        let line = json!({ "n": self.n, "do": command });
        writeln!(self.to_part.as_mut().unwrap(), "{line}").unwrap();
    }

    fn read(&mut self, deadline: Instant) -> bool {
        let left = deadline.saturating_duration_since(Instant::now());
        let Ok(line) = self.from_part.recv_timeout(left) else { return false };
        self.reports.push_back(serde_json::from_str(&line).unwrap());
        self.everything.push(line);
        true
    }

    /// Waits for the next report, which must be this one.
    fn expect(&mut self, report: Value) {
        let deadline = Instant::now() + Duration::from_secs(15);
        let mut beat = Instant::now();
        while self.reports.is_empty() {
            self.read(Instant::now() + Duration::from_millis(100));
            assert!(Instant::now() < deadline, "{report} is missing");
            if beat.elapsed() > Duration::from_secs(1) && self.to_part.is_some() {
                beat = Instant::now();
                self.say(json!("alive"));
            }
        }
        assert_eq!(self.reports.pop_front().unwrap(), report);
    }

    /// Lets time pass, as an app that is still there.
    async fn wait(&mut self, seconds: u32) {
        for _ in 0..seconds {
            self.say(json!("alive"));
            sleep(Duration::from_secs(1)).await;
        }
    }

    /// How long until the process has ended.
    fn end(&mut self) -> Duration {
        let start = Instant::now();
        while self.part.try_wait().unwrap().is_none() {
            assert!(start.elapsed() < Duration::from_secs(10), "it did not end");
            thread::sleep(Duration::from_millis(20));
        }
        start.elapsed()
    }
}

impl Drop for App {
    fn drop(&mut self) {
        let _ = self.part.kill();
        let _ = self.part.wait();
    }
}

/// Someone else in the call.
struct Viewer {
    room: Room,
    keys: Option<KeyProvider>,
    /// Pictures that look like the shared one, and others.
    right: Arc<AtomicU32>,
    wrong: Arc<AtomicU32>,
    size: Arc<AtomicU32>,
}

impl Viewer {
    /// With no keys at all, the viewer would show anything that is not encrypted.
    async fn join(room: &str, name: &str, keys: &[(i32, [u8; 32])]) -> Self {
        let provider = (!keys.is_empty()).then(|| {
            KeyProvider::new(KeyProviderOptions {
                key_ring_size: 17,
                ratchet_window_size: 0,
                key_derivation_algorithm: KeyDerivationAlgorithm::HKDF,
                ..KeyProviderOptions::default()
            })
        });
        for (slot, key) in keys {
            provider.as_ref().unwrap().set_key(&NAME.to_string().into(), *slot, key.to_vec());
        }
        let mut options = RoomOptions::default();
        options.encryption = provider
            .clone()
            .map(|key_provider| E2eeOptions { encryption_type: EncryptionType::Gcm, key_provider });
        let token = token(room, name, VideoGrants::default());
        let (room, mut events) = Room::connect(server(), &token, options).await.unwrap();
        let [right, wrong, size] = std::array::from_fn(|_| Arc::new(AtomicU32::new(0)));
        let counts = (right.clone(), wrong.clone(), size.clone());
        tokio::spawn(async move {
            while let Some(event) = events.recv().await {
                let RoomEvent::TrackSubscribed { track: RemoteTrack::Video(track), .. } = event
                else {
                    continue;
                };
                let (right, wrong, size) = counts.clone();
                tokio::spawn(async move {
                    let mut pictures = NativeVideoStream::new(track.rtc_track());
                    while let Some(picture) = pictures.next().await {
                        let picture = picture.buffer.to_i420();
                        let (_, u, _) = picture.data();
                        let mean = u.iter().map(|p| u64::from(*p)).sum::<u64>() / u.len() as u64;
                        let count = if (35..=45).contains(&mean) { &right } else { &wrong };
                        count.fetch_add(1, Relaxed);
                        size.store(picture.height(), Relaxed);
                    }
                });
            }
        });
        Self { room, keys: provider, right, wrong, size }
    }

    fn right(&self) -> u32 {
        self.right.load(Relaxed)
    }

    /// Waits until more real pictures arrived.
    async fn sees_more(&self) {
        let before = self.right();
        let start = Instant::now();
        while self.right() < before + 5 {
            assert!(start.elapsed() < Duration::from_secs(8), "no more pictures");
            sleep(Duration::from_millis(50)).await;
        }
    }

    /// The video packets that arrived, readable or not.
    async fn packets(&self) -> u64 {
        let mut count = 0;
        for person in self.room.remote_participants().values() {
            for publication in person.track_publications().values() {
                let Some(RemoteTrack::Video(track)) = publication.track() else { continue };
                for stats in track.get_stats().await.unwrap_or_default() {
                    if let RtcStats::InboundRtp(inbound) = stats {
                        count += inbound.received.packets_received;
                    }
                }
            }
        }
        count
    }

    /// What the pictures of the share part are called.
    fn names(&self) -> Vec<String> {
        self.room
            .remote_participants()
            .get(&NAME.to_string().into())
            .iter()
            .flat_map(|person| person.track_publications().into_values())
            .map(|publication| publication.name())
            .collect()
    }

    fn sees_the_share(&self) -> bool {
        self.room.remote_participants().contains_key(&NAME.to_string().into())
    }

    /// Waits until the share part has left the call.
    async fn sees_it_leave(&self) {
        let start = Instant::now();
        while self.sees_the_share() {
            assert!(start.elapsed() < Duration::from_secs(5), "it is still in the call");
            sleep(Duration::from_millis(50)).await;
        }
    }
}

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

#[tokio::test(flavor = "multi_thread")]
async fn gives_the_picture_the_name_of_its_keys() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::connect(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    assert_eq!(friend.names(), [TRACK]);

    // The app goes on with another group.
    app.say(json!({ "use": { "slot": null } }));
    app.say(json!({
        "connect": { "address": server(), "token": share_token(&room), "track": "watch:next" }
    }));
    app.expect(json!({ "is": "connected" }));
    app.wait(1).await;
    assert_eq!(friend.names(), ["watch:next"]);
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
