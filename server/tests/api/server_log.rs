//! What the server writes to its own log, for whoever looks for a fault.

use std::{
    cell::RefCell,
    io::Write,
    sync::{Arc, Mutex, Once},
    time::Duration,
};

use reqwest::Method;
use serde_json::json;
use sqlx::PgPool;

use crate::common::{PASSWORD, TestServer};

type Lines = Arc<Mutex<Vec<u8>>>;

thread_local! {
    /// Each test and its server share one thread, so this keeps the tests apart.
    static OF_THIS_TEST: RefCell<Option<Lines>> = const { RefCell::new(None) };
}

struct Writer(Option<Lines>);

impl Write for Writer {
    fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
        if let Some(lines) = &self.0 {
            lines.lock().unwrap().extend_from_slice(bytes);
        }
        Ok(bytes.len())
    }
    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

/// Has every server in the tests log. All tests share it: `tracing` can miss lines when one
/// starts to listen while another reaches a line for the first time.
pub fn listen() {
    static ONCE: Once = Once::new();
    ONCE.call_once(|| {
        tracing_subscriber::fmt()
            .with_env_filter("info,null9_server=trace")
            .with_ansi(false)
            .with_writer(|| Writer(OF_THIS_TEST.with_borrow(Clone::clone)))
            .init();
    });
}

/// What was logged in this test since `start`.
pub struct Log(Lines);

impl Log {
    pub fn start() -> Self {
        let lines = Lines::default();
        OF_THIS_TEST.set(Some(lines.clone()));
        Self(lines)
    }

    pub fn text(&self) -> String {
        String::from_utf8(self.0.lock().unwrap().clone()).unwrap()
    }

    /// Waits for a line with all of `parts`.
    pub async fn line(&self, parts: &[&str]) -> String {
        for _ in 0..600 {
            let text = self.text();
            if let Some(line) = text.lines().find(|line| parts.iter().all(|p| line.contains(p))) {
                return line.into();
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        panic!("no line with {parts:?} in:\n{}", self.text());
    }
}

fn number(response: &reqwest::Response) -> String {
    response.headers()["x-request-id"].to_str().unwrap().into()
}

#[sqlx::test]
async fn a_fault_has_the_number_that_the_app_got(db: PgPool) {
    let log = Log::start();
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    sqlx::query("DROP TABLE invites CASCADE").execute(&server.db).await.unwrap();
    let (id, _) = ann.create_server().await;

    let path = format!("/servers/{id}/invites");
    let response = ann.raw(Method::POST, &path).json(&json!({})).send().await.unwrap();
    assert_eq!(response.status(), 500);
    log.line(&[&number(&response), "request failed", "database error 42P01"]).await;
}

#[sqlx::test]
async fn a_request_leaves_its_route_and_nothing_private(db: PgPool) {
    let log = Log::start();
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    ann.say(&channel, "a secret plan").await;

    let request = ann.raw(Method::GET, &format!("/channels/{channel}/messages?before=987654"));
    let response = request.header("x-request-id", "made-up-by-the-app").send().await.unwrap();
    let line = log.line(&[&number(&response), "status="]).await;
    for part in ["GET", "/channels/{channel}/messages", "ms="] {
        assert!(line.contains(part), "{part} is not in {line}");
    }

    let text = log.text();
    let token = ann.token.as_deref().unwrap();
    for private in [PASSWORD, token, "a secret plan", &channel, "987654", "made-up-by-the-app"] {
        assert!(!text.contains(private), "{private} is in the log");
    }
}

#[sqlx::test]
async fn each_request_has_its_own_number(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let first = ann.raw(Method::GET, "/me").send().await.unwrap();
    let second = ann.raw(Method::GET, "/me").send().await.unwrap();
    assert_ne!(number(&first), number(&second));
}

#[sqlx::test]
async fn a_live_connection_says_why_it_ended(db: PgPool) {
    let log = Log::start();
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;

    drop(ann.live(json!({})).await);
    let line = log.line(&["live connection ended", "the app went away"]).await;
    assert!(line.contains("request{id=") && line.contains("kind=\"app\""), "{line}");
    assert!(!line.contains(&ann.id), "{line}");

    let mut wrong = ann.live(json!("nonsense")).await;
    assert_eq!(wrong.next().await, 4000);
    log.line(&["live connection ended", "code=4000"]).await;

    drop(ann.quiet().await);
    log.line(&["live connection ended", "kind=\"phone\""]).await;
}

#[sqlx::test]
async fn a_health_check_is_logged_only_when_it_fails(db: PgPool) {
    let log = Log::start();
    let server = TestServer::start(db).await;
    let check = async || {
        let client = reqwest::Client::builder().no_proxy().build().unwrap();
        client.get(format!("http://{}/healthz", server.address)).send().await.unwrap()
    };
    let response = check().await;
    assert_eq!(response.status(), 200);
    assert!(!log.text().contains(&number(&response)));

    server.db.close().await;
    let response = check().await;
    assert!(!response.status().is_success());
    log.line(&[&number(&response), "/healthz", "status="]).await;
}

#[sqlx::test]
async fn a_lost_media_server_leaves_the_cause_and_no_address(db: PgPool) {
    let log = Log::start();
    let _server = TestServer::start(db).await;
    let line = log.line(&["the media server does not answer"]).await;
    assert!(line.contains("ListRooms") && line.contains("refused"), "{line}");
    assert!(!line.contains("127.0.0.1"), "{line}");
}
