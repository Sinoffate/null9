//! Takes the stream of one OBS on this computer, and gives its frames on.

use std::io;
use std::net::{Ipv4Addr, SocketAddr, UdpSocket};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering::Relaxed};
use std::sync::mpsc::{self, Receiver, TryRecvError};
use std::thread;
use std::time::{Duration, Instant};

use rcgen::{CertificateParams, KeyPair, PKCS_ECDSA_P256_SHA256};
use str0m::change::SdpOffer;
use str0m::config::DtlsCert;
use str0m::format::Codec;
use str0m::media::MediaData;
use str0m::net::{Protocol, Receive};
use str0m::{Candidate, Event, IceConnectionState, Input, Output, Rtc, RtcConfig};

use super::door::{self, Refusal, Request, Tries};
use super::h264::{Frame, Rebuilder};
use super::sound::Decoder;
use crate::process;
use crate::protocol::{Password, Problem, Why};

/// How long OBS may be gone. It connects again by itself when it lost the connection.
const COMING_BACK: Duration = Duration::from_secs(10);

/// How long OBS may take from its request to its first packets.
const CONNECTING: Duration = Duration::from_secs(10);

/// With more time between key frames, new viewers wait noticeably long.
const RARE: Duration = Duration::from_millis(2500);

/// More than any packet from OBS.
const LONGEST_PACKET: usize = 2000;

/// What happens in a stream.
pub enum News {
    Picture {
        frame: Frame,
        size: (u32, u32),
        /// Whether everything since the picture before arrived.
        follows: bool,
        /// On OBS's own clock, in microseconds.
        time: i64,
    },
    /// 48,000 times a second one number for each of two sides.
    Sound(Vec<i16>),
    Problem(Problem),
}

pub type Tell = Arc<dyn Fn(News) + Send + Sync>;

/// The stream that runs.
struct Stream {
    stop: Arc<AtomicBool>,
    ended: Receiver<()>,
}

impl Drop for Stream {
    fn drop(&mut self) {
        self.stop.store(true, Relaxed);
    }
}

/// Waits for OBS, and takes its stream until that has ended.
pub fn run(port: u16, password: &Password, tell: Tell) -> Why {
    // Nothing outside this computer can reach this address.
    let Ok(listener) = process::listen(port) else {
        return Why::PortTaken;
    };
    if listener.set_nonblocking(true).is_err() {
        return Why::PortTaken;
    }
    let mut tries = Tries::default();
    let mut stream: Option<Stream> = None;
    let mut gone_since = None;
    loop {
        if let Some(running) = &stream
            && !matches!(running.ended.try_recv(), Err(TryRecvError::Empty))
        {
            stream = None;
            gone_since = Some(Instant::now());
        }
        if gone_since.is_some_and(|since: Instant| since.elapsed() > COMING_BACK) {
            return Why::StreamEnded;
        }
        let mut obs = match listener.accept() {
            Ok((obs, _)) => obs,
            Err(_) => {
                thread::sleep(Duration::from_millis(20));
                continue;
            }
        };
        // Windows hands this down from the listener.
        if obs.set_nonblocking(false).is_err() {
            continue;
        }
        let now = Instant::now();
        let request = match tries.may_try(now) {
            true => door::read(&mut obs, port, password),
            false => Err(Refusal::TooMany),
        };
        match request {
            Ok(Request::End) => {
                door::answer(&mut obs, Ok(None));
                // OBS closes its connection first, so the stream can be gone already.
                if stream.is_some() || gone_since.is_some() {
                    return Why::StreamEnded;
                }
            }
            Ok(Request::Start(_)) if stream.is_some() => {
                door::answer(&mut obs, Err(Refusal::Busy));
            }
            Ok(Request::Start(offer)) => match accept(&offer, tell.clone()) {
                Ok((started, answer)) => {
                    stream = Some(started);
                    gone_since = None;
                    door::answer(&mut obs, Ok(Some(&answer)));
                }
                Err(refusal) => {
                    tell(News::Problem(Problem::Settings));
                    door::answer(&mut obs, Err(refusal));
                }
            },
            Err(refusal) => {
                // Without a password, nobody guessed anything. Counting that would let any web
                // page keep OBS out.
                if refusal == Refusal::WrongPassword {
                    tries.was_wrong(now);
                }
                if matches!(refusal, Refusal::WrongPassword | Refusal::NoPassword { is_obs: true })
                {
                    tell(News::Problem(Problem::Password));
                }
                if refusal == Refusal::OtherService {
                    tell(News::Problem(Problem::Service));
                }
                door::answer(&mut obs, Err(refusal));
            }
        }
    }
}

/// A new certificate for one connection. Its hash goes into the answer, so what else it says
/// does not matter.
pub fn certificate() -> Result<DtlsCert, rcgen::Error> {
    // OBS takes no other curve.
    let key = KeyPair::generate_for(&PKCS_ECDSA_P256_SHA256)?;
    let certificate = CertificateParams::default().self_signed(&key)?;
    Ok(DtlsCert { certificate: certificate.der().to_vec(), private_key: key.serialize_der() })
}

/// Agrees on a stream, and starts taking it. Gives the answer for OBS.
fn accept(offer: &str, tell: Tell) -> Result<(Stream, String), Refusal> {
    // Its library drops what it does not know. We would rather say so.
    let has = |text| offer.lines().any(|line| line.contains(text));
    if !has("H264/90000") || has("a=simulcast:") {
        return Err(Refusal::Unusable);
    }
    let offer = SdpOffer::from_sdp_string(offer).map_err(|_| Refusal::Malformed)?;
    let certificate = certificate().map_err(|_| Refusal::Unusable)?;
    let mut rtc = RtcConfig::new()
        .set_crypto_provider(Arc::new(str0m_rust_crypto::default_provider()))
        .set_dtls_cert(certificate)
        .set_ice_lite(true)
        .clear_codecs()
        .enable_opus(true, false)
        .enable_h264(true)
        .build(Instant::now());
    let open = || -> io::Result<(UdpSocket, SocketAddr)> {
        let socket = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0))?;
        let address = socket.local_addr()?;
        Ok((socket, address))
    };
    let (socket, address) = open().map_err(|_| Refusal::Unusable)?;
    let candidate = Candidate::host(address, "udp").map_err(|_| Refusal::Unusable)?;
    rtc.add_local_candidate(candidate);
    let answer = rtc.sdp_api().accept_offer(offer).map_err(|_| Refusal::Malformed)?;
    let stop = Arc::new(AtomicBool::new(false));
    let (ending, ended) = mpsc::channel();
    let stream = Stream { stop: stop.clone(), ended };
    thread::spawn(move || {
        // An error means that it can't go on. OBS then connects again.
        let _ = take(rtc, &socket, address, &stop, &tell);
        let _ = ending.send(());
    });
    Ok((stream, answer.to_sdp_string()))
}

/// Takes in packets until the stream ends.
fn take(
    mut rtc: Rtc,
    socket: &UdpSocket,
    address: SocketAddr,
    stop: &AtomicBool,
    tell: &Tell,
) -> Result<(), str0m::RtcError> {
    let start = Instant::now();
    let mut pictures = Pictures::new(start);
    let mut decoder = Decoder::new();
    let mut has_connected = false;
    let mut buffer = [0; LONGEST_PACKET];
    while !stop.load(Relaxed) && (has_connected || start.elapsed() < CONNECTING) {
        let until = match rtc.poll_output()? {
            Output::Timeout(until) => until,
            Output::Transmit(packet) => {
                // The other end can be gone for a moment.
                let _ = socket.send_to(&packet.contents, packet.destination);
                continue;
            }
            Output::Event(event) => {
                match event {
                    Event::Connected => has_connected = true,
                    Event::IceConnectionStateChange(IceConnectionState::Disconnected) => break,
                    Event::MediaData(data) if data.params.spec().codec == Codec::H264 => {
                        pictures.take(&data, tell);
                    }
                    Event::MediaData(data) if data.params.spec().codec == Codec::Opus => {
                        let decoded = decoder.as_mut().and_then(|d| d.decode(&data.data));
                        if let Some(samples) = decoded {
                            tell(News::Sound(samples));
                        }
                    }
                    _ => {}
                }
                continue;
            }
        };
        let now = Instant::now();
        let wait = until.saturating_duration_since(now).min(Duration::from_millis(100));
        if wait.is_zero() {
            rtc.handle_input(Input::Timeout(now))?;
            continue;
        }
        socket.set_read_timeout(Some(wait))?;
        let received = socket.recv_from(&mut buffer);
        let now = Instant::now();
        match received {
            Ok((length, source)) if source.ip() == address.ip() => {
                let Ok(contents) = buffer[..length].try_into() else { continue };
                let packet =
                    Receive { proto: Protocol::Udp, source, destination: address, contents };
                let input = Input::Receive(now, packet);
                if rtc.accepts(&input) {
                    rtc.handle_input(input)?;
                }
            }
            // Nothing, or something that only means that a packet of ours did not arrive.
            _ => rtc.handle_input(Input::Timeout(now))?,
        }
    }
    Ok(())
}

/// The pictures of one stream.
struct Pictures {
    rebuilder: Rebuilder,
    last_key: Instant,
    has_told: bool,
    /// Whether we left something out since the last picture.
    has_gap: bool,
}

impl Pictures {
    fn new(now: Instant) -> Self {
        Self { rebuilder: Rebuilder::default(), last_key: now, has_told: false, has_gap: false }
    }

    fn take(&mut self, data: &MediaData, tell: &Tell) {
        self.has_gap |= !data.contiguous;
        let frame = match self.rebuilder.rebuild(&data.data) {
            Ok(Some(frame)) => frame,
            Ok(None) => {
                self.has_gap = true;
                return;
            }
            Err(_) => {
                self.has_gap = true;
                return self.tell_once(Problem::Settings, tell);
            }
        };
        if frame.is_key {
            self.last_key = data.network_time;
        } else if data.network_time.saturating_duration_since(self.last_key) > RARE {
            self.tell_once(Problem::KeyFrames, tell);
        }
        let Some(size) = self.rebuilder.size else { return };
        let time = (data.time.as_seconds() * 1_000_000.0) as i64;
        tell(News::Picture { frame, size, follows: !self.has_gap, time });
        self.has_gap = false;
    }

    fn tell_once(&mut self, problem: Problem, tell: &Tell) {
        if !self.has_told {
            self.has_told = true;
            tell(News::Problem(problem));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn makes_a_certificate_that_obs_takes() {
        // How a certificate names the curve P-256.
        let curve = [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07];
        let certificate = certificate().unwrap().certificate;
        assert!(certificate.windows(curve.len()).any(|part| part == curve));
    }
}
