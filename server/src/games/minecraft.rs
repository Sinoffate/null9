//! The status request that Minecraft Java answers for its own list of servers.
//! <https://minecraft.wiki/w/Java_Edition_protocol/Server_List_Ping>

use std::io::{Error, ErrorKind, Result};

use serde::Deserialize;
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::TcpStream,
};

use super::ask::Answer;

/// The longest text that the protocol allows is 32767 characters of up to 4 bytes.
const MOST_BYTES: usize = 32_767 * 4;

#[derive(Deserialize)]
struct Status {
    players: Option<Players>,
}

#[derive(Deserialize)]
struct Players {
    online: i64,
    max: i64,
    #[serde(default)]
    sample: Option<Vec<Player>>,
}

#[derive(Deserialize)]
struct Player {
    name: Option<String>,
}

pub async fn ask(address: &str) -> Result<Answer> {
    let (host, port) = address.rsplit_once(':').ok_or(ErrorKind::InvalidInput)?;
    let port: u16 = port.parse().map_err(|_| ErrorKind::InvalidInput)?;
    let mut stream = TcpStream::connect(address).await?;

    // Version 47, where to, and that a status request follows.
    let mut hello = vec![0, 47];
    number(host.len(), &mut hello);
    hello.extend(host.as_bytes());
    hello.extend(port.to_be_bytes());
    hello.push(1);
    let mut request = Vec::new();
    number(hello.len(), &mut request);
    request.extend(hello);
    request.extend([1, 0]);
    stream.write_all(&request).await?;

    let _length = read_number(&mut stream).await?;
    if read_number(&mut stream).await? != 0 {
        return Err(ErrorKind::InvalidData.into());
    }
    let length = read_number(&mut stream).await?;
    if length > MOST_BYTES {
        return Err(Error::new(ErrorKind::InvalidData, "the answer is too long"));
    }
    let mut status = vec![0; length];
    stream.read_exact(&mut status).await?;
    let status: Status = serde_json::from_slice(&status)?;
    let Some(players) = status.players else { return Ok(Answer::default()) };
    let names = players.sample.unwrap_or_default().into_iter().filter_map(|player| player.name);
    Ok(Answer {
        players: players.online.try_into().ok(),
        most_players: players.max.try_into().ok(),
        map: None,
        names: names.collect(),
    })
}

/// Seven bits at a time, the lowest first.
fn number(mut value: usize, to: &mut Vec<u8>) {
    while value > 0x7F {
        to.push(value as u8 | 0x80);
        value >>= 7;
    }
    to.push(value as u8);
}

async fn read_number(stream: &mut TcpStream) -> Result<usize> {
    let mut value = 0;
    for place in 0..5 {
        let byte = stream.read_u8().await?;
        value |= usize::from(byte & 0x7F) << (7 * place);
        if byte & 0x80 == 0 {
            return Ok(value);
        }
    }
    Err(ErrorKind::InvalidData.into())
}
