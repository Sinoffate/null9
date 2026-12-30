//! Key packages: what others add this device with while it is off.

use null9_call_keys::rules::CIPHERSUITE;
use openmls::prelude::{
    CredentialWithKey, KeyPackage, KeyPackageRef, MlsMessageOut, OpenMlsProvider as _,
    tls_codec::Serialize as _,
};
use openmls_traits::storage::StorageProvider as _;
use rusqlite::params;

use crate::{
    error::{Error, Result},
    store::Change,
};

const DAY: i64 = 24 * 60 * 60 * 1000;
/// How many unused ones the server has at most, and when it is time for more.
const FULL: u32 = 50;
const FEW: u32 = 20;
/// How long the last resort is used.
const WEEK: i64 = 7 * DAY;
/// After this, none can be used any more: OpenMLS makes them for 84 days, and a welcome
/// waits on the server for 30.
const OLD: i64 = 115 * DAY;

/// For `PUT /me/key-packages`.
pub struct Packages {
    pub packages: Vec<Vec<u8>>,
    pub last_resort: Option<Vec<u8>>,
}

impl Change<'_> {
    pub fn own_credential(&self) -> CredentialWithKey {
        CredentialWithKey {
            credential: self.me.identity.credential(),
            signature_key: self.me.device_key.as_slice().into(),
        }
    }

    /// What the server needs when it has `left` unused ones. The same again until
    /// [`Change::packages_kept`], because its answer may be lost.
    pub fn packages(&self, left: u32, now: i64) -> Result<Packages> {
        if !self.unsent(false)?.is_empty() || !self.unsent(true)?.is_empty() {
            return self.all_unsent();
        }
        if left < FEW {
            for _ in left..FULL {
                self.make_package(false, now)?;
            }
        }
        let newest: Option<i64> = self.db.query_row(
            "SELECT max(made_at) FROM package WHERE last_resort = 1",
            [],
            |row| row.get(0),
        )?;
        if newest.is_none_or(|newest| (now - newest).abs() >= WEEK) {
            self.make_package(true, now)?;
        }
        self.all_unsent()
    }

    fn all_unsent(&self) -> Result<Packages> {
        let last_resort = self.unsent(true)?.pop();
        Ok(Packages { packages: self.unsent(false)?, last_resort })
    }

    fn unsent(&self, last_resort: bool) -> Result<Vec<Vec<u8>>> {
        let mut found = self.db.prepare_cached(
            "SELECT data FROM package WHERE sent = 0 AND last_resort = ?1 ORDER BY rowid",
        )?;
        let all = found.query_map([last_resort], |row| row.get(0))?;
        Ok(all.collect::<rusqlite::Result<_>>()?)
    }

    pub fn packages_kept(&self) -> Result<()> {
        self.db.execute("UPDATE package SET sent = 1", [])?;
        Ok(())
    }

    fn make_package(&self, last_resort: bool, now: i64) -> Result<()> {
        let mut builder = KeyPackage::builder();
        if last_resort {
            builder = builder.mark_as_last_resort();
        }
        let made = builder
            .build(CIPHERSUITE, &self.provider, self.signer, self.own_credential())
            .map_err(|_| Error::Internal)?;
        let package = made.key_package();
        let name = package.hash_ref(self.provider.crypto()).map_err(|_| Error::Internal)?;
        let data = MlsMessageOut::from(package.clone())
            .tls_serialize_detached()
            .map_err(|_| Error::Internal)?;
        self.db.execute(
            "INSERT INTO package (ref, data, last_resort, made_at) VALUES (?1, ?2, ?3, ?4)",
            params![serde_json::to_vec(&name)?, data, last_resort, now],
        )?;
        Ok(())
    }

    /// Forgets last resorts that a newer one replaced, and those that ran out. Call it only
    /// when every welcome that the server had was used.
    pub fn forget_old_packages(&self, now: i64) -> Result<()> {
        let mut found = self.db.prepare(
            "SELECT ref FROM package WHERE sent = 1 AND (made_at < ?1 OR last_resort = 1
                AND made_at < (SELECT max(made_at) FROM package WHERE sent = 1 AND last_resort = 1))",
        )?;
        let old: Vec<Vec<u8>> =
            found.query_map([now - OLD], |row| row.get(0))?.collect::<rusqlite::Result<_>>()?;
        for name in old {
            self.forget_package(&serde_json::from_slice(&name)?)?;
        }
        Ok(())
    }

    pub fn forget_package(&self, name: &KeyPackageRef) -> Result<()> {
        self.provider.storage().delete_key_package(name)?;
        self.db.execute("DELETE FROM package WHERE ref = ?1", [serde_json::to_vec(name)?])?;
        Ok(())
    }
}
