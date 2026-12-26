use openmls::prelude::{
    CredentialWithKey, KeyPackage, MlsMessageOut, SignatureScheme, tls_codec::Serialize as _,
};
use openmls_basic_credential::SignatureKeyPair;
use openmls_rust_crypto::OpenMlsRustCrypto;

use crate::rules::{CIPHERSUITE, Error, Identity};

/// This device: its name, its device key, and what it remembers while it joins calls.
/// Everything is in memory only.
pub struct Device {
    pub(crate) identity: Identity,
    pub(crate) signer: SignatureKeyPair,
    pub(crate) provider: OpenMlsRustCrypto,
}

impl Device {
    /// Makes a new device key.
    pub fn new(identity: Identity) -> Result<Self, Error> {
        let signer =
            SignatureKeyPair::new(SignatureScheme::ED25519).map_err(|_| Error::Internal)?;
        Ok(Self { identity, signer, provider: OpenMlsRustCrypto::default() })
    }

    pub fn identity(&self) -> Identity {
        self.identity
    }

    /// Something for others to add this device with. Make a new one for each attempt to
    /// join.
    pub fn key_package(&self) -> Result<Vec<u8>, Error> {
        let package = KeyPackage::builder()
            .build(CIPHERSUITE, &self.provider, &self.signer, self.credential())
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
