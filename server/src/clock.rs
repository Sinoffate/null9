//! Whose clock counts on this server.

use sqlx::PgPool;

use crate::error::Result;

/// The time zone that the host chose, or UTC if PostgreSQL can't use it.
pub async fn zone<'a>(db: &PgPool, chosen: &'a str) -> Result<&'a str> {
    let asked = sqlx::query("SELECT now() AT TIME ZONE $1").bind(chosen).execute(db).await;
    match asked {
        Ok(_) => Ok(chosen),
        // PostgreSQL's code for a value that it can't use.
        Err(sqlx::Error::Database(error)) if error.code().as_deref() == Some("22023") => {
            tracing::error!("NULL9_TIME_ZONE is not a known time zone, so this server uses UTC");
            Ok("UTC")
        }
        Err(error) => Err(error.into()),
    }
}
