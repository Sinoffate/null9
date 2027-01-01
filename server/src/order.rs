//! The order of channels, spacers and groups in the list. Channels and spacers share one.
//!
//! Someone who moves one says what it comes after, not a number, so that two people who
//! arrange different channels at once do not undo each other. Lock the server first.
//! Temporary channels take no part, because they are always last in their group.

use std::collections::HashMap;

use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    access::Access,
    channels::Channel,
    error::{Result, invalid},
    spacers::Spacer,
};

/// Puts a channel or spacer right after another one in `group_id`, or first. Returns whether
/// that changed the order.
pub async fn place_channel(
    db: &mut PgConnection,
    access: &Access,
    group_id: Option<Uuid>,
    id: Uuid,
    after: Option<Uuid>,
) -> Result<bool> {
    let rows = channels(db, access.server_id, group_id).await?;
    // The same answer for one that is hidden from them as for one that does not exist.
    let sees = |row: &Row| {
        let place = if row.is_spacer { group_id } else { Some(row.id) };
        place.is_none_or(|place| access.can_view(place))
    };
    let known = after.is_none_or(|after| rows.iter().any(|row| row.id == after && sees(row)));
    let old: Vec<Uuid> = rows.iter().map(|row| row.id).collect();
    let mut order = old.clone();
    if !known || !put(&mut order, id, after) {
        return invalid("There is no such channel to put it after.");
    }
    save_channels(db, &order).await?;
    Ok(order != old)
}

/// Puts a group right after another one in `parent_id`, or first. Returns whether that changed
/// the order.
pub async fn place_group(
    db: &mut PgConnection,
    server_id: Uuid,
    parent_id: Option<Uuid>,
    group_id: Uuid,
    after: Option<Uuid>,
) -> Result<bool> {
    let old: Vec<Uuid> = sqlx::query_scalar(
        "SELECT id FROM channel_groups
         WHERE server_id = $1 AND parent_id IS NOT DISTINCT FROM $2 ORDER BY position, id",
    )
    .bind(server_id)
    .bind(parent_id)
    .fetch_all(&mut *db)
    .await?;
    let mut order = old.clone();
    if !put(&mut order, group_id, after) {
        return invalid("There is no such channel group to put it after.");
    }
    sqlx::query(
        "UPDATE channel_groups g SET position = o.place - 1
         FROM unnest($1::uuid[]) WITH ORDINALITY o (id, place) WHERE g.id = o.id",
    )
    .bind(&order)
    .execute(db)
    .await?;
    Ok(order != old)
}

/// The position after every channel and spacer in `group_id`.
pub async fn last_channel(
    db: &mut PgConnection,
    server_id: Uuid,
    group_id: Option<Uuid>,
) -> Result<i32> {
    let position = sqlx::query_scalar(
        "SELECT least(coalesce(max(position)::bigint + 1, 0), 2147483647)::integer
         FROM (
             SELECT position FROM channels c
             WHERE server_id = $1 AND group_id IS NOT DISTINCT FROM $2
                 AND NOT EXISTS (SELECT FROM temporary_channels t WHERE t.channel_id = c.id)
             UNION ALL
             SELECT position FROM spacers
             WHERE server_id = $1 AND group_id IS NOT DISTINCT FROM $2) rows",
    )
    .bind(server_id)
    .bind(group_id)
    .fetch_one(db)
    .await?;
    Ok(position)
}

/// Numbers what one person sees. Stored positions stay in the server, because gaps between
/// them would count what is hidden from someone.
pub fn number(channels: &mut [Channel], spacers: &mut [Spacer]) {
    // The channel of a team comes right after the one it was split from.
    let places: HashMap<Uuid, i32> = channels.iter().map(|c| (c.id, c.position)).collect();
    let channels = channels.iter_mut().map(|c| {
        let split_from = c.temporary.as_ref().and_then(|t| t.split_from);
        let place = split_from.and_then(|id| Some((*places.get(&id)?, id, Some(c.id))));
        (place.unwrap_or((c.position, c.id, None)), &mut c.position)
    });
    let spacers = spacers.iter_mut().map(|s| ((s.position, s.id, None), &mut s.position));
    let mut all: Vec<_> = channels.chain(spacers).collect();
    all.sort_by_key(|(place, _)| *place);
    for (place, (_, position)) in (0..).zip(all) {
        *position = place;
    }
}

/// The position after every group in `parent_id`, or after every group that lies in none.
pub async fn last_group(
    db: &mut PgConnection,
    server_id: Uuid,
    parent_id: Option<Uuid>,
) -> Result<i32> {
    let position = sqlx::query_scalar(
        "SELECT least(coalesce(max(position)::bigint + 1, 0), 2147483647)::integer
         FROM channel_groups WHERE server_id = $1 AND parent_id IS NOT DISTINCT FROM $2",
    )
    .bind(server_id)
    .bind(parent_id)
    .fetch_one(db)
    .await?;
    Ok(position)
}

/// Call before deleting a group. Takes out its channels, and the groups in it, to where the
/// group itself is: `parent_id`, or outside every group. They go after what is there, in the
/// order they had, instead of in between. Its spacers are deleted with it: outside a group
/// everyone would see them.
pub async fn empty_group(
    db: &mut PgConnection,
    server_id: Uuid,
    parent_id: Option<Uuid>,
    group_id: Uuid,
) -> Result<()> {
    let outside = channels(db, server_id, parent_id).await?;
    let inside = channels(db, server_id, Some(group_id)).await?;
    let order: Vec<Uuid> = outside.iter().chain(&inside).map(|row| row.id).collect();
    save_channels(db, &order).await?;
    let last = last_group(db, server_id, parent_id).await?;
    sqlx::query("UPDATE channels SET group_id = $2 WHERE group_id = $1")
        .bind(group_id)
        .bind(parent_id)
        .execute(&mut *db)
        .await?;
    sqlx::query(
        "UPDATE channel_groups SET parent_id = $2,
             position = least(position::bigint + $3, 2147483647)::integer
         WHERE parent_id = $1",
    )
    .bind(group_id)
    .bind(parent_id)
    .bind(last)
    .execute(db)
    .await?;
    Ok(())
}

#[derive(sqlx::FromRow)]
struct Row {
    id: Uuid,
    is_spacer: bool,
}

/// The channels and spacers in one place, in order.
async fn channels(
    db: &mut PgConnection,
    server_id: Uuid,
    group_id: Option<Uuid>,
) -> Result<Vec<Row>> {
    let rows = sqlx::query_as(
        "SELECT id, false AS is_spacer, position FROM channels c
         WHERE server_id = $1 AND group_id IS NOT DISTINCT FROM $2
             AND NOT EXISTS (SELECT FROM temporary_channels t WHERE t.channel_id = c.id)
         UNION ALL
         SELECT id, true, position FROM spacers
         WHERE server_id = $1 AND group_id IS NOT DISTINCT FROM $2
         ORDER BY position, id",
    )
    .bind(server_id)
    .bind(group_id)
    .fetch_all(db)
    .await?;
    Ok(rows)
}

async fn save_channels(db: &mut PgConnection, order: &[Uuid]) -> Result<()> {
    for update in [
        "UPDATE channels c SET position = o.place - 1
         FROM unnest($1::uuid[]) WITH ORDINALITY o (id, place) WHERE c.id = o.id",
        "UPDATE spacers s SET position = o.place - 1
         FROM unnest($1::uuid[]) WITH ORDINALITY o (id, place) WHERE s.id = o.id",
    ] {
        sqlx::query(update).bind(order).execute(&mut *db).await?;
    }
    Ok(())
}

/// False when `after` is not among the others.
fn put(order: &mut Vec<Uuid>, id: Uuid, after: Option<Uuid>) -> bool {
    order.retain(|other| *other != id);
    let place = match after {
        None => Some(0),
        Some(after) => order.iter().position(|other| *other == after).map(|i| i + 1),
    };
    if let Some(place) = place {
        order.insert(place, id);
    }
    place.is_some()
}
