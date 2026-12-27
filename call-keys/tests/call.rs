//! Calls that go as they should.

mod common;

use std::sync::Arc;

use common::{Server, call_of, call_with_rogue, change, device};
use null9_call_keys::{Error, Group, Outcome, Welcome};
use openmls::prelude::OpenMlsProvider;

fn assert_same_keys(members: &[Group]) {
    let people = members[0].members().unwrap();
    assert_eq!(people.len(), members.len());
    for member in members {
        assert_eq!(member.epoch().unwrap(), members[0].epoch().unwrap());
        assert_eq!(member.members().unwrap(), people);
        assert_eq!(member.call_code().unwrap(), members[0].call_code().unwrap());
        for person in &people {
            assert_eq!(
                *member.media_key(person.identity).unwrap(),
                *members[0].media_key(person.identity).unwrap()
            );
            assert_eq!(
                *member.share_key(person.identity).unwrap(),
                *members[0].share_key(person.identity).unwrap()
            );
        }
    }
}

#[test]
fn people_who_join_agree_on_keys_members_and_code() {
    let (_, members) = call_of(4);
    assert_same_keys(&members);
}

#[test]
fn every_sender_and_every_epoch_has_its_own_key() {
    let (server, mut members) = call_of(2);
    let [a, b] = [0, 1].map(|n| members[n].own_identity());
    let old = members[0].media_key(a).unwrap();
    let old_share = members[0].share_key(a).unwrap();
    assert_ne!(*old, *members[0].media_key(b).unwrap());
    assert_ne!(*old_share, *members[0].share_key(b).unwrap());
    // Two connections with one key could use a nonce twice.
    assert_ne!(*old_share, *old);

    change(&server, &mut members, vec![], &[]);
    assert_same_keys(&members);
    assert_ne!(*old, *members[0].media_key(a).unwrap());
    assert_ne!(*old_share, *members[0].share_key(a).unwrap());
}

#[test]
fn someone_removed_gets_no_new_keys() {
    let (server, mut members) = call_of(3);
    let removal = vec![server.remove(1, 2)];
    let gone = members[2].own_identity();
    for member in &mut members {
        member.set_proposals(1, &removal).unwrap();
    }
    let sent = members[0].commit().unwrap();
    assert!(sent.welcome.is_none());
    let mut removed = members.pop().unwrap();

    assert_eq!(removed.receive_commit(1, &sent.commit).unwrap(), Outcome::Removed);
    assert!(removed.media_key(gone).is_err());
    assert!(removed.share_key(gone).is_err());
    assert!(removed.call_code().is_err());
    for member in &mut members {
        assert_eq!(member.receive_commit(1, &sent.commit).unwrap(), Outcome::NewEpoch);
        assert!(member.media_key(gone).is_err());
        assert!(member.share_key(gone).is_err());
    }
    assert_same_keys(&members);
}

#[test]
fn a_device_that_crashed_can_replace_its_old_entry() {
    let server = Server::new();
    let (first, _) = Group::create(device(), server.call).unwrap();
    let back = device();
    let mut members = vec![first];
    let add = vec![server.add(0, &back.key_package().unwrap())];
    change(&server, &mut members, add, std::slice::from_ref(&back));
    let mut old = members.pop().unwrap();
    old.stop();

    let swap = vec![server.remove(1, 1), server.add(1, &back.key_package().unwrap())];
    change(&server, &mut members, swap, &[back]);
    drop(old);
    assert_same_keys(&members);
    change(&server, &mut members, vec![], &[]);
    assert_same_keys(&members);
}

#[test]
fn a_device_keeps_its_key_in_the_next_call_and_nothing_else() {
    let server = Server::new();
    let (first, _) = Group::create(device(), server.call).unwrap();
    let mut members = vec![first];
    let before = device();
    let unused = before.key_package().unwrap();
    let after = Arc::new(before.for_call());
    drop(before);

    // Nobody can come in with what the last call left over.
    let mut only = Group::create(device(), server.call).unwrap().0;
    only.set_proposals(0, &[server.add(0, &unused)]).unwrap();
    let sent = only.commit().unwrap();
    only.receive_commit(0, &sent.commit).unwrap();
    let welcome = Welcome {
        epoch: 1,
        confirmation_tag: only.confirmation_tag().unwrap(),
        message: sent.welcome.unwrap(),
    };
    assert_eq!(Group::join(after.clone(), server.call, &welcome).err(), Some(Error::Invalid));

    let add = vec![server.add(0, &after.key_package().unwrap())];
    change(&server, &mut members, add, &[after]);
    assert_same_keys(&members);
    assert_eq!(members[0].members().unwrap()[1], only.members().unwrap()[1]);
}

#[test]
fn the_losing_commit_is_dropped() {
    let (server, mut members) = call_of(3);
    let new = device();
    let add = vec![server.add(1, &new.key_package().unwrap())];
    for member in &mut members {
        member.set_proposals(1, &add).unwrap();
    }
    let winner = members[1].commit().unwrap();
    members[0].commit().unwrap();
    for member in &mut members {
        assert_eq!(member.receive_commit(1, &winner.commit).unwrap(), Outcome::NewEpoch);
    }
    assert_eq!(members[0].members().unwrap().len(), 4);
    assert_eq!(members[0].call_code().unwrap(), members[2].call_code().unwrap());
}

#[test]
fn a_new_list_of_proposals_replaces_the_old_one() {
    let (server, mut members) = call_of(2);
    let [x, y] = [device(), device()];
    let first = server.add(1, &x.key_package().unwrap());
    let second = server.add(1, &y.key_package().unwrap());
    members[0].set_proposals(1, std::slice::from_ref(&first)).unwrap();
    members[0].commit().unwrap();
    change(&server, &mut members, vec![first, second], &[x, y]);
    assert_same_keys(&members);
}

/// After a gap, the server sends the accepted commit again with its proposals.
#[test]
fn someone_can_follow_their_own_commit_when_it_is_sent_again() {
    let (server, mut members) = call_of(3);
    for (epoch, list) in [(1, vec![server.remove(1, 2)]), (2, vec![])] {
        for member in &mut members[..2] {
            member.set_proposals(epoch, &list).unwrap();
        }
        let sent = members[0].commit().unwrap();
        for member in &mut members[..2] {
            member.set_proposals(epoch, &list).unwrap();
            assert_eq!(member.receive_commit(epoch, &sent.commit).unwrap(), Outcome::NewEpoch);
        }
        assert_same_keys(&members[..2]);
    }
}

#[test]
fn commits_are_judged_by_epoch() {
    let (_, mut members) = call_of(2);
    let sent = members[0].commit().unwrap();
    assert_eq!(members[1].receive_commit(1, &sent.commit).unwrap(), Outcome::NewEpoch);
    assert_eq!(members[1].receive_commit(1, &sent.commit).unwrap(), Outcome::AlreadyUsed);
    assert_eq!(members[1].epoch().unwrap(), 2);
}

#[test]
fn a_full_call_fits_the_size_limits() {
    let server = Server::new();
    let (mut first, group_info) = Group::create(device(), server.call).unwrap();
    let new: Vec<_> = (1..100).map(|_| device()).collect();
    let packages: Vec<_> = new.iter().map(|d| d.key_package().unwrap()).collect();
    let adds: Vec<_> = packages.iter().map(|p| server.add(0, p)).collect();
    first.set_proposals(0, &adds).unwrap();
    let sent = first.commit().unwrap();
    println!(
        "group info {}, key package {}, proposal {}, commit {}, welcome {}",
        group_info.len(),
        packages[0].len(),
        adds[0].len(),
        sent.commit.len(),
        sent.welcome.as_ref().unwrap().len()
    );
    assert!(sent.welcome.unwrap().len() <= null9_call_keys::MAX_MESSAGE);
    assert!(sent.commit.len() <= null9_call_keys::MAX_MESSAGE);
}

/// Another app has to get the same keys, so these labels can never change.
#[test]
fn keys_come_from_the_agreed_labels() {
    let (_, members, rogue) = call_with_rogue(1);
    let export = |label, context: &str, length| {
        let crypto = rogue.provider.crypto();
        rogue
            .group
            .export_secret(crypto, label, context.as_bytes(), length)
            .unwrap()
            .as_slice()
            .to_vec()
    };
    let me = members[0].own_identity();
    let key = export("null9 media v1", &me.to_string(), 32);
    assert_eq!(members[0].media_key(me).unwrap().to_vec(), key);
    let key = export("null9 share v1", &me.to_string(), 32);
    assert_eq!(members[0].share_key(me).unwrap().to_vec(), key);

    let code = export("null9 call code v1", "", 30);
    let first = code[..5].iter().fold(0, |number, byte| number * 256 + u64::from(*byte));
    assert_eq!(u64::from(members[0].call_code().unwrap()[0]), first % 100_000);
}
