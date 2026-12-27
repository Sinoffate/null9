//! Making the first account on a new installation. Strangers can reach one before its owner
//! does, so this takes a code that only the owner has seen.

use axum::http::StatusCode;
use serde::Deserialize;
use sha2::{Digest, Sha256};
use sqlx::PgExecutor;

use crate::{
    App,
    accounts::{self, SignedIn},
    auth::{self, ClientAddress},
    error::{Error, Result},
    extract::Json,
    text,
};

/// Kept as a hash, so that comparing takes equally long however much of a guess is right.
#[derive(Clone, PartialEq)]
pub struct Code([u8; 32]);

impl Code {
    /// Capitals, spaces and dashes make no difference, because people may type it by hand.
    fn read(typed: &str) -> Self {
        Self(Sha256::digest(simplify(typed)).into())
    }

    /// The code that the owner chose, if it is hard enough to guess.
    pub fn choose(code: &str) -> Option<Self> {
        (simplify(code).len() >= 16).then(|| Self::read(code))
    }
}

fn simplify(code: &str) -> String {
    let ignored = |c: char| c.is_whitespace() || c == '-';
    code.chars().filter(|c| !ignored(*c)).collect::<String>().to_ascii_lowercase()
}

#[derive(Deserialize)]
pub struct Setup {
    code: String,
    username: String,
    password: String,
    display_name: Option<String>,
    #[serde(default)]
    device_name: String,
}

/// The last admin cannot be deleted, so once this is false it stays false.
pub async fn has_no_accounts(db: impl PgExecutor<'_>) -> Result<bool> {
    Ok(sqlx::query_scalar("SELECT NOT EXISTS (SELECT FROM users)").fetch_one(db).await?)
}

/// Whether the first account can be made with a code.
pub async fn is_needed(app: &App) -> Result<bool> {
    Ok(app.config.setup_code.is_some() && has_no_accounts(&app.db).await?)
}

pub async fn set_up(
    app: axum::extract::State<App>,
    ClientAddress(address): ClientAddress,
    Json(body): Json<Setup>,
) -> Result<(StatusCode, Json<SignedIn>)> {
    const DONE: Error = Error::Conflict(
        "This server already has an account. Sign in, or ask the person who runs it for an invite.",
    );
    app.limits.register(address)?;
    if !has_no_accounts(&app.db).await? {
        return Err(DONE);
    }
    let Some(code) = &app.config.setup_code else {
        return Err(Error::Unavailable("This server has no setup code."));
    };
    if *code != Code::read(&body.code) {
        return Err(Error::Forbidden("That setup code is not right. Check it and try again."));
    }
    let username = text::username(&body.username)?;
    let display_name =
        text::name("The display name", body.display_name.as_deref().unwrap_or(&username), 40)?;
    let device_name = text::line("The device name", &body.device_name, 60)?;
    text::password(&body.password)?;
    let password_hash = auth::hash_password(&app, body.password).await?;

    let mut tx = app.db.begin().await?;
    // Holds off every other new account until this one is there.
    sqlx::query("LOCK TABLE users IN SHARE ROW EXCLUSIVE MODE").execute(&mut *tx).await?;
    if !has_no_accounts(&mut *tx).await? {
        return Err(DONE);
    }
    let account = accounts::insert(&mut tx, &username, &display_name, &password_hash, true).await?;
    let token = auth::start_session(&mut tx, account.id, &device_name).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(SignedIn { account, token })))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_code_can_be_typed_by_hand() {
        let code = Code::choose("a1b2-c3d4-e5f6-a7b8-c9d0").unwrap();
        for same in ["A1B2C3D4E5F6A7B8C9D0", " a1b2 c3d4 e5f6 a7b8 c9d0\n"] {
            assert!(code == Code::read(same), "{same}");
        }
        for wrong in ["", "a1b2-c3d4-e5f6-a7b8-c9d", "a1b2-c3d4-e5f6-a7b8-c9d1"] {
            assert!(code != Code::read(wrong), "{wrong}");
        }
        assert!(Code::choose("a1b2-c3d4-e5f6-a7b").is_none());
    }
}
