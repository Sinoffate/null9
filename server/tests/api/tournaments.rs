use serde_json::{Value, json};
use sqlx::PgPool;

use crate::common::{Client, Live, PASSWORD, Reply, TestServer, text};

fn alone(person: &Client) -> Value {
    json!({ "user_ids": [person.id] })
}

fn guests(count: usize) -> Value {
    (0..count).map(|n| json!({ "name": format!("Guest {n}") })).collect()
}

async fn make(maker: &Client, channel: &str, kind: &str, entrants: Value) -> Value {
    let body = json!({ "title": "Cup", "kind": kind, "entrants": entrants });
    maker.post(&format!("/channels/{channel}/tournaments"), body).await.ok(201)
}

/// Lets the players enter results too.
async fn make_open(maker: &Client, channel: &str, kind: &str, entrants: Value) -> String {
    let id = text(&make(maker, channel, kind, entrants).await["id"]);
    let open = json!({ "players_report": true });
    maker.patch(&format!("/tournaments/{id}"), open).await.ok(200);
    id
}

async fn show(person: &Client, id: &str) -> Value {
    person.get(&format!("/tournaments/{id}")).await.ok(200)
}

async fn put(person: &Client, id: &str, number: usize, version: &Value, result: Value) -> Reply {
    let body = json!({ "version": version, "result": result });
    person.put(&format!("/tournaments/{id}/matches/{number}"), body).await
}

/// Enters a result for the match as it is now.
async fn enter(person: &Client, id: &str, number: usize, winner: Value) -> Reply {
    let version = show(person, id).await["matches"][number]["version"].clone();
    put(person, id, number, &version, json!({ "winner": winner, "scores": null })).await
}

/// Who is on each side of a match.
fn sides(tournament: &Value, number: usize) -> [Value; 2] {
    let sides = &tournament["matches"][number]["sides"];
    [sides[0]["entrant"].clone(), sides[1]["entrant"].clone()]
}

/// The numbers of the matches that can be played now.
fn next(tournament: &Value) -> Vec<usize> {
    let matches = tournament["matches"].as_array().unwrap();
    (0..matches.len()).filter(|n| matches[*n]["is_next"] == true).collect()
}

async fn connect(person: &Client) -> Live {
    let mut live = person.live(json!({})).await;
    live.next_of("ready").await;
    live
}

async fn set_up(server: &TestServer) -> (Client, Client, Client, String, String) {
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cy = server.join(&ann, &id, "cy").await;
    (ann, bob, cy, id, channel)
}

#[sqlx::test]
async fn a_knockout_is_played_to_the_end(db: PgPool) {
    let server = TestServer::start(db).await;
    let (ann, bob, cy, server_id, channel) = set_up(&server).await;
    assert_eq!(ann.get(&format!("/servers/{server_id}")).await.ok(200)["has_tournaments"], true);
    let team = json!({ "name": "Reds", "user_ids": [bob.id, cy.id] });
    let entrants = json!([alone(&ann), team, { "name": "A guest" }]);
    let made = make(&ann, &channel, "knockout", entrants).await;
    let id = text(&made["id"]);
    assert_eq!(made, show(&bob, &id).await);
    assert_eq!((&made["title"], &made["kind"]), (&json!("Cup"), &json!("knockout")));
    assert_eq!((&made["made_by"], &made["channel_id"]), (&json!(ann.id), &json!(channel)));
    assert_eq!(made["players_report"], false);
    let mut players = [bob.id.clone(), cy.id.clone()];
    players.sort();
    assert_eq!(
        made["entrants"],
        json!([
            { "name": null, "user_ids": [ann.id] },
            { "name": "Reds", "user_ids": players },
            { "name": "A guest", "user_ids": [] },
        ])
    );
    let first = json!({
        "number": 0, "round": 0, "place": 1, "version": 0, "is_next": true, "result": null,
        "sides": [{ "entrant": 1, "winner_of": null }, { "entrant": 2, "winner_of": null }],
    });
    let last = json!({
        "number": 1, "round": 1, "place": 0, "version": 0, "is_next": false, "result": null,
        "sides": [{ "entrant": 0, "winner_of": null }, { "entrant": null, "winner_of": 0 }],
    });
    // The brackets put the first match in the lower half.
    assert_eq!(made["matches"], json!([first, last]));

    let won = json!({ "winner": 2, "scores": [1, 3] });
    let after = put(&ann, &id, 0, &json!(0), won.clone()).await.ok(200);
    assert_eq!(after["matches"][0]["result"], won);
    assert_eq!(sides(&after, 1), [json!(0), json!(2)]);
    assert_eq!(next(&after), [1]);
    let list = async || bob.get(&format!("/channels/{channel}/tournaments")).await.ok(200);
    assert_eq!(list().await["tournaments"][0]["is_over"], false);
    let done = enter(&ann, &id, 1, json!(0)).await.ok(200);
    assert_eq!(next(&done), [0usize; 0]);
    make(&ann, &channel, "everyone", guests(2)).await;
    let all = list().await;
    let all = all["tournaments"].as_array().unwrap();
    assert_eq!((&all[0]["kind"], &all[0]["entrants"]), (&json!("everyone"), &json!(2)));
    assert_eq!((&all[1]["id"], &all[1]["entrants"]), (&json!(id), &json!(3)));
    assert_eq!((&all[0]["is_over"], &all[1]["is_over"]), (&json!(false), &json!(true)));
}

#[sqlx::test]
async fn the_largest_ones_fit(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (_, channel) = ann.create_server().await;
    for (kind, count) in [("knockout", 31), ("everyone", 496)] {
        let id = text(&make(&ann, &channel, kind, guests(32)).await["id"]);
        let last = enter(&ann, &id, 0, json!(0)).await.ok(200);
        assert_eq!(last["matches"].as_array().unwrap().len(), count);
    }
}

#[sqlx::test]
async fn a_result_can_be_corrected_until_the_next_match_has_one(db: PgPool) {
    let server = TestServer::start(db).await;
    let (ann, _, _, _, channel) = set_up(&server).await;
    let id = text(&make(&ann, &channel, "knockout", guests(4)).await["id"]);
    enter(&ann, &id, 0, json!(0)).await.ok(200);
    enter(&ann, &id, 1, json!(1)).await.ok(200);
    let old = show(&ann, &id).await["matches"][2]["version"].clone();
    let fixed = enter(&ann, &id, 0, json!(3)).await.ok(200);
    assert_eq!(sides(&fixed, 2), [json!(3), json!(1)]);
    // Someone who still saw the wrong opponent can't enter a result for that.
    let win = json!({ "winner": 1, "scores": null });
    put(&ann, &id, 2, &old, win).await.ok(409);
    // It can be taken back altogether.
    let version = &fixed["matches"][0]["version"];
    let open = put(&ann, &id, 0, version, Value::Null).await.ok(200);
    assert_eq!(sides(&open, 2), [Value::Null, json!(1)]);
    enter(&ann, &id, 2, json!(1)).await.ok(409);
    enter(&ann, &id, 0, json!(0)).await.ok(200);

    enter(&ann, &id, 2, json!(0)).await.ok(200);
    enter(&ann, &id, 0, json!(3)).await.ok(409);
    // The last match has none after it. Taking its result back frees the one before.
    enter(&ann, &id, 2, json!(1)).await.ok(200);
    let version = show(&ann, &id).await["matches"][2]["version"].clone();
    put(&ann, &id, 2, &version, Value::Null).await.ok(200);
    enter(&ann, &id, 0, json!(3)).await.ok(200);
}

#[sqlx::test]
async fn two_results_at_the_same_moment_count_once(db: PgPool) {
    let server = TestServer::start(db).await;
    let (ann, bob, cy, _, channel) = set_up(&server).await;
    let entrants = json!([alone(&bob), alone(&cy)]);
    for (theirs, statuses) in [(1, [200, 409]), (0, [200, 200])] {
        let id = make_open(&ann, &channel, "knockout", entrants.clone()).await;
        let mine = json!({ "winner": 0, "scores": null });
        let theirs = json!({ "winner": theirs, "scores": null });
        let zero = json!(0);
        let (a, b) = tokio::join!(put(&bob, &id, 0, &zero, mine), put(&cy, &id, 0, &zero, theirs));
        let mut got = [a.status, b.status];
        got.sort();
        assert_eq!(got, statuses);
        let kept = if a.status == 200 { a.body } else { b.body };
        let now = show(&ann, &id).await;
        assert_eq!(now["matches"], kept["matches"]);
        assert_eq!(now["matches"][0]["version"], 1);
    }
}

#[sqlx::test]
async fn a_table_allows_draws_and_corrections(db: PgPool) {
    let server = TestServer::start(db).await;
    let (ann, _, _, _, channel) = set_up(&server).await;
    let made = make(&ann, &channel, "everyone", guests(4)).await;
    let id = text(&made["id"]);
    // Nobody is asked to play two matches at once.
    assert_eq!(next(&made), [0, 1]);
    let draw = json!({ "winner": null, "scores": [2, 2] });
    let after = put(&ann, &id, 0, &json!(0), draw.clone()).await.ok(200);
    assert_eq!(after["matches"][0]["result"], draw);
    assert_eq!(next(&after), [1]);
    for number in 1..6 {
        enter(&ann, &id, number, Value::Null).await.ok(200);
    }
    let winner = sides(&made, 0)[1].clone();
    enter(&ann, &id, 0, winner).await.ok(200);
}

#[sqlx::test]
async fn results_that_make_no_sense_are_refused(db: PgPool) {
    let server = TestServer::start(db).await;
    let (ann, _, _, _, channel) = set_up(&server).await;
    let id = text(&make(&ann, &channel, "knockout", guests(3)).await["id"]);
    let zero = json!(0);
    for bad in [
        json!({ "winner": 0, "scores": null }),
        json!({ "winner": null, "scores": null }),
        json!({ "winner": 1, "scores": [-1, 0] }),
        json!({ "winner": 1, "scores": [1_000_001, 0] }),
        json!({ "winner": 1, "scores": [1] }),
        json!({ "scores": [1, 0] }),
    ] {
        assert_eq!(put(&ann, &id, 0, &zero, bad.clone()).await.status, 400, "{bad}");
    }
    let path = format!("/tournaments/{id}/matches/0");
    ann.put(&path, json!({ "version": 0 })).await.ok(400);
    let win = json!({ "winner": 1, "scores": null });
    put(&ann, &id, 2, &zero, win.clone()).await.ok(404);
    put(&ann, &id, 1, &zero, win).await.ok(409);
    assert_eq!(show(&ann, &id).await["matches"][0]["version"], 0);
}

#[sqlx::test]
async fn tournaments_that_make_no_sense_are_refused(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let (ann, bob, _, _, channel) = set_up(&server).await;
    let stranger = server.admin("eve").await;
    let path = format!("/channels/{channel}/tournaments");
    let good = json!({ "title": "Cup", "kind": "knockout", "entrants": guests(2) });
    let mut bad = Vec::new();
    for entrants in [
        guests(1),
        guests(33),
        json!([{ "name": " " }, { "name": "a" }]),
        json!([{ "name": "x".repeat(41) }, { "name": "a" }]),
        // Nobody could tell who that is.
        json!([{}, { "name": "a" }]),
        json!([{ "user_ids": [ann.id, bob.id] }, { "name": "a" }]),
        // Nobody plays against themselves.
        json!([alone(&bob), { "name": "a", "user_ids": [ann.id, bob.id] }]),
        json!([{ "name": "b", "user_ids": [bob.id, bob.id] }, { "name": "a" }]),
        json!([alone(&stranger), alone(&bob)]),
        json!([{ "name": "b", "user_ids": vec![uuid::Uuid::nil(); 21] }, { "name": "a" }]),
    ] {
        let mut body = good.clone();
        body["entrants"] = entrants;
        bad.push(body);
    }
    for (field, value) in
        [("title", json!("")), ("title", json!("x".repeat(101))), ("kind", json!("x"))]
    {
        let mut body = good.clone();
        body[field] = value;
        bad.push(body);
    }
    for body in bad {
        assert_eq!(ann.post(&path, body.clone()).await.status, 400, "{body}");
    }

    sqlx::query(
        "INSERT INTO tournaments (id, channel_id, title, kind, made_by)
         SELECT gen_random_uuid(), $1::uuid, 't', 'knockout', $2::uuid FROM generate_series(1, 50)",
    )
    .bind(&channel)
    .bind(&ann.id)
    .execute(&db)
    .await
    .unwrap();
    ann.post(&path, good).await.ok(409);
}

#[sqlx::test]
async fn only_those_who_may_can_change_a_tournament(db: PgPool) {
    let server = TestServer::start(db).await;
    let (ann, bob, cy, server_id, channel) = set_up(&server).await;
    let dan = server.join(&ann, &server_id, "dan").await;
    let entrants = json!([alone(&ann), alone(&cy), { "name": "A guest" }]);
    let id = text(&make(&bob, &channel, "knockout", entrants).await["id"]);
    let path = format!("/tournaments/{id}");

    // Players enter nothing until they are allowed to.
    enter(&cy, &id, 0, json!(1)).await.ok(403);
    let open = json!({ "players_report": true });
    cy.patch(&path, open.clone()).await.ok(403);
    assert_eq!(bob.patch(&path, open).await.ok(200)["players_report"], true);
    enter(&dan, &id, 0, json!(1)).await.ok(403);
    enter(&cy, &id, 0, json!(1)).await.ok(200);
    // Only whoever runs it corrects one.
    enter(&cy, &id, 0, json!(2)).await.ok(403);
    let version = show(&cy, &id).await["matches"][0]["version"].clone();
    put(&cy, &id, 0, &version, Value::Null).await.ok(403);
    enter(&bob, &id, 0, json!(2)).await.ok(200);
    // They are out now.
    enter(&cy, &id, 1, json!(0)).await.ok(403);

    dan.delete(&path).await.ok(403);
    ann.give_role(&server_id, &dan, json!(["manage_messages"])).await;
    enter(&dan, &id, 0, json!(1)).await.ok(200);
    dan.delete(&path).await.ok(204);
    dan.get(&path).await.ok(404);
    // Someone else took it away, so the log says so, without what it was called.
    let log = ann.get(&format!("/servers/{server_id}/log?action=tournament_deleted")).await.ok(200);
    let entry = &log["entries"][0];
    assert_eq!((&entry["actor_id"], &entry["user_id"]), (&json!(dan.id), &json!(bob.id)));
    assert_eq!((&entry["channel_id"], &entry["details"]), (&json!(channel), &json!({})));
    let own = text(&make(&bob, &channel, "knockout", guests(2)).await["id"]);
    bob.delete(&format!("/tournaments/{own}")).await.ok(204);
    let log = ann.get(&format!("/servers/{server_id}/log?action=tournament_deleted")).await.ok(200);
    assert_eq!(log["entries"].as_array().unwrap().len(), 1);
}

#[sqlx::test]
async fn whoever_can_not_write_there_only_watches(db: PgPool) {
    let server = TestServer::start(db).await;
    let (ann, bob, cy, server_id, channel) = set_up(&server).await;
    let entrants = json!([alone(&bob), alone(&cy)]);
    let id = make_open(&bob, &channel, "knockout", entrants.clone()).await;
    let path = format!("/channels/{channel}/tournaments");
    let body = json!({ "title": "Cup", "kind": "knockout", "entrants": entrants });

    let timeout = json!({ "minutes": 5 });
    ann.put(&format!("/servers/{server_id}/timeouts/{}", bob.id), timeout).await.ok(200);
    show(&bob, &id).await;
    enter(&bob, &id, 0, json!(0)).await.ok(403);
    bob.post(&path, body.clone()).await.ok(403);
    bob.patch(&format!("/tournaments/{id}"), json!({ "players_report": false })).await.ok(403);

    // To someone who can't see the channel, there is nothing.
    let hide = json!({ "allow": [], "deny": ["view_channel"] });
    ann.put(&format!("/channels/{channel}/overrides/members/{}", cy.id), hide).await.ok(204);
    let one = format!("/tournaments/{id}");
    for reply in [
        cy.get(&path).await,
        cy.get(&one).await,
        cy.post(&path, body.clone()).await,
        cy.patch(&one, json!({ "players_report": false })).await,
        cy.delete(&one).await,
        cy.delete(&format!("{one}/me")).await,
        put(&cy, &id, 0, &json!(0), Value::Null).await,
    ] {
        reply.ok(404);
    }
    // Nor can they be put into one there.
    ann.post(&path, body).await.ok(400);
}

#[sqlx::test]
async fn players_hear_when_it_is_their_turn(db: PgPool) {
    let server = TestServer::start(db).await;
    let (ann, bob, cy, server_id, channel) = set_up(&server).await;
    let dan = server.join(&ann, &server_id, "dan").await;
    let [mut anns, mut bobs, mut cys, mut dans] =
        [connect(&ann).await, connect(&bob).await, connect(&cy).await, connect(&dan).await];
    let entrants = json!([alone(&bob), alone(&cy), alone(&dan)]);
    let id = text(&make(&ann, &channel, "knockout", entrants).await["id"]);
    let turn = |number: usize| {
        json!({ "type": "match_ready", "channel_id": channel, "tournament_id": id,
            "number": number })
    };
    /// Both arrive, in either order.
    async fn hears(live: &mut Live, turn: Option<Value>) -> Value {
        let mut changed = Value::Null;
        for _ in 0..1 + usize::from(turn.is_some()) {
            let news = live.next().await;
            if news["type"] == "event" {
                changed = news;
            } else {
                assert_eq!(Some(&news), turn.as_ref());
            }
        }
        assert_eq!(changed["kind"], "tournament_changed", "{changed}");
        changed
    }
    let changed = hears(&mut anns, None).await;
    assert_eq!(
        changed,
        json!({ "type": "event", "server_id": server_id, "seq": changed["seq"],
            "kind": "tournament_changed", "channel_id": channel, "tournament_id": id })
    );
    hears(&mut bobs, None).await;
    hears(&mut cys, Some(turn(0))).await;
    hears(&mut dans, Some(turn(0))).await;

    enter(&ann, &id, 0, json!(1)).await.ok(200);
    hears(&mut bobs, Some(turn(1))).await;
    hears(&mut cys, Some(turn(1))).await;
    hears(&mut dans, None).await;
    // With a correction, the match has other players. Those who were in it hear of the change.
    enter(&ann, &id, 0, json!(2)).await.ok(200);
    hears(&mut dans, Some(turn(1))).await;
    hears(&mut cys, None).await;

    // Someone who can't see the channel hears nothing of either.
    let hide = json!({ "allow": [], "deny": ["view_channel"] });
    ann.put(&format!("/channels/{channel}/overrides/members/{}", cy.id), hide).await.ok(204);
    cys.next_of("access_changed").await;
    enter(&ann, &id, 0, json!(1)).await.ok(200);
    let voice = ann.voice_channel(&server_id).await;
    make(&ann, &voice, "knockout", json!([alone(&cy), alone(&bob)])).await;
    let mut news = [cys.next().await, cys.next().await];
    news.sort_by_key(|n| n["type"] == "event");
    assert_eq!((&news[0]["channel_id"], &news[1]["channel_id"]), (&json!(voice), &json!(voice)));
}

#[sqlx::test]
async fn nobody_can_make_the_app_of_someone_who_blocked_them_speak_up(db: PgPool) {
    let server = TestServer::start(db).await;
    let (ann, bob, cy, _, channel) = set_up(&server).await;
    bob.put(&format!("/me/blocks/{}", ann.id), Value::Null).await.ok(204);
    let mut bobs = connect(&bob).await;
    let mut cys = connect(&cy).await;
    /// The tournament of the next match that they can play.
    async fn turn(live: &mut Live) -> Value {
        loop {
            let news = live.next().await;
            if news["type"] == "match_ready" {
                return news["tournament_id"].clone();
            }
        }
    }
    let both = json!([alone(&bob), alone(&cy)]);
    let first = make(&ann, &channel, "knockout", both.clone()).await;
    assert_eq!(turn(&mut cys).await, first["id"]);
    // One by someone else is still told.
    let second = make(&cy, &channel, "knockout", both).await;
    assert_eq!(turn(&mut bobs).await, second["id"]);
}

#[sqlx::test]
async fn tournaments_of_a_deleted_hidden_channel_stay_hidden(db: PgPool) {
    let server = TestServer::start(db).await;
    let (ann, bob, _, id, channel) = set_up(&server).await;
    let hide = json!({ "allow": [], "deny": ["view_channel"] });
    ann.put(&format!("/channels/{channel}/overrides/members/{}", bob.id), hide).await.ok(204);
    make(&ann, &channel, "knockout", guests(2)).await;
    ann.delete(&format!("/channels/{channel}")).await.ok(204);
    ann.patch(&format!("/servers/{id}"), json!({ "name": "Later" })).await.ok(204);
    // As an app that comes back with the last event it saw.
    let mut live = bob.live(json!({ (id.as_str()): 0 })).await;
    live.next_of("ready").await;
    loop {
        let event = live.next_of("event").await;
        assert_ne!(event["kind"], "tournament_changed", "{event}");
        if event["kind"] == "server_updated" {
            break;
        }
    }
}

#[sqlx::test]
async fn people_can_take_themselves_out(db: PgPool) {
    let server = TestServer::start(db).await;
    let (ann, bob, cy, server_id, channel) = set_up(&server).await;
    let team = json!({ "name": "Reds", "user_ids": [bob.id, cy.id] });
    let id = text(&make(&ann, &channel, "knockout", json!([team, alone(&ann)])).await["id"]);
    let other =
        text(&make(&ann, &channel, "knockout", json!([alone(&bob), alone(&cy)])).await["id"]);
    enter(&ann, &other, 0, json!(0)).await.ok(200);
    let mut anns = connect(&ann).await;
    for _ in 0..2 {
        bob.delete(&format!("/tournaments/{id}/me")).await.ok(204);
    }
    anns.next_of("tournament_changed").await;
    let entrants = show(&ann, &id).await["entrants"].clone();
    assert_eq!(entrants[0], json!({ "name": "Reds", "user_ids": [cy.id] }));

    // Leaving the server does the same, and the results of the others stay.
    bob.delete(&format!("/servers/{server_id}/members/{}", bob.id)).await.ok(204);
    anns.next_of("member_left").await;
    let left = show(&ann, &other).await;
    assert_eq!(left["entrants"][0], json!({ "name": null, "user_ids": [] }));
    assert_eq!(left["matches"][0]["result"]["winner"], 0);
}

#[sqlx::test]
async fn a_tournament_goes_with_the_account_of_whoever_made_it(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let (ann, bob, cy, server_id, channel) = set_up(&server).await;
    let both = json!([alone(&bob), alone(&cy)]);
    let bobs = text(&make(&bob, &channel, "knockout", both.clone()).await["id"]);
    let anns = text(&make(&ann, &channel, "knockout", both).await["id"]);
    enter(&ann, &anns, 0, json!(0)).await.ok(200);
    // Leaving the server is no reason to end it for the others.
    bob.delete(&format!("/servers/{server_id}/members/{}", bob.id)).await.ok(204);
    enter(&ann, &bobs, 0, json!(1)).await.ok(200);

    let mut live = connect(&ann).await;
    bob.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
    // They wrote no message, but apps have to hear that something is gone.
    live.next_of("resync").await;
    ann.get(&format!("/tournaments/{bobs}")).await.ok(404);
    // One that they only played in stays as it was, without them.
    let left = show(&ann, &anns).await;
    assert_eq!(left["entrants"][0], json!({ "name": null, "user_ids": [] }));
    assert_eq!(left["entrants"][1]["user_ids"], json!([cy.id]));
    assert_eq!(left["matches"][0]["result"]["winner"], 0);
}

#[sqlx::test]
async fn one_list_has_every_channel_that_someone_can_see(db: PgPool) {
    let server = TestServer::start(db).await;
    let (ann, bob, cy, server_id, channel) = set_up(&server).await;
    let voice = ann.voice_channel(&server_id).await;
    let guest = json!({ "name": "A guest" });
    let cup = json!([alone(&bob), alone(&cy), guest]);
    let cup = text(&make(&ann, &channel, "knockout", cup).await["id"]);
    let table = json!([alone(&cy), alone(&bob), guest]);
    let table = text(&make(&ann, &voice, "everyone", table).await["id"]);
    let path = format!("/servers/{server_id}/tournaments");
    let list = async |person: &Client| person.get(&path).await.ok(200)["tournaments"].clone();

    let all = list(&cy).await;
    assert_eq!((&all[0]["id"], &all[1]["id"]), (&json!(table), &json!(cup)));
    assert_eq!((&all[1]["played"], &all[1]["matches"]), (&json!(0), &json!(2)));
    assert_eq!((&all[1]["is_over"], &all[1]["winners"]), (&json!(false), &json!([])));
    assert_eq!(
        all[1]["own_next"],
        json!({ "number": 0, "opponent":
        { "name": "A guest", "user_ids": [] } })
    );
    // Bob waits for the winner, and Ann does not play.
    assert_eq!(list(&bob).await[1]["own_next"], Value::Null);
    assert_eq!(list(&ann).await[1]["own_next"], Value::Null);

    // Those that are over come last, with who won. In a table, that can be several.
    for number in 0..3 {
        enter(&ann, &table, number, Value::Null).await.ok(200);
    }
    enter(&ann, &cup, 0, json!(1)).await.ok(200);
    let all = list(&bob).await;
    assert_eq!((&all[0]["id"], &all[0]["played"]), (&json!(cup), &json!(1)));
    let opponent = json!({ "name": null, "user_ids": [cy.id] });
    assert_eq!(all[0]["own_next"], json!({ "number": 1, "opponent": opponent }));
    assert_eq!((&all[1]["is_over"], &all[1]["own_next"]), (&json!(true), &Value::Null));
    assert_eq!(all[1]["winners"].as_array().unwrap().len(), 3);
    let first = sides(&show(&ann, &table).await, 0)[0].clone();
    let winner = show(&ann, &table).await["entrants"][first.as_u64().unwrap() as usize].clone();
    enter(&ann, &table, 0, first).await.ok(200);
    enter(&ann, &cup, 1, json!(1)).await.ok(200);
    let all = list(&bob).await;
    assert_eq!((&all[0]["id"], &all[0]["winners"]), (&json!(table), &json!([winner])));
    assert_eq!(all[1]["winners"], json!([{ "name": null, "user_ids": [cy.id] }]));

    // One in a hidden channel does not show, and strangers see nothing.
    let hide = json!({ "allow": [], "deny": ["view_channel"] });
    ann.put(&format!("/channels/{voice}/overrides/members/{}", cy.id), hide).await.ok(204);
    let all = list(&cy).await;
    assert_eq!((all.as_array().unwrap().len(), &all[0]["id"]), (1, &json!(cup)));
    server.admin("eve").await.get(&path).await.ok(404);
}
