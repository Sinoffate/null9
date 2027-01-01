//! The test on the command line that a login service has to go through before anyone can use
//! it. It shows what nothing else would: whether the service really lets nobody in whom the
//! host has removed.

use std::time::Duration;

use sqlx::PgPool;
use time::OffsetDateTime;
use tokio::{
    io::{AsyncBufRead, AsyncBufReadExt, AsyncWrite, AsyncWriteExt},
    time::{Instant, sleep},
};

use super::{
    is_recent,
    service::{Person, Problem, Renewed, Secrets, Service, Settings, SignIn},
};
use crate::auth::hash_token;

/// How long someone has to sign in.
const PATIENCE: Duration = Duration::from_secs(10 * 60);

/// For a running server: takes what the browser brought back to the test that waits for it.
/// Returns whether one did.
pub async fn pass_on(db: &PgPool, state: &str, code: Option<String>) -> sqlx::Result<bool> {
    let passed = sqlx::query(
        "UPDATE login_tests SET code = $2
         WHERE state_hash = $1 AND code IS NULL AND expires_at > now()",
    )
    .bind(hash_token(state))
    .bind(code.unwrap_or_default())
    .execute(db)
    .await?;
    Ok(passed.rows_affected() == 1)
}

/// How long the parts of the test take. Shorter only when this test is itself tested.
pub struct Pace {
    /// Longer than a sign-in may be old and still count as fresh.
    pub between: Duration,
    /// How long the login service gets to notice that someone was disabled.
    pub to_notice: Duration,
    pub again: Duration,
}

impl Default for Pace {
    fn default() -> Self {
        Self {
            between: Duration::from_secs(70),
            to_notice: Duration::from_secs(60),
            again: Duration::from_secs(5),
        }
    }
}

struct Test<'a, I, O> {
    db: &'a PgPool,
    service: Service,
    input: I,
    output: O,
}

type Outcome<T> = Result<T, String>;

/// Goes through all of it with the host, and turns the login service on if everything worked.
pub async fn run(
    db: &PgPool,
    settings: Settings,
    pace: Pace,
    input: impl AsyncBufRead + Unpin,
    output: impl AsyncWrite + Unpin,
) -> Outcome<()> {
    let mut test = Test { db, service: Service::new(settings), input, output };
    test.introduce().await?;
    let person = test.sign_in_and_renew().await?;
    test.ask_anew(&person.0, &pace).await?;
    test.removal(person, &pace).await?;
    test.turn_on().await
}

fn failed(error: impl std::fmt::Display) -> String {
    format!("Something else went wrong: {error}")
}

impl<I: AsyncBufRead + Unpin, O: AsyncWrite + Unpin> Test<'_, I, O> {
    async fn say(&mut self, text: &str) -> Outcome<()> {
        self.output.write_all(format!("{text}\n").as_bytes()).await.map_err(failed)?;
        self.output.flush().await.map_err(failed)
    }

    async fn enter(&mut self) -> Outcome<()> {
        let mut line = String::new();
        let read = self.input.read_line(&mut line).await.map_err(failed)?;
        if read == 0 { Err("Stopped. Nothing was changed.".into()) } else { Ok(()) }
    }

    async fn introduce(&mut self) -> Outcome<()> {
        let said = self.service.describes_itself().await.map_err(|e| e.to_string())?;
        let settings = &self.service.settings;
        let text = format!(
            "This tests the login service {}.\n\n\
             It has to know these two addresses of this server:\n  \
             to come back to:      {}\n  for logout messages:  {}\n\n\
             Use a person there who is only for this test. You will have to disable them.",
            settings.issuer(),
            settings.own_address("back"),
            settings.own_address("logout"),
        );
        self.say(&text).await?;
        if said["backchannel_logout_supported"] != true {
            self.say(
                "\nThis login service doesn't tell Null9 when someone signs out there. So signing \
                 out there never signs anyone out of Null9.",
            )
            .await?;
        }
        let query = "SELECT count(*) FROM login_ties WHERE issuer <> $1";
        let others: i64 = sqlx::query_scalar(query)
            .bind(self.service.settings.issuer())
            .fetch_one(self.db)
            .await
            .map_err(failed)?;
        if others > 0 {
            self.say(&format!(
                "\n{others} accounts are tied to another login service. Those ties are worth \
                 nothing here, so these people can't sign in. Run untie-all, which gives you a \
                 code for each of them."
            ))
            .await?;
        }
        Ok(())
    }

    async fn sign_in(&mut self, is_fresh: bool) -> Outcome<(SignIn, OffsetDateTime)> {
        let secrets = Secrets::new();
        let state = hash_token(&secrets.state);
        let url = self.service.start(&secrets, is_fresh).await.map_err(|e| e.to_string())?;
        sqlx::query("DELETE FROM login_tests WHERE expires_at < now()")
            .execute(self.db)
            .await
            .map_err(failed)?;
        sqlx::query(
            "INSERT INTO login_tests (state_hash, expires_at)
             VALUES ($1, now() + make_interval(secs => $2))",
        )
        .bind(state)
        .bind(PATIENCE.as_secs_f64())
        .execute(self.db)
        .await
        .map_err(failed)?;
        let started_at = OffsetDateTime::now_utc();
        self.say(&format!("\n  {url}\n\nWaiting for the browser ...")).await?;
        let waiting = Instant::now();
        let code = loop {
            let code: Option<Option<String>> =
                sqlx::query_scalar("SELECT code FROM login_tests WHERE state_hash = $1")
                    .bind(state)
                    .fetch_optional(self.db)
                    .await
                    .map_err(failed)?;
            if let Some(Some(code)) = code {
                break code;
            }
            if waiting.elapsed() > PATIENCE {
                return Err("Nobody signed in within 10 minutes. Is this server running, and can \
                            the browser reach it?"
                    .into());
            }
            sleep(Duration::from_millis(500)).await;
        };
        sqlx::query("DELETE FROM login_tests WHERE state_hash = $1")
            .bind(state)
            .execute(self.db)
            .await
            .map_err(failed)?;
        if code.is_empty() {
            return Err("The login service sent the browser back without a sign-in. Its log says \
                        why."
                .into());
        }
        let sign_in = self.service.finish(code, secrets).await.map_err(|e| e.to_string())?;
        Ok((sign_in, started_at))
    }

    /// Signs someone in, and returns who it is with a token that was renewed once.
    async fn sign_in_and_renew(&mut self) -> Outcome<(Person, String)> {
        self.say(
            "\n1. A sign-in. Open this address in a browser, and sign in as the test person. \
             Keep the browser for the next step.",
        )
        .await?;
        self.renewable().await
    }

    async fn renewable(&mut self) -> Outcome<(Person, String)> {
        let (sign_in, _) = self.sign_in(false).await?;
        let token = sign_in.renewal.ok_or(
            "The login service gave no renewal token. It has to allow the scope offline_access \
             and the grant type refresh_token for Null9.",
        )?;
        match self.service.renew(token.clone(), &sign_in.person).await {
            Renewed::Yes { is_right: false, .. } => {
                Err("The renewal came back with something that isn't right.".into())
            }
            Renewed::Yes { token: new, .. } => Ok((sign_in.person, new.unwrap_or(token))),
            Renewed::No => Err("The login service refused the first renewal.".into()),
            Renewed::Failed(problem) => Err(format!("The first renewal didn't work. {problem}")),
        }
    }

    async fn ask_anew(&mut self, person: &Person, pace: &Pace) -> Outcome<()> {
        for number in ["first", "second"] {
            self.say(&format!(
                "\n2. A fresh sign-in, the {number} of two. Null9 asks for these before serious \
                 steps. This takes a minute first ..."
            ))
            .await?;
            sleep(pace.between).await;
            self.say("Open this in the same browser. It has to ask for the password again.")
                .await?;
            let (sign_in, started_at) = self.sign_in(true).await?;
            if sign_in.person != *person {
                return Err("That was someone else. Start the test again.".into());
            }
            if sign_in.proved_at.is_none() {
                return Err("The login service doesn't say when someone last proved who they are \
                            (auth_time). Null9 needs that before serious steps."
                    .into());
            }
            if !is_recent(sign_in.proved_at, started_at) {
                return Err("The login service didn't ask for the password again. Null9 needs \
                            that before serious steps."
                    .into());
            }
        }
        Ok(())
    }

    async fn removal(&mut self, (person, token): (Person, String), pace: &Pace) -> Outcome<()> {
        self.say(
            "\n3. A removal. Disable the test person at the login service now, and press Enter \
             here.",
        )
        .await?;
        self.enter().await?;
        self.say("Trying whether they still get in. This can take a minute ...").await?;
        let token = match self.until_refused(token, &person, pace).await? {
            // A plain no, as it should be.
            None => return Ok(()),
            Some(token) => token,
        };
        self.say(
            "\nThe login service answered with an error of its own. It does that for someone who \
             was removed, or it is broken. To tell the two, sign in as a second person who is \
             not disabled, in a private window.",
        )
        .await?;
        let (other, _) = self.renewable().await?;
        if other == person {
            return Err("That was the same person. Start the test again.".into());
        }
        // Theirs worked just now, so this has to fail still.
        match self.service.renew(token, &person).await {
            Renewed::No => Ok(()),
            Renewed::Failed(Problem::ServerError) => {
                self.say(
                    "\nIMPORTANT: this login service gives no clear answer about someone who was \
                     removed. They can stay in Null9 for up to a day. To remove someone, always \
                     remove them in Null9 too.",
                )
                .await
            }
            Renewed::Yes { .. } => Err(STILL_IN.into()),
            Renewed::Failed(problem) => Err(problem.to_string()),
        }
    }

    /// `None` after a plain no, or the token if there was an error of the login service.
    async fn until_refused(
        &mut self,
        mut token: String,
        person: &Person,
        pace: &Pace,
    ) -> Outcome<Option<String>> {
        let started = Instant::now();
        loop {
            match self.service.renew(token.clone(), person).await {
                Renewed::No => return Ok(None),
                Renewed::Failed(Problem::ServerError) => return Ok(Some(token)),
                Renewed::Failed(problem) => return Err(problem.to_string()),
                Renewed::Yes { token: new, .. } => token = new.unwrap_or(token),
            }
            if started.elapsed() > pace.to_notice {
                return Err(STILL_IN.into());
            }
            sleep(pace.again).await;
        }
    }

    async fn turn_on(&mut self) -> Outcome<()> {
        let settings = &self.service.settings;
        sqlx::query(
            "INSERT INTO login_services (issuer, client_id) VALUES ($1, $2)
             ON CONFLICT (issuer, client_id) DO UPDATE SET passed_at = now()",
        )
        .bind(settings.issuer())
        .bind(settings.client_id())
        .execute(self.db)
        .await
        .map_err(failed)?;
        let text = format!(
            "\nEverything works. People can sign in with {} from now on. You can delete the test \
             person.",
            settings.host()
        );
        self.say(&text).await
    }
}

const STILL_IN: &str = "The login service goes on letting in someone whom you disabled. So nobody \
                        whom you remove there would be out of Null9, and it stays off. With \
                        Authelia, set access_token_signed_response_alg: RS256 for this client, and \
                        watch: true if people are in a file.";
