//! Files that people share in channels. The app announces a file, uploads it, and then
//! sends a message that carries it.

use std::{
    collections::{HashMap, HashSet},
    path::{Path as FilePath, PathBuf},
    sync::{Arc, Mutex},
    time::Duration,
};

use axum::{
    body::Body,
    extract::Request,
    http::{
        HeaderMap, HeaderValue, StatusCode,
        header::{
            CONTENT_DISPOSITION, CONTENT_SECURITY_POLICY, CONTENT_TYPE, X_CONTENT_TYPE_OPTIONS,
        },
    },
    response::{IntoResponse, Response},
};
use futures_util::StreamExt;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use sqlx::{PgConnection, PgPool};
use tokio::{
    fs,
    io::{AsyncReadExt, AsyncWriteExt},
    sync::Notify,
    time::timeout,
};
use tower_http::services::ServeFile;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    config::FileConfig,
    deletion, direct,
    error::{Error, Result, invalid},
    extract::{Json, Path},
    permissions::Permissions,
    role_limits::Limit,
    shelf, slow_mode, text,
};

type State = axum::extract::State<App>;

pub const FILES_PER_MESSAGE: usize = 10;
/// Files one person may have announced or uploaded without sending them yet.
pub const WAITING_PER_PERSON: i64 = 20;
pub const TOO_MANY_WAITING: Error =
    Error::Conflict("Send or cancel the files you already added first.");
const UPLOADS_PER_PERSON: usize = 5;
const LARGEST_BACKUP_PART: i64 = 50_000_000;
const STALLED: Duration = Duration::from_secs(30);

/// A file as it appears in a message.
#[derive(Clone, sqlx::FromRow, Serialize, Deserialize)]
pub struct File {
    pub id: Uuid,
    pub name: String,
    pub size: i64,
    /// Whether it is a picture with words that the app can ask for.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    #[sqlx(default)]
    pub has_words: bool,
    /// Set for a picture that the app covers until someone asks to see it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    #[sqlx(skip)]
    pub spoiler: Option<Shape>,
    /// Someone cleared it to save space. Its contents can't be loaded, now or ever again.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    #[sqlx(default)]
    pub cleared: bool,
}

/// How large a picture is, in pixels, as the app that sent it says.
#[derive(Clone, Copy, Serialize, Deserialize)]
pub struct Shape {
    width: i32,
    height: i32,
}

/// No app draws a picture with a longer side.
const LONGEST_SIDE: i32 = 16384;

#[derive(Deserialize)]
pub struct Announce {
    pub name: String,
    pub size: i64,
    /// Only for a file in a channel.
    spoiler: Option<Shape>,
}

/// Where files are kept, and which are arriving at this moment.
pub struct Store {
    pub config: FileConfig,
    arriving: Mutex<HashMap<Uuid, Upload>>,
    /// Woken when there may be files to remove from disk.
    pub removed: Notify,
}

#[derive(Clone, Copy)]
struct Upload {
    user_id: Uuid,
    size: i64,
}

/// Creates a folder that other accounts on the machine cannot look into.
async fn private_folder(path: &FilePath) -> std::io::Result<()> {
    fs::DirBuilder::new().recursive(true).mode(0o700).create(path).await
}

impl Store {
    pub fn new(config: FileConfig) -> Self {
        Self { config, arriving: Mutex::default(), removed: Notify::new() }
    }

    /// Creates the folders, and clears uploads that a crash cut short.
    pub async fn prepare(&self) -> std::io::Result<()> {
        let partial = self.partial();
        let prepared = async {
            if fs::try_exists(&partial).await? {
                fs::remove_dir_all(&partial).await?;
            }
            private_folder(&partial).await?;
            private_folder(&self.config.dir.join("kept")).await
        };
        prepared.await.map_err(|error| {
            let folder = self.config.dir.display();
            let reason = format!("cannot write to NULL9_FILES_DIR ({folder}): {error}");
            std::io::Error::new(error.kind(), reason)
        })
    }

    fn partial(&self) -> PathBuf {
        self.config.dir.join("partial")
    }

    /// Where a file goes when its message is gone but a report keeps it. No request leads there.
    fn kept(&self, id: Uuid) -> PathBuf {
        self.config.dir.join("kept").join(id.to_string())
    }

    /// Keeps a copy of a server's GIF for a report, as the content of this file in a message. The
    /// GIF itself goes when someone removes it from the server.
    pub async fn keep_copy(&self, gif: Uuid, file: Uuid) -> Result<()> {
        let partial = Partial(self.partial().join(Uuid::new_v4().to_string()));
        match fs::copy(self.path(gif), &partial.0).await {
            // Removed at this moment.
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(()),
            other => other.map_err(disk_error)?,
        };
        move_if_there(&partial.0, &self.kept(file)).await.map_err(disk_error)
    }

    /// Opens the file of a report, whether or not its message is still there. `content` is the id
    /// under which it is stored while the message is there.
    pub async fn open_kept(&self, id: Uuid, content: Uuid) -> std::io::Result<fs::File> {
        // The last look is for a file that was moved between the first two.
        for path in [self.kept(id), self.path(content)] {
            match fs::File::open(path).await {
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
                other => return other,
            }
        }
        fs::File::open(self.kept(id)).await
    }

    /// Puts files back for a message that is shown again. Call it in the transaction that adds
    /// them to the database again.
    pub async fn bring_back(&self, db: &mut PgConnection, ids: &[Uuid]) -> Result<()> {
        // Waits for `remove_deleted_once`, if it is looking at one of them.
        sqlx::query("DELETE FROM removed_files WHERE id = ANY($1)").bind(ids).execute(db).await?;
        for id in ids {
            move_if_there(&self.kept(*id), &self.path(*id)).await.map_err(disk_error)?;
        }
        Ok(())
    }

    /// The ids and sizes of the files arriving now.
    fn arriving(&self) -> (Vec<Uuid>, Vec<i64>) {
        let arriving = self.arriving.lock().unwrap_or_else(|e| e.into_inner());
        arriving.iter().map(|(id, upload)| (*id, upload.size)).unzip()
    }

    async fn place(&self, id: Uuid, partial: &Partial) -> Result<()> {
        let path = self.path(id);
        if let Some(folder) = path.parent() {
            private_folder(folder).await.map_err(disk_error)?;
        }
        fs::rename(&partial.0, &path).await.map_err(disk_error)
    }

    /// Keeps content that is here already. Its row must be there before the transaction ends,
    /// or nothing would ever remove it.
    pub async fn write(&self, id: Uuid, content: &[u8]) -> Result<()> {
        let partial = Partial(self.partial().join(id.to_string()));
        receive(&partial.0, Body::from(content.to_vec()), content.len() as i64, None).await?;
        self.place(id, &partial).await
    }

    /// Spread over 256 folders. The path never holds anything a person typed.
    fn path(&self, id: Uuid) -> PathBuf {
        self.config.dir.join(format!("{:02x}", id.as_bytes()[15])).join(id.to_string())
    }
}

pub fn store(app: &App) -> Result<&Arc<Store>> {
    app.files.as_ref().ok_or(Error::Unavailable("File sharing is not set up on this server."))
}

/// Checks that someone can add a file to a message in this channel now.
pub async fn may_share(db: &mut PgConnection, channel_id: Uuid, user_id: Uuid) -> Result<Access> {
    deletion::hold_off(db, user_id).await?;
    let access = access::for_channel(db, channel_id, user_id).await?;
    access.require_in(channel_id, Permissions::SEND_MESSAGES | Permissions::ATTACH_FILES)?;
    // `messages::create` checks that it goes into the chat of a stream, and the only other
    // use there is the picture under a whiteboard.
    let (holds_messages, slow_mode_seconds): (bool, i32) = sqlx::query_as(
        "SELECT kind = 'text' OR EXISTS (SELECT FROM streams WHERE channel_id = $1)
                 OR EXISTS (SELECT FROM boards WHERE channel_id = $1 AND is_open),
             slow_mode_seconds
         FROM channels WHERE id = $1",
    )
    .bind(channel_id)
    .fetch_one(&mut *db)
    .await?;
    if !holds_messages {
        return Err(Error::Forbidden(
            "Voice channels only hold the chats of streams, and whiteboards.",
        ));
    }
    // The message would be refused too, but only after the whole upload.
    slow_mode::require(db, &access, channel_id, slow_mode_seconds).await?;
    Ok(access)
}

/// Where a file is shared.
#[derive(Clone, Copy)]
pub enum Place {
    Channel(Uuid),
    /// Sealed, and without a name.
    Conversation(Uuid),
    /// A sealed part of someone's locked backup, also without a name.
    Backup,
    /// Of a server.
    Shelf(Uuid),
    /// A save for a world on the shelf of a server. What arrives has to have this checksum.
    World {
        server_id: Uuid,
        world_id: Uuid,
        sha256: [u8; 32],
    },
}

/// Which files a request is for. The parts of a backup have addresses of their own.
#[derive(Clone, Copy, PartialEq)]
pub enum Kind {
    Shared,
    BackupPart,
}

/// Reserves space for a file, so that a full disk shows up before the upload.
pub async fn announce(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Announce>,
) -> Result<(StatusCode, Json<File>)> {
    app.limits.file(caller.user_id)?;
    let name = file_name(&body.name)?;
    let shape = body.spoiler;
    if let Some(Shape { width, height }) = shape
        && !((1..=LONGEST_SIDE).contains(&width) && (1..=LONGEST_SIDE).contains(&height))
    {
        return invalid("That is no size for a picture.");
    }
    let mut tx = app.db.begin().await?;
    let access = may_share(&mut tx, channel_id, caller.user_id).await?;
    let refusal = "That file is larger than your roles allow.";
    access.limits.require(Limit::FileBytes, body.size, refusal)?;
    let place = Place::Channel(channel_id);
    let mut file = reserve(&app, &mut tx, caller, place, &name, body.size).await?;
    if let Some(Shape { width, height }) = shape {
        sqlx::query("UPDATE files SET spoiler_width = $2, spoiler_height = $3 WHERE id = $1")
            .bind(file.id)
            .bind(width)
            .bind(height)
            .execute(&mut *tx)
            .await?;
        file.spoiler = shape;
    }
    require_room(&mut tx, &access).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(file)))
}

/// Checks the space that someone's roles give them in a server. Call after `reserve`: it has
/// locked the space, so two at once can't both be the last that fits.
pub async fn require_room(db: &mut PgConnection, access: &Access) -> Result<()> {
    if access.limits.get(Limit::AllFilesBytes).is_none() {
        return Ok(());
    }
    let here: i64 = sqlx::query_scalar(
        "SELECT coalesce(sum(f.size), 0)::bigint
         FROM files f LEFT JOIN channels c ON c.id = f.channel_id
         WHERE f.uploader_id = $1 AND (c.server_id = $2 OR f.shelf_of = $2)
             AND f.gif_id IS NULL AND f.gone_at IS NULL",
    )
    .bind(access.user_id)
    .bind(access.server_id)
    .fetch_one(db)
    .await?;
    let refusal = "You have used all the space that your roles give you for files here.";
    access.limits.require(Limit::AllFilesBytes, here, refusal)
}

/// One reservation at a time, or two could both take the last of the space. Lock the server or
/// conversation first.
pub async fn lock_space(db: &mut PgConnection) -> Result<()> {
    sqlx::query("SELECT pg_advisory_xact_lock(hashtext('null9 file space'))").execute(db).await?;
    Ok(())
}

/// What all files take on the disk. One that only a report still keeps counts here, but not for the
/// person who shared it: they must not learn from it that there is a report.
pub async fn used(db: &mut PgConnection) -> Result<i64> {
    let used = sqlx::query_scalar(
        "SELECT coalesce(sum(size), 0)::bigint + (
             SELECT coalesce(sum(size), 0)::bigint FROM (
                 SELECT DISTINCT file_id, size FROM report_files k
                 WHERE k.kept AND NOT EXISTS (
                     SELECT FROM files f
                     WHERE f.id = k.file_id AND f.gif_id IS NULL AND f.gone_at IS NULL)) kept)
         FROM files WHERE gif_id IS NULL AND gone_at IS NULL",
    );
    Ok(used.fetch_one(db).await?)
}

/// Reserves the space. Whether the person may share files there has to be checked already.
pub async fn reserve(
    app: &App,
    db: &mut PgConnection,
    caller: Caller,
    place: Place,
    name: &str,
    size: i64,
) -> Result<File> {
    let store = store(app)?;
    let config = &store.config;
    if size <= 0 {
        return invalid("The file is empty.");
    }
    let (channel_id, conversation_id, shelf_of) = match place {
        Place::Channel(id) => (Some(id), None, None),
        Place::Conversation(id) => (None, Some(id), None),
        Place::Shelf(id) | Place::World { server_id: id, .. } => (None, None, Some(id)),
        Place::Backup => (None, None, None),
    };
    let (world_id, sha256) = match place {
        Place::World { world_id, sha256, .. } => (Some(world_id), Some(sha256)),
        _ => (None, None),
    };
    let most = match place {
        Place::Channel(_) | Place::Shelf(_) | Place::World { .. } => config.max_file_bytes,
        Place::Conversation(_) => sealed_size(config.max_file_bytes),
        Place::Backup => LARGEST_BACKUP_PART,
    };
    text::at_most("The file size in bytes", size, most)?;
    deletion::hold_off(db, caller.user_id).await?;
    lock_space(db).await?;
    let used = used(db).await?;
    let (own, waiting): (i64, i64) = sqlx::query_as(
        "SELECT coalesce(sum(size) FILTER (WHERE gif_id IS NULL), 0)::bigint,
             count(*) FILTER (WHERE message_id IS NULL AND board_id IS NULL AND NOT sent_direct
                 AND section_id IS NULL AND NOT is_save)
         FROM files WHERE uploader_id = $1 AND in_backup IS NULL AND gone_at IS NULL",
    )
    .bind(caller.user_id)
    .fetch_one(&mut *db)
    .await?;
    let is_part = matches!(place, Place::Backup);
    if is_part {
        direct::check_backup_space(db, caller.user_id, size).await?;
    } else if waiting >= WAITING_PER_PERSON {
        return Err(TOO_MANY_WAITING);
    } else if own.saturating_add(size) > config.max_person_bytes {
        return Err(Error::Conflict("You have used all the space you have for files here."));
    }
    // An upload that was cancelled still takes up space until it has stopped.
    let (ids, sizes) = store.arriving();
    let cancelled: i64 = sqlx::query_scalar(
        "SELECT coalesce(sum(a.size), 0)::bigint FROM unnest($1, $2) AS a (id, size)
         WHERE NOT EXISTS (SELECT FROM files f WHERE f.id = a.id)",
    )
    .bind(ids)
    .bind(sizes)
    .fetch_one(&mut *db)
    .await?;
    if used.saturating_add(cancelled).saturating_add(size) > config.max_total_bytes {
        return Err(Error::Conflict("This server has no space left for files."));
    }
    let file = sqlx::query_as(
        "INSERT INTO files
             (id, channel_id, conversation_id, shelf_of, uploader_id, name, size, in_backup,
              world_id, sha256)
         VALUES ($1, $2, $3, $4, $5, $6, $7, CASE WHEN $8 THEN false END, $9, $10)
         RETURNING id, name, size",
    )
    .bind(Uuid::now_v7())
    .bind(channel_id)
    .bind(conversation_id)
    .bind(shelf_of)
    .bind(caller.user_id)
    .bind(name)
    .bind(size)
    .bind(is_part)
    .bind(world_id)
    .bind(sha256)
    .fetch_one(db)
    .await;
    match file {
        // Someone deleted what it is for just now.
        Err(sqlx::Error::Database(error)) if error.is_foreign_key_violation() => {
            Err(Error::NotFound)
        }
        file => Ok(file?),
    }
}

/// How large a file of this size is once an app has sealed it: a byte for the version, and 16
/// more for each piece of 64 KB. The last piece may be empty.
fn sealed_size(size: i64) -> i64 {
    size.saturating_add(1 + 16 * (size / 65_536 + 1))
}

/// Takes the file's contents. After a failure, the app starts again from the beginning.
pub async fn upload(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    request: Request,
) -> Result<StatusCode> {
    take(&app, caller, id, Kind::Shared, request).await
}

pub async fn take(
    app: &App,
    caller: Caller,
    id: Uuid,
    kind: Kind,
    request: Request,
) -> Result<StatusCode> {
    let store = store(app)?;
    let (size, sha256, is_over): (i64, Option<Vec<u8>>, bool) = sqlx::query_as(
        "SELECT size, sha256, EXISTS (SELECT FROM incidents i WHERE i.channel_id = f.channel_id
             AND i.ended_at IS NOT NULL)
         FROM files f WHERE id = $1 AND uploader_id = $2 AND message_id IS NULL
             AND board_id IS NULL AND section_id IS NULL AND NOT is_save AND (in_backup IS NOT NULL) = $3",
    )
    .bind(id)
    .bind(caller.user_id)
    .bind(kind == Kind::BackupPart)
    .fetch_one(&app.db)
    .await?;
    if is_over {
        return Err(access::OVER);
    }
    let arriving = Arriving::start(store, id, Upload { user_id: caller.user_id, size })?;
    // Only looked up now, because an earlier upload may have just finished, and `announce`
    // may not have seen that this one was arriving when it was cancelled.
    let uploaded: bool = sqlx::query_scalar(
        "SELECT uploaded FROM files WHERE id = $1 AND message_id IS NULL AND board_id IS NULL
             AND section_id IS NULL AND NOT is_save",
    )
    .bind(id)
    .fetch_one(&app.db)
    .await?;
    if uploaded {
        // The app did not hear that it had worked, so it tried again.
        return Ok(StatusCode::NO_CONTENT);
    }
    let partial = Partial(store.partial().join(id.to_string()));
    receive(&partial.0, request.into_body(), size, sha256.as_deref()).await?;

    // In a task of its own, so that an app that disconnects cannot stop it halfway.
    let (db, store) = (app.db.clone(), Arc::clone(store));
    let finished = tokio::spawn(async move {
        let _arriving = arriving;
        keep(&db, &store, id, &partial).await
    });
    finished.await??;
    Ok(StatusCode::NO_CONTENT)
}

/// Moves a complete upload into place. Cancelling it at this moment waits for the lock,
/// so that the file is there to be removed.
async fn keep(db: &PgPool, store: &Store, id: Uuid, partial: &Partial) -> Result<()> {
    let mut tx = db.begin().await?;
    sqlx::query(
        "SELECT FROM files WHERE id = $1 AND NOT uploaded AND message_id IS NULL AND board_id IS NULL
             FOR UPDATE",
    )
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    store.place(id, partial).await?;
    // One that goes directly from device to device is sent before it is here, if ever.
    let sent_in: Option<Uuid> = sqlx::query_scalar(
        "UPDATE files SET uploaded = true WHERE id = $1
         RETURNING CASE WHEN sent_direct THEN conversation_id END",
    )
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    if let Some(conversation) = sent_in {
        direct::tell_uploaded(&mut tx, conversation, id).await?;
    }
    tx.commit().await?;
    Ok(())
}

/// Writes exactly `size` bytes to `path`. They have to have this checksum, if there is one.
async fn receive(path: &FilePath, body: Body, size: i64, sha256: Option<&[u8]>) -> Result<()> {
    const WRONG_SIZE: &str = "The upload is not the size that was announced.";
    let mut file = fs::File::create(path).await.map_err(disk_error)?;
    let mut body = body.into_data_stream();
    let mut left = size as usize;
    let mut sum = sha256.map(|_| Sha256::new());
    loop {
        let chunk = timeout(STALLED, body.next())
            .await
            .map_err(|_| Error::Invalid("The upload stalled.".into()))?;
        let Some(chunk) = chunk else { break };
        let chunk = chunk.map_err(|_| Error::Invalid("The upload was cut off.".into()))?;
        left = left.checked_sub(chunk.len()).ok_or(Error::Invalid(WRONG_SIZE.into()))?;
        if let Some(sum) = &mut sum {
            sum.update(&chunk);
        }
        file.write_all(&chunk).await.map_err(disk_error)?;
    }
    if left > 0 {
        return invalid(WRONG_SIZE);
    }
    if sum.is_some_and(|sum| Some(&sum.finalize()[..]) != sha256) {
        return invalid("The file changed on its way. Send it again.");
    }
    file.sync_all().await.map_err(disk_error)
}

/// Allows one upload of a file at a time, and a few for each person.
struct Arriving(Arc<Store>, Uuid);

impl Arriving {
    fn start(store: &Arc<Store>, id: Uuid, upload: Upload) -> Result<Self> {
        let mut arriving = store.arriving.lock().unwrap_or_else(|e| e.into_inner());
        if arriving.contains_key(&id) {
            return Err(Error::Conflict("That file is already being uploaded."));
        }
        if arriving.values().filter(|u| u.user_id == upload.user_id).count() >= UPLOADS_PER_PERSON {
            return Err(Error::Conflict("Wait for your other uploads to finish first."));
        }
        arriving.insert(id, upload);
        Ok(Self(Arc::clone(store), id))
    }
}

impl Drop for Arriving {
    fn drop(&mut self) {
        self.0.arriving.lock().unwrap_or_else(|e| e.into_inner()).remove(&self.1);
    }
}

/// Removes an unfinished upload, even when the app disconnects halfway.
struct Partial(PathBuf);

impl Drop for Partial {
    fn drop(&mut self) {
        // After a complete upload the file has moved, and there is nothing to remove.
        let _ = std::fs::remove_file(&self.0);
    }
}

#[derive(sqlx::FromRow)]
struct Stored {
    channel_id: Option<Uuid>,
    conversation_id: Option<Uuid>,
    shelf_of: Option<Uuid>,
    section_id: Option<Uuid>,
    world_id: Option<Uuid>,
    /// What it is called on the disk: for a GIF of the server, the id of that.
    content: Uuid,
    name: String,
    uploader_id: Uuid,
    sent: bool,
    cleared: bool,
}

/// Sends a file to anyone who can see the message, or the section or world of the shelf it is in.
pub async fn download(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    request: Request,
) -> Result<Response> {
    let mut db = app.db.acquire().await?;
    let file: Stored = sqlx::query_as(
        "SELECT channel_id, conversation_id, shelf_of, section_id, world_id, name, uploader_id,
             message_id IS NOT NULL OR board_id IS NOT NULL OR sent_direct
                 OR section_id IS NOT NULL OR is_save AS sent,
             coalesce(gif_id, id) AS content, clearing_id IS NOT NULL AS cleared
         FROM files WHERE id = $1 AND (uploaded OR gone_at IS NOT NULL) AND in_backup IS NULL",
    )
    .bind(id)
    .fetch_one(&mut *db)
    .await?;
    if !file.sent && file.uploader_id != caller.user_id {
        return Err(Error::NotFound);
    }
    if let Some(channel_id) = file.channel_id {
        access::for_channel(&mut db, channel_id, caller.user_id).await?;
    }
    if let Some(id) = file.conversation_id
        && !direct::may_load(&mut db, caller, id).await?
    {
        return Err(Error::NotFound);
    }
    if let Some(server_id) = file.shelf_of {
        let access = Access::load(&mut db, server_id, caller.user_id).await?;
        if let Some(section_id) = file.section_id
            && !shelf::may_load(&mut db, &access, id, section_id).await?
        {
            return Err(Error::NotFound);
        }
        if let Some(world_id) = file.world_id {
            shelf::require_world(&mut db, &access, world_id).await?;
        }
    }
    drop(db);
    if file.cleared {
        // Older apps show these words in place of the file.
        return Err(Error::Gone("This file was cleared to save space."));
    }
    serve(&app, file.content, &file.name, request).await
}

/// Sends what is on the disk under this id, to be saved as `name`. Whether the person may have it
/// has to be checked already.
pub async fn serve(app: &App, id: Uuid, name: &str, request: Request) -> Result<Response> {
    let store = store(app)?;
    let name = if name.is_empty() { id.to_string() } else { name.to_owned() };

    // Handles requests for part of a file, so that a download can resume.
    let served = ServeFile::new(store.path(id)).try_call(request).await;
    let mut response = served
        .map_err(|error| {
            if error.kind() != std::io::ErrorKind::NotFound {
                return disk_error(error);
            }
            // A GIF that was removed since, or a restored backup whose files and database do
            // not match.
            tracing::warn!(%id, "a shared file is missing from the disk");
            Error::Gone("The server no longer has this file.")
        })?
        .into_response();
    let headers = response.headers_mut();
    only_save(headers);
    let disposition = format!("attachment; filename*=UTF-8''{}", percent_encode(&name));
    headers.insert(
        CONTENT_DISPOSITION,
        HeaderValue::from_str(&disposition).map_err(|e| Error::Internal(e.to_string()))?,
    );
    Ok(response)
}

/// For contents that a stranger chose: a browser must save them and never open them as a
/// page from this server.
pub fn only_save(headers: &mut HeaderMap) {
    for (name, value) in [
        (CONTENT_TYPE, "application/octet-stream"),
        (X_CONTENT_TYPE_OPTIONS, "nosniff"),
        (CONTENT_SECURITY_POLICY, "default-src 'none'; sandbox"),
        (CONTENT_DISPOSITION, "attachment"),
    ] {
        headers.insert(name, HeaderValue::from_static(value));
    }
}

/// Makes `remove_deleted` look at once.
pub fn wake_remover(app: &App) {
    if let Some(store) = &app.files {
        store.removed.notify_one();
    }
}

/// The same from a command, which can't wake the server. Otherwise a file would stay out of place
/// until the regular check, and a backup would miss it.
pub async fn remove_deleted_now(app: &App) -> Result<()> {
    match &app.files {
        Some(store) => remove_deleted_once(&app.db, store).await,
        None => Ok(()),
    }
}

/// Cancels a file that has not been sent. Deleting a message removes the files in it. This
/// server can't tell which private message is gone, so there the app deletes its files.
pub async fn cancel(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let store = store(&app)?;
    let cancelled = sqlx::query(
        "DELETE FROM files
         WHERE id = $1 AND uploader_id = $2 AND message_id IS NULL AND board_id IS NULL
             AND section_id IS NULL AND NOT is_save AND in_backup IS NULL",
    )
    .bind(id)
    .bind(caller.user_id)
    .execute(&app.db)
    .await?;
    if cancelled.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    store.removed.notify_one();
    Ok(StatusCode::NO_CONTENT)
}

/// Puts files into a message, in the order given.
pub async fn attach(
    db: &mut PgConnection,
    ids: &[Uuid],
    message_id: Uuid,
    channel_id: Uuid,
    author_id: Uuid,
) -> Result<()> {
    let attached = sqlx::query(
        "UPDATE files SET message_id = $2, position = array_position($1, id)
         WHERE id = ANY($1) AND channel_id = $3 AND uploader_id = $4
             AND uploaded AND message_id IS NULL AND board_id IS NULL",
    )
    .bind(ids)
    .bind(message_id)
    .bind(channel_id)
    .bind(author_id)
    .execute(db)
    .await?;
    if attached.rows_affected() != ids.len() as u64 {
        return invalid("One of the files is not ready, or was already sent.");
    }
    Ok(())
}

const LARGEST_BACKGROUND: i64 = 10_000_000;
const NOT_FOR_A_BOARD: &str = "That file is not ready, or was already used.";

/// Refuses anything but a picture of the right size that this person has uploaded.
pub async fn require_board_picture(app: &App, id: Uuid, uploader_id: Uuid) -> Result<()> {
    let size: Option<i64> = sqlx::query_scalar(
        "SELECT size FROM files WHERE id = $1 AND uploader_id = $2 AND uploaded
             AND channel_id IS NOT NULL AND gif_id IS NULL",
    )
    .bind(id)
    .bind(uploader_id)
    .fetch_optional(&app.db)
    .await?;
    let Some(size) = size else {
        return invalid(NOT_FOR_A_BOARD);
    };
    text::at_most("The size of the picture in bytes", size, LARGEST_BACKGROUND)?;
    let mut start = Vec::new();
    let file = fs::File::open(store(app)?.path(id)).await.map_err(disk_error)?;
    file.take(12).read_to_end(&mut start).await.map_err(disk_error)?;
    if !is_picture(&start) {
        return invalid("The picture has to be a PNG, JPEG or WebP file.");
    }
    Ok(())
}

/// Puts a picture from [`require_board_picture`] under a whiteboard. After that it counts as
/// sent.
pub async fn put_under_board(
    db: &mut PgConnection,
    id: Uuid,
    channel_id: Uuid,
    uploader_id: Uuid,
    board_id: Uuid,
) -> Result<()> {
    let put = sqlx::query(
        "UPDATE files SET board_id = $4 WHERE id = $1 AND channel_id = $2 AND uploader_id = $3
             AND uploaded AND message_id IS NULL AND board_id IS NULL AND gif_id IS NULL",
    )
    .bind(id)
    .bind(channel_id)
    .bind(uploader_id)
    .bind(board_id)
    .execute(db)
    .await?;
    if put.rows_affected() == 0 {
        return invalid(NOT_FOR_A_BOARD);
    }
    Ok(())
}

/// Puts new files into a section of the shelf. Those that it had before can stay or come back,
/// also when someone else uploaded them.
pub async fn attach_to_section(
    db: &mut PgConnection,
    ids: &[Uuid],
    section_id: Uuid,
    server_id: Uuid,
    caller: Caller,
) -> Result<()> {
    // Also touches those that are in it already, so that the clean-up leaves them alone.
    let attached = sqlx::query(
        "UPDATE files SET section_id = $2
         WHERE id = ANY($1) AND shelf_of = $3 AND uploaded AND world_id IS NULL
             AND (section_id = $2 OR section_id IS NULL AND uploader_id = $4)",
    )
    .bind(ids)
    .bind(section_id)
    .bind(server_id)
    .bind(caller.user_id)
    .execute(db)
    .await?;
    if attached.rows_affected() != ids.len() as u64 {
        return invalid("One of the files is not ready, or belongs somewhere else.");
    }
    Ok(())
}

/// Opens a save that this person has sent for a world, to look at it before `put_in_world`. It
/// never changes, but can be cancelled meanwhile.
pub async fn open_save(
    app: &App,
    id: Uuid,
    world_id: Uuid,
    uploader_id: Uuid,
) -> Result<std::fs::File> {
    let is_there: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM files WHERE id = $1 AND world_id = $2 AND uploader_id = $3
             AND uploaded AND NOT is_save)",
    )
    .bind(id)
    .bind(world_id)
    .bind(uploader_id)
    .fetch_one(&app.db)
    .await?;
    if !is_there {
        return invalid(NOT_A_SAVE);
    }
    let file = fs::File::open(store(app)?.path(id)).await;
    Ok(file.map_err(disk_error)?.into_std().await)
}

const NOT_A_SAVE: &str = "That save is not ready, or was already used.";

/// From then on, whoever sees the world can load it, and it stays until it is deleted.
pub async fn put_in_world(
    db: &mut PgConnection,
    id: Uuid,
    world_id: Uuid,
    uploader_id: Uuid,
) -> Result<()> {
    let put = sqlx::query(
        "UPDATE files SET is_save = true
         WHERE id = $1 AND world_id = $2 AND uploader_id = $3 AND uploaded AND NOT is_save",
    )
    .bind(id)
    .bind(world_id)
    .bind(uploader_id)
    .execute(db)
    .await?;
    if put.rows_affected() == 0 { invalid(NOT_A_SAVE) } else { Ok(()) }
}

/// From its first 12 bytes. Only apps read the rest.
fn is_picture(start: &[u8]) -> bool {
    start.starts_with(b"\x89PNG\r\n\x1a\n")
        || start.starts_with(b"\xff\xd8\xff")
        || start.starts_with(b"RIFF") && start.ends_with(b"WEBP")
}

/// Removes files from disk when their message, channel or server is deleted, or a week after they
/// were cleared. Those that a report keeps are moved out of the way instead. Runs for ever.
pub async fn remove_deleted(db: PgPool, store: Arc<Store>) {
    loop {
        if let Err(error) = remove_deleted_once(&db, &store).await {
            tracing::warn!(?error, "could not remove deleted files");
        }
        // The regular check catches anything deleted without a wake.
        let _ = timeout(Duration::from_secs(300), store.removed.notified()).await;
    }
}

async fn remove_deleted_once(db: &PgPool, store: &Store) -> Result<()> {
    loop {
        // Locked until the files are dealt with, so that a report that ends or a message that is
        // shown again at this moment has to wait.
        let mut tx = db.begin().await?;
        let ids: Vec<Uuid> = sqlx::query_scalar(
            "SELECT id FROM removed_files ORDER BY id LIMIT 500 FOR UPDATE SKIP LOCKED",
        )
        .fetch_all(&mut *tx)
        .await?;
        if ids.is_empty() {
            return Ok(());
        }
        // Looked up after locking, or it could be out of date.
        let kept: HashSet<Uuid> = sqlx::query_scalar(
            "SELECT DISTINCT file_id FROM report_files WHERE file_id = ANY($1) AND kept",
        )
        .bind(&ids)
        .fetch_all(&mut *tx)
        .await?
        .into_iter()
        .collect();
        for id in &ids {
            if kept.contains(id) {
                move_if_there(&store.path(*id), &store.kept(*id)).await.map_err(disk_error)?;
                continue;
            }
            for path in [store.path(*id), store.kept(*id)] {
                match remove(&path).await {
                    Err(e) if e.kind() != std::io::ErrorKind::NotFound => {
                        return Err(disk_error(e));
                    }
                    _ => {}
                }
            }
        }
        // Only now, so that a crash in between tries again.
        sqlx::query("DELETE FROM removed_files WHERE id = ANY($1)")
            .bind(&ids)
            .execute(&mut *tx)
            .await?;
        tx.commit().await?;
    }
}

/// Does nothing if there is no such file, for example because it was moved before.
async fn move_if_there(from: &FilePath, to: &FilePath) -> std::io::Result<()> {
    if let Some(folder) = to.parent() {
        private_folder(folder).await?;
    }
    match fs::rename(from, to).await {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
        other => other,
    }
}

/// Empties the file first. Otherwise a slow download would hold on to its space.
async fn remove(path: &FilePath) -> std::io::Result<()> {
    fs::OpenOptions::new().write(true).open(path).await?.set_len(0).await?;
    fs::remove_file(path).await
}

fn disk_error(error: std::io::Error) -> Error {
    Error::Internal(format!("file storage: {error}"))
}

/// Refuses names that could point outside the folder where someone saves the file.
pub fn file_name(name: &str) -> Result<String> {
    let name = text::name("The file name", name, 200)?;
    if name.contains(['/', '\\']) || name.chars().all(|c| c == '.') {
        return invalid("That file name is not allowed.");
    }
    Ok(name)
}

fn percent_encode(name: &str) -> String {
    name.bytes().fold(String::new(), |mut out, byte| {
        if byte.is_ascii_alphanumeric() || b"-._~".contains(&byte) {
            out.push(byte.into());
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
        out
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn file_names_cannot_leave_their_folder() {
        assert_eq!(file_name("Größe v2.tar.gz").unwrap(), "Größe v2.tar.gz");
        for bad in ["", ".", "..", "../x", "a/b", "a\\b", "a\nb"] {
            assert!(file_name(bad).is_err(), "{bad:?}");
        }
        assert_eq!(percent_encode("é \"x\".md"), "%C3%A9%20%22x%22.md");
    }

    /// `remove_deleted_once` can move a file at any moment, also between two looks for it.
    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn a_kept_file_opens_while_it_is_moved() {
        let dir = std::env::temp_dir().join(format!("null9-test-{}", Uuid::new_v4()));
        let store = Arc::new(Store::new(FileConfig {
            dir: dir.clone(),
            max_file_bytes: 1,
            max_total_bytes: 1,
            max_person_bytes: 1,
        }));
        store.prepare().await.unwrap();
        for round in 0..3000 {
            let id = Uuid::new_v4();
            private_folder(store.path(id).parent().unwrap()).await.unwrap();
            fs::write(store.path(id), "x").await.unwrap();
            let moving = store.clone();
            let moved = tokio::spawn(async move {
                move_if_there(&moving.path(id), &moving.kept(id)).await.unwrap();
            });
            let opened = store.open_kept(id, id).await;
            assert!(opened.is_ok(), "round {round}: {opened:?}");
            moved.await.unwrap();
        }
        fs::remove_dir_all(dir).await.unwrap();
    }

    /// The upload that lost a race must not touch what the other one stored. Checked here
    /// because over HTTP it depends on timing.
    #[sqlx::test]
    async fn a_confirmed_upload_cannot_be_replaced(db: PgPool) {
        let dir = std::env::temp_dir().join(format!("null9-test-{}", Uuid::new_v4()));
        let limit = 100;
        let store = Store::new(FileConfig {
            dir: dir.clone(),
            max_file_bytes: limit,
            max_total_bytes: limit,
            max_person_bytes: limit,
        });
        store.prepare().await.unwrap();
        let id = Uuid::now_v7();
        sqlx::raw_sql(
            "INSERT INTO users (id, username, display_name, password_hash)
                 VALUES (gen_random_uuid(), 'ann', 'ann', '');
             INSERT INTO servers (id, name, owner_id) SELECT gen_random_uuid(), 'x', id FROM users;
             INSERT INTO channels (id, server_id, name, topic, position, kind)
                 SELECT gen_random_uuid(), id, 'x', '', 0, 'text' FROM servers;",
        )
        .execute(&db)
        .await
        .unwrap();
        sqlx::query(
            "INSERT INTO files (id, channel_id, uploader_id, name, size)
             SELECT $1, c.id, u.id, 'x', 5 FROM channels c, users u",
        )
        .bind(id)
        .execute(&db)
        .await
        .unwrap();

        let upload = async |contents: &str| {
            let partial = Partial(store.partial().join(id.to_string()));
            fs::write(&partial.0, contents).await.unwrap();
            keep(&db, &store, id, &partial).await
        };
        upload("first").await.unwrap();
        assert!(matches!(upload("other").await, Err(Error::NotFound)));
        assert_eq!(fs::read(store.path(id)).await.unwrap(), b"first");
        fs::remove_dir_all(dir).await.unwrap();
    }
}
