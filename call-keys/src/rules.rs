//! What every group and every commit must look like.

use std::{collections::HashSet, fmt, str::FromStr};

use openmls::prelude::{
    BasicCredential, Ciphersuite, Credential, CredentialType, Extension, Extensions,
    ExternalSender, GroupContext, GroupId, KeyPackage, KeyPackageIn, LeafNode, LeafNodeIndex,
    Member, MlsMessageBodyIn, MlsMessageIn, OpenMlsCrypto, ProcessedMessage,
    ProcessedMessageContent, Proposal, ProposalOrRefType, ProtocolVersion, QueuedProposal, Sender,
    SenderExtensionIndex, StagedCommit, tls_codec::Deserialize as _,
};
use uuid::Uuid;

pub const CIPHERSUITE: Ciphersuite = Ciphersuite::MLS_128_DHKEMX25519_AES128GCM_SHA256_Ed25519;
const SERVER_NAME: &[u8] = b"null9-server";
/// Largest key package, in bytes. With a hundred of these, a welcome still fits in
/// [`MAX_MESSAGE`].
pub const MAX_KEY_PACKAGE: usize = 512;
/// Largest message of any other kind, in bytes.
pub const MAX_MESSAGE: usize = 64 * 1024;

/// Why something was refused. Names the rule, and never holds contents.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    /// Damaged, badly signed, or not the kind of message it should be.
    Invalid,
    TooLarge,
    /// Another group, epoch or confirmation tag than the server named.
    WrongGroup,
    /// Another cipher suite or other group settings than ours.
    WrongSettings,
    /// A proposal or commit from someone who may not make it, or of a kind we never use.
    NotAllowed,
    /// A commit that uses a proposal this app never got. The sender did nothing wrong.
    MissingProposal,
    /// A commit that does not hold exactly the proposals that the server listed.
    WrongProposals,
    /// A commit that changes the entry of whoever made it, apart from its encryption key.
    ChangedMember,
    /// Two entries with the same name or device key.
    DuplicateMember,
    /// Not in this group.
    NotInGroup,
    /// A proposal for a device that this app let into a whisper, but not any more. The
    /// server may not know that yet.
    Withdrawn,
    /// This group was left or stopped, and has no keys any more.
    Stopped,
    /// The keys could not be made or used. Not the fault of any message.
    Internal,
}

impl Error {
    /// True if an honest server would never have passed this on. The call is not private,
    /// and only the person may join again.
    pub fn breaks_a_rule(self) -> bool {
        matches!(
            self,
            Self::WrongSettings
                | Self::NotAllowed
                | Self::WrongProposals
                | Self::ChangedMember
                | Self::DuplicateMember
        )
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        fmt::Debug::fmt(self, f)
    }
}

impl std::error::Error for Error {}

/// One device of one person: `<user id>:<session id>`, the same as in LiveKit.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct Identity {
    pub user: Uuid,
    pub session: Uuid,
}

impl fmt::Display for Identity {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}:{}", self.user, self.session)
    }
}

impl FromStr for Identity {
    type Err = Error;

    fn from_str(name: &str) -> Result<Self, Error> {
        let (user, session) = name.split_once(':').ok_or(Error::Invalid)?;
        let id = |text| Uuid::try_parse(text).map_err(|_| Error::Invalid);
        let identity = Self { user: id(user)?, session: id(session)? };
        // Only one spelling, or two names could mean the same device.
        if identity.to_string() == name { Ok(identity) } else { Err(Error::Invalid) }
    }
}

impl Identity {
    pub fn from_credential(credential: &Credential) -> Result<Self, Error> {
        let name = BasicCredential::try_from(credential.clone()).map_err(|_| Error::Invalid)?;
        std::str::from_utf8(name.identity()).map_err(|_| Error::Invalid)?.parse()
    }

    pub fn credential(&self) -> Credential {
        BasicCredential::new(self.to_string().into_bytes()).into()
    }
}

/// What the server says about a call: the group's id, and the key it signs with.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Call {
    pub group_id: Uuid,
    pub server_key: [u8; 32],
}

impl Call {
    pub fn mls_group_id(&self) -> GroupId {
        GroupId::from_slice(self.group_id.as_bytes())
    }

    /// The only group settings we use: one outsider, the server, may make proposals.
    pub fn settings(&self) -> Result<Extensions<GroupContext>, Error> {
        let name = BasicCredential::new(SERVER_NAME.to_vec());
        let server = ExternalSender::new(self.server_key.as_slice().into(), name.into());
        Extensions::single(Extension::ExternalSenders(vec![server])).map_err(|_| Error::Internal)
    }

    /// Checks a group that someone else made.
    pub fn check_group(&self, group: &GroupContext) -> Result<(), Error> {
        if *group.group_id() != self.mls_group_id() {
            return Err(Error::WrongGroup);
        }
        if group.ciphersuite() != CIPHERSUITE
            || group.protocol_version() != ProtocolVersion::Mls10
            || *group.extensions() != self.settings()?
        {
            return Err(Error::WrongSettings);
        }
        Ok(())
    }
}

/// Reads exactly one MLS message, with nothing after it.
pub fn read(bytes: &[u8], limit: usize) -> Result<MlsMessageBodyIn, Error> {
    if bytes.len() > limit {
        return Err(Error::TooLarge);
    }
    MlsMessageIn::tls_deserialize_exact(bytes)
        .map(MlsMessageIn::extract)
        .map_err(|_| Error::Invalid)
}

/// Reads a key package without checking its signature.
pub fn read_key_package(bytes: &[u8]) -> Result<KeyPackageIn, Error> {
    match read(bytes, MAX_KEY_PACKAGE)? {
        MlsMessageBodyIn::KeyPackage(package) => Ok(package),
        _ => Err(Error::Invalid),
    }
}

/// Checks a key package's signature, whose it is, and that it fits our calls.
pub fn check_key_package(
    crypto: &impl OpenMlsCrypto,
    owner: Identity,
    bytes: &[u8],
) -> Result<KeyPackage, Error> {
    let package = check_owner(crypto, owner, bytes)?;
    if package.extensions().iter().next().is_some() {
        return Err(Error::WrongSettings);
    }
    Ok(package)
}

/// Everything but the extensions of the key package itself, which are for the caller.
pub(crate) fn check_owner(
    crypto: &impl OpenMlsCrypto,
    owner: Identity,
    bytes: &[u8],
) -> Result<KeyPackage, Error> {
    let package = read_key_package(bytes)?
        .validate(crypto, ProtocolVersion::Mls10)
        .map_err(|_| Error::Invalid)?;
    if Identity::from_credential(package.leaf_node().credential())? != owner {
        return Err(Error::NotAllowed);
    }
    if package.ciphersuite() != CIPHERSUITE {
        return Err(Error::WrongSettings);
    }
    check_leaf(package.leaf_node())?;
    Ok(package)
}

/// Checks that a member's entry fits our calls. One that fits no group of ours would make
/// every app refuse the server's whole list.
pub fn check_leaf(leaf: &LeafNode) -> Result<(), Error> {
    let supports = leaf.capabilities();
    if !supports.ciphersuites().contains(&CIPHERSUITE.into())
        || !supports.versions().contains(&ProtocolVersion::Mls10)
        || !supports.credentials().contains(&CredentialType::Basic)
        || leaf.extensions().iter().next().is_some()
    {
        return Err(Error::WrongSettings);
    }
    Ok(())
}

/// Takes a proposal out of a checked message. Only the server may propose, and only to
/// add or remove someone.
pub fn check_proposal(message: ProcessedMessage) -> Result<QueuedProposal, Error> {
    let ProcessedMessageContent::ProposalMessage(proposal) = message.into_content() else {
        return Err(Error::NotAllowed);
    };
    let from_server = *proposal.sender() == Sender::External(SenderExtensionIndex::new(0));
    match proposal.proposal() {
        Proposal::Add(_) | Proposal::Remove(_) if from_server => Ok(*proposal),
        _ => Err(Error::NotAllowed),
    }
}

/// Checks the members there will be after these proposals. Refuses it if one name or one
/// device key would be there twice, or if someone to remove is not there.
pub fn check_members<'a>(
    members: impl Iterator<Item = Member>,
    proposals: impl Iterator<Item = &'a QueuedProposal>,
) -> Result<(), Error> {
    let mut removed: HashSet<LeafNodeIndex> = HashSet::new();
    let mut entries = Vec::new();
    for proposal in proposals {
        match proposal.proposal() {
            Proposal::Remove(remove) => {
                removed.insert(remove.removed());
            }
            Proposal::Add(add) => {
                let leaf = add.key_package().leaf_node();
                entries.push((leaf.credential().clone(), leaf.signature_key().as_slice().to_vec()));
            }
            _ => return Err(Error::NotAllowed),
        }
    }
    for member in members {
        if !removed.remove(&member.index) {
            entries.push((member.credential, member.signature_key));
        }
    }
    // A removal of nobody.
    if !removed.is_empty() {
        return Err(Error::NotInGroup);
    }

    let (mut names, mut keys) = (HashSet::new(), HashSet::new());
    for (credential, key) in entries {
        let new_name = names.insert(Identity::from_credential(&credential)?);
        let new_key = keys.insert(key);
        if !new_name || !new_key {
            return Err(Error::DuplicateMember);
        }
    }
    Ok(())
}

/// Checks a commit against the proposals that the server listed for this epoch. `before`
/// is the sender's entry in the group until now.
pub fn check_commit<'a>(
    commit: &StagedCommit,
    before: &LeafNode,
    listed: impl Iterator<Item = &'a QueuedProposal>,
) -> Result<(), Error> {
    let mut used = HashSet::new();
    for proposal in commit.queued_proposals() {
        if proposal.proposal_or_ref_type() != ProposalOrRefType::Reference {
            return Err(Error::WrongProposals);
        }
        used.insert(proposal.proposal_reference_ref());
    }
    if used != listed.map(QueuedProposal::proposal_reference_ref).collect() {
        return Err(Error::WrongProposals);
    }
    check_same_entry(commit, before)
}

/// Checks that a commit changes nothing about whoever made it, apart from their encryption
/// key.
pub(crate) fn check_same_entry(commit: &StagedCommit, before: &LeafNode) -> Result<(), Error> {
    match commit.update_path_leaf_node() {
        Some(after)
            if after.credential() != before.credential()
                || after.signature_key() != before.signature_key()
                || after.capabilities() != before.capabilities()
                || after.extensions() != before.extensions() =>
        {
            Err(Error::ChangedMember)
        }
        _ => Ok(()),
    }
}
