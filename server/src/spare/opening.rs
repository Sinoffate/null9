//! What a machine that took over does before it opens the door. Each step may be cut off by a
//! power cut, and the next start does it again.

use std::time::Duration;

use futures_util::future::join_all;
use serde_json::json;
use sqlx::{
    AssertSqlSafe, ConnectOptions, Connection, Postgres, Transaction, postgres::PgConnectOptions,
};
use tokio::time::sleep;

use super::{Spare, Status, locked, shelf::Takeover};
use crate::{
    App,
    error::{Error, Result},
    pool, two_factor, update_tables,
};

/// Far more than a main writes while its copy is away for an hour.
const SKIPPED_NUMBERS: i64 = 1_000_000;

impl Spare {
    /// Returns whether this machine opens the door now. It tries for as long as it takes.
    pub(super) async fn finish_takeover(&self, app: &App, options: &PgConnectOptions) -> bool {
        loop {
            match self.try_to_finish(app, options).await {
                Ok(is_done) => return is_done,
                Err(error) => {
                    tracing::error!(?error, "could not finish taking over, so the door is shut");
                }
            }
            sleep(Duration::from_secs(5)).await;
        }
    }

    /// False if another machine is in charge by now.
    async fn try_to_finish(&self, app: &App, options: &PgConnectOptions) -> Result<bool> {
        let kept = |e| Error::Internal(format!("cannot use what is kept about takeovers: {e}"));
        let Some(takeover) = self.shelf.takeover().map_err(kept)? else { return Ok(true) };
        let own = self.record_of(&takeover);
        let token = self.sign(&takeover)?;
        {
            let mut known = locked(&self.known);
            let highest = known.as_ref().map(|(record, _)| record);
            if highest.is_some_and(|highest| highest.is_higher_than(Some(&own))) {
                tracing::warn!("another machine took over as well, and that one counts");
                self.shelf.finish().map_err(kept)?;
                return Ok(false);
            }
            if highest != Some(&own) {
                *known = Some((own, token.clone()));
            }
            // Also if it is known: the power may have gone before it was on the disk.
            self.shelf.keep_record(&token).map_err(kept)?;
        }
        // The old main hears of it a little earlier this way. It asks by itself anyway.
        let body = json!({ "record": token });
        join_all(self.others().iter().map(async |machine| {
            let _: Option<Status> = self.ask(machine, "/record", Some(body.clone())).await;
        }))
        .await;
        // Asked again, because the record of another may have been the answer.
        if !self.is_in_charge() {
            self.shelf.finish().map_err(kept)?;
            return Ok(false);
        }

        let is_copy = "SELECT pg_is_in_recovery()";
        let mut db = options.connect().await?;
        if sqlx::query_scalar(is_copy).fetch_one(&mut db).await? {
            let promoted: bool =
                sqlx::query_scalar("SELECT promote()").fetch_one(self.machines_db(app)).await?;
            if !promoted {
                return Err(Error::Internal("the database takes no changes yet".into()));
            }
        }
        db.close().await?;
        // What a connection may do was decided when it was made, so these are new ones.
        update_tables(options.clone()).await.map_err(Error::Internal)?;
        let db = pool(options.clone()).await.map_err(Error::Internal)?;
        prepare(db.begin().await?, self.machine, &takeover).await?;
        db.close().await;
        self.shelf.finish().map_err(kept)?;
        tracing::warn!(term = takeover.term, "took over");
        Ok(true)
    }
}

/// All of it or nothing, and only once for each term.
async fn prepare(
    mut tx: Transaction<'static, Postgres>,
    machine: i32,
    takeover: &Takeover,
) -> Result<()> {
    let noted = sqlx::query(
        "INSERT INTO takeovers (term, machine, at, planned, copied_until, place, user_id, moved)
         VALUES ($1, $2, $3, $4, $5, $6::pg_lsn, (SELECT id FROM users WHERE id = $7), $8)
         ON CONFLICT DO NOTHING",
    )
    .bind(takeover.term)
    .bind(machine)
    .bind(takeover.at)
    .bind(takeover.planned)
    .bind(takeover.copied_until)
    .bind(&takeover.place)
    .bind(takeover.user_id)
    .bind(takeover.moved)
    .execute(&mut *tx)
    .await?;
    if noted.rows_affected() == 0 {
        return Ok(());
    }
    two_factor::note_used(&mut tx, &takeover.used).await?;
    // Someone who was taken out of a call would get back into the old group.
    sqlx::query("DELETE FROM call_groups").execute(&mut *tx).await?;
    // Also after a planned one: every count of days starts anew on another machine.
    sqlx::query("SELECT stand_ins_start_anew()").execute(&mut *tx).await?;
    if !takeover.planned {
        // Otherwise the numbers of what was lost would be given out again, and apps that saw
        // those would skip the new ones.
        sqlx::query("UPDATE servers SET last_event = last_event + $1")
            .bind(SKIPPED_NUMBERS)
            .execute(&mut *tx)
            .await?;
        sqlx::query("DELETE FROM events").execute(&mut *tx).await?;
        sqlx::query("UPDATE conversations SET last_number = last_number + $1")
            .bind(SKIPPED_NUMBERS)
            .execute(&mut *tx)
            .await?;
        // The same tables that `deploy/backup.sh` leaves out. Each app then announces its
        // device again. This fails, and the door stays shut, if another table points to one.
        let tables: Option<String> = sqlx::query_scalar(
            r"SELECT string_agg(quote_ident(tablename), ', ') FROM pg_tables
              WHERE schemaname = 'public' AND tablename LIKE 'direct\_%'",
        )
        .fetch_one(&mut *tx)
        .await?;
        let tables =
            tables.ok_or_else(|| Error::Internal("found no tables of private messages".into()))?;
        // Names from the database itself, already quoted.
        sqlx::raw_sql(AssertSqlSafe(format!("TRUNCATE {tables}"))).execute(&mut *tx).await?;
    }
    if takeover.ends_sign_ins {
        // Nobody can say who was signed out or changed their password in between.
        sqlx::query("DELETE FROM sessions").execute(&mut *tx).await?;
    }
    tx.commit().await?;
    Ok(())
}
