//! Records real sound, which a real sound server plays, and sends it with a made-up picture.
//! It needs PulseAudio with a speaker, which can be a made-up one, as the README says.

#![cfg(target_os = "linux")]

mod common;

use std::f64::consts::TAU;
use std::io::Write;
use std::process::{Child, Command, Stdio};
use std::sync::atomic::Ordering::Relaxed;
use std::thread;

use livekit::track::TrackSource;
use serde_json::{Value, json};
use tokio::sync::Mutex;

use common::{
    App, FIRST, NAME, SECOND, SOUND, SOUND_NAME, TONES, TRACK, Viewer, limits, room, share_token,
    share_with_sound, token_with_sound,
};

/// For tests that listen. Each hears what the whole computer plays, so there can be one at a time.
static LISTENS: Mutex<()> = Mutex::const_new(());

/// Another program that plays a tone on each side until it is dropped.
struct Player(Child);

impl Player {
    fn play(tones: [f64; 2]) -> Self {
        let mut program = Command::new("pacat")
            .args(["--playback", "--raw", "--format=s16ne", "--rate=48000", "--channels=2"])
            .args(["--latency-msec=50"])
            .stdin(Stdio::piped())
            .spawn()
            .expect("no pacat: install PulseAudio's tools");
        let mut input = program.stdin.take().unwrap();
        thread::spawn(move || {
            for at in 0.. {
                let sample = |tone| (f64::sin(TAU * tone * f64::from(at) / 48_000.0) * 9e3) as i16;
                let both = tones.map(sample).map(i16::to_ne_bytes);
                // It fails once the program has ended.
                if input.write_all(both.as_flattened()).is_err() {
                    break;
                }
            }
        });
        Self(program)
    }
}

impl Drop for Player {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

/// Starts a share that records everything but what `without` plays.
fn start(without: u32, set: impl FnOnce(&mut Command) -> &mut Command) -> App {
    let mut app = App::start_with(set);
    app.say(start_command(without));
    app
}

fn start_command(without: u32) -> Value {
    json!({ "start": { "name": NAME, "cursor": true, "limits": limits(180),
        "sound_without": without } })
}

fn chosen() -> Value {
    json!({ "is": "chosen", "width": 640, "height": 360 })
}

#[tokio::test(flavor = "multi_thread")]
async fn sends_what_the_computer_plays_but_not_the_call() {
    let _alone = LISTENS.lock().await;
    let room = room();
    let hears = Viewer::join(&room, "hears", &[(0, SOUND)]).await;
    let sees = Viewer::join(&room, "sees", &[(0, FIRST)]).await;
    let stranger = Viewer::join(&room, "stranger", &[(0, SECOND)]).await;
    let _other = Player::play(TONES);
    // This stands in for Null9 itself. With its tones, each side would have both.
    let call = Player::play([TONES[1], TONES[0]]);
    let mut app = start(call.0.id(), |part| part.env("ENCODED_FOR", "600"));
    app.expect(json!({ "is": "encoded_by", "encoder": "nvenc" }));
    app.expect(chosen());
    share_with_sound(&mut app, token_with_sound(&room));
    hears.hears_more(&mut app).await;
    sees.sees_more().await;
    // From here on, whatever else arrives would be the call.
    let noise = hears.noise.load(Relaxed);
    app.wait(3).await;
    hears.hears_more(&mut app).await;
    assert_eq!(hears.noise.load(Relaxed), noise);
    assert_eq!((sees.tones(), stranger.tones(), stranger.right()), (0, 0, 0));
    let names = hears.tracks();
    assert_eq!(names[0], (TrackSource::ScreenshareAudio, SOUND_NAME.to_string()));
    assert_eq!(names[1], (TrackSource::Screenshare, TRACK.to_string()));

    // Nothing is left of it once there is no key.
    app.say(json!({ "use": { "slot": null } }));
    app.wait(1).await;
    let heard = hears.tones();
    app.wait(2).await;
    assert_eq!(hears.tones(), heard);
}

#[tokio::test(flavor = "multi_thread")]
async fn covers_the_sound_too_unless_the_person_keeps_it() {
    let _alone = LISTENS.lock().await;
    let room = room();
    let hears = Viewer::join(&room, "hears", &[(0, SOUND)]).await;
    let _other = Player::play(TONES);
    // This stands in for Null9 itself, and is silent.
    let call = Player::play([0.0; 2]);
    let mut app = start(call.0.id(), |part| part);
    app.expect(chosen());
    share_with_sound(&mut app, token_with_sound(&room));
    hears.hears_more(&mut app).await;

    app.say(json!({ "cover": { "color": [0, 0, 0] } }));
    app.expect(json!({ "is": "covered" }));
    app.wait(1).await;
    let (tones, noise) = (hears.tones(), hears.noise.load(Relaxed));
    app.wait(2).await;
    assert_eq!((hears.tones(), hears.noise.load(Relaxed)), (tones, noise));

    app.say(json!({ "cover": { "color": [0, 0, 0], "keeps_sound": true } }));
    app.expect(json!({ "is": "covered" }));
    hears.hears_more(&mut app).await;
    app.say(json!({ "cover": { "color": [0, 0, 0] } }));
    app.expect(json!({ "is": "covered" }));
    app.say(json!({ "cover": null }));
    hears.hears_more(&mut app).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn only_the_picture_goes_when_the_sound_is_not_allowed() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = start(std::process::id(), |part| part);
    app.expect(chosen());
    app.say(
        json!({ "key": { "slot": 0, "key": common::hex(FIRST), "sound": common::hex(SOUND) } }),
    );
    app.say(json!({ "connect": { "address": common::server(), "token": share_token(&room),
        "track": TRACK, "sound": SOUND_NAME } }));
    app.expect(json!({ "is": "connected" }));
    app.expect(json!({ "is": "no_sound", "why": "not_allowed" }));
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
    assert_eq!(friend.tracks().len(), 1);
}

#[tokio::test(flavor = "multi_thread")]
async fn goes_on_without_sound_when_it_cannot_record() {
    let room = room();
    let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
    let mut app = start(std::process::id(), |part| part.env("PULSE_SERVER", "unix:/nowhere"));
    // Before anything is chosen, so that the app never asks for a place with sound.
    app.expect(json!({ "is": "no_sound", "why": "failed" }));
    app.expect(chosen());
    app.join(&room);
    app.say(json!({ "use": { "slot": 0 } }));
    app.expect(json!({ "is": "encrypted" }));
    friend.sees_more().await;
}
