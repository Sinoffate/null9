//! Only for the trial of issue 971: reaches the media server at its address in the home network
//! when its name does not answer. TLS still asks for the certificate of the name.

use std::net::SocketAddr;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use futures_util::{SinkExt, StreamExt};
use livekit_net::{Header, TransportError, WsClient, WsConnectResult, WsConnection};
use tokio::net::TcpStream;
use tokio::time::{sleep, timeout};
use tokio_tungstenite::tungstenite::{Message, client::IntoClientRequest};
use tokio_tungstenite::{MaybeTlsStream, WebSocketStream, client_async_tls};

static HOME: Mutex<Option<SocketAddr>> = Mutex::new(None);
const HEAD_START: Duration = Duration::from_millis(300);

/// Counts from the next connection.
pub fn is_at(home: Option<SocketAddr>) {
    livekit_net::set_ws_client(Arc::new(Client));
    *HOME.lock().unwrap() = home;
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
        let usual = livekit_net::testing::native_ws_client();
        let home = *HOME.lock().unwrap();
        let Some(home) = home else { return usual.connect(url, headers, timeout_ms).await };
        let usual = usual.connect(url.clone(), headers.clone(), timeout_ms);
        let nearby = async {
            sleep(HEAD_START).await;
            timeout(Duration::from_millis(timeout_ms), at_home(home, &url, headers))
                .await
                .unwrap_or(Err(TransportError::Timeout))
        };
        tokio::pin!(usual, nearby);
        tokio::select! {
            first = &mut usual => if first.is_ok() { first } else { nearby.await },
            first = &mut nearby => if first.is_ok() { first } else { usual.await },
        }
    }
}

async fn at_home(
    home: SocketAddr,
    url: &str,
    headers: Vec<Header>,
) -> Result<WsConnectResult, TransportError> {
    let failed = |e: &dyn std::fmt::Display| TransportError::Connection(e.to_string());
    let mut request = url.into_client_request().map_err(|e| failed(&e))?;
    for Header { name, value } in headers {
        let name = name.parse::<http::HeaderName>().map_err(|e| failed(&e))?;
        request.headers_mut().insert(name, value.parse().map_err(|_| failed(&"header"))?);
    }
    let stream = TcpStream::connect(home).await.map_err(|e| failed(&e))?;
    let _ = stream.set_nodelay(true);
    // This takes the name for the certificate from the request, and never the address.
    let (socket, _) = client_async_tls(request, stream).await.map_err(|e| failed(&e))?;
    let (writer, reader) = socket.split();
    let connection =
        Arc::new(Connection { writer: writer.into(), reader: reader.into() });
    Ok(WsConnectResult { connection })
}

type Socket = WebSocketStream<MaybeTlsStream<TcpStream>>;

struct Connection {
    writer: tokio::sync::Mutex<futures_util::stream::SplitSink<Socket, Message>>,
    reader: tokio::sync::Mutex<futures_util::stream::SplitStream<Socket>>,
}

#[async_trait::async_trait]
impl WsConnection for Connection {
    async fn send(&self, frame: Vec<u8>) -> Result<(), TransportError> {
        let sent = self.writer.lock().await.send(Message::Binary(frame.into())).await;
        sent.map_err(|e| TransportError::Connection(e.to_string()))
    }

    async fn recv(&self) -> Result<Option<Vec<u8>>, TransportError> {
        let mut reader = self.reader.lock().await;
        loop {
            match reader.next().await {
                Some(Ok(Message::Binary(data))) => return Ok(Some(data.to_vec())),
                Some(Ok(Message::Ping(data))) => {
                    let _ = self.writer.lock().await.send(Message::Pong(data)).await;
                }
                Some(Ok(Message::Close(_)) | Err(_)) | None => return Ok(None),
                Some(Ok(_)) => {}
            }
        }
    }

    async fn close(&self) {
        let _ = self.writer.lock().await.close().await;
    }
}
