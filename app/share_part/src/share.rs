//! One share: the keys, the pictures and the connection to the media server.

use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use livekit::e2ee::key_provider::{KeyDerivationAlgorithm, KeyProvider, KeyProviderOptions};
use livekit::e2ee::{E2eeOptions, EncryptionType};
use livekit::options::{FecProtection, TrackPublishOptions, VideoCodec, VideoEncoding};
use livekit::prelude::*;
use livekit::webrtc::native::frame_cryptor::{EncryptionState, FrameCryptor};
use livekit::webrtc::prelude::*;
use livekit::webrtc::rtp_sender::RtpSender;
use livekit::webrtc::stats::RtcStats;
use livekit::webrtc::video_source::native::NativeVideoSource;
use tokio::sync::mpsc::UnboundedReceiver;
use tokio::sync::oneshot;
use tokio::time::{sleep, timeout};

use crate::checks::{Checks, is_allowed, shrink};
use crate::process;
use crate::protocol::{KEY_SLOTS, Key, Limits, Report, Settings, Token, Why};

/// How long the media server may take to agree on a codec.
const AGREEING: Duration = Duration::from_secs(10);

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
}

/// What sends the pictures over the current connection.
struct Outlet {
    encryptor: FrameCryptor,
    sender: RtpSender,
    source: NativeVideoSource,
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
    pub fn new(settings: Settings, report: Box<dyn Fn(Report) + Send + Sync>) -> Self {
        // As under "Media keys" in docs/call-keys.md.
        let keys = KeyProvider::new(KeyProviderOptions {
            ratchet_window_size: 0,
            failure_tolerance: -1,
            key_ring_size: i32::from(KEY_SLOTS) + 1,
            key_derivation_algorithm: KeyDerivationAlgorithm::HKDF,
            ..KeyProviderOptions::default()
        });
        let state =
            State { checks: Checks::default(), limits: settings.limits, size: None, outlet: None };
        Self { name: settings.name, keys, report, state: Mutex::new(state) }
    }

    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// Puts a key in a slot. False if the media library refuses.
    pub fn set_key(&self, slot: u8, key: &Key) -> bool {
        self.keys.set_key(&self.name.clone().into(), i32::from(slot), key.0.to_vec())
    }

    /// Overwrites the key in a slot.
    pub fn forget(&self, slot: u8) -> bool {
        self.set_key(slot, &Key(rand::random()))
    }

    /// Encrypts with this slot from now on, or sends nothing.
    pub fn use_slot(&self, slot: Option<u8>) {
        let mut state = self.state();
        let is_proved = state.checks.use_slot(slot, Instant::now());
        self.apply(&state, is_proved);
    }

    /// Moves the encryption to the slot that the checks allow. The caller holds the state,
    /// so that no picture goes out in between, and the app hears things in order.
    fn apply(&self, state: &State, is_proved: bool) {
        if let Some(outlet) = &state.outlet {
            let slot = state.checks.slot().unwrap_or(KEY_SLOTS);
            outlet.encryptor.set_key_index(i32::from(slot));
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

    /// Connects, and sends a picture called `track` until the connection ends or `closing` says so.
    pub async fn connect(
        &self,
        address: &str,
        token: &Token,
        track: &str,
        mut closing: oneshot::Receiver<()>,
    ) -> Ended {
        let mut options = RoomOptions::default();
        options.auto_subscribe = false;
        options.single_peer_connection = false;
        options.flex_fec = false;
        options.encryption = Some(E2eeOptions {
            encryption_type: EncryptionType::Gcm,
            key_provider: self.keys.clone(),
        });
        let (room, events) = tokio::select! {
            connected = Room::connect(address, &token.0, options) => match connected {
                Ok(connected) => connected,
                Err(_) => return Ended::Lost,
            },
            _ = &mut closing => return Ended::Closed,
        };
        let ended = tokio::select! {
            ended = self.send(&room, track, events) => ended,
            _ = &mut closing => Ended::Closed,
        };
        {
            let mut state = self.state();
            state.checks.disconnected();
            self.apply(&state, false);
            state.outlet = None;
        }
        // It may not answer any more.
        let _ = timeout(Duration::from_secs(1), room.close()).await;
        ended
    }

    async fn send(
        &self,
        room: &Room,
        name: &str,
        mut events: UnboundedReceiver<RoomEvent>,
    ) -> Ended {
        // Our key is stored under our name, so a wrong one would only ever send nothing.
        if room.local_participant().identity().as_str() != self.name {
            return Ended::Wrong(Why::NotEncrypted);
        }
        (self.report)(Report::Connected);
        let track = tokio::select! {
            published = self.publish(room, name) => match published {
                Ok(track) => track,
                Err(end) => return end,
            },
            end = broken(&mut events) => return end,
        };
        loop {
            tokio::select! {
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
            if self.state().checks.failed(Instant::now()) {
                return Ended::Wrong(Why::NotEncrypted);
            }
            if let Some(false) = codec_in_use(&track).await.as_deref().map(is_allowed) {
                return Ended::Wrong(Why::WrongCodec);
            }
        }
    }

    /// Adds our track. Its encryption begins on the slot without a key, and moves to the
    /// real one here, once every check has passed.
    async fn publish(&self, room: &Room, name: &str) -> Result<LocalVideoTrack, Ended> {
        let (size, limits) = {
            let state = self.state();
            (state.size.unwrap_or((1280, 720)), state.limits)
        };
        let (width, height) = shrink(size.0, size.1, limits.height);
        // Until the first real picture, it makes black ones. The encryption drops those.
        let source = NativeVideoSource::new(VideoResolution { width, height }, true);
        let track =
            LocalVideoTrack::create_video_track(name, RtcVideoSource::Native(source.clone()));
        let options = TrackPublishOptions {
            source: TrackSource::Screenshare,
            video_codec: VideoCodec::VP8,
            video_encoding: Some(VideoEncoding {
                max_bitrate: u64::from(limits.kbps) * 1000,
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
        let mut state = self.state();
        // It may have changed since we asked for the track.
        limit(&sender, state.limits);
        state.outlet = Some(Outlet { encryptor, sender, source });
        let is_proved = state.checks.may_start(Instant::now());
        self.apply(&state, is_proved);
        Ok(track)
    }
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

fn limit(sender: &RtpSender, limits: Limits) {
    let mut parameters = sender.parameters();
    for encoding in &mut parameters.encodings {
        encoding.max_bitrate = Some(u64::from(limits.kbps) * 1000);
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
