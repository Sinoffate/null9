//! Which version of Null9 this is, for the people who run the installation. They are the
//! ones who can update it, and strangers must not learn which old version is running.

use std::sync::LazyLock;

use serde::Serialize;
use sqlx::PgExecutor;

use crate::{
    App,
    auth::Caller,
    error::{Error, Result},
    extract::Json,
    updates,
};

/// The app and the server share their versions, and a release is refused if this file does
/// not fit its tag.
const PATCH_NOTES: &str = include_str!("../../app/CHANGELOG.md");

static VERSION: LazyLock<Version> =
    LazyLock::new(|| Version::read(PATCH_NOTES).expect("the patch notes start with a version"));

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Version {
    version: &'static str,
    /// False for a build from before the release of `version`, such as a test build.
    released: bool,
}

impl Version {
    /// Reads the newest entry, such as `## 0.3.0 - 2027-01-31`. Test versions have a name
    /// such as `0.3.0-test.57`.
    fn read(notes: &'static str) -> Option<Self> {
        let heading = notes.lines().find_map(|line| line.strip_prefix("## "))?;
        let (version, label) = heading.split_once(" - ").unwrap_or((heading, ""));
        let (numbers, test) = version.split_once("-test.").unwrap_or((version, "0"));
        let is_version = numbers.split('.').count() == 3
            && numbers.split('.').chain([test]).all(|part| part.parse::<u32>().is_ok());
        let released = !label.to_lowercase().contains("not released");
        is_version.then_some(Self { version, released })
    }
}

#[derive(Serialize)]
pub struct Shown {
    #[serde(flatten)]
    version: &'static Version,
    /// Null where this server can't be updated from the app.
    update: Option<updates::Status>,
}

pub async fn show(app: axum::extract::State<App>, caller: Caller) -> Result<Json<Shown>> {
    require_admin(&app, caller).await?;
    Ok(Json(Shown { version: &VERSION, update: updates::status(&app).await }))
}

/// Whether the caller is one of the people who run the installation.
pub async fn is_admin(db: impl PgExecutor<'_>, caller: Caller) -> Result<bool> {
    let query = sqlx::query_scalar("SELECT is_admin FROM users WHERE id = $1");
    Ok(query.bind(caller.user_id).fetch_one(db).await?)
}

pub async fn require_admin(app: &App, caller: Caller) -> Result<()> {
    if !is_admin(&app.db, caller).await? {
        return Err(Error::Forbidden("Only the people who run this server can see its version."));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_newest_entry_of_the_patch_notes_is_the_version() {
        let read = |notes| Version::read(notes).map(|found| (found.version, found.released));
        let older = "# Patch notes\n\n## 0.3.1 - 2027-02-01\n\n### New\n\n## 0.3.0 - 2027-01-31\n";
        assert_eq!(read(older), Some(("0.3.1", true)));
        assert_eq!(read("## 0.4.0 - Not released yet\n"), Some(("0.4.0", false)));
        assert_eq!(read("## 0.3.0-test.57 - 2026-12-29\n"), Some(("0.3.0-test.57", true)));
        assert_eq!(read("## 0.3.0-test.x - 2026-12-29\n"), None);
        assert_eq!(read("## Soon\n"), None);
        assert_eq!(read("# Patch notes\n"), None);
    }

    #[test]
    fn this_build_knows_its_version() {
        assert!(!VERSION.version.is_empty());
    }
}
