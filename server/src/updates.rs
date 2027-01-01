//! Asks the helper beside this server to install an update, and reads how that goes.
//!
//! The helper has full control of the machine, so this server gets no say in what it does:
//! it can only leave an empty file, which means "now". `docs/decisions/0012` says why.

use std::{
    path::Path,
    time::{Duration, SystemTime},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use tokio::fs;

use crate::{
    App, accounts,
    auth::Caller,
    challenges::Purpose,
    error::{Error, Result},
    extract::Json,
    two_factor::{self, Change},
};

type State = axum::extract::State<App>;

/// The helper gives a sign of life every few seconds.
const SILENCE: Duration = Duration::from_secs(60);

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "kebab-case")]
enum Channel {
    Stable,
    Test,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "kebab-case")]
enum Progress {
    Idle,
    Working,
    Done,
    Failed,
}

/// What the helper says. The app has the sentences for `detail`.
#[derive(Debug, Deserialize, PartialEq, Serialize)]
pub struct Status {
    channel: Channel,
    state: Progress,
    detail: String,
    version: String,
    /// In seconds since 1970.
    at: i64,
    /// How long the change of the database took, when the version was tried on a copy.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    change_seconds: Option<u32>,
}

/// `None` where the helper is off, or went silent.
pub async fn status(app: &App) -> Option<Status> {
    let folder = app.config.update_dir.as_deref()?.join("status");
    let alive = fs::metadata(folder.join("alive")).await.ok()?.modified().ok()?;
    // A time in the future is no reason to think that it stopped.
    let silence = SystemTime::now().duration_since(alive).unwrap_or_default();
    if silence > SILENCE {
        return None;
    }
    serde_json::from_slice(&fs::read(folder.join("status.json")).await.ok()?).ok()
}

/// Asks for an update. It ends every call, so it takes the password again, and the second step
/// of an account that has one.
pub async fn start(app: State, caller: Caller, Json(body): Json<Change>) -> Result<StatusCode> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    let folder = app.config.update_dir.as_deref();
    let (Some(folder), Some(status)) = (folder, status(&app).await) else {
        return Err(Error::Conflict("Updating from the app is off on this server."));
    };
    if status.state == Progress::Working {
        return Err(Error::Conflict("An update is already on its way."));
    }
    let purpose = Purpose::Update(caller.session_id);
    let (tx, _) = two_factor::with_proof(&app, caller, body, purpose).await?;
    tx.commit().await?;
    ask(folder).await?;
    tracing::info!("an update was asked for in the app");
    Ok(StatusCode::NO_CONTENT)
}

async fn ask(folder: &Path) -> Result<()> {
    let written = fs::write(folder.join("request/now"), "").await;
    written.map_err(|error| Error::Internal(format!("could not ask for an update: {error}")))
}
