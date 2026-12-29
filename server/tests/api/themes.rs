//! Themes that people share with a server.

use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, Reply, TestServer, text};

pub fn theme(name: &str) -> Value {
    json!({
        "null9_theme": 1,
        "name": name,
        "colors": {
            "list": "#010203", "background": "#0a0b0c", "text": "#ffffff", "accent": "#00ff00",
        },
        "layout": {
            "side": "left", "spacing": "compact", "corners": "round", "text_size": "medium",
        },
    })
}

pub async fn share(person: &Client, server: &str, file: impl Into<reqwest::Body>) -> Reply {
    let request = person.raw(Method::POST, &format!("/servers/{server}/themes"));
    let response = request.body(file).send().await.unwrap();
    Reply { status: response.status().as_u16(), body: response.json().await.unwrap() }
}

fn names(themes: &Value) -> Vec<String> {
    themes.as_array().unwrap().iter().map(|theme| text(&theme["name"])).collect()
}

#[sqlx::test]
async fn members_share_themes_with_everyone_on_the_server(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let (other, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let all = format!("/servers/{id}/themes");

    // Kept as it was sent, to the last space.
    let file = format!("{:#}\n", theme("Night"));
    let shared = share(&bob, &id, file.clone()).await.ok(201);
    assert_eq!(
        (&shared["name"], &shared["size"], &shared["shared_by"]),
        (&json!("Night"), &json!(file.len()), &json!(bob.id))
    );
    share(&ann, &id, theme("Day").to_string()).await.ok(201);
    let listed = ann.get(&all).await.ok(200);
    assert_eq!(names(&listed), ["Day", "Night"]);
    assert_eq!(listed[1], shared);

    let one = format!("{all}/{}", text(&shared["id"]));
    let response = ann.raw(Method::GET, &one).send().await.unwrap();
    for (name, value) in [
        ("content-type", "application/octet-stream"),
        ("x-content-type-options", "nosniff"),
        ("content-security-policy", "default-src 'none'; sandbox"),
        ("content-disposition", "attachment"),
    ] {
        assert_eq!(response.headers()[name], value);
    }
    assert_eq!(response.text().await.unwrap(), file);

    // For others there is nothing, not even through a server of their own.
    let (hers, _) = eve.create_server().await;
    eve.get(&all).await.ok(404);
    eve.get(&one).await.ok(404);
    eve.delete(&one).await.ok(404);
    share(&eve, &id, theme("Eve").to_string()).await.ok(404);
    let through = format!("/servers/{hers}/themes/{}", text(&shared["id"]));
    eve.get(&through).await.ok(404);
    eve.delete(&through).await.ok(404);
    assert_eq!(names(&ann.get(&format!("/servers/{other}/themes")).await.ok(200)).len(), 0);
}

#[sqlx::test]
async fn only_the_sharer_and_moderators_take_one_out(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let all = format!("/servers/{id}/themes");
    let mut themes = Vec::new();
    for name in ["One", "Two"] {
        let shared = share(&bob, &id, theme(name).to_string()).await.ok(201);
        themes.push(format!("{all}/{}", text(&shared["id"])));
    }

    cat.delete(&themes[0]).await.ok(403);
    bob.delete(&themes[0]).await.ok(204);
    bob.delete(&themes[0]).await.ok(404);
    ann.give_role(&id, &cat, json!(["manage_messages"])).await;
    cat.delete(&themes[1]).await.ok(204);
    assert_eq!(names(&ann.get(&all).await.ok(200)).len(), 0);

    // The log says so only for someone else's, and does not repeat the name.
    let log = ann.get(&format!("/servers/{id}/log?action=theme_removed")).await.ok(200);
    let entries = log["entries"].as_array().unwrap();
    assert_eq!(entries.len(), 1);
    assert_eq!(
        (&entries[0]["actor_id"], &entries[0]["user_id"], &entries[0]["details"]),
        (&json!(cat.id), &json!(bob.id), &json!({}))
    );
}

#[sqlx::test]
async fn sharing_takes_the_right_to_send_files(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let shared = share(&bob, &id, theme("Before").to_string()).await.ok(201);
    let why = json!({ "minutes": 5, "reason": "" });
    ann.put(&format!("/servers/{id}/timeouts/{}", bob.id), why).await.ok(200);
    share(&bob, &id, theme("During").to_string()).await.ok(403);
    // They still see the themes, and can take back their own.
    let all = format!("/servers/{id}/themes");
    assert_eq!(names(&bob.get(&all).await.ok(200)), ["Before"]);
    bob.delete(&format!("{all}/{}", text(&shared["id"]))).await.ok(204);
}

#[sqlx::test]
async fn only_themes_are_taken_and_not_too_many(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    // Refused before it is read, and without counting.
    for _ in 0..20 {
        share(&ann, &id, vec![b' '; 1_000_001]).await.ok(400);
    }
    for bad in [b"<script>".to_vec(), vec![0xff], vec![b' '; 1_000_000]] {
        share(&ann, &id, bad).await.ok(400);
    }
    for _ in 0..7 {
        share(&ann, &id, theme("Mine").to_string()).await.ok(201);
    }
    share(&ann, &id, theme("Mine").to_string()).await.ok(429);

    let bob = server.join(&ann, &id, "bob").await;
    let fill = "INSERT INTO themes (id, server_id, shared_by, name, file)
         SELECT gen_random_uuid(), $1::uuid, $2::uuid, 'x', '{}' FROM generate_series(1, $3)";
    let add = async |person: &Client, count: i32| {
        let query = sqlx::query(fill).bind(&id).bind(&person.id).bind(count);
        query.execute(&db).await.unwrap();
    };
    add(&bob, 10).await;
    let full = share(&bob, &id, theme("Mine").to_string()).await.ok(409);
    assert!(full.to_string().contains("You share 10 themes"), "{full}");
    let cat = server.join(&ann, &id, "cat").await;
    share(&cat, &id, theme("Mine").to_string()).await.ok(201);
    add(&ann, 90).await;
    let full = share(&cat, &id, theme("Mine").to_string()).await.ok(409);
    assert!(full.to_string().contains("too many themes"), "{full}");
}
