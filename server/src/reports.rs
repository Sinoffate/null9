//! Lets people report a message, a file or a person. Moderators work through the reports in
//! `handling`. The most serious ones, and those about the owner, go only to whoever runs the
//! machine, who reads them with the commands in `host`.
//!
//! Three rules hold everywhere:
//! - Nobody learns who reported something, except the host.
//! - `readable` alone decides which reports someone may know about. Everyone else gets the same
//!   answer as if the report did not exist.
//! - The words of a report never reach the log, a notification or the server's own output.

pub(crate) mod handling;
pub mod host;

use axum::http::StatusCode;
use rand::seq::IndexedRandom;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    config::FileConfig,
    copies,
    error::{Error, Result, invalid, is_duplicate},
    events::{self, Personal},
    extract::{Json, Path, Query},
    files, messages, overrides,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

const WORDS_CHARS: usize = 1_000;
const WORDS_LINES: usize = 20;
/// Private messages that one report can hold, and how long they can be together.
const EXCERPTS: usize = 20;
const EXCERPT_CHARS: usize = 16_000;
/// How long a report to the host is kept, unless they choose something else.
const HOST_DAYS: i32 = 365;

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Reason {
    Spam,
    Harassment,
    Threats,
    PrivateInformation,
    IntimateImage,
    HarmToChild,
    Other,
}

impl Reason {
    /// These go to whoever runs the machine, and not to moderators.
    fn is_for_host(self) -> bool {
        matches!(self, Self::IntimateImage | Self::HarmToChild)
    }
}

#[derive(Clone, Copy, PartialEq, Serialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
enum Kind {
    Message,
    File,
    Person,
    PrivateMessage,
}

/// Names exactly one of a message, a file and a person.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Send {
    message_id: Option<Uuid>,
    file_id: Option<Uuid>,
    user_id: Option<Uuid>,
    /// With `user_id`: the voice channel where something was said.
    channel_id: Option<Uuid>,
    /// With `user_id`: it is about what they wrote in private messages.
    #[serde(default)]
    from_private_messages: bool,
    /// The private messages of that person that the reporter chose to show.
    #[serde(default)]
    excerpt: Vec<String>,
    reason: Reason,
    #[serde(default)]
    words: String,
}

/// What a report is about, once that is checked.
struct Target {
    kind: Kind,
    user_id: Uuid,
    channel_id: Option<Uuid>,
    message_id: Option<Uuid>,
    file_id: Option<Uuid>,
    body: String,
    sent_at: Option<OffsetDateTime>,
}

/// A report as whoever sent it sees it.
#[derive(Serialize, sqlx::FromRow)]
pub struct Sent {
    code: String,
    kind: Kind,
    /// Empty if they can't see the channel any more.
    channel_id: Option<Uuid>,
    reason: Reason,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
    state: String,
}

/// The answer to sending one.
#[derive(Serialize)]
pub struct Received {
    #[serde(flatten)]
    sent: Sent,
    /// False if this person already reported the same thing.
    is_new: bool,
}

/// Selects `Sent` for the person $1. If someone else reported the same thing before and it was
/// already taken, saying so would give that away.
macro_rules! select_sent {
    ($rest:literal) => {
        concat!(
            "SELECT r.code, r.kind, r.channel_id, s.reason, s.created_at,
                 CASE WHEN r.handled_at > s.created_at THEN 'done'
                      WHEN r.taken_at > s.created_at THEN 'taken' ELSE 'sent' END AS state
             FROM report_senders s JOIN reports r ON r.id = s.report_id
             WHERE s.user_id = $1 AND ",
            $rest
        )
    };
}

/// The answer is `201` for a new report, and `200` with the first one for a repeated one.
pub async fn send(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Send>,
) -> Result<(StatusCode, Json<Received>)> {
    let words = text::lines("What you added", &body.words, WORDS_CHARS, WORDS_LINES)?;
    check_excerpt(&body)?;
    let must_explain = body.reason == Reason::Other
        || body.channel_id.is_some()
        || body.from_private_messages && body.excerpt.is_empty();
    if words.is_empty() && must_explain {
        return invalid("Say in your own words what happened.");
    }
    app.limits.report(caller.user_id, body.reason.is_for_host())?;

    let mut tx = app.db.begin().await?;
    // Checked before the lock as well, so that outsiders cannot make members wait.
    Access::load(&mut tx, server_id, caller.user_id).await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    let target = find_target(&mut tx, &access, &body).await?;
    if target.user_id == caller.user_id {
        return invalid("You can't report yourself.");
    }
    let is_owner: bool = sqlx::query_scalar("SELECT owner_id = $2 FROM servers WHERE id = $1")
        .bind(server_id)
        .bind(target.user_id)
        .fetch_one(&mut *tx)
        .await?;
    let for_host = body.reason.is_for_host() || is_owner;

    let (id, is_new) = match find_same(&mut tx, &access, &target, for_host, &words).await? {
        Same::Own(id) => {
            let sent = sent(&mut tx, caller, id).await?;
            return Ok((StatusCode::OK, Json(Received { sent, is_new: false })));
        }
        Same::Others(id) => (id, false),
        Same::None => {
            let id = insert(&mut tx, &access, &target, for_host, &body.excerpt).await?;
            keep_files(&mut tx, &app, id).await?;
            (id, true)
        }
    };
    sqlx::query(
        "INSERT INTO report_senders (report_id, user_id, reason, words) VALUES ($1, $2, $3, $4)",
    )
    .bind(id)
    .bind(caller.user_id)
    .bind(body.reason)
    .bind(words)
    .execute(&mut *tx)
    .await?;
    if !for_host {
        tell_readers(&mut tx, server_id, id, is_new).await?;
    }
    let sent = sent(&mut tx, caller, id).await?;
    tx.commit().await?;
    if for_host && is_new {
        host::announce();
    }
    Ok((StatusCode::CREATED, Json(Received { sent, is_new: true })))
}

fn check_excerpt(body: &Send) -> Result<()> {
    if body.user_id.is_none() && (body.channel_id.is_some() || body.from_private_messages)
        || body.channel_id.is_some() && body.from_private_messages
        || !body.from_private_messages && !body.excerpt.is_empty()
    {
        return invalid("Those parts of a report don't go together.");
    }
    if body.reason.is_for_host() && !body.excerpt.is_empty() {
        return invalid("For this reason, describe what happened and don't send the messages.");
    }
    text::at_most("The number of messages", body.excerpt.len(), EXCERPTS)?;
    for message in &body.excerpt {
        text::message(message, false)?;
    }
    let chars = body.excerpt.iter().map(|message| message.chars().count()).sum();
    text::at_most("The length of the messages together", chars, EXCERPT_CHARS)
}

/// Lock the server first. Fails with `NotFound` for what the caller can't see.
async fn find_target(db: &mut PgConnection, access: &Access, body: &Send) -> Result<Target> {
    let (message_id, kind) = match (body.message_id, body.file_id, body.user_id) {
        (Some(id), None, None) => (id, Kind::Message),
        (None, Some(id), None) => {
            let holder: Option<Uuid> =
                sqlx::query_scalar("SELECT message_id FROM files WHERE id = $1")
                    .bind(id)
                    .fetch_one(&mut *db)
                    .await?;
            (holder.ok_or(Error::NotFound)?, Kind::File)
        }
        (None, None, Some(user_id)) => {
            Access::load(db, access.server_id, user_id).await?;
            if let Some(channel_id) = body.channel_id {
                let kind: Option<bool> = sqlx::query_scalar(
                    "SELECT kind = 'voice' FROM channels WHERE id = $1 AND server_id = $2",
                )
                .bind(channel_id)
                .bind(access.server_id)
                .fetch_optional(&mut *db)
                .await?;
                if kind.is_none() || !access.can_view(channel_id) {
                    return Err(Error::NotFound);
                }
                if kind == Some(false) {
                    return invalid("That is not a voice channel.");
                }
            }
            let private = body.from_private_messages;
            return Ok(Target {
                kind: if private { Kind::PrivateMessage } else { Kind::Person },
                user_id,
                channel_id: body.channel_id,
                message_id: None,
                file_id: None,
                body: String::new(),
                sent_at: None,
            });
        }
        _ => return invalid("Report a message, a file or a person."),
    };
    let (message, there) = messages::find_visible(db, message_id, access.user_id).await?;
    if there.server_id != access.server_id || message.deleted {
        return Err(Error::NotFound);
    }
    if message.is_talk {
        return Err(Error::Conflict("Nobody wrote this message. Report one of the others."));
    }
    if message.is_closed() {
        return Err(Error::Conflict("Open this talk first, to see what you report."));
    }
    if message.kind.is_some() {
        return Err(Error::Conflict(
            "No person wrote that. Whoever asked the AI can delete its answer, and so can a \
             moderator.",
        ));
    }
    // Hiding it would take away what tells the channel of the copy. It says nothing of its own.
    copies::refuse_change(&message)?;
    // Without what the server adds for older apps.
    let text = match (message.poll, message.free_times, message.players, message.game_vote) {
        (Some(poll), ..) => poll.written(),
        (_, Some(question), ..) => question.written(),
        (_, _, Some(players), _) => players.written(),
        (.., Some(vote)) => vote.written(),
        _ => message.body,
    };
    Ok(Target {
        kind,
        user_id: message.author_id,
        channel_id: Some(message.channel_id),
        message_id: Some(message_id),
        file_id: body.file_id,
        body: text,
        sent_at: Some(message.created_at),
    })
}

enum Same {
    /// The caller already reported this.
    Own(Uuid),
    /// Someone else did, and it is still open.
    Others(Uuid),
    None,
}

/// Counts several reports about the same thing as one. A message that was edited since is not the
/// same thing, or a harmless report could cover for what it says now. Nor is another file of the
/// same message, or a report could point to the wrong one.
async fn find_same(
    db: &mut PgConnection,
    access: &Access,
    target: &Target,
    for_host: bool,
    words: &str,
) -> Result<Same> {
    // What someone says about private messages is theirs alone.
    if target.kind == Kind::PrivateMessage {
        return Ok(Same::None);
    }
    let same: Vec<(Uuid, bool, Option<String>)> = sqlx::query_as(
        "SELECT r.id, r.closed_at IS NULL, s.words
         FROM reports r LEFT JOIN report_senders s ON s.report_id = r.id AND s.user_id = $1
         WHERE r.server_id = $2 AND r.user_id = $3 AND r.for_host = $4
             AND r.message_id IS NOT DISTINCT FROM $5 AND r.body = $6
             AND r.channel_id IS NOT DISTINCT FROM $7 AND r.file_id IS NOT DISTINCT FROM $8
             AND r.kind <> 'private_message'
         ORDER BY r.created_at DESC",
    )
    .bind(access.user_id)
    .bind(access.server_id)
    .bind(target.user_id)
    .bind(for_host)
    .bind(target.message_id)
    .bind(&target.body)
    .bind(target.channel_id)
    .bind(target.file_id)
    .fetch_all(db)
    .await?;
    // A person can do something else later, so there new words make a new report.
    let is_own = |(_, is_open, own): &&(Uuid, bool, Option<String>)| match own {
        Some(own) => target.message_id.is_some() || *is_open && (words.is_empty() || own == words),
        None => false,
    };
    if let Some((id, ..)) = same.iter().find(is_own) {
        return Ok(Same::Own(*id));
    }
    let of_others = same.iter().find(|(_, is_open, own)| *is_open && own.is_none());
    Ok(of_others.map_or(Same::None, |(id, ..)| Same::Others(*id)))
}

/// Saves a report with its own copy of a message, because the author can delete it a moment
/// later.
async fn insert(
    db: &mut PgConnection,
    access: &Access,
    target: &Target,
    for_host: bool,
    excerpt: &[String],
) -> Result<Uuid> {
    let id = Uuid::new_v4();
    let code = free_code(db).await?;
    let inserted = sqlx::query(
        "INSERT INTO reports (id, code, server_id, for_host, kind, user_id, username, rank_role_id,
             channel_id, message_id, file_id, body, sent_at, excerpt, keep_until)
         VALUES ($1, $2, $3, $4, $5, $6,
             CASE WHEN $4 THEN (SELECT username FROM users WHERE id = $6) END,
             (SELECT o.id FROM member_roles h JOIN roles o ON o.id = h.role_id
              WHERE h.server_id = $3 AND h.user_id = $6 ORDER BY o.position DESC LIMIT 1),
             $7, $8, $9, $10, $11, $12,
             CASE WHEN $4 THEN now() + make_interval(days => $13) END)",
    )
    .bind(id)
    .bind(code)
    .bind(access.server_id)
    .bind(for_host)
    .bind(target.kind)
    .bind(target.user_id)
    .bind(target.channel_id)
    .bind(target.message_id)
    .bind(target.file_id)
    .bind(&target.body)
    .bind(target.sent_at)
    .bind(excerpt)
    .bind(HOST_DAYS)
    .execute(&mut *db)
    .await;
    match inserted {
        // Another server took the same code at this moment.
        Err(e) if is_duplicate(&e) => return Err(Error::Unavailable("Try again.")),
        other => other?,
    };
    list_files(db, id).await?;
    Ok(id)
}

/// Lists the files of the reported message in the report, with their older versions. Again before
/// the message is hidden, because there can be a new version since.
async fn list_files(db: &mut PgConnection, report_id: Uuid) -> Result<()> {
    sqlx::query(
        "INSERT INTO report_files (report_id, file_id, position, name, size)
         SELECT r.id, f.id, f.position, f.name, f.size
         FROM reports r JOIN files f ON f.message_id = r.message_id WHERE r.id = $1
         ON CONFLICT DO NOTHING",
    )
    .bind(report_id)
    .execute(db)
    .await?;
    Ok(())
}

/// The most bytes that reports may hold on the disk. Files that someone deleted no longer count
/// for them, because that would tell them of the report. So without a limit, two people could fill
/// the server by reporting and deleting again and again.
///
/// Reports for moderators have less, so that they can't use up the room for the serious ones.
struct Room {
    all: i64,
    /// For all reports with the same readers, moderators or the host.
    same_readers: i64,
    /// For those about one person.
    person: i64,
}

impl Room {
    fn new(config: &FileConfig, for_host: bool) -> Self {
        let all = config.max_total_bytes / 2;
        if for_host {
            Self { all, same_readers: all, person: config.max_person_bytes }
        } else {
            Self { all, same_readers: all / 2, person: config.max_person_bytes / 2 }
        }
    }
}

/// Keeps the files of a report on the disk, even if their message is deleted, as far as there is
/// room for them. The one that was reported comes first, and older versions last. What finds no
/// room stays in the report with its name and size. Lock the server first, and call this while the
/// files are still there.
/// Says whether all are kept now.
async fn keep_files(db: &mut PgConnection, app: &App, report_id: Uuid) -> Result<bool> {
    let Some(store) = &app.files else { return Ok(false) };
    files::lock_space(db).await?;
    list_files(db, report_id).await?;
    let (for_host, user_id): (bool, Option<Uuid>) =
        sqlx::query_as("SELECT for_host, user_id FROM reports WHERE id = $1")
            .bind(report_id)
            .fetch_one(&mut *db)
            .await?;
    hold_files(db, report_id).await?;
    let room = Room::new(&store.config, for_host);
    let waiting: Vec<(Uuid, i64)> = sqlx::query_as(
        "SELECT k.file_id, k.size FROM report_files k JOIN reports r ON r.id = k.report_id
         LEFT JOIN files f ON f.id = k.file_id
         WHERE r.id = $1 AND NOT k.kept
         ORDER BY k.file_id IS NOT DISTINCT FROM r.file_id DESC, f.replaced_at IS NOT NULL,
             k.position, k.file_id DESC",
    )
    .bind(report_id)
    .fetch_all(&mut *db)
    .await?;
    let mut all_kept = true;
    for (file_id, size) in waiting {
        let (is_held, is_there, all, same_readers, person): (bool, bool, i64, i64, i64) =
            sqlx::query_as(
                "WITH held AS (
                     SELECT DISTINCT k.file_id, k.size, r.for_host, r.user_id
                     FROM report_files k JOIN reports r ON r.id = k.report_id WHERE k.kept)
                 SELECT EXISTS (SELECT FROM held WHERE file_id = $1),
                     EXISTS (SELECT FROM files WHERE id = $1 AND gone_at IS NULL),
                     (SELECT coalesce(sum(size), 0)::bigint
                      FROM (SELECT DISTINCT file_id, size FROM held) each),
                     coalesce(sum(size) FILTER (WHERE for_host = $2), 0)::bigint,
                     coalesce(sum(size) FILTER (WHERE for_host = $2 AND user_id = $3), 0)::bigint
                 FROM held",
            )
            .bind(file_id)
            .bind(for_host)
            .bind(user_id)
            .fetch_one(&mut *db)
            .await?;
        let fits = all.saturating_add(size) <= room.all
            && same_readers.saturating_add(size) <= room.same_readers
            && person.saturating_add(size) <= room.person;
        // One that another report holds takes no more space.
        if is_held || is_there && fits {
            set_kept(db, app, report_id, Some(file_id)).await?;
        } else if is_there {
            // Otherwise it is an older version that was deleted alone.
            all_kept = false;
        }
    }
    Ok(all_kept)
}

/// Makes a cleared file wait that would go from the disk at this moment, or waits for it.
async fn hold_files(db: &mut PgConnection, report_id: Uuid) -> Result<()> {
    sqlx::query(
        "SELECT FROM files WHERE id IN (SELECT file_id FROM report_files WHERE report_id = $1)
         ORDER BY id FOR SHARE",
    )
    .bind(report_id)
    .execute(db)
    .await?;
    Ok(())
}

/// Keeps one file of a report, or all of them, without asking whether there is room.
async fn set_kept(
    db: &mut PgConnection,
    app: &App,
    report_id: Uuid,
    one: Option<Uuid>,
) -> Result<()> {
    hold_files(db, report_id).await?;
    let now_kept: Vec<Uuid> = sqlx::query_scalar(
        "UPDATE report_files k SET kept = true
         WHERE report_id = $1 AND ($2::uuid IS NULL OR file_id = $2) AND NOT kept
             AND (EXISTS (SELECT FROM files f WHERE f.id = k.file_id AND f.gone_at IS NULL)
                  OR EXISTS (SELECT FROM report_files o WHERE o.file_id = k.file_id AND o.kept))
         RETURNING file_id",
    )
    .bind(report_id)
    .bind(one)
    .fetch_all(&mut *db)
    .await?;
    let Some(store) = &app.files else { return Ok(()) };
    let gifs: Vec<(Uuid, Uuid)> =
        sqlx::query_as("SELECT gif_id, id FROM files WHERE id = ANY($1) AND gif_id IS NOT NULL")
            .bind(now_kept)
            .fetch_all(db)
            .await?;
    for (gif, file) in gifs {
        store.keep_copy(gif, file).await?;
    }
    Ok(())
}

/// Letters and digits that are hard to mix up. Someone who guesses a code learns nothing,
/// because it only leads to reports that they can read anyway.
async fn free_code(db: &mut PgConnection) -> Result<String> {
    const SIGNS: &[u8] = b"23456789ABCDEFGHJKMNPQRSTUVWXYZ";
    for _ in 0..20 {
        let code: String = {
            let mut rng = rand::rng();
            (0..4).filter_map(|_| SIGNS.choose(&mut rng)).map(|sign| char::from(*sign)).collect()
        };
        let is_taken: bool =
            sqlx::query_scalar("SELECT EXISTS (SELECT FROM reports WHERE code = $1)")
                .bind(&code)
                .fetch_one(&mut *db)
                .await?;
        if !is_taken {
            return Ok(code);
        }
    }
    Err(Error::Unavailable("There are too many reports. Try again later."))
}

async fn sent(db: &mut PgConnection, caller: Caller, id: Uuid) -> Result<Sent> {
    let found = sqlx::query_as(select_sent!("r.id = $2"));
    Ok(found.bind(caller.user_id).bind(id).fetch_one(db).await?)
}

/// The reports that the caller sent here, newest first. Says nothing about what was decided.
pub async fn list_sent(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Vec<Sent>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let visible = access.visible_channels(&mut db).await?;
    let mut all: Vec<Sent> =
        sqlx::query_as(select_sent!("r.server_id = $2 ORDER BY s.created_at DESC LIMIT 100"))
            .bind(caller.user_id)
            .bind(server_id)
            .fetch_all(&mut *db)
            .await?;
    for sent in &mut all {
        sent.channel_id = sent.channel_id.filter(|id| visible.contains(id));
    }
    Ok(Json(all))
}

#[derive(Deserialize)]
pub struct About {
    user_id: Uuid,
}

#[derive(Serialize)]
pub struct Readers {
    readers: &'static str,
}

/// Who would read an ordinary report about this person: "moderators", only those "above" them,
/// or the "host". It follows from who has which role and from the owner, which every member sees
/// anyway.
pub async fn readers(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Query(about): Query<About>,
) -> Result<Json<Readers>> {
    let mut db = app.db.acquire().await?;
    Access::load(&mut db, server_id, caller.user_id).await?;
    let person = Access::find(&mut db, server_id, about.user_id).await?;
    let handlers = handlers(&mut db, server_id).await?;
    let lowest = handlers.iter().filter(|h| !h.is_owner).map(|h| h.highest_role).min();
    let rank = person.as_ref().map_or(0, |person| person.highest_role);
    let readers = if person.is_some_and(|person| person.is_owner) {
        "host"
    } else if lowest.is_some_and(|lowest| lowest > rank) {
        "moderators"
    } else {
        "above"
    };
    Ok(Json(Readers { readers }))
}

/// Someone who handles reports.
#[derive(sqlx::FromRow)]
struct Handler {
    user_id: Uuid,
    is_owner: bool,
    /// The position of their highest role.
    highest_role: i32,
}

/// Everyone who has the permission. As everywhere, one role that says never is enough to take it
/// away, but not from the owner and administrators.
async fn handlers(db: &mut PgConnection, server_id: Uuid) -> Result<Vec<Handler>> {
    let handlers = sqlx::query_as(
        "SELECT m.user_id, m.user_id = s.owner_id AS is_owner, max(r.position) AS highest_role
         FROM servers s
         JOIN members m ON m.server_id = s.id
         JOIN roles r ON r.server_id = s.id AND (r.position = 0 OR EXISTS (
             SELECT FROM member_roles h
             WHERE h.server_id = s.id AND h.user_id = m.user_id AND h.role_id = r.id))
         WHERE s.id = $1
         GROUP BY m.user_id, s.owner_id
         HAVING m.user_id = s.owner_id OR bit_or(r.permissions) & $2 <> 0
             OR bit_or(r.permissions) & ~bit_or(r.never) & $3 <> 0",
    )
    .bind(server_id)
    .bind(Permissions::ADMINISTRATOR)
    .bind(Permissions::HANDLE_REPORTS)
    .fetch_all(db)
    .await?;
    Ok(handlers)
}

/// The reports of a server that someone may know about, or only `one` if they may know about
/// that. None at all without the permission.
///
/// Left out are those for the host, those about the person themselves or someone who ranks at or
/// above them, and those from channels that they can't see. A deleted channel counts as seen if
/// everyone could see it and they may see channels at all, as in the log. For the rank, the higher
/// of what the reported person has now and had then counts, so that they can't leave to be judged
/// by friends.
pub async fn readable(
    db: &mut PgConnection,
    access: &Access,
    one: Option<Uuid>,
) -> Result<Vec<Uuid>> {
    if !access.server.contains(Permissions::HANDLE_REPORTS) {
        return Ok(Vec::new());
    }
    let channels = access.visible_channels(db).await?;
    let ids = sqlx::query_scalar(
        "SELECT r.id FROM reports r JOIN servers s ON s.id = r.server_id
         WHERE r.server_id = $1 AND ($2::uuid IS NULL OR r.id = $2) AND NOT r.for_host
             AND r.user_id IS DISTINCT FROM $3 AND r.user_id IS DISTINCT FROM s.owner_id
             AND $4 > coalesce((SELECT max(o.position) FROM roles o WHERE o.id = r.rank_role_id
                 OR o.id IN (SELECT h.role_id FROM member_roles h
                     WHERE h.server_id = r.server_id AND h.user_id = r.user_id)), 0)
             AND ($5 OR r.channel_id IS NULL OR r.channel_id = ANY($6)
                 OR r.was_open AND $7)",
    )
    .bind(access.server_id)
    .bind(one)
    .bind(access.user_id)
    .bind(access.highest_role)
    .bind(access.server.contains(Permissions::ADMINISTRATOR))
    .bind(channels)
    .bind(access.server.contains(Permissions::VIEW_CHANNEL))
    .fetch_all(db)
    .await?;
    Ok(ids)
}

/// Those of these reports that were taken by someone who can't read them any more, for example
/// because they left. They count as free again.
pub async fn abandoned(db: &mut PgConnection, server_id: Uuid, ids: &[Uuid]) -> Result<Vec<Uuid>> {
    let taken: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT id, taken_by FROM reports
         WHERE id = ANY($1) AND taken_by IS NOT NULL AND closed_at IS NULL",
    )
    .bind(ids)
    .fetch_all(&mut *db)
    .await?;
    let mut takers: Vec<Uuid> = taken.iter().map(|(_, taker)| *taker).collect();
    takers.sort_unstable();
    takers.dedup();
    let mut held = Vec::new();
    for access in Access::find_all(db, server_id, &takers).await?.into_values() {
        let readable = readable(db, &access, None).await?;
        held.extend(
            taken
                .iter()
                .filter(|(id, taker)| *taker == access.user_id && readable.contains(id))
                .map(|(id, _)| *id),
        );
    }
    Ok(taken.into_iter().map(|(id, _)| id).filter(|id| !held.contains(id)).collect())
}

/// Call before deleting a channel that everyone could see. The reports from it stay with those
/// who handle them.
pub async fn keep_open(db: &mut PgConnection, server_id: Uuid, channel_id: Uuid) -> Result<()> {
    sqlx::query("UPDATE reports SET was_open = true WHERE server_id = $1 AND channel_id = $2")
        .bind(server_id)
        .bind(channel_id)
        .execute(db)
        .await?;
    Ok(())
}

/// Tells the apps of everyone who can read this report to load the list again. Nobody else hears
/// that something happened.
async fn tell_readers(
    db: &mut PgConnection,
    server_id: Uuid,
    report_id: Uuid,
    is_new: bool,
) -> Result<()> {
    let candidates: Vec<Uuid> =
        handlers(db, server_id).await?.into_iter().map(|h| h.user_id).collect();
    for access in Access::find_all(db, server_id, &candidates).await?.into_values() {
        if !readable(db, &access, Some(report_id)).await?.is_empty() {
            let change = Personal::ReportsChanged { server_id, is_new };
            events::tell_person(db, access.user_id, change).await?;
        }
    }
    Ok(())
}

/// Erases what a person who deletes their account wrote, and what others wrote about them. A
/// report to the host stays whole until its end date, because the law may ask for that.
pub async fn forget(db: &mut PgConnection, user_id: Uuid) -> Result<()> {
    for query in [
        "DELETE FROM report_files WHERE report_id IN (
             SELECT id FROM reports WHERE user_id = $1 AND NOT for_host)",
        "UPDATE report_senders SET words = '' FROM reports r
         WHERE r.id = report_id AND NOT r.for_host AND $1 IN (r.user_id, report_senders.user_id)",
        "UPDATE reports SET body = '', excerpt = '{}', note = ''
         WHERE user_id = $1 AND NOT for_host",
    ] {
        sqlx::query(query).bind(user_id).execute(&mut *db).await?;
    }
    Ok(())
}

/// For open reports about someone who becomes the owner, because nobody here ranks above them
/// any more.
pub async fn owner_changed(db: &mut PgConnection, server_id: Uuid, owner: Uuid) -> Result<()> {
    let moved = sqlx::query(
        "UPDATE reports SET for_host = true, taken_by = NULL, taken_at = NULL,
             username = (SELECT username FROM users WHERE id = $2),
             keep_until = now() + make_interval(days => $3)
         WHERE server_id = $1 AND user_id = $2 AND NOT for_host AND closed_at IS NULL",
    )
    .bind(server_id)
    .bind(owner)
    .bind(HOST_DAYS)
    .execute(db)
    .await?;
    if moved.rows_affected() > 0 {
        host::announce();
    }
    Ok(())
}

/// Call before deleting a server. An owner must not be able to erase a report to the host.
pub async fn before_deleting_server(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    sqlx::query("UPDATE reports SET server_id = NULL WHERE server_id = $1 AND for_host")
        .bind(server_id)
        .execute(db)
        .await?;
    Ok(())
}
