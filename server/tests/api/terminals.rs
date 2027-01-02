//! Sharing a terminal, over real connections and with real MLS clients. What can go wrong
//! within the group is in `src/keys/watch/tests.rs`.

use std::{
    io::Write,
    sync::{Arc, Mutex},
    time::Duration,
};

use base64::{Engine, prelude::BASE64_STANDARD};
use futures_util::{SinkExt, StreamExt};
use null9_server::without_messages;
use serde_json::{Value, json};
use sqlx::PgPool;
use tokio::time::{Instant, timeout};
use tokio_tungstenite::tungstenite::Message;
use tracing_subscriber::layer::SubscriberExt;

use crate::{
    common::{Client, Socket, TestServer},
    keys::{Phone, base64},
    presence::{Media, device},
    watch::End,
};

/// Ann shares a terminal in the lounge, and Bob is in the call too.
struct Scene {
    server: TestServer,
    media: Media,
    id: String,
    lounge: String,
    ann: Client,
    bob: Client,
    sharer: End,
    viewer: End,
}

pub fn path(group: &str) -> String {
    format!("/terminals/{group}/live")
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let lounge = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        let mut anns = Phone::new(&ann, &lounge).await;
        anns.join().await;
        anns.create_group().await;
        let mut bobs = Phone::new(&bob, &lounge).await;
        bobs.join().await;
        anns.commit().await;
        bobs.wait_for_welcome().await;
        let mut sharer = End::new(&ann, anns.live).await;
        sharer.start_as("watch_start_terminal", &lounge, json!({})).await;
        sharer.hear_of("watch_started").await;
        let viewer = End::new(&bob, bobs.live).await;
        Self { server, media, id, lounge, ann, bob, sharer, viewer }
    }

    /// Lets Bob in, and opens the connections of both.
    async fn watch(&mut self) -> (Socket, Socket) {
        self.viewer.ask(&self.sharer.group).await;
        self.sharer.let_in().await;
        self.sharer.commit(false).await;
        self.viewer.welcome(&self.sharer).await;
        let path = path(&self.sharer.group);
        (self.ann.connect(&path).await.unwrap(), self.bob.connect(&path).await.unwrap())
    }

    fn call_member(&self) -> String {
        format!("/channels/{}/call/members/{}", self.lounge, self.bob.id)
    }

    async fn deny(&self, permissions: Value) {
        let path = format!("/channels/{}/overrides/members/{}", self.lounge, self.bob.id);
        self.ann.put(&path, json!({ "deny": permissions })).await.ok(204);
    }
}

/// The next message, or the code that the server closed with.
pub async fn next(socket: &mut Socket) -> Result<Vec<u8>, u16> {
    loop {
        let message = timeout(Duration::from_secs(15), socket.next()).await.expect("nothing came");
        match message {
            Some(Ok(Message::Binary(message))) => return Ok(message.to_vec()),
            Some(Ok(Message::Close(frame))) => return Err(frame.map_or(0, |f| f.code.into())),
            Some(Ok(Message::Ping(_) | Message::Pong(_))) => {}
            other => panic!("{other:?}"),
        }
    }
}

pub async fn send(socket: &mut Socket, message: Vec<u8>) {
    socket.send(Message::binary(message)).await.unwrap();
}

#[sqlx::test]
async fn a_terminal_goes_to_those_who_watch_it(db: PgPool) {
    let mut s = Scene::start(db).await;
    let group = s.sharer.group.clone();
    // Bob is in the call, but did not ask. Somebody else can't tell that it is there.
    assert_eq!(s.bob.connect(&path(&group)).await.err(), Some(404));
    let other = uuid::Uuid::new_v4().to_string();
    assert_eq!(s.ann.connect(&path(&other)).await.err(), Some(404));
    assert_eq!(s.server.sign_in("ann").await.connect(&path(&group)).await.err(), Some(404));

    let (mut anns, mut bobs) = s.watch().await;
    let large = vec![b'x'; 60 * 1024];
    for text in [b"$ make".as_slice(), &large] {
        let sealed = s.sharer.seal(text);
        send(&mut anns, sealed.clone()).await;
        assert_eq!(next(&mut bobs).await.unwrap(), sealed);
        assert_eq!(s.viewer.open(&sealed).unwrap(), text);
    }

    // It is no screen: nobody gets into the media server with it.
    for what in ["watch", "share-voice"] {
        let path = format!("/channels/{}/{what}", s.lounge);
        s.ann.post(&path, Value::Null).await.ok(409);
        s.bob.post(&path, Value::Null).await.ok(409);
    }
    let both = [device(&s.ann, json!([])).await, device(&s.bob, json!([])).await];
    s.media.set(json!({ (s.lounge.as_str()): both }));
    let mut live = s.bob.live(json!({})).await;
    let person = json!({
        "sharing_screen": false, "muted": false, "being_removed": false, "priority": false,
        "recording": false,
    });
    let mut sharing = person.clone();
    sharing["terminals"] = json!([group]);
    let calls = json!({ (s.lounge.as_str()): {
        (s.ann.id.as_str()): sharing, (s.bob.id.as_str()): person,
    } });
    live.wait_for_presence(&s.id, &[&s.ann, &s.bob], calls).await;

    s.sharer.say("watch_leave", json!({})).await;
    assert_eq!(s.viewer.ended().await, "over");
    assert_eq!((next(&mut anns).await, next(&mut bobs).await), (Err(1000), Err(1000)));
    assert_eq!(s.ann.connect(&path(&group)).await.err(), Some(404));
}

#[sqlx::test]
async fn it_ends_for_whoever_is_taken_out_of_the_call(db: PgPool) {
    let mut s = Scene::start(db).await;
    let (mut anns, mut bobs) = s.watch().await;
    let member = s.call_member();
    s.ann.put(&format!("{member}/removal"), Value::Null).await;
    assert_eq!(next(&mut bobs).await, Err(1000));
    let reason = s.viewer.ended().await;
    assert!(reason == "not_in_call" || reason == "removed", "{reason}");
    assert_eq!(s.bob.connect(&path(&s.sharer.group)).await.err(), Some(404));
    // What comes next is sealed without him.
    s.sharer.commit(true).await;
    let sealed = s.sharer.seal(b"later");
    assert_eq!(s.viewer.open(&sealed), None);
    // It goes on for the others.
    send(&mut anns, sealed).await;
    assert!(timeout(Duration::from_secs(2), next(&mut anns)).await.is_err());
}

#[sqlx::test]
async fn it_ends_for_whoever_signs_out(db: PgPool) {
    let mut s = Scene::start(db).await;
    let (_anns, mut bobs) = s.watch().await;
    s.bob.post("/sign-out", Value::Null).await;
    assert_eq!(next(&mut bobs).await, Err(1000));
}

#[sqlx::test]
async fn sharing_needs_the_permission_all_the_time(db: PgPool) {
    let mut s = Scene::start(db).await;
    s.deny(json!(["share_screen"])).await;
    s.viewer.start_as("watch_start_terminal", &s.lounge, json!({})).await;
    let refused = s.viewer.hear_of("watch_refused").await;
    assert_eq!(refused["about"], "watch_start_terminal");
    assert_eq!(refused["code"], "forbidden");

    s.deny(json!([])).await;
    s.viewer.start_as("watch_start_terminal", &s.lounge, json!({})).await;
    s.viewer.hear_of("watch_started").await;
    let mut bobs = s.bob.connect(&path(&s.viewer.group)).await.unwrap();
    s.deny(json!(["share_screen"])).await;
    assert_eq!(s.viewer.ended().await, "removed");
    assert_eq!(next(&mut bobs).await, Err(1000));
}

#[sqlx::test]
async fn only_sealed_messages_of_the_sharer_are_taken(db: PgPool) {
    let mut s = Scene::start(db).await;
    let (mut anns, mut bobs) = s.watch().await;
    let path = path(&s.sharer.group);
    let sealed = s.viewer.seal(b"rm -rf ~");
    for message in [Message::binary(sealed), Message::text("ls"), Message::binary(vec![])] {
        bobs.send(message).await.unwrap();
        assert_eq!(next(&mut bobs).await, Err(4004));
        bobs = s.bob.connect(&path).await.unwrap();
    }
    let mut other = s.sharer.seal(b"for another group");
    let id = *uuid::Uuid::parse_str(&s.sharer.group).unwrap().as_bytes();
    let at = other.windows(16).position(|part| part == id).unwrap();
    other[at] ^= 1;
    let mut cut = s.sharer.seal(b"cut off");
    cut.pop();
    let wrong = [
        Message::text("plain text"),
        Message::binary(b"plain text".to_vec()),
        Message::binary(other),
        Message::binary(cut),
    ];
    for message in wrong {
        anns.send(message).await.unwrap();
        assert_eq!(next(&mut anns).await, Err(4004));
        anns = s.ann.connect(&path).await.unwrap();
    }
    // Too large to be read at all.
    let large = s.sharer.seal(&vec![0; 61 * 1024]);
    let _ = anns.send(Message::binary(large)).await;
    let ended = timeout(Duration::from_secs(15), anns.next()).await.unwrap();
    assert!(!matches!(ended, Some(Ok(Message::Binary(_)))), "{ended:?}");

    let mut anns = s.ann.connect(&path).await.unwrap();
    let sealed = s.sharer.seal(b"the first that anyone gets");
    send(&mut anns, sealed.clone()).await;
    assert_eq!(next(&mut bobs).await.unwrap(), sealed);
}

/// Bob gets everything that is not slowed down, and the keys of the call are not held up.
#[sqlx::test]
async fn one_that_sends_too_much_is_slowed_down(db: PgPool) {
    let mut s = Scene::start(db).await;
    let (anns, mut bobs) = s.watch().await;
    let sealed: Vec<Vec<u8>> = (0..60).map(|_| s.sharer.seal(&[7; 40 * 1024])).collect();
    let (mut sink, _anns) = anns.split();
    let sending = tokio::spawn(async move {
        for message in sealed {
            if sink.send(Message::binary(message)).await.is_err() {
                break;
            }
        }
    });
    let (start, mut bytes) = (Instant::now(), 0);
    while let Ok(message) =
        tokio::time::timeout_at(start + Duration::from_secs(8), next(&mut bobs)).await
    {
        bytes += message.unwrap().len();
    }
    // 600 KB at once and 50 KB a second. All of it would be 2.4 MB.
    assert!((600_000..1_100_000).contains(&bytes), "{bytes}");
    let asked = Instant::now();
    s.sharer.say("watch_take_out", json!({ "user_id": s.bob.id })).await;
    assert_eq!(s.viewer.ended().await, "taken_out");
    s.sharer.commit(true).await;
    assert!(asked.elapsed() < Duration::from_secs(2), "{:?}", asked.elapsed());
    sending.abort();
}

#[derive(Clone, Default)]
struct Log(Arc<Mutex<Vec<u8>>>);

impl Write for Log {
    fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
        self.0.lock().unwrap().extend(bytes);
        Ok(bytes.len())
    }

    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

/// In a process of its own, because tests that run at the same time change what gets logged.
#[test]
fn nothing_of_a_message_is_stored_or_logged() {
    let done = std::process::Command::new(std::env::current_exe().unwrap())
        .args(["--exact", "terminals::with_the_most_detailed_log", "--ignored"])
        .output()
        .unwrap();
    let said = String::from_utf8_lossy(&done.stdout);
    assert!(done.status.success() && said.contains("1 passed"), "{said}");
}

#[sqlx::test]
#[ignore = "the test above runs it"]
async fn with_the_most_detailed_log(db: PgPool) {
    let log = Log::default();
    let writer = log.clone();
    // The server of a test runs on the thread of the test.
    let _guard = tracing::subscriber::set_default(
        tracing_subscriber::fmt()
            // A host can also name a part of the library.
            .with_env_filter("trace,tungstenite::protocol=trace,tokio_tungstenite::compat=trace")
            .with_ansi(false)
            .with_writer(move || writer.clone())
            .finish()
            .with(without_messages()),
    );
    // The library for WebSockets would log all of it.
    assert!(!tracing::enabled!(target: "tungstenite::protocol", tracing::Level::DEBUG));
    assert!(!tracing::enabled!(target: "tokio_tungstenite::compat", tracing::Level::DEBUG));
    assert!(tracing::enabled!(target: "null9_server::terminals", tracing::Level::TRACE));

    let mut s = Scene::start(db.clone()).await;
    let (mut anns, mut bobs) = s.watch().await;
    let good = s.sharer.seal(b"the password is swordfish");
    send(&mut anns, good.clone()).await;
    assert_eq!(next(&mut bobs).await.unwrap(), good);
    let mut broken = s.sharer.seal(b"the password is swordfish");
    broken.pop();
    send(&mut anns, broken.clone()).await;
    assert_eq!(next(&mut anns).await, Err(4004));
    let fake = s.viewer.seal(b"the password is swordfish");
    send(&mut bobs, fake.clone()).await;
    assert_eq!(next(&mut bobs).await, Err(4004));

    let mut marks = vec!["swordfish".to_owned()];
    for message in [&good, &broken, &fake] {
        // From the middle, where only the sealed part is. Each way that bytes get written.
        let at = message.len() / 2 / 3 * 3;
        let part = &message[at..at + 12];
        let list = format!("{part:?}");
        marks.push(list.trim_matches(['[', ']']).to_owned());
        marks.push(part.iter().map(|byte| format!("{byte:02x}")).collect());
        marks.push(BASE64_STANDARD.encode(part));
        assert_eq!(
            base64(&message[..]).as_str().unwrap().get(at / 3 * 4..at / 3 * 4 + 16),
            Some(marks.last().unwrap().as_str())
        );
        marks.push(part.escape_ascii().to_string());
    }
    let written = String::from_utf8_lossy(&log.0.lock().unwrap()).into_owned();
    assert!(written.contains("/terminals/{group}/live"), "the log was not caught");
    let tables: Vec<String> = sqlx::query_scalar(
        "SELECT quote_ident(tablename) FROM pg_tables WHERE schemaname = current_schema()",
    )
    .fetch_all(&db)
    .await
    .unwrap();
    assert!(tables.len() > 20, "{tables:?}");
    let mut stored = String::new();
    for table in tables {
        let rows = format!("SELECT coalesce(string_agg(t::text, ' '), '') FROM {table} t");
        let rows: String =
            sqlx::query_scalar(sqlx::AssertSqlSafe(rows)).fetch_one(&db).await.unwrap();
        stored.push_str(&rows);
    }
    assert!(stored.contains(&s.bob.id));
    for mark in marks {
        assert!(!written.contains(&mark), "{mark} was logged");
        assert!(!stored.contains(&mark), "{mark} was stored");
    }
}
