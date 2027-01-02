//! Lets the host of this server find out from the app whether others can reach it. The app
//! tries each way from where it is: this only gives it a room in which nobody else is, says
//! from where it seems to come, and sends it something to time. Nothing about it is stored.

use std::{
    convert::Infallible,
    net::{IpAddr, SocketAddr},
    time::Duration,
};

use axum::{
    Json,
    body::{Body, Bytes},
    extract::State,
    http::{StatusCode, header},
    response::{IntoResponse, Response},
};
use futures_util::{Stream, StreamExt, future, stream};
use serde::Serialize;
use tokio::{net::lookup_host, time::Instant};
use uuid::Uuid;

use crate::{
    App, accounts,
    auth::{Caller, ClientAddress},
    calls,
    config::CallConfig,
    error::{Error, Result},
    health::InCalls,
    media::Media,
    sound_check::Running,
};

/// Channels are only their id, so this can't be the room of a call.
pub const ROOM_PREFIX: &str = "setup-check:";
/// Trying a port that is closed takes its time, and there are two.
const LONGEST: Duration = Duration::from_secs(90);
/// In bytes, for each check. At home it is the slowest part of the line.
const LARGEST: usize = 10_000_000;
const PART: usize = 50_000;
const LONGEST_UPLOAD: Duration = Duration::from_secs(8);
const LONGEST_LOOKUP: Duration = Duration::from_secs(3);

pub fn running() -> Running {
    Running::new(ROOM_PREFIX, LONGEST, "Others are checking the setup. Try again.")
}

/// From where the app reaches this server.
#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
enum Origin {
    Outside,
    /// From the same network, so the router is not in between.
    SameHouse,
    Tailscale,
    /// The name leads to an address that a provider gives to many customers at once. Nobody
    /// gets here from outside.
    SharedAddress,
}

impl Origin {
    /// `own` are the addresses that the name of this server leads to.
    fn find(caller: IpAddr, own: &[IpAddr]) -> Self {
        // A machine often knows its own name by such an address, which says nothing.
        let own: Vec<IpAddr> =
            own.iter().map(IpAddr::to_canonical).filter(|own| !own.is_loopback()).collect();
        let caller = caller.to_canonical();
        if is_tailscale(caller) {
            Self::Tailscale
        } else if !own.is_empty() && own.iter().all(|own| is_shared(*own)) {
            Self::SharedAddress
        } else if is_private(caller) || own.iter().any(|own| is_same_home(*own, caller)) {
            Self::SameHouse
        } else {
            Self::Outside
        }
    }
}

/// Providers share these, and Tailscale gives them to its devices.
fn is_shared(address: IpAddr) -> bool {
    matches!(address, IpAddr::V4(v4) if u32::from(v4) >> 22 == u32::from_be_bytes([100, 64, 0, 0]) >> 22)
}

fn is_tailscale(address: IpAddr) -> bool {
    match address {
        IpAddr::V4(_) => is_shared(address),
        IpAddr::V6(v6) => v6.segments()[..3] == [0xfd7a, 0x115c, 0xa1e0],
    }
}

fn is_private(address: IpAddr) -> bool {
    match address {
        IpAddr::V4(v4) => v4.is_private() || v4.is_loopback() || v4.is_link_local(),
        IpAddr::V6(v6) => v6.is_unique_local() || v6.is_loopback() || v6.is_unicast_link_local(),
    }
}

/// With IPv4, a whole home has one address outside. With IPv6, it has a /64 or more.
fn is_same_home(one: IpAddr, other: IpAddr) -> bool {
    match (one, other) {
        (IpAddr::V6(one), IpAddr::V6(other)) => one.segments()[..4] == other.segments()[..4],
        _ => one == other,
    }
}

async fn own_addresses(name: &str) -> Vec<IpAddr> {
    match tokio::time::timeout(LONGEST_LOOKUP, lookup_host((name, 443))).await {
        Ok(Ok(found)) => found.map(|address: SocketAddr| address.ip()).collect(),
        _ => Vec::new(),
    }
}

#[derive(Serialize)]
pub struct Before {
    from: Origin,
    /// How many people would notice that the upload is measured.
    in_calls: i32,
}

/// What the app says before it starts. It changes nothing.
pub async fn look(
    State(app): State<App>,
    caller: Caller,
    ClientAddress(address): ClientAddress,
) -> Result<Json<Before>> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    let own = match &app.config.domain {
        Some(name) => own_addresses(name).await,
        None => Vec::new(),
    };
    Ok(Json(Before {
        from: Origin::find(address, &own),
        in_calls: InCalls::count(&app.presence.borrow()).people,
    }))
}

#[derive(Serialize)]
pub struct Started {
    /// Missing if the media server does not answer. The app can still check the rest.
    call: Option<TestCall>,
    /// How long the check can go on.
    seconds: u64,
}

#[derive(Serialize)]
struct TestCall {
    url: String,
    room: String,
    /// May only send a few bytes that are neither sound nor a picture.
    send_token: String,
    /// May only receive.
    hear_token: String,
}

pub async fn start(State(app): State<App>, caller: Caller) -> Result<Json<Started>> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    app.limits.setup_check()?;
    let device = (caller.user_id, caller.session_id);
    let room = app.setup_checks.start(device.1)?;
    let call = match (&app.config.calls, &app.media) {
        (Some(config), Some(media)) => match open(config, media, &room, device).await {
            Ok(call) => Some(call),
            Err(error) => {
                tracing::warn!(?error, "could not open a room for a check of the setup");
                None
            }
        },
        _ => None,
    };
    Ok(Json(Started { call, seconds: LONGEST.as_secs() }))
}

async fn open(
    config: &CallConfig,
    media: &Media,
    room: &str,
    device: (Uuid, Uuid),
) -> Result<TestCall> {
    media.make_room(room, 2, LONGEST).await?;
    Ok(TestCall {
        url: config.public_url.clone(),
        room: room.to_owned(),
        send_token: calls::setup_token(config, room, device, true)?,
        hear_token: calls::setup_token(config, room, device, false)?,
    })
}

pub async fn stop(State(app): State<App>, caller: Caller) -> StatusCode {
    if let Some(room) = app.setup_checks.end(caller.session_id)
        && let Some(media) = &app.media
        && let Err(error) = media.delete_room(&room).await
    {
        // The next look around does it.
        tracing::debug!(?error, "could not close the room of a check of the setup");
    }
    StatusCode::NO_CONTENT
}

/// Sends random bytes for the app to time, once in each check. It stops early on a slow line.
pub async fn upload(State(app): State<App>, caller: Caller) -> Result<Response> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    if !app.setup_checks.measure(caller.session_id) {
        return Err(Error::Conflict("Start a check first. Each measures the upload once."));
    }
    let kind = [(header::CONTENT_TYPE, "application/octet-stream")];
    Ok((kind, Body::from_stream(filler())).into_response())
}

fn filler() -> impl Stream<Item = Result<Bytes, Infallible>> + Send + 'static {
    // Random, so that nothing on the way can make it smaller.
    let mut part = vec![0; PART];
    rand::fill(&mut part[..]);
    let part = Bytes::from(part);
    let end = Instant::now() + LONGEST_UPLOAD;
    stream::iter(0..LARGEST / PART)
        .take_while(move |_| future::ready(Instant::now() < end))
        .map(move |_| Ok(part.clone()))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn from(caller: &str, own: &[&str]) -> Origin {
        let own: Vec<IpAddr> = own.iter().map(|own| own.parse().unwrap()).collect();
        Origin::find(caller.parse().unwrap(), &own)
    }

    #[test]
    fn someone_elsewhere_comes_from_outside() {
        assert_eq!(from("198.51.100.7", &["203.0.113.5"]), Origin::Outside);
        assert_eq!(from("2001:db8:1::7", &["203.0.113.5", "2001:db8:2::5"]), Origin::Outside);
        assert_eq!(from("198.51.100.7", &[]), Origin::Outside);
        // What a machine calls itself says nothing about where its name leads.
        assert_eq!(from("198.51.100.7", &["127.0.1.1"]), Origin::Outside);
    }

    #[test]
    fn the_same_house_has_a_private_address_or_that_of_the_server() {
        for caller in ["192.168.1.20", "10.0.0.3", "172.18.0.1", "127.0.0.1", "169.254.1.1"] {
            assert_eq!(from(caller, &["203.0.113.5"]), Origin::SameHouse, "{caller}");
        }
        for caller in ["fd00::7", "::1", "fe80::1", "::ffff:192.168.1.20"] {
            assert_eq!(from(caller, &["203.0.113.5"]), Origin::SameHouse, "{caller}");
        }
        assert_eq!(from("203.0.113.5", &["203.0.113.5"]), Origin::SameHouse);
        assert_eq!(from("2001:db8:1:2::7", &["2001:db8:1:2::5"]), Origin::SameHouse);
        assert_eq!(from("2001:db8:1:3::7", &["2001:db8:1:2::5"]), Origin::Outside);
    }

    #[test]
    fn tailscale_has_addresses_of_its_own() {
        assert_eq!(from("100.101.2.3", &["100.100.1.1"]), Origin::Tailscale);
        assert_eq!(from("fd7a:115c:a1e0::7", &[]), Origin::Tailscale);
        // Just outside of what it uses.
        assert_eq!(from("100.128.0.1", &["203.0.113.5"]), Origin::Outside);
        assert_eq!(from("100.63.255.255", &["203.0.113.5"]), Origin::Outside);
    }

    #[test]
    fn an_address_that_a_provider_shares_is_no_way_in() {
        assert_eq!(from("192.168.1.20", &["100.70.1.1"]), Origin::SharedAddress);
        // With IPv6, others can still get here.
        assert_eq!(from("192.168.1.20", &["100.70.1.1", "2001:db8::5"]), Origin::SameHouse);
    }

    #[tokio::test(start_paused = true)]
    async fn the_upload_has_a_size_and_an_end() {
        let all: Vec<_> = filler().collect().await;
        assert_eq!(all.iter().map(|part| part.as_ref().unwrap().len()).sum::<usize>(), LARGEST);

        let slow = filler().then(|part| async {
            tokio::time::sleep(Duration::from_secs(1)).await;
            part
        });
        assert_eq!(slow.count().await, 8);
    }
}
