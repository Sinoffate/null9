//! Effects for names, frames around pictures, and banners.

use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, TestServer, text};

/// The outline of a banner as the app makes it: 1200 by 400 pixels, without opacity.
pub fn banner() -> Vec<u8> {
    let mut file = b"\x89PNG\r\n\x1a\n".to_vec();
    let header = [0, 0, 4, 176, 0, 0, 1, 144, 8, 2, 0, 0, 0];
    for (kind, data) in [(b"IHDR", &header[..]), (b"IDAT", b"dots"), (b"IEND", b"")] {
        file.extend((data.len() as u32).to_be_bytes());
        file.extend(kind);
        file.extend(data);
        file.extend([0; 4]);
    }
    file
}

async fn load(person: &Client, id: &str) -> (u16, Vec<u8>) {
    let response = person.raw(Method::GET, &format!("/banners/{id}")).send().await.unwrap();
    (response.status().as_u16(), response.bytes().await.unwrap().to_vec())
}

/// `person` in the list of members, as `viewer` gets it.
async fn member(viewer: &Client, server: &str, person: &Client) -> Value {
    let members = viewer.get(&format!("/servers/{server}/members")).await.ok(200);
    members.as_array().unwrap().iter().find(|m| m["id"] == json!(person.id)).unwrap().clone()
}

async fn profile_banner(viewer: &Client, person: &Client) -> Value {
    viewer.get(&format!("/users/{}", person.id)).await.ok(200)["banner"].clone()
}

#[sqlx::test]
async fn effects_and_frames_come_from_the_list(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let seq = ann.get(&format!("/servers/{id}")).await.ok(200)["seq"].clone();
    let mut live = ann.live(json!({ &id: seq })).await;
    live.next_of("ready").await;

    let look = json!({ "name_effect": "ocean", "frame": "waves" });
    let me = bob.put("/me/look", look.clone()).await.ok(200);
    assert_eq!(live.next_of("member_updated").await["user_id"], bob.id);
    assert_eq!(bob.get("/me").await.ok(200), me);
    let profile = ann.get(&format!("/users/{}", bob.id)).await.ok(200);
    for shown in [&me, &profile, &member(&ann, &id, &bob).await] {
        assert_eq!(shown["name_effect"], look["name_effect"]);
        assert_eq!(shown["frame"], look["frame"]);
    }

    for bad in [
        json!({ "name_effect": "warning" }),
        json!({ "name_effect": "" }),
        json!({ "name_effect": "Ocean" }),
        json!({ "name_effect": "#ff0000" }),
        json!({ "name_effect": "waves" }),
        json!({ "frame": "shield" }),
        json!({ "frame": 1 }),
        json!({ "effect": "ocean" }),
    ] {
        bob.put("/me/look", bad).await.ok(400);
    }
    assert_eq!(bob.get("/me").await.ok(200), me);

    // Nobody hears of what did not change.
    let before = ann.get(&format!("/servers/{id}")).await.ok(200)["seq"].clone();
    bob.put("/me/look", look).await.ok(200);
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200)["seq"], before);
    // Each replaces the whole look.
    let me = bob.put("/me/look", json!({ "frame": "dots" })).await.ok(200);
    assert_eq!((&me["name_effect"], &me["frame"]), (&Value::Null, &json!("dots")));
    while bob.put("/me/look", json!({ "frame": "dots" })).await.status == 200 {}
    // Taking it away works even then.
    let me = bob.put("/me/look", json!({})).await.ok(200);
    assert_eq!((&me["name_effect"], &me["frame"]), (&Value::Null, &Value::Null));
}

#[sqlx::test]
async fn people_who_share_a_server_see_each_others_banner(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    assert_eq!(bob.get("/me").await.ok(200)["banner"], Value::Null);

    let first = text(&bob.set_banner(banner()).await.ok(200)["banner"]);
    assert_eq!(member(&ann, &id, &bob).await["banner"], json!(first));
    for person in [&ann, &bob] {
        assert_eq!(profile_banner(person, &bob).await, json!(first));
        assert_eq!(load(person, &first).await, (200, banner()));
    }
    assert_eq!(load(&eve, &first).await.0, 404);
    let response = ann.raw(Method::GET, &format!("/banners/{first}")).send().await.unwrap();
    for (name, value) in [
        ("content-type", "application/octet-stream"),
        ("x-content-type-options", "nosniff"),
        ("content-security-policy", "default-src 'none'; sandbox"),
        ("content-disposition", "attachment"),
    ] {
        assert_eq!(response.headers()[name], value);
    }

    let second = text(&bob.set_banner(banner()).await.ok(200)["banner"]);
    assert_eq!((load(&ann, &first).await.0, load(&ann, &second).await.0), (404, 200));
    for _ in 0..2 {
        assert_eq!(bob.delete("/me/banner").await.ok(200)["banner"], Value::Null);
    }
    assert_eq!(load(&ann, &second).await.0, 404);
}

#[sqlx::test]
async fn only_the_kind_of_picture_in_a_theme_is_a_banner(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let mut with_more = banner();
    with_more.extend(b"<script>");
    let mut too_wide = banner();
    too_wide[18..20].copy_from_slice(&1601u16.to_be_bytes());
    // The kind for a profile picture has opacity, and may move.
    for bad in [vec![], b"GIF89a".to_vec(), with_more, too_wide, crate::profiles::picture()] {
        ann.set_banner(bad).await.ok(400);
    }
    // Refused before it is read, so it does not count towards the limit.
    for _ in 0..20 {
        ann.set_banner(vec![0; 1_000_001]).await.ok(400);
    }
    for _ in 0..5 {
        ann.set_banner(banner()).await.ok(200);
    }
    ann.set_banner(banner()).await.ok(429);
    ann.delete("/me/banner").await.ok(200);
}

#[sqlx::test]
async fn moderators_turn_a_banner_off_on_their_server(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let dan = server.join(&ann, &id, "dan").await;
    ann.give_role(&id, &cat, json!(["manage_messages"])).await;
    let path = |who: &Client| format!("/servers/{id}/members/{}/banner/off", who.id);
    let first = text(&bob.set_banner(banner()).await.ok(200)["banner"]);

    for (who, target) in [(&dan, &bob), (&bob, &bob), (&cat, &ann), (&cat, &cat)] {
        who.put(&path(target), Value::Null).await.ok(403);
    }
    for _ in 0..2 {
        cat.put(&path(&bob), Value::Null).await.ok(204);
    }
    for (viewer, is_told) in [(&ann, true), (&bob, true), (&cat, true), (&dan, false)] {
        let seen = member(viewer, &id, &bob).await;
        assert_eq!((&seen["banner"], &seen["banner_off"]), (&Value::Null, &json!(is_told)));
    }
    assert_eq!((profile_banner(&dan, &bob).await, load(&dan, &first).await.0), (Value::Null, 404));
    assert_eq!((profile_banner(&bob, &bob).await, load(&bob, &first).await.0), (json!(first), 200));
    // Another banner does not get around it.
    let next = text(&bob.set_banner(banner()).await.ok(200)["banner"]);
    assert_eq!((profile_banner(&dan, &bob).await, load(&dan, &next).await.0), (Value::Null, 404));
    // It is about this server only.
    let (other, _) = ann.create_server().await;
    for person in [&dan, &bob] {
        let code = ann.invite(&other).await;
        person.post("/invites/accept", json!({ "code": code })).await.ok(200);
    }
    assert_eq!(member(&dan, &other, &bob).await["banner"], json!(next));
    assert_eq!(member(&dan, &id, &bob).await["banner"], Value::Null);
    assert_eq!((profile_banner(&dan, &bob).await, load(&dan, &next).await.0), (json!(next), 200));

    bob.delete(&path(&bob)).await.ok(403);
    cat.delete(&path(&bob)).await.ok(204);
    assert_eq!(member(&dan, &id, &bob).await["banner"], json!(next));
    let log = ann.get(&format!("/servers/{id}/log?user_id={}", bob.id)).await.ok(200);
    let actions: Vec<&Value> =
        log["entries"].as_array().unwrap().iter().map(|e| &e["action"]).take(2).collect();
    assert_eq!(actions, ["banner_allowed", "banner_turned_off"]);
}

/// Whoever may delete the messages of others on the whole server gets it, and nobody else.
#[sqlx::test(migrations = false)]
async fn the_update_gives_moderators_the_new_permission(db: PgPool) {
    crate::common::empty(&db).await;
    let (before, after): (Vec<_>, Vec<_>) =
        null9_server::MIGRATOR.iter().partition(|m| m.version < 66);
    for migration in before {
        sqlx::raw_sql(migration.sql.clone()).execute(&db).await.unwrap();
    }
    const DELETES: i64 = 1 << 9;
    const NEW: i64 = 1 << 53;
    const OTHERS: i64 = (1 << 9) - 2;
    sqlx::query(
        "WITH someone AS (
             INSERT INTO users (id, username, display_name, password_hash)
             VALUES (gen_random_uuid(), 'ann', 'Ann', '') RETURNING id),
         place AS (
             INSERT INTO servers (id, name, owner_id)
             SELECT gen_random_uuid(), 'x', id FROM someone RETURNING id)
         INSERT INTO roles (id, server_id, name, position, permissions)
         SELECT gen_random_uuid(), place.id, 'r', n, held
         FROM place, unnest($1::bigint[]) WITH ORDINALITY AS r (held, n)",
    )
    .bind(vec![0, OTHERS, DELETES, OTHERS | DELETES])
    .execute(&db)
    .await
    .unwrap();
    for migration in after.iter().filter(|m| m.version == 66) {
        sqlx::raw_sql(migration.sql.clone()).execute(&db).await.unwrap();
    }
    let held: Vec<i64> = sqlx::query_scalar("SELECT permissions FROM roles ORDER BY position")
        .fetch_all(&db)
        .await
        .unwrap();
    assert_eq!(held, [0, OTHERS, DELETES | NEW, OTHERS | DELETES | NEW]);
}
