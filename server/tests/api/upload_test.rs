use std::time::{Duration, Instant};

use futures_util::stream;
use reqwest::{Body, Method, StatusCode};
use sqlx::PgPool;
use tokio::io::{AsyncReadExt, AsyncWriteExt};

use crate::common::{Client, TestServer};

async fn upload(client: &Client, size: usize) -> StatusCode {
    let request = client.raw(Method::POST, "/me/upload-test").body(vec![7; size]);
    request.send().await.unwrap().status()
}

/// Sends the start of a test and then nothing, and returns the open connection.
async fn stall(server: &TestServer, client: &Client) -> tokio::net::TcpStream {
    let mut stream = tokio::net::TcpStream::connect(server.address).await.unwrap();
    let token = client.token.as_ref().unwrap();
    let head = format!(
        "POST /api/v1/me/upload-test HTTP/1.1\r\nhost: x\r\nauthorization: Bearer {token}\r\n\
         content-length: 1000\r\n\r\nstart"
    );
    stream.write_all(head.as_bytes()).await.unwrap();
    stream
}

/// Waits until the server answers a new test of this device with `status`.
async fn wait_for(client: &Client, status: u16) {
    for _ in 0..100 {
        if upload(client, 1).await == status {
            return;
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    panic!("never answered {status}");
}

#[sqlx::test]
async fn takes_a_test_from_members_only_and_stores_nothing(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    assert_eq!(upload(&ann, 0).await, 204);
    assert_eq!(upload(&ann, 1_000_000).await, 204);
    assert!(
        !server.files.exists()
            || std::fs::read_dir(&server.files).unwrap().all(|entry| {
                std::fs::read_dir(entry.unwrap().path()).unwrap().next().is_none()
            })
    );

    let mut stranger = ann.clone();
    stranger.token = Some("made-up".into());
    assert_eq!(upload(&stranger, 10).await, 401);
    ann.post("/sign-out", serde_json::Value::Null).await.ok(204);
    assert_eq!(upload(&ann, 10).await, 401);
}

#[sqlx::test]
async fn refuses_a_test_that_is_too_large_or_hides_its_size(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    assert_eq!(upload(&ann, 1_000_001).await, 400);
    let parts = stream::iter([Ok::<_, std::io::Error>(vec![7u8; 10])]);
    let hidden = ann.raw(Method::POST, "/me/upload-test").body(Body::wrap_stream(parts));
    assert_eq!(hidden.send().await.unwrap().status(), 400);
}

#[sqlx::test]
async fn refuses_too_many_tests(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    for _ in 0..12 {
        assert_eq!(upload(&ann, 1_000_000).await, 204);
    }
    assert_eq!(upload(&ann, 1_000_000).await, 429);
    // Another device of the same person shares the limit.
    assert_eq!(upload(&server.sign_in("ann").await, 1_000_000).await, 429);
    assert_eq!(upload(&server.admin("ben").await, 1_000_000).await, 204);
}

#[sqlx::test]
async fn runs_one_test_for_each_device_and_frees_it_when_the_app_goes(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let phone = server.sign_in("ann").await;
    let stalled = stall(&server, &ann).await;
    wait_for(&ann, 409).await;
    assert_eq!(upload(&phone, 10).await, 204);
    drop(stalled);
    wait_for(&ann, 204).await;
}

#[sqlx::test]
async fn stops_a_test_that_takes_too_long(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let started = Instant::now();
    let mut stalled = stall(&server, &ann).await;
    let mut answer = [0; 12];
    stalled.read_exact(&mut answer).await.unwrap();
    assert_eq!(&answer, b"HTTP/1.1 400");
    let took = started.elapsed();
    assert!(took >= Duration::from_secs(4) && took < Duration::from_secs(10), "{took:?}");
    assert_eq!(upload(&ann, 10).await, 204);
}
