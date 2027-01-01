//! Taking over: the button and the command on the spare, and what the main does when a spare
//! asks it to stop.

use std::{
    path::Path,
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use serde_json::json;
use sqlx::{ConnectOptions, postgres::PgConnectOptions};
use time::OffsetDateTime;
use tokio::time::sleep;
use uuid::Uuid;

use super::{
    FromApp, HandOver, Machine, Phase, Record, Spare, Status, locked,
    moving::{self, OldSays},
    of,
    shelf::{self, Takeover},
};
use crate::{
    App, accounts,
    auth::{self, ClientAddress},
    challenges::Purpose,
    error::{Error, Result},
    extract::Json,
    text,
    two_factor::{self, Proof, Step},
};

/// The spare signs within this time or not at all. The main waits twice as long before it goes
/// on, see `shelf::PATIENCE`.
const CATCH_UP: Duration = Duration::from_secs(30);

const BUSY: Error = Error::Refused(
    StatusCode::CONFLICT,
    "taking_over",
    "A machine is already taking over. Look again in a minute.",
);
const TOO_OLD: Error = Error::Refused(
    StatusCode::CONFLICT,
    "copy_too_old",
    "The copy on this machine is more than an hour old. Taking over now takes the command on the \
     machine itself.",
);
const NOT_REACHED: Error = Error::Refused(
    StatusCode::CONFLICT,
    "main_not_reached",
    "The machine in charge can't be reached. Is it switched off, or without a network?",
);
const BEHIND: Error = Error::Refused(
    StatusCode::CONFLICT,
    "copy_behind",
    "The machine in charge is there, but the copy didn't catch up in time. Nothing was changed. \
     The other machine goes on within a minute.",
);

#[derive(Deserialize)]
pub struct Start {
    username: String,
    password: String,
    #[serde(flatten)]
    proof: Proof,
    /// The answer to the question that follows `main_not_reached`.
    #[serde(default)]
    main_is_off: bool,
}

#[derive(Serialize)]
pub struct Started {
    record: String,
}

/// The button of someone who runs this server.
pub async fn start(
    app: FromApp,
    ClientAddress(address): ClientAddress,
    Json(body): Json<Start>,
) -> Result<Json<Started>> {
    app.limits.stranger(address)?;
    let spare = of(&app)?.clone();
    if spare.phase() != Phase::Waiting {
        return Err(super::not_in_charge());
    }
    // First, because the copy also decides who may do this.
    if !spare.copy(&app).await?.is_fresh() {
        return Err(TOO_OLD);
    }
    let user_id = spare.who_asks(&app, body.username, body.password, body.proof).await?;
    // Goes on if the app hangs up, or the main would stop for nothing.
    let task = tokio::spawn({
        let app = app.0.clone();
        async move { spare.take_over(&app, body.main_is_off, Some(user_id)).await }
    });
    let record = task.await.map_err(|e| Error::Internal(e.to_string()))??;
    Ok(Json(Started { record }))
}

/// What the main says to a spare that asked it to stop.
#[derive(Deserialize, Serialize)]
pub struct HandedOver {
    /// The end of its log. `None` until it has stopped.
    place: Option<String>,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub(super) enum Command {
    TakeOver {
        main_is_off: bool,
    },
    /// After a move: the host wants the door of this machine open.
    OpenDoor(OldSays),
    /// After a move: the host wants the old machine back.
    TakeBack {
        new_was_opened: bool,
    },
}

/// How the command on the machine ends.
#[derive(Deserialize, Serialize)]
struct Answer {
    /// `None` if it worked.
    problem: Option<String>,
}

const COMMAND: &str = "command";
const ANSWER: &str = "answer";

/// `null9-server take-over`: asks the server that waits on this machine, and waits until the
/// door is open. Whoever can run it controls the machine, so it needs no account.
pub async fn command(dir: &Path, main_is_off: bool) -> Result<(), String> {
    const WRONG_PART: &str = "The server on this machine does not wait as a spare. Its log says \
                              what it does.";
    give(dir, &Command::TakeOver { main_is_off }, WRONG_PART).await
}

/// Gives the server on this machine a command, and waits until it is done and the door is open.
pub(super) async fn give(dir: &Path, command: &Command, wrong_part: &str) -> Result<(), String> {
    let failed = |e| format!("Cannot ask the server on this machine: {e}");
    shelf::remove(&dir.join(ANSWER)).map_err(failed)?;
    let command = serde_json::to_vec(command).expect("has only plain values");
    shelf::write(dir, COMMAND, &command).map_err(failed)?;
    let started = Instant::now();
    let answer = loop {
        sleep(Duration::from_millis(500)).await;
        if let Some(answer) = shelf::json::<Answer>(&dir.join(ANSWER)).map_err(failed)? {
            break answer;
        }
        if started.elapsed() > CATCH_UP * 2 {
            let _ = shelf::remove(&dir.join(COMMAND));
            return Err(wrong_part.into());
        }
    };
    if let Some(problem) = answer.problem {
        return Err(problem);
    }
    while shelf::Shelf::new(dir.into()).takeover().map_err(failed)?.is_some() {
        if started.elapsed() > Duration::from_secs(300) {
            return Err("This machine is in charge now, but its door is still shut. The log of \
                        the server says why. It keeps trying."
                .into());
        }
        sleep(Duration::from_millis(500)).await;
    }
    Ok(())
}

impl Spare {
    /// Checks everything against the copy, which takes no changes.
    async fn who_asks(
        &self,
        app: &App,
        username: String,
        password: String,
        proof: Proof,
    ) -> Result<Uuid> {
        const WRONG: Error = Error::Unauthorized("Wrong username or password.");
        let username = text::username(&username).map_err(|_| WRONG)?;
        app.limits.take_over(&username)?;
        if password.len() > 1_000 {
            return Err(WRONG);
        }
        let found: Option<(Uuid, String, bool)> = sqlx::query_as(
            "SELECT id, password_hash, is_admin FROM users
             WHERE username = $1 AND NOT being_deleted",
        )
        .bind(&username)
        .fetch_optional(&app.db)
        .await?;
        let stored = found.as_ref().map(|(_, stored, _)| stored.clone());
        let matches = auth::verify_password(app, password, stored).await?;
        let (Some((user_id, _, is_admin)), true) = (found, matches) else { return Err(WRONG) };
        if !is_admin {
            return Err(accounts::NOT_ADMIN);
        }
        let mut db = app.db.acquire().await?;
        if two_factor::is_on(&mut db, user_id).await? {
            let Some(step) = Step::read(proof) else {
                // The password was right, and they will send it again.
                app.limits.take_over_unfinished(&username);
                return Err(two_factor::needed(app, &mut db, user_id, Purpose::TakeOver).await?);
            };
            two_factor::check_on_copy(app, &mut db, user_id, step, &self.used).await?;
        }
        // Someone who is asked whether the main is off sends all of it again.
        app.limits.take_over_unfinished(&username);
        Ok(user_id)
    }

    /// Returns the new record. The rest is done by `finish_takeover`.
    async fn take_over(
        &self,
        app: &App,
        main_is_off: bool,
        user_id: Option<Uuid>,
    ) -> Result<String> {
        let _busy = self.busy.try_lock().map_err(|_| BUSY)?;
        let kept = |e| Error::Internal(format!("cannot read what is kept about takeovers: {e}"));
        if self.shelf.takeover().map_err(kept)?.is_some() {
            return Err(BUSY);
        }
        let stop_by = Instant::now() + CATCH_UP;
        // Only someone who controls the machine itself can go past one that hangs.
        let is_forced = main_is_off && user_id.is_none();
        let planned = self.stop_main(app, main_is_off, is_forced, stop_by).await?;
        let copy = self.copy(app).await?;
        let place: Option<String> =
            sqlx::query_scalar("SELECT pg_last_wal_replay_lsn()::text").fetch_one(&app.db).await?;
        let place = place.ok_or_else(|| Error::Internal("the copy has no place".into()))?;

        // Nothing here waits, and a record that comes in meanwhile has to.
        let mut known = locked(&self.known);
        if planned && Instant::now() >= stop_by {
            return Err(BEHIND);
        }
        let signed = self.shelf.signed_term().map_err(kept)?;
        let term = known.as_ref().map_or(0, |(record, _)| record.term).max(signed) + 1;
        let at = OffsetDateTime::now_utc();
        let takeover = Takeover {
            term,
            at,
            planned,
            copied_until: if planned { at } else { copy.until },
            place,
            ends_sign_ins: !planned && !copy.is_fresh(),
            user_id,
            used: locked(&self.used).clone(),
            moved: false,
        };
        let token = self.sign(&takeover)?;
        self.shelf.begin(&takeover).map_err(|e| {
            Error::Internal(format!("could not note that this machine takes over: {e}"))
        })?;
        // From here on, it is finished even after a power cut.
        *known = Some((self.record_of(&takeover), token.clone()));
        if let Err(error) = self.shelf.keep_record(&token) {
            tracing::error!(%error, "could not keep the record");
        }
        let age = copy.age().map(|age| age.as_secs());
        tracing::warn!(term, planned, copy_age_seconds = age, by = ?user_id, "taking over");
        self.took_over.notify_one();
        Ok(token)
    }

    pub(super) fn record_of(&self, takeover: &Takeover) -> Record {
        Record {
            group: locked(&self.group).group,
            term: takeover.term,
            machine: self.machine,
            iat: takeover.at.unix_timestamp(),
        }
    }

    /// The same each time for the same takeover.
    pub(super) fn sign(&self, takeover: &Takeover) -> Result<String> {
        self.key.sign_record(&self.record_of(takeover))
    }

    /// Asks the machine in charge to stop, and waits until the copy has everything. False if
    /// it is off.
    async fn stop_main(
        &self,
        app: &App,
        main_is_off: bool,
        is_forced: bool,
        stop_by: Instant,
    ) -> Result<bool> {
        let (answers, _) = self.ask_others().await;
        let main = answers.iter().find(|(_, status)| status.state == Phase::InCharge);
        let Some((main, Status { nonce: Some(nonce), .. })) =
            main.map(|(main, status)| (main, status))
        else {
            // One that is about to serve is there, whatever anyone says, and may have more than
            // this copy.
            let in_charge = super::in_charge(&locked(&self.known));
            let is_near = |(machine, status): &(Machine, Status)| match status.state {
                Phase::Starting => true,
                // It stopped for a spare that didn't take over, and goes on within a minute.
                Phase::Closed => machine.number == in_charge,
                // This one can hang for good, for example when its disk is full.
                Phase::Opening => !is_forced,
                Phase::InCharge | Phase::Waiting => false,
            };
            return if answers.iter().any(is_near) {
                Err(BUSY)
            } else if main_is_off {
                Ok(false)
            } else {
                Err(NOT_REACHED)
            };
        };
        let request =
            HandOver { group: locked(&self.group).group, machine: self.machine, nonce: *nonce };
        let body = json!({ "request": self.key.sign_hand_over(&request)? });
        let place = loop {
            if Instant::now() >= stop_by {
                return Err(BEHIND);
            }
            let said: Option<HandedOver> = self.ask(main, "/hand-over", Some(body.clone())).await;
            if let Some(HandedOver { place: Some(place) }) = said {
                break place;
            }
            sleep(Duration::from_secs(1)).await;
        };
        let has_all = "SELECT coalesce(pg_last_wal_replay_lsn() >= $1::pg_lsn, false)";
        while !sqlx::query_scalar::<_, bool>(has_all).bind(&place).fetch_one(&app.db).await? {
            if Instant::now() >= stop_by {
                return Err(BEHIND);
            }
            sleep(Duration::from_millis(200)).await;
        }
        Ok(true)
    }

    /// Looks for a command from the machine itself, and does it.
    pub(super) async fn answer_command(&self, app: &App) {
        let command = match shelf::json::<Command>(&self.shelf.path(COMMAND)) {
            Ok(Some(command)) => command,
            Ok(None) => return,
            Err(error) => {
                tracing::warn!(%error, "could not read a command");
                let _ = self.shelf.forget_command();
                return;
            }
        };
        if let Err(error) = self.shelf.forget_command() {
            tracing::error!(%error, "could not take a command");
            return;
        }
        let done = match command {
            Command::TakeOver { main_is_off } if self.phase() == Phase::Waiting => {
                self.take_over(app, main_is_off, None).await.map(|_| ())
            }
            Command::OpenDoor(said) if self.phase() == Phase::Opening => {
                self.open_held_door(said).await
            }
            Command::TakeBack { new_was_opened } if self.phase() == Phase::Closed => {
                self.return_here(app, new_was_opened).await
            }
            // The old machine was turned on again a moment before.
            Command::OpenDoor(_) => Err(moving::TURNED_ON_AGAIN),
            _ => Err(super::not_in_charge()),
        };
        let problem = match done {
            Ok(()) => None,
            Err(Error::Refused(_, _, message)) => Some(message.to_owned()),
            Err(error) => {
                tracing::error!(?error, "could not take over");
                Some("That didn't work. The log of the server says why.".into())
            }
        };
        if let Err(error) = self.shelf.answer(&Answer { problem }) {
            tracing::error!(%error, "could not answer a command");
        }
    }

    /// Shuts the door of the main for a spare. Until it asks again, or for a minute.
    pub(super) fn stop_for(&self, request: &str) -> Result<HandedOver> {
        let refused = Error::Forbidden("That is no request from a machine of this group.");
        let group = self.group();
        let Some(asked) = self.key.read_hand_over(group.group, request) else {
            return Err(refused);
        };
        let is_other = asked.machine != self.machine
            && group.machines.iter().any(|m| m.number == asked.machine);
        // Changes when the door opens again, so an old request does nothing.
        if !is_other || asked.nonce != *locked(&self.nonce) {
            return Err(refused);
        }
        if self.phase() == Phase::InCharge && !self.is_shut() {
            // Also counts if this machine goes off right now, and comes back.
            self.shelf.hand_over().map_err(|e| {
                Error::Internal(format!("could not note that another machine takes over: {e}"))
            })?;
            tracing::warn!(machine = asked.machine, "stopping, so that another can take over");
            self.shut.send_replace(true);
        }
        Ok(HandedOver { place: locked(&self.place).clone() })
    }

    /// Nobody is served here. Ends when a spare that asked this machine to stop didn't take
    /// over after all.
    pub(super) async fn stay_closed(&self, app: &App, options: &PgConnectOptions) {
        let hands_over = || self.is_in_charge();
        if hands_over() {
            match end_of_log(options).await {
                Ok(place) => *locked(&self.place) = Some(place),
                Err(error) => tracing::error!(%error, "could not find the end of the log"),
            }
        }
        let mut next_round = Instant::now();
        loop {
            if hands_over() {
                match self.shelf.still_handing_over() {
                    Ok(Some(_)) => {}
                    Ok(None) => {
                        // From now on, the spare's request from before counts for nothing.
                        *locked(&self.nonce) = Uuid::new_v4();
                        *locked(&self.place) = None;
                        tracing::warn!("no other machine took over, so this one goes on");
                        return;
                    }
                    Err(error) => tracing::error!(%error, "could not read whether to go on"),
                }
            } else {
                self.answer_command(app).await;
                if self.is_in_charge() {
                    return;
                }
            }
            if Instant::now() >= next_round {
                next_round = Instant::now() + super::ASK_EVERY;
                self.ask_others().await;
                if !hands_over()
                    && let Some(media) = &app.media
                    && let Err(error) = media.end_all().await
                {
                    // Also when it is off, which is as good, and how a move leaves it.
                    if self.has_moved() {
                        tracing::debug!(?error, "could not end the calls on this machine");
                    } else {
                        tracing::warn!(?error, "could not end the calls on this machine");
                    }
                }
            }
            sleep(Duration::from_secs(1)).await;
        }
    }
}

/// Cuts off whatever of this server still writes, and says where the log ends then.
async fn end_of_log(options: &PgConnectOptions) -> sqlx::Result<String> {
    let mut db = options.connect().await?;
    sqlx::query(
        "SELECT pg_terminate_backend(pid, 1000) FROM pg_stat_activity
         WHERE datname = current_database() AND usename = current_user
             AND pid <> pg_backend_pid()",
    )
    .execute(&mut db)
    .await?;
    sqlx::query_scalar("SELECT pg_current_wal_lsn()::text").fetch_one(&mut db).await
}
