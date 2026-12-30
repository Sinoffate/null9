//! The code of the locked backup, and the keys made from it, as in
//! `docs/direct-message-interface.md` under "The locked backup". The cryptography is that of
//! the library `hkdf`, through the one that OpenMLS uses.

use openmls_rust_crypto::RustCrypto;
use openmls_traits::{crypto::OpenMlsCrypto as _, types::HashType};
use serde::{Deserialize, Serialize};
use uuid::Uuid;
use zeroize::{Zeroize as _, Zeroizing};

use crate::{
    content::key,
    error::{Error, Result},
    sealed_file::random,
};

const CODE: usize = 20;
const GROUPS: usize = 8;
const GROUP: usize = 4;
/// Crockford's Base32, which leaves out letters that look like others.
const LETTERS: &[u8; 32] = b"0123456789ABCDEFGHJKMNPQRSTVWXYZ";
/// The random bytes that stand before everything sealed with a key from the code.
pub(crate) const SALT: usize = 32;

/// 160 random bits that a person writes down. Not `Debug`, so that no log can hold it.
pub struct BackupCode {
    code: Zeroizing<[u8; CODE]>,
    /// Not one that somebody typed.
    pub(crate) is_new: bool,
}

impl BackupCode {
    pub fn new() -> Result<Self> {
        Ok(Self { code: Zeroizing::new(random()?), is_new: true })
    }

    /// Reads what someone typed. Spaces, hyphens and capitals make no difference, nor does an
    /// O for a 0, or an I or L for a 1.
    pub fn read(typed: &str) -> Option<Self> {
        let letters = letters(typed);
        if letters.len() != GROUPS * GROUP {
            return None;
        }
        let mut code = Zeroizing::new([0; CODE]);
        // Eight letters are exactly five bytes.
        for (part, letters) in code.chunks_mut(5).zip(letters.chunks(8)) {
            let mut bits = 0;
            for letter in letters {
                let value = LETTERS.iter().position(|one| one == letter)?;
                bits = bits << 5 | value as u64;
            }
            part.copy_from_slice(&bits.to_be_bytes()[3..]);
        }
        Some(Self { code, is_new: false })
    }

    /// Eight groups of four, with hyphens between them.
    pub fn text(&self) -> Zeroizing<String> {
        let mut text = Zeroizing::new(String::with_capacity(GROUPS * (GROUP + 1)));
        for part in self.code.chunks(5) {
            let bits = part.iter().fold(0, |bits, byte| bits << 8 | u64::from(*byte));
            for place in 0..8 {
                if place % GROUP == 0 && !text.is_empty() {
                    text.push('-');
                }
                text.push(LETTERS[(bits >> (35 - 5 * place) & 31) as usize].into());
            }
        }
        text
    }

    /// Whether this is the group at `place`, counted from 0, to make sure that the person
    /// wrote the code down.
    pub fn is_group(&self, place: usize, typed: &str) -> bool {
        self.text()
            .split('-')
            .nth(place)
            .is_some_and(|group| group.as_bytes() == letters(typed).as_slice())
    }

    pub(crate) fn key(&self, user: Uuid) -> Result<BackupKey> {
        let info = [&b"null9 backup v1"[..], user.as_bytes()].concat();
        Ok(BackupKey(derive(&*self.code, &[], &info)?.to_vec()))
    }
}

/// What was typed, as it would stand in a code.
fn letters(typed: &str) -> Zeroizing<Vec<u8>> {
    let mut letters = Zeroizing::new(Vec::with_capacity(typed.len()));
    letters.extend(typed.bytes().filter(|byte| *byte != b'-' && !byte.is_ascii_whitespace()).map(
        |byte| match byte.to_ascii_uppercase() {
            b'O' => b'0',
            b'I' | b'L' => b'1',
            letter => letter,
        },
    ));
    letters
}

/// The key that an approved device keeps, so that it can add to the backup. Not `Debug`, so
/// that no log can hold it.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BackupKey(#[serde(with = "key")] Vec<u8>);

impl Drop for BackupKey {
    fn drop(&mut self) {
        self.0.zeroize();
    }
}

/// What a key from the code is for, so that one can't pass for the other.
#[derive(Clone, Copy)]
pub(crate) enum Use {
    Index,
    Part,
}

impl BackupKey {
    /// `salt` has to be new each time that something is sealed.
    pub(crate) fn derive(&self, what: Use, salt: &[u8]) -> Result<Zeroizing<[u8; 32]>> {
        let info: &[u8] = match what {
            Use::Index => b"null9 backup index v1",
            Use::Part => b"null9 backup part v1",
        };
        derive(&self.0, salt, info)
    }
}

/// HKDF-SHA256. An empty salt is the same as none.
fn derive(secret: &[u8], salt: &[u8], info: &[u8]) -> Result<Zeroizing<[u8; 32]>> {
    let (crypto, hash) = (RustCrypto::default(), HashType::Sha2_256);
    let short = crypto.hkdf_extract(hash, salt, secret).map_err(|_| Error::Internal)?;
    let made = crypto.hkdf_expand(hash, short.as_slice(), info, 32).map_err(|_| Error::Internal)?;
    let mut key = Zeroizing::new([0; 32]);
    key.copy_from_slice(made.as_slice());
    Ok(key)
}

pub(crate) fn sha256(bytes: &[u8]) -> Result<Vec<u8>> {
    RustCrypto::default().hash(HashType::Sha2_256, bytes).map_err(|_| Error::Internal)
}

#[cfg(test)]
mod tests {
    use base64ct::{Base64, Encoding as _};

    use super::*;
    use crate::sealed_file::Opener;

    /// Made with another program, from the interface alone.
    #[test]
    fn the_keys_are_those_of_the_interface() {
        let code = BackupCode::read("000G-40R4-0M30-E209-185G-R38E-1W81-24GK").unwrap();
        assert_eq!(*code.code, *(0..20).collect::<Vec<u8>>());
        assert_eq!(*code.text(), "000G-40R4-0M30-E209-185G-R38E-1W81-24GK");
        let key = code.key(Uuid::from_u128(2)).unwrap();
        let hex: String = key.0.iter().map(|byte| format!("{byte:02x}")).collect();
        assert_eq!(hex, "64022baa6fed53905c6ba7f8354681f8f894b067084f9a7c4e56b512a14b3040");
        let part =
            "AgABAgMEBQYHCAkKCwwNDg8QERITFBUWFxgZGhscHR4fCBwPNXUZ5vhfBv0yDnX1CoNyKUJTMDvIgA==";
        let index =
            "AgABAgMEBQYHCAkKCwwNDg8QERITFBUWFxgZGhscHR4fjHc/jiOKAQEB8kcN8ojgJ36HOtMP1j0ZcA==";
        for (sealed, what, other) in [(part, Use::Part, Use::Index), (index, Use::Index, Use::Part)]
        {
            let sealed = Base64::decode_vec(sealed).unwrap();
            // In one go, and byte by byte.
            for size in [1, 33, 34, 100] {
                let mut opener = Opener::for_backup(&key, what);
                let mut file = Vec::new();
                for chunk in sealed.chunks(size) {
                    file.extend(opener.push(chunk).unwrap());
                }
                file.extend(opener.finish().unwrap());
                assert_eq!(file, b"one piece");
            }
            let mut opener = Opener::for_backup(&key, other);
            assert!(opener.push(&sealed).and_then(|_| opener.finish()).is_err());
        }
    }
}
