use std::sync::{Arc, Mutex};

use axum::{Json, Router, extract::State, http::StatusCode, routing::post};
use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, TestServer};

/// Stands in for LiveKit. Holds the participants of each room, or nothing when it is
/// failing.
#[derive(Clone, Default)]
struct Media(Arc<Mutex<Option<Value>>>);

impl Media {
    async fn start() -> (Self, String) {
        let media = Self(Arc::new(Mutex::new(Some(json!({})))));
        let rooms = async |State(media): State<Media>| {
            let rooms = media.0.lock().unwrap().clone().ok_or(StatusCode::BAD_GATEWAY)?;
            let names = rooms.as_object().unwrap().keys().map(|name| json!({ "name": name }));
            Ok::<_, StatusCode>(Json(json!({ "rooms": names.collect::<Vec<_>>() })))
        };
        let people = async |State(media): State<Media>, Json(body): Json<Value>| {
            let rooms = media.0.lock().unwrap().clone().ok_or(StatusCode::BAD_GATEWAY)?;
            match &rooms[body["room"].as_str().unwrap()] {
                // A room that closes in between.
                Value::Null => Err(StatusCode::NOT_FOUND),
                people => Ok(Json(json!({ "participants": people }))),
            }
        };
        let router = Router::new()
            .route("/twirp/livekit.RoomService/ListRooms", post(rooms))
            .route("/twirp/livekit.RoomService/ListParticipants", post(people))
            .with_state(media.clone());
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}", listener.local_addr().unwrap());
        tokio::spawn(async move { axum::serve(listener, router).await });
        (media, url)
    }

    fn set(&self, rooms: Value) {
        *self.0.lock().unwrap() = Some(rooms);
    }
}

fn device(person: &Client, tracks: Value) -> Value {
    let identity = format!("{}:{}", person.id, uuid::Uuid::new_v4());
    json!({ "identity": identity, "state": "ACTIVE", "tracks": tracks })
}

#[sqlx::test]
async fn people_see_who_is_online_in_their_own_servers(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let eve = server.admin("eve").await;
    let (elsewhere, _) = eve.create_server().await;

    let mut anns = ann.live(json!({})).await;
    anns.wait_for_presence(&id, &[&ann], json!({})).await;
    let mut eves = eve.live(json!({})).await;
    eves.wait_for_presence(&elsewhere, &[&eve], json!({})).await;
    let bobs = bob.live(json!({})).await;
    let phone = bob.live(json!({})).await;
    anns.wait_for_presence(&id, &[&ann, &bob], json!({})).await;

    // Still online on the phone, until that goes as well.
    drop(bobs);
    let mut again = ann.live(json!({})).await;
    again.wait_for_presence(&id, &[&ann, &bob], json!({})).await;
    drop(phone);
    anns.wait_for_presence(&id, &[&ann], json!({})).await;

    // Someone who leaves is no longer listed, even while connected.
    let mut bobs = bob.live(json!({})).await;
    anns.wait_for_presence(&id, &[&ann, &bob], json!({})).await;
    ann.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    anns.wait_for_presence(&id, &[&ann], json!({})).await;
    bobs.next_of("ready").await;
    bobs.next_of("removed").await;
}

#[sqlx::test]
async fn people_see_who_is_in_the_calls_of_channels_they_can_see(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let lounge = ann.voice_channel(&id).await;
    let mut anns = ann.live(json!({})).await;
    let mut bobs = bob.live(json!({})).await;
    let both = [&ann, &bob];
    anns.wait_for_presence(&id, &both, json!({})).await;

    // Rooms that are not ours, and people who are leaving, do not count.
    let sharing = json!([{ "source": "MICROPHONE" }, { "source": "SCREEN_SHARE" }]);
    let mut leaving = device(&bob, json!([]));
    leaving["state"] = json!("DISCONNECTED");
    media.set(json!({
        (lounge.as_str()): [device(&ann, json!([])), device(&ann, sharing), leaving],
        "test": [device(&bob, json!([]))],
        (uuid::Uuid::new_v4().to_string()): [device(&bob, json!([]))],
    }));
    let calls = json!({ (lounge.as_str()): { (ann.id.as_str()): { "sharing_screen": true } } });
    anns.wait_for_presence(&id, &both, calls.clone()).await;
    bobs.wait_for_presence(&id, &both, calls.clone()).await;

    // Hiding the channel hides its call at once, and showing it brings the call back.
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let everyone = details["roles"][0]["id"].as_str().unwrap();
    let limit = format!("/channels/{lounge}/overrides/{everyone}");
    ann.put(&limit, json!({ "deny": ["view_channel"] })).await.ok(204);
    bobs.wait_for_presence(&id, &both, json!({})).await;
    ann.put(&limit, json!({})).await.ok(204);
    bobs.wait_for_presence(&id, &both, calls).await;

    let paused = json!([{ "source": "SCREEN_SHARE", "muted": true }]);
    media.set(json!({ (lounge.as_str()): [device(&ann, paused)] }));
    let calls = json!({ (lounge.as_str()): { (ann.id.as_str()): { "sharing_screen": false } } });
    bobs.wait_for_presence(&id, &both, calls).await;
    media.set(json!({ (lounge.as_str()): [] }));
    bobs.wait_for_presence(&id, &both, json!({})).await;
}

#[sqlx::test]
async fn someone_who_joins_a_server_sees_who_is_there(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.admin("bob").await;
    let _anns = ann.live(json!({})).await;
    let mut bobs = bob.live(json!({})).await;
    let code = ann.invite(&id).await;
    bob.post("/invites/accept", json!({ "code": code })).await.ok(200);
    bobs.wait_for_presence(&id, &[&ann, &bob], json!({})).await;
}
