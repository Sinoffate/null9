//! Lets people into voice channels. The media server does the rest: this server
//! never sees audio, video or the keys that encrypt them.

use std::collections::{HashMap, HashSet, hash_map::Entry};

use futures_util::{StreamExt, stream};
use jsonwebtoken::get_current_timestamp;
use serde::Serialize;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    channels::Kind,
    error::{Error, Result},
    extract::{Json, Path},
    media::{self, Device, Media},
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
    let sources = media::sources(permissions);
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
    let token = media::sign(config, &grant)?;
    Ok(Json(Call { url: config.public_url.clone(), room, token, screen_limits }))
}

/// What has to happen to a device so that it matches what its owner may do now.
enum Fix {
    Remove,
    Limit(Vec<&'static str>),
}

/// Brings every call in line with what people may do at this moment. This is how being
/// kicked, banned, signed out or limited reaches a call. It compares everything instead
/// of following changes, so nothing is lost when either server restarts, and someone who
/// comes back with an old token is taken out again.
pub async fn enforce(app: &App, media: &Media, devices: &[Device]) -> Result<()> {
    let fixes = find_fixes(app, devices).await?;
    // A list first: the compiler cannot follow the lifetimes through a mapped stream.
    let work: Vec<_> = fixes.into_iter().map(|(device, fix)| apply(media, device, fix)).collect();
    let results: Vec<Result<()>> = stream::iter(work).buffer_unordered(8).collect().await;
    // Try all of them, even when one fails. The next round tries again.
    results.into_iter().collect()
}

async fn apply(media: &Media, device: &Device, fix: Fix) -> Result<()> {
    match fix {
        Fix::Remove => media.remove(device).await,
        Fix::Limit(sources) => media.limit(device, &sources).await,
    }
}

async fn find_fixes<'a>(app: &App, devices: &'a [Device]) -> Result<Vec<(&'a Device, Fix)>> {
    if devices.is_empty() {
        return Ok(Vec::new());
    }
    let mut db = app.db.acquire().await?;
    let session_ids: Vec<Uuid> = devices.iter().filter_map(Device::owner).map(|o| o.1).collect();
    let sessions: HashSet<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT user_id, id FROM sessions WHERE id = ANY($1) AND expires_at > now()",
    )
    .bind(session_ids)
    .fetch_all(&mut *db)
    .await?
    .into_iter()
    .collect();
    let channel_ids: Vec<Uuid> = devices.iter().map(|d| d.channel_id).collect();
    let servers: HashMap<Uuid, Uuid> = sqlx::query_as::<_, (Uuid, Uuid)>(
        "SELECT id, server_id FROM channels WHERE id = ANY($1) AND kind = 'voice'",
    )
    .bind(channel_ids)
    .fetch_all(&mut *db)
    .await?
    .into_iter()
    .collect();

    let mut known = HashMap::<(Uuid, Uuid), Option<Access>>::new();
    let mut fixes = Vec::new();
    for device in devices {
        let owner = device.owner().filter(|owner| sessions.contains(owner));
        let server = servers.get(&device.channel_id);
        let (Some((user, _)), Some(&server)) = (owner, server) else {
            // Signed out, the channel is gone, or this server never let them in.
            fixes.push((device, Fix::Remove));
            continue;
        };
        let access = match known.entry((server, user)) {
            Entry::Occupied(found) => found.into_mut(),
            Entry::Vacant(empty) => empty.insert(Access::find(&mut db, server, user).await?),
        };
        let permissions =
            access.as_ref().map_or(Permissions::NONE, |access| access.channel(device.channel_id));
        if !permissions.contains(Permissions::CONNECT) {
            fixes.push((device, Fix::Remove));
            continue;
        }
        let sources = media::sources(permissions);
        if !device.may_send(&sources) {
            fixes.push((device, Fix::Limit(sources)));
        }
    }
    Ok(fixes)
}
