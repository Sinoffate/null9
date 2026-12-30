//! The rules for the group of a conversation, for the app and the Null9 server alike. They
//! are in `docs/direct-messages.md`, under "The rules for a group". Unlike in a call, people
//! add and remove devices themselves here, so a commit says itself what it does.

use std::collections::{HashMap, HashSet};

use openmls::prelude::{
    Extension, KeyPackage, LeafNodeIndex, Member, OpenMlsCrypto, ProcessedMessage,
    ProcessedMessageContent, Proposal, ProposalOrRefType, PublicGroup, QueuedProposal, Sender,
    SenderExtensionIndex, StagedCommit,
};
use uuid::Uuid;

use crate::{
    group::Person,
    rules::{Error, Identity, check_members, check_owner, check_same_entry},
};

/// Whom a conversation is between.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    /// The devices of one person.
    Own(Uuid),
    /// Two people, and never anyone else.
    Pair(Uuid, Uuid),
    Group,
}

impl Kind {
    /// Whether this person may be in it at all.
    pub fn may_hold(self, user: Uuid) -> bool {
        match self {
            Self::Own(one) => user == one,
            Self::Pair(one, other) => user == one || user == other,
            Self::Group => true,
        }
    }
}

/// Why a proposal takes a device out.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WhyRemoved {
    /// The device signed it itself.
    Left,
    /// The server ended its sign-in, or it asked to be put back. Never say that the person
    /// left, because nobody but the server says so.
    Server,
}

/// A device that a commit adds.
#[derive(Debug)]
pub struct New {
    pub person: Person,
    pub key_package: KeyPackage,
}

/// What a commit does.
#[derive(Debug)]
pub struct Changes {
    /// Who made it.
    pub by: Person,
    pub added: Vec<New>,
    /// Those whom an open proposal took out.
    pub by_proposal: Vec<(Person, WhyRemoved)>,
    /// Those whom the maker of the commit took out.
    pub taken_out: Vec<Person>,
    /// Whether the maker has new keys.
    pub new_keys: bool,
}

/// Checks a key package's signature, whose it is, and that it fits our conversations. It
/// may be a last resort, which can be used more than once.
pub fn check_key_package(
    crypto: &impl OpenMlsCrypto,
    owner: Identity,
    bytes: &[u8],
) -> Result<KeyPackage, Error> {
    let package = check_owner(crypto, owner, bytes)?;
    if package.extensions().iter().any(|extension| !matches!(extension, Extension::LastResort(_))) {
        return Err(Error::WrongSettings);
    }
    Ok(package)
}

/// Takes a proposal out of a checked message. A device may only propose to remove itself,
/// and the server to remove any device. `open` are those that wait already: MLS refuses a
/// commit that removes someone twice, so nobody could ever commit again.
pub fn check_proposal<'a>(
    message: ProcessedMessage,
    mut open: impl Iterator<Item = &'a QueuedProposal>,
) -> Result<(QueuedProposal, WhyRemoved), Error> {
    let ProcessedMessageContent::ProposalMessage(proposal) = message.into_content() else {
        return Err(Error::NotAllowed);
    };
    let (removed, why) = removal(&proposal)?;
    if open.any(|other| removal(other).is_ok_and(|(other, _)| other == removed)) {
        return Err(Error::NotAllowed);
    }
    Ok((*proposal, why))
}

/// Whom a proposal of the line removes.
fn removal(proposal: &QueuedProposal) -> Result<(LeafNodeIndex, WhyRemoved), Error> {
    let Proposal::Remove(remove) = proposal.proposal() else {
        return Err(Error::NotAllowed);
    };
    let removed = remove.removed();
    match proposal.sender() {
        Sender::Member(from) if *from == removed => Ok((removed, WhyRemoved::Left)),
        Sender::External(server) if *server == SenderExtensionIndex::new(0) => {
            Ok((removed, WhyRemoved::Server))
        }
        _ => Err(Error::NotAllowed),
    }
}

/// Checks a commit by the member at `maker`. `group` is still in the epoch that the commit
/// ends, and `open` are all proposals of that epoch. Who runs a group, who can be reached
/// and how many there may be is for the server to know.
pub fn check_commit<'a>(
    kind: Kind,
    group: &PublicGroup,
    open: impl Iterator<Item = &'a QueuedProposal>,
    maker: LeafNodeIndex,
    commit: &StagedCommit,
) -> Result<Changes, Error> {
    let before: HashMap<LeafNodeIndex, Person> = group
        .members()
        .map(|member| Ok((member.index, person(&member)?)))
        .collect::<Result<_, Error>>()?;
    let by = before.get(&maker).ok_or(Error::NotInGroup)?.clone();
    let mut changes = Changes {
        by,
        added: vec![],
        by_proposal: vec![],
        taken_out: vec![],
        new_keys: commit.update_path_leaf_node().is_some(),
    };

    let mut used = HashSet::new();
    for proposal in commit.queued_proposals() {
        let gone = |place| before.get(&place).cloned().ok_or(Error::NotInGroup);
        if proposal.proposal_or_ref_type() == ProposalOrRefType::Reference {
            let (place, why) = removal(proposal)?;
            changes.by_proposal.push((gone(place)?, why));
            used.insert(proposal.proposal_reference_ref());
            continue;
        }
        match proposal.proposal() {
            Proposal::Add(add) => {
                let key_package = add.key_package().clone();
                let leaf = key_package.leaf_node();
                let person = Person {
                    identity: Identity::from_credential(leaf.credential())?,
                    device_key: leaf.signature_key().as_slice().to_vec(),
                };
                changes.added.push(New { person, key_package });
            }
            Proposal::Remove(remove) => changes.taken_out.push(gone(remove.removed())?),
            _ => return Err(Error::NotAllowed),
        }
    }
    if used != open.map(QueuedProposal::proposal_reference_ref).collect() {
        return Err(Error::WrongProposals);
    }
    check_people(kind, before.values(), &changes)?;
    check_members(group.members(), commit.queued_proposals())?;
    check_same_entry(commit, group.leaf(maker).ok_or(Error::NotInGroup)?)?;
    Ok(changes)
}

fn person(member: &Member) -> Result<Person, Error> {
    Ok(Person {
        identity: Identity::from_credential(&member.credential)?,
        device_key: member.signature_key.clone(),
    })
}

fn check_people<'a>(
    kind: Kind,
    before: impl Iterator<Item = &'a Person>,
    changes: &Changes,
) -> Result<(), Error> {
    if changes.added.iter().any(|new| !kind.may_hold(new.person.identity.user)) {
        return Err(Error::NotAllowed);
    }
    let me = changes.by.identity.user;
    let others: HashSet<_> = changes
        .taken_out
        .iter()
        .map(|person| person.identity.user)
        .filter(|user| *user != me)
        .collect();
    if others.is_empty() {
        return Ok(());
    }
    // Someone else goes with all their devices and none that is new, or it would be a way to
    // swap a device under their name.
    let gone = |person: &Person| {
        changes.taken_out.contains(person)
            || changes.by_proposal.iter().any(|(other, _)| other == person)
    };
    let mut stays = before.filter(|person| !gone(person));
    let mut added = changes.added.iter().map(|new| &new.person);
    let is_other = |person: &Person| others.contains(&person.identity.user);
    if kind != Kind::Group || stays.any(is_other) || added.any(is_other) {
        return Err(Error::NotAllowed);
    }
    Ok(())
}
