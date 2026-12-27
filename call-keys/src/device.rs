use std::sync::Arc;

use openmls::prelude::{
    CredentialWithKey, KeyPackage, MlsMessageOut, OpenMlsProvider as _, SignatureScheme,
    tls_codec::{Deserialize as _, Serialize as _},
};
use openmls_basic_credential::SignatureKeyPair;
use openmls_rust_crypto::OpenMlsRustCrypto;
use zeroize::Zeroizing;

use crate::rules::{CIPHERSUITE, Error, Identity, check_key_package};

/// This device: its name, its device key, and what it remembers while it joins calls.
/// Everything is in memory only, unless the app keeps what [`Device::save`] gives it.
pub struct Device {
    pub(crate) identity: Identity,
    pub(crate) signer: Arc<SignatureKeyPair>,
    pub(crate) provider: OpenMlsRustCrypto,
}

impl Device {
    /// Makes a new device key.
    pub fn new(identity: Identity) -> Result<Self, Error> {
        let signer =
            SignatureKeyPair::new(SignatureScheme::ED25519).map_err(|_| Error::Internal)?;
        Ok(Self { identity, signer: Arc::new(signer), provider: OpenMlsRustCrypto::default() })
    }

    /// The device key, also its private half. It belongs in the system's key store and
    /// nowhere else.
    pub fn save(&self) -> Result<Zeroizing<Vec<u8>>, Error> {
        self.signer.tls_serialize_detached().map(Zeroizing::new).map_err(|_| Error::Internal)
    }

    /// The device that [`Device::save`] was called on. Refuses a key that is damaged, or
    /// whose halves do not belong together.
    pub fn load(identity: Identity, saved: &[u8]) -> Result<Self, Error> {
        let signer = SignatureKeyPair::tls_deserialize_exact(saved).map_err(|_| Error::Invalid)?;
        if signer.signature_scheme() != SignatureScheme::ED25519 {
            return Err(Error::Invalid);
        }
        let device =
            Self { identity, signer: Arc::new(signer), provider: OpenMlsRustCrypto::default() };
        // Only MLS signs with this key, so the check is a key package that nobody gets.
        // It can't be made when the private half has the wrong length.
        let package = device.for_call().key_package().map_err(|_| Error::Invalid)?;
        check_key_package(device.provider.crypto(), identity, &package)?;
        Ok(device)
    }

    /// The same device with the same key for one more call. It knows nothing of the key
    /// packages and secrets of other calls, so those go when their own device is dropped.
    pub fn for_call(&self) -> Self {
        Self {
            identity: self.identity,
            signer: self.signer.clone(),
            provider: OpenMlsRustCrypto::default(),
        }
    }

    pub fn identity(&self) -> Identity {
        self.identity
    }

    /// Something for others to add this device with. Make a new one for each attempt to
    /// join.
    pub fn key_package(&self) -> Result<Vec<u8>, Error> {
        let package = KeyPackage::builder()
            .build(CIPHERSUITE, &self.provider, &*self.signer, self.credential())
            .map_err(|_| Error::Internal)?;
        write(&MlsMessageOut::from(package.key_package().clone()))
    }

    pub(crate) fn credential(&self) -> CredentialWithKey {
        CredentialWithKey {
            credential: self.identity.credential(),
            signature_key: self.signer.public().into(),
        }
    }
}

pub(crate) fn write(message: &MlsMessageOut) -> Result<Vec<u8>, Error> {
    message.tls_serialize_detached().map_err(|_| Error::Internal)
}
