//! Asks the model one question, over the interface that Ollama and others share.
//!
//! This connects by itself instead of with an HTTP client that would look up the name again,
//! follow redirects or use a proxy: what was checked is what it talks to.

use std::{
    future::{Future, poll_fn},
    io,
    net::{IpAddr, SocketAddr},
    pin::{Pin, pin},
    sync::Arc,
    time::Duration,
};

use http_body_util::{BodyExt, Full, Limited};
use hyper::{Request, StatusCode, body::Bytes, client::conn::http1, header};
use hyper_util::rt::TokioIo;
use reqwest::Url;
use serde::Serialize;
use serde_json::{Value, json};
use tokio::{
    io::{AsyncRead, AsyncWrite},
    net::TcpStream,
};
use tokio_rustls::{
    TlsConnector,
    rustls::{ClientConfig, RootCertStore, crypto::ring, pki_types::ServerName},
};

use super::address::{self, Where};

/// Of a reply, with everything around the answer.
const MOST_BYTES: usize = 64 * 1024;
const PATIENCE: Duration = Duration::from_secs(120);
/// For the page of the host, which only looks where the address is.
const LOOK_UP_PATIENCE: Duration = Duration::from_secs(5);

type Found = Pin<Box<dyn Future<Output = io::Result<Vec<IpAddr>>> + Send>>;
/// Looks up the addresses of a name.
pub type LookUp = Arc<dyn Fn(String) -> Found + Send + Sync>;

/// What the host set on the machine.
#[derive(Clone)]
pub struct Setup {
    /// The one address that is ever asked.
    pub url: Url,
    pub model: String,
    /// What the host calls the model, for everyone to read.
    pub words: String,
    /// Off keeps the rest, so that members can be told.
    pub is_on: bool,
    pub patience: Duration,
    pub look_up: LookUp,
    key: Option<header::HeaderValue>,
}

/// Why there was no answer. Never what the model said instead.
#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Problem {
    /// The address is not a private one.
    AddressNotAllowed,
    NoAnswer,
    WrongModel,
    WrongKey,
}

impl Setup {
    pub fn new(
        url: &str,
        model: &str,
        words: Option<String>,
        key: Option<String>,
        is_on: bool,
    ) -> Result<Self, String> {
        const LOOKS: &str = "NULL9_AI_URL must look like http://127.0.0.1:11434";
        let mut url = Url::parse(url).map_err(|_| LOOKS)?;
        let is_plain = matches!(url.scheme(), "http" | "https")
            && url.has_host()
            && url.username().is_empty()
            && url.password().is_none()
            && url.query().is_none()
            && url.fragment().is_none();
        if !is_plain {
            return Err(LOOKS.into());
        }
        let path = url.path().trim_end_matches('/');
        let path = match path {
            "" => "/v1/chat/completions".into(),
            path if path.ends_with("/chat/completions") => path.to_owned(),
            path => format!("{path}/chat/completions"),
        };
        url.set_path(&path);
        let words = words.unwrap_or_else(|| model.into());
        let words = crate::text::name("NULL9_AI_NAME", &words, 60);
        let words = words.map_err(|_| "NULL9_AI_NAME must be one line of at most 60 characters")?;
        let key = key.map(|key| {
            let mut value = header::HeaderValue::try_from(format!("Bearer {key}"))
                .map_err(|_| "NULL9_AI_KEY has characters that no key has")?;
            value.set_sensitive(true);
            Ok::<_, String>(value)
        });
        Ok(Self {
            url,
            model: model.into(),
            words,
            is_on,
            patience: PATIENCE,
            look_up: Arc::new(|name| {
                Box::pin(async move {
                    // The port plays no part in it.
                    Ok(tokio::net::lookup_host((name, 0)).await?.map(|a| a.ip()).collect())
                })
            }),
            key: key.transpose()?,
        })
    }

    /// Checks where the address is now.
    pub async fn find(&self) -> Result<Where, Problem> {
        let found = tokio::time::timeout(LOOK_UP_PATIENCE, self.addresses()).await;
        let found = found.map_err(|_| Problem::NoAnswer)??;
        found.into_iter().map(|(_, place)| place).max().ok_or(Problem::NoAnswer)
    }

    /// Fails if any of the addresses is not allowed, because a name that leads to one is up to
    /// something.
    async fn addresses(&self) -> Result<Vec<(IpAddr, Where)>, Problem> {
        let host = self.host();
        let found = match host.parse() {
            Ok(address) => vec![address],
            Err(_) => (self.look_up)(host.to_owned()).await.map_err(|_| Problem::NoAnswer)?,
        };
        let placed = found.into_iter().map(|a| Some((a, address::place(a)?)));
        placed.collect::<Option<_>>().ok_or(Problem::AddressNotAllowed)
    }

    /// Without the brackets of an IPv6 address.
    fn host(&self) -> &str {
        self.url.host_str().unwrap_or_default().trim_matches(['[', ']'])
    }

    /// Returns what the model said, as it is.
    pub async fn ask(&self, messages: Vec<Value>) -> Result<String, Problem> {
        let asked = tokio::time::timeout(self.patience, self.exchange(messages)).await;
        asked.map_err(|_| Problem::NoAnswer)?
    }

    async fn exchange(&self, messages: Vec<Value>) -> Result<String, Problem> {
        let port = self.url.port_or_known_default().ok_or(Problem::NoAnswer)?;
        let mut stream = None;
        for (address, _) in self.addresses().await? {
            if let Ok(connected) = TcpStream::connect(SocketAddr::new(address, port)).await {
                stream = Some(connected);
                break;
            }
        }
        let stream = stream.ok_or(Problem::NoAnswer)?;
        let request = self.request(messages)?;
        if self.url.scheme() == "http" {
            return send(stream, request).await;
        }
        let name = ServerName::try_from(self.host().to_owned()).map_err(|_| Problem::NoAnswer)?;
        let stream = encryption()?.connect(name, stream).await.map_err(|_| Problem::NoAnswer)?;
        send(stream, request).await
    }

    fn request(&self, messages: Vec<Value>) -> Result<Request<Full<Bytes>>, Problem> {
        let body = json!({ "model": self.model, "stream": false, "messages": messages });
        let host = self.url.host_str().unwrap_or_default();
        let host = self.url.port().map_or(host.to_owned(), |port| format!("{host}:{port}"));
        let mut request = Request::post(self.url.path())
            .header(header::HOST, host)
            .header(header::CONTENT_TYPE, "application/json");
        if let Some(key) = &self.key {
            request = request.header(header::AUTHORIZATION, key);
        }
        request.body(Full::new(body.to_string().into())).map_err(|_| Problem::NoAnswer)
    }
}

/// With `ring`, like the connection to the database. The other choice needs a second library for
/// cryptography, and this one is only marked for not standing up to quantum computers yet.
#[expect(deprecated)]
fn encryption() -> Result<TlsConnector, Problem> {
    let roots = RootCertStore { roots: webpki_roots::TLS_SERVER_ROOTS.to_vec() };
    let config = ClientConfig::builder_with_provider(Arc::new(ring::default_provider()))
        .with_safe_default_protocol_versions()
        .map_err(|_| Problem::NoAnswer)?
        .with_root_certificates(roots)
        .with_no_client_auth();
    Ok(TlsConnector::from(Arc::new(config)))
}

async fn send(
    stream: impl AsyncRead + AsyncWrite + Unpin,
    request: Request<Full<Bytes>>,
) -> Result<String, Problem> {
    let failed = |_| Problem::NoAnswer;
    let (mut sender, connection) = http1::handshake(TokioIo::new(stream)).await.map_err(failed)?;
    let exchange = async {
        let response = sender.send_request(request).await.map_err(failed)?;
        match response.status() {
            StatusCode::OK => {}
            StatusCode::NOT_FOUND => return Err(Problem::WrongModel),
            StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN => return Err(Problem::WrongKey),
            // Also a redirect: nothing here follows one.
            _ => return Err(Problem::NoAnswer),
        }
        let body = Limited::new(response.into_body(), MOST_BYTES).collect().await;
        answer_in(&body.map_err(|_| Problem::NoAnswer)?.to_bytes()).ok_or(Problem::NoAnswer)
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

/// Only the text of the first answer. Whatever else is there, such as calls for tools, is
/// ignored.
fn answer_in(body: &[u8]) -> Option<String> {
    let reply: Value = serde_json::from_slice(body).ok()?;
    let message = reply.get("choices")?.get(0)?.get("message")?;
    Some(message.get("content").and_then(Value::as_str).unwrap_or_default().to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn setup(url: &str) -> Result<Setup, String> {
        Setup::new(url, "a", None, None, true)
    }

    #[test]
    fn the_address_is_the_one_for_chats() {
        for (url, wanted) in [
            ("http://127.0.0.1:11434", "http://127.0.0.1:11434/v1/chat/completions"),
            ("http://127.0.0.1:11434/", "http://127.0.0.1:11434/v1/chat/completions"),
            ("https://ai.example/v1/", "https://ai.example/v1/chat/completions"),
            ("http://[::1]:80/v1/chat/completions", "http://[::1]/v1/chat/completions"),
        ] {
            assert_eq!(setup(url).unwrap().url.as_str(), wanted);
        }
        for bad in [
            "",
            "127.0.0.1:11434",
            "ftp://127.0.0.1",
            "file:///etc/passwd",
            "http://ann@127.0.0.1",
            "http://:pass@127.0.0.1",
            "http://127.0.0.1/?a",
            "http://127.0.0.1/#a",
        ] {
            assert!(setup(bad).is_err(), "{bad}");
        }
        assert!(Setup::new("http://127.0.0.1", "a", None, Some("a\nb".into()), true).is_err());
        assert!(Setup::new("http://127.0.0.1", "a", Some("a\u{202E}".into()), None, true).is_err());
    }

    #[tokio::test]
    async fn odd_ways_to_write_an_address_are_checked_as_what_they_mean() {
        for (url, wanted) in [
            ("http://127.0.0.1", Ok(Where::ThisMachine)),
            ("http://[::1]", Ok(Where::ThisMachine)),
            ("http://0x7f.1", Ok(Where::ThisMachine)),
            ("http://192.168.1.5", Ok(Where::HomeNetwork)),
            ("http://2852039166", Err(Problem::AddressNotAllowed)),
            ("http://0xa9fea9fe", Err(Problem::AddressNotAllowed)),
            ("http://0251.0376.0251.0376", Err(Problem::AddressNotAllowed)),
            ("http://[::ffff:127.0.0.1]", Err(Problem::AddressNotAllowed)),
            ("http://[::ffff:a9fe:a9fe]", Err(Problem::AddressNotAllowed)),
            ("http://[fe80::1]", Err(Problem::AddressNotAllowed)),
            ("http://8.8.8.8", Err(Problem::AddressNotAllowed)),
            ("http://0", Err(Problem::AddressNotAllowed)),
        ] {
            assert_eq!(setup(url).unwrap().find().await, wanted, "{url}");
        }
    }

    #[tokio::test]
    async fn an_address_outside_is_refused_before_connecting() {
        let asked = setup("http://203.0.113.5").unwrap().ask(vec![]).await;
        assert_eq!(asked, Err(Problem::AddressNotAllowed));
    }

    #[tokio::test]
    async fn https_wants_a_certificate_that_counts_everywhere() {
        // Something that speaks no TLS at all is refused as well.
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        tokio::spawn(async move {
            let (mut stream, _) = listener.accept().await.unwrap();
            let _ = tokio::io::AsyncWriteExt::write_all(&mut stream, b"HTTP/1.1 200 OK\r\n").await;
        });
        let asked = setup(&format!("https://127.0.0.1:{port}")).unwrap().ask(vec![]).await;
        assert_eq!(asked, Err(Problem::NoAnswer));
    }

    #[test]
    fn the_key_is_not_in_what_is_printed() {
        let setup = Setup::new("http://127.0.0.1", "a", None, Some("made-up".into()), true);
        assert!(!format!("{:?}", setup.unwrap().request(vec![]).unwrap()).contains("made-up"));
    }
}
