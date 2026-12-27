//! Plays the Null9 server: signs proposals and passes messages on.

#![allow(dead_code)] // Each test file uses only some of this.

use std::sync::Arc;

use null9_call_keys::{Call, Device, Group, Identity, Welcome, rules};
use openmls::prelude::{
    CredentialWithKey, Extensions, ExternalProposal, GroupEpoch, GroupId, KeyPackage, KeyPackageIn,
    LeafNodeIndex, MlsGroup, MlsGroupJoinConfig, MlsMessageBodyIn, MlsMessageIn, MlsMessageOut,
    OpenMlsProvider, PURE_PLAINTEXT_WIRE_FORMAT_POLICY, ProtocolVersion, SenderExtensionIndex,
    SignatureScheme, StagedWelcome, tls_codec::Deserialize,
};
use openmls_basic_credential::SignatureKeyPair;
use openmls_rust_crypto::OpenMlsRustCrypto;
use uuid::Uuid;

pub struct Server {
    signer: SignatureKeyPair,
    pub call: Call,
}

impl Server {
    pub fn new() -> Self {
        let signer = SignatureKeyPair::new(SignatureScheme::ED25519).unwrap();
        let call =
            Call { group_id: Uuid::new_v4(), server_key: signer.public().try_into().unwrap() };
        Self { signer, call }
    }

    fn group_id(&self) -> GroupId {
        GroupId::from_slice(self.call.group_id.as_bytes())
    }

    pub fn add(&self, epoch: u64, key_package: &[u8]) -> Vec<u8> {
        self.add_signed_by(&self.signer, epoch, key_package)
    }

    pub fn add_signed_by(&self, by: &SignatureKeyPair, epoch: u64, key_package: &[u8]) -> Vec<u8> {
        let message = MlsMessageIn::tls_deserialize_exact(key_package).unwrap();
        let MlsMessageBodyIn::KeyPackage(key_package) = message.extract() else {
            panic!("not a key package");
        };
        let key_package = KeyPackageIn::validate(
            key_package,
            OpenMlsRustCrypto::default().crypto(),
            ProtocolVersion::Mls10,
        )
        .unwrap();
        bytes(
            ExternalProposal::new_add::<OpenMlsRustCrypto>(
                key_package,
                self.group_id(),
                GroupEpoch::from(epoch),
                by,
                SenderExtensionIndex::new(0),
            )
            .unwrap(),
        )
    }

    pub fn remove(&self, epoch: u64, place: u32) -> Vec<u8> {
        bytes(
            ExternalProposal::new_remove::<OpenMlsRustCrypto>(
                LeafNodeIndex::new(place),
                self.group_id(),
                GroupEpoch::from(epoch),
                &self.signer,
                SenderExtensionIndex::new(0),
            )
            .unwrap(),
        )
    }

    pub fn change_settings(&self, epoch: u64) -> Vec<u8> {
        bytes(
            ExternalProposal::new_group_context_extensions::<OpenMlsRustCrypto>(
                Extensions::empty(),
                self.group_id(),
                GroupEpoch::from(epoch),
                &self.signer,
                SenderExtensionIndex::new(0),
            )
            .unwrap(),
        )
    }
}

pub fn bytes(message: MlsMessageOut) -> Vec<u8> {
    message.to_bytes().unwrap()
}

pub fn identity() -> Identity {
    Identity { user: Uuid::new_v4(), session: Uuid::new_v4() }
}

pub fn device() -> Arc<Device> {
    Arc::new(Device::new(identity()).unwrap())
}

/// Lets one person commit `proposals`, gives the commit to everyone, and welcomes `new`.
pub fn change(
    server: &Server,
    members: &mut Vec<Group>,
    proposals: Vec<Vec<u8>>,
    new: &[Arc<Device>],
) {
    let epoch = members[0].epoch().unwrap();
    for member in members.iter_mut() {
        member.set_proposals(epoch, &proposals).unwrap();
    }
    let sent = members[0].commit().unwrap();
    for member in members.iter_mut() {
        member.receive_commit(epoch, &sent.commit).unwrap();
    }
    for device in new {
        let welcome = Welcome {
            epoch: epoch + 1,
            confirmation_tag: members[0].confirmation_tag().unwrap(),
            message: sent.welcome.clone().unwrap(),
        };
        members.push(Group::join(device.clone(), server.call, &welcome).unwrap());
    }
}

/// A device that only uses OpenMLS, and nothing of ours.
pub struct PlainDevice {
    pub identity: Identity,
    pub provider: OpenMlsRustCrypto,
    pub signer: SignatureKeyPair,
}

impl PlainDevice {
    pub fn new() -> Self {
        let signer = SignatureKeyPair::new(SignatureScheme::ED25519).unwrap();
        Self { identity: identity(), provider: OpenMlsRustCrypto::default(), signer }
    }

    pub fn key_package(&self) -> Vec<u8> {
        let key = CredentialWithKey {
            credential: self.identity.credential(),
            signature_key: self.signer.public().into(),
        };
        let package =
            KeyPackage::builder().build(rules::CIPHERSUITE, &self.provider, &self.signer, key);
        bytes(package.unwrap().key_package().clone().into())
    }

    pub fn join(&self, welcome: &[u8]) -> MlsGroup {
        let message = rules::read(welcome, rules::MAX_MESSAGE).unwrap();
        let MlsMessageBodyIn::Welcome(welcome) = message else { panic!("not a welcome") };
        let config = MlsGroupJoinConfig::builder()
            .wire_format_policy(PURE_PLAINTEXT_WIRE_FORMAT_POLICY)
            .use_ratchet_tree_extension(true)
            .build();
        StagedWelcome::new_from_welcome(&self.provider, &config, welcome, None)
            .unwrap()
            .into_group(&self.provider)
            .unwrap()
    }
}

/// Someone with a changed app: a plain OpenMLS member that follows none of our rules.
pub struct Rogue {
    pub provider: OpenMlsRustCrypto,
    pub signer: SignatureKeyPair,
    pub group: MlsGroup,
}

/// A call with `count` honest people and, in the last place, a rogue.
pub fn call_with_rogue(count: usize) -> (Server, Vec<Group>, Rogue) {
    let (server, mut members) = call_of(count);
    let device = PlainDevice::new();
    let package = device.key_package();
    let epoch = members[0].epoch().unwrap();
    let add = [server.add(epoch, &package)];
    for member in &mut members {
        member.set_proposals(epoch, &add).unwrap();
    }
    let sent = members[0].commit().unwrap();
    for member in &mut members {
        member.receive_commit(epoch, &sent.commit).unwrap();
    }
    let group = device.join(&sent.welcome.unwrap());
    let PlainDevice { provider, signer, .. } = device;
    (server, members, Rogue { provider, signer, group })
}

/// A call with this many people in it.
pub fn call_of(count: usize) -> (Server, Vec<Group>) {
    let server = Server::new();
    let (first, _) = Group::create(device(), server.call).unwrap();
    let mut members = vec![first];
    let new: Vec<_> = (1..count).map(|_| device()).collect();
    if !new.is_empty() {
        let adds = new.iter().map(|device| server.add(0, &device.key_package().unwrap())).collect();
        change(&server, &mut members, adds, &new);
    }
    (server, members)
}
