//! Reaches the media server in the home network when its name does not answer, because the
//! internet is gone. The app only says where once the person asked for that. See "Without the
//! internet" in docs/security-model.md.
//!
//! The address is a hint and nothing more. TLS asks for the certificate of the server's name, with
//! the normal check, before this sends anything of its own.

use std::{
    net::SocketAddr,
    sync::{Arc, Mutex, Once, PoisonError},
    time::Duration,
};

use futures_util::{
    SinkExt, StreamExt,
    stream::{SplitSink, SplitStream},
};
use http::{HeaderName, HeaderValue};
use livekit_net::{Header, TransportError, WsClient, WsConnectResult, WsConnection};
use tokio::{net::TcpStream, time};
use tokio_tungstenite::{
    MaybeTlsStream, WebSocketStream, client_async_tls,
    tungstenite::{Message, client::IntoClientRequest},
};

/// How long the name is alone, as in the app.
const HEAD_START: Duration = Duration::from_millis(300);

static HOME: Mutex<Option<SocketAddr>> = Mutex::new(None);

/// Where to find the media server at home, from the next connection on. `None` only asks at its
/// name.
pub fn is_at(home: Option<SocketAddr>) {
    static ONCE: Once = Once::new();
    if home.is_some() {
        ONCE.call_once(|| livekit_net::set_ws_client(Arc::new(Client)));
    }
    *HOME.lock().unwrap_or_else(PoisonError::into_inner) = home;
}

struct Client;

#[async_trait::async_trait]
impl WsClient for Client {
    async fn connect(
        &self,
        url: String,
        headers: Vec<Header>,
        timeout_ms: u64,
    ) -> Result<WsConnectResult, TransportError> {
        // The kit's own, which has no other way to be reached once there is another one.
        let usual = livekit_net::testing::native_ws_client();
        let usual = usual.connect(url.clone(), headers.clone(), timeout_ms);
        let home = *HOME.lock().unwrap_or_else(PoisonError::into_inner);
        let Some(home) = home.filter(|_| url.starts_with("wss://")) else { return usual.await };
        tokio::pin!(usual);
        let limit = Duration::from_millis(timeout_ms);
        let at_home = async {
            time::timeout(limit, at_home(home, &url, headers))
                .await
                .unwrap_or(Err(TransportError::Timeout))
        };
        let first = tokio::select! {
            first = &mut usual => Some(first),
            () = time::sleep(HEAD_START) => None,
        };
        match first {
            Some(Ok(connected)) => {
                is_at(None);
                return Ok(connected);
            }
            Some(Err(_)) => return at_home.await,
            None => {}
        }
        tokio::pin!(at_home);
        tokio::select! {
            first = &mut usual => match first {
                Ok(connected) => {
                    is_at(None);
                    Ok(connected)
                }
                Err(_) => at_home.await,
            },
            first = &mut at_home => match first {
                Ok(connected) => Ok(connected),
                Err(_) => usual.await,
            },
        }
    }
}

fn failed(error: impl ToString) -> TransportError {
    TransportError::Connection(error.to_string())
}

async fn at_home(
    home: SocketAddr,
    url: &str,
    headers: Vec<Header>,
) -> Result<WsConnectResult, TransportError> {
    let mut request = url.into_client_request().map_err(failed)?;
    for Header { name, value } in headers {
        let name = name.parse::<HeaderName>().map_err(failed)?;
        request.headers_mut().insert(name, value.parse::<HeaderValue>().map_err(failed)?);
    }
    let stream = TcpStream::connect(home).await.map_err(failed)?;
    stream.set_nodelay(true).map_err(failed)?;
    // It takes the name for the certificate from the request. It does not know the address.
    let (socket, _) = client_async_tls(request, stream).await.map_err(failed)?;
    let (writer, reader) = socket.split();
    Ok(WsConnectResult {
        connection: Arc::new(Connection { writer: writer.into(), reader: reader.into() }),
    })
}

type Socket = WebSocketStream<MaybeTlsStream<TcpStream>>;

struct Connection {
    writer: tokio::sync::Mutex<SplitSink<Socket, Message>>,
    reader: tokio::sync::Mutex<SplitStream<Socket>>,
}

#[async_trait::async_trait]
impl WsConnection for Connection {
    async fn send(&self, frame: Vec<u8>) -> Result<(), TransportError> {
        self.writer.lock().await.send(Message::Binary(frame.into())).await.map_err(failed)
    }

    async fn recv(&self) -> Result<Option<Vec<u8>>, TransportError> {
        let mut reader = self.reader.lock().await;
        loop {
            match reader.next().await {
                Some(Ok(Message::Binary(data))) => return Ok(Some(data.to_vec())),
                Some(Ok(Message::Ping(data))) => {
                    // It ends with an error if this can't be sent any more.
                    let _ = self.writer.lock().await.send(Message::Pong(data)).await;
                }
                Some(Ok(Message::Close(_))) | None => return Ok(None),
                Some(Ok(_)) => {}
                Some(Err(error)) => return Err(failed(error)),
            }
        }
    }

    async fn close(&self) {
        let _ = self.writer.lock().await.close().await;
    }
}
