//! Shows members the game servers that the host listed on the machine.
//!
//! This server contacts none of them. A program of its own asks them, `ask`, and leaves the
//! answers in a file that this one reads. `docs/decisions/0020` says why.

pub mod ask;
pub mod list;
mod minecraft;
mod valve;

use std::{
    collections::HashSet,
    fmt::{self, Display, Formatter},
    time::{Duration, SystemTime},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use tokio::{fs::OpenOptions, io::AsyncReadExt};
use uuid::Uuid;

use self::list::Protocol;
use crate::{
    App,
    access::Access,
    accounts,
    auth::Caller,
    error::{Error, Result, invalid},
    extract::{Json, Path},
    log::Entry,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

/// The program writes the file twice a minute. After this long without that, what is in it
/// may be wrong.
const SILENCE: Duration = Duration::from_secs(120);
/// Far more than the longest list can take.
const MOST_BYTES: u64 = 1_000_000;
const MOST_NAMES: usize = 100;

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
enum Health {
    Up,
    /// It gave no answer.
    Down,
    /// The program that asks went silent.
    Unknown,
}

/// What members see of a game server. The address where it is asked is not in it.
#[derive(Debug, Deserialize, Serialize)]
pub struct Shown {
    id: String,
    name: String,
    /// Which game it is, in the host's words.
    game: Option<String>,
    protocol: Protocol,
    join: Option<String>,
    state: Health,
    /// `None` if it never answered since the program started.
    #[serde(with = "time::serde::rfc3339::option")]
    last_answer_at: Option<OffsetDateTime>,
    players: Option<u32>,
    most_players: Option<u32>,
    map: Option<String>,
    /// Only if the host wants to show them.
    player_names: Option<Vec<String>>,
}

impl Shown {
    /// The game server chose these words, and it can be anyone's. Both the program that
    /// asks and this server do this, because the first one reads what strangers send.
    fn tidy(mut self) -> Self {
        self.name = text::from_stranger(&self.name, 60).unwrap_or_else(|| self.id.clone());
        self.game = self.game.and_then(|game| text::from_stranger(&game, 60));
        self.join = self.join.filter(|join| list::address_with_port(join).is_some());
        self.map = self.map.and_then(|map| text::from_stranger(&map, 60));
        if let Some(names) = &mut self.player_names {
            *names = names.iter().filter_map(|name| text::from_stranger(name, 40)).collect();
            names.truncate(MOST_NAMES);
        }
        self
    }
}

impl Shown {
    fn forget(self) -> Self {
        Self {
            state: Health::Unknown,
            players: None,
            most_players: None,
            map: None,
            player_names: None,
            ..self
        }
    }
}

/// For the host, on the machine itself.
impl Display for Shown {
    fn fmt(&self, f: &mut Formatter) -> fmt::Result {
        write!(f, "{} [{}]: ", self.name, self.id)?;
        if self.state != Health::Up {
            return f.write_str("no answer");
        }
        f.write_str("answers")?;
        if let Some(players) = self.players {
            write!(f, ", {players} playing")?;
        }
        if let Some(most) = self.most_players {
            write!(f, " of {most}")?;
        }
        if let Some(map) = &self.map {
            write!(f, ", map {map}")?;
        }
        if let Some(names) = &self.player_names {
            write!(f, ", names: {}", names.join(", "))?;
        }
        Ok(())
    }
}

/// The host's list with the newest answers, and when they came. `None` where this is off.
async fn all(app: &App) -> Option<(Vec<Shown>, OffsetDateTime)> {
    let file = app.config.games_dir.as_deref()?.join("players/game-servers.json");
    // The program that writes it is not trusted: opening a pipe would wait for good.
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NONBLOCK | libc::O_NOFOLLOW)
        .open(file)
        .await
        .ok()?;
    let about = file.metadata().await.ok()?;
    if !about.is_file() {
        return None;
    }
    let written = about.modified().ok()?;
    let mut content = Vec::new();
    file.take(MOST_BYTES).read_to_end(&mut content).await.ok()?;
    let list: Vec<Shown> = serde_json::from_slice(&content).ok()?;
    // A time in the future is no reason to think that it stopped.
    let is_old = SystemTime::now().duration_since(written).unwrap_or_default() > SILENCE;
    let list = list.into_iter().filter(|game| list::is_id(&game.id)).map(Shown::tidy);
    let list = list.map(|game| if is_old { game.forget() } else { game }).collect();
    Some((list, written.into()))
}

/// The ids that this person may see in this server. Whatever hides a game server from
/// someone belongs here, so that it counts for everything they can do with it.
async fn visible_to(db: &mut PgConnection, access: &Access) -> Result<HashSet<String>> {
    let ids = sqlx::query_scalar("SELECT game_id FROM game_servers WHERE server_id = $1")
        .bind(access.server_id)
        .fetch_all(db)
        .await?;
    Ok(ids.into_iter().collect())
}

#[derive(Serialize)]
pub struct Panel {
    /// False where the host has not turned this on.
    on: bool,
    /// When the program last asked, by this server's clock.
    #[serde(with = "time::serde::rfc3339::option")]
    asked_at: Option<OffsetDateTime>,
    game_servers: Vec<Shown>,
}

pub async fn show(app: State, caller: Caller, Path(server): Path<Uuid>) -> Result<Json<Panel>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server, caller.user_id).await?;
    let visible = visible_to(&mut db, &access).await?;
    drop(db);
    let (mut game_servers, asked_at) = all(&app).await.unzip();
    if let Some(list) = &mut game_servers {
        list.retain(|game| visible.contains(&game.id));
    }
    let on = game_servers.is_some();
    Ok(Json(Panel { on, asked_at, game_servers: game_servers.unwrap_or_default() }))
}

#[derive(Serialize)]
pub struct Choice {
    id: String,
    name: String,
    chosen: bool,
}

#[derive(Serialize)]
pub struct Choices {
    on: bool,
    game_servers: Vec<Choice>,
}

/// Everything in the host's list, for whoever chooses what this server shows.
pub async fn choices(
    app: State,
    caller: Caller,
    Path(server): Path<Uuid>,
) -> Result<Json<Choices>> {
    let mut db = app.db.acquire().await?;
    let access = may_choose(&mut db, caller, server).await?;
    let chosen = chosen(&mut db, access.server_id).await?;
    drop(db);
    let list = all(&app).await;
    let on = list.is_some();
    let game_servers = list.map(|(list, _)| list).unwrap_or_default().into_iter();
    let game_servers = game_servers
        .map(|Shown { id, name, .. }| Choice { chosen: chosen.contains(&id), id, name })
        .collect();
    Ok(Json(Choices { on, game_servers }))
}

#[derive(Deserialize)]
pub struct Chosen {
    ids: Vec<String>,
}

/// Replaces what this server shows.
pub async fn choose(
    app: State,
    caller: Caller,
    Path(server): Path<Uuid>,
    Json(body): Json<Chosen>,
) -> Result<StatusCode> {
    let mut db = app.db.acquire().await?;
    let access = may_choose(&mut db, caller, server).await?;
    drop(db);
    let list = all(&app).await;
    let mut tx = app.db.begin().await?;
    let Some((list, _)) = list else {
        return Err(Error::Conflict("Game servers are off on this server."));
    };
    if !body.ids.iter().all(|id| list.iter().any(|game| game.id == *id)) {
        return invalid("One of these game servers is not in the host's list.");
    }
    // Two people who choose at once must not end up with a mix.
    sqlx::query("SELECT FROM servers WHERE id = $1 FOR NO KEY UPDATE")
        .bind(server)
        .execute(&mut *tx)
        .await?;
    let before = chosen(&mut tx, server).await?;
    sqlx::query("DELETE FROM game_servers WHERE server_id = $1")
        .bind(server)
        .execute(&mut *tx)
        .await?;
    sqlx::query(
        "INSERT INTO game_servers (server_id, game_id) SELECT DISTINCT $1::uuid, unnest($2::text[])",
    )
    .bind(server)
    .bind(&body.ids)
    .execute(&mut *tx)
    .await?;
    let after = chosen(&mut tx, server).await?;
    Entry::new("game_servers_chosen")
        .change("game_servers", before, after)
        .add_if_changed(&mut tx, &access)
        .await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

async fn chosen(db: &mut PgConnection, server: Uuid) -> Result<Vec<String>> {
    let ids = sqlx::query_scalar(
        "SELECT game_id FROM game_servers WHERE server_id = $1 ORDER BY game_id",
    );
    Ok(ids.bind(server).fetch_all(db).await?)
}

/// The list belongs to whoever runs the installation, which can hold servers of other groups.
async fn may_choose(db: &mut PgConnection, caller: Caller, server: Uuid) -> Result<Access> {
    let access = Access::load(&mut *db, server, caller.user_id).await?;
    access.require(Permissions::MANAGE_SERVER)?;
    if !accounts::is_admin(db, caller.user_id).await? {
        return Err(Error::Forbidden(
            "Only the people who run this installation can choose its game servers.",
        ));
    }
    Ok(access)
}
