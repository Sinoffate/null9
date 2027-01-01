//! What a machine keeps outside the database, so that no copy and no backup sets it back: the
//! highest record it knows, and a takeover that is not finished.

use std::{
    fs::{self, File},
    io::{self, Write},
    net::SocketAddr,
    path::{Path, PathBuf},
    time::{Duration, SystemTime},
};

use serde::{Deserialize, Serialize, de::DeserializeOwned};
use time::OffsetDateTime;
use uuid::Uuid;

use crate::two_factor::Used;

/// The main stopped for a planned change, and no record came. After this long it goes on.
pub const PATIENCE: Duration = Duration::from_secs(60);

const OLD_MACHINE: &str = "old-machine";

/// Everything that is needed to finish a takeover after a power cut.
#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct Takeover {
    pub term: i64,
    #[serde(with = "time::serde::rfc3339")]
    pub at: OffsetDateTime,
    pub planned: bool,
    #[serde(with = "time::serde::rfc3339")]
    pub copied_until: OffsetDateTime,
    /// Where the copy was in the main's log.
    pub place: String,
    pub ends_sign_ins: bool,
    pub user_id: Option<Uuid>,
    /// Second steps that were used while the database took no changes.
    pub used: Vec<Used>,
    /// The whole server moved here with `deploy/move.sh`, or back.
    #[serde(default)]
    pub moved: bool,
}

/// Where this server came from, when it moved here with `deploy/move.sh`. Members can't see it.
#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct OldMachine {
    pub number: i32,
    /// The server's name, such as `https://voice.example`.
    pub url: String,
    /// The old machine itself, wherever the name leads.
    pub at: Option<SocketAddr>,
    /// How long to go on asking it. Until the host says that the door may open, there is none.
    #[serde(with = "time::serde::rfc3339::option")]
    pub until: Option<OffsetDateTime>,
}

pub struct Shelf(PathBuf);

impl Shelf {
    pub fn new(dir: PathBuf) -> Self {
        Self(dir)
    }

    pub fn record(&self) -> io::Result<Option<String>> {
        read(&self.0.join("record"))
    }

    pub fn keep_record(&self, token: &str) -> io::Result<()> {
        write(&self.0, "record", token.as_bytes())
    }

    /// The highest term that this machine ever signed for, or was about to.
    pub fn signed_term(&self) -> io::Result<i64> {
        let found = read(&self.0.join("term"))?;
        found.map_or(Ok(0), |term| term.trim().parse().map_err(io::Error::other))
    }

    pub fn takeover(&self) -> io::Result<Option<Takeover>> {
        json(&self.0.join("takeover"))
    }

    /// Call before signing a record: the term is used up from then on.
    pub fn use_term(&self, term: i64) -> io::Result<()> {
        write(&self.0, "term", term.to_string().as_bytes())
    }

    pub fn old_machine(&self) -> io::Result<Option<OldMachine>> {
        json(&self.0.join(OLD_MACHINE))
    }

    pub fn keep_old_machine(&self, old: &OldMachine) -> io::Result<()> {
        write(&self.0, OLD_MACHINE, &serde_json::to_vec(old)?)
    }

    pub fn forget_old_machine(&self) -> io::Result<()> {
        remove(&self.0.join(OLD_MACHINE))
    }

    /// Call before signing the record of this takeover.
    pub fn begin(&self, takeover: &Takeover) -> io::Result<()> {
        self.use_term(takeover.term)?;
        write(&self.0, "takeover", &serde_json::to_vec(takeover)?)
    }

    pub fn finish(&self) -> io::Result<()> {
        // From an earlier change, in which this machine gave its place away. It would wait for
        // that record. First, so that a power cut in between leaves the takeover to finish.
        remove(&self.0.join("handing-over"))?;
        remove(&self.0.join("takeover"))?;
        File::open(&self.0)?.sync_all()
    }

    /// The main is about to stop for a spare. Also counts after a restart, when the spare may
    /// be about to sign.
    pub fn hand_over(&self) -> io::Result<()> {
        write(&self.0, "handing-over", b"")
    }

    /// How much longer to wait for the record of the spare.
    pub fn still_handing_over(&self) -> io::Result<Option<Duration>> {
        let path = self.0.join("handing-over");
        let since = match fs::metadata(&path) {
            Ok(found) => found.modified()?,
            Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(None),
            Err(error) => return Err(error),
        };
        // A clock that was set back must not keep the group out for long.
        let waited = SystemTime::now().duration_since(since).unwrap_or(PATIENCE);
        let left = PATIENCE.saturating_sub(waited);
        if left.is_zero() {
            remove(&path)?;
            return Ok(None);
        }
        Ok(Some(left))
    }

    pub fn forget_command(&self) -> io::Result<()> {
        remove(&self.path("command"))
    }

    pub fn answer(&self, answer: &impl Serialize) -> io::Result<()> {
        write(&self.0, "answer", &serde_json::to_vec(answer)?)
    }

    pub fn path(&self, name: &str) -> PathBuf {
        self.0.join(name)
    }
}

pub fn json<T: DeserializeOwned>(path: &Path) -> io::Result<Option<T>> {
    Ok(read(path)?.map(|found| serde_json::from_str(&found)).transpose()?)
}

fn read(path: &Path) -> io::Result<Option<String>> {
    match fs::read_to_string(path) {
        Ok(found) => Ok(Some(found)),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error),
    }
}

pub fn remove(path: &Path) -> io::Result<()> {
    match fs::remove_file(path) {
        Err(error) if error.kind() != io::ErrorKind::NotFound => Err(error),
        _ => Ok(()),
    }
}

/// Either the old content or the new one is there after a power cut, and the new one for sure
/// once this returns.
pub fn write(dir: &Path, name: &str, content: &[u8]) -> io::Result<()> {
    let new = dir.join(format!("{name}.new"));
    let mut file = File::create(&new)?;
    file.write_all(content)?;
    file.sync_all()?;
    fs::rename(&new, dir.join(name))?;
    File::open(dir)?.sync_all()
}
