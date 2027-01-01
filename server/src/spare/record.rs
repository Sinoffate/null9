//! The signed record that says which machine is in charge, and what two machines ask of each
//! other. All of it is JSON Web Tokens with Ed25519, signed with the key that only the machines
//! of one group have.

use base64::{Engine, prelude::BASE64_URL_SAFE_NO_PAD as BASE64};
use ed25519_dalek::{SigningKey, pkcs8::EncodePrivateKey};
use jsonwebtoken::{Algorithm, DecodingKey, EncodingKey, Header, Validation, decode, encode};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use uuid::Uuid;

use crate::error::{Error, Result};

const RECORD: &str = "null9-takeover+jwt";
const HAND_OVER: &str = "null9-hand-over+jwt";
/// Far more than any token here needs.
const LONGEST: usize = 1024;

/// "This machine is in charge since then."
#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
pub struct Record {
    pub group: Uuid,
    /// Goes up by one with each takeover.
    pub term: i64,
    pub machine: i32,
    /// In seconds since 1970.
    pub iat: i64,
}

impl Record {
    /// The one rule that all machines and apps use: the higher term counts, and for the same
    /// term the lower number of a machine.
    pub fn is_higher_than(&self, other: Option<&Self>) -> bool {
        other.is_none_or(|other| {
            (self.term, std::cmp::Reverse(self.machine))
                > (other.term, std::cmp::Reverse(other.machine))
        })
    }
}

/// A spare asks the main to stop, so that nothing is lost.
#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
pub struct HandOver {
    pub group: Uuid,
    pub machine: i32,
    /// From the main, and good for one use. Without it, someone who saw a request could stop
    /// the main again with it.
    pub nonce: Uuid,
}

pub struct Key {
    sign: EncodingKey,
    check: DecodingKey,
    public: [u8; 32],
}

impl Key {
    pub fn new(secret: &[u8; 32]) -> Self {
        let key = SigningKey::from_bytes(secret);
        let public = key.verifying_key().to_bytes();
        let der = key.to_pkcs8_der().expect("every key of this kind can be written");
        let check = DecodingKey::from_ed_components(&BASE64.encode(public));
        Self {
            sign: EncodingKey::from_ed_der(der.as_bytes()),
            check: check.expect("made from a real key"),
            public,
        }
    }

    /// The half that apps keep.
    pub fn public(&self) -> String {
        BASE64.encode(self.public)
    }

    pub fn sign_record(&self, record: &Record) -> Result<String> {
        self.sign(RECORD, record)
    }

    /// `None` for anything that a machine of this group did not sign.
    pub fn read_record(&self, group: Uuid, token: &str) -> Option<Record> {
        let record: Record = self.read(RECORD, token)?;
        (record.group == group && record.term > 0 && record.machine > 0).then_some(record)
    }

    pub fn sign_hand_over(&self, request: &HandOver) -> Result<String> {
        self.sign(HAND_OVER, request)
    }

    pub fn read_hand_over(&self, group: Uuid, token: &str) -> Option<HandOver> {
        let request: HandOver = self.read(HAND_OVER, token)?;
        (request.group == group).then_some(request)
    }

    fn sign(&self, kind: &str, claims: &impl Serialize) -> Result<String> {
        let header = Header { typ: Some(kind.into()), ..Header::new(Algorithm::EdDSA) };
        encode(&header, claims, &self.sign)
            .map_err(|e| Error::Internal(format!("could not sign for the other machines: {e}")))
    }

    fn read<T: DeserializeOwned>(&self, kind: &str, token: &str) -> Option<T> {
        if token.len() > LONGEST {
            return None;
        }
        // These don't run out: a record counts until there is a higher one.
        let mut validation = Validation::new(Algorithm::EdDSA);
        validation.required_spec_claims.clear();
        validation.validate_exp = false;
        let read = decode::<T>(token, &self.check, &validation).ok()?;
        (read.header.typ.as_deref() == Some(kind)).then_some(read.claims)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const GROUP: Uuid = Uuid::from_u128(1);

    fn record(term: i64, machine: i32) -> Record {
        Record { group: GROUP, term, machine, iat: 1_800_000_000 }
    }

    #[test]
    fn the_higher_term_counts_and_then_the_lower_number() {
        let higher =
            |a: (i64, i32), b: (i64, i32)| record(a.0, a.1).is_higher_than(Some(&record(b.0, b.1)));
        assert!(record(1, 2).is_higher_than(None));
        assert!(higher((2, 9), (1, 1)) && !higher((1, 1), (2, 9)));
        assert!(higher((2, 3), (2, 5)) && !higher((2, 5), (2, 3)));
        assert!(!higher((2, 3), (2, 3)));
    }

    #[test]
    fn only_a_record_of_this_group_counts() {
        let key = Key::new(&[1; 32]);
        let token = key.sign_record(&record(3, 2)).unwrap();
        assert_eq!(key.read_record(GROUP, &token), Some(record(3, 2)));
        assert_eq!(key.read_record(Uuid::from_u128(2), &token), None);
        assert_eq!(Key::new(&[2; 32]).read_record(GROUP, &token), None);
        assert_eq!(key.read_record(GROUP, &token.repeat(9)), None);
        for wrong in [record(0, 2), record(-1, 2), record(1, 0)] {
            assert_eq!(key.read_record(GROUP, &key.sign_record(&wrong).unwrap()), None);
        }

        let [header, claims, signature] = *token.split('.').collect::<Vec<_>>() else { panic!() };
        let higher = BASE64.encode(serde_json::to_vec(&record(4, 2)).unwrap());
        let none = BASE64.encode(r#"{"typ":"null9-takeover+jwt","alg":"none"}"#);
        for made_up in [
            format!("{header}.{higher}.{signature}"),
            format!("{none}.{higher}."),
            format!("{none}.{claims}.{signature}"),
            String::new(),
            "a.b.c".into(),
        ] {
            assert_eq!(key.read_record(GROUP, &made_up), None, "{made_up}");
        }
        // The public half is no secret, so it must not work as one.
        let hs256 = Header { typ: Some(RECORD.into()), ..Header::default() };
        let as_secret = EncodingKey::from_secret(&key.public).unwrap();
        let made_up = encode(&hs256, &record(4, 2), &as_secret).unwrap();
        assert_eq!(key.read_record(GROUP, &made_up), None);
    }

    #[test]
    fn one_kind_of_token_never_counts_as_another() {
        let key = Key::new(&[1; 32]);
        let request = HandOver { group: GROUP, machine: 2, nonce: Uuid::from_u128(5) };
        let token = key.sign_hand_over(&request).unwrap();
        assert_eq!(key.read_hand_over(GROUP, &token), Some(request));
        assert_eq!(key.read_record(GROUP, &token), None);
        assert_eq!(key.read_hand_over(GROUP, &key.sign_record(&record(3, 2)).unwrap()), None);
        let everything = serde_json::json!({
            "group": GROUP, "term": 9, "machine": 2, "iat": 1, "nonce": GROUP,
        });
        let token = key.sign(HAND_OVER, &everything).unwrap();
        assert_eq!(key.read_record(GROUP, &token), None);
    }
}
