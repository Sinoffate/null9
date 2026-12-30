//! Slow mode: in some channels, everyone waits a while between two messages. Kept in the
//! database, so that it holds for all of a person's devices and after a restart.

use std::collections::HashMap;

use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    access::Access,
    error::{Error, Result, invalid},
    permissions::Permissions,
};

const LEAST: i32 = 5;
/// 6 hours. `events::clean_up_once` keeps the times for as long.
const MOST: i32 = 6 * 60 * 60;

pub fn check(seconds: i32) -> Result<i32> {
    if seconds != 0 && !(LEAST..=MOST).contains(&seconds) {
        return invalid("Slow mode can be from 5 seconds to 6 hours, or 0 for off.");
    }
    Ok(seconds)
}

/// Whoever keeps order in a channel is not held up there.
fn is_free(access: &Access, channel_id: Uuid) -> bool {
    access.channel(channel_id).contains(Permissions::MANAGE_MESSAGES)
}

/// How many seconds this person still has to wait, in those of the channels where they do.
pub async fn waits(
    db: &mut PgConnection,
    access: &Access,
    channels: &[Uuid],
) -> Result<HashMap<Uuid, i32>> {
    let waits: Vec<(Uuid, i32)> = sqlx::query_as(
        "SELECT c.id, ceil(extract(epoch FROM
                 w.at + make_interval(secs => c.slow_mode_seconds) - clock_timestamp()))::integer
         FROM slow_mode_writes w JOIN channels c ON c.id = w.channel_id
         WHERE w.user_id = $1 AND w.channel_id = ANY($2)
             AND w.at + make_interval(secs => c.slow_mode_seconds) > clock_timestamp()",
    )
    .bind(access.user_id)
    .bind(channels)
    .fetch_all(db)
    .await?;
    Ok(waits.into_iter().filter(|(id, _)| !is_free(access, *id)).collect())
}

/// Fails while this person has to wait. `seconds` is what the channel is set to: most have
/// it off, and then this asks the database nothing.
pub async fn require(
    db: &mut PgConnection,
    access: &Access,
    channel_id: Uuid,
    seconds: i32,
) -> Result<()> {
    if seconds == 0 {
        return Ok(());
    }
    match waits(db, access, &[channel_id]).await?.get(&channel_id) {
        Some(wait) => Err(Error::SlowMode(*wait)),
        None => Ok(()),
    }
}

/// For a new message: fails like `require`, or starts the time until the next one. Lock the
/// server first, so that two devices cannot both write.
pub async fn write(
    db: &mut PgConnection,
    access: &Access,
    channel_id: Uuid,
    seconds: i32,
) -> Result<()> {
    if seconds == 0 || is_free(access, channel_id) {
        return Ok(());
    }
    require(db, access, channel_id, seconds).await?;
    sqlx::query(
        "INSERT INTO slow_mode_writes (user_id, channel_id, at) VALUES ($1, $2, clock_timestamp())
         ON CONFLICT (user_id, channel_id) DO UPDATE SET at = excluded.at",
    )
    .bind(access.user_id)
    .bind(channel_id)
    .execute(db)
    .await?;
    Ok(())
}

/// Shown as it is by apps that do not know slow mode, so it says everything.
pub fn message(wait: i32) -> String {
    let (count, unit) = match wait {
        1 => (1, "second"),
        2..=120 => (wait, "seconds"),
        121..=7200 => ((wait + 59) / 60, "minutes"),
        _ => ((wait + 3599) / 3600, "hours"),
    };
    format!("Slow mode is on in this channel. You can write again in {count} {unit}.")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn says_how_long_to_wait_and_never_too_little() {
        for (wait, expected) in [
            (1, "1 second."),
            (120, "120 seconds."),
            (121, "3 minutes."),
            (7200, "120 minutes."),
            (7201, "3 hours."),
            (MOST, "6 hours."),
        ] {
            assert!(message(wait).ends_with(&format!(" in {expected}")), "{wait}");
        }
    }
}
