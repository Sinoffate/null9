//! The server's side of a call against real MLS clients.

use openmls::prelude::{
    CredentialWithKey, KeyPackageBuilder, Lifetime, MlsGroup, MlsGroupCreateConfig,
    MlsGroupJoinConfig, PURE_PLAINTEXT_WIRE_FORMAT_POLICY, StagedWelcome,
};
use rand::random;

use super::*;

struct App {
    name: String,
    provider: OpenMlsRustCrypto,
    signer: SignatureKeyPair,
    group: Option<MlsGroup>,
}

type Commit = (Vec<u8>, Option<Vec<u8>>);

fn bytes(message: &MlsMessageOut) -> Vec<u8> {
    message.tls_serialize_detached().unwrap()
}

fn protocol(message: &[u8]) -> ProtocolMessage {
    match read(message, MESSAGE_BYTES).unwrap() {
        MlsMessageBodyIn::PublicMessage(message) => ProtocolMessage::PublicMessage(message.into()),
        _ => panic!("not a plain message"),
    }
}

impl App {
    fn new(name: &str) -> Self {
        let signer = SignatureKeyPair::new(SignatureScheme::ED25519).unwrap();
        Self { name: name.into(), provider: OpenMlsRustCrypto::default(), signer, group: None }
    }

    fn credential(&self, name: &str) -> CredentialWithKey {
        CredentialWithKey {
            credential: BasicCredential::new(name.into()).into(),
            signature_key: self.signer.public().into(),
        }
    }

    fn package(&self) -> Vec<u8> {
        self.package_for(Duration::from_secs(80 * 24 * 60 * 60))
    }

    fn package_for(&self, lasts: Duration) -> Vec<u8> {
        let lifetime = Lifetime::new(lasts.as_secs());
        self.build(KeyPackage::builder().key_package_lifetime(lifetime))
    }

    fn build(&self, builder: KeyPackageBuilder) -> Vec<u8> {
        let package = builder
            .build(CIPHERSUITE, &self.provider, &self.signer, self.credential(&self.name))
            .unwrap();
        bytes(&package.key_package().clone().into())
    }

    fn create(&mut self, id: Uuid, settings: Extensions<GroupContext>) -> Vec<u8> {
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

    fn take(&mut self, proposals: &[Vec<u8>]) {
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
    fn commit(&mut self, guest: Option<&[u8]>) -> Commit {
        let guest = guest.map(|guest| match read(guest, KEY_PACKAGE_BYTES).unwrap() {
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
            .build(self.provider.rand(), self.provider.crypto(), &self.signer, |_| true)
            .unwrap()
            .stage_commit(&self.provider)
            .unwrap();
        let (commit, welcome, _) = commit.into_messages();
        (bytes(&commit), welcome.as_ref().map(bytes))
    }

    fn follow(&mut self, commit: &[u8]) {
        let group = self.group.as_mut().unwrap();
        let message = group.process_message(&self.provider, protocol(commit)).unwrap();
        let ProcessedMessageContent::StagedCommitMessage(commit) = message.into_content() else {
            panic!("not a commit");
        };
        group.merge_staged_commit(&self.provider, *commit).unwrap();
    }

    fn use_own(&mut self) {
        self.group.as_mut().unwrap().merge_pending_commit(&self.provider).unwrap();
    }

    fn join(&mut self, welcome: &[u8]) {
        let MlsMessageBodyIn::Welcome(welcome) = read(welcome, MESSAGE_BYTES).unwrap() else {
            panic!("not a welcome");
        };
        let config = MlsGroupJoinConfig::builder()
            .wire_format_policy(PURE_PLAINTEXT_WIRE_FORMAT_POLICY)
            .use_ratchet_tree_extension(true)
            .build();
        let staged =
            StagedWelcome::new_from_welcome(&self.provider, &config, welcome, None).unwrap();
        self.group = Some(staged.into_group(&self.provider).unwrap());
    }

    fn tag(&self) -> Vec<u8> {
        self.group.as_ref().unwrap().confirmation_tag().tls_serialize_detached().unwrap()
    }
}

fn open(group: &Group) -> Vec<Vec<u8>> {
    group.proposals().map(<[u8]>::to_vec).collect()
}

/// A call with these people in it, the first of whom made the group.
fn call(names: &[&str]) -> (ServerKey, Uuid, Group, Vec<App>) {
    let (server, id) = (ServerKey::new(random()), Uuid::new_v4());
    let mut apps: Vec<App> = names.iter().map(|name| App::new(name)).collect();
    let info = apps[0].create(id, settings(&server).unwrap());
    let mut group = Group::start(&server, id, names[0], &info).unwrap();
    if names.len() > 1 {
        for app in &apps[1..] {
            group.propose_add(&server, &app.name, &app.package()).unwrap();
        }
        apps[0].take(&open(&group));
        let (commit, welcome) = apps[0].commit(None);
        let checked = group.check(0, &commit, welcome.as_deref(), false).unwrap();
        assert_eq!(checked.sender, names[0]);
        group.accept(checked).unwrap();
        apps[0].use_own();
        for app in &mut apps[1..] {
            app.join(welcome.as_ref().unwrap());
        }
    }
    (server, id, group, apps)
}

fn refused<T>(result: Result<T>) -> Refusal {
    result.err().expect("should have been refused")
}

#[test]
fn everyone_ends_up_in_the_same_group() {
    let (server, _, mut group, mut apps) = call(&["ann", "bob", "cy"]);
    let mut members = group.members();
    members.sort();
    assert_eq!((group.epoch(), members), (1, vec!["ann".into(), "bob".into(), "cy".into()]));
    for app in &apps {
        assert_eq!(app.tag(), group.confirmation_tag());
    }

    group.propose_remove(&server, "cy").unwrap();
    group.propose_remove(&server, "cy").unwrap();
    assert_eq!(open(&group).len(), 1);
    let removal = open(&group);
    apps[1].take(&removal);
    let (commit, welcome) = apps[1].commit(None);
    assert!(welcome.is_none());
    let checked = group.check(1, &commit, None, false).unwrap();
    group.accept(checked).unwrap();
    apps[1].use_own();
    apps[0].take(&removal);
    apps[0].follow(&commit);
    assert_eq!(apps[0].tag(), group.confirmation_tag());
    assert_eq!((group.epoch(), group.members().len()), (2, 2));
    assert_eq!(apps[1].tag(), group.confirmation_tag());
}

#[test]
fn a_commit_must_do_exactly_what_the_server_asked() {
    let (server, _, mut group, mut apps) = call(&["ann", "bob", "cy"]);
    assert_eq!(
        refused(group.check(1, &apps[0].commit(None).0, None, false)),
        Refusal::Invalid("a commit with nothing to do")
    );

    // Someone being removed cannot dodge it, not even with the hourly key change.
    let empty = apps[0].commit(None).0;
    group.propose_remove(&server, "cy").unwrap();
    assert_eq!(refused(group.check(1, &empty, None, true)), Refusal::Stale);
    apps[2].take(&[]);
    assert_eq!(refused(group.check(1, &apps[2].commit(None).0, None, true)), Refusal::Stale);

    // Nobody can bring in a guest.
    let guest = App::new("guest");
    apps[0].take(&open(&group));
    let (commit, welcome) = apps[0].commit(Some(&guest.package()));
    assert_eq!(
        refused(group.check(1, &commit, welcome.as_deref(), false)),
        Refusal::Invalid("a proposal that the server did not make")
    );

    // A list that has grown makes an earlier commit useless.
    let early = apps[0].commit(None).0;
    let dee = App::new("dee");
    group.propose_add(&server, "dee", &dee.package()).unwrap();
    assert_eq!(refused(group.check(1, &early, None, false)), Refusal::Stale);

    apps[0].take(&open(&group));
    let (commit, welcome) = apps[0].commit(None);
    assert_eq!(refused(group.check(0, &commit, welcome.as_deref(), false)), Refusal::Stale);
    assert_eq!(
        refused(group.check(1, &commit, None, false)),
        Refusal::Invalid("no welcome for a new device")
    );
    let (_, _, _, mut others) = call(&["eve"]);
    let (_, elsewhere) = others[0].commit(Some(&guest.package()));
    assert_eq!(
        refused(group.check(1, &commit, elsewhere.as_deref(), false)),
        Refusal::Invalid("a welcome for other devices than those added")
    );
    let checked = group.check(1, &commit, welcome.as_deref(), false).unwrap();
    group.accept(checked).unwrap();
    assert_eq!(refused(group.check(1, &commit, welcome.as_deref(), false)), Refusal::Stale);
}

#[test]
fn the_hourly_key_change_needs_no_proposals() {
    let (_, _, mut group, mut apps) = call(&["ann", "bob"]);
    let commit = apps[1].commit(None).0;
    let checked = group.check(1, &commit, None, true).unwrap();
    assert_eq!(checked.sender, "bob");
    group.accept(checked).unwrap();
    apps[1].use_own();
    apps[0].follow(&commit);
    assert_eq!(apps[0].tag(), group.confirmation_tag());
    assert_eq!(apps[1].tag(), group.confirmation_tag());
}

#[test]
fn damaged_and_oversized_messages_are_refused() {
    let (_, _, group, mut apps) = call(&["ann", "bob"]);
    let commit = apps[0].commit(None).0;
    for place in 0..commit.len() {
        let mut damaged = commit.clone();
        damaged[place] ^= 1;
        // Checking the last two parts, the confirmation and membership tags, takes the
        // members' secrets. They report a broken one themselves.
        if place < commit.len() - 66 {
            assert!(group.check(1, &damaged, None, true).is_err(), "byte {place}");
        }
    }
    let longer = [&commit[..], &[0]].concat();
    assert_eq!(
        refused(group.check(1, &longer, None, true)),
        Refusal::Invalid("not an MLS message")
    );
    let huge = vec![0; MESSAGE_BYTES + 1];
    assert_eq!(refused(group.check(1, &huge, None, true)), Refusal::TooLarge);
}

#[test]
fn a_new_group_must_be_exactly_as_asked() {
    let server = ServerKey::new(random());
    let id = Uuid::new_v4();
    let mut ann = App::new("ann");
    let good = settings(&server).unwrap();
    let info = ann.create(id, good.clone());
    assert!(Group::start(&server, id, "ann", &info).is_ok());

    let start = |info: &[u8], id, name| refused(Group::start(&server, id, name, info));
    assert_eq!(start(&info, Uuid::new_v4(), "ann"), Refusal::Invalid("another group id"));
    assert_eq!(
        start(&info, id, "bob"),
        Refusal::Invalid("not alone in the group, or under another name")
    );
    let other = settings(&ServerKey::new(random())).unwrap();
    let two = Extensions::single(Extension::ExternalSenders(vec![
        server.sender(),
        ServerKey::new(random()).sender(),
    ]))
    .unwrap();
    for wrong in [Extensions::empty(), other, two] {
        let info = ann.create(Uuid::from_u128(random()), wrong);
        let id = match read(&info, MESSAGE_BYTES).unwrap() {
            MlsMessageBodyIn::GroupInfo(i) => Uuid::from_slice(i.group_id().as_slice()).unwrap(),
            _ => panic!(),
        };
        assert_eq!(start(&info, id, "ann"), Refusal::Invalid("other group settings"));
    }

    // Someone the server never let in.
    let id = Uuid::new_v4();
    ann.create(id, good);
    ann.commit(Some(&App::new("guest").package()));
    ann.use_own();
    let group = ann.group.as_ref().unwrap();
    let info = group.export_group_info(ann.provider.crypto(), &ann.signer, true).unwrap();
    assert_eq!(
        start(&bytes(&info), id, "ann"),
        Refusal::Invalid("another cipher suite, or not a new group")
    );
}

#[test]
fn a_key_package_must_be_the_sessions_own_and_usable() {
    let (server, _, mut group, apps) = call(&["ann", "bob"]);
    let cy = App::new("cy");
    let mut add = |name: &str, package: &[u8]| group.propose_add(&server, name, package);
    assert_eq!(
        refused(add("dee", &cy.package())),
        Refusal::Invalid("another name than the session's")
    );
    assert_eq!(refused(add("ann", &apps[0].package())), Refusal::Invalid("already in the group"));
    assert_eq!(
        refused(add("cy", &cy.package_for(Duration::from_secs(3600)))),
        Refusal::Invalid("a key package that expires too soon")
    );
    assert_eq!(refused(add("cy", &vec![0; KEY_PACKAGE_BYTES + 1])), Refusal::TooLarge);
    let marked = cy.build(KeyPackage::builder().mark_as_last_resort());
    assert_eq!(
        refused(add("cy", &marked)),
        Refusal::Invalid("extensions that the design does not use")
    );
    let mut copy = App::new("copy");
    copy.signer = SignatureKeyPair::from_raw(
        SignatureScheme::ED25519,
        apps[0].signer.private().to_vec(),
        apps[0].signer.to_public_vec(),
    );
    assert_eq!(
        refused(add("copy", &copy.package())),
        Refusal::Invalid("a key that another device uses")
    );
    add("cy", &cy.package()).unwrap();
    copy.signer = SignatureKeyPair::from_raw(
        SignatureScheme::ED25519,
        cy.signer.private().to_vec(),
        cy.signer.to_public_vec(),
    );
    assert_eq!(
        refused(add("copy", &copy.package())),
        Refusal::Invalid("a key that another device uses")
    );
    // Asking again replaces the first request.
    add("cy", &cy.package()).unwrap();
    assert_eq!(open(&group).len(), 1);

    assert_eq!(
        refused(group.check_encryption_key(&[0; 32])),
        Refusal::Invalid("a broken encryption key")
    );
}

#[test]
fn someone_who_leaves_before_getting_in_is_not_added() {
    let (server, _, mut group, mut apps) = call(&["ann", "bob"]);
    let cy = App::new("cy");
    group.propose_add(&server, "cy", &cy.package()).unwrap();
    apps[0].take(&open(&group));
    let (commit, welcome) = apps[0].commit(None);
    group.propose_remove(&server, "cy").unwrap();
    assert!(open(&group).is_empty());
    assert!(group.check(1, &commit, welcome.as_deref(), true).is_err());
}

#[test]
fn a_full_call_fits_in_the_limits() {
    let name = |_| format!("{}:{}", Uuid::new_v4(), Uuid::new_v4());
    let names: Vec<String> = (0..DEVICES).map(name).collect();
    let (server, id) = (ServerKey::new(random()), Uuid::new_v4());
    let mut ann = App::new(&names[0]);
    let info = ann.create(id, settings(&server).unwrap());
    let mut group = Group::start(&server, id, &names[0], &info).unwrap();
    for name in &names[1..] {
        group.propose_add(&server, name, &App::new(name).package()).unwrap();
    }
    let last = App::new("last");
    assert_eq!(refused(group.propose_add(&server, "last", &last.package())), Refusal::Full);
    let known = App::new(&names[7]);
    group.propose_add(&server, &names[7], &known.package()).unwrap();

    ann.take(&open(&group));
    let (commit, welcome) = ann.commit(None);
    let welcome = welcome.unwrap();
    // About 350 bytes for a key package, 44 KB for this list and 40 KB for the welcome.
    let list: usize = group.proposals().map(<[u8]>::len).sum();
    assert!(list < 60_000 && welcome.len() < 50_000, "{list}, {}", welcome.len());
    let checked = group.check(0, &commit, Some(&welcome), false).unwrap();
    group.accept(checked).unwrap();
    ann.use_own();
    let commit = ann.commit(None).0;
    assert!(group.check(1, &commit, None, true).is_ok());
    assert_eq!(group.members().len(), DEVICES);
}

#[test]
fn a_saved_group_carries_on() {
    let (server, id, mut group, mut apps) = call(&["ann", "bob"]);
    let cy = App::new("cy");
    group.propose_add(&server, "cy", &cy.package()).unwrap();
    let saved = group.save().unwrap();
    let mut loaded = Group::load(id, &saved).unwrap();
    assert_eq!(loaded.epoch(), 1);
    assert_eq!(loaded.members(), group.members());
    assert_eq!(loaded.confirmation_tag(), group.confirmation_tag());
    assert!(open(&loaded).is_empty());

    loaded.propose_remove(&server, "bob").unwrap();
    apps[0].take(&open(&loaded));
    let commit = apps[0].commit(None).0;
    let checked = loaded.check(1, &commit, None, false).unwrap();
    loaded.accept(checked).unwrap();
    apps[0].use_own();
    assert_eq!(apps[0].tag(), loaded.confirmation_tag());

    assert!(Group::load(Uuid::new_v4(), &saved).is_none());
    assert!(Group::load(id, &saved[..saved.len() - 1]).is_none());
    assert!(Group::load(id, b"").is_none());
}
