//! What a panic leaves in the log. Alone in this file, because a panic hook holds for the whole
//! program.

use std::{
    io::Write,
    sync::{Arc, Mutex},
};

#[derive(Clone, Default)]
struct Lines(Arc<Mutex<Vec<u8>>>);

impl Write for Lines {
    fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
        self.0.lock().unwrap().write(bytes)
    }
    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

#[tokio::test]
async fn a_panic_leaves_its_place_and_not_its_message() {
    let lines = Lines::default();
    let writer = lines.clone();
    tracing_subscriber::fmt().with_ansi(false).with_writer(move || writer.clone()).init();
    let normal = std::panic::take_hook();
    null9_server::log_panics();
    let crashed = tokio::spawn(async { panic!("{}", "a private message") }).await;
    std::panic::set_hook(normal);

    let error = null9_server::error::Error::from(crashed.unwrap_err());
    let error = format!("{error:?}");
    assert!(error.contains("crashed") && !error.contains("private"), "{error}");
    let log = String::from_utf8(lines.0.lock().unwrap().clone()).unwrap();
    assert!(log.contains("tests/panic_log.rs:") && !log.contains("private"), "{log}");
}
