//! Who may write to whom, and which devices wait to be let into a conversation.

use std::collections::HashMap;

use serde::Serialize;
use sqlx::PgConnection;
use uuid::Uuid;

use super::NOT_REACHABLE;
use crate::error::Result;

/// What decides whether someone can be reached. All of it is looked up for everyone, also for
/// an id that never was, so that a refusal takes as long whatever its reason.
#[derive(sqlx::FromRow)]
struct Reach {
    user_id: Uuid,
    exists: bool,
    /// By either of the two.
    is_blocked: bool,
    shares_a_server: bool,
    has_device: bool,
    takes_everyone: bool,
    takes_nobody_new: bool,
    /// They write with each other already.
    has_accepted: bool,
    are_friends: bool,
}

/// Checks that this person can write to all of these, and gives for each whether they take
/// the messages without being asked first.
pub async fn reach(
    db: &mut PgConnection,
    from: Uuid,
    people: &[Uuid],
) -> Result<HashMap<Uuid, bool>> {
    let found: Vec<Reach> = sqlx::query_as(
        "SELECT t.id AS user_id,
             EXISTS (SELECT FROM users u WHERE u.id = t.id AND NOT u.being_deleted) AS exists,
             EXISTS (SELECT FROM whisper_blocks b WHERE (b.user_id, b.blocked_id) = (t.id, $1)
                 OR (b.user_id, b.blocked_id) = ($1, t.id)) AS is_blocked,
             EXISTS (SELECT FROM members a JOIN members b USING (server_id)
                 WHERE a.user_id = $1 AND b.user_id = t.id) AS shares_a_server,
             EXISTS (SELECT FROM direct_devices d JOIN sessions s ON s.id = d.session_id
                 JOIN direct_key_packages k ON k.session_id = d.session_id
                 WHERE d.user_id = t.id AND d.state = 'approved' AND s.lasts_until > now()
                     AND k.expires_at > now() + interval '25 hours') AS has_device,
             EXISTS (SELECT FROM users u WHERE u.id = t.id AND u.who_may_write = 'everyone')
                 AS takes_everyone,
             EXISTS (SELECT FROM users u WHERE u.id = t.id AND u.who_may_write = 'nobody')
                 AS takes_nobody_new,
             EXISTS (SELECT FROM conversations c
                 JOIN conversation_people p ON p.conversation_id = c.id
                 WHERE c.pair_low = least(t.id, $1) AND c.pair_high = greatest(t.id, $1)
                     AND p.user_id = t.id AND p.accepted) AS has_accepted,
             EXISTS (SELECT FROM friends f WHERE f.low = least(t.id, $1)
                 AND f.high = greatest(t.id, $1)) AS are_friends
         FROM unnest($2::uuid[]) AS t (id)",
    )
    .bind(from)
    .bind(people)
    .fetch_all(db)
    .await?;
    // Friends both agreed to it.
    let is_known = |r: &Reach| r.has_accepted || r.are_friends;
    let can = |r: &Reach| {
        r.exists
            && !r.is_blocked
            && r.shares_a_server
            && r.has_device
            && (!r.takes_nobody_new || is_known(r))
    };
    if !found.iter().all(can) {
        return Err(NOT_REACHABLE);
    }
    Ok(found.iter().map(|r| (r.user_id, r.takes_everyone || is_known(r))).collect())
}

/// Keeps these accounts from being deleted until the transaction ends. Fails if one is gone.
pub async fn hold(db: &mut PgConnection, people: &[Uuid]) -> Result<()> {
    let held: Vec<Uuid> = sqlx::query_scalar(
        "SELECT id FROM users WHERE id = ANY($1) AND NOT being_deleted ORDER BY id FOR KEY SHARE",
    )
    .bind(people)
    .fetch_all(db)
    .await?;
    if held.len() == people.len() { Ok(()) } else { Err(NOT_REACHABLE) }
}

#[derive(Clone, Copy, Debug, PartialEq, sqlx::Type, Serialize)]
#[sqlx(type_name = "text", rename_all = "snake_case")]
#[serde(rename_all = "snake_case")]
pub enum Reason {
    /// One of the person's own devices should add it.
    New,
    /// None of the person's approved devices is there to add it.
    StartedOver,
    /// It asked for this.
    PutBack,
}

/// A device that should be in the group of a conversation, and is not.
#[derive(Clone, Copy, sqlx::FromRow, Serialize)]
pub struct Waiting {
    #[serde(skip)]
    pub conversation_id: Uuid,
    pub user_id: Uuid,
    pub session_id: Uuid,
    pub reason: Reason,
}

impl Waiting {
    /// Whether a device of this person may add it.
    pub fn may_be_added_by(&self, user: Uuid) -> bool {
        self.user_id == user || self.reason != Reason::New
    }
}

/// Everyone's devices that wait in these conversations. Someone who deleted a request looks
/// like someone whose new devices have not been used yet.
pub async fn waiting(db: &mut PgConnection, conversations: &[Uuid]) -> Result<Vec<Waiting>> {
    let waiting = sqlx::query_as(
        "SELECT c.id AS conversation_id, d.user_id, d.session_id,
             CASE WHEN b.session_id IS NOT NULL THEN 'put_back'
                 WHEN c.kind = 'own' OR EXISTS (SELECT FROM direct_members o
                     JOIN direct_devices od ON od.session_id = o.session_id
                     JOIN sessions os ON os.id = o.session_id
                     WHERE o.conversation_id = c.id AND o.user_id = d.user_id AND NOT o.is_going
                         AND od.state = 'approved' AND os.lasts_until > now()) THEN 'new'
                 ELSE 'started_over' END AS reason
         FROM conversations c JOIN conversation_people p ON p.conversation_id = c.id
         JOIN direct_devices d ON d.user_id = p.user_id
         JOIN sessions s ON s.id = d.session_id
         LEFT JOIN direct_groups g ON g.conversation_id = c.id
         LEFT JOIN direct_members m ON m.conversation_id = c.id AND m.session_id = d.session_id
         LEFT JOIN direct_put_back b ON b.conversation_id = c.id AND b.session_id = d.session_id
         WHERE c.id = ANY($1) AND NOT p.declined AND s.lasts_until > now()
             AND (d.state = 'approved' OR c.kind = 'own' AND d.state = 'waiting')
             AND (m.session_id IS NULL OR b.session_id IS NOT NULL OR g.conversation_id IS NULL)
             AND EXISTS (SELECT FROM direct_key_packages k WHERE k.session_id = d.session_id
                 AND k.expires_at > now() + interval '25 hours')
         ORDER BY c.id, d.session_id",
    )
    .bind(conversations)
    .fetch_all(db)
    .await?;
    Ok(waiting)
}

/// Whether the devices of the two may connect directly.
pub async fn is_direct(db: &mut PgConnection, conversation: Uuid) -> Result<bool> {
    let query = concat!("SELECT ", is_direct!(), " FROM conversations c WHERE c.id = $1");
    Ok(sqlx::query_scalar(query).bind(conversation).fetch_one(db).await?)
}

/// True when nobody can write in a pair: one of the two has left or blocked the other, or they
/// have no server in common any more.
pub async fn is_closed(db: &mut PgConnection, conversation: Uuid) -> Result<bool> {
    let query = concat!("SELECT ", is_closed!(), " FROM conversations c WHERE c.id = $1");
    Ok(sqlx::query_scalar(query).bind(conversation).fetch_one(db).await?)
}
