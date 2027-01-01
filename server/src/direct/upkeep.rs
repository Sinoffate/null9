//! Takes out devices that are gone, and deletes what nobody needs any more.

use std::{collections::HashMap, time::Duration};

use null9_call_keys::Identity;
use sqlx::{PgConnection, PgPool};
use tokio::{sync::broadcast::error::RecvError, time};
use uuid::Uuid;

use super::{Contents, Entry, News, Now, append, load_group, lock, news, places, saved};
use crate::{App, error::Result, events::Wake, keys::ServerKey};

/// How often to look for sign-ins that ran out.
const EVERY: Duration = Duration::from_secs(60);
/// How often to look for places that nobody has filled.
const PLACES_EVERY: Duration = Duration::from_secs(5);
/// What may wait in one conversation for the device that is furthest behind.
const MOST_ENTRIES: i64 = 10_000;
const MOST_BYTES: i64 = 50_000_000;
/// Counting them takes a moment, so not for every entry.
const COUNT_EVERY: i64 = 64;

#[derive(sqlx::FromRow)]
struct Member {
    user_id: Uuid,
    session_id: Uuid,
    is_there: bool,
    is_going: bool,
    /// The entry that it could not use.
    stuck_at: Option<i64>,
}

/// Proposes to remove every device that has no sign-in any more, whose person has left, or
/// that asked to be put back. Returns true if that changed the line, or if the group is lost
/// because nobody is left who could go on with it. The conversation has to be locked.
pub async fn settle(db: &mut PgConnection, server: &ServerKey, id: Uuid) -> Result<bool> {
    let group: Option<(Uuid, i64)> =
        sqlx::query_as("SELECT group_id, epoch FROM direct_groups WHERE conversation_id = $1")
            .bind(id)
            .fetch_optional(&mut *db)
            .await?;
    let Some((group_id, epoch)) = group else { return Ok(false) };
    let members: Vec<Member> = sqlx::query_as(concat!(
        "SELECT m.user_id, m.session_id, m.is_going, ",
        is_there!(),
        " AS is_there, (SELECT number FROM direct_put_back b
             WHERE (b.conversation_id, b.session_id) = (m.conversation_id, m.session_id))
             AS stuck_at
         FROM direct_members m WHERE m.conversation_id = $1 ORDER BY m.session_id"
    ))
    .bind(id)
    .fetch_all(&mut *db)
    .await?;
    if is_lost(&members) {
        give_up(db, id).await?;
        return Ok(true);
    }
    let must_go = |m: &&Member| !m.is_going && (!m.is_there || m.stuck_at.is_some());
    let leaving: Vec<&Member> = members.iter().filter(must_go).collect();
    if leaving.is_empty() {
        return Ok(false);
    }
    let mut group = load_group(db, id, group_id).await?;
    for member in &leaving {
        let device = Identity { user: member.user_id, session: member.session_id };
        let Some(proposal) = group.propose_remove(server, device)? else { continue };
        let entry = Entry {
            kind: "proposal",
            now: Now { group_id, epoch },
            from: None,
            nonce: None,
            is_quiet: true,
            contents: Contents::Here(&proposal),
            file_ids: &[],
        };
        append(db, id, entry).await?;
    }
    keep_proposals(db, id, &group).await?;
    let leaving: Vec<Uuid> = leaving.iter().map(|member| member.session_id).collect();
    sqlx::query(
        "UPDATE direct_members SET is_going = true
         WHERE conversation_id = $1 AND session_id = ANY($2)",
    )
    .bind(id)
    .bind(leaving)
    .execute(&mut *db)
    .await?;
    news::tell_all(db, id, News::Changed { conversation_id: id }).await?;
    Ok(true)
}

/// Stores a group to which proposals were added.
pub async fn keep_proposals(
    db: &mut PgConnection,
    id: Uuid,
    group: &super::group::Group,
) -> Result<()> {
    sqlx::query(
        "UPDATE direct_groups SET state = $2, has_proposals = true WHERE conversation_id = $1",
    )
    .bind(id)
    .bind(saved(group)?)
    .execute(db)
    .await?;
    Ok(())
}

/// True when no working device is left, or more than half of them can't use the same entry.
/// Then that entry is broken and not the devices.
fn is_lost(members: &[Member]) -> bool {
    let there: Vec<&Member> = members.iter().filter(|member| member.is_there).collect();
    let mut stuck: HashMap<i64, usize> = HashMap::new();
    for number in there.iter().filter_map(|member| member.stuck_at) {
        *stuck.entry(number).or_default() += 1;
    }
    there.iter().all(|member| member.stuck_at.is_some() || member.is_going)
        || stuck.values().any(|count| count * 2 > there.len())
}

/// Forgets the group, so that the next app makes a new one. What is in the line can still be
/// fetched until then.
async fn give_up(db: &mut PgConnection, id: Uuid) -> Result<()> {
    for query in [
        "DELETE FROM direct_groups WHERE conversation_id = $1",
        "DELETE FROM direct_put_back WHERE conversation_id = $1",
        concat!("DELETE FROM direct_members m WHERE m.conversation_id = $1 AND NOT ", is_there!()),
    ] {
        sqlx::query(query).bind(id).execute(&mut *db).await?;
    }
    news::tell_all(db, id, News::Changed { conversation_id: id }).await
}

/// Deletes the entries that every device has. A device that has to be put back can't use them,
/// and someone who deleted the request doesn't want them.
pub async fn trim(db: &mut PgConnection, id: Uuid) -> Result<()> {
    let trimmed = sqlx::query(concat!(
        "DELETE FROM direct_entries e WHERE e.conversation_id = $1
             AND e.number <= (SELECT coalesce(min(greatest(m.have, m.joined_at)), 9e18::bigint)
                 FROM direct_members m WHERE m.conversation_id = $1 AND ",
        is_there!(),
        " AND NOT ",
        is_put_back!(),
        " AND NOT EXISTS (SELECT FROM conversation_people p
                     WHERE p.conversation_id = $1 AND p.user_id = m.user_id AND p.declined))
             AND NOT (e.kind = 'proposal' AND EXISTS (SELECT FROM direct_groups g
                 WHERE (g.conversation_id, g.group_id, g.epoch)
                     = (e.conversation_id, e.group_id, e.epoch)))"
    ))
    .bind(id)
    .execute(&mut *db)
    .await?;
    if trimmed.rows_affected() > 0 {
        // Those that only stayed because the place of their message was empty.
        let query = concat!(
            "DELETE FROM files f WHERE f.conversation_id = $1 AND f.sent_direct AND NOT ",
            is_waited_for!()
        );
        sqlx::query(query).bind(id).execute(db).await?;
    }
    Ok(())
}

/// When too much waits, stops waiting for the device that is furthest behind.
pub async fn make_room(
    db: &mut PgConnection,
    server: &ServerKey,
    id: Uuid,
    number: i64,
) -> Result<()> {
    if number % COUNT_EVERY != 0 {
        return Ok(());
    }
    let (entries, bytes): (i64, i64) = sqlx::query_as(
        "SELECT count(*), coalesce(sum(octet_length(data)), 0)::bigint FROM direct_entries
         WHERE conversation_id = $1",
    )
    .bind(id)
    .fetch_one(&mut *db)
    .await?;
    if entries <= MOST_ENTRIES && bytes <= MOST_BYTES {
        return Ok(());
    }
    sqlx::query(concat!(
        "INSERT INTO direct_put_back (conversation_id, session_id, number)
         SELECT m.conversation_id, m.session_id, m.have FROM direct_members m
         JOIN direct_devices d ON d.session_id = m.session_id
         WHERE m.conversation_id = $1 AND ",
        is_there!(),
        " AND NOT ",
        is_put_back!(),
        " ORDER BY m.have LIMIT 1"
    ))
    .bind(id)
    .execute(&mut *db)
    .await?;
    settle(db, server, id).await?;
    trim(db, id).await
}

/// Keeps conversations in line with who is signed in, for ever.
pub async fn watch(app: App) {
    let Some(server) = app.keys.server.clone() else { return };
    let mut wakes = app.wakes.subscribe();
    let mut ticks = time::interval(EVERY);
    let mut places = time::interval(PLACES_EVERY);
    places.set_missed_tick_behavior(time::MissedTickBehavior::Delay);
    ticks.set_missed_tick_behavior(time::MissedTickBehavior::Delay);
    loop {
        let whose = tokio::select! {
            _ = ticks.tick() => None,
            _ = places.tick() => {
                if let Err(error) = places::end_old(&app.db).await {
                    tracing::warn!(?error, "could not look for old places, trying again");
                }
                continue;
            }
            wake = wakes.recv() => match wake {
                Ok(Wake::User(user)) => Some(user),
                Ok(Wake::Missed) | Err(RecvError::Lagged(_)) => None,
                Ok(_) => continue,
                Err(RecvError::Closed) => return,
            },
        };
        if let Err(error) = settle_all(&app.db, &server, whose).await {
            tracing::warn!(?error, "could not take devices out of conversations, trying again");
        }
    }
}

/// Settles every conversation with a device in it that has to go, of one person or of anyone.
pub async fn settle_all(db: &PgPool, server: &ServerKey, whose: Option<Uuid>) -> Result<()> {
    let conversations: Vec<Uuid> = sqlx::query_scalar(concat!(
        "SELECT DISTINCT m.conversation_id FROM direct_members m
         JOIN direct_groups g ON g.conversation_id = m.conversation_id
         WHERE ($1::uuid IS NULL OR m.user_id = $1) AND NOT m.is_going AND (NOT ",
        is_there!(),
        " OR ",
        is_put_back!(),
        ")"
    ))
    .bind(whose)
    .fetch_all(db)
    .await?;
    for id in conversations {
        // One that keeps failing must not hold up the others.
        if let Err(error) = settle_one(db, server, id).await {
            tracing::warn!(?error, "could not take a device out of a conversation, trying again");
        }
    }
    Ok(())
}

async fn settle_one(db: &PgPool, server: &ServerKey, id: Uuid) -> Result<()> {
    let mut tx = db.begin().await?;
    lock(&mut tx, id).await?;
    settle(&mut tx, server, id).await?;
    trim(&mut tx, id).await?;
    tx.commit().await?;
    Ok(())
}

/// Takes someone who deletes their account out of everything. The rest goes with their
/// sign-ins. Call it before those are deleted.
pub async fn account_closes(db: &mut PgConnection, user: Uuid) -> Result<()> {
    let ids: Vec<Uuid> = sqlx::query_scalar(
        "SELECT c.id FROM conversations c JOIN conversation_people p ON p.conversation_id = c.id
         WHERE p.user_id = $1 ORDER BY c.id FOR NO KEY UPDATE OF c",
    )
    .bind(user)
    .fetch_all(&mut *db)
    .await?;
    for &conversation_id in &ids {
        news::tell_all(db, conversation_id, News::Changed { conversation_id }).await?;
    }
    for query in [
        // Empty ones stay, or the numbers would have gaps. Commits stay as they are, because
        // nobody could go on without them.
        "UPDATE direct_entries SET kind = 'erased', user_id = NULL, session_id = NULL,
             nonce = NULL, data = '', sha256 = NULL, size = NULL, file_ids = '{}'
         WHERE user_id = $1 AND kind = 'message'",
        "DELETE FROM files WHERE uploader_id = $1 AND channel_id IS NULL",
        "DELETE FROM locked_backups WHERE user_id = $1",
        "DELETE FROM conversations c USING conversation_people p
         WHERE p.conversation_id = c.id AND p.user_id = $1 AND c.kind <> 'group'",
        "DELETE FROM conversation_people WHERE user_id = $1",
    ] {
        sqlx::query(query).bind(user).execute(&mut *db).await?;
    }
    sqlx::query(
        "DELETE FROM conversations c WHERE c.id = ANY($1)
             AND NOT EXISTS (SELECT FROM conversation_people p WHERE p.conversation_id = c.id)",
    )
    .bind(ids)
    .execute(db)
    .await?;
    Ok(())
}

/// Deletes what is too old, a few at a time.
pub async fn clean_up(db: &PgPool) -> sqlx::Result<()> {
    for query in [
        // Nobody has used a removal for so long that nobody is left who could.
        "DELETE FROM direct_groups WHERE conversation_id = ANY(ARRAY(
             SELECT g.conversation_id FROM direct_groups g JOIN direct_entries e
                 ON (e.conversation_id, e.group_id, e.epoch) = (g.conversation_id, g.group_id, g.epoch)
             WHERE e.kind = 'proposal' AND e.sent_at < now() - interval '30 days' LIMIT 1000))",
        concat!(
            "DELETE FROM direct_members m WHERE NOT ",
            is_there!(),
            " AND NOT EXISTS (SELECT FROM direct_groups g
                 WHERE g.conversation_id = m.conversation_id)"
        ),
        "DELETE FROM direct_entries WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM direct_entries WHERE sent_at < now() - interval '30 days' LIMIT 1000))",
        "DELETE FROM direct_nonces WHERE ctid = ANY(ARRAY(
             SELECT ctid FROM direct_nonces WHERE sent_at < now() - interval '30 days' LIMIT 5000))",
        "UPDATE direct_members SET welcome = NULL
         WHERE welcome IS NOT NULL AND added_at < now() - interval '30 days'",
        "DELETE FROM direct_handouts WHERE made_at < now() - interval '10 minutes'",
        "DELETE FROM direct_key_packages WHERE expires_at < now()",
        "DELETE FROM direct_missed_calls WHERE called_at < now() - interval '30 days'",
        // Copies of the history for a new device.
        "DELETE FROM files f USING conversations c WHERE c.id = f.conversation_id
             AND c.kind = 'own' AND f.created_at < now() - interval '7 days'",
        // Every device has them, or they waited long enough.
        concat!(
            "DELETE FROM files f WHERE f.sent_direct AND (NOT ",
            is_waited_for!(),
            " OR f.created_at < now() - interval '30 days')"
        ),
    ] {
        while sqlx::query(query).execute(db).await?.rows_affected() > 0 {}
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn device(is_there: bool, stuck_at: Option<i64>) -> Member {
        let id = Uuid::new_v4();
        Member { user_id: id, session_id: id, is_there, is_going: false, stuck_at }
    }

    #[test]
    fn a_group_is_lost_when_nobody_can_go_on() {
        let (fine, stuck, gone) =
            (|| device(true, None), |at| device(true, Some(at)), || device(false, None));
        assert!(!is_lost(&[fine()]));
        assert!(!is_lost(&[fine(), stuck(3)]));
        assert!(!is_lost(&[fine(), stuck(3), gone(), gone()]));
        // More than half of those that are there can't use the same entry.
        assert!(is_lost(&[fine(), stuck(3), stuck(3)]));
        assert!(!is_lost(&[fine(), stuck(3), stuck(4)]));
        assert!(is_lost(&[stuck(3), stuck(4)]));
        assert!(is_lost(&[gone(), gone()]) && is_lost(&[stuck(3), gone()]));
    }
}
