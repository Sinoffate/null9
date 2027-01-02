//! Guests: people without an account in one call. The numbers are those of "How it is tested"
//! in `docs/guests.md`. Whose turn it is to change the keys is in `src/keys/call/tests.rs`.

use std::{collections::BTreeSet, time::Duration};

use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;
use tokio::time::sleep;
use uuid::Uuid;

use crate::{
    common::{Client, Live, TestServer, text},
    deletion::holding,
    keys::Phone,
    permissions::claims,
    presence::{Media, device},
    profiles::picture,
    server_log::Log,
    stream_reactions::heard,
    terminals,
    watch::End,
};

/// Ann owns the server and is in the call of the lounge.
struct Scene {
    server: TestServer,
    media: Media,
    url: String,
    ann: Client,
    id: String,
    lounge: String,
    anns: Value,
}

/// Someone who used a pass.
pub struct Guest {
    pub client: Client,
    pub identity: String,
}

impl Guest {
    pub fn new(server: &TestServer, joined: &Value) -> Self {
        let mut client = server.person(&text(&joined["user_id"]));
        client.token = Some(text(&joined["token"]));
        let identity = format!("{}:{}", client.id, text(&joined["session_id"]));
        Self { client, identity }
    }

    fn device(&self, sources: Value) -> Value {
        json!({ "identity": self.identity, "state": "ACTIVE", "tracks": [],
            "permission": may_send(sources) })
    }

    pub async fn live(&self) -> Live {
        let mut live = self.client.open("/guest/live").await;
        assert_eq!(live.next_of_any().await["type"], "ready");
        live
    }
}

fn may_send(sources: Value) -> Value {
    json!({
        "can_subscribe": true, "can_publish": sources != json!([]), "can_publish_data": false,
        "can_publish_sources": sources,
    })
}

fn microphone() -> Value {
    json!(["MICROPHONE"])
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let (media, url) = Media::start().await;
        let server = TestServer::start_with_media(db, &url).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let lounge = ann.voice_channel(&id).await;
        let anns = device(&ann, json!([])).await;
        let s = Self { server, media, url, ann, id, lounge, anns };
        s.room(&[]);
        s.look_around().await;
        s
    }

    /// Ann and these are in the call.
    fn room(&self, others: &[&Value]) {
        let mut people = vec![&self.anns];
        people.extend(others);
        self.media.set(json!({ (self.lounge.as_str()): people }));
    }

    /// Waits until the server has looked at every call.
    async fn look_around(&self) {
        self.media.look_around().await;
    }

    fn passes(&self) -> String {
        format!("/channels/{}/guest-passes", self.lounge)
    }

    async fn make(&self, maker: &Client, body: Value) -> Value {
        maker.post(&self.passes(), body).await.ok(201)
    }

    async fn code(&self) -> String {
        text(&self.make(&self.ann, json!({})).await["code"])
    }

    async fn guest(&self, code: &str, name: &str) -> Guest {
        Guest::new(&self.server, &join(&self.server, code, name).await.ok(201))
    }

    /// Someone with the right to make passes, and a pass of theirs.
    async fn maker(&self, name: &str, body: Value) -> (Client, String) {
        let maker = self.server.join(&self.ann, &self.id, name).await;
        self.ann.give_role(&self.id, &maker, json!(["invite_guests"])).await;
        let code = text(&self.make(&maker, body).await["code"]);
        (maker, code)
    }

    /// Why each pass ended, the last one first.
    async fn reasons(&self) -> Vec<String> {
        let path = format!("/servers/{}/log?action=guest_pass_ended", self.id);
        let page = self.ann.get(&path).await.ok(200);
        let entries = page["entries"].as_array().unwrap().iter();
        entries.map(|entry| text(&entry["details"]["reason"])).collect()
    }

    /// Waits until this guest is out of the call, and can do nothing any more.
    async fn is_out(&self, guest: &Guest, others: &[&Value]) {
        let mut wanted = vec![&self.anns];
        wanted.extend(others);
        self.media.wait_for(&self.lounge, &wanted).await;
        guest.client.post("/guest/call", Value::Null).await.ok(401);
        // Not with a token for the media server from before either.
        let back = guest.device(microphone());
        let mut people = wanted.clone();
        people.push(&back);
        self.media.set(json!({ (self.lounge.as_str()): people }));
        self.media.wait_for(&self.lounge, &wanted).await;
    }
}

pub async fn join(server: &TestServer, code: &str, name: &str) -> crate::common::Reply {
    let body = json!({ "code": code, "name": name });
    // Each from an address of its own, because there is a limit for one.
    let address = format!("198.51.{}.{}", rand::random::<u8>(), rand::random::<u8>());
    server.anyone().send_from(&address, Method::POST, "/guest/join", Some(body)).await
}

/// The next list of the people in the call that is as the test wants it.
async fn people(live: &mut Live, is_right: impl Fn(&Value) -> bool) -> Value {
    loop {
        let message = live.next_of_any().await;
        assert!(message.is_object(), "closed with {message}");
        if message["type"] == "people" && is_right(&message) {
            return message;
        }
    }
}

/// Reads every route that the server has from the only place where it lists them.
pub fn addresses() -> Vec<(String, Vec<Method>)> {
    let source = include_str!("../../src/lib.rs");
    let start = source.find("fn router(app: App)").unwrap();
    let routes = &source[start..start + source[start..].find("\n}\n").unwrap()];
    for other in [".route_service(", ".merge(", ".nest_service(", "any(", "on("] {
        assert!(!routes.contains(other), "this test can't read {other}");
    }
    assert_eq!(routes.matches(".nest(").count(), 1);
    let nested = routes.find("Router::new()\n        .route(\"/healthz\"").unwrap();
    let mut found = Vec::new();
    for (at, _) in routes.match_indices(".route(") {
        let rest = &routes[at + ".route(".len()..];
        let mut depth = 1;
        let end = rest.find(|c| {
            depth += i32::from(c == '(') - i32::from(c == ')');
            depth == 0
        });
        let route = &rest[..end.unwrap()];
        let path = route.split('"').nth(1).unwrap();
        let methods = [
            ("get(", Method::GET),
            ("post(", Method::POST),
            ("put(", Method::PUT),
            ("patch(", Method::PATCH),
            ("delete(", Method::DELETE),
        ];
        let handlers = route.rsplit_once('"').unwrap().1;
        let has = |name: &str| {
            handlers.match_indices(name).any(|(at, _)| {
                let before = handlers[..at].chars().next_back();
                before.is_none_or(|c| !c.is_alphanumeric() && c != '_' && c != ':')
            })
        };
        let methods: Vec<Method> =
            methods.into_iter().filter(|(name, _)| has(name)).map(|(_, method)| method).collect();
        assert!(!methods.is_empty(), "{route}");
        let path = if at < nested { path } else { path.strip_prefix("/api/v1").unwrap_or(path) };
        found.push((path.to_owned(), methods));
    }
    found
}

/// Open to anyone, with an account or without. They look at no token.
const FOR_STRANGERS: [&str; 16] = [
    "POST /sign-in",
    "POST /register",
    "POST /setup",
    "GET /about",
    // Only what time it is.
    "GET /clock",
    "GET /healthz",
    "POST /guest/look",
    "POST /guest/join",
    // Before a sign-in, there is no token to look at. See `docs/own-login.md`.
    "GET /own-login/back",
    "POST /own-login/press",
    "POST /own-login/logout",
    "POST /own-login/attempts",
    "POST /own-login/sign-in",
    // How other machines and apps find out which machine is in charge.
    "GET /takeover",
    "POST /takeover/record",
    "POST /takeover/hand-over",
];

/// What `docs/guests.md` opens to guests. **Anything new here needs a security review.**
const FOR_GUESTS: [&str; 5] = [
    "POST /guest/call",
    "GET /guest/live",
    "GET /guest/terminals/{group}/live",
    "GET /guest/pictures/{picture}",
    "POST /guest/leave",
];

/// Number 1. Whatever is added to the server is closed to guests until it is on the list.
#[sqlx::test]
async fn no_address_answers_a_guest_unless_the_design_opens_it(db: PgPool) {
    let s = Scene::start(db).await;
    let guest = s.guest(&s.code().await, "Gus").await;
    let addresses = addresses();
    assert!(addresses.len() > 130, "{}", addresses.len());
    let mut open = BTreeSet::new();
    for (path, methods) in addresses {
        let pattern = path.clone();
        let mut path = path
            .replace("{server}", &s.id)
            .replace("{channel}", &s.lounge)
            .replace("{user}", &s.ann.id);
        while let Some((before, rest)) = path.clone().split_once('{') {
            let rest = rest.split_once('}').unwrap().1;
            path = format!("{before}{}{rest}", Uuid::new_v4());
        }
        for method in methods {
            let name = format!("{method} {pattern}");
            if FOR_STRANGERS.contains(&name.as_str()) {
                continue;
            }
            let ask = async |who: &Client| who.raw(method.clone(), &path).send().await.unwrap();
            if FOR_GUESTS.contains(&name.as_str()) {
                // The other way round, a member is no guest.
                assert_eq!(ask(&s.ann).await.status(), 401, "{name} answers a member");
                open.insert(name);
                continue;
            }
            assert_eq!(ask(&guest.client).await.status(), 401, "{name} answers a guest");
        }
    }
    assert_eq!(open, FOR_GUESTS.map(String::from).into());
    // They do answer a guest. Leaving comes last, because it is the end.
    guest.client.post("/guest/call", Value::Null).await.ok(200);
    guest.client.get(&format!("/guest/pictures/{}", Uuid::new_v4())).await.ok(404);
    guest.live().await;
    guest.client.post("/guest/leave", Value::Null).await.ok(204);
    guest.client.post("/guest/call", Value::Null).await.ok(401);
}

/// The rest of number 1.
#[sqlx::test]
async fn a_guest_code_and_an_invite_are_no_good_for_each_other(db: PgPool) {
    let s = Scene::start(db).await;
    let (code, invite) = (s.code().await, s.ann.invite(&s.id).await);
    let bob = s.server.admin("bob").await;
    bob.post("/invites/accept", json!({ "code": code })).await.ok(403);
    let account = json!({ "invite": code, "username": "cat", "password": "a long password" });
    s.server.anyone().post("/register", account).await.ok(403);
    let refused = join(&s.server, &invite, "Gus").await.ok(403);
    assert_eq!(refused["error"]["code"], "guest_pass_not_valid");

    let look = async |code: &str| {
        s.server.anyone().post("/guest/look", json!({ "code": code })).await.ok(403)
    };
    let never = look("AAAAAAAAAAAAAAAAAAAAAA").await;
    s.guest(&code, "Gus").await;
    // The same for one that is used up, and for one that is over.
    assert_eq!(look(&code).await, never);
    let pass = s.make(&s.ann, json!({})).await;
    s.ann.delete(&format!("{}/{}", s.passes(), text(&pass["id"]))).await.ok(204);
    assert_eq!(look(&text(&pass["code"])).await, never);
    assert_eq!(join(&s.server, &text(&pass["code"]), "Gus").await.ok(403), never);
}

#[sqlx::test]
async fn nobody_comes_as_a_guest_during_a_lockdown(db: PgPool) {
    let s = Scene::start(db).await;
    let pass = s.make(&s.ann, json!({ "max_uses": 2 })).await;
    let code = text(&pass["code"]);
    let inside = s.guest(&code, "Gus").await;
    let path = format!("/servers/{}/lockdown", s.id);
    s.ann.post(&path, json!({ "minutes": 5 })).await.ok(201);
    let refused = join(&s.server, &code, "Max").await.ok(403);
    assert_eq!(refused["error"]["code"], "joining_paused");
    // A code that is no good says nothing about it.
    let wrong = join(&s.server, "AAAAAAAAAAAAAAAAAAAAAA", "Max").await.ok(403);
    assert_eq!(wrong["error"]["code"], "guest_pass_not_valid");
    // Like members, whoever is in already stays, and the pass was not used up.
    inside.client.post("/guest/call", Value::Null).await.ok(200);
    s.ann.delete(&path).await.ok(204);
    join(&s.server, &code, "Max").await.ok(201);
}

#[sqlx::test]
async fn a_guest_sees_where_they_go_before_giving_a_name(db: PgPool) {
    let s = Scene::start(db).await;
    let body = json!({ "expires_in_minutes": 90, "max_uses": 2, "may_speak": false });
    let pass = s.make(&s.ann, body).await;
    let code = text(&pass["code"]);
    assert_eq!(code.len(), 22);
    assert_eq!((&pass["uses"], &pass["max_uses"]), (&json!(0), &json!(2)));
    let offer = s.server.anyone().post("/guest/look", json!({ "code": code })).await.ok(200);
    assert_eq!(
        offer,
        json!({
            "server_name": "Test", "channel_name": offer["channel_name"], "made_by": "ann",
            "expires_at": pass["expires_at"], "may_speak": false,
            "is_recorded": false, "is_someone_there": true, "host_name": "Ann", "host_contact": "ann@example.org", "youngest_age": 16,
            "privacy_url": null,
        })
    );

    // A pass that lets them only listen.
    let gus = s.guest(&code, "  Gus ").await;
    let call = gus.client.post("/guest/call", Value::Null).await.ok(200);
    assert_eq!((&call["room"], call.get("screen_limits")), (&json!(s.lounge), None));
    assert_eq!(call.get("has_signs"), None);
    assert_eq!(call.get("has_line"), None);
    let claims = claims(&call);
    assert_eq!((&claims["sub"], &claims["name"]), (&json!(gus.identity), &json!("")));
    assert_eq!(
        claims["video"],
        json!({
            "room": s.lounge, "roomJoin": true, "canSubscribe": true, "canPublish": false,
            "canPublishData": false, "canPublishSources": [],
        })
    );
    // Ann sees who used it, and never the code again.
    let list = s.ann.get(&s.passes()).await.ok(200);
    let mut wanted = pass.clone();
    wanted.as_object_mut().unwrap().retain(|key, _| key != "code" && key != "older_apps");
    wanted["uses"] = json!(1);
    wanted["guests"] = json!([{ "user_id": gus.client.id, "name": "Gus" }]);
    assert_eq!(list, json!([wanted]));
}

#[sqlx::test]
async fn only_those_with_the_right_make_passes_and_see_them(db: PgPool) {
    let s = Scene::start(db).await;
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    bob.post(&s.passes(), json!({})).await.ok(403);
    bob.get(&s.passes()).await.ok(403);
    s.ann.give_role(&s.id, &bob, json!(["invite_guests"])).await;
    let of_ann = s.make(&s.ann, json!({})).await;
    let of_bob = s.make(&bob, json!({})).await;
    let ids = async |who: &Client| -> Vec<Value> {
        let list = who.get(&s.passes()).await.ok(200);
        list.as_array().unwrap().iter().map(|pass| pass["id"].clone()).collect()
    };
    assert_eq!(ids(&bob).await, [of_bob["id"].clone()]);
    assert_eq!(ids(&s.ann).await, [of_ann["id"].clone(), of_bob["id"].clone()]);
    let path = |pass: &Value| format!("{}/{}", s.passes(), text(&pass["id"]));
    bob.delete(&path(&of_ann)).await.ok(404);
    s.ann.delete(&path(&of_bob)).await.ok(204);
    assert_eq!(ids(&bob).await.len(), 0);

    for wrong in [
        json!({ "expires_in_minutes": 0 }),
        json!({ "expires_in_minutes": 1441 }),
        json!({ "max_uses": 0 }),
        json!({ "max_uses": 11 }),
    ] {
        s.ann.post(&s.passes(), wrong).await.ok(400);
    }
    // Text channels hold no calls.
    let details = s.ann.get(&format!("/servers/{}", s.id)).await.ok(200);
    let channels = details["channels"].as_array().unwrap();
    let words = text(&channels.iter().find(|c| c["kind"] == "text").unwrap()["id"]);
    s.ann.post(&format!("/channels/{words}/guest-passes"), json!({})).await.ok(403);
    // It takes `connect` there too.
    let deny = format!("/channels/{}/overrides/members/{}", s.lounge, bob.id);
    s.ann.put(&deny, json!({ "deny": ["connect"] })).await.ok(204);
    bob.post(&s.passes(), json!({})).await.ok(403);
}

#[sqlx::test]
async fn passes_and_guests_have_limits(db: PgPool) {
    let s = Scene::start(db).await;
    let code = text(&s.make(&s.ann, json!({ "max_uses": 10 })).await["code"]);
    for number in 0..10 {
        s.guest(&code, &format!("Guest {number}")).await;
    }
    let more = s.code().await;
    let refused = join(&s.server, &more, "Gus").await.ok(409);
    assert_eq!(refused["error"]["code"], "too_many_guests");
    for _ in 0..48 {
        s.make(&s.ann, json!({})).await;
    }
    s.ann.post(&s.passes(), json!({})).await.ok(409);

    // Wrong codes count towards the limit for new accounts from one address. Right ones don't.
    let anyone = s.server.anyone();
    let mut answers = Vec::new();
    for _ in 0..25 {
        let look = json!({ "code": more });
        anyone.send_from("203.0.113.7", Method::POST, "/guest/look", Some(look)).await.ok(200);
    }
    for _ in 0..21 {
        let look = json!({ "code": "wrong" });
        let reply = anyone.send_from("203.0.113.7", Method::POST, "/guest/look", Some(look)).await;
        answers.push(reply.status);
    }
    assert_eq!((answers[19], answers[20]), (403, 429));
    let account = json!({ "invite": "x", "username": "cat", "password": "a long password" });
    let reply = anyone.send_from("203.0.113.7", Method::POST, "/register", Some(account)).await;
    reply.ok(429);
}

/// Number 8.
#[sqlx::test]
async fn a_guest_cannot_take_the_name_of_a_member(db: PgPool) {
    let s = Scene::start(db).await;
    let bill = s.server.join(&s.ann, &s.id, "bill").await;
    bill.patch("/me", json!({ "display_name": "William Tell" })).await.ok(200);
    let code = s.code().await;
    for name in ["bill", "BiII", " B i l l", "\u{412}ILL", "william tell", "WilliamTe11", "Ann"] {
        let refused = join(&s.server, &code, name).await.ok(409);
        assert_eq!(refused["error"]["code"], "name_in_use", "{name}");
    }
    for wrong in ["", "  ", "\u{2800}", "Gus\nTav", &"x".repeat(41)] {
        join(&s.server, &code, wrong).await.ok(400);
    }
    // None of that used the pass.
    s.guest(&code, "Bill 2").await;
}

#[sqlx::test]
async fn everyone_sees_who_brought_a_guest_and_older_apps_still_see_someone(db: PgPool) {
    let s = Scene::start(db).await;
    let (bob, code) = s.maker("bob", json!({})).await;
    let bobs = device(&bob, json!([])).await;
    let gus = s.guest(&code, "Gus").await;
    s.room(&[&bobs, &gus.device(microphone())]);
    let mut live = s.ann.live(json!({})).await;
    let presence = loop {
        let presence = live.next_presence().await;
        if presence.get("guests").is_some() {
            break presence;
        }
    };
    // Where an older app looks, the guest is like anyone else in the call. It hides nobody.
    let call = &presence["calls"][&s.lounge];
    assert!(call.get(&gus.client.id).is_some() && call.get(&bob.id).is_some(), "{call}");
    let expires_at = bob.get(&s.passes()).await.ok(200)[0]["expires_at"].clone();
    let shown =
        json!({ "name": "Gus", "guest_of": bob.id, "may_speak": true, "expires_at": expires_at });
    assert_eq!(
        presence["guests"],
        json!({ (s.lounge.as_str()): { (gus.client.id.as_str()): shown } })
    );
    assert!(!presence["online"].as_array().unwrap().contains(&json!(gus.client.id)));

    // Whoever makes a pass learns who in the call has such an app.
    let pass = s.make(&s.ann, json!({})).await;
    let mut both = [s.ann.id.clone(), bob.id.clone()];
    both.sort();
    assert_eq!(pass["older_apps"], json!(both));
    let mut newer = s.ann.open("/live").await;
    newer.say(json!({ "type": "resume", "cursors": {}, "knows_guests": true })).await;
    newer.next_of("ready").await;
    assert_eq!(s.make(&s.ann, json!({})).await["older_apps"], json!([bob.id]));

    // Someone who can't see the channel does not hear of the guest.
    let cat = s.server.join(&s.ann, &s.id, "cat").await;
    let deny = format!("/channels/{}/overrides/members/{}", s.lounge, cat.id);
    s.ann.put(&deny, json!({ "deny": ["view_channel"] })).await.ok(204);
    let presence = cat.live(json!({})).await.next_presence().await;
    assert!(presence.get("guests").is_none(), "{presence}");
}

/// Number 2.
#[sqlx::test]
async fn a_phone_that_asks_who_is_in_a_call_hears_who_is_a_guest(db: PgPool) {
    let s = Scene::start(db).await;
    let gus = s.guest(&s.code().await, "Gus").await;
    let asks = async || {
        let mut phone = s.ann.quiet().await;
        phone.next().await;
        phone.say(json!({ "calls": { "channels": [s.lounge], "names": true } })).await;
        phone.next().await["calls"][&s.lounge].take()
    };
    let hears = async |wanted: Value| {
        let wait = async {
            while asks().await != wanted {
                sleep(Duration::from_millis(200)).await;
            }
        };
        tokio::time::timeout(Duration::from_secs(10), wait).await.unwrap();
    };
    let ann = json!({ "user_id": s.ann.id, "name": "ann" });
    let guest = json!({ "user_id": gus.client.id, "name": "Gus", "is_guest": true });
    s.media.set(json!({ (s.lounge.as_str()): [s.anns, gus.device(json!([]))] }));
    hears(json!({ "count": 2, "people": [ann, guest] })).await;
    // For a minute, a guest may be there alone.
    s.media.set(json!({ (s.lounge.as_str()): [gus.device(json!([]))] }));
    hears(json!({ "count": 1, "people": [guest] })).await;
}

#[sqlx::test]
async fn a_guest_hears_nothing_from_outside_the_call(db: PgPool) {
    let s = Scene::start(db).await;
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    let body = json!({ "name": "Secret plans", "kind": "voice" });
    let path = format!("/servers/{}/channels", s.id);
    let other = text(&s.ann.post(&path, body).await.ok(201)["id"]);
    let words =
        text(&s.ann.post(&path, json!({ "name": "words", "kind": "text" })).await.ok(201)["id"]);
    let (maker, code) = s.maker("mia", json!({ "max_uses": 2 })).await;
    let gus = s.guest(&code, "Gus").await;
    let tav = s.guest(&code, "Tav").await;
    let mut live = gus.live().await;

    // Not in the call yet, so they see nobody.
    let first = people(&mut live, |_| true).await;
    assert_eq!(first, json!({ "type": "people", "may_speak": true, "people": {} }));
    s.ann.set_picture(picture()).await.ok(200);
    let bobs = device(&bob, json!([])).await;
    let (of_gus, of_tav) = (gus.device(microphone()), tav.device(microphone()));
    s.media.set(json!({
        (s.lounge.as_str()): [s.anns, of_gus, of_tav], (other.as_str()): [bobs],
    }));
    let seen = people(&mut live, |m| m["people"].as_object().unwrap().len() == 3).await;
    let ann = &seen["people"][&s.ann.id];
    let shown = json!({
        "display_name": "ann", "picture": ann["picture"], "is_guest": false, "muted": false,
        "self_muted": false, "deafened": false, "voice_effect": false, "sharing_screen": false,
        "has_camera_on": false, "being_removed": false, "priority": false, "recording": false, "watch_groups": [],
    });
    assert_eq!(ann, &shown);
    // Whoever brought them is not in the call, so nothing says who that is.
    let other_guest = &seen["people"][&tav.client.id];
    assert_eq!(other_guest["is_guest"], true);
    assert!(other_guest.get("guest_of").is_none());
    let pictured = format!("/guest/pictures/{}", text(&ann["picture"]));
    gus.client.get(&pictured).await.ok(200);

    // Now everything happens at once, also what this server doesn't know yet.
    let mut anns = s.ann.live(json!({})).await;
    let mut bobs = bob.live(json!({})).await;
    s.ann.say(&words, "hello @bob").await;
    bob.patch("/me", json!({ "display_name": "Robert" })).await.ok(200);
    bob.set_picture(picture()).await.ok(200);
    bob.put("/me/status", json!({ "availability": "away", "words": "Lunch" })).await.ok(200);
    s.server.join(&s.ann, &s.id, "zoe").await;
    let poke = format!("/servers/{}/members/{}/poke", s.id, bob.id);
    s.ann.post(&poke, json!({ "body": "hey" })).await;
    // Members can take a guest out, but there is no account to report.
    let reports = format!("/servers/{}/reports", s.id);
    let about = |id: &str| json!({ "user_id": id, "reason": "harassment" });
    s.ann.post(&reports, about(&bob.id)).await.ok(201);
    s.ann.post(&reports, about(&gus.client.id)).await.ok(404);
    s.ann.delete(&format!("/servers/{}/members/{}", s.id, maker.id)).await;
    bobs.say(json!({ "type": "talking", "channel_id": other, "talking": true })).await;
    anns.say(json!({ "type": "typing", "channel_id": words })).await;
    sqlx::query(
        "WITH next AS (UPDATE servers SET last_event = last_event + 1 WHERE id = $1::uuid
             RETURNING last_event)
         INSERT INTO events (server_id, seq, kind) SELECT $1::uuid, last_event, 'something_new'
         FROM next",
    )
    .bind(&s.id)
    .execute(&s.server.db)
    .await
    .unwrap();
    // The pass went with its maker, which also shows that the connection was read to the end.
    let mut heard = Vec::new();
    loop {
        let message = live.next_of_any().await;
        if message == 4003 {
            break;
        }
        heard.push(message);
    }
    for message in heard {
        assert!(message["type"] == "people" || message["type"] == "talking", "{message}");
        let words = message.to_string();
        for outside in ["Robert", "bob", "zoe", "mia", "Secret", "hello", "Lunch", other.as_str()] {
            assert!(!words.contains(outside), "{outside} in {words}");
        }
        assert!(!words.contains(&bob.id) && !words.contains(&maker.id));
    }
    // Pictures go with the call too.
    gus.client.get(&pictured).await.ok(401);
}

#[sqlx::test]
async fn guests_see_who_talks_and_only_pictures_of_the_call(db: PgPool) {
    let s = Scene::start(db).await;
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    for who in [&s.ann, &bob] {
        who.set_picture(picture()).await.ok(200);
    }
    let pictures = async |who: &Client| {
        format!("/guest/pictures/{}", text(&who.get("/me").await.ok(200)["picture"]))
    };
    let (anns, bobs) = (pictures(&s.ann).await, pictures(&bob).await);
    let listens = text(&s.make(&s.ann, json!({ "may_speak": false })).await["code"]);
    let gus = s.guest(&s.code().await, "Gus").await;
    let tav = s.guest(&listens, "Tav").await;
    // The server knows that Ann is in the call, and Gus is not in it yet.
    let mut watching = s.ann.live(json!({})).await;
    while watching.next_presence().await["calls"].get(&s.lounge).is_none() {}
    gus.client.get(&anns).await.ok(404);
    s.room(&[&gus.device(microphone()), &tav.device(json!([]))]);
    let mut live = gus.live().await;
    people(&mut live, |m| m["people"].as_object().unwrap().len() == 3).await;
    gus.client.get(&anns).await.ok(200);
    gus.client.get(&bobs).await.ok(404);

    let talks = json!({ "type": "talking", "channel_id": s.lounge, "talking": true });
    // Tav's pass is only for listening, whatever the app says.
    let mut tavs = tav.live().await;
    tavs.say(talks.clone()).await;
    let mut member = s.ann.live(json!({})).await;
    member.say(talks.clone()).await;
    assert_eq!(live.next_talking().await["people"], json!([s.ann.id]));
    live.say(talks).await;
    let mut both = [s.ann.id.clone(), gus.client.id.clone()];
    both.sort();
    assert_eq!(live.next_talking().await["people"], json!(both));
    // Their own mute sign reaches everyone.
    let closed = json!({ "type": "voice_state", "channel_id": s.lounge, "muted": true, "deafened": false, "voice_effect": true });
    live.say(closed).await;
    let has_both = |gus: &Value| gus["self_muted"] == true && gus["voice_effect"] == true;
    people(&mut tavs, |m| has_both(&m["people"][&gus.client.id])).await;
}

/// Ann and a guest with keys for the same call.
async fn in_call_together(s: &Scene, name: &str) -> (Phone, Guest, Phone) {
    let mut anns = Phone::new(&s.ann, &s.lounge).await;
    anns.join().await;
    anns.create_group().await;
    let gus = s.guest(&s.code().await, name).await;
    s.room(&[&gus.device(microphone())]);
    let mut phone = Phone::on(gus.identity.clone(), gus.live().await, &s.lounge);
    phone.join().await;
    anns.commit().await;
    phone.wait_for_welcome().await;
    for phone in [&mut anns, &mut phone] {
        assert_eq!(phone.wait_for("call_everyone_ready").await["epoch"], 1);
    }
    assert_eq!(anns.app.tag(), phone.app.tag());
    (anns, gus, phone)
}

/// Number 3.
#[sqlx::test]
async fn a_guest_hears_nothing_after_the_end_of_the_pass(db: PgPool) {
    let mut s = Scene::start(db.clone()).await;
    let (mut anns, gus, phone) = in_call_together(&s, "Gus").await;
    // Its time is up just while the server restarts.
    s.server.stop().await;
    sqlx::query("UPDATE guest_passes SET expires_at = now()").execute(&db).await.unwrap();
    s.server = TestServer::start_with_media(db.clone(), &s.url).await;
    let gus = Guest { client: gus.client.on(&s.server), identity: gus.identity };
    s.ann = s.ann.on(&s.server);
    gus.client.post("/guest/call", Value::Null).await.ok(401);
    anns.live = s.ann.live(json!({})).await;
    anns.resume().await;
    s.is_out(&gus, &[]).await;
    // Everyone who is left changes the keys.
    anns.wait_for("call_resumed").await;
    anns.commit().await;
    assert_eq!(anns.wait_for("call_everyone_ready").await["epoch"], 2);
    assert_ne!(anns.app.tag(), phone.app.tag());
    assert_eq!(s.reasons().await, ["expired"]);
}

#[sqlx::test]
async fn a_guest_who_leaves_uses_up_the_pass_and_the_keys_change(db: PgPool) {
    let s = Scene::start(db).await;
    let (mut anns, gus, mut phone) = in_call_together(&s, "Gustavo").await;
    assert!(!holding(&s.server.db, &["gustavo"]).await.is_empty());
    gus.client.post("/guest/leave", Value::Null).await.ok(204);
    while phone.live.next_of_any().await != 4003 {}
    anns.commit().await;
    assert_ne!(anns.app.tag(), phone.app.tag());
    s.is_out(&gus, &[]).await;
    assert_eq!(s.reasons().await, ["used_up"]);
    // Number 7: nothing holds the typed name.
    assert!(holding(&s.server.db, &["gustavo"]).await.is_empty());
}

/// Number 4.
#[sqlx::test]
async fn a_pass_ends_with_the_rights_of_its_maker(db: PgPool) {
    let s = Scene::start(db).await;
    let channel = |who: &Client| format!("/channels/{}/overrides/members/{}", s.lounge, who.id);
    for (number, wanted) in [
        "maker_left",
        "maker_left",
        "maker_lost_permission",
        "maker_lost_permission",
        "maker_lost_permission",
        "maker_lost_permission",
        "maker_left",
    ]
    .iter()
    .enumerate()
    {
        let (maker, code) = s.maker(&format!("maker{number}"), json!({ "max_uses": 2 })).await;
        let gus = s.guest(&code, "Gus").await;
        let of_gus = gus.device(microphone());
        s.room(&[&of_gus]);
        s.look_around().await;
        s.media.wait_for(&s.lounge, &[&s.anns, &of_gus]).await;
        let id = &maker.id;
        match number {
            0 => s.ann.delete(&format!("/servers/{}/members/{id}", s.id)).await.ok(204),
            1 => s.ann.put(&format!("/servers/{}/bans/{id}", s.id), json!({})).await.ok(204),
            2 => {
                let minutes = json!({ "minutes": 5 });
                s.ann.put(&format!("/servers/{}/timeouts/{id}", s.id), minutes).await.ok(200)
            }
            3 => s.ann.put(&channel(&maker), json!({ "deny": ["connect"] })).await.ok(204),
            4 => s.ann.put(&channel(&maker), json!({ "deny": ["invite_guests"] })).await.ok(204),
            5 => {
                let removal = format!("/channels/{}/call/members/{id}/removal", s.lounge);
                s.ann.put(&removal, Value::Null).await.ok(204)
            }
            _ => {
                let password = json!({ "password": crate::common::PASSWORD });
                maker.post("/me/delete", password).await.ok(204)
            }
        };
        // At once, not only when somebody looks.
        gus.client.post("/guest/call", Value::Null).await.ok(401);
        s.is_out(&gus, &[]).await;
        join(&s.server, &code, "Tav").await.ok(403);
        assert_eq!(s.reasons().await[0], *wanted, "{number}");
    }
}

/// The rest of number 4.
#[sqlx::test]
async fn a_guest_speaks_only_while_whoever_brought_them_may(db: PgPool) {
    let s = Scene::start(db).await;
    let (bob, code) = s.maker("bob", json!({})).await;
    let gus = s.guest(&code, "Gus").await;
    let of_gus = gus.device(microphone());
    s.media.set(json!({ (s.lounge.as_str()): [of_gus, s.anns] }));
    let mut live = gus.live().await;
    let may = async |speak: bool| {
        let sources = if speak { microphone() } else { json!([]) };
        s.media.wait_for_permission(&s.lounge, &may_send(sources)).await;
        let call = gus.client.post("/guest/call", Value::Null).await.ok(200);
        assert_eq!(claims(&call)["video"]["canPublish"], speak);
    };
    may(true).await;
    // A moderator mutes Bob, who isn't even in the call.
    let mute = |who: &str| format!("/channels/{}/call/members/{who}/mute", s.lounge);
    s.ann.put(&mute(&bob.id), Value::Null).await.ok(204);
    may(false).await;
    // A changed app that takes the right back does not keep it.
    s.media.set(json!({ (s.lounge.as_str()): [of_gus, s.anns] }));
    may(false).await;
    // The sign follows the next look at the call, so it can come a moment later.
    let is_muted = |m: &Value| m["people"][&gus.client.id]["muted"] == true;
    people(&mut live, |m| m["may_speak"] == false && is_muted(m)).await;
    s.ann.delete(&mute(&bob.id)).await.ok(204);
    may(true).await;
    let path = format!("/channels/{}/overrides/members/{}", s.lounge, bob.id);
    s.ann.put(&path, json!({ "deny": ["speak"] })).await.ok(204);
    may(false).await;
    s.ann.put(&path, json!({})).await.ok(204);
    may(true).await;

    // Muting the guest works as for a member, with the same permission.
    bob.put(&mute(&gus.client.id), Value::Null).await.ok(403);
    s.ann.put(&mute(&gus.client.id), Value::Null).await.ok(204);
    may(false).await;
    s.ann.delete(&mute(&gus.client.id)).await.ok(204);
    may(true).await;
    s.ann.delete(&mute(&gus.client.id)).await.ok(404);
}

#[sqlx::test]
async fn taking_a_guest_out_ends_the_pass_with_all_its_uses(db: PgPool) {
    let s = Scene::start(db).await;
    let (bob, code) = s.maker("bob", json!({ "max_uses": 3 })).await;
    let gus = s.guest(&code, "Gus").await;
    let tav = s.guest(&code, "Tav").await;
    s.room(&[&gus.device(microphone()), &tav.device(microphone())]);
    let action =
        |what: &str| format!("/channels/{}/call/members/{}/{what}", s.lounge, gus.client.id);
    bob.put(&action("removal"), Value::Null).await.ok(403);
    // Nothing else that can be done to a member works on a guest.
    s.ann.put(&action("camera-stop"), Value::Null).await.ok(404);
    let path = format!("/servers/{}/channels", s.id);
    let other = s.ann.post(&path, json!({ "name": "other", "kind": "voice" })).await.ok(201);
    let to = json!({ "channel_id": other["id"] });
    s.ann.post(&action("move"), to).await.ok(404);
    let ban = format!("/servers/{}/bans/{}", s.id, gus.client.id);
    s.ann.put(&ban, json!({})).await.ok(404);
    s.ann.put(&action("removal"), Value::Null).await.ok(204);
    s.is_out(&gus, &[]).await;
    s.is_out(&tav, &[]).await;
    join(&s.server, &code, "Gus").await.ok(403);
    assert_eq!(s.reasons().await, ["taken_out"]);

    // The log has everything but the name that someone typed.
    let log = s.ann.get(&format!("/servers/{}/log", s.id)).await.ok(200);
    let entries = log["entries"].as_array().unwrap();
    let actions: Vec<&str> = entries[..4].iter().map(|e| e["action"].as_str().unwrap()).collect();
    assert_eq!(actions, ["guest_pass_ended", "channel_created", "guest_joined", "guest_joined"]);
    assert_eq!(
        (&entries[0]["actor_id"], &entries[0]["user_id"]),
        (&json!(s.ann.id), &json!(bob.id))
    );
    assert_eq!(entries[2]["by_server"], true);
    let made = entries.iter().find(|entry| entry["action"] == "guest_pass_created").unwrap();
    assert_eq!((&made["actor_id"], &made["details"]["max_uses"]), (&json!(bob.id), &json!(3)));
    let log = log.to_string();
    assert!(!log.contains("Gus") && !log.contains("Tav") && !log.contains(&code));
}

/// Number 5.
#[sqlx::test]
async fn a_guest_stays_behind_when_the_call_is_split(db: PgPool) {
    let s = Scene::start(db).await;
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    let bobs = device(&bob, json!([])).await;
    let gus = s.guest(&s.code().await, "Gus").await;
    let guss = gus.device(microphone());
    s.room(&[&bobs, &guss]);
    let teams = json!({ "teams": [
        { "name": "Team 1", "people": [bob.id, gus.client.id] },
        { "name": "Team 2", "people": [s.ann.id] },
    ] });
    let done = s.ann.post(&format!("/channels/{}/teams", s.lounge), teams).await.ok(200);
    let results: Vec<_> =
        done["people"].as_array().unwrap().iter().map(|person| text(&person["result"])).collect();
    assert_eq!(results, ["moved", "refused", "moved"]);
    s.media.wait_for(&s.lounge, &[&guss]).await;

    // Their pass is still for the first channel, and nothing lets them into the other.
    let one = text(&done["teams"][0]);
    let call = gus.client.post("/guest/call", Value::Null).await.ok(200);
    assert_eq!(call["room"], json!(s.lounge));
    gus.client.post(&format!("/channels/{one}/call"), Value::Null).await.ok(401);
    s.media.set(json!({ (one.as_str()): [bobs, guss], (s.lounge.as_str()): [s.anns] }));
    s.media.wait_for(&one, &[&bobs]).await;
}

/// A guest who connects slowly finds the call about something that broke, although it is over.
#[sqlx::test]
async fn a_guest_who_connects_keeps_the_call_about_what_broke(db: PgPool) {
    let mut s = Scene::start(db).await;
    let role = s.ann.give_role(&s.id, &s.ann, json!([])).await;
    let body = json!({
        "line": "The game server is down", "role_id": role, "in_charge": s.ann.id,
        "nonce": Uuid::new_v4(),
    });
    let opened = s.ann.post(&format!("/servers/{}/incidents", s.id), body).await.ok(201);
    s.lounge = text(&opened["voice_channel_id"]);
    s.room(&[]);
    s.look_around().await;
    let gus = s.guest(&s.code().await, "Gus").await;
    sqlx::query("UPDATE incident_calls SET last_joined_at = now() - interval '1 hour'")
        .execute(&s.server.db)
        .await
        .unwrap();
    gus.client.post("/guest/call", Value::Null).await.ok(200);
    let is_kept: bool = sqlx::query_scalar(
        "SELECT last_joined_at > now() - interval '1 minute' FROM incident_calls",
    )
    .fetch_one(&s.server.db)
    .await
    .unwrap();
    assert!(is_kept);
}

#[sqlx::test]
async fn guests_have_a_minute_after_the_last_member_leaves(db: PgPool) {
    let s = Scene::start(db).await;
    let (later, code) = (s.code().await, s.code().await);
    let gus = s.guest(&code, "Gus").await;
    let of_gus = gus.device(microphone());
    s.room(&[&of_gus]);
    s.look_around().await;
    let since = async || -> Vec<bool> {
        let query = "SELECT alone_since IS NOT NULL FROM guest_passes ORDER BY id";
        sqlx::query_scalar(query).fetch_all(&s.server.db).await.unwrap()
    };
    assert_eq!(since().await, [false, false]);
    let alone = json!({ (s.lounge.as_str()): [of_gus] });
    s.media.set(alone.clone());
    s.look_around().await;
    // One that nobody has used yet waits for its guest.
    assert_eq!(since().await, [false, true]);
    s.media.wait_for(&s.lounge, &[&of_gus]).await;
    // Nobody new comes in meanwhile.
    let refused = join(&s.server, &later, "Tav").await.ok(409);
    assert_eq!(refused["error"]["code"], "nobody_there");
    let offer = s.server.anyone().post("/guest/look", json!({ "code": later })).await.ok(200);
    assert_eq!(offer["is_someone_there"], false);
    // Someone who comes back stops the clock.
    s.room(&[&of_gus]);
    s.look_around().await;
    assert_eq!(since().await, [false, false]);

    s.media.set(alone);
    s.look_around().await;
    let earlier = async |seconds: i32| {
        sqlx::query(
            "UPDATE guest_passes SET alone_since = alone_since - make_interval(secs => $1::int)",
        )
        .bind(seconds)
        .execute(&s.server.db)
        .await
        .unwrap();
    };
    earlier(50).await;
    gus.client.post("/guest/call", Value::Null).await.ok(200);
    earlier(10).await;
    gus.client.post("/guest/call", Value::Null).await.ok(401);
    s.media.wait_for(&s.lounge, &[]).await;
    // The log hears of it at the next look, which can be after the guest is out.
    s.look_around().await;
    assert_eq!(s.reasons().await, ["nobody_there"]);
}

#[sqlx::test]
async fn the_minute_alone_counts_only_while_it_matters(db: PgPool) {
    let s = Scene::start(db).await;
    let code = text(&s.make(&s.ann, json!({ "max_uses": 3 })).await["code"]);
    let is_counting = async || {
        s.look_around().await;
        let query = "SELECT alone_since IS NOT NULL FROM guest_passes";
        sqlx::query_scalar::<_, bool>(query).fetch_one(&s.server.db).await.unwrap()
    };
    let long_ago = async || {
        let query = "UPDATE guest_passes SET alone_since = now() - interval '2 minutes'";
        sqlx::query(query).execute(&s.server.db).await.unwrap();
    };
    let gus = s.guest(&code, "Gus").await;
    let of_gus = gus.device(microphone());
    let alone = json!({ (s.lounge.as_str()): [of_gus] });
    // Gus only closed the app, so nobody is in the call.
    s.media.set(json!({}));
    assert!(!is_counting().await);
    // Once it counts, closing the app for a moment does not start it again.
    s.media.set(alone.clone());
    assert!(is_counting().await);
    s.media.set(json!({}));
    assert!(is_counting().await);
    // Gus leaves, and Ann comes back later than a minute after she dropped out.
    gus.client.post("/guest/leave", Value::Null).await.ok(204);
    assert!(!is_counting().await);
    s.room(&[]);
    s.look_around().await;

    // While the media server is away, nobody knows who is there.
    let tav = s.guest(&code, "Tav").await;
    let of_tav = tav.device(microphone());
    s.media.set(json!({ (s.lounge.as_str()): [of_tav] }));
    assert!(is_counting().await);
    s.media.fail();
    s.look_around().await;
    // In the middle of a look, this would come after the server has set the minute back.
    let between = s.media.between_looks().await;
    long_ago().await;
    drop(between);
    s.look_around().await;
    tav.client.post("/guest/call", Value::Null).await.ok(200);
    // Ann was there all the time.
    s.room(&[&of_tav]);
    assert!(!is_counting().await);
    tav.client.post("/guest/call", Value::Null).await.ok(200);
}

/// Number 9.
#[sqlx::test]
async fn a_guest_sees_the_recording_sign_before_any_keys(db: PgPool) {
    let s = Scene::start(db).await;
    let mut anns = Phone::new(&s.ann, &s.lounge).await;
    anns.join().await;
    anns.create_group().await;
    let recording = Uuid::new_v4().to_string();
    anns.say("call_record", json!({ "recording_id": recording })).await;
    anns.wait_for("call_record_seen").await;

    let code = s.code().await;
    let offer = s.server.anyone().post("/guest/look", json!({ "code": code })).await.ok(200);
    assert_eq!(offer["is_recorded"], true);
    assert_eq!(offer["is_someone_there"], true);
    let gus = s.guest(&code, "Gus").await;
    s.room(&[&gus.device(microphone())]);
    let mut phone = Phone::on(gus.identity.clone(), gus.live().await, &s.lounge);
    phone.join().await;
    let first = loop {
        let message = phone.live.next_of_any().await;
        if message["type"].as_str().is_some_and(|kind| kind.starts_with("call_")) {
            break message;
        }
    };
    assert_eq!(first["type"], "call_recordings");
    assert_eq!(first["recordings"][0]["recording_id"], json!(recording));
    anns.commit().await;
    phone.wait_for_welcome().await;
    phone.say("call_record_seen", json!({ "recording_id": recording })).await;
    assert_eq!(anns.wait_for("call_record_seen").await["seen"], json!([gus.identity]));

    // A guest can't record or whisper themselves. Nothing even answers that.
    phone.say("call_record", json!({ "recording_id": Uuid::new_v4() })).await;
    let whisper = json!({ "type": "whisper_start", "group_id": Uuid::new_v4(),
        "channel_id": s.lounge, "to": "everyone", "group_info": "AA==" });
    phone.live.say(whisper).await;
    let start = json!({ "type": "watch_start", "group_id": Uuid::new_v4(),
        "channel_id": s.lounge, "group_info": "AA==" });
    phone.live.say(start).await;
    // In another channel, this one does.
    let elsewhere = json!({ "type": "call_leave", "channel_id": Uuid::new_v4() });
    phone.live.say(elsewhere).await;
    let refused = phone.wait_for("call_refused").await;
    assert_eq!(
        (&refused["about"], &refused["code"]),
        (&json!("call_leave"), &json!("not_in_call"))
    );
}

/// They have no way to answer, so a ready check that asked them could never end well.
#[sqlx::test]
async fn a_ready_check_goes_on_without_guests(db: PgPool) {
    let s = Scene::start(db).await;
    let (mut anns, gus, mut phone) = in_call_together(&s, "Gus").await;
    let call = gus.client.post("/guest/call", Value::Null).await.ok(200);
    assert_eq!(call.get("rounds"), None);
    let start = format!("/channels/{}/round/ready-check", s.lounge);
    // A guest is nobody to ask.
    s.ann.post(&start, Value::Null).await.ok(409);

    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    s.room(&[&gus.device(microphone()), &device(&bob, json!([])).await]);
    let mut bobs = Phone::new(&bob, &s.lounge).await;
    bobs.join().await;
    anns.commit().await;
    bobs.wait_for_welcome().await;
    let round = s.ann.post(&start, Value::Null).await.ok(201);
    let people = round["people"].as_array().unwrap().iter();
    let asked: BTreeSet<String> = people.map(|one| text(&one["user_id"])).collect();
    assert_eq!(asked, [s.ann.id.clone(), bob.id.clone()].into());
    // Long enough for the rounds to look again who is there.
    sleep(Duration::from_millis(2500)).await;
    let ready = format!("/channels/{}/rounds/{}/ready", s.lounge, text(&round["id"]));
    gus.client.put(&ready, Value::Null).await.ok(401);
    // Nor do they take part in a prediction.
    let predictions = format!("/channels/{}/predictions", s.lounge);
    let ask = json!({ "question": "Who wins?", "answers": ["Red", "Blue"] });
    s.ann.post(&predictions, ask.clone()).await.ok(201);
    gus.client.get(&predictions).await.ok(401);
    gus.client.post(&predictions, ask).await.ok(401);
    bob.put(&ready, Value::Null).await.ok(204);
    let last = loop {
        let told = anns.wait_for("round_changed").await;
        assert_eq!(told["round"]["people"].as_array().unwrap().len(), 2);
        if !told["round"]["ended"].is_null() {
            break told;
        }
    };
    assert_eq!(last["round"]["ended"], "everyone_ready");

    // The guest heard nothing of it until now.
    let elsewhere = json!({ "type": "call_leave", "channel_id": Uuid::new_v4() });
    phone.live.say(elsewhere).await;
    loop {
        let message = phone.live.next_of_any().await;
        assert_ne!(message["type"], "round_changed");
        assert_ne!(message["type"], "prediction_changed");
        if message["type"] == "call_refused" {
            break;
        }
    }
}

#[sqlx::test]
async fn a_guest_gets_keys_only_for_the_channel_of_the_pass(db: PgPool) {
    let s = Scene::start(db).await;
    let path = format!("/servers/{}/channels", s.id);
    let body = json!({ "name": "other", "kind": "voice" });
    let other = text(&s.ann.post(&path, body).await.ok(201)["id"]);
    let gus = s.guest(&s.code().await, "Gus").await;
    let mut phone = Phone::on(gus.identity.clone(), gus.live().await, &other);
    phone.join().await;
    assert_eq!(phone.wait_for("call_refused").await["code"], "forbidden");
    // Nor does the media server keep them there.
    let of_gus = gus.device(microphone());
    s.media.set(json!({ (s.lounge.as_str()): [s.anns], (other.as_str()): [of_gus] }));
    s.media.wait_for(&other, &[]).await;
    // An extra connection that a member could have is never a guest's.
    let mut watching = of_gus.clone();
    watching["identity"] = json!(format!("{}:watch", gus.identity));
    watching["permission"] = json!({ "can_subscribe": true });
    let mut sharing = of_gus.clone();
    sharing["identity"] = json!(format!("{}:share", gus.identity));
    sharing["permission"] = json!({
        "can_subscribe": false, "can_publish": true, "can_publish_sources": ["SCREEN_SHARE"],
    });
    s.room(&[&of_gus, &watching, &sharing]);
    s.media.wait_for(&s.lounge, &[&s.anns, &of_gus]).await;
}

#[sqlx::test]
async fn a_guest_in_the_call_can_watch_a_share(db: PgPool) {
    let s = Scene::start(db).await;
    let gus = s.guest(&s.code().await, "Gus").await;
    let mut phone = Phone::new(&s.ann, &s.lounge).await;
    phone.join().await;
    phone.create_group().await;
    let mut sharer = End::new(&s.ann, phone.live).await;
    sharer.start(&s.lounge).await;
    sharer.hear_of("watch_started").await;
    s.room(&[&gus.device(microphone())]);
    let mut live = gus.live().await;
    let seen = people(&mut live, |m| m["people"][&s.ann.id]["sharing_screen"] == true).await;
    assert_eq!(seen["people"][&s.ann.id]["watch_groups"], json!([sharer.group]));

    let mut viewer = End::on(gus.identity.clone(), live);
    // Not before they are in the call, where everyone sees them.
    viewer.ask(&sharer.group).await;
    assert_eq!(viewer.hear_of("watch_refused").await["code"], "not_in_call");
    let mut phone = Phone::on(gus.identity.clone(), viewer.live, &s.lounge);
    phone.join().await;
    phone.wait_for("call_wait").await;
    let mut viewer = End::on(gus.identity.clone(), phone.live);
    viewer.ask(&sharer.group).await;
    sharer.let_in().await;
    sharer.commit(false).await;
    viewer.welcome(&sharer).await;
    // The pass ends, and with it the part in the share.
    gus.client.post("/guest/leave", Value::Null).await.ok(204);
    sharer.commit(true).await;
}

#[sqlx::test]
async fn a_guest_in_the_call_can_watch_a_terminal_and_nothing_else(db: PgPool) {
    let s = Scene::start(db).await;
    let (anns, gus, phone) = in_call_together(&s, "Gus").await;
    let mut sharer = End::new(&s.ann, anns.live).await;
    sharer.start_as("watch_start_terminal", &s.lounge, json!({})).await;
    sharer.hear_of("watch_started").await;
    let (path, group) = (terminals::path(&sharer.group), sharer.group.clone());
    let of_guest = format!("/guest{path}");
    let mut live = phone.live;
    let seen = people(&mut live, |m| !m["people"][&s.ann.id]["terminals"].is_null()).await;
    assert_eq!(seen["people"][&s.ann.id]["terminals"], json!([group]));
    assert_eq!(seen["people"][&s.ann.id]["sharing_screen"], false);

    // Not before they asked, and never at the address of members.
    assert_eq!(gus.client.connect(&of_guest).await.err(), Some(404));
    let mut viewer = End::on(gus.identity.clone(), live);
    viewer.ask(&group).await;
    sharer.let_in().await;
    sharer.commit(false).await;
    viewer.welcome(&sharer).await;
    assert_eq!(gus.client.connect(&path).await.err(), Some(401));
    let mut anns = s.ann.connect(&path).await.unwrap();
    let mut guests = gus.client.connect(&of_guest).await.unwrap();
    let sealed = sharer.seal(b"$ make");
    terminals::send(&mut anns, sealed.clone()).await;
    assert_eq!(terminals::next(&mut guests).await.unwrap(), sealed);
    assert_eq!(viewer.open(&sealed).unwrap(), b"$ make");

    // There is no way back to the terminal, and they can't share one.
    let typed = viewer.seal(b"rm -rf ~");
    terminals::send(&mut guests, typed).await;
    assert_eq!(terminals::next(&mut guests).await, Err(4004));
    let mut guests = gus.client.connect(&of_guest).await.unwrap();

    // The pass ends, and with it the part in the terminal.
    gus.client.post("/guest/leave", Value::Null).await.ok(204);
    assert_eq!(terminals::next(&mut guests).await, Err(1000));
    assert_eq!(gus.client.connect(&of_guest).await.err(), Some(401));
    sharer.commit(true).await;
    assert_eq!(viewer.open(&sharer.seal(b"later")), None);
}

/// They see the picture, and nothing that floats over it.
#[sqlx::test]
async fn a_guest_who_watches_a_stream_neither_reacts_nor_hears_of_it(db: PgPool) {
    let s = Scene::start(db).await;
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    let body = json!({ "title": "Late raid", "nonce": uuid::Uuid::new_v4() });
    let path = format!("/channels/{}/streams", s.lounge);
    let stream = s.ann.post(&path, body).await.ok(201)["id"].clone();
    let (anns, _gus, phone) = in_call_together(&s, "Gus").await;
    let mut sharer = End::new(&s.ann, anns.live).await;
    sharer.start_with(&s.lounge, json!({ "stream_id": stream, "outside": true })).await;
    sharer.hear_of("watch_started").await;
    let mut guest = End::on(phone.identity.clone(), phone.live);
    let mut member = End::new(&bob, bob.live(json!({})).await).await;
    guest.ask(&sharer.group).await;
    sharer.let_in().await;
    sharer.commit(false).await;
    guest.welcome(&sharer).await;
    member.ask(&sharer.group).await;
    sharer.let_in().await;
    let follow = async {
        guest.hear_of("watch_commit").await;
        guest.say("watch_ready", json!({ "epoch": 2 })).await;
    };
    tokio::join!(sharer.commit(false), follow);
    member.welcome(&sharer).await;
    let press = json!({ "type": "stream_reaction", "stream_id": stream, "emoji": "🔥" });
    guest.live.say(press.clone()).await;
    assert_eq!(heard(&mut sharer.live).await, Value::Null);
    member.live.say(press).await;
    assert_eq!(heard(&mut sharer.live).await["reactions"][0]["count"], 1);
    assert_eq!(heard(&mut guest.live).await, Value::Null);
}

#[sqlx::test]
async fn a_host_can_turn_guests_off(db: PgPool) {
    let mut s = Scene::start(db.clone()).await;
    let gus = s.guest(&s.code().await, "Gus").await;
    let unused = s.code().await;
    let of_gus = gus.device(microphone());
    s.room(&[&of_gus]);
    s.server.stop().await;
    s.server = TestServer::start_without_guests(db, &s.url).await;
    s.ann = s.ann.on(&s.server);
    let gus = Guest { client: gus.client.on(&s.server), identity: gus.identity };
    gus.client.post("/guest/call", Value::Null).await.ok(401);
    join(&s.server, &unused, "Tav").await.ok(403);
    let refused = s.ann.post(&s.passes(), json!({})).await.ok(403);
    assert_eq!(refused["error"]["code"], "guests_off");
    s.is_out(&gus, &[]).await;
    assert_eq!(s.reasons().await, ["turned_off", "turned_off"]);
}

#[sqlx::test]
async fn deleting_the_channel_ends_its_passes(db: PgPool) {
    let s = Scene::start(db).await;
    let gus = s.guest(&s.code().await, "Gus").await;
    s.room(&[&gus.device(microphone())]);
    s.ann.delete(&format!("/channels/{}", s.lounge)).await.ok(204);
    gus.client.post("/guest/call", Value::Null).await.ok(401);
    s.media.wait_for(&s.lounge, &[]).await;
    assert_eq!(s.reasons().await, ["channel_deleted"]);
}

#[sqlx::test]
async fn the_log_says_why_a_guest_left_and_not_who_it_was(db: PgPool) {
    let log = Log::start();
    let s = Scene::start(db).await;
    let guest = s.guest(&s.code().await, "Gus").await;
    drop(guest.live().await);
    let line = log.line(&["live connection ended", "kind=\"guest\""]).await;
    assert!(line.contains("the app went away") && line.contains("request{id="), "{line}");
    assert!(!line.contains(&guest.client.id) && !line.contains("Gus"), "{line}");
}
