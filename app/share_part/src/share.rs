//! One share: the keys, the pictures and the connection to the media server.

use std::future::{Future, pending};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use livekit::e2ee::key_provider::{KeyDerivationAlgorithm, KeyProvider, KeyProviderOptions};
use livekit::e2ee::manager::E2eeManager;
use livekit::e2ee::{E2eeOptions, EncryptionType};
use livekit::options::{
    AudioEncoding, FecProtection, TrackPublishOptions, VideoCodec, VideoEncoding, VideoPreset,
};
use livekit::prelude::*;
use livekit::webrtc::audio_source::native::NativeAudioSource;
use livekit::webrtc::native::frame_cryptor::{EncryptionState, FrameCryptor};
use livekit::webrtc::prelude::*;
use livekit::webrtc::rtp_sender::{RtpSender, VideoEncoderBackend};
use livekit::webrtc::stats::{OutboundRtpStats, QualityLimitationReason, RtcStats};
use livekit::webrtc::video_frame::{EncodedFrameType, EncodedVideoCodec, EncodedVideoFrame};
use livekit::webrtc::video_source::EncodedRateControl;
use livekit::webrtc::video_source::native::NativeVideoSource;
use tokio::sync::mpsc::{self, UnboundedReceiver};
use tokio::sync::oneshot;
use tokio::time::{interval, sleep, timeout};

use crate::area::{Area, Scope};
use crate::capture::{KeyFrames, Picture, Ruled, Wanted};
use crate::checks::{Checks, is_allowed, is_allowed_for_sound, shrink};
use crate::cover::{Cover, Mark};
use crate::obs::h264::Frame;
use crate::obs::measure::Measure;
use crate::obs::sound::{self, Pace};
use crate::process;
use crate::protocol::{
    Encoder, Format, KEY_SLOTS, Key, Light, Limits, Report, SendLimit, Sending, Token, Why,
    WhyNoSound,
};
use crate::two_sizes::{self, LightFrames, Sent, Space, floor, light_of};

/// How long the media server may take to agree on a codec.
const AGREEING: Duration = Duration::from_secs(10);
/// The same for anything newer than H.264. A server that does not take it gives no answer.
const AGREEING_ON_NEWER: Duration = Duration::from_secs(4);

/// An encoder gets no lower goal than this. WebRTC asks for 0 when it wants a pause.
const LEAST_KBPS: u32 = 100;

/// The size of a share before its first picture.
const SIZE_BEFORE: (u32, u32) = (1280, 720);

/// The most that WebRTC may look for, in kilobits per second. A server without a limit of its
/// own allows more, but WebRTC then tests the connection with that much.
const MOST_KBPS: u32 = 100_000;

/// Twice what most people stream with. An encoder of the graphics card begins with it too.
const FIRST_ENCODED_KBPS: u32 = 12_000;

/// The same with two sizes. A larger size that waits in line is late, and the media server can't
/// move a viewer from the smaller one to it until it has caught up.
const FIRST_OF_TWO_KBPS: u32 = 4_000;

/// How long to leave WebRTC with an encoded frame before it gets another. When two come at once,
/// it drops one. The kit then sends nothing before the next key frame, and viewers see the
/// picture stop. Graphics cards that are busy with a game often finish two at once.
const APART: Duration = Duration::from_millis(4);

/// How long we wait for a connection to be closed. It may not answer any more.
const CLOSING: Duration = Duration::from_secs(1);

/// How often to tell the app how sending goes. We look about twice as often.
const TELLING: Duration = Duration::from_millis(900);

/// As in docs/watch-keys.md, for the sound of every share.
const SOUND_KBPS: u64 = 160;

/// `SCREEN_SHARE_AUDIO` in LiveKit's protocol. The kit does not give us its name.
const SHARE_SOUND: i32 = 4;

/// How old the media library's numbers about what it sent can be.
const STALE: Duration = Duration::from_millis(60);

/// How long to wait until the media library has encoded the cover. It leaves pictures waiting
/// while the connection can't take any, but only the newest one, and that is the cover.
const COVERING: Duration = Duration::from_secs(1);

pub struct Share {
    /// Our name in the call.
    name: String,
    keys: KeyProvider,
    report: Box<dyn Fn(Report) + Send + Sync>,
    state: Mutex<State>,
}

struct State {
    checks: Checks,
    limits: Limits,
    /// The size that was captured first, or that of the part that goes out.
    size: Option<(u32, u32)>,
    /// What may go out of the screen.
    scope: Scope,
    /// The size of the whole screen, for a share in part.
    screen: Option<(u32, u32)>,
    outlet: Option<Outlet>,
    /// Set while the pictures are encoded already. Otherwise the media library does it.
    encoded: Option<Encoded>,
    /// When WebRTC got the last of them.
    gave_encoded: Option<Instant>,
    /// What encodes them, as we told the app.
    encoder: Encoder,
    /// What the app wants a graphics card to make.
    format: Format,
    /// What the media server did not take.
    ruled: Ruled,
    /// Nothing if we capture the pictures ourselves.
    stream: Option<Stream>,
    /// Nothing for a share without sound.
    sound: Option<Sound>,
    /// Whether the app wants to know how sending goes.
    is_measured: bool,
    /// Set while nothing of the screen may go out.
    covered: Option<Covered>,
    /// Counts how often it was covered or uncovered.
    turn: u64,
    /// Whether the part around the mouse is enlarged.
    is_zoomed: bool,
    /// The size of the last picture that was not encoded.
    plain_size: Option<(u32, u32)>,
}

/// What goes out instead of the screen.
struct Covered {
    /// Nothing until all of it is here. Then no pictures go out.
    cover: Option<Arc<Cover>>,
    /// The cover as it was drawn last, and its size.
    drawn: Option<((u32, u32), VideoFrame<I420Buffer>)>,
    keeps_sound: bool,
}

/// What we know of pictures that are encoded already.
struct Encoded {
    format: Format,
    /// Whether the last frame went on, so that the next one can build on it.
    goes_on: bool,
    keys: KeyFrames,
    /// What the media library thinks that the connection can take. Nothing before it says so.
    kbps: Option<u32>,
    /// The smaller of two sizes, if the connection takes it.
    light: LightFrames,
    space: Space,
}

impl Encoded {
    fn new(format: Format) -> Self {
        Self {
            format,
            goes_on: false,
            keys: KeyFrames::default(),
            kbps: None,
            light: LightFrames::default(),
            space: Space::default(),
        }
    }
}

/// What we know of a stream from OBS.
struct Stream {
    measure: Measure,
    is_held: bool,
}

/// The sound from OBS, or what we recorded.
#[derive(Default)]
struct Sound {
    /// The same as for the picture.
    checks: Checks,
    pace: Pace,
}

/// What sends the pictures over the current connection.
struct Outlet {
    encryptor: FrameCryptor,
    sender: RtpSender,
    source: NativeVideoSource,
    /// What the pictures that it takes are encoded as already, if they are.
    format: Option<Format>,
    /// The smaller size that goes out too. Once this is gone, it never comes back on the same
    /// connection.
    light: Option<Light>,
    sound: Option<FrameCryptor>,
}

/// The sound on one connection.
struct SoundTrack {
    sender: RtpSender,
    source: NativeAudioSource,
    encryptor: FrameCryptor,
    /// Whether the encryption works, each time that this changes.
    works: UnboundedReceiver<bool>,
}

/// Closes a connection. We only wait a moment, but it always runs to its end: a connection is
/// never dropped half open.
async fn in_good_order(close: impl Future<Output = ()> + Send + 'static) {
    let _ = timeout(CLOSING, tokio::spawn(close)).await;
}

/// Why a connection ended.
pub enum Ended {
    /// We were asked to close it.
    Closed,
    /// It broke, or never began. The app may try again.
    Lost,
    /// Something is wrong, and the share must end.
    Wrong(Why),
}

impl<T> From<T> for Ended
where
    T: std::error::Error,
{
    fn from(_: T) -> Self {
        // The kit's own words can hold an address or a token, so they go no further.
        Ended::Lost
    }
}

impl State {
    /// What the pictures are encoded as already, if they are.
    fn format_now(&self) -> Option<Format> {
        self.encoded.as_ref().map(|encoded| encoded.format)
    }

    /// The connection, if every check has passed.
    fn open(&self) -> Option<&Outlet> {
        let takes = |outlet: &&Outlet| outlet.format == self.format_now();
        self.outlet.as_ref().filter(takes).filter(|_| self.checks.may_send())
    }

    /// What an encoded picture must show to go out.
    fn mark(&self) -> Mark {
        Mark { turn: self.turn, is_cover: self.covered.is_some() }
    }

    /// Covers the screen or shows it again. Nothing from before may go out later.
    fn change_cover(&mut self, covered: Option<Covered>) {
        let hears = |covered: &Option<Covered>| covered.as_ref().is_none_or(|now| now.keeps_sound);
        if hears(&self.covered) != hears(&covered)
            && let Some(sound) = &mut self.sound
        {
            sound.pace = Pace::default();
        }
        self.covered = covered;
        self.turn += 1;
        if let Some(encoded) = &mut self.encoded {
            // The encoder has to begin anew, and at once.
            encoded.goes_on = false;
            encoded.keys = KeyFrames::default();
            encoded.light.forget();
            encoded.space.stopped();
        }
    }

    /// Takes in the size of a screen of which nothing may go out. True if it is another one than
    /// before. The frame that the person drew then counts no more.
    fn is_resized_to(&mut self, screen: (u32, u32)) -> bool {
        if self.screen == Some(screen) {
            return false;
        }
        self.screen = Some(screen);
        self.scope = Scope::Nothing;
        if self.covered.is_none() {
            // So that nothing from before goes out later. Otherwise this comes with the next turn, and the
            // app still waits to hear that this one is covered.
            self.change_cover(None);
        }
        true
    }

    /// Sends the cover as it was drawn last, if it is here.
    fn send_cover(&self) {
        if let (Some(outlet), Some(covered)) = (self.open(), &self.covered)
            && let Some((_, frame)) = &covered.drawn
        {
            outlet.source.capture_frame(frame);
        }
    }

    fn send_plain(&mut self, mut picture: I420Buffer, scope: Scope) {
        let size = (picture.width(), picture.height());
        self.plain_size = Some(size);
        if self.covered.is_some() {
            return self.send_cover();
        }
        // It was cut before the frame moved.
        if scope != self.scope {
            return;
        }
        let Some(outlet) = self.open() else { return };
        let sent = shrink(size.0, size.1, self.limits.height);
        if sent != size {
            picture = picture.scale(sent.0 as i32, sent.1 as i32);
        }
        outlet.source.capture_frame(&VideoFrame::new(VideoRotation::VideoRotation0, picture));
    }

    /// Leaves out a frame, so that the next one can't build on it.
    fn leave_out(&mut self) {
        if let Some(encoded) = &mut self.encoded {
            encoded.goes_on = false;
        }
    }

    /// `follows` says whether everything since the last frame is here.
    fn send_encoded(
        &mut self,
        frame: &Frame,
        size: (u32, u32),
        follows: bool,
        time: i64,
        now: Instant,
    ) {
        let is_open = self.open().is_some();
        let Some(encoded) = &mut self.encoded else { return };
        // A frame that builds on one that never went out would only show a broken picture.
        encoded.goes_on = is_open && (frame.is_key || encoded.goes_on && follows);
        if !encoded.goes_on {
            encoded.light.begin_again();
            return;
        }
        if frame.is_key {
            encoded.keys.came();
            self.checks.gave_key_frame(now);
        }
        let Some(outlet) = &self.outlet else { return };
        // It takes 0 to mean now.
        let time = time.max(1);
        let sharp = to_kit(frame, encoded.format, size, time);
        if outlet.light.is_some() {
            let light = encoded.light.next();
            let light = light.as_ref().map(|(frame, size)| (frame, *size));
            let light = light.map(|(frame, size)| to_kit(frame, encoded.format, size, time));
            outlet.source.capture_encoded_pair(&sharp, light.as_ref());
        } else {
            outlet.source.capture_encoded_frame(&sharp);
        }
        self.gave_encoded = Some(Instant::now());
    }

    /// Takes in a frame of the smaller size. It goes out together with the next larger one.
    fn add_light(&mut self, frame: Frame, format: Format, size: (u32, u32), mark: Mark) {
        let is_right = mark == self.mark();
        let takes = self.open().is_some_and(|outlet| outlet.light.is_some());
        let Some(encoded) = self.encoded.as_mut().filter(|encoded| encoded.format == format) else {
            return;
        };
        if is_right && takes {
            encoded.light.add(frame, size);
        } else {
            encoded.light.begin_again();
        }
    }

    /// What we want from whoever captures from now on.
    fn wanted(&mut self, now: Instant) -> Wanted {
        let Limits { frame_rate, height, kbps, .. } = self.limits;
        let format = self.ruled.instead_of(self.format);
        let cover = self.covered.as_ref().and_then(|covered| covered.cover.clone());
        let mut wanted = Wanted {
            frame_rate,
            height,
            kbps,
            key_frame: false,
            format,
            turn: self.turn,
            scope: self.scope,
            cover,
            zoom: self.is_zoomed,
            light: None,
        };
        let open = self.open().map(|outlet| (outlet.source.clone(), outlet.light));
        let (Some((source, light)), Some(encoded)) = (open, &mut self.encoded) else {
            return wanted;
        };
        if let Some(rate) = source.take_rate_control_request() {
            encoded.kbps = Some(kbps_of(rate));
        }
        if let Some(rate) = source.take_light_rate_control_request() {
            encoded.light.kbps = Some(kbps_of(rate));
        }
        // It proves that it encrypts only once it gets something that it can use.
        if source.take_keyframe_request() || !encoded.goes_on || self.checks.needs_proof() {
            encoded.keys.need();
        }
        let first = first_kbps(self.limits, true);
        let first = light.map_or(first, |_| first.min(FIRST_OF_TWO_KBPS));
        wanted.kbps = encoded.kbps.map_or(first, |now| now.clamp(LEAST_KBPS.min(kbps), kbps));
        wanted.key_frame = encoded.keys.ask(now);
        wanted.light = light.map(|light| {
            let is_key_due = source.take_light_keyframe_request();
            encoded.light.wanted(light, is_key_due, LEAST_KBPS, now)
        });
        wanted
    }
}

impl Share {
    /// A share of pictures that we capture, and of sound that we record if it is `with_sound`.
    pub fn new(
        name: String,
        limits: Limits,
        format: Format,
        with_sound: bool,
        scope: Scope,
        report: Box<dyn Fn(Report) + Send + Sync>,
    ) -> Self {
        // As under "Media keys" in docs/call-keys.md.
        let keys = KeyProvider::new(KeyProviderOptions {
            ratchet_window_size: 0,
            failure_tolerance: -1,
            key_ring_size: i32::from(KEY_SLOTS) + 1,
            key_derivation_algorithm: KeyDerivationAlgorithm::HKDF,
            ..KeyProviderOptions::default()
        });
        let state = State {
            checks: Checks::default(),
            limits,
            size: None,
            scope,
            screen: None,
            outlet: None,
            encoded: None,
            gave_encoded: None,
            encoder: Encoder::Processor,
            format,
            ruled: Ruled::default(),
            stream: None,
            sound: with_sound.then(Sound::default),
            is_measured: false,
            covered: None,
            turn: 0,
            is_zoomed: false,
            plain_size: None,
        };
        Self { name, keys, report, state: Mutex::new(state) }
    }

    /// A share of a stream from OBS.
    pub fn of_stream(
        name: String,
        limits: Limits,
        report: Box<dyn Fn(Report) + Send + Sync>,
    ) -> Self {
        let share = Self::new(name, limits, Format::H264, true, Scope::Whole, report);
        {
            let mut state = share.state();
            state.checks = Checks::of_encoded();
            state.encoded = Some(Encoded::new(Format::H264));
            state.stream = Some(Stream { measure: Measure::new(Instant::now()), is_held: false });
        }
        share
    }

    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    pub fn has_sound(&self) -> bool {
        self.state().sound.is_some()
    }

    /// Whether this passes on what OBS sends.
    pub fn is_stream(&self) -> bool {
        self.state().stream.is_some()
    }

    /// Goes on without the sound, which could not be recorded.
    pub fn leave_out_sound(&self, why: WhyNoSound) {
        self.state().sound = None;
        (self.report)(Report::NoSound { why });
    }

    /// Puts the key of the picture and that of the sound in a slot. False if the media
    /// library refuses.
    pub fn set_keys(&self, slot: u8, key: &Key, sound: Option<&Key>) -> bool {
        let name = self.name.clone().into();
        // Without a new key, none from before may stay.
        let none = Key(rand::random());
        let sound = sound.unwrap_or(&none);
        self.keys.set_key(&name, i32::from(slot), key.0.to_vec())
            && self.keys.set_key(&E2eeManager::sound_keys(&name), i32::from(slot), sound.0.to_vec())
    }

    /// Overwrites the keys in a slot.
    pub fn forget(&self, slot: u8) -> bool {
        self.set_keys(slot, &Key(rand::random()), None)
    }

    /// Encrypts with this slot from now on, or sends nothing.
    pub fn use_slot(&self, slot: Option<u8>) {
        let mut state = self.state();
        let is_proved = state.checks.use_slot(slot, Instant::now());
        if let Some(sound) = &mut state.sound {
            sound.checks.use_slot(slot, Instant::now());
        }
        self.apply(&state, is_proved);
    }

    /// Moves the encryption to the slot that the checks allow. The caller holds the state,
    /// so that no picture goes out in between, and the app hears things in order.
    fn apply(&self, state: &State, is_proved: bool) {
        if let Some(outlet) = &state.outlet {
            let slot = state.checks.slot().unwrap_or(KEY_SLOTS);
            outlet.encryptor.set_key_index(i32::from(slot));
            if let (Some(encryptor), Some(sound)) = (&outlet.sound, &state.sound) {
                let slot = sound.checks.slot().unwrap_or(KEY_SLOTS);
                encryptor.set_key_index(i32::from(slot));
            }
        }
        if is_proved {
            (self.report)(Report::Encrypted);
        }
    }

    /// Sends no more than this from now on.
    pub fn limit(&self, limits: Limits) {
        let mut state = self.state();
        state.limits = limits;
        let State { outlet, encoded, size, .. } = &mut *state;
        if let Some(outlet) = outlet {
            let size = shrink_to(*size, limits);
            // One that is gone must not come back.
            outlet.light = outlet.light.and_then(|_| light_of(limits, size));
            limit(&outlet.sender, limits, outlet.light);
        }
        if let Some(encoded) = encoded {
            encoded.space.stopped();
        }
    }

    /// Wants graphics cards to make this from now on.
    pub fn encode_as(&self, format: Format) {
        self.state().format = format;
    }

    /// Tells the app how sending goes from now on, or stops that.
    pub fn measure(&self, is_on: bool) {
        self.state().is_measured = is_on;
    }

    /// Whether the person has chosen something. We take no key or token before that.
    pub fn has_picture(&self) -> bool {
        self.state().size.is_some()
    }

    /// What to capture from now on, for whoever has no picture to [`Share::show`].
    pub fn wanted(&self) -> Wanted {
        self.state().wanted(Instant::now())
    }

    /// Draws what covers the share for a picture of this size, unless that is done already. Not
    /// while we hold the state, because the sound and a change of keys would have to wait.
    fn draw_cover(&self, (width, height): (u32, u32)) {
        let (cover, size) = {
            let state = self.state();
            let Some(Covered { cover: Some(cover), drawn, .. }) = &state.covered else { return };
            let size = shrink(width, height, state.limits.height);
            if drawn.as_ref().is_some_and(|(drawn, _)| *drawn == size) {
                return;
            }
            (cover.clone(), size)
        };
        let drawn = Some(draw(&cover, size));
        if let Some(covered) = &mut self.state().covered
            // It may have changed meanwhile.
            && covered.cover.as_ref().is_some_and(|now| Arc::ptr_eq(now, &cover))
        {
            covered.drawn = drawn;
        }
    }

    /// Sends a captured picture, if every check has passed. It can wait a moment first, see
    /// [`APART`].
    pub fn show(&self, picture: Picture) -> Wanted {
        if let Picture::Encoded { is_light: true, frame, format, size, mark, .. } = picture {
            let mut state = self.state();
            state.add_light(frame, format, size, mark);
            return state.wanted(Instant::now());
        }
        match &picture {
            Picture::Plain { picture, .. } => {
                self.draw_cover((picture.width(), picture.height()));
            }
            // There may be no other picture to learn the size from, if it was so from the start.
            Picture::Hidden { screen } => {
                let scope = {
                    let state = self.state();
                    state.encoded.is_none().then_some(state.scope)
                };
                match scope {
                    Some(Scope::Whole) => self.draw_cover(*screen),
                    Some(Scope::Part(area)) => self.draw_cover(area.size()),
                    Some(Scope::Nothing) | None => {}
                }
            }
            _ => {}
        }
        if matches!(picture, Picture::Encoded { .. }) {
            // Not while we hold the state, because a change of keys must never wait.
            let before = self.state().gave_encoded;
            if let Some(before) = before {
                thread::sleep((before + APART).saturating_duration_since(Instant::now()));
            }
        }
        let now = Instant::now();
        let mut state = self.state();
        let (captured, encoder, format) = match &picture {
            Picture::Plain { picture, .. } => {
                ((picture.width(), picture.height()), Encoder::Processor, None)
            }
            Picture::Encoded { captured, encoder, format, .. } => {
                (*captured, *encoder, Some(*format))
            }
            Picture::SameAsBefore => {
                if let Some(encoded) = &mut state.encoded {
                    encoded.space.same_as_before();
                }
                return state.wanted(now);
            }
            Picture::Withheld { screen } => {
                self.withhold(&mut state, *screen);
                return state.wanted(now);
            }
            Picture::Hidden { screen } => {
                if state.scope != Scope::Whole {
                    self.withhold(&mut state, *screen);
                } else {
                    if state.size.is_none() {
                        self.is_chosen(&mut state, *screen);
                    }
                    Self::repeat_cover(&mut state);
                }
                return state.wanted(now);
            }
        };
        let before = state.format_now();
        if (state.encoder, before) != (encoder, format) {
            state.encoder = encoder;
            let newer = format.filter(|format| *format != Format::H264);
            (self.report)(Report::EncodedBy { encoder, format: newer });
        }
        if before != format {
            // One track can't have two kinds. The connection ends, and the app gives us a
            // token for the next one, which begins with every check.
            state.encoded = format.map(Encoded::new);
            state.checks.change_to(format.is_some());
            self.apply(&state, false);
        }
        if state.size.is_none() {
            self.is_chosen(&mut state, captured);
        }
        match picture {
            Picture::Plain { picture, scope } => state.send_plain(picture, scope),
            Picture::Encoded { frame, size, time, mark, .. } if mark == state.mark() => {
                state.send_encoded(&frame, size, true, time, now);
            }
            // It is from before a change, or the graphics card can't draw the cover.
            Picture::Encoded { .. } => state.leave_out(),
            Picture::SameAsBefore | Picture::Withheld { .. } | Picture::Hidden { .. } => {}
        }
        state.wanted(now)
    }

    fn is_chosen(&self, state: &mut State, size: (u32, u32)) {
        // The desktop has looked at us by now, and no key or token is taken before this.
        process::hide_memory();
        state.size = Some(size);
        (self.report)(Report::Chosen { width: size.0, height: size.1 });
    }

    /// Goes on without a picture of the screen, because nothing of it may go out.
    fn withhold(&self, state: &mut State, screen: (u32, u32)) {
        if state.is_resized_to(screen) {
            if state.size.is_none() {
                self.is_chosen(state, screen);
            } else {
                (self.report)(Report::Resized { width: screen.0, height: screen.1 });
            }
        }
        Self::repeat_cover(state);
    }

    /// Nothing else brings the cover to those who begin to watch.
    fn repeat_cover(state: &mut State) {
        if state.covered.is_some() && state.encoded.is_none() {
            state.send_cover();
        }
    }

    /// Lets only this part of the screen out from now on. False if the app may not ask for that now.
    pub fn place(&self, area: Area) -> bool {
        let mut state = self.state();
        match state.scope {
            Scope::Whole => return false,
            // Viewers would see it move.
            Scope::Part(_) if state.covered.is_none() => return false,
            Scope::Part(_) | Scope::Nothing => {}
        }
        // Otherwise it is from before the screen changed, and the app will hear of that.
        if state.screen == Some(area.of) {
            state.scope = Scope::Part(area);
            state.size = Some(area.size());
        }
        true
    }

    /// Whether only a part of the screen may go out.
    pub fn is_in_part(&self) -> bool {
        self.state().scope != Scope::Whole
    }

    /// Lets nothing of the screen out from now on. No pictures go out at all until
    /// [`Share::show_cover`].
    pub fn hide(&self, keeps_sound: bool) {
        self.state().change_cover(Some(Covered { cover: None, drawn: None, keeps_sound }));
    }

    /// Sends this from now on, if the screen is still hidden. Returns the turn, for
    /// [`Share::confirm_cover`].
    pub fn show_cover(&self, cover: Cover) -> u64 {
        let size = {
            let state = self.state();
            let size = state.plain_size.filter(|_| state.encoded.is_none());
            size.map(|(width, height)| shrink(width, height, state.limits.height))
        };
        // Before we hold the state again, as in `draw_cover`.
        let drawn = size.map(|size| draw(&cover, size));
        let mut state = self.state();
        if let Some(covered) = &mut state.covered {
            covered.cover = Some(Arc::new(cover));
            covered.drawn = drawn;
            if let Some(encoded) = &mut state.encoded {
                // The key frame that we asked for since `hide` showed the screen.
                encoded.keys = KeyFrames::default();
                encoded.light.forget();
            } else {
                // At once, so that the media library never repeats the last picture of the screen.
                state.send_cover();
            }
        }
        state.turn
    }

    /// Enlarges the part around the mouse from now on, or not any more.
    pub fn zoom(&self, is_wanted: bool) {
        self.state().is_zoomed = is_wanted;
    }

    /// Shows the screen again.
    pub fn uncover(&self) {
        self.state().change_cover(None);
    }

    /// What covers the share now.
    pub fn cover(&self) -> Option<Arc<Cover>> {
        self.state().covered.as_ref().and_then(|covered| covered.cover.clone())
    }

    /// Tells the app once no picture of the screen waits for the encoder any more, or after
    /// [`COVERING`], unless the share was covered or uncovered again since this turn.
    pub async fn confirm_cover(&self, turn: u64) {
        let sender = {
            let state = self.state();
            // One that was encoded already does not wait for that.
            let waits = state.encoded.is_none().then(|| state.open()).flatten();
            waits.map(|outlet| outlet.sender.clone())
        };
        if let Some(sender) = sender {
            let _ = timeout(COVERING, encoded_two_more(&sender)).await;
        }
        let state = self.state();
        if state.turn == turn {
            (self.report)(Report::Covered);
        }
    }

    /// Leaves out all pictures of a stream, or goes on. False if this is no stream.
    pub fn hold(&self, is_held: bool) -> bool {
        let mut state = self.state();
        let Some(stream) = &mut state.stream else { return false };
        stream.is_held = is_held;
        true
    }

    /// Sends a frame of a stream, if every check has passed. `follows` says whether everything
    /// since the last frame is here, and `time` is in microseconds. Returns why the
    /// share has to end, if it does.
    pub fn pass(&self, frame: &Frame, size: (u32, u32), follows: bool, time: i64) -> Option<Why> {
        let now = Instant::now();
        let mut state = self.state();
        let limits = state.limits;
        let stream = state.stream.as_mut()?;
        let is_held = stream.is_held;
        if let Some(why) = stream.measure.add(frame.data.len(), size, limits, now) {
            return Some(why);
        }
        if state.size.is_none() {
            // Before this, no viewer could show anything.
            if !frame.is_key {
                return None;
            }
            state.size = Some(size);
            (self.report)(Report::Chosen { width: size.0, height: size.1 });
        }
        if !is_held {
            state.send_encoded(frame, size, follows, time, now);
        } else {
            state.leave_out();
        }
        None
    }

    /// Takes in some sound. It goes on in `give_sound`.
    pub fn hear(&self, samples: &[i16]) {
        let mut state = self.state();
        // Silence goes out instead, so that nobody can tell from the packets.
        let is_silent = state.covered.as_ref().is_some_and(|covered| !covered.keeps_sound);
        if let Some(sound) = &mut state.sound
            && sound.checks.may_send()
            && !is_silent
        {
            sound.pace.add(samples);
        }
    }

    /// Sends the sound, as long as every check passes. It never ends by itself.
    async fn give_sound(&self, track: Option<&NativeAudioSource>) {
        let Some(track) = track else { return pending().await };
        // It makes up for turns that it missed.
        let mut turns = interval(Duration::from_millis(10));
        loop {
            turns.tick().await;
            let data = match &mut self.state().sound {
                Some(sound) if sound.checks.may_send() => sound.pace.turn(),
                Some(sound) => {
                    // Nothing from before a pause may come after it.
                    sound.pace = Pace::default();
                    continue;
                }
                None => continue,
            };
            let turn = AudioFrame {
                data: data.into(),
                sample_rate: sound::SAMPLE_RATE,
                num_channels: sound::SIDES,
                samples_per_channel: sound::SAMPLE_RATE / 100,
            };
            // It only fails for sound of another kind.
            let _ = track.capture_frame(&turn).await;
        }
    }

    /// Connects, and sends a picture called `track` until the connection ends or `closing` says
    /// so. The sound goes along if there is a name for its track, and the token
    /// allows it.
    pub async fn connect(
        &self,
        address: String,
        token: Token,
        track: &str,
        sound: Option<&str>,
        mut closing: oneshot::Receiver<()>,
    ) -> Ended {
        let mut options = RoomOptions::default();
        options.auto_subscribe = false;
        options.single_peer_connection = false;
        options.flex_fec = false;
        // The app tries again. A connection that we gave up must not.
        options.join_retries = 0;
        options.encryption = Some(E2eeOptions {
            encryption_type: EncryptionType::Gcm,
            key_provider: self.keys.clone(),
        });
        let mut connecting =
            tokio::spawn(async move { Room::connect(&address, &token.0, options).await });
        let (room, events) = tokio::select! {
            connected = &mut connecting => match connected {
                Ok(Ok(connected)) => connected,
                _ => return Ended::Lost,
            },
            _ = &mut closing => {
                in_good_order(async move {
                    if let Ok(Ok((room, _))) = connecting.await {
                        let _ = room.close().await;
                    }
                })
                .await;
                return Ended::Closed;
            }
        };
        let ended = tokio::select! {
            ended = self.send(&room, track, sound, events) => ended,
            _ = &mut closing => Ended::Closed,
        };
        {
            let mut state = self.state();
            state.checks.disconnected();
            if let Some(sound) = &mut state.sound {
                sound.checks.disconnected();
            }
            self.apply(&state, false);
            state.outlet = None;
            state.encoded = state.format_now().map(Encoded::new);
        }
        in_good_order(async move {
            let _ = room.close().await;
        })
        .await;
        ended
    }

    async fn send(
        &self,
        room: &Room,
        name: &str,
        sound: Option<&str>,
        mut events: UnboundedReceiver<RoomEvent>,
    ) -> Ended {
        // Our key is stored under our name, so a wrong one would only ever send nothing.
        if room.local_participant().identity().as_str() != self.name {
            return Ended::Wrong(Why::NotEncrypted);
        }
        (self.report)(Report::Connected);
        // When the person may not speak, only the picture goes out.
        let is_wanted = sound.is_some();
        let sound = sound.filter(|_| may_send_sound(room));
        // For a stream from OBS, the app is in the call and knows it.
        if is_wanted && sound.is_none() && self.state().stream.is_none() {
            (self.report)(Report::NoSound { why: WhyNoSound::NotAllowed });
        }
        let format = self.state().format_now();
        let (track, mut sound) = tokio::select! {
            published = self.publish(room, name, sound, format) => match published {
                Ok(tracks) => tracks,
                Err(end) => return end,
            },
            end = broken(&mut events) => return end,
        };
        let source = sound.as_ref().map(|sound| sound.source.clone());
        let giving = self.give_sound(source.as_ref());
        tokio::pin!(giving);
        let mut told: Option<Instant> = None;
        loop {
            tokio::select! {
                () = &mut giving => {}
                works = heard_of(&mut sound) => {
                    let mut state = self.state();
                    if let Some(sound) = &mut state.sound {
                        sound.checks.reported(works, Instant::now());
                    }
                    self.apply(&state, false);
                }
                event = events.recv() => match event {
                    Some(RoomEvent::E2eeStateChanged { state: reported, .. }) => {
                        let mut state = self.state();
                        let works = reported == EncryptionState::Ok;
                        let is_proved = state.checks.reported(works, Instant::now());
                        self.apply(&state, is_proved);
                    }
                    Some(event) if !is_broken(&event) => {}
                    _ => return Ended::Lost,
                },
                () = sleep(Duration::from_millis(500)) => {}
            }
            if self.has_changed() {
                return Ended::Lost;
            }
            if self.has_failed(sound.is_some()) {
                return Ended::Wrong(Why::NotEncrypted);
            }
            let stats = track.get_stats().await.unwrap_or_default();
            self.make_space(sent_so_far(&stats));
            let is_wrong = codecs_in_use(&stats).iter().any(|codec| !is_allowed(codec, format));
            if is_wrong || sound.as_ref().is_some_and(|sound| !has_only_opus(&sound.sender)) {
                return Ended::Wrong(Why::WrongCodec);
            }
            if told.is_none_or(|told| told.elapsed() >= TELLING)
                && let Some(sent) = self.measured(&stats)
            {
                told = Some(Instant::now());
                (self.report)(Report::Sent(sent));
            }
        }
    }

    /// What to tell the app about sending, if it wants to know and pictures go out. Of two
    /// sizes, both count for how much that is.
    fn measured(&self, stats: &[RtcStats]) -> Option<Sending> {
        let (goal_kbps, most_kbps) = {
            let state = self.state();
            let outlet = state.open().filter(|_| state.is_measured)?;
            let most = state.limits.kbps.min(MOST_KBPS);
            let light = outlet.light.map_or(0, |light| light.kbps.min(MOST_KBPS));
            // OBS does not follow the goal.
            let encoded = state.encoded.as_ref().filter(|_| state.stream.is_none());
            let goal = encoded.and_then(|encoded| {
                let of_light = encoded.light.kbps.unwrap_or(light).min(light);
                Some(encoded.kbps?.min(most) + of_light)
            });
            (goal, most + light)
        };
        Some(Sending { goal_kbps, most_kbps, ..sending(stats)? })
    }

    /// Stops the smaller size for good if the larger one has too little room next to it.
    fn make_space(&self, sent: Sent) {
        let mut state = self.state();
        let State { outlet, encoded, limits, .. } = &mut *state;
        let (Some(outlet), Some(encoded)) = (outlet, encoded) else { return };
        let Some(light) = outlet.light else { return };
        if !encoded.goes_on {
            encoded.space.stopped();
        } else if !encoded.space.is_enough(sent, *limits, light, Instant::now()) {
            outlet.light = None;
            limit(&outlet.sender, *limits, None);
        }
    }

    /// Whether the pictures are now of a kind that the connection can't take.
    fn has_changed(&self) -> bool {
        let state = self.state();
        state.outlet.as_ref().is_some_and(|outlet| outlet.format != state.format_now())
    }

    fn has_failed(&self, with_sound: bool) -> bool {
        let state = self.state();
        let now = Instant::now();
        state.checks.failed(now)
            || with_sound && state.sound.as_ref().is_some_and(|sound| sound.checks.failed(now))
    }

    /// Adds our tracks. Their encryption begins on the slot without a key, and moves to the
    /// real one here, once every check has passed.
    async fn publish(
        &self,
        room: &Room,
        name: &str,
        sound: Option<&str>,
        format: Option<Format>,
    ) -> Result<(LocalVideoTrack, Option<SoundTrack>), Ended> {
        let (size, limits, is_stream) = {
            let state = self.state();
            (state.size, state.limits, state.stream.is_some())
        };
        let is_encoded = format.is_some();
        let (width, height) = shrink_to(size, limits);
        let size = size.unwrap_or(SIZE_BEFORE);
        // Only what we have the card encode twice. OBS sends one size, and the processor has
        // enough to do with one.
        let light = light_of(limits, (width, height))
            .filter(|_| matches!(format, Some(Format::H264 | Format::Av1)) && !is_stream);
        let source = if is_encoded {
            NativeVideoSource::new_encoded(VideoResolution { width: size.0, height: size.1 })
        } else {
            // Until the first real picture, it makes black ones. The encryption drops those.
            NativeVideoSource::new(VideoResolution { width, height }, true)
        };
        let track =
            LocalVideoTrack::create_video_track(name, RtcVideoSource::Native(source.clone()));
        let options = TrackPublishOptions {
            source: TrackSource::Screenshare,
            video_codec: match format {
                None => VideoCodec::VP8,
                Some(Format::H264) => VideoCodec::H264,
                Some(Format::H265) => VideoCodec::H265,
                Some(Format::Av1) => VideoCodec::AV1,
            },
            video_encoder: if is_encoded {
                VideoEncoderBackend::PreEncoded
            } else {
                VideoEncoderBackend::Auto
            },
            video_encoding: Some(VideoEncoding {
                max_bitrate: u64::from(first_kbps(limits, is_encoded)) * 1000,
                max_framerate: most_frames(limits, light.is_some()),
            }),
            // Two sizes at most, and one encryptor for both. Each is a stream with a number of its
            // own, which is part of every nonce. There are no other copies: we never ask for a
            // second codec, and the media server can't stop and start a size.
            simulcast: light.is_some(),
            simulcast_layers: light.map(|light| {
                let (width, height) = shrink(width, height, Some(light.height));
                let bits = u64::from(light.kbps.min(MOST_KBPS)) * 1000;
                vec![VideoPreset::new(width, height, bits, most_frames(limits, true))]
            }),
            fec: FecProtection::default(),
            ..TrackPublishOptions::default()
        };
        let publication = room
            .local_participant()
            .publish_track(LocalTrack::Video(track.clone()), options)
            .await?;
        // Our patch to the kit attaches this. Without it, stop.
        let name = (room.local_participant().identity(), publication.sid());
        let encryptor = room.e2ee_manager().frame_cryptors().remove(&name);
        let (Some(encryptor), Some(sender)) = (encryptor, track.sender()) else {
            return Err(Ended::Wrong(Why::NotEncrypted));
        };
        let newer = format.filter(|format| *format != Format::H264);
        let patience = if newer.is_some() { AGREEING_ON_NEWER } else { AGREEING };
        let codec = timeout(patience, agreed_codec(&sender)).await;
        if let Some(newer) = newer
            && !codec.as_ref().is_ok_and(|codec| is_allowed(codec, format))
        {
            // An older media server, or one that leaves this out. H.264 works everywhere.
            self.state().ruled.out(newer);
            return Err(Ended::Lost);
        }
        if !is_allowed(&codec?, format) || !has_right_sizes(&sender, light.is_some()) {
            return Err(Ended::Wrong(Why::WrongCodec));
        }
        let sound = match sound {
            Some(name) => Some(publish_sound(room, name).await?),
            None => None,
        };
        let mut state = self.state();
        // It may have changed since we asked for the track.
        let now = light_of(state.limits, shrink_to(state.size, state.limits));
        let light = light.and(now);
        limit(&sender, state.limits, light);
        let encryptor_of_sound = sound.as_ref().map(|sound| sound.encryptor.clone());
        let is_right = state.format_now() == format;
        state.outlet =
            Some(Outlet { encryptor, sender, source, format, light, sound: encryptor_of_sound });
        if !is_right {
            // The pictures changed while we connected.
            return Err(Ended::Lost);
        }
        let is_proved = state.checks.may_start(Instant::now());
        if sound.is_some()
            && let Some(sound) = &mut state.sound
        {
            sound.checks.may_start(Instant::now());
        }
        self.apply(&state, is_proved);
        Ok((track, sound))
    }
}

/// Draws the cover at this size, ready to go out.
fn draw(cover: &Cover, size: (u32, u32)) -> ((u32, u32), VideoFrame<I420Buffer>) {
    (size, VideoFrame::new(VideoRotation::VideoRotation0, cover.draw(size)))
}

/// Adds the track for the sound. It sends nothing before its checks have passed.
async fn publish_sound(room: &Room, name: &str) -> Result<SoundTrack, Ended> {
    // Without a queue, because `Pace` is one that never runs dry.
    let source =
        NativeAudioSource::new(AudioSourceOptions::default(), sound::SAMPLE_RATE, sound::SIDES, 0);
    let track = LocalAudioTrack::create_audio_track(name, RtcAudioSource::Native(source.clone()));
    let options = TrackPublishOptions {
        source: TrackSource::ScreenshareAudio,
        audio_encoding: Some(AudioEncoding { max_bitrate: SOUND_KBPS * 1000 }),
        // Our patch to the kit asks for a constant bitrate. With these, packets would still
        // show when it is quiet.
        dtx: false,
        red: false,
        ..TrackPublishOptions::default()
    };
    let publication =
        room.local_participant().publish_track(LocalTrack::Audio(track.clone()), options).await?;
    let id = (room.local_participant().identity(), publication.sid());
    let encryptor = room.e2ee_manager().frame_cryptors().remove(&id);
    let (Some(encryptor), Some(sender)) = (encryptor, track.sender()) else {
        return Err(Ended::Wrong(Why::NotEncrypted));
    };
    timeout(AGREEING, agreed_codec(&sender)).await?;
    if !has_only_opus(&sender) {
        return Err(Ended::Wrong(Why::WrongCodec));
    }
    let (tell, works) = mpsc::unbounded_channel();
    encryptor.on_state_change(Some(Box::new(move |_, state| {
        let _ = tell.send(state == EncryptionState::Ok);
    })));
    Ok(SoundTrack { sender, source, encryptor, works })
}

/// Whether the encryption of the sound works, once there is news about it.
async fn heard_of(sound: &mut Option<SoundTrack>) -> bool {
    match sound {
        // We hold the other end for as long as the track is there.
        Some(sound) => match sound.works.recv().await {
            Some(works) => works,
            None => pending().await,
        },
        None => pending().await,
    }
}

/// Whether the token lets us send the sound of a share.
fn may_send_sound(room: &Room) -> bool {
    let permission = room.local_participant().permission();
    permission.is_some_and(|may| may.can_publish_sources.contains(&SHARE_SOUND))
}

/// Waits until the connection is of no more use.
async fn broken(events: &mut UnboundedReceiver<RoomEvent>) -> Ended {
    while let Some(event) = events.recv().await {
        if is_broken(&event) {
            break;
        }
    }
    Ended::Lost
}

/// The kit would connect again by itself. We ask the app for a new token instead, and start
/// every check from the beginning.
fn is_broken(event: &RoomEvent) -> bool {
    matches!(
        event,
        RoomEvent::Reconnecting
            | RoomEvent::Reconnected
            | RoomEvent::Disconnected { .. }
            | RoomEvent::LocalTrackUnpublished { .. }
            | RoomEvent::LocalTrackRepublished { .. }
    )
}

/// What to begin with. WebRTC takes most of it for granted until it has found out more, and a
/// stream has its size already, whatever the server allows.
fn first_kbps(limits: Limits, is_encoded: bool) -> u32 {
    limits.kbps.min(if is_encoded { FIRST_ENCODED_KBPS } else { MOST_KBPS })
}

/// Without a `light`, the smaller size stops if there is one.
fn limit(sender: &RtpSender, limits: Limits, light: Option<Light>) {
    let bits = |kbps: u32| Some(u64::from(kbps.min(MOST_KBPS)) * 1000);
    let mut parameters = sender.parameters();
    let has_two = parameters.encodings.len() > 1;
    for encoding in &mut parameters.encodings {
        if has_two && encoding.rid == two_sizes::NAME {
            encoding.active = light.is_some();
            encoding.max_bitrate = light.map_or(encoding.max_bitrate, |light| bits(light.kbps));
        } else {
            encoding.max_bitrate = bits(limits.kbps);
            encoding.min_bitrate = light.and_then(|light| bits(floor(limits, light)));
        }
        encoding.max_framerate = Some(most_frames(limits, has_two));
    }
    // It can only fail when the connection is on its way out.
    let _ = sender.set_parameters(parameters);
}

/// With two sizes, WebRTC leaves out frames that come faster than this, and each costs a key
/// frame. Whoever captures keeps to the limit already, but two can still come [`APART`].
fn most_frames(limits: Limits, has_two: bool) -> f64 {
    if has_two { 2.0 / APART.as_secs_f64() } else { f64::from(limits.frame_rate) }
}

/// What a capture of this size goes out as.
fn shrink_to(size: Option<(u32, u32)>, limits: Limits) -> (u32, u32) {
    let (width, height) = size.unwrap_or(SIZE_BEFORE);
    shrink(width, height, limits.height)
}

fn to_kit(frame: &Frame, format: Format, size: (u32, u32), time: i64) -> EncodedVideoFrame<'_> {
    EncodedVideoFrame {
        codec: match format {
            Format::H264 => EncodedVideoCodec::H264,
            Format::H265 => EncodedVideoCodec::H265,
            Format::Av1 => EncodedVideoCodec::AV1,
        },
        payload: &frame.data,
        timestamp_us: time,
        frame_type: if frame.is_key { EncodedFrameType::Key } else { EncodedFrameType::Delta },
        resolution: VideoResolution { width: size.0, height: size.1 },
        frame_metadata: None,
    }
}

fn kbps_of(rate: EncodedRateControl) -> u32 {
    (rate.target_bitrate_bps / 1000).try_into().unwrap_or(u32::MAX)
}

/// Whether the picture goes out once, or exactly in the two sizes that we asked for.
fn has_right_sizes(sender: &RtpSender, has_light: bool) -> bool {
    let encodings = sender.parameters().encodings;
    let small = encodings.iter().filter(|encoding| encoding.rid == two_sizes::NAME).count();
    (encodings.len(), small) == if has_light { (2, 1) } else { (1, 0) }
}

/// The codec that we and the media server agreed on, once they have. WebRTC encodes with the
/// first one of the list.
async fn agreed_codec(sender: &RtpSender) -> String {
    loop {
        if let Some(codec) = sender.parameters().codecs.first() {
            return codec.mime_type.clone();
        }
        sleep(Duration::from_millis(20)).await;
    }
}

/// Whether nothing but Opus was agreed on. The media server can name codecs that we never
/// offered, and WebRTC takes them.
fn has_only_opus(sender: &RtpSender) -> bool {
    sender.parameters().codecs.iter().all(|codec| is_allowed_for_sound(&codec.mime_type))
}

/// Waits until the media library has encoded two pictures from after this began. The first can
/// have been in the works before. It drops all others that waited when a newer one came.
async fn encoded_two_more(sender: &RtpSender) {
    sleep(STALE).await;
    let mut first = None;
    loop {
        if let Some(now) = encoded_so_far(sender).await
            && now >= *first.get_or_insert(now) + 2
        {
            return;
        }
        sleep(STALE / 4).await;
    }
}

async fn encoded_so_far(sender: &RtpSender) -> Option<u32> {
    let stats = sender.get_stats().await.ok()?;
    stats.iter().find_map(|stats| match stats {
        RtcStats::OutboundRtp(outbound) => Some(outbound.outbound.frames_encoded),
        _ => None,
    })
}

/// The codecs that pictures really go out with, or nothing before the first one.
fn codecs_in_use(stats: &[RtcStats]) -> Vec<&str> {
    outgoing(stats).filter_map(|ours| codec_of(ours, stats)).collect()
}

/// One for each size.
fn outgoing(stats: &[RtcStats]) -> impl Iterator<Item = &OutboundRtpStats> {
    stats.iter().filter_map(|stats| match stats {
        RtcStats::OutboundRtp(ours) => Some(ours),
        _ => None,
    })
}

fn codec_of<'a>(ours: &OutboundRtpStats, stats: &'a [RtcStats]) -> Option<&'a str> {
    stats.iter().find_map(|stats| match stats {
        RtcStats::Codec(codec) if codec.rtc.id == ours.stream.codec_id => {
            Some(codec.codec.mime_type.as_str())
        }
        _ => None,
    })
}

#[expect(clippy::cast_possible_truncation, clippy::cast_sign_loss, reason = "it is in range")]
fn sent_so_far(stats: &[RtcStats]) -> Sent {
    let mut sent = Sent::default();
    for stats in stats {
        let RtcStats::OutboundRtp(outbound) = stats else { continue };
        let outbound = &outbound.outbound;
        if outbound.rid == two_sizes::NAME {
            sent.light = outbound.frames_encoded;
        } else {
            sent.sharp = outbound.frames_encoded;
            sent.kbps = (outbound.target_bitrate / 1000.0) as u32;
        }
    }
    sent
}

/// What the media library has counted, without the goals. Of two sizes, it is about the larger
/// one, but for the bytes.
fn sending(stats: &[RtcStats]) -> Option<Sending> {
    let ours = outgoing(stats).find(|ours| ours.outbound.rid != two_sizes::NAME)?;
    // What the media server answers, once it has.
    let answer = stats.iter().find_map(|stats| match stats {
        RtcStats::RemoteInboundRtp(answer) if answer.stream.ssrc == ours.stream.ssrc => {
            Some(&answer.remote_inbound)
        }
        _ => None,
    });
    Some(Sending {
        stream: ours.stream.ssrc,
        bytes: outgoing(stats)
            .map(|one| one.sent.bytes_sent + one.outbound.header_bytes_sent)
            .sum(),
        frames: ours.outbound.frames_sent,
        width: ours.outbound.frame_width,
        height: ours.outbound.frame_height,
        codec: codec_of(ours, stats).and_then(|codec| codec.split('/').nth(1)).map(str::to_owned),
        round_trip: answer
            .filter(|answer| answer.round_trip_time_measurements > 0)
            .map(|answer| answer.round_trip_time),
        lost: answer.map(|answer| answer.fraction_lost),
        limit: match ours.outbound.quality_limitation_reason {
            QualityLimitationReason::Bandwidth => Some(SendLimit::Bandwidth),
            QualityLimitationReason::Cpu => Some(SendLimit::Cpu),
            _ => None,
        },
        ..Sending::default()
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn knows_the_right_to_send_sound() {
        assert_eq!(SHARE_SOUND, livekit_protocol::TrackSource::ScreenShareAudio as i32);
    }
}
