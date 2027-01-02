//! Emoji that people put under a message.

use std::{collections::HashMap, sync::Arc};

use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    auth::Caller,
    emoji,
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

const NOT_AN_EMOJI: &str = "A reaction must be a single emoji.";

#[derive(Clone, Serialize)]
pub struct Reaction {
    /// For an emoji of the server, its name between colons. No two reactions to a message
    /// have the same here, so apps that know only this can tell them apart.
    emoji: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    custom_id: Option<Uuid>,
    count: i64,
    /// Whether the person who gets this is one of them. See `seen_by`.
    mine: bool,
    /// Whoever reacted first comes first.
    people: Vec<Person>,
    /// Everyone who reacted.
    #[serde(skip)]
    user_ids: Arc<[Uuid]>,
}

/// Sets `mine` for one person. This needs no database, so that connections can share one
/// read of a message and each still tell its own person the truth.
pub fn seen_by(reactions: &mut [Reaction], viewer: Uuid) {
    for reaction in reactions {
        reaction.mine = reaction.user_ids.contains(&viewer);
    }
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
    custom_id: Option<Uuid>,
    name: Option<String>,
    count: i64,
    user_ids: Vec<Uuid>,
    names: Vec<String>,
}

/// Sent as a body, not in the address, so that reactions stay out of proxy logs.
#[derive(Deserialize)]
pub struct Set {
    #[serde(default)]
    emoji: String,
    /// For an emoji of the server. Without it, `emoji` can hold the name of one.
    custom_id: Option<Uuid>,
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
    let (message, _) = messages::find_visible(&mut db, message_id, caller.user_id).await?;
    if message.is_closed() {
        return Ok(Json(vec![]));
    }
    let mut found = load(&mut db, &[message_id], i32::MAX).await?;
    let mut reactions = found.remove(&message_id).unwrap_or_default();
    seen_by(&mut reactions, caller.user_id);
    Ok(Json(reactions))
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
    let standard = emojis::get(&body.emoji).map(|known| known.as_str());
    let could_be_custom = body.custom_id.is_some() || body.emoji.starts_with(':');
    if standard.is_none() && !could_be_custom {
        return invalid(NOT_AN_EMOJI);
    }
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
        access.require_in(message.channel_id, Permissions::REMOVE_REACTIONS)?;
    }
    let custom_id = match (body.custom_id, standard) {
        (Some(id), _) => Some(id),
        (None, Some(_)) => None,
        (None, None) => Some(called(&mut tx, &message, access.server_id, &body.emoji).await?),
    };
    if let Some(id) = custom_id
        && body.reacted
        && !emoji::is_usable(&mut tx, access.server_id, id).await?
    {
        return Err(Error::Conflict("That emoji is no longer on this server."));
    }
    let emoji = match custom_id {
        Some(id) => id.to_string(),
        None => standard.unwrap_or_default().to_owned(),
    };
    // Read again now that nothing can change: the message may have just been deleted.
    let (is_new_kind, kinds): (bool, i64) = sqlx::query_as(
        "SELECT NOT EXISTS (SELECT FROM reactions WHERE message_id = m.id AND emoji = $2),
             (SELECT count(DISTINCT emoji) FROM reactions WHERE message_id = m.id)
         FROM messages m WHERE m.id = $1 AND m.deleted_at IS NULL",
    )
    .bind(message_id)
    .bind(&emoji)
    .fetch_one(&mut *tx)
    .await?;
    if body.reacted && is_new_kind && kinds >= KINDS_PER_MESSAGE {
        return Err(Error::Conflict("This message has too many different reactions."));
    }

    let change = if body.reacted {
        sqlx::query(
            "INSERT INTO reactions (message_id, emoji, user_id, custom_id)
             VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING",
        )
    } else {
        sqlx::query("DELETE FROM reactions WHERE message_id = $1 AND emoji = $2 AND user_id = $3")
    };
    let mut change = change.bind(message_id).bind(&emoji).bind(user_id);
    if body.reacted {
        change = change.bind(custom_id);
    }
    let changed = change.execute(&mut *tx).await?;
    if changed.rows_affected() > 0 {
        let event = Event::MessageUpdated { channel: message.channel_id, message: message_id };
        events::emit(&mut tx, access.server_id, event).await?;
        if !is_own {
            let entry = Entry::new("reaction_removed").place(Place::Channel(message.channel_id));
            let entry = entry.person(user_id).detail("emoji", emoji);
            entry.detail("message_id", message_id).add(&mut tx, &access).await?;
        }
    }
    let message = messages::by_ids(&mut tx, &[message_id], Some(caller.user_id)).await?.pop();
    tx.commit().await?;
    message.map(Json).ok_or(Error::NotFound)
}

/// Which emoji an app means that knows only names: the one already under the message that it
/// showed that way, or else the one that has the name now.
async fn called(
    db: &mut PgConnection,
    message: &Message,
    server_id: Uuid,
    shown: &str,
) -> Result<Uuid> {
    if let Some(reaction) = message.reactions.iter().find(|r| r.emoji == shown)
        && let Some(id) = reaction.custom_id
    {
        return Ok(id);
    }
    let found = match emoji::written(shown) {
        Some(name) => emoji::called(db, server_id, &name).await?,
        None => None,
    };
    found.ok_or_else(|| Error::Invalid(NOT_AN_EMOJI.into()))
}

/// Adds to each message its reactions, as `viewer` sees them. None is for a copy that
/// people share: `seen_by` then has to follow for each of them.
pub async fn fill(
    db: &mut PgConnection,
    messages: &mut [Message],
    viewer: Option<Uuid>,
) -> Result<()> {
    if messages.is_empty() {
        return Ok(());
    }
    let ids: Vec<Uuid> = messages.iter().map(|m| m.id).collect();
    let mut found = load(db, &ids, PEOPLE_SHOWN).await?;
    for message in messages {
        message.reactions = found.remove(&message.id).unwrap_or_default();
        if let Some(viewer) = viewer {
            seen_by(&mut message.reactions, viewer);
        }
    }
    Ok(())
}

/// The reactions to each message, the one that was used first coming first.
async fn load(
    db: &mut PgConnection,
    message_ids: &[Uuid],
    people: i32,
) -> Result<HashMap<Uuid, Vec<Reaction>>> {
    let rows: Vec<Row> = sqlx::query_as(
        "SELECT r.message_id, r.emoji, r.custom_id, e.name, count(*) AS count,
             array_agg(u.id ORDER BY r.created_at, u.id) AS user_ids,
             (array_agg(u.display_name ORDER BY r.created_at, u.id))[1:$2] AS names
         FROM reactions r JOIN users u ON u.id = r.user_id
         LEFT JOIN emoji e ON e.id = r.custom_id
         WHERE r.message_id = ANY($1)
         GROUP BY r.message_id, r.emoji, r.custom_id, e.name ORDER BY min(r.created_at), r.emoji",
    )
    .bind(message_ids)
    .bind(people)
    .fetch_all(db)
    .await?;
    let mut found = HashMap::<Uuid, Vec<Reaction>>::new();
    for row in rows {
        // As many as there are names.
        let people = row.user_ids.iter().copied().zip(row.names);
        let people = people.map(|(user_id, name)| Person { user_id, name }).collect();
        let others = found.entry(row.message_id).or_default();
        let emoji = match row.name {
            Some(name) => different(others, &name),
            None => row.emoji,
        };
        others.push(Reaction {
            emoji,
            custom_id: row.custom_id,
            count: row.count,
            mine: false,
            people,
            user_ids: row.user_ids.into(),
        });
    }
    Ok(found)
}

/// The name between colons, with a number if another reaction to the message already shows
/// that: one emoji can get the name of another that was removed.
fn different(others: &[Reaction], name: &str) -> String {
    let taken = |shown: &String| others.iter().any(|other| other.emoji == *shown);
    let mut shown = format!(":{name}:");
    let mut number = 2;
    while taken(&shown) {
        shown = format!(":{name}~{number}:");
        number += 1;
    }
    shown
}
