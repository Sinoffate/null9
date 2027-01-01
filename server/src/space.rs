//! What takes up space on the disk, and clearing old large files.
//!
//! A cleared file can be brought back for a week. Its message stays and says what happened.
//! Whoever may delete messages in a channel sees its files here. The host sees totals only.
//!
//! Nobody can tell a stolen moderator's account from its owner. So clearing follows rank, and one
//! account can only clear so many files in a day.
//!
//! Files in a talk of a game club that is closed for the person count as not there.
//!
//! Pictures on the photo wall stay, because someone chose them. A GIF of the server takes no space
//! of its own, so it is left out everywhere.
//!
//! None of this says that a report keeps a copy of a file. Only the host's total counts it.

use std::collections::{BTreeSet, HashSet};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    accounts,
    auth::Caller,
    error::{Error, Result, invalid},
    events,
    extract::{Json, Path},
    file_versions::put_in_at,
    log::Entry,
    permissions::Permissions,
    shared::{file_kind, not_closed},
    text,
};

type State = axum::extract::State<App>;

/// How many files one list has, and one clearing can take.
const MOST: usize = 500;

/// How many files one account can clear in a day, on one server. Bringing them back does not give
/// any of it back.
const PER_DAY: i64 = 5_000;

/// The oldest age that a list can ask for, in days. The database has no dates for much more.
const OLDEST: i32 = 36_500;

/// How long cleared files can be brought back.
macro_rules! back_for {
    () => {
        "interval '7 days'"
    };
}

#[derive(Default, Serialize, sqlx::FromRow)]
pub struct Total {
    files: i64,
    size: i64,
}

#[derive(Serialize)]
pub struct Space {
    #[serde(flatten)]
    total: Total,
    /// The largest first, in each of the three.
    channels: Vec<InChannel>,
    people: Vec<OfPerson>,
    kinds: Vec<OfKind>,
    /// What can still be brought back, the newest first.
    cleared: Vec<Cleared>,
}

#[derive(Serialize, sqlx::FromRow)]
struct InChannel {
    channel_id: Uuid,
    #[serde(flatten)]
    #[sqlx(flatten)]
    total: Total,
}

#[derive(Serialize, sqlx::FromRow)]
struct OfPerson {
    user_id: Uuid,
    username: String,
    name: String,
    #[serde(flatten)]
    #[sqlx(flatten)]
    total: Total,
}

#[derive(Serialize, sqlx::FromRow)]
struct OfKind {
    kind: String,
    #[serde(flatten)]
    #[sqlx(flatten)]
    total: Total,
}

#[derive(Serialize, sqlx::FromRow)]
struct Cleared {
    id: Uuid,
    /// The nil id if they deleted their account.
    cleared_by: Uuid,
    cleared_by_name: String,
    #[serde(with = "time::serde::rfc3339")]
    cleared_at: OffsetDateTime,
    /// Until then the files can come back.
    #[serde(with = "time::serde::rfc3339")]
    until: OffsetDateTime,
    #[serde(flatten)]
    #[sqlx(flatten)]
    total: Total,
}

/// The channels whose files this person may see and clear here.
async fn channels(db: &mut PgConnection, access: &Access) -> Result<Vec<Uuid>> {
    let mut ids = access.visible_channels(db).await?;
    ids.retain(|id| access.channel(*id).contains(Permissions::MANAGE_MESSAGES));
    if ids.is_empty() {
        return Err(Error::Forbidden("You do not have permission to do that."));
    }
    Ok(ids)
}

/// Whose files may go in which channel: for each pair, the channel in the first list and the person
/// in the second. Their own, and those of people who rank below the caller there. Whoever left
/// ranks like someone without roles. With `files`, only looks at whom these are from.
async fn clearable(
    db: &mut PgConnection,
    access: &Access,
    channels: &[Uuid],
    files: Option<&[Uuid]>,
) -> Result<(Vec<Uuid>, Vec<Uuid>)> {
    let mut pairs: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT DISTINCT channel_id, uploader_id FROM files
         WHERE channel_id = ANY($1) AND ($2::uuid[] IS NULL OR id = ANY($2))",
    )
    .bind(channels)
    .bind(files)
    .fetch_all(&mut *db)
    .await?;
    let people: BTreeSet<Uuid> = pairs.iter().map(|(_, person)| *person).collect();
    let people: Vec<Uuid> = people.into_iter().collect();
    let members = Access::find_all(db, access.server_id, &people).await?;
    pairs.retain(|(channel, person)| {
        *person == access.user_id
            || match members.get(person) {
                Some(member) => access.is_above_in(*channel, member),
                None => access.rank_in(*channel) > 0,
            }
    });
    Ok(pairs.into_iter().unzip())
}

/// Which of these people's clearings the caller may see and undo: their own, and those of people
/// below them in the server. Whoever left ranks like someone without roles.
async fn undoable(db: &mut PgConnection, access: &Access, by: &[Uuid]) -> Result<Vec<Uuid>> {
    let members = Access::find_all(db, access.server_id, by).await?;
    let may = |person: &Uuid| {
        *person == access.user_id
            || members.get(person).map_or(access.require_above(0).is_ok(), |member| {
                !member.is_owner && access.require_above(member.highest_role).is_ok()
            })
    };
    Ok(by.iter().copied().filter(may).collect())
}

/// Checks that this account may clear this many more files today. Lock the server first.
async fn require_allowance(db: &mut PgConnection, access: &Access, files: usize) -> Result<()> {
    let recent: i64 = sqlx::query_scalar(
        "SELECT coalesce(sum(files), 0) FROM clearings
         WHERE cleared_by = $1 AND server_id = $2 AND cleared_at > now() - interval '1 day'",
    )
    .bind(access.user_id)
    .bind(access.server_id)
    .fetch_one(db)
    .await?;
    if recent + files as i64 > PER_DAY {
        // With a code of its own, because apps send again by themselves after `too_many_requests`.
        return Err(Error::Refused(
            StatusCode::TOO_MANY_REQUESTS,
            "clearing_limit",
            "One person can clear 5,000 files in a day. Try again tomorrow, or with fewer files.",
        ));
    }
    Ok(())
}

/// What counts for the person `$2`: files `f` in the channels `$1`, but none from a talk of a game
/// club that is closed for them.
macro_rules! counted {
    () => {
        concat!(
            "JOIN messages m ON m.id = f.message_id
             WHERE f.channel_id = ANY($1) AND f.clearing_id IS NULL AND f.gif_id IS NULL AND",
            not_closed!(2)
        )
    };
}

/// Selects how many files `f` there are, and how large they are together.
macro_rules! select_totals {
    ($what:literal, $rest:expr) => {
        concat!(
            "SELECT ",
            $what,
            " count(*) AS files, coalesce(sum(f.size), 0)::bigint AS size
             FROM files f ",
            $rest
        )
    };
    ($what:literal) => {
        select_totals!($what, concat!(counted!(), " GROUP BY 1 ORDER BY size DESC, 1"))
    };
}

/// What takes up space in the channels where the person may delete messages.
pub async fn show(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Space>> {
    app.limits.search(caller.user_id)?;
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, id, caller.user_id).await?;
    let ids = channels(&mut db, &access).await?;
    let channels: Vec<InChannel> = sqlx::query_as(select_totals!("f.channel_id,"))
        .bind(&ids)
        .bind(caller.user_id)
        .fetch_all(&mut *db)
        .await?;
    let people = sqlx::query_as(select_totals!(
        "u.id AS user_id, u.username, u.display_name AS name,",
        concat!(
            "JOIN users u ON u.id = f.uploader_id ",
            counted!(),
            " GROUP BY u.id ORDER BY size DESC, lower(u.display_name), u.id"
        )
    ))
    .bind(&ids)
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    let kinds = sqlx::query_as(concat!(
        "SELECT ",
        file_kind!(),
        " AS kind, count(*) AS files, sum(f.size)::bigint AS size
         FROM files f ",
        counted!(),
        " GROUP BY 1 ORDER BY size DESC, 1"
    ))
    .bind(&ids)
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    let mut cleared: Vec<Cleared> = sqlx::query_as(concat!(
        "SELECT c.id, coalesce(c.cleared_by, '00000000-0000-0000-0000-000000000000') AS cleared_by,
             coalesce(u.display_name, 'Deleted account') AS cleared_by_name,
             c.cleared_at, c.cleared_at + ",
        back_for!(),
        " AS until, count(*) AS files, sum(f.size)::bigint AS size
         FROM clearings c JOIN files f ON f.clearing_id = c.id
         LEFT JOIN users u ON u.id = c.cleared_by
         WHERE c.server_id = $2 AND c.cleared_at > now() - ",
        back_for!(),
        " AND f.channel_id = ANY($1) AND f.gone_at IS NULL
         GROUP BY c.id, u.display_name ORDER BY c.id DESC"
    ))
    .bind(&ids)
    .bind(id)
    .fetch_all(&mut *db)
    .await?;
    let by: Vec<Uuid> = cleared.iter().map(|clearing| clearing.cleared_by).collect();
    let by = undoable(&mut db, &access, &by).await?;
    cleared.retain(|clearing| by.contains(&clearing.cleared_by));
    let total = channels.iter().fold(Total::default(), |all, channel| Total {
        files: all.files + channel.total.files,
        size: all.size + channel.total.size,
    });
    Ok(Json(Space { total, channels, people, kinds, cleared }))
}

#[derive(Deserialize)]
pub struct Wanted {
    /// In bytes.
    larger_than: i64,
    /// In days.
    older_than: i32,
    /// Only in this channel.
    channel_id: Option<Uuid>,
}

#[derive(Serialize)]
pub struct Found {
    /// Versions that a newer one replaced, and then the rest. The largest of each first.
    files: Vec<OldFile>,
    /// Whether there are more. Clear these, and ask again.
    has_more: bool,
}

#[derive(Serialize, sqlx::FromRow)]
struct OldFile {
    id: Uuid,
    name: String,
    size: i64,
    channel_id: Uuid,
    message_id: Uuid,
    author_id: Uuid,
    author_name: String,
    #[serde(with = "time::serde::rfc3339")]
    sent_at: OffsetDateTime,
    pinned: bool,
    /// Only from the second version on.
    #[serde(skip_serializing_if = "Option::is_none")]
    version: Option<i32>,
    /// The message shows a newer version.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    replaced: bool,
}

/// The large old files that the person could clear.
pub async fn find(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(wanted): Json<Wanted>,
) -> Result<Json<Found>> {
    if wanted.larger_than < 0 || wanted.older_than < 0 {
        return invalid("The size and the age can't be less than nothing.");
    }
    if wanted.older_than > OLDEST {
        return invalid("The age can be 36,500 days at most.");
    }
    app.limits.search(caller.user_id)?;
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, id, caller.user_id).await?;
    let mut ids = channels(&mut db, &access).await?;
    if let Some(channel_id) = wanted.channel_id {
        if !ids.contains(&channel_id) {
            return Err(Error::NotFound);
        }
        ids = vec![channel_id];
    }
    let (places, people) = clearable(&mut db, &access, &ids, None).await?;
    let mut files: Vec<OldFile> = sqlx::query_as(concat!(
        "SELECT f.id, f.name, f.size, f.channel_id, f.message_id, u.id AS author_id,
             u.display_name AS author_name, ",
        put_in_at!(),
        " AS sent_at, f.version, f.replaced_at IS NOT NULL AS replaced,
             EXISTS (SELECT FROM pins p WHERE p.message_id = m.id) AS pinned
         FROM files f JOIN messages m ON m.id = f.message_id JOIN users u ON u.id = f.uploader_id
         WHERE (f.channel_id, f.uploader_id) IN (SELECT * FROM unnest($1::uuid[], $5::uuid[]))
             AND f.clearing_id IS NULL AND f.gif_id IS NULL AND f.size > $2
             AND NOT EXISTS (SELECT FROM wall w WHERE w.file_id = f.id AND w.put_at IS NOT NULL)
             AND ",
        put_in_at!(),
        " < now() - make_interval(days => $3) AND",
        not_closed!(6),
        "ORDER BY f.replaced_at IS NULL, f.size DESC, f.id LIMIT $4"
    ))
    .bind(&places)
    .bind(wanted.larger_than)
    .bind(wanted.older_than)
    .bind(MOST as i64 + 1)
    .bind(&people)
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    let has_more = files.len() > MOST;
    files.truncate(MOST);
    Ok(Json(Found { files, has_more }))
}

/// Every file by its id, so that nothing goes that the person did not see in the list.
#[derive(Deserialize)]
pub struct Clear {
    file_ids: Vec<Uuid>,
    /// Those of them that go even though their message is pinned.
    #[serde(default)]
    pinned_file_ids: Vec<Uuid>,
}

#[derive(Serialize)]
pub struct Done {
    /// To bring them back. Empty if there was nothing left to clear.
    id: Option<Uuid>,
    #[serde(flatten)]
    total: Total,
}

/// A file that changed: its message, the channel of that, and its size.
type Changed = (Uuid, Uuid, i64);

/// Tells apps about the messages of these files, and adds them up for the log.
async fn announce(db: &mut PgConnection, server_id: Uuid, changed: &[Changed]) -> Result<Total> {
    let messages: HashSet<(Uuid, Uuid)> =
        changed.iter().map(|&(message, channel, _)| (channel, message)).collect();
    events::emit_messages_updated(db, server_id, messages).await?;
    let size = changed.iter().map(|(.., size)| size).sum();
    Ok(Total { files: changed.len() as i64, size })
}

fn entry(action: &'static str, total: &Total) -> Entry {
    Entry::new(action).detail("files", total.files).detail("size", total.size)
}

/// Clears files. Leaves out any that were deleted, pinned, cleared or put on the wall meanwhile,
/// those of people whom the caller does not rank above, and those in talks that are closed for them.
pub async fn clear(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Clear>,
) -> Result<Json<Done>> {
    text::at_most("The number of files", body.file_ids.len(), MOST)?;
    text::at_most("The number of pinned files", body.pinned_file_ids.len(), MOST)?;
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (access, channels) = lock(&mut tx, server_id, caller).await?;
    let (places, people) = clearable(&mut tx, &access, &channels, Some(&body.file_ids)).await?;
    let id = Uuid::now_v7();
    let changed: Vec<Changed> = sqlx::query_as(concat!(
        "UPDATE files f SET clearing_id = $1, cleared_at = now() FROM messages m
         WHERE f.id = ANY($2) AND m.id = f.message_id
             AND (f.channel_id, f.uploader_id) IN (SELECT * FROM unnest($3::uuid[], $5::uuid[]))
             AND f.clearing_id IS NULL AND f.gif_id IS NULL
             AND NOT EXISTS (SELECT FROM wall w WHERE w.file_id = f.id AND w.put_at IS NOT NULL)
             AND (f.id = ANY($4) OR NOT EXISTS (SELECT FROM pins p WHERE p.message_id = m.id))
             AND",
        not_closed!(6),
        "RETURNING f.message_id, f.channel_id, f.size"
    ))
    .bind(id)
    .bind(&body.file_ids)
    .bind(&places)
    .bind(&body.pinned_file_ids)
    .bind(&people)
    .bind(caller.user_id)
    .fetch_all(&mut *tx)
    .await?;
    if changed.is_empty() {
        return Ok(Json(Done { id: None, total: Total::default() }));
    }
    require_allowance(&mut tx, &access, changed.len()).await?;
    sqlx::query("INSERT INTO clearings (id, server_id, cleared_by, files) VALUES ($1, $2, $3, $4)")
        .bind(id)
        .bind(server_id)
        .bind(caller.user_id)
        .bind(changed.len() as i32)
        .execute(&mut *tx)
        .await?;
    let total = announce(&mut tx, server_id, &changed).await?;
    entry("files_cleared", &total).add(&mut tx, &access).await?;
    tx.commit().await?;
    Ok(Json(Done { id: Some(id), total }))
}

/// Brings back what one clearing took, in the channels where the person may delete messages. Nobody
/// undoes what someone who ranks above them did.
pub async fn bring_back(
    app: State,
    caller: Caller,
    Path((server_id, id)): Path<(Uuid, Uuid)>,
) -> Result<Json<Total>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (access, channels) = lock(&mut tx, server_id, caller).await?;
    let by: Option<Uuid> = sqlx::query_scalar(
        "SELECT coalesce(cleared_by, '00000000-0000-0000-0000-000000000000')
         FROM clearings WHERE id = $1 AND server_id = $2",
    )
    .bind(id)
    .bind(server_id)
    .fetch_optional(&mut *tx)
    .await?;
    // The same answer for one that they may not undo, as it is not on their list either.
    if undoable(&mut tx, &access, by.as_slice()).await?.is_empty() {
        return Err(Error::Gone("These files can't be brought back any more."));
    }
    let changed: Vec<Changed> = sqlx::query_as(
        "UPDATE files SET clearing_id = NULL, cleared_at = NULL
         WHERE clearing_id = $1 AND gone_at IS NULL AND channel_id = ANY($2)
             AND message_id IS NOT NULL
         RETURNING message_id, channel_id, size",
    )
    .bind(id)
    .bind(&channels)
    .fetch_all(&mut *tx)
    .await?;
    if changed.is_empty() {
        return Err(Error::Gone("These files can't be brought back any more."));
    }
    let total = announce(&mut tx, server_id, &changed).await?;
    entry("files_brought_back", &total).add(&mut tx, &access).await?;
    tx.commit().await?;
    Ok(Json(total))
}

/// Nothing in the server changes from here on until the transaction ends, also no pin.
async fn lock(
    db: &mut PgConnection,
    server_id: Uuid,
    caller: Caller,
) -> Result<(Access, Vec<Uuid>)> {
    // Checked before the lock as well, so that outsiders cannot make members wait.
    Access::load(db, server_id, caller.user_id).await?;
    events::lock_server(db, server_id).await?;
    let access = Access::load(db, server_id, caller.user_id).await?;
    let channels = channels(db, &access).await?;
    Ok((access, channels))
}

/// What the host sees: totals, and never a name of a file, channel or person.
#[derive(Serialize)]
pub struct OnMachine {
    /// Everything that shared files take on the disk. This can be more than the rest together.
    size: i64,
    /// The most they may take.
    most: i64,
    /// The largest first.
    servers: Vec<OfServer>,
    /// Files in private messages, and the locked backups of these.
    private: Total,
    cleared: ClearedHere,
}

#[derive(Serialize, sqlx::FromRow)]
struct OfServer {
    server_id: Uuid,
    name: String,
    #[serde(flatten)]
    #[sqlx(flatten)]
    total: Total,
}

#[derive(Serialize, sqlx::FromRow)]
struct ClearedHere {
    #[serde(flatten)]
    #[sqlx(flatten)]
    total: Total,
    /// On how many servers.
    servers: i64,
    /// The newest one. Send it to free all of these, and none that came later.
    up_to: Option<Uuid>,
}

pub async fn on_machine(app: State, caller: Caller) -> Result<Json<OnMachine>> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    app.limits.search(caller.user_id)?;
    let Some(store) = &app.files else {
        return Err(Error::Unavailable("File sharing is not set up on this server."));
    };
    let mut db = app.db.acquire().await?;
    let servers = sqlx::query_as(
        "SELECT s.id AS server_id, s.name, count(*) AS files, sum(f.size)::bigint AS size
         FROM files f LEFT JOIN channels c ON c.id = f.channel_id
         JOIN servers s ON s.id = coalesce(c.server_id, f.shelf_of)
         WHERE f.clearing_id IS NULL AND f.gif_id IS NULL
         GROUP BY s.id ORDER BY size DESC, s.id",
    )
    .fetch_all(&mut *db)
    .await?;
    let private =
        sqlx::query_as(select_totals!("", "WHERE f.channel_id IS NULL AND f.shelf_of IS NULL"))
            .fetch_one(&mut *db)
            .await?;
    let cleared = sqlx::query_as(select_totals!(
        "count(DISTINCT c.server_id) AS servers,
             (array_agg(f.clearing_id ORDER BY f.clearing_id DESC))[1] AS up_to,",
        "JOIN channels c ON c.id = f.channel_id
         WHERE f.clearing_id IS NOT NULL AND f.gone_at IS NULL"
    ))
    .fetch_one(&mut *db)
    .await?;
    let size = crate::files::used(&mut db).await?;
    let most = store.config.max_total_bytes;
    Ok(Json(OnMachine { size, most, servers, private, cleared }))
}

#[derive(Deserialize)]
pub struct Free {
    up_to: Uuid,
}

/// Ends the week early for everything that was cleared up to then, on every server. For a disk
/// that is nearly full.
pub async fn free(app: State, caller: Caller, Json(body): Json<Free>) -> Result<Json<Total>> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let freed: Vec<(Uuid, i64, i64)> = sqlx::query_as(
        "WITH gone AS (
             UPDATE files SET gone_at = now(), uploaded = false
             WHERE clearing_id <= $1 AND gone_at IS NULL RETURNING id, channel_id, size),
         words AS (DELETE FROM picture_words WHERE file_id IN (SELECT id FROM gone)),
         noted AS (INSERT INTO removed_files SELECT id FROM gone ON CONFLICT DO NOTHING)
         SELECT c.server_id, count(*), sum(size)::bigint
         FROM gone JOIN channels c ON c.id = channel_id GROUP BY 1 ORDER BY 1",
    )
    .bind(body.up_to)
    .fetch_all(&mut *tx)
    .await?;
    let mut all = Total::default();
    for (server_id, files, size) in freed {
        // The host may not be a member, so the log does not name them.
        let total = Total { files, size };
        entry("cleared_files_freed", &total).add_by(&mut tx, server_id, None).await?;
        all = Total { files: all.files + files, size: all.size + size };
    }
    tx.commit().await?;
    app.wake_file_removal();
    Ok(Json(all))
}

/// Ends the week of cleared files, in steps. `files::remove_deleted` then takes them off the
/// disk, or keeps them for a report.
pub const CLEAN_UP: [&str; 2] = [
    concat!(
        "WITH gone AS (
             UPDATE files SET gone_at = now(), uploaded = false WHERE id = ANY(ARRAY(
                 SELECT id FROM files WHERE clearing_id IS NOT NULL AND gone_at IS NULL
                     AND cleared_at < now() - ",
        back_for!(),
        " LIMIT 5000)) RETURNING id),
         words AS (DELETE FROM picture_words WHERE file_id IN (SELECT id FROM gone))
         INSERT INTO removed_files SELECT id FROM gone ON CONFLICT DO NOTHING"
    ),
    concat!(
        "DELETE FROM clearings WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM clearings WHERE cleared_at < now() - ",
        back_for!(),
        " LIMIT 5000))"
    ),
];
