//! Talks to the login service. All checks on its tokens are those of the `openidconnect`
//! library, and of `jsonwebtoken` for the messages that library doesn't know.

use std::{
    fmt,
    future::poll_fn,
    pin::{Pin, pin},
    sync::{
        Arc, Mutex, MutexGuard,
        atomic::{AtomicU16, Ordering},
    },
    time::{Duration, Instant},
};

use axum::http;
use http_body_util::{BodyExt, Full, Limited};
use hyper::{body::Bytes, client::conn::http1, header};
use hyper_util::rt::TokioIo;
use jsonwebtoken::{Algorithm, DecodingKey, Validation, jwk::Jwk};
use openidconnect::{
    AdditionalClaims, AsyncHttpClient, AuthenticationFlow, AuthorizationCode,
    ClaimsVerificationError, Client, ClientId, ClientSecret, CsrfToken, EmptyExtraTokenFields,
    EndpointMaybeSet, EndpointNotSet, EndpointSet, HttpRequest, HttpResponse, IdTokenFields,
    IdTokenVerifier, IssuerUrl, Nonce, OAuth2TokenResponse, PkceCodeChallenge, PkceCodeVerifier,
    RedirectUrl, RefreshToken, RequestTokenError, Scope, SignatureVerificationError,
    StandardErrorResponse, StandardTokenResponse,
    core::{
        CoreAuthDisplay, CoreAuthPrompt, CoreErrorResponseType, CoreGenderClaim, CoreJsonWebKey,
        CoreJsonWebKeySet, CoreJweContentEncryptionAlgorithm, CoreJwsSigningAlgorithm,
        CoreProviderMetadata, CoreResponseType, CoreRevocableToken, CoreRevocationErrorResponse,
        CoreTokenIntrospectionResponse, CoreTokenType,
    },
};
use reqwest::Url;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use tokio::{net::TcpStream, sync, time::timeout};
use tokio_rustls::{
    TlsConnector,
    rustls::{
        ClientConfig, RootCertStore,
        crypto::ring,
        pki_types::{CertificateDer, ServerName, pem::PemObject},
    },
};

use crate::auth;

const PATIENCE: Duration = Duration::from_secs(10);
const MOST_BYTES: usize = 1024 * 1024;
/// How long to go on with what the login service said about itself.
const KEEP: Duration = Duration::from_secs(60 * 60);
/// Someone could make up tokens with keys that nobody knows.
const KEYS_AT_MOST_EVERY: Duration = Duration::from_secs(60);

/// What the host set on the machine.
#[derive(Clone)]
pub struct Settings {
    issuer: IssuerUrl,
    client_id: String,
    client_secret: String,
    /// Where apps and browsers find this server.
    address: Url,
    encryption: TlsConnector,
    /// Whether someone from the login service can make an account without an invite.
    pub is_open: bool,
    /// How often to look for sessions that have to be renewed.
    pub look_every: Duration,
}

/// What has to stay secret until the browser comes back.
#[derive(Clone)]
pub struct Secrets {
    pub state: String,
    pub nonce: String,
    pub verifier: String,
}

impl Default for Secrets {
    fn default() -> Self {
        Self::new()
    }
}

impl Secrets {
    pub fn new() -> Self {
        let [state, nonce, verifier] = std::array::from_fn(|_| auth::secret::<32>());
        Self { state, nonce, verifier }
    }
}

/// Who signed in, as the login service signed it. Its id for them is only good together with
/// its own.
#[derive(Clone, Debug, PartialEq)]
pub struct Person {
    pub issuer: String,
    pub subject: String,
}

pub struct SignIn {
    pub person: Person,
    /// What the login service calls this sign-in.
    pub session: Option<String>,
    /// When the person last proved who they are, in seconds since 1970.
    pub proved_at: Option<i64>,
    pub renewal: Option<String>,
}

/// Why something failed. Never holds what the login service said, which can hold tokens.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Problem {
    NoAnswer,
    ServerError,
    Refused,
    WrongClient,
    OtherIssuer,
    OtherHost,
    BadAnswer,
    WrongSignature,
}

impl std::error::Error for Problem {}

impl fmt::Display for Problem {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::NoAnswer => "The login service did not answer.",
            Self::ServerError => "The login service answered with an error of its own.",
            Self::Refused => "The login service refused.",
            Self::WrongClient => {
                "The login service doesn't let this server in. Check the client id and the \
                 client secret."
            }
            Self::OtherIssuer => {
                "The login service calls itself something else than NULL9_LOGIN_SERVICE. Even a \
                 slash at the end counts."
            }
            Self::OtherHost => {
                "The login service leads to another host, or to an address without https."
            }
            Self::BadAnswer => "The answer of the login service was not what it should be.",
            Self::WrongSignature => {
                "The login service signs its tokens in a way that Null9 doesn't take. It needs \
                 RS256, ES256 or EdDSA, with a key of its own."
            }
        })
    }
}

pub enum Renewed {
    /// `token` replaces the one before. The person counts as confirmed only if everything that
    /// came with it was right.
    Yes {
        token: Option<String>,
        is_right: bool,
    },
    /// A plain no, about this one sign-in.
    No,
    Failed(Problem),
}

#[derive(Clone, Debug, Default, Deserialize, Serialize)]
struct Extra {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    sid: Option<String>,
}

impl AdditionalClaims for Extra {}

type Tokens = StandardTokenResponse<
    IdTokenFields<
        Extra,
        EmptyExtraTokenFields,
        CoreGenderClaim,
        CoreJweContentEncryptionAlgorithm,
        CoreJwsSigningAlgorithm,
    >,
    CoreTokenType,
>;
type IdToken = openidconnect::IdToken<
    Extra,
    CoreGenderClaim,
    CoreJweContentEncryptionAlgorithm,
    CoreJwsSigningAlgorithm,
>;
type OwnClient = Client<
    Extra,
    CoreAuthDisplay,
    CoreGenderClaim,
    CoreJweContentEncryptionAlgorithm,
    CoreJsonWebKey,
    CoreAuthPrompt,
    StandardErrorResponse<CoreErrorResponseType>,
    Tokens,
    CoreTokenIntrospectionResponse,
    CoreRevocableToken,
    CoreRevocationErrorResponse,
    EndpointSet,
    EndpointNotSet,
    EndpointNotSet,
    EndpointNotSet,
    EndpointMaybeSet,
    EndpointMaybeSet,
>;

type TokenError = RequestTokenError<Problem, StandardErrorResponse<CoreErrorResponseType>>;

/// With `ring`, like the connection to the database. The other choice needs a second library for
/// cryptography, and this one is only marked for not standing up to quantum computers yet.
#[expect(deprecated)]
fn encryption(authority: Option<&[u8]>) -> Result<TlsConnector, String> {
    let mut roots = RootCertStore::empty();
    match authority {
        None => roots.extend(webpki_roots::TLS_SERVER_ROOTS.iter().cloned()),
        Some(file) => {
            const WRONG: &str =
                "The file with your certificate authority holds no certificate in the PEM format";
            for certificate in CertificateDer::pem_slice_iter(file) {
                roots.add(certificate.map_err(|_| WRONG)?).map_err(|_| WRONG)?;
            }
            if roots.is_empty() {
                return Err(WRONG.into());
            }
        }
    }
    let config = ClientConfig::builder_with_provider(Arc::new(ring::default_provider()))
        .with_safe_default_protocol_versions()
        .map_err(|e| e.to_string())?
        .with_root_certificates(roots)
        .with_no_client_auth();
    Ok(TlsConnector::from(Arc::new(config)))
}

fn with_port(url: &Url) -> String {
    let host = url.host_str().unwrap_or_default();
    url.port().map_or(host.into(), |port| format!("{host}:{port}"))
}

impl Settings {
    /// `address` is where people find this server. `authority` replaces the certificate
    /// authorities that everyone trusts.
    pub fn new(
        issuer: &str,
        client_id: &str,
        client_secret: &str,
        address: &str,
        authority: Option<&[u8]>,
        is_open: bool,
    ) -> Result<Self, String> {
        let is_plain = |url: &Url| {
            url.scheme() == "https"
                && url.has_host()
                && url.username().is_empty()
                && url.password().is_none()
                && url.query().is_none()
                && url.fragment().is_none()
        };
        let known = Url::parse(issuer).ok().filter(is_plain);
        known.ok_or("NULL9_LOGIN_SERVICE must look like https://login.example.com")?;
        let address = Url::parse(address).ok().filter(is_plain);
        let address = address.ok_or("NULL9_ADDRESS must look like https://voice.example.org")?;
        Ok(Self {
            issuer: IssuerUrl::new(issuer.into()).map_err(|e| e.to_string())?,
            client_id: client_id.into(),
            client_secret: client_secret.into(),
            address,
            encryption: encryption(authority)?,
            is_open,
            look_every: Duration::from_secs(10),
        })
    }

    pub fn issuer(&self) -> &str {
        self.issuer.as_str()
    }

    pub fn client_id(&self) -> &str {
        &self.client_id
    }

    /// The host of the login service, with letters outside ASCII in their encoded form.
    pub fn host(&self) -> &str {
        self.issuer.url().host_str().unwrap_or_default()
    }

    /// This server's own address, with the port if it isn't the usual one.
    pub fn own_host(&self) -> String {
        with_port(&self.address)
    }

    /// An address on this server, for the login service to know.
    pub fn own_address(&self, path: &str) -> String {
        format!("https://{}/api/v1/own-login/{path}", self.own_host())
    }

    fn leads_there(&self, url: &Url) -> bool {
        url.scheme() == "https" && url.host_str() == Some(self.host())
    }
}

/// What the login service said about itself.
struct Known {
    metadata: CoreProviderMetadata,
    since: Instant,
}

/// The public keys that it signs with, once for each library that checks something.
#[derive(Clone)]
struct Keys {
    all: CoreJsonWebKeySet,
    for_messages: Vec<Jwk>,
}

/// One request that the library makes. It doesn't tell the status of a failure, so this keeps
/// it.
struct Asking<'s> {
    service: &'s Service,
    status: AtomicU16,
}

impl Asking<'_> {
    fn status(&self) -> u16 {
        self.status.load(Ordering::Relaxed)
    }
}

impl<'c> AsyncHttpClient<'c> for Asking<'_> {
    type Error = Problem;
    type Future = Pin<Box<dyn Future<Output = Result<HttpResponse, Problem>> + Send + 'c>>;

    fn call(&'c self, request: HttpRequest) -> Self::Future {
        Box::pin(async move {
            let answer = self.service.ask(request).await?;
            self.status.store(answer.status().as_u16(), Ordering::Relaxed);
            Ok(answer)
        })
    }
}

pub struct Service {
    pub settings: Settings,
    known: sync::Mutex<Option<Known>>,
    keys: Mutex<Option<Keys>>,
    asked_for_keys: sync::Mutex<Option<Instant>>,
}

impl Service {
    pub fn new(settings: Settings) -> Self {
        Self {
            settings,
            known: sync::Mutex::default(),
            keys: Mutex::default(),
            asked_for_keys: sync::Mutex::default(),
        }
    }

    /// Asks only the one host, follows no redirects, uses no proxy, and gives up early.
    async fn ask(&self, request: HttpRequest) -> Result<HttpResponse, Problem> {
        let asked = timeout(PATIENCE, self.exchange(request)).await;
        asked.map_err(|_| Problem::NoAnswer)?
    }

    async fn exchange(&self, request: HttpRequest) -> Result<HttpResponse, Problem> {
        let url = Url::parse(&request.uri().to_string()).map_err(|_| Problem::BadAnswer)?;
        if !self.settings.leads_there(&url) {
            return Err(Problem::OtherHost);
        }
        // Without the brackets of an IPv6 address.
        let host = url.host_str().unwrap_or_default().trim_matches(['[', ']']);
        let port = url.port_or_known_default().unwrap_or(443);
        let no_answer = |_| Problem::NoAnswer;
        let stream = TcpStream::connect((host, port)).await.map_err(no_answer)?;
        let name = ServerName::try_from(host.to_owned()).map_err(|_| Problem::NoAnswer)?;
        let stream = self.settings.encryption.connect(name, stream).await.map_err(no_answer)?;

        let authority = with_port(&url);
        let path = url.query().map_or(url.path().into(), |query| format!("{}?{query}", url.path()));
        let (mut parts, body) = request.into_parts();
        parts.uri = path.parse().map_err(|_| Problem::BadAnswer)?;
        parts.version = http::Version::HTTP_11;
        let authority = authority.parse().map_err(|_| Problem::BadAnswer)?;
        parts.headers.insert(header::HOST, authority);
        let request = http::Request::from_parts(parts, Full::new(Bytes::from(body)));

        let failed = |_| Problem::NoAnswer;
        let (mut sender, connection) =
            http1::handshake(TokioIo::new(stream)).await.map_err(failed)?;
        let exchange = async {
            let response = sender.send_request(request).await.map_err(failed)?;
            let (parts, body) = response.into_parts();
            let body = Limited::new(body, MOST_BYTES).collect().await;
            let body = body.map_err(|_| Problem::NoAnswer)?.to_bytes().to_vec();
            Ok(http::Response::from_parts(parts, body))
        };
        // The connection only moves while it is polled, and ends with this function.
        let (mut connection, mut exchange) = (pin!(connection), pin!(exchange));
        let mut is_open = true;
        poll_fn(|context| {
            is_open = is_open && connection.as_mut().poll(context).is_pending();
            exchange.as_mut().poll(context)
        })
        .await
    }

    async fn read(&self, url: &Url) -> Result<Vec<u8>, Problem> {
        let request = http::Request::get(url.as_str())
            .header(header::ACCEPT, "application/json")
            .body(Vec::new())
            .map_err(|_| Problem::BadAnswer)?;
        let answer = self.ask(request).await?;
        match answer.status() {
            http::StatusCode::OK => Ok(answer.into_body()),
            status if status.is_server_error() => Err(Problem::ServerError),
            _ => Err(Problem::BadAnswer),
        }
    }

    /// What the login service says about itself, as it is. For the test on the command line.
    pub async fn describes_itself(&self) -> Result<Value, Problem> {
        let url = self.settings.issuer.join(".well-known/openid-configuration");
        let found = self.read(&url.map_err(|_| Problem::BadAnswer)?).await?;
        serde_json::from_slice(&found).map_err(|_| Problem::BadAnswer)
    }

    async fn metadata(&self) -> Result<CoreProviderMetadata, Problem> {
        let mut known = self.known.lock().await;
        if let Some(known) = known.as_ref().filter(|known| known.since.elapsed() < KEEP) {
            return Ok(known.metadata.clone());
        }
        let said = self.describes_itself().await?;
        let metadata: CoreProviderMetadata =
            serde_json::from_value(said).map_err(|_| Problem::BadAnswer)?;
        if *metadata.issuer() != self.settings.issuer {
            return Err(Problem::OtherIssuer);
        }
        let token = metadata.token_endpoint().ok_or(Problem::BadAnswer)?.url();
        let places = [metadata.authorization_endpoint().url(), token, metadata.jwks_uri().url()];
        if !places.into_iter().all(|url| self.settings.leads_there(url)) {
            return Err(Problem::OtherHost);
        }
        *known = Some(Known { metadata: metadata.clone(), since: Instant::now() });
        Ok(metadata)
    }

    fn known_keys(&self) -> MutexGuard<'_, Option<Keys>> {
        self.keys.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Gets the keys anew. Also shows whether the login service works at all.
    pub async fn fetch_keys(&self) -> Result<(), Problem> {
        let url = self.metadata().await?.jwks_uri().url().clone();
        let found = self.read(&url).await?;
        let all = serde_json::from_slice(&found).map_err(|_| Problem::BadAnswer)?;
        let listed: Value = serde_json::from_slice(&found).map_err(|_| Problem::BadAnswer)?;
        let listed = listed["keys"].as_array().ok_or(Problem::BadAnswer)?;
        // It may have some of a kind that nobody here knows.
        let for_messages =
            listed.iter().filter_map(|key| serde_json::from_value(key.clone()).ok()).collect();
        *self.known_keys() = Some(Keys { all, for_messages });
        Ok(())
    }

    /// False if there can't be any new ones yet.
    async fn look_for_new_keys(&self) -> Result<bool, Problem> {
        let mut asked = self.asked_for_keys.lock().await;
        if asked.is_some_and(|asked| asked.elapsed() < KEYS_AT_MOST_EVERY) {
            return Ok(false);
        }
        *asked = Some(Instant::now());
        self.fetch_keys().await?;
        Ok(true)
    }

    async fn keys(&self) -> Result<Keys, Problem> {
        if self.known_keys().is_none() {
            // Not `look_for_new_keys`, or a failure would count for a minute.
            self.fetch_keys().await?;
        }
        self.known_keys().clone().ok_or(Problem::BadAnswer)
    }

    async fn client(&self) -> Result<OwnClient, Problem> {
        let settings = &self.settings;
        let back = RedirectUrl::new(settings.own_address("back"));
        Ok(Client::from_provider_metadata(
            self.metadata().await?,
            ClientId::new(settings.client_id.clone()),
            Some(ClientSecret::new(settings.client_secret.clone())),
        )
        .set_redirect_uri(back.map_err(|_| Problem::BadAnswer)?))
    }

    /// Where the browser has to go. With `is_fresh`, the person has to prove anew who they are,
    /// and there will be nothing to renew.
    pub async fn start(&self, secrets: &Secrets, is_fresh: bool) -> Result<Url, Problem> {
        let client = self.client().await?;
        let (state, nonce) = (secrets.state.clone(), secrets.nonce.clone());
        let flow = AuthenticationFlow::<CoreResponseType>::AuthorizationCode;
        let verifier = PkceCodeVerifier::new(secrets.verifier.clone());
        let asked = client
            .authorize_url(flow, move || CsrfToken::new(state), move || Nonce::new(nonce))
            .set_pkce_challenge(PkceCodeChallenge::from_code_verifier_sha256(&verifier));
        let asked = if is_fresh {
            // Not 0: with that, two of three login services ask without end or only once.
            asked.add_prompt(CoreAuthPrompt::Login).set_max_age(Duration::from_secs(30))
        } else {
            asked.add_scope(Scope::new("offline_access".into()))
        };
        Ok(asked.url().0)
    }

    /// Trades the code for the tokens, and checks them.
    pub async fn finish(&self, code: String, secrets: Secrets) -> Result<SignIn, Problem> {
        let client = self.client().await?;
        let asking = Asking { service: self, status: AtomicU16::new(0) };
        let tokens = client
            .exchange_code(AuthorizationCode::new(code))
            .map_err(|_| Problem::BadAnswer)?
            .set_pkce_verifier(PkceCodeVerifier::new(secrets.verifier))
            .request_async(&asking)
            .await
            .map_err(|error| problem(error, asking.status()).0)?;
        let token = tokens.extra_fields().id_token().ok_or(Problem::BadAnswer)?;
        let nonce = Nonce::new(secrets.nonce);
        let (person, session, proved_at) = self.check(token, Some(&nonce)).await?;
        let renewal = tokens.refresh_token().map(|token| token.secret().clone());
        Ok(SignIn { person, session, proved_at, renewal })
    }

    /// Asks whether this person may still be here.
    pub async fn renew(&self, token: String, person: &Person) -> Renewed {
        match self.renew_once(token.clone(), person).await {
            // The answer may have got lost, so once more with the same.
            Renewed::Failed(Problem::NoAnswer) => self.renew_once(token, person).await,
            other => other,
        }
    }

    async fn renew_once(&self, token: String, person: &Person) -> Renewed {
        let client = match self.client().await {
            Ok(client) => client,
            Err(problem) => return Renewed::Failed(problem),
        };
        let asking = Asking { service: self, status: AtomicU16::new(0) };
        let token = RefreshToken::new(token);
        let Ok(asked) = client.exchange_refresh_token(&token) else {
            return Renewed::Failed(Problem::BadAnswer);
        };
        let tokens = match asked.request_async(&asking).await {
            Ok(tokens) => tokens,
            Err(error) => {
                return match problem(error, asking.status()) {
                    (_, true) => Renewed::No,
                    (problem, false) => Renewed::Failed(problem),
                };
            }
        };
        // Some services send one along, without a `nonce`.
        let is_right = match tokens.extra_fields().id_token() {
            None => true,
            Some(token) => self.check(token, None).await.is_ok_and(|(found, ..)| found == *person),
        };
        let token = tokens.refresh_token().map(|token| token.secret().clone());
        Renewed::Yes { token, is_right }
    }

    /// Everything about an id token: the signature, who it is from and for, the time, and the
    /// `nonce` if there has to be one.
    async fn check(
        &self,
        token: &IdToken,
        nonce: Option<&Nonce>,
    ) -> Result<(Person, Option<String>, Option<i64>), Problem> {
        let keys = self.keys().await?;
        let mut found = self.claims(token, nonce, keys);
        if matches!(
            found,
            Err(ClaimsVerificationError::SignatureVerification(
                SignatureVerificationError::NoMatchingKey
            ))
        ) && self.look_for_new_keys().await?
        {
            found = self.claims(token, nonce, self.keys().await?);
        }
        found.map_err(|error| match error {
            ClaimsVerificationError::SignatureVerification(_)
            | ClaimsVerificationError::Unsupported(_) => Problem::WrongSignature,
            _ => Problem::BadAnswer,
        })
    }

    fn claims(
        &self,
        token: &IdToken,
        nonce: Option<&Nonce>,
        keys: Keys,
    ) -> Result<(Person, Option<String>, Option<i64>), ClaimsVerificationError> {
        // The kind for clients without a secret, because that takes no signature made with one.
        let verifier: IdTokenVerifier<'_, CoreJsonWebKey> = IdTokenVerifier::new_public_client(
            ClientId::new(self.settings.client_id.clone()),
            self.settings.issuer.clone(),
            keys.all,
        )
        .set_allowed_algs([
            CoreJwsSigningAlgorithm::RsaSsaPkcs1V15Sha256,
            CoreJwsSigningAlgorithm::EcdsaP256Sha256,
            CoreJwsSigningAlgorithm::EdDsa,
        ]);
        let claims = token.claims(&verifier, |found: Option<&Nonce>| match nonce {
            Some(nonce) if found.map(Nonce::secret) != Some(nonce.secret()) => {
                Err("not the one for this sign-in".to_owned())
            }
            _ => Ok(()),
        })?;
        let person = Person {
            issuer: claims.issuer().as_str().to_owned(),
            subject: claims.subject().as_str().to_owned(),
        };
        let proved_at = claims.auth_time().map(|at| at.timestamp());
        Ok((person, claims.additional_claims().sid.clone(), proved_at))
    }

    /// Reads a message that someone signed out at the login service. `None` for anything else.
    pub async fn read_logout(&self, token: &str) -> Option<Logout> {
        let header = jsonwebtoken::decode_header(token).ok()?;
        let is_logout = |kind: &str| {
            let kind = kind.to_ascii_lowercase();
            kind.trim_start_matches("application/") == "logout+jwt"
        };
        let algorithms = [Algorithm::RS256, Algorithm::ES256, Algorithm::EdDSA];
        if !header.typ.as_deref().is_some_and(is_logout) || !algorithms.contains(&header.alg) {
            return None;
        }
        let key_id = header.kid?;
        let find = |keys: Keys| {
            let mut keys = keys.for_messages.into_iter();
            keys.find(|key| key.common.key_id.as_deref() == Some(&key_id))
        };
        let key = match find(self.keys().await.ok()?) {
            Some(key) => key,
            None if self.look_for_new_keys().await.ok()? => find(self.keys().await.ok()?)?,
            None => return None,
        };
        // Only this one, so that the key and the kind of signature have to fit.
        let mut wanted = Validation::new(header.alg);
        wanted.set_issuer(&[self.settings.issuer()]);
        wanted.set_audience(&[self.settings.client_id()]);
        wanted.set_required_spec_claims(&["iss", "aud", "exp"]);
        let key = DecodingKey::from_jwk(&key).ok()?;
        let claims = jsonwebtoken::decode::<LogoutClaims>(token, &key, &wanted).ok()?.claims;
        let is_about_that = claims
            .events
            .get("http://schemas.openid.net/event/backchannel-logout")
            .is_some_and(Value::is_object);
        if !is_about_that || claims.nonce.is_some() || (&claims.sub, &claims.sid) == (&None, &None)
        {
            return None;
        }
        Some(Logout {
            id: claims.jti,
            expires_at: claims.exp,
            subject: claims.sub,
            session: claims.sid,
        })
    }
}

#[derive(Deserialize)]
struct LogoutClaims {
    jti: String,
    exp: i64,
    sub: Option<String>,
    sid: Option<String>,
    events: Value,
    /// Must not be there, so that no id token passes for one of these.
    nonce: Option<Value>,
}

pub struct Logout {
    pub id: String,
    pub expires_at: i64,
    pub subject: Option<String>,
    pub session: Option<String>,
}

/// What went wrong, and whether it was a plain no to this one sign-in.
fn problem(error: TokenError, status: u16) -> (Problem, bool) {
    if status >= 500 {
        return (Problem::ServerError, false);
    }
    match error {
        RequestTokenError::Request(problem) => (problem, false),
        RequestTokenError::ServerResponse(said) => match said.error() {
            CoreErrorResponseType::InvalidGrant => (Problem::Refused, true),
            CoreErrorResponseType::InvalidClient | CoreErrorResponseType::UnauthorizedClient => {
                (Problem::WrongClient, false)
            }
            _ => (Problem::Refused, false),
        },
        RequestTokenError::Parse(..) | RequestTokenError::Other(_) => (Problem::BadAnswer, false),
    }
}
