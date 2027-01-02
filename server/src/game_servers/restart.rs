//! Asks the program that restarts game servers to do so, and reads how that goes.
//!
//! That program has Docker's socket, so this server gets no say in what it does: it can only
//! leave an empty file with the id of a game server. `docs/decisions/0020` says why.

use std::{collections::HashMap, path::Path as FilePath, time::Duration};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use tokio::fs;
use uuid::Uuid;

use super::{State, list, read, visible_to};
use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result},
    events,
    extract::Path,
    log::Entry,
    permissions::Permissions,
};

/// The program writes its file every 10 seconds.
const SILENCE: Duration = Duration::from_secs(60);
/// The program keeps to this too, whatever this server says.
const PAUSE: time::Duration = time::Duration::minutes(10);

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Container {
    Running,
    Stopped,
    /// There is none with the name that the host wrote.
    Missing,
    Restarting,
    /// The program that restarts went silent.
    Unknown,
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
enum Ended {
    Worked,
    Failed,
}

/// What the program says about one game server.
#[derive(Clone, Copy, Debug, Deserialize)]
pub struct Reported {
    pub container: Container,
    #[serde(with = "time::serde::timestamp::option")]
    restarted_at: Option<OffsetDateTime>,
    ended: Option<Ended>,
}

impl Reported {
    /// When it can be restarted again, if that is not now.
    pub fn again_at(&self) -> Option<OffsetDateTime> {
        let again = self.restarted_at?.checked_add(PAUSE)?;
        (again > OffsetDateTime::now_utc()).then_some(again)
    }
}

#[derive(Deserialize)]
struct Line {
    id: String,
    #[serde(flatten)]
    reported: Reported,
}

/// Every game server whose container the host listed.
pub async fn reported(app: &App) -> HashMap<String, Reported> {
    let Some(folder) = app.config.games_dir.as_deref() else { return HashMap::new() };
    let Some((lines, _, is_old)) =
        read::<Vec<Line>>(&folder.join("running/containers.json"), SILENCE).await
    else {
        return HashMap::new();
    };
    let mut all = HashMap::new();
    for Line { id, mut reported } in lines {
        if !list::is_id(&id) {
            continue;
        }
        if is_old {
            reported.container = Container::Unknown;
        } else if reported.container == Container::Running && is_waiting(folder, &id).await {
            reported.container = Container::Restarting;
        }
        all.insert(id, reported);
    }
    all
}

/// Whether the program has not taken up the request yet.
async fn is_waiting(folder: &FilePath, id: &str) -> bool {
    fs::try_exists(folder.join("request").join(id)).await.unwrap_or(false)
}

/// Who asked for the last restart in one server.
#[derive(sqlx::FromRow)]
pub struct Asked {
    game_id: String,
    asked_at: OffsetDateTime,
    user_id: Option<Uuid>,
    name: Option<String>,
}

pub async fn asked(db: &mut PgConnection, server: Uuid) -> Result<HashMap<String, Asked>> {
    let rows: Vec<Asked> = sqlx::query_as(
        "SELECT r.game_id, r.asked_at, r.user_id, u.display_name AS name
         FROM game_server_restarts r LEFT JOIN users u ON u.id = r.user_id
         WHERE r.server_id = $1",
    )
    .bind(server)
    .fetch_all(db)
    .await?;
    Ok(rows.into_iter().map(|row| (row.game_id.clone(), row)).collect())
}

#[derive(Debug, Serialize)]
pub struct LastRestart {
    #[serde(with = "time::serde::rfc3339")]
    at: OffsetDateTime,
    /// `None` while it goes on, and if nobody knows.
    ended: Option<Ended>,
    /// Who asked for it, if that was in this server. The nil id if they deleted their account.
    by: Option<By>,
}

#[derive(Debug, Serialize)]
struct By {
    id: Uuid,
    name: String,
}

impl LastRestart {
    pub fn new(reported: &Reported, asked: Option<&Asked>) -> Option<Self> {
        let at = reported.restarted_at?;
        // Otherwise someone in another server asked for this one.
        let asked = asked.filter(|asked| (at - asked.asked_at).abs() < PAUSE);
        let by = asked.map(|asked| By {
            id: asked.user_id.unwrap_or_default(),
            name: asked.name.clone().unwrap_or_else(|| "Deleted account".into()),
        });
        Some(Self { at, ended: reported.ended, by })
    }
}

/// Asks for a restart. The program does it within seconds, and gives the game two minutes to
/// save.
pub async fn restart(
    app: State,
    caller: Caller,
    Path((server, id)): Path<(Uuid, String)>,
) -> Result<StatusCode> {
    const TOO_SOON: Error =
        Error::Conflict("This game server was restarted less than 10 minutes ago.");
    let mut db = app.db.acquire().await?;
    may_restart(&mut db, caller, server, &id).await?;
    drop(db);
    let Some(reported) = reported(&app).await.remove(&id) else {
        return Err(Error::Conflict("This game server can't be restarted from the app."));
    };
    match reported.container {
        Container::Running => {}
        Container::Restarting => return Err(Error::Conflict("It is already restarting.")),
        Container::Stopped | Container::Missing => {
            return Err(Error::Conflict("Only a game server that runs can be restarted."));
        }
        Container::Unknown => {
            return Err(Error::Conflict("Restarting does not work right now."));
        }
    }
    if reported.again_at().is_some() {
        return Err(TOO_SOON);
    }

    let mut tx = app.db.begin().await?;
    // Someone who is kicked meanwhile must not get through.
    events::lock_server(&mut tx, server).await?;
    let access = may_restart(&mut tx, caller, server, &id).await?;
    // Asking again is fine after a minute if nothing came of it, as when the program was off. It
    // writes down whole seconds, so a restart can look a little older than the request for it.
    let is_new = sqlx::query(
        "INSERT INTO game_server_restarts AS r (game_id, server_id, user_id) VALUES ($1, $2, $3)
         ON CONFLICT (game_id) DO UPDATE
         SET server_id = excluded.server_id, user_id = excluded.user_id, asked_at = now()
         WHERE r.asked_at < now() - interval '10 minutes'
             OR r.asked_at < now() - interval '1 minute'
                 AND r.asked_at > coalesce($4, '-infinity') + interval '2 seconds'",
    )
    .bind(&id)
    .bind(server)
    .bind(caller.user_id)
    .bind(reported.restarted_at)
    .execute(&mut *tx)
    .await?;
    if is_new.rows_affected() == 0 {
        return Err(TOO_SOON);
    }
    Entry::new("game_server_restarted").detail("game_server", &id).add(&mut tx, &access).await?;
    // First what the log says, so that no restart is missing there.
    tx.commit().await?;
    ask(&app, &id).await?;
    Ok(StatusCode::NO_CONTENT)
}

async fn may_restart(
    db: &mut PgConnection,
    caller: Caller,
    server: Uuid,
    id: &str,
) -> Result<Access> {
    let access = Access::load(&mut *db, server, caller.user_id).await?;
    access.require(Permissions::RESTART_GAME_SERVERS)?;
    if !visible_to(db, &access).await?.contains(id) {
        return Err(Error::NotFound);
    }
    Ok(access)
}

/// The id is one that the program reported, so it names a file and no path.
async fn ask(app: &App, id: &str) -> Result<()> {
    let failed = |why: String| Error::Internal(format!("could not ask for a restart: {why}"));
    let folder = app.config.games_dir.as_deref().ok_or_else(|| failed("it is off".into()))?;
    let written = fs::write(folder.join("request").join(id), "").await;
    written.map_err(|error| failed(error.to_string()))
}
