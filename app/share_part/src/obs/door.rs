//! Reads the web requests that OBS sends, and decides which ones to answer.
//!
//! Every program and every web page on this computer can reach us, so a request counts only
//! with the password, and never when a browser sent it for a page.

use std::io::{self, Read, Write};
use std::net::{Shutdown, TcpStream};
use std::time::{Duration, Instant};

use subtle::ConstantTimeEq;

use crate::protocol::Password;

const LONGEST_HEAD: usize = 8 * 1024;
const LONGEST_BODY: usize = 32 * 1024;

/// How long a whole request may take.
const PATIENCE: Duration = Duration::from_secs(2);

/// How long the other side may take to close the connection after our answer.
const CLOSING: Duration = Duration::from_millis(500);

/// How a connection with RTMP begins. No web request does, so no web page can send it.
const RTMP: u8 = 3;

/// Where OBS sends to.
pub const PATH: &str = "/obs";

/// The stream that OBS then has. There is only ever one, so its name says nothing.
pub const STREAM_PATH: &str = "/obs/stream";

#[derive(Debug, PartialEq)]
pub enum Request {
    /// Start a stream, with this offer (SDP).
    Start(String),
    /// End it.
    End,
}

/// Why a request gets no more than a number.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Refusal {
    Malformed,
    WrongPassword,
    /// None at all. A web page can cause that too, but not with a `POST`: then it is OBS.
    NoPassword {
        is_obs: bool,
    },
    /// OBS speaks RTMP, because another service is chosen there.
    OtherService,
    /// From a web page, or for another address.
    Foreign,
    UnknownPath,
    UnknownMethod,
    TooSlow,
    TooLong,
    /// There is a stream already.
    Busy,
    /// Not what we can use, such as another codec.
    Unusable,
    /// Too many wrong passwords.
    TooMany,
}

impl Refusal {
    fn status(self) -> &'static str {
        match self {
            Self::Malformed | Self::OtherService => "400 Bad Request",
            Self::WrongPassword | Self::NoPassword { .. } => "401 Unauthorized",
            Self::Foreign => "403 Forbidden",
            Self::UnknownPath => "404 Not Found",
            Self::UnknownMethod => "405 Method Not Allowed",
            Self::TooSlow => "408 Request Timeout",
            Self::Busy => "409 Conflict",
            Self::TooLong => "413 Content Too Large",
            Self::Unusable => "415 Unsupported Media Type",
            Self::TooMany => "429 Too Many Requests",
        }
    }
}

/// Reads one request, and checks all of it.
pub fn read(stream: &mut TcpStream, port: u16, password: &Password) -> Result<Request, Refusal> {
    let deadline = Instant::now() + PATIENCE;
    let mut data = Vec::new();
    let end = loop {
        let end = data.windows(4).position(|bytes| bytes == b"\r\n\r\n");
        if end.unwrap_or(data.len()) > LONGEST_HEAD {
            return Err(Refusal::TooLong);
        }
        if let Some(end) = end {
            break end;
        }
        read_more(stream, &mut data, deadline)?;
        if data.first() == Some(&RTMP) {
            return Err(Refusal::OtherService);
        }
    };
    let head = Head::parse(&data[..end])?;
    let length = head.check(port, password)?;
    let is_end = head.method == "DELETE";
    let body = end + 4;
    while data.len() < body + length {
        read_more(stream, &mut data, deadline)?;
    }
    if is_end {
        return Ok(Request::End);
    }
    let offer = String::from_utf8(data[body..body + length].to_vec());
    offer.map(Request::Start).map_err(|_| Refusal::Malformed)
}

fn read_more(stream: &mut TcpStream, data: &mut Vec<u8>, deadline: Instant) -> Result<(), Refusal> {
    let left = deadline.saturating_duration_since(Instant::now());
    if left.is_zero() || stream.set_read_timeout(Some(left)).is_err() {
        return Err(Refusal::TooSlow);
    }
    let mut buffer = [0; 4096];
    match stream.read(&mut buffer) {
        Ok(0) => Err(Refusal::Malformed),
        Ok(count) => {
            data.extend(&buffer[..count]);
            Ok(())
        }
        Err(error) if error.kind() == io::ErrorKind::Interrupted => Ok(()),
        Err(_) => Err(Refusal::TooSlow),
    }
}

struct Head<'a> {
    method: &'a str,
    path: &'a str,
    fields: Vec<(&'a str, &'a str)>,
}

impl<'a> Head<'a> {
    fn parse(data: &'a [u8]) -> Result<Self, Refusal> {
        let text = std::str::from_utf8(data).map_err(|_| Refusal::Malformed)?;
        let mut lines = text.split("\r\n");
        let mut first = lines.next().unwrap_or_default().split(' ');
        let (Some(method), Some(path), Some("HTTP/1.1"), None) =
            (first.next(), first.next(), first.next(), first.next())
        else {
            return Err(Refusal::Malformed);
        };
        let fields = lines
            .map(|line| line.split_once(':').map(|(name, value)| (name, value.trim())))
            .collect::<Option<_>>()
            .ok_or(Refusal::Malformed)?;
        Ok(Self { method, path, fields })
    }

    /// The field with this name. An error if there are two, because someone could read the
    /// other one.
    fn field(&self, name: &str) -> Result<Option<&'a str>, Refusal> {
        let mut found = self.fields.iter().filter(|field| field.0.eq_ignore_ascii_case(name));
        match (found.next(), found.next()) {
            (_, Some(_)) => Err(Refusal::Malformed),
            (field, None) => Ok(field.map(|field| field.1)),
        }
    }

    /// Checks everything but the body, and returns how long that is.
    fn check(&self, port: u16, password: &Password) -> Result<usize, Refusal> {
        // A page's own name can be made to lead here, so the name must be ours too.
        let host = self.field("Host")?.unwrap_or_default();
        let is_ours =
            ["127.0.0.1", "localhost"].iter().any(|name| host == format!("{name}:{port}"));
        if !is_ours || self.field("Origin")?.is_some() {
            return Err(Refusal::Foreign);
        }
        let given = self.field("Authorization")?.and_then(|value| value.strip_prefix("Bearer "));
        let Some(given) = given else {
            return Err(Refusal::NoPassword { is_obs: self.method == "POST" });
        };
        if !password.is(given) {
            return Err(Refusal::WrongPassword);
        }
        match (self.path, self.method) {
            (PATH, "POST") => {}
            (STREAM_PATH, "DELETE") => return Ok(0),
            (PATH | STREAM_PATH, _) => return Err(Refusal::UnknownMethod),
            _ => return Err(Refusal::UnknownPath),
        }
        if self.field("Content-Type")? != Some("application/sdp") {
            return Err(Refusal::Unusable);
        }
        // We know no other way to say how long the body is.
        if self.field("Transfer-Encoding")?.is_some() {
            return Err(Refusal::Malformed);
        }
        let length = self.field("Content-Length")?.and_then(|value| value.parse().ok());
        match length.ok_or(Refusal::Malformed)? {
            length if length > LONGEST_BODY => Err(Refusal::TooLong),
            length => Ok(length),
        }
    }
}

impl Password {
    fn is(&self, given: &str) -> bool {
        self.0.as_bytes().ct_eq(given.as_bytes()).into()
    }
}

/// Answers a request. If that fails, OBS has gone.
pub fn answer(stream: &mut TcpStream, result: Result<Option<&str>, Refusal>) {
    let (status, more, body) = match result {
        Ok(Some(answer)) => {
            let more = format!("Content-Type: application/sdp\r\nLocation: {STREAM_PATH}\r\n");
            ("201 Created", more, answer)
        }
        Ok(None) => ("200 OK", String::new(), ""),
        Err(refusal) => (refusal.status(), String::new(), ""),
    };
    let length = body.len();
    let text = format!(
        "HTTP/1.1 {status}\r\n{more}Content-Length: {length}\r\nConnection: close\r\n\r\n{body}"
    );
    let _ = stream.set_write_timeout(Some(PATIENCE));
    let _ = stream.write_all(text.as_bytes());
    // Closing it with something left to read would take our answer back.
    let _ = stream.shutdown(Shutdown::Write);
    let _ = stream.set_read_timeout(Some(CLOSING));
    let mut rest = stream.take((LONGEST_HEAD + LONGEST_BODY) as u64);
    let start = Instant::now();
    let mut buffer = [0; 4096];
    while start.elapsed() < CLOSING && matches!(rest.read(&mut buffer), Ok(count) if count > 0) {}
}

/// Slows down whoever tries passwords.
#[derive(Default)]
pub struct Tries {
    wrong: Vec<Instant>,
}

impl Tries {
    const MOST: usize = 10;
    const MINUTE: Duration = Duration::from_secs(60);

    pub fn may_try(&mut self, now: Instant) -> bool {
        self.wrong.retain(|at| now.duration_since(*at) < Self::MINUTE);
        self.wrong.len() < Self::MOST
    }

    pub fn was_wrong(&mut self, now: Instant) {
        self.wrong.push(now);
    }
}

#[cfg(test)]
mod tests {
    use std::net::TcpListener;
    use std::thread;

    use super::*;

    const PORT: u16 = 47009;

    /// What OBS 32.2 sends, with this changed.
    fn request(changed: &[(&str, Option<&str>)]) -> String {
        let mut fields = vec![
            ("Host", "127.0.0.1:47009"),
            ("Accept", "*/*"),
            ("Content-Type", "application/sdp"),
            ("Authorization", "Bearer right"),
            ("User-Agent", "Mozilla/5.0 (OBS-Studio/32.2.0; Linux x86_64; en-US)"),
            ("Content-Length", "5"),
        ];
        let mut first = "POST /obs HTTP/1.1";
        for (name, value) in changed {
            if name.is_empty() {
                first = value.unwrap();
                continue;
            }
            fields.retain(|field| field.0 != *name);
            fields.extend(value.map(|value| (*name, value)));
        }
        let fields: String =
            fields.iter().map(|(name, value)| format!("{name}: {value}\r\n")).collect();
        format!("{first}\r\n{fields}\r\noffer")
    }

    fn read_parts(parts: Vec<Vec<u8>>, pause: Duration) -> Result<Request, Refusal> {
        let door = TcpListener::bind("127.0.0.1:0").unwrap();
        let mut obs = TcpStream::connect(door.local_addr().unwrap()).unwrap();
        let (mut stream, _) = door.accept().unwrap();
        let writer = thread::spawn(move || {
            for part in parts {
                let _ = obs.write_all(&part);
                thread::sleep(pause);
            }
            obs
        });
        let result = read(&mut stream, PORT, &Password("right".into()));
        drop(writer);
        result
    }

    fn read_text(text: &str) -> Result<Request, Refusal> {
        read_parts(vec![text.into()], Duration::ZERO)
    }

    #[test]
    fn takes_what_obs_sends() {
        let start = Ok(Request::Start("offer".into()));
        assert_eq!(read_text(&request(&[])), start);
        assert_eq!(read_text(&request(&[("Host", Some("localhost:47009"))])), start);
        let bytes = request(&[]).into_bytes().chunks(20).map(<[u8]>::to_vec).collect();
        assert_eq!(read_parts(bytes, Duration::from_millis(5)), start);
        let end = request(&[("", Some("DELETE /obs/stream HTTP/1.1")), ("Content-Length", None)]);
        assert_eq!(read_text(&end), Ok(Request::End));
    }

    #[test]
    fn refuses_everything_else() {
        use Refusal::*;
        let long = "x".repeat(LONGEST_HEAD);
        for (name, value, refusal) in [
            ("Authorization", None, NoPassword { is_obs: true }),
            ("Authorization", Some("Bearer wrong"), WrongPassword),
            ("Authorization", Some("Bearer righ"), WrongPassword),
            ("Authorization", Some("Bearer right2"), WrongPassword),
            ("Authorization", Some("right"), NoPassword { is_obs: true }),
            ("Origin", Some("https://a.example"), Foreign),
            ("Origin", Some("null"), Foreign),
            ("Host", None, Foreign),
            ("Host", Some("a.example:47009"), Foreign),
            ("Host", Some("127.0.0.1"), Foreign),
            ("Host", Some("127.0.0.1:80"), Foreign),
            ("host", Some("127.0.0.1:47009"), Malformed),
            ("Content-Type", Some("text/plain"), Unusable),
            ("Content-Length", None, Malformed),
            ("Content-Length", Some("-1"), Malformed),
            ("Content-Length", Some("40000"), TooLong),
            ("Transfer-Encoding", Some("chunked"), Malformed),
            ("Long", Some(&long), TooLong),
            ("", Some("GET /obs HTTP/1.1"), UnknownMethod),
            ("", Some("OPTIONS /obs HTTP/1.1"), UnknownMethod),
            ("", Some("DELETE /obs HTTP/1.1"), UnknownMethod),
            ("", Some("POST /obs/stream HTTP/1.1"), UnknownMethod),
            ("", Some("POST / HTTP/1.1"), UnknownPath),
            ("", Some("POST /obs HTTP/1.0"), Malformed),
            ("", Some("POST"), Malformed),
        ] {
            let text = request(&[(name, value)]);
            assert_eq!(read_text(&text), Err(refusal), "{name}: {:.40}", value.unwrap_or("none"));
        }
    }

    #[test]
    fn knows_the_other_way_that_obs_sends() {
        let mut hello = vec![RTMP];
        hello.resize(1537, 0);
        assert_eq!(read_parts(vec![hello], Duration::ZERO), Err(Refusal::OtherService));
    }

    #[test]
    fn says_nothing_about_paths_without_the_password() {
        let text = request(&[("", Some("GET /secret HTTP/1.1")), ("Authorization", None)]);
        assert_eq!(read_text(&text), Err(Refusal::NoPassword { is_obs: false }));
    }

    #[test]
    fn does_not_wait_for_slow_requests() {
        let start = Instant::now();
        let slow = request(&[]).into_bytes().chunks(1).map(<[u8]>::to_vec).collect();
        assert_eq!(read_parts(slow, Duration::from_millis(50)), Err(Refusal::TooSlow));
        assert!(start.elapsed() < PATIENCE * 2);
    }

    #[test]
    fn slows_down_guessing() {
        let now = Instant::now();
        let mut tries = Tries::default();
        for _ in 0..Tries::MOST {
            assert!(tries.may_try(now));
            tries.was_wrong(now);
        }
        assert!(!tries.may_try(now));
        assert!(tries.may_try(now + Tries::MINUTE));
    }
}
