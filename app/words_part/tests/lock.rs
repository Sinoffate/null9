//! What the locked program can reach. Each attempt also runs without the lock, where it has
//! to work. Otherwise the test would prove nothing.

use std::{
    env, fs,
    io::{ErrorKind, Read, Write},
    net::{TcpListener, ToSocketAddrs, UdpSocket},
    path::{Path, PathBuf},
    process::{Command, Stdio},
    time::{Duration, Instant},
};

use words_part::{Stop, launch, wire::Picture};

const REAL_PROGRAM: &str = env!("CARGO_BIN_EXE_null9-words");

/// `cargo test` builds the examples next to the program.
fn break_out() -> PathBuf {
    let name = format!("break_out{}", env::consts::EXE_SUFFIX);
    Path::new(REAL_PROGRAM).with_file_name("examples").join(name)
}

fn picture() -> Picture {
    Picture { width: 1, height: 1, pixels: vec![0] }
}

/// Whether it got out while the launcher had it locked in.
fn gets_out(what: &str, with: &str) -> bool {
    let patience = Duration::from_secs(10);
    match launch::talk(&break_out(), &["locked", what, with], picture(), patience) {
        Ok(got_out) => got_out == b"1",
        // On Linux, the first forbidden call ends the program.
        Err(Stop::Ended) => false,
        Err(stop) => panic!("{what}: {stop:?}"),
    }
}

fn works_when_free(what: &str, with: &str) -> bool {
    let output = Command::new(break_out()).args(["free", what, with]).output().unwrap().stdout;
    output == [b'L', 0, 1, 0, 0, 0, b'1']
}

fn is_locked_out_of(what: &str, with: &str) {
    assert!(works_when_free(what, with), "{what} doesn't even work without the lock");
    assert!(!gets_out(what, with), "{what} got out");
}

/// If this fails, the others prove nothing: the program would not even start.
#[test]
fn a_locked_program_can_answer() {
    assert!(gets_out("nothing", ""));
}

#[test]
fn it_reaches_no_files() {
    let folder = env::temp_dir().join(format!("null9-words-{}", std::process::id()));
    fs::create_dir_all(&folder).unwrap();
    let private = folder.join("private.txt");
    fs::write(&private, "private").unwrap();
    is_locked_out_of("read", private.to_str().unwrap());
    is_locked_out_of("list", folder.to_str().unwrap());
    let new = folder.join("new.txt");
    is_locked_out_of("write", new.to_str().unwrap());
    fs::remove_file(&new).unwrap();
    assert!(!gets_out("write", new.to_str().unwrap()));
    assert_eq!(fs::metadata(&new).unwrap_err().kind(), ErrorKind::NotFound);
    fs::remove_dir_all(&folder).unwrap();
}

#[test]
fn it_reaches_no_network() {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    is_locked_out_of("connect", &listener.local_addr().unwrap().to_string());
    // On Windows, sending into nowhere can look like success, so count what arrives.
    let socket = UdpSocket::bind("127.0.0.1:0").unwrap();
    socket.set_read_timeout(Some(Duration::from_millis(500))).unwrap();
    let address = socket.local_addr().unwrap().to_string();
    assert!(works_when_free("send", &address));
    assert!(socket.recv(&mut [0; 8]).is_ok());
    gets_out("send", &address);
    assert!(socket.recv(&mut [0; 8]).is_err());
}

/// Windows treats this computer and the internet differently. Only GitHub's machines are sure
/// to have a way there.
#[test]
fn it_does_not_reach_the_internet() {
    if env::var_os("GITHUB_ACTIONS").is_some() {
        // Looked up out here, because a program that can't look up names could still connect.
        let mut addresses = "github.com:443".to_socket_addrs().unwrap();
        let address = addresses.find(|address| address.is_ipv4()).unwrap();
        is_locked_out_of("connect", &address.to_string());
        is_locked_out_of("connect", "github.com:443");
    }
}

#[test]
fn it_starts_no_program() {
    let harmless = if cfg!(windows) { r"C:\Windows\System32\whoami.exe" } else { "/bin/true" };
    is_locked_out_of("start", harmless);
}

#[test]
fn it_does_not_reach_other_programs() {
    is_locked_out_of("look", &std::process::id().to_string());
}

#[test]
fn it_makes_no_new_machine_code() {
    is_locked_out_of("code", "");
}

#[test]
fn it_gets_only_so_much_memory() {
    is_locked_out_of("memory", "");
}

#[test]
fn it_does_not_see_our_environment() {
    is_locked_out_of("environment", "PATH");
}

#[test]
fn a_program_that_hangs_is_ended() {
    let start = Instant::now();
    let patience = Duration::from_millis(500);
    let hang = ["locked", "hang", ""];
    let answer = launch::talk(&break_out(), &hang, picture(), patience);
    assert_eq!(answer.unwrap_err(), Stop::TooLong);
    assert!(start.elapsed() < Duration::from_secs(3));
}

/// A program that Windows has not locked in refuses to work. On Linux it locks itself in.
#[test]
fn the_real_program_never_works_unlocked() {
    let mut program = Command::new(REAL_PROGRAM)
        .args(["locked", "0"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    let mut said = Vec::new();
    if cfg!(windows) {
        program.stdout.take().unwrap().read_to_end(&mut said).unwrap();
        assert!(said.is_empty());
    } else {
        let mut first = [0];
        program.stdout.as_mut().unwrap().read_exact(&mut first).unwrap();
        let status = fs::read_to_string(format!("/proc/{}/status", program.id())).unwrap();
        assert!(status.contains("Seccomp:\t2"), "{status}");
        assert!(status.contains("NoNewPrivs:\t1"), "{status}");
        let _ = program.stdin.take().unwrap().write_all(&[0]);
    }
    program.wait().unwrap();
}
