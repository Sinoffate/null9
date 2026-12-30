//! The sections of a game: a text with files, and addresses and passwords apart from it.
//! Saving one never overwrites anything. What it said before stays for 30 days.

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, types::Json as Stored};
use time::OffsetDateTime;
use uuid::Uuid;

use super::{
    CHANGED, Change, Changed, Readers, State, are_same, check_readers,
    games::{self, require_all},
    kept_for, may_read, names, roles_of,
};
use crate::{
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events,
    extract::{Json, Path, present},
    files::{self, File},
    log::Entry,
    permissions::Permissions,
    text,
};

const PER_GAME: i64 = 50;
/// With those that were taken off in the last 30 days.
const STORED_PER_GAME: i64 = 200;
/// Within 30 days. After that, saving is refused: dropping the oldest ones instead would let
/// someone push a good text out by saving often.
const VERSIONS: i64 = 500;
const FILES: usize = 20;
const FIELDS: usize = 10;
const TITLE_CHARS: usize = 80;
const FIELD_CHARS: usize = 200;

const FULL: Error = Error::Conflict("This game has 50 sections, which is the most.");

#[derive(Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
enum Kind {
    Address,
    Password,
}

/// Something that apps cover until the person asks for it. It has no `Debug`, so that it can't
/// end up in a log.
#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct Field {
    kind: Kind,
    value: String,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Section {
    id: Uuid,
    role_ids: Readers,
    revision: Uuid,
    #[serde(flatten)]
    #[sqlx(flatten)]
    contents: Contents,
}

/// What a section says, or said.
#[derive(Serialize, sqlx::FromRow)]
struct Contents {
    title: String,
    text: String,
    fields: Stored<Vec<Field>>,
    files: Stored<Vec<File>>,
    #[serde(flatten)]
    #[sqlx(flatten)]
    changed: Changed,
}

/// The columns of `Contents`, from a version `v` by `u`. A file is missing if whoever uploaded
/// it has deleted their account.
macro_rules! contents {
    () => {
        "v.title, v.body AS text, v.fields, v.created_at AS changed_at, u.id AS changed_by,
         u.display_name AS changed_by_name,
         coalesce((SELECT jsonb_agg(jsonb_build_object('id', f.id, 'name', f.name, 'size', f.size)
                       ORDER BY array_position(v.file_ids, f.id))
                   FROM files f WHERE f.id = ANY(v.file_ids) AND f.section_id = v.section_id),
             '[]') AS files"
    };
}

macro_rules! select_sections {
    ($rest:literal) => {
        concat!(
            "SELECT s.id, s.revision, ",
            roles_of!("s"),
            " AS role_ids, ",
            contents!(),
            " FROM shelf_sections s JOIN shelf_games g ON g.id = s.game_id
             JOIN shelf_versions v ON v.section_id = s.id AND v.replaced_at IS NULL
             JOIN users u ON u.id = v.author_id ",
            $rest
        )
    };
}

/// Those of a game that the person may read, for someone who sees the game.
pub async fn visible(db: &mut PgConnection, access: &Access, game: Uuid) -> Result<Vec<Section>> {
    let mut sections: Vec<Section> = sqlx::query_as(select_sections!(
        "WHERE s.game_id = $1 AND s.deleted_at IS NULL ORDER BY s.position, s.id"
    ))
    .bind(game)
    .fetch_all(db)
    .await?;
    sections.retain(|section| may_read(access, &section.role_ids));
    Ok(sections)
}

async fn find(db: &mut PgConnection, id: Uuid) -> Result<Section> {
    let query = select_sections!("WHERE s.id = $1 AND s.deleted_at IS NULL");
    Ok(sqlx::query_as(query).bind(id).fetch_one(db).await?)
}

struct Locked {
    access: Access,
    game_id: Uuid,
    game_name: String,
    section: Section,
}

/// Finds a section for someone who may edit it, and nobody else can until the transaction ends.
async fn lock(db: &mut PgConnection, id: Uuid, caller: Caller) -> Result<Locked> {
    require_edit(db, id, caller).await?;
    let game_id: Uuid = sqlx::query_scalar("SELECT game_id FROM shelf_sections WHERE id = $1")
        .bind(id)
        .fetch_one(&mut *db)
        .await?;
    let (access, game) = games::lock(db, game_id, caller).await?;
    let section = find(db, id).await?;
    Ok(Locked { access, game_id, game_name: game.name, section })
}

/// Someone who can read a section but not edit it hears that. For anyone else, there is none.
async fn require_edit(db: &mut PgConnection, id: Uuid, caller: Caller) -> Result<Access> {
    let server_id: Uuid = sqlx::query_scalar(
        "SELECT g.server_id FROM shelf_sections s JOIN shelf_games g ON g.id = s.game_id
         WHERE s.id = $1 AND s.deleted_at IS NULL AND g.deleted_at IS NULL",
    )
    .bind(id)
    .fetch_one(&mut *db)
    .await?;
    let access = Access::load(db, server_id, caller.user_id).await?;
    if !super::seen(db, &access, &[id]).await?.contains(&id) {
        return Err(Error::NotFound);
    }
    access.require(Permissions::EDIT_SHELF)?;
    Ok(access)
}

#[derive(Deserialize)]
pub struct New {
    title: String,
    #[serde(default)]
    text: String,
    #[serde(default)]
    fields: Vec<Field>,
    #[serde(default)]
    file_ids: Vec<Uuid>,
    /// Null: everyone who sees the game. Left out: the same, but nobody else with an address or
    /// a password.
    #[serde(default, deserialize_with = "present")]
    role_ids: Option<Readers>,
}

#[derive(Deserialize)]
pub struct Update {
    /// The one that the person saw when they started.
    revision: Uuid,
    title: Option<String>,
    text: Option<String>,
    /// Replaces all of them.
    fields: Option<Vec<Field>>,
    /// The same.
    file_ids: Option<Vec<Uuid>>,
    #[serde(default, deserialize_with = "present")]
    role_ids: Option<Readers>,
}

#[derive(Deserialize)]
pub struct Place {
    /// Null: first.
    after: Option<Uuid>,
}

fn checked_title(title: &str) -> Result<String> {
    text::name("The title", title, TITLE_CHARS)
}

/// The errors must never repeat what is in a field.
fn checked_fields(fields: Vec<Field>) -> Result<Vec<Field>> {
    text::at_most("The number of addresses and passwords", fields.len(), FIELDS)?;
    let checked = fields.into_iter().map(|field| {
        let what = match field.kind {
            Kind::Address => "The address",
            Kind::Password => "The password",
        };
        Ok(Field { value: text::name(what, &field.value, FIELD_CHARS)?, ..field })
    });
    checked.collect()
}

/// Writes down what a section says from now on.
async fn write(
    db: &mut PgConnection,
    section_id: Uuid,
    author_id: Uuid,
    (title, text): (&str, &str),
    fields: &[Field],
    file_ids: &[Uuid],
) -> Result<()> {
    sqlx::query(
        "UPDATE shelf_versions SET replaced_at = now()
         WHERE section_id = $1 AND replaced_at IS NULL",
    )
    .bind(section_id)
    .execute(&mut *db)
    .await?;
    sqlx::query(
        "INSERT INTO shelf_versions (id, section_id, author_id, title, body, fields, file_ids)
         VALUES ($1, $2, $3, $4, $5, $6, $7)",
    )
    .bind(Uuid::now_v7())
    .bind(section_id)
    .bind(author_id)
    .bind(title)
    .bind(text)
    .bind(Stored(fields))
    .bind(file_ids)
    .execute(db)
    .await?;
    Ok(())
}

/// How many sections a game has, on the shelf and in all.
async fn count(db: &mut PgConnection, game_id: Uuid) -> Result<(i64, i64)> {
    let query = "SELECT count(*) FILTER (WHERE deleted_at IS NULL), count(*)
         FROM shelf_sections WHERE game_id = $1";
    Ok(sqlx::query_as(query).bind(game_id).fetch_one(db).await?)
}

/// Adds a section after the others.
pub async fn add(
    app: State,
    caller: Caller,
    Path(game_id): Path<Uuid>,
    Json(body): Json<New>,
) -> Result<(StatusCode, Json<Section>)> {
    app.limits.shelf(caller.user_id)?;
    let title = checked_title(&body.title)?;
    let text = text::page(&body.text)?;
    let fields = checked_fields(body.fields)?;
    text::at_most("The number of files", body.file_ids.len(), FILES)?;
    let closed = (!fields.is_empty()).then(Vec::new);
    let readers = body.role_ids.unwrap_or(closed);

    let mut tx = app.db.begin().await?;
    let (access, game) = games::lock(&mut tx, game_id, caller).await?;
    check_readers(&mut tx, access.server_id, &readers).await?;
    let (shown, stored) = count(&mut tx, game_id).await?;
    if shown >= PER_GAME {
        return Err(FULL);
    }
    if stored >= STORED_PER_GAME {
        return Err(Error::Conflict("Too many sections were deleted lately. Bring one back."));
    }
    let change = Change::start(&mut tx, game_id).await?;
    let id = Uuid::now_v7();
    sqlx::query(
        "INSERT INTO shelf_sections (id, game_id, position, role_ids)
         SELECT $1, $2, coalesce(max(position) + 1, 0), $3 FROM shelf_sections WHERE game_id = $2",
    )
    .bind(id)
    .bind(game_id)
    .bind(&readers)
    .execute(&mut *tx)
    .await?;
    files::attach_to_section(&mut tx, &body.file_ids, id, access.server_id, caller).await?;
    write(&mut tx, id, caller.user_id, (&title, text), &fields, &body.file_ids).await?;
    let entry = Entry::new("shelf_section_added").detail("game", game.name).detail("title", title);
    let entry = entry.detail("roles", names(&mut tx, &readers).await?);
    entry.add(&mut tx, &access).await?;
    change.tell(&mut tx, access.server_id).await?;
    let section = find(&mut tx, id).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(section)))
}

pub async fn update(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Update>,
) -> Result<Json<Section>> {
    app.limits.shelf(caller.user_id)?;
    let title = body.title.map(|title| checked_title(&title)).transpose()?;
    if let Some(text) = &body.text {
        text::page(text)?;
    }
    let fields = body.fields.map(checked_fields).transpose()?;
    if let Some(ids) = &body.file_ids {
        text::at_most("The number of files", ids.len(), FILES)?;
    }

    let mut tx = app.db.begin().await?;
    let Locked { access, game_id, game_name, section: old } = lock(&mut tx, id, caller).await?;
    if old.revision != body.revision {
        return Err(CHANGED);
    }
    let was = &old.contents;
    let title = title.unwrap_or_else(|| was.title.clone());
    let text = body.text.unwrap_or_else(|| was.text.clone());
    let fields = fields.unwrap_or_else(|| was.fields.0.clone());
    let files_before: Vec<Uuid> = was.files.iter().map(|file| file.id).collect();
    let file_ids = body.file_ids.unwrap_or_else(|| files_before.clone());
    // An app that forgets to ask must not show a password to everyone.
    let count = |fields: &[Field], kind| fields.iter().filter(|field| field.kind == kind).count();
    let has_more = [Kind::Address, Kind::Password]
        .iter()
        .any(|kind| count(&fields, *kind) > count(&was.fields, *kind));
    if has_more && old.role_ids.is_none() && body.role_ids.is_none() {
        return invalid("Choose who can read this before you add an address or a password.");
    }
    let readers = match body.role_ids {
        Some(readers) => {
            check_readers(&mut tx, access.server_id, &readers).await?;
            readers
        }
        None => old.role_ids.clone(),
    };
    let same_readers = are_same(&readers, &old.role_ids);
    let same_text = text == was.text;
    let same_fields = fields == was.fields.0;
    let same_files = file_ids == files_before;
    let same_contents = title == was.title && same_text && same_fields && same_files;
    if same_contents && same_readers {
        return Ok(Json(old));
    }

    let change = Change::start(&mut tx, game_id).await?;
    sqlx::query(
        "UPDATE shelf_sections SET role_ids = $2, revision = gen_random_uuid() WHERE id = $1",
    )
    .bind(id)
    .bind(&readers)
    .execute(&mut *tx)
    .await?;
    if !same_contents {
        let versions: i64 =
            sqlx::query_scalar("SELECT count(*) FROM shelf_versions WHERE section_id = $1")
                .bind(id)
                .fetch_one(&mut *tx)
                .await?;
        if versions >= VERSIONS {
            return Err(Error::Conflict("This was changed too often in the last 30 days."));
        }
        files::attach_to_section(&mut tx, &file_ids, id, access.server_id, caller).await?;
        write(&mut tx, id, caller.user_id, (&title, &text), &fields, &file_ids).await?;
    }
    let (roles_before, roles) =
        (names(&mut tx, &old.role_ids).await?, names(&mut tx, &readers).await?);
    // What changed, but nothing of what is in the text, the fields or the files.
    let entry = Entry::new("shelf_section_updated").detail("game", game_name);
    let entry = match title == was.title {
        true => entry.detail("title", title),
        false => entry.change("title", &was.title, title),
    };
    let entry = entry
        .change("roles", roles_before, roles)
        .detail_if("text", (!same_text).then_some(true))
        .detail_if("fields", (!same_fields).then_some(true))
        .detail_if("files", (!same_files).then_some(true));
    entry.add(&mut tx, &access).await?;
    change.tell(&mut tx, access.server_id).await?;
    let section = find(&mut tx, id).await?;
    tx.commit().await?;
    Ok(Json(section))
}

/// Moves a section to right after another one, or first. Whoever moves one sees all of them.
pub async fn place(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Place>,
) -> Result<StatusCode> {
    app.limits.shelf(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let Locked { access, game_id, game_name, section } = lock(&mut tx, id, caller).await?;
    let old: Vec<Uuid> = sqlx::query_scalar(
        "SELECT id FROM shelf_sections WHERE game_id = $1 AND deleted_at IS NULL
         ORDER BY position, id",
    )
    .bind(game_id)
    .fetch_all(&mut *tx)
    .await?;
    let mut order = old.clone();
    order.retain(|other| *other != id);
    let at = match body.after {
        None => Some(0),
        Some(after) => order.iter().position(|other| *other == after).map(|at| at + 1),
    };
    let Some(at) = at else {
        return invalid("There is no such section to put it after.");
    };
    order.insert(at, id);
    if order == old {
        return Ok(StatusCode::NO_CONTENT);
    }
    let change = Change::start(&mut tx, game_id).await?;
    sqlx::query(
        "UPDATE shelf_sections s SET position = o.place - 1
         FROM unnest($1::uuid[]) WITH ORDINALITY o (id, place) WHERE s.id = o.id",
    )
    .bind(&order)
    .execute(&mut *tx)
    .await?;
    let entry = Entry::new("shelf_section_updated").detail("game", game_name);
    let entry = entry.detail("title", section.contents.title).detail("reordered", true);
    entry.add(&mut tx, &access).await?;
    change.tell(&mut tx, access.server_id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// It can come back for 30 days.
pub async fn take_off(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    app.limits.shelf(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let Locked { access, game_id, game_name, section } = lock(&mut tx, id, caller).await?;
    let change = Change::start(&mut tx, game_id).await?;
    sqlx::query("UPDATE shelf_sections SET deleted_at = now(), deleted_by = $2 WHERE id = $1")
        .bind(id)
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    let entry = Entry::new("shelf_section_deleted").detail("game", game_name);
    entry.detail("title", section.contents.title).add(&mut tx, &access).await?;
    change.tell(&mut tx, access.server_id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Brings a section back, for the same roles as before.
pub async fn restore(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Section>> {
    app.limits.shelf(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (game_id, server_id): (Uuid, Uuid) = sqlx::query_as(
        "SELECT g.id, g.server_id FROM shelf_sections s JOIN shelf_games g ON g.id = s.game_id
         WHERE s.id = $1 AND g.deleted_at IS NULL",
    )
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    // Nobody else may learn that it was there.
    require_all(&Access::load(&mut tx, server_id, caller.user_id).await?)?;
    events::lock_server(&mut tx, server_id).await?;
    let (access, game) = games::lock(&mut tx, game_id, caller).await?;
    let change = Change::start(&mut tx, game_id).await?;
    sqlx::query_scalar::<_, Uuid>(concat!(
        "UPDATE shelf_sections SET deleted_at = NULL, deleted_by = NULL,
             revision = gen_random_uuid()
         WHERE id = $1 AND deleted_at > now() - ",
        kept_for!(),
        " RETURNING id",
    ))
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    if count(&mut tx, game_id).await?.0 > PER_GAME {
        return Err(FULL);
    }
    let section = find(&mut tx, id).await?;
    let entry = Entry::new("shelf_section_restored").detail("game", game.name);
    entry.detail("title", &section.contents.title).add(&mut tx, &access).await?;
    change.tell(&mut tx, server_id).await?;
    tx.commit().await?;
    Ok(Json(section))
}

#[derive(Serialize)]
pub struct Versions {
    /// The newest first, starting with the one that counts.
    versions: Vec<Version>,
}

#[derive(Serialize, sqlx::FromRow)]
struct Version {
    id: Uuid,
    title: String,
    #[serde(flatten)]
    #[sqlx(flatten)]
    changed: Changed,
    /// Empty for the one that counts. It stays for 30 days after this.
    #[serde(with = "time::serde::rfc3339::option")]
    replaced_at: Option<OffsetDateTime>,
}

/// What a section said in the last 30 days. Only for people who may edit it.
pub async fn versions(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Versions>> {
    let mut db = app.db.acquire().await?;
    require_edit(&mut db, id, caller).await?;
    let versions = sqlx::query_as(concat!(
        "SELECT v.id, v.title, v.created_at AS changed_at, u.id AS changed_by,
             u.display_name AS changed_by_name, v.replaced_at
         FROM shelf_versions v JOIN users u ON u.id = v.author_id
         WHERE v.section_id = $1 AND (v.replaced_at IS NULL OR v.replaced_at > now() - ",
        kept_for!(),
        ") ORDER BY v.replaced_at DESC NULLS FIRST, v.id DESC",
    ))
    .bind(id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(Versions { versions }))
}

#[derive(Serialize)]
pub struct Earlier {
    id: Uuid,
    section_id: Uuid,
    #[serde(flatten)]
    contents: Contents,
}

/// One of them, to look at or to save again.
pub async fn version(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Earlier>> {
    let mut db = app.db.acquire().await?;
    let section_id: Uuid = sqlx::query_scalar(concat!(
        "SELECT section_id FROM shelf_versions
         WHERE id = $1 AND (replaced_at IS NULL OR replaced_at > now() - ",
        kept_for!(),
        ")",
    ))
    .bind(id)
    .fetch_one(&mut *db)
    .await?;
    // Whoever may not read earlier versions learns nothing about this one.
    let access = require_edit(&mut db, section_id, caller).await;
    access.map_err(|error| match error {
        Error::Forbidden(_) => Error::NotFound,
        other => other,
    })?;
    let contents = sqlx::query_as(concat!(
        "SELECT ",
        contents!(),
        " FROM shelf_versions v JOIN users u ON u.id = v.author_id WHERE v.id = $1",
    ))
    .bind(id)
    .fetch_one(&mut *db)
    .await?;
    Ok(Json(Earlier { id, section_id, contents }))
}
