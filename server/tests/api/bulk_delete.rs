//! Deleting many messages at once: those that someone wrote lately, or a selection.

use crate::{
    common::{Client, Reply, TestServer, text},
    free_times,
};
use serde_json::{Value, json};
use sqlx::PgPool;
use std::time::{Duration, Instant};
use uuid::Uuid;

struct Scene {
    server: TestServer,
    ann: Client,
    /// Deletes messages, and ranks above members without roles.
    mo: Client,
    dan: Client,
    id: String,
    channel: String,
}

impl Scene {
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let mo = server.join(&ann, &id, "mo").await;
        ann.give_role(&id, &mo, json!(["manage_messages", "view_log"])).await;
        let dan = server.join(&ann, &id, "dan").await;
        Self { server, ann, mo, dan, id, channel }
    }

    async fn new_channel(&self, name: &str) -> String {
        let body = json!({ "name": name, "kind": "text" });
        text(&self.ann.post(&format!("/servers/{}/channels", self.id), body).await.ok(201)["id"])
    }

    /// Takes a permission away in a channel, from everyone.
    async fn deny(&self, channel: &str, who: &Client, permission: &str) {
        let path = format!("/channels/{channel}/overrides/members/{}", who.id);
        self.ann.put(&path, json!({ "allow": [], "deny": [permission] })).await.ok(204);
    }

    fn written(&self, by: &Client) -> String {
        format!("/servers/{}/written/{}", self.id, by.id)
    }

    async fn clear(&self, who: &Client, of: &Client, hours: i64) -> Reply {
        self.clear_as(who, of, hours, Uuid::new_v4()).await
    }

    async fn clear_as(&self, who: &Client, of: &Client, hours: i64, id: Uuid) -> Reply {
        let body = json!({ "id": id, "hours": hours });
        who.post(&format!("{}/delete", self.written(of)), body).await
    }

    async fn select(&self, who: &Client, ids: &[&str]) -> Reply {
        let body = json!({ "id": Uuid::new_v4(), "message_ids": ids });
        who.post(&format!("/channels/{}/messages/delete", self.channel), body).await
    }

    async fn is_deleted(&self, message: &str) -> bool {
        self.ann.get(&format!("/messages/{message}")).await.ok(200)["deleted"] == true
    }

    async fn age(&self, message: &str, hours: i32) {
        sqlx::query(
            "UPDATE messages SET created_at = created_at - make_interval(hours => $2)
             WHERE id = $1::uuid",
        )
        .bind(message)
        .bind(hours)
        .execute(&self.server.db)
        .await
        .unwrap();
    }

    /// Writes many at once, without events.
    async fn fill(&self, by: &Client, count: i32) {
        sqlx::query(
            "INSERT INTO messages (id, channel_id, seq, author_id, body, nonce)
             SELECT gen_random_uuid(), $1::uuid, -n, $2::uuid, 'spam ' || n, gen_random_uuid()
             FROM generate_series(1, $3) AS n",
        )
        .bind(&self.channel)
        .bind(&by.id)
        .bind(count)
        .execute(&self.server.db)
        .await
        .unwrap();
    }

    async fn log(&self, who: &Client) -> Vec<Value> {
        let path = format!("/servers/{}/log?action=messages_deleted", self.id);
        who.get(&path).await.ok(200)["entries"].as_array().unwrap().clone()
    }
}

async fn say(who: &Client, channel: &str, words: &str) -> String {
    text(&who.say(channel, words).await["id"])
}

fn counts(answer: &Value) -> (i64, i64, bool) {
    (
        answer["messages"].as_i64().unwrap(),
        answer["files"].as_i64().unwrap(),
        answer["has_more"].as_bool().unwrap(),
    )
}

#[sqlx::test]
async fn deletes_what_someone_wrote_lately(db: PgPool) {
    let s = Scene::start(db).await;
    let (old, day, hour) = (
        say(&s.dan, &s.channel, "last month").await,
        say(&s.dan, &s.channel, "yesterday").await,
        say(&s.dan, &s.channel, "just now").await,
    );
    s.age(&old, 24 * 30).await;
    s.age(&day, 20).await;
    let file = s.dan.announce(&s.channel, "a.txt", 3).await;
    assert_eq!(s.dan.upload(&file, b"abc".to_vec()).await, 204);
    let with_file = json!({ "body": "", "file_ids": [file] });
    let picture = text(&s.dan.post_message(&s.channel, with_file).await.ok(201)["id"]);
    let kept = say(&s.ann, &s.channel, "hello").await;
    let reply = json!({ "body": "a reply", "thread_root_id": kept });
    let reply = text(&s.dan.post_message(&s.channel, reply).await.ok(201)["id"]);
    let answer = json!({ "body": "an answer", "thread_root_id": hour });
    s.ann.post_message(&s.channel, answer).await.ok(201);

    let count = s.mo.get(&s.written(&s.dan)).await.ok(200);
    assert_eq!(
        count,
        json!([
            { "hours": 1, "messages": 3, "files": 1 },
            { "hours": 24, "messages": 4, "files": 1 },
            { "hours": 168, "messages": 4, "files": 1 },
        ])
    );
    let done = s.clear(&s.mo, &s.dan, 24).await.ok(200);
    assert_eq!((counts(&done), &done["kept"]), ((4, 1, false), &json!(0)));
    for id in [&day, &hour, &picture, &reply] {
        assert!(s.is_deleted(id).await);
    }
    assert!(!s.is_deleted(&old).await && !s.is_deleted(&kept).await);
    // An empty record stays, with the answers of others.
    let gone = s.ann.get(&format!("/messages/{hour}")).await.ok(200);
    assert_eq!((&gone["body"], &gone["reply_count"]), (&json!(""), &json!(1)));
    let file = s.ann.raw(reqwest::Method::GET, &format!("/files/{file}")).send().await;
    assert_eq!(file.unwrap().status(), 404);
    assert_eq!(s.ann.get(&format!("/messages/{kept}")).await.ok(200)["reply_count"], 0);

    s.clear(&s.mo, &s.dan, 0).await.ok(400);
    s.clear(&s.mo, &s.dan, 169).await.ok(400);
}

#[sqlx::test]
async fn deletes_only_where_the_moderator_may(db: PgPool) {
    let s = Scene::start(db).await;
    let (hidden, open) = (s.new_channel("hidden").await, s.new_channel("open").await);
    let secret = say(&s.dan, &hidden, "secret").await;
    let visible = say(&s.dan, &open, "visible").await;
    let here = say(&s.dan, &s.channel, "here").await;
    s.deny(&hidden, &s.mo, "view_channel").await;
    s.deny(&open, &s.mo, "manage_messages").await;

    assert_eq!(s.mo.get(&s.written(&s.dan)).await.ok(200)[0]["messages"], 1);
    // It says that some are left, but nothing of the channel that the moderator can't see.
    let done = s.clear(&s.mo, &s.dan, 1).await.ok(200);
    assert_eq!((counts(&done), &done["kept"]), ((1, 0, false), &json!(1)));
    assert!(s.is_deleted(&here).await);
    assert!(!s.is_deleted(&secret).await && !s.is_deleted(&visible).await);
    s.deny(&s.channel, &s.mo, "manage_messages").await;
    s.select(&s.mo, &[&here]).await.ok(403);
}

#[sqlx::test]
async fn respects_rank(db: PgPool) {
    let s = Scene::start(db).await;
    let mia = s.server.join(&s.ann, &s.id, "mia").await;
    // A new role ranks below those before it, so below mo's.
    s.ann.give_role(&s.id, &mia, json!(["manage_messages"])).await;
    let [from_ann, from_mo, from_mia, from_dan] =
        [&s.ann, &s.mo, &mia, &s.dan].map(|who| say(who, &s.channel, "hi"));
    let (from_ann, from_mo, from_mia, from_dan) =
        (from_ann.await, from_mo.await, from_mia.await, from_dan.await);
    for above in [&s.ann, &s.mo] {
        s.clear(&mia, above, 1).await.ok(403);
        mia.get(&s.written(above)).await.ok(403);
    }
    s.clear(&s.dan, &mia, 1).await.ok(403);
    // Rank is not enough.
    let pat = s.server.join(&s.ann, &s.id, "pat").await;
    s.ann.give_role(&s.id, &pat, json!(["kick_members"])).await;
    s.clear(&pat, &s.dan, 1).await.ok(403);
    pat.get(&s.written(&s.dan)).await.ok(403);
    let eve = s.server.admin("eve").await;
    s.clear(&eve, &s.dan, 1).await.ok(404);
    s.select(&eve, &[&from_dan]).await.ok(404);

    // Of a selection, what may go goes. One's own always may.
    let done = s.select(&mia, &[&from_ann, &from_mo, &from_mia, &from_dan]).await.ok(200);
    assert_eq!(counts(&done), (2, 0, false));
    let mut kept: Vec<String> = done["kept_ids"].as_array().unwrap().iter().map(text).collect();
    kept.sort();
    let mut expected = [from_ann.clone(), from_mo.clone()];
    expected.sort();
    assert_eq!(kept, expected);
    assert!(s.is_deleted(&from_mia).await && s.is_deleted(&from_dan).await);
    assert!(!s.is_deleted(&from_ann).await && !s.is_deleted(&from_mo).await);

    // Leaving or being banned makes nobody's messages safer.
    s.dan.say(&s.channel, "bye").await;
    let path = format!("/servers/{}/bans/{}", s.id, s.dan.id);
    s.ann.put(&path, json!({ "reason": "" })).await.ok(204);
    assert_eq!(counts(&s.clear(&mia, &s.dan, 1).await.ok(200)).0, 1);
}

#[sqlx::test]
async fn rank_in_one_channel_counts_there_only(db: PgPool) {
    let s = Scene::start(db).await;
    let other = s.new_channel("other").await;
    let hold = async |who: &Client, role: &str| {
        let path = format!("/channels/{}/members/{}/roles/{role}", s.channel, who.id);
        s.ann.put(&path, Value::Null).await.ok(204);
    };
    let mia = s.server.join(&s.ann, &s.id, "mia").await;
    let high = s.ann.give_role(&s.id, &mia, json!(["manage_messages"])).await;
    let pat = s.server.join(&s.ann, &s.id, "pat").await;
    let low = s.ann.give_role(&s.id, &pat, json!(["manage_messages"])).await;

    // Dan ranks above pat here, but not in the other channel.
    hold(&s.dan, &high).await;
    let (here, there) = (say(&s.dan, &s.channel, "a").await, say(&s.dan, &other, "b").await);
    assert_eq!(pat.get(&s.written(&s.dan)).await.ok(200)[0]["messages"], 1);
    let done = s.clear(&pat, &s.dan, 1).await.ok(200);
    assert_eq!((counts(&done).0, &done["kept"]), (1, &json!(1)));
    assert!(!s.is_deleted(&here).await && s.is_deleted(&there).await);
    assert_eq!(s.select(&pat, &[&here]).await.ok(200)["kept_ids"], json!([here]));

    // Bob moderates here only.
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    let eve = s.server.join(&s.ann, &s.id, "eve").await;
    hold(&bob, &low).await;
    let (here, there) = (say(&eve, &s.channel, "a").await, say(&eve, &other, "b").await);
    s.clear(&bob, &s.dan, 1).await.ok(403);
    assert_eq!(counts(&s.clear(&bob, &eve, 1).await.ok(200)).0, 1);
    assert!(s.is_deleted(&here).await && !s.is_deleted(&there).await);
    let here = say(&eve, &s.channel, "c").await;
    assert_eq!(s.select(&bob, &[&here]).await.ok(200)["kept_ids"], json!([]));
}

#[sqlx::test]
async fn nothing_that_hung_on_them_stays(db: PgPool) {
    let s = Scene::start(db).await;
    let send =
        async |message: Value| text(&s.dan.post_message(&s.channel, message).await.ok(201)["id"]);
    let form = json!({ "name": "Bug", "fields": [{ "kind": "line", "name": "What" }] });
    let form = s.ann.post(&format!("/channels/{}/forms", s.channel), form).await.ok(201);
    let answer = json!({ "field_id": form["fields"][0]["id"], "value": "zanzibar" });
    let answers = json!({ "id": form["id"], "version": form["version"], "answers": [answer] });
    let words = send(json!({ "body": "the zanzibar plan" })).await;
    let all = [
        words.clone(),
        send(json!({ "roll": "d6 zanzibar" })).await,
        send(json!({ "body": "Where?", "poll": { "answers": ["zanzibar", "home"], "several": false, "minutes": 60 } })).await,
        send(json!({ "form": answers })).await,
        free_times::ask(&s.dan, &s.channel).await,
        send(json!({ "body": "See https://zanzibar.example" })).await,
    ];
    let preview = json!({ "url": "https://zanzibar.example", "title": "zanzibar" });
    s.dan.post(&format!("/messages/{}/previews", all[5]), preview).await.ok(201);
    let task = json!({ "title": "the zanzibar plan", "message_id": words });
    let task = s.ann.post(&format!("/channels/{}/tasks", s.channel), task).await.ok(201);
    s.ann.put(&format!("/messages/{words}/decision"), json!({})).await.ok(200);

    let mut live = s.ann.live_with(json!({ "knows_messages_deleted": true })).await;
    live.next_of("ready").await;
    assert_eq!(counts(&s.clear(&s.mo, &s.dan, 1).await.ok(200)).0, 6);
    let changed = live.next().await;
    assert_eq!((&changed["kind"], &changed["task_id"]), (&json!("task_changed"), &task["id"]));
    assert_eq!(live.next().await["kind"], "decisions_changed");
    assert_eq!(live.next().await["kind"], "messages_deleted");
    for id in &all {
        let left = s.ann.get(&format!("/messages/{id}")).await.ok(200);
        for part in ["poll", "roll", "form", "free_times", "previews"] {
            assert!(left.get(part).is_none_or(Value::is_null), "{part}: {left}");
        }
    }
    for path in
        [format!("/tasks/{}", text(&task["id"])), format!("/channels/{}/decisions", s.channel)]
    {
        let left = s.ann.get(&path).await.ok(200).to_string();
        assert!(!left.contains("zanzibar"), "{left}");
    }
    // Nothing is left in the database either.
    for table in ["polls", "free_times", "link_previews"] {
        let sql = format!("SELECT count(*) FROM {table}");
        let left: i64 =
            sqlx::query_scalar(sqlx::AssertSqlSafe(sql)).fetch_one(&s.server.db).await.unwrap();
        assert_eq!(left, 0, "{table}");
    }
}

#[sqlx::test]
async fn a_selection_is_of_one_channel_and_not_too_many(db: PgPool) {
    let s = Scene::start(db).await;
    let other = s.new_channel("other").await;
    let elsewhere = say(&s.dan, &other, "elsewhere").await;
    let here = say(&s.dan, &s.channel, "here").await;
    let unknown = Uuid::new_v4().to_string();
    let done = s.select(&s.mo, &[&here, &here, &elsewhere, &unknown]).await.ok(200);
    assert_eq!(counts(&done).0, 1);
    // Whether it is elsewhere or nowhere makes no difference.
    assert_eq!(done["kept_ids"], json!([elsewhere, unknown]));
    assert!(!s.is_deleted(&elsewhere).await);
    s.select(&s.mo, &[]).await.ok(400);
    let many: Vec<String> = (0..101).map(|_| Uuid::new_v4().to_string()).collect();
    let many: Vec<&str> = many.iter().map(String::as_str).collect();
    s.select(&s.mo, &many).await.ok(400);
    s.select(&s.mo, &many[..100]).await.ok(200);
}

#[sqlx::test]
async fn a_running_stream_stays(db: PgPool) {
    let s = Scene::start(db).await;
    let lounge = s.ann.voice_channel(&s.id).await;
    let stream = json!({ "title": "Raid", "nonce": Uuid::new_v4() });
    let made = s.dan.post(&format!("/channels/{lounge}/streams"), stream).await.ok(201);
    let chat = json!({ "body": "look", "thread_root_id": made["id"] });
    s.dan.post_message(&lounge, chat).await.ok(201);
    let done = s.clear(&s.mo, &s.dan, 1).await.ok(200);
    assert_eq!((counts(&done), &done["kept"]), ((1, 0, false), &json!(1)));
    let body = json!({ "id": Uuid::new_v4(), "message_ids": [made["id"]] });
    let done = s.mo.post(&format!("/channels/{lounge}/messages/delete"), body).await.ok(200);
    assert_eq!((counts(&done).0, &done["kept_ids"]), (0, &json!([made["id"]])));
}

#[sqlx::test]
async fn sending_it_again_gives_the_same_numbers_and_one_log_entry(db: PgPool) {
    let s = Scene::start(db).await;
    s.fill(&s.dan, 1200).await;
    let id = Uuid::new_v4();
    let first = s.clear_as(&s.mo, &s.dan, 1, id).await.ok(200);
    assert_eq!(counts(&first), (500, 0, true));
    assert_eq!(counts(&s.clear_as(&s.mo, &s.dan, 1, id).await.ok(200)), (1000, 0, true));
    assert_eq!(counts(&s.clear_as(&s.mo, &s.dan, 1, id).await.ok(200)), (1200, 0, false));
    // As if the last answer had been lost.
    assert_eq!(counts(&s.clear_as(&s.mo, &s.dan, 1, id).await.ok(200)), (1200, 0, false));

    let log = s.log(&s.ann).await;
    assert_eq!(log.len(), 1, "{log:?}");
    assert_eq!((&log[0]["actor_id"], &log[0]["user_id"]), (&json!(s.mo.id), &json!(s.dan.id)));
    assert_eq!(log[0]["channel_id"], json!(s.channel));
    assert_eq!(log[0]["details"], json!({ "messages": 1200, "files": 0, "hours": 1 }));
    // Which ones they were is kept as long as the entry.
    let noted = "SELECT count(*) FROM log_messages l JOIN messages m ON m.id = l.message_id
         WHERE l.log_id = $1::uuid AND m.author_id = $2::uuid";
    let noted: i64 = sqlx::query_scalar(noted)
        .bind(text(&log[0]["id"]))
        .bind(&s.dan.id)
        .fetch_one(&s.server.db)
        .await
        .unwrap();
    assert_eq!(noted, 1200);

    // The id belongs to this one request.
    s.clear_as(&s.mo, &s.dan, 24, id).await.ok(409);
    s.clear_as(&s.ann, &s.dan, 1, id).await.ok(409);
    s.clear_as(&s.ann, &s.mo, 1, id).await.ok(409);
}

#[sqlx::test]
async fn the_log_hides_what_was_deleted_in_a_hidden_channel(db: PgPool) {
    let s = Scene::start(db).await;
    let secret = s.new_channel("secret").await;
    let words = "do not keep this";
    say(&s.dan, &secret, words).await;
    let (a, b) = (say(&s.dan, &s.channel, words).await, say(&s.ann, &s.channel, words).await);
    s.deny(&secret, &s.mo, "view_channel").await;
    assert_eq!(counts(&s.clear(&s.ann, &s.dan, 1).await.ok(200)).0, 2);
    assert_eq!((s.log(&s.ann).await.len(), s.log(&s.mo).await.len()), (2, 1));
    // A selection from several people names nobody.
    let c = say(&s.dan, &s.channel, words).await;
    assert_eq!(counts(&s.select(&s.ann, &[&a, &b, &c]).await.ok(200)).0, 2);
    let entry = &s.log(&s.ann).await[0];
    assert_eq!((&entry["user_id"], &entry["details"]["messages"]), (&json!(null), &json!(2)));
    let log = s.ann.get(&format!("/servers/{}/log", s.id)).await.ok(200).to_string();
    assert!(!log.contains(words));
    // Nothing is noted when nothing was there.
    s.select(&s.ann, &[&a]).await.ok(200);
    assert_eq!(s.log(&s.ann).await.len(), 3);
}

#[sqlx::test]
async fn everyone_hears_of_many_at_once(db: PgPool) {
    let s = Scene::start(db).await;
    let secret = s.new_channel("secret").await;
    say(&s.dan, &secret, "hidden").await;
    let root = say(&s.ann, &s.channel, "a question").await;
    let one = say(&s.dan, &s.channel, "one").await;
    let reply = json!({ "body": "two", "thread_root_id": root });
    let two = text(&s.dan.post_message(&s.channel, reply).await.ok(201)["id"]);
    s.deny(&secret, &s.mo, "view_channel").await;
    let mut live = s.mo.live_with(json!({ "knows_messages_deleted": true })).await;
    let mut older = s.mo.live(json!({})).await;
    live.next_of("ready").await;
    older.next_of("ready").await;
    s.clear(&s.ann, &s.dan, 1).await.ok(200);
    s.ann.say(&s.channel, "after").await;

    let event = live.next_of("messages_deleted").await;
    let mut ids: Vec<String> = event["message_ids"].as_array().unwrap().iter().map(text).collect();
    ids.sort();
    let mut expected = [one, two];
    expected.sort();
    assert_eq!(ids, expected);
    assert_eq!(
        (&event["channel_id"], &event["thread_root_ids"]),
        (&json!(s.channel), &json!([root]))
    );
    assert!(event.get("message").is_none());
    // Only one, for the channel that they can see.
    assert_eq!(live.next().await["kind"], "message_created");
    // An app that doesn't know this loads everything again.
    assert_eq!(older.next_of("resync").await["server_id"], json!(s.id));
    assert_eq!(older.next().await["kind"], "message_created");
}

#[sqlx::test]
async fn a_report_keeps_its_copy(db: PgPool) {
    let s = Scene::start(db).await;
    s.ann.give_role(&s.id, &s.mo, json!(["handle_reports"])).await;
    let bob = s.server.join(&s.ann, &s.id, "bob").await;
    let (seen, hidden) =
        (say(&s.dan, &s.channel, "a threat").await, say(&s.dan, &s.channel, "worse").await);
    let reports = format!("/servers/{}/reports", s.id);
    let mut codes = vec![];
    for id in [&seen, &hidden] {
        let body = json!({ "message_id": id, "reason": "threats" });
        codes.push(text(&bob.post(&reports, body).await.ok(201)["code"]));
    }
    s.mo.put(&format!("{reports}/{}/hidden", codes[1]), json!({})).await.ok(204);
    s.clear(&s.mo, &s.dan, 1).await.ok(200);

    let page = s.mo.get(&reports).await.ok(200);
    let mut bodies: Vec<String> =
        page["reports"].as_array().unwrap().iter().map(|r| text(&r["body"])).collect();
    bodies.sort();
    assert_eq!(bodies, ["a threat", "worse"]);
    // Nobody can bring back what was hidden before.
    let left = "SELECT count(*) FROM hidden_messages";
    assert_eq!(sqlx::query_scalar::<_, i64>(left).fetch_one(&s.server.db).await.unwrap(), 0);
    assert_eq!(page["reports"][0]["is_hidden"], false);
}

#[sqlx::test]
async fn one_account_can_delete_only_so_many_in_a_day(db: PgPool) {
    let s = Scene::start(db).await;
    s.fill(&s.dan, 700).await;
    s.clear(&s.mo, &s.dan, 1).await.ok(200);
    // As if it had been many more, 20 hours ago.
    sqlx::query("UPDATE deletions SET messages = 19900, created_at = now() - interval '20 hours'")
        .execute(&s.server.db)
        .await
        .unwrap();
    let id = Uuid::new_v4();
    assert_eq!(counts(&s.clear_as(&s.mo, &s.dan, 1, id).await.ok(200)), (100, 0, true));
    let refused = s.clear_as(&s.mo, &s.dan, 1, id).await.ok(429);
    let error = &refused["error"];
    assert_eq!(error["code"], "deletion_limit");
    assert!((14_000..=14_400).contains(&error["wait_seconds"].as_i64().unwrap()), "{error}");
    let one = say(&s.dan, &s.channel, "x").await;
    s.select(&s.mo, &[&one]).await.ok(429);
    // Deleting the channel of a selection, or the author's account, frees nothing.
    let columns = "SELECT count(*) FROM information_schema.referential_constraints r
         JOIN information_schema.key_column_usage k USING (constraint_name)
         WHERE k.table_name = 'deletions' AND k.column_name IN ('person_id', 'channel_id')
             AND r.delete_rule = 'SET NULL'";
    assert_eq!(sqlx::query_scalar::<_, i64>(columns).fetch_one(&s.server.db).await.unwrap(), 2);
    // It is about one person's account.
    assert_eq!(counts(&s.clear(&s.ann, &s.dan, 1).await.ok(200)).0, 101);
    sqlx::query("UPDATE deletions SET created_at = created_at - interval '5 hours'")
        .execute(&s.server.db)
        .await
        .unwrap();
    s.select(&s.mo, &[&one]).await.ok(200);

    // What it counts with goes after a day, but a request that goes on keeps its numbers.
    sqlx::query("UPDATE deletions SET created_at = created_at - interval '3 days'")
        .execute(&s.server.db)
        .await
        .unwrap();
    null9_server::events::clean_up_once(&s.server.db).await.unwrap();
    let left = "SELECT count(*) FROM deletions";
    assert_eq!(sqlx::query_scalar::<_, i64>(left).fetch_one(&s.server.db).await.unwrap(), 0);
    assert!(!s.log(&s.ann).await.is_empty());
}

/// Others can write while 10,000 messages go. Prints how long it took.
#[sqlx::test]
async fn deleting_ten_thousand_does_not_hold_up_the_chat(db: PgPool) {
    let s = Scene::start(db).await;
    s.fill(&s.dan, 10_000).await;
    let (started, id) = (Instant::now(), Uuid::new_v4());
    let deleting = async {
        while counts(&s.clear_as(&s.mo, &s.dan, 1, id).await.ok(200)).2 {}
        started.elapsed()
    };
    let chatting = async {
        let mut waits = vec![];
        for n in 0..15 {
            let sent = Instant::now();
            s.ann.say(&s.channel, &format!("message {n}")).await;
            waits.push(sent.elapsed());
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        waits.sort();
        (waits[waits.len() / 2], waits[waits.len() - 1])
    };
    let (took, (usual, longest)) = tokio::join!(deleting, chatting);
    println!("deleted 10,000 in {took:?}, a message took {usual:?}, at most {longest:?}");
    // Far above what it takes, so that a busy machine doesn't fail this.
    assert!(longest < Duration::from_secs(5), "{longest:?}");
}
