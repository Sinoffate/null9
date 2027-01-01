//! Who may turn on a camera in a call. What the media server is told about it is tested with
//! the other permissions.

use serde_json::{Value, json};
use sqlx::{PgPool, raw_sql};

use crate::{
    common::{TestServer, text},
    presence::{Media, device},
};

/// Whoever may share a screen may use a camera too, and whoever may not in a channel can't
/// use one there.
#[sqlx::test(migrations = false)]
async fn the_update_follows_who_may_share_a_screen(db: PgPool) {
    crate::common::empty(&db).await;
    let (before, after): (Vec<_>, Vec<_>) =
        null9_server::MIGRATOR.iter().filter(|m| m.version <= 35).partition(|m| m.version < 35);
    for migration in before {
        raw_sql(migration.sql.clone()).execute(&db).await.unwrap();
    }
    raw_sql(
        "INSERT INTO users (id, username, display_name, password_hash)
             VALUES (gen_random_uuid(), 'ann', 'ann', '');
         INSERT INTO servers (id, name, owner_id) SELECT gen_random_uuid(), 's', id FROM users;
         INSERT INTO roles (id, server_id, name, position, permissions)
             SELECT gen_random_uuid(), s.id, r.name, r.position, r.permissions
             FROM servers s, (VALUES ('shares', 0, 4096 | 1024), ('talks', 1, 2048))
                 r (name, position, permissions);
         INSERT INTO channels (id, server_id, name, topic, position, kind)
             SELECT gen_random_uuid(), id, 'lounge', '', 0, 'voice' FROM servers;
         INSERT INTO overrides (server_id, channel_id, role_id, allow, deny)
             SELECT c.server_id, c.id, r.id,
                 CASE r.name WHEN 'shares' THEN 2048 ELSE 4096 END,
                 CASE r.name WHEN 'shares' THEN 4096 ELSE 2048 END
             FROM channels c, roles r;",
    )
    .execute(&db)
    .await
    .unwrap();
    for migration in after {
        raw_sql(migration.sql.clone()).execute(&db).await.unwrap();
    }
    let found: Vec<(String, i64, i64, i64)> = sqlx::query_as(
        "SELECT r.name, r.permissions, o.allow, o.deny
         FROM roles r JOIN overrides o ON o.role_id = r.id ORDER BY r.name",
    )
    .fetch_all(&db)
    .await
    .unwrap();
    let camera = 1 << 47;
    let expected = [
        ("shares".into(), 4096 | 1024 | camera, 2048, 4096 | camera),
        ("talks".into(), 2048, 4096 | camera, 2048),
    ];
    assert_eq!(found, expected);
}

/// An app from before sends back the names that it was given, and can't change this one.
#[sqlx::test]
async fn an_older_app_leaves_it_as_it_is(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let role = format!("/servers/{id}/roles/{}", text(&details["roles"][0]["id"]));
    let has_camera = |saved: serde_json::Value| {
        saved["permissions"].as_array().unwrap().contains(&json!("use_camera"))
    };
    let sent = json!({ "permissions": ["view_channel", "connect"] });
    assert!(has_camera(ann.patch(&role, sent).await.ok(200)));
    let sent = json!({ "permissions": ["view_channel", "connect"], "knows_parts": true });
    assert!(!has_camera(ann.patch(&role, sent).await.ok(200)));
    let sent = json!({ "permissions": ["view_channel", "connect", "use_camera"] });
    assert!(!has_camera(ann.patch(&role, sent).await.ok(200)));
}

#[sqlx::test]
async fn a_host_limits_cameras(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let path = format!("/servers/{id}");
    let first = json!({ "max_cameras": 10, "max_height": null });
    assert_eq!(bob.get(&path).await.ok(200)["camera_limits"], first);
    let new = json!({ "max_cameras": 0, "max_height": 720 });
    bob.patch(&path, json!({ "camera_limits": new })).await.ok(403);
    for wrong in [
        json!({ "max_cameras": -1 }),
        json!({ "max_cameras": 26 }),
        json!({ "max_cameras": 5, "max_height": 179 }),
        json!({ "max_cameras": 5, "max_height": 2161 }),
    ] {
        ann.patch(&path, json!({ "camera_limits": wrong })).await.ok(400);
    }
    ann.patch(&path, json!({ "camera_limits": new })).await.ok(204);
    // Other changes leave it alone.
    ann.patch(&path, json!({ "screen_limits": {} })).await.ok(204);
    assert_eq!(bob.get("/servers").await.ok(200)[0]["camera_limits"], new);
    let log = ann.get(&format!("{path}/log")).await.ok(200);
    let entries = log.as_array().or(log["entries"].as_array()).unwrap();
    let change = json!({ "camera_limits": { "from": first, "to": new } });
    assert!(entries.iter().any(|entry| entry["details"] == change), "{log}");
}

#[sqlx::test]
async fn a_camera_too_many_ends_until_there_is_room(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let limit = json!({ "camera_limits": { "max_cameras": 1 } });
    ann.patch(&format!("/servers/{id}"), limit).await.ok(204);
    let (anns, bobs) = (device(&ann, json!([])).await, device(&bob, json!([])).await);
    let with = |device: &Value, is_on: bool| {
        let mut device = device.clone();
        device["tracks"] = if is_on { json!([{ "source": "CAMERA" }]) } else { json!([]) };
        device
    };
    let mut live = ann.live(json!({})).await;
    let seen = |has_camera: bool| {
        let mut person = json!({ "sharing_screen": false, "muted": false, "being_removed": false,
            "priority": false, "recording": false });
        if has_camera {
            person["has_camera_on"] = json!(true);
        }
        person
    };
    let calls = |ann_has: bool, bob_has: bool| {
        json!({ (lounge.as_str()): {
            (ann.id.as_str()): seen(ann_has), (bob.id.as_str()): seen(bob_has) } })
    };
    media.set(json!({ (lounge.as_str()): [bobs, with(&anns, true)] }));
    live.wait_for_presence(&id, &[&ann], calls(true, false)).await;

    // The media server ends what someone may not send. This stand-in only notes it.
    media.set(json!({ (lounge.as_str()): [with(&bobs, true), with(&anns, true)] }));
    let mut without = bobs["permission"].clone();
    without["can_publish_data"] = json!(false);
    without["can_publish_sources"] = json!(["MICROPHONE", "SCREEN_SHARE", "SCREEN_SHARE_AUDIO"]);
    media.wait_for_permission(&lounge, &without).await;
    assert_eq!(media.now(&lounge)[1]["permission"], anns["permission"]);

    let mut late = bobs.clone();
    late["permission"] = without;
    media.set(json!({ (lounge.as_str()): [late, anns] }));
    let mut again = bobs["permission"].clone();
    again["can_publish_data"] = json!(false);
    media.wait_for_permission(&lounge, &again).await;
}
