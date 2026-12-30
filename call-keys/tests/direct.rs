//! The rules for a conversation, as in `docs/direct-messages.md`. Everyone here is a plain
//! OpenMLS member that can break any of them, and one of them checks.

mod common;

use common::{PlainDevice, Server, bytes};
use null9_call_keys::{
    Error, Identity,
    direct::{Changes, Kind, WhyRemoved, check_commit, check_key_package, check_proposal},
    rules::{CIPHERSUITE, MAX_MESSAGE, read},
};
use openmls::prelude::{
    CredentialWithKey, Extension, Extensions, KeyPackage, LeafNodeIndex, LeafNodeParameters,
    MIXED_PLAINTEXT_WIRE_FORMAT_POLICY, MlsGroup, MlsGroupCreateConfig, MlsGroupJoinConfig,
    MlsMessageBodyIn, OpenMlsProvider, ProcessedMessageContent, ProtocolMessage, Sender,
    StagedWelcome, UnknownExtension,
};
use uuid::Uuid;

struct Member {
    device: PlainDevice,
    group: MlsGroup,
}

fn device_of(user: Uuid) -> PlainDevice {
    PlainDevice { identity: Identity { user, session: Uuid::new_v4() }, ..PlainDevice::new() }
}

fn package(device: &PlainDevice) -> KeyPackage {
    let bytes = device.key_package();
    check_key_package(device.provider.crypto(), device.identity, &bytes).unwrap()
}

/// A conversation with these devices. The first made it.
fn conversation(server: &Server, devices: Vec<PlainDevice>) -> Vec<Member> {
    let mut devices = devices.into_iter();
    let maker = devices.next().unwrap();
    let others: Vec<_> = devices.collect();
    let config = MlsGroupCreateConfig::builder()
        .ciphersuite(CIPHERSUITE)
        .wire_format_policy(MIXED_PLAINTEXT_WIRE_FORMAT_POLICY)
        .use_ratchet_tree_extension(true)
        .with_group_context_extensions(server.call.settings().unwrap())
        .build();
    let me = CredentialWithKey {
        credential: maker.identity.credential(),
        signature_key: maker.signer.public().into(),
    };
    let mut group = MlsGroup::new(&maker.provider, &maker.signer, &config, me).unwrap();
    let packages: Vec<_> = others.iter().map(package).collect();
    let (_, welcome, _) = group.add_members(&maker.provider, &maker.signer, &packages).unwrap();
    group.merge_pending_commit(&maker.provider).unwrap();
    let welcome = bytes(welcome);
    let mut members = vec![Member { device: maker, group }];
    for device in others {
        let MlsMessageBodyIn::Welcome(welcome) = read(&welcome, MAX_MESSAGE).unwrap() else {
            panic!("not a welcome")
        };
        let config = MlsGroupJoinConfig::builder()
            .wire_format_policy(MIXED_PLAINTEXT_WIRE_FORMAT_POLICY)
            .use_ratchet_tree_extension(true)
            .build();
        let group = StagedWelcome::new_from_welcome(&device.provider, &config, welcome, None)
            .unwrap()
            .into_group(&device.provider)
            .unwrap();
        members.push(Member { device, group });
    }
    members
}

impl Member {
    /// A commit of every open proposal, and of these that are written out.
    fn commit(&mut self, add: &[&PlainDevice], remove: &[u32]) -> Vec<u8> {
        let provider = &self.device.provider;
        let made = self
            .group
            .commit_builder()
            .propose_adds(add.iter().map(|device| package(device)))
            .propose_removals(remove.iter().map(|place| LeafNodeIndex::new(*place)))
            .load_psks(provider.storage())
            .unwrap()
            .build(provider.rand(), provider.crypto(), &self.device.signer, |_| true)
            .unwrap()
            .stage_commit(provider)
            .unwrap();
        bytes(made.into_commit())
    }

    fn process(&mut self, message: &[u8]) -> openmls::prelude::ProcessedMessage {
        let MlsMessageBodyIn::PublicMessage(message) = read(message, MAX_MESSAGE).unwrap() else {
            panic!("not a public message")
        };
        let message = ProtocolMessage::PublicMessage(Box::new(message));
        self.group.process_message(&self.device.provider, message).unwrap()
    }

    fn propose(&mut self, proposal: &[u8]) -> Result<WhyRemoved, Error> {
        let message = self.process(proposal);
        let (proposal, why) = check_proposal(message, self.group.pending_proposals())?;
        self.group.store_pending_proposal(self.device.provider.storage(), proposal).unwrap();
        Ok(why)
    }

    fn check(&mut self, kind: Kind, commit: &[u8]) -> Result<Changes, Error> {
        let message = self.process(commit);
        let &Sender::Member(maker) = message.sender() else { panic!("not from a member") };
        let ProcessedMessageContent::StagedCommitMessage(staged) = message.into_content() else {
            panic!("not a commit")
        };
        let open = self.group.pending_proposals();
        check_commit(kind, self.group.public_group(), open, maker, &staged)
    }
}

const ANN: Uuid = Uuid::from_u128(1);
const TESS: Uuid = Uuid::from_u128(2);
const BO: Uuid = Uuid::from_u128(3);
const PAIR: Kind = Kind::Pair(ANN, TESS);

fn of(users: &[Uuid]) -> (Server, Vec<Member>) {
    let server = Server::new();
    let members = conversation(&server, users.iter().copied().map(device_of).collect());
    (server, members)
}

/// The server only signs for the group that it knows.
fn server_of(mut server: Server, members: &[Member]) -> Server {
    server.call.group_id = Uuid::from_slice(members[0].group.group_id().as_slice()).unwrap();
    server
}

#[test]
fn a_last_resort_package_is_fine_and_says_so() {
    let device = device_of(ANN);
    let me = CredentialWithKey {
        credential: device.identity.credential(),
        signature_key: device.signer.public().into(),
    };
    let made = KeyPackage::builder()
        .mark_as_last_resort()
        .build(CIPHERSUITE, &device.provider, &device.signer, me)
        .unwrap();
    let last = bytes(made.key_package().clone().into());
    let crypto = device.provider.crypto();
    assert!(check_key_package(crypto, device.identity, &last).unwrap().last_resort());
    assert!(!package(&device).last_resort());
}

#[test]
fn a_package_with_any_other_extension_is_refused() {
    let device = device_of(ANN);
    let me = CredentialWithKey {
        credential: device.identity.credential(),
        signature_key: device.signer.public().into(),
    };
    let extra = Extension::Unknown(0xff00, UnknownExtension(vec![1]));
    let made = KeyPackage::builder()
        .key_package_extensions(Extensions::single(extra).unwrap())
        .capabilities_policy(openmls::prelude::CapabilitiesPolicy::Widen)
        .build(CIPHERSUITE, &device.provider, &device.signer, me)
        .unwrap();
    let made = bytes(made.key_package().clone().into());
    let checked = check_key_package(device.provider.crypto(), device.identity, &made);
    assert_eq!(checked.err(), Some(Error::WrongSettings));
}

#[test]
fn a_package_of_someone_else_is_refused() {
    let device = device_of(ANN);
    let other = Identity { user: TESS, ..device.identity };
    let checked = check_key_package(device.provider.crypto(), other, &device.key_package());
    assert_eq!(checked.err(), Some(Error::NotAllowed));
}

#[test]
fn a_person_can_add_a_device_of_their_own() {
    let (_, mut members) = of(&[ANN, TESS]);
    let laptop = device_of(TESS);
    let commit = members[1].commit(&[&laptop], &[]);
    let changes = members[0].check(PAIR, &commit).unwrap();
    assert_eq!(changes.by.identity, members[1].device.identity);
    assert_eq!(changes.by.device_key, members[1].device.signer.public());
    let added: Vec<_> = changes.added.iter().map(|new| new.person.identity).collect();
    assert_eq!(added, [laptop.identity]);
    assert!(changes.by_proposal.is_empty() && changes.taken_out.is_empty());
}

#[test]
fn someone_else_can_add_a_device_and_it_shows_who() {
    let (_, mut members) = of(&[ANN, TESS]);
    let commit = members[0].commit(&[&device_of(TESS)], &[]);
    let changes = members[1].check(PAIR, &commit).unwrap();
    assert_eq!(changes.by.identity.user, ANN);
    assert_eq!(changes.added[0].person.identity.user, TESS);
}

#[test]
fn nobody_brings_a_third_person_into_a_pair() {
    let (_, mut members) = of(&[ANN, TESS]);
    let commit = members[1].commit(&[&device_of(BO)], &[]);
    assert_eq!(members[0].check(PAIR, &commit).err(), Some(Error::NotAllowed));
}

#[test]
fn anyone_brings_someone_new_into_a_group() {
    let (_, mut members) = of(&[ANN, TESS]);
    let commit = members[1].commit(&[&device_of(BO), &device_of(BO)], &[]);
    assert_eq!(members[0].check(Kind::Group, &commit).unwrap().added.len(), 2);
}

#[test]
fn nobody_else_gets_into_an_own_group() {
    let (_, mut members) = of(&[ANN, ANN]);
    let commit = members[1].commit(&[&device_of(TESS)], &[]);
    assert_eq!(members[0].check(Kind::Own(ANN), &commit).err(), Some(Error::NotAllowed));
}

#[test]
fn a_person_can_take_out_their_other_device() {
    let (_, mut members) = of(&[ANN, TESS, TESS]);
    let commit = members[1].commit(&[], &[2]);
    let changes = members[0].check(PAIR, &commit).unwrap();
    assert_eq!(changes.taken_out[0].identity, members[2].device.identity);
}

#[test]
fn nobody_takes_the_other_out_of_a_pair() {
    let (_, mut members) = of(&[ANN, TESS, ANN]);
    let commit = members[0].commit(&[], &[1]);
    assert_eq!(members[2].check(PAIR, &commit).err(), Some(Error::NotAllowed));
}

#[test]
fn someone_is_taken_out_of_a_group_with_all_their_devices() {
    let (_, mut members) = of(&[ANN, TESS, TESS, BO]);
    let commit = members[0].commit(&[], &[1, 2]);
    assert_eq!(members[3].check(Kind::Group, &commit).unwrap().taken_out.len(), 2);
}

#[test]
fn nobody_takes_out_only_one_device_of_someone_else() {
    let (_, mut members) = of(&[ANN, TESS, TESS, BO]);
    let commit = members[0].commit(&[], &[1]);
    assert_eq!(members[3].check(Kind::Group, &commit).err(), Some(Error::NotAllowed));
}

#[test]
fn nobody_swaps_someones_devices_for_another() {
    let (_, mut members) = of(&[ANN, TESS, BO]);
    let commit = members[0].commit(&[&device_of(TESS)], &[1]);
    assert_eq!(members[2].check(Kind::Group, &commit).err(), Some(Error::NotAllowed));
}

#[test]
fn a_commit_holds_every_open_proposal() {
    let (server, mut members) = of(&[ANN, TESS, BO]);
    let server = server_of(server, &members);
    let commit = members[1].commit(&[], &[]);
    members[0].propose(&server.remove(1, 2)).unwrap();
    assert_eq!(members[0].check(Kind::Group, &commit).err(), Some(Error::WrongProposals));
}

#[test]
fn it_shows_whether_the_server_or_the_person_ended_it() {
    let (server, mut members) = of(&[ANN, TESS, BO, BO]);
    let server = server_of(server, &members);
    let by_server = server.remove(1, 1);
    let Member { device, group } = &mut members[2];
    let by_self = bytes(group.leave_group(&device.provider, &device.signer).unwrap());
    for n in [0, 3] {
        assert_eq!(members[n].propose(&by_server), Ok(WhyRemoved::Server));
        assert_eq!(members[n].propose(&by_self), Ok(WhyRemoved::Left));
    }
    let commit = members[0].commit(&[], &[]);
    let changes = members[3].check(Kind::Group, &commit).unwrap();
    let mut gone: Vec<_> =
        changes.by_proposal.iter().map(|(person, why)| (person.identity, *why)).collect();
    gone.sort_by_key(|(identity, _)| identity.user);
    let expected = [
        (members[1].device.identity, WhyRemoved::Server),
        (members[2].device.identity, WhyRemoved::Left),
    ];
    assert_eq!(gone, expected);
}

#[test]
fn a_device_is_put_back_in_one_commit() {
    let (server, mut members) = of(&[ANN, TESS, BO]);
    let server = server_of(server, &members);
    let removal = server.remove(1, 1);
    members[0].propose(&removal).unwrap();
    members[2].propose(&removal).unwrap();
    let Member { device, .. } = members.remove(1);
    let commit = members[0].commit(&[&device], &[]);
    let changes = members[1].check(Kind::Group, &commit).unwrap();
    assert_eq!(changes.by_proposal[0].0, changes.added[0].person);
}

#[test]
fn nobody_proposes_to_remove_someone_else() {
    let (_, mut members) = of(&[ANN, TESS, BO]);
    let Member { device, group } = &mut members[1];
    let (sent, _) = group
        .propose_remove_member(&device.provider, &device.signer, LeafNodeIndex::new(2))
        .unwrap();
    assert_eq!(members[0].propose(&bytes(sent)), Err(Error::NotAllowed));
}

#[test]
fn nobody_proposes_to_add_someone() {
    let (_, mut members) = of(&[ANN, TESS]);
    let new = package(&device_of(TESS));
    let Member { device, group } = &mut members[1];
    let (sent, _) = group.propose_add_member(&device.provider, &device.signer, &new).unwrap();
    assert_eq!(members[0].propose(&bytes(sent)), Err(Error::NotAllowed));
}

#[test]
fn not_even_the_server_proposes_to_add_someone() {
    let (server, mut members) = of(&[ANN, TESS]);
    let server = server_of(server, &members);
    let add = server.add(1, &device_of(TESS).key_package());
    assert_eq!(members[0].propose(&add), Err(Error::NotAllowed));
}

#[test]
fn a_device_is_never_proposed_twice() {
    let (server, mut members) = of(&[ANN, TESS]);
    let server = server_of(server, &members);
    let Member { device, group } = &mut members[1];
    let leaving = bytes(group.leave_group(&device.provider, &device.signer).unwrap());
    members[0].propose(&leaving).unwrap();
    assert_eq!(members[0].propose(&server.remove(1, 1)), Err(Error::NotAllowed));
}

#[test]
fn a_changed_entry_is_refused() {
    let (_, mut members) = of(&[ANN, TESS]);
    let Member { device, group } = &mut members[1];
    let name = CredentialWithKey {
        credential: common::identity().credential(),
        signature_key: device.signer.public().into(),
    };
    let change = LeafNodeParameters::builder().with_credential_with_key(name).build();
    let sent = group.self_update(&device.provider, &device.signer, change).unwrap();
    let checked = members[0].check(PAIR, &bytes(sent.into_commit()));
    assert_eq!(checked.err(), Some(Error::ChangedMember));
}

#[test]
fn a_name_that_is_there_twice_is_refused() {
    let (_, mut members) = of(&[ANN, TESS]);
    let twin = PlainDevice { identity: members[1].device.identity, ..PlainDevice::new() };
    let commit = members[1].commit(&[&twin], &[]);
    assert_eq!(members[0].check(PAIR, &commit).err(), Some(Error::DuplicateMember));
}

#[test]
fn a_change_of_the_settings_is_refused() {
    let (_, mut members) = of(&[ANN, TESS]);
    let Member { device, group } = &mut members[1];
    let provider = &device.provider;
    let made = group
        .commit_builder()
        .propose_group_context_extensions(Extensions::empty())
        .unwrap()
        .load_psks(provider.storage())
        .unwrap()
        .build(provider.rand(), provider.crypto(), &device.signer, |_| true)
        .unwrap()
        .stage_commit(provider)
        .unwrap();
    let checked = members[0].check(PAIR, &bytes(made.into_commit()));
    assert_eq!(checked.err(), Some(Error::NotAllowed));
}

#[test]
fn a_change_of_only_the_keys_shows_as_one() {
    let (_, mut members) = of(&[ANN, TESS]);
    let commit = members[1].commit(&[], &[]);
    let changes = members[0].check(PAIR, &commit).unwrap();
    assert!(changes.new_keys && changes.added.is_empty() && changes.taken_out.is_empty());
}
