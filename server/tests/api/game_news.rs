//! News of games, from a made-up Steam that writes down what it is asked.

use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
    time::Duration,
};

use null9_server::game_news::Steam;
use serde_json::{Value, json};
use sqlx::PgPool;
use time::OffsetDateTime;

use crate::{
    common::{Client, TestServer, text},
    incidents,
};

const GAME: u32 = 427_520;

/// What Steam says about each game, and which games it was asked about.
#[derive(Clone, Default)]
struct MadeUp {
    says: Arc<Mutex<HashMap<u32, Vec<u8>>>>,
    asked: Arc<Mutex<Vec<u32>>>,
}

impl MadeUp {
    fn steam(&self) -> Steam {
        let steam = self.clone();
        let ask = move |app: u32| -> null9_server::game_news::Asked {
            steam.asked.lock().unwrap().push(app);
            let said = steam.says.lock().unwrap().get(&app).cloned();
            Box::pin(async move { said })
        };
        Steam { ask: Arc::new(ask), every: Duration::from_millis(50) }
    }

    fn say_raw(&self, app: u32, body: impl Into<Vec<u8>>) {
        self.says.lock().unwrap().insert(app, body.into());
    }

    fn say(&self, app: u32, items: &[Value]) {
        let news = json!({ "appnews": { "appid": app, "newsitems": items, "count": 892 } });
        self.say_raw(app, news.to_string());
    }

    fn times_asked(&self) -> usize {
        self.asked.lock().unwrap().len()
    }
}

/// Published this many minutes from now.
fn item(gid: &str, title: &str, minutes: i64, tags: Value) -> Value {
    let date = OffsetDateTime::now_utc().unix_timestamp() + minutes * 60;
    json!({
        "gid": gid, "title": title, "is_external_url": true, "author": "somebody",
        "url": format!("https://steamstore-a.akamaihd.net/news/externalpost/x/{gid}"),
        "contents": "SECRET CONTENTS", "feedlabel": "Community Announcements", "date": date,
        "feedname": "steam_community_announcements", "feed_type": 1, "appid": GAME, "tags": tags,
    })
}

fn update(gid: &str, title: &str) -> Value {
    item(gid, title, 0, json!(["patchnotes"]))
}

async fn wait_until(mut is_so: impl AsyncFnMut() -> bool) {
    let wait = async {
        while !is_so().await {
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    };
    tokio::time::timeout(Duration::from_secs(20), wait).await.expect("it never came to that");
}

struct Home {
    server: TestServer,
    steam: MadeUp,
    ann: Client,
    bob: Client,
    id: String,
    channel: String,
}

/// Ann's server with Bob in it.
async fn home(db: PgPool) -> Home {
    let steam = MadeUp::default();
    let server = TestServer::start_with_steam(db, steam.steam()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    Home { server, steam, ann, bob, id, channel }
}

fn choice(app: u32, channel: &str, only_updates: bool) -> Value {
    json!({
        "app_id": app, "name": "Factorio", "channel_id": channel, "only_updates": only_updates,
    })
}

impl Home {
    fn list(&self) -> String {
        format!("/servers/{}/game-news", self.id)
    }

    async fn choose_now(&self, channel: &str, only_updates: bool) -> String {
        let chosen = self.ann.post(&self.list(), choice(GAME, channel, only_updates)).await;
        text(&chosen.ok(201)["id"])
    }

    /// Chooses the game, makes it as if that was an hour ago, and waits for a round.
    async fn choose(&self, channel: &str, only_updates: bool) -> String {
        let id = self.choose_now(channel, only_updates).await;
        self.age_choice(&id).await;
        self.next_round().await;
        id
    }

    async fn age_choice(&self, id: &str) {
        sqlx::query("UPDATE game_news SET since = now() - interval '1 hour' WHERE id::text = $1")
            .bind(id)
            .execute(&self.server.db)
            .await
            .unwrap();
    }

    /// Makes it as if everything was asked this many minutes earlier.
    async fn pass(&self, minutes: i32) {
        sqlx::query("UPDATE steam_asked SET asked_at = asked_at - make_interval(mins => $1)")
            .bind(minutes)
            .execute(&self.server.db)
            .await
            .unwrap();
    }

    /// Waits until Steam was asked once more after half an hour, and what it said was used.
    async fn next_round(&self) {
        let is_done = async || {
            let query = "SELECT NOT EXISTS (SELECT FROM steam_asked WHERE works IS NULL)";
            let done: bool = sqlx::query_scalar(query).fetch_one(&self.server.db).await.unwrap();
            done
        };
        wait_until(is_done).await;
        let before = self.steam.times_asked();
        sqlx::query(
            "UPDATE steam_asked SET works = NULL, asked_at = now() - interval '31 minutes'",
        )
        .execute(&self.server.db)
        .await
        .unwrap();
        wait_until(async || self.steam.times_asked() > before).await;
        wait_until(is_done).await;
    }

    async fn posts(&self, person: &Client, channel: &str) -> Vec<Value> {
        let page = person.get(&format!("/channels/{channel}/messages")).await.ok(200);
        let all = page["messages"].as_array().unwrap().clone();
        all.into_iter().filter(|m| m["kind"] == "game_news").collect()
    }

    async fn titles(&self) -> Vec<String> {
        let posts = self.posts(&self.ann, &self.channel).await;
        posts.iter().map(|m| text(&m["game_news"]["title"])).collect()
    }

    async fn add_hidden_channel(&self) -> String {
        let body = json!({ "name": "hidden", "kind": "text" });
        let path = format!("/servers/{}/channels", self.id);
        let channel = text(&self.ann.post(&path, body).await.ok(201)["id"]);
        let details = self.ann.get(&format!("/servers/{}", self.id)).await.ok(200);
        let roles = details["roles"].as_array().unwrap();
        let everyone = text(&roles.iter().find(|r| r["position"] == 0).unwrap()["id"]);
        let path = format!("/channels/{channel}/overrides/{everyone}");
        self.ann.put(&path, json!({ "deny": ["view_channel"] })).await.ok(204);
        channel
    }
}

#[sqlx::test]
async fn it_is_off_until_the_host_turns_it_on(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let path = format!("/servers/{id}/game-news");
    assert_eq!(ann.get(&path).await.ok(200), json!({ "is_on": false, "games": [] }));
    let refused = ann.post(&path, choice(GAME, &channel, true)).await.ok(503);
    assert_eq!(refused["error"]["code"], "unavailable");
    assert_eq!(ann.get(&format!("/servers/{id}")).await.ok(200)["has_game_news"], true);
}

#[sqlx::test]
async fn an_update_is_posted_once_with_nothing_but_its_title(db: PgPool) {
    let h = home(db).await;
    let secret = item("1", "  Version 2.1\n\u{202E}is <@out>  ", 0, json!(["patchnotes"]));
    h.steam.say(GAME, &[secret]);
    let id = h.choose(&h.channel, true).await;
    assert_eq!(h.titles().await.len(), 1);

    let posts = h.posts(&h.bob, &h.channel).await;
    let post = &posts[0];
    let expected = json!({
        "app_id": GAME, "name": "Factorio", "title": "Version 2.1 is <@out>",
        // Steam's own link leads to a site that is not on the list.
        "link": "https://store.steampowered.com/news/app/427520",
    });
    assert_eq!(post["game_news"], expected);
    // For apps that don't know the kind. Nothing in it is from Steam.
    let body = "News about a game: https://store.steampowered.com/news/app/427520";
    assert_eq!(post["body"], body);
    assert_eq!(post["author_id"], "00000000-0000-0000-0000-000000000000");
    assert_eq!((&post["author_name"], &post["author_username"]), (&json!("Game news"), &json!("")));
    let list = h.bob.get(&h.list()).await.ok(200);
    let game = json!({
        "id": id, "app_id": GAME, "name": "Factorio", "channel_id": h.channel,
        "only_updates": true, "works": true,
    });
    assert_eq!(list, json!({ "is_on": true, "games": [game] }));

    h.next_round().await;
    h.next_round().await;
    assert_eq!(h.titles().await.len(), 1);
    // Not even once its game was taken off and chosen again.
    h.ann.delete(&format!("/game-news/{id}")).await.ok(204);
    let again = h.ann.post(&h.list(), choice(GAME, &h.channel, true)).await.ok(201);
    assert_ne!(again["id"], json!(id));
    h.next_round().await;
    assert_eq!(h.titles().await.len(), 1);
    // Plain messages stay as they were.
    assert!(h.bob.say(&h.channel, "nice").await.get("game_news").is_none());
}

#[sqlx::test]
async fn a_link_is_only_kept_if_it_leads_to_steams_own_news(db: PgPool) {
    let h = home(db).await;
    let good = "https://steamcommunity.com/games/427520/announcements/detail/7";
    let links = [
        good,
        "https://store.steampowered.com.evil.example/news/app/427520",
        "http://store.steampowered.com/news/app/427520",
    ];
    let items: Vec<Value> = (0..)
        .zip(links)
        .map(|(n, link)| {
            let mut news = item(&n.to_string(), "News", n - 10, json!(["patchnotes"]));
            news["url"] = json!(link);
            news
        })
        .collect();
    h.steam.say(GAME, &items);
    h.choose(&h.channel, true).await;
    assert_eq!(h.titles().await.len(), 3);
    let posts = h.posts(&h.ann, &h.channel).await;
    let found: Vec<&Value> = posts.iter().map(|m| &m["game_news"]["link"]).collect();
    let own = "https://store.steampowered.com/news/app/427520";
    assert_eq!(found, [good, own, own]);
}

#[sqlx::test]
async fn steam_is_asked_at_most_every_30_minutes_and_only_about_chosen_games(db: PgPool) {
    let mut h = home(db.clone()).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(h.steam.times_asked(), 0);

    h.steam.say(GAME, &[]);
    let id = h.choose_now(&h.channel, true).await;
    // In two channels, but it is one question.
    let hidden = h.add_hidden_channel().await;
    h.choose_now(&hidden, true).await;
    wait_until(async || h.steam.times_asked() == 1).await;
    h.pass(29).await;
    // Neither choosing it again nor starting again is a way around it.
    h.ann.delete(&format!("/game-news/{id}")).await.ok(204);
    h.choose_now(&h.channel, false).await;
    h.server.stop().await;
    h.server = TestServer::start_with_steam(db, h.steam.steam()).await;
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert_eq!(*h.steam.asked.lock().unwrap(), [GAME]);
    h.pass(1).await;
    wait_until(async || h.steam.times_asked() == 2).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(*h.steam.asked.lock().unwrap(), [GAME, GAME]);
}

#[sqlx::test]
async fn a_game_can_post_only_updates_or_everything(db: PgPool) {
    let h = home(db).await;
    let sale = item("1", "Sale", -20, Value::Null);
    let contest = item("2", "Contest", -15, json!(["workshop"]));
    let mut from_elsewhere = item("3", "A magazine wrote", -15, json!(["patchnotes"]));
    from_elsewhere["feedname"] = json!("magazine");
    h.steam.say(GAME, &[update("4", "Update"), sale, contest, from_elsewhere]);
    let id = h.choose(&h.channel, true).await;
    assert_eq!(h.titles().await.len(), 1);
    assert_eq!(h.titles().await, ["Update"]);

    // What came before the change is not posted late.
    let path = format!("/game-news/{id}");
    let changed = h.ann.patch(&path, json!({ "only_updates": false })).await.ok(200);
    assert_eq!(changed["only_updates"], false);
    h.next_round().await;
    assert_eq!(h.titles().await, ["Update"]);
    h.age_choice(&id).await;
    h.next_round().await;
    // In the order in which they came out.
    assert_eq!(h.titles().await, ["Update", "Sale", "Contest"]);
}

#[sqlx::test]
async fn old_news_is_not_posted_and_never_many_at_once(db: PgPool) {
    let h = home(db).await;
    let mut items: Vec<Value> = (0..6)
        .map(|n| item(&n.to_string(), &format!("Update {n}"), n - 30, json!(["patchnotes"])))
        .collect();
    items.push(item("70", "Before it was chosen", -61, json!(["patchnotes"])));
    items.reverse();
    h.steam.say(GAME, &items);
    h.choose(&h.channel, true).await;
    assert_eq!(h.titles().await.len(), 3);
    h.next_round().await;
    assert_eq!(h.titles().await, ["Update 3", "Update 4", "Update 5"]);

    // Such as after the machine was off for a month.
    sqlx::query("UPDATE game_news SET since = now() - interval '1 month'")
        .execute(&h.server.db)
        .await
        .unwrap();
    h.steam.say(GAME, &[item("80", "Eight days old", -8 * 24 * 60, json!(["patchnotes"]))]);
    h.next_round().await;
    assert_eq!(h.titles().await.len(), 3);
}

#[sqlx::test]
async fn an_answer_that_is_broken_changes_nothing(db: PgPool) {
    let h = home(db).await;
    h.steam.say(GAME, &[update("1", "Fine")]);
    h.choose(&h.channel, true).await;
    assert_eq!(h.titles().await.len(), 1);
    let works = async || h.ann.get(&h.list()).await.ok(200)["games"][0]["works"].clone();
    assert_eq!(works().await, true);

    let good = update("2", "Not yet");
    let with = |name: &str, value: Value| {
        let mut broken = update("3", "Broken");
        broken[name] = value;
        let items = [good.clone(), broken];
        json!({ "appnews": { "appid": GAME, "newsitems": items } }).to_string()
    };
    for broken in [
        String::new(),
        "{}".into(),
        "<html>".into(),
        json!({ "appnews": { "appid": 1, "newsitems": [good] } }).to_string(),
        json!({ "appnews": { "appid": GAME, "newsitems": { "1": good } } }).to_string(),
        with("gid", json!("1/2")),
        with("gid", json!("")),
        with("gid", json!(12)),
        with("title", json!(["a"])),
        with("url", Value::Null),
        with("date", json!(i64::MAX)),
        with("tags", json!("patchnotes")),
        // Cut in the middle.
        json!({ "appnews": { "appid": GAME, "newsitems": [good] } }).to_string()[..200].into(),
    ] {
        h.steam.say_raw(GAME, broken.clone());
        h.next_round().await;
        assert_eq!(h.titles().await, ["Fine"], "{broken}");
        assert_eq!(works().await, false, "{broken}");
    }
    h.steam.says.lock().unwrap().clear();
    h.next_round().await;
    assert_eq!((h.titles().await.len(), works().await), (1, json!(false)));

    // It goes on as soon as Steam does.
    h.steam.say(GAME, &[good, update("4", "\u{200B}")]);
    h.next_round().await;
    assert_eq!(h.titles().await, ["Fine", "Not yet"]);
    assert_eq!(works().await, true);
}

#[sqlx::test]
async fn a_game_in_a_hidden_channel_gives_nothing_away(db: PgPool) {
    let h = home(db).await;
    let hidden = h.add_hidden_channel().await;
    let mod_role = json!(["manage_server"]);
    h.ann.give_role(&h.id, &h.bob, mod_role).await;
    let mut live = h.bob.live(json!({})).await;
    live.next_of("ready").await;
    h.steam.say(GAME, &[update("1", "Secret update")]);
    let id = h.choose(&hidden, true).await;
    assert_eq!(h.posts(&h.ann, &hidden).await.len(), 1);

    assert_eq!(h.bob.get(&h.list()).await.ok(200)["games"], json!([]));
    h.bob.get(&format!("/channels/{hidden}/messages")).await.ok(404);
    let path = format!("/game-news/{id}");
    h.bob.patch(&path, json!({ "only_updates": false })).await.ok(404);
    h.bob.delete(&path).await.ok(404);
    h.bob.post(&h.list(), choice(GAME, &hidden, true)).await.ok(404);
    // The same game somewhere else doesn't say that it is there already.
    let own = h.bob.post(&h.list(), choice(GAME, &h.channel, true)).await.ok(201);
    let own = format!("/game-news/{}", text(&own["id"]));
    h.bob.patch(&own, json!({ "channel_id": hidden })).await.ok(404);
    let log = h.bob.get(&format!("/servers/{}/log", h.id)).await;
    assert!(!log.body.to_string().contains(&hidden), "{}", log.body);
    let mut heard = String::new();
    while let Ok(news) = tokio::time::timeout(Duration::from_secs(1), live.next()).await {
        heard += &news.to_string();
    }
    assert!(!heard.contains("Secret update") && !heard.contains(&hidden), "{heard}");
}

#[sqlx::test]
async fn choosing_needs_manage_server(db: PgPool) {
    let h = home(db).await;
    let id = h.choose(&h.channel, true).await;
    let path = format!("/game-news/{id}");
    let eve = h.server.admin("eve").await;
    for (person, status) in [(&h.bob, 403), (&eve, 404), (&h.server.anyone(), 401)] {
        person.post(&h.list(), choice(1, &h.channel, true)).await.ok(status);
        person.patch(&path, json!({ "name": "x" })).await.ok(status);
        person.delete(&path).await.ok(status);
    }
    eve.get(&h.list()).await.ok(404);
    // Not with a channel of another server either.
    let (other, elsewhere) = eve.create_server().await;
    let there = format!("/servers/{other}/game-news");
    eve.post(&there, choice(1, &h.channel, true)).await.ok(404);
    let code = eve.invite(&other).await;
    h.ann.post("/invites/accept", json!({ "code": code })).await.ok(200);
    h.ann.post(&h.list(), choice(1, &elsewhere, true)).await.ok(404);
    h.ann.patch(&path, json!({ "channel_id": elsewhere })).await.ok(404);
}

#[sqlx::test]
async fn a_choice_can_be_changed_and_taken_back(db: PgPool) {
    let h = home(db).await;
    let voice = h.ann.voice_channel(&h.id).await;
    for (name, value) in [
        ("app_id", json!(0)),
        ("app_id", json!(2_147_483_648u32)),
        ("app_id", json!(-1)),
        ("app_id", json!("1/../../x")),
        ("name", json!("")),
        ("name", json!("a\u{202E}b")),
        ("name", json!("a".repeat(81))),
        ("channel_id", json!(voice)),
    ] {
        let mut body = choice(GAME, &h.channel, true);
        body[name] = value;
        h.ann.post(&h.list(), body).await.ok(400);
    }
    let id = h.choose(&h.channel, true).await;
    h.ann.post(&h.list(), choice(GAME, &h.channel, false)).await.ok(409);
    let hidden = h.add_hidden_channel().await;
    let second = h.choose(&hidden, true).await;
    let path = format!("/game-news/{id}");
    h.ann.patch(&path, json!({ "channel_id": hidden })).await.ok(409);
    h.ann.patch(&path, json!({ "channel_id": voice })).await.ok(400);
    h.ann.delete(&format!("/game-news/{second}")).await.ok(204);
    let body = json!({ "channel_id": hidden, "name": "Another name" });
    let changed = h.ann.patch(&path, body).await.ok(200);
    assert_eq!(
        (&changed["channel_id"], &changed["name"]),
        (&json!(hidden), &json!("Another name"))
    );
    // Changing nothing leaves no trace.
    h.ann.patch(&path, json!({ "name": "Another name" })).await.ok(200);

    let log = h.ann.get(&format!("/servers/{}/log", h.id)).await.ok(200);
    let entries = log["entries"].as_array().unwrap().iter();
    let actions: Vec<(String, Value)> = entries
        .filter(|e| text(&e["action"]).starts_with("game_news"))
        .map(|e| (text(&e["action"]), e["details"].clone()))
        .collect();
    let about = json!({ "app_id": GAME, "name": "Factorio" });
    assert_eq!(actions[0].0, "game_news_changed");
    assert_eq!(actions[1], ("game_news_removed".into(), about.clone()));
    let mut added = about;
    added["only_updates"] = json!(true);
    assert_eq!(
        actions[2..],
        [("game_news_added".into(), added.clone()), ("game_news_added".into(), added),]
    );

    h.ann.delete(&path).await.ok(204);
    h.ann.delete(&path).await.ok(404);
    sqlx::query(
        "INSERT INTO game_news (id, server_id, channel_id, app_id, name, only_updates)
         SELECT gen_random_uuid(), server_id, id, n, 'x', true
         FROM channels, generate_series(1, 50) n WHERE id::text = $1",
    )
    .bind(&h.channel)
    .execute(&h.server.db)
    .await
    .unwrap();
    h.ann.post(&h.list(), choice(51, &h.channel, true)).await.ok(409);
}

#[sqlx::test]
async fn moderators_can_delete_a_post_and_it_stays_away(db: PgPool) {
    let h = home(db).await;
    h.steam.say(GAME, &[update("1", "Update")]);
    h.choose(&h.channel, true).await;
    assert_eq!(h.titles().await.len(), 1);
    let id = text(&h.posts(&h.ann, &h.channel).await[0]["id"]);
    let path = format!("/messages/{id}");
    h.bob.patch(&path, json!({ "body": "mine" })).await.ok(403);
    h.bob.delete(&path).await.ok(403);
    let reply = json!({ "body": "at last", "thread_root_id": id });
    h.bob.post_message(&h.channel, reply).await.ok(201);
    h.ann.delete(&path).await.ok(204);
    let left = h.ann.get(&path).await.ok(200);
    assert_eq!((&left["deleted"], &left["body"]), (&json!(true), &json!("")));
    assert!(!left.to_string().contains("Update"), "{left}");
    let kept: i64 = sqlx::query_scalar("SELECT count(*) FROM game_posts")
        .fetch_one(&h.server.db)
        .await
        .unwrap();
    assert_eq!(kept, 0);
    let log = h.ann.get(&format!("/servers/{}/log?action=message_deleted", h.id)).await.ok(200);
    let entry = &log["entries"][0];
    assert_eq!(
        (&entry["details"]["is_game_news"], &entry["user_id"]),
        (&json!(true), &Value::Null)
    );
    h.next_round().await;
    assert_eq!(h.posts(&h.ann, &h.channel).await.len(), 1);
}

#[sqlx::test]
async fn a_post_is_nothing_that_a_person_wrote(db: PgPool) {
    let h = home(db).await;
    h.steam.say(GAME, &[update("1", "Rhubarb")]);
    h.choose(&h.channel, true).await;
    let id = text(&h.posts(&h.ann, &h.channel).await[0]["id"]);
    h.ann.put(&format!("/messages/{id}/pin"), Value::Null).await.ok(409);
    h.ann.put(&format!("/messages/{id}/quote"), Value::Null).await.ok(409);
    assert_eq!(h.posts(&h.ann, &h.channel).await[0]["quotable"], false);
    h.ann.put(&format!("/messages/{id}/decision"), json!({ "line": "Yes" })).await.ok(409);
    let task = json!({ "title": "Install it", "message_id": id });
    h.ann.post(&format!("/channels/{}/tasks", h.channel), task).await.ok(409);
    let report = json!({ "message_id": id, "reason": "other", "words": "Look" });
    h.ann.post(&format!("/servers/{}/reports", h.id), report).await.ok(409);
    for query in ["rhubarb", "news"] {
        let path = format!("/servers/{}/search", h.id);
        let found = h.bob.post(&path, json!({ "query": query })).await.ok(200);
        assert_eq!(found["messages"], json!([]), "{query}");
    }
}

#[sqlx::test]
async fn a_lockdown_keeps_people_from_choosing_but_not_steam_from_posting(db: PgPool) {
    let h = home(db).await;
    h.ann.give_role(&h.id, &h.bob, json!(["manage_server"])).await;
    let id = h.choose(&h.channel, true).await;
    let path = format!("/game-news/{id}");
    let lockdown = json!({ "minutes": 60, "read_only": true });
    h.ann.post(&format!("/servers/{}/lockdown", h.id), lockdown).await.ok(201);
    // What the game is called can be read in the channel.
    let refused = h.bob.post(&h.list(), choice(1, &h.channel, true)).await.ok(403);
    assert_eq!(refused["error"]["code"], "read_only");
    let refused = h.bob.patch(&path, json!({ "name": "Look here" })).await.ok(403);
    assert_eq!(refused["error"]["code"], "read_only");
    h.ann.patch(&path, json!({ "name": "The factory" })).await.ok(200);
    h.steam.say(GAME, &[update("1", "Update")]);
    h.next_round().await;
    assert_eq!(h.titles().await, ["Update"]);
    // Taking one off makes it quieter.
    h.bob.delete(&path).await.ok(204);
}

#[sqlx::test]
async fn news_waits_while_the_channel_is_closed(db: PgPool) {
    let h = home(db).await;
    let (incident, channel) = incidents::open(&h.ann, &h.id).await;
    h.choose(&channel, true).await;
    h.ann.post(&format!("/incidents/{incident}/end"), json!({})).await.ok(200);
    let refused = h.ann.post(&h.list(), choice(1, &channel, true)).await.ok(403);
    assert_eq!(refused["error"]["code"], "closed");
    h.steam.say(GAME, &[update("1", "Update")]);
    h.next_round().await;
    let count = "SELECT count(*) FROM game_posts";
    let posted: i64 = sqlx::query_scalar(count).fetch_one(&h.server.db).await.unwrap();
    assert_eq!(posted, 0);
    h.ann.post(&format!("/incidents/{incident}/open-again"), Value::Null).await.ok(200);
    h.next_round().await;
    let posted: i64 = sqlx::query_scalar(count).fetch_one(&h.server.db).await.unwrap();
    assert_eq!(posted, 1);
}

#[sqlx::test]
async fn news_goes_to_a_channel_for_forms_too(db: PgPool) {
    let h = home(db).await;
    let form =
        json!({ "name": "Bug", "fields": [{ "kind": "line", "name": "What", "required": true }] });
    h.ann.post(&format!("/channels/{}/forms", h.channel), form).await.ok(201);
    h.ann.patch(&format!("/channels/{}", h.channel), json!({ "form_only": true })).await.ok(204);
    h.bob.post_message(&h.channel, json!({ "body": "hi" })).await.ok(403);
    h.steam.say(GAME, &[update("1", "Update")]);
    h.choose(&h.channel, true).await;
    assert_eq!(h.titles().await, ["Update"]);
}

#[sqlx::test]
async fn phones_show_it_to_those_who_want_every_message(db: PgPool) {
    let h = home(db).await;
    let level = json!({ "level": "all" });
    let path = format!("/channels/{}/notifications", h.channel);
    h.bob.put(&path, level).await.ok(204);
    let mut phone = h.bob.quiet().await;
    let mut other = h.ann.quiet().await;
    assert_eq!(phone.next().await, json!({ "notices": [] }));
    assert_eq!(other.next().await, json!({ "notices": [] }));
    h.steam.say(GAME, &[update("1", "Update")]);
    h.choose(&h.channel, true).await;
    let told = phone.next().await;
    let notice = &told["notices"][0];
    assert_eq!(notice["author_name"], "Game news");
    assert_eq!(notice["game_news"]["title"], "Update");
    let heard = tokio::time::timeout(Duration::from_secs(5), other.next()).await;
    assert!(heard.is_err(), "{heard:?}");
}
