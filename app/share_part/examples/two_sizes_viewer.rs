//! TRIAL ONLY (#627): someone who watches, and says every second what arrived.
//!
//! Arguments: address, token, name of the sharer, key in hexadecimal. A line on the standard
//! input is `low`, `high`, or `off` and `on`.

use std::io::BufRead;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime};

use futures_util::StreamExt;
use livekit::e2ee::key_provider::{KeyDerivationAlgorithm, KeyProvider, KeyProviderOptions};
use livekit::e2ee::{E2eeOptions, EncryptionType};
use livekit::prelude::*;
use livekit::track::VideoQuality;
use livekit::webrtc::stats::RtcStats;
use livekit::webrtc::video_stream::native::NativeVideoStream;
use serde_json::json;

fn now() -> f64 {
    SystemTime::UNIX_EPOCH.elapsed().unwrap().as_secs_f64()
}

#[derive(Default)]
struct Seen {
    count: u32,
    longest: Duration,
    last: Option<Instant>,
    height: u32,
}

#[tokio::main]
async fn main() {
    let args: Vec<_> = std::env::args().collect();
    let keys = KeyProvider::new(KeyProviderOptions {
        key_ring_size: 17,
        ratchet_window_size: 0,
        key_derivation_algorithm: KeyDerivationAlgorithm::HKDF,
        ..KeyProviderOptions::default()
    });
    let key = (0..32).map(|i| u8::from_str_radix(&args[4][i * 2..i * 2 + 2], 16).unwrap());
    keys.set_key(&args[3].clone().into(), 0, key.collect());
    let mut options = RoomOptions::default();
    options.encryption =
        Some(E2eeOptions { encryption_type: EncryptionType::Gcm, key_provider: keys });
    let (room, mut events) = Room::connect(&args[1], &args[2], options).await.unwrap();
    let room = Arc::new(room);

    let asked = room.clone();
    std::thread::spawn(move || {
        for line in std::io::stdin().lock().lines().map_while(Result::ok) {
            for person in asked.remote_participants().values() {
                for publication in person.track_publications().values() {
                    println!("{}", json!({ "at": now(), "asked": line }));
                    match line.as_str() {
                        "low" => publication.set_video_quality(VideoQuality::Low),
                        "high" => publication.set_video_quality(VideoQuality::High),
                        "off" => publication.set_enabled(false),
                        _ => publication.set_enabled(true),
                    }
                }
            }
        }
        std::process::exit(0);
    });

    let seen = Arc::new(Mutex::new(Seen::default()));
    let counts = seen.clone();
    tokio::spawn(async move {
        while let Some(event) = events.recv().await {
            let RoomEvent::TrackSubscribed { track: RemoteTrack::Video(track), .. } = event else {
                continue;
            };
            let seen = counts.clone();
            tokio::spawn(async move {
                let mut pictures = NativeVideoStream::new(track.rtc_track());
                while let Some(picture) = pictures.next().await {
                    let mut seen = seen.lock().unwrap();
                    let height = picture.buffer.height();
                    let gap = seen.last.map_or(Duration::ZERO, |last| last.elapsed());
                    if height != seen.height {
                        println!(
                            "{}",
                            json!({ "at": now(), "height": height, "from": seen.height,
                            "gap_ms": gap.as_millis() as u64 })
                        );
                        seen.height = height;
                    }
                    seen.count += 1;
                    seen.longest = seen.longest.max(gap);
                    seen.last = Some(Instant::now());
                }
            });
        }
    });

    let mut second = tokio::time::interval(Duration::from_secs(1));
    loop {
        second.tick().await;
        let (count, longest, height) = {
            let mut seen = seen.lock().unwrap();
            let since = seen.last.map_or(Duration::ZERO, |last| last.elapsed());
            let result = (seen.count, seen.longest.max(since), seen.height);
            (seen.count, seen.longest) = (0, Duration::ZERO);
            result
        };
        for person in room.remote_participants().values() {
            for publication in person.track_publications().values() {
                let Some(RemoteTrack::Video(track)) = publication.track() else { continue };
                for stats in track.get_stats().await.unwrap_or_default() {
                    let RtcStats::InboundRtp(inbound) = stats else { continue };
                    let own = &inbound.inbound;
                    println!(
                        "{}",
                        json!({
                            "at": now(), "pictures": count, "longest_ms": longest.as_millis() as u64,
                            "lines": height, "bytes": own.bytes_received, "keys": own.key_frames_decoded,
                            "freezes": own.freeze_count, "frozen_s": own.total_freeze_duration,
                            "lost": inbound.received.packets_lost, "qp": own.qp_sum,
                            "decoded": own.frames_decoded, "plis": own.pli_count,
                        })
                    );
                }
            }
        }
    }
}
