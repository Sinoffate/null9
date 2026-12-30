//! A program that is killed at any moment, also in the middle of a write.

mod common;

use std::{
    io::{BufRead as _, BufReader, Write as _},
    path::Path,
    process::{Command, Stdio},
    time::Duration,
};

use common::{ANN, App, FILE_KEY, NOW, PAIR, Server, TESS, person, talk};
use null9_call_keys::Identity;
use null9_messages::{Content, Error, Messages, Next};

const FILE: &str = "NULL9_TEST_FILE";
const NAMES: &str = "NULL9_TEST_NAMES";

/// Not a test of its own: the program that gets killed. It writes messages without end, and
/// prints each one that is safe in the file.
#[test]
#[ignore = "started by the test below"]
fn writes_until_it_is_killed() {
    let (Ok(path), Ok(names)) = (std::env::var(FILE), std::env::var(NAMES)) else { return };
    let names: Vec<_> = names.split(' ').collect();
    let identity: Identity = names[0].parse().unwrap();
    let id = names[1].parse().unwrap();
    let saved = std::fs::read(format!("{path}.key")).unwrap();
    let mut messages = Messages::open(Path::new(&path), &FILE_KEY, identity, &saved).unwrap();
    for number in 0..u32::MAX {
        messages.write(id, &Content::text(&number.to_string()), NOW).unwrap();
        println!("safe {number}");
        std::io::stdout().flush().unwrap();
    }
}

#[test]
fn a_kill_in_the_middle_of_a_write_loses_nothing_that_was_safe() {
    let mut server = Server::new();
    let mut ann = person(&mut server, ANN, 1).1.remove(0);
    let mut tess = person(&mut server, TESS, 1).1.remove(0);
    let id = talk(&mut server, PAIR, &mut ann, &[&tess]);
    for pause in [3, 11, 17, 29, 41] {
        let App { messages, identity, device_key, path, saved, events, now } = ann;
        drop(messages);
        let name = path.display().to_string();
        std::fs::write(format!("{name}.key"), &saved).unwrap();
        let mut program = Command::new(std::env::current_exe().unwrap())
            .args(["--ignored", "--exact", "--nocapture", "writes_until_it_is_killed"])
            .env(FILE, &name)
            .env(NAMES, format!("{identity} {id}"))
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let mut lines = BufReader::new(program.stdout.take().unwrap()).lines();
        let is_safe = |line: &String| line.contains("safe ");
        lines.by_ref().map(Result::unwrap).find(is_safe).unwrap();
        std::thread::sleep(Duration::from_millis(pause));
        program.kill().unwrap();
        program.wait().unwrap();
        let safe = 1 + lines.map_while(Result::ok).filter(is_safe).count();
        std::fs::remove_file(format!("{name}.key")).unwrap();

        let messages = Messages::open(&path, &FILE_KEY, identity, &saved).unwrap();
        ann = App { messages, identity, device_key, path, saved, events, now };
        // Only a few of them, so that the test stays short.
        let before = tess.heard().len();
        assert_eq!(ann.messages.next(id, NOW, false).err(), Some(Error::NotCaughtUp));
        assert_eq!(run_all(&mut ann, &mut server, id), Next::Nothing);
        tess.run(&mut server, id);
        let heard = tess.heard().split_off(before);
        assert!(heard.len() >= safe && heard.len() <= safe + 1, "{} of {safe}", heard.len());
        assert!(heard.iter().enumerate().all(|(number, text)| *text == number.to_string()));
    }
}

fn run_all(app: &mut App, server: &mut Server, id: uuid::Uuid) -> Next {
    loop {
        app.read(server, id).unwrap();
        let next = app.messages.next(id, NOW, false).unwrap();
        let Next::Post(post) = next else { return next };
        server.post(id, app.identity, &post).unwrap();
    }
}
