//! Plays the Null9 server and several apps, each with a real sealed file.

#![allow(dead_code)] // Each test file uses only some of this.

use std::{
    collections::{HashMap, HashSet},
    path::PathBuf,
};

use null9_call_keys::{
    Call, Device, Identity,
    direct::{Kind, check_commit, check_key_package, check_proposal},
    rules::{MAX_MESSAGE, read},
};
use null9_messages::{
    Content, Entry, EntryKind, Error, Event, Joining, Messages, NewGroup, Next, Offered, Post, What,
};
use openmls::prelude::{
    ExternalProposal, GroupEpoch, GroupId, LeafNodeIndex, MlsMessageBodyIn, OpenMlsProvider,
    ProcessedMessageContent, ProposalStore, ProtocolMessage, PublicGroup, QueuedProposal, Sender,
    SenderExtensionIndex, SignatureScheme,
};
use openmls_basic_credential::SignatureKeyPair;
use openmls_rust_crypto::OpenMlsRustCrypto;
use uuid::Uuid;

pub const ANN: Uuid = Uuid::from_u128(1);
pub const TESS: Uuid = Uuid::from_u128(2);
pub const BO: Uuid = Uuid::from_u128(3);
pub const DAY: i64 = 24 * 60 * 60 * 1000;
/// 30 December 2026.
pub const NOW: i64 = 1_798_617_600_000;

/// One line, as the server keeps it.
pub struct Line {
    pub kind: Kind,
    pub group_id: Uuid,
    pub group: PublicGroup,
    pub entries: Vec<Entry>,
    pub welcomes: HashMap<Identity, (Vec<u8>, Vec<u8>, u64, u64)>,
}

impl Line {
    /// A place for one more entry behind this one.
    pub fn after(entry: &Entry) -> Entry {
        Entry { number: entry.number + 1, nonce: None, ..entry.clone() }
    }
}

/// The server. Honest, unless a test reaches into it.
pub struct Server {
    signer: SignatureKeyPair,
    provider: OpenMlsRustCrypto,
    pub packages: HashMap<Identity, (Vec<Vec<u8>>, Vec<u8>)>,
    pub lines: HashMap<Uuid, Line>,
}

fn protocol(message: MlsMessageBodyIn) -> ProtocolMessage {
    match message {
        MlsMessageBodyIn::PublicMessage(message) => {
            ProtocolMessage::PublicMessage(Box::new(message))
        }
        MlsMessageBodyIn::PrivateMessage(message) => ProtocolMessage::PrivateMessage(message),
        _ => panic!("not a message of a group"),
    }
}

fn open(provider: &OpenMlsRustCrypto, line: &Line) -> Vec<QueuedProposal> {
    let all = line.group.queued_proposals(provider.storage()).unwrap();
    all.into_iter().map(|(_, proposal)| proposal).collect()
}

impl Server {
    pub fn new() -> Self {
        Self {
            signer: SignatureKeyPair::new(SignatureScheme::ED25519).unwrap(),
            provider: OpenMlsRustCrypto::default(),
            packages: HashMap::new(),
            lines: HashMap::new(),
        }
    }

    pub fn key(&self) -> [u8; 32] {
        self.signer.public().try_into().unwrap()
    }

    /// Takes the packages of a device, as `PUT /me/key-packages`.
    pub fn stock(&mut self, app: &mut App) {
        let left = self.packages.get(&app.identity).map_or(0, |(left, _)| left.len());
        let new = app.messages.packages(left as u32, NOW).unwrap();
        let kept = self.packages.entry(app.identity).or_default();
        for package in new.packages.iter().chain(&new.last_resort) {
            check_key_package(self.provider.crypto(), app.identity, package).unwrap();
        }
        kept.0.extend(new.packages);
        if let Some(last) = new.last_resort {
            kept.1 = last;
        }
        app.messages.packages_kept().unwrap();
    }

    /// Hands out one package of a device, and never the same one twice while others are left.
    pub fn offer(&mut self, device: Identity) -> Offered {
        let (once, last) = self.packages.get_mut(&device).unwrap();
        Offered { identity: device, key_package: once.pop().unwrap_or_else(|| last.clone()) }
    }

    /// Takes a new group, and returns the id of its conversation.
    pub fn create(&mut self, by: Identity, kind: Kind, new: &NewGroup) -> Uuid {
        let id = Uuid::new_v4();
        self.put_group(id, by, kind, new, 0);
        id
    }

    pub fn put_group(&mut self, id: Uuid, by: Identity, kind: Kind, new: &NewGroup, before: u64) {
        let MlsMessageBodyIn::GroupInfo(info) = read(&new.group_info, MAX_MESSAGE).unwrap() else {
            panic!("not group information")
        };
        let call = Call { group_id: new.group_id, server_key: self.key() };
        call.check_group(info.group_context()).unwrap();
        let tree = info.extensions().ratchet_tree().unwrap().ratchet_tree().clone();
        let (crypto, storage) = (self.provider.crypto(), self.provider.storage());
        let (group, _) =
            PublicGroup::from_external(crypto, storage, tree, info, ProposalStore::new()).unwrap();
        let old = self.lines.remove(&id).map(|line| line.entries);
        let mut entries = old.unwrap_or_default();
        entries.retain(|entry| entry.number <= before);
        let welcomes = HashMap::new();
        let line = Line { kind, group_id: new.group_id, group, entries, welcomes };
        self.lines.insert(id, line);
        if let Some(commit) = &new.commit {
            let welcome = new.welcome.clone();
            let what = What::Commit { commit: commit.clone(), welcome, taken_out: vec![] };
            let post = Post { nonce: new.nonce, group_id: new.group_id, epoch: 0, what };
            self.post_after(id, by, &post, before).unwrap();
        }
    }

    pub fn post(&mut self, id: Uuid, by: Identity, post: &Post) -> Option<u64> {
        let last = self.lines[&id].entries.last().map_or(0, |entry| entry.number);
        self.post_after(id, by, post, last)
    }

    /// Takes something for the line, or `None` for `stale`.
    fn post_after(&mut self, id: Uuid, by: Identity, post: &Post, last: u64) -> Option<u64> {
        let line = self.lines.get_mut(&id).unwrap();
        let done = |entry: &&Entry| entry.nonce == Some(post.nonce) && entry.from == Some(by);
        if let Some(entry) = line.entries.iter().find(done) {
            return Some(entry.number);
        }
        let epoch = line.group.group_context().epoch().as_u64();
        if post.group_id != line.group_id || post.epoch != epoch {
            return None;
        }
        let number = last + 1;
        let (kind, data) = match &post.what {
            What::Message { message, .. } => {
                if !open(&self.provider, line).is_empty() {
                    return None;
                }
                (EntryKind::Message, message)
            }
            What::Commit { commit, welcome, .. } => {
                let message = line
                    .group
                    .process_message(
                        self.provider.crypto(),
                        protocol(read(commit, MAX_MESSAGE).unwrap()),
                    )
                    .unwrap();
                let &Sender::Member(maker) = message.sender() else { panic!("from outside") };
                let ProcessedMessageContent::StagedCommitMessage(staged) = message.into_content()
                else {
                    panic!("not a commit")
                };
                let open = open(&self.provider, line);
                let changes =
                    check_commit(line.kind, &line.group, open.iter(), maker, &staged).unwrap();
                line.group.merge_commit(self.provider.storage(), *staged).unwrap();
                let tag = tls(line.group.confirmation_tag());
                for new in changes.added {
                    let welcome = welcome.clone().unwrap();
                    let kept = (welcome, tag.clone(), epoch + 1, number);
                    line.welcomes.insert(new.person.identity, kept);
                }
                (EntryKind::Commit, commit)
            }
            What::Leave { proposal } => {
                Self::queue(&self.provider, line, proposal);
                (EntryKind::Proposal, proposal)
            }
        };
        line.entries.push(Entry {
            number,
            kind,
            group_id: post.group_id,
            epoch,
            from: Some(by),
            nonce: Some(post.nonce),
            sent_at: NOW,
            data: data.clone(),
        });
        Some(number)
    }

    fn queue(provider: &OpenMlsRustCrypto, line: &mut Line, proposal: &[u8]) {
        let message = protocol(read(proposal, MAX_MESSAGE).unwrap());
        let message = line.group.process_message(provider.crypto(), message).unwrap();
        let (proposal, _) = check_proposal(message, open(provider, line).iter()).unwrap();
        line.group.add_proposal(provider.storage(), proposal).unwrap();
    }

    /// Proposes to remove a device, because its sign-in ended or it asked to be put back.
    pub fn remove(&mut self, id: Uuid, device: Identity) {
        let line = self.lines.get_mut(&id).unwrap();
        let place = line
            .group
            .members()
            .find(|member| member.credential == device.credential())
            .map(|member| member.index)
            .unwrap();
        let epoch = line.group.group_context().epoch();
        let made = self.propose(id, place, epoch);
        let line = self.lines.get_mut(&id).unwrap();
        Self::queue(&self.provider, line, &made);
        let number = line.entries.last().unwrap().number + 1;
        line.entries.push(Entry {
            number,
            kind: EntryKind::Proposal,
            group_id: line.group_id,
            epoch: epoch.as_u64(),
            from: None,
            nonce: None,
            sent_at: NOW,
            data: made,
        });
    }

    fn propose(&self, id: Uuid, place: LeafNodeIndex, epoch: GroupEpoch) -> Vec<u8> {
        ExternalProposal::new_remove::<OpenMlsRustCrypto>(
            place,
            GroupId::from_slice(self.lines[&id].group_id.as_bytes()),
            epoch,
            &self.signer,
            SenderExtensionIndex::new(0),
        )
        .unwrap()
        .to_bytes()
        .unwrap()
    }

    pub fn members(&self, id: Uuid) -> HashSet<Identity> {
        let members = self.lines[&id].group.members();
        members.map(|member| Identity::from_credential(&member.credential).unwrap()).collect()
    }

    pub fn last(&self, id: Uuid) -> u64 {
        self.lines[&id].entries.last().map_or(0, |entry| entry.number)
    }
}

fn tls(value: &impl openmls::prelude::tls_codec::Serialize) -> Vec<u8> {
    value.tls_serialize_detached().unwrap()
}

/// An app on one device.
pub struct App {
    pub messages: Messages,
    pub identity: Identity,
    pub device_key: Vec<u8>,
    pub path: PathBuf,
    pub saved: Vec<u8>,
    pub events: Vec<Event>,
    pub now: i64,
}

pub const FILE_KEY: [u8; 32] = [7; 32];

impl App {
    pub fn new(user: Uuid) -> Self {
        let identity = Identity { user, session: Uuid::new_v4() };
        let device = Device::new(identity).unwrap();
        let saved = device.save().unwrap().to_vec();
        let folder = PathBuf::from(env!("CARGO_TARGET_TMPDIR"));
        let path = folder.join(format!("{}.db", identity.session));
        let messages = Messages::open(&path, &FILE_KEY, identity, &saved).unwrap();
        let device_key = messages.device_key();
        Self { messages, identity, device_key, path, saved, events: vec![], now: NOW }
    }

    /// The program ends without any warning and starts again.
    pub fn restart(self) -> Self {
        let Self { messages, identity, device_key, path, saved, events, now } = self;
        drop(messages);
        let messages = Messages::open(&path, &FILE_KEY, identity, &saved).unwrap();
        Self { messages, identity, device_key, path, saved, events, now }
    }

    /// Reads everything new in a conversation, and joins it first if there is a welcome.
    pub fn read(&mut self, server: &Server, id: Uuid) -> Result<(), Error> {
        let line = &server.lines[&id];
        let number = self.messages.number(id)?;
        if let Some((message, tag, epoch, at)) = line.welcomes.get(&self.identity)
            && number.is_none_or(|number| *at > number)
        {
            let call = Call { group_id: line.group_id, server_key: server.key() };
            let (epoch, confirmation_tag, number) = (*epoch, tag.clone(), *at);
            let message = message.clone();
            let joining = Joining { call, epoch, confirmation_tag, message, number };
            self.messages.join(id, line.kind, &joining, self.now)?;
        }
        let number = self.messages.number(id)?.unwrap_or(0);
        let new: Vec<_> =
            line.entries.iter().filter(|entry| entry.number > number).cloned().collect();
        self.events.extend(self.messages.receive(id, &new, self.now)?);
        // Fails if it stopped before the end, which `next` says too.
        let _ = self.messages.caught_up(id, server.last(id));
        Ok(())
    }

    /// Reads and sends until there is nothing more to do, and says why it stopped.
    pub fn run(&mut self, server: &mut Server, id: Uuid) -> Next {
        for _ in 0..50 {
            self.read(server, id).unwrap();
            let next = self.messages.next(id, self.now, false).unwrap();
            let Next::Post(post) = next else { return next };
            match server.post(id, self.identity, &post) {
                Some(number) => self.messages.accepted(id, post.nonce, number, NOW).unwrap(),
                None => self.messages.stale(id).unwrap(),
            }
        }
        panic!("never done")
    }

    pub fn say(&mut self, server: &mut Server, id: Uuid, text: &str) -> Next {
        self.messages.write(id, &Content::text(text), self.now).unwrap();
        self.run(server, id)
    }

    /// The texts that came from others, in order.
    pub fn heard(&self) -> Vec<String> {
        let text = |event: &Event| match event {
            Event::Message { content: Some(Content::Text(text)), .. } => text.body.clone(),
            _ => None,
        };
        self.events.iter().filter_map(text).collect()
    }

    pub fn add(
        &mut self,
        server: &mut Server,
        id: Uuid,
        devices: &[Identity],
    ) -> Result<(), Error> {
        let offered: Vec<_> = devices.iter().map(|device| server.offer(*device)).collect();
        self.messages.add(id, &offered)?;
        Ok(())
    }
}

/// Someone with devices that vouch for each other, and their own conversation.
pub fn person(server: &mut Server, user: Uuid, count: usize) -> (Uuid, Vec<App>) {
    let mut first = App::new(user);
    server.stock(&mut first);
    let new = first.messages.start(Kind::Own(user), &[], server.key()).unwrap();
    let own = server.create(first.identity, Kind::Own(user), &new);
    first.messages.started(new.nonce, own, new.group_id, 0, NOW).unwrap();
    first.run(server, own);
    let mut apps = vec![first];
    for _ in 1..count {
        let mut next = App::new(user);
        server.stock(&mut next);
        approve(server, own, &mut apps[0], &mut next);
        apps.push(next);
        for app in &mut apps {
            app.run(server, own);
        }
    }
    (own, apps)
}

/// `old` lets `new` into the own group, and their person compares the codes on both.
pub fn approve(server: &mut Server, own: Uuid, old: &mut App, new: &mut App) {
    old.read(server, own).unwrap();
    old.add(server, own, &[new.identity]).unwrap();
    old.run(server, own);
    new.run(server, own);
    let there = old.messages.code(own, new.identity).unwrap();
    let here = new.messages.code(own, old.identity).unwrap();
    assert_eq!(there, here);
    old.messages.compared(own, new.identity, &new.device_key).unwrap();
    new.messages.compared(own, old.identity, &old.device_key).unwrap();
    old.messages.approve(own, new.identity, NOW).unwrap();
    old.run(server, own);
    new.run(server, own);
}

/// The first app starts a conversation with all the devices of everyone else.
pub fn talk(server: &mut Server, kind: Kind, by: &mut App, others: &[&App]) -> Uuid {
    let offered: Vec<_> = others.iter().map(|app| server.offer(app.identity)).collect();
    let new = by.messages.start(kind, &offered, server.key()).unwrap();
    let id = server.create(by.identity, kind, &new);
    by.messages.started(new.nonce, id, new.group_id, 0, NOW).unwrap();
    by.run(server, id);
    id
}

pub const PAIR: Kind = Kind::Pair(ANN, TESS);
