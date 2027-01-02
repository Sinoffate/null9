//! The queries of Valve's game servers, which many other games answer too.
//! <https://developer.valvesoftware.com/wiki/Server_queries>

use std::io::{ErrorKind, Result};

use tokio::net::{UdpSocket, lookup_host};

use super::ask::Answer;

const INFO: &[u8] = b"\xFF\xFF\xFF\xFFTSource Engine Query\0";
const PLAYERS: &[u8] = b"\xFF\xFF\xFF\xFFU";
/// A challenge, then an answer in at most this many packets.
const MOST_PACKETS: usize = 40;

pub async fn ask(address: &str, with_names: bool) -> Result<Answer> {
    let address = lookup_host(address).await?.next().ok_or(ErrorKind::NotFound)?;
    let any = if address.is_ipv4() { "0.0.0.0:0" } else { "[::]:0" };
    let socket = UdpSocket::bind(any).await?;
    // From here on, only packets from that address arrive.
    socket.connect(address).await?;
    let info = request(&socket, INFO, b"", b'I').await?;
    let mut answer = read_info(&info).ok_or(ErrorKind::InvalidData)?;
    if with_names && answer.players != Some(0) {
        // Some games never answer this one. The rest still counts.
        let wait = std::time::Duration::from_secs(2);
        let list = request(&socket, PLAYERS, b"\xFF\xFF\xFF\xFF", b'D');
        if let Ok(Ok(list)) = tokio::time::timeout(wait, list).await {
            answer.names = read_names(&list);
        }
    }
    Ok(answer)
}

/// Asks, and once more with the number that a game server may want to see first. That number
/// shows it that nobody forged the sender's address.
async fn request(socket: &UdpSocket, ask: &[u8], empty: &[u8], kind: u8) -> Result<Vec<u8>> {
    socket.send(&[ask, empty].concat()).await?;
    let mut parts = Parts::default();
    let mut packet = [0; 4096];
    for _ in 0..MOST_PACKETS {
        let length = socket.recv(&mut packet).await?;
        let Some(whole) = parts.add(&packet[..length]) else { continue };
        match whole.split_first() {
            Some((b'A', challenge)) if challenge.len() >= 4 => {
                socket.send(&[ask, &challenge[..4]].concat()).await?;
            }
            Some((found, rest)) if *found == kind => return Ok(rest.to_vec()),
            // A late answer to something else.
            _ => {}
        }
    }
    Err(ErrorKind::InvalidData.into())
}

/// Puts an answer together that came in several packets.
#[derive(Default)]
struct Parts {
    id: Option<[u8; 4]>,
    found: Vec<Option<Vec<u8>>>,
}

impl Parts {
    /// What the packet holds, or what it completes. Without the four bytes at the start.
    fn add(&mut self, packet: &[u8]) -> Option<Vec<u8>> {
        let (start, rest) = packet.split_at_checked(4)?;
        if start == b"\xFF\xFF\xFF\xFF" {
            return Some(rest.to_vec());
        }
        if start != b"\xFE\xFF\xFF\xFF" {
            return None;
        }
        // An id, how many there are, which one this is, and the size of the others.
        let (head, content) = rest.split_at_checked(8)?;
        let id = [head[0], head[1], head[2], head[3]];
        let (total, number) = (usize::from(head[4]), usize::from(head[5]));
        // The highest bit means that the answer is compressed, which only very old games do.
        if id[3] & 0x80 != 0 || total > MOST_PACKETS || number >= total {
            return None;
        }
        if self.id != Some(id) || self.found.len() != total {
            (self.id, self.found) = (Some(id), vec![None; total]);
        }
        self.found[number] = Some(content.to_vec());
        let whole = self.found.iter().cloned().collect::<Option<Vec<_>>>()?.concat();
        whole.strip_prefix(b"\xFF\xFF\xFF\xFF").map(<[u8]>::to_vec)
    }
}

struct Reader<'a>(&'a [u8]);

impl Reader<'_> {
    fn bytes<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (taken, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(*taken)
    }

    fn byte(&mut self) -> Option<u8> {
        self.bytes::<1>().map(|[byte]| byte)
    }

    fn text(&mut self) -> Option<String> {
        let end = self.0.iter().position(|byte| *byte == 0)?;
        let text = String::from_utf8_lossy(&self.0[..end]).into_owned();
        self.0 = &self.0[end + 1..];
        Some(text)
    }
}

fn read_info(info: &[u8]) -> Option<Answer> {
    let mut info = Reader(info);
    let _protocol = info.byte()?;
    let name = info.text()?;
    let map = info.text()?;
    let folder = info.text()?;
    let _game = info.text()?;
    let _app = info.bytes::<2>()?;
    let mut players = u32::from(info.byte()?);
    let mut most = u32::from(info.byte()?);
    let bots = u32::from(info.byte()?);
    players = players.saturating_sub(bots);
    // Rust can hold more people than fit in a byte, and has the numbers in its tags too.
    if folder == "rust" {
        for tag in tags(&mut info).unwrap_or_default().split(',') {
            if let Some(number) = tag.strip_prefix("cp").and_then(|n| n.parse().ok()) {
                players = number;
            } else if let Some(number) = tag.strip_prefix("mp").and_then(|n| n.parse().ok()) {
                most = number;
            }
        }
    }
    Some(Answer {
        players: Some(players),
        most_players: Some(most),
        // Valheim repeats its name there.
        map: Some(map).filter(|map| *map != name),
        names: Vec::new(),
    })
}

/// Whatever comes after the number of bots, up to the tags.
fn tags(info: &mut Reader) -> Option<String> {
    let _type_system_password_and_protection = info.bytes::<4>()?;
    let _version = info.text()?;
    let which = info.byte()?;
    if which & 0x80 != 0 {
        info.bytes::<2>()?;
    }
    if which & 0x10 != 0 {
        info.bytes::<8>()?;
    }
    if which & 0x40 != 0 {
        info.bytes::<2>()?;
        info.text()?;
    }
    if which & 0x20 != 0 { info.text() } else { None }
}

fn read_names(list: &[u8]) -> Vec<String> {
    let mut list = Reader(list);
    let many = list.byte().unwrap_or(0);
    let mut names = Vec::new();
    for _ in 0..many {
        // Its place, the name, the score and how long they have played.
        let (Some(_), Some(name), Some(_)) = (list.byte(), list.text(), list.bytes::<8>()) else {
            break;
        };
        // Someone who is still joining has no name yet.
        if !name.is_empty() {
            names.push(name);
        }
    }
    names
}
