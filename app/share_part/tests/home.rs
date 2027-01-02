//! Reaches a made-up media server in the home network, and nobody who stands in its place.
//!
//! It has one test, because what the system trusts is set for the whole program.

use std::{
    env, fs,
    net::SocketAddr,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};

use futures_util::{SinkExt, StreamExt};
use livekit_net::Header;
use null9_share::home;
use rcgen::{BasicConstraints, CertificateParams, CertifiedIssuer, IsCa, KeyPair};
use tokio::{
    io::AsyncReadExt,
    net::{TcpListener, TcpStream},
    runtime::Runtime,
};
use tokio_rustls::{
    TlsAcceptor,
    rustls::{
        ServerConfig,
        crypto::ring,
        pki_types::{CertificateDer, PrivateKeyDer},
    },
};

/// Nobody can have this name.
const NAME: &str = "voice.invalid";

/// Whoever stands at an address, and how many bytes they got from inside TLS.
struct Machine {
    at: SocketAddr,
    heard: Arc<Mutex<usize>>,
}

impl Machine {
    /// Answers as a WebSocket that says back what it hears.
    async fn start(certificate: CertificateDer<'static>, key: PrivateKeyDer<'static>) -> Self {
        // For a server on this computer. The kit connects with the same one.
        #[expect(deprecated, reason = "it has no post-quantum algorithms")]
        let provider = Arc::new(ring::default_provider());
        let config = ServerConfig::builder_with_provider(provider)
            .with_safe_default_protocol_versions()
            .unwrap()
            .with_no_client_auth()
            .with_single_cert(vec![certificate], key)
            .unwrap();
        let acceptor = TlsAcceptor::from(Arc::new(config));
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let at = listener.local_addr().unwrap();
        let heard = Arc::new(Mutex::new(0));
        let count = heard.clone();
        tokio::spawn(async move {
            loop {
                let (stream, _) = listener.accept().await.unwrap();
                tokio::spawn(serve(acceptor.clone(), stream, count.clone()));
            }
        });
        Self { at, heard }
    }
}

async fn serve(acceptor: TlsAcceptor, stream: TcpStream, heard: Arc<Mutex<usize>>) {
    let Ok(mut tls) = acceptor.accept(stream).await else { return };
    // With TLS 1.3 this side is done before the other has looked at the certificate.
    let mut first = [0; 1];
    let Ok(1) = tls.read(&mut first).await else { return };
    *heard.lock().unwrap() += 1;
    let (reader, writer) = tokio::io::split(tls);
    let whole = tokio::io::join(std::io::Cursor::new(first).chain(reader), writer);
    let mut socket = tokio_tungstenite::accept_async(whole).await.unwrap();
    while let Some(Ok(message)) = socket.next().await {
        if message.is_binary() {
            socket.send(message).await.unwrap();
        }
    }
}

fn names(name: &str) -> (CertificateParams, KeyPair) {
    (CertificateParams::new([name.to_owned()]).unwrap(), KeyPair::generate().unwrap())
}

#[test]
fn finds_the_server_by_its_certificate_alone() {
    let mut params = CertificateParams::default();
    params.is_ca = IsCa::Ca(BasicConstraints::Unconstrained);
    let trusted = CertifiedIssuer::self_signed(params, KeyPair::generate().unwrap()).unwrap();
    let file = env::temp_dir().join(format!("null9-home-{}.pem", std::process::id()));
    fs::write(&file, trusted.as_ref().pem()).unwrap();
    // SAFETY: nothing else runs in this program yet.
    unsafe { env::set_var("SSL_CERT_FILE", &file) };

    Runtime::new().unwrap().block_on(async {
        let signed = |name| {
            let (params, key) = names(name);
            let certificate = params.signed_by(&key, &trusted).unwrap();
            (certificate.der().clone(), PrivateKeyDer::Pkcs8(key.serialize_der().into()))
        };
        let (right, key) = signed(NAME);
        let right = Machine::start(right, key).await;
        let (other, key) = signed("other.invalid");
        let other = Machine::start(other, key).await;
        let (params, key) = names(NAME);
        let own = params.self_signed(&key).unwrap().der().clone();
        let own = Machine::start(own, PrivateKeyDer::Pkcs8(key.serialize_der().into())).await;

        // Nobody said where it is.
        assert!(!reaches().await);

        home::is_at(Some(right.at));
        assert!(reaches().await);
        assert_eq!(*right.heard.lock().unwrap(), 1);

        for wrong in [other, own] {
            home::is_at(Some(wrong.at));
            assert!(!reaches().await);
            assert_eq!(*wrong.heard.lock().unwrap(), 0);
        }

        home::is_at(None);
        assert!(!reaches().await);
        assert_eq!(*right.heard.lock().unwrap(), 1);
    });
    fs::remove_file(file).unwrap();
}

/// Whether the kit gets to the server with what it uses for that now.
async fn reaches() -> bool {
    let started = Instant::now();
    let client = livekit_net::ws_client().unwrap();
    let headers = vec![Header { name: "Authorization".into(), value: "Bearer secret".into() }];
    let connected = client.connect(format!("wss://{NAME}/rtc"), headers, 5000).await;
    assert!(started.elapsed() < Duration::from_secs(6));
    let Ok(connected) = connected else { return false };
    connected.connection.send(vec![1, 2, 3]).await.unwrap();
    let back = connected.connection.recv().await.unwrap();
    connected.connection.close().await;
    back == Some(vec![1, 2, 3])
}
