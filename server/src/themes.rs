//! Looks for the app that people share with everyone on a server. The server keeps each
//! theme as a file, and never uses what is in it.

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
    png, text,
};

type State = axum::extract::State<App>;

/// In bytes. Many web proxies refuse more than this unless told otherwise.
const LARGEST: usize = 1_000_000;
/// Without a picture.
const LARGEST_PLAIN: usize = 64 * 1024;
const NAME_CHARS: usize = 40;
const PER_SERVER: i64 = 100;
const PER_PERSON: i64 = 10;
const SLOWEST_UPLOAD: Duration = Duration::from_secs(30);

#[derive(Serialize, sqlx::FromRow)]
pub struct Theme {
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
) -> Result<Json<Vec<Theme>>> {
    let mut db = app.db.acquire().await?;
    Access::load(&mut db, server_id, caller.user_id).await?;
    let themes = sqlx::query_as(
        "SELECT id, name, octet_length(file) AS size, shared_by, created_at FROM themes
         WHERE server_id = $1 ORDER BY id DESC",
    )
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(themes))
}

/// Takes the theme file itself.
pub async fn share(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    request: Request,
) -> Result<(StatusCode, Json<Theme>)> {
    let body = request.into_body();
    // From `Content-Length`, which the web server then holds the app to.
    if body.size_hint().exact().is_none_or(|size| size > LARGEST as u64) {
        return invalid(format!("A theme can have at most {LARGEST} bytes."));
    }
    app.limits.theme(caller.user_id)?;
    // Before the file arrives, and again once nobody can change it.
    let access = Access::load(&mut *app.db.acquire().await?, server_id, caller.user_id).await?;
    require_sharing(&access)?;
    let file = timeout(SLOWEST_UPLOAD, body::to_bytes(body, LARGEST))
        .await
        .map_err(|_| Error::Invalid("The upload took too long.".into()))?
        .map_err(|_| Error::Invalid("The upload was cut off.".into()))?;
    let file = std::str::from_utf8(&file).map_err(|_| not_a_theme())?;
    let name = name_of(file).ok_or_else(not_a_theme)?;

    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    require_sharing(&Access::load(&mut tx, server_id, caller.user_id).await?)?;
    let (all, own): (i64, i64) = sqlx::query_as(
        "SELECT count(*), count(*) FILTER (WHERE shared_by = $2) FROM themes WHERE server_id = $1",
    )
    .bind(server_id)
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    if own >= PER_PERSON {
        return Err(Error::Conflict("You share 10 themes here. Take one out first."));
    }
    if all >= PER_SERVER {
        return Err(Error::Conflict("This server has too many themes."));
    }
    let theme = sqlx::query_as(
        "INSERT INTO themes (id, server_id, shared_by, name, file) VALUES ($1, $2, $3, $4, $5)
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
    Ok((StatusCode::CREATED, Json(theme)))
}

pub async fn show(
    app: State,
    caller: Caller,
    Path((server_id, id)): Path<(Uuid, Uuid)>,
) -> Result<Response> {
    let mut db = app.db.acquire().await?;
    Access::load(&mut db, server_id, caller.user_id).await?;
    let file: String =
        sqlx::query_scalar("SELECT file FROM themes WHERE id = $1 AND server_id = $2")
            .bind(id)
            .bind(server_id)
            .fetch_one(&mut *db)
            .await?;
    let mut response = file.into_response();
    files::only_save(response.headers_mut());
    Ok(response)
}

/// For whoever shared it, and for people who may delete the messages of others.
pub async fn remove(
    app: State,
    caller: Caller,
    Path((server_id, id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    let shared_by: Uuid =
        sqlx::query_scalar("SELECT shared_by FROM themes WHERE id = $1 AND server_id = $2")
            .bind(id)
            .bind(server_id)
            .fetch_one(&mut *tx)
            .await?;
    let is_own = shared_by == caller.user_id;
    if !is_own {
        access.require(Permissions::MANAGE_MESSAGES)?;
    }
    sqlx::query("DELETE FROM themes WHERE id = $1").bind(id).execute(&mut *tx).await?;
    if !is_own {
        Entry::new("theme_removed").person(shared_by).add(&mut tx, &access).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

fn not_a_theme() -> Error {
    Error::Invalid("That is not a theme this server accepts.".into())
}

fn require_sharing(access: &Access) -> Result<()> {
    access.require(Permissions::SEND_MESSAGES | Permissions::ATTACH_FILES)
}

/// A theme file, with nothing that this server does not know. No part of it can hold an
/// address or a longer text.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Contents {
    null9_theme: u8,
    name: String,
    colors: Colors,
    layout: Layout,
    #[serde(default, deserialize_with = "not_null")]
    backdrop: Option<Backdrop>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Colors {
    list: String,
    background: String,
    text: String,
    accent: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Layout {
    side: String,
    spacing: String,
    corners: String,
    text_size: String,
}

/// Either a scene and its color, or a picture.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Backdrop {
    #[serde(default, deserialize_with = "not_null")]
    scene: Option<String>,
    #[serde(default, deserialize_with = "not_null")]
    color: Option<String>,
    /// A PNG in base64.
    #[serde(default, deserialize_with = "not_null")]
    picture: Option<String>,
}

/// Without this, a part that is `null` would pass for one that is not there.
fn not_null<'de, T: Deserialize<'de>, D: Deserializer<'de>>(d: D) -> Result<Option<T>, D::Error> {
    T::deserialize(d).map(Some)
}

/// The name in a theme file, or nothing if the file is not a theme.
fn name_of(file: &str) -> Option<String> {
    let theme: Contents = serde_json::from_str(file).ok()?;
    let Colors { list, background, text: words, accent } = &theme.colors;
    let Layout { side, spacing, corners, text_size } = &theme.layout;
    let is_plain = [list, background, words, accent].into_iter().all(|c| is_color(c))
        && [side, spacing, corners, text_size].into_iter().all(|c| is_choice(c));
    let is_whole = match theme.backdrop {
        None => matches!(theme.null9_theme, 1 | 2),
        Some(Backdrop { scene: Some(scene), color: Some(color), picture: None }) => {
            theme.null9_theme == 2 && is_choice(&scene) && is_color(&color)
        }
        Some(Backdrop { scene: None, color: None, picture: Some(picture) }) => {
            theme.null9_theme == 3
                && BASE64_STANDARD.decode(picture).is_ok_and(|image| png::is_backdrop(&image))
        }
        Some(_) => false,
    };
    let is_small = theme.null9_theme == 3 || file.len() <= LARGEST_PLAIN;
    let is_named = text::name("The name", &theme.name, NAME_CHARS).is_ok_and(|n| n == theme.name);
    (is_plain && is_whole && is_small && is_named).then_some(theme.name)
}

fn is_color(value: &str) -> bool {
    value
        .strip_prefix('#')
        .is_some_and(|code| code.len() == 6 && code.bytes().all(|digit| digit.is_ascii_hexdigit()))
}

/// One of the app's own words, such as `compact`. An app may know more of them than this
/// server does.
fn is_choice(value: &str) -> bool {
    (1..=20).contains(&value.len())
        && value.bytes().all(|letter| letter.is_ascii_lowercase() || letter == b'_')
}

#[cfg(test)]
mod tests {
    use serde_json::{Value, json};

    use super::*;

    fn plain() -> Value {
        json!({
            "null9_theme": 1,
            "name": "Zoë’s night",
            "colors": {
                "list": "#010203", "background": "#0a0b0c", "text": "#FFFFFF", "accent": "#00ff00",
            },
            "layout": {
                "side": "left", "spacing": "compact", "corners": "round", "text_size": "medium",
            },
        })
    }

    fn with(change: impl FnOnce(&mut Value)) -> Value {
        let mut theme = plain();
        change(&mut theme);
        theme
    }

    fn drawn(version: u8, backdrop: Value) -> Value {
        with(|theme| {
            theme["null9_theme"] = json!(version);
            theme["backdrop"] = backdrop;
        })
    }

    fn picture() -> String {
        BASE64_STANDARD.encode(png::tests::backdrop(1600, 900))
    }

    #[test]
    fn themes_that_the_app_writes_are_accepted() {
        let scene = json!({ "scene": "city", "color": "#102030" });
        for theme in [plain(), drawn(2, scene), drawn(3, json!({ "picture": picture() }))] {
            assert_eq!(name_of(&theme.to_string()).as_deref(), Some("Zoë’s night"));
        }
    }

    #[test]
    fn anything_else_is_refused() {
        let scene = json!({ "scene": "city", "color": "#102030" });
        let address = "https://example.org/x.png";
        for bad in [
            json!([]),
            with(|t| t["more"] = json!(1)),
            with(|t| t["colors"]["more"] = json!("#102030")),
            with(|t| t["layout"]["side"] = json!(address)),
            with(|t| t["colors"]["text"] = json!("red")),
            with(|t| t["colors"]["text"] = json!("#1020é")),
            with(|t| t["name"] = json!("")),
            with(|t| t["name"] = json!(" x")),
            with(|t| t["name"] = json!("a\u{202e}b")),
            with(|t| t["name"] = json!("x".repeat(41))),
            with(|t| t["null9_theme"] = json!(3)),
            with(|t| t["null9_theme"] = json!(4)),
            drawn(2, Value::Null),
            drawn(2, json!({ "scene": address, "color": "#102030" })),
            drawn(1, scene.clone()),
            drawn(3, scene),
            // Only version 3 may be large, and only a picture makes it that.
            drawn(1, json!({ "picture": picture() })),
            drawn(2, json!({ "picture": picture() })),
            drawn(3, json!({ "picture": address })),
            drawn(3, json!({ "picture": BASE64_STANDARD.encode(b"GIF89a") })),
            drawn(3, json!({ "picture": picture(), "scene": "city", "color": "#102030" })),
            drawn(3, json!({ "picture": picture(), "color": null })),
        ] {
            assert_eq!(name_of(&bad.to_string()), None, "{bad}");
        }
        let padded = format!("{}{}", plain(), " ".repeat(LARGEST_PLAIN));
        assert_eq!(name_of(&padded), None);
        assert_eq!(name_of(&format!("{} {{}}", plain())), None);
    }
}
