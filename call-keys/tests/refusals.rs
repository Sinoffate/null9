//! Everything an app must refuse. Each test plays someone who breaks one rule.

mod common;

use common::{Rogue, Server, bytes, call_of, call_with_rogue, device};
use null9_call_keys::{
    Error, Group, Identity, MAX_MESSAGE, Outcome, Welcome, read_key_package,
    rules::{CIPHERSUITE, check_key_package, read},
};
use openmls::prelude::{
    Capabilities, Ciphersuite, CredentialType, CredentialWithKey, ExtensionType, KeyPackage,
    LeafNodeIndex, LeafNodeParameters, MlsGroup, MlsGroupJoinConfig, MlsMessageBodyIn,
    OpenMlsProvider, PURE_PLAINTEXT_WIRE_FORMAT_POLICY, ProtocolVersion, SignatureScheme,
};
use openmls_basic_credential::SignatureKeyPair;
use openmls_rust_crypto::OpenMlsRustCrypto;
use uuid::Uuid;

/// The person at `n` must refuse this commit, and have no keys afterwards.
fn refuses(members: &mut [Group], n: usize, commit: &[u8], why: Error) {
    let epoch = members[n].epoch().unwrap();
    let me = members[n].own_identity();
    assert_eq!(members[n].receive_commit(epoch, commit).unwrap_err(), why);
    assert_eq!(members[n].media_key(me).unwrap_err(), Error::Stopped);
    assert_eq!(members[n].call_code().unwrap_err(), Error::Stopped);
    assert_eq!(members[n].commit().err(), Some(Error::Stopped));
}

#[test]
fn a_commit_that_leaves_out_a_removal() {
    let (server, mut members) = call_of(3);
    let commit = members[2].commit().unwrap().commit;
    members[0].set_proposals(1, &[server.remove(1, 2)]).unwrap();
    refuses(&mut members, 0, &commit, Error::WrongProposals);
}

#[test]
fn a_commit_that_brings_in_a_guest() {
    let (_, mut members, mut rogue) = call_with_rogue(1);
    let package = device().key_package().unwrap();
    let guest = read_key_package(&package)
        .unwrap()
        .validate(rogue.provider.crypto(), ProtocolVersion::Mls10)
        .unwrap();
    let sent = rogue.group.add_members(&rogue.provider, &rogue.signer, &[guest]).unwrap();
    refuses(&mut members, 0, &bytes(sent.0), Error::WrongProposals);
}

#[test]
fn a_commit_that_removes_someone_by_itself() {
    let (_, mut members, mut rogue) = call_with_rogue(2);
    let place = LeafNodeIndex::new(1);
    let sent = rogue.group.remove_members(&rogue.provider, &rogue.signer, &[place]).unwrap();
    refuses(&mut members, 0, &bytes(sent.0), Error::WrongProposals);
}

fn change_own_entry(change: impl Fn(&Rogue) -> LeafNodeParameters) {
    let (_, mut members, mut rogue) = call_with_rogue(1);
    let change = change(&rogue);
    let sent = rogue.group.self_update(&rogue.provider, &rogue.signer, change).unwrap();
    refuses(&mut members, 0, &bytes(sent.into_commit()), Error::ChangedMember);
}

#[test]
fn a_commit_that_changes_the_senders_name() {
    change_own_entry(|rogue| {
        LeafNodeParameters::builder()
            .with_credential_with_key(CredentialWithKey {
                credential: common::identity().credential(),
                signature_key: rogue.signer.public().into(),
            })
            .build()
    });
}

#[test]
fn a_commit_that_changes_what_the_sender_supports() {
    change_own_entry(|_| {
        let (extra, basic) = (ExtensionType::Unknown(0xff00), CredentialType::Basic);
        let more =
            Capabilities::new(None, Some(&[CIPHERSUITE]), Some(&[extra]), None, Some(&[basic]));
        LeafNodeParameters::builder().with_capabilities(more).build()
    });
}

#[test]
fn a_commit_from_outside_the_group() {
    let (server, mut members, rogue) = call_with_rogue(1);
    let info = rogue.group.export_group_info(rogue.provider.crypto(), &rogue.signer, true).unwrap();
    let MlsMessageBodyIn::GroupInfo(info) = read(&bytes(info), MAX_MESSAGE).unwrap() else {
        panic!("not group information");
    };
    let provider = OpenMlsRustCrypto::default();
    let signer = SignatureKeyPair::new(SignatureScheme::ED25519).unwrap();
    let me = CredentialWithKey {
        credential: common::identity().credential(),
        signature_key: signer.public().into(),
    };
    let (_, sent) = MlsGroup::external_commit_builder()
        .with_config(
            MlsGroupJoinConfig::builder()
                .wire_format_policy(PURE_PLAINTEXT_WIRE_FORMAT_POLICY)
                .build(),
        )
        .build_group(&provider, info, me)
        .unwrap()
        .load_psks(provider.storage())
        .unwrap()
        .build(provider.rand(), provider.crypto(), &signer, |_| true)
        .unwrap()
        .finalize(&provider)
        .unwrap();
    refuses(&mut members, 0, &bytes(sent.into_commit()), Error::NotAllowed);
    drop(server);
}

#[test]
fn a_commit_with_a_proposal_that_never_arrived() {
    let (server, mut members) = call_of(3);
    members[1].set_proposals(1, &[server.remove(1, 2)]).unwrap();
    let commit = members[1].commit().unwrap().commit;
    refuses(&mut members, 0, &commit, Error::MissingProposal);
}

#[test]
fn only_broken_rules_mean_that_the_call_is_not_private() {
    for error in [Error::WrongProposals, Error::ChangedMember, Error::NotAllowed] {
        assert!(error.breaks_a_rule());
    }
    for error in [Error::Invalid, Error::MissingProposal, Error::Internal] {
        assert!(!error.breaks_a_rule());
    }
}

#[test]
fn a_damaged_commit() {
    let (_, mut members) = call_of(2);
    let mut commit = members[1].commit().unwrap().commit;
    *commit.last_mut().unwrap() ^= 1;
    refuses(&mut members, 0, &commit, Error::Invalid);
}

#[test]
fn a_commit_with_extra_bytes() {
    let (_, mut members) = call_of(2);
    let mut commit = members[1].commit().unwrap().commit;
    commit.push(0);
    refuses(&mut members, 0, &commit, Error::Invalid);
}

#[test]
fn a_message_that_is_too_large() {
    let (_, mut members) = call_of(2);
    let commit = vec![0; MAX_MESSAGE + 1];
    refuses(&mut members, 0, &commit, Error::TooLarge);
}

#[test]
fn a_proposal_that_changes_the_settings() {
    let (server, mut members) = call_of(2);
    let list = [server.change_settings(1)];
    assert_eq!(members[0].set_proposals(1, &list).unwrap_err(), Error::NotAllowed);
}

#[test]
fn a_proposal_not_signed_by_the_server() {
    let (server, mut members) = call_of(2);
    let stranger = SignatureKeyPair::new(SignatureScheme::ED25519).unwrap();
    let list = [server.add_signed_by(&stranger, 1, &device().key_package().unwrap())];
    assert_eq!(members[0].set_proposals(1, &list).unwrap_err(), Error::Invalid);
}

#[test]
fn a_proposal_from_a_member() {
    let (_, mut members, mut rogue) = call_with_rogue(2);
    let place = LeafNodeIndex::new(1);
    let (sent, _) =
        rogue.group.propose_remove_member(&rogue.provider, &rogue.signer, place).unwrap();
    let list = [bytes(sent)];
    assert_eq!(members[0].set_proposals(2, &list).unwrap_err(), Error::NotAllowed);
}

#[test]
fn the_same_device_twice() {
    let (server, mut members) = call_of(1);
    let twin = device();
    let list = [0, 1].map(|_| server.add(0, &twin.key_package().unwrap()));
    assert_eq!(members[0].set_proposals(0, &list).unwrap_err(), Error::DuplicateMember);
}

#[test]
fn a_second_entry_for_someone_already_there() {
    let (server, mut members) = call_of(2);
    let same_name =
        std::sync::Arc::new(null9_call_keys::Device::new(members[1].own_identity()).unwrap());
    let list = [server.add(1, &same_name.key_package().unwrap())];
    assert_eq!(members[0].set_proposals(1, &list).unwrap_err(), Error::DuplicateMember);
}

/// Adds one person to a call and lets the test change what they are told.
fn join_with(change: impl Fn(&mut null9_call_keys::Call, &mut Welcome)) -> Option<Error> {
    let (mut server, mut members) = {
        let server = Server::new();
        let (first, _) = Group::create(device(), server.call).unwrap();
        (server, vec![first])
    };
    let new = device();
    members[0].set_proposals(0, &[server.add(0, &new.key_package().unwrap())]).unwrap();
    let sent = members[0].commit().unwrap();
    members[0].receive_commit(0, &sent.commit).unwrap();
    let mut welcome = Welcome {
        epoch: 1,
        confirmation_tag: members[0].confirmation_tag().unwrap(),
        message: sent.welcome.unwrap(),
    };
    change(&mut server.call, &mut welcome);
    Group::join(new, server.call, &welcome).err()
}

#[test]
fn a_welcome_into_another_group() {
    assert_eq!(join_with(|_, _| {}), None);
    assert_eq!(join_with(|call, _| call.group_id = Uuid::new_v4()), Some(Error::WrongGroup));
    assert_eq!(join_with(|call, _| call.server_key[0] ^= 1), Some(Error::WrongSettings));
    assert_eq!(join_with(|_, welcome| welcome.epoch = 2), Some(Error::WrongGroup));
    assert_eq!(join_with(|_, w| w.confirmation_tag[5] ^= 1), Some(Error::WrongGroup));
    assert_eq!(join_with(|_, w| w.message.push(0)), Some(Error::Invalid));
}

#[test]
fn a_welcome_for_someone_else() {
    let server = Server::new();
    let (mut first, _) = Group::create(device(), server.call).unwrap();
    let new = device();
    first.set_proposals(0, &[server.add(0, &new.key_package().unwrap())]).unwrap();
    let sent = first.commit().unwrap();
    first.receive_commit(0, &sent.commit).unwrap();
    let welcome = Welcome {
        epoch: 1,
        confirmation_tag: first.confirmation_tag().unwrap(),
        message: sent.welcome.unwrap(),
    };
    let other = device();
    other.key_package().unwrap();
    assert_eq!(Group::join(other, server.call, &welcome).err(), Some(Error::Invalid));
}

#[test]
fn a_key_package_for_another_cipher_suite() {
    let provider = OpenMlsRustCrypto::default();
    let signer = SignatureKeyPair::new(SignatureScheme::ED25519).unwrap();
    let owner = common::identity();
    let refused = |suite| {
        let key = CredentialWithKey {
            credential: owner.credential(),
            signature_key: signer.public().into(),
        };
        let package = KeyPackage::builder().build(suite, &provider, &signer, key).unwrap();
        let package = bytes(package.key_package().clone().into());
        check_key_package(provider.crypto(), owner, &package).err()
    };
    let other = Ciphersuite::MLS_128_DHKEMX25519_CHACHA20POLY1305_SHA256_Ed25519;
    assert_eq!(refused(CIPHERSUITE), None);
    assert_eq!(refused(other), Some(Error::WrongSettings));
}

#[test]
fn a_commit_for_a_later_epoch_ends_the_keys() {
    let (_, mut members) = call_of(2);
    let me = members[1].own_identity();
    let sent = members[0].commit().unwrap();
    assert_eq!(members[1].receive_commit(2, &sent.commit).unwrap(), Outcome::OutOfStep);
    assert_eq!(members[1].media_key(me).unwrap_err(), Error::Stopped);
}

#[test]
fn a_removal_of_nobody() {
    let (server, mut members) = call_of(2);
    let list = [server.remove(1, 7)];
    assert_eq!(members[0].set_proposals(1, &list).unwrap_err(), Error::NotInGroup);
}

#[test]
fn a_refused_list_leaves_nothing_behind() {
    let (server, mut members) = call_of(3);
    let list = [server.remove(1, 2), server.remove(1, 7)];
    members[0].set_proposals(1, &list).unwrap_err();
    let sent = members[0].commit().unwrap();
    assert_eq!(members[1].receive_commit(1, &sent.commit).unwrap(), Outcome::NewEpoch);
    assert_eq!(members[1].members().unwrap().len(), 3);
}

#[test]
fn one_device_key_under_two_names() {
    let provider = OpenMlsRustCrypto::default();
    let signer = SignatureKeyPair::new(SignatureScheme::ED25519).unwrap();
    let (server, mut members) = call_of(1);
    let adds = [0, 1].map(|_| {
        let key = CredentialWithKey {
            credential: common::identity().credential(),
            signature_key: signer.public().into(),
        };
        let package = KeyPackage::builder().build(CIPHERSUITE, &provider, &signer, key).unwrap();
        server.add(0, &bytes(package.key_package().clone().into()))
    });
    assert_eq!(members[0].set_proposals(0, &adds).unwrap_err(), Error::DuplicateMember);
}

#[test]
fn a_name_in_another_spelling() {
    let name = common::identity().to_string();
    assert!(name.parse::<Identity>().is_ok());
    assert_eq!(name.replace('-', "").parse::<Identity>(), Err(Error::Invalid));
}
