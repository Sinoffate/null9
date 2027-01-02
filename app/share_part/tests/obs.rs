//! Streams into the share part as OBS does, against a real media server.

mod common;

use std::io::{ErrorKind, Read, Write};
use std::net::{TcpListener, TcpStream, UdpSocket};
use std::sync::atomic::{AtomicBool, Ordering::Relaxed};
use std::sync::{Arc, mpsc};
use std::thread;
use std::time::{Duration, Instant};

use livekit::track::TrackSource;
use livekit_protocol::{
    SessionDescription, SignalRequest, SignalResponse, signal_request, signal_response,
};
use livekit_token::VideoGrants;
use null9_share::obs::receiver::certificate;
use prost::Message as _;
use serde_json::{Value, json};
use str0m::change::{SdpAnswer, SdpOffer};
use str0m::format::Codec;
use str0m::media::{Direction, Frequency, MediaKind, MediaTime};
use str0m::net::{Protocol, Receive};
use str0m::{Candidate, Event, Input, Output, Rtc, RtcConfig};
use tungstenite::client::IntoClientRequest;
use tungstenite::handshake::server::{Request, Response};
use tungstenite::{Message, WebSocket, accept_hdr};

use common::{
    App, FIRST, NAME, NEXT_SOUND, SECOND, SOUND, SOUND_NAME, TONES, TRACK, Viewer, hex, room,
    server, share_token, share_with_sound, to_server, token, token_with_sound,
};

const PASSWORD: &str = "0123456789abcdef0123456789abcdef";

/// 30 pictures of 640x360 that x264 made. The first is a key frame, after a text about x264.
const STREAM: &[u8] = include_bytes!("stream.h264");

/// Its frames: every slice, with all that comes before it.
fn frames() -> Vec<Vec<u8>> {
    let mut frames = vec![vec![]];
    let starts: Vec<_> =
        (0..STREAM.len() - 3).filter(|at| STREAM[*at..].starts_with(&[0, 0, 1])).collect();
    for (i, start) in starts.iter().enumerate() {
        let end = starts.get(i + 1).copied().unwrap_or(STREAM.len());
        frames.last_mut().unwrap().extend(&STREAM[*start..end]);
        if [1, 5].contains(&(STREAM[start + 3] & 31)) {
            frames.push(vec![]);
        }
    }
    frames.pop();
    assert_eq!(frames.len(), 30);
    frames
}

/// The parts of a frame, without the zeros and the one that each begins after.
fn units(frame: &[u8]) -> Vec<&[u8]> {
    let starts: Vec<_> =
        (0..frame.len()).filter(|at| frame[*at..].starts_with(&[0, 0, 1])).collect();
    let ends = starts.iter().skip(1).copied().chain([frame.len()]);
    let units = starts.iter().zip(ends).map(|(start, end)| &frame[start + 3..end]);
    units.map(|unit| unit.strip_suffix(&[0]).unwrap_or(unit)).collect()
}

fn contains(data: &[u8], part: &[u8]) -> bool {
    data.windows(part.len()).any(|window| window == part)
}

fn free_port() -> u16 {
    TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port()
}

fn ask(port: u16, first: &str, password: &str, body: &str) -> String {
    let mut door = TcpStream::connect(("127.0.0.1", port)).unwrap();
    let length = body.len();
    write!(
        door,
        "{first} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nAuthorization: Bearer {password}\r\n\
         Content-Type: application/sdp\r\nContent-Length: {length}\r\n\r\n{body}"
    )
    .unwrap();
    let mut answer = String::new();
    door.read_to_string(&mut answer).unwrap();
    answer
}

/// What is different from a normal stream.
#[derive(Clone, Copy)]
struct How {
    /// The frames of the clip that are sent again and again.
    frames: usize,
    rate: u32,
    /// Whether it adds what has no place in a stream.
    hides: bool,
    /// Whether it has another certificate than the one that its request named.
    is_foreign: bool,
}

const NORMAL: How = How { frames: 30, rate: 30, hides: false, is_foreign: false };

/// The longest wait for a packet.
const TURN: Duration = Duration::from_millis(10);

/// Makes the sound of a stream: a second with two tones, then a second of silence.
struct Tones {
    encoder: *mut std::ffi::c_void,
    turn: usize,
}

// The same copy of Opus that the share part uses.
unsafe extern "C" {
    fn opus_encoder_create(
        rate: i32,
        channels: i32,
        usage: i32,
        error: *mut i32,
    ) -> *mut std::ffi::c_void;
    fn opus_encode(
        encoder: *mut std::ffi::c_void,
        samples: *const i16,
        count: i32,
        packet: *mut u8,
        room: i32,
    ) -> i32;
    fn opus_encoder_destroy(encoder: *mut std::ffi::c_void);
}

impl Tones {
    fn new() -> Self {
        // `OPUS_APPLICATION_AUDIO`.
        let mut error = 0;
        // SAFETY: Opus writes only the error.
        let encoder = unsafe { opus_encoder_create(48_000, 2, 2049, &raw mut error) };
        assert!(error == 0 && !encoder.is_null());
        Self { encoder, turn: 0 }
    }

    /// The next 20 ms.
    fn next(&mut self) -> Vec<u8> {
        let is_quiet = self.turn / 50 % 2 == 1;
        let sample = |i: usize| {
            let time = (self.turn * 960 + i / 2) as f64 / 48_000.0;
            let wave = (std::f64::consts::TAU * TONES[i % 2] * time).sin();
            if is_quiet { 0 } else { (wave * 10_000.0) as i16 }
        };
        let samples: Vec<_> = (0..960 * 2).map(sample).collect();
        self.turn += 1;
        let mut packet = vec![0; 1275];
        // SAFETY: there are 960 samples for each side, and room for 1275 bytes.
        let length =
            unsafe { opus_encode(self.encoder, samples.as_ptr(), 960, packet.as_mut_ptr(), 1275) };
        packet.truncate(length.try_into().expect("Opus failed"));
        packet
    }
}

impl Drop for Tones {
    fn drop(&mut self) {
        // SAFETY: nothing uses it any more.
        unsafe { opus_encoder_destroy(self.encoder) }
    }
}

/// Something that streams as OBS does.
struct Obs {
    port: u16,
    stop: Arc<AtomicBool>,
}

impl Obs {
    fn stream(port: u16, how: How) -> Self {
        let stop = Arc::new(AtomicBool::new(false));
        let stopped = stop.clone();
        let (ready, is_ready) = mpsc::channel();
        thread::spawn(move || send(port, how, &stopped, &ready));
        is_ready.recv_timeout(Duration::from_secs(5)).expect("no connection");
        Self { port, stop }
    }

    /// As when someone presses Stop Streaming.
    fn end(self) {
        self.stop.store(true, Relaxed);
        assert!(ask(self.port, "DELETE /obs/stream", PASSWORD, "").contains("200 OK"));
    }

    /// As when OBS crashes.
    fn crash(self) {
        self.stop.store(true, Relaxed);
    }
}

fn webrtc() -> Rtc {
    RtcConfig::new()
        .set_crypto_provider(Arc::new(str0m_rust_crypto::default_provider()))
        .set_dtls_cert(certificate().unwrap())
        .clear_codecs()
        .enable_opus(true, false)
        .enable_h264(true)
        .build(Instant::now())
}

fn send(port: u16, how: How, stop: &AtomicBool, ready: &mpsc::Sender<()>) {
    let mut rtc = webrtc();
    let socket = UdpSocket::bind("127.0.0.1:0").unwrap();
    let address = socket.local_addr().unwrap();
    rtc.add_local_candidate(Candidate::host(address, "udp").unwrap());
    let mut change = rtc.sdp_api();
    let audio = change.add_media(MediaKind::Audio, Direction::SendOnly, None, None, None);
    let video = change.add_media(MediaKind::Video, Direction::SendOnly, None, None, None);
    let (offer, pending) = change.apply().unwrap();
    let mut offer = offer.to_sdp_string();
    if how.is_foreign {
        const PRINT: &str = "a=fingerprint:sha-256 ";
        let named = offer.split(PRINT).nth(1).unwrap()[..2].to_string();
        let other = if named == "00" { "11" } else { "00" };
        offer = offer.replace(&format!("{PRINT}{named}"), &format!("{PRINT}{other}"));
    }
    let answer = ask(port, "POST /obs", PASSWORD, &offer);
    let (head, body) = answer.split_once("\r\n\r\n").unwrap();
    assert!(head.starts_with("HTTP/1.1 201 "), "{head}");
    assert!(head.contains("\r\nLocation: /obs/stream"), "{head}");
    let answer = SdpAnswer::from_sdp_string(body).unwrap();
    rtc.sdp_api().accept_answer(pending, answer).unwrap();

    let frames = frames();
    let mut connected = None;
    let mut count = 0_u32;
    let mut tones = Tones::new();
    while !stop.load(Relaxed) {
        let next = connected.map(|at| at + Duration::from_secs(1) * count / how.rate);
        let sound = connected.map(|at| at + Duration::from_millis(20) * tones.turn as u32);
        if sound.is_some_and(|sound| sound <= Instant::now()) {
            let time = MediaTime::new(tones.turn as u64 * 960, Frequency::FORTY_EIGHT_KHZ);
            let writer = rtc.writer(audio).unwrap();
            let kind = writer.payload_params().next().unwrap().pt();
            writer.write(kind, Instant::now(), time, tones.next()).unwrap();
        }
        let until = next.min(sound).unwrap_or_else(|| Instant::now() + TURN);
        match step(&mut rtc, &socket, until) {
            Some(Event::Connected) => {
                connected = Some(Instant::now());
                let _ = ready.send(());
            }
            Some(_) => {}
            None if next.is_some_and(|next| next <= Instant::now()) => {
                let time = MediaTime::from_90khz(u64::from(count * 90000 / how.rate));
                let mut frame = frames[count as usize % how.frames].clone();
                if how.hides {
                    frame = hide(&frame);
                }
                let writer = rtc.writer(video).unwrap();
                let kind = writer.payload_params().next().unwrap().pt();
                writer.write(kind, Instant::now(), time, frame).unwrap();
                count += 1;
            }
            None => {}
        }
    }
}

/// Sends all that waits to be sent, or takes in one packet, but not after `until`. Nothing
/// waits to be sent any more when it returns nothing.
fn step(rtc: &mut Rtc, socket: &UdpSocket, until: Instant) -> Option<Event> {
    let next = loop {
        match rtc.poll_output().unwrap() {
            Output::Timeout(next) => break next,
            Output::Transmit(packet) => {
                let _ = socket.send_to(&packet.contents, packet.destination);
            }
            Output::Event(event) => return Some(event),
        }
    };
    let wait = next.min(until).saturating_duration_since(Instant::now());
    let mut buffer = [0; 2000];
    let mut received = None;
    if !wait.is_zero() {
        socket.set_read_timeout(Some(wait)).unwrap();
        received = socket.recv_from(&mut buffer).ok();
    }
    let now = Instant::now();
    let input = match received {
        Some((length, source)) => {
            let destination = socket.local_addr().unwrap();
            let contents = buffer[..length].try_into().unwrap();
            Input::Receive(now, Receive { proto: Protocol::Udp, source, destination, contents })
        }
        None => Input::Timeout(now),
    };
    rtc.handle_input(input).unwrap();
    None
}

/// What a changed OBS could try to get past the encryption.
const SECRET: &[u8] = b"a picture that nobody else may see";

/// Puts it where the media library would not encrypt it, and in a slice.
fn hide(frame: &[u8]) -> Vec<u8> {
    let unit = |kind: u8| [&[0, 0, 0, 1, kind], SECRET].concat();
    let slice = units(frame).last().unwrap()[0];
    [unit(0x06), unit(0x13), frame.to_vec(), unit(slice), unit(0x06)].concat()
}

/// Takes part in a call as the media server sees it: without any key, it writes down each
/// frame that the share part sent with this codec.
fn overhear(room: &str, codec: Codec, enough: usize) -> Vec<Vec<u8>> {
    let mut rtc = webrtc();
    let socket = UdpSocket::bind("127.0.0.1:0").unwrap();
    rtc.add_local_candidate(Candidate::host(socket.local_addr().unwrap(), "udp").unwrap());
    let address = server();
    let token = token(room, "server", VideoGrants::default());
    let request = format!("{address}/rtc?access_token={token}&auto_subscribe=1&protocol=9");
    let connection = TcpStream::connect(address.strip_prefix("ws://").unwrap()).unwrap();
    let (mut signals, _) = tungstenite::client(request, connection).unwrap();
    signals.get_ref().set_nonblocking(true).unwrap();

    let mut frames = vec![];
    let start = Instant::now();
    while frames.len() < enough {
        assert!(start.elapsed() < Duration::from_secs(20), "only {} frames", frames.len());
        if let Ok(Message::Binary(signal)) = signals.read() {
            match SignalResponse::decode(signal).unwrap().message {
                Some(signal_response::Message::Offer(offer)) => {
                    let sdp = SdpOffer::from_sdp_string(&offer.sdp).unwrap();
                    let answer = rtc.sdp_api().accept_offer(sdp).unwrap().to_sdp_string();
                    let answer =
                        SessionDescription { r#type: "answer".into(), sdp: answer, ..offer };
                    let message = Some(signal_request::Message::Answer(answer));
                    let answer = SignalRequest { message }.encode_to_vec();
                    signals.send(Message::Binary(answer.into())).unwrap();
                }
                Some(signal_response::Message::Trickle(trickle)) => {
                    let candidate: Value = serde_json::from_str(&trickle.candidate_init).unwrap();
                    let candidate = candidate["candidate"].as_str().unwrap();
                    if let Ok(candidate) = Candidate::from_sdp_string(candidate) {
                        rtc.add_remote_candidate(candidate);
                    }
                }
                _ => {}
            }
        }
        if let Some(Event::MediaData(media)) = step(&mut rtc, &socket, Instant::now() + TURN)
            && media.params.spec().codec == codec
        {
            frames.push(media.data.to_vec());
        }
    }
    frames
}

fn limits(frame_rate: u32, height: u32, kbps: u32) -> Value {
    json!({ "frame_rate": frame_rate, "height": height, "kbps": kbps })
}

fn wait_for_obs(limits: Value) -> (App, u16) {
    let mut app = App::start_with(|command| command);
    let port = free_port();
    app.say(json!({ "receive": { "name": NAME, "limits": limits } }));
    app.say(json!({ "open": { "port": port, "password": PASSWORD } }));
    // It confirms before it listens.
    let start = Instant::now();
    while TcpStream::connect(("127.0.0.1", port)).is_err() {
        assert!(start.elapsed() < Duration::from_secs(2), "it does not listen");
        thread::sleep(Duration::from_millis(10));
    }
    (app, port)
}

fn started(how: How) -> (App, Obs) {
    let (mut app, port) = wait_for_obs(limits(60, 1080, 8000));
    let obs = Obs::stream(port, how);
    app.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
    (app, obs)
}

/// Puts a stream in a call, with the first key in use.
fn share(app: &mut App, room: &str) {
    app.say(json!({ "key": { "slot": 0, "key": hex(FIRST) } }));
    app.say(to_server(share_token(room)));
    app.expect(json!({ "is": "connected" }));
    app.say(json!({ "use": { "slot": 0 } }));
}

#[tokio::test(flavor = "multi_thread")]
async fn only_those_with_the_key_see_the_stream() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let stranger = Viewer::join(&room, "stranger", &[(0, SECOND)]).await;
    let (mut app, obs) = started(NORMAL);
    share(&mut app, &room);
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    app.wait(3).await;
    assert!(watcher.packets().await > 0);
    assert_eq!((watcher.right(), stranger.right()), (0, 0));
    assert_eq!(friend.size.load(Relaxed), 360);
    assert_eq!(friend.wrong.load(Relaxed), 0);
    // Someone who comes later has to wait for the next key frame.
    let late = Viewer::join(&room, "late", &[(0, FIRST)]).await;
    late.sees_more().await;

    obs.end();
    app.expect(json!({ "is": "ended", "why": "stream_ended" }));
    app.end();
    friend.sees_it_leave().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn the_sound_goes_along_with_a_key_of_its_own() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    // Each of these has only one kind of key, and tries it on both tracks.
    let sees = Viewer::join(&room, "sees", &[(0, FIRST), (1, SECOND)]).await;
    let hears = Viewer::join(&room, "hears", &[(0, SOUND), (1, NEXT_SOUND)]).await;
    let removed = Viewer::join(&room, "removed", &[(0, SOUND)]).await;
    let (mut app, _obs) = started(NORMAL);
    share_with_sound(&mut app, token_with_sound(&room));
    sees.sees_more().await;
    hears.hears_more(&mut app).await;
    removed.hears_more(&mut app).await;
    let noise = sees.noise.load(Relaxed);
    let names = hears.tracks();
    assert_eq!(names[1], (TrackSource::Screenshare, TRACK.to_string()));
    assert_eq!(names[0], (TrackSource::ScreenshareAudio, SOUND_NAME.to_string()));

    let new = json!({ "slot": 1, "key": hex(SECOND), "sound": hex(NEXT_SOUND) });
    app.say(json!({ "key": new }));
    app.say(json!({ "use": { "slot": 1 } }));
    app.wait(1).await;
    let heard = removed.tones();
    sees.sees_more().await;
    hears.hears_more(&mut app).await;
    app.wait(2).await;
    assert_eq!(removed.tones(), heard);
    assert_eq!((sees.tones(), hears.right(), watcher.tones()), (0, 0, 0));
    // The watcher takes the encrypted sound for real sound, and hears only noise.
    assert!(watcher.noise.load(Relaxed) > 0);
    // The kit can play a moment of it to anyone, before it attaches the decryption.
    assert_eq!(sees.noise.load(Relaxed), noise);

    // Both stop together.
    app.say(json!({ "use": { "slot": null } }));
    app.wait(1).await;
    let heard = hears.tones();
    app.wait(3).await;
    assert_eq!(hears.tones(), heard);
}

#[test]
fn the_media_server_learns_nothing_from_the_sound() {
    let room = room();
    let (mut app, _obs) = started(NORMAL);
    share_with_sound(&mut app, token_with_sound(&room));
    // More than one round of tones and silence.
    let watched = thread::spawn(move || overhear(&room, Codec::Opus, 150));
    while !watched.is_finished() {
        app.say(json!("alive"));
        thread::sleep(Duration::from_millis(500));
    }
    let packets = watched.join().unwrap();
    let mut sizes: Vec<_> = packets.iter().map(Vec::len).collect();
    sizes.sort();
    sizes.dedup();
    // 160 kbps, and what the encryption adds.
    assert!(sizes.len() == 1 && (400..440).contains(&sizes[0]), "{sizes:?}");
}

/// Passes everything on between one app and the media server, but changes the answers about
/// sound. Gives its address.
fn dishonest_server(change: fn(&mut SessionDescription)) -> String {
    let door = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = format!("ws://{}", door.local_addr().unwrap());
    thread::spawn(move || {
        let mut request = None;
        let keep = |asked: &Request, answer: Response| {
            request = Some(asked.clone());
            Ok(answer)
        };
        let mut app = accept_hdr(door.accept().unwrap().0, keep).unwrap();
        let request = request.unwrap();
        let mut asked = format!("{}{}", server(), request.uri()).into_client_request().unwrap();
        if let Some(token) = request.headers().get("Authorization") {
            asked.headers_mut().insert("Authorization", token.clone());
        }
        let place = TcpStream::connect(server().strip_prefix("ws://").unwrap()).unwrap();
        let (mut real, _) = tungstenite::client(asked, place).unwrap();
        for socket in [app.get_ref(), real.get_ref()] {
            socket.set_read_timeout(Some(TURN)).unwrap();
        }
        // Until one of them goes away.
        while let (Ok(from_app), Ok(from_real)) = (next(&mut app), next(&mut real)) {
            if let Some(message) = from_app {
                let _ = real.send(message);
            }
            let Some(mut message) = from_real else { continue };
            if let Message::Binary(signal) = &message {
                let mut signal = SignalResponse::decode(signal.clone()).unwrap();
                if let Some(signal_response::Message::Answer(answer)) = &mut signal.message
                    && answer.sdp.contains("m=audio")
                {
                    change(answer);
                    message = Message::Binary(signal.encode_to_vec().into());
                }
            }
            let _ = app.send(message);
        }
    });
    address
}

/// What came on a connection, if there was something soon.
fn next(socket: &mut WebSocket<TcpStream>) -> Result<Option<Message>, tungstenite::Error> {
    match socket.read() {
        Ok(message) => Ok(Some(message)),
        Err(tungstenite::Error::Io(error))
            if matches!(error.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) =>
        {
            Ok(None)
        }
        Err(error) => Err(error),
    }
}

/// Leaves only codecs whose packets show when it is quiet.
fn without_opus(answer: &mut SessionDescription) {
    let mut is_sound = false;
    let mut edited = String::new();
    for line in answer.sdp.lines() {
        if line.starts_with("m=") {
            is_sound = line.starts_with("m=audio");
        }
        if !is_sound {
            edited.push_str(&format!("{line}\r\n"));
        } else if line.starts_with("m=") {
            let start: Vec<_> = line.split(' ').take(3).collect();
            edited.push_str(&format!("{} 0 13\r\n", start.join(" ")));
            edited.push_str("a=rtpmap:0 PCMU/8000\r\na=rtpmap:13 CN/8000\r\n");
        } else if !["a=rtpmap:", "a=fmtp:", "a=rtcp-fb:"].iter().any(|kind| line.starts_with(kind))
        {
            edited.push_str(&format!("{line}\r\n"));
        }
    }
    answer.sdp = edited;
}

/// The media server must not get the sound in a way that shows when it is quiet.
#[test]
fn sends_nothing_when_the_media_server_wants_other_sound() {
    let provisional = |answer: &mut SessionDescription| answer.r#type = "pranswer".into();
    let also_quiet = |answer: &mut SessionDescription| {
        let opus = answer.sdp.lines().find_map(|line| line.strip_suffix(" opus/48000/2"));
        let line = format!("{} opus/48000/2\r\n", opus.unwrap());
        let both = format!("{line}a=rtpmap:13 CN/8000\r\n");
        answer.sdp = answer.sdp.replace(&line, &both);
        let start = answer.sdp.find("m=audio").unwrap();
        let end = start + answer.sdp[start..].find("\r\n").unwrap();
        answer.sdp.insert_str(end, " 13");
    };
    let wrong = json!({ "is": "ended", "why": "wrong_codec" });
    for (address, report) in [
        (dishonest_server(|_| {}), json!({ "is": "encrypted" })),
        // WebRTC also sends after an answer that is not final.
        (dishonest_server(provisional), json!({ "is": "lost" })),
        (dishonest_server(without_opus), wrong.clone()),
        (dishonest_server(also_quiet), wrong),
    ] {
        let room = room();
        let (mut app, _obs) = started(NORMAL);
        app.say(json!({ "key": { "slot": 0, "key": hex(FIRST), "sound": hex(SOUND) } }));
        app.say(json!({ "connect":
            { "address": address, "token": token_with_sound(&room), "track": TRACK, "sound": SOUND_NAME } }));
        app.expect(json!({ "is": "connected" }));
        app.say(json!({ "use": { "slot": 0 } }));
        app.expect(report);
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn only_the_picture_goes_when_the_person_may_not_speak() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let (mut app, _obs) = started(NORMAL);
    share_with_sound(&mut app, share_token(&room));
    friend.sees_more().await;
    app.wait(3).await;
    assert_eq!(friend.tracks().len(), 1);
    assert!(app.reports.is_empty(), "{:?}", app.reports);
}

#[test]
fn the_media_server_can_read_no_picture() {
    let room = room();
    let (mut app, _obs) = started(How { hides: true, ..NORMAL });
    share(&mut app, &room);
    app.expect(json!({ "is": "encrypted" }));
    let watched = thread::spawn(move || overhear(&room, Codec::H264, 60));
    while !watched.is_finished() {
        app.say(json!("alive"));
        thread::sleep(Duration::from_millis(500));
    }
    let sent = frames();
    let first = units(&sent[0]);
    // Kept: the parameter sets of the clip, whole.
    let sets: Vec<_> = first.iter().filter(|unit| [7, 8].contains(&(unit[0] & 31))).collect();
    let pictures: Vec<_> = sent.iter().map(|frame| *units(frame).last().unwrap()).collect();
    assert!(pictures.iter().any(|picture| picture.len() > 100));
    let mut key_frames = 0;
    for frame in watched.join().unwrap() {
        let parts = units(&frame);
        // With encryption, the rest of a frame is all one slice.
        let (slice, before) = parts.split_last().unwrap();
        assert!([1, 5].contains(&(slice[0] & 31)), "{parts:?}");
        if !before.is_empty() {
            key_frames += 1;
            assert_eq!(before.iter().collect::<Vec<_>>(), sets);
        }
        for text in [SECRET, b"x264"] {
            assert!(!contains(&frame, text));
        }
        // Only its first two bytes are as they were.
        for part in pictures.iter().flat_map(|picture| picture[2..].as_chunks::<8>().0) {
            assert!(!contains(slice, part));
        }
    }
    assert!(key_frames > 0);
}

#[tokio::test(flavor = "multi_thread")]
async fn sends_nothing_without_a_key() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    let (mut app, _obs) = started(NORMAL);
    app.say(to_server(share_token(&room)));
    app.expect(json!({ "is": "connected" }));
    app.wait(3).await;
    assert_eq!(watcher.packets().await, 0);
    // A slot that has no key is no better.
    app.say(json!({ "use": { "slot": 5 } }));
    app.expect(json!({ "is": "ended", "why": "not_encrypted" }));
    assert_eq!(watcher.packets().await, 0);
}

#[tokio::test(flavor = "multi_thread")]
async fn holds_the_picture_and_goes_on_with_a_new_key() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST), (1, SECOND)]).await;
    let removed = Viewer::join(&room, "removed", &[(0, FIRST)]).await;
    let (mut app, _obs) = started(NORMAL);
    share(&mut app, &room);
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    removed.sees_more().await;

    app.say(json!({ "hold": true }));
    app.wait(1).await;
    let packets = friend.packets().await;
    app.wait(2).await;
    assert_eq!(friend.packets().await, packets);
    app.say(json!({ "key": { "slot": 1, "key": hex(SECOND) } }));
    app.say(json!({ "use": { "slot": 1 } }));
    app.say(json!({ "hold": false }));
    let seen = removed.right();
    friend.sees_more().await;
    app.wait(1).await;
    assert_eq!(removed.right(), seen);
    assert_eq!(friend.wrong.load(Relaxed), 0);
}

#[tokio::test(flavor = "multi_thread")]
async fn takes_obs_back_after_a_crash() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let (mut app, obs) = started(NORMAL);
    share(&mut app, &room);
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    // A second one can't push the first one out.
    let port = obs.port;
    let offer = "v=0\r\na=rtpmap:96 H264/90000\r\n";
    assert!(ask(port, "POST /obs", PASSWORD, offer).contains(" 409 "));
    friend.sees_more().await;

    obs.crash();
    let start = Instant::now();
    while ask(port, "POST /obs", PASSWORD, "nothing").contains(" 409 ") {
        assert!(start.elapsed() < Duration::from_secs(30), "it still waits for the first one");
        app.wait(1).await;
    }
    app.expect(json!({ "is": "problem", "what": "settings" }));
    let _obs = Obs::stream(port, NORMAL);
    friend.sees_more().await;
}

#[test]
fn says_what_is_wrong() {
    let (mut app, port) = wait_for_obs(limits(60, 1080, 8000));
    assert!(ask(port, "POST /obs", "wrong", "").contains(" 401 "));
    app.expect(json!({ "is": "problem", "what": "password" }));
    let offer = "v=0\r\na=rtpmap:96 H265/90000\r\n";
    assert!(ask(port, "POST /obs", PASSWORD, offer).contains(" 415 "));
    app.expect(json!({ "is": "problem", "what": "settings" }));
    for _ in 1..10 {
        assert!(ask(port, "POST /obs", "wrong", "").contains(" 401 "));
    }
    assert!(ask(port, "POST /obs", PASSWORD, offer).contains(" 429 "));

    // Another one can't have the same port.
    let mut other = App::start_with(|command| command);
    other.say(json!({ "receive": { "name": NAME, "limits": limits(60, 1080, 8000) } }));
    other.say(json!({ "open": { "port": port, "password": PASSWORD } }));
    other.expect(json!({ "is": "ended", "why": "port_taken" }));
}

#[test]
fn ends_a_stream_that_is_more_than_the_server_allows() {
    for (limits, why) in [
        (limits(60, 240, 8000), "too_tall"),
        (limits(15, 1080, 8000), "too_fast"),
        (limits(60, 1080, 10), "too_much_data"),
    ] {
        let (mut app, port) = wait_for_obs(limits);
        let _obs = Obs::stream(port, NORMAL);
        if why != "too_tall" {
            app.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
        }
        app.expect(json!({ "is": "ended", "why": why }));
    }
}

#[test]
fn no_web_page_can_keep_obs_out() {
    let (mut app, port) = wait_for_obs(limits(60, 1080, 8000));
    // What a page can send without asking first, for example to show a picture from here.
    for _ in 0..11 {
        let mut door = TcpStream::connect(("127.0.0.1", port)).unwrap();
        write!(door, "GET /obs HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n").unwrap();
        let mut answer = String::new();
        door.read_to_string(&mut answer).unwrap();
        assert!(answer.contains(" 401 "), "{answer}");
    }
    let _obs = Obs::stream(port, NORMAL);
    app.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
}

#[test]
fn says_when_obs_has_no_password() {
    let (mut app, port) = wait_for_obs(limits(60, 1080, 8000));
    let mut door = TcpStream::connect(("127.0.0.1", port)).unwrap();
    write!(door, "POST /obs HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n").unwrap();
    app.expect(json!({ "is": "problem", "what": "password" }));
}

#[test]
fn says_when_obs_has_another_service() {
    let (mut app, port) = wait_for_obs(limits(60, 1080, 8000));
    // How OBS begins with the service "Custom...", whatever the address says.
    let mut hello = [0; 1537];
    hello[0] = 3;
    let mut door = TcpStream::connect(("127.0.0.1", port)).unwrap();
    door.write_all(&hello).unwrap();
    app.expect(json!({ "is": "problem", "what": "service" }));
    let _obs = Obs::stream(port, NORMAL);
    app.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
}

#[test]
fn takes_nothing_with_another_certificate() {
    let (mut app, port) = wait_for_obs(limits(60, 1080, 8000));
    let how = How { is_foreign: true, ..NORMAL };
    thread::spawn(move || send(port, how, &AtomicBool::new(false), &mpsc::channel().0));
    let start = Instant::now();
    while start.elapsed() < Duration::from_secs(3) {
        app.say(json!("alive"));
        thread::sleep(Duration::from_millis(500));
    }
    assert!(app.reports.is_empty(), "{:?}", app.reports);
}

#[test]
fn says_when_key_frames_are_rare() {
    let (mut app, port) = wait_for_obs(limits(60, 1080, 8000));
    // The whole clip takes 6 seconds, and has one key frame.
    let _obs = Obs::stream(port, How { rate: 5, ..NORMAL });
    app.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
    app.expect(json!({ "is": "problem", "what": "key_frames" }));
}

/// Whether another program of the same person could read its memory.
#[cfg(target_os = "linux")]
fn can_be_read(part: u32) -> bool {
    let memory = std::fs::metadata(format!("/proc/{part}/mem")).unwrap();
    let limits = std::fs::read_to_string(format!("/proc/{part}/limits")).unwrap();
    let dump = limits.lines().find(|line| line.starts_with("Max core file size")).unwrap();
    std::os::unix::fs::MetadataExt::uid(&memory) != 0 || !dump.contains(" 0 ")
}

#[cfg(target_os = "windows")]
fn can_be_read(part: u32) -> bool {
    use std::ptr::{null, null_mut};
    use windows_sys::Win32::Foundation::CloseHandle;
    use windows_sys::Win32::Security::{
        AdjustTokenPrivileges, LookupPrivilegeValueW, SE_DEBUG_NAME, TOKEN_ADJUST_PRIVILEGES,
        TOKEN_PRIVILEGES,
    };
    use windows_sys::Win32::System::Threading::{
        GetCurrentProcess, OpenProcess, OpenProcessToken, PROCESS_VM_READ, PROCESS_VM_WRITE,
        PROCESS_WRITE_DAC,
    };
    // An administrator can have the right to look into every process. Other programs of the
    // same person don't, so give it up. Only that one: the programs we start get what is left.
    // SAFETY: the token is open while we use it, and only `token` and `debug` are written.
    unsafe {
        let mut token = null_mut();
        // No attributes mean that it is off.
        let mut debug = TOKEN_PRIVILEGES { PrivilegeCount: 1, ..Default::default() };
        let name = SE_DEBUG_NAME;
        assert_ne!(LookupPrivilegeValueW(null(), name, &mut debug.Privileges[0].Luid), 0);
        assert_ne!(OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES, &mut token), 0);
        assert_ne!(AdjustTokenPrivileges(token, 0, &debug, 0, null_mut(), null_mut()), 0);
        CloseHandle(token);
    }
    // SAFETY: each handle is closed once, if there is one.
    [PROCESS_VM_READ, PROCESS_VM_WRITE, PROCESS_WRITE_DAC].into_iter().any(|right| unsafe {
        let process = OpenProcess(right, 0, part);
        !process.is_null() && CloseHandle(process) != 0
    })
}

#[test]
fn hides_its_memory_before_it_takes_the_password() {
    let mut app = App::start_with(|command| command);
    app.say(json!("alive"));
    if cfg!(windows) {
        assert!(can_be_read(app.part.id()));
    }
    app.say(json!({ "receive": { "name": NAME, "limits": limits(60, 1080, 8000) } }));
    assert!(!can_be_read(app.part.id()));
}

#[test]
fn takes_the_same_port_again() {
    let port = free_port();
    for _ in 0..3 {
        let mut app = App::start_with(|command| command);
        app.say(json!({ "receive": { "name": NAME, "limits": limits(60, 1080, 8000) } }));
        app.say(json!({ "open": { "port": port, "password": PASSWORD } }));
        let obs = Obs::stream(port, NORMAL);
        app.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
        obs.end();
        app.expect(json!({ "is": "ended", "why": "stream_ended" }));
        app.end();
    }
}

#[test]
fn takes_commands_only_in_order() {
    let receive = json!({ "receive": { "name": NAME, "limits": limits(60, 1080, 8000) } });
    let open = json!({ "open": { "port": free_port(), "password": PASSWORD } });
    for commands in [
        vec![open.clone()],
        vec![receive.clone(), receive.clone()],
        vec![receive.clone(), open.clone(), open.clone()],
        // OBS has scenes for this.
        vec![receive.clone(), json!({ "cover": { "color": [0, 0, 0] } })],
        vec![receive.clone(), json!({ "cover": null })],
        // No key or token before there is a stream.
        vec![receive.clone(), json!({ "key": { "slot": 0, "key": hex(FIRST) } })],
        vec![
            receive,
            open,
            json!({ "connect": { "address": "ws://127.0.0.1:1", "token": "t", "track": "w" } }),
        ],
    ] {
        let mut app = App::start_with(|command| command);
        let (last, before) = commands.split_last().unwrap();
        for command in before {
            app.say(command.clone());
        }
        app.write(last.clone());
        app.expect(json!({ "is": "ended", "why": "not_understood" }));
    }
}

/// Needs a real OBS that streams 30 frames in a second to http://127.0.0.1:47009/obs with
/// PASSWORD, and has a key frame every second. See the README.
#[tokio::test(flavor = "multi_thread")]
#[ignore = "needs a real OBS"]
async fn with_a_real_obs() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = App::start_with(|command| command);
    app.say(json!({ "receive": { "name": NAME, "limits": limits(60, 1080, 20000) } }));
    app.say(json!({ "open": { "port": 47009, "password": PASSWORD } }));
    let start = Instant::now();
    while app.reports.is_empty() {
        assert!(start.elapsed() < Duration::from_secs(60), "no stream");
        app.wait(1).await;
    }
    println!("{}", app.reports.pop_front().unwrap());
    share(&mut app, &room);
    app.expect(json!({ "is": "encrypted" }));
    app.wait(5).await;
    let seen = || friend.right() + friend.wrong.load(Relaxed);
    let before = seen();
    app.wait(20).await;
    let count = seen() - before;
    println!("{count} pictures in 20 seconds, {} lines", friend.size.load(Relaxed));
    println!("{:?}", app.reports);
    assert!(count > 550);
}
