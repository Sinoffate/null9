//! Real MLS clients, for tests.

use std::time::Duration;

use openmls::prelude::{
    BasicCredential, Ciphersuite, CredentialWithKey, Extensions, GroupContext, GroupId, KeyPackage,
    KeyPackageBuilder, Lifetime, MlsGroup, MlsGroupCreateConfig, MlsGroupJoinConfig,
    MlsMessageBodyIn, MlsMessageIn, MlsMessageOut, OpenMlsCrypto, OpenMlsProvider,
    PURE_PLAINTEXT_WIRE_FORMAT_POLICY, ProcessedMessageContent, ProtocolMessage, ProtocolVersion,
    SignatureScheme, StagedWelcome,
    tls_codec::{Deserialize as _, Serialize as _},
};
use openmls_basic_credential::SignatureKeyPair;
use openmls_rust_crypto::OpenMlsRustCrypto;
use uuid::Uuid;

const CIPHERSUITE: Ciphersuite = Ciphersuite::MLS_128_DHKEMX25519_AES128GCM_SHA256_Ed25519;

fn read(message: &[u8]) -> MlsMessageBodyIn {
    MlsMessageIn::tls_deserialize_exact(message).unwrap().extract()
}

pub struct App {
    pub name: String,
    pub provider: OpenMlsRustCrypto,
    pub signer: SignatureKeyPair,
    pub group: Option<MlsGroup>,
}

pub type Commit = (Vec<u8>, Option<Vec<u8>>);

pub fn bytes(message: &MlsMessageOut) -> Vec<u8> {
    message.tls_serialize_detached().unwrap()
}

fn protocol(message: &[u8]) -> ProtocolMessage {
    match read(message) {
        MlsMessageBodyIn::PublicMessage(message) => ProtocolMessage::PublicMessage(message.into()),
        _ => panic!("not a plain message"),
    }
}

impl App {
    pub fn new(name: &str) -> Self {
        let signer = SignatureKeyPair::new(SignatureScheme::ED25519).unwrap();
        Self { name: name.into(), provider: OpenMlsRustCrypto::default(), signer, group: None }
    }

    pub fn credential(&self, name: &str) -> CredentialWithKey {
        CredentialWithKey {
            credential: BasicCredential::new(name.into()).into(),
            signature_key: self.signer.public().into(),
        }
    }

    pub fn package(&self) -> Vec<u8> {
        self.package_for(Duration::from_secs(80 * 24 * 60 * 60))
    }

    pub fn package_for(&self, lasts: Duration) -> Vec<u8> {
        let lifetime = Lifetime::new(lasts.as_secs());
        self.build(KeyPackage::builder().key_package_lifetime(lifetime))
    }

    pub fn build(&self, builder: KeyPackageBuilder) -> Vec<u8> {
        self.build_for(CIPHERSUITE, builder)
    }

    pub fn build_for(&self, suite: Ciphersuite, builder: KeyPackageBuilder) -> Vec<u8> {
        let package = builder
            .build(suite, &self.provider, &self.signer, self.credential(&self.name))
            .unwrap();
        bytes(&package.key_package().clone().into())
    }

    pub fn create(&mut self, id: Uuid, settings: Extensions<GroupContext>) -> Vec<u8> {
        let config = MlsGroupCreateConfig::builder()
            .ciphersuite(CIPHERSUITE)
            .wire_format_policy(PURE_PLAINTEXT_WIRE_FORMAT_POLICY)
            .use_ratchet_tree_extension(true)
            .with_group_context_extensions(settings)
            .build();
        let id = GroupId::from_slice(id.as_bytes());
        let credential = self.credential(&self.name);
        let group =
            MlsGroup::new_with_group_id(&self.provider, &self.signer, &config, id, credential)
                .unwrap();
        let info = group.export_group_info(self.provider.crypto(), &self.signer, true).unwrap();
        self.group = Some(group);
        bytes(&info)
    }

    pub fn take(&mut self, proposals: &[Vec<u8>]) {
        let group = self.group.as_mut().unwrap();
        group.clear_pending_proposals(self.provider.storage()).unwrap();
        for proposal in proposals {
            let message = group.process_message(&self.provider, protocol(proposal)).unwrap();
            let ProcessedMessageContent::ProposalMessage(proposal) = message.into_content() else {
                panic!("not a proposal");
            };
            group.store_pending_proposal(self.provider.storage(), *proposal).unwrap();
        }
    }

    /// A commit of what this app was asked to do, plus `guest`.
    pub fn commit(&mut self, guest: Option<&[u8]>) -> Commit {
        let crypto = OpenMlsRustCrypto::default();
        self.commit_with(crypto.crypto(), guest)
    }

    pub fn commit_with(&mut self, crypto: &impl OpenMlsCrypto, guest: Option<&[u8]>) -> Commit {
        let guest = guest.map(|guest| match read(guest) {
            MlsMessageBodyIn::KeyPackage(package) => {
                package.validate(self.provider.crypto(), ProtocolVersion::Mls10).unwrap()
            }
            _ => panic!("not a key package"),
        });
        let group = self.group.as_mut().unwrap();
        group.clear_pending_commit(self.provider.storage()).unwrap();
        let commit = group
            .commit_builder()
            .force_self_update(true)
            .propose_adds(guest)
            .load_psks(self.provider.storage())
            .unwrap()
            .build(self.provider.rand(), crypto, &self.signer, |_| true)
            .unwrap()
            .stage_commit(&self.provider)
            .unwrap();
        let (commit, welcome, _) = commit.into_messages();
        (bytes(&commit), welcome.as_ref().map(bytes))
    }

    pub fn follow(&mut self, commit: &[u8]) {
        assert!(self.try_follow(commit), "the commit does not work");
    }

    pub fn try_follow(&mut self, commit: &[u8]) -> bool {
        let group = self.group.as_mut().unwrap();
        let Ok(message) = group.process_message(&self.provider, protocol(commit)) else {
            return false;
        };
        let ProcessedMessageContent::StagedCommitMessage(commit) = message.into_content() else {
            panic!("not a commit");
        };
        group.merge_staged_commit(&self.provider, *commit).unwrap();
        true
    }

    pub fn drop_own(&mut self) {
        self.group.as_mut().unwrap().clear_pending_commit(self.provider.storage()).unwrap();
    }

    pub fn epoch(&self) -> u64 {
        self.group.as_ref().unwrap().epoch().as_u64()
    }

    pub fn use_own(&mut self) {
        self.group.as_mut().unwrap().merge_pending_commit(&self.provider).unwrap();
    }

    pub fn join(&mut self, welcome: &[u8]) {
        let MlsMessageBodyIn::Welcome(welcome) = read(welcome) else {
            panic!("not a welcome");
        };
        let config = MlsGroupJoinConfig::builder()
            .wire_format_policy(PURE_PLAINTEXT_WIRE_FORMAT_POLICY)
            .use_ratchet_tree_extension(true)
            .build();
        // OpenMLS does not replace a group of the same id by itself.
        if let Some(mut old) = self.group.take() {
            old.delete(self.provider.storage()).unwrap();
        }
        let staged =
            StagedWelcome::new_from_welcome(&self.provider, &config, welcome, None).unwrap();
        self.group = Some(staged.into_group(&self.provider).unwrap());
    }

    /// A message to everyone in the group.
    pub fn seal(&mut self, text: &[u8]) -> Vec<u8> {
        let group = self.group.as_mut().unwrap();
        bytes(&group.create_message(&self.provider, &self.signer, text).unwrap())
    }

    /// `None` if this device can't read it.
    pub fn open(&mut self, message: &[u8]) -> Option<Vec<u8>> {
        let MlsMessageBodyIn::PrivateMessage(message) = read(message) else {
            panic!("not a sealed message");
        };
        let message = ProtocolMessage::PrivateMessage(message);
        let opened = self.group.as_mut().unwrap().process_message(&self.provider, message).ok()?;
        match opened.into_content() {
            ProcessedMessageContent::ApplicationMessage(text) => Some(text.into_bytes()),
            _ => panic!("not a message"),
        }
    }

    pub fn tag(&self) -> Vec<u8> {
        self.group.as_ref().unwrap().confirmation_tag().tls_serialize_detached().unwrap()
    }
}
