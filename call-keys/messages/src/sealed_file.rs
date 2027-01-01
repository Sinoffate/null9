//! Seals files on the device before the server gets them, piece by piece, in the sealed form
//! in `docs/direct-message-interface.md`: version 1 with a key of its own for each file, and
//! version 2 for the locked backup. The cryptography is that of the libraries `aead-stream`
//! and `aes-gcm`.

use aead_stream::{DecryptorBE32, EncryptorBE32, Nonce, StreamBE32};
use aes_gcm::{Aes256Gcm, Key};
use openmls_rust_crypto::RustCrypto;
use openmls_traits::random::OpenMlsRand as _;
use zeroize::Zeroizing;

use crate::{
    backup_code::{BackupKey, SALT, Use},
    error::{Error, Result},
};

const VERSION: u8 = 1;
const BACKUP_VERSION: u8 = 2;
const PIECE: usize = 65_536;
const TAG: usize = 16;

/// Always zero, which is safe only because no key seals two files.
fn nonce() -> Nonce<Aes256Gcm, StreamBE32<Aes256Gcm>> {
    Default::default()
}

/// New random bytes from the system.
pub(crate) fn random<const N: usize>() -> Result<[u8; N]> {
    RustCrypto::default().random_array().map_err(|_| Error::Internal)
}

/// How large a file is once it was sealed.
pub fn sealed_size(size: u64) -> u64 {
    let pieces = size.div_ceil(PIECE as u64).max(1);
    1 + size + pieces * TAG as u64
}

/// Seals one file with a new key. There is no way to give it a key, so that none is ever used
/// a second time. Keep the sealed bytes for as long as they may have to be sent again.
pub struct Sealer {
    key: Zeroizing<[u8; 32]>,
    stream: EncryptorBE32<Aes256Gcm>,
    /// Not sealed yet, because it may be the end.
    rest: Zeroizing<Vec<u8>>,
    /// What stands before the first piece, until it was written.
    front: Vec<u8>,
}

impl Sealer {
    pub fn new() -> Result<Self> {
        Ok(Self::with(Zeroizing::new(random()?), vec![VERSION]))
    }

    /// For the locked backup. The key is a new one here too, because it is made with new
    /// random bytes each time.
    pub(crate) fn for_backup(key: &BackupKey, what: Use) -> Result<Self> {
        let salt: [u8; SALT] = random()?;
        let front = [&[BACKUP_VERSION], &salt[..]].concat();
        Ok(Self::with(key.derive(what, &salt)?, front))
    }

    fn with(key: Zeroizing<[u8; 32]>, front: Vec<u8>) -> Self {
        let stream = EncryptorBE32::new(<&Key<Aes256Gcm>>::from(&*key), &nonce());
        Self { key, stream, rest: Zeroizing::default(), front }
    }

    /// Goes into the message, and nowhere else.
    pub fn key(&self) -> &[u8] {
        &*self.key
    }

    /// Takes the next bytes of the file, and returns what is sealed by now.
    pub fn push(&mut self, bytes: &[u8]) -> Result<Vec<u8>> {
        let mut sealed = std::mem::take(&mut self.front);
        self.rest.extend_from_slice(bytes);
        let full = self.rest.len().saturating_sub(1) / PIECE * PIECE;
        for piece in self.rest[..full].chunks(PIECE) {
            sealed.extend(self.stream.encrypt_next(piece).map_err(|_| Error::TooLarge)?);
        }
        self.rest.drain(..full);
        Ok(sealed)
    }

    /// Seals the end of the file.
    pub fn finish(mut self) -> Result<Vec<u8>> {
        let mut sealed = std::mem::take(&mut self.front);
        let last = self.stream.encrypt_last(self.rest.as_slice()).map_err(|_| Error::TooLarge)?;
        sealed.extend(last);
        Ok(sealed)
    }
}

/// Opens a sealed file. What it returns was checked, but it is only the whole file once
/// [`Opener::finish`] was fine.
pub struct Opener {
    /// `None` after something was wrong.
    state: Option<State>,
    rest: Vec<u8>,
}

type Stream = DecryptorBE32<Aes256Gcm>;

enum State {
    /// The version still has to come.
    Key(Stream),
    /// The version still has to come, and the random bytes that make the key.
    Backup(BackupKey, Use),
    Open(Stream),
}

fn stream(key: &[u8]) -> Result<Stream> {
    let key = <&Key<Aes256Gcm>>::try_from(key).map_err(|_| Error::Damaged)?;
    Ok(DecryptorBE32::new(key, &nonce()))
}

impl Opener {
    pub fn new(key: &[u8]) -> Result<Self> {
        Ok(Self { state: Some(State::Key(stream(key)?)), rest: vec![] })
    }

    pub(crate) fn for_backup(key: &BackupKey, what: Use) -> Self {
        Self { state: Some(State::Backup(key.clone(), what)), rest: vec![] }
    }

    /// Takes the next sealed bytes, and returns what could be checked by now.
    pub fn push(&mut self, bytes: &[u8]) -> Result<Vec<u8>> {
        // Stays broken unless all of this goes well.
        let state = self.state.take().ok_or(Error::Damaged)?;
        self.rest.extend_from_slice(bytes);
        let version = self.rest.first().copied();
        let mut open = match state {
            State::Open(stream) => stream,
            State::Key(_) if version.is_some_and(|version| version != VERSION) => {
                return Err(Error::Damaged);
            }
            State::Backup(..) if version.is_some_and(|version| version != BACKUP_VERSION) => {
                return Err(Error::Damaged);
            }
            State::Key(stream) if version.is_some() => {
                self.rest.drain(..1);
                stream
            }
            State::Backup(key, what) if self.rest.len() > SALT => {
                let front: Vec<u8> = self.rest.drain(..=SALT).collect();
                stream(&*key.derive(what, &front[1..])?)?
            }
            state => {
                self.state = Some(state);
                return Ok(vec![]);
            }
        };
        let full = self.rest.len().saturating_sub(1) / (PIECE + TAG) * (PIECE + TAG);
        let mut file = Vec::with_capacity(full);
        for piece in self.rest[..full].chunks(PIECE + TAG) {
            file.extend(open.decrypt_next(piece).map_err(|_| Error::Damaged)?);
        }
        self.rest.drain(..full);
        self.state = Some(State::Open(open));
        Ok(file)
    }

    /// Checks that this was the end of the file, and returns the last of it.
    pub fn finish(self) -> Result<Vec<u8>> {
        let Some(State::Open(stream)) = self.state else { return Err(Error::Damaged) };
        stream.decrypt_last(self.rest.as_slice()).map_err(|_| Error::Damaged)
    }
}
