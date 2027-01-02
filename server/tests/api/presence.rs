use std::{
    sync::{Arc, Mutex},
    time::Duration,
};

use axum::{Json, Router, extract::State, http::StatusCode, routing::post};
use serde_json::{Value, json};
use sqlx::PgPool;
use tokio::sync::{MutexGuard, Notify, watch};

use crate::common::{Client, TestServer, text};

/// Stands in for LiveKit. Holds the participants of each room, or nothing when it is
/// failing. Disconnecting a device takes as long as the second part says. The fourth part has
/// what the server asked for when it made a room, and the fifth one how often it asked for all
/// rooms. It gets no answer to that while a test holds the last one.
#[derive(Clone, Default)]
pub struct Media(
    Arc<Mutex<Option<Value>>>,
    Arc<Mutex<Duration>>,
    Arc<Notify>,
    Arc<Mutex<Vec<Value>>>,
    watch::Sender<u64>,
    Arc<tokio::sync::Mutex<()>>,
);

impl Media {
    pub async fn start() -> (Self, String) {
        let media = Self(
            Arc::new(Mutex::new(Some(json!({})))),
            Arc::default(),
            Arc::default(),
            Arc::default(),
            watch::Sender::default(),
            Arc::default(),
        );
        let rooms = async |State(media): State<Media>| {
            media.4.send_modify(|asked| *asked += 1);
            drop(media.5.lock().await);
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
        let remove = async |State(media): State<Media>, Json(body): Json<Value>| {
            media.2.notify_one();
            let delay = *media.1.lock().unwrap();
            tokio::time::sleep(delay).await;
            media.edit(&body, |people, at| drop(people.remove(at)))
        };
        let update = async |State(media): State<Media>, Json(body): Json<Value>| {
            media.edit(&body, |people, at| people[at]["permission"] = body["permission"].clone())
        };
        let create = async |State(media): State<Media>, Json(body): Json<Value>| {
            let mut rooms = media.0.lock().unwrap();
            let rooms = rooms.as_mut().ok_or(StatusCode::BAD_GATEWAY)?;
            rooms[body["name"].as_str().unwrap()] = json!([]);
            media.3.lock().unwrap().push(body);
            Ok::<_, StatusCode>(Json(json!({})))
        };
        let delete = async |State(media): State<Media>, Json(body): Json<Value>| {
            let mut rooms = media.0.lock().unwrap();
            let rooms = rooms.as_mut().ok_or(StatusCode::BAD_GATEWAY)?;
            let room = body["room"].as_str().unwrap();
            let gone = rooms.as_object_mut().unwrap().remove(room);
            gone.map(|_| Json(json!({}))).ok_or(StatusCode::NOT_FOUND)
        };
        let router = Router::new()
            .route("/twirp/livekit.RoomService/CreateRoom", post(create))
            .route("/twirp/livekit.RoomService/DeleteRoom", post(delete))
            .route("/twirp/livekit.RoomService/ListRooms", post(rooms))
            .route("/twirp/livekit.RoomService/ListParticipants", post(people))
            .route("/twirp/livekit.RoomService/RemoveParticipant", post(remove))
            .route("/twirp/livekit.RoomService/UpdateParticipant", post(update))
            .with_state(media.clone());
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}", listener.local_addr().unwrap());
        tokio::spawn(async move { axum::serve(listener, router).await });
        (media, url)
    }

    pub fn set(&self, rooms: Value) {
        *self.0.lock().unwrap() = Some(rooms);
    }

    /// The devices in a room at this moment.
    pub fn now(&self, room: &str) -> Value {
        self.0.lock().unwrap().as_ref().unwrap()[room].clone()
    }

    /// What the server asked for when it made rooms, in order.
    pub fn made(&self) -> Vec<Value> {
        self.3.lock().unwrap().clone()
    }

    /// The names of all rooms at this moment.
    pub fn names(&self) -> Vec<String> {
        let rooms = self.0.lock().unwrap();
        rooms.as_ref().unwrap().as_object().unwrap().keys().cloned().collect()
    }

    /// Waits until exactly these rooms are left.
    pub async fn wait_for_rooms(&self, wanted: &[&str]) {
        for _ in 0..100 {
            if self.names() == wanted {
                return;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        assert_eq!(self.names(), wanted);
    }

    /// Waits until the server has looked at every call from start to end. It asks for all rooms
    /// at the start of each look, and never has two looks at the same time.
    pub async fn look_around(&self) {
        self.wait_for_looks(2).await;
    }

    /// Waits until one look has ended, and keeps the next one from starting for as long as the
    /// answer is held, though no longer than the server waits for an answer.
    pub async fn between_looks(&self) -> MutexGuard<'_, ()> {
        let held = self.5.lock().await;
        self.wait_for_looks(1).await;
        held
    }

    async fn wait_for_looks(&self, count: u64) {
        let mut asked = self.4.subscribe();
        let before = *asked.borrow();
        let looks = asked.wait_for(|asked| *asked >= before + count);
        tokio::time::timeout(Duration::from_secs(20), looks).await.expect("no look").unwrap();
    }

    pub fn slow_down(&self, delay: Duration) {
        *self.1.lock().unwrap() = delay;
    }

    /// Waits until the server asks to disconnect someone.
    pub async fn wait_until_removing(&self) {
        tokio::time::timeout(Duration::from_secs(5), self.2.notified()).await.unwrap();
    }

    pub fn fail(&self) {
        *self.0.lock().unwrap() = None;
    }

    fn edit(
        &self,
        body: &Value,
        change: impl FnOnce(&mut Vec<Value>, usize),
    ) -> Result<Json<Value>, StatusCode> {
        let mut rooms = self.0.lock().unwrap();
        let rooms = rooms.as_mut().ok_or(StatusCode::BAD_GATEWAY)?;
        // The room can be gone by now.
        let room = rooms.get_mut(body["room"].as_str().unwrap()).and_then(Value::as_array_mut);
        let people = room.ok_or(StatusCode::NOT_FOUND)?;
        let at = people.iter().position(|p| p["identity"] == body["identity"]);
        change(people, at.ok_or(StatusCode::NOT_FOUND)?);
        Ok(Json(json!({})))
    }

    /// Waits until the first device in the room has exactly this permission.
    pub async fn wait_for_permission(&self, room: &str, wanted: &Value) {
        let mut now = Value::Null;
        for _ in 0..100 {
            now = self.0.lock().unwrap().as_ref().unwrap()[room][0]["permission"].clone();
            if now == *wanted {
                return;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        assert_eq!(now, *wanted);
    }

    /// Waits until exactly these devices are left in the room.
    pub async fn wait_for(&self, room: &str, wanted: &[&Value]) {
        let identities = |people: &[Value]| -> Vec<Value> {
            people.iter().map(|p| p["identity"].clone()).collect()
        };
        let wanted: Vec<Value> = wanted.iter().map(|d| d["identity"].clone()).collect();
        for _ in 0..100 {
            if let Some(rooms) = &*self.0.lock().unwrap()
                && identities(rooms[room].as_array().unwrap()) == wanted
            {
                return;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        panic!("wanted {wanted:?}, found {:?}", self.0.lock().unwrap());
    }
}

/// A device in a call, using the person's real session.
pub async fn device(person: &Client, tracks: Value) -> Value {
    let sessions = person.get("/me/sessions").await.ok(200);
    let current = sessions.as_array().unwrap().iter().find(|s| s["current"] == true).unwrap();
    let identity = format!("{}:{}", person.id, text(&current["id"]));
    let permission = json!({
        "can_subscribe": true,
        "can_publish": true,
        "can_publish_sources": ["MICROPHONE", "CAMERA", "SCREEN_SHARE", "SCREEN_SHARE_AUDIO"],
    });
    json!({
        "identity": identity, "state": "ACTIVE", "tracks": tracks, "permission": permission,
    })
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
    let mut leaving = device(&bob, json!([])).await;
    leaving["state"] = json!("DISCONNECTED");
    media.set(json!({
        (lounge.as_str()): [device(&ann, json!([])).await, device(&ann, sharing).await, leaving],
        "test": [device(&bob, json!([])).await],
    }));
    let calls = json!({ (lounge.as_str()): { (ann.id.as_str()): { "sharing_screen": true, "muted": false, "being_removed": false, "priority": false, "recording": false } } });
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
    media.set(json!({ (lounge.as_str()): [device(&ann, paused).await] }));
    let calls = json!({ (lounge.as_str()): { (ann.id.as_str()): { "sharing_screen": false, "muted": false, "being_removed": false, "priority": false, "recording": false } } });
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

#[sqlx::test]
async fn losing_access_ends_that_persons_part_in_a_call(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let phone = server.sign_in("bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    let none = json!([]);
    let host = device(&ann, none.clone()).await;
    let (bobs, phones) = (device(&bob, none.clone()).await, device(&phone, none.clone()).await);
    let cats = device(&cat, none).await;
    // A session of one person cannot be used under another person's name.
    let session = text(&cats["identity"]).split_off(37);
    let mut fake = cats.clone();
    fake["identity"] = json!(format!("{}:{session}", ann.id));
    let mut stranger = cats.clone();
    stranger["identity"] = json!("listener");
    media.set(json!({
        (lounge.as_str()): [host, bobs, phones, cats, fake, stranger],
        // Not named after a channel, so not ours to touch.
        "test": [stranger],
    }));
    media.wait_for(&lounge, &[&host, &bobs, &phones, &cats]).await;
    media.wait_for("test", &[&stranger]).await;

    // Signing out one device leaves the other in the call.
    phone.post("/sign-out", Value::Null).await.ok(204);
    media.wait_for(&lounge, &[&host, &bobs, &cats]).await;
    // A timeout ends their part too, for as long as it lasts.
    let timeout = format!("/servers/{id}/timeouts/{}", bob.id);
    ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    media.wait_for(&lounge, &[&host, &cats]).await;
    ann.delete(&timeout).await.ok(204);
    media.set(json!({ (lounge.as_str()): [host, bobs, cats] }));
    // Even when the media server is away at that moment.
    media.fail();
    ann.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    media.set(json!({ (lounge.as_str()): [host, bobs, cats] }));
    media.wait_for(&lounge, &[&host, &cats]).await;
    // Coming back with an old token does not help.
    media.set(json!({ (lounge.as_str()): [host, bobs, cats] }));
    media.wait_for(&lounge, &[&host, &cats]).await;

    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let everyone = text(&details["roles"][0]["id"]);
    let limit = format!("/channels/{lounge}/overrides/{everyone}");
    ann.put(&limit, json!({ "deny": ["connect"] })).await.ok(204);
    media.wait_for(&lounge, &[&host]).await;
    ann.delete(&format!("/channels/{lounge}")).await.ok(204);
    media.wait_for(&lounge, &[]).await;
}

#[sqlx::test]
async fn losing_speak_a_camera_or_share_takes_effect_during_the_call(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let bobs = device(&bob, json!([])).await;
    media.set(json!({ (lounge.as_str()): [bobs] }));
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let limit = format!("/channels/{lounge}/overrides/{}", text(&details["roles"][0]["id"]));

    let pictures = json!(["CAMERA", "SCREEN_SHARE"]);
    let no_camera = json!(["MICROPHONE", "SCREEN_SHARE", "SCREEN_SHARE_AUDIO"]);
    let all = json!(["MICROPHONE", "CAMERA", "SCREEN_SHARE", "SCREEN_SHARE_AUDIO"]);
    for (deny, may_send) in [
        (json!(["speak"]), pictures),
        (json!(["use_camera"]), no_camera),
        (json!(["speak", "use_camera", "share_screen"]), json!([])),
        (json!([]), all),
    ] {
        ann.put(&limit, json!({ "deny": deny, "knows_parts": true })).await.ok(204);
        let wanted = json!({
            "can_subscribe": true,
            "can_publish": may_send != json!([]),
            "can_publish_data": false,
            "can_publish_sources": may_send,
        });
        media.wait_for_permission(&lounge, &wanted).await;
    }
}

#[sqlx::test]
async fn moderators_see_who_could_not_be_removed_yet(db: PgPool) {
    let (media, url) = Media::start().await;
    let server = TestServer::start_with_media(db, &url).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let lounge = ann.voice_channel(&id).await;
    let bob = server.join(&ann, &id, "bob").await;
    let (anns, bobs) = (device(&ann, json!([])).await, device(&bob, json!([])).await);
    let rooms = json!({ (lounge.as_str()): [anns, bobs] });
    media.set(rooms.clone());
    let person = |being_removed: bool| json!({ "sharing_screen": false, "muted": false, "being_removed": being_removed, "priority": false, "recording": false });
    let mut live = ann.live(json!({})).await;
    let here = json!({ (lounge.as_str()): {
        (ann.id.as_str()): person(false), (bob.id.as_str()): person(false) } });
    live.wait_for_presence(&id, &[&ann], here).await;

    media.fail();
    ann.delete(&format!("/servers/{id}/members/{}", bob.id)).await.ok(204);
    let still = json!({ (lounge.as_str()): {
        (ann.id.as_str()): person(false), (bob.id.as_str()): person(true) } });
    live.wait_for_presence(&id, &[&ann], still).await;
    // Later nothing is known about the call any more, except that he may still be there.
    let alone = json!({ (lounge.as_str()): { (bob.id.as_str()): person(true) } });
    live.wait_for_presence(&id, &[&ann], alone).await;

    media.set(rooms);
    media.wait_for(&lounge, &[&anns]).await;
    let gone = json!({ (lounge.as_str()): { (ann.id.as_str()): person(false) } });
    live.wait_for_presence(&id, &[&ann], gone).await;
}
