//! The app's side of the pipes, a media server, and someone else in the call.
//!
//! `LIVEKIT_SERVER` names the server program. Without it, the one on the path is used.

// Each file of tests uses a part of this.
#![allow(dead_code)]

use std::collections::VecDeque;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream, UdpSocket};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicU16, AtomicU32, Ordering::Relaxed};
use std::sync::{Arc, OnceLock, mpsc};
use std::thread;
use std::time::{Duration, Instant};

use futures_util::StreamExt;
use livekit::e2ee::key_provider::{KeyDerivationAlgorithm, KeyProvider, KeyProviderOptions};
use livekit::e2ee::{E2eeOptions, EncryptionType};
use livekit::prelude::*;
use livekit::track::VideoQuality;
use livekit::webrtc::audio_stream::native::NativeAudioStream;
use livekit::webrtc::prelude::*;
use livekit::webrtc::stats::RtcStats;
use livekit::webrtc::video_stream::native::NativeVideoStream;
use livekit_token::{AccessToken, VideoGrants};
use serde_json::{Value, json};
use tokio::runtime::Handle;
use tokio::time::{sleep, timeout};

pub const NAME: &str = "user:session:share";
/// What the picture must be called, so that viewers know its key.
pub const TRACK: &str = "watch:group";
pub const FIRST: [u8; 32] = [1; 32];
pub const SECOND: [u8; 32] = [2; 32];

/// The two tones of a stream's sound, one for each side, in hertz.
pub const TONES: [f64; 2] = [400.0, 1000.0];

/// The keys and the name of the sound.
pub const SOUND: [u8; 32] = [3; 32];
pub const NEXT_SOUND: [u8; 32] = [4; 32];
pub const SOUND_NAME: &str = "watch-sound:group";

/// Three free ports, so that several files of tests can run at once. The last one is for UDP.
fn ports() -> [u16; 3] {
    let [first, second] = [(); 2].map(|()| TcpListener::bind("127.0.0.1:0").unwrap());
    let third = UdpSocket::bind("127.0.0.1:0").unwrap();
    let addresses = [first.local_addr(), second.local_addr(), third.local_addr()];
    addresses.map(|address| address.unwrap().port())
}

/// The only codecs that the media server takes, if a file of tests sets this first.
pub static ONLY_CODECS: OnceLock<&[&str]> = OnceLock::new();

/// One media server for all tests of a file, each with its own room. It ends after the tests.
#[allow(clippy::zombie_processes)]
pub fn server() -> &'static str {
    static ADDRESS: OnceLock<String> = OnceLock::new();
    ADDRESS.get_or_init(|| {
        // Another program can take a port before the server does. Then it ends at once.
        let (server, port) = (0..5).find_map(|_| start_server()).expect("no media server");
        // It must not outlive the tests, however they end.
        let ids = [std::process::id().to_string(), server.id().to_string()];
        let mut end = if cfg!(windows) {
            let mut end = Command::new("powershell");
            end.args(["-Command", &format!("Wait-Process {}; Stop-Process {}", ids[0], ids[1])]);
            end
        } else {
            let mut end = Command::new("sh");
            let wait = "while kill -0 $1 2>/dev/null; do sleep 0.5; done; kill -9 $2";
            end.args(["-c", wait, "sh"]).args(ids);
            end
        };
        end.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn().unwrap();
        format!("ws://127.0.0.1:{port}")
    })
}

/// The server and its port, once it answers.
fn start_server() -> Option<(Child, String)> {
    let program = std::env::var("LIVEKIT_SERVER").unwrap_or("livekit-server".into());
    let [port, tcp, udp] = ports().map(|port| port.to_string());
    let codecs = ONLY_CODECS.get().map(|codecs| {
        let codecs: Vec<_> = codecs.iter().map(|codec| json!({ "mime": codec })).collect();
        json!({ "room": { "enabled_codecs": codecs } }).to_string()
    });
    let mut server = Command::new(program)
        .args(["--dev", "--bind", "127.0.0.1", "--port", &port])
        .args(["--rtc.tcp_port", &tcp, "--udp-port", &udp])
        .args(codecs.iter().flat_map(|codecs| ["--config-body", codecs]))
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .expect("no media server: set LIVEKIT_SERVER");
    let start = Instant::now();
    while TcpStream::connect(format!("127.0.0.1:{port}")).is_err() {
        if server.try_wait().unwrap().is_some() {
            return None;
        }
        assert!(start.elapsed() < Duration::from_secs(20), "the media server did not start");
        thread::sleep(Duration::from_millis(50));
    }
    Some((server, port))
}

/// The command to connect, with a picture that has the name `TRACK`.
pub fn to_server(token: impl Into<String>) -> Value {
    json!({ "connect": { "address": server(), "token": token.into(), "track": TRACK } })
}

pub fn room() -> String {
    static NEXT: AtomicU16 = AtomicU16::new(0);
    format!("room-{}", NEXT.fetch_add(1, Relaxed))
}

pub fn token(room: &str, name: &str, grants: VideoGrants) -> String {
    AccessToken::with_api_key("devkey", "secret")
        .with_identity(name)
        .with_grants(VideoGrants { room_join: true, room: room.into(), ..grants })
        .to_jwt()
        .unwrap()
}

/// What the Null9 server gives a share part.
pub fn share_token(room: &str) -> String {
    token_for(room, &["screen_share"])
}

/// What it gives one that wants to send sound too, if the person may speak.
pub fn token_with_sound(room: &str) -> String {
    token_for(room, &["screen_share", "screen_share_audio"])
}

fn token_for(room: &str, sources: &[&str]) -> String {
    let grants = VideoGrants {
        can_publish: Some(true),
        can_subscribe: Some(false),
        can_publish_data: Some(false),
        can_publish_sources: sources.iter().map(|source| source.to_string()).collect(),
        ..VideoGrants::default()
    };
    token(room, NAME, grants)
}

/// Connects with a picture and sound, with the first keys in use.
pub fn share_with_sound(app: &mut App, token: String) {
    app.say(json!({ "key": { "slot": 0, "key": hex(FIRST), "sound": hex(SOUND) } }));
    app.say(json!({ "connect":
        { "address": server(), "token": token, "track": TRACK, "sound": SOUND_NAME } }));
    app.expect(json!({ "is": "connected" }));
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
}

pub fn hex(key: [u8; 32]) -> String {
    key.iter().map(|byte| format!("{byte:02x}")).collect()
}

pub fn limits(height: u32) -> Value {
    json!({ "frame_rate": 30, "height": height, "kbps": 2000 })
}

/// The picture as it is, and one of half that size.
pub fn two_sizes() -> Value {
    json!({ "frame_rate": 30, "height": 360, "kbps": 2000, "light": { "height": 180, "kbps": 500 } })
}

/// What the share part says about sending in so many seconds.
pub async fn counts(app: &mut App, seconds: u32) -> Vec<Value> {
    app.wait(seconds).await;
    // The next answer comes after everything before it.
    app.say(json!("alive"));
    let all: Vec<Value> = app.reports.drain(..).collect();
    assert!(all.iter().all(|report| report["is"] == "sent"), "{all:?}");
    all
}

/// A small picture of what is shared.
pub struct Preview {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

impl Preview {
    /// The pixels after this line, if it is about a preview.
    fn after(line: &str, output: &mut impl Read) -> Option<Self> {
        let report: Value = serde_json::from_str(line).ok()?;
        if report["is"] != "preview" {
            return None;
        }
        let size = |name: &str| report[name].as_u64().unwrap() as u32;
        let (width, height) = (size("width"), size("height"));
        let mut pixels = vec![0; (width * height * 4) as usize];
        output.read_exact(&mut pixels).unwrap();
        Some(Self { width, height, pixels })
    }

    /// The mean of red, green, blue and the byte after them.
    pub fn color(&self) -> [u64; 4] {
        std::array::from_fn(|i| {
            let all = self.pixels.iter().skip(i).step_by(4);
            all.map(|byte| u64::from(*byte)).sum::<u64>() / u64::from(self.width * self.height)
        })
    }
}

/// One of the programs in `examples/`.
pub fn example(name: &str) -> Command {
    let mut test = std::env::current_exe().unwrap();
    while !test.join("examples").is_dir() {
        assert!(test.pop(), "build the examples first");
    }
    Command::new(test.join("examples").join(name))
}

/// The app's side of the pipes.
pub struct App {
    pub part: Child,
    pub to_part: Option<ChildStdin>,
    from_part: mpsc::Receiver<String>,
    /// They are not among the reports.
    pub previews: mpsc::Receiver<Preview>,
    /// While set, nothing is read from the share part.
    pub is_frozen: Arc<AtomicBool>,
    pub reports: VecDeque<Value>,
    pub everything: Vec<String>,
    n: u64,
    has_answered: bool,
}

impl App {
    pub fn start_with(set: impl FnOnce(&mut Command) -> &mut Command) -> Self {
        Self::run(set(&mut example("made_up_picture")))
    }

    /// Starts a share part, whichever one this is.
    pub fn run(command: &mut Command) -> Self {
        let mut part = command.stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().unwrap();
        let mut output = BufReader::new(part.stdout.take().unwrap());
        let (to_test, from_part) = mpsc::channel();
        let (shows, previews) = mpsc::channel();
        let is_frozen = Arc::new(AtomicBool::new(false));
        let waits = is_frozen.clone();
        thread::spawn(move || {
            while let Some(Ok(line)) = output.by_ref().lines().next() {
                while waits.load(Relaxed) {
                    thread::sleep(Duration::from_millis(10));
                }
                let _ = match Preview::after(&line, &mut output) {
                    Some(preview) => shows.send(preview).is_ok(),
                    None => to_test.send(line).is_ok(),
                };
            }
        });
        let to_part = part.stdin.take();
        Self {
            part,
            to_part,
            from_part,
            previews,
            is_frozen,
            reports: [].into(),
            everything: vec![],
            n: 0,
            has_answered: false,
        }
    }

    /// Starts the share part and waits until something is chosen.
    pub fn start() -> Self {
        let mut app = Self::start_with(|command| command);
        app.choose();
        app
    }

    pub fn choose(&mut self) {
        self.say_what();
        self.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
    }

    /// Starts it and connects, with the first key in slot 0 but not in use.
    pub fn connect(room: &str) -> Self {
        let mut app = Self::start();
        app.join(room);
        app
    }

    /// The same, with a graphics card that encodes the pictures for so many seconds.
    pub fn connect_with_card(room: &str, seconds: u32) -> Self {
        let mut app = Self::start_with(|part| part.env("ENCODED_FOR", seconds.to_string()));
        app.join_with_card(room);
        app
    }

    pub fn join_with_card(&mut self, room: &str) {
        self.join_with_limits(room, limits(180));
    }

    /// The same with other limits.
    pub fn join_with_limits(&mut self, room: &str, limits: Value) {
        self.say(json!({ "start": { "name": NAME, "cursor": true, "limits": limits } }));
        self.expect(json!({ "is": "encoded_by", "encoder": "nvenc" }));
        self.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
        self.join(room);
    }

    /// Connects with a graphics card that makes this format, with the first key in slot 0 but
    /// not in use.
    pub fn connect_as(room: &str, format: &str) -> Self {
        let mut app = Self::start_with(|part| part.env("ENCODED_FOR", "600"));
        app.choose_as(format);
        app.join(room);
        app
    }

    /// The same without the connection.
    pub fn choose_as(&mut self, format: &str) {
        self.choose_with(format, limits(180));
    }

    /// The same with other limits.
    pub fn choose_with(&mut self, format: &str, limits: Value) {
        self.say(json!({ "start":
            { "name": NAME, "cursor": true, "limits": limits, "format": format } }));
        // The made-up card begins with H.264, and changes with the second picture.
        self.expect(json!({ "is": "encoded_by", "encoder": "nvenc" }));
        self.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
        self.expect(json!({ "is": "encoded_by", "encoder": "nvenc", "format": format }));
    }

    fn say_what(&mut self) {
        self.say(json!({ "start":
            { "name": NAME, "cursor": true, "limits": limits(180), "may_zoom": true } }));
    }

    /// Connects, with the first key in slot 0 but not in use.
    pub fn join(&mut self, room: &str) {
        self.say(json!({ "key": { "slot": 0, "key": hex(FIRST) } }));
        self.say(to_server(share_token(room)));
        self.expect(json!({ "is": "connected" }));
    }

    /// Says something and waits until it is confirmed.
    pub fn say(&mut self, command: Value) {
        assert!(self.is_confirmed(&command), "{command} was not confirmed");
    }

    /// Says something. False if it was not confirmed, for example because the share part ended.
    fn is_confirmed(&mut self, command: &Value) -> bool {
        let _ = self.try_to_write(command);
        let done = json!({ "is": "done", "n": self.n });
        // As in share_part.dart: only its first answer may take long.
        let patience = if self.has_answered { 1 } else { 10 };
        let deadline = Instant::now() + Duration::from_secs(patience);
        while !self.reports.contains(&done) {
            if !self.read(deadline) {
                return false;
            }
        }
        self.has_answered = true;
        self.reports.retain(|report| *report != done);
        true
    }

    /// Covers the share with a picture of one color, on another one. Waits until it is covered.
    pub fn cover_with_picture(&mut self, [on, color]: [[u8; 3]; 2], (width, height): (u32, u32)) {
        self.write(json!({ "cover":
            { "color": on, "picture": { "width": width, "height": height } } }));
        self.write_pixels(color, (width, height));
        self.expect(json!({ "is": "covered" }));
    }

    /// Writes the picture that belongs to the last command, and waits until that is done.
    pub fn write_pixels(&mut self, [red, green, blue]: [u8; 3], (width, height): (u32, u32)) {
        let pixels = [red, green, blue, 0].repeat((width * height) as usize);
        self.to_part.as_mut().unwrap().write_all(&pixels).unwrap();
        self.expect(json!({ "is": "done", "n": self.n }));
    }

    pub fn write(&mut self, command: Value) {
        self.try_to_write(&command).unwrap();
    }

    fn try_to_write(&mut self, command: &Value) -> std::io::Result<()> {
        self.n += 1;
        let line = json!({ "n": self.n, "do": command });
        writeln!(self.to_part.as_mut().unwrap(), "{line}")
    }

    pub fn read(&mut self, deadline: Instant) -> bool {
        let left = deadline.saturating_duration_since(Instant::now());
        let Ok(line) = self.from_part.recv_timeout(left) else { return false };
        self.reports.push_back(serde_json::from_str(&line).unwrap());
        self.everything.push(line);
        true
    }

    /// Waits for the next report, which must be this one.
    pub fn expect(&mut self, report: Value) {
        let deadline = Instant::now() + Duration::from_secs(15);
        let mut beat = Instant::now();
        while self.reports.is_empty() {
            self.read(Instant::now() + Duration::from_millis(100));
            assert!(Instant::now() < deadline, "{report} is missing");
            if beat.elapsed() > Duration::from_secs(1) && self.to_part.is_some() {
                beat = Instant::now();
                // It may end just now, and that can be the report we wait for.
                let is_there = self.is_confirmed(&json!("alive"));
                assert!(is_there || !self.reports.is_empty(), "it does not answer");
            }
        }
        assert_eq!(self.reports.pop_front().unwrap(), report);
    }

    /// Lets time pass, as an app that is still there.
    pub async fn wait(&mut self, seconds: u32) {
        for _ in 0..seconds {
            self.say(json!("alive"));
            sleep(Duration::from_secs(1)).await;
        }
    }

    /// Turns previews of at most this size on, waits a second, and turns them off. Gives what
    /// came.
    pub async fn look(&mut self, width: u32, height: u32) -> Vec<Preview> {
        self.say(json!({ "preview": { "width": width, "height": height } }));
        self.wait(1).await;
        self.say(json!({ "preview": null }));
        // The last one can still be on its way.
        self.wait(1).await;
        self.previews.try_iter().collect()
    }

    /// How long until the process has ended.
    pub fn end(&mut self) -> Duration {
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

/// How loud a tone is in a tenth of a second of one side, from 0 to 1.
fn loudness(samples: &[i16], side: usize, tone: f64) -> f64 {
    let (mut x, mut y) = (0.0, 0.0);
    let side = samples.iter().skip(side).step_by(2);
    let count = side.len() as f64;
    for (i, sample) in side.enumerate() {
        let angle = std::f64::consts::TAU * tone * i as f64 / 48_000.0;
        x += f64::from(*sample) * angle.cos();
        y += f64::from(*sample) * angle.sin();
    }
    x.hypot(y) * 2.0 / count / 32768.0
}

/// Someone else in the call.
pub struct Viewer {
    room: Room,
    pub keys: Option<KeyProvider>,
    /// Pictures that look like the shared one, and others.
    right: Arc<AtomicU32>,
    pub wrong: Arc<AtomicU32>,
    pub size: Arc<AtomicU32>,
    /// Tenths of a second with both tones, each on its own side only, and with other sound.
    tones: Arc<AtomicU32>,
    pub noise: Arc<AtomicU32>,
}

impl Viewer {
    /// With no keys at all, the viewer would show anything that is not encrypted.
    pub async fn join(room: &str, name: &str, keys: &[(i32, [u8; 32])]) -> Self {
        Self::join_and_look(room, name, keys, |_| {}).await
    }

    /// The same, and `look` gets every picture.
    pub async fn join_and_look(
        room: &str,
        name: &str,
        keys: &[(i32, [u8; 32])],
        look: impl Fn(&I420Buffer) + Send + Sync + 'static,
    ) -> Self {
        let look = Arc::new(look);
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
        let [tones, noise] = std::array::from_fn(|_| Arc::new(AtomicU32::new(0)));
        let heard = (tones.clone(), noise.clone());
        tokio::spawn(async move {
            while let Some(event) = events.recv().await {
                let track = match event {
                    RoomEvent::TrackSubscribed { track: RemoteTrack::Video(track), .. } => track,
                    RoomEvent::TrackSubscribed { track: RemoteTrack::Audio(track), .. } => {
                        tokio::spawn(listen(track, heard.clone()));
                        continue;
                    }
                    _ => continue,
                };
                let (right, wrong, size) = counts.clone();
                let look = look.clone();
                tokio::spawn(async move {
                    let mut pictures = NativeVideoStream::new(track.rtc_track());
                    while let Some(picture) = pictures.next().await {
                        let picture = picture.buffer.to_i420();
                        look(&picture);
                        let (_, u, _) = picture.data();
                        let mean = u.iter().map(|p| u64::from(*p)).sum::<u64>() / u.len() as u64;
                        let count = if (35..=45).contains(&mean) { &right } else { &wrong };
                        count.fetch_add(1, Relaxed);
                        size.store(picture.height(), Relaxed);
                    }
                });
            }
        });
        Self { room, keys: provider, right, wrong, size, tones, noise }
    }

    pub fn tones(&self) -> u32 {
        self.tones.load(Relaxed)
    }

    /// Waits until more of the stream's sound arrived.
    pub async fn hears_more(&self, app: &mut App) {
        let before = self.tones();
        let start = Instant::now();
        while self.tones() < before + 5 {
            assert!(start.elapsed() < Duration::from_secs(8), "no more sound");
            app.say(json!("alive"));
            sleep(Duration::from_millis(50)).await;
        }
    }

    /// The names of the share part's tracks.
    pub fn tracks(&self) -> Vec<(TrackSource, String)> {
        let people = self.room.remote_participants();
        let tracks = people.get(&NAME.to_string().into()).unwrap().track_publications();
        let mut names: Vec<_> = tracks.values().map(|t| (t.source(), t.name())).collect();
        names.sort_by_key(|(_, name)| name.clone());
        names
    }

    pub fn right(&self) -> u32 {
        self.right.load(Relaxed)
    }

    /// Waits until more real pictures arrived.
    pub async fn sees_more(&self) {
        let before = self.right();
        let noise = self.wrong.load(Relaxed);
        let mut may_ask_again = true;
        let start = Instant::now();
        while self.right() < before + 5 {
            assert!(start.elapsed() < Duration::from_secs(8), "no more pictures");
            sleep(Duration::from_millis(50)).await;
            // On a busy machine, the kit's decryption is now and then attached to a track and
            // never runs, so that the viewer shows noise. A new subscription mends that. It
            // hides nothing the share part does: what it sends would still be noise.
            if may_ask_again && self.right() == before && self.wrong.load(Relaxed) > noise + 20 {
                may_ask_again = false;
                self.subscribe_again().await;
                self.wrong.store(noise, Relaxed);
            }
        }
    }

    /// Asks for one of two sizes.
    pub fn ask_for(&self, quality: VideoQuality) {
        let people = self.room.remote_participants();
        for publication in people.values().flat_map(|person| person.track_publications()) {
            publication.1.set_video_quality(quality);
        }
    }

    /// The same, and waits until pictures with this many lines arrive.
    pub async fn wants(&self, quality: VideoQuality, height: u32) {
        self.ask_for(quality);
        self.gets(height).await;
    }

    /// Waits until pictures with this many lines arrive.
    pub async fn gets(&self, height: u32) {
        let start = Instant::now();
        while self.size.load(Relaxed) != height {
            assert!(start.elapsed() < Duration::from_secs(8), "no pictures of {height} lines");
            sleep(Duration::from_millis(20)).await;
        }
    }

    async fn subscribe_again(&self) {
        for is_wanted in [false, true] {
            for person in self.room.remote_participants().values() {
                for publication in person.track_publications().values() {
                    publication.set_subscribed(is_wanted);
                }
            }
            sleep(Duration::from_millis(200)).await;
        }
    }

    /// The video packets that arrived, readable or not.
    pub async fn packets(&self) -> u64 {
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
    pub fn names(&self) -> Vec<String> {
        self.room
            .remote_participants()
            .get(&NAME.to_string().into())
            .iter()
            .flat_map(|person| person.track_publications().into_values())
            .map(|publication| publication.name())
            .collect()
    }

    pub fn sees_the_share(&self) -> bool {
        self.room.remote_participants().contains_key(&NAME.to_string().into())
    }

    /// Waits until the share part has left the call.
    pub async fn sees_it_leave(&self) {
        let start = Instant::now();
        while self.sees_the_share() {
            assert!(start.elapsed() < Duration::from_secs(5), "it is still in the call");
            sleep(Duration::from_millis(50)).await;
        }
    }
}

impl Drop for Viewer {
    /// Leaves the call in good order.
    fn drop(&mut self) {
        tokio::task::block_in_place(|| {
            let _ = Handle::current().block_on(timeout(Duration::from_secs(5), self.room.close()));
        });
    }
}

async fn listen(track: RemoteAudioTrack, (tones, noise): (Arc<AtomicU32>, Arc<AtomicU32>)) {
    let mut stream = NativeAudioStream::new(track.rtc_track(), 48_000, 2);
    let mut samples = vec![];
    while let Some(frame) = stream.next().await {
        samples.extend_from_slice(&frame.data);
        if samples.len() < 9600 {
            continue;
        }
        let own = [0, 1].map(|side| loudness(&samples, side, TONES[side]));
        let other = [0, 1].map(|side| loudness(&samples, side, TONES[1 - side]));
        if own.iter().all(|loud| *loud > 0.2) && other.iter().all(|loud| *loud < 0.02) {
            tones.fetch_add(1, Relaxed);
        } else if samples.iter().any(|sample| sample.unsigned_abs() > 300) {
            noise.fetch_add(1, Relaxed);
        }
        samples.clear();
    }
}
