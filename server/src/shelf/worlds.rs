//! Shared save games. Someone takes a world, plays, and gives it back with a new save.
//!
//! **Nobody overwrites anyone.** Only whoever has a world can give back a save, and it has to
//! build on the one that they took. Everyone else can only keep theirs as a copy beside it.
//!
//! **Whoever sees a world may take it,** and people who may edit the shelf see all of them. For
//! anyone else there is no world, no name, no size and no change: see the start of `shelf`.

use std::collections::{BTreeSet, HashMap};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use tokio::sync::Semaphore;
use uuid::Uuid;

use super::{
    CHANGED, Change, Readers, State, are_same, check_readers, everyone, games, may_read, names,
    roles_of,
    save_list::{self, Contents},
    world_notices::{notified, tell, tell_notified},
};
use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events,
    extract::{Json, Path, present},
    files::{self, File},
    log::Entry,
    permissions::Permissions,
    role_limits::Limit,
    text,
};

const PER_GAME: i64 = 20;
/// Of the saves, and of the copies too.
const KEPT: i64 = 5;
const NAME_CHARS: usize = 80;
const WORDS: usize = 100;
/// How many saves the server looks at together. The list of one can take 30 MB of memory.
static CHECKS: Semaphore = Semaphore::const_new(2);

const TAKEN: Error =
    Error::Refused(StatusCode::CONFLICT, "world_taken", "Someone has this world now.");
const NOT_YOURS: Error = Error::Refused(
    StatusCode::CONFLICT,
    "world_released",
    "You don't have this world any more. You can keep your save as a copy.",
);
const OUTDATED: Error = Error::Refused(
    StatusCode::CONFLICT,
    "save_outdated",
    "This save builds on an older one. You can keep it as a copy.",
);
const BAD_SAVE: Error = Error::Refused(
    StatusCode::BAD_REQUEST,
    "save_refused",
    "This save holds something that Null9 can't pass on.",
);

/// A world, without its older saves.
#[derive(Serialize)]
pub struct World {
    id: Uuid,
    game_id: Uuid,
    name: String,
    role_ids: Readers,
    revision: Uuid,
    /// What the next person gets. Nothing until someone has started it.
    newest: Option<Save>,
    taken: Option<Taken>,
    /// Only for someone from whom it was taken, until they take it again or keep a copy.
    released: Option<Released>,
}

#[derive(Serialize)]
struct Taken {
    id: Uuid,
    by: Uuid,
    by_name: String,
    #[serde(with = "time::serde::rfc3339")]
    at: OffsetDateTime,
    /// Only for the person themselves. Empty once that device was signed out.
    #[serde(skip_serializing_if = "Option::is_none")]
    device: Option<String>,
}

#[derive(Serialize)]
struct Released {
    /// Nobody, if their account is gone.
    by_name: Option<String>,
    #[serde(with = "time::serde::rfc3339")]
    at: OffsetDateTime,
}

#[derive(Clone, Serialize, sqlx::FromRow)]
struct Save {
    id: Uuid,
    #[serde(skip)]
    world_id: Uuid,
    #[serde(skip)]
    is_copy: bool,
    file_id: Uuid,
    /// As a zip file, in bytes.
    size: i64,
    sha256: String,
    files: i32,
    unpacked_size: i64,
    words: String,
    made_by: Uuid,
    made_by_name: String,
    #[serde(with = "time::serde::rfc3339")]
    made_at: OffsetDateTime,
    /// Nothing for the first one, and when that one is gone.
    builds_on: Option<Uuid>,
}

/// All about one world.
#[derive(Serialize)]
pub struct Page {
    server_id: Uuid,
    can_edit: bool,
    #[serde(flatten)]
    world: World,
    /// How many people can load each save, so that whoever adds one knows.
    people: usize,
    /// The newest first, which is also in `newest`.
    saves: Vec<Save>,
    /// The same for copies.
    copies: Vec<Save>,
}

#[derive(sqlx::FromRow)]
struct Row {
    id: Uuid,
    game_id: Uuid,
    game_name: String,
    game_role_ids: Readers,
    name: String,
    role_ids: Readers,
    revision: Uuid,
    take_id: Option<Uuid>,
    taken_by: Option<Uuid>,
    taken_by_name: Option<String>,
    taken_at: Option<OffsetDateTime>,
    /// The save that they got.
    base: Option<Uuid>,
    device: Option<String>,
    released_by_name: Option<String>,
    released_at: Option<OffsetDateTime>,
}

impl Row {
    fn is_for(&self, access: &Access) -> bool {
        may_read(access, &self.game_role_ids) && may_read(access, &self.role_ids)
    }

    fn with(self, newest: Option<Save>) -> World {
        let taken = match (self.take_id, self.taken_by, self.taken_by_name, self.taken_at) {
            (Some(id), Some(by), Some(by_name), Some(at)) => {
                Some(Taken { id, by, by_name, at, device: self.device })
            }
            _ => None,
        };
        let by_name = self.released_by_name;
        let released = self.released_at.map(|at| Released { by_name, at });
        let Self { id, game_id, name, role_ids, revision, .. } = self;
        World { id, game_id, name, role_ids, revision, newest, taken, released }
    }
}

/// `$1` is the person that it is for.
macro_rules! select_worlds {
    ($rest:literal) => {
        concat!(
            "SELECT w.id, w.game_id, w.name, w.revision, ",
            roles_of!("w"),
            " AS role_ids, ",
            roles_of!("g"),
            " AS game_role_ids, g.name AS game_name, t.id AS take_id, t.user_id AS taken_by,
                 tu.display_name AS taken_by_name, t.taken_at, t.base,
                 CASE WHEN t.user_id = $1 THEN coalesce(ts.device_name, '') END AS device,
                 ru.display_name AS released_by_name, r.released_at
             FROM worlds w JOIN shelf_games g ON g.id = w.game_id AND g.deleted_at IS NULL
             LEFT JOIN world_takes t ON t.world_id = w.id
             LEFT JOIN users tu ON tu.id = t.user_id
             LEFT JOIN sessions ts ON ts.id = t.session_id
             LEFT JOIN world_releases r ON r.world_id = w.id AND r.user_id = $1
             LEFT JOIN users ru ON ru.id = r.released_by ",
            $rest
        )
    };
}

macro_rules! select_saves {
    ($distinct:literal, $rest:literal) => {
        concat!(
            "SELECT ",
            $distinct,
            " s.id, s.world_id, s.is_copy, s.file_id, f.size, encode(f.sha256, 'hex') AS sha256,
                 s.file_count AS files, s.unpacked_size, s.words, s.made_by,
                 u.display_name AS made_by_name, s.made_at, s.builds_on
             FROM world_saves s JOIN files f ON f.id = s.file_id JOIN users u ON u.id = s.made_by
             WHERE s.world_id = ANY($1) ",
            $rest
        )
    };
}

/// Those that the person may see, by game and name: of one game, or of the whole server.
pub async fn visible(
    db: &mut PgConnection,
    access: &Access,
    game: Option<Uuid>,
) -> Result<HashMap<Uuid, Vec<World>>> {
    let query = select_worlds!(
        "WHERE g.server_id = $2 AND ($3 IS NULL OR g.id = $3) ORDER BY lower(w.name), w.id"
    );
    let mut rows: Vec<Row> = sqlx::query_as(query)
        .bind(access.user_id)
        .bind(access.server_id)
        .bind(game)
        .fetch_all(&mut *db)
        .await?;
    rows.retain(|row| row.is_for(access));
    let ids: Vec<Uuid> = rows.iter().map(|row| row.id).collect();
    let newest: Vec<Save> = sqlx::query_as(select_saves!(
        "DISTINCT ON (s.world_id)",
        "AND NOT s.is_copy ORDER BY s.world_id, s.newest_since DESC, s.id DESC"
    ))
    .bind(ids)
    .fetch_all(db)
    .await?;
    let mut newest: HashMap<Uuid, Save> = newest.into_iter().map(|s| (s.world_id, s)).collect();
    let mut of_game: HashMap<Uuid, Vec<World>> = HashMap::new();
    for row in rows {
        let save = newest.remove(&row.id);
        of_game.entry(row.game_id).or_default().push(row.with(save));
    }
    Ok(of_game)
}

/// Finds a world for someone who may see it.
async fn find(db: &mut PgConnection, id: Uuid, caller: Caller) -> Result<(Access, Row)> {
    let server_id: Uuid = sqlx::query_scalar(
        "SELECT g.server_id FROM worlds w JOIN shelf_games g ON g.id = w.game_id WHERE w.id = $1",
    )
    .bind(id)
    .fetch_one(&mut *db)
    .await?;
    let access = Access::load(db, server_id, caller.user_id).await?;
    let row = sees(db, &access, id).await?;
    Ok((access, row))
}

async fn sees(db: &mut PgConnection, access: &Access, id: Uuid) -> Result<Row> {
    let row: Row = sqlx::query_as(select_worlds!("WHERE w.id = $2 AND g.server_id = $3"))
        .bind(access.user_id)
        .bind(id)
        .bind(access.server_id)
        .fetch_one(db)
        .await?;
    if row.is_for(access) { Ok(row) } else { Err(Error::NotFound) }
}

/// For parts of the server that hold something of a world. Nobody else may learn that there is
/// one.
pub async fn require_world(db: &mut PgConnection, access: &Access, id: Uuid) -> Result<()> {
    sees(db, access, id).await.map(|_| ())
}

/// The same as `find`, and nobody else can change the world until the transaction ends.
async fn lock(db: &mut PgConnection, id: Uuid, caller: Caller) -> Result<(Access, Row)> {
    // Checked before the lock as well, so that outsiders cannot make members wait.
    let (access, _) = find(db, id, caller).await?;
    events::lock_server(db, access.server_id).await?;
    find(db, id, caller).await
}

async fn page(db: &mut PgConnection, id: Uuid, caller: Caller) -> Result<Page> {
    let (access, row) = find(db, id, caller).await?;
    let all: Vec<Save> =
        sqlx::query_as(select_saves!("", "ORDER BY s.newest_since DESC, s.id DESC"))
            .bind([id])
            .fetch_all(&mut *db)
            .await?;
    let (copies, saves): (Vec<Save>, Vec<Save>) = all.into_iter().partition(|save| save.is_copy);
    let members = everyone(db, access.server_id).await?;
    Ok(Page {
        server_id: access.server_id,
        can_edit: access.server.contains(Permissions::EDIT_SHELF),
        people: members.values().filter(|access| row.is_for(access)).count(),
        world: row.with(saves.first().cloned()),
        saves,
        copies,
    })
}

pub async fn show(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Page>> {
    // One moment for all of it, like a game.
    let mut tx = app.db.begin_with("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY").await?;
    Ok(Json(page(&mut tx, id, caller).await?))
}

/// Call after each change to a world, or nobody would hear of it.
async fn touch(db: &mut PgConnection, id: Uuid) -> Result<()> {
    sqlx::query("UPDATE worlds SET state = gen_random_uuid() WHERE id = $1")
        .bind(id)
        .execute(db)
        .await?;
    Ok(())
}

// For people who may edit the shelf.

#[derive(Deserialize)]
pub struct New {
    name: String,
    /// Left out or null: everyone who sees the game.
    role_ids: Readers,
}

#[derive(Deserialize)]
pub struct Update {
    /// The one that the person saw when they started.
    revision: Uuid,
    name: Option<String>,
    /// Left out: no change. Null: everyone who sees the game.
    #[serde(default, deserialize_with = "present")]
    role_ids: Option<Readers>,
}

fn checked_name(name: &str) -> Result<String> {
    text::name("The name of the world", name, NAME_CHARS)
}

pub async fn add(
    app: State,
    caller: Caller,
    Path(game_id): Path<Uuid>,
    Json(body): Json<New>,
) -> Result<(StatusCode, Json<Page>)> {
    app.limits.shelf(caller.user_id)?;
    let name = checked_name(&body.name)?;
    let mut tx = app.db.begin().await?;
    let (access, game) = games::lock(&mut tx, game_id, caller).await?;
    check_readers(&mut tx, access.server_id, &body.role_ids).await?;
    if count(&mut tx, game_id).await? >= PER_GAME {
        return Err(Error::Conflict("This game has 20 worlds, which is the most."));
    }
    let change = Change::start(&mut tx, game_id).await?;
    let id = Uuid::now_v7();
    sqlx::query("INSERT INTO worlds (id, game_id, name, role_ids) VALUES ($1, $2, $3, $4)")
        .bind(id)
        .bind(game_id)
        .bind(&name)
        .bind(&body.role_ids)
        .execute(&mut *tx)
        .await?;
    let roles = names(&mut tx, &body.role_ids).await?;
    let entry = Entry::new("shelf_world_added").detail("game", game.name).detail("name", name);
    entry.detail("roles", roles).add(&mut tx, &access).await?;
    change.tell(&mut tx, access.server_id).await?;
    let page = page(&mut tx, id, caller).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(page)))
}

async fn count(db: &mut PgConnection, game_id: Uuid) -> Result<i64> {
    let query = "SELECT count(*) FROM worlds WHERE game_id = $1";
    Ok(sqlx::query_scalar(query).bind(game_id).fetch_one(db).await?)
}

pub async fn update(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Update>,
) -> Result<Json<Page>> {
    app.limits.shelf(caller.user_id)?;
    let name = body.name.map(|name| checked_name(&name)).transpose()?;
    let mut tx = app.db.begin().await?;
    let (access, old) = lock(&mut tx, id, caller).await?;
    access.require(Permissions::EDIT_SHELF)?;
    if old.revision != body.revision {
        return Err(CHANGED);
    }
    let name = name.unwrap_or_else(|| old.name.clone());
    let readers = match body.role_ids {
        Some(readers) => {
            check_readers(&mut tx, access.server_id, &readers).await?;
            readers
        }
        None => old.role_ids.clone(),
    };
    if name != old.name || !are_same(&readers, &old.role_ids) {
        let (roles_before, roles) =
            (names(&mut tx, &old.role_ids).await?, names(&mut tx, &readers).await?);
        let change = Change::start(&mut tx, old.game_id).await?;
        let before = notified(&mut tx, &[id]).await?;
        sqlx::query(
            "UPDATE worlds SET name = $2, role_ids = $3, revision = gen_random_uuid(),
                 state = gen_random_uuid()
             WHERE id = $1",
        )
        .bind(id)
        .bind(&name)
        .bind(&readers)
        .execute(&mut *tx)
        .await?;
        let entry = Entry::new("shelf_world_updated").detail("game", old.game_name);
        let entry = match name == old.name {
            true => entry.detail("name", name),
            false => entry.change("name", &old.name, name),
        };
        entry.change("roles", roles_before, roles).add(&mut tx, &access).await?;
        change.tell(&mut tx, access.server_id).await?;
        tell_notified(&mut tx, &[id], before).await?;
    }
    let page = page(&mut tx, id, caller).await?;
    tx.commit().await?;
    Ok(Json(page))
}

/// For good, with all of its saves and copies.
pub async fn delete(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    app.limits.shelf(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (access, world) = lock(&mut tx, id, caller).await?;
    access.require(Permissions::EDIT_SHELF)?;
    let change = Change::start(&mut tx, world.game_id).await?;
    tell_notified(&mut tx, &[id], BTreeSet::new()).await?;
    sqlx::query("DELETE FROM worlds WHERE id = $1").bind(id).execute(&mut *tx).await?;
    let entry = Entry::new("shelf_world_deleted").detail("game", world.game_name);
    entry.detail("name", world.name).add(&mut tx, &access).await?;
    change.tell(&mut tx, access.server_id).await?;
    tx.commit().await?;
    files::wake_remover(&app);
    Ok(StatusCode::NO_CONTENT)
}

pub async fn ids_of(db: &mut PgConnection, game_id: Uuid) -> Result<Vec<Uuid>> {
    let query = "SELECT id FROM worlds WHERE game_id = $1";
    Ok(sqlx::query_scalar(query).bind(game_id).fetch_all(db).await?)
}

/// Deletes all worlds of a game that is taken off the shelf, and returns their names. Whoever
/// does that has to say how many they know of, because this is for good.
pub async fn delete_all(
    db: &mut PgConnection,
    game_id: Uuid,
    known: i64,
) -> Result<Option<Vec<String>>> {
    if count(db, game_id).await? != known {
        return Err(Error::Refused(
            StatusCode::CONFLICT,
            "worlds_would_go",
            "The shared worlds of this game would be deleted for good. Load it again.",
        ));
    }
    if known == 0 {
        return Ok(None);
    }
    let ids = ids_of(db, game_id).await?;
    tell_notified(db, &ids, BTreeSet::new()).await?;
    let names = sqlx::query_scalar("DELETE FROM worlds WHERE game_id = $1 RETURNING name")
        .bind(game_id)
        .fetch_all(db)
        .await?;
    Ok(Some(names))
}

/// Which time someone had the world, so that nobody ends a later one by mistake.
#[derive(Deserialize)]
pub struct Release {
    take: Uuid,
}

/// Frees a world that someone else has. What they give back later can only become a copy.
pub async fn release(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Release>,
) -> Result<Json<Page>> {
    app.limits.shelf(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (access, world) = lock(&mut tx, id, caller).await?;
    access.require(Permissions::EDIT_SHELF)?;
    let holder = world.taken_by.filter(|_| world.take_id == Some(body.take));
    let Some(holder) = holder else {
        return Err(Error::Refused(
            StatusCode::CONFLICT,
            "world_released",
            "They don't have this world any more.",
        ));
    };
    let change = Change::start(&mut tx, world.game_id).await?;
    end_take(&mut tx, id, holder).await?;
    if holder != caller.user_id {
        sqlx::query(
            "INSERT INTO world_releases (world_id, user_id, released_by) VALUES ($1, $2, $3)",
        )
        .bind(id)
        .bind(holder)
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
        tell(&mut tx, id, holder).await?;
    }
    touch(&mut tx, id).await?;
    let entry = Entry::new("shelf_world_released").person(holder);
    let entry = entry.detail("game", world.game_name).detail("name", world.name);
    entry.add(&mut tx, &access).await?;
    change.tell(&mut tx, access.server_id).await?;
    let page = page(&mut tx, id, caller).await?;
    tx.commit().await?;
    Ok(Json(page))
}

// For everyone who sees the world.

pub async fn take(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Page>> {
    app.limits.shelf(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (access, world) = lock(&mut tx, id, caller).await?;
    access.require_sharing()?;
    if world.take_id.is_some() {
        return Err(TAKEN);
    }
    let change = Change::start(&mut tx, world.game_id).await?;
    sqlx::query(
        "INSERT INTO world_takes (id, world_id, user_id, session_id, base)
         VALUES ($1, $2, $3, $4, (SELECT id FROM world_saves WHERE world_id = $2 AND NOT is_copy
             ORDER BY newest_since DESC, id DESC LIMIT 1))",
    )
    .bind(Uuid::now_v7())
    .bind(id)
    .bind(caller.user_id)
    .bind(caller.session_id)
    .execute(&mut *tx)
    .await?;
    end_release(&mut tx, id, caller).await?;
    touch(&mut tx, id).await?;
    change.tell(&mut tx, access.server_id).await?;
    let page = page(&mut tx, id, caller).await?;
    tx.commit().await?;
    Ok(Json(page))
}

#[derive(Deserialize)]
pub struct Announce {
    size: i64,
    /// Of the zip file, as 64 hexadecimal digits.
    sha256: String,
}

fn checked_sum(text: &str) -> Result<[u8; 32]> {
    let digits: Option<Vec<u8>> =
        text.chars().map(|c| c.to_digit(16).map(|digit| digit as u8)).collect();
    let bytes = digits.filter(|digits| digits.len() == 64);
    let bytes: Option<Vec<u8>> =
        bytes.map(|digits| digits.chunks(2).map(|pair| pair[0] << 4 | pair[1]).collect());
    match bytes.and_then(|bytes| bytes.try_into().ok()) {
        Some(sum) => Ok(sum),
        None => invalid("The checksum is not right."),
    }
}

/// Reserves space for a save. After the upload, it goes into the world with `give_back` or
/// `keep_copy`.
pub async fn announce(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Announce>,
) -> Result<(StatusCode, Json<File>)> {
    app.limits.file(caller.user_id)?;
    let sha256 = checked_sum(&body.sha256)?;
    let mut tx = app.db.begin().await?;
    let (access, _) = find(&mut tx, id, caller).await?;
    access.require_sharing()?;
    let own = access.limits.get(Limit::FileBytes).unwrap_or(i64::MAX);
    if body.size > own.min(files::store(&app)?.config.max_file_bytes) {
        return Err(Error::Refused(
            StatusCode::BAD_REQUEST,
            "save_too_large",
            "This save is larger than a file can be here.",
        ));
    }
    let place = files::Place::World { server_id: access.server_id, world_id: id, sha256 };
    let file = files::reserve(&app, &mut tx, caller, place, "save.zip", body.size).await?;
    files::require_room(&mut tx, &access).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(file)))
}

/// Looks at the names in a save that someone has sent.
async fn check(app: &App, file_id: Uuid, world_id: Uuid, caller: Caller) -> Result<Contents> {
    let turn = CHECKS.acquire().await.map_err(|error| Error::Internal(error.to_string()))?;
    let mut file = files::open_save(app, file_id, world_id, caller.user_id).await?;
    // The work keeps its turn, because it runs on even if the client goes away.
    let look = move || {
        let _turn = turn;
        save_list::read(&mut file)
    };
    let found = tokio::task::spawn_blocking(look).await?;
    found
        .map_err(|error| Error::Internal(format!("could not read a save: {error}")))?
        .ok_or(BAD_SAVE)
}

/// A save that arrived and was checked.
struct Arrived {
    file_id: Uuid,
    contents: Contents,
    words: String,
    is_copy: bool,
    builds_on: Option<Uuid>,
}

impl Arrived {
    /// Puts it into the world, and deletes the oldest one if there are too many.
    async fn put(self, db: &mut PgConnection, world_id: Uuid, caller: Caller) -> Result<()> {
        files::put_in_world(db, self.file_id, world_id, caller.user_id).await?;
        // Later than all others, even if someone has set back the clock of the machine.
        sqlx::query(
            "INSERT INTO world_saves (id, world_id, file_id, is_copy, made_by, words, file_count,
                 unpacked_size, builds_on, newest_since)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8,
                 (SELECT id FROM world_saves WHERE id = $9 AND world_id = $2),
                 (SELECT greatest(clock_timestamp(), max(newest_since) + interval '1 microsecond')
                  FROM world_saves WHERE world_id = $2))",
        )
        .bind(Uuid::now_v7())
        .bind(world_id)
        .bind(self.file_id)
        .bind(self.is_copy)
        .bind(caller.user_id)
        .bind(self.words)
        .bind(self.contents.files)
        .bind(self.contents.unpacked_size)
        .bind(self.builds_on)
        .execute(&mut *db)
        .await?;
        drop_oldest(db, world_id).await
    }
}

/// Keeps the last 5 saves and the last 5 copies. If all these saves are from one person, the newest
/// of someone else stays too, so that nobody alone can push out what the others made. The files go
/// with the others from the disk.
async fn drop_oldest(db: &mut PgConnection, world_id: Uuid) -> Result<()> {
    sqlx::query(
        "DELETE FROM files WHERE id IN (
             SELECT file_id FROM (
                 SELECT file_id, row_number() OVER (PARTITION BY is_copy
                     ORDER BY newest_since DESC, id DESC) AS place
                 FROM world_saves WHERE world_id = $1) s
             WHERE place > $2)
         AND id NOT IN (
             SELECT file_id FROM world_saves
             WHERE world_id = $1 AND NOT is_copy AND made_by <> (
                 SELECT made_by FROM world_saves WHERE world_id = $1 AND NOT is_copy
                 ORDER BY newest_since DESC, id DESC LIMIT 1)
             ORDER BY newest_since DESC, id DESC LIMIT 1)",
    )
    .bind(world_id)
    .bind(KEPT)
    .execute(db)
    .await?;
    Ok(())
}

fn checked_words(words: Option<&str>) -> Result<String> {
    text::line("The note", words.unwrap_or_default(), WORDS)
}

#[derive(Deserialize)]
pub struct GiveBack {
    /// Which time they took it.
    take: Uuid,
    /// Left out by someone who didn't play. Then the newest save stays what it is.
    file_id: Option<Uuid>,
    /// The save that they took, or null for a new world.
    builds_on: Option<Uuid>,
    words: Option<String>,
}

impl GiveBack {
    /// Whether the person still has the world, and what they send builds on what they took.
    /// While they have it, nobody can change what is the newest.
    fn require(&self, world: &Row, caller: Caller) -> Result<()> {
        if world.take_id != Some(self.take) || world.taken_by != Some(caller.user_id) {
            return Err(NOT_YOURS);
        }
        if self.file_id.is_some() && self.builds_on != world.base { Err(OUTDATED) } else { Ok(()) }
    }
}

pub async fn give_back(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<GiveBack>,
) -> Result<Json<Page>> {
    app.limits.shelf(caller.user_id)?;
    let words = checked_words(body.words.as_deref())?;
    let arrived = match body.file_id {
        Some(file_id) => {
            let mut db = app.db.acquire().await?;
            let (access, world) = find(&mut db, id, caller).await?;
            access.require_sharing()?;
            body.require(&world, caller)?;
            drop(db);
            let contents = check(&app, file_id, id, caller).await?;
            let builds_on = body.builds_on;
            Some(Arrived { file_id, contents, words, is_copy: false, builds_on })
        }
        None => None,
    };
    let mut tx = app.db.begin().await?;
    let (access, world) = lock(&mut tx, id, caller).await?;
    body.require(&world, caller)?;
    let change = Change::start(&mut tx, world.game_id).await?;
    if let Some(arrived) = arrived {
        access.require_sharing()?;
        arrived.put(&mut tx, id, caller).await?;
    }
    end_take(&mut tx, id, caller.user_id).await?;
    touch(&mut tx, id).await?;
    change.tell(&mut tx, access.server_id).await?;
    let page = page(&mut tx, id, caller).await?;
    tx.commit().await?;
    files::wake_remover(&app);
    Ok(Json(page))
}

#[derive(Deserialize)]
pub struct Copied {
    file_id: Uuid,
    /// The save that it goes back to, if they know. That one can be gone.
    builds_on: Option<Uuid>,
    words: Option<String>,
}

/// Keeps what someone played beside the world, where it is in nobody's way.
pub async fn keep_copy(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Copied>,
) -> Result<Json<Page>> {
    app.limits.shelf(caller.user_id)?;
    let words = checked_words(body.words.as_deref())?;
    let (access, _) = find(&mut *app.db.acquire().await?, id, caller).await?;
    access.require_sharing()?;
    let contents = check(&app, body.file_id, id, caller).await?;
    let (file_id, builds_on) = (body.file_id, body.builds_on);
    let arrived = Arrived { file_id, contents, words, is_copy: true, builds_on };
    let mut tx = app.db.begin().await?;
    let (access, world) = lock(&mut tx, id, caller).await?;
    access.require_sharing()?;
    let change = Change::start(&mut tx, world.game_id).await?;
    arrived.put(&mut tx, id, caller).await?;
    end_release(&mut tx, id, caller).await?;
    touch(&mut tx, id).await?;
    change.tell(&mut tx, access.server_id).await?;
    let page = page(&mut tx, id, caller).await?;
    tx.commit().await?;
    files::wake_remover(&app);
    Ok(Json(page))
}

/// Makes an older save or a copy what the next person gets.
pub async fn make_newest(
    app: State,
    caller: Caller,
    Path(save_id): Path<Uuid>,
) -> Result<Json<Page>> {
    app.limits.shelf(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let id: Uuid = sqlx::query_scalar("SELECT world_id FROM world_saves WHERE id = $1")
        .bind(save_id)
        .fetch_one(&mut *tx)
        .await?;
    let (access, world) = lock(&mut tx, id, caller).await?;
    access.require_sharing()?;
    if world.take_id.is_some() {
        return Err(TAKEN);
    }
    let change = Change::start(&mut tx, world.game_id).await?;
    let made_by: Uuid = sqlx::query_scalar(
        "UPDATE world_saves SET is_copy = false, newest_since = (
             SELECT greatest(clock_timestamp(), max(newest_since) + interval '1 microsecond')
             FROM world_saves WHERE world_id = $2)
         WHERE id = $1 RETURNING made_by",
    )
    .bind(save_id)
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    drop_oldest(&mut tx, id).await?;
    touch(&mut tx, id).await?;
    let entry = Entry::new("shelf_save_made_newest").person(made_by);
    let entry = entry.detail("game", world.game_name).detail("name", world.name);
    entry.add(&mut tx, &access).await?;
    change.tell(&mut tx, access.server_id).await?;
    let page = page(&mut tx, id, caller).await?;
    tx.commit().await?;
    files::wake_remover(&app);
    Ok(Json(page))
}

/// The world is free, and nobody has to be reminded of it.
async fn end_take(db: &mut PgConnection, world_id: Uuid, holder: Uuid) -> Result<()> {
    tell(db, world_id, holder).await?;
    sqlx::query("DELETE FROM world_takes WHERE world_id = $1").bind(world_id).execute(db).await?;
    Ok(())
}

async fn end_release(db: &mut PgConnection, world_id: Uuid, caller: Caller) -> Result<()> {
    tell(db, world_id, caller.user_id).await?;
    sqlx::query("DELETE FROM world_releases WHERE world_id = $1 AND user_id = $2")
        .bind(world_id)
        .bind(caller.user_id)
        .execute(db)
        .await?;
    Ok(())
}
