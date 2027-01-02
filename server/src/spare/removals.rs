//! Whether a spare has a ban or another removal. If one takes over without it, whoever was
//! shut out is back in.

use std::{
    sync::Arc,
    time::{Duration, Instant},
};

use axum::{
    extract::{MatchedPath, Request, State},
    http::{HeaderValue, Method},
    middleware::Next,
    response::Response,
};
use serde::{Deserialize, Serialize};
use tokio::time::sleep;

use super::{Spare, of};
use crate::{
    App,
    auth::Caller,
    error::{Error, Result},
    extract::{Json, Query},
};

/// How long the person who did it waits for the answer. Nobody else does.
const LONGEST: Duration = Duration::from_secs(5);

/// Everything that takes something away from someone, as `docs/spare-server.md` lists it. Some
/// of these can also give something, which does no harm.
const REMOVALS: [(Method, &str); 53] = [
    (Method::DELETE, "/servers/{server}/members/{user}"),
    (Method::PUT, "/servers/{server}/bans/{user}"),
    (Method::PUT, "/servers/{server}/timeouts/{user}"),
    (Method::PUT, "/channels/{channel}/call/members/{user}/removal"),
    (Method::POST, "/sign-out"),
    (Method::DELETE, "/me/sessions/{session}"),
    (Method::PUT, "/me/password"),
    (Method::POST, "/me/delete"),
    (Method::POST, "/me/two-factor/off"),
    (Method::POST, "/me/two-factor/recovery-codes"),
    (Method::POST, "/me/two-factor/app/remove"),
    (Method::POST, "/me/two-factor/security-keys/{key}/remove"),
    (Method::POST, "/me/two-factor/certificates/{certificate}/remove"),
    // These can sign out all other devices.
    (Method::POST, "/me/two-factor/confirm"),
    (Method::POST, "/me/two-factor/security-keys/confirm"),
    (Method::POST, "/me/two-factor/certificates/confirm"),
    // Signs out all other devices, and ends the password.
    (Method::POST, "/me/own-login/tie"),
    (Method::PUT, "/servers/{server}/owner"),
    (Method::DELETE, "/servers/{server}/stand-in"),
    (Method::DELETE, "/servers/{server}/stand-in/step-in"),
    (Method::POST, "/servers/{server}/take-back"),
    (Method::DELETE, "/servers/{server}/members/{user}/roles/{role}"),
    (Method::DELETE, "/channels/{channel}/members/{user}/roles/{role}"),
    (Method::DELETE, "/servers/{server}/groups/{group}/members/{user}/roles/{role}"),
    (Method::PATCH, "/servers/{server}/roles/{role}"),
    (Method::DELETE, "/servers/{server}/roles/{role}"),
    (Method::PATCH, "/channels/{channel}"),
    (Method::POST, "/channels/{channel}/overrides/copy"),
    (Method::PUT, "/channels/{channel}/overrides/{role}"),
    (Method::PUT, "/channels/{channel}/overrides/members/{user}"),
    (Method::PATCH, "/servers/{server}/groups/{group}"),
    (Method::POST, "/servers/{server}/groups/{group}/overrides/copy"),
    (Method::PUT, "/servers/{server}/groups/{group}/overrides/{role}"),
    (Method::PUT, "/servers/{server}/groups/{group}/overrides/members/{user}"),
    (Method::DELETE, "/servers/{server}/invites/{invite}"),
    // These can take a role off the welcome page, where new people could pick it.
    (Method::PUT, "/servers/{server}/welcome"),
    (Method::PUT, "/servers/{server}/welcome/roles"),
    // Someone who stopped sharing games would otherwise share them again.
    (Method::DELETE, "/me/games"),
    (Method::PATCH, "/me/games"),
    (Method::DELETE, "/shelf/games/{game}"),
    (Method::DELETE, "/shelf/sections/{section}"),
    (Method::DELETE, "/shelf/worlds/{world}"),
    // These can take it from people, by choosing other roles.
    (Method::PATCH, "/shelf/games/{game}"),
    (Method::PATCH, "/shelf/sections/{section}"),
    (Method::PATCH, "/shelf/worlds/{world}"),
    (Method::POST, "/servers/{server}/lockdown"),
    (Method::PATCH, "/servers/{server}/lockdown"),
    (Method::PUT, "/servers/{server}/newcomer-checks"),
    (Method::DELETE, "/servers/{server}/newcomers/{user}"),
    (Method::DELETE, "/channels/{channel}/guest-passes/{pass}"),
    (Method::DELETE, "/costs/{list}/people/{user}"),
    (Method::DELETE, "/costs/{list}"),
    // Otherwise the server counts someone again who left.
    (Method::DELETE, "/servers/{server}/stats/me"),
];

/// One change on one machine, as the app keeps it: the term, the machine, and the place in the
/// database's log that it is before.
#[derive(Clone, Copy, Debug, PartialEq)]
struct Change {
    term: i64,
    machine: i32,
    place: u64,
}

impl Change {
    fn read(text: &str) -> Option<Self> {
        let [term, machine, place] = *text.split('.').collect::<Vec<_>>() else { return None };
        let change = Self {
            term: term.parse().ok()?,
            machine: machine.parse().ok()?,
            place: read_place(place)?,
        };
        (change.term >= 0 && change.machine > 0).then_some(change)
    }

    fn write(self) -> String {
        format!("{}.{}.{}", self.term, self.machine, write_place(self.place))
    }
}

/// PostgreSQL writes a place as two halves.
fn read_place(text: &str) -> Option<u64> {
    let half = |digits: &str| {
        let is_right =
            (1..=8).contains(&digits.len()) && digits.bytes().all(|b| b.is_ascii_hexdigit());
        is_right.then(|| u64::from_str_radix(digits, 16).ok()).flatten()
    };
    let (high, low) = text.split_once('/')?;
    Some(half(high)? << 32 | half(low)?)
}

fn write_place(place: u64) -> String {
    format!("{:X}/{:X}", place >> 32, place & 0xFFFF_FFFF)
}

/// After a removal, adds what the change is called and which spares have it by now.
pub async fn report(State(app): State<App>, request: Request, next: Next) -> Response {
    let spare = app.config.spare.clone().filter(|_| is_removal(&request));
    let mut response = next.run(request).await;
    let Some(spare) = spare.filter(|spare| response.status().is_success() && spare.count() > 0)
    else {
        return response;
    };
    match spare.wait_for_copy(&app).await {
        Ok((change, machines)) => {
            let machines: Vec<String> = machines.iter().map(i32::to_string).collect();
            for (name, value) in
                [("null9-change", change.write()), ("null9-copied-to", machines.join(","))]
            {
                let value = HeaderValue::try_from(value).expect("made of digits and signs");
                response.headers_mut().insert(name, value);
            }
        }
        // It was done all the same. Without the headers, the app says that nobody knows.
        Err(error) => tracing::warn!(?error, "could not ask whether a spare has a removal"),
    }
    response
}

fn is_removal(request: &Request) -> bool {
    let route = request.extensions().get::<MatchedPath>().map(MatchedPath::as_str);
    let route = route.and_then(|route| route.strip_prefix("/api/v1"));
    REMOVALS.iter().any(|(method, path)| request.method() == method && route == Some(path))
}

impl Spare {
    async fn wait_for_copy(&self, app: &App) -> Result<(Change, Vec<i32>)> {
        let started = Instant::now();
        // The change was committed, so it is before this.
        let place: String = sqlx::query_scalar("SELECT pg_current_wal_flush_lsn()::text")
            .fetch_one(&app.db)
            .await?;
        let place = read_place(&place)
            .ok_or_else(|| Error::Internal("the database named no place".into()))?;
        let change = Change { term: self.term(), machine: self.machine, place };
        loop {
            let copies = self.copies(app, place).await?;
            let have: Vec<i32> =
                copies.iter().filter(|(_, has)| *has).map(|(number, _)| *number).collect();
            // Without a spare that follows, waiting would change nothing.
            if !have.is_empty() || copies.is_empty() || started.elapsed() >= LONGEST {
                return Ok((change, have));
            }
            sleep(Duration::from_millis(100)).await;
        }
    }

    /// The spares that follow right now, and whether each has everything up to this place on
    /// its disk.
    async fn copies(&self, app: &App, place: u64) -> Result<Vec<(i32, bool)>> {
        let query = "SELECT number, has FROM copies($1::pg_lsn) ORDER BY number";
        let db = self.machines_db(app);
        Ok(sqlx::query_as(query).bind(write_place(place)).fetch_all(db).await?)
    }
}

#[derive(Deserialize)]
pub struct Asked {
    change: String,
}

#[derive(Serialize)]
pub struct Has {
    /// Whether the machine in charge has it. False after a takeover that came too early.
    in_charge: bool,
    /// The spares that have it.
    machines: Vec<i32>,
}

/// Where a change from before is by now. The app asks after a removal that no spare had, and
/// after a takeover.
pub async fn has(app: State<App>, _: Caller, Query(asked): Query<Asked>) -> Result<Json<Has>> {
    let spare: &Arc<Spare> = of(&app)?;
    let change = Change::read(&asked.change)
        .ok_or_else(|| Error::Invalid("That is not a change from this server.".into()))?;
    let takeovers: Vec<(i64, i32, String)> = sqlx::query_as(
        "SELECT term, machine, place::text FROM takeovers WHERE term >= $1 ORDER BY term LIMIT 2",
    )
    .bind(change.term)
    .fetch_all(&app.db)
    .await?;
    let in_charge = survived(change, &takeovers);
    let machines = if in_charge {
        let copies = spare.copies(&app, change.place).await?;
        copies.into_iter().filter(|(_, has)| *has).map(|(number, _)| number).collect()
    } else {
        Vec::new()
    };
    Ok(Json(Has { in_charge, machines }))
}

/// Whether a change is in the data that this machine goes on with. `takeovers` are the ones
/// from its term on that this data has been through, with the place of the copy.
fn survived(change: Change, takeovers: &[(i64, i32, String)]) -> bool {
    let mut later = takeovers.iter().peekable();
    // Two spares may have taken over with the same term, and only one of them counts.
    let author = match later.next_if(|(term, ..)| *term == change.term) {
        Some((_, machine, _)) => Some(*machine),
        None => (change.term == 0).then_some(1),
    };
    author == Some(change.machine)
        && later.next().is_none_or(|(_, _, place)| {
            read_place(place).is_some_and(|place| place >= change.place)
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_change_is_read_the_way_it_is_written() {
        let change = Change { term: 3, machine: 2, place: 0x16_B374_D848 };
        assert_eq!(change.write(), "3.2.16/B374D848");
        assert_eq!(Change::read("3.2.16/B374D848"), Some(change));
        for wrong in
            ["", "3.2", "3.2.16", "3.2.16/", "3.2.16/+1", "3.0.1/1", "-1.2.1/1", "1.1.1/1.1"]
        {
            assert_eq!(Change::read(wrong), None, "{wrong}");
        }
    }

    #[test]
    fn only_what_the_copy_had_survives_a_takeover() {
        let change = |term, machine, place| Change { term, machine, place };
        let row = |term, machine, place: &str| (term, machine, place.to_owned());
        // No takeover since.
        assert!(survived(change(0, 1, 9), &[]));
        assert!(survived(change(4, 2, 9), &[row(4, 2, "0/5")]));
        // One since, with a copy up to 5.
        assert!(survived(change(0, 1, 5), &[row(1, 2, "0/5")]));
        assert!(!survived(change(0, 1, 6), &[row(1, 2, "0/5")]));
        // A machine that took over with the same term and lost.
        assert!(!survived(change(4, 3, 1), &[row(4, 2, "0/5")]));
        // From a term that this data never went through.
        assert!(!survived(change(7, 2, 1), &[]));
        assert!(!survived(change(0, 2, 1), &[]));
    }

    #[test]
    fn every_removal_is_a_route() {
        let routes = include_str!("../lib.rs");
        for (method, path) in REMOVALS {
            let (_, after) = routes.split_once(&format!("\"{path}\"")).expect(path);
            let route = after.split(".route(").next().unwrap();
            let name = format!("{}(", method.as_str().to_lowercase());
            assert!(route.contains(&name), "{method} {path}");
        }
    }
}
