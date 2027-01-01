//! Asks the media server, LiveKit, who is in its rooms, and takes people out of them.

use std::{collections::BTreeSet, error::Error as _, io, time::Duration};

use futures_util::{StreamExt, TryStreamExt, stream};
use jsonwebtoken::{EncodingKey, Header, encode, get_current_timestamp};
use reqwest::{Client, StatusCode, redirect};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use serde_json::{Value, json};
use uuid::Uuid;

use crate::{
    config::CallConfig,
    error::{Error, Result},
    permissions::Permissions,
    sound_check::ROOM_PREFIX,
};

/// Each request takes well under this on the same machine.
const PATIENCE: Duration = Duration::from_secs(2);
const AT_ONCE: usize = 8;
const TOKEN_SECONDS: u64 = 60;
/// Room for far more people than a server can hold.
const ANSWER_BYTES: usize = 16 * 1024 * 1024;

/// One device in a room named after a voice channel.
#[derive(Clone)]
pub struct Device {
    pub channel_id: Uuid,
    pub identity: String,
    pub sharing_screen: bool,
    pub has_camera_on: bool,
    /// What it may send, in the names that the API uses.
    may_send: BTreeSet<String>,
    /// False for a connection that is only there to send something.
    can_hear: bool,
    /// It may receive, and has no other right at all.
    only_receives: bool,
}

/// What a connection to a channel's room is for. Only this server gives out identities and
/// the right to hear, so an app can't pass for something else.
#[derive(Clone, Copy, PartialEq)]
enum Purpose {
    Call,
    Whisper,
    Share,
    ShareVoice,
    Watch,
}

/// Every connection to a room of ours.
#[derive(Default)]
pub struct Rooms {
    pub in_calls: Vec<Device>,
    /// Those that only send a whisper into a channel. They are not in its call.
    pub whispering: Vec<Device>,
    /// Those that only send the screen of a device, or the voice of its owner to those who
    /// watch it.
    pub sharing: Vec<Device>,
    /// Those that only watch a share. They are not in the call.
    pub watching: Vec<Device>,
    /// The names of the rooms in which someone checks their own sound.
    pub sound_checks: Vec<String>,
}

/// What a connection for whispers may send, in the names that tokens use.
pub const WHISPER_SOURCES: [&str; 1] = ["microphone"];

/// The same for a device's share.
pub const SHARE_SOURCES: [&str; 1] = ["screen_share"];

/// The same for a share with sound. Its owner needs `speak` too, as in `sources`.
pub const SHARE_WITH_SOUND: [&str; 2] = ["screen_share", "screen_share_audio"];

/// The same for the voice of someone who shares. It is not a `microphone`, because apps from
/// before take each of those for a voice in the call.
pub const SHARE_VOICE_SOURCES: [&str; 1] = ["screen_share_audio"];

/// Ends the identity of a device's share. The media server would drop the device's own
/// connection if both had the same one.
pub const SHARE_SUFFIX: &str = ":share";

/// The same for the voice that goes with a share. It ends like that of the share, so apps
/// from before don't list it as someone in the call.
pub const SHARE_VOICE_SUFFIX: &str = ":voice:share";

/// The same for a device that watches a share without being in the call.
pub const WATCH_SUFFIX: &str = ":watch";

impl Device {
    /// The user and session, when this server made the identity. A share, or a connection
    /// that watches one, belongs to those of its device.
    pub fn owner(&self) -> Option<(Uuid, Uuid)> {
        let own = &self.identity;
        // The longest first, because it ends with another one.
        let mut endings = [SHARE_VOICE_SUFFIX, SHARE_SUFFIX, WATCH_SUFFIX].into_iter();
        let device = endings.find_map(|ending| own.strip_suffix(ending));
        let device = device.unwrap_or(own);
        let (user, session) = device.split_once(':')?;
        Some((user.parse().ok()?, session.parse().ok()?))
    }

    fn purpose(&self) -> Purpose {
        if self.identity.ends_with(SHARE_VOICE_SUFFIX) {
            Purpose::ShareVoice
        } else if self.identity.ends_with(SHARE_SUFFIX) {
            Purpose::Share
        } else if self.identity.ends_with(WATCH_SUFFIX) {
            Purpose::Watch
        } else if self.can_hear {
            Purpose::Call
        } else {
            Purpose::Whisper
        }
    }

    /// Whether it is a device in the call itself.
    pub fn is_in_call(&self) -> bool {
        self.purpose() == Purpose::Call
    }

    /// Whether it belongs to something that a device shares, and is not a device itself.
    pub fn is_of_share(&self) -> bool {
        matches!(self.purpose(), Purpose::Share | Purpose::ShareVoice)
    }

    pub fn is_share_voice(&self) -> bool {
        self.purpose() == Purpose::ShareVoice
    }

    /// Whether it may do exactly what the token of a share, or of its voice, allows someone with these
    /// permissions.
    pub fn has_share_rights(&self, permissions: Permissions) -> bool {
        if self.is_share_voice() {
            let may_speak = permissions.contains(Permissions::SPEAK);
            return !self.can_hear && may_speak && self.may_send(&SHARE_VOICE_SOURCES);
        }
        let with_sound = permissions.contains(Permissions::SEND_SHARE_SOUND);
        !self.can_hear
            && (self.may_send(&SHARE_SOURCES) || with_sound && self.may_send(&SHARE_WITH_SOUND))
    }

    /// Whether it may do exactly what the token of someone who only watches allows.
    pub fn only_receives(&self) -> bool {
        self.only_receives
    }

    /// What is left to send without `source`, or nothing if it may not send that anyway.
    pub fn sources_without(&self, source: &str) -> Option<Vec<&str>> {
        let others = || self.may_send.iter().map(String::as_str).filter(|one| *one != source);
        self.may_send.contains(source).then(|| others().collect())
    }

    pub fn may_send(&self, sources: &[&str]) -> bool {
        self.may_send.len() == sources.len()
            && sources.iter().all(|s| self.may_send.contains(&s.to_uppercase()))
    }
}

/// What someone with these permissions may send, in the names that tokens use.
pub fn sources(permissions: Permissions) -> Vec<&'static str> {
    let mut sources = Vec::new();
    if permissions.contains(Permissions::SPEAK) {
        sources.push("microphone");
    }
    if permissions.contains(Permissions::USE_CAMERA) {
        sources.push("camera");
    }
    // A visitor lacks `connect`, and a visit is not for sharing.
    if permissions.contains(Permissions::SHARE_IN_CALL) {
        sources.push("screen_share");
        if permissions.contains(Permissions::SEND_SHARE_SOUND) {
            sources.push("screen_share_audio");
        }
    }
    sources
}

pub struct Media {
    client: Client,
    config: CallConfig,
}

#[derive(Deserialize)]
struct RoomList {
    #[serde(default)]
    rooms: Vec<Room>,
}

#[derive(Deserialize)]
struct Room {
    name: String,
}

#[derive(Default, Deserialize)]
struct Participants {
    #[serde(default)]
    participants: Vec<Participant>,
}

#[derive(Deserialize)]
struct Participant {
    #[serde(default)]
    identity: String,
    #[serde(default)]
    state: String,
    #[serde(default)]
    tracks: Vec<Track>,
    #[serde(default)]
    permission: Permission,
}

#[derive(Default, Deserialize)]
struct Permission {
    /// Only this server decides it, so an app can't pass for one that whispers.
    #[serde(default)]
    can_subscribe: bool,
    #[serde(default)]
    can_publish: bool,
    #[serde(default)]
    can_publish_sources: BTreeSet<String>,
    #[serde(default)]
    can_publish_data: bool,
    #[serde(default)]
    can_update_metadata: bool,
    #[serde(default)]
    hidden: bool,
}

#[derive(Deserialize)]
struct Track {
    #[serde(default)]
    source: String,
    #[serde(default)]
    muted: bool,
}

#[derive(Serialize)]
struct Grant<'a> {
    iss: &'a str,
    nbf: u64,
    exp: u64,
    video: Value,
}

impl Media {
    pub fn new(config: CallConfig) -> Self {
        let client = Client::builder()
            .no_proxy()
            .redirect(redirect::Policy::none())
            .timeout(PATIENCE)
            .build()
            .expect("the HTTP client has no settings that can fail");
        Self { client, config }
    }

    pub async fn rooms(&self) -> Result<Rooms> {
        let rooms: RoomList = self
            .ask("ListRooms", json!({ "roomList": true }), json!({}))
            .await?
            .unwrap_or(RoomList { rooms: Vec::new() });
        let mut names: Vec<String> = rooms.rooms.into_iter().map(|room| room.name).collect();
        // Rooms are named after their channel. Anything else but a sound check is not ours.
        let ids: Vec<Uuid> = names.iter().filter_map(|name| name.parse().ok()).collect();
        names.retain(|name| name.starts_with(ROOM_PREFIX));
        let devices: Vec<Vec<Device>> = stream::iter(ids)
            .map(|id| self.devices_in(id))
            .buffer_unordered(AT_ONCE)
            .try_collect()
            .await?;
        let mut rooms = Rooms { sound_checks: names, ..Rooms::default() };
        for device in devices.into_iter().flatten() {
            let of_its_kind = match device.purpose() {
                Purpose::Call => &mut rooms.in_calls,
                Purpose::Whisper => &mut rooms.whispering,
                Purpose::Share | Purpose::ShareVoice => &mut rooms.sharing,
                Purpose::Watch => &mut rooms.watching,
            };
            of_its_kind.push(device);
        }
        Ok(rooms)
    }

    /// Opens a room for so many connections. It closes by itself soon after the last one left.
    pub async fn make_room(&self, name: &str, connections: u32) -> Result<()> {
        let body = json!({
            "name": name,
            "max_participants": connections,
            "empty_timeout": 20,
            "departure_timeout": 1,
        });
        self.ask::<Value>("CreateRoom", json!({ "roomCreate": true }), body).await.map(|_| ())
    }

    /// Disconnects everyone in a room. It does no harm if it is gone.
    pub async fn delete_room(&self, name: &str) -> Result<()> {
        let grant = json!({ "roomCreate": true });
        self.ask::<Value>("DeleteRoom", grant, json!({ "room": name })).await.map(|_| ())
    }

    /// Ends every call, because another machine is in charge now.
    pub async fn end_all(&self) -> Result<()> {
        let found: Option<RoomList> =
            self.ask("ListRooms", json!({ "roomList": true }), json!({})).await?;
        for room in found.map_or_else(Vec::new, |found| found.rooms) {
            self.delete_room(&room.name).await?;
        }
        Ok(())
    }

    /// Every connection to one channel's room.
    pub async fn devices_in(&self, channel_id: Uuid) -> Result<Vec<Device>> {
        let grant = json!({ "roomAdmin": true, "room": channel_id });
        let found: Option<Participants> =
            self.ask("ListParticipants", grant, json!({ "room": channel_id })).await?;
        Ok(devices_from(channel_id, found.unwrap_or_default()))
    }

    /// Disconnects all of a person's devices from a call, with their shares. False if no
    /// device was in it. A share stays if `goes_on` says so for its device.
    pub async fn remove_person(
        &self,
        channel_id: Uuid,
        user_id: Uuid,
        goes_on: impl Fn((Uuid, Uuid)) -> bool,
    ) -> Result<bool> {
        self.remove_devices(&self.devices_in(channel_id).await?, user_id, goes_on).await
    }

    /// The same for someone's devices among these, which are all in one channel.
    pub async fn remove_devices(
        &self,
        devices: impl IntoIterator<Item = &Device>,
        user_id: Uuid,
        goes_on: impl Fn((Uuid, Uuid)) -> bool,
    ) -> Result<bool> {
        let mut was_in_call = false;
        for device in devices {
            let Some(owner) = device.owner().filter(|owner| owner.0 == user_id) else { continue };
            let goes = match device.purpose() {
                Purpose::Call => true,
                Purpose::Share | Purpose::ShareVoice => !goes_on(owner),
                Purpose::Whisper | Purpose::Watch => false,
            };
            if goes {
                self.remove(device).await?;
                was_in_call |= device.is_in_call();
            }
        }
        Ok(was_in_call)
    }

    /// Disconnects a device's whisper connection to a channel, if it has one at this moment.
    /// Its connection to the call of that channel would have the same identity, so the
    /// device's lock in `old_whispers` must be held: while it is, it is not let into a call.
    pub async fn end_whisper(&self, channel_id: Uuid, identity: &str) -> Result<()> {
        for device in self.devices_in(channel_id).await? {
            if device.purpose() == Purpose::Whisper && device.identity == identity {
                self.remove(&device).await?;
            }
        }
        Ok(())
    }

    /// Disconnects a device. It does no harm if the device has just left.
    pub async fn remove(&self, device: &Device) -> Result<()> {
        let mut body = json!({
            "room": device.channel_id,
            "identity": device.identity,
            // Tokens from before this moment stop working for this device. LiveKit adds a
            // minute by default, which would keep out someone who is let back in.
            "revoke_token_ts": get_current_timestamp(),
        });
        if self.change("RemoveParticipant", device, body.clone()).await.is_ok() {
            return Ok(());
        }
        // LiveKit refuses this when its clock is more than a minute off. Getting the person
        // out matters more.
        body.as_object_mut().expect("made above").remove("revoke_token_ts");
        self.change("RemoveParticipant", device, body).await
    }

    /// Sets what a device may send. LiveKit ends whatever it no longer may.
    pub async fn limit(&self, device: &Device, sources: &[&str]) -> Result<()> {
        self.set_rights(device, sources, true).await
    }

    /// Leaves a share only its picture, as if its token had never been for sound.
    pub async fn silence_share(&self, device: &Device) -> Result<()> {
        self.set_rights(device, &SHARE_SOURCES, false).await
    }

    async fn set_rights(&self, device: &Device, sources: &[&str], can_hear: bool) -> Result<()> {
        let names: Vec<String> = sources.iter().map(|s| s.to_uppercase()).collect();
        let body = json!({
            "room": device.channel_id,
            "identity": device.identity,
            // The same as in the token that `calls` makes.
            "permission": {
                "can_subscribe": can_hear,
                "can_publish": !sources.is_empty(),
                "can_publish_data": false,
                "can_publish_sources": names,
            },
        });
        self.change("UpdateParticipant", device, body).await
    }

    async fn change(&self, method: &str, device: &Device, body: Value) -> Result<()> {
        let grant = json!({ "roomAdmin": true, "room": device.channel_id });
        self.ask::<Value>(method, grant, body).await.map(|_| ())
    }

    /// `None` when the room has just closed.
    async fn ask<T: DeserializeOwned>(
        &self,
        method: &str,
        video: Value,
        body: Value,
    ) -> Result<Option<T>> {
        let now = get_current_timestamp();
        let grant = Grant { iss: &self.config.api_key, nbf: now, exp: now + TOKEN_SECONDS, video };
        let token = sign(&self.config, &grant)?;
        let url = format!("{}/twirp/livekit.RoomService/{method}", self.config.url);
        let failed = |e: reqwest::Error| Error::Internal(format!("{method}: {}", explain(&e)));
        let reply = self.client.post(url).bearer_auth(token).json(&body).send().await;
        let reply = reply.map_err(failed)?;
        if reply.status() == StatusCode::NOT_FOUND && method != "ListRooms" {
            return Ok(None);
        }
        let mut reply = reply.error_for_status().map_err(failed)?;
        let mut answer = Vec::new();
        while let Some(part) = reply.chunk().await.map_err(failed)? {
            answer.extend_from_slice(&part);
            if answer.len() > ANSWER_BYTES {
                return Err(Error::Internal(format!("{method}: the answer is too long")));
            }
        }
        let answer = serde_json::from_slice(&answer);
        // Its text can quote the answer.
        answer.map(Some).map_err(|e: serde_json::Error| {
            let kind = e.classify();
            Error::Internal(format!("{method}: cannot read the answer: {kind:?}"))
        })
    }
}

/// Says what went wrong in fixed words and with the system's own reason. The error's texts can
/// hold an address, which must not be in the log.
fn explain(error: &reqwest::Error) -> String {
    if let Some(status) = error.status() {
        return format!("it answered with {}", status.as_u16());
    }
    let what = if error.is_timeout() {
        "no answer in time"
    } else if error.is_connect() {
        "could not connect"
    } else {
        "the request failed"
    };
    let mut causes = std::iter::successors(error.source(), |&cause| cause.source());
    match causes.find_map(|cause| cause.downcast_ref::<io::Error>()) {
        Some(cause) => match cause.raw_os_error() {
            Some(code) => format!("{what}: {}", io::Error::from_raw_os_error(code)),
            None => format!("{what}: {}", cause.kind()),
        },
        None => what.into(),
    }
}

/// Signs what LiveKit calls an access token. The default header is HS256, which is what
/// it expects.
pub fn sign(config: &CallConfig, grant: &impl Serialize) -> Result<String> {
    EncodingKey::from_secret(config.api_secret.as_bytes())
        .and_then(|key| encode(&Header::default(), grant, &key))
        .map_err(|e| Error::Internal(format!("could not sign a call token: {e}")))
}

fn devices_from(channel_id: Uuid, found: Participants) -> Vec<Device> {
    let present = found.participants.into_iter().filter(|p| p.state != "DISCONNECTED");
    let device = |p: Participant| Device {
        channel_id,
        identity: p.identity,
        sharing_screen: p.tracks.iter().any(|t| t.source == "SCREEN_SHARE" && !t.muted),
        // Also a paused one, because it can go on at any moment.
        has_camera_on: p.tracks.iter().any(|t| t.source == "CAMERA"),
        can_hear: p.permission.can_subscribe,
        only_receives: p.permission.can_subscribe
            && !p.permission.can_publish
            && !p.permission.can_publish_data
            && !p.permission.can_update_metadata
            && !p.permission.hidden,
        may_send: if p.permission.can_publish {
            p.permission.can_publish_sources
        } else {
            BTreeSet::new()
        },
    };
    present.map(device).collect()
}

#[cfg(test)]
mod tests {
    use axum::{
        Json, Router,
        routing::{MethodRouter, post},
    };
    use tokio::net::TcpListener;

    use super::*;

    /// A stand-in for LiveKit that answers one kind of request.
    async fn livekit(method: &str, answer: MethodRouter) -> Media {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}", listener.local_addr().unwrap());
        let app = Router::new().route(&format!("/twirp/livekit.RoomService/{method}"), answer);
        tokio::spawn(async move { axum::serve(listener, app).await });
        Media::new(CallConfig {
            public_url: String::new(),
            url,
            api_key: "key".into(),
            api_secret: "test-only-secret-that-is-32-chars-or-more".into(),
            signing_key: None,
        })
    }

    #[tokio::test]
    async fn an_endless_answer_is_cut_off() {
        let answer = async || format!("{{\"rooms\":[]{}}}", " ".repeat(ANSWER_BYTES));
        let media = livekit("ListRooms", post(answer)).await;
        let error = media.rooms().await.err().unwrap();
        assert!(format!("{error:?}").contains("too long"), "{error:?}");
    }

    #[tokio::test]
    async fn an_error_never_quotes_the_answer_or_the_address() {
        let media = livekit("ListRooms", post(async || r#"{"rooms":"private"}"#)).await;
        let error = format!("{:?}", media.rooms().await.err().unwrap());
        assert!(error.contains("cannot read") && !error.contains("private"), "{error}");

        let media = livekit("ListRooms", post(async || StatusCode::UNAUTHORIZED)).await;
        let error = format!("{:?}", media.rooms().await.err().unwrap());
        assert!(error.contains("401") && !error.contains("127.0.0.1"), "{error}");
    }

    #[tokio::test]
    async fn people_are_removed_even_when_the_clocks_differ() {
        let answer = async |Json(body): Json<Value>| match body.get("revoke_token_ts") {
            Some(_) => Err(StatusCode::BAD_REQUEST),
            None => Ok(Json(json!({}))),
        };
        let media = livekit("RemoveParticipant", post(answer)).await;
        let device = Device {
            channel_id: Uuid::new_v4(),
            identity: "someone".into(),
            sharing_screen: false,
            has_camera_on: false,
            may_send: BTreeSet::new(),
            can_hear: true,
            only_receives: false,
        };
        media.remove(&device).await.unwrap();
    }
}
