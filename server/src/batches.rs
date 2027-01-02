//! Reads new events for live connections. Everyone connected to a server needs the same
//! events at the same moment, so they share one read. What each person may see is up to
//! `live`: a batch holds every channel's messages.

use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};

use sqlx::PgPool;
use tokio::sync::OnceCell;
use uuid::Uuid;

use crate::{
    error::Result,
    messages::{self, Message},
};

const SIZE: i64 = 200;
/// Long enough for every connection to pick a batch up. Short, because a message in it
/// may have been edited or deleted since.
const SHARED_FOR: Duration = Duration::from_secs(1);

#[derive(sqlx::FromRow)]
pub struct Row {
    pub seq: i64,
    pub kind: String,
    /// Set for whatever only people who can see the channel may get, such as messages.
    pub channel_id: Option<Uuid>,
    pub subject_id: Option<Uuid>,
    /// Instead of that, for an event about many messages.
    pub subject_ids: Option<Vec<Uuid>>,
}

impl Row {
    pub fn is_message(&self) -> bool {
        self.channel_id.is_some() && self.kind.starts_with("message_")
    }
}

pub struct Batch {
    /// In order, without gaps.
    pub rows: Vec<Row>,
    /// As they were when the batch was read, by id. Everyone shares them, so
    /// `Message::seen_by` has to follow.
    pub messages: HashMap<Uuid, Arc<Message>>,
    /// For replies in `subject_ids`: which message started the thread.
    pub roots: HashMap<Uuid, Uuid>,
}

impl Batch {
    /// Reads the events after `cursor`.
    pub async fn read(db: &PgPool, server_id: Uuid, cursor: i64) -> Result<Self> {
        // One view of the database for both reads, so that a message is not newer than the
        // events that decide who may see it.
        let mut db = db.begin_with("BEGIN ISOLATION LEVEL REPEATABLE READ, READ ONLY").await?;
        let rows: Vec<Row> = sqlx::query_as(
            "SELECT seq, kind, channel_id, subject_id, subject_ids FROM events
             WHERE server_id = $1 AND seq > $2 ORDER BY seq LIMIT $3",
        )
        .bind(server_id)
        .bind(cursor)
        .bind(SIZE)
        .fetch_all(&mut *db)
        .await?;
        let ids: Vec<Uuid> =
            rows.iter().filter(|row| row.is_message()).filter_map(|row| row.subject_id).collect();
        let messages =
            if ids.is_empty() { vec![] } else { messages::by_ids(&mut db, &ids, None).await? };
        let many: Vec<Uuid> = rows.iter().filter_map(|r| r.subject_ids.clone()).flatten().collect();
        let roots: Vec<(Uuid, Uuid)> = if many.is_empty() {
            vec![]
        } else {
            sqlx::query_as(
                "SELECT id, thread_root_id FROM messages
                 WHERE id = ANY($1) AND thread_root_id IS NOT NULL",
            )
            .bind(many)
            .fetch_all(&mut *db)
            .await?
        };
        db.commit().await?;
        let messages = messages.into_iter().map(|m| (m.id, Arc::new(m))).collect();
        Ok(Self { rows, messages, roots: roots.into_iter().collect() })
    }

    /// Whether there may be more events after these.
    pub fn is_full(&self) -> bool {
        self.rows.len() as i64 == SIZE
    }

    /// Whether these are all about messages or something else in a channel, and go up to event
    /// `newest`. Anything else may have changed what people can see.
    pub fn only_in_channels_up_to(&self, newest: i64) -> bool {
        self.rows.last().is_some_and(|row| row.seq >= newest)
            && self.rows.iter().all(|row| row.channel_id.is_some())
    }
}

/// A server, the last event that a connection has, and the one it was woken for.
type Key = (Uuid, i64, i64);

#[derive(Default)]
pub struct Batches(Mutex<HashMap<Key, Shared>>);

struct Shared {
    since: Instant,
    batch: Arc<OnceCell<Arc<Batch>>>,
}

impl Batches {
    /// Like `Batch::read`, but one read serves everyone who was woken by event `newest`
    /// and had seen the same events before it.
    pub async fn get(
        &self,
        db: &PgPool,
        server_id: Uuid,
        cursor: i64,
        newest: i64,
    ) -> Result<Arc<Batch>> {
        let cell = {
            let mut shared = self.0.lock().unwrap_or_else(|e| e.into_inner());
            shared.retain(|_, s| s.since.elapsed() < SHARED_FOR);
            let new = || Shared { since: Instant::now(), batch: Arc::default() };
            Arc::clone(&shared.entry((server_id, cursor, newest)).or_insert_with(new).batch)
        };
        let read = async || Batch::read(db, server_id, cursor).await.map(Arc::new);
        cell.get_or_try_init(read).await.cloned()
    }
}
