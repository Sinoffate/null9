//! Calls that go as they should.

mod common;

use common::{Server, call_of, change, device};
use null9_call_keys::{Group, Outcome};

fn assert_same_keys(members: &[Group]) {
    let people = members[0].members().unwrap();
    assert_eq!(people.len(), members.len());
    for member in members {
        assert_eq!(member.epoch(), members[0].epoch());
        assert_eq!(member.members().unwrap(), people);
        assert_eq!(member.call_code().unwrap(), members[0].call_code().unwrap());
        for person in &people {
            assert_eq!(
                *member.media_key(person.identity).unwrap(),
                *members[0].media_key(person.identity).unwrap()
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
    assert_ne!(*old, *members[0].media_key(b).unwrap());

    change(&server, &mut members, vec![], &[]);
    assert_same_keys(&members);
    assert_ne!(*old, *members[0].media_key(a).unwrap());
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
    assert!(removed.call_code().is_err());
    for member in &mut members {
        assert_eq!(member.receive_commit(1, &sent.commit).unwrap(), Outcome::NewEpoch);
        assert!(member.media_key(gone).is_err());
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

#[test]
fn commits_are_judged_by_epoch() {
    let (_, mut members) = call_of(2);
    let sent = members[0].commit().unwrap();
    assert_eq!(members[1].receive_commit(2, &sent.commit).unwrap(), Outcome::OutOfStep);
    assert_eq!(members[1].receive_commit(1, &sent.commit).unwrap(), Outcome::NewEpoch);
    assert_eq!(members[1].receive_commit(1, &sent.commit).unwrap(), Outcome::AlreadyUsed);
    assert_eq!(members[1].epoch(), 2);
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
