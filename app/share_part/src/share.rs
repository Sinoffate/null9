//! One share: the keys, the pictures and the connection to the media server.

use std::future::{Future, pending};
use std::io::Write as _;
use std::sync::{Mutex, MutexGuard, PoisonError};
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
use livekit::webrtc::stats::RtcStats;
use livekit::webrtc::video_frame::{EncodedFrameType, EncodedVideoCodec, EncodedVideoFrame};
use livekit::webrtc::video_source::native::NativeVideoSource;
use tokio::sync::mpsc::{self, UnboundedReceiver};
use tokio::sync::oneshot;
use tokio::time::{interval, sleep, timeout};

use crate::capture::{KeyFrames, Picture, Wanted, WantedLight};
use crate::checks::{Checks, is_allowed, is_allowed_for_sound, shrink};
use crate::obs::h264::Frame;
use crate::obs::measure::Measure;
use crate::obs::sound::{self, Pace};
use crate::process;
use crate::protocol::{Encoder, KEY_SLOTS, Key, Light, Limits, Report, Token, Why, WhyNoSound};

/// How long the media server may take to agree on a codec.
const AGREEING: Duration = Duration::from_secs(10);

/// An encoder gets no lower goal than this. WebRTC asks for 0 when it wants a pause.
const LEAST_KBPS: u32 = 100;

/// What the kit calls the smaller of two sizes.
const LIGHT: &str = "q";

/// The most that WebRTC may look for, in kilobits per second. A server without a limit of its
/// own allows more, but WebRTC then tests the connection with that much.
const MOST_KBPS: u32 = 100_000;

/// Twice what most people stream with. An encoder of the graphics card begins with it too.
const FIRST_ENCODED_KBPS: u32 = 12_000;

/// How long to leave WebRTC with an encoded frame before it gets another. When two come at once,
/// it drops one. The kit then sends nothing before the next key frame, and viewers see the
/// picture stop. Graphics cards that are busy with a game often finish two at once.
const APART: Duration = Duration::from_millis(4);

/// How long we wait for a connection to be closed. It may not answer any more.
const CLOSING: Duration = Duration::from_secs(1);

/// As in docs/watch-keys.md, for the sound of every share.
const SOUND_KBPS: u64 = 160;

/// `SCREEN_SHARE_AUDIO` in LiveKit's protocol. The kit does not give us its name.
const SHARE_SOUND: i32 = 4;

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
    /// The size that was captured first.
    size: Option<(u32, u32)>,
    outlet: Option<Outlet>,
    /// Set while the pictures are encoded already. Otherwise the media library does it.
    encoded: Option<Encoded>,
    /// When WebRTC got the last of them.
    gave_encoded: Option<Instant>,
    /// What encodes them, as we told the app.
    encoder: Encoder,
    /// Nothing if we capture the pictures ourselves.
    stream: Option<Stream>,
    /// Nothing for a share without sound.
    sound: Option<Sound>,
}

/// What we know of pictures that are encoded already.
#[derive(Default)]
struct Encoded {
    /// Whether the last frame went on, so that the next one can build on it.
    goes_on: bool,
    keys: KeyFrames,
    /// What the media library thinks that the connection can take. Nothing before it says so.
    kbps: Option<u32>,
    /// The same for the smaller of two sizes.
    light: EncodedLight,
}

#[derive(Default)]
struct EncodedLight {
    goes_on: bool,
    keys: KeyFrames,
    kbps: Option<u32>,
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
    /// Whether it takes pictures that are encoded already.
    is_encoded: bool,
    /// Whether it takes two sizes.
    has_light: bool,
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
    /// The connection, if every check has passed.
    fn open(&self) -> Option<&Outlet> {
        let takes = |outlet: &&Outlet| outlet.is_encoded == self.encoded.is_some();
        self.outlet.as_ref().filter(takes).filter(|_| self.checks.may_send())
    }

    fn send_plain(&self, mut picture: I420Buffer) {
        let Some(outlet) = self.open() else { return };
        let size = (picture.width(), picture.height());
        let sent = shrink(size.0, size.1, self.limits.height);
        if sent != size {
            picture = picture.scale(sent.0 as i32, sent.1 as i32);
        }
        outlet.source.capture_frame(&VideoFrame::new(VideoRotation::VideoRotation0, picture));
    }

    /// `follows` says whether everything since the last frame is here.
    fn send_encoded(
        &mut self,
        frame: &Frame,
        size: (u32, u32),
        light: Option<&(Frame, (u32, u32))>,
        follows: bool,
        time: i64,
        now: Instant,
    ) {
        let is_open = self.open().is_some();
        let Some(encoded) = &mut self.encoded else { return };
        // A frame that builds on one that never went out would only show a broken picture.
        encoded.goes_on = is_open && (frame.is_key || encoded.goes_on && follows);
        if !encoded.goes_on {
            encoded.light.goes_on = false;
            return;
        }
        if frame.is_key {
            encoded.keys.came();
            self.checks.gave_key_frame(now);
        }
        let Some(outlet) = &self.outlet else { return };
        // It takes 0 to mean now.
        let time = time.max(1);
        if outlet.has_light {
            let state = &mut encoded.light;
            let light = light.filter(|(frame, _)| {
                state.goes_on = frame.is_key || state.goes_on;
                if frame.is_key {
                    state.keys.came();
                }
                state.goes_on
            });
            let light = light.map(|(frame, size)| to_kit(frame, *size, time));
            outlet.source.capture_encoded_pair(&to_kit(frame, size, time), light.as_ref());
        } else {
            outlet.source.capture_encoded_frame(&to_kit(frame, size, time));
        }
        self.gave_encoded = Some(Instant::now());
    }

    /// What we want from whoever captures from now on.
    fn wanted(&mut self, now: Instant) -> Wanted {
        let Limits { frame_rate, height, kbps, light } = self.limits;
        let light =
            light.map(|Light { height, kbps }| WantedLight { height, kbps, key_frame: false });
        let mut wanted = Wanted { frame_rate, height, kbps, key_frame: false, light };
        let source = self.open().map(|outlet| outlet.source.clone());
        let (Some(source), Some(encoded)) = (source, &mut self.encoded) else { return wanted };
        if let Some(rate) = source.take_rate_control_request() {
            encoded.kbps = Some((rate.target_bitrate_bps / 1000).try_into().unwrap_or(u32::MAX));
        }
        // It proves that it encrypts only once it gets something that it can use.
        if source.take_keyframe_request() || !encoded.goes_on || self.checks.needs_proof() {
            encoded.keys.need();
        }
        wanted.kbps = encoded
            .kbps
            .map_or(first_kbps(self.limits, true), |now| now.clamp(LEAST_KBPS.min(kbps), kbps));
        wanted.key_frame = encoded.keys.ask(now);
        if let Some(light) = &mut wanted.light {
            let state = &mut encoded.light;
            if let Some(rate) = source.take_light_rate_control_request() {
                state.kbps = Some((rate.target_bitrate_bps / 1000).try_into().unwrap_or(u32::MAX));
            }
            if source.take_light_keyframe_request() || !state.goes_on {
                state.keys.need();
            }
            light.kbps = state
                .kbps
                .map_or(light.kbps, |now| now.clamp(LEAST_KBPS.min(light.kbps), light.kbps));
            light.key_frame = state.keys.ask(now);
        }
        wanted
    }
}

impl Share {
    /// A share of pictures that we capture, and of sound that we record if it is `with_sound`.
    pub fn new(
        name: String,
        limits: Limits,
        with_sound: bool,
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
            outlet: None,
            encoded: None,
            gave_encoded: None,
            encoder: Encoder::Processor,
            stream: None,
            sound: with_sound.then(Sound::default),
        };
        Self { name, keys, report, state: Mutex::new(state) }
    }

    /// A share of a stream from OBS.
    pub fn of_stream(
        name: String,
        limits: Limits,
        report: Box<dyn Fn(Report) + Send + Sync>,
    ) -> Self {
        let share = Self::new(name, limits, true, report);
        {
            let mut state = share.state();
            state.checks = Checks::of_encoded();
            state.encoded = Some(Encoded::default());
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
        if let Some(outlet) = &state.outlet {
            limit(&outlet.sender, limits, outlet.is_encoded);
        }
    }

    /// Whether the person has chosen something. We take no key or token before that.
    pub fn has_picture(&self) -> bool {
        self.state().size.is_some()
    }

    /// Sends a captured picture, if every check has passed. It can wait a moment first, see
    /// [`APART`].
    pub fn show(&self, picture: Picture) -> Wanted {
        if matches!(picture, Picture::Encoded { .. }) {
            // Not while we hold the state, because a change of keys must never wait.
            let before = self.state().gave_encoded;
            if let Some(before) = before {
                thread::sleep((before + APART).saturating_duration_since(Instant::now()));
            }
        }
        let now = Instant::now();
        let mut state = self.state();
        let (captured, encoder) = match &picture {
            Picture::Plain(picture) => ((picture.width(), picture.height()), Encoder::Processor),
            Picture::Encoded { captured, encoder, .. } => (*captured, *encoder),
        };
        if state.encoder != encoder {
            state.encoder = encoder;
            (self.report)(Report::EncodedBy { encoder });
        }
        let is_encoded = encoder != Encoder::Processor;
        if state.encoded.is_some() != is_encoded {
            // One track can't have both kinds. The connection ends, and the app gives us a
            // token for the next one, which begins with every check.
            state.encoded = is_encoded.then(Encoded::default);
            state.checks.change_to(is_encoded);
            self.apply(&state, false);
        }
        if state.size.is_none() {
            // The desktop has looked at us by now, and no key or token is taken before this.
            process::hide_memory();
            state.size = Some(captured);
            (self.report)(Report::Chosen { width: captured.0, height: captured.1 });
        }
        match picture {
            Picture::Plain(picture) => state.send_plain(picture),
            Picture::Encoded { frame, size, light, time, .. } => {
                state.send_encoded(&frame, size, light.as_ref(), true, time, now);
            }
        }
        state.wanted(now)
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
            state.send_encoded(frame, size, None, follows, time, now);
        } else if let Some(encoded) = &mut state.encoded {
            encoded.goes_on = false;
        }
        None
    }

    /// Takes in some sound. It goes on in `give_sound`.
    pub fn hear(&self, samples: &[i16]) {
        if let Some(sound) = &mut self.state().sound
            && sound.checks.may_send()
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
            state.encoded = state.encoded.is_some().then(Encoded::default);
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
        let (track, mut sound) = tokio::select! {
            published = self.publish(room, name, sound) => match published {
                Ok(tracks) => tracks,
                Err(end) => return end,
            },
            end = broken(&mut events) => return end,
        };
        let source = sound.as_ref().map(|sound| sound.source.clone());
        let giving = self.give_sound(source.as_ref());
        tokio::pin!(giving);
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
            self.trial_pause();
            if self.has_changed() {
                return Ended::Lost;
            }
            if self.has_failed(sound.is_some()) {
                return Ended::Wrong(Why::NotEncrypted);
            }
            let is_wrong = codecs_in_use(&track).await.iter().any(|codec| !is_allowed(codec));
            if is_wrong || sound.as_ref().is_some_and(|sound| !has_only_opus(&sound.sender)) {
                return Ended::Wrong(Why::WrongCodec);
            }
        }
    }

    /// TRIAL ONLY, never on `main`: stops and starts the light size every few seconds, to see
    /// whether a nonce ever comes back.
    fn trial_pause(&self) {
        static LAST: Mutex<Option<Instant>> = Mutex::new(None);
        if std::env::var_os("TRIAL_PAUSE").is_none() {
            return;
        }
        let mut last = LAST.lock().unwrap_or_else(PoisonError::into_inner);
        if last.get_or_insert_with(Instant::now).elapsed() < Duration::from_secs(3) {
            return;
        }
        *last = Some(Instant::now());
        let state = self.state();
        let Some(outlet) = &state.outlet else { return };
        let mut parameters = outlet.sender.parameters();
        for encoding in parameters.encodings.iter_mut().filter(|encoding| encoding.rid == LIGHT) {
            encoding.active = !encoding.active;
        }
        let _ = outlet.sender.set_parameters(parameters);
    }

    /// Whether the pictures are now of a kind that the connection can't take.
    fn has_changed(&self) -> bool {
        let state = self.state();
        state.outlet.as_ref().is_some_and(|outlet| outlet.is_encoded != state.encoded.is_some())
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
    ) -> Result<(LocalVideoTrack, Option<SoundTrack>), Ended> {
        let (size, limits, is_encoded) = {
            let state = self.state();
            (state.size.unwrap_or((1280, 720)), state.limits, state.encoded.is_some())
        };
        let (width, height) = shrink(size.0, size.1, limits.height);
        let source = if is_encoded {
            NativeVideoSource::new_encoded(VideoResolution { width: size.0, height: size.1 })
        } else {
            // Until the first real picture, it makes black ones. The encryption drops those.
            NativeVideoSource::new(VideoResolution { width, height }, true)
        };
        let track =
            LocalVideoTrack::create_video_track(name, RtcVideoSource::Native(source.clone()));
        let (shown, is_stream) = {
            let state = self.state();
            (if is_encoded { size } else { (width, height) }, state.stream.is_some())
        };
        let light = limits.light.filter(|light| !is_stream && is_worth_it(*light, shown));
        let light = light.map(|light| (light, shrink(shown.0, shown.1, Some(light.height))));
        let options = TrackPublishOptions {
            source: TrackSource::Screenshare,
            video_codec: if is_encoded { VideoCodec::H264 } else { VideoCodec::VP8 },
            video_encoder: if is_encoded {
                VideoEncoderBackend::PreEncoded
            } else {
                VideoEncoderBackend::Auto
            },
            video_encoding: Some(VideoEncoding {
                max_bitrate: u64::from(first_kbps(limits, is_encoded)) * 1000,
                max_framerate: most_frames(limits, is_encoded, light.is_some()),
            }),
            // Two sizes at most, and one encryptor for both. Its nonces hold the number of the
            // stream, and each size is a stream of its own.
            simulcast: light.is_some(),
            simulcast_layers: light.map(|(light, (width, height))| {
                let frames = most_frames(limits, is_encoded, true);
                vec![VideoPreset::new(width, height, u64::from(light.kbps) * 1000, frames)]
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
        let codec = timeout(AGREEING, agreed_codec(&sender)).await?;
        if sender.parameters().encodings.len() != if light.is_some() { 2 } else { 1 } {
            return Err(Ended::Wrong(Why::WrongCodec));
        }
        if !is_allowed(&codec) {
            return Err(Ended::Wrong(Why::WrongCodec));
        }
        let sound = match sound {
            Some(name) => Some(publish_sound(room, name).await?),
            None => None,
        };
        let mut state = self.state();
        // It may have changed since we asked for the track.
        limit(&sender, state.limits, is_encoded);
        let encryptor_of_sound = sound.as_ref().map(|sound| sound.encryptor.clone());
        let is_right = state.encoded.is_some() == is_encoded;
        state.outlet = Some(Outlet {
            encryptor,
            sender,
            source,
            is_encoded,
            has_light: light.is_some(),
            sound: encryptor_of_sound,
        });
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

fn limit(sender: &RtpSender, limits: Limits, is_encoded: bool) {
    let mut parameters = sender.parameters();
    let has_light = parameters.encodings.len() > 1;
    for encoding in &mut parameters.encodings {
        let kbps = match limits.light {
            Some(light) if has_light && encoding.rid == LIGHT => light.kbps,
            _ => limits.kbps,
        };
        encoding.max_bitrate = Some(u64::from(kbps.min(MOST_KBPS)) * 1000);
        encoding.max_framerate = Some(most_frames(limits, is_encoded, has_light));
        // Below this, WebRTC stops the larger of two sizes. Without it, a size that drops frames
        // is given less and less, although there is room.
        let is_large = has_light && encoding.rid != LIGHT;
        encoding.min_bitrate = is_large.then_some(u64::from(kbps) * 1000 * 3 / 8);
    }
    // It can only fail when the connection is on its way out.
    let _ = sender.set_parameters(parameters);
}

/// With two sizes, WebRTC drops frames of each that come faster than this. An encoded one that
/// is dropped would cost a key frame, and whoever captures keeps to the limit already.
fn most_frames(limits: Limits, is_encoded: bool, has_light: bool) -> f64 {
    f64::from(limits.frame_rate) * if is_encoded && has_light { 4.0 } else { 1.0 }
}

/// Whether the smaller size is clearly smaller than what is shown.
fn is_worth_it(light: Light, shown: (u32, u32)) -> bool {
    light.height * 4 <= shown.1 * 3 && shown.0.max(shown.1) >= 480
}

fn to_kit(frame: &Frame, size: (u32, u32), time: i64) -> EncodedVideoFrame<'_> {
    EncodedVideoFrame {
        codec: EncodedVideoCodec::H264,
        payload: &frame.data,
        timestamp_us: time,
        frame_type: if frame.is_key { EncodedFrameType::Key } else { EncodedFrameType::Delta },
        resolution: VideoResolution { width: size.0, height: size.1 },
        frame_metadata: None,
    }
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

/// The codecs that pictures really go out with, in each size, or nothing before the first one.
async fn codecs_in_use(track: &LocalVideoTrack) -> Vec<String> {
    let Ok(stats) = track.get_stats().await else { return vec![] };
    let used: Vec<_> = stats
        .iter()
        .filter_map(|stats| match stats {
            RtcStats::OutboundRtp(outbound) => Some(outbound.stream.codec_id.clone()),
            _ => None,
        })
        .collect();
    trial_stats(&stats);
    let codecs = stats.into_iter().filter_map(|stats| match stats {
        RtcStats::Codec(codec) if used.contains(&codec.rtc.id) => Some(codec.codec.mime_type),
        _ => None,
    });
    codecs.collect()
}

/// TRIAL ONLY, never on `main`: what goes out in each size, for tests/two_sizes.
fn trial_stats(stats: &[RtcStats]) {
    let Some(path) = std::env::var_os("TRIAL_STATS") else { return };
    let Ok(mut file) = std::fs::File::options().create(true).append(true).open(path) else {
        return;
    };
    for stats in stats {
        let at = std::time::SystemTime::UNIX_EPOCH.elapsed().unwrap_or_default().as_secs_f64();
        if let RtcStats::CandidatePair(pair) = stats {
            let pair = &pair.candidate_pair;
            if pair.available_outgoing_bitrate > 0.0 {
                let _ = writeln!(
                    file,
                    "{}",
                    serde_json::json!({
                        "at": at,
                        "pair": true,
                        "estimate": pair.available_outgoing_bitrate,
                        "rtt": pair.current_round_trip_time,
                    })
                );
            }
        }
        if let RtcStats::OutboundRtp(out) = stats {
            let _ = writeln!(
                file,
                "{}",
                serde_json::json!({
                    "at": at,
                    "rid": out.outbound.rid,
                    "ssrc": out.stream.ssrc,
                    "height": out.outbound.frame_height,
                    "frames": out.outbound.frames_encoded,
                    "keys": out.outbound.key_frames_encoded,
                    "bytes": out.sent.bytes_sent,
                    "encode_s": out.outbound.total_encode_time,
                    "target": out.outbound.target_bitrate,
                    "active": out.outbound.active,
                    "qp": out.outbound.qp_sum,
                    "why": format!("{:?}", out.outbound.quality_limitation_reason),
                })
            );
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn knows_the_right_to_send_sound() {
        assert_eq!(SHARE_SOUND, livekit_protocol::TrackSource::ScreenShareAudio as i32);
    }
}
