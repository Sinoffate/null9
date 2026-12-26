//! Emoji that people put under a message.

use std::collections::HashMap;

use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    log::Entry,
    messages::{self, Message},
    overrides::Place,
    permissions::Permissions,
};

type State = axum::extract::State<App>;

/// How many different emoji one message can have.
const KINDS_PER_MESSAGE: i64 = 20;

/// How many people a message names for each emoji. `list` names all of them.
const PEOPLE_SHOWN: i32 = 10;

#[derive(Clone, Serialize)]
pub struct Reaction {
    emoji: String,
    count: i64,
    /// Whether the person asking is one of them.
    mine: bool,
    /// Whoever reacted first comes first.
    people: Vec<Person>,
}

#[derive(Clone, Serialize)]
struct Person {
    user_id: Uuid,
    name: String,
}

#[derive(sqlx::FromRow)]
struct Row {
    message_id: Uuid,
    emoji: String,
    count: i64,
    mine: bool,
    user_ids: Vec<Uuid>,
    names: Vec<String>,
}

/// Sent as a body, not in the address, so that reactions stay out of proxy logs.
#[derive(Deserialize)]
pub struct Set {
    emoji: String,
    reacted: bool,
    /// Whose reaction to remove, when it is not the caller's own.
    user_id: Option<Uuid>,
}

/// Everyone who reacted to a message.
pub async fn list(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
) -> Result<Json<Vec<Reaction>>> {
    let mut db = app.db.acquire().await?;
    messages::find_visible(&mut db, message_id, caller.user_id).await?;
    let mut found = load(&mut db, &[message_id], caller.user_id, i32::MAX).await?;
    Ok(Json(found.remove(&message_id).unwrap_or_default()))
}

/// Adds or removes a reaction. Doing it twice is the same as doing it once.
pub async fn set(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Set>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    // The crate gives each emoji one spelling, so that the same picture is counted once.
    let Some(emoji) = emojis::get(&body.emoji).map(|known| known.as_str()) else {
        return invalid("A reaction must be a single emoji.");
    };
    let user_id = body.user_id.unwrap_or(caller.user_id);
    let is_own = user_id == caller.user_id;
    if body.reacted && !is_own {
        return invalid("You can only add a reaction of your own.");
    }

    let mut tx = app.db.begin().await?;
    let (message, access) = messages::lock_message(&mut tx, message_id, caller.user_id).await?;
    if body.reacted {
        access.require_in(message.channel_id, Permissions::ADD_REACTIONS)?;
    } else if !is_own {
        access.require_in(message.channel_id, Permissions::MANAGE_MESSAGES)?;
    }
    // Read again now that nothing can change: the message may have just been deleted.
    let (is_new_kind, kinds): (bool, i64) = sqlx::query_as(
        "SELECT NOT EXISTS (SELECT FROM reactions WHERE message_id = m.id AND emoji = $2),
             (SELECT count(DISTINCT emoji) FROM reactions WHERE message_id = m.id)
         FROM messages m WHERE m.id = $1 AND m.deleted_at IS NULL",
    )
    .bind(message_id)
    .bind(emoji)
    .fetch_one(&mut *tx)
    .await?;
    if body.reacted && is_new_kind && kinds >= KINDS_PER_MESSAGE {
        return Err(Error::Conflict("This message has too many different reactions."));
    }

    let change = if body.reacted {
        "INSERT INTO reactions (message_id, emoji, user_id) VALUES ($1, $2, $3)
         ON CONFLICT DO NOTHING"
    } else {
        "DELETE FROM reactions WHERE message_id = $1 AND emoji = $2 AND user_id = $3"
    };
    let changed =
        sqlx::query(change).bind(message_id).bind(emoji).bind(user_id).execute(&mut *tx).await?;
    if changed.rows_affected() > 0 {
        let event = Event::MessageUpdated { channel: message.channel_id, message: message_id };
        events::emit(&mut tx, access.server_id, event).await?;
        if !is_own {
            let entry = Entry::new("reaction_removed").place(Place::Channel(message.channel_id));
            entry.person(user_id).add(&mut tx, &access).await?;
        }
    }
    let message = messages::by_ids(&mut tx, &[message_id], caller.user_id).await?.pop();
    tx.commit().await?;
    message.map(Json).ok_or(Error::NotFound)
}

/// Adds to each message its reactions, as `viewer` sees them.
pub async fn fill(db: &mut PgConnection, messages: &mut [Message], viewer: Uuid) -> Result<()> {
    if messages.is_empty() {
        return Ok(());
    }
    let ids: Vec<Uuid> = messages.iter().map(|m| m.id).collect();
    let mut found = load(db, &ids, viewer, PEOPLE_SHOWN).await?;
    for message in messages {
        message.reactions = found.remove(&message.id).unwrap_or_default();
    }
    Ok(())
}

/// The reactions to each message, the one that was used first coming first.
async fn load(
    db: &mut PgConnection,
    message_ids: &[Uuid],
    viewer: Uuid,
    people: i32,
) -> Result<HashMap<Uuid, Vec<Reaction>>> {
    let rows: Vec<Row> = sqlx::query_as(
        "SELECT r.message_id, r.emoji, count(*) AS count, bool_or(r.user_id = $2) AS mine,
             (array_agg(u.id ORDER BY r.created_at, u.id))[1:$3] AS user_ids,
             (array_agg(u.display_name ORDER BY r.created_at, u.id))[1:$3] AS names
         FROM reactions r JOIN users u ON u.id = r.user_id
         WHERE r.message_id = ANY($1)
         GROUP BY r.message_id, r.emoji ORDER BY min(r.created_at), r.emoji",
    )
    .bind(message_ids)
    .bind(viewer)
    .bind(people)
    .fetch_all(db)
    .await?;
    let mut found = HashMap::<Uuid, Vec<Reaction>>::new();
    for row in rows {
        let people = row.user_ids.into_iter().zip(row.names);
        found.entry(row.message_id).or_default().push(Reaction {
            emoji: row.emoji,
            count: row.count,
            mine: row.mine,
            people: people.map(|(user_id, name)| Person { user_id, name }).collect(),
        });
    }
    Ok(found)
}
