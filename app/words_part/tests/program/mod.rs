//! Talks to the whole program as the app does.
#![allow(dead_code, reason = "each file of tests uses only some of it")]

use std::{
    fs,
    io::Write,
    path::Path,
    process::{Child, Command, Stdio},
};

pub const PROGRAM: &str = env!("CARGO_BIN_EXE_null9-words");

pub struct Grey {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

/// One of the pictures in `tests/pictures`: "P5", the sizes and 255, then the pixels.
pub fn picture(name: &str) -> Grey {
    let file = fs::read(format!("tests/pictures/{name}.pgm")).unwrap();
    let start = file.iter().enumerate().filter(|(_, byte)| byte.is_ascii_whitespace());
    let start = start.map(|(place, _)| place).nth(3).unwrap();
    let words = std::str::from_utf8(&file[..start]).unwrap().split_whitespace();
    let words = words.collect::<Vec<_>>();
    assert_eq!((words[0], words[3]), ("P5", "255"));
    let pixels = file[start + 1..].to_vec();
    Grey { width: words[1].parse().unwrap(), height: words[2].parse().unwrap(), pixels }
}

pub fn request(picture: &Grey, language: &str) -> Vec<u8> {
    let mut bytes = vec![language.len() as u8];
    bytes.extend(language.as_bytes());
    bytes.extend(picture.width.to_le_bytes());
    bytes.extend(picture.height.to_le_bytes());
    bytes.extend(&picture.pixels);
    bytes
}

pub fn start(program: &Path) -> Child {
    let pipe = Stdio::piped;
    Command::new(program).stdin(pipe()).stdout(pipe()).stderr(pipe()).spawn().unwrap()
}

/// What it answers. `None` if it says nothing at all. It must never complain.
pub fn send(program: &Path, bytes: &[u8]) -> Option<String> {
    let mut running = start(program);
    // It may end before it has everything.
    let _ = running.stdin.take().unwrap().write_all(bytes);
    let said = running.wait_with_output().unwrap();
    if !said.stderr.is_empty() {
        println!("FOUND {:?} {}", std::thread::current().name(), String::from_utf8_lossy(&said.stderr).trim());
    }
    assert!(said.status.success());
    let (size, words) = said.stdout.split_first_chunk::<4>()?;
    assert_eq!(u32::from_le_bytes(*size) as usize, words.len());
    Some(String::from_utf8(words.to_vec()).unwrap())
}

pub fn read(name: &str, language: &str) -> Option<String> {
    send(Path::new(PROGRAM), &request(&picture(name), language))
}
