//! Asks the media server, LiveKit, who is in its rooms.

use std::{collections::BTreeMap, time::Duration};

use futures_util::{StreamExt, TryStreamExt, stream};
use jsonwebtoken::{EncodingKey, Header, encode, get_current_timestamp};
use reqwest::{Client, StatusCode, redirect};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use serde_json::{Value, json};
use uuid::Uuid;

use crate::{
    config::CallConfig,
    error::{Error, Result},
    presence::Calls,
};

/// Each request takes well under this on the same machine.
const PATIENCE: Duration = Duration::from_secs(2);
const AT_ONCE: usize = 8;
const TOKEN_SECONDS: u64 = 60;
/// Room for far more people than a server can hold.
const ANSWER_BYTES: usize = 16 * 1024 * 1024;

/// One person in a call, whichever device they use.
#[derive(Clone, Copy, Default, PartialEq, Serialize)]
pub struct InCall {
    sharing_screen: bool,
}

pub struct Media {
    client: Client,
    config: CallConfig,
}

#[derive(Deserialize)]
struct Rooms {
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

    /// Everyone in a call, by voice channel.
    pub async fn calls(&self) -> Result<Calls> {
        let rooms: Rooms = self
            .ask("ListRooms", json!({ "roomList": true }), json!({}))
            .await?
            .unwrap_or(Rooms { rooms: Vec::new() });
        // Rooms are named after their channel. Anything else is not ours.
        let ids = rooms.rooms.into_iter().filter_map(|room| room.name.parse::<Uuid>().ok());
        let calls: Calls = stream::iter(ids)
            .map(async |id| {
                let grant = json!({ "roomAdmin": true, "room": id });
                let found: Option<Participants> =
                    self.ask("ListParticipants", grant, json!({ "room": id })).await?;
                Ok::<_, Error>((id, people(found.unwrap_or_default())))
            })
            .buffer_unordered(AT_ONCE)
            .try_collect()
            .await?;
        Ok(calls.into_iter().filter(|(_, people)| !people.is_empty()).collect())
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
        let failed = |e: reqwest::Error| Error::Internal(format!("{method}: {e}"));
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
        answer.map(Some).map_err(|e| Error::Internal(format!("{method}: {e}")))
    }
}

/// Signs what LiveKit calls an access token. The default header is HS256, which is what
/// it expects.
pub fn sign(config: &CallConfig, grant: &impl Serialize) -> Result<String> {
    EncodingKey::from_secret(config.api_secret.as_bytes())
        .and_then(|key| encode(&Header::default(), grant, &key))
        .map_err(|e| Error::Internal(format!("could not sign a call token: {e}")))
}

/// Joins a person's devices into one entry.
fn people(found: Participants) -> BTreeMap<Uuid, InCall> {
    let mut people = BTreeMap::<Uuid, InCall>::new();
    for participant in found.participants {
        // Identities are "<user id>:<session id>".
        let user = participant.identity.split(':').next().and_then(|id| id.parse().ok());
        let Some(user) = user.filter(|_| participant.state != "DISCONNECTED") else { continue };
        people.entry(user).or_default().sharing_screen |=
            participant.tracks.iter().any(|t| t.source == "SCREEN_SHARE" && !t.muted);
    }
    people
}

#[cfg(test)]
mod tests {
    use axum::{Router, routing::post};
    use tokio::net::TcpListener;

    use super::*;

    #[tokio::test]
    async fn an_endless_answer_is_cut_off() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}", listener.local_addr().unwrap());
        let answer = async || format!("{{\"rooms\":[]{}}}", " ".repeat(ANSWER_BYTES));
        let app = Router::new().route("/twirp/livekit.RoomService/ListRooms", post(answer));
        tokio::spawn(async move { axum::serve(listener, app).await });
        let media = Media::new(CallConfig {
            public_url: String::new(),
            url,
            api_key: "key".into(),
            api_secret: "test-only-secret-that-is-32-chars-or-more".into(),
        });
        let error = media.calls().await.err().unwrap();
        assert!(format!("{error:?}").contains("too long"), "{error:?}");
    }
}
