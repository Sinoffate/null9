//! An MLS group of one sharer and its viewers, with the cipher suite of the calls.
use openmls::prelude::{tls_codec::*, *};
use openmls_basic_credential::SignatureKeyPair;
use openmls_rust_crypto::OpenMlsRustCrypto;

const SUITE: Ciphersuite = Ciphersuite::MLS_128_DHKEMX25519_AES128GCM_SHA256_Ed25519;

pub struct Member { pub group: MlsGroup, pub provider: OpenMlsRustCrypto, pub signer: SignatureKeyPair }

fn someone(name: &str) -> (OpenMlsRustCrypto, SignatureKeyPair, CredentialWithKey) {
    let provider = OpenMlsRustCrypto::default();
    let signer = SignatureKeyPair::new(SignatureScheme::ED25519).unwrap();
    let credential = CredentialWithKey {
        credential: BasicCredential::new(name.into()).into(),
        signature_key: signer.public().into(),
    };
    (provider, signer, credential)
}

impl Member {
    pub fn create() -> Self {
        let (provider, signer, credential) = someone("sharer");
        let config = MlsGroupCreateConfig::builder().ciphersuite(SUITE).use_ratchet_tree_extension(true)
            .wire_format_policy(PURE_PLAINTEXT_WIRE_FORMAT_POLICY).build();
        let group = MlsGroup::new(&provider, &signer, &config, credential).unwrap();
        Self { group, provider, signer }
    }

    /// Adds viewers in one commit, which it returns too.
    pub fn add(&mut self, count: usize, past_epochs: usize) -> (Vec<Member>, Vec<u8>) {
        let people: Vec<_> = (0..count).map(|i| someone(&format!("viewer {i}"))).collect();
        let packages: Vec<_> = people.iter().map(|(p, s, c)| {
            KeyPackage::builder().build(SUITE, p, s, c.clone()).unwrap().key_package().clone()
        }).collect();
        let (commit, welcome, _) = self.group.add_members(&self.provider, &self.signer, &packages).unwrap();
        self.group.merge_pending_commit(&self.provider).unwrap();
        let welcome = welcome.tls_serialize_detached().unwrap();
        let config = MlsGroupJoinConfig::builder().use_ratchet_tree_extension(true).max_past_epochs(past_epochs)
            .wire_format_policy(PURE_PLAINTEXT_WIRE_FORMAT_POLICY).build();
        let viewers = people.into_iter().map(|(provider, signer, _)| {
            let MlsMessageBodyIn::Welcome(w) = MlsMessageIn::tls_deserialize_exact(&welcome).unwrap().extract() else { panic!() };
            let group = StagedWelcome::new_from_welcome(&provider, &config, w, None).unwrap().into_group(&provider).unwrap();
            Member { group, provider, signer }
        }).collect();
        (viewers, commit.tls_serialize_detached().unwrap())
    }

    pub fn seal(&mut self, text: &[u8]) -> Vec<u8> {
        self.group.set_aad(b"null9 terminal v1".to_vec());
        self.group.create_message(&self.provider, &self.signer, text).unwrap().tls_serialize_detached().unwrap()
    }

    pub fn open(&mut self, message: &[u8]) -> Result<Option<Vec<u8>>, String> {
        let message = MlsMessageIn::tls_deserialize_exact(message).map_err(|e| e.to_string())?
            .try_into_protocol_message().map_err(|e| e.to_string())?;
        let done = self.group.process_message(&self.provider, message).map_err(|e| format!("{e:?}"))?;
        if done.aad() != b"null9 terminal v1" && matches!(done.content(), ProcessedMessageContent::ApplicationMessage(_)) {
            return Err("other use".into());
        }
        match done.into_content() {
            ProcessedMessageContent::ApplicationMessage(m) => Ok(Some(m.into_bytes())),
            ProcessedMessageContent::StagedCommitMessage(c) => {
                self.group.merge_staged_commit(&self.provider, *c).map_err(|e| format!("{e:?}"))?;
                Ok(None)
            }
            _ => Err("unexpected".into()),
        }
    }
}
