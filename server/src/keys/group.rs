//! Follows the public side of a call's MLS group, and lets nobody break its rules. The
//! rules and the reasons for them are in `docs/call-keys.md`. Nothing here is secret:
//! this server cannot work out a call key.

use std::{
    collections::{BTreeMap, HashMap, HashSet},
    time::{Duration, SystemTime},
};

use openmls::{
    ciphersuite::hash_ref::ProposalRef,
    prelude::{
        BasicCredential, Ciphersuite, Credential, Extension, Extensions, ExternalProposal,
        ExternalSender, GroupContext, GroupId, KeyPackage, LeafNodeIndex, MlsMessageBodyIn,
        MlsMessageIn, MlsMessageOut, OpenMlsCrypto, OpenMlsProvider, ProcessedMessageContent,
        ProposalOrRefType, ProposalStore, ProtocolMessage, ProtocolVersion, PublicGroup, Sender,
        SenderExtensionIndex, SignatureScheme, StagedCommit, VLBytes,
        tls_codec::{Deserialize as _, Serialize as _, Size as _},
    },
    treesync::{LeafNode, LeafNodeSource, RatchetTreeIn},
};
use openmls_basic_credential::SignatureKeyPair;
use openmls_rust_crypto::OpenMlsRustCrypto;
use uuid::Uuid;

const CIPHERSUITE: Ciphersuite = Ciphersuite::MLS_128_DHKEMX25519_AES128GCM_SHA256_Ed25519;
const SERVER_NAME: &[u8] = b"null9-server";
/// The member tree holds most of each one. With a hundred of this size, a welcome still
/// fits in `MESSAGE_BYTES`.
const KEY_PACKAGE_BYTES: usize = 512;
const MESSAGE_BYTES: usize = 64 * 1024;
pub const DEVICES: usize = 100;
/// Nobody new can join once the key package of a member has expired.
const PACKAGE_LASTS: Duration = Duration::from_secs(24 * 60 * 60);

/// Why a message was not accepted. Names a rule, and never holds contents.
#[derive(Debug, PartialEq)]
pub enum Refusal {
    /// Broken, or against the rule named here.
    Invalid(&'static str),
    TooLarge,
    /// Made for an earlier epoch, or without the newest proposals.
    Stale,
    Full,
}

type Result<T, E = Refusal> = std::result::Result<T, E>;

fn rule<T>(broken: &'static str) -> Result<T> {
    Err(Refusal::Invalid(broken))
}

/// This server's own key, which signs its proposals. It cannot decrypt anything.
pub struct ServerKey(SignatureKeyPair);

impl ServerKey {
    pub fn new(secret: [u8; 32]) -> Self {
        let public = ed25519_dalek::SigningKey::from_bytes(&secret).verifying_key();
        let scheme = SignatureScheme::ED25519;
        Self(SignatureKeyPair::from_raw(scheme, secret.to_vec(), public.to_bytes().to_vec()))
    }

    pub fn public(&self) -> &[u8] {
        self.0.public()
    }

    fn sender(&self) -> ExternalSender {
        let name = BasicCredential::new(SERVER_NAME.to_vec());
        ExternalSender::new(self.0.public().into(), name.into())
    }
}

pub struct Group {
    provider: OpenMlsRustCrypto,
    public: PublicGroup,
    /// What the members are asked to do in this epoch, by the identity it is about.
    proposals: BTreeMap<String, Proposed>,
}

struct Proposed {
    reference: ProposalRef,
    message: Vec<u8>,
    /// Set when a device is asked in.
    package: Option<KeyPackage>,
}

/// A commit that passed every check, but that has not been used yet.
pub struct Checked {
    pub sender: String,
    staged: Box<StagedCommit>,
}

impl Group {
    /// Checks a group that `creator` made, alone in it.
    pub fn start(server: &ServerKey, id: Uuid, creator: &str, info: &[u8]) -> Result<Self> {
        let MlsMessageBodyIn::GroupInfo(info) = read(info, MESSAGE_BYTES)? else {
            return rule("not group information");
        };
        if info.group_id().as_slice() != id.as_bytes() {
            return rule("another group id");
        }
        if info.ciphersuite() != CIPHERSUITE || info.epoch().as_u64() != 0 {
            return rule("another cipher suite, or not a new group");
        }
        let Some(tree) = info.extensions().ratchet_tree() else {
            return rule("no ratchet tree");
        };
        let tree: RatchetTreeIn = tree.ratchet_tree().clone();
        let provider = OpenMlsRustCrypto::default();
        let (public, _) = PublicGroup::from_external(
            provider.crypto(),
            provider.storage(),
            tree,
            info,
            ProposalStore::new(),
        )
        .map_err(|_| Refusal::Invalid("the group does not check out"))?;
        if *public.group_context().extensions() != settings(server)? {
            return rule("other group settings");
        }
        let group = Self { provider, public, proposals: BTreeMap::new() };
        if group.members() != [creator] {
            return rule("not alone in the group, or under another name");
        }
        for member in group.public.members() {
            group.check_encryption_key(&member.encryption_key)?;
            if let Some(leaf) = group.public.leaf(member.index) {
                check_leaf(leaf)?;
            }
        }
        Ok(group)
    }

    /// Everything needed to follow the group after a restart, except for open proposals.
    pub fn save(&self) -> Option<Vec<u8>> {
        let values = self.provider.storage().values.read().ok()?;
        let values: Vec<(VLBytes, VLBytes)> =
            values.iter().map(|(k, v)| (k.clone().into(), v.clone().into())).collect();
        values.tls_serialize_detached().ok()
    }

    /// `None` if the saved copy is damaged, or of another group.
    pub fn load(id: Uuid, saved: &[u8]) -> Option<Self> {
        let saved = Vec::<(VLBytes, VLBytes)>::tls_deserialize_exact(saved).ok()?;
        let provider = OpenMlsRustCrypto::default();
        *provider.storage().values.write().ok()? =
            saved.into_iter().map(|(k, v)| (k.into(), v.into())).collect::<HashMap<_, _>>();
        let id = GroupId::from_slice(id.as_bytes());
        let mut public = PublicGroup::load(provider.storage(), &id).ok()??;
        for (reference, _) in public.queued_proposals(provider.storage()).ok()? {
            public.remove_proposal(provider.storage(), &reference).ok()?;
        }
        Some(Self { provider, public, proposals: BTreeMap::new() })
    }

    pub fn epoch(&self) -> u64 {
        self.public.group_context().epoch().as_u64()
    }

    /// A short value that only this exact group and epoch can have.
    pub fn confirmation_tag(&self) -> Vec<u8> {
        self.public.confirmation_tag().tls_serialize_detached().unwrap_or_default()
    }

    /// Everyone in the group, in order of their place in it.
    pub fn members(&self) -> Vec<String> {
        self.public.members().map(|member| name_of(&member.credential)).collect()
    }

    /// The devices that the members are asked to let in.
    pub fn joining(&self) -> Vec<String> {
        let adds = self.proposals.iter().filter(|(_, proposed)| proposed.package.is_some());
        adds.map(|(name, _)| name.clone()).collect()
    }

    /// The proposals of this epoch. Whoever commits must use all of them.
    pub fn proposals(&self) -> impl Iterator<Item = &[u8]> {
        self.proposals.values().map(|proposed| proposed.message.as_slice())
    }

    /// Asks the members to let a device in.
    pub fn propose_add(&mut self, server: &ServerKey, name: &str, package: &[u8]) -> Result<()> {
        if self.members().iter().any(|member| member == name) {
            return rule("already in the group");
        }
        let package = self.check_package(name, package)?;
        let others = self.proposals.iter().filter(|(other, _)| *other != name);
        let joining = others.filter(|(_, proposed)| proposed.package.is_some()).count();
        if self.public.members().count() + joining >= DEVICES {
            return Err(Refusal::Full);
        }
        self.withdraw(name)?;
        let kept = package.clone();
        let proposal = ExternalProposal::new_add::<OpenMlsRustCrypto>(
            package,
            self.public.group_id().clone(),
            self.public.group_context().epoch(),
            &server.0,
            SenderExtensionIndex::new(0),
        )
        .map_err(|_| Refusal::Invalid("could not propose this device"))?;
        self.queue(name, proposal, Some(kept))
    }

    /// Asks the members to remove a device. Does nothing if that is already proposed.
    pub fn propose_remove(&mut self, server: &ServerKey, name: &str) -> Result<()> {
        let Some(place) = self.find(name) else {
            // Not in yet, so it is enough to stop asking for it.
            return self.withdraw(name);
        };
        if self.proposals.contains_key(name) {
            return Ok(());
        }
        let proposal = ExternalProposal::new_remove::<OpenMlsRustCrypto>(
            place,
            self.public.group_id().clone(),
            self.public.group_context().epoch(),
            &server.0,
            SenderExtensionIndex::new(0),
        )
        .map_err(|_| Refusal::Invalid("could not propose the removal"))?;
        self.queue(name, proposal, None)
    }

    /// Checks a commit and the welcome that belongs to it. `may_be_empty` is true when
    /// the hourly key change is due.
    pub fn check(
        &self,
        epoch: u64,
        commit: &[u8],
        welcome: Option<&[u8]>,
        may_be_empty: bool,
    ) -> Result<Checked> {
        if epoch != self.epoch() {
            return Err(Refusal::Stale);
        }
        let MlsMessageBodyIn::PublicMessage(commit) = read(commit, MESSAGE_BYTES)? else {
            return rule("not a plain commit");
        };
        // An outsider can commit itself into a group in MLS. Nobody may do that here.
        let &Sender::Member(place) = commit.sender() else {
            return rule("a commit from outside the group");
        };
        let commit = ProtocolMessage::PublicMessage(Box::new(commit));
        let processed = self
            .public
            .process_message(self.provider.crypto(), commit)
            .map_err(|_| Refusal::Invalid("the commit does not check out"))?;
        let ProcessedMessageContent::StagedCommitMessage(staged) = processed.into_content() else {
            return rule("not a commit");
        };

        // Exactly what this server proposed: nothing left out, and nothing slipped in.
        let mut used = HashSet::new();
        for proposal in staged.queued_proposals() {
            if proposal.proposal_or_ref_type() != ProposalOrRefType::Reference
                || !matches!(proposal.sender(), Sender::External(_))
            {
                return rule("a proposal that the server did not make");
            }
            used.insert(proposal.proposal_reference_ref());
        }
        if used != self.proposals.values().map(|proposed| &proposed.reference).collect() {
            return Err(Refusal::Stale);
        }
        if used.is_empty() && !may_be_empty {
            return rule("a commit with nothing to do");
        }
        let Some(before) = self.public.leaf(place) else {
            return rule("a commit from outside the group");
        };
        if staged.update_path_leaf_node().is_some_and(|after| {
            after.credential() != before.credential()
                || after.signature_key() != before.signature_key()
                || after.capabilities() != before.capabilities()
                || after.extensions() != before.extensions()
        }) {
            return rule("a member that changes its own entry");
        }
        self.check_welcome(&staged, welcome)?;
        Ok(Checked { sender: name_of(before.credential()), staged })
    }

    /// Moves on to the epoch after a commit.
    pub fn accept(&mut self, commit: Checked) -> Result<()> {
        self.public
            .merge_commit(self.provider.storage(), *commit.staged)
            .map_err(|_| Refusal::Invalid("could not use the commit"))?;
        self.proposals.clear();
        Ok(())
    }

    /// Whoever is added needs a way in, and nobody else may get one.
    fn check_welcome(&self, commit: &StagedCommit, welcome: Option<&[u8]>) -> Result<()> {
        let mut added = HashSet::new();
        for proposal in commit.add_proposals() {
            let package = proposal.add_proposal().key_package();
            let id = package.hash_ref(self.provider.crypto());
            added.insert(id.map_err(|_| Refusal::Invalid("a broken key package"))?);
        }
        let Some(welcome) = welcome else {
            return if added.is_empty() { Ok(()) } else { rule("no welcome for a new device") };
        };
        let MlsMessageBodyIn::Welcome(welcome) = read(welcome, MESSAGE_BYTES)? else {
            return rule("not a welcome");
        };
        let welcomed: HashSet<_> = welcome.secrets().iter().map(|s| s.new_member()).collect();
        if added.is_empty() || welcomed != added || welcome.secrets().len() != added.len() {
            return rule("a welcome for other devices than those added");
        }
        Ok(())
    }

    /// Whether this device could be let in, once an older entry of its own is gone.
    pub fn check_package(&self, name: &str, package: &[u8]) -> Result<KeyPackage> {
        let MlsMessageBodyIn::KeyPackage(package) = read(package, KEY_PACKAGE_BYTES)? else {
            return rule("not a key package");
        };
        let package = package
            .validate(self.provider.crypto(), ProtocolVersion::Mls10)
            .map_err(|_| Refusal::Invalid("a broken key package"))?;
        self.public
            .validate_key_package_for_add(&package)
            .map_err(|_| Refusal::Invalid("a key package that does not fit the group"))?;
        let leaf = package.leaf_node();
        if name_of(leaf.credential()) != name {
            return rule("another name than the session's");
        }
        if package.extensions().iter().next().is_some() {
            return rule("extensions that the design does not use");
        }
        check_leaf(leaf)?;

        // With any of these in the group's proposals, no member could make a commit, so
        // one bad device could hold up a removal.
        let encryption = &encryption_key(&package)?;
        let init = package.hpke_init_key().as_slice();
        self.check_encryption_key(encryption)?;
        self.check_encryption_key(init)?;
        let mut taken: HashSet<Vec<u8>> = HashSet::new();
        let members = self.public.members();
        for member in members.filter(|member| name_of(&member.credential) != name) {
            taken.extend([member.signature_key, member.encryption_key]);
        }
        for (_, other) in self.proposals.iter().filter(|(other, _)| *other != name) {
            if let Some(other) = &other.package {
                let leaf = other.leaf_node();
                taken.insert(leaf.signature_key().as_slice().into());
                taken.insert(encryption_key(other)?);
                taken.insert(other.hpke_init_key().as_slice().into());
            }
        }
        if [leaf.signature_key().as_slice(), encryption, init].iter().any(|k| taken.contains(*k)) {
            return rule("a key that another device uses");
        }
        Ok(package)
    }

    /// Some values look like a key, but nothing can be encrypted to them.
    fn check_encryption_key(&self, key: &[u8]) -> Result<()> {
        self.provider
            .crypto()
            .hpke_seal(CIPHERSUITE.hpke_config(), key, b"", b"", b"")
            .map(|_| ())
            .map_err(|_| Refusal::Invalid("a broken encryption key"))
    }

    /// Takes back a proposal, if there is one about this device.
    fn withdraw(&mut self, name: &str) -> Result<()> {
        let Some(proposed) = self.proposals.remove(name) else { return Ok(()) };
        self.public
            .remove_proposal(self.provider.storage(), &proposed.reference)
            .map_err(|_| Refusal::Invalid("could not take back a proposal"))
    }

    fn find(&self, name: &str) -> Option<LeafNodeIndex> {
        self.public.members().find(|m| name_of(&m.credential) == name).map(|m| m.index)
    }

    fn queue(
        &mut self,
        name: &str,
        proposal: MlsMessageOut,
        package: Option<KeyPackage>,
    ) -> Result<()> {
        let message_bytes = proposal
            .tls_serialize_detached()
            .map_err(|_| Refusal::Invalid("could not write the proposal"))?;
        let MlsMessageBodyIn::PublicMessage(message) = read(&message_bytes, MESSAGE_BYTES)? else {
            return rule("not a plain proposal");
        };
        // Through the same checks as everything else, which the members will do too.
        let processed = self
            .public
            .process_message(
                self.provider.crypto(),
                ProtocolMessage::PublicMessage(Box::new(message)),
            )
            .map_err(|_| Refusal::Invalid("the proposal does not check out"))?;
        let ProcessedMessageContent::ProposalMessage(queued) = processed.into_content() else {
            return rule("not a proposal");
        };
        let reference = queued.proposal_reference_ref().clone();
        self.public
            .add_proposal(self.provider.storage(), *queued)
            .map_err(|_| Refusal::Invalid("could not keep the proposal"))?;
        let proposed = Proposed { reference, message: message_bytes, package };
        self.proposals.insert(name.into(), proposed);
        Ok(())
    }
}

pub fn settings(server: &ServerKey) -> Result<Extensions<GroupContext>> {
    Extensions::single(Extension::ExternalSenders(vec![server.sender()]))
        .map_err(|_| Refusal::Invalid("the server's own settings"))
}

/// Everyone who joins later has to fetch this and find it valid.
fn check_leaf(leaf: &LeafNode) -> Result<()> {
    if leaf.extensions().iter().next().is_some() {
        return rule("extensions that the design does not use");
    }
    if leaf.tls_serialized_len() > KEY_PACKAGE_BYTES {
        return Err(Refusal::TooLarge);
    }
    if let LeafNodeSource::KeyPackage(lifetime) = leaf.leaf_node_source() {
        lifetime
            .validate_with_time(SystemTime::now() + PACKAGE_LASTS)
            .map_err(|_| Refusal::Invalid("a key package that expires too soon"))?;
    }
    Ok(())
}

/// Reads exactly one MLS message.
fn read(bytes: &[u8], limit: usize) -> Result<MlsMessageBodyIn> {
    if bytes.len() > limit {
        return Err(Refusal::TooLarge);
    }
    MlsMessageIn::tls_deserialize_exact(bytes)
        .map(MlsMessageIn::extract)
        .map_err(|_| Refusal::Invalid("not an MLS message"))
}

fn encryption_key(package: &KeyPackage) -> Result<Vec<u8>> {
    // OpenMLS gives this one out only in its encoded form.
    let encoded = package.leaf_node().encryption_key().tls_serialize_detached();
    encoded
        .and_then(VLBytes::tls_deserialize_exact)
        .map(Into::into)
        .map_err(|_| Refusal::Invalid("a broken key package"))
}

/// The identity in a credential. Anything odd becomes a name that no session has.
fn name_of(credential: &Credential) -> String {
    BasicCredential::try_from(credential.clone())
        .ok()
        .and_then(|name| String::from_utf8(name.identity().to_vec()).ok())
        .unwrap_or_default()
}

#[cfg(test)]
pub mod clients;
#[cfg(test)]
mod tests;
