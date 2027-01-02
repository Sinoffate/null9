//! Shared costs, which only the people on a list may know of.

use std::collections::BTreeSet;

use reqwest::Method;
use serde_json::{Value, json};
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    common::{Client, Live, Reply, TestServer, text},
    deletion::holding,
    incidents,
    server_log::Log,
};

/// To look for where it must not be. Long enough to be in no id by chance.
const AMOUNT: i64 = 771_234_567;

struct Scene {
    server: TestServer,
    ann: Client,
    bob: Client,
    cat: Client,
    /// Sees the channel, and is on no list.
    dan: Client,
    id: String,
    channel: String,
    list: String,
}

impl Scene {
    /// A list that Ann started, and that Bob and then Cat joined.
    async fn start(db: PgPool) -> Self {
        let server = TestServer::start(db).await;
        let ann = server.admin("ann").await;
        let (id, channel) = ann.create_server().await;
        let bob = server.join(&ann, &id, "bob").await;
        let cat = server.join(&ann, &id, "cat").await;
        let dan = server.join(&ann, &id, "dan").await;
        let list = new_list(&ann, &channel, &[&bob, &cat]).await;
        for person in [&bob, &cat] {
            join(person, &list).await.ok(200);
        }
        Self { server, ann, bob, cat, dan, id, channel, list }
    }

    async fn show(&self) -> Value {
        show(&self.ann, &self.list).await
    }

    /// What each person gets from the others, by name.
    async fn balances(&self) -> Vec<(String, i64)> {
        balances(&self.show().await)
    }

    async fn add(&self, who: &Client, amount: i64, paid_by: &Client, shared: &[&Client]) -> Value {
        add(who, &self.list, cost("Pizza", amount, paid_by, shared)).await.ok(201)
    }
}

async fn new_list(who: &Client, channel: &str, people: &[&Client]) -> String {
    let people: Vec<_> = people.iter().map(|person| &person.id).collect();
    let body = json!({ "name": "Friday evenings", "currency": "EUR", "people": people });
    text(&who.post(&format!("/channels/{channel}/costs"), body).await.ok(201)["id"])
}

async fn join(who: &Client, list: &str) -> Reply {
    who.put(&format!("/costs/{list}/join"), Value::Null).await
}

async fn show(who: &Client, list: &str) -> Value {
    who.get(&format!("/costs/{list}")).await.ok(200)
}

async fn lists(who: &Client, channel: &str) -> Value {
    who.get(&format!("/channels/{channel}/costs")).await.ok(200)["lists"].clone()
}

async fn take_off(who: &Client, list: &str, person: &Client) -> Reply {
    who.delete(&format!("/costs/{list}/people/{}", person.id)).await
}

fn today() -> String {
    time::OffsetDateTime::now_utc().date().to_string()
}

fn cost(what: &str, amount: i64, paid_by: &Client, shared: &[&Client]) -> Value {
    let shared: Vec<_> = shared.iter().map(|person| json!({ "user_id": person.id })).collect();
    json!({ "what": what, "amount": amount, "paid_by": paid_by.id, "shared_by": shared,
        "day": today() })
}

async fn add(who: &Client, list: &str, body: Value) -> Reply {
    who.post(&format!("/costs/{list}/entries"), body).await
}

async fn entries(who: &Client, list: &str) -> Vec<Value> {
    let page = who.get(&format!("/costs/{list}/entries")).await.ok(200);
    page["entries"].as_array().unwrap().clone()
}

fn objection(list: &str, entry: &Value) -> String {
    format!("/costs/{list}/entries/{}/objection", text(&entry["id"]))
}

async fn pay(who: &Client, list: &str, from: &Client, to: &Client, amount: i64) -> Reply {
    let body = json!({ "from": from.id, "to": to.id, "amount": amount });
    who.post(&format!("/costs/{list}/payments"), body).await
}

/// Checks that the sums add up to 0, and that the transfers get everyone even.
fn balances(list: &Value) -> Vec<(String, i64)> {
    let people = list["people"].as_array().unwrap();
    let mut open: Vec<(String, i64)> =
        people.iter().map(|p| (text(&p["user_id"]), p["balance"].as_i64().unwrap())).collect();
    assert_eq!(open.iter().map(|(_, balance)| balance).sum::<i64>(), 0, "{list}");
    let found =
        people.iter().zip(&open).map(|(p, (_, balance))| (text(&p["name"]), *balance)).collect();
    for transfer in list["transfers"].as_array().unwrap() {
        for (key, sign) in [("from", 1), ("to", -1)] {
            let person = open.iter_mut().find(|(id, _)| *id == transfer[key]).unwrap();
            person.1 += sign * transfer["amount"].as_i64().unwrap();
        }
    }
    assert!(open.iter().all(|(_, balance)| *balance == 0), "{list}");
    found
}

/// What people who left owe each person.
fn carried(list: &Value) -> Vec<i64> {
    let people = list["people"].as_array().unwrap();
    people.iter().map(|p| p["from_people_who_left"].as_i64().unwrap()).collect()
}

fn named(people: [(&str, i64); 3]) -> Vec<(String, i64)> {
    people.map(|(name, balance)| (name.to_owned(), balance)).into()
}

async fn block(who: &Client, person: &Client) {
    who.put(&format!("/me/whispers/blocked/{}", person.id), Value::Null).await.ok(204);
}

/// Checks that the next thing that this app hears is about the name of the server.
async fn hears_nothing(live: &mut Live, s: &Scene, name: &str) {
    s.ann.patch(&format!("/servers/{}", s.id), json!({ "name": name })).await.ok(204);
    loop {
        let next = live.next_of_any().await;
        assert!(!next.to_string().contains("cost"), "{next}");
        if next["kind"] == "server_updated" {
            return;
        }
    }
}

#[sqlx::test]
async fn costs_add_up(db: PgPool) {
    let s = Scene::start(db).await;
    let details = s.dan.get(&format!("/servers/{}", s.id)).await.ok(200);
    assert_eq!(details["has_costs"], true);
    let list = s.show().await;
    assert_eq!((&list["name"], &list["currency"]), (&json!("Friday evenings"), &json!("EUR")));
    assert_eq!(list["run_by"], json!(s.ann.id));
    assert_eq!(balances(&list), named([("ann", 0), ("bob", 0), ("cat", 0)]));

    // What is left over goes to whoever paid.
    let pizza = s.add(&s.bob, 1000, &s.ann, &[&s.ann, &s.bob, &s.cat]).await;
    let parts: Vec<_> = pizza["shares"].as_array().unwrap().iter().map(|p| &p["amount"]).collect();
    assert_eq!(parts, [334, 333, 333]);
    assert_eq!((&pizza["written_by"], &pizza["was_changed"]), (&json!(s.bob.id), &json!(false)));
    assert_eq!((&pizza["day"], &pizza["repeats_on"]), (&json!(today()), &Value::Null));
    assert_eq!(s.balances().await, named([("ann", 666), ("bob", -333), ("cat", -333)]));
    // Typed parts, and someone who pays without a part.
    let mut typed = cost("Drinks", 500, &s.cat, &[&s.ann, &s.bob]);
    typed["shared_by"][0]["amount"] = json!(200);
    add(&s.cat, &s.list, typed.clone()).await.ok(400);
    typed["shared_by"][1]["amount"] = json!(299);
    add(&s.cat, &s.list, typed.clone()).await.ok(400);
    typed["shared_by"][1]["amount"] = json!(300);
    add(&s.cat, &s.list, typed).await.ok(201);
    assert_eq!(s.balances().await, named([("ann", 466), ("bob", -633), ("cat", 167)]));
    // Fewer cents than people.
    s.add(&s.ann, 1, &s.cat, &[&s.ann, &s.bob]).await;
    s.balances().await;

    for (key, wrong) in [
        ("amount", json!(0)),
        ("amount", json!(-5)),
        ("amount", json!(1.5)),
        ("amount", json!(1_000_000_001)),
        ("what", json!(" ")),
        ("what", json!("x".repeat(101))),
        ("day", json!("2001-01-01")),
        ("day", json!("soon")),
        ("shared_by", json!([])),
        ("shared_by", json!([{ "user_id": s.ann.id }, { "user_id": s.ann.id }])),
        ("shared_by", json!([{ "user_id": s.ann.id, "amount": i64::MAX }])),
    ] {
        let mut body = cost("Pizza", 100, &s.ann, &[&s.ann]);
        body[key] = wrong;
        add(&s.ann, &s.list, body).await.ok(400);
    }
    for currency in ["eur", "EURO", "", "€"] {
        let body = json!({ "name": "x", "currency": currency });
        s.ann.post(&format!("/channels/{}/costs", s.channel), body).await.ok(400);
    }
    let voice = s.ann.voice_channel(&s.id).await;
    let body = json!({ "name": "x", "currency": "EUR" });
    s.ann.post(&format!("/channels/{voice}/costs"), body).await.ok(409);
    let renamed = json!({ "name": "Saturdays" });
    let renamed = s.cat.patch(&format!("/costs/{}", s.list), renamed).await.ok(200);
    assert_eq!(renamed["name"], "Saturdays");
}

#[sqlx::test]
async fn what_someone_says_is_not_right_does_not_count(db: PgPool) {
    let s = Scene::start(db).await;
    let everyone = [&s.ann, &s.bob, &s.cat];
    let entry = s.add(&s.ann, 900, &s.ann, &everyone).await;
    let counts = named([("ann", 600), ("bob", -300), ("cat", -300)]);
    let even = named([("ann", 0), ("bob", 0), ("cat", 0)]);
    assert_eq!(s.balances().await, counts);

    let path = objection(&s.list, &entry);
    let said = s.bob.put(&path, json!({ "words": "I was not there" })).await.ok(200);
    let words = json!([{ "user_id": s.bob.id, "words": "I was not there" }]);
    assert_eq!(said["objections"], words);
    s.cat.put(&path, json!({})).await.ok(200);
    assert_eq!(s.balances().await, even);
    // Both have to take it back.
    s.bob.delete(&path).await.ok(200);
    assert_eq!(s.balances().await, even);
    s.cat.delete(&path).await.ok(200);
    assert_eq!(s.balances().await, counts);

    // Or it is changed, by whoever wrote it or paid.
    s.bob.put(&path, json!({})).await.ok(200);
    let path = format!("/costs/{}/entries/{}", s.list, text(&entry["id"]));
    let mut changed = cost("Pizza for two", 800, &s.ann, &[&s.ann, &s.cat]);
    changed["version"] = json!(1);
    s.cat.put(&path, changed.clone()).await.ok(403);
    s.cat.delete(&path).await.ok(403);
    let now = s.ann.put(&path, changed.clone()).await.ok(200);
    assert_eq!((&now["was_changed"], &now["objections"]), (&json!(true), &json!([])));
    assert_eq!(s.balances().await, named([("ann", 400), ("bob", 0), ("cat", -400)]));
    s.ann.put(&path, changed).await.ok(409);
    // Bob has no part in it any more.
    let path = objection(&s.list, &entry);
    s.bob.put(&path, json!({})).await.ok(403);

    // Someone who writes down what another person paid can change it, and so can that person.
    let entry = s.add(&s.bob, 300, &s.cat, &everyone).await;
    let path = format!("/costs/{}/entries/{}", s.list, text(&entry["id"]));
    s.ann.delete(&path).await.ok(403);
    s.cat.delete(&path).await.ok(204);
    s.bob.delete(&path).await.ok(404);
}

#[sqlx::test]
async fn nobody_is_on_a_list_without_their_own_yes(db: PgPool) {
    let s = Scene::start(db).await;
    let mut dans = s.dan.live(json!({})).await;
    dans.next_of("ready").await;
    let path = format!("/costs/{}/people/{}", s.list, s.dan.id);
    let asked = s.cat.put(&path, Value::Null).await.ok(200);
    assert_eq!(asked["people"][3]["joined"], false);
    let news = dans.next_of("cost_list_asked").await;
    assert_eq!(news["list_id"], json!(s.list));
    assert!(!news.to_string().contains("Friday"));
    s.add(&s.ann, AMOUNT, &s.ann, &[&s.ann, &s.bob]).await;

    // They see who asks and who is on it, and nothing else.
    let seen = lists(&s.dan, &s.channel).await;
    assert_eq!((&seen[0]["asked_by_name"], &seen[0]["currency"]), (&json!("cat"), &json!("EUR")));
    assert_eq!(seen[0]["people"].as_array().unwrap().len(), 3);
    assert!(!seen.to_string().contains(&AMOUNT.to_string()));
    s.dan.get(&format!("/costs/{}", s.list)).await.ok(404);
    s.dan.get(&format!("/costs/{}/entries", s.list)).await.ok(404);
    // Nor can anyone put something down for them, or say yes in their place.
    add(&s.ann, &s.list, cost("x", 100, &s.ann, &[&s.dan])).await.ok(409);
    add(&s.ann, &s.list, cost("x", 100, &s.dan, &[&s.ann])).await.ok(409);
    pay(&s.ann, &s.list, &s.dan, &s.ann, 5).await.ok(409);
    // What happens on it stays there.
    hears_nothing(&mut dans, &s, "One").await;

    // Only whoever asked or runs the list can take it back.
    take_off(&s.bob, &s.list, &s.dan).await.ok(403);
    take_off(&s.dan, &s.list, &s.dan).await.ok(204);
    assert_eq!(lists(&s.dan, &s.channel).await, json!([]));
    join(&s.dan, &s.list).await.ok(404);
    for who in [&s.cat, &s.ann] {
        s.cat.put(&path, Value::Null).await.ok(200);
        take_off(who, &s.list, &s.dan).await.ok(204);
        join(&s.dan, &s.list).await.ok(404);
    }
    s.cat.put(&path, Value::Null).await.ok(200);
    assert_eq!(join(&s.dan, &s.list).await.ok(200)["people"][3]["joined"], true);
    add(&s.ann, &s.list, cost("x", 100, &s.ann, &[&s.dan])).await.ok(201);

    // An ask goes with whoever asked.
    let eve = s.server.join(&s.ann, &s.id, "eve").await;
    s.cat.put(&format!("/costs/{}/people/{}", s.list, eve.id), Value::Null).await.ok(200);
    take_off(&s.cat, &s.list, &s.cat).await.ok(204);
    join(&eve, &s.list).await.ok(404);
    // Not for people who aren't here or can't see the channel.
    let other = s.server.admin("other").await;
    for person in [&other.id, &Uuid::new_v4().to_string()] {
        s.ann.put(&format!("/costs/{}/people/{person}", s.list), Value::Null).await.ok(409);
    }
}

/// Every request about one list, with a body that is fine.
fn requests(list: &str, entry: &str, payment: &str, me: &Client) -> Vec<(Method, String, Value)> {
    let mut changed = cost("x", 5, me, &[me]);
    changed["version"] = json!(1);
    let on = |rest: &str| format!("/costs/{list}{rest}");
    vec![
        (Method::GET, on(""), Value::Null),
        (Method::PATCH, on(""), json!({ "name": "x" })),
        (Method::DELETE, on(""), Value::Null),
        (Method::PUT, on("/join"), Value::Null),
        (Method::PUT, on(&format!("/people/{}", me.id)), Value::Null),
        (Method::DELETE, on(&format!("/people/{}", me.id)), Value::Null),
        (Method::DELETE, on(&format!("/people/{}", Uuid::new_v4())), Value::Null),
        (Method::POST, on("/let-go"), Value::Null),
        (Method::GET, on("/entries"), Value::Null),
        (Method::GET, on(&format!("/entries?before={entry}")), Value::Null),
        (Method::POST, on("/entries"), cost("x", 5, me, &[me])),
        (Method::PUT, on(&format!("/entries/{entry}")), changed),
        (Method::DELETE, on(&format!("/entries/{entry}")), Value::Null),
        (Method::PUT, on(&format!("/entries/{entry}/objection")), json!({})),
        (Method::DELETE, on(&format!("/entries/{entry}/objection")), Value::Null),
        (Method::GET, on("/payments"), Value::Null),
        (
            Method::POST,
            on("/payments"),
            json!({ "from": me.id, "to": Uuid::new_v4(), "amount": 5 }),
        ),
        (Method::DELETE, on(&format!("/payments/{payment}")), Value::Null),
        (Method::PUT, on(&format!("/payments/{payment}/received")), Value::Null),
    ]
}

/// Checks that every request answers exactly as for a list that doesn't exist.
async fn knows_nothing(who: &Client, list: &str, entry: &str, payment: &str) {
    let no = Uuid::new_v4().to_string();
    let there = requests(list, entry, payment, who);
    for (real, none) in there.into_iter().zip(requests(&no, &no, &no, who)) {
        let body = |body: Value| Some(body).filter(|body| !body.is_null());
        let what = format!("{} {}", real.0, real.1);
        let real = who.send(real.0, &real.1, body(real.2)).await;
        let none = who.send(none.0, &none.1, body(none.2)).await;
        assert_eq!((real.status, &real.body), (none.status, &none.body), "{what}");
        assert_eq!(real.status, 404, "{what}");
    }
}

#[sqlx::test]
async fn nobody_else_learns_that_there_is_a_list(db: PgPool) {
    let log = Log::start();
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    // Ann owns the server and is the host, and Dan has every permission.
    let dan = server.join(&ann, &id, "dan").await;
    ann.give_role(&id, &dan, json!(["administrator"])).await;
    let eve = server.admin("eve").await;
    let mut listening = Vec::new();
    for person in [&ann, &dan] {
        let mut live = person.live(json!({})).await;
        live.next_of("ready").await;
        listening.push(live);
    }
    let about = [
        format!("/servers/{id}"),
        format!("/servers/{id}/log"),
        format!("/servers/{id}/members"),
        format!("/servers/{id}/search?q=secretpizza"),
        format!("/channels/{channel}/messages"),
        format!("/channels/{channel}/costs"),
        "/me/notifications".to_owned(),
    ];
    let mut before = Vec::new();
    for person in [&ann, &dan] {
        for path in &about {
            before.push(person.get(path).await.body);
        }
    }
    let last_event = "SELECT last_event FROM servers";
    let seq: i64 = sqlx::query_scalar(last_event).fetch_one(&db).await.unwrap();

    let list = new_list(&bob, &channel, &[&cat]).await;
    join(&cat, &list).await.ok(200);
    let entry = cost("secretpizza", AMOUNT, &bob, &[&bob, &cat]);
    let entry = text(&add(&bob, &list, entry).await.ok(201)["id"]);
    let payment = text(&pay(&cat, &list, &cat, &bob, 5).await.ok(201)["id"]);
    for person in [&ann, &dan, &eve] {
        knows_nothing(person, &list, &entry, &payment).await;
    }
    assert_eq!(lists(&ann, &channel).await, json!([]));
    eve.get(&format!("/channels/{channel}/costs")).await.ok(404);
    // Nothing that they can look at is different, and no number has a gap.
    let mut after = Vec::new();
    for person in [&ann, &dan] {
        for path in &about {
            after.push(person.get(path).await.body);
        }
    }
    assert_eq!(before, after);
    assert_eq!(sqlx::query_scalar::<_, i64>(last_event).fetch_one(&db).await.unwrap(), seq);
    ann.patch(&format!("/servers/{id}"), json!({ "name": "New" })).await.ok(204);
    for live in &mut listening {
        loop {
            let next = live.next_of_any().await;
            assert!(!next.to_string().contains("cost"), "{next}");
            if next["kind"] == "server_updated" {
                assert_eq!(next["seq"], json!(seq + 1));
                break;
            }
        }
    }
    // Nor does the server's own log say more than that someone asked for something.
    log.line(&["/costs/{list}/payments"]).await;
    for private in ["secretpizza", &AMOUNT.to_string(), "Friday", &list, &entry, &payment, &bob.id]
    {
        assert!(!log.text().contains(private), "{private} is in the log");
    }
    // The ids of one list open nothing in another one. A new server, because of the limits.
    let server = TestServer::start(db.clone()).await;
    let (ann, bob) = (ann.on(&server), bob.on(&server));
    let own = new_list(&ann, &channel, &[]).await;
    let mut changed = cost("x", 5, &ann, &[&ann]);
    changed["version"] = json!(1);
    ann.put(&format!("/costs/{own}/entries/{entry}"), changed).await.ok(404);
    ann.delete(&format!("/costs/{own}/entries/{entry}")).await.ok(404);
    ann.get(&format!("/costs/{own}/entries?before={entry}")).await.ok(404);
    for method in [Method::PUT, Method::DELETE] {
        let path = format!("/costs/{own}/entries/{entry}/objection");
        ann.send(method, &path, Some(json!({}))).await.ok(404);
    }
    ann.put(&format!("/costs/{own}/payments/{payment}/received"), Value::Null).await.ok(404);
    ann.delete(&format!("/costs/{own}/payments/{payment}")).await.ok(404);
    assert_eq!(entries(&bob, &list).await.len(), 1);
}

#[sqlx::test]
async fn paid_back_counts_once_whoever_got_it_says_so(db: PgPool) {
    let s = Scene::start(db).await;
    s.add(&s.ann, 900, &s.ann, &[&s.ann, &s.bob, &s.cat]).await;
    let open = named([("ann", 600), ("bob", -300), ("cat", -300)]);
    let payment = pay(&s.bob, &s.list, &s.bob, &s.ann, 200).await.ok(201);
    assert_eq!(payment["received"], false);
    assert_eq!(s.balances().await, open);
    assert_eq!(s.show().await["waiting"], json!([payment]));
    let path = format!("/costs/{}/payments/{}", s.list, text(&payment["id"]));
    for other in [&s.bob, &s.cat] {
        other.put(&format!("{path}/received"), Value::Null).await.ok(403);
    }
    s.cat.delete(&path).await.ok(403);
    s.ann.put(&format!("{path}/received"), Value::Null).await.ok(200);
    let paid = named([("ann", 400), ("bob", -100), ("cat", -300)]);
    assert_eq!(s.balances().await, paid);
    assert_eq!(s.show().await["waiting"], json!([]));
    // Now it is Ann's word.
    s.bob.delete(&path).await.ok(403);
    s.ann.delete(&path).await.ok(204);
    assert_eq!(s.balances().await, open);

    // Whoever got it can also say so first, and whoever paid can take back what waits.
    pay(&s.ann, &s.list, &s.cat, &s.ann, 300).await.ok(201);
    assert_eq!(s.balances().await, named([("ann", 300), ("bob", -300), ("cat", 0)]));
    let waits = text(&pay(&s.bob, &s.list, &s.bob, &s.ann, 1).await.ok(201)["id"]);
    s.bob.delete(&format!("/costs/{}/payments/{waits}", s.list)).await.ok(204);
    // Nobody speaks for two others.
    pay(&s.bob, &s.list, &s.cat, &s.ann, 1).await.ok(400);
    pay(&s.bob, &s.list, &s.bob, &s.bob, 1).await.ok(400);
    pay(&s.bob, &s.list, &s.bob, &s.ann, 0).await.ok(400);
    let all = s.cat.get(&format!("/costs/{}/payments", s.list)).await.ok(200);
    assert_eq!(all["payments"].as_array().unwrap().len(), 1);
}

#[sqlx::test]
async fn sending_something_again_does_not_count_twice(db: PgPool) {
    let s = Scene::start(db).await;
    let mut body = cost("Pizza", 900, &s.ann, &[&s.ann, &s.bob, &s.cat]);
    body["nonce"] = json!(Uuid::new_v4());
    let first = add(&s.ann, &s.list, body.clone()).await.ok(201);
    assert_eq!(add(&s.ann, &s.list, body.clone()).await.ok(201), first);
    add(&s.bob, &s.list, body).await.ok(409);
    let path = format!("/costs/{}/payments", s.list);
    let body = json!({ "from": s.bob.id, "to": s.ann.id, "amount": 300, "nonce": Uuid::new_v4() });
    let first = s.ann.post(&path, body.clone()).await.ok(201);
    assert_eq!(s.ann.post(&path, body).await.ok(201), first);
    assert_eq!(s.balances().await, named([("ann", 300), ("bob", 0), ("cat", -300)]));
}

#[sqlx::test]
async fn someone_who_goes_leaves_only_a_sum(db: PgPool) {
    let s = Scene::start(db).await;
    let everyone = [&s.ann, &s.bob, &s.cat];
    s.add(&s.ann, 900, &s.ann, &everyone).await;
    s.add(&s.cat, 600, &s.cat, &everyone).await;
    s.add(&s.ann, 50, &s.ann, &[&s.cat]).await;
    pay(&s.bob, &s.list, &s.cat, &s.bob, 30).await.ok(201);
    pay(&s.cat, &s.list, &s.cat, &s.ann, 1).await.ok(201);
    let wrong = s.add(&s.ann, 999, &s.ann, &everyone).await;
    s.bob.put(&objection(&s.list, &wrong), json!({})).await.ok(200);
    assert_eq!(s.balances().await, named([("ann", 450), ("bob", -530), ("cat", 80)]));

    let mut cats = s.cat.live(json!({})).await;
    cats.next_of("ready").await;
    // Only Ann, who started it, can take Cat off.
    take_off(&s.bob, &s.list, &s.cat).await.ok(403);
    take_off(&s.ann, &s.list, &s.cat).await.ok(204);
    let list = s.show().await;
    assert_eq!(balances(&list), [("ann".to_owned(), 300), ("bob".to_owned(), -300)]);
    // 300 and 50 that Cat owed Ann, less 200. For Bob, less the 30 that he got.
    assert_eq!(carried(&list), [150, -230]);
    assert_eq!(list["waiting"], json!([]));
    let left = entries(&s.bob, &s.list).await;
    let amounts: Vec<_> = left.iter().map(|entry| &entry["amount"]).collect();
    assert_eq!(amounts, [666, 600], "the newest first, without Cat's parts");
    assert!(!json!([list, left]).to_string().contains(&s.cat.id));

    // Cat's app hears that something changed, and then sees nothing.
    assert_eq!(cats.next_of("costs_changed").await["list_id"], json!(s.list));
    let entry = text(&left[0]["id"]);
    knows_nothing(&s.cat, &s.list, &entry, &entry).await;
    assert_eq!(lists(&s.cat, &s.channel).await, json!([]));
    s.add(&s.ann, 100, &s.ann, &[&s.bob]).await;
    hears_nothing(&mut cats, &s, "One").await;
    // Also if they come back.
    s.ann.put(&format!("/costs/{}/people/{}", s.list, s.cat.id), Value::Null).await.ok(200);
    let list = join(&s.cat, &s.list).await.ok(200);
    assert_eq!(carried(&list), [150, -230, 0]);

    // Each of them can let their own sum go, also Bob, who owes it.
    let path = format!("/costs/{}/let-go", s.list);
    let before = balances(&show(&s.ann, &s.list).await);
    assert_eq!(carried(&s.ann.post(&path, Value::Null).await.ok(200)), [0, -230, 0]);
    let list = s.bob.post(&path, Value::Null).await.ok(200);
    assert_eq!(carried(&list), [0, 0, 0]);
    assert_eq!(balances(&list), before, "nobody else's sum changed");

    // The list then belongs to whoever joined first.
    s.bob.delete(&format!("/costs/{}", s.list)).await.ok(403);
    take_off(&s.ann, &s.list, &s.ann).await.ok(204);
    assert_eq!(show(&s.bob, &s.list).await["run_by"], json!(s.bob.id));
    s.cat.delete(&format!("/costs/{}", s.list)).await.ok(403);
    s.bob.delete(&format!("/costs/{}", s.list)).await.ok(204);
    s.cat.get(&format!("/costs/{}", s.list)).await.ok(404);

    // One that nobody is on any more is gone, with whoever was only asked.
    let list = new_list(&s.ann, &s.channel, &[&s.bob]).await;
    take_off(&s.ann, &list, &s.ann).await.ok(204);
    assert_eq!(lists(&s.bob, &s.channel).await, json!([]));
    let left: i64 =
        sqlx::query_scalar("SELECT (SELECT count(*) FROM cost_lists) + count(*) FROM cost_people")
            .fetch_one(&s.server.db)
            .await
            .unwrap();
    assert_eq!(left, 0);
}

/// Otherwise someone could write down what they like for another person and go, and that person
/// could neither say that it is not right nor get rid of it.
#[sqlx::test]
async fn nobody_is_stuck_with_a_debt_from_someone_who_went(db: PgPool) {
    let s = Scene::start(db).await;
    s.add(&s.cat, AMOUNT, &s.cat, &[&s.bob]).await;
    take_off(&s.cat, &s.list, &s.cat).await.ok(204);
    assert_eq!(carried(&s.show().await), [0, -AMOUNT]);
    assert_eq!(entries(&s.bob, &s.list).await, Vec::<Value>::new());

    let path = format!("/costs/{}/let-go", s.list);
    // Nobody can do it for Bob.
    assert_eq!(carried(&s.ann.post(&path, Value::Null).await.ok(200)), [0, -AMOUNT]);
    let list = s.bob.post(&path, Value::Null).await.ok(200);
    assert_eq!(carried(&list), [0, 0]);
    assert_eq!(balances(&list), [("ann".to_owned(), 0), ("bob".to_owned(), 0)]);
}

#[sqlx::test]
async fn a_deleted_account_leaves_only_amounts(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let zan = s.server.join(&s.ann, &s.id, "zanzibar").await;
    zan.patch("/me", json!({ "display_name": "Zanzibar" })).await.ok(200);
    s.ann.put(&format!("/costs/{}/people/{}", s.list, zan.id), Value::Null).await.ok(200);
    join(&zan, &s.list).await.ok(200);
    zan.patch(&format!("/costs/{}", s.list), json!({ "name": "With Zanzibar" })).await.ok(200);
    let four = [&s.ann, &s.bob, &s.cat, &zan];
    s.add(&s.ann, 1000, &s.ann, &four).await;
    s.add(&zan, 402, &zan, &four).await;
    let written = cost("zanzibar wrote it", 300, &s.bob, &[&s.ann, &s.bob]);
    let written = add(&zan, &s.list, written).await.ok(201);
    let other = s.add(&s.bob, 800, &s.bob, &four).await;
    s.cat.put(&objection(&s.list, &other), json!({})).await.ok(200);
    let why = json!({ "words": "zanzibar was not there" });
    zan.put(&objection(&s.list, &other), why).await.ok(200);
    pay(&zan, &s.list, &zan, &s.ann, 7).await.ok(201);
    pay(&zan, &s.list, &s.bob, &zan, 9).await.ok(201);
    let total = |list: &Value| -> Vec<i64> {
        let sums = balances(list).into_iter().zip(carried(list));
        sums.take(3).map(|((_, balance), carried)| balance + carried).collect()
    };
    let before = total(&s.show().await);

    let body = json!({ "password": crate::common::PASSWORD });
    zan.post("/me/delete", body).await.ok(204);
    crate::deletion::wait_until_gone(&db).await;
    assert_eq!(holding(&db, &["zanzibar", zan.id.as_str()]).await, BTreeSet::new());
    let list = s.show().await;
    assert_eq!(total(&list), before, "nobody else's sum changed");
    assert_eq!(list["name"], "");
    let left = entries(&s.ann, &s.list).await;
    let left: Vec<_> = left.iter().map(|e| (&e["what"], &e["amount"], &e["written_by"])).collect();
    let (ann, bob) = (json!(s.ann.id), json!(s.bob.id));
    let (pizza, empty, null) = (json!("Pizza"), json!(""), Value::Null);
    let expected = [
        (&pizza, &json!(600), &bob),
        (&empty, &written["amount"], &null),
        (&pizza, &json!(750), &ann),
    ];
    assert_eq!(left, expected);
}

#[sqlx::test]
async fn leaving_or_losing_the_place_of_a_list(db: PgPool) {
    let s = Scene::start(db).await;
    s.add(&s.ann, 900, &s.ann, &[&s.ann, &s.bob, &s.cat]).await;
    // Someone who can't see the channel any more sees nothing of it either, and can still go.
    let own = format!("/channels/{}/overrides/members/{}", s.channel, s.cat.id);
    s.ann.put(&own, json!({ "deny": ["view_channel"] })).await.ok(204);
    s.cat.get(&format!("/costs/{}", s.list)).await.ok(404);
    let mut cats = s.cat.live(json!({})).await;
    cats.next_of("ready").await;
    s.add(&s.ann, 100, &s.ann, &[&s.bob]).await;
    hears_nothing(&mut cats, &s, "One").await;
    assert_eq!(s.show().await["people"][2]["balance"], -300);
    take_off(&s.cat, &s.list, &s.cat).await.ok(204);
    assert_eq!(carried(&s.show().await), [300, 0]);

    // A kick and a ban do the same.
    s.ann.put(&format!("/servers/{}/bans/{}", s.id, s.bob.id), json!({})).await.ok(204);
    assert_eq!(carried(&s.show().await), [700]);
    new_list(&s.ann, &s.channel, &[&s.dan]).await;
    s.dan.delete(&format!("/servers/{}/members/{}", s.id, s.dan.id)).await.ok(204);
    s.dan.post("/invites/accept", json!({ "code": s.ann.invite(&s.id).await })).await.ok(200);
    assert_eq!(lists(&s.dan, &s.channel).await, json!([]));

    // A list goes with its channel, and with the server.
    s.ann.delete(&format!("/channels/{}", s.channel)).await.ok(204);
    s.ann.get(&format!("/costs/{}", s.list)).await.ok(404);
    let (other, channel) = s.ann.create_server().await;
    let list = new_list(&s.ann, &channel, &[]).await;
    add(&s.ann, &list, cost("x", 5, &s.ann, &[&s.ann])).await.ok(201);
    s.ann.delete_server(&other).await.ok(204);
    s.ann.get(&format!("/costs/{list}")).await.ok(404);
}

#[sqlx::test]
async fn a_cost_can_come_every_month(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    let everyone = [&s.ann, &s.bob, &s.cat];
    let mut body = cost("Game server", 1200, &s.ann, &everyone);
    body["monthly"] = json!(true);
    let rent = add(&s.ann, &s.list, body.clone()).await.ok(201);
    assert!(text(&rent["repeats_on"]) > today());
    let mut wrong = body.clone();
    wrong["what"] = json!("Wrong");
    let wrong = add(&s.ann, &s.list, wrong).await.ok(201);
    s.bob.put(&objection(&s.list, &wrong), json!({})).await.ok(200);

    // As if the server had been off for the last months.
    let long_ago = "UPDATE cost_entries SET day = (now() AT TIME ZONE 'UTC')::date - 70,
             repeats_on = (now() AT TIME ZONE 'UTC')::date - 40,
             repeat_day = extract(day FROM (now() AT TIME ZONE 'UTC')::date - 40)";
    sqlx::query(long_ago).execute(&db).await.unwrap();
    let again = TestServer::start(db.clone()).await;
    let ann = s.ann.on(&again);
    let mut all = Vec::new();
    for _ in 0..100 {
        all = entries(&ann, &s.list).await;
        if all.len() == 4 {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    // Two months came, and only the newest one goes on. What is not right waits.
    assert_eq!(all.len(), 4);
    let repeats: Vec<bool> = all
        .iter()
        .filter(|entry| entry["what"] == "Game server")
        .map(|entry| !entry["repeats_on"].is_null())
        .collect();
    assert_eq!(repeats, [true, false, false]);
    assert!(text(&all[0]["repeats_on"]) > today());
    assert_eq!(balances(&show(&ann, &s.list).await)[0].1, 3 * 800);

    // Changing it keeps the day, and it can be stopped.
    let path = format!("/costs/{}/entries/{}", s.list, text(&all[0]["id"]));
    body["version"] = json!(1);
    body["day"] = all[0]["day"].clone();
    body["amount"] = json!(900);
    let changed = ann.put(&path, body.clone()).await.ok(200);
    assert_eq!(changed["repeats_on"], all[0]["repeats_on"]);
    body["version"] = json!(2);
    body["monthly"] = json!(false);
    assert_eq!(ann.put(&path, body.clone()).await.ok(200)["repeats_on"], Value::Null);
    // It ends when someone goes, because nobody agreed to a larger part.
    body["version"] = json!(3);
    body["monthly"] = json!(true);
    assert!(ann.put(&path, body).await.ok(200)["repeats_on"].is_string());
    take_off(&ann, &s.list, &s.cat).await.ok(204);
    assert!(entries(&ann, &s.list).await.iter().all(|entry| entry["repeats_on"].is_null()));
}

#[sqlx::test]
async fn someone_who_blocked_the_other_hears_of_no_list(db: PgPool) {
    let s = Scene::start(db).await;
    block(&s.dan, &s.ann).await;
    let mut dans = s.dan.live(json!({})).await;
    dans.next_of("ready").await;
    let list = new_list(&s.ann, &s.channel, &[&s.dan]).await;
    // Ann can't tell.
    assert_eq!(show(&s.ann, &list).await["people"][1]["joined"], false);
    assert_eq!(lists(&s.dan, &s.channel).await, json!([]));
    take_off(&s.ann, &list, &s.dan).await.ok(204);
    hears_nothing(&mut dans, &s, "One").await;
    // Also if the block comes later.
    s.bob.put(&format!("/costs/{}/people/{}", s.list, s.dan.id), Value::Null).await.ok(200);
    assert_eq!(lists(&s.dan, &s.channel).await.as_array().unwrap().len(), 1);
    block(&s.dan, &s.bob).await;
    assert_eq!(lists(&s.dan, &s.channel).await, json!([]));
}

#[sqlx::test]
async fn a_phone_is_told_of_an_ask_without_an_amount(db: PgPool) {
    let s = Scene::start(db).await;
    s.add(&s.ann, AMOUNT, &s.ann, &[&s.ann, &s.bob]).await;
    let mut phone = s.dan.quiet().await;
    assert_eq!(phone.next().await.get("costs"), None);
    s.bob.put(&format!("/costs/{}/people/{}", s.list, s.dan.id), Value::Null).await.ok(200);
    let told = phone.next().await;
    let notice = &told["costs"][0];
    assert_eq!((&notice["list_id"], &notice["name"]), (&json!(s.list), &json!("Friday evenings")));
    assert_eq!(
        (&notice["asked_by_name"], &notice["channel_id"]),
        (&json!("bob"), &json!(s.channel))
    );
    assert!(!told.to_string().contains(&AMOUNT.to_string()));
    join(&s.dan, &s.list).await.ok(200);
    assert_eq!(phone.next().await.get("costs"), None);
}

#[sqlx::test]
async fn whoever_may_only_read_can_still_disagree_and_go(db: PgPool) {
    let s = Scene::start(db).await;
    let entry = s.add(&s.ann, 900, &s.ann, &[&s.ann, &s.bob, &s.cat]).await;
    let own = format!("/channels/{}/overrides/members/{}", s.channel, s.bob.id);
    s.ann.put(&own, json!({ "deny": ["send_messages"] })).await.ok(204);
    add(&s.bob, &s.list, cost("x", 5, &s.bob, &[&s.ann])).await.ok(403);
    s.bob.patch(&format!("/costs/{}", s.list), json!({ "name": "x" })).await.ok(403);
    let ask = format!("/costs/{}/people/{}", s.list, s.dan.id);
    s.bob.put(&ask, Value::Null).await.ok(403);
    let path = objection(&s.list, &entry);
    s.bob.put(&path, json!({ "words": "no" })).await.ok(403);
    s.bob.put(&path, json!({})).await.ok(200);
    s.bob.delete(&path).await.ok(200);
    pay(&s.bob, &s.list, &s.bob, &s.ann, 300).await.ok(201);
    take_off(&s.bob, &s.list, &s.bob).await.ok(204);
}

#[sqlx::test]
async fn a_list_has_15_people_at_most(db: PgPool) {
    let s = Scene::start(db.clone()).await;
    for number in 0..12 {
        let person = s.server.admin(&format!("person{number}")).await;
        sqlx::query(
            "WITH event AS (
                 UPDATE servers SET last_event = last_event + 1 WHERE id = $1 RETURNING last_event),
             told AS (
                 INSERT INTO events (server_id, seq, kind) SELECT $1, last_event, 'x' FROM event)
             INSERT INTO members (server_id, user_id, joined_seq) VALUES ($1, $2, 0)",
        )
        .bind(s.id.parse::<Uuid>().unwrap())
        .bind(person.id.parse::<Uuid>().unwrap())
        .execute(&db)
        .await
        .unwrap();
        let ask = format!("/costs/{}/people/{}", s.list, person.id);
        s.ann.put(&ask, Value::Null).await.ok(200);
        // Again is fine.
        if number == 11 {
            s.ann.put(&ask, Value::Null).await.ok(200);
        }
    }
    let ask = format!("/costs/{}/people/{}", s.list, s.dan.id);
    s.ann.put(&ask, Value::Null).await.ok(409);
}

/// The channel of something that broke closes once it is over. People can still settle a list
/// there, and write nothing.
#[sqlx::test]
async fn a_list_in_a_closed_channel_can_be_settled(db: PgPool) {
    let s = Scene::start(db).await;
    let (incident, channel) = incidents::open(&s.ann, &s.id).await;
    let own = format!("/channels/{channel}/overrides/members/{}", s.bob.id);
    s.ann.put(&own, json!({ "allow": ["view_channel", "send_messages"] })).await.ok(204);
    let list = new_list(&s.ann, &channel, &[&s.bob]).await;
    join(&s.bob, &list).await.ok(200);
    let body = cost("Pizza", 900, &s.ann, &[&s.ann, &s.bob]);
    let entry = add(&s.ann, &list, body.clone()).await.ok(201);
    s.ann.post(&format!("/incidents/{incident}/end"), json!({})).await.ok(200);

    let path = objection(&list, &entry);
    for refused in [
        add(&s.ann, &list, body).await,
        s.bob.put(&path, json!({ "words": "no" })).await,
        s.ann.patch(&format!("/costs/{list}"), json!({ "name": "x" })).await,
    ] {
        assert_eq!(refused.ok(403)["error"]["code"], "closed");
    }
    s.bob.put(&path, json!({})).await.ok(200);
    s.bob.delete(&path).await.ok(200);
    pay(&s.ann, &list, &s.bob, &s.ann, 450).await.ok(201);
    assert!(balances(&show(&s.bob, &list).await).iter().all(|(_, balance)| *balance == 0));
    take_off(&s.bob, &list, &s.bob).await.ok(204);
    s.ann.delete(&format!("/costs/{list}")).await.ok(204);
}

/// Many steps that nobody thought of, each checked by `balances`.
#[sqlx::test]
async fn sums_stay_right_whatever_people_do(db: PgPool) {
    let s = Scene::start(db).await;
    s.ann.put(&format!("/costs/{}/people/{}", s.list, s.dan.id), Value::Null).await.ok(200);
    join(&s.dan, &s.list).await.ok(200);
    let mut everyone = [&s.ann, &s.bob, &s.cat, &s.dan].map(Client::clone).to_vec();
    // Always the same steps, so that a failure comes again.
    let mut state = 2027_u64;
    let mut roll = |below: usize| {
        state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963);
        (state >> 33) as usize % below
    };
    while everyone.len() > 1 {
        // A server that just started, because this does more in a second than people may.
        let server = TestServer::start(s.server.db.clone()).await;
        let people: Vec<_> = everyone.iter().map(|person| person.on(&server)).collect();
        let people: Vec<&Client> = people.iter().collect();
        for _ in 0..8 {
            let (one, other) = (people[roll(people.len())], people[roll(people.len())]);
            let sharing: Vec<_> = people.iter().copied().filter(|_| roll(3) > 0).collect();
            let sharing = if sharing.is_empty() { vec![other] } else { sharing };
            let entry = s.add(one, 1 + roll(5000) as i64, other, &sharing).await;
            if roll(3) == 0 {
                other.put(&objection(&s.list, &entry), json!({})).await.ok(200);
            }
            if one.id != other.id {
                pay(one, &s.list, one, other, 1 + roll(900) as i64).await.ok(201);
                pay(other, &s.list, one, other, 1 + roll(900) as i64).await.ok(201);
            }
            s.balances_of(people[0]).await;
        }
        let server = TestServer::start(s.server.db.clone()).await;
        let mut people: Vec<_> = everyone.iter().map(|person| person.on(&server)).collect();
        let place = roll(people.len());
        everyone.remove(place);
        let gone = &people.remove(place);
        // What they said is not right would count once they are gone.
        for entry in entries(gone, &s.list).await {
            gone.delete(&objection(&s.list, &entry)).await.ok(200);
        }
        let before = s.balances_of(&people[0]).await;
        take_off(gone, &s.list, gone).await.ok(204);
        let after = s.balances_of(&people[0]).await;
        let without: Vec<_> = before.into_iter().filter(|(id, _)| *id != gone.id).collect();
        assert_eq!(after, without);
    }
}

impl Scene {
    /// Everyone's whole sum, with what people who left owe them.
    async fn balances_of(&self, who: &Client) -> Vec<(String, i64)> {
        let list = show(who, &self.list).await;
        balances(&list);
        let people = list["people"].as_array().unwrap();
        let sum = |p: &Value| {
            p["balance"].as_i64().unwrap() + p["from_people_who_left"].as_i64().unwrap()
        };
        people.iter().map(|p| (text(&p["user_id"]), sum(p))).collect()
    }
}
