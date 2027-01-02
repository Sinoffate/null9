//! Where this server stands in its home network. Members' apps remember it, and can go there when
//! the internet is gone. They still ask for the certificate of the server's name, so this is only
//! a hint. See "Without the internet" in `docs/security-model.md`.

use std::{net::IpAddr, time::Duration};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{FromRow, PgConnection};
use tokio::time;
use uuid::Uuid;

use crate::{
    App, accounts,
    auth::Caller,
    error::{Error, Result, invalid},
    extract::Json,
};

type State = axum::extract::State<App>;

/// How often a server with a list of machines looks whether there is a spare now.
const EVERY: Duration = Duration::from_secs(10);

/// The spare could take over for the people outside while the home goes on with this machine. Then
/// both would take new messages.
const HAS_SPARE: Error = Error::Refused(
    StatusCode::CONFLICT,
    "has_spare",
    "This server has a spare. Without internet, both could take new messages, so it can't work in \
     the home network too.",
);

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq)]
pub struct Place {
    address: IpAddr,
    port: u16,
}

/// Whether an address leads nowhere from outside. Tailscale's addresses are among them.
fn is_private(address: IpAddr) -> bool {
    match address {
        IpAddr::V4(address) => {
            let [a, b, ..] = address.octets();
            address.is_private() || address.is_link_local() || (a == 100 && b & 0xc0 == 64)
        }
        IpAddr::V6(address) => address.is_unique_local(),
    }
}

#[derive(FromRow)]
struct Row {
    address: String,
    port: i32,
}

impl Row {
    fn place(self) -> Result<Place> {
        let broken = || Error::Internal("the address in the home network is broken".into());
        Ok(Place {
            address: self.address.parse().map_err(|_| broken())?,
            port: self.port.try_into().map_err(|_| broken())?,
        })
    }
}

/// What this person's apps may remember. An account that is in no server learns nothing.
pub async fn seen_by(db: &mut PgConnection, user_id: Uuid) -> Result<Option<Place>> {
    let row: Option<Row> = sqlx::query_as(
        "SELECT host(address) AS address, port FROM home_network
         WHERE EXISTS (SELECT FROM members WHERE user_id = $1)
            OR EXISTS (SELECT FROM users WHERE id = $1 AND is_admin)",
    )
    .bind(user_id)
    .fetch_optional(db)
    .await?;
    row.map(Row::place).transpose()
}

#[derive(Serialize)]
pub struct Shown {
    at: Option<Place>,
    /// Then it can't be turned on.
    has_spare: bool,
}

fn has_spare(app: &App) -> bool {
    app.config.spare.as_ref().is_some_and(|spare| spare.count() > 0)
}

pub async fn show(app: State, caller: Caller) -> Result<Json<Shown>> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    let mut db = app.db.acquire().await?;
    let at = seen_by(&mut db, caller.user_id).await?;
    Ok(Json(Shown { at, has_spare: has_spare(&app) }))
}

#[derive(Deserialize)]
pub struct Change {
    at: Option<Place>,
}

pub async fn set(app: State, caller: Caller, Json(change): Json<Change>) -> Result<Json<Shown>> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    match change.at {
        Some(at) if !is_private(at.address) => {
            return invalid("Use the address that the machine has in your own network.");
        }
        Some(at) if at.port == 0 => return invalid("The port is a number from 1 to 65535."),
        Some(_) if has_spare(&app) => return Err(HAS_SPARE),
        Some(at) => {
            sqlx::query(
                "INSERT INTO home_network (address, port) VALUES ($1::inet, $2)
                 ON CONFLICT (is_only) DO UPDATE SET address = $1::inet, port = $2",
            )
            .bind(at.address.to_string())
            .bind(i32::from(at.port))
            .execute(&app.db)
            .await?;
            app.home_network.send_replace(());
        }
        None => turn_off(&app).await?,
    }
    Ok(Json(Shown { at: change.at, has_spare: has_spare(&app) }))
}

async fn turn_off(app: &App) -> Result<()> {
    let done = sqlx::query("DELETE FROM home_network").execute(&app.db).await?;
    if done.rows_affected() > 0 {
        app.home_network.send_replace(());
    }
    Ok(())
}

/// Turns it off once there is a spare.
pub async fn watch(app: App) {
    if app.config.spare.is_none() {
        return;
    }
    let mut ticks = time::interval(EVERY);
    loop {
        ticks.tick().await;
        if has_spare(&app)
            && let Err(error) = turn_off(&app).await
        {
            tracing::error!(?error, "could not turn off the address in the home network");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_an_address_of_a_network_at_home_counts() {
        for right in
            ["192.168.1.20", "10.0.0.1", "172.31.9.9", "169.254.3.4", "100.64.0.1", "fd00::1"]
        {
            assert!(is_private(right.parse().unwrap()), "{right}");
        }
        for wrong in [
            "127.0.0.1",
            "0.0.0.0",
            "203.0.113.7",
            "172.32.0.1",
            "100.128.0.1",
            "224.0.0.251",
            "255.255.255.255",
            "::1",
            "::",
            "2001:db8::1",
            "fe80::1",
            "::ffff:192.168.1.20",
        ] {
            assert!(!is_private(wrong.parse().unwrap()), "{wrong}");
        }
    }
}
