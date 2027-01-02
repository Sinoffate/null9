//! The game shelf: what a group knows about the games it plays, such as how to join, mods and
//! rules. Games and their sections can be limited to roles.
//!
//! **What someone may not see leaves no trace.** They get no title, number, date or gap, and
//! the answer is the same as for something that does not exist. Two things follow from that:
//!
//! - A change is not an event of the server, because everyone would see that its number is
//!   missing. Only people for whom something looks different are told, see `Change`.
//! - Entries in the log about the shelf are only for people who may edit it, see `log::list`.
//!
//! Addresses and passwords never go in a log. People who may edit the shelf can read all of it,
//! or a section could end up with nobody who can repair it.

mod games;
mod save_list;
mod sections;
mod world_notices;
mod worlds;

use std::collections::{HashMap, HashSet};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Personal},
    extract::{Json, Path},
    files::{self, File},
    log::Entry,
    permissions::Permissions,
    role_limits::Limit,
    text,
};

pub use games::{
    add as add_game, picture, remove_picture, restore as restore_game, set_picture, show,
    take_off as take_off_game, update as update_game,
};
pub use sections::{
    add as add_section, place, restore as restore_section, take_off as take_off_section,
    update as update_section, version, versions,
};
pub use world_notices::{
    Notice as WorldNotice, notices_for_phone as world_notices_for_phone, remind,
    saw_notice as saw_world_notice, show_notices as world_notices,
};
pub use worlds::{
    add as add_world, announce as announce_save, delete as delete_world,
    give_back as give_back_world, keep_copy, make_newest, release as release_world, require_world,
    show as show_world, take as take_world, update as update_world,
};

type State = axum::extract::State<App>;

/// How long earlier versions, and what was taken off, can come back. As text for the database.
macro_rules! kept_for {
    () => {
        "interval '30 days'"
    };
}
use kept_for;

/// The roles in a column, without those that were deleted since.
macro_rules! roles_of {
    ($table:literal) => {
        concat!(
            "CASE WHEN ",
            $table,
            ".role_ids IS NOT NULL THEN ARRAY(
                 SELECT r.id FROM roles r WHERE r.server_id = g.server_id AND r.id = ANY(",
            $table,
            ".role_ids) ORDER BY r.position DESC) END"
        )
    };
}
use roles_of;

const CHANGED: Error = Error::Conflict("Someone else changed this. Load it again.");

/// Who may read something. Nothing means everyone, and an empty list only those who may edit
/// the shelf.
type Readers = Option<Vec<Uuid>>;

/// People who may edit the shelf can read all of it, also during a timeout: that only stops
/// them from changing it.
fn reads_all(access: &Access) -> bool {
    access.lasting().contains(Permissions::EDIT_SHELF)
}

fn may_read(access: &Access, readers: &Readers) -> bool {
    reads_all(access)
        || readers.as_ref().is_none_or(|roles| roles.iter().any(|id| access.has_role(*id)))
}

/// Which of these sections the person may see, for parts of the server that link to one. A
/// section that is not in the answer must not be mentioned to them at all.
///
/// Ask each time, and never take the answer for someone else. One that was taken off counts as
/// closed, and once it is gone for good, whatever was linked to it must stay hidden.
pub async fn seen(
    db: &mut PgConnection,
    access: &Access,
    section_ids: &[Uuid],
) -> Result<HashSet<Uuid>> {
    let found: Vec<(Uuid, bool, Readers, Readers)> = sqlx::query_as(concat!(
        "SELECT s.id, coalesce(s.deleted_at, g.deleted_at) IS NULL, ",
        roles_of!("g"),
        ", ",
        roles_of!("s"),
        " FROM shelf_sections s JOIN shelf_games g ON g.id = s.game_id
         WHERE s.id = ANY($1) AND g.server_id = $2",
    ))
    .bind(section_ids)
    .bind(access.server_id)
    .fetch_all(db)
    .await?;
    let may_see = |is_there: bool, game: &Readers, section: &Readers| {
        reads_all(access) || is_there && may_read(access, game) && may_read(access, section)
    };
    let seen = found.into_iter().filter(|(_, there, game, own)| may_see(*there, game, own));
    Ok(seen.map(|(id, ..)| id).collect())
}

/// Whether the person may load a file of a section. One that only an earlier version has is for
/// people who can read those.
pub async fn may_load(
    db: &mut PgConnection,
    access: &Access,
    file_id: Uuid,
    section_id: Uuid,
) -> Result<bool> {
    if !seen(db, access, &[section_id]).await?.contains(&section_id) {
        return Ok(false);
    }
    if reads_all(access) {
        return Ok(true);
    }
    let query = "SELECT EXISTS (SELECT FROM shelf_versions
         WHERE section_id = $1 AND replaced_at IS NULL AND $2 = ANY(file_ids))";
    Ok(sqlx::query_scalar(query).bind(section_id).bind(file_id).fetch_one(db).await?)
}

/// The order of the roles means nothing.
fn are_same(some: &Readers, others: &Readers) -> bool {
    let set = |readers: &Readers| -> Option<HashSet<Uuid>> {
        readers.as_ref().map(|roles| roles.iter().copied().collect())
    };
    set(some) == set(others)
}

/// Checks a choice of roles before it is saved.
async fn check_readers(db: &mut PgConnection, server_id: Uuid, readers: &Readers) -> Result<()> {
    let Some(ids) = readers else { return Ok(()) };
    let wanted: HashSet<Uuid> = ids.iter().copied().collect();
    let known: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM roles WHERE server_id = $1 AND id = ANY($2) AND position > 0",
    )
    .bind(server_id)
    .bind(ids)
    .fetch_one(db)
    .await?;
    if wanted.len() != ids.len() || known != ids.len() as i64 {
        return invalid("Choose from the roles of this server, apart from the one everyone has.");
    }
    Ok(())
}

/// What everyone in the server may do.
async fn everyone(db: &mut PgConnection, server_id: Uuid) -> Result<HashMap<Uuid, Access>> {
    let ids: Vec<Uuid> = sqlx::query_scalar("SELECT user_id FROM members WHERE server_id = $1")
        .bind(server_id)
        .fetch_all(&mut *db)
        .await?;
    Access::find_all(db, server_id, &ids).await
}

/// What a game and its sections look like at one moment, as far as someone could notice.
struct Look {
    revision: Uuid,
    readers: Readers,
    /// In their order, each with its revision.
    sections: Vec<(Uuid, Uuid, Readers)>,
    /// The same for shared worlds, with their state.
    worlds: Vec<(Uuid, Uuid, Readers)>,
}

/// What someone sees of a `Look`.
type Seen = (Uuid, Vec<(Uuid, Uuid)>, Vec<(Uuid, Uuid)>);

impl Look {
    /// Nothing for a game that is not on the shelf.
    async fn at(db: &mut PgConnection, game_id: Uuid) -> Result<Option<Self>> {
        let game: Option<(Uuid, Readers)> = sqlx::query_as(concat!(
            "SELECT g.revision, ",
            roles_of!("g"),
            " FROM shelf_games g WHERE g.id = $1 AND g.deleted_at IS NULL",
        ))
        .bind(game_id)
        .fetch_optional(&mut *db)
        .await?;
        let Some((revision, readers)) = game else { return Ok(None) };
        let sections = sqlx::query_as(concat!(
            "SELECT s.id, s.revision, ",
            roles_of!("s"),
            " FROM shelf_sections s JOIN shelf_games g ON g.id = s.game_id
             WHERE g.id = $1 AND s.deleted_at IS NULL ORDER BY s.position, s.id",
        ))
        .bind(game_id)
        .fetch_all(&mut *db)
        .await?;
        let worlds = sqlx::query_as(concat!(
            "SELECT w.id, w.state, ",
            roles_of!("w"),
            " FROM worlds w JOIN shelf_games g ON g.id = w.game_id
             WHERE g.id = $1 ORDER BY w.id",
        ))
        .bind(game_id)
        .fetch_all(db)
        .await?;
        Ok(Some(Self { revision, readers, sections, worlds }))
    }

    fn to(&self, access: &Access) -> Option<Seen> {
        let seen = |parts: &[(Uuid, Uuid, Readers)]| -> Vec<(Uuid, Uuid)> {
            let parts = parts.iter().filter(|(.., readers)| may_read(access, readers));
            parts.map(|(id, revision, _)| (*id, *revision)).collect()
        };
        may_read(access, &self.readers)
            .then(|| (self.revision, seen(&self.sections), seen(&self.worlds)))
    }
}

/// A change to one game or what is in it. Tells the people for whom something looks different,
/// and nobody else: hearing of a change that they can't find would tell them that something is
/// hidden.
struct Change {
    game_id: Uuid,
    before: Option<Look>,
}

impl Change {
    /// Call with the server locked, before changing anything.
    async fn start(db: &mut PgConnection, game_id: Uuid) -> Result<Self> {
        Ok(Self { game_id, before: Look::at(db, game_id).await? })
    }

    async fn tell(self, db: &mut PgConnection, server_id: Uuid) -> Result<()> {
        let after = Look::at(db, self.game_id).await?;
        let people = everyone(db, server_id).await?;
        let sees = |look: &Option<Look>, access| look.as_ref().and_then(|look| look.to(access));
        let told: Vec<Uuid> = people
            .iter()
            .filter(|(_, access)| sees(&self.before, access) != sees(&after, access))
            .map(|(id, _)| *id)
            .collect();
        events::tell_people(db, &told, Personal::ShelfChanged { server_id }).await
    }
}

/// Who last changed something, and when.
#[derive(Clone, Serialize, sqlx::FromRow)]
struct Changed {
    #[serde(with = "time::serde::rfc3339")]
    changed_at: OffsetDateTime,
    changed_by: Uuid,
    changed_by_name: String,
}

#[derive(Serialize)]
pub struct Shelf {
    can_edit: bool,
    /// By name.
    games: Vec<Listed>,
}

#[derive(Serialize)]
struct Listed {
    #[serde(flatten)]
    game: Game,
    sections: Vec<Title>,
    /// Of the sections in this list only.
    last_change: Option<Changed>,
    worlds: Vec<worlds::World>,
}

#[derive(Serialize, sqlx::FromRow)]
struct Game {
    id: Uuid,
    name: String,
    picture: Option<Uuid>,
    role_ids: Readers,
    revision: Uuid,
}

#[derive(Serialize)]
struct Title {
    id: Uuid,
    title: String,
}

#[derive(sqlx::FromRow)]
struct TitleRow {
    id: Uuid,
    game_id: Uuid,
    title: String,
    role_ids: Readers,
    #[sqlx(flatten)]
    changed: Changed,
}

/// The games and the titles of their sections, as far as the caller may see them.
pub async fn list(app: State, caller: Caller, Path(server_id): Path<Uuid>) -> Result<Json<Shelf>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let games = visible(&mut db, &access).await?;
    Ok(Json(Shelf { can_edit: access.server.contains(Permissions::EDIT_SHELF), games }))
}

async fn visible(db: &mut PgConnection, access: &Access) -> Result<Vec<Listed>> {
    let mut games: Vec<Game> = sqlx::query_as(concat!(
        "SELECT g.id, g.name, p.id AS picture, g.revision, ",
        roles_of!("g"),
        " AS role_ids FROM shelf_games g LEFT JOIN shelf_pictures p ON p.game_id = g.id
         WHERE g.server_id = $1 AND g.deleted_at IS NULL ORDER BY lower(g.name), g.id",
    ))
    .bind(access.server_id)
    .fetch_all(&mut *db)
    .await?;
    games.retain(|game| may_read(access, &game.role_ids));
    let sections: Vec<TitleRow> = sqlx::query_as(concat!(
        "SELECT s.id, s.game_id, v.title, v.created_at AS changed_at,
             u.id AS changed_by, u.display_name AS changed_by_name, ",
        roles_of!("s"),
        " AS role_ids FROM shelf_sections s JOIN shelf_games g ON g.id = s.game_id
         JOIN shelf_versions v ON v.section_id = s.id AND v.replaced_at IS NULL
         JOIN users u ON u.id = v.author_id
         WHERE g.server_id = $1 AND s.deleted_at IS NULL ORDER BY s.position, s.id",
    ))
    .bind(access.server_id)
    .fetch_all(&mut *db)
    .await?;
    let mut worlds = worlds::visible(db, access, None).await?;
    let mut of_game: HashMap<Uuid, Vec<TitleRow>> = HashMap::new();
    for row in sections.into_iter().filter(|row| may_read(access, &row.role_ids)) {
        of_game.entry(row.game_id).or_default().push(row);
    }
    let listed = games.into_iter().map(|game| {
        let rows = of_game.remove(&game.id).unwrap_or_default();
        let last = rows.iter().max_by_key(|row| row.changed.changed_at);
        let last_change = last.map(|row| row.changed.clone());
        let sections = rows.into_iter().map(|row| Title { id: row.id, title: row.title });
        let worlds = worlds.remove(&game.id).unwrap_or_default();
        Listed { game, sections: sections.collect(), last_change, worlds }
    });
    Ok(listed.collect())
}

#[derive(Deserialize)]
pub struct Search {
    query: String,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Found {
    id: Uuid,
    title: String,
    game_id: Uuid,
    game_name: String,
}

/// Looks through titles, texts and the names of the games. Never through addresses and
/// passwords, not even for people who can read them.
pub async fn search(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Search>,
) -> Result<Json<Vec<Found>>> {
    app.limits.search(caller.user_id)?;
    let query = text::name("The search", &body.query, 200)?;
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let games = visible(&mut db, &access).await?;
    let ids: Vec<Uuid> =
        games.iter().flat_map(|game| game.sections.iter().map(|section| section.id)).collect();
    let found = sqlx::query_as(
        "SELECT s.id, v.title, g.id AS game_id, g.name AS game_name
         FROM shelf_sections s JOIN shelf_games g ON g.id = s.game_id
         JOIN shelf_versions v ON v.section_id = s.id AND v.replaced_at IS NULL
         WHERE s.id = ANY($1)
             AND v.search || to_tsvector('simple', g.name) @@ websearch_to_tsquery('simple', $2)
         ORDER BY lower(g.name), g.id, s.position, s.id LIMIT 50",
    )
    .bind(ids)
    .bind(query)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(found))
}

#[derive(Deserialize)]
pub struct Choice {
    /// For a section: the game that it is in. Left out for a game itself.
    game_id: Option<Uuid>,
    role_ids: Readers,
}

#[derive(Serialize)]
pub struct People {
    user_ids: Vec<Uuid>,
}

/// Who could read something with this choice of roles, with those who may edit the shelf.
pub async fn readers(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Choice>,
) -> Result<Json<People>> {
    app.limits.search(caller.user_id)?;
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::EDIT_SHELF)?;
    check_readers(&mut db, server_id, &body.role_ids).await?;
    let of_game: Readers =
        match body.game_id {
            Some(id) => sqlx::query_scalar(concat!(
                "SELECT ",
                roles_of!("g"),
                " FROM shelf_games g WHERE g.id = $1 AND g.server_id = $2 AND g.deleted_at IS NULL",
            ))
            .bind(id)
            .bind(server_id)
            .fetch_one(&mut *db)
            .await?,
            None => None,
        };
    let people = everyone(&mut db, server_id).await?;
    let mut user_ids: Vec<Uuid> = people
        .iter()
        .filter(|(_, access)| may_read(access, &of_game) && may_read(access, &body.role_ids))
        .map(|(id, _)| *id)
        .collect();
    user_ids.sort_unstable();
    Ok(Json(People { user_ids }))
}

#[derive(Serialize)]
pub struct TakenOff {
    /// The newest first.
    games: Vec<Gone>,
    /// Those whose game is still on the shelf. The others come back with their game.
    sections: Vec<Gone>,
}

#[derive(Serialize, sqlx::FromRow)]
struct Gone {
    id: Uuid,
    /// The name of the game, or the title of the section.
    name: String,
    game_id: Uuid,
    game_name: String,
    #[serde(with = "time::serde::rfc3339")]
    deleted_at: OffsetDateTime,
    /// Empty for someone who deleted their account.
    deleted_by: Option<Uuid>,
}

/// What can still come back. Only for people who may edit the shelf.
pub async fn taken_off(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<TakenOff>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::EDIT_SHELF)?;
    let games = sqlx::query_as(concat!(
        "SELECT id, name, id AS game_id, name AS game_name, deleted_at, deleted_by
         FROM shelf_games WHERE server_id = $1 AND deleted_at > now() - ",
        kept_for!(),
        " ORDER BY deleted_at DESC, id",
    ))
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    let sections = sqlx::query_as(concat!(
        "SELECT s.id, v.title AS name, g.id AS game_id, g.name AS game_name, s.deleted_at,
             s.deleted_by
         FROM shelf_sections s JOIN shelf_games g ON g.id = s.game_id
         JOIN shelf_versions v ON v.section_id = s.id AND v.replaced_at IS NULL
         WHERE g.server_id = $1 AND g.deleted_at IS NULL AND s.deleted_at > now() - ",
        kept_for!(),
        " ORDER BY s.deleted_at DESC, s.id",
    ))
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(TakenOff { games, sections }))
}

/// Reserves space for a file that goes into a section. Saving the section attaches it.
pub async fn announce(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<files::Announce>,
) -> Result<(StatusCode, Json<File>)> {
    app.limits.file(caller.user_id)?;
    let name = files::file_name(&body.name)?;
    let mut tx = app.db.begin().await?;
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::EDIT_SHELF)?;
    let refusal = "That file is larger than your roles allow.";
    access.limits.require(Limit::FileBytes, body.size, refusal)?;
    let place = files::Place::Shelf(server_id);
    let file = files::reserve(&app, &mut tx, caller, place, &name, body.size).await?;
    files::require_room(&mut tx, &access).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(file)))
}

/// For the log: the names of the roles, because their ids mean nothing once they are deleted.
async fn names(db: &mut PgConnection, readers: &Readers) -> Result<Option<Vec<String>>> {
    let Some(ids) = readers else { return Ok(None) };
    let query = "SELECT name FROM roles WHERE id = ANY($1) ORDER BY position DESC";
    Ok(Some(sqlx::query_scalar(query).bind(ids).fetch_all(db).await?))
}

/// Erases what someone wrote in the sections of a server, and their saves, whose account is being deleted. What
/// others wrote before them counts again. Whoever hears that the account is gone loads the
/// shelf again.
///
/// Such a section is closed until someone opens it: the older text may hold a password from
/// before the section was open to more people.
pub async fn erase(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    let sections: Vec<(Uuid, bool)> = sqlx::query_as(
        "DELETE FROM shelf_versions v USING shelf_sections s, shelf_games g
         WHERE v.author_id = $1 AND s.id = v.section_id AND g.id = s.game_id AND g.server_id = $2
         RETURNING s.id, v.replaced_at IS NULL",
    )
    .bind(user_id)
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    let without_text: Vec<Uuid> =
        sections.into_iter().filter(|(_, was_current)| *was_current).map(|(id, _)| id).collect();
    let back: Vec<(Uuid, String)> = sqlx::query_as(concat!(
        "UPDATE shelf_versions SET replaced_at = NULL WHERE id = ANY(ARRAY(
             SELECT DISTINCT ON (section_id) id FROM shelf_versions
             WHERE section_id = ANY($1) AND replaced_at > now() - ",
        kept_for!(),
        " ORDER BY section_id, created_at DESC, id DESC)) RETURNING section_id, title",
    ))
    .bind(&without_text)
    .fetch_all(&mut *db)
    .await?;
    let kept: Vec<Uuid> = back.iter().map(|(id, _)| *id).collect();
    sqlx::query(
        "UPDATE shelf_sections SET role_ids = '{}', revision = gen_random_uuid()
         WHERE id = ANY($1)",
    )
    .bind(&kept)
    .execute(&mut *db)
    .await?;
    sqlx::query("DELETE FROM shelf_sections WHERE id = ANY($1) AND id <> ALL($2)")
        .bind(&without_text)
        .bind(&kept)
        .execute(&mut *db)
        .await?;
    // A save that someone else gave back before counts again.
    sqlx::query(
        "UPDATE worlds w SET state = gen_random_uuid() FROM shelf_games g
         WHERE g.id = w.game_id AND g.server_id = $2 AND w.id IN (
             SELECT world_id FROM world_takes WHERE user_id = $1
             UNION SELECT world_id FROM world_saves WHERE made_by = $1)",
    )
    .bind(user_id)
    .bind(server_id)
    .execute(&mut *db)
    .await?;
    for query in [
        "DELETE FROM world_takes t USING worlds w, shelf_games g
         WHERE t.user_id = $1 AND w.id = t.world_id AND g.id = w.game_id AND g.server_id = $2",
        "DELETE FROM shelf_pictures p USING shelf_games g
         WHERE p.added_by = $1 AND g.id = p.game_id AND g.server_id = $2",
        "DELETE FROM files WHERE uploader_id = $1 AND shelf_of = $2",
    ] {
        sqlx::query(query).bind(user_id).bind(server_id).execute(&mut *db).await?;
    }
    for (_, title) in back {
        let entry = Entry::new("shelf_section_reverted").detail("title", title);
        entry.add_by(db, server_id, None).await?;
    }
    Ok(())
}
