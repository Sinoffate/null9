//! Seals files on the device before the server gets them, piece by piece, in version 1 of the
//! sealed form in `docs/direct-message-interface.md`. The cryptography is that of the
//! libraries `aead-stream` and `aes-gcm`.

use aead_stream::{DecryptorBE32, EncryptorBE32, Nonce, StreamBE32};
use aes_gcm::{Aes256Gcm, Key};
use openmls_rust_crypto::RustCrypto;
use openmls_traits::random::OpenMlsRand as _;
use zeroize::Zeroizing;

use crate::error::{Error, Result};

const VERSION: u8 = 1;
const PIECE: usize = 65_536;
const TAG: usize = 16;

/// Always zero, which is safe only because no key seals two files.
fn nonce() -> Nonce<Aes256Gcm, StreamBE32<Aes256Gcm>> {
    Default::default()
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
    has_begun: bool,
}

impl Sealer {
    pub fn new() -> Result<Self> {
        let random = RustCrypto::default().random_array().map_err(|_| Error::Internal)?;
        let key = Zeroizing::new(random);
        let stream = EncryptorBE32::new(<&Key<Aes256Gcm>>::from(&*key), &nonce());
        Ok(Self { key, stream, rest: Zeroizing::default(), has_begun: false })
    }

    /// Goes into the message, and nowhere else.
    pub fn key(&self) -> &[u8] {
        &*self.key
    }

    fn begin(&mut self) -> Vec<u8> {
        if std::mem::replace(&mut self.has_begun, true) { vec![] } else { vec![VERSION] }
    }

    /// Takes the next bytes of the file, and returns what is sealed by now.
    pub fn push(&mut self, bytes: &[u8]) -> Result<Vec<u8>> {
        let mut sealed = self.begin();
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
        let mut sealed = self.begin();
        let last = self.stream.encrypt_last(self.rest.as_slice()).map_err(|_| Error::TooLarge)?;
        sealed.extend(last);
        Ok(sealed)
    }
}

/// Opens a sealed file. What it returns was checked, but it is only the whole file once
/// [`Opener::finish`] was fine.
pub struct Opener {
    /// `None` after something was wrong.
    stream: Option<DecryptorBE32<Aes256Gcm>>,
    rest: Vec<u8>,
    has_begun: bool,
}

impl Opener {
    pub fn new(key: &[u8]) -> Result<Self> {
        let key = <&Key<Aes256Gcm>>::try_from(key).map_err(|_| Error::Damaged)?;
        let stream = Some(DecryptorBE32::new(key, &nonce()));
        Ok(Self { stream, rest: vec![], has_begun: false })
    }

    /// Takes the next sealed bytes, and returns what could be checked by now.
    pub fn push(&mut self, bytes: &[u8]) -> Result<Vec<u8>> {
        // Stays broken unless all of this goes well.
        let mut stream = self.stream.take().ok_or(Error::Damaged)?;
        let mut bytes = bytes;
        if !self.has_begun
            && let Some((version, others)) = bytes.split_first()
        {
            if *version != VERSION {
                return Err(Error::Damaged);
            }
            self.has_begun = true;
            bytes = others;
        }
        self.rest.extend_from_slice(bytes);
        let full = self.rest.len().saturating_sub(1) / (PIECE + TAG) * (PIECE + TAG);
        let mut file = Vec::with_capacity(full);
        for piece in self.rest[..full].chunks(PIECE + TAG) {
            file.extend(stream.decrypt_next(piece).map_err(|_| Error::Damaged)?);
        }
        self.rest.drain(..full);
        self.stream = Some(stream);
        Ok(file)
    }

    /// Checks that this was the end of the file, and returns the last of it.
    pub fn finish(self) -> Result<Vec<u8>> {
        let stream = self.stream.ok_or(Error::Damaged)?;
        stream.decrypt_last(self.rest.as_slice()).map_err(|_| Error::Damaged)
    }
}
