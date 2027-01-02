//! Fetches what strangers published, from the few sites that this server may ever ask. Whoever
//! uses this gets all of its rules:
//!
//! - The sites are fixed in this file. No setting, person or answer can name another one, and no
//!   redirect is followed. So nobody can make the server reach into its own network.
//! - Only HTTPS, with a certificate that counts everywhere, and without a proxy.
//! - An answer has a largest size and a longest time.
//! - Of what comes back, a title is only plain text of a limited length, and a link only counts
//!   if it leads to the news of the site itself.
//!
//! A feature that needs other rules needs a review by `security-engineer`, and code of its own.

use std::{pin::pin, sync::Arc, time::Duration};

use http_body_util::{BodyExt, Empty, Limited};
use hyper::{Request, StatusCode, body::Bytes, client::conn::http1, header};
use hyper_util::rt::TokioIo;
use reqwest::Url;
use tokio::{
    io::{AsyncRead, AsyncWrite},
    net::TcpStream,
};
use tokio_rustls::{
    TlsConnector,
    rustls::{ClientConfig, RootCertStore, crypto::ring, pki_types::ServerName},
};

use crate::text;

/// Twenty titles from Steam are about 8 KB.
const MOST_BYTES: usize = 128 * 1024;
/// For the whole exchange, from looking up the name to the last byte.
const PATIENCE: Duration = Duration::from_secs(10);
const TITLE_CHARS: usize = 150;
const LINK_BYTES: usize = 500;

/// Every site that this server can ask. **A new one needs a review by `security-engineer`.**
#[derive(Clone, Copy)]
pub enum Site {
    Steam,
}

impl Site {
    pub const fn host(self) -> &'static str {
        match self {
            Site::Steam => "api.steampowered.com",
        }
    }

    /// The only starts that a link may have. Each ends inside the path, in a part of the site
    /// that holds news, because other pages of it can send people elsewhere.
    const fn link_starts(self) -> &'static [&'static str] {
        match self {
            Site::Steam => &[
                "https://store.steampowered.com/news/",
                "https://steamcommunity.com/games/",
                "https://steamcommunity.com/ogg/",
            ],
        }
    }

    /// The link, if people may be offered to open it.
    pub fn link(self, link: &str) -> Option<String> {
        let is_plain = link.len() <= LINK_BYTES
            && link.bytes().all(|b| b.is_ascii_graphic() && !b"\"'<>\\^`{|}".contains(&b));
        let starts_well = self.link_starts().iter().any(|start| link.starts_with(start));
        // What a browser would make of it has to be the same text. That leaves no room for
        // `..`, a port, a name in front of the host, or anything else that is read another way.
        let is_same = || Url::parse(link).is_ok_and(|url| url.as_str() == link);
        (is_plain && starts_well && is_same()).then(|| link.to_owned())
    }
}

/// Asks for something at a site. `path` is never anything that a person or a site wrote.
/// Whatever goes wrong, there is no answer.
pub async fn fetch(site: Site, path: &str) -> Option<Vec<u8>> {
    in_time(PATIENCE, async {
        let stream = TcpStream::connect((site.host(), 443)).await.ok()?;
        let name = ServerName::try_from(site.host()).ok()?;
        let stream = encryption()?.connect(name, stream).await.ok()?;
        get(stream, site, path).await
    })
    .await
}

/// What a title from outside is to people: one plain line. Empty if nothing is left of it.
pub fn title(title: &str) -> Option<String> {
    let line = title.split_whitespace().collect::<Vec<_>>().join(" ");
    let (kept, was_longer) = text::plain(&line, TITLE_CHARS);
    if was_longer {
        return Some(text::plain(&line, TITLE_CHARS - 1).0 + "…");
    }
    (!kept.is_empty()).then_some(kept)
}

async fn in_time<T>(patience: Duration, exchange: impl Future<Output = Option<T>>) -> Option<T> {
    tokio::time::timeout(patience, exchange).await.ok()?
}

/// Says nothing about this server, its version or its people.
async fn get(
    stream: impl AsyncRead + AsyncWrite + Unpin,
    site: Site,
    path: &str,
) -> Option<Vec<u8>> {
    let request = Request::get(path).header(header::HOST, site.host());
    let request = request.body(Empty::<Bytes>::new()).ok()?;
    let (mut sender, connection) = http1::handshake(TokioIo::new(stream)).await.ok()?;
    let exchange = async {
        let response = sender.send_request(request).await.ok()?;
        // Also ends a redirect: nothing here follows one.
        if response.status() != StatusCode::OK {
            return None;
        }
        let body = Limited::new(response.into_body(), MOST_BYTES).collect().await.ok()?;
        Some(body.to_bytes().to_vec())
    };
    alongside(connection, exchange).await
}

/// Works on a connection for as long as it takes to talk over it. It ends with this function.
pub async fn alongside<T>(connection: impl Future, exchange: impl Future<Output = T>) -> T {
    let (mut connection, mut exchange) = (pin!(connection), pin!(exchange));
    let mut is_open = true;
    std::future::poll_fn(|context| {
        is_open = is_open && connection.as_mut().poll(context).is_pending();
        exchange.as_mut().poll(context)
    })
    .await
}

/// Trusts the certificates that count everywhere.
///
/// With `ring`, like the connection to the database. The other choice needs a second library for
/// cryptography, and this one is only marked for not standing up to quantum computers yet.
#[expect(deprecated)]
pub fn encryption() -> Option<TlsConnector> {
    let roots = RootCertStore { roots: webpki_roots::TLS_SERVER_ROOTS.to_vec() };
    let config = ClientConfig::builder_with_provider(Arc::new(ring::default_provider()))
        .with_safe_default_protocol_versions()
        .ok()?
        .with_root_certificates(roots)
        .with_no_client_auth();
    Some(TlsConnector::from(Arc::new(config)))
}

#[cfg(test)]
mod tests {
    use tokio::io::{AsyncReadExt, AsyncWriteExt, DuplexStream, duplex};

    use super::*;

    #[test]
    fn only_steam_is_ever_asked() {
        assert_eq!(Site::Steam.host(), "api.steampowered.com");
    }

    /// Answers one request with these bytes, and returns what was asked.
    async fn answer(mut stream: DuplexStream, reply: Vec<u8>) -> String {
        let mut asked = Vec::new();
        while !asked.ends_with(b"\r\n\r\n") {
            asked.push(stream.read_u8().await.unwrap());
        }
        // The other side may have heard enough before the end.
        let _ = stream.write_all(&reply).await;
        String::from_utf8(asked).unwrap()
    }

    async fn ask(reply: impl Into<Vec<u8>>) -> (Option<Vec<u8>>, String) {
        let (ours, theirs) = duplex(1024);
        let asked = tokio::spawn(answer(theirs, reply.into()));
        let got = get(ours, Site::Steam, "/news?app=1").await;
        (got, asked.await.unwrap())
    }

    #[tokio::test]
    async fn asks_without_saying_who_asks() {
        let (got, asked) = ask("HTTP/1.1 200 OK\r\ncontent-length: 2\r\n\r\nhi").await;
        assert_eq!(got.unwrap(), b"hi");
        assert_eq!(asked, "GET /news?app=1 HTTP/1.1\r\nhost: api.steampowered.com\r\n\r\n");
    }

    #[tokio::test]
    async fn everything_but_a_plain_answer_is_none() {
        for reply in [
            // Even to the same site.
            "HTTP/1.1 302 Found\r\nlocation: https://api.steampowered.com/\r\ncontent-length: 2\r\n\r\nhi",
            "HTTP/1.1 301 Moved\r\nlocation: http://127.0.0.1/\r\ncontent-length: 0\r\n\r\n",
            "HTTP/1.1 403 Forbidden\r\ncontent-length: 2\r\n\r\n{}",
            "HTTP/1.1 500 Oh no\r\ncontent-length: 0\r\n\r\n",
            // It stops in the middle.
            "HTTP/1.1 200 OK\r\ncontent-length: 20\r\n\r\nhi",
            "nonsense",
            "",
        ] {
            assert_eq!(ask(reply).await.0, None, "{reply}");
        }
    }

    #[tokio::test]
    async fn an_answer_can_be_too_large() {
        let reply = |size: usize| {
            let mut reply =
                format!("HTTP/1.1 200 OK\r\ncontent-length: {size}\r\n\r\n").into_bytes();
            reply.resize(reply.len() + size, b'a');
            reply
        };
        assert_eq!(ask(reply(MOST_BYTES)).await.0.unwrap().len(), MOST_BYTES);
        assert_eq!(ask(reply(MOST_BYTES + 1)).await.0, None);
        // Without saying so before.
        let mut endless = b"HTTP/1.1 200 OK\r\n\r\n".to_vec();
        endless.resize(MOST_BYTES * 2, b'a');
        assert_eq!(ask(endless).await.0, None);
    }

    #[tokio::test]
    async fn an_answer_can_be_too_late() {
        let (ours, _theirs) = duplex(1024);
        let never = get(ours, Site::Steam, "/");
        assert_eq!(in_time(Duration::from_millis(50), never).await, None);
        assert_eq!(in_time(PATIENCE, async { Some(1) }).await, Some(1));
    }

    #[test]
    fn a_title_is_one_plain_line() {
        assert_eq!(title("  Version 2.1.28\r\n is\tout ").unwrap(), "Version 2.1.28 is out");
        assert_eq!(title("a\u{202E}b\u{200B}c\0").unwrap(), "abc");
        // Apps show it as it is, so nothing in it does anything.
        let marked = "**<@x>** [a](https://b.example)";
        assert_eq!(title(marked).unwrap(), marked);
        assert_eq!(title(&"é".repeat(150)).unwrap(), "é".repeat(150));
        assert_eq!(title(&"é".repeat(151)).unwrap(), format!("{}…", "é".repeat(149)));
        for empty in ["", " \n ", "\u{200B}\u{3164}"] {
            assert_eq!(title(empty), None);
        }
    }

    #[test]
    fn a_link_leads_to_steams_own_news() {
        for good in [
            "https://store.steampowered.com/news/app/427520/view/553543412010190442",
            "https://store.steampowered.com/news/app/427520?l=english",
            "https://steamcommunity.com/ogg/427520/announcements/detail/553543412010190443",
            "https://steamcommunity.com/games/427520/announcements/detail/1",
        ] {
            assert_eq!(Site::Steam.link(good).as_deref(), Some(good));
        }
    }

    #[test]
    fn a_link_that_only_looks_like_steam_is_none() {
        for bad in [
            "",
            "store.steampowered.com/news/app/1",
            "//store.steampowered.com/news/app/1",
            "http://store.steampowered.com/news/app/1",
            "javascript:alert(1)//store.steampowered.com/news/",
            "steam://run/1",
            "https://steamstore-a.akamaihd.net/news/externalpost/steam_community_announcements/1",
            "https://store.steampowered.com.evil.example/news/app/1",
            "https://store-steampowered.com/news/app/1",
            "https://evilstore.steampowered.com/news/app/1",
            "https://evil.store.steampowered.com/news/app/1",
            "https://www.steamcommunity.com/games/1",
            "https://steamcomrnunity.com/games/1",
            "https://steamcommunity.com.ru/games/1",
            "https://steamcommunity.co/games/1",
            "https://store.steampowered.com@evil.example/news/app/1",
            "https://ann:b@store.steampowered.com/news/app/1",
            "https://evil.example/https://store.steampowered.com/news/app/1",
            "https://evil.example\\@store.steampowered.com/news/app/1",
            "https://evil.example#@store.steampowered.com/news/app/1",
            "https:\\\\store.steampowered.com\\news\\app\\1",
            "https:/store.steampowered.com/news/app/1",
            "https:store.steampowered.com/news/app/1",
            "https://store.steampowered.com:8443/news/app/1",
            "https://store.steampowered.com./news/app/1",
            "https://ѕtore.steampowered.com/news/app/1",
            "https://store。steampowered.com/news/app/1",
            "https://steamcommunіty.com/games/1",
            "https://xn--steamcommunty-53i.com/games/1",
            "https://store.steampowered.com%2eevil.example/news/app/1",
            "HTTPS://STORE.STEAMPOWERED.COM/news/app/1",
            " https://store.steampowered.com/news/app/1",
            "https://store.steampowered.com/news/app/1\n",
            "https://store.steam\tpowered.com/news/app/1",
            "https://store.steampowered.com/news/app/1\u{202E}",
            // These pages of Steam lead elsewhere.
            "https://steamcommunity.com/linkfilter/?u=https://evil.example",
            "https://steamcommunity.com/games/../linkfilter/?u=https://evil.example",
            "https://steamcommunity.com/games/%2e%2e/linkfilter/?u=https://evil.example",
            "https://steamcommunity.com/games/%2E./linkfilter/?u=https://evil.example",
            "https://store.steampowered.com/login/?redir=evil",
            "https://store.steampowered.com/newsletter",
        ] {
            assert_eq!(Site::Steam.link(bad), None, "{bad}");
        }
        let long = format!("https://store.steampowered.com/news/{}", "a".repeat(500));
        assert_eq!(Site::Steam.link(&long), None);
    }
}
