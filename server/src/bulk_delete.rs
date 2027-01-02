//! Deletes many messages at once: what someone wrote in the last hours, or a selection. A
//! request deletes only some of them, so that others can write in between, and the app sends it
//! again until nothing is left. What reports keep is a copy, which nothing here touches.
//!
//! It leaves the lines that tell of a saved copy or where the AI is allowed, like every other way
//! to delete.
//!
//! Nobody can tell a stolen moderator's account from its owner. So this follows rank, limits
//! how much one account can delete in a day, and notes in the log which messages they were.

use std::collections::{BTreeMap, HashMap, HashSet};

use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    clubs,
    error::{Error, Result, invalid},
    events,
    extract::{Json, Path},
    file_versions,
    log::Entry,
    messages,
    overrides::{self, Place},
    permissions::Permissions,
};

type State = axum::extract::State<App>;

/// Deleting this many takes a small part of a second. Meanwhile, nobody else can write.
const BATCH: i64 = 500;
const SELECTION: usize = 100;
/// How many messages one account can delete here in a day, on one server.
const PER_DAY: i64 = 20_000;
/// The times that an app offers: an hour, a day and a week.
const HOURS: [i32; 3] = [1, 24, 168];

#[derive(Serialize, sqlx::FromRow)]
pub struct Count {
    hours: i32,
    messages: i64,
    files: i64,
}

#[derive(Deserialize)]
pub struct Written {
    /// Chosen by the app. It stays the same until everything is deleted.
    id: Uuid,
    hours: i32,
}

#[derive(Deserialize)]
pub struct Selection {
    id: Uuid,
    message_ids: Vec<Uuid>,
}

#[derive(Serialize)]
pub struct Done {
    /// Everything that was deleted with this id, also by earlier requests.
    messages: i32,
    files: i32,
    /// Send the same request again.
    has_more: bool,
    /// How many are left that the caller can see but not delete.
    #[serde(skip_serializing_if = "Option::is_none")]
    kept: Option<i64>,
    /// Those of a selection that were not deleted.
    #[serde(skip_serializing_if = "Option::is_none")]
    kept_ids: Option<Vec<Uuid>>,
}

/// One request, from the first time it was sent.
#[derive(sqlx::FromRow)]
struct Deletion {
    id: Uuid,
    server_id: Uuid,
    by_id: Uuid,
    person_id: Option<Uuid>,
    hours: Option<i32>,
    channel_id: Option<Uuid>,
    messages: i32,
    files: i32,
    created_at: OffsetDateTime,
}

/// How much someone wrote lately, where the caller may delete it.
pub async fn count(
    app: State,
    caller: Caller,
    Path((server_id, user_id)): Path<(Uuid, Uuid)>,
) -> Result<Json<Vec<Count>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let (_, channels) = channels(&mut db, &access, user_id).await?;
    let counts = sqlx::query_as(
        "SELECT h.hours, count(m.id) AS messages, coalesce(sum(m.files), 0)::bigint AS files
         FROM unnest($4::int[]) AS h (hours) LEFT JOIN (
             SELECT m.id, m.created_at,
                 (SELECT count(*) FROM files f WHERE f.message_id = m.id) AS files
             FROM messages m LEFT JOIN streams s ON s.message_id = m.id AND s.ended_at IS NULL
             WHERE m.author_id = $1 AND m.channel_id = ANY($2) AND m.deleted_at IS NULL
                 AND m.created_at >= now() - make_interval(hours => $3) AND s.message_id IS NULL
                 AND NOT m.saved_copy
         ) m ON m.created_at >= now() - make_interval(hours => h.hours)
         GROUP BY h.hours ORDER BY h.hours",
    )
    .bind(user_id)
    .bind(channels)
    .bind(HOURS[2])
    .bind(HOURS)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(counts))
}

/// Deletes what someone wrote in the last hours. They may have left, or be banned.
pub async fn written(
    app: State,
    caller: Caller,
    Path((server_id, user_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<Written>,
) -> Result<Json<Done>> {
    if !(1..=HOURS[2]).contains(&body.hours) {
        return invalid("Choose between 1 hour and 168 hours, which is a week.");
    }
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    let (visible, channels) = channels(&mut tx, &access, user_id).await?;
    let mut deletion =
        Deletion::start(&mut tx, &access, body.id, Some((user_id, body.hours)), None).await?;
    // From when it was sent first, so that nothing gets too old while it goes on.
    let since = deletion.created_at - time::Duration::hours(body.hours.into());
    let size = BATCH.min(allowance(&mut tx, &access, 1).await?);
    let ids: Vec<Uuid> = sqlx::query_scalar(
        "SELECT m.id FROM messages m LEFT JOIN streams s
             ON s.message_id = m.id AND s.ended_at IS NULL
         WHERE m.author_id = $1 AND m.channel_id = ANY($2) AND m.deleted_at IS NULL
             AND m.created_at >= $3 AND s.message_id IS NULL AND NOT m.saved_copy
         ORDER BY m.created_at DESC LIMIT $4",
    )
    .bind(user_id)
    .bind(&channels)
    .bind(since)
    .bind(size)
    .fetch_all(&mut *tx)
    .await?;
    let has_more = ids.len() as i64 == size;
    deletion.erase(&mut tx, &access, &ids).await?;
    // Those that a report hid are deleted already. Now nobody can show them again.
    sqlx::query(
        "DELETE FROM hidden_messages h USING messages m
         WHERE m.id = h.message_id AND m.author_id = $1 AND m.channel_id = ANY($2)
             AND m.created_at >= $3",
    )
    .bind(user_id)
    .bind(&channels)
    .bind(since)
    .execute(&mut *tx)
    .await?;
    sqlx::query(
        "DELETE FROM refused_quotes q USING messages m
         WHERE m.id = q.message_id AND m.author_id = $1 AND m.channel_id = ANY($2)
             AND m.created_at >= $3 AND m.deleted_at IS NOT NULL",
    )
    .bind(user_id)
    .bind(&channels)
    .bind(since)
    .execute(&mut *tx)
    .await?;
    let kept = sqlx::query_scalar(
        "SELECT count(*) FROM messages WHERE author_id = $1 AND channel_id = ANY($2)
             AND deleted_at IS NULL AND created_at >= $3",
    )
    .bind(user_id)
    .bind(&visible)
    .bind(since)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    app.wake_file_removal();
    app.ai.line.forget(|question| ids.contains(&question.id));
    let kept = (!has_more).then_some(kept);
    Ok(Json(Done { has_more, kept, ..deletion.done() }))
}

/// Deletes those of a selection that the caller may delete, all at once.
pub async fn selection(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Selection>,
) -> Result<Json<Done>> {
    if !(1..=SELECTION).contains(&body.message_ids.len()) {
        return invalid(format!("Select 1 to {SELECTION} messages."));
    }
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::MANAGE_MESSAGES)?;
    let mut deletion = Deletion::start(&mut tx, &access, body.id, None, Some(channel_id)).await?;
    let found: Vec<(Uuid, Option<Uuid>)> = sqlx::query_as(
        "SELECT m.id, m.author_id FROM messages m LEFT JOIN streams s
             ON s.message_id = m.id AND s.ended_at IS NULL
         WHERE m.id = ANY($1) AND m.channel_id = $2 AND s.message_id IS NULL
             AND NOT m.saved_copy
             -- A game club still needs the messages that start its talks.
             AND NOT EXISTS (SELECT FROM club_parts p WHERE p.root_id = m.id AND NOT p.removed)
             -- Nobody can delete what says where the AI is allowed.
             AND m.kind IN ('message', 'ai_answer', 'game_news', 'celebration')
             -- Whoever put in a new version can't delete the line about it alone.
             AND (m.new_version IS NULL OR m.author_id <> $3
                 OR (m.new_version->>'message_id')::uuid = ANY($1))",
    )
    .bind(&body.message_ids)
    .bind(channel_id)
    .bind(caller.user_id)
    .fetch_all(&mut *tx)
    .await?;
    let mut may = HashMap::from([(caller.user_id, true)]);
    for author in found.iter().filter_map(|(_, author)| *author).collect::<HashSet<_>>() {
        if author != caller.user_id {
            may.insert(author, is_above(&mut tx, &access, channel_id, author).await?);
        }
    }
    let ids: Vec<Uuid> = found
        .into_iter()
        .filter(|(_, author)| author.is_none_or(|author| may[&author]))
        .map(|(id, _)| id)
        .collect();
    let new: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM messages WHERE id = ANY($1) AND deleted_at IS NULL",
    )
    .bind(&ids)
    .fetch_one(&mut *tx)
    .await?;
    if new > 0 {
        allowance(&mut tx, &access, new).await?;
    }
    deletion.erase(&mut tx, &access, &ids).await?;
    // Those that a report hid are deleted already. Now nobody can show them again.
    for query in [
        "DELETE FROM hidden_messages WHERE message_id = ANY($1)",
        "DELETE FROM refused_quotes WHERE message_id = ANY($1)",
    ] {
        sqlx::query(query).bind(&ids).execute(&mut *tx).await?;
    }
    tx.commit().await?;
    app.wake_file_removal();
    let deleted: HashSet<Uuid> = ids.into_iter().collect();
    app.ai.line.forget(|question| deleted.contains(&question.id));
    let kept = body.message_ids.into_iter().filter(|id| !deleted.contains(id)).collect();
    Ok(Json(Done { kept_ids: Some(kept), ..deletion.done() }))
}

/// The channels that the caller can see, and those where they may delete this person's messages,
/// which takes a higher rank there. Fails if there are none of those.
async fn channels(
    db: &mut PgConnection,
    access: &Access,
    user_id: Uuid,
) -> Result<(Vec<Uuid>, Vec<Uuid>)> {
    let person = Access::find(db, access.server_id, user_id).await?;
    if person.as_ref().is_some_and(|person| person.is_owner) {
        return Err(Error::Forbidden("Nobody ranks above the owner."));
    }
    // Whoever left ranks like someone without roles.
    let rank = |id| person.as_ref().map_or(0, |person| person.rank_in(id));
    let visible = access.visible_channels(db).await?;
    let may = |id: &Uuid| access.channel(*id).contains(Permissions::MANAGE_MESSAGES);
    let mut channels: Vec<Uuid> = visible.iter().copied().filter(may).collect();
    if channels.is_empty() {
        access.require(Permissions::MANAGE_MESSAGES)?;
        return Err(Error::Forbidden("You do not have permission to do that."));
    }
    let first = channels[0];
    channels.retain(|id| access.rank_in(*id) > rank(*id));
    if channels.is_empty() {
        access.require_above_in(first, rank(first))?;
    }
    Ok((visible, channels))
}

async fn is_above(
    db: &mut PgConnection,
    access: &Access,
    channel_id: Uuid,
    user_id: Uuid,
) -> Result<bool> {
    match access.require_above_member_in(db, Place::Channel(channel_id), user_id).await {
        Ok(()) => Ok(true),
        Err(Error::Forbidden(_)) => Ok(false),
        Err(error) => Err(error),
    }
}

/// How many more messages this account may delete now. Fails if that is less than `wanted`.
async fn allowance(db: &mut PgConnection, access: &Access, wanted: i64) -> Result<i64> {
    // Oldest first, with the seconds until each no longer counts.
    let recent: Vec<(i32, i64)> = sqlx::query_as(
        "SELECT messages,
             ceil(extract(epoch FROM created_at + interval '1 day' - now()))::bigint
         FROM deletions WHERE by_id = $1 AND server_id = $2
             AND created_at > now() - interval '1 day'
         ORDER BY created_at",
    )
    .bind(access.user_id)
    .bind(access.server_id)
    .fetch_all(db)
    .await?;
    let left = PER_DAY - recent.iter().map(|(messages, _)| i64::from(*messages)).sum::<i64>();
    if left >= wanted {
        return Ok(left);
    }
    let mut free = left;
    let wait = recent.iter().find(|(messages, _)| {
        free += i64::from(*messages);
        free >= wanted
    });
    Err(Error::DeletionLimit(wait.map_or(24 * 60 * 60, |(_, seconds)| *seconds)))
}

impl Deletion {
    /// Starts one, or goes on with it. Lock the server first.
    async fn start(
        db: &mut PgConnection,
        access: &Access,
        id: Uuid,
        written: Option<(Uuid, i32)>,
        channel_id: Option<Uuid>,
    ) -> Result<Self> {
        let (person_id, hours) = written.unzip();
        let known = "SELECT * FROM deletions WHERE id = $1";
        let known: Option<Self> = sqlx::query_as(known).bind(id).fetch_optional(&mut *db).await?;
        if let Some(known) = known {
            let is_same = (known.server_id, known.by_id) == (access.server_id, access.user_id)
                && (known.person_id, known.hours, known.channel_id)
                    == (person_id, hours, channel_id);
            let refusal = Error::Conflict("That id belongs to another request.");
            return if is_same { Ok(known) } else { Err(refusal) };
        }
        let new = sqlx::query_as(
            "INSERT INTO deletions (id, server_id, by_id, person_id, hours, channel_id)
             SELECT $1, $2, $3, $4, $5, $6
             WHERE $4 IS NULL OR EXISTS (SELECT FROM users WHERE id = $4) RETURNING *",
        )
        .bind(id)
        .bind(access.server_id)
        .bind(access.user_id)
        .bind(person_id)
        .bind(hours)
        .bind(channel_id)
        .fetch_one(db)
        .await?;
        Ok(new)
    }

    fn done(&self) -> Done {
        Done {
            messages: self.messages,
            files: self.files,
            has_more: false,
            kept: None,
            kept_ids: None,
        }
    }

    /// Deletes these messages, notes it in the log and tells everyone, one time for each channel.
    async fn erase(&mut self, db: &mut PgConnection, access: &Access, ids: &[Uuid]) -> Result<()> {
        let lines = file_versions::line_ids(db, ids).await?;
        let ids = [ids, &lines].concat();
        let deleted: Vec<(Uuid, Uuid, Option<Uuid>)> = sqlx::query_as(
            "UPDATE messages SET body = '', emoji = NULL, roll = NULL, form = NULL,
                 new_version = NULL, deleted_at = now()
             WHERE id = ANY($1) AND deleted_at IS NULL RETURNING id, channel_id, author_id",
        )
        .bind(ids)
        .fetch_all(&mut *db)
        .await?;
        let mut by_channel: BTreeMap<Uuid, (Vec<Uuid>, HashSet<Option<Uuid>>)> = BTreeMap::new();
        for (id, channel, author) in deleted {
            let (messages, authors) = by_channel.entry(channel).or_default();
            messages.push(id);
            authors.insert(author);
        }
        for (channel, (messages, authors)) in by_channel {
            let parts = messages::erase_parts(db, &messages).await?;
            let files = parts.files as i32;
            let author = authors.into_iter().collect::<Vec<_>>();
            let author = if let [one] = author[..] { one } else { None };
            self.note(db, access, channel, author, &messages, files).await?;
            parts.announce(db, access.server_id, channel).await?;
            // Lines about new versions can make it more than one batch.
            for messages in messages.chunks(BATCH as usize) {
                events::emit_deleted(db, access.server_id, channel, messages).await?;
            }
            self.messages += messages.len() as i32;
            self.files += files;
        }
        clubs::tidy(db, access.server_id).await?;
        sqlx::query("UPDATE deletions SET messages = $2, files = $3 WHERE id = $1")
            .bind(self.id)
            .bind(self.messages)
            .bind(self.files)
            .execute(db)
            .await?;
        Ok(())
    }

    /// Adds to the entry for this channel in the log. Never what a message said.
    async fn note(
        &self,
        db: &mut PgConnection,
        access: &Access,
        channel: Uuid,
        author: Option<Uuid>,
        messages: &[Uuid],
        files: i32,
    ) -> Result<()> {
        let entry: Option<Uuid> = sqlx::query_scalar(
            "UPDATE log SET details = details || jsonb_build_object(
                 'messages', (details->>'messages')::int + $3,
                 'files', (details->>'files')::int + $4)
             WHERE deletion_id = $1 AND channel_id = $2 RETURNING id",
        )
        .bind(self.id)
        .bind(channel)
        .bind(messages.len() as i32)
        .bind(files)
        .fetch_optional(&mut *db)
        .await?;
        let entry = match entry {
            Some(entry) => entry,
            None => {
                let entry = Entry::new("messages_deleted")
                    .place(Place::Channel(channel))
                    .person(author)
                    .detail("messages", messages.len())
                    .detail("files", files)
                    .detail_if("hours", self.hours)
                    .insert(db, access.server_id, Some(access.user_id))
                    .await?;
                sqlx::query("UPDATE log SET deletion_id = $2 WHERE id = $1")
                    .bind(entry)
                    .bind(self.id)
                    .execute(&mut *db)
                    .await?;
                entry
            }
        };
        sqlx::query("INSERT INTO log_messages (log_id, message_id) SELECT $1, unnest($2::uuid[])")
            .bind(entry)
            .bind(messages)
            .execute(db)
            .await?;
        Ok(())
    }
}
