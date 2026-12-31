//! Tells the devices that can take part what happened. All others hear nothing of it.

use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use super::{Kind, line::Entry};
use crate::{auth::Caller, error::Result, events};

/// Names what happened, and travels through the database. It holds no contents.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum News {
    Entry {
        conversation_id: Uuid,
        number: i64,
    },
    Changed {
        conversation_id: Uuid,
    },
    Read {
        conversation_id: Uuid,
        number: i64,
    },
    /// A file that was sent before its contents were here.
    File {
        conversation_id: Uuid,
        file_id: Uuid,
    },
    Device {
        session_id: Uuid,
    },
    StartedOver {
        session_id: Uuid,
    },
    Blocks,
}

/// What an app is told on `/live`.
#[derive(Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum ToApp {
    Direct { conversations: Vec<Standing> },
    DirectEntry { conversation_id: Uuid, entry: Entry },
    DirectChanged { conversation_id: Uuid },
    DirectRead { conversation_id: Uuid, number: i64 },
    DirectFile { conversation_id: Uuid, file_id: Uuid },
    DirectDevice { session_id: Uuid, name: String, state: String },
    DirectStartedOver { session_id: Uuid, name: String },
    BlocksChanged,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Standing {
    id: Uuid,
    last_number: i64,
}

pub async fn tell(db: &mut PgConnection, user: Uuid, news: News) -> Result<()> {
    events::tell_direct(db, &[user], news).await
}

/// Tells everyone in a conversation, apart from those who deleted the request.
pub async fn tell_all(db: &mut PgConnection, conversation: Uuid, news: News) -> Result<()> {
    let people: Vec<Uuid> = sqlx::query_scalar(
        "SELECT user_id FROM conversation_people WHERE conversation_id = $1 AND NOT declined",
    )
    .bind(conversation)
    .fetch_all(&mut *db)
    .await?;
    events::tell_direct(db, &people, news).await
}

/// Tells everyone who shares a conversation with this person that its devices changed.
pub async fn tell_everywhere(db: &mut PgConnection, user: Uuid) -> Result<()> {
    let conversations: Vec<Uuid> = sqlx::query_scalar(
        "SELECT conversation_id FROM conversation_people WHERE user_id = $1 AND NOT declined",
    )
    .bind(user)
    .fetch_all(&mut *db)
    .await?;
    for conversation_id in conversations {
        tell_all(db, conversation_id, News::Changed { conversation_id }).await?;
    }
    Ok(())
}

/// Tells everyone who can connect directly with this person now, or no longer, because of this
/// person's setting. Nobody else hears that it changed.
pub async fn tell_direct_changed(db: &mut PgConnection, user: Uuid) -> Result<()> {
    let conversations: Vec<Uuid> = sqlx::query_scalar(concat!(
        "SELECT c.id FROM conversations c WHERE c.kind = 'pair' AND $1 IN (c.pair_low, c.pair_high)
             AND NOT ",
        is_closed!(),
        " AND NOT EXISTS (SELECT FROM conversation_people p JOIN users u ON u.id = p.user_id
                 WHERE p.conversation_id = c.id AND (NOT p.accepted OR p.declined
                     OR (u.id <> $1 AND u.connect_directly IS NOT TRUE)))"
    ))
    .bind(user)
    .fetch_all(&mut *db)
    .await?;
    for conversation_id in conversations {
        tell_all(db, conversation_id, News::Changed { conversation_id }).await?;
    }
    Ok(())
}

pub async fn takes_part(db: &mut PgConnection, caller: Caller) -> Result<bool> {
    let query = "SELECT EXISTS (SELECT FROM direct_devices WHERE session_id = $1)";
    Ok(sqlx::query_scalar(query).bind(caller.session_id).fetch_one(db).await?)
}

/// What to tell this device, if anything.
pub async fn about(db: &mut PgConnection, caller: Caller, news: News) -> Result<Option<ToApp>> {
    if !takes_part(db, caller).await? {
        return Ok(None);
    }
    Ok(match news {
        News::Entry { conversation_id, number } => {
            super::line::entry(db, caller, conversation_id, number)
                .await?
                .map(|entry| ToApp::DirectEntry { conversation_id, entry })
        }
        News::Changed { conversation_id } => Some(ToApp::DirectChanged { conversation_id }),
        News::Read { conversation_id, number } => {
            Some(ToApp::DirectRead { conversation_id, number })
        }
        News::File { conversation_id, file_id } => {
            Some(ToApp::DirectFile { conversation_id, file_id })
        }
        News::Device { session_id } => {
            let found: Option<(String, String)> = sqlx::query_as(
                "SELECT s.device_name, d.state FROM direct_devices d
                 JOIN sessions s ON s.id = d.session_id
                 WHERE d.session_id = $1 AND d.user_id = $2",
            )
            .bind(session_id)
            .bind(caller.user_id)
            .fetch_optional(db)
            .await?;
            found.map(|(name, state)| ToApp::DirectDevice { session_id, name, state })
        }
        // The device that did it knows.
        News::StartedOver { session_id } if session_id == caller.session_id => None,
        News::StartedOver { session_id } => {
            let name: Option<String> =
                sqlx::query_scalar("SELECT device_name FROM sessions WHERE id = $1")
                    .bind(session_id)
                    .fetch_optional(db)
                    .await?;
            name.map(|name| ToApp::DirectStartedOver { session_id, name })
        }
        News::Blocks => Some(ToApp::BlocksChanged),
    })
}

/// How far every conversation of this device is, for when it connects.
pub async fn standing(db: &mut PgConnection, caller: Caller) -> Result<Option<ToApp>> {
    if !takes_part(db, caller).await? {
        return Ok(None);
    }
    let conversations = sqlx::query_as(
        "SELECT c.id, c.last_number FROM conversations c
         JOIN conversation_people p ON p.conversation_id = c.id
         WHERE p.user_id = $1 AND NOT p.declined AND EXISTS (
             SELECT FROM direct_members m WHERE m.conversation_id = c.id AND m.session_id = $2
             UNION ALL
             SELECT FROM direct_devices d WHERE d.session_id = $2 AND d.state = 'approved')
         ORDER BY c.id",
    )
    .bind(caller.user_id)
    .bind(caller.session_id)
    .fetch_all(db)
    .await?;
    Ok(Some(ToApp::Direct { conversations }))
}

/// What a phone in the background shows for one conversation. This server has no text.
#[derive(Clone, PartialEq, Serialize, sqlx::FromRow)]
pub struct Notice {
    conversation_id: Uuid,
    kind: Kind,
    /// Empty for a request.
    author_name: String,
    number: i64,
    request: bool,
}

/// Everything unread from the last day that the person wants to hear of. A request counts
/// once, however many messages it has.
pub async fn notices(db: &mut PgConnection, caller: Caller) -> Result<Vec<Notice>> {
    let notices = sqlx::query_as(
        "SELECT c.id AS conversation_id, c.kind, NOT p.accepted AS request, e.number,
             CASE WHEN p.accepted THEN a.display_name ELSE '' END AS author_name
         FROM conversation_people p
         JOIN users u ON u.id = p.user_id AND NOT u.do_not_disturb
         JOIN direct_devices d ON d.session_id = $2 AND d.state = 'approved'
         JOIN conversations c ON c.id = p.conversation_id AND c.kind <> 'own'
         CROSS JOIN LATERAL (
             SELECT e.number, e.user_id, e.sent_at FROM direct_entries e
             WHERE e.conversation_id = c.id AND e.number > p.read AND e.kind = 'message'
                 AND NOT e.quiet AND e.user_id <> $1 AND e.sent_at > now() - interval '1 day'
                 AND NOT EXISTS (SELECT FROM whisper_blocks b
                     WHERE b.user_id = $1 AND b.blocked_id = e.user_id)
             ORDER BY CASE WHEN p.accepted THEN -e.number ELSE e.number END LIMIT 1) e
         JOIN users a ON a.id = e.user_id
         WHERE p.user_id = $1 AND NOT p.declined AND p.level = 'all'
         ORDER BY e.sent_at DESC, c.id LIMIT 20",
    )
    .bind(caller.user_id)
    .bind(caller.session_id)
    .fetch_all(db)
    .await?;
    Ok(notices)
}
