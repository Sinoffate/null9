use std::{
    collections::BTreeMap,
    time::{Duration, Instant},
};

use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, Live, PASSWORD, TestServer, text},
    gifs,
};

/// The start of a real PNG is enough: only apps look at the rest.
pub const PICTURE: &[u8] = b"\x89PNG\r\n\x1a\nnot much of a picture";

fn new_id() -> String {
    Uuid::new_v4().to_string()
}

fn stroke(id: &str, points: Vec<i32>) -> Value {
    json!({ "id": id, "kind": "stroke", "color": "yellow", "width": "thin", "points": points })
}

fn dot(id: &str) -> Value {
    stroke(id, vec![100, 200])
}

fn add(shapes: &[Value]) -> Value {
    json!({ "type": "add", "id": new_id(), "shapes": shapes })
}

pub fn on(kind: &str, shapes: &[&str]) -> Value {
    json!({ "type": kind, "id": new_id(), "shape_ids": shapes })
}

pub async fn open(who: &Client, channel: &str) -> String {
    open_as(who, channel, "Raid plan").await
}

pub async fn open_as(who: &Client, channel: &str, name: &str) -> String {
    let body = json!({ "name": name });
    text(&who.post(&format!("/channels/{channel}/boards"), body).await.ok(201)["id"])
}

/// An app that has a board open. Keeps what it shows as a real one does.
pub struct Viewer {
    live: Live,
    board: Value,
    shapes: BTreeMap<usize, Value>,
    next: usize,
}

impl Viewer {
    pub async fn new(who: &Client, board: &str) -> Self {
        let live = who.open(&format!("/boards/{board}/live")).await;
        let mut viewer = Self { live, board: Value::Null, shapes: BTreeMap::new(), next: 0 };
        while viewer.next().await["type"] != "ready" {}
        viewer
    }

    pub async fn say(&mut self, message: &Value) {
        self.live.say(message.clone()).await;
    }

    async fn next(&mut self) -> Value {
        let message = self.live.next().await;
        match message["type"].as_str().unwrap_or_default() {
            "reset" => {
                self.shapes.clear();
                self.board = message["board"].clone();
            }
            "details" => self.board = message["board"].clone(),
            "shapes" | "added" | "restored" => {
                for shape in message["shapes"].as_array().unwrap() {
                    self.shapes.insert(self.next, shape.clone());
                    self.next += 1;
                }
            }
            "removed" => {
                let gone = message["shape_ids"].as_array().unwrap();
                self.shapes.retain(|_, shape| !gone.contains(&shape["id"]));
            }
            "cleared" => self.shapes.clear(),
            _ => {}
        }
        message
    }

    #[track_caller]
    fn expect(message: Value, kind: &str) -> Value {
        assert_eq!(message["type"], kind, "{message}");
        message
    }

    async fn next_of(&mut self, kind: &str) -> Value {
        Self::expect(self.next().await, kind)
    }

    /// Sends a change, and returns the answer to it.
    pub async fn make(&mut self, change: &Value) -> Value {
        self.say(change).await;
        loop {
            let message = self.next().await;
            if message["id"] == change["id"] {
                return message;
            }
        }
    }

    pub async fn write(&mut self, words: &str) {
        let mut shape = dot(&new_id());
        (shape["kind"], shape["words"]) = (json!("text"), json!(words));
        assert_eq!(self.make(&add(&[shape])).await["type"], "added");
    }

    async fn is_refused(&mut self, change: &Value, reason: &str) {
        let answer = Self::expect(self.make(change).await, "refused");
        assert_eq!(answer["reason"], reason);
    }

    fn shown(&self) -> Vec<Value> {
        self.shapes.values().cloned().collect()
    }

    pub fn ids(&self) -> Vec<String> {
        self.shapes.values().map(|shape| text(&shape["id"])).collect()
    }

    /// Waits until the server ends it.
    async fn is_closed(&mut self) {
        while self.next().await["type"] != "closed" {}
    }
}

struct Scene {
    server: TestServer,
    ann: Client,
    bob: Client,
    id: String,
    voice: String,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, _) = ann.create_server().await;
        let voice = ann.voice_channel(&id).await;
        let bob = server.join(&ann, &id, "bob").await;
        // This is how an app knows that it can offer them.
        assert_eq!(bob.get(&format!("/servers/{id}")).await.ok(200)["has_boards"], true);
        Self { server, ann, bob, id, voice }
    }

    async fn deny(&self, person: &Client, permissions: Value) {
        let path = format!("/channels/{}/overrides/members/{}", self.voice, person.id);
        self.ann.put(&path, json!({ "deny": permissions })).await.ok(204);
    }

    async fn list(&self, who: &Client) -> Vec<Value> {
        let boards = who.get(&format!("/channels/{}/boards", self.voice)).await.ok(200);
        boards.as_array().unwrap().clone()
    }

    async fn upload(&self, who: &Client, content: &[u8]) -> String {
        let file = who.announce(&self.voice, "map.png", content.len()).await;
        assert_eq!(who.upload(&file, content.to_vec()).await, 204);
        file
    }
}

#[sqlx::test]
async fn ten_people_draw_at_once_and_end_up_with_the_same_board(db: PgPool) {
    let scene = Scene::start(db).await;
    let mut people = vec![scene.ann.clone(), scene.bob.clone()];
    for number in 0..8 {
        people.push(scene.server.join(&scene.ann, &scene.id, &format!("person{number}")).await);
    }
    let board = open(&scene.ann, &scene.voice).await;
    let mut tasks = Vec::new();
    for (number, person) in people.into_iter().enumerate() {
        let board = board.clone();
        tasks.push(tokio::spawn(async move {
            let mut viewer = Viewer::new(&person, &board).await;
            let mut own = Vec::new();
            for step in 0..12 {
                let id = new_id();
                assert_eq!(viewer.make(&add(&[dot(&id)])).await["type"], "added");
                own.push(id);
                if step % 4 == 3 {
                    let gone = own[number % own.len()].clone();
                    assert_eq!(viewer.make(&on("remove", &[&gone])).await["type"], "removed");
                    if number % 2 == 0 {
                        let back = viewer.make(&on("restore", &[&gone])).await;
                        assert_eq!(back["type"], "restored");
                    } else {
                        own.retain(|id| *id != gone);
                    }
                }
            }
            viewer
        }));
    }
    let mut viewers = Vec::new();
    for task in tasks {
        viewers.push(task.await.unwrap());
    }
    // One more change, so that everyone knows when they have seen all the others.
    let last = add(&[dot(&new_id())]);
    viewers[0].make(&last).await;
    for viewer in &mut viewers[1..] {
        while viewer.next().await["id"] != last["id"] {}
    }
    let shown = viewers[0].shown();
    assert_eq!(shown.len(), 5 * 12 + 5 * 9 + 1);
    for viewer in &viewers {
        assert_eq!(viewer.shown(), shown);
    }
    // Someone who comes later gets exactly the same, in the same order.
    assert_eq!(Viewer::new(&scene.bob, &board).await.shown(), shown);
}

#[sqlx::test]
async fn a_change_that_is_sent_again_counts_once(db: PgPool) {
    let mut scene = Scene::start(db.clone()).await;
    let board = open(&scene.ann, &scene.voice).await;
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    let (first, second) = (new_id(), new_id());
    let changes = [
        add(&[dot(&first), dot(&second)]),
        on("remove", &[&first]),
        on("restore", &[&first]),
        add(&[dot(&new_id())]),
    ];
    for change in &changes {
        assert_ne!(bobs.make(change).await["type"], "refused");
    }
    let shown = bobs.shown();

    // The server forgets nothing when it starts again.
    scene.server.stop().await;
    let server = TestServer::start(db).await;
    let mut bobs = Viewer::new(&scene.bob.on(&server), &board).await;
    assert_eq!(bobs.shown(), shown);
    for change in &changes {
        assert_eq!(bobs.make(change).await["type"], "taken");
    }
    assert_eq!(Viewer::new(&scene.ann.on(&server), &board).await.shown(), shown);
}

#[sqlx::test]
async fn the_server_says_who_drew_what(db: PgPool) {
    let scene = Scene::start(db).await;
    let board = open(&scene.ann, &scene.voice).await;
    let mut anns = Viewer::new(&scene.ann, &board).await;
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    let mut shape = dot(&new_id());
    shape["user_id"] = json!(scene.ann.id);
    shape["secret"] = json!("stays behind");
    bobs.say(&add(&[shape.clone()])).await;
    let seen = anns.next_of("added").await;
    shape["user_id"] = json!(scene.bob.id);
    shape.as_object_mut().unwrap().remove("secret");
    assert_eq!((&seen["user_id"], &seen["shapes"]), (&json!(scene.bob.id), &json!([shape])));
}

#[sqlx::test]
async fn only_shapes_that_it_knows_are_taken(db: PgPool) {
    let scene = Scene::start(db).await;
    let board = open(&scene.ann, &scene.voice).await;
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    let shape = |kind: &str, points: Vec<i32>| {
        let mut shape = stroke(&new_id(), points);
        shape["kind"] = json!(kind);
        shape
    };
    let words = |words: &str| {
        let mut shape = shape("text", vec![1, 2]);
        shape["words"] = json!(words);
        shape
    };
    let with = |name: &str, value: Value| {
        let mut shape = dot(&new_id());
        shape[name] = value;
        shape
    };
    let good = [
        shape("stroke", vec![0, 0, 16_000, 9_000]),
        shape("stroke", vec![5; 2_000]),
        shape("line", vec![1, 2, 3, 4]),
        shape("arrow", vec![1, 2, 3, 4]),
        shape("rectangle", vec![1, 2, 3, 4]),
        shape("ellipse", vec![1, 2, 3, 4]),
        words("Meet here"),
        words(&"é".repeat(200)),
    ];
    for shape in &good {
        assert_eq!(bobs.make(&add(std::slice::from_ref(shape))).await["type"], "added", "{shape}");
    }
    assert_eq!(bobs.shown().len(), good.len());

    let taken = text(&good[0]["id"]);
    let same = new_id();
    let bad = [
        shape("triangle", vec![1, 2, 3, 4]),
        shape("stroke", vec![]),
        shape("stroke", vec![1]),
        shape("stroke", vec![1, 2, 3]),
        shape("stroke", vec![5; 2_002]),
        shape("stroke", vec![-1, 0]),
        shape("stroke", vec![16_001, 0]),
        shape("stroke", vec![0, 9_001]),
        shape("line", vec![1, 2]),
        shape("ellipse", vec![1, 2, 3, 4, 5, 6]),
        shape("text", vec![1, 2]),
        words(""),
        words("  "),
        words("two\nlines"),
        words("hidden\u{202e}"),
        words(&"é".repeat(201)),
        // 101 characters that take two units each, which is how apps count.
        words(&"😀".repeat(101)),
        with("words", json!("on a stroke")),
        with("color", json!("#ff0000")),
        with("width", json!(5)),
        with("points", json!([1.5, 2])),
        with("id", json!("x")),
        with("id", json!(taken)),
    ];
    for shape in bad {
        bobs.is_refused(&add(&[shape]), "invalid").await;
    }
    bobs.is_refused(&add(&[]), "invalid").await;
    bobs.is_refused(&add(&[dot(&same), dot(&same)]), "invalid").await;
    // All of a change counts, or nothing.
    bobs.is_refused(&add(&[dot(&new_id()), shape("triangle", vec![1, 2])]), "invalid").await;
    bobs.is_refused(&json!({ "type": "paint", "id": new_id() }), "invalid").await;
    // Whatever makes no sense at all has no answer, and the connection goes on.
    bobs.say(&json!({ "type": "add" })).await;
    bobs.say(&json!([1, 2])).await;
    assert_eq!(bobs.make(&add(&[dot(&new_id())])).await["type"], "added");
    assert_eq!(bobs.shown().len(), good.len() + 1);
}

#[sqlx::test]
async fn a_board_holds_only_so_much(db: PgPool) {
    let scene = Scene::start(db.clone()).await;
    let board = open(&scene.ann, &scene.voice).await;
    let fill = async |shapes: i32, size: i32| {
        sqlx::query("DELETE FROM board_shapes").execute(&db).await.unwrap();
        sqlx::query(
            "INSERT INTO board_shapes (board_id, id, position, author_id, size, shape)
             SELECT $1, gen_random_uuid(), -n, $2, $3,
                 '{\"kind\":\"stroke\",\"color\":\"red\",\"width\":\"thin\",\"points\":[1,2]}'
             FROM generate_series(1, $4) n",
        )
        .bind(board.parse::<Uuid>().unwrap())
        .bind(scene.ann.id.parse::<Uuid>().unwrap())
        .bind(size)
        .bind(shapes)
        .execute(&db)
        .await
        .unwrap();
    };
    fill(2_999, 1).await;
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    assert_eq!(bobs.shown().len(), 2_999);
    let last = new_id();
    bobs.is_refused(&add(&[dot(&last), dot(&new_id())]), "full").await;
    assert_eq!(bobs.make(&add(&[dot(&last)])).await["type"], "added");
    bobs.is_refused(&add(&[dot(&new_id())]), "full").await;
    // Taking something away makes room, but not for two.
    bobs.make(&on("remove", &[&last])).await;
    assert_eq!(bobs.make(&add(&[dot(&new_id())])).await["type"], "added");
    bobs.is_refused(&on("restore", &[&last]), "full").await;

    // The same for long strokes.
    fill(100, 995).await;
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    bobs.is_refused(&add(&[stroke(&new_id(), vec![1; 1_002])]), "full").await;
    let exact = add(&[stroke(&new_id(), vec![1; 1_000])]);
    assert_eq!(bobs.make(&exact).await["type"], "added");
    let mut words = dot(&new_id());
    (words["kind"], words["words"]) = (json!("text"), json!("x"));
    bobs.is_refused(&add(&[words]), "full").await;
}

#[sqlx::test]
async fn people_take_away_only_their_own(db: PgPool) {
    let scene = Scene::start(db).await;
    let cy = scene.server.join(&scene.ann, &scene.id, "cy").await;
    let dan = scene.server.join(&scene.ann, &scene.id, "dan").await;
    scene.ann.give_role(&scene.id, &dan, json!(["manage_messages"])).await;
    let board = open(&scene.bob, &scene.voice).await;
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    let mut cys = Viewer::new(&cy, &board).await;
    let mut dans = Viewer::new(&dan, &board).await;
    let ids: Vec<String> = (0..5).map(|_| new_id()).collect();
    dans.make(&add(&[dot(&ids[0])])).await;
    cys.make(&add(&[dot(&ids[1]), dot(&ids[2]), dot(&ids[3])])).await;

    // Nothing of it counts if a part is not theirs.
    cys.is_refused(&on("remove", &[&ids[0], &ids[1]]), "not_allowed").await;
    cys.is_refused(&json!({ "type": "clear", "id": new_id() }), "not_allowed").await;
    assert_eq!(cys.make(&on("remove", &[&ids[1]])).await["shape_ids"], json!([ids[1]]));
    // Bob opened the board, and Dan may delete messages.
    assert_eq!(bobs.make(&on("remove", &[&ids[2]])).await["type"], "removed");
    assert_eq!(dans.make(&on("remove", &[&ids[3]])).await["type"], "removed");

    // What a moderator took away stays away, except for the moderators.
    cys.is_refused(&on("restore", &[&ids[2]]), "not_allowed").await;
    cys.is_refused(&on("restore", &[&ids[1], &ids[3]]), "not_allowed").await;
    cys.is_refused(&on("restore", &[&ids[4]]), "gone").await;
    cys.is_refused(&add(&[dot(&ids[2])]), "invalid").await;
    let back = cys.make(&on("restore", &[&ids[1]])).await;
    assert_eq!(back["shapes"][0]["user_id"], json!(cy.id));
    // It still says who drew it, whoever brings it back.
    let back = bobs.make(&on("restore", &[&ids[3], &ids[2]])).await;
    assert_eq!(back["shapes"][0], {
        let mut shape = dot(&ids[3]);
        shape["user_id"] = json!(cy.id);
        shape
    });
    assert_eq!(bobs.ids(), [&ids[0], &ids[1], &ids[3], &ids[2]].map(String::clone));
    // Taking away what is gone already does no harm.
    cys.make(&on("remove", &[&ids[1]])).await;
    assert_eq!(cys.make(&on("remove", &[&ids[1]])).await["shape_ids"], json!([]));
}

#[sqlx::test]
async fn nothing_comes_back_after_a_clear(db: PgPool) {
    let scene = Scene::start(db.clone()).await;
    let board = open(&scene.ann, &scene.voice).await;
    let mut anns = Viewer::new(&scene.ann, &board).await;
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    let (gone, cleared) = (new_id(), new_id());
    bobs.make(&add(&[dot(&gone), dot(&cleared)])).await;
    bobs.make(&on("remove", &[&gone])).await;
    let clear = json!({ "type": "clear", "id": new_id() });
    assert_eq!(anns.make(&clear).await["type"], "cleared");
    for id in [&gone, &cleared] {
        bobs.is_refused(&on("restore", &[id]), "gone").await;
    }
    assert_eq!(bobs.shown(), [] as [Value; 0]);
    let left: i64 =
        sqlx::query_scalar("SELECT count(*) FROM board_shapes").fetch_one(&db).await.unwrap();
    assert_eq!(left, 0);
    // The log says who did it, and nothing of what was there.
    let log = scene.ann.get(&format!("/servers/{}/log?action=board_cleared", scene.id)).await;
    assert_eq!(log.ok(200)["entries"].as_array().unwrap().len(), 0, "it was their own board");
    let dan = scene.server.join(&scene.ann, &scene.id, "dan").await;
    scene.ann.give_role(&scene.id, &dan, json!(["manage_messages"])).await;
    bobs.make(&add(&[dot(&new_id())])).await;
    Viewer::new(&dan, &board).await.make(&json!({ "type": "clear", "id": new_id() })).await;
    let log = scene.ann.get(&format!("/servers/{}/log?action=board_cleared", scene.id)).await;
    let entry = log.ok(200)["entries"][0].clone();
    assert_eq!((&entry["actor_id"], &entry["user_id"]), (&json!(dan.id), &json!(scene.ann.id)));
    assert_eq!(entry["channel_id"], json!(scene.voice));
}

#[sqlx::test]
async fn only_the_newest_of_what_was_taken_away_can_come_back(db: PgPool) {
    let scene = Scene::start(db.clone()).await;
    let board = open(&scene.ann, &scene.voice).await;
    let mut anns = Viewer::new(&scene.ann, &board).await;
    let ids: Vec<String> = (0..3).map(|_| new_id()).collect();
    for id in &ids {
        anns.make(&add(&[dot(id)])).await;
    }
    anns.make(&on("remove", &[&ids[0]])).await;
    sqlx::query(
        "INSERT INTO board_shapes (board_id, id, position, author_id, size, shape, removed_at)
         SELECT board_id, gen_random_uuid(), 100 + n, author_id, size, shape, 100 + n
         FROM board_shapes, generate_series(1, 2998) n WHERE id = $1",
    )
    .bind(ids[1].parse::<Uuid>().unwrap())
    .execute(&db)
    .await
    .unwrap();
    sqlx::query("UPDATE boards SET last_position = 5000").execute(&db).await.unwrap();
    anns.make(&on("remove", &[&ids[1]])).await;
    assert_eq!(anns.make(&on("restore", &[&ids[0]])).await["type"], "restored");
    anns.make(&on("remove", &[&ids[0]])).await;
    // One more than the most, so the oldest goes.
    anns.make(&on("remove", &[&ids[2]])).await;
    let kept: i64 =
        sqlx::query_scalar("SELECT count(*) FROM board_shapes").fetch_one(&db).await.unwrap();
    assert_eq!(kept, 3_000);
    let back = anns.make(&on("restore", &[&ids[0], &ids[1], &ids[2]])).await;
    assert_eq!(back["type"], "restored");
}

#[sqlx::test]
async fn drawing_takes_the_permission_to_write_there(db: PgPool) {
    let scene = Scene::start(db).await;
    let boards = format!("/channels/{}/boards", scene.voice);
    let name = json!({ "name": "x" });
    for lost in ["send_messages", "connect"] {
        scene.deny(&scene.bob, json!([lost])).await;
        scene.bob.post(&boards, name.clone()).await.ok(403);
    }
    let board = open(&scene.ann, &scene.voice).await;
    let path = format!("/boards/{board}");
    let mut anns = Viewer::new(&scene.ann, &board).await;
    // Bob may still look.
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    let shape = add(&[dot(&new_id())]);
    bobs.is_refused(&shape, "not_allowed").await;
    bobs.say(&json!({ "type": "pointer", "x": 1, "y": 2 })).await;
    bobs.say(&json!({ "type": "draft", "shape": dot(&new_id()) })).await;
    // The answer to this says that the server has read the others.
    bobs.is_refused(&shape, "not_allowed").await;
    scene.bob.patch(&path, json!({ "kept": true })).await.ok(403);

    // Both change while the board is open.
    scene.deny(&scene.bob, json!([])).await;
    assert_eq!(bobs.make(&shape).await["type"], "added");
    // Ann heard nothing of what he was not allowed to do.
    anns.next_of("added").await;
    scene.deny(&scene.bob, json!(["send_messages"])).await;
    bobs.is_refused(&on("remove", &[&text(&shape["shapes"][0]["id"])]), "not_allowed").await;
    // The connection hears of it a moment later.
    tokio::time::sleep(Duration::from_millis(300)).await;
    bobs.say(&json!({ "type": "pointer", "x": 1, "y": 2 })).await;
    anns.say(&json!({ "type": "pointer", "x": 3, "y": 4 })).await;
    let seen = bobs.next_of("pointer").await;
    assert_eq!(
        (&seen["user_id"], &seen["x"], &seen["y"]),
        (&json!(scene.ann.id), &json!(3), &json!(4))
    );
    let quiet = tokio::time::timeout(Duration::from_millis(300), anns.next()).await;
    assert!(quiet.is_err(), "{quiet:?}");

    // A timeout takes it away as well.
    let cy = scene.server.join(&scene.ann, &scene.id, "cy").await;
    let mut cys = Viewer::new(&cy, &board).await;
    let timeout = format!("/servers/{}/timeouts/{}", scene.id, cy.id);
    scene.ann.put(&timeout, json!({ "minutes": 5, "reason": "" })).await.ok(200);
    cys.is_refused(&add(&[dot(&new_id())]), "not_allowed").await;
}

#[sqlx::test]
async fn only_people_who_can_see_the_channel_get_a_board(db: PgPool) {
    let scene = Scene::start(db).await;
    let board = open(&scene.ann, &scene.voice).await;
    let eve = scene.server.admin("eve").await;
    let cy = scene.server.join(&scene.ann, &scene.id, "cy").await;
    scene.deny(&cy, json!(["view_channel"])).await;
    let file = scene.upload(&scene.ann, PICTURE).await;
    let path = format!("/boards/{board}");
    scene.ann.put(&format!("{path}/background"), json!({ "file_id": file })).await.ok(200);
    for outsider in [&eve, &cy] {
        outsider.get(&format!("/channels/{}/boards", scene.voice)).await.ok(404);
        outsider.get(&path).await.ok(404);
        outsider.get(&format!("{path}/live")).await.ok(404);
        outsider.get(&format!("/files/{file}")).await.ok(404);
        outsider.patch(&path, json!({ "name": "x" })).await.ok(404);
        outsider.put(&format!("{path}/background"), json!({ "file_id": file })).await.ok(404);
        outsider.delete(&format!("{path}/background")).await.ok(404);
        outsider.post(&format!("{path}/open"), json!({})).await.ok(404);
        outsider.post(&format!("{path}/close"), json!({})).await.ok(404);
        outsider.delete(&path).await.ok(404);
    }
    scene.bob.get(&format!("/files/{file}")).await.ok(200);

    // Whoever loses the channel loses the board at once, and hears of nothing after.
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    let mut anns = Viewer::new(&scene.ann, &board).await;
    scene.deny(&scene.bob, json!(["view_channel"])).await;
    bobs.is_closed().await;
    assert_eq!(anns.make(&add(&[dot(&new_id())])).await["type"], "added");
    scene.deny(&scene.bob, json!([])).await;
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    let member = format!("/servers/{}/members/{}", scene.id, scene.bob.id);
    scene.ann.delete(&member).await.ok(204);
    bobs.is_closed().await;

    // The board goes with its channel.
    scene.ann.patch(&path, json!({ "kept": true })).await.ok(200);
    scene.ann.delete(&format!("/channels/{}", scene.voice)).await.ok(204);
    anns.is_closed().await;
    scene.ann.get(&path).await.ok(404);
    scene.ann.get(&format!("/files/{file}")).await.ok(404);
}

#[sqlx::test]
async fn others_see_what_someone_is_drawing_and_nothing_of_it_stays(db: PgPool) {
    let scene = Scene::start(db).await;
    let board = open(&scene.ann, &scene.voice).await;
    let mut anns = Viewer::new(&scene.ann, &board).await;
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    let id = new_id();
    bobs.say(&json!({ "type": "draft", "shape": stroke(&id, vec![1, 2, 3, 4]) })).await;
    let mut wanted = stroke(&id, vec![1, 2, 3, 4]);
    wanted["user_id"] = json!(scene.bob.id);
    let seen = anns.next_of("draft").await;
    assert_eq!((&seen["shape"], &seen["from"]), (&wanted, &json!(0)));
    // After that only what is new.
    bobs.say(&json!({ "type": "draft", "shape": stroke(&id, vec![5, 6]), "from": 2 })).await;
    let seen = anns.next_of("draft").await;
    assert_eq!((&seen["shape"]["points"], &seen["from"]), (&json!([5, 6]), &json!(2)));
    // Neither longer than a stroke can be, nor off the board.
    bobs.say(&json!({ "type": "draft", "shape": stroke(&id, vec![5, 6]), "from": 1_000 })).await;
    bobs.say(&json!({ "type": "draft", "shape": stroke(&id, vec![-5, 6]) })).await;
    bobs.say(&json!({ "type": "pointer", "x": -1, "y": 0 })).await;
    bobs.say(&json!({ "type": "draft", "shape": null })).await;
    assert_eq!(anns.next_of("draft").await["shape"], Value::Null);
    assert_eq!(Viewer::new(&scene.bob, &board).await.shown(), [] as [Value; 0]);
    // Bob's second connection just closed.
    assert_eq!(anns.next_of("left").await["user_id"], json!(scene.bob.id));
    drop(bobs);
    anns.next_of("left").await;
}

/// How much someone may have changed since then: 100 at once, and 10 more in each second. A slow
/// machine gives them more time, so a fixed number would be wrong there.
fn allowed_since(start: Instant) -> usize {
    100 + (start.elapsed().as_secs_f64() * 10.0) as usize
}

#[sqlx::test]
async fn someone_who_draws_too_much_waits_alone(db: PgPool) {
    let scene = Scene::start(db).await;
    let board = open(&scene.ann, &scene.voice).await;
    let mut anns = Viewer::new(&scene.ann, &board).await;
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    let mut taken = 0;
    let start = Instant::now();
    for _ in 0..200 {
        bobs.say(&add(&[dot(&new_id())])).await;
    }
    for _ in 0..200 {
        let answer = bobs.next().await;
        if answer["type"] == "added" {
            taken += 1;
        } else {
            assert_eq!(answer["reason"], "too_much", "{answer}");
        }
    }
    let allowed = allowed_since(start);
    assert!((100..=allowed).contains(&taken), "{taken} of {allowed}");
    assert_eq!(anns.make(&add(&[dot(&new_id())])).await["type"], "added");
}

/// Fills a board with strokes that this person drew and took away already. Returns their ids.
async fn take_away(db: &PgPool, who: &Client, board: &str, shapes: i32, points: i32) -> Vec<Uuid> {
    sqlx::query("UPDATE boards SET last_position = 10000").execute(db).await.unwrap();
    sqlx::query_scalar(
        "INSERT INTO board_shapes
             (board_id, id, position, author_id, size, shape, removed_at, removed_by)
         SELECT $1, gen_random_uuid(), n, $2, $3,
             jsonb_build_object('kind', 'stroke', 'color', 'red', 'width', 'thin',
                 'points', to_jsonb(array_fill(16000, ARRAY[$3 * 2]))), n, $2
         FROM generate_series(1, $4) n RETURNING id",
    )
    .bind(board.parse::<Uuid>().unwrap())
    .bind(who.id.parse::<Uuid>().unwrap())
    .bind(points)
    .bind(shapes)
    .fetch_all(db)
    .await
    .unwrap()
}

#[sqlx::test]
async fn a_large_undo_comes_in_parts(db: PgPool) {
    let scene = Scene::start(db.clone()).await;
    let board = open(&scene.ann, &scene.voice).await;
    let ids = take_away(&db, &scene.ann, &board, 12, 1_000).await;
    let mut anns = Viewer::new(&scene.ann, &board).await;
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    let back = json!({ "type": "restore", "id": new_id(), "shape_ids": ids });
    anns.say(&back).await;
    for viewer in [&mut anns, &mut bobs] {
        for count in [4, 4, 4] {
            let part = viewer.next_of("restored").await;
            assert_eq!(part["id"], back["id"]);
            assert_eq!(part["shapes"].as_array().unwrap().len(), count);
        }
    }
    let wanted: Vec<String> = ids.iter().map(Uuid::to_string).collect();
    assert_eq!(anns.ids(), wanted);
    assert_eq!(bobs.shown(), anns.shown());
    assert_eq!(Viewer::new(&scene.bob, &board).await.shown(), anns.shown());
    // Nothing is left to bring back, and the app still gets its answer.
    let again = json!({ "type": "restore", "id": new_id(), "shape_ids": ids });
    assert_eq!(anns.make(&again).await["shapes"], json!([]));
}

#[sqlx::test]
async fn a_full_board_does_not_come_back_again_and_again(db: PgPool) {
    let scene = Scene::start(db.clone()).await;
    let board = open(&scene.ann, &scene.voice).await;
    // Many small shapes are as much to send as a few long ones.
    // What it takes to bring them all back, and to take them away again.
    for (person, shapes, points, back, away) in
        [(&scene.ann, 100, 1_000, 52, 1), (&scene.bob, 3_000, 1, 32, 7)]
    {
        sqlx::query("DELETE FROM board_shapes").execute(&db).await.unwrap();
        let ids = take_away(&db, person, &board, shapes, points).await;
        let mut viewer = Viewer::new(person, &board).await;
        let step = |kind: &str| json!({ "type": kind, "id": new_id(), "shape_ids": ids });
        let (mut times, mut spent) = (0, 0);
        let start = Instant::now();
        // A slow machine may never be refused.
        while times < 10 {
            // The rest of its parts comes before the next answer.
            let answer = viewer.make(&step("restore")).await;
            if answer["type"] == "refused" {
                assert_eq!(answer["reason"], "too_much");
                break;
            }
            times += 1;
            spent += back;
            let allowed = allowed_since(start);
            assert!(
                spent <= allowed,
                "{shapes} shapes came back {times} times: {spent} of {allowed}"
            );
            let answer = viewer.make(&step("remove")).await;
            if answer["type"] == "refused" {
                assert_eq!(answer["reason"], "too_much");
                break;
            }
            spent += away;
        }
        assert!(times > 0);
    }
}

#[sqlx::test]
async fn what_was_taken_away_takes_no_more_space_than_a_full_board(db: PgPool) {
    let scene = Scene::start(db.clone()).await;
    let board = open(&scene.ann, &scene.voice).await;
    take_away(&db, &scene.ann, &board, 150, 1_000).await;
    let mut anns = Viewer::new(&scene.ann, &board).await;
    let id = new_id();
    anns.make(&add(&[dot(&id)])).await;
    anns.make(&on("remove", &[&id])).await;
    let (count, size): (i64, i64) =
        sqlx::query_as("SELECT count(*), sum(size)::bigint FROM board_shapes")
            .fetch_one(&db)
            .await
            .unwrap();
    assert_eq!((count, size), (100, 99_001));
    assert_eq!(anns.make(&on("restore", &[&id])).await["type"], "restored");
}

#[sqlx::test]
async fn a_channel_has_one_open_board_and_keeps_others(db: PgPool) {
    let scene = Scene::start(db.clone()).await;
    let boards = format!("/channels/{}/boards", scene.voice);
    for name in ["", " ", "a\nb"] {
        scene.bob.post(&boards, json!({ "name": name })).await.ok(400);
    }
    scene.bob.post(&boards, json!({ "name": "x".repeat(61) })).await.ok(400);
    let made = scene.bob.post(&boards, json!({ "name": "Raid", "grid": true })).await.ok(201);
    let first = text(&made["id"]);
    let wanted = json!({ "id": first, "channel_id": scene.voice, "name": "Raid",
        "opened_by": scene.bob.id, "grid": true, "kept": false, "is_open": true,
        "background": null, "created_at": made["created_at"] });
    assert_eq!(made, wanted);
    scene.ann.post(&boards, json!({ "name": "Second" })).await.ok(409);
    assert_eq!(scene.list(&scene.ann).await, [made]);

    // Anyone who may draw can keep it. Only its owner or a moderator changes the rest.
    let cy = scene.server.join(&scene.ann, &scene.id, "cy").await;
    let path = format!("/boards/{first}");
    let mut cys = Viewer::new(&cy, &first).await;
    let shape = dot(&new_id());
    cys.make(&add(std::slice::from_ref(&shape))).await;
    cy.patch(&path, json!({ "name": "Mine" })).await.ok(403);
    cy.patch(&path, json!({ "grid": false })).await.ok(403);
    cy.patch(&path, json!({ "kept": false })).await.ok(400);
    cy.patch(&path, json!({ "kept": true })).await.ok(200);
    assert_eq!(cys.next_of("details").await["board"]["kept"], true);
    cy.post(&format!("{path}/close"), json!({})).await.ok(403);
    cy.delete(&path).await.ok(403);
    scene.bob.patch(&path, json!({ "name": "Raid 2", "grid": false })).await.ok(200);
    cys.next_of("details").await;
    assert_eq!((&cys.board["name"], &cys.board["grid"]), (&json!("Raid 2"), &json!(false)));
    let removed = new_id();
    cys.make(&add(&[dot(&removed)])).await;
    cys.make(&on("remove", &[&removed])).await;

    scene.bob.post(&format!("{path}/close"), json!({})).await.ok(204);
    cys.is_closed().await;
    cy.get(&format!("{path}/live")).await.ok(409);
    // What was taken away from it does not stay.
    let left: i64 =
        sqlx::query_scalar("SELECT count(*) FROM board_shapes").fetch_one(&db).await.unwrap();
    assert_eq!(left, 1);
    let shown = cy.get(&path).await.ok(200);
    assert_eq!(shown["board"]["is_open"], false);
    assert_eq!(shown["shapes"].as_array().unwrap().len(), 1);
    assert_eq!(shown["shapes"][0]["id"], shape["id"]);

    // Another one can be open meanwhile, and one that nobody kept is gone when it closes.
    let second = open(&scene.ann, &scene.voice).await;
    cy.post(&format!("{path}/open"), json!({})).await.ok(409);
    scene.ann.post(&format!("/boards/{second}/close"), json!({})).await.ok(204);
    scene.ann.get(&format!("/boards/{second}")).await.ok(404);

    // The kept one goes on where it was, and still belongs to Bob.
    let again = cy.post(&format!("{path}/open"), json!({})).await.ok(200);
    assert_eq!((&again["is_open"], &again["opened_by"]), (&json!(true), &json!(scene.bob.id)));
    let mut cys = Viewer::new(&cy, &first).await;
    assert_eq!(cys.ids(), [text(&shape["id"])]);
    scene.ann.delete(&path).await.ok(204);
    cys.is_closed().await;
    assert_eq!(scene.list(&cy).await, [] as [Value; 0]);
    let log = scene.ann.get(&format!("/servers/{}/log?action=board_deleted", scene.id)).await;
    let log = log.ok(200);
    assert_eq!(log["entries"][0]["user_id"], json!(scene.bob.id));
    assert!(!log.to_string().contains("Raid 2"));
}

#[sqlx::test]
async fn a_channel_keeps_only_so_many(db: PgPool) {
    let scene = Scene::start(db.clone()).await;
    let first = open(&scene.ann, &scene.voice).await;
    sqlx::query(
        "INSERT INTO boards (id, channel_id, name, grid, is_open, kept)
         SELECT gen_random_uuid(), $1, 'x', false, false, true FROM generate_series(1, 49)",
    )
    .bind(scene.voice.parse::<Uuid>().unwrap())
    .execute(&db)
    .await
    .unwrap();
    let keep = json!({ "kept": true });
    scene.ann.patch(&format!("/boards/{first}"), keep.clone()).await.ok(200);
    scene.ann.patch(&format!("/boards/{first}"), keep.clone()).await.ok(200);
    scene.ann.post(&format!("/boards/{first}/close"), json!({})).await.ok(204);
    let second = open(&scene.ann, &scene.voice).await;
    scene.ann.patch(&format!("/boards/{second}"), keep).await.ok(409);
}

#[sqlx::test]
async fn text_channels_have_none(db: PgPool) {
    let scene = Scene::start(db).await;
    let channels = scene.ann.get(&format!("/servers/{}", scene.id)).await.ok(200);
    let channels = channels["channels"].as_array().unwrap().clone();
    let channel = channels.iter().find(|c| c["kind"] == "text").unwrap();
    let path = format!("/channels/{}/boards", text(&channel["id"]));
    scene.ann.post(&path, json!({ "name": "x" })).await.ok(400);
}

#[sqlx::test]
async fn only_moderators_draw_while_a_lockdown_keeps_others_from_writing(db: PgPool) {
    let scene = Scene::start(db).await;
    let board = open(&scene.bob, &scene.voice).await;
    let mut anns = Viewer::new(&scene.ann, &board).await;
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    bobs.write("before").await;
    let lockdown = format!("/servers/{}/lockdown", scene.id);
    scene.ann.post(&lockdown, json!({ "minutes": 60, "read_only": true })).await.ok(201);
    bobs.is_refused(&add(&[dot(&new_id())]), "not_allowed").await;
    let name = json!({ "name": "x" });
    scene.bob.patch(&format!("/boards/{board}"), name).await.ok(403);
    anns.write("quiet, please").await;
    scene.ann.delete(&lockdown).await.ok(204);
    bobs.write("after").await;
}

#[sqlx::test]
async fn a_picture_can_lie_under_the_board(db: PgPool) {
    let scene = Scene::start(db.clone()).await;
    // Voice channels take files only for this.
    let map = json!({ "name": "map.png", "size": 5 });
    let files = format!("/channels/{}/files", scene.voice);
    scene.bob.post(&files, map.clone()).await.ok(403);
    let board = open(&scene.bob, &scene.voice).await;
    let path = format!("/boards/{board}/background");
    let set = |file: &str| json!({ "file_id": file });
    let mut bobs = Viewer::new(&scene.bob, &board).await;

    let first = scene.upload(&scene.bob, PICTURE).await;
    scene.ann.put(&path, set(&first)).await.ok(400);
    assert_eq!(scene.bob.put(&path, set(&first)).await.ok(200)["background"], json!(first));
    assert_eq!(bobs.next_of("details").await["board"]["background"], json!(first));
    let answer = scene.ann.raw(reqwest::Method::GET, &format!("/files/{first}")).send().await;
    assert_eq!(answer.unwrap().bytes().await.unwrap(), PICTURE);
    // Its uploader can't take it from under the others, or send it in a message.
    scene.bob.delete(&format!("/files/{first}")).await.ok(404);
    // Nor add words to it that a search would find.
    let words = json!({ "words": "x" });
    scene.bob.put(&format!("/files/{first}/words"), words).await.ok(404);

    // It stays for longer than a file that was never used.
    sqlx::query("UPDATE files SET created_at = now() - interval '2 days'")
        .execute(&db)
        .await
        .unwrap();
    null9_server::events::clean_up_once(&db).await.unwrap();
    scene.ann.get(&format!("/files/{first}")).await.ok(200);

    for start in [&b"\xff\xd8\xff\xe0 jpeg"[..], b"RIFF\x20\0\0\0WEBPVP8 "] {
        let file = scene.upload(&scene.bob, start).await;
        scene.bob.put(&path, set(&file)).await.ok(200);
    }
    // The one before is gone.
    scene.ann.get(&format!("/files/{first}")).await.ok(404);
    for bad in [&b"<svg>"[..], b"GIF89a", b"RIFF\x20\0\0\0WAVEfmt ", b"\x89P"] {
        let file = scene.upload(&scene.bob, bad).await;
        scene.bob.put(&path, set(&file)).await.ok(400);
    }
    let waiting = scene.bob.announce(&scene.voice, "map.png", 5).await;
    scene.bob.put(&path, set(&waiting)).await.ok(400);
    scene.bob.put(&path, set(&new_id())).await.ok(400);
    // A GIF of the server has no content of its own.
    let wave = gifs::add(&scene.ann, &scene.id, "wave").await;
    let wave = text(&gifs::choose(&scene.bob, &scene.voice, &wave).await.ok(201)["id"]);
    scene.bob.put(&path, set(&wave)).await.ok(400);

    let cy = scene.server.join(&scene.ann, &scene.id, "cy").await;
    let theirs = scene.upload(&cy, PICTURE).await;
    cy.put(&path, set(&theirs)).await.ok(403);
    cy.delete(&path).await.ok(403);
    let last = scene.list(&cy).await[0]["background"].clone();
    // Someone who opens boards here can't reach the files of another channel.
    scene.bob.delete(&path).await.ok(200);
    cy.get(&format!("/files/{}", text(&last))).await.ok(404);
}

#[sqlx::test]
async fn people_see_where_a_board_is_open(db: PgPool) {
    let scene = Scene::start(db).await;
    scene.deny(&scene.bob, json!(["view_channel"])).await;
    let mut anns = scene.ann.live(json!({})).await;
    let mut bobs = scene.bob.live(json!({})).await;
    let board = open(&scene.ann, &scene.voice).await;
    let shown = async |live: &mut Live, wanted: Value| {
        let wait = async { while live.next_presence().await["boards"] != wanted {} };
        tokio::time::timeout(Duration::from_secs(10), wait).await.unwrap();
    };
    let wanted = json!({ (scene.voice.as_str()): { "id": board, "name": "Raid plan" } });
    shown(&mut anns, wanted.clone()).await;
    while let Ok(present) =
        tokio::time::timeout(Duration::from_millis(1_500), bobs.next_presence()).await
    {
        assert_eq!(present["boards"], Value::Null);
    }
    scene.deny(&scene.bob, json!([])).await;
    shown(&mut bobs, wanted).await;
    scene.ann.post(&format!("/boards/{board}/close"), json!({})).await.ok(204);
    shown(&mut anns, Value::Null).await;
}

#[sqlx::test]
async fn what_someone_drew_goes_with_their_account(db: PgPool) {
    let scene = Scene::start(db.clone()).await;
    let board = open(&scene.bob, &scene.voice).await;
    let path = format!("/boards/{board}");
    let file = scene.upload(&scene.bob, PICTURE).await;
    scene.bob.put(&format!("{path}/background"), json!({ "file_id": file })).await.ok(200);
    scene.bob.patch(&path, json!({ "kept": true })).await.ok(200);
    let mut anns = Viewer::new(&scene.ann, &board).await;
    let mut bobs = Viewer::new(&scene.bob, &board).await;
    let own = dot(&new_id());
    anns.make(&add(std::slice::from_ref(&own))).await;
    bobs.make(&add(&[dot(&new_id())])).await;
    while anns.shown().len() < 2 {
        anns.next().await;
    }
    scene.bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    // Whoever has the board open sees it go.
    let wait = async {
        loop {
            let message = anns.next().await;
            if message["type"] == "ready" && anns.shown().len() == 1 {
                break;
            }
        }
    };
    tokio::time::timeout(Duration::from_secs(10), wait).await.unwrap();
    assert_eq!(anns.ids(), [text(&own["id"])]);
    assert_eq!(anns.board["name"], "Board");
    assert_eq!((&anns.board["opened_by"], &anns.board["background"]), (&Value::Null, &Value::Null));
    assert_eq!(anns.make(&add(&[dot(&new_id())])).await["type"], "added");
}
