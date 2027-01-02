//! The program that asks the game servers in the host's list. It runs in a container of its
//! own, without a secret, the database or any control over Docker, because it reads what
//! strangers may send.

use std::{io, path::Path, time::Duration};

use futures_util::future::join_all;
use time::OffsetDateTime;
use tokio::{
    fs,
    time::{MissedTickBehavior, interval, timeout},
};

use super::{
    Health, Shown,
    list::{Listed, Protocol},
    minecraft, valve,
};

const EVERY: Duration = Duration::from_secs(30);
const PATIENCE: Duration = Duration::from_secs(5);
/// Packets can get lost.
const TRIES: usize = 3;

/// What a game server said about itself.
#[derive(Debug, Default, PartialEq)]
pub struct Answer {
    pub players: Option<u32>,
    pub most_players: Option<u32>,
    pub map: Option<String>,
    pub names: Vec<String>,
}

/// Writes the answers to this folder twice a minute, until the program is stopped.
pub async fn run(list: Vec<Listed>, folder: &Path) -> Result<(), String> {
    tracing::info!(game_servers = list.len(), "asking game servers");
    let mut clock = interval(EVERY);
    clock.set_missed_tick_behavior(MissedTickBehavior::Delay);
    let mut has_failed = false;
    let mut last: Vec<Option<OffsetDateTime>> = vec![None; list.len()];
    loop {
        clock.tick().await;
        let mut shown = once(&list).await;
        for (game, last) in shown.iter_mut().zip(&mut last) {
            *last = game.last_answer_at.or(*last);
            game.last_answer_at = *last;
        }
        let result = save(&shown, folder).await;
        if let (Err(error), false) = (&result, has_failed) {
            tracing::warn!(%error, "could not save the answers, trying again");
        }
        has_failed = result.is_err();
    }
}

/// Asks all of them, at the same time.
pub async fn once(list: &[Listed]) -> Vec<Shown> {
    join_all(list.iter().map(show)).await
}

async fn show(listed: &Listed) -> Shown {
    let answer = ask(listed).await;
    let shown = Shown {
        id: listed.id.clone(),
        name: listed.name.clone(),
        game: listed.game.clone(),
        protocol: listed.ask.as_ref().map(|(protocol, _)| *protocol),
        join: listed.join.clone(),
        state: match (&listed.ask, &answer) {
            (None, _) => Health::Unknown,
            (Some(_), Some(_)) => Health::Up,
            (Some(_), None) => Health::Down,
        },
        last_answer_at: answer.is_some().then(OffsetDateTime::now_utc),
        players: None,
        most_players: None,
        map: None,
        player_names: None,
    };
    let Some(answer) = answer else { return shown };
    let shown = Shown { map: answer.map, ..shown };
    let shown = if listed.show_count {
        Shown { players: answer.players, most_players: answer.most_players, ..shown }
    } else {
        shown
    };
    Shown { player_names: listed.show_names.then_some(answer.names), ..shown }.tidy()
}

async fn ask(listed: &Listed) -> Option<Answer> {
    let (protocol, address) = listed.ask.as_ref()?;
    for _ in 0..TRIES {
        let answer = async {
            match protocol {
                Protocol::Minecraft => minecraft::ask(address).await,
                Protocol::Valve => valve::ask(address, listed.show_names).await,
            }
        };
        match timeout(PATIENCE, answer).await {
            Ok(Ok(answer)) => return Some(answer),
            // Only the kind: the rest can repeat what a stranger sent.
            Ok(Err(error)) => tracing::debug!(id = listed.id, kind = %error.kind(), "no answer"),
            Err(_) => tracing::debug!(id = listed.id, "no answer in time"),
        }
    }
    None
}

/// Never leaves half a file for the server to read.
async fn save(shown: &[Shown], folder: &Path) -> io::Result<()> {
    let new = folder.join("new");
    fs::write(&new, serde_json::to_vec(shown)?).await?;
    fs::rename(new, folder.join("game-servers.json")).await
}

#[cfg(test)]
mod tests {
    use tokio::{
        io::{AsyncReadExt, AsyncWriteExt},
        net::{TcpListener, UdpSocket},
    };

    use super::*;

    /// Listens as a Minecraft server would, and gives this answer to everyone.
    async fn minecraft(answer: Vec<u8>) -> String {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap().to_string();
        tokio::spawn(async move {
            while let Ok((mut stream, _)) = listener.accept().await {
                let mut request = [0; 100];
                let _ = stream.read(&mut request).await;
                let _ = stream.write_all(&answer).await;
            }
        });
        address
    }

    fn number(mut value: usize) -> Vec<u8> {
        let mut bytes = Vec::new();
        while value > 0x7F {
            bytes.push(value as u8 | 0x80);
            value >>= 7;
        }
        bytes.push(value as u8);
        bytes
    }

    fn status(json: &str) -> Vec<u8> {
        let content = [vec![0], number(json.len()), json.into()].concat();
        [number(content.len()), content].concat()
    }

    /// Gives these packets to whoever shows the right number, and that number to others.
    async fn valve(info: Vec<Vec<u8>>, names: Vec<Vec<u8>>) -> String {
        let socket = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        let address = socket.local_addr().unwrap().to_string();
        tokio::spawn(async move {
            let mut packet = [0; 100];
            while let Ok((length, from)) = socket.recv_from(&mut packet).await {
                let packet = &packet[..length];
                let answer = match (packet[4], packet.ends_with(b"1234")) {
                    (b'T', true) => &info,
                    (b'U', true) => &names,
                    _ => &vec![b"\xFF\xFF\xFF\xFFA1234".to_vec()],
                };
                for part in answer {
                    socket.send_to(part, from).await.unwrap();
                }
            }
        });
        address
    }

    fn info(folder: &str, players: u8, bots: u8, tags: &str) -> Vec<u8> {
        let mut info = b"\xFF\xFF\xFF\xFFI\x11Ours\0A map\0".to_vec();
        info.extend([folder.as_bytes(), b"\0A game\0\x01\x02"].concat());
        info.extend([players, 64, bots]);
        // A port, a Steam id and tags come after the version.
        info.extend(b"dl\0\x011.0\0\xB1\x01\x02\x01\x02\x03\x04\x05\x06\x07\x08");
        info.extend([tags.as_bytes(), b"\0\x01\x02\x03\x04\x05\x06\x07\x08"].concat());
        info
    }

    fn player(name: &str) -> Vec<u8> {
        [b"\0", name.as_bytes(), b"\0\x01\x02\x03\x04\x01\x02\x03\x04"].concat()
    }

    fn listed(protocol: Protocol, address: String) -> Listed {
        Listed {
            id: "ours".into(),
            name: "Ours".into(),
            game: None,
            ask: Some((protocol, address)),
            container: None,
            join: None,
            show_names: true,
            show_count: true,
        }
    }

    #[tokio::test]
    async fn reads_a_minecraft_server() {
        let said = r#"{"version": {"name": "1.21", "protocol": 767}, "description": "Hi",
            "players": {"online": 2, "max": 20, "sample": [
                {"name": "Ann", "id": "1"}, {"name": "§aBen\u202e", "id": "2"}]}}"#;
        let mut listed = listed(Protocol::Minecraft, minecraft(status(said)).await);
        let shown = show(&listed).await;
        assert_eq!(
            (shown.state, shown.players, shown.most_players),
            (Health::Up, Some(2), Some(20))
        );
        assert_eq!(shown.player_names.unwrap(), ["Ann", "Ben"]);

        (listed.show_names, listed.show_count) = (false, false);
        let shown = show(&listed).await;
        assert_eq!((shown.players, shown.most_players, &shown.player_names), (None, None, &None));
        let shown = serde_json::to_string(&shown).unwrap();
        assert!(!shown.contains("Ann") && !shown.contains(&listed.ask.unwrap().1), "{shown}");
    }

    #[tokio::test]
    async fn reads_a_minecraft_server_that_hides_its_players() {
        let listed = listed(Protocol::Minecraft, minecraft(status("{}")).await);
        let shown = show(&listed).await;
        assert_eq!((shown.state, shown.players), (Health::Up, None));
    }

    #[tokio::test]
    async fn wrong_answers_from_minecraft_count_as_none() {
        for answer in [
            b"".to_vec(),
            b"HTTP/1.1 400 Bad Request\r\n\r\n".to_vec(),
            vec![0xFF; 100],
            // It says that two billion bytes will follow.
            [vec![1, 0], number(2_000_000_000)].concat(),
            status("not json"),
            status(&"[".repeat(30_000)),
            status(r#"{"players": {"online": "many", "max": 1}}"#),
        ] {
            let listed = listed(Protocol::Minecraft, minecraft(answer.clone()).await);
            assert_eq!(show(&listed).await.state, Health::Down, "{answer:?}");
        }
    }

    #[tokio::test]
    async fn reads_a_server_with_valves_queries() {
        let names = [b"\xFF\xFF\xFF\xFFD\x03".to_vec(), player("Ann"), player(""), player("Ben")];
        let address = valve(vec![info("other", 5, 2, "cp77")], vec![names.concat()]).await;
        let shown = show(&listed(Protocol::Valve, address)).await;
        assert_eq!(
            (shown.state, shown.players, shown.most_players),
            (Health::Up, Some(3), Some(64))
        );
        assert_eq!(shown.map.as_deref(), Some("A map"));
        assert_eq!(shown.player_names.unwrap(), ["Ann", "Ben"]);
    }

    #[tokio::test]
    async fn reads_the_tags_of_rust_and_a_list_in_parts() {
        let whole = [b"\xFF\xFF\xFF\xFFD\x02".to_vec(), player("Ann"), player("Ben")].concat();
        let part = |number: u8, content: &[u8]| {
            [b"\xFE\xFF\xFF\xFF\x07\0\0\0\x02", &[number, 0, 5][..], content].concat()
        };
        // The second one arrives first.
        let names = vec![part(1, &whole[12..]), part(0, &whole[..12])];
        let address = valve(vec![info("rust", 255, 0, "mp400,cp312,ptrak")], names).await;
        let shown = show(&listed(Protocol::Valve, address)).await;
        assert_eq!((shown.players, shown.most_players), (Some(312), Some(400)));
        assert_eq!(shown.player_names.unwrap(), ["Ann", "Ben"]);
    }

    #[tokio::test]
    async fn wrong_answers_to_valves_queries_do_no_harm() {
        let endless = b"\xFF\xFF\xFF\xFFA1234".to_vec();
        let good = info("other", 1, 0, "");
        for answer in [
            vec![b"".to_vec(), b"\xFF".to_vec(), good[..12].to_vec()],
            vec![endless; 50],
            vec![b"\xFE\xFF\xFF\xFF\x07\0\0\0\xFF\xFE\0\0a".to_vec(), good[..5].to_vec()],
        ] {
            let address = valve(answer, vec![]).await;
            let answer = valve::ask(&address, false);
            assert!(!matches!(timeout(Duration::from_millis(500), answer).await, Ok(Ok(_))));
        }
        // The list of names is cut short.
        let names = [b"\xFF\xFF\xFF\xFFD\xFF".to_vec(), player("Ann"), b"\0Be".to_vec()].concat();
        let address = valve(vec![good], vec![names]).await;
        let shown = show(&listed(Protocol::Valve, address)).await;
        assert_eq!((shown.players, shown.player_names.unwrap()), (Some(1), vec!["Ann".to_owned()]));
    }

    #[tokio::test]
    async fn nobody_there_means_down() {
        for protocol in [Protocol::Minecraft, Protocol::Valve] {
            let shown = show(&listed(protocol, "127.0.0.1:9".into())).await;
            assert_eq!(shown.state, Health::Down);
        }
    }
}
