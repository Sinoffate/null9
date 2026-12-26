//! Lets people into voice channels. The media server does the rest: this server
//! never sees audio, video or the keys that encrypt them.

use jsonwebtoken::{EncodingKey, Header, encode, get_current_timestamp};
use serde::Serialize;
use uuid::Uuid;

use crate::{
    App, access,
    auth::Caller,
    channels::Kind,
    error::{Error, Result},
    extract::{Json, Path},
    permissions::Permissions,
    servers::ScreenLimits,
};

type State = axum::extract::State<App>;

/// Long enough to connect. Being in a call does not depend on it.
const SECONDS: u64 = 5 * 60;

#[derive(Serialize)]
pub struct Call {
    url: String,
    room: String,
    token: String,
    /// What the app must keep to when sharing a screen.
    screen_limits: ScreenLimits,
}

/// What LiveKit reads from the token, in the names it uses.
#[derive(Serialize)]
struct Grant {
    iss: String,
    sub: String,
    nbf: u64,
    exp: u64,
    name: String,
    video: Video,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Video {
    room: String,
    room_join: bool,
    can_subscribe: bool,
    can_publish: bool,
    can_publish_data: bool,
    can_publish_sources: Vec<&'static str>,
}

pub async fn join(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<Json<Call>> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::CONNECT)?;
    let (kind, name): (Kind, String) = sqlx::query_as(
        "SELECT c.kind, u.display_name FROM channels c, users u WHERE c.id = $1 AND u.id = $2",
    )
    .bind(channel_id)
    .bind(caller.user_id)
    .fetch_one(&mut *db)
    .await?;
    if kind != Kind::Voice {
        return Err(Error::Forbidden("Text channels do not hold calls."));
    }
    let screen_limits = sqlx::query_as(
        "SELECT screen_max_height, screen_max_fps, screen_max_kbps FROM servers WHERE id = $1",
    )
    .bind(access.server_id)
    .fetch_one(&mut *db)
    .await?;
    let Some(config) = &app.config.calls else {
        return Err(Error::Unavailable("Calls are not set up on this server."));
    };

    let permissions = access.channel(channel_id);
    let mut sources = Vec::new();
    if permissions.contains(Permissions::SPEAK) {
        sources.push("microphone");
    }
    if permissions.contains(Permissions::SHARE_SCREEN) {
        sources.extend(["screen_share", "screen_share_audio"]);
    }
    let room = channel_id.to_string();
    let now = get_current_timestamp();
    let grant = Grant {
        iss: config.api_key.clone(),
        sub: format!("{}:{}", caller.user_id, caller.session_id),
        nbf: now,
        exp: now + SECONDS,
        name,
        video: Video {
            room: room.clone(),
            room_join: true,
            can_subscribe: true,
            // An empty list of sources would mean "any source" to LiveKit.
            can_publish: !sources.is_empty(),
            // The call key design does not trust these messages, so nobody may send them.
            can_publish_data: false,
            can_publish_sources: sources,
        },
    };
    // The default header is HS256, which is what LiveKit expects.
    let token = EncodingKey::from_secret(config.api_secret.as_bytes())
        .and_then(|key| encode(&Header::default(), &grant, &key))
        .map_err(|e| Error::Internal(format!("could not sign a call token: {e}")))?;
    Ok(Json(Call { url: config.public_url.clone(), room, token, screen_limits }))
}
