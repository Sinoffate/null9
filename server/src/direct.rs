//! Private messages between people. This server passes them on in one order for each
//! conversation, and can't read them. The design is in `docs/direct-messages.md`, and the
//! messages are in `docs/direct-message-interface.md`.
//!
//! Every change to a conversation first locks its row, so there is one line for everyone.

/// Whether nobody can write in the conversation `c`: one of a pair has left or blocked the
/// other, or they have no server in common any more. Apps are not told which.
macro_rules! is_closed {
    () => {
        "(c.kind = 'pair' AND (c.pair_low IS NULL OR c.pair_high IS NULL
             OR EXISTS (SELECT FROM whisper_blocks b
                 WHERE (b.user_id, b.blocked_id) = (c.pair_low, c.pair_high)
                     OR (b.user_id, b.blocked_id) = (c.pair_high, c.pair_low))
             OR NOT EXISTS (SELECT FROM members x JOIN members y USING (server_id)
                 WHERE x.user_id = c.pair_low AND y.user_id = c.pair_high)))"
    };
}

/// Whether devices of the two people in the conversation `c` may connect directly: it is an
/// open pair, both have accepted, and both have chosen it. Apps are not told what is missing.
macro_rules! is_direct {
    () => {
        concat!(
            "(c.kind = 'pair' AND NOT ",
            is_closed!(),
            " AND NOT EXISTS (SELECT FROM conversation_people q JOIN users u ON u.id = q.user_id
                 WHERE q.conversation_id = c.id
                     AND (NOT q.accepted OR q.declined OR u.connect_directly IS NOT TRUE)))"
        )
    };
}

/// Whether the device `m` of a group still has a sign-in, also one that rests, and its person is still in the
/// conversation.
macro_rules! is_there {
    () => {
        "(EXISTS (SELECT FROM sessions s WHERE s.id = m.session_id AND s.lasts_until > now())
             AND EXISTS (SELECT FROM conversation_people p
                 WHERE (p.conversation_id, p.user_id) = (m.conversation_id, m.user_id)))"
    };
}

/// Whether the device `m` could not go on.
macro_rules! is_put_back {
    () => {
        "EXISTS (SELECT FROM direct_put_back b
             WHERE (b.conversation_id, b.session_id) = (m.conversation_id, m.session_id))"
    };
}

/// Whether the sealed file `f` has to stay: a device still needs it, or it is in a message
/// that has a place without contents. That one may end, and then goes again with the same file.
macro_rules! is_waited_for {
    () => {
        "(EXISTS (SELECT FROM file_waits w
             JOIN sessions s ON s.id = w.session_id AND s.lasts_until > now()
             JOIN conversation_people p ON p.user_id = s.user_id
             WHERE w.file_id = f.id AND p.conversation_id = f.conversation_id AND NOT p.declined)
         OR EXISTS (SELECT FROM direct_entries e WHERE e.conversation_id = f.conversation_id
             AND e.kind = 'message' AND e.data IS NULL AND f.id = ANY(e.file_ids)))"
    };
}

mod backup;
mod calls;
mod conversations;
mod devices;
mod files;
mod group;
mod handouts;
mod line;
mod news;
mod people;
mod places;
mod ringing;
mod signals;
mod upkeep;

use axum::http::StatusCode;
use null9_call_keys::{Identity, direct::Kind as Rules};
use serde::Serialize;
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    auth::Caller,
    deletion,
    error::{Error, Result},
    keys::{ServerKey, group::Refusal},
};

pub use self::{
    backup::{
        announce as announce_part, body_limit as backup_body_limit,
        check_space as check_backup_space, delete as delete_backup, download as download_part,
        replace as replace_backup, show as show_backup, upload as upload_part,
    },
    calls::{
        MOST_DEVICES, RIGHTS as CALL_RIGHTS, is_there, join as join_call, may_call,
        share as share_in_call, share_voice as share_voice_in_call, watch as watch_in_call,
    },
    conversations::{
        accept, create, decline, key_packages, key_packages_for_new, leave, list, mark_read,
        open_for_friends, set_level, show, start_group,
    },
    devices::{approve, ask, change_settings, settings, start, store_key_packages},
    files::{announce as announce_file, has_file, may_load, tell_uploaded},
    line::{commit, entries, have, put_back, send, welcome},
    news::{News, Notice, about, notices, standing, tell},
    places::fill,
    ringing::{
        Notice as CallNotice, Rings, Shown as ShownCall, about as about_call,
        check as check_ringing, check_pace, concerns_phone, decline as decline_call,
        follow as follow_call, have as have_call, notices as call_notices,
        standing as standing_calls, start as start_ringing, stop_all as stop_all_ringing,
    },
    signals::{Signal, SignalNews, send as send_signal},
    upkeep::{account_closes, clean_up, watch},
};

type State = axum::extract::State<App>;

const PEOPLE: usize = 10;
const DEVICES_PER_PERSON: usize = 10;
const CONVERSATIONS_PER_PERSON: i64 = 1_000;
const UNANSWERED_REQUESTS: i64 = 20;
const MESSAGES_BEFORE_ACCEPTING: i32 = 3;
/// What a new group adds to the numbers of a line that is there already. After a backup was
/// restored, no app may take a new entry for one that it had before.
const NUMBERS_SKIPPED: i64 = 1_000_000;
/// The body of a request with a commit, a welcome and group information in it.
pub const LARGEST_BODY: usize = 300 * 1024;

const NOT_APPROVED: Error =
    Error::Refused(StatusCode::FORBIDDEN, "not_approved", "This device isn't approved yet.");
/// The same for a block, a setting, no server in common and an account that is gone or never
/// was. Never say which.
const NOT_REACHABLE: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "not_reachable",
    "You can't write to them now. People choose who may write to them.",
);
const NOT_ACCEPTED: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "not_accepted",
    "They have to accept your request before you can send more.",
);
const STALE: Error =
    Error::Refused(StatusCode::CONFLICT, "stale", "Something else came first. Try again.");
const NEEDS_GROUP: Error =
    Error::Refused(StatusCode::CONFLICT, "needs_group", "This conversation needs new keys first.");

fn full(message: &'static str) -> Error {
    Error::Refused(StatusCode::CONFLICT, "full", message)
}

impl From<Refusal> for Error {
    fn from(refusal: Refusal) -> Self {
        match refusal {
            Refusal::Stale => STALE,
            Refusal::Full => full("There are too many devices."),
            Refusal::TooLarge => Error::Invalid("That is too large.".into()),
            Refusal::Invalid(broken) => Error::Invalid(format!("Against the rules: {broken}.")),
            Refusal::Shared(error) => Error::Invalid(format!("Against the rules: {error}.")),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, sqlx::Type, Serialize, serde::Deserialize)]
#[sqlx(type_name = "text", rename_all = "snake_case")]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    /// The devices of one person.
    Own,
    Pair,
    Group,
}

/// Where something came in the line of a conversation.
#[derive(Clone, Copy, Serialize, sqlx::FromRow)]
pub struct Placed {
    number: i64,
    #[serde(with = "time::serde::rfc3339")]
    sent_at: OffsetDateTime,
}

/// A conversation that nobody else can change until the transaction ends, as one device of
/// someone in it sees it.
#[derive(sqlx::FromRow)]
struct Locked {
    id: Uuid,
    kind: Kind,
    pair_low: Option<Uuid>,
    pair_high: Option<Uuid>,
    last_number: i64,
    accepted: bool,
    sent_unasked: i32,
    /// In the group that there is now.
    is_member: bool,
    is_approved: bool,
    group_id: Option<Uuid>,
    epoch: Option<i64>,
    has_proposals: Option<bool>,
}

/// The group of a conversation, as the line stands.
#[derive(Clone, Copy, PartialEq)]
struct Now {
    group_id: Uuid,
    epoch: i64,
}

impl Locked {
    /// Fails with `NotFound` for someone who is not in it.
    async fn open(db: &mut PgConnection, caller: Caller, id: Uuid) -> Result<Self> {
        // First the account and then the conversation, as when an account is deleted.
        deletion::hold_off(db, caller.user_id).await?;
        lock(db, id).await?;
        places::end(db, id, places::Which::Old).await?;
        let locked: Self = sqlx::query_as(
            "SELECT c.id, c.kind, c.pair_low, c.pair_high, c.last_number, p.accepted,
                 p.sent_unasked, m.session_id IS NOT NULL AS is_member,
                 coalesce(d.state = 'approved', false) AS is_approved,
                 g.group_id, g.epoch, g.has_proposals
             FROM conversations c
             JOIN conversation_people p ON p.conversation_id = c.id AND p.user_id = $2
             LEFT JOIN direct_groups g ON g.conversation_id = c.id
             LEFT JOIN direct_members m ON m.conversation_id = c.id AND m.session_id = $3
             LEFT JOIN direct_devices d ON d.session_id = $3
             WHERE c.id = $1 AND NOT p.declined",
        )
        .bind(id)
        .bind(caller.user_id)
        .bind(caller.session_id)
        .fetch_one(db)
        .await?;
        if !locked.is_approved && !locked.is_member {
            return Err(NOT_APPROVED);
        }
        Ok(locked)
    }

    fn now(&self) -> Result<Now> {
        match (self.group_id, self.epoch) {
            (Some(group_id), Some(epoch)) => Ok(Now { group_id, epoch }),
            _ => Err(NEEDS_GROUP),
        }
    }

    /// Whom the rules let into the group.
    fn rules(&self, me: Uuid) -> Result<Rules> {
        Ok(match (self.kind, self.pair_low, self.pair_high) {
            (Kind::Own, ..) => Rules::Own(me),
            (Kind::Pair, Some(low), Some(high)) => Rules::Pair(low, high),
            // One of the two has left.
            (Kind::Pair, ..) => return Err(NOT_REACHABLE),
            (Kind::Group, ..) => Rules::Group,
        })
    }

    async fn load_group(&self, db: &mut PgConnection) -> Result<group::Group> {
        load_group(db, self.id, self.now()?.group_id).await
    }
}

async fn load_group(db: &mut PgConnection, id: Uuid, group_id: Uuid) -> Result<group::Group> {
    let state: Vec<u8> =
        sqlx::query_scalar("SELECT state FROM direct_groups WHERE conversation_id = $1")
            .bind(id)
            .fetch_one(db)
            .await?;
    group::Group::load(group_id, &state)
        .ok_or_else(|| Error::Internal("the saved group of a conversation is damaged".into()))
}

fn saved(group: &group::Group) -> Result<Vec<u8>> {
    group.save().ok_or_else(|| Error::Internal("could not save a group".into()))
}

async fn lock(db: &mut PgConnection, id: Uuid) -> Result<()> {
    sqlx::query_scalar::<_, i32>("SELECT 1 FROM conversations WHERE id = $1 FOR NO KEY UPDATE")
        .bind(id)
        .fetch_one(db)
        .await?;
    Ok(())
}

fn identity(caller: Caller) -> Identity {
    Identity { user: caller.user_id, session: caller.session_id }
}

/// The key that this server makes proposals with, the same as for calls.
fn server_key(app: &App) -> Result<&ServerKey> {
    app.keys
        .server
        .as_deref()
        .ok_or(Error::Unavailable("Private messages are not set up on this server."))
}

/// Where this device's request with this nonce went, if it was here before. Look before
/// anything else: sending again has to work after the line has moved on. Until the
/// transaction ends, nothing else with a nonce comes in from this device.
async fn sent_before(
    db: &mut PgConnection,
    caller: Caller,
    nonce: Uuid,
) -> Result<Option<(Uuid, Placed)>> {
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended('null9 direct ' || $1, 0))")
        .bind(caller.session_id.to_string())
        .execute(&mut *db)
        .await?;
    let found: Option<(Uuid, i64, OffsetDateTime)> = sqlx::query_as(
        "SELECT conversation_id, number, sent_at FROM direct_nonces
         WHERE session_id = $1 AND nonce = $2",
    )
    .bind(caller.session_id)
    .bind(nonce)
    .fetch_optional(db)
    .await?;
    Ok(found.map(|(conversation, number, sent_at)| (conversation, Placed { number, sent_at })))
}

async fn remember(
    db: &mut PgConnection,
    caller: Caller,
    nonce: Uuid,
    conversation: Uuid,
    placed: Placed,
) -> Result<()> {
    sqlx::query(
        "INSERT INTO direct_nonces (session_id, nonce, conversation_id, number, sent_at)
         VALUES ($1, $2, $3, $4, $5)",
    )
    .bind(caller.session_id)
    .bind(nonce)
    .bind(conversation)
    .bind(placed.number)
    .bind(placed.sent_at)
    .execute(db)
    .await?;
    Ok(())
}

enum Contents<'a> {
    Here(&'a [u8]),
    /// They go directly from device to device.
    Direct {
        sha256: &'a [u8],
        size: i64,
    },
}

/// Something new for the line.
struct Entry<'a> {
    kind: &'static str,
    now: Now,
    /// Nobody for what this server proposes.
    from: Option<Caller>,
    nonce: Option<Uuid>,
    is_quiet: bool,
    contents: Contents<'a>,
    file_ids: &'a [Uuid],
}

/// Puts it at the end of the line. The conversation has to be locked.
async fn append(db: &mut PgConnection, id: Uuid, entry: Entry<'_>) -> Result<Placed> {
    let counts = entry.kind == "message" && !entry.is_quiet;
    let (data, sha256, size) = match entry.contents {
        Contents::Here(data) => (Some(data), None, None),
        Contents::Direct { sha256, size } => (None, Some(sha256), Some(size)),
    };
    let placed: Placed = sqlx::query_as(
        "WITH old AS (SELECT last_message FROM conversations WHERE id = $1), next AS (
             UPDATE conversations SET last_number = last_number + 1,
                 last_message = CASE WHEN $10 THEN last_number + 1 ELSE last_message END
             WHERE id = $1 RETURNING last_number)
         INSERT INTO direct_entries (conversation_id, number, kind, group_id, epoch, user_id,
             session_id, nonce, quiet, data, file_ids, sha256, size, message_before)
         SELECT $1, last_number, $2, $3, $4, $5, $6, $7, $8, $9, $11, $12, $13,
             CASE WHEN $10 THEN last_message END FROM next, old
         RETURNING number, sent_at",
    )
    .bind(id)
    .bind(entry.kind)
    .bind(entry.now.group_id)
    .bind(entry.now.epoch)
    .bind(entry.from.map(|caller| caller.user_id))
    .bind(entry.from.map(|caller| caller.session_id))
    .bind(entry.nonce)
    .bind(entry.is_quiet)
    .bind(data)
    .bind(counts)
    .bind(entry.file_ids)
    .bind(sha256)
    .bind(size)
    .fetch_one(&mut *db)
    .await?;
    if let (Some(caller), Some(nonce)) = (entry.from, entry.nonce) {
        remember(db, caller, nonce, id, placed).await?;
    }
    news::tell_all(db, id, News::Entry { conversation_id: id, number: placed.number }).await?;
    Ok(placed)
}

/// An epoch as PostgreSQL stores it. No group gets near the end of either.
fn stored(epoch: u64) -> i64 {
    i64::try_from(epoch).unwrap_or(i64::MAX)
}
