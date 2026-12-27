//! One share: the keys, the pictures and the connection to the media server.

use std::future::{Future, pending};
use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use livekit::e2ee::key_provider::{KeyDerivationAlgorithm, KeyProvider, KeyProviderOptions};
use livekit::e2ee::manager::E2eeManager;
use livekit::e2ee::{E2eeOptions, EncryptionType};
use livekit::options::{
    AudioEncoding, FecProtection, TrackPublishOptions, VideoCodec, VideoEncoding,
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

use crate::checks::{Checks, is_allowed, is_allowed_for_sound, shrink};
use crate::obs::h264::Frame;
use crate::obs::measure::Measure;
use crate::obs::sound::{self, Pace};
use crate::process;
use crate::protocol::{KEY_SLOTS, Key, Limits, Report, Token, Why};

/// How long the media server may take to agree on a codec.
const AGREEING: Duration = Duration::from_secs(10);

/// The most that WebRTC may look for, in kilobits per second. A server without a limit of its
/// own allows more, but WebRTC then tests the connection with that much.
const MOST_KBPS: u32 = 100_000;

/// Twice what most people stream with.
const FIRST_STREAM_KBPS: u32 = 12_000;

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
    /// Nothing if we make the pictures ourselves.
    stream: Option<Stream>,
}

/// What we know of a stream that is encoded already.
struct Stream {
    measure: Measure,
    /// Whether the last frame went on, so that the next one can build on it.
    goes_on: bool,
    is_held: bool,
    /// The same as for the picture, for its sound.
    sound_checks: Checks,
    sound: Pace,
}

/// What sends the pictures over the current connection.
struct Outlet {
    encryptor: FrameCryptor,
    sender: RtpSender,
    source: NativeVideoSource,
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

impl Share {
    /// A share of pictures that we capture.
    pub fn new(name: String, limits: Limits, report: Box<dyn Fn(Report) + Send + Sync>) -> Self {
        // As under "Media keys" in docs/call-keys.md.
        let keys = KeyProvider::new(KeyProviderOptions {
            ratchet_window_size: 0,
            failure_tolerance: -1,
            key_ring_size: i32::from(KEY_SLOTS) + 1,
            key_derivation_algorithm: KeyDerivationAlgorithm::HKDF,
            ..KeyProviderOptions::default()
        });
        let state =
            State { checks: Checks::default(), limits, size: None, outlet: None, stream: None };
        Self { name, keys, report, state: Mutex::new(state) }
    }

    /// A share of pictures that are encoded already.
    pub fn of_stream(
        name: String,
        limits: Limits,
        report: Box<dyn Fn(Report) + Send + Sync>,
    ) -> Self {
        let share = Self::new(name, limits, report);
        {
            let mut state = share.state();
            state.checks = Checks::of_stream();
            state.stream = Some(Stream {
                measure: Measure::new(Instant::now()),
                goes_on: false,
                is_held: false,
                sound_checks: Checks::default(),
                sound: Pace::default(),
            });
        }
        share
    }

    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    pub fn is_stream(&self) -> bool {
        self.state().stream.is_some()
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
        if let Some(stream) = &mut state.stream {
            stream.sound_checks.use_slot(slot, Instant::now());
        }
        self.apply(&state, is_proved);
    }

    /// Moves the encryption to the slot that the checks allow. The caller holds the state,
    /// so that no picture goes out in between, and the app hears things in order.
    fn apply(&self, state: &State, is_proved: bool) {
        if let Some(outlet) = &state.outlet {
            let slot = state.checks.slot().unwrap_or(KEY_SLOTS);
            outlet.encryptor.set_key_index(i32::from(slot));
            if let (Some(encryptor), Some(stream)) = (&outlet.sound, &state.stream) {
                let slot = stream.sound_checks.slot().unwrap_or(KEY_SLOTS);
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
            limit(&outlet.sender, limits);
        }
    }

    /// Whether the person has chosen something. We take no key or token before that.
    pub fn has_picture(&self) -> bool {
        self.state().size.is_some()
    }

    /// Sends a captured picture, if every check has passed. Returns how many to capture in
    /// a second from now on.
    pub fn show(&self, mut picture: I420Buffer) -> u32 {
        let size = (picture.width(), picture.height());
        let mut state = self.state();
        if state.size.is_none() {
            // The desktop has looked at us by now, and no key or token is taken before this.
            process::hide_memory();
            state.size = Some(size);
            (self.report)(Report::Chosen { width: size.0, height: size.1 });
        }
        let Limits { frame_rate, height, .. } = state.limits;
        let Some(outlet) = state.outlet.as_ref().filter(|_| state.checks.may_send()) else {
            return frame_rate;
        };
        let sent = shrink(size.0, size.1, height);
        if sent != size {
            picture = picture.scale(sent.0 as i32, sent.1 as i32);
        }
        outlet.source.capture_frame(&VideoFrame::new(VideoRotation::VideoRotation0, picture));
        frame_rate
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
        let State { checks, limits, size: first, outlet, stream } = &mut *state;
        let stream = stream.as_mut()?;
        if let Some(why) = stream.measure.add(frame.data.len(), size, *limits, now) {
            return Some(why);
        }
        if first.is_none() {
            // Before this, no viewer could show anything.
            if !frame.is_key {
                return None;
            }
            *first = Some(size);
            (self.report)(Report::Chosen { width: size.0, height: size.1 });
        }
        let outlet = outlet.as_ref().filter(|_| checks.may_send() && !stream.is_held);
        // A frame that builds on one that never went out would only show a broken picture.
        stream.goes_on = outlet.is_some() && (frame.is_key || stream.goes_on && follows);
        let outlet = outlet.filter(|_| stream.goes_on)?;
        if frame.is_key {
            checks.gave_key_frame(now);
        }
        outlet.source.capture_encoded_frame(&EncodedVideoFrame {
            codec: EncodedVideoCodec::H264,
            payload: &frame.data,
            // It takes 0 to mean now.
            timestamp_us: time.max(1),
            frame_type: if frame.is_key { EncodedFrameType::Key } else { EncodedFrameType::Delta },
            resolution: VideoResolution { width: size.0, height: size.1 },
            frame_metadata: None,
        });
        None
    }

    /// Takes in some sound of a stream. It goes on in `give_sound`.
    pub fn hear(&self, samples: &[i16]) {
        if let Some(stream) = &mut self.state().stream
            && stream.sound_checks.may_send()
        {
            stream.sound.add(samples);
        }
    }

    /// Sends the sound of a stream, as long as every check passes. It never ends by itself.
    async fn give_sound(&self, track: Option<&NativeAudioSource>) {
        let Some(track) = track else { return pending().await };
        // It makes up for turns that it missed.
        let mut turns = interval(Duration::from_millis(10));
        loop {
            turns.tick().await;
            let data = match &mut self.state().stream {
                Some(stream) if stream.sound_checks.may_send() => stream.sound.turn(),
                Some(stream) => {
                    // Nothing from before a pause may come after it.
                    stream.sound = Pace::default();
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
    /// so. The sound of a stream goes along if there is a name for its track, and the token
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
            if let Some(stream) = &mut state.stream {
                stream.sound_checks.disconnected();
            }
            self.apply(&state, false);
            state.outlet = None;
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
        let sound = sound.filter(|_| may_send_sound(room));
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
                    if let Some(stream) = &mut state.stream {
                        stream.sound_checks.reported(works, Instant::now());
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
            if self.has_failed(sound.is_some()) {
                return Ended::Wrong(Why::NotEncrypted);
            }
            let is_wrong = codec_in_use(&track).await.is_some_and(|codec| !is_allowed(&codec));
            if is_wrong || sound.as_ref().is_some_and(|sound| !has_only_opus(&sound.sender)) {
                return Ended::Wrong(Why::WrongCodec);
            }
        }
    }

    fn has_failed(&self, has_sound: bool) -> bool {
        let state = self.state();
        let now = Instant::now();
        state.checks.failed(now)
            || has_sound && state.stream.as_ref().is_some_and(|s| s.sound_checks.failed(now))
    }

    /// Adds our tracks. Their encryption begins on the slot without a key, and moves to the
    /// real one here, once every check has passed.
    async fn publish(
        &self,
        room: &Room,
        name: &str,
        sound: Option<&str>,
    ) -> Result<(LocalVideoTrack, Option<SoundTrack>), Ended> {
        let (size, limits, is_stream) = {
            let state = self.state();
            (state.size.unwrap_or((1280, 720)), state.limits, state.stream.is_some())
        };
        let (width, height) = shrink(size.0, size.1, limits.height);
        let source = if is_stream {
            NativeVideoSource::new_encoded(VideoResolution { width: size.0, height: size.1 })
        } else {
            // Until the first real picture, it makes black ones. The encryption drops those.
            NativeVideoSource::new(VideoResolution { width, height }, true)
        };
        let track =
            LocalVideoTrack::create_video_track(name, RtcVideoSource::Native(source.clone()));
        let options = TrackPublishOptions {
            source: TrackSource::Screenshare,
            video_codec: if is_stream { VideoCodec::H264 } else { VideoCodec::VP8 },
            video_encoder: if is_stream {
                VideoEncoderBackend::PreEncoded
            } else {
                VideoEncoderBackend::Auto
            },
            video_encoding: Some(VideoEncoding {
                max_bitrate: u64::from(first_kbps(limits, is_stream)) * 1000,
                max_framerate: f64::from(limits.frame_rate),
            }),
            simulcast: false,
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
        if !is_allowed(&codec) {
            return Err(Ended::Wrong(Why::WrongCodec));
        }
        let sound = match sound {
            Some(name) => Some(publish_sound(room, name).await?),
            None => None,
        };
        let mut state = self.state();
        // It may have changed since we asked for the track.
        limit(&sender, state.limits);
        let encryptor_of_sound = sound.as_ref().map(|sound| sound.encryptor.clone());
        state.outlet = Some(Outlet { encryptor, sender, source, sound: encryptor_of_sound });
        let is_proved = state.checks.may_start(Instant::now());
        if let Some(stream) = state.stream.as_mut().filter(|_| sound.is_some()) {
            stream.sound_checks.may_start(Instant::now());
        }
        self.apply(&state, is_proved);
        Ok((track, sound))
    }
}

/// Adds the track for the sound of a stream. It sends nothing before its checks have passed.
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
fn first_kbps(limits: Limits, is_stream: bool) -> u32 {
    limits.kbps.min(if is_stream { FIRST_STREAM_KBPS } else { MOST_KBPS })
}

fn limit(sender: &RtpSender, limits: Limits) {
    let mut parameters = sender.parameters();
    for encoding in &mut parameters.encodings {
        encoding.max_bitrate = Some(u64::from(limits.kbps.min(MOST_KBPS)) * 1000);
        encoding.max_framerate = Some(f64::from(limits.frame_rate));
    }
    // It can only fail when the connection is on its way out.
    let _ = sender.set_parameters(parameters);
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

/// The codec that pictures really go out with, or nothing before the first one.
async fn codec_in_use(track: &LocalVideoTrack) -> Option<String> {
    let stats = track.get_stats().await.ok()?;
    let used = stats.iter().find_map(|stats| match stats {
        RtcStats::OutboundRtp(outbound) => Some(outbound.stream.codec_id.clone()),
        _ => None,
    })?;
    stats.into_iter().find_map(|stats| match stats {
        RtcStats::Codec(codec) if codec.rtc.id == used => Some(codec.codec.mime_type),
        _ => None,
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
