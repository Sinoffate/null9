//! News of games. People choose a game for a channel, and the server posts there when the game
//! gets an update.
//!
//! The server asks Steam, and only if its host turned that on. Everything that Steam answers was
//! written by strangers, so `outside` decides what may be used of it: a title and maybe a link.

use std::{pin::Pin, sync::Arc, time::Duration};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use tokio::time::MissedTickBehavior;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    channels::Kind,
    error::{Error, Result, invalid, is_duplicate},
    events::{self, Event},
    extract::{Json, Path},
    log::Entry,
    messages,
    outside::{self, Site},
    overrides::Place,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

const GAMES_PER_SERVER: usize = 50;
const NAME_CHARS: usize = 80;
/// How often Steam is asked about one game, at most.
const MINUTES_BETWEEN: i32 = 30;
/// Each time and in each channel, so that a mistake at Steam can't flood one.
const MOST_POSTS: usize = 3;
/// Older news is not posted, such as after the machine was off for a month.
const MOST_DAYS: i64 = 7;
/// Where Steam keeps what the makers of games announce themselves.
const FEED: &str = "steam_community_announcements";
/// The tag of a real update of the game.
const UPDATE: &str = "patchnotes";

/// What Steam answered, or nothing if that failed.
pub type Asked = Pin<Box<dyn Future<Output = Option<Vec<u8>>> + Send>>;

/// How to ask about a game, by its number.
#[derive(Clone)]
pub struct Steam {
    pub ask: Arc<dyn Fn(u32) -> Asked + Send + Sync>,
    /// How often to look for games that can be asked about again.
    pub every: Duration,
}

impl Steam {
    pub fn real() -> Self {
        let ask = |app_id: u32| -> Asked {
            // Steam cuts the contents short, which are not used anyway.
            let path = format!(
                "/ISteamNews/GetNewsForApp/v2/?appid={app_id}&count=20&maxlength=1&feeds={FEED}"
            );
            Box::pin(async move { outside::fetch(Site::Steam, &path).await })
        };
        Self { ask: Arc::new(ask), every: Duration::from_secs(60) }
    }
}

/// A game that someone chose for a channel.
#[derive(Serialize, sqlx::FromRow)]
pub struct Game {
    id: Uuid,
    app_id: i32,
    /// What the person who chose it called it.
    name: String,
    channel_id: Uuid,
    /// Or everything that its maker announces.
    only_updates: bool,
    /// Whether Steam's last answer could be used. Null before the first one.
    works: Option<bool>,
}

#[derive(Serialize)]
pub struct Games {
    is_on: bool,
    /// In the order in which they were chosen.
    games: Vec<Game>,
}

/// What a message says about a game. Apps show the title as it is, without formatting.
#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct Post {
    app_id: i32,
    name: String,
    title: String,
    link: String,
}

#[derive(Deserialize)]
pub struct Create {
    app_id: i32,
    name: String,
    channel_id: Uuid,
    only_updates: bool,
}

#[derive(Deserialize)]
pub struct Update {
    name: Option<String>,
    channel_id: Option<Uuid>,
    only_updates: Option<bool>,
}

/// Those in channels that the person can see.
pub async fn list(app: State, caller: Caller, Path(server_id): Path<Uuid>) -> Result<Json<Games>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let games = visible(&mut db, &access).await?;
    Ok(Json(Games { is_on: app.config.steam.is_some(), games }))
}

pub async fn add(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Game>)> {
    app.limits.message(caller.user_id)?;
    if body.app_id < 1 {
        return invalid("That is not the number of a game at Steam.");
    }
    let name = text::name("The name", &body.name, NAME_CHARS)?;
    let mut tx = app.db.begin().await?;
    // Before the lock as well, so that outsiders can't make members wait.
    Access::load(&mut tx, server_id, caller.user_id).await?;
    events::lock_server(&mut tx, server_id).await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::MANAGE_SERVER)?;
    require_channel(&mut tx, &access, body.channel_id).await?;
    if app.config.steam.is_none() {
        return Err(Error::Unavailable("The host of this server has news of games turned off."));
    }
    // Only of those that the person sees, so that it says nothing about the others.
    if visible(&mut tx, &access).await?.len() >= GAMES_PER_SERVER {
        return Err(Error::Conflict("This server has 50 games with news, which is the most."));
    }
    let id = Uuid::now_v7();
    let added = sqlx::query(
        "INSERT INTO game_news (id, server_id, channel_id, app_id, name, only_updates)
         VALUES ($1, $2, $3, $4, $5, $6)",
    )
    .bind(id)
    .bind(server_id)
    .bind(body.channel_id)
    .bind(body.app_id)
    .bind(&name)
    .bind(body.only_updates)
    .execute(&mut *tx)
    .await;
    not_twice(added)?;
    Entry::new("game_news_added")
        .place(Place::Channel(body.channel_id))
        .detail("app_id", body.app_id)
        .detail("name", &name)
        .detail("only_updates", body.only_updates)
        .add(&mut tx, &access)
        .await?;
    events::emit(&mut tx, server_id, Event::ChannelsChanged).await?;
    let game = one(&mut tx, id).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(game)))
}

pub async fn update(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Update>,
) -> Result<Json<Game>> {
    app.limits.message(caller.user_id)?;
    let name = body.name.map(|name| text::name("The name", &name, NAME_CHARS)).transpose()?;
    let mut tx = app.db.begin().await?;
    let (old, access) = lock(&mut tx, id, caller.user_id).await?;
    let name = name.unwrap_or_else(|| old.name.clone());
    let channel_id = body.channel_id.unwrap_or(old.channel_id);
    let only_updates = body.only_updates.unwrap_or(old.only_updates);
    require_channel(&mut tx, &access, channel_id).await?;
    if (&name, channel_id, only_updates) != (&old.name, old.channel_id, old.only_updates) {
        // What came before another choice is not posted late.
        let changed = sqlx::query(
            "UPDATE game_news SET name = $2, channel_id = $3, only_updates = $4,
                 since = CASE WHEN only_updates = $4 THEN since ELSE now() END
             WHERE id = $1",
        )
        .bind(id)
        .bind(&name)
        .bind(channel_id)
        .bind(only_updates)
        .execute(&mut *tx)
        .await;
        not_twice(changed)?;
        // Not from which channel it came, because whoever reads this may not see that one.
        Entry::new("game_news_changed")
            .place(Place::Channel(channel_id))
            .detail("app_id", old.app_id)
            .change("name", &old.name, &name)
            .change("only_updates", old.only_updates, only_updates)
            .detail_if("moved", (channel_id != old.channel_id).then_some(true))
            .add(&mut tx, &access)
            .await?;
        events::emit(&mut tx, access.server_id, Event::ChannelsChanged).await?;
    }
    let game = one(&mut tx, id).await?;
    tx.commit().await?;
    Ok(Json(game))
}

pub async fn remove(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    app.limits.message(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (old, access) = lock(&mut tx, id, caller.user_id).await?;
    sqlx::query("DELETE FROM game_news WHERE id = $1").bind(id).execute(&mut *tx).await?;
    Entry::new("game_news_removed")
        .place(Place::Channel(old.channel_id))
        .detail("app_id", old.app_id)
        .detail("name", &old.name)
        .add(&mut tx, &access)
        .await?;
    events::emit(&mut tx, access.server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Call when messages are deleted.
pub async fn erase(db: &mut PgConnection, messages: &[Uuid]) -> Result<()> {
    let query = "DELETE FROM game_posts WHERE message_id = ANY($1)";
    sqlx::query(query).bind(messages).execute(db).await?;
    Ok(())
}

async fn visible(db: &mut PgConnection, access: &Access) -> Result<Vec<Game>> {
    let mut games: Vec<Game> = sqlx::query_as(
        "SELECT g.*, a.works FROM game_news g LEFT JOIN steam_asked a USING (app_id)
         WHERE g.server_id = $1 ORDER BY g.id",
    )
    .bind(access.server_id)
    .fetch_all(db)
    .await?;
    games.retain(|game| access.can_view(game.channel_id));
    Ok(games)
}

async fn one(db: &mut PgConnection, id: Uuid) -> Result<Game> {
    let game = sqlx::query_as(
        "SELECT g.*, a.works FROM game_news g LEFT JOIN steam_asked a USING (app_id)
         WHERE g.id = $1",
    )
    .bind(id)
    .fetch_one(db)
    .await?;
    Ok(game)
}

/// Finds a game for someone who may change it, and locks its server.
async fn lock(db: &mut PgConnection, id: Uuid, user_id: Uuid) -> Result<(Game, Access)> {
    let channel_id = one(db, id).await?.channel_id;
    let access = crate::access::lock_for_channel(db, channel_id, user_id).await?;
    // It may have moved in the meantime.
    let game = one(db, id).await?;
    access.require_in(game.channel_id, Permissions::VIEW_CHANNEL)?;
    access.require(Permissions::MANAGE_SERVER)?;
    Ok((game, access))
}

/// Checks that news can go to this channel, and that the person may know that it exists.
async fn require_channel(db: &mut PgConnection, access: &Access, channel_id: Uuid) -> Result<()> {
    let kind: Kind =
        sqlx::query_scalar("SELECT kind FROM channels WHERE id = $1 AND server_id = $2")
            .bind(channel_id)
            .bind(access.server_id)
            .fetch_one(db)
            .await?;
    access.require_in(channel_id, Permissions::VIEW_CHANNEL)?;
    if kind != Kind::Text {
        return invalid("News of games can only go to a text channel.");
    }
    // The name that they give the game can be read there.
    access.require_not_read_only(channel_id)
}

fn not_twice<T>(saved: std::result::Result<T, sqlx::Error>) -> Result<T> {
    match saved {
        Err(e) if is_duplicate(&e) => {
            Err(Error::Conflict("That channel already gets the news of this game."))
        }
        other => Ok(other?),
    }
}

/// Asks about the chosen games, for ever. Does nothing unless the host turned it on.
pub async fn watch(app: App) {
    let Some(steam) = app.config.steam.clone() else { return };
    tracing::info!("news of games is on: this server asks {} about them", Site::Steam.host());
    let mut ticks = tokio::time::interval(steam.every);
    ticks.set_missed_tick_behavior(MissedTickBehavior::Delay);
    loop {
        ticks.tick().await;
        if let Err(error) = round(&app, &steam).await {
            tracing::warn!(?error, "could not look for news of games, trying again");
        }
    }
}

/// Asks about each game that it is time for, one after the other.
async fn round(app: &App, steam: &Steam) -> Result<()> {
    // Written down before asking, so that nothing that goes wrong makes it ask more often.
    let due: Vec<i32> = sqlx::query_scalar(
        "SELECT DISTINCT g.app_id FROM game_news g LEFT JOIN steam_asked a USING (app_id)
         WHERE a.asked_at IS NULL OR a.asked_at <= now() - make_interval(mins => $1)
         ORDER BY g.app_id",
    )
    .bind(MINUTES_BETWEEN)
    .fetch_all(&app.db)
    .await?;
    for app_id in due {
        // It may have been taken off, or asked about, while the others were.
        let asked = sqlx::query(
            "INSERT INTO steam_asked (app_id, asked_at)
             SELECT $1, now() WHERE EXISTS (SELECT FROM game_news WHERE app_id = $1)
             ON CONFLICT (app_id) DO UPDATE SET asked_at = now()
                 WHERE steam_asked.asked_at <= now() - make_interval(mins => $2)",
        )
        .bind(app_id)
        .bind(MINUTES_BETWEEN)
        .execute(&app.db)
        .await?;
        if asked.rows_affected() == 0 {
            continue;
        }
        let answer = (steam.ask)(app_id.unsigned_abs()).await;
        let news = answer.and_then(|answer| read(app_id, &answer));
        if let Some(news) = &news {
            post_everywhere(app, app_id, news).await?;
        }
        sqlx::query("UPDATE steam_asked SET works = $2 WHERE app_id = $1")
            .bind(app_id)
            .bind(news.is_some())
            .execute(&app.db)
            .await?;
    }
    // Not sooner, or choosing a game again would ask again.
    sqlx::query(
        "DELETE FROM steam_asked a WHERE asked_at <= now() - make_interval(mins => $1)
             AND NOT EXISTS (SELECT FROM game_news g WHERE g.app_id = a.app_id)",
    )
    .bind(MINUTES_BETWEEN)
    .execute(&app.db)
    .await?;
    // What is this old isn't posted any more anyway.
    sqlx::query(
        "DELETE FROM game_news_seen WHERE published_at < now() - make_interval(days => $1)",
    )
    .bind(MOST_DAYS as i32 + 1)
    .execute(&app.db)
    .await?;
    Ok(())
}

/// One announcement, with only what may be used of it.
#[derive(Debug, PartialEq)]
struct Item {
    gid: String,
    title: String,
    link: Option<String>,
    published_at: OffsetDateTime,
    is_update: bool,
}

/// Oldest first. Empty unless the whole answer looks as it should.
fn read(app_id: i32, answer: &[u8]) -> Option<Vec<Item>> {
    #[derive(Deserialize)]
    struct Answer {
        appnews: News,
    }
    #[derive(Deserialize)]
    struct News {
        appid: i32,
        newsitems: Vec<Raw>,
    }
    #[derive(Deserialize)]
    struct Raw {
        gid: String,
        title: String,
        url: String,
        date: i64,
        feedname: String,
        tags: Option<Vec<String>>,
    }
    let news = serde_json::from_slice::<Answer>(answer).ok()?.appnews;
    if news.appid != app_id {
        return None;
    }
    let mut items = Vec::new();
    for raw in news.newsitems {
        let is_number =
            (1..=20).contains(&raw.gid.len()) && raw.gid.bytes().all(|b| b.is_ascii_digit());
        let published_at = OffsetDateTime::from_unix_timestamp(raw.date).ok()?;
        if !is_number {
            return None;
        }
        let Some(title) = outside::title(&raw.title) else { continue };
        if raw.feedname == FEED {
            items.push(Item {
                gid: raw.gid,
                title,
                link: Site::Steam.link(&raw.url),
                published_at,
                is_update: raw.tags.iter().flatten().any(|tag| tag == UPDATE),
            });
        }
    }
    items.sort_by_key(|item| item.published_at);
    Some(items)
}

async fn post_everywhere(app: &App, app_id: i32, news: &[Item]) -> Result<()> {
    let chosen: Vec<(Uuid, Uuid)> =
        sqlx::query_as("SELECT id, server_id FROM game_news WHERE app_id = $1 ORDER BY id")
            .bind(app_id)
            .fetch_all(&app.db)
            .await?;
    for (id, server_id) in chosen {
        match post(app, id, server_id, news).await {
            // It was taken off in the meantime, or its channel or server is gone.
            Ok(()) | Err(Error::NotFound) => {}
            // The others still get theirs.
            Err(error) => tracing::warn!(?error, "could not post news of a game"),
        }
    }
    Ok(())
}

#[derive(sqlx::FromRow)]
struct Chosen {
    channel_id: Uuid,
    app_id: i32,
    name: String,
    only_updates: bool,
    since: OffsetDateTime,
}

/// Posts what is new for one choice. Everything is in one transaction, so that an update is
/// noted as seen exactly if it was posted.
async fn post(app: &App, id: Uuid, server_id: Uuid, news: &[Item]) -> Result<()> {
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let chosen: Chosen = sqlx::query_as(
        "SELECT channel_id, app_id, name, only_updates, since FROM game_news WHERE id = $1",
    )
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    // Nobody can write there. What is new waits, in case the channel is opened again.
    let is_over = "SELECT EXISTS (SELECT FROM incidents
         WHERE channel_id = $1 AND ended_at IS NOT NULL)";
    if sqlx::query_scalar(is_over).bind(chosen.channel_id).fetch_one(&mut *tx).await? {
        return Ok(());
    }
    let oldest = OffsetDateTime::now_utc() - time::Duration::days(MOST_DAYS);
    let mut new = Vec::new();
    for item in news {
        let is_wanted = item.is_update || !chosen.only_updates;
        if !is_wanted || item.published_at <= chosen.since.max(oldest) {
            continue;
        }
        let is_new: bool = sqlx::query_scalar(
            "INSERT INTO game_news_seen AS s (news_id, gid, published_at) VALUES ($1, $2, $3)
             ON CONFLICT (news_id, gid)
                 DO UPDATE SET published_at = greatest(s.published_at, excluded.published_at)
             RETURNING xmax = 0",
        )
        .bind(id)
        .bind(&item.gid)
        .bind(item.published_at)
        .fetch_one(&mut *tx)
        .await?;
        if is_new {
            new.push(item);
        }
    }
    let app_id = chosen.app_id;
    // Steam's own links to news lead through another site first, so this is the usual one.
    let page = format!("https://store.steampowered.com/news/app/{app_id}");
    let body = format!("News about a game: {page}");
    for item in &new[new.len().saturating_sub(MOST_POSTS)..] {
        let place = (server_id, chosen.channel_id);
        let (message, _) = messages::write_line(&mut tx, place, "game_news", None, &body).await?;
        sqlx::query(
            "INSERT INTO game_posts (message_id, app_id, name, title, link)
             VALUES ($1, $2, $3, $4, $5)",
        )
        .bind(message)
        .bind(app_id)
        .bind(&chosen.name)
        .bind(&item.title)
        .bind(item.link.as_ref().unwrap_or(&page))
        .execute(&mut *tx)
        .await?;
    }
    tx.commit().await?;
    Ok(())
}
