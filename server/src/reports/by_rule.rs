//! Entries among the reports that a rule for messages made. Nobody sent them, so they have no
//! reason and no words of a reporter. What one person wrote in one channel against one rule stays
//! a single entry for an hour, so that a raid doesn't fill the list. Each channel has its own,
//! because `readable` decides by the channel who may know of it.

use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use super::{Kind, Target, copy_files, handlers, insert, readable};
use crate::{
    access::Access,
    error::Result,
    events::{self, Personal},
    message_rules,
};

/// How many messages an entry keeps, the newest.
const KEPT: i64 = 5;

pub struct Found<'a> {
    pub rule: message_rules::Kind,
    pub channel_id: Uuid,
    /// Empty for one that was held back.
    pub message_id: Option<Uuid>,
    pub text: &'a str,
    /// The names of its files.
    pub files: &'a [String],
}

/// Keeps what this person wrote, and tells those who read reports. Lock the server first.
pub async fn add(db: &mut PgConnection, access: &Access, found: Found<'_>) -> Result<()> {
    // Not one whose message is hidden: that one has to stay with it.
    let open: Option<Uuid> = sqlx::query_scalar(
        "SELECT id FROM reports r
         WHERE server_id = $1 AND user_id = $2 AND rule = $3 AND channel_id = $4
             AND closed_at IS NULL AND NOT for_host
             AND created_at > clock_timestamp() - interval '1 hour'
             AND NOT EXISTS (SELECT FROM hidden_messages h WHERE h.report_id = r.id)
         ORDER BY created_at DESC LIMIT 1",
    )
    .bind(access.server_id)
    .bind(access.user_id)
    .bind(found.rule)
    .bind(found.channel_id)
    .fetch_optional(&mut *db)
    .await?;
    let id = match open {
        Some(id) => {
            sqlx::query(
                "UPDATE reports SET times = times + 1, body = $2, message_id = $3,
                     sent_at = clock_timestamp()
                 WHERE id = $1",
            )
            .bind(id)
            .bind(found.text)
            .bind(found.message_id)
            .execute(&mut *db)
            .await?;
            sqlx::query("DELETE FROM report_files WHERE report_id = $1")
                .bind(id)
                .execute(&mut *db)
                .await?;
            copy_files(db, id, found.message_id).await?;
            id
        }
        None => {
            let target = Target {
                kind: Kind::Message,
                user_id: access.user_id,
                channel_id: Some(found.channel_id),
                message_id: found.message_id,
                file_id: None,
                body: found.text.to_owned(),
                sent_at: Some(OffsetDateTime::now_utc()),
            };
            let id = insert(db, access, &target, false, &[]).await?;
            sqlx::query("UPDATE reports SET rule = $2 WHERE id = $1")
                .bind(id)
                .bind(found.rule)
                .execute(&mut *db)
                .await?;
            id
        }
    };
    sqlx::query(
        "INSERT INTO report_messages (report_id, message_id, body, files, was_held)
         VALUES ($1, $2, $3, $4, $5)",
    )
    .bind(id)
    .bind(found.message_id)
    .bind(found.text)
    .bind(found.files)
    .bind(found.message_id.is_none())
    .execute(&mut *db)
    .await?;
    sqlx::query(
        "DELETE FROM report_messages WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM report_messages WHERE report_id = $1
             ORDER BY sent_at DESC OFFSET $2))",
    )
    .bind(id)
    .bind(KEPT)
    .execute(&mut *db)
    .await?;
    tell(db, access, found.rule, id, open.is_none()).await
}

/// Like `tell_readers`. Someone who already had an entry about the same person and rule in this
/// hour, from another channel, only loads the list again.
async fn tell(
    db: &mut PgConnection,
    access: &Access,
    rule: message_rules::Kind,
    report_id: Uuid,
    is_new: bool,
) -> Result<()> {
    let server_id = access.server_id;
    let before: Vec<Uuid> = sqlx::query_scalar(
        "SELECT id FROM reports
         WHERE server_id = $1 AND user_id = $2 AND rule = $3 AND id <> $4
             AND created_at > clock_timestamp() - interval '1 hour'",
    )
    .bind(server_id)
    .bind(access.user_id)
    .bind(rule)
    .bind(report_id)
    .fetch_all(&mut *db)
    .await?;
    let people: Vec<Uuid> = handlers(db, server_id).await?.into_iter().map(|h| h.user_id).collect();
    for reader in Access::find_all(db, server_id, &people).await?.into_values() {
        if readable(db, &reader, Some(report_id)).await?.is_empty() {
            continue;
        }
        let mut is_new = is_new;
        for id in &before {
            is_new = is_new && readable(db, &reader, Some(*id)).await?.is_empty();
        }
        let change = Personal::ReportsChanged { server_id, is_new };
        events::tell_person(db, reader.user_id, change).await?;
    }
    Ok(())
}
