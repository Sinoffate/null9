//! Follows the public side of a call's MLS group, and lets nobody break its rules. The
//! rules and the reasons for them are in `docs/call-keys.md`. Nothing here is secret:
//! this server cannot work out a call key.

use std::{
    collections::{BTreeMap, HashMap, HashSet},
    time::{Duration, SystemTime},
};

use null9_call_keys::{
    Call, Error, Identity, MAX_KEY_PACKAGE, MAX_MESSAGE,
    rules::{self, CIPHERSUITE, check_commit, check_key_package, check_proposal, read},
};
use openmls::{
    prelude::{
        ContentType, ExternalProposal, GroupId, KeyPackage, LeafNodeIndex, MlsMessageBodyIn,
        MlsMessageOut, OpenMlsCrypto, OpenMlsProvider, ProcessedMessageContent, ProposalOrRefType,
        ProposalStore, ProtocolMessage, PublicGroup, QueuedProposal, Sender, SenderExtensionIndex,
        SignatureScheme, StagedCommit, VLBytes,
        tls_codec::{Deserialize as _, Serialize as _, Size as _},
    },
    treesync::{LeafNode, LeafNodeSource, RatchetTreeIn},
};
use openmls_basic_credential::SignatureKeyPair;
use openmls_rust_crypto::OpenMlsRustCrypto;
use uuid::Uuid;

pub const DEVICES: usize = 100;
/// Nobody new can join once the key package of a member has expired.
const PACKAGE_LASTS: Duration = Duration::from_secs(24 * 60 * 60);

/// Why a message was not accepted. Names a rule, and never holds contents.
#[derive(Debug, PartialEq)]
pub enum Refusal {
    /// Broken, or against the rule named here.
    Invalid(&'static str),
    /// Against a rule that the apps check as well.
    Shared(Error),
    TooLarge,
    /// Made for an earlier epoch, or without the newest proposals.
    Stale,
    Full,
}

type Result<T, E = Refusal> = std::result::Result<T, E>;

impl From<Error> for Refusal {
    fn from(error: Error) -> Self {
        match error {
            Error::TooLarge => Self::TooLarge,
            Error::WrongProposals => Self::Stale,
            other => Self::Shared(other),
        }
    }
}

fn rule<T>(broken: &'static str) -> Result<T> {
    Err(Refusal::Invalid(broken))
}

/// This server's own key, which signs its proposals. It cannot decrypt anything.
pub struct ServerKey {
    pair: SignatureKeyPair,
    public: [u8; 32],
}

impl ServerKey {
    pub fn new(secret: [u8; 32]) -> Self {
        let public = ed25519_dalek::SigningKey::from_bytes(&secret).verifying_key();
        let public = public.to_bytes();
        let scheme = SignatureScheme::ED25519;
        Self { pair: SignatureKeyPair::from_raw(scheme, secret.to_vec(), public.to_vec()), public }
    }

    pub fn public(&self) -> &[u8] {
        &self.public
    }

    pub fn pair(&self) -> &SignatureKeyPair {
        &self.pair
    }

    /// What everyone in the call has to agree on about its group.
    pub fn call(&self, group_id: Uuid) -> Call {
        Call { group_id, server_key: self.public }
    }
}

pub struct Group {
    provider: OpenMlsRustCrypto,
    public: PublicGroup,
    /// What the members are asked to do in this epoch, by the device it is about.
    proposals: BTreeMap<Identity, Proposed>,
}

struct Proposed {
    queued: QueuedProposal,
    message: Vec<u8>,
    /// Set when a device is asked in.
    package: Option<KeyPackage>,
}

/// A commit that passed every check, but that has not been used yet.
pub struct Checked {
    pub sender: Identity,
    staged: Box<StagedCommit>,
}

impl Group {
    /// Checks a group that `creator` made, alone in it.
    pub fn start(server: &ServerKey, id: Uuid, creator: Identity, info: &[u8]) -> Result<Self> {
        let MlsMessageBodyIn::GroupInfo(info) = read(info, MAX_MESSAGE)? else {
            return rule("not group information");
        };
        if info.epoch().as_u64() != 0 {
            return rule("not a new group");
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
        server.call(id).check_group(public.group_context())?;
        let group = Self { provider, public, proposals: BTreeMap::new() };
        if !group.public.members().map(|m| m.credential).eq([creator.credential()]) {
            return rule("not alone in the group, or under another name");
        }
        for member in group.public.members() {
            check_encryption_key(group.provider.crypto(), &member.encryption_key)?;
            if let Some(leaf) = group.public.leaf(member.index) {
                check_leaf(leaf)?;
            }
        }
        Ok(group)
    }

    /// For the group of a conversation, which goes by other rules from here on.
    pub fn into_parts(self) -> (OpenMlsRustCrypto, PublicGroup) {
        (self.provider, self.public)
    }

    /// Everything needed to follow the group after a restart, except for open proposals.
    pub fn save(&self) -> Option<Vec<u8>> {
        save(&self.provider)
    }

    /// `None` if the saved copy is damaged, or of another group.
    pub fn load(id: Uuid, saved: &[u8]) -> Option<Self> {
        let (provider, mut public) = load(id, saved)?;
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
    pub fn members(&self) -> Vec<Identity> {
        // `start` and `propose_add` let in nobody whose name cannot be read.
        self.public
            .members()
            .filter_map(|m| Identity::from_credential(&m.credential).ok())
            .collect()
    }

    /// The devices that the members are asked to let in.
    pub fn joining(&self) -> Vec<Identity> {
        let adds = self.proposals.iter().filter(|(_, proposed)| proposed.package.is_some());
        adds.map(|(device, _)| *device).collect()
    }

    /// The proposals of this epoch. Whoever commits must use all of them.
    pub fn proposals(&self) -> impl Iterator<Item = &[u8]> {
        self.proposals.values().map(|proposed| proposed.message.as_slice())
    }

    /// Asks the members to let a device in.
    pub fn propose_add(
        &mut self,
        server: &ServerKey,
        device: Identity,
        package: &[u8],
    ) -> Result<()> {
        if self.find(device).is_some() {
            return rule("already in the group");
        }
        let package = self.check_package(device, package)?;
        let others = self.proposals.iter().filter(|(other, _)| **other != device);
        let joining = others.filter(|(_, proposed)| proposed.package.is_some()).count();
        if self.public.members().count() + joining >= DEVICES {
            return Err(Refusal::Full);
        }
        self.withdraw(device)?;
        let kept = package.clone();
        let proposal = ExternalProposal::new_add::<OpenMlsRustCrypto>(
            package,
            self.public.group_id().clone(),
            self.public.group_context().epoch(),
            &server.pair,
            SenderExtensionIndex::new(0),
        )
        .map_err(|_| Refusal::Invalid("could not propose this device"))?;
        self.queue(device, proposal, Some(kept))
    }

    /// Asks the members to remove a device. Does nothing if that is already proposed.
    pub fn propose_remove(&mut self, server: &ServerKey, device: Identity) -> Result<()> {
        let Some(place) = self.find(device) else {
            // Not in yet, so it is enough to stop asking for it.
            return self.withdraw(device);
        };
        if self.proposals.contains_key(&device) {
            return Ok(());
        }
        let proposal = ExternalProposal::new_remove::<OpenMlsRustCrypto>(
            place,
            self.public.group_id().clone(),
            self.public.group_context().epoch(),
            &server.pair,
            SenderExtensionIndex::new(0),
        )
        .map_err(|_| Refusal::Invalid("could not propose the removal"))?;
        self.queue(device, proposal, None)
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
        let MlsMessageBodyIn::PublicMessage(commit) = read(commit, MAX_MESSAGE)? else {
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

        // Never by accident, unlike a commit from before the list changed.
        let own = |p: &QueuedProposal| p.proposal_or_ref_type() != ProposalOrRefType::Reference;
        if staged.queued_proposals().any(own) {
            return rule("a proposal that the server did not make");
        }
        let Some(before) = self.public.leaf(place) else {
            return rule("a commit from outside the group");
        };
        check_commit(&staged, before, self.proposals.values().map(|proposed| &proposed.queued))?;
        if self.proposals.is_empty() && !may_be_empty {
            return rule("a commit with nothing to do");
        }
        if let Some(after) = staged.update_path_leaf_node() {
            check_encryption_key(self.provider.crypto(), &encryption_key(after)?)?;
        }
        check_welcome(self.provider.crypto(), &staged, welcome)?;
        Ok(Checked { sender: Identity::from_credential(before.credential())?, staged })
    }

    /// Moves on to the epoch after a commit. This group is of no use any more if that
    /// fails.
    pub fn accept(&mut self, commit: Checked) -> Result<()> {
        self.public
            .merge_commit(self.provider.storage(), *commit.staged)
            .map_err(|_| Refusal::Invalid("could not use the commit"))?;
        self.proposals.clear();
        check_shared_keys(self.provider.crypto(), &self.public)
    }

    /// Whether this device could be let in, once an older entry of its own is gone.
    pub fn check_package(&self, device: Identity, package: &[u8]) -> Result<KeyPackage> {
        let package = check_key_package(self.provider.crypto(), device, package)?;
        self.public
            .validate_key_package_for_add(&package)
            .map_err(|_| Refusal::Invalid("a key package that does not fit the group"))?;
        let leaf = package.leaf_node();
        check_leaf(leaf)?;

        // With any of these in the group's proposals, no member could make a commit, so
        // one bad device could hold up a removal.
        let encryption = &encryption_key(leaf)?;
        let init = package.hpke_init_key().as_slice();
        check_encryption_key(self.provider.crypto(), encryption)?;
        check_encryption_key(self.provider.crypto(), init)?;
        let mut taken: HashSet<Vec<u8>> = HashSet::new();
        let members = self.public.members();
        for member in members.filter(|member| member.credential != device.credential()) {
            taken.extend([member.signature_key, member.encryption_key]);
        }
        for (_, other) in self.proposals.iter().filter(|(other, _)| **other != device) {
            if let Some(other) = &other.package {
                let leaf = other.leaf_node();
                taken.insert(leaf.signature_key().as_slice().into());
                taken.insert(encryption_key(leaf)?);
                taken.insert(other.hpke_init_key().as_slice().into());
            }
        }
        if [leaf.signature_key().as_slice(), encryption, init].iter().any(|k| taken.contains(*k)) {
            return rule("a key that another device uses");
        }
        Ok(package)
    }

    /// Checks a key package, and gives the name that MLS has for it.
    pub fn reference(&self, device: Identity, package: &[u8]) -> Result<Vec<u8>> {
        let reference = self.check_package(device, package)?.hash_ref(self.provider.crypto());
        reference
            .map(|reference| reference.as_slice().to_vec())
            .map_err(|_| Refusal::Invalid("a broken key package"))
    }

    /// Takes back a proposal, if there is one about this device.
    fn withdraw(&mut self, device: Identity) -> Result<()> {
        let Some(proposed) = self.proposals.remove(&device) else { return Ok(()) };
        self.public
            .remove_proposal(self.provider.storage(), proposed.queued.proposal_reference_ref())
            .map_err(|_| Refusal::Invalid("could not take back a proposal"))
    }

    fn find(&self, device: Identity) -> Option<LeafNodeIndex> {
        let credential = device.credential();
        self.public.members().find(|m| m.credential == credential).map(|m| m.index)
    }

    fn queue(
        &mut self,
        device: Identity,
        proposal: MlsMessageOut,
        package: Option<KeyPackage>,
    ) -> Result<()> {
        let message_bytes = proposal
            .tls_serialize_detached()
            .map_err(|_| Refusal::Invalid("could not write the proposal"))?;
        let MlsMessageBodyIn::PublicMessage(message) = read(&message_bytes, MAX_MESSAGE)? else {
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
        let queued = check_proposal(processed)?;
        self.public
            .add_proposal(self.provider.storage(), queued.clone())
            .map_err(|_| Refusal::Invalid("could not keep the proposal"))?;
        let proposed = Proposed { queued, message: message_bytes, package };
        self.proposals.insert(device, proposed);
        Ok(())
    }
}

/// Checks the outside of a sealed message, and gives the epoch it was made for. Nobody but the
/// members can check the inside.
pub fn sealed_epoch(group_id: Uuid, message: &[u8], most_bytes: usize) -> Result<u64> {
    let MlsMessageBodyIn::PrivateMessage(message) = read(message, most_bytes)? else {
        return rule("not a sealed message");
    };
    let message = ProtocolMessage::PrivateMessage(message);
    if message.content_type() != ContentType::Application {
        return rule("a sealed commit or proposal");
    }
    if message.group_id().as_slice() != group_id.as_bytes() {
        return rule("a message for another group or epoch");
    }
    Ok(message.epoch().as_u64())
}

/// Everything that OpenMLS keeps about a group.
pub fn save(provider: &OpenMlsRustCrypto) -> Option<Vec<u8>> {
    let values = provider.storage().values.read().ok()?;
    let values: Vec<(VLBytes, VLBytes)> =
        values.iter().map(|(k, v)| (k.clone().into(), v.clone().into())).collect();
    values.tls_serialize_detached().ok()
}

/// `None` if the saved copy is damaged, or of another group.
pub fn load(id: Uuid, saved: &[u8]) -> Option<(OpenMlsRustCrypto, PublicGroup)> {
    let saved = Vec::<(VLBytes, VLBytes)>::tls_deserialize_exact(saved).ok()?;
    let provider = OpenMlsRustCrypto::default();
    *provider.storage().values.write().ok()? =
        saved.into_iter().map(|(k, v)| (k.into(), v.into())).collect::<HashMap<_, _>>();
    let id = GroupId::from_slice(id.as_bytes());
    let public = PublicGroup::load(provider.storage(), &id).ok()??;
    Some((provider, public))
}

/// A commit also brings new keys for the places that members share. OpenMLS shows them only
/// once it was used.
pub fn check_shared_keys(crypto: &impl OpenMlsCrypto, public: &PublicGroup) -> Result<()> {
    for shared in public.export_ratchet_tree().parents() {
        let encoded = shared.tls_serialize_detached().unwrap_or_default();
        // The key is the first thing in it.
        let key = VLBytes::tls_deserialize(&mut encoded.as_slice())
            .map_err(|_| Refusal::Invalid("a broken encryption key"))?;
        check_encryption_key(crypto, key.as_slice())?;
    }
    Ok(())
}

/// Some values look like a key, but nothing can be encrypted to them.
pub fn check_encryption_key(crypto: &impl OpenMlsCrypto, key: &[u8]) -> Result<()> {
    crypto
        .hpke_seal(CIPHERSUITE.hpke_config(), key, b"", b"", b"")
        .map(|_| ())
        .map_err(|_| Refusal::Invalid("a broken encryption key"))
}

/// Whoever is added needs a way in, and nobody else may get one.
pub fn check_welcome(
    crypto: &impl OpenMlsCrypto,
    commit: &StagedCommit,
    welcome: Option<&[u8]>,
) -> Result<()> {
    let mut added = HashSet::new();
    for proposal in commit.add_proposals() {
        let package = proposal.add_proposal().key_package();
        let id = package.hash_ref(crypto);
        added.insert(id.map_err(|_| Refusal::Invalid("a broken key package"))?);
    }
    let Some(welcome) = welcome else {
        return if added.is_empty() { Ok(()) } else { rule("no welcome for a new device") };
    };
    let MlsMessageBodyIn::Welcome(welcome) = read(welcome, MAX_MESSAGE)? else {
        return rule("not a welcome");
    };
    let welcomed: HashSet<_> = welcome.secrets().iter().map(|s| s.new_member()).collect();
    if added.is_empty() || welcomed != added || welcome.secrets().len() != added.len() {
        return rule("a welcome for other devices than those added");
    }
    Ok(())
}

/// Everyone who joins later has to fetch this and find it valid.
pub fn check_leaf(leaf: &LeafNode) -> Result<()> {
    rules::check_leaf(leaf)?;
    if leaf.tls_serialized_len() > MAX_KEY_PACKAGE {
        return Err(Refusal::TooLarge);
    }
    if let LeafNodeSource::KeyPackage(lifetime) = leaf.leaf_node_source() {
        lifetime
            .validate_with_time(SystemTime::now() + PACKAGE_LASTS)
            .map_err(|_| Refusal::Invalid("a key package that expires too soon"))?;
    }
    Ok(())
}

pub fn encryption_key(leaf: &LeafNode) -> Result<Vec<u8>> {
    // OpenMLS gives this one out only in its encoded form.
    let encoded = leaf.encryption_key().tls_serialize_detached();
    encoded
        .and_then(VLBytes::tls_deserialize_exact)
        .map(Into::into)
        .map_err(|_| Refusal::Invalid("a broken encryption key"))
}

#[cfg(test)]
pub mod clients;
#[cfg(test)]
mod tests;
