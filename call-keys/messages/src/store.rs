//! The sealed file. Everything that changes it is one transaction, so a crash leaves either
//! all of it or nothing.

use std::path::Path;

use null9_call_keys::{Person, direct::Kind};
use openmls::prelude::OpenMlsProvider;
use openmls_basic_credential::SignatureKeyPair;
use openmls_rust_crypto::RustCrypto;
use openmls_sqlite_storage::{Codec, SqliteStorageProvider};
use rusqlite::{Connection, OptionalExtension as _, Transaction, TransactionBehavior, params};
use serde::{Serialize, de::DeserializeOwned};
use uuid::Uuid;
use zeroize::Zeroizing;

use crate::error::{Error, Result};

const SCHEMA: &str = include_str!("schema.sql");
const SCHEMA_2: &str = include_str!("schema-2.sql");
const SCHEMA_VERSION: i64 = 2;

#[derive(Default)]
pub(crate) struct Json;

impl Codec for Json {
    type Error = serde_json::Error;

    fn to_vec<T: Serialize>(value: &T) -> std::result::Result<Vec<u8>, Self::Error> {
        serde_json::to_vec(value)
    }

    fn from_slice<T: DeserializeOwned>(slice: &[u8]) -> std::result::Result<T, Self::Error> {
        serde_json::from_slice(slice)
    }
}

/// What OpenMLS needs, inside one transaction.
pub(crate) struct Provider<'a> {
    crypto: &'a RustCrypto,
    storage: SqliteStorageProvider<Json, &'a Connection>,
}

impl<'a> OpenMlsProvider for Provider<'a> {
    type CryptoProvider = RustCrypto;
    type RandProvider = RustCrypto;
    type StorageProvider = SqliteStorageProvider<Json, &'a Connection>;

    fn storage(&self) -> &Self::StorageProvider {
        &self.storage
    }

    fn crypto(&self) -> &Self::CryptoProvider {
        self.crypto
    }

    fn rand(&self) -> &Self::RandProvider {
        self.crypto
    }
}

/// One change of the file while it is being made.
pub(crate) struct Change<'a> {
    pub db: &'a Connection,
    pub provider: Provider<'a>,
    pub signer: &'a SignatureKeyPair,
    pub me: &'a Person,
}

pub(crate) struct Store {
    db: Connection,
    crypto: RustCrypto,
    signer: SignatureKeyPair,
    pub me: Person,
}

impl Store {
    pub fn open(path: &Path, key: &[u8; 32], me: Person, signer: SignatureKeyPair) -> Result<Self> {
        create(path)?;
        let mut db = Connection::open(path)?;
        db.busy_timeout(std::time::Duration::ZERO)?;
        unlock(&db, key)?;
        // The journal is sealed too, but temporary files would not be.
        db.execute_batch(
            "PRAGMA temp_store = MEMORY; PRAGMA secure_delete = ON; PRAGMA foreign_keys = ON;
             PRAGMA synchronous = EXTRA;",
        )?;
        db.query_row("PRAGMA locking_mode = EXCLUSIVE", [], |_| Ok(()))?;
        // Reads the file for the first time, and keeps every other program out from now on.
        db.execute_batch("BEGIN EXCLUSIVE; COMMIT;")?;
        SqliteStorageProvider::<Json, _>::new(&mut db)
            .run_migrations()
            .map_err(|_| Error::Storage)?;
        let mut store = Self { db, crypto: RustCrypto::default(), signer, me };
        store.change(|change| change.prepare())?;
        Ok(store)
    }

    /// Only reads, and undoes whatever `work` changed.
    pub fn look<T>(&self, work: impl FnOnce(&Change) -> Result<T>) -> Result<T> {
        let transaction = self.db.unchecked_transaction()?;
        work(&change(&transaction, &self.crypto, &self.signer, &self.me))
    }

    /// Does all of `work`, or nothing.
    pub fn change<T>(&mut self, work: impl FnOnce(&Change) -> Result<T>) -> Result<T> {
        let Self { db, crypto, signer, me } = self;
        let transaction = db.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let done = work(&change(&transaction, crypto, signer, me))?;
        transaction.commit()?;
        Ok(done)
    }
}

fn change<'a>(
    transaction: &'a Transaction,
    crypto: &'a RustCrypto,
    signer: &'a SignatureKeyPair,
    me: &'a Person,
) -> Change<'a> {
    let storage = SqliteStorageProvider::new(&**transaction);
    Change { db: transaction, provider: Provider { crypto, storage }, signer, me }
}

/// Makes the file, if there is none, so that only this person's programs can open it.
fn create(path: &Path) -> Result<()> {
    let mut options = std::fs::OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
    match options.open(path) {
        Err(error) if error.kind() != std::io::ErrorKind::AlreadyExists => Err(Error::Storage),
        _ => Ok(()),
    }
}

pub(crate) fn delete(path: &Path) -> Result<()> {
    let mut journal = path.as_os_str().to_owned();
    journal.push("-journal");
    for file in [path, Path::new(&journal)] {
        match std::fs::remove_file(file) {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => {
                return Err(Error::Storage);
            }
            _ => {}
        }
    }
    Ok(())
}

fn unlock(db: &Connection, key: &[u8; 32]) -> Result<()> {
    // Room for all of it from the start, so that growing leaves no copy behind.
    let mut hex = Zeroizing::new(String::with_capacity(80));
    hex.push_str("x'");
    for byte in key {
        for half in [byte >> 4, byte & 15] {
            hex.push(char::from_digit(half.into(), 16).ok_or(Error::Internal)?);
        }
    }
    hex.push('\'');
    db.pragma_update(None, "key", hex.as_str())?;
    // A plain SQLite would ignore the key without a word, and write everything readable.
    let version: Option<String> =
        db.query_row("PRAGMA cipher_version", [], |row| row.get(0)).optional()?;
    if version.is_none() { Err(Error::Internal) } else { Ok(()) }
}

impl Change<'_> {
    fn prepare(&self) -> Result<()> {
        let version: i64 = self.db.query_row("PRAGMA user_version", [], |row| row.get(0))?;
        // Made by a later version of the app.
        if !(0..=SCHEMA_VERSION).contains(&version) {
            return Err(Error::Storage);
        }
        if version < 1 {
            self.db.execute_batch(SCHEMA)?;
        }
        if version < 2 {
            self.db.execute_batch(SCHEMA_2)?;
            self.find_picture_words()?;
        }
        if version < SCHEMA_VERSION {
            self.db.pragma_update(None, "user_version", SCHEMA_VERSION)?;
        }
        let me = self.me;
        let before: Option<(Uuid, Uuid, Vec<u8>)> = self
            .db
            .query_row("SELECT user, session, key FROM owner", [], |row| {
                Ok((row.get(0)?, row.get(1)?, row.get(2)?))
            })
            .optional()?;
        let Some((user, session, key)) = before else {
            self.db.execute(
                "INSERT INTO owner (user, session, key) VALUES (?1, ?2, ?3)",
                params![me.identity.user, me.identity.session, me.device_key],
            )?;
            return Ok(());
        };
        if user != me.identity.user {
            return Err(Error::NotYours);
        }
        if key != me.device_key {
            // Nobody approved this key.
            self.db
                .execute("DELETE FROM claim WHERE user = ?1 AND key = ?2", params![user, key])?;
            self.db.execute("UPDATE owner SET approved = 0", [])?;
        } else if session == me.identity.session {
            return Ok(());
        }
        self.start_over()?;
        self.db.execute(
            "UPDATE owner SET session = ?1, key = ?2",
            params![me.identity.session, me.device_key],
        )?;
        Ok(())
    }

    /// Forgets everything that belonged to the old sign-in. The history and what the person
    /// knows about others stay, and each conversation waits until this device is added.
    fn start_over(&self) -> Result<()> {
        for group in self.group_ids()? {
            self.delete_group(group)?;
        }
        self.db.execute_batch(
            "DELETE FROM openmls_key_packages; DELETE FROM package; DELETE FROM starting;
             DELETE FROM outbox WHERE what <> 'message';
             UPDATE outbox SET data = NULL;
             UPDATE conversation SET state = 'out';",
        )?;
        Ok(())
    }

    fn group_ids(&self) -> Result<Vec<Uuid>> {
        let mut found = self
            .db
            .prepare("SELECT group_id FROM conversation UNION SELECT group_id FROM starting")?;
        let ids = found.query_map([], |row| row.get(0))?.collect::<rusqlite::Result<_>>()?;
        Ok(ids)
    }
}

/// How a kind stands in the file.
pub(crate) fn kind_text(kind: Kind) -> String {
    match kind {
        Kind::Own(user) => format!("own {user}"),
        Kind::Pair(one, other) => format!("pair {} {}", one.min(other), one.max(other)),
        Kind::Group => "group".to_owned(),
    }
}

pub(crate) fn read_kind(text: &str) -> Result<Kind> {
    let mut parts = text.split(' ');
    let name = parts.next();
    let mut id = || parts.next().and_then(|id| Uuid::try_parse(id).ok()).ok_or(Error::Storage);
    Ok(match name {
        Some("own") => Kind::Own(id()?),
        Some("pair") => Kind::Pair(id()?, id()?),
        Some("group") => Kind::Group,
        _ => return Err(Error::Storage),
    })
}
