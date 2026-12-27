//! Streams into the share part as OBS does, against a real media server.

mod common;

use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream, UdpSocket};
use std::sync::atomic::{AtomicBool, Ordering::Relaxed};
use std::sync::{Arc, mpsc};
use std::thread;
use std::time::{Duration, Instant};

use null9_share::obs::receiver::certificate;
use serde_json::{Value, json};
use str0m::change::SdpAnswer;
use str0m::media::{Direction, MediaKind, MediaTime};
use str0m::net::{Protocol, Receive};
use str0m::{Candidate, Event, Input, Output, RtcConfig};

use common::{App, FIRST, NAME, SECOND, Viewer, hex, room, server, share_token};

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
}

const NORMAL: How = How { frames: 30, rate: 30 };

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

fn send(port: u16, how: How, stop: &AtomicBool, ready: &mpsc::Sender<()>) {
    let mut rtc = RtcConfig::new()
        .set_crypto_provider(Arc::new(str0m_rust_crypto::default_provider()))
        .set_dtls_cert(certificate().unwrap())
        .clear_codecs()
        .enable_opus(true, false)
        .enable_h264(true)
        .build(Instant::now());
    let socket = UdpSocket::bind("127.0.0.1:0").unwrap();
    let address = socket.local_addr().unwrap();
    rtc.add_local_candidate(Candidate::host(address, "udp").unwrap());
    let mut change = rtc.sdp_api();
    change.add_media(MediaKind::Audio, Direction::SendOnly, None, None, None);
    let video = change.add_media(MediaKind::Video, Direction::SendOnly, None, None, None);
    let (offer, pending) = change.apply().unwrap();
    let answer = ask(port, "POST /obs", PASSWORD, &offer.to_sdp_string());
    let (head, body) = answer.split_once("\r\n\r\n").unwrap();
    assert!(head.starts_with("HTTP/1.1 201 "), "{head}");
    assert!(head.contains("\r\nLocation: /obs/stream"), "{head}");
    let answer = SdpAnswer::from_sdp_string(body).unwrap();
    rtc.sdp_api().accept_answer(pending, answer).unwrap();

    let frames = frames();
    let mut connected = None;
    let mut count = 0_u32;
    let mut buffer = [0; 2000];
    while !stop.load(Relaxed) {
        let mut until = match rtc.poll_output().unwrap() {
            Output::Timeout(until) => until,
            Output::Transmit(packet) => {
                let _ = socket.send_to(&packet.contents, packet.destination);
                continue;
            }
            Output::Event(Event::Connected) => {
                connected = Some(Instant::now());
                let _ = ready.send(());
                continue;
            }
            Output::Event(_) => continue,
        };
        let now = Instant::now();
        if let Some(connected) = connected {
            let next = connected + Duration::from_secs(1) * count / how.rate;
            if next <= now {
                let time = MediaTime::from_90khz(u64::from(count * 90000 / how.rate));
                let frame = frames[count as usize % how.frames].clone();
                let writer = rtc.writer(video).unwrap();
                let kind = writer.payload_params().next().unwrap().pt();
                writer.write(kind, now, time, frame).unwrap();
                count += 1;
                continue;
            }
            until = until.min(next);
        }
        let wait = until.saturating_duration_since(now);
        if wait.is_zero() {
            rtc.handle_input(Input::Timeout(now)).unwrap();
            continue;
        }
        socket.set_read_timeout(Some(wait)).unwrap();
        let received = socket.recv_from(&mut buffer);
        let now = Instant::now();
        let input = match received {
            Ok((length, source)) => Input::Receive(
                now,
                Receive {
                    proto: Protocol::Udp,
                    source,
                    destination: address,
                    contents: buffer[..length].try_into().unwrap(),
                },
            ),
            Err(_) => Input::Timeout(now),
        };
        rtc.handle_input(input).unwrap();
    }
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
    app.say(json!({ "connect": { "address": server(), "token": share_token(room) } }));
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
async fn sends_nothing_without_a_key() {
    let room = room();
    let watcher = Viewer::join(&room, "watcher", &[]).await;
    let (mut app, _obs) = started(NORMAL);
    app.say(json!({ "connect": { "address": server(), "token": share_token(&room) } }));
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
fn says_when_key_frames_are_rare() {
    let (mut app, port) = wait_for_obs(limits(60, 1080, 8000));
    // The whole clip takes 6 seconds, and has one key frame.
    let _obs = Obs::stream(port, How { rate: 5, ..NORMAL });
    app.expect(json!({ "is": "chosen", "width": 640, "height": 360 }));
    app.expect(json!({ "is": "problem", "what": "key_frames" }));
}

#[test]
fn takes_commands_only_in_order() {
    let receive = json!({ "receive": { "name": NAME, "limits": limits(60, 1080, 8000) } });
    let open = json!({ "open": { "port": free_port(), "password": PASSWORD } });
    for commands in [
        vec![open.clone()],
        vec![receive.clone(), receive.clone()],
        vec![receive.clone(), open.clone(), open.clone()],
        // No key or token before there is a stream.
        vec![receive.clone(), json!({ "key": { "slot": 0, "key": hex(FIRST) } })],
        vec![receive, open, json!({ "connect": { "address": "ws://127.0.0.1:1", "token": "t" } })],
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
