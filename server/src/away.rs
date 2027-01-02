//! The voice channel for people who are away. The server only keeps the setting. Each
//! person's own app decides that they are idle and moves itself, so that the server never
//! learns who talks or uses their computer.

use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    access::Access,
    channels::Kind,
    error::{Result, invalid},
    incidents,
    log::Entry,
    overrides::Place,
    permissions::Permissions,
    temporary,
};

/// Shorter would move people who are only thinking. The longest is a day.
const MINUTES: std::ops::RangeInclusive<i32> = 5..=24 * 60;

#[derive(Deserialize)]
pub struct Set {
    channel_id: Uuid,
    minutes: i32,
}

#[derive(Serialize)]
pub struct Away {
    /// Empty when the channel was deleted, so that the settings can say why it is off.
    channel_id: Option<Uuid>,
    minutes: i32,
}

type Stored = (Option<Uuid>, Option<i32>);

async fn stored(db: &mut PgConnection, server_id: Uuid) -> Result<Stored> {
    let stored = sqlx::query_as("SELECT away_channel_id, away_minutes FROM servers WHERE id = $1")
        .bind(server_id)
        .fetch_one(db)
        .await?;
    Ok(stored)
}

/// The setting as this person may know it. It looks turned off to someone who cannot see
/// the channel.
pub async fn seen_by(db: &mut PgConnection, access: &Access) -> Result<Option<Away>> {
    let (channel_id, minutes) = stored(db, access.server_id).await?;
    let may_know = match channel_id {
        Some(id) => access.can_view(id),
        // Nobody can check any more who was allowed to see it.
        None => access.server.contains(Permissions::ADMINISTRATOR),
    };
    Ok(minutes.filter(|_| may_know).map(|minutes| Away { channel_id, minutes }))
}

/// Lock the server first, and check that the person may manage it.
pub async fn change(db: &mut PgConnection, access: &Access, new: Option<Set>) -> Result<()> {
    if let Some(set) = &new {
        if !MINUTES.contains(&set.minutes) {
            return invalid(format!(
                "The minutes must be from {} to {}.",
                MINUTES.start(),
                MINUTES.end()
            ));
        }
        let kind: Option<Kind> =
            sqlx::query_scalar("SELECT kind FROM channels WHERE id = $1 AND server_id = $2")
                .bind(set.channel_id)
                .bind(access.server_id)
                .fetch_optional(&mut *db)
                .await?;
        // One that is hidden from the person gives the same answer as one that is missing.
        if kind != Some(Kind::Voice) || !access.can_view(set.channel_id) {
            return invalid("There is no such voice channel.");
        }
        if temporary::find(db, set.channel_id).await?.is_some() {
            return invalid("A temporary channel cannot be the away channel.");
        }
        if incidents::has_call_in(db, set.channel_id).await? {
            return invalid("That channel goes away, so it cannot be the away channel.");
        }
    }
    let (old_channel, old_minutes) = stored(db, access.server_id).await?;
    let (channel, minutes) = new.map(|set| (set.channel_id, set.minutes)).unzip();
    if (channel, minutes) == (old_channel, old_minutes) {
        return Ok(());
    }
    sqlx::query("UPDATE servers SET away_channel_id = $2, away_minutes = $3 WHERE id = $1")
        .bind(access.server_id)
        .bind(channel)
        .bind(minutes)
        .execute(&mut *db)
        .await?;
    // One for each channel, because a reader of the log may see only one of them.
    if let Some(old) = old_channel.filter(|_| old_channel != channel) {
        Entry::new("away_channel_unset").place(Place::Channel(old)).add(db, access).await?;
    }
    if let Some(new) = channel {
        let entry = Entry::new("away_channel_set").place(Place::Channel(new));
        entry.detail("minutes", minutes).add(db, access).await?;
    }
    Ok(())
}
