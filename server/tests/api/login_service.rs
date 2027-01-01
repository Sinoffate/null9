//! A made-up login service, which can also do everything wrong that a real one could.

use std::{
    collections::HashMap,
    net::SocketAddr,
    sync::{Arc, Mutex, MutexGuard},
    time::Duration,
};

use axum::{
    Form, Json, Router,
    extract::State,
    http::{HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    routing::{get, post},
    serve::Listener,
};
use base64::{
    Engine,
    prelude::{BASE64_STANDARD, BASE64_URL_SAFE_NO_PAD},
};
use jsonwebtoken::{Algorithm, EncodingKey, Header};
use null9_server::own_login::service::Settings;
use p256::pkcs8::EncodePrivateKey;
use reqwest::Url;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use sqlx::PgPool;
use tokio::net::{TcpListener, TcpStream};
use tokio_rustls::{
    TlsAcceptor,
    rustls::{ServerConfig, crypto::ring, pki_types::PrivateKeyDer},
    server::TlsStream,
};

pub const CLIENT: &str = "null9";
pub const CLIENT_SECRET: &str = "made-up-client-secret";
/// Where people find the Null9 server, as far as the login service knows.
pub const ADDRESS: &str = "https://voice.example.org";

/// What it does with a person.
#[derive(Clone, Copy, PartialEq)]
pub enum Does {
    Work,
    /// They were disabled, and it says so.
    Refuse,
    /// An error of its own, as Authelia does for someone who was removed.
    Break,
}

/// How it makes the next id tokens.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Wrong {
    Nothing,
    Signature,
    Issuer,
    Receiver,
    Nonce,
    NoNonce,
    Expired,
    Unsigned,
    SignedWithTheSecret,
    NoAuthTime,
    /// It doesn't ask for the password again, and says when it did last.
    OldAuthTime,
}

struct Code {
    subject: String,
    asked: HashMap<String, String>,
}

pub struct Inner {
    issuer: String,
    key: p256::ecdsa::SigningKey,
    key_id: String,
    codes: HashMap<String, Code>,
    /// The person of each renewal token that still works.
    pub renewals: HashMap<String, String>,
    does: HashMap<String, Does>,
    pub everyone: Does,
    pub wrong: Wrong,
    /// Nobody gets an answer.
    pub is_down: bool,
    pub renewed: usize,
    /// Everything secret that it ever sent or got.
    pub secrets: Vec<String>,
}

#[derive(Clone)]
pub struct LoginService {
    inner: Arc<Mutex<Inner>>,
    authority: String,
}

struct Encrypted {
    listener: TcpListener,
    acceptor: TlsAcceptor,
}

impl Listener for Encrypted {
    type Io = TlsStream<TcpStream>;
    type Addr = SocketAddr;

    async fn accept(&mut self) -> (Self::Io, Self::Addr) {
        loop {
            let (stream, address) = self.listener.accept().await.unwrap();
            if let Ok(stream) = self.acceptor.accept(stream).await {
                return (stream, address);
            }
        }
    }

    fn local_addr(&self) -> std::io::Result<Self::Addr> {
        self.listener.local_addr()
    }
}

pub fn now() -> i64 {
    time::OffsetDateTime::now_utc().unix_timestamp()
}

fn random() -> String {
    uuid::Uuid::new_v4().simple().to_string()
}

impl LoginService {
    #[expect(deprecated)]
    pub async fn start() -> Self {
        let own = rcgen::generate_simple_self_signed(vec!["127.0.0.1".into()]).unwrap();
        let key = PrivateKeyDer::try_from(own.signing_key.serialize_der()).unwrap();
        let config = ServerConfig::builder_with_provider(Arc::new(ring::default_provider()))
            .with_safe_default_protocol_versions()
            .unwrap()
            .with_no_client_auth()
            .with_single_cert(vec![own.cert.der().clone()], key)
            .unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let issuer = format!("https://{}/realm", listener.local_addr().unwrap());
        let inner = Inner {
            issuer,
            key: new_key(),
            key_id: random(),
            codes: HashMap::new(),
            renewals: HashMap::new(),
            does: HashMap::new(),
            everyone: Does::Work,
            wrong: Wrong::Nothing,
            is_down: false,
            renewed: 0,
            secrets: vec![CLIENT_SECRET.into()],
        };
        let service = Self { inner: Arc::new(Mutex::new(inner)), authority: own.cert.pem() };
        let router = Router::new()
            .route("/realm/.well-known/openid-configuration", get(describe))
            .route("/realm/keys", get(keys))
            .route("/realm/token", post(token))
            .with_state(service.clone());
        let listener = Encrypted { listener, acceptor: TlsAcceptor::from(Arc::new(config)) };
        tokio::spawn(async move { axum::serve(listener, router).await });
        service
    }

    pub fn lock(&self) -> MutexGuard<'_, Inner> {
        self.inner.lock().unwrap()
    }

    pub fn settings(&self, is_open: bool) -> Settings {
        let issuer = self.lock().issuer.clone();
        let authority = Some(self.authority.as_bytes());
        let mut settings =
            Settings::new(&issuer, CLIENT, CLIENT_SECRET, ADDRESS, authority, is_open).unwrap();
        settings.look_every = Duration::from_millis(50);
        settings
    }

    /// As if the test on the command line had gone well.
    pub async fn turn_on(&self, db: &PgPool) {
        let issuer = self.lock().issuer.clone();
        sqlx::query("INSERT INTO login_services (issuer, client_id) VALUES ($1, $2)")
            .bind(issuer)
            .bind(CLIENT)
            .execute(db)
            .await
            .unwrap();
    }

    pub fn does(&self, person: &str, does: Does) {
        self.lock().does.insert(subject(person), does);
    }

    pub fn change_key(&self) {
        let mut inner = self.lock();
        (inner.key, inner.key_id) = (new_key(), random());
    }

    /// Someone signs in, in the browser. Returns the path and query it is sent back with.
    pub fn sign_in(&self, url: &str, person: &str) -> String {
        let url = Url::parse(url).unwrap();
        let mut inner = self.lock();
        assert_eq!(url.as_str().split('?').next().unwrap(), format!("{}/authorize", inner.issuer));
        let asked: HashMap<String, String> = url.query_pairs().into_owned().collect();
        let back = format!("{ADDRESS}/api/v1/own-login/back");
        assert_eq!((&*asked["client_id"], &*asked["redirect_uri"]), (CLIENT, &*back));
        assert_eq!((&*asked["response_type"], &*asked["code_challenge_method"]), ("code", "S256"));
        let state = asked["state"].clone();
        let code = random();
        inner.secrets.extend([state.clone(), code.clone(), asked["nonce"].clone()]);
        inner.codes.insert(code.clone(), Code { subject: subject(person), asked });
        format!("/own-login/back?state={state}&code={code}")
    }

    fn sign(&self, header: Header, claims: &Value) -> String {
        let key = self.lock().key.to_pkcs8_der().unwrap();
        jsonwebtoken::encode(&header, claims, &EncodingKey::from_ec_der(key.as_bytes())).unwrap()
    }

    fn header(&self) -> Header {
        let mut header = Header::new(Algorithm::ES256);
        header.kid = Some(self.lock().key_id.clone());
        header
    }

    /// A message that someone signed out, with these changes to a right one.
    pub fn logout_message(&self, kind: &str, change: Value) -> String {
        let mut claims = json!({
            "iss": self.lock().issuer, "aud": CLIENT, "iat": now(), "exp": now() + 120,
            "jti": random(),
            "events": { "http://schemas.openid.net/event/backchannel-logout": {} },
        });
        for (name, value) in change.as_object().unwrap() {
            claims[name] = value.clone();
        }
        let header = Header { typ: Some(kind.into()), ..self.header() };
        self.sign(header, &claims)
    }

    fn id_token(&self, code: &Code) -> String {
        let (issuer, wrong) = {
            let inner = self.lock();
            (inner.issuer.clone(), inner.wrong)
        };
        let mut claims = json!({
            "iss": issuer, "aud": CLIENT, "sub": code.subject, "sid": random(),
            "iat": now(), "exp": now() + 300, "auth_time": now(), "nonce": code.asked["nonce"],
            // Never used for anything.
            "preferred_username": "ann", "email": "ann@example.org",
        });
        let header = self.header();
        match wrong {
            Wrong::Nothing | Wrong::Signature => {}
            Wrong::Issuer => claims["iss"] = json!("https://login.example.org/realm"),
            Wrong::Receiver => claims["aud"] = json!("another"),
            Wrong::Nonce => claims["nonce"] = json!("another"),
            Wrong::NoNonce => drop(claims.as_object_mut().unwrap().remove("nonce")),
            Wrong::Expired => claims["exp"] = json!(now() - 10),
            Wrong::NoAuthTime => drop(claims.as_object_mut().unwrap().remove("auth_time")),
            Wrong::OldAuthTime => claims["auth_time"] = json!(now() - 100),
            Wrong::Unsigned => {
                let part = |value: &Value| BASE64_URL_SAFE_NO_PAD.encode(value.to_string());
                return format!("{}.{}.", part(&json!({ "alg": "none" })), part(&claims));
            }
            Wrong::SignedWithTheSecret => {
                let key = EncodingKey::from_secret(CLIENT_SECRET.as_bytes()).unwrap();
                return jsonwebtoken::encode(&Header::default(), &claims, &key).unwrap();
            }
        }
        let token = self.sign(header, &claims);
        if wrong == Wrong::Signature {
            let other = self.sign(self.header(), &json!({ "sub": "another" }));
            let (signed, _) = token.rsplit_once('.').unwrap();
            return format!("{signed}.{}", other.rsplit_once('.').unwrap().1);
        }
        token
    }

    fn renewal(&self, subject: &str) -> String {
        let token = random();
        let mut inner = self.lock();
        inner.secrets.push(token.clone());
        inner.renewals.insert(token.clone(), subject.to_owned());
        token
    }
}

fn new_key() -> p256::ecdsa::SigningKey {
    let mut bytes = [0; 32];
    bytes[..16].copy_from_slice(uuid::Uuid::new_v4().as_bytes());
    p256::ecdsa::SigningKey::from_slice(&bytes).unwrap()
}

/// Its id for someone, which says nothing about their name.
pub fn subject(person: &str) -> String {
    format!("id-of-{person}")
}

async fn no_answer(service: &LoginService) {
    if service.lock().is_down {
        std::future::pending::<()>().await;
    }
}

async fn describe(State(service): State<LoginService>) -> Json<Value> {
    no_answer(&service).await;
    let issuer = service.lock().issuer.clone();
    Json(json!({
        "issuer": issuer,
        "authorization_endpoint": format!("{issuer}/authorize"),
        "token_endpoint": format!("{issuer}/token"),
        "jwks_uri": format!("{issuer}/keys"),
        "response_types_supported": ["code"],
        "subject_types_supported": ["public"],
        "id_token_signing_alg_values_supported": ["ES256"],
        "backchannel_logout_supported": true,
    }))
}

async fn keys(State(service): State<LoginService>) -> Json<Value> {
    no_answer(&service).await;
    let inner = service.lock();
    let point = inner.key.verifying_key().to_sec1_point(false);
    let part = |bytes: Option<&p256::FieldBytes>| BASE64_URL_SAFE_NO_PAD.encode(bytes.unwrap());
    Json(json!({ "keys": [{
        "kty": "EC", "crv": "P-256", "use": "sig", "alg": "ES256", "kid": inner.key_id,
        "x": part(point.x()), "y": part(point.y()),
    }] }))
}

async fn token(
    State(service): State<LoginService>,
    headers: HeaderMap,
    Form(form): Form<HashMap<String, String>>,
) -> Response {
    no_answer(&service).await;
    let no =
        |error: &str| (StatusCode::BAD_REQUEST, Json(json!({ "error": error }))).into_response();
    let broken = || (StatusCode::INTERNAL_SERVER_ERROR, "sorry").into_response();
    let wanted = BASE64_STANDARD.encode(format!("{CLIENT}:{CLIENT_SECRET}"));
    if headers["authorization"] != format!("Basic {wanted}") {
        return no("invalid_client");
    }
    let everyone = service.lock().everyone;
    if everyone == Does::Break {
        return broken();
    }
    let subject = match &*form["grant_type"] {
        "authorization_code" => {
            let Some(code) = service.lock().codes.remove(&form["code"]) else {
                return no("invalid_grant");
            };
            let verifier = Sha256::digest(&form["code_verifier"]);
            if BASE64_URL_SAFE_NO_PAD.encode(verifier) != code.asked["code_challenge"] {
                return no("invalid_grant");
            }
            let mut answer = json!({
                "access_token": "unused", "token_type": "Bearer", "expires_in": 300,
                "id_token": service.id_token(&code),
            });
            if code.asked["scope"].contains("offline_access") {
                answer["refresh_token"] = json!(service.renewal(&code.subject));
            }
            return Json(answer).into_response();
        }
        "refresh_token" => {
            let mut inner = service.lock();
            let Some(subject) = inner.renewals.get(&form["refresh_token"]).cloned() else {
                return no("invalid_grant");
            };
            match inner.does.get(&subject).copied().unwrap_or(everyone) {
                Does::Refuse => return no("invalid_grant"),
                Does::Break => return broken(),
                // Each works only once.
                Does::Work => drop(inner.renewals.remove(&form["refresh_token"])),
            }
            inner.renewed += 1;
            subject
        }
        other => panic!("{other}"),
    };
    let answer = json!({
        "access_token": "unused", "token_type": "Bearer", "expires_in": 300,
        "refresh_token": service.renewal(&subject),
    });
    Json(answer).into_response()
}
