use std::{path::Path, time::Duration};

use futures_util::{StreamExt, stream};
use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;
use tokio::io::AsyncWriteExt;

use crate::common::{TestServer, text};

/// Every file on the server's disk.
pub fn on_disk(dir: &Path) -> Vec<String> {
    let mut found = Vec::new();
    for entry in std::fs::read_dir(dir).unwrap().map(Result::unwrap) {
        if entry.file_type().unwrap().is_dir() {
            found.extend(on_disk(&entry.path()));
        } else {
            found.push(entry.file_name().into_string().unwrap());
        }
    }
    found
}

pub async fn wait_until_empty(dir: &Path) {
    for _ in 0..100 {
        if on_disk(dir).is_empty() {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("files are still there: {:?}", on_disk(dir));
}

#[sqlx::test]
async fn a_file_goes_from_one_person_to_another(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let content: Vec<u8> = (0..150_000u32).map(|n| n as u8).collect();

    let page = ann.announce(&channel, "Größe \"1\".html", content.len()).await;
    let note = ann.announce(&channel, "note.txt", 5).await;
    assert_eq!(ann.upload(&page, content.clone()).await, 204);
    assert_eq!(ann.upload(&note, b"hello".to_vec()).await, 204);
    // Trying again after a lost answer is harmless.
    assert_eq!(ann.upload(&note, b"other".to_vec()).await, 204);
    let sent = ann.post_message(&channel, json!({ "file_ids": [page, note] })).await.ok(201);
    assert_eq!(sent["files"][0]["name"], "Größe \"1\".html");
    assert_eq!(sent["files"][1], json!({ "id": note, "name": "note.txt", "size": 5 }));

    let get = async |range: &str| {
        let request = bob.raw(Method::GET, &format!("/files/{page}")).header("range", range);
        request.send().await.unwrap()
    };
    let whole = bob.raw(Method::GET, &format!("/files/{page}")).send().await.unwrap();
    // A web page that someone uploads must never run as part of this server.
    let header = |name: &str| whole.headers()[name].to_str().unwrap().to_owned();
    assert_eq!(header("content-type"), "application/octet-stream");
    assert_eq!(header("x-content-type-options"), "nosniff");
    assert_eq!(header("content-security-policy"), "default-src 'none'; sandbox");
    let name = "attachment; filename*=UTF-8''Gr%C3%B6%C3%9Fe%20%221%22.html";
    assert_eq!(header("content-disposition"), name);
    assert_eq!(whole.bytes().await.unwrap(), content);
    let part = get("bytes=149990-").await;
    assert_eq!(part.status(), 206);
    assert_eq!(part.bytes().await.unwrap(), content[149_990..]);
}

/// The app covers it before it loads anything, so the message has to say enough.
#[sqlx::test]
async fn a_message_says_which_pictures_are_spoilers(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200)["has_spoilers"], true);
    let announce = async |shape: Value| {
        let body = json!({ "name": "a.png", "size": 5, "spoiler": shape });
        ann.post(&format!("/channels/{channel}/files"), body).await
    };

    let shape = json!({ "width": 1600, "height": 900 });
    let hidden = announce(shape.clone()).await.ok(201);
    assert_eq!(hidden["spoiler"], shape);
    let open = announce(Value::Null).await.ok(201);
    let ids = json!([hidden["id"], open["id"]]);
    for id in ids.as_array().unwrap() {
        assert_eq!(ann.upload(&text(id), b"hello".to_vec()).await, 204);
    }
    let sent = ann.post_message(&channel, json!({ "file_ids": ids })).await.ok(201);
    assert_eq!(sent["files"][0]["spoiler"], shape);
    assert!(sent["files"][1].get("spoiler").is_none());

    for wrong in [
        json!({ "width": 0, "height": 9 }),
        json!({ "width": 9, "height": 16385 }),
        json!({ "width": -1, "height": 9 }),
        json!({ "width": 9 }),
        json!(true),
    ] {
        assert!(matches!(announce(wrong).await.status, 400 | 422));
    }
}

#[sqlx::test]
async fn files_follow_the_permissions_of_their_channel(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let file = ann.announce(&channel, "plan.txt", 5).await;
    let path = format!("/files/{file}");
    assert_eq!(bob.upload(&file, b"wrong".to_vec()).await, 404);
    assert_eq!(ann.upload(&file, b"right".to_vec()).await, 204);

    // Until it is sent, only the person who uploaded it can use it.
    ann.get(&path).await.ok(200);
    bob.get(&path).await.ok(404);
    bob.delete(&path).await.ok(404);
    let theft = json!({ "body": "mine", "file_ids": [file] });
    bob.post_message(&channel, theft).await.ok(400);
    let other = ann
        .post(&format!("/servers/{id}/channels"), json!({ "name": "b", "kind": "text" }))
        .await
        .ok(201);
    let elsewhere = json!({ "file_ids": [file] });
    ann.post_message(&text(&other["id"]), elsewhere).await.ok(400);

    ann.post_message(&channel, json!({ "file_ids": [file] })).await.ok(201);
    assert_eq!(bob.get(&path).await.ok(200), json!("right"));
    eve.get(&path).await.ok(404);
    let announce = json!({ "name": "x", "size": 1 });
    eve.post(&format!("/channels/{channel}/files"), announce.clone()).await.ok(404);
    ann.post_message(&channel, json!({ "file_ids": [file] })).await.ok(400);
    ann.delete(&path).await.ok(404);

    let roles = ann.get(&format!("/servers/{id}")).await.ok(200)["roles"].clone();
    let limit = format!("/channels/{channel}/overrides/{}", text(&roles[0]["id"]));
    ann.put(&limit, json!({ "deny": ["send_messages"] })).await.ok(204);
    bob.post(&format!("/channels/{channel}/files"), announce).await.ok(403);
    bob.get(&path).await.ok(200);
    ann.put(&limit, json!({ "deny": ["view_channel"] })).await.ok(204);
    bob.get(&path).await.ok(404);
}

#[sqlx::test]
async fn an_upload_must_be_the_size_that_was_announced(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let path = format!("/channels/{channel}/files");
    for (name, size) in [("a", 0), ("a", -1), ("a", 200_001), ("../a", 1), ("", 1)] {
        ann.post(&path, json!({ "name": name, "size": size })).await.ok(400);
    }
    let voice = format!("/channels/{}/files", ann.voice_channel(&id).await);
    ann.post(&voice, json!({ "name": "a", "size": 1 })).await.ok(403);
    let file = ann.announce(&channel, "a", 5).await;
    assert_eq!(ann.upload(&file, b"longer than five".to_vec()).await, 400);
    assert_eq!(ann.upload(&file, b"four".to_vec()).await, 400);
    ann.post_message(&channel, json!({ "file_ids": [file] })).await.ok(400);

    // An app that disconnects halfway leaves nothing behind and can start again.
    let parts = stream::iter([Ok("fo"), Err(std::io::Error::other("gone"))]);
    let cut = ann.raw(Method::PUT, &format!("/files/{file}/content"));
    assert!(cut.body(reqwest::Body::wrap_stream(parts)).send().await.is_err());
    wait_until_empty(&server.files).await;
    assert_eq!(ann.upload(&file, b"fives".to_vec()).await, 204);
    ann.post_message(&channel, json!({ "file_ids": [file] })).await.ok(201);
}

#[sqlx::test]
async fn storage_limits_hold_and_freed_space_comes_back(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let path = format!("/channels/{channel}/files");
    let request = |size: usize| json!({ "name": "a", "size": size });
    let announce = |size: usize| ann.post(&path, request(size));
    // Space for two and a half of these, and two for each person. Asking at once must
    // not get around it.
    let (a, b, c, d) = tokio::join!(
        announce(200_000),
        announce(200_000),
        bob.post(&path, request(200_000)),
        bob.post(&path, request(200_000))
    );
    let replies = [a, b, c, d];
    assert_eq!(replies.iter().filter(|r| r.status == 201).count(), 2);
    assert_eq!(replies.iter().filter(|r| r.status == 409).count(), 2);
    sqlx::query("DELETE FROM files").execute(&server.db).await.unwrap();
    announce(200_000).await.ok(201);
    let second = announce(200_000).await.ok(201);
    announce(1).await.ok(409);
    bob.post(&path, request(100_000)).await.ok(201);
    ann.delete(&format!("/files/{}", text(&second["id"]))).await.ok(204);
    announce(200_000).await.ok(201);

    // Files that nobody sends stop counting after a day.
    sqlx::query("UPDATE files SET created_at = now() - interval '2 days'")
        .execute(&server.db)
        .await
        .unwrap();
    null9_server::events::clean_up_once(&server.db).await.unwrap();
    for _ in 0..20 {
        announce(1).await.ok(201);
    }
    announce(1).await.ok(409);
}

#[sqlx::test]
async fn deleting_the_message_channel_or_server_removes_the_file(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let send = async |channel: &str| {
        let file = ann.announce(channel, "a", 5).await;
        assert_eq!(ann.upload(&file, b"fives".to_vec()).await, 204);
        let message = ann.post_message(channel, json!({ "file_ids": [file] })).await.ok(201);
        assert_eq!(on_disk(&server.files), std::slice::from_ref(&file));
        (file, text(&message["id"]))
    };
    let (file, message) = send(&channel).await;
    ann.patch(&format!("/messages/{message}"), json!({ "body": "" })).await.ok(200);
    ann.delete(&format!("/messages/{message}")).await.ok(204);
    ann.get(&format!("/files/{file}")).await.ok(404);
    wait_until_empty(&server.files).await;

    let other = ann
        .post(&format!("/servers/{id}/channels"), json!({ "name": "b", "kind": "text" }))
        .await
        .ok(201);
    send(&text(&other["id"])).await;
    ann.delete(&format!("/channels/{}", text(&other["id"]))).await.ok(204);
    wait_until_empty(&server.files).await;

    send(&channel).await;
    ann.delete_server(&id).await.ok(204);
    wait_until_empty(&server.files).await;
    let left: Value = sqlx::query_scalar("SELECT to_json(count(*)) FROM removed_files")
        .fetch_one(&server.db)
        .await
        .unwrap();
    assert!(left == 0 || left == 1);
}

#[sqlx::test]
async fn files_and_database_from_different_moments_still_work(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let file = ann.announce(&channel, "a", 5).await;
    assert_eq!(ann.upload(&file, b"fives".to_vec()).await, 204);
    let message = ann.post_message(&channel, json!({ "file_ids": [file] })).await.ok(201);

    // As after restoring a backup: one file is lost, and one is unknown to the database.
    for entry in std::fs::read_dir(&server.files).unwrap().map(Result::unwrap) {
        if entry.file_name() != "partial" {
            std::fs::remove_dir_all(entry.path()).unwrap();
        }
    }
    std::fs::create_dir(server.files.join("00")).unwrap();
    std::fs::write(server.files.join("00/unknown"), "x").unwrap();

    let missing = ann.get(&format!("/files/{file}")).await.ok(410);
    assert_eq!(missing["error"]["code"], "gone");
    let listed = ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert!(listed.to_string().contains(&file), "the message still shows the file");
    ann.delete(&format!("/messages/{}", text(&message["id"]))).await.ok(204);
    let next = ann.announce(&channel, "b", 5).await;
    assert_eq!(ann.upload(&next, b"fives".to_vec()).await, 204);
    ann.get(&format!("/files/{next}")).await.ok(200);
}

#[sqlx::test]
async fn cancelled_uploads_keep_their_space_until_they_stop(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    // Sends one byte and then waits, until the sender is dropped.
    let start = async |file: String| {
        let (sender, receiver) = tokio::sync::oneshot::channel::<()>();
        let wait = stream::once(async {
            let _ = receiver.await;
            Ok(Vec::new())
        });
        let parts = stream::iter([Ok::<_, std::io::Error>(vec![0u8])]).chain(wait);
        let request = ann.raw(Method::PUT, &format!("/files/{file}/content"));
        let request = request.body(reqwest::Body::wrap_stream(parts)).send();
        (sender, tokio::spawn(request))
    };
    let mut uploads = Vec::new();
    for _ in 0..2 {
        let file = ann.announce(&channel, "a", 200_000).await;
        uploads.push(start(file.clone()).await);
        while !on_disk(&server.files).contains(&file) {
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        ann.delete(&format!("/files/{file}")).await.ok(204);
    }
    let path = format!("/channels/{channel}/files");
    ann.post(&path, json!({ "name": "a", "size": 200_000 })).await.ok(409);
    for (sender, request) in uploads {
        drop(sender);
        assert_eq!(request.await.unwrap().unwrap().status(), 400);
    }
    ann.post(&path, json!({ "name": "a", "size": 200_000 })).await.ok(201);

    // A few at a time for each person.
    let mut uploads = Vec::new();
    for count in 1..=5 {
        uploads.push(start(ann.announce(&channel, "a", 9).await).await);
        while on_disk(&server.files).len() < count {
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    }
    let sixth = ann.announce(&channel, "a", 1).await;
    assert_eq!(ann.upload(&sixth, vec![0]).await, 409);
    drop(uploads);
    wait_until_empty(&server.files).await;
    assert_eq!(ann.upload(&sixth, vec![0]).await, 204);

    #[cfg(unix)]
    for entry in std::fs::read_dir(&server.files).unwrap().map(Result::unwrap) {
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(entry.metadata().unwrap().permissions().mode() & 0o777, 0o700);
    }
}

#[sqlx::test]
async fn a_cancelled_upload_leaves_nothing_behind_when_the_app_disconnects(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    for round in 0..40 {
        let file = ann.announce(&channel, "a", 100_000).await;
        let mut upload = tokio::net::TcpStream::connect(server.address).await.unwrap();
        let token = ann.token.as_ref().unwrap();
        let head = format!(
            "PUT /api/v1/files/{file}/content HTTP/1.1\r\nHost: x\r\nContent-Length: 100000\r\n\
             Authorization: Bearer {token}\r\n\r\n"
        );
        upload.write_all(head.as_bytes()).await.unwrap();
        upload.write_all(&[1; 99_999]).await.unwrap();
        while !on_disk(&server.files).contains(&file) {
            tokio::time::sleep(Duration::from_millis(1)).await;
        }
        ann.delete(&format!("/files/{file}")).await.ok(204);
        // Give the clean-up time to go first, and then disconnect at different moments.
        tokio::time::sleep(Duration::from_millis(15)).await;
        upload.write_all(&[1]).await.unwrap();
        tokio::time::sleep(Duration::from_micros(round * 120)).await;
    }
    wait_until_empty(&server.files).await;
}

#[sqlx::test]
async fn deleting_a_file_stops_its_downloads(db: PgPool) {
    const SIZE: usize = 30_000_000;
    let server = TestServer::start_with_space(db, SIZE as i64).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    let file = ann.announce(&channel, "a", SIZE).await;
    assert_eq!(ann.upload(&file, vec![1; SIZE]).await, 204);
    let reply = ann.raw(Method::GET, &format!("/files/{file}")).send().await.unwrap();
    let mut body = reply.bytes_stream();
    body.next().await.unwrap().unwrap();

    ann.delete(&format!("/files/{file}")).await.ok(204);
    wait_until_empty(&server.files).await;
    // What was already on its way still arrives. The file itself holds no more space.
    let mut rest = 0;
    while let Some(Ok(part)) = body.next().await {
        rest += part.len();
    }
    assert!(rest < SIZE / 2, "{rest} bytes arrived after the file was deleted");
}
