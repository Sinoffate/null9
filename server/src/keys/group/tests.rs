//! The server's side of a call against real MLS clients.

use std::sync::atomic::{AtomicUsize, Ordering};

use openmls::prelude::{
    AeadType, ApplicationIdExtension, Capabilities, Ciphersuite, CredentialType, CryptoError,
    ExporterSecret, Extension, Extensions, HashType, HpkeCiphertext, HpkeConfig, HpkeKeyPair,
    KemOutput, MlsGroup, MlsGroupCreateConfig, SecretVLBytes,
};
use rand::random;

use super::{clients::*, *};

fn open(group: &Group) -> Vec<Vec<u8>> {
    group.proposals().map(<[u8]>::to_vec).collect()
}

/// Always the same device for the same name.
fn who(name: &str) -> Identity {
    let user = Uuid::from_u128(name.bytes().fold(0, |id, b| id << 8 | u128::from(b)));
    Identity { user, session: user }
}

fn app(name: &str) -> App {
    App::new(&who(name).to_string())
}

/// A call with these people in it, the first of whom made the group.
fn call(names: &[&str]) -> (ServerKey, Uuid, Group, Vec<App>) {
    let (server, id) = (ServerKey::new(random()), Uuid::new_v4());
    let mut apps: Vec<App> = names.iter().map(|name| app(name)).collect();
    let info = apps[0].create(id, server.call(id).settings().unwrap());
    let mut group = Group::start(&server, id, who(names[0]), &info).unwrap();
    if names.len() > 1 {
        for app in &apps[1..] {
            group.propose_add(&server, app.name.parse().unwrap(), &app.package()).unwrap();
        }
        apps[0].take(&open(&group));
        let (commit, welcome) = apps[0].commit(None);
        let checked = group.check(0, &commit, welcome.as_deref(), false).unwrap();
        assert_eq!(checked.sender, who(names[0]));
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
    let members: HashSet<_> = group.members().into_iter().collect();
    assert_eq!((group.epoch(), members), (1, ["ann", "bob", "cy"].map(who).into()));
    for app in &apps {
        assert_eq!(app.tag(), group.confirmation_tag());
    }

    group.propose_remove(&server, who("cy")).unwrap();
    group.propose_remove(&server, who("cy")).unwrap();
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
    group.propose_remove(&server, who("cy")).unwrap();
    assert_eq!(refused(group.check(1, &empty, None, true)), Refusal::Stale);
    apps[2].take(&[]);
    assert_eq!(refused(group.check(1, &apps[2].commit(None).0, None, true)), Refusal::Stale);

    // Nobody can bring in a guest.
    let guest = app("guest");
    apps[0].take(&open(&group));
    let (commit, welcome) = apps[0].commit(Some(&guest.package()));
    assert_eq!(
        refused(group.check(1, &commit, welcome.as_deref(), false)),
        Refusal::Invalid("a proposal that the server did not make")
    );

    // A list that has grown makes an earlier commit useless.
    let early = apps[0].commit(None).0;
    let dee = app("dee");
    group.propose_add(&server, who("dee"), &dee.package()).unwrap();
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
    assert_eq!(checked.sender, who("bob"));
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
    assert_eq!(refused(group.check(1, &longer, None, true)), Refusal::Shared(Error::Invalid));
    let huge = vec![0; MAX_MESSAGE + 1];
    assert_eq!(refused(group.check(1, &huge, None, true)), Refusal::TooLarge);
}

#[test]
fn a_new_group_must_be_exactly_as_asked() {
    let server = ServerKey::new(random());
    let id = Uuid::new_v4();
    let mut ann = app("ann");
    let good = server.call(id).settings().unwrap();
    let info = ann.create(id, good.clone());
    assert!(Group::start(&server, id, who("ann"), &info).is_ok());

    let start = |info: &[u8], id, name| refused(Group::start(&server, id, name, info));
    assert_eq!(start(&info, Uuid::new_v4(), who("ann")), Refusal::Shared(Error::WrongGroup));
    assert_eq!(
        start(&info, id, who("bob")),
        Refusal::Invalid("not alone in the group, or under another name")
    );
    let settings = |key: &ServerKey| key.call(id).settings().unwrap();
    let other = settings(&ServerKey::new(random()));
    let both = [&good, &other].map(|one| one.external_senders().unwrap()[0].clone());
    let two = Extensions::single(Extension::ExternalSenders(both.into())).unwrap();
    for wrong in [Extensions::empty(), other, two] {
        let info = ann.create(Uuid::from_u128(random()), wrong);
        let id = match read(&info, MAX_MESSAGE).unwrap() {
            MlsMessageBodyIn::GroupInfo(i) => Uuid::from_slice(i.group_id().as_slice()).unwrap(),
            _ => panic!(),
        };
        assert_eq!(start(&info, id, who("ann")), Refusal::Shared(Error::WrongSettings));
    }

    // Someone the server never let in.
    let id = Uuid::new_v4();
    ann.create(id, good);
    ann.commit(Some(&app("guest").package()));
    ann.use_own();
    let group = ann.group.as_ref().unwrap();
    let info = group.export_group_info(ann.provider.crypto(), &ann.signer, true).unwrap();
    assert_eq!(start(&bytes(&info), id, who("ann")), Refusal::Invalid("not a new group"));
}

#[test]
fn a_key_package_must_be_the_sessions_own_and_usable() {
    let (server, _, mut group, apps) = call(&["ann", "bob"]);
    let cy = app("cy");
    let mut add = |device: Identity, package: &[u8]| group.propose_add(&server, device, package);
    assert_eq!(refused(add(who("dee"), &cy.package())), Refusal::Shared(Error::NotAllowed));
    assert_eq!(
        refused(add(who("ann"), &apps[0].package())),
        Refusal::Invalid("already in the group")
    );
    assert_eq!(
        refused(add(who("cy"), &cy.package_for(Duration::from_secs(3600)))),
        Refusal::Invalid("a key package that expires too soon")
    );
    assert_eq!(refused(add(who("cy"), &vec![0; MAX_KEY_PACKAGE + 1])), Refusal::TooLarge);
    let marked = cy.build(KeyPackage::builder().mark_as_last_resort());
    assert_eq!(refused(add(who("cy"), &marked)), Refusal::Shared(Error::WrongSettings));
    let other = Ciphersuite::MLS_128_DHKEMX25519_CHACHA20POLY1305_SHA256_Ed25519;
    let basic = &[CredentialType::Basic];
    // For another cipher suite, by an app that knows ours too or does not.
    for known in [&[other][..], &[other, CIPHERSUITE]] {
        let able = Capabilities::new(None, Some(known), None, None, Some(basic));
        let builder = KeyPackage::builder().leaf_node_capabilities(able);
        assert_eq!(
            refused(add(who("cy"), &cy.build_for(other, builder))),
            Refusal::Shared(Error::WrongSettings)
        );
    }
    let mut copy = app("copy");
    copy.signer = SignatureKeyPair::from_raw(
        SignatureScheme::ED25519,
        apps[0].signer.private().to_vec(),
        apps[0].signer.to_public_vec(),
    );
    assert_eq!(
        refused(add(who("copy"), &copy.package())),
        Refusal::Invalid("a key that another device uses")
    );
    add(who("cy"), &cy.package()).unwrap();
    copy.signer = SignatureKeyPair::from_raw(
        SignatureScheme::ED25519,
        cy.signer.private().to_vec(),
        cy.signer.to_public_vec(),
    );
    assert_eq!(
        refused(add(who("copy"), &copy.package())),
        Refusal::Invalid("a key that another device uses")
    );
    // Asking again replaces the first request.
    add(who("cy"), &cy.package()).unwrap();
    assert_eq!(open(&group).len(), 1);

    assert_eq!(
        refused(check_encryption_key(group.provider.crypto(), &[0; 32])),
        Refusal::Invalid("a broken encryption key")
    );
}

#[test]
fn someone_who_leaves_before_getting_in_is_not_added() {
    let (server, _, mut group, mut apps) = call(&["ann", "bob"]);
    let cy = app("cy");
    group.propose_add(&server, who("cy"), &cy.package()).unwrap();
    apps[0].take(&open(&group));
    let (commit, welcome) = apps[0].commit(None);
    group.propose_remove(&server, who("cy")).unwrap();
    assert!(open(&group).is_empty());
    assert!(group.check(1, &commit, welcome.as_deref(), true).is_err());
}

#[test]
fn a_full_call_fits_in_the_limits() {
    let device = |_| Identity { user: Uuid::new_v4(), session: Uuid::new_v4() };
    let devices: Vec<Identity> = (0..DEVICES).map(device).collect();
    let app = |device: Identity| App::new(&device.to_string());
    let (server, id) = (ServerKey::new(random()), Uuid::new_v4());
    let mut ann = app(devices[0]);
    let info = ann.create(id, server.call(id).settings().unwrap());
    let mut group = Group::start(&server, id, devices[0], &info).unwrap();
    for device in &devices[1..] {
        group.propose_add(&server, *device, &app(*device).package()).unwrap();
    }
    let last = app(who("last"));
    assert_eq!(refused(group.propose_add(&server, who("last"), &last.package())), Refusal::Full);
    let known = app(devices[7]);
    group.propose_add(&server, devices[7], &known.package()).unwrap();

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
    let cy = app("cy");
    group.propose_add(&server, who("cy"), &cy.package()).unwrap();
    let saved = group.save().unwrap();
    let mut loaded = Group::load(id, &saved).unwrap();
    assert_eq!(loaded.epoch(), 1);
    assert_eq!(loaded.members(), group.members());
    assert_eq!(loaded.confirmation_tag(), group.confirmation_tag());
    assert!(open(&loaded).is_empty());

    loaded.propose_remove(&server, who("bob")).unwrap();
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

/// Works like any other, but the public half of one of the keys it makes is broken.
struct BreaksKey {
    inner: OpenMlsRustCrypto,
    /// Which one, counted down.
    which: AtomicUsize,
}

type Done<T> = std::result::Result<T, CryptoError>;

#[rustfmt::skip]
impl OpenMlsCrypto for BreaksKey {
    fn derive_hpke_keypair(&self, config: HpkeConfig, ikm: &[u8]) -> Done<HpkeKeyPair> {
        let mut pair = self.inner.crypto().derive_hpke_keypair(config, ikm)?;
        if self.which.fetch_sub(1, Ordering::Relaxed) == 0 {
            pair.public = vec![0; 32];
        }
        Ok(pair)
    }
    fn supports(&self, suite: Ciphersuite) -> Done<()> {
        self.inner.crypto().supports(suite)
    }
    fn supported_ciphersuites(&self) -> Vec<Ciphersuite> {
        self.inner.crypto().supported_ciphersuites()
    }
    fn hkdf_extract(&self, hash: HashType, salt: &[u8], ikm: &[u8]) -> Done<SecretVLBytes> {
        self.inner.crypto().hkdf_extract(hash, salt, ikm)
    }
    fn hmac(&self, hash: HashType, key: &[u8], message: &[u8]) -> Done<SecretVLBytes> {
        self.inner.crypto().hmac(hash, key, message)
    }
    fn hkdf_expand(&self, hash: HashType, prk: &[u8], info: &[u8], len: usize) -> Done<SecretVLBytes> {
        self.inner.crypto().hkdf_expand(hash, prk, info, len)
    }
    fn hash(&self, hash: HashType, data: &[u8]) -> Done<Vec<u8>> {
        self.inner.crypto().hash(hash, data)
    }
    fn aead_encrypt(&self, alg: AeadType, key: &[u8], data: &[u8], nonce: &[u8], aad: &[u8]) -> Done<Vec<u8>> {
        self.inner.crypto().aead_encrypt(alg, key, data, nonce, aad)
    }
    fn aead_decrypt(&self, alg: AeadType, key: &[u8], data: &[u8], nonce: &[u8], aad: &[u8]) -> Done<Vec<u8>> {
        self.inner.crypto().aead_decrypt(alg, key, data, nonce, aad)
    }
    fn signature_key_gen(&self, alg: SignatureScheme) -> Done<(Vec<u8>, Vec<u8>)> {
        self.inner.crypto().signature_key_gen(alg)
    }
    fn verify_signature(&self, alg: SignatureScheme, data: &[u8], key: &[u8], signature: &[u8]) -> Done<()> {
        self.inner.crypto().verify_signature(alg, data, key, signature)
    }
    fn sign(&self, alg: SignatureScheme, data: &[u8], key: &[u8]) -> Done<Vec<u8>> {
        self.inner.crypto().sign(alg, data, key)
    }
    fn hpke_seal(&self, config: HpkeConfig, key: &[u8], info: &[u8], aad: &[u8], text: &[u8]) -> Done<HpkeCiphertext> {
        self.inner.crypto().hpke_seal(config, key, info, aad, text)
    }
    fn hpke_open(&self, config: HpkeConfig, input: &HpkeCiphertext, key: &[u8], info: &[u8], aad: &[u8]) -> Done<Vec<u8>> {
        self.inner.crypto().hpke_open(config, input, key, info, aad)
    }
    fn hpke_setup_sender_and_export(&self, config: HpkeConfig, key: &[u8], info: &[u8], context: &[u8], len: usize) -> Done<(KemOutput, ExporterSecret)> {
        self.inner.crypto().hpke_setup_sender_and_export(config, key, info, context, len)
    }
    fn hpke_setup_receiver_and_export(&self, config: HpkeConfig, enc: &[u8], key: &[u8], info: &[u8], context: &[u8], len: usize) -> Done<ExporterSecret> {
        self.inner.crypto().hpke_setup_receiver_and_export(config, enc, key, info, context, len)
    }
}

#[test]
fn a_commit_cannot_bring_keys_that_nothing_can_be_encrypted_to() {
    let broken = || Refusal::Invalid("a broken encryption key");
    let with = |which: usize| {
        let (_, _, mut group, mut apps) = call(&["ann", "bob", "cy"]);
        let crypto = BreaksKey { inner: OpenMlsRustCrypto::default(), which: which.into() };
        let commit = apps[0].commit_with(&crypto, None).0;
        let checked = group.check(1, &commit, None, true).map_err(|refusal| (0, refusal))?;
        group.accept(checked).map_err(|refusal| (1, refusal))
    };
    // Two keys for places that are shared with the others, and then the sender's own.
    assert_eq!(with(0), Err((1, broken())));
    assert_eq!(with(1), Err((1, broken())));
    assert_eq!(with(2), Err((0, broken())));
    assert_eq!(with(1000), Ok(()));
}

#[test]
fn whoever_makes_the_group_passes_the_same_check_as_everyone_else() {
    let (server, id, ann) = (ServerKey::new(random()), Uuid::new_v4(), app("ann"));
    let start = |extensions: Extensions<LeafNode>| {
        let config = MlsGroupCreateConfig::builder()
            .ciphersuite(CIPHERSUITE)
            .with_leaf_node_extensions(extensions)
            .unwrap()
            .with_group_context_extensions(server.call(id).settings().unwrap())
            .build();
        let group = MlsGroup::new_with_group_id(
            &OpenMlsRustCrypto::default(),
            &ann.signer,
            &config,
            GroupId::from_slice(id.as_bytes()),
            ann.credential(&ann.name),
        )
        .unwrap();
        let info = group.export_group_info(ann.provider.crypto(), &ann.signer, true).unwrap();
        Group::start(&server, id, who("ann"), &bytes(&info)).map(|_| ())
    };
    assert_eq!(start(Extensions::empty()), Ok(()));
    let marked = Extension::ApplicationId(ApplicationIdExtension::new(b"x"));
    let marked = Extensions::single(marked).unwrap();
    assert_eq!(refused(start(marked)), Refusal::Shared(Error::WrongSettings));
}

#[test]
fn only_the_outside_of_a_sealed_message_is_checked() {
    let (_, id, group, mut apps) = call(&["ann", "bob"]);
    let sealed = apps[0].seal(b"$ make");
    assert_eq!(sealed_epoch(id, &sealed, sealed.len()), Ok(group.epoch()));
    assert_eq!(apps[1].open(&sealed).unwrap(), b"$ make");
    assert_eq!(sealed_epoch(id, &sealed, sealed.len() - 1), Err(Refusal::TooLarge));
    assert!(sealed_epoch(Uuid::new_v4(), &sealed, 1000).is_err());
    assert!(sealed_epoch(id, &sealed[..sealed.len() - 1], 1000).is_err());
    let (commit, _) = apps[0].commit(None);
    assert!(sealed_epoch(id, &commit, MAX_MESSAGE).is_err());
}
