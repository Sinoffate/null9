//! Sets of the app's own sounds that people share with everyone on a server. The server
//! keeps each one as a file, and never plays or changes what is in it.

use std::time::Duration;

use axum::{
    body::{self, HttpBody},
    extract::Request,
    http::StatusCode,
    response::{IntoResponse, Response},
};
use base64::{Engine, prelude::BASE64_STANDARD};
use serde::{Deserialize, Deserializer, Serialize};
use time::OffsetDateTime;
use tokio::time::timeout;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events,
    extract::{Json, Path},
    files,
    log::Entry,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

/// In bytes. Many web proxies refuse more than this unless told otherwise.
const LARGEST: usize = 1_000_000;
/// 3 seconds of one channel, with 48,000 samples a second of 2 bytes each.
const LARGEST_SOUND: usize = 3 * 48_000 * 2;
const NAME_CHARS: usize = 40;
const PER_SERVER: i64 = 50;
const PER_PERSON: i64 = 5;
const SLOWEST_UPLOAD: Duration = Duration::from_secs(30);

#[derive(Serialize, sqlx::FromRow)]
pub struct SoundPack {
    id: Uuid,
    name: String,
    /// In bytes.
    size: i32,
    shared_by: Uuid,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
}

/// The newest first.
pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Vec<SoundPack>>> {
    let mut db = app.db.acquire().await?;
    Access::load(&mut db, server_id, caller.user_id).await?;
    let packs = sqlx::query_as(
        "SELECT id, name, octet_length(file) AS size, shared_by, created_at FROM sound_packs
         WHERE server_id = $1 ORDER BY id DESC",
    )
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(packs))
}

/// Takes the file of the pack itself.
pub async fn share(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    request: Request,
) -> Result<(StatusCode, Json<SoundPack>)> {
    let body = request.into_body();
    // From `Content-Length`, which the web server then holds the app to.
    if body.size_hint().exact().is_none_or(|size| size > LARGEST as u64) {
        return invalid(format!("A sound pack can have at most {LARGEST} bytes."));
    }
    app.limits.theme(caller.user_id)?;
    // Before the file arrives, and again once nobody can change it.
    let access = Access::load(&mut *app.db.acquire().await?, server_id, caller.user_id).await?;
    require_sharing(&access)?;
    let file = timeout(SLOWEST_UPLOAD, body::to_bytes(body, LARGEST))
        .await
        .map_err(|_| Error::Invalid("The upload took too long.".into()))?
        .map_err(|_| Error::Invalid("The upload was cut off.".into()))?;
    let file = std::str::from_utf8(&file).map_err(|_| not_a_pack())?;
    let name = name_of(file).ok_or_else(not_a_pack)?;

    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    require_sharing(&Access::load(&mut tx, server_id, caller.user_id).await?)?;
    let (all, own): (i64, i64) = sqlx::query_as(
        "SELECT count(*), count(*) FILTER (WHERE shared_by = $2) FROM sound_packs
         WHERE server_id = $1",
    )
    .bind(server_id)
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    if own >= PER_PERSON {
        return Err(Error::Conflict("You share 5 sound packs here. Take one out first."));
    }
    if all >= PER_SERVER {
        return Err(Error::Conflict("This server has too many sound packs."));
    }
    let pack = sqlx::query_as(
        "INSERT INTO sound_packs (id, server_id, shared_by, name, file)
         VALUES ($1, $2, $3, $4, $5)
         RETURNING id, name, octet_length(file) AS size, shared_by, created_at",
    )
    .bind(Uuid::now_v7())
    .bind(server_id)
    .bind(caller.user_id)
    .bind(name)
    .bind(file)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(pack)))
}

pub async fn show(
    app: State,
    caller: Caller,
    Path((server_id, id)): Path<(Uuid, Uuid)>,
) -> Result<Response> {
    let mut db = app.db.acquire().await?;
    Access::load(&mut db, server_id, caller.user_id).await?;
    let file: String =
        sqlx::query_scalar("SELECT file FROM sound_packs WHERE id = $1 AND server_id = $2")
            .bind(id)
            .bind(server_id)
            .fetch_one(&mut *db)
            .await?;
    let mut response = file.into_response();
    files::only_save(response.headers_mut());
    Ok(response)
}

/// For whoever shared it, and for people who may remove the themes of others.
pub async fn remove(
    app: State,
    caller: Caller,
    Path((server_id, id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    let shared_by: Uuid =
        sqlx::query_scalar("SELECT shared_by FROM sound_packs WHERE id = $1 AND server_id = $2")
            .bind(id)
            .bind(server_id)
            .fetch_one(&mut *tx)
            .await?;
    let is_own = shared_by == caller.user_id;
    if !is_own {
        access.require(Permissions::REMOVE_THEMES)?;
    }
    sqlx::query("DELETE FROM sound_packs WHERE id = $1").bind(id).execute(&mut *tx).await?;
    if !is_own {
        Entry::new("sound_pack_removed").person(shared_by).add(&mut tx, &access).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

fn not_a_pack() -> Error {
    Error::Invalid("That is not a sound pack this server accepts.".into())
}

/// The same permission as for themes, because both change how the app of others can be.
fn require_sharing(access: &Access) -> Result<()> {
    access.require(Permissions::SEND_MESSAGES | Permissions::SHARE_THEMES)
}

/// The file of a pack, with nothing that this server does not know.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Contents {
    null9_sounds: u8,
    name: String,
    sounds: Sounds,
}

/// Each is bare samples in base64, so there is no format to get wrong. A pack may leave
/// some out. The sounds of a recording and of whispers are not here, because nobody may
/// change those.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Sounds {
    #[serde(default, deserialize_with = "not_null")]
    mute: Option<String>,
    #[serde(default, deserialize_with = "not_null")]
    unmute: Option<String>,
    #[serde(default, deserialize_with = "not_null")]
    deafen: Option<String>,
    #[serde(default, deserialize_with = "not_null")]
    undeafen: Option<String>,
    #[serde(default, deserialize_with = "not_null")]
    join: Option<String>,
    #[serde(default, deserialize_with = "not_null")]
    arrive: Option<String>,
    #[serde(default, deserialize_with = "not_null")]
    depart: Option<String>,
    #[serde(default, deserialize_with = "not_null")]
    still_there: Option<String>,
}

/// Without this, a sound that is `null` would pass for one that is not there.
fn not_null<'de, D: Deserializer<'de>>(d: D) -> Result<Option<String>, D::Error> {
    String::deserialize(d).map(Some)
}

/// The name in the file of a pack, or nothing if the file is not one.
fn name_of(file: &str) -> Option<String> {
    let pack: Contents = serde_json::from_str(file).ok()?;
    let Sounds { mute, unmute, deafen, undeafen, join, arrive, depart, still_there } = pack.sounds;
    let all = [mute, unmute, deafen, undeafen, join, arrive, depart, still_there];
    let mut sounds = all.iter().flatten().peekable();
    let has_sounds = sounds.peek().is_some() && sounds.all(|sound| is_sound(sound));
    let is_named = text::name("The name", &pack.name, NAME_CHARS).is_ok_and(|n| n == pack.name);
    (pack.null9_sounds == 1 && has_sounds && is_named).then_some(pack.name)
}

/// Any even number of bytes is a sound.
fn is_sound(text: &str) -> bool {
    BASE64_STANDARD
        .decode(text)
        .is_ok_and(|samples| (1..=LARGEST_SOUND).contains(&samples.len()) && samples.len() % 2 == 0)
}

#[cfg(test)]
mod tests {
    use serde_json::{Value, json};

    use super::*;

    const ALL: [&str; 8] =
        ["mute", "unmute", "deafen", "undeafen", "join", "arrive", "depart", "still_there"];

    fn sound(bytes: usize) -> Value {
        json!(BASE64_STANDARD.encode(vec![7; bytes]))
    }

    fn pack(sounds: Value) -> Value {
        json!({ "null9_sounds": 1, "name": "Zoë’s bells", "sounds": sounds })
    }

    fn with(part: &str, value: Value) -> Value {
        let mut pack = pack(json!({ "mute": sound(100) }));
        pack[part] = value;
        pack
    }

    #[test]
    fn packs_that_the_app_writes_are_accepted() {
        let all: Value = ALL.iter().map(|name| (name.to_string(), sound(1000))).collect();
        for good in [pack(all), pack(json!({ "join": sound(LARGEST_SOUND) }))] {
            assert_eq!(name_of(&good.to_string()).as_deref(), Some("Zoë’s bells"));
        }
    }

    #[test]
    fn anything_else_is_refused() {
        for bad in [
            json!([]),
            pack(json!({})),
            pack(json!([])),
            pack(json!({ "mute": null })),
            pack(json!({ "mute": "" })),
            pack(json!({ "mute": sound(3) })),
            pack(json!({ "mute": sound(LARGEST_SOUND + 2) })),
            pack(json!({ "mute": "https://example.org/x.wav" })),
            pack(json!({ "mute": [1, 2] })),
            // Nobody may change these.
            pack(json!({ "mute": sound(100), "recording": sound(100) })),
            pack(json!({ "mute": sound(100), "whisper": sound(100) })),
            with("more", json!(1)),
            with("null9_sounds", json!(2)),
            with("name", json!("")),
            with("name", json!(" x")),
            with("name", json!("a\u{202e}b")),
            with("name", json!("x".repeat(41))),
        ] {
            assert_eq!(name_of(&bad.to_string()), None, "{bad:.200}");
        }
        let one = sound(100);
        let twice =
            format!(r#"{{"null9_sounds":1,"name":"x","sounds":{{"mute":{one},"mute":{one}}}}}"#);
        assert_eq!(name_of(&twice), None);
        assert_eq!(name_of(&format!("{} {{}}", pack(json!({ "mute": one })))), None);
    }
}
