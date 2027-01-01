//! Certificates on smart cards, or on the PIV side of a YubiKey, as the second step at
//! sign-in. The card signs `message`. Its layout is in `docs/server-api.md`, and the reasons
//! are in `docs/decisions/0014`. Changing it needs a security engineer's review.

use std::time::Instant;

use axum::http::StatusCode;
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as BASE64};
use p256::pkcs8::{DecodePublicKey, EncodePublicKey};
use rsa::{pss, signature::Verifier, traits::PublicKeyParts};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    auth::Caller,
    challenges::{Challenges, Purpose, START_AGAIN},
    error::{Error, Result, is_duplicate},
    extract::{Json, Path},
    security_keys,
    two_factor::{self, Change},
};

type State = axum::extract::State<App>;

const MOST_FOR_ONE_ACCOUNT: i64 = 10;
/// No other use of the same card may sign something that starts like this.
const LABEL: &[u8; 27] = b"Null9 certificate check v1\0";
const CHALLENGE_BYTES: usize = 32;

const NOT_SET_UP: Error =
    Error::Unavailable("This server is not set up for certificates. Ask the person who runs it.");

struct Task {
    challenge: [u8; CHALLENGE_BYTES],
    /// Whether the account had a second step then, which was given too.
    was_on: bool,
}

pub struct Certificates {
    /// The server's own name, as apps call it. `None` if it does not know that.
    host: Option<String>,
    challenges: Challenges<Task>,
}

impl Certificates {
    /// Signatures are for `domain`. After a change of it, only new ones count.
    pub fn new(domain: Option<&str>) -> Self {
        let host = domain.and_then(security_keys::host);
        let host = host.map(|host| host.trim_end_matches('.').to_owned());
        let host = host.filter(|host| (1..=253).contains(&host.len()));
        Self { host, challenges: Challenges::default() }
    }

    fn host(&self) -> Result<&str> {
        self.host.as_deref().ok_or(NOT_SET_UP)
    }

    pub fn are_available(&self) -> bool {
        self.host.is_some()
    }

    fn ask(&self, user_id: Uuid, purpose: Purpose, was_on: bool) -> Result<Challenge> {
        let host = self.host()?.to_owned();
        let mut challenge = [0u8; CHALLENGE_BYTES];
        rand::fill(&mut challenge);
        let task = Task { challenge, was_on };
        let challenge_id = self.challenges.add(user_id, purpose, Instant::now(), task);
        let challenge = BASE64.encode(challenge);
        Ok(Challenge { challenge_id, host, account_id: user_id, challenge, keys: Vec::new() })
    }
}

/// What the card signs. Everything in it is what this server knows itself.
fn message(
    purpose: Purpose,
    host: &str,
    user_id: Uuid,
    public_key: &[u8],
    challenge: &[u8; CHALLENGE_BYTES],
) -> Result<Vec<u8>> {
    let purpose = match purpose {
        Purpose::SignIn => 1,
        Purpose::Change(_) => 2,
        Purpose::Add(_) => 3,
        Purpose::Update(_) => 4,
        Purpose::StartOver(_) => 5,
        Purpose::TakeOver => 6,
        Purpose::Delete(_) => 7,
        Purpose::Tie(_) => 8,
        Purpose::GiveServer { .. } => 9,
        Purpose::DeleteServer { .. } => 10,
        Purpose::PickStandIn { .. } => 11,
        Purpose::AcceptStandIn { .. } => 12,
        Purpose::StepIn { .. } => 13,
        Purpose::TakeBack { .. } => 14,
    };
    let length = u16::try_from(host.len()).map_err(|_| NOT_SET_UP)?;
    Ok([
        LABEL.as_slice(),
        &[purpose],
        &length.to_be_bytes(),
        host.as_bytes(),
        user_id.as_bytes(),
        &Sha256::digest(public_key),
        challenge,
    ]
    .concat())
}

/// The kind of key decides the one kind of signature that counts for it.
enum PublicKey {
    P256(p256::ecdsa::VerifyingKey),
    P384(p384::ecdsa::VerifyingKey),
    /// PSS with SHA-256 and a salt of 32 bytes.
    Rsa(pss::VerifyingKey<Sha256>),
}

impl PublicKey {
    /// From a DER `SubjectPublicKeyInfo`. `None` for a kind that is not on the list, and for
    /// anything but the usual way to write a key, so that each has only one form.
    fn read(der: &[u8]) -> Option<Self> {
        if let Some(key) = read_as::<p256::PublicKey>(der) {
            return Some(Self::P256(key.into()));
        }
        if let Some(key) = read_as::<p384::PublicKey>(der) {
            return Some(Self::P384(key.into()));
        }
        let key: rsa::PublicKey = read_as(der)?;
        let is_right = (2048..=4096).contains(&key.n().bit_width());
        is_right.then(|| Self::Rsa(pss::VerifyingKey::new(key)))
    }

    /// For ECDSA, `signature` is `r` and `s` in full length, and never DER.
    fn has_signed(&self, message: &[u8], signature: &[u8]) -> bool {
        match self {
            Self::P256(key) => p256::ecdsa::Signature::from_slice(signature)
                .is_ok_and(|signature| key.verify(message, &signature).is_ok()),
            Self::P384(key) => p384::ecdsa::Signature::from_slice(signature)
                .is_ok_and(|signature| key.verify(message, &signature).is_ok()),
            Self::Rsa(key) => pss::Signature::try_from(signature)
                .is_ok_and(|signature| key.verify(message, &signature).is_ok()),
        }
    }
}

fn read_as<K: DecodePublicKey + EncodePublicKey>(der: &[u8]) -> Option<K> {
    let key = K::from_public_key_der(der).ok()?;
    (key.to_public_key_der().ok()?.as_bytes() == der).then_some(key)
}

/// What the app needs for the message, and which of the account's keys may sign it.
#[derive(Serialize)]
pub struct Challenge {
    challenge_id: Uuid,
    /// Only for the app to compare with the host that it is connected to.
    host: String,
    account_id: Uuid,
    challenge: String,
    keys: Vec<Known>,
}

#[derive(Serialize)]
struct Known {
    id: Uuid,
    /// SHA-256, to find the key on a card.
    public_key_hash: String,
}

#[derive(Deserialize)]
pub struct Answer {
    challenge_id: Uuid,
    certificate_id: Uuid,
    signature: String,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Certificate {
    id: Uuid,
    name: String,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339::option")]
    last_used_at: Option<OffsetDateTime>,
}

pub async fn list(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<Certificate>> {
    let query = "SELECT id, name, created_at, last_used_at FROM certificates
         WHERE user_id = $1 ORDER BY id";
    Ok(sqlx::query_as(query).bind(user_id).fetch_all(db).await?)
}

async fn known(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<Known>> {
    let query = "SELECT id, public_key FROM certificates WHERE user_id = $1 ORDER BY id";
    let keys: Vec<(Uuid, Vec<u8>)> = sqlx::query_as(query).bind(user_id).fetch_all(db).await?;
    let known = |(id, key)| Known { id, public_key_hash: BASE64.encode(Sha256::digest(key)) };
    Ok(keys.into_iter().map(known).collect())
}

/// Asks for one of the account's keys. `None` if it has none that can be used.
pub async fn ask(
    app: &App,
    db: &mut PgConnection,
    user_id: Uuid,
    purpose: Purpose,
) -> Result<Option<Challenge>> {
    if !app.certificates.are_available() {
        return Ok(None);
    }
    let keys = known(db, user_id).await?;
    if keys.is_empty() {
        return Ok(None);
    }
    Ok(Some(Challenge { keys, ..app.certificates.ask(user_id, purpose, true)? }))
}

/// Whether one of the account's keys signed the challenge, for this purpose. Holds once `db`
/// commits. A signature has no counter: that a challenge works once is what stops a copy.
pub async fn check(
    app: &App,
    db: &mut PgConnection,
    user_id: Uuid,
    purpose: Purpose,
    answer: Answer,
) -> Result<bool> {
    // The row stays locked, so a key that is being removed no longer counts.
    let public_key: Option<Vec<u8>> = sqlx::query_scalar(
        "UPDATE certificates SET last_used_at = now() WHERE id = $1 AND user_id = $2
         RETURNING public_key",
    )
    .bind(answer.certificate_id)
    .bind(user_id)
    .fetch_optional(db)
    .await?;
    has_signed(app, user_id, purpose, public_key, answer)
}

/// The same for a spare server, whose database takes no changes.
pub async fn check_on_copy(
    app: &App,
    db: &mut PgConnection,
    user_id: Uuid,
    answer: Answer,
) -> Result<bool> {
    let query = "SELECT public_key FROM certificates WHERE id = $1 AND user_id = $2";
    let public_key: Option<Vec<u8>> = sqlx::query_scalar(query)
        .bind(answer.certificate_id)
        .bind(user_id)
        .fetch_optional(db)
        .await?;
    has_signed(app, user_id, Purpose::TakeOver, public_key, answer)
}

fn has_signed(
    app: &App,
    user_id: Uuid,
    purpose: Purpose,
    public_key: Option<Vec<u8>>,
    answer: Answer,
) -> Result<bool> {
    let host = app.certificates.host()?;
    let challenges = &app.certificates.challenges;
    let task = challenges.take(answer.challenge_id, user_id, purpose, Instant::now());
    let (Some(Task { challenge, .. }), Some(public_key)) = (task, public_key) else {
        return Ok(false);
    };
    let key = PublicKey::read(&public_key)
        .ok_or_else(|| Error::Internal("a stored public key is not valid".into()))?;
    let message = message(purpose, host, user_id, &public_key, &challenge)?;
    let signature = BASE64.decode(answer.signature);
    Ok(signature.is_ok_and(|signature| key.has_signed(&message, &signature)))
}

/// Starts adding a certificate. Takes the password, and the second step if there is one.
pub async fn start(
    app: State,
    caller: Caller,
    Json(body): Json<Change>,
) -> Result<Json<Challenge>> {
    app.certificates.host()?;
    let (mut tx, was_on) = two_factor::with_change_proof(&app, caller, body).await?;
    let keys = known(&mut tx, caller.user_id).await?;
    tx.commit().await?;
    let purpose = Purpose::Add(caller.session_id);
    let challenge = app.certificates.ask(caller.user_id, purpose, was_on)?;
    Ok(Json(Challenge { keys, ..challenge }))
}

#[derive(Deserialize)]
pub struct Confirm {
    challenge_id: Uuid,
    /// Only this part of the certificate. The rest often has the person's real name.
    public_key: String,
    signature: String,
    name: String,
    #[serde(default)]
    sign_out_others: bool,
}

/// Adds the certificate, once its key has signed. The first second step of an account also
/// gives it recovery codes.
pub async fn confirm(
    app: State,
    caller: Caller,
    Json(body): Json<Confirm>,
) -> Result<Json<two_factor::RecoveryCodes>> {
    let host = app.certificates.host()?;
    let name = two_factor::name_of_kind(&body.name)?;
    let public_key = BASE64.decode(body.public_key).unwrap_or_default();
    let key = PublicKey::read(&public_key).ok_or_else(|| {
        let kinds = "ECDSA with P-256 or P-384, and RSA with 2048 to 4096 bits";
        Error::Invalid(format!(
            "That certificate has a kind of key that can't be used. {kinds} can."
        ))
    })?;
    let purpose = Purpose::Add(caller.session_id);
    let challenges = &app.certificates.challenges;
    let task = challenges.take(body.challenge_id, caller.user_id, purpose, Instant::now());
    let Some(Task { challenge, was_on }) = task else { return Err(START_AGAIN) };
    let message = message(purpose, host, caller.user_id, &public_key, &challenge)?;
    let signature = BASE64.decode(body.signature).unwrap_or_default();
    if !key.has_signed(&message, &signature) {
        return Err(Error::CertificateWrong);
    }

    let mut tx = app.db.begin().await?;
    let is_on = two_factor::hold_to_add(&mut tx, caller.user_id, was_on).await?;
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM certificates WHERE user_id = $1")
        .bind(caller.user_id)
        .fetch_one(&mut *tx)
        .await?;
    if count >= MOST_FOR_ONE_ACCOUNT {
        return Err(Error::Conflict("You have 10 certificates. Remove one first."));
    }
    sqlx::query("INSERT INTO certificates (id, user_id, public_key, name) VALUES ($1, $2, $3, $4)")
        .bind(Uuid::now_v7())
        .bind(caller.user_id)
        .bind(public_key)
        .bind(name)
        .execute(&mut *tx)
        .await
        .map_err(|e| match is_duplicate(&e) {
            true => Error::Conflict("That certificate was already added."),
            false => e.into(),
        })?;
    let codes = two_factor::turned_on(&mut tx, caller, is_on, body.sign_out_others).await?;
    tx.commit().await?;
    Ok(codes)
}

pub async fn remove(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Change>,
) -> Result<StatusCode> {
    let (mut tx, _) = two_factor::with_change_proof(&app, caller, body).await?;
    let removed = sqlx::query("DELETE FROM certificates WHERE id = $1 AND user_id = $2")
        .bind(id)
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    if removed.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    two_factor::forget_recovery_codes_if_off(&mut tx, caller.user_id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_message_is_the_one_in_the_docs() {
        let challenge = std::array::from_fn(|n| u8::try_from(n).unwrap());
        let host = "voice.example.org";
        let message =
            message(Purpose::SignIn, host, Uuid::from_u128(1), b"key", &challenge).unwrap();
        assert_eq!(message.len(), 127);
        let hash: String = Sha256::digest(message).iter().map(|b| format!("{b:02x}")).collect();
        assert_eq!(hash, "c1f85605dd2b4132114bd17444dd08b1a7703d9e9c270b578a331382cc2f0ce8");
    }
    /// The message, the public key and a signature, all made by OpenSSL 3.
    fn from_openssl(name: &str) -> [Vec<u8>; 2] {
        let line = include_str!("certificates_test.txt")
            .lines()
            .find_map(|line| line.strip_prefix(name)?.strip_prefix(' '));
        let mut parts = line.unwrap().split(' ').map(|part| BASE64.decode(part).unwrap());
        [parts.next().unwrap(), parts.next().unwrap()]
    }

    #[test]
    fn each_kind_of_key_has_one_kind_of_signature() {
        let is_right = |key: &[u8], signature: &[u8]| {
            PublicKey::read(key).is_some_and(|key| key.has_signed(b"a message", signature))
        };
        let right = ["p256", "p256-high-s", "p384", "rsa2048", "rsa4096"];
        for name in right {
            let [key, signature] = from_openssl(name);
            assert!(is_right(&key, &signature), "{name}");
            assert!(!PublicKey::read(&key).unwrap().has_signed(b"another", &signature));
            assert!(!is_right(&key, &signature[1..]) && !is_right(&key, &[]));
            for other in right.into_iter().filter(|other| other[..4] != name[..4]) {
                assert!(!is_right(&key, &from_openssl(other)[1]), "{name} {other}");
            }
        }
        for name in [
            "p256-der",
            "p256-sha384",
            "p384-sha256",
            "rsa2048-v15",
            "rsa2048-sha384",
            "rsa2048-short-salt",
        ] {
            let [key, signature] = from_openssl(name);
            assert!(PublicKey::read(&key).is_some() && !is_right(&key, &signature), "{name}");
        }
        for name in ["rsa1024", "rsa8192", "rsa-pss-only", "p521", "ed25519", "p256-compressed"] {
            assert!(PublicKey::read(&from_openssl(name)[0]).is_none(), "{name}");
        }
        let [mut key, _] = from_openssl("p256");
        key.push(0);
        assert!(PublicKey::read(&key).is_none() && PublicKey::read(&[]).is_none());
    }

    #[test]
    fn the_host_is_written_in_one_way() {
        for (domain, host) in [
            ("voice.example.org", Some("voice.example.org")),
            ("Voice.Example.ORG.", Some("voice.example.org")),
            ("stimme.b\u{fc}cher.example", Some("stimme.xn--bcher-kva.example")),
            ("192.0.2.1", None),
            ("", None),
        ] {
            assert_eq!(Certificates::new(Some(domain)).host.as_deref(), host, "{domain}");
        }
    }
}
