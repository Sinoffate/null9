//! What a server asks of people who join: rules to accept, a moderator who lets them in, and a
//! time in which they only read.

use crate::{
    common::{Client, PASSWORD, Reply, TestServer, text},
    profiles::picture,
};
use null9_server::events;
use serde_json::{Value, json};
use sqlx::PgPool;

struct Setup {
    server: TestServer,
    /// Owns the server.
    ann: Client,
    /// Has an account, and is no member.
    eve: Client,
    id: String,
    channel: String,
}

async fn setup(db: PgPool) -> Setup {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let eve = server.admin("eve").await;
    Setup { server, ann, eve, id, channel }
}

/// Turns on what `on` names, and everything else off.
async fn set(who: &Client, id: &str, on: Value) -> Reply {
    let mut body = json!({ "has_rules": false, "needs_approval": false });
    body.as_object_mut().unwrap().extend(on.as_object().unwrap().clone());
    who.put(&format!("/servers/{id}/newcomer-checks"), body).await
}

fn approval() -> Value {
    json!({ "needs_approval": true, "question": "Who are you?" })
}

fn rules() -> Value {
    json!({ "has_rules": true, "rules": "Be kind.\nNo spoilers." })
}

/// As an app does that knows what servers ask.
async fn use_invite(who: &Client, code: &str) -> Reply {
    who.post("/invites/accept", json!({ "code": code, "knows_checks": true })).await
}

async fn ask(who: &Client, id: &str, answer: &str) -> Value {
    let path = format!("/servers/{id}/joining/request");
    who.post(&path, json!({ "answer": answer })).await.ok(200)
}

/// Uses a new invite and asks to be let in.
async fn come(host: &Client, who: &Client, id: &str) {
    use_invite(who, &host.invite(id).await).await.ok(200);
    assert_eq!(ask(who, id, "A friend").await["step"], "waiting");
}

async fn accept_rules(who: &Client, id: &str, rules: &Value) -> Reply {
    who.post(&format!("/servers/{id}/joining/rules"), json!({ "rules_id": rules })).await
}

async fn joining(who: &Client) -> Value {
    who.get("/me/joining").await.ok(200)
}

async fn waiting(who: &Client, id: &str) -> Value {
    who.get(&format!("/servers/{id}/newcomers")).await.ok(200)
}

async fn let_in(who: &Client, id: &str, person: &Client) -> Reply {
    who.put(&format!("/servers/{id}/newcomers/{}", person.id), Value::Null).await
}

async fn refuse(who: &Client, id: &str, person: &Client) -> Reply {
    who.delete(&format!("/servers/{id}/newcomers/{}", person.id)).await
}

async fn is_member(who: &Client, id: &str) -> bool {
    who.get(&format!("/servers/{id}")).await.status == 200
}

/// As if this had happened to everyone this many days earlier.
async fn pass(db: &PgPool, days: i32) {
    sqlx::query("UPDATE newcomers SET expires_at = expires_at - make_interval(days => $1)")
        .bind(days)
        .execute(db)
        .await
        .unwrap();
}

/// Checks the code, and that older apps get a sentence to show.
#[track_caller]
fn fails(reply: Reply, status: u16, code: &str) -> String {
    let body = reply.ok(status);
    assert_eq!(body["error"]["code"], code);
    let message = text(&body["error"]["message"]);
    assert!(message.ends_with('.'), "{message}");
    message
}

#[sqlx::test]
async fn a_server_asks_nothing_at_first(db: PgPool) {
    let Setup { server, ann, eve, id, channel, .. } = setup(db).await;
    let details = ann.get(&format!("/servers/{id}")).await.ok(200);
    let none = json!({ "has_rules": false, "needs_approval": false, "wait_minutes": null });
    assert_eq!(details["newcomer_checks"], none);
    let code = ann.invite(&id).await;
    let joined = use_invite(&eve, &code).await.ok(200);
    assert_eq!(joined, json!({ "server_id": id, "step": "in" }));
    eve.say(&channel, "hi").await;
    // An app that knows nothing of this reads the same field as before.
    let bob = server.admin("bob").await;
    let body = json!({ "code": ann.invite(&id).await });
    assert_eq!(bob.post("/invites/accept", body).await.ok(200)["server_id"], json!(id));
    // Nobody was told that they were let in, because nobody had to do that.
    assert_eq!(joining(&eve).await, json!([]));
}

#[sqlx::test]
async fn someone_who_waits_sees_nothing_of_the_server(db: PgPool) {
    let Setup { server: _server, ann, eve, id, channel, .. } = setup(db).await;
    let voice = ann.voice_channel(&id).await;
    let message = text(&ann.say(&channel, "secret plans").await["id"]);
    let mut all = rules();
    all.as_object_mut().unwrap().extend(approval().as_object().unwrap().clone());
    set(&ann, &id, all).await.ok(204);
    let code = ann.invite(&id).await;
    assert_eq!(use_invite(&eve, &code).await.ok(200)["step"], "rules");

    let mut live = eve.live(json!({})).await;
    assert!(!live.next_of("ready").await.to_string().contains(&id));
    // Before the rules, before asking, and while they wait.
    for step in ["rules", "ask", "waiting"] {
        let seen = joining(&eve).await;
        assert_eq!(seen[0]["step"], step);
        assert_eq!(seen[0]["server_id"], json!(id));
        // No more than the name, the rules, and the question.
        let shown: Vec<&String> = seen[0].as_object().unwrap().keys().collect();
        let known = ["question", "rules", "server_id", "server_name", "step", "until"];
        assert!(shown.iter().all(|key| known.contains(&key.as_str())), "{shown:?}");

        let code = if step == "rules" { "rules_needed" } else { "approval_needed" };
        fails(eve.get(&format!("/servers/{id}")).await, 403, code);
        for path in [
            format!("/servers/{id}/members"),
            format!("/servers/{id}/newcomers"),
            format!("/servers/{id}/newcomer-checks"),
            format!("/servers/{id}/invites"),
            format!("/servers/{id}/log"),
            format!("/servers/{id}/events"),
            format!("/servers/{id}/emoji"),
            format!("/channels/{channel}/messages"),
            format!("/channels/{channel}/access/{}", ann.id),
        ] {
            let status = eve.get(&path).await.status;
            assert!([404, 405].contains(&status), "{status} at {path}");
        }
        assert_eq!(eve.get("/servers").await.ok(200), json!([]));
        eve.post_message(&channel, json!({ "body": "hi" })).await.ok(404);
        eve.post(&format!("/channels/{voice}/call"), Value::Null).await.ok(404);
        let reaction = json!({ "emoji": "🎉", "reacted": true });
        eve.put(&format!("/messages/{message}/reactions"), reaction).await.ok(404);
        eve.post(&format!("/servers/{id}/invites"), json!({})).await.ok(404);
        // Nobody gets in by deciding about themselves.
        let_in(&eve, &id, &eve).await.ok(404);
        // And members don't see them either.
        let members = ann.get(&format!("/servers/{id}")).await.ok(200).to_string();
        assert!(!members.contains(&eve.id));

        match step {
            "rules" => {
                let rules = &seen[0]["rules"];
                assert_eq!(rules["text"], "Be kind.\nNo spoilers.");
                // Asking is no way around the rules.
                assert_eq!(ask(&eve, &id, "x").await["step"], "rules");
                let now = accept_rules(&eve, &id, &rules["id"]).await.ok(200);
                assert_eq!(
                    (&now["step"], &now["question"]),
                    (&json!("ask"), &approval()["question"])
                );
            }
            "ask" => {
                assert_eq!(waiting(&ann, &id).await, json!({ "people": [], "count": 0 }));
                assert_eq!(ask(&eve, &id, "A friend").await["step"], "waiting");
            }
            _ => {}
        }
    }

    let_in(&ann, &id, &eve).await.ok(204);
    assert!(is_member(&eve, &id).await);
    // The live connection heard of it, and of nothing that was said before.
    // Told of each step on the way, and then that they are in.
    let mut told = live.next().await;
    while told["type"] == "joining_changed" {
        told = live.next().await;
    }
    assert_eq!(told["type"], "joined");
    assert_eq!(joining(&eve).await[0]["step"], "in");
    eve.post(&format!("/servers/{id}/joining/seen"), Value::Null).await.ok(204);
    assert_eq!(joining(&eve).await, json!([]));
}

#[sqlx::test]
async fn older_apps_show_a_sentence(db: PgPool) {
    let Setup { server, ann, eve, id, .. } = setup(db).await;
    set(&ann, &id, approval()).await.ok(204);
    let code = ann.invite(&id).await;
    let older = json!({ "code": code });
    // The invite is used up, and trying again says the same and not that it is invalid.
    for _ in 0..2 {
        let why = fails(eve.post("/invites/accept", older.clone()).await, 403, "approval_needed");
        assert_eq!(why, "A moderator has to let you in first. Try again later.");
    }
    // They could not ask, so that was done for them.
    assert_eq!(waiting(&ann, &id).await["count"], 1);
    assert_eq!(eve.get("/servers").await.ok(200), json!([]));
    let_in(&ann, &id, &eve).await.ok(204);
    eve.post("/invites/accept", older).await.ok(200);
    assert!(is_member(&eve, &id).await);

    // A new account is made either way, and waits.
    let body = json!({ "invite": ann.invite(&id).await, "username": "dan", "password": PASSWORD });
    let dan = server.signed_in(server.anyone().post("/register", body).await.ok(201));
    assert!(!is_member(&dan, &id).await);
    assert_eq!(waiting(&ann, &id).await["people"][0]["user_id"], json!(dan.id));

    // Nobody accepts rules that their app can't show.
    set(&ann, &id, rules()).await.ok(204);
    let bob = server.admin("bob").await;
    let body = json!({ "code": ann.invite(&id).await });
    fails(bob.post("/invites/accept", body.clone()).await, 403, "rules_needed");
    fails(bob.post("/invites/accept", body).await, 403, "rules_needed");
    assert!(!is_member(&bob, &id).await);
}

#[sqlx::test]
async fn only_who_may_let_people_in_sees_who_waits(db: PgPool) {
    let Setup { server, ann, eve, id, .. } = setup(db).await;
    let helper = server.join(&ann, &id, "helper").await;
    let bob = server.join(&ann, &id, "bob").await;
    ann.give_role(&id, &helper, json!(["let_in_members"])).await;
    set(&ann, &id, approval()).await.ok(204);
    let shown = text(&eve.set_picture(picture()).await.ok(200)["picture"]);
    let shown = format!("/pictures/{shown}");
    for who in [&ann, &helper, &bob] {
        who.get(&shown).await.ok(404);
    }
    let mut live = helper.live(json!({})).await;
    live.next_of("ready").await;
    come(&ann, &eve, &id).await;
    let told = live.next_of("newcomers_changed").await;
    assert_eq!((&told["server_id"], &told["is_new"]), (&json!(id), &json!(true)));

    let list = waiting(&helper, &id).await;
    let person = &list["people"][0];
    assert_eq!((&person["username"], &person["answer"]), (&json!("eve"), &json!("A friend")));
    assert_eq!(person["question"], "Who are you?");
    // Who invited them is only for those who may see invites.
    assert_eq!((&person["invite_id"], &person["invited_by"]), (&Value::Null, &Value::Null));
    assert_eq!(waiting(&ann, &id).await["people"][0]["invited_by"], json!(ann.id));
    for (who, status) in [(&ann, 200), (&helper, 200), (&bob, 404)] {
        assert_eq!(who.raw(reqwest::Method::GET, &shown).send().await.unwrap().status(), status);
    }

    bob.get(&format!("/servers/{id}/newcomers")).await.ok(403);
    let_in(&bob, &id, &eve).await.ok(403);
    refuse(&bob, &id, &eve).await.ok(403);
    let_in(&helper, &id, &eve).await.ok(204);
    // A second moderator learns what the first one did.
    fails(let_in(&ann, &id, &eve).await, 409, "already_let_in");
    fails(refuse(&ann, &id, &eve).await, 409, "already_let_in");

    let log = ann.get(&format!("/servers/{id}/log?action=newcomer_let_in")).await.ok(200);
    let entry = &log["entries"][0];
    assert_eq!((&entry["actor_id"], &entry["user_id"]), (&json!(helper.id), &json!(eve.id)));
    // What they answered is nowhere any more.
    assert!(!log.to_string().contains("A friend"));
    let left: i64 =
        sqlx::query_scalar("SELECT count(*) FROM newcomers").fetch_one(&server.db).await.unwrap();
    assert_eq!(left, 0);
}

#[sqlx::test]
async fn two_moderators_at_once_decide_once(db: PgPool) {
    let Setup { server, ann, id, .. } = setup(db).await;
    set(&ann, &id, approval()).await.ok(204);
    for i in 0..5 {
        let who = server.admin(&format!("new{i}")).await;
        come(&ann, &who, &id).await;
        let (yes, no) = tokio::join!(let_in(&ann, &id, &who), refuse(&ann, &id, &who));
        if yes.status == 204 {
            fails(no, 409, "already_let_in");
        } else {
            no.ok(204);
            fails(yes, 409, "already_refused");
        }
        assert_eq!(is_member(&who, &id).await, {
            let log = ann.get(&format!("/servers/{id}/log")).await.ok(200);
            log["entries"][0]["action"] != "newcomer_refused"
        });
    }
}

#[sqlx::test]
async fn refused_and_forgotten_requests_go_after_a_while(db: PgPool) {
    let Setup { server, ann, eve, id, .. } = setup(db.clone()).await;
    set(&ann, &id, approval()).await.ok(204);
    come(&ann, &eve, &id).await;
    refuse(&ann, &id, &eve).await.ok(204);
    fails(let_in(&ann, &id, &eve).await, 409, "already_refused");

    // Only that it happened is kept.
    let kept: bool = sqlx::query_scalar(
        "SELECT answer = '' AND question = '' AND invite_id IS NULL AND invited_by IS NULL
             AND expires_at < now() + interval '169 hours' FROM newcomers",
    )
    .fetch_one(&db)
    .await
    .unwrap();
    assert!(kept);
    assert_eq!(waiting(&ann, &id).await["count"], 0);
    assert_eq!(joining(&eve).await[0]["step"], "refused");
    // Neither another invite, nor asking again, nor taking it back helps for now.
    let code = ann.invite(&id).await;
    assert_eq!(use_invite(&eve, &code).await.ok(200)["step"], "refused");
    fails(eve.post("/invites/accept", json!({ "code": code })).await, 403, "not_let_in");
    assert_eq!(ask(&eve, &id, "please").await["step"], "refused");
    eve.delete(&format!("/servers/{id}/joining")).await.ok(409);
    assert_eq!(joining(&eve).await[0]["step"], "refused");

    // After a week they can use that same invite, which was not used up.
    pass(&db, 7).await;
    assert_eq!(joining(&eve).await, json!([]));
    assert_eq!(use_invite(&eve, &code).await.ok(200)["step"], "ask");
    assert_eq!(ask(&eve, &id, "please").await["step"], "waiting");

    // Nobody looks at it for two weeks.
    pass(&db, 14).await;
    assert_eq!(joining(&eve).await, json!([]));
    assert_eq!(waiting(&ann, &id).await["count"], 0);
    let_in(&ann, &id, &eve).await.ok(404);
    eve.get(&format!("/servers/{id}")).await.ok(404);
    let bob = server.admin("bob").await;
    come(&ann, &bob, &id).await;
    events::clean_up_once(&db).await.unwrap();
    let left: Vec<String> =
        sqlx::query_scalar("SELECT user_id::text FROM newcomers").fetch_all(&db).await.unwrap();
    assert_eq!(left, [bob.id.as_str()]);

    // Or the person changes their mind.
    bob.delete(&format!("/servers/{id}/joining")).await.ok(204);
    assert_eq!(
        (waiting(&ann, &id).await["count"].clone(), joining(&bob).await),
        (json!(0), json!([]))
    );
    bob.delete(&format!("/servers/{id}/joining")).await.ok(404);
}

#[sqlx::test]
async fn a_ban_reads_like_any_other(db: PgPool) {
    let Setup { server: _server, ann, eve, id, .. } = setup(db).await;
    set(&ann, &id, approval()).await.ok(204);
    come(&ann, &eve, &id).await;
    ann.put(&format!("/servers/{id}/bans/{}", eve.id), json!({})).await.ok(204);
    assert_eq!(joining(&eve).await, json!([]));
    eve.get(&format!("/servers/{id}")).await.ok(404);
    let wrong = use_invite(&eve, "wrong").await.ok(403);
    assert_eq!(use_invite(&eve, &ann.invite(&id).await).await.ok(403), wrong);
    let_in(&ann, &id, &eve).await.ok(404);
}

#[sqlx::test]
async fn an_invite_can_vouch_for_someone(db: PgPool) {
    let Setup { server, ann, eve, id, .. } = setup(db).await;
    set(&ann, &id, approval()).await.ok(204);
    let helper = server.admin("helper").await;
    come(&ann, &helper, &id).await;
    let_in(&ann, &id, &helper).await.ok(204);
    let invites = format!("/servers/{id}/invites");
    let vouching = json!({ "skips_approval": true, "max_uses": 9 });
    // Only someone who may let people in can do that.
    ann.give_role(&id, &helper, json!(["create_invites"])).await;
    helper.post(&invites, vouching.clone()).await.ok(403);
    let role = ann.give_role(&id, &helper, json!(["let_in_members"])).await;
    let made = helper.post(&invites, vouching).await.ok(201);
    assert_eq!(made["skips_approval"], true);
    let code = text(&made["code"]);
    assert_eq!(use_invite(&eve, &code).await.ok(200)["step"], "in");

    // Someone who may see all invites and not let people in does not get this one's code.
    let bob = server.admin("bob").await;
    use_invite(&bob, &code).await.ok(200);
    let body = json!({ "name": "R", "permissions": ["create_invites", "manage_invites"],
        "knows_parts": true });
    let roles = format!("/servers/{id}/roles");
    let sees_all = text(&ann.post(&roles, body).await.ok(201)["id"]);
    let held = format!("/servers/{id}/members/{}/roles/{sees_all}", bob.id);
    ann.put(&held, Value::Null).await.ok(204);
    let seen = bob.get(&invites).await.ok(200);
    let seen = seen.as_array().unwrap().iter().find(|one| one["id"] == made["id"]).unwrap();
    assert!(seen.get("code").is_none_or(Value::is_null), "{seen}");

    // It helps someone who waits already.
    let cat = server.admin("cat").await;
    come(&ann, &cat, &id).await;
    assert_eq!(use_invite(&cat, &code).await.ok(200)["step"], "in");
    assert_eq!(waiting(&ann, &id).await["count"], 0);

    // Once its maker may not let people in any more, it is an invite like any other.
    ann.delete(&format!("/servers/{id}/roles/{role}")).await.ok(204);
    let dan = server.admin("dan").await;
    assert_eq!(use_invite(&dan, &code).await.ok(200)["step"], "ask");
    // When they may again, asking is enough.
    ann.give_role(&id, &helper, json!(["let_in_members"])).await;
    assert_eq!(joining(&dan).await[0]["step"], "ask");
    assert_eq!(ask(&dan, &id, "").await["step"], "in");

    // The rules are still there for everyone.
    set(&ann, &id, rules()).await.ok(204);
    let fay = server.admin("fay").await;
    assert_eq!(use_invite(&fay, &code).await.ok(200)["step"], "rules");
}

#[sqlx::test]
async fn rules_are_accepted_as_they_were_read(db: PgPool) {
    let Setup { server, ann, eve, id, .. } = setup(db.clone()).await;
    let bob = server.join(&ann, &id, "bob").await;
    set(&ann, &id, rules()).await.ok(204);
    // Whoever is in already is asked nothing, and can read them.
    assert!(is_member(&bob, &id).await);
    let path = format!("/servers/{id}/newcomer-checks");
    assert_eq!(bob.get(&path).await.ok(200)["rules"], rules()["rules"]);

    use_invite(&eve, &ann.invite(&id).await).await.ok(200);
    let old = joining(&eve).await[0]["rules"]["id"].clone();
    set(&ann, &id, json!({ "has_rules": true, "rules": "Pay me." })).await.ok(204);
    fails(accept_rules(&eve, &id, &old).await, 409, "rules_changed");
    let new = joining(&eve).await[0]["rules"].clone();
    assert_eq!(new["text"], "Pay me.");
    assert_eq!(accept_rules(&eve, &id, &new["id"]).await.ok(200)["step"], "in");
    accept_rules(&eve, &id, &new["id"]).await.ok(404);
    let accepted: Vec<(String, bool)> = sqlx::query_as(
        "SELECT user_id::text, rules_accepted_at IS NOT NULL FROM members
         WHERE user_id::text = ANY($1) ORDER BY joined_seq",
    )
    .bind(vec![bob.id.clone(), eve.id.clone()])
    .fetch_all(&db)
    .await
    .unwrap();
    assert_eq!(accepted, [(bob.id.clone(), false), (eve.id.clone(), true)]);

    // The log says that the words changed, and not to what.
    let log = ann.get(&format!("/servers/{id}/log?action=newcomer_checks_updated")).await.ok(200);
    assert_eq!(log["entries"][0]["details"], json!({ "rules": true }));
    assert!(!log.to_string().contains("Pay me"));
}

#[sqlx::test]
async fn newcomers_only_read_for_a_while(db: PgPool) {
    let Setup { server, ann, eve, id, channel, .. } = setup(db.clone()).await;
    let bob = server.join(&ann, &id, "bob").await;
    let voice = ann.voice_channel(&id).await;
    let message = text(&ann.say(&channel, "welcome").await["id"]);
    let poll = json!({ "answers": ["a", "b"], "several": false, "minutes": 60 });
    let poll = json!({ "body": "a poll", "poll": poll });
    let poll = text(&ann.post_message(&channel, poll).await.ok(201)["id"]);
    set(&ann, &id, json!({ "wait_minutes": 10 })).await.ok(204);
    // Whoever is in already goes on writing.
    bob.say(&channel, "hi").await;

    assert_eq!(use_invite(&eve, &ann.invite(&id).await).await.ok(200)["step"], "in");
    // Not even a role with everything helps.
    ann.give_role(&id, &eve, json!(["administrator"])).await;
    let details = eve.get(&format!("/servers/{id}")).await.ok(200);
    let seconds = details["writes_in_seconds"].as_i64().unwrap();
    assert!((590..=601).contains(&seconds), "{seconds}");
    assert_eq!(details["permissions"], json!(["view_channel"]));
    eve.get(&format!("/channels/{channel}/messages")).await.ok(200);
    eve.put(&format!("/channels/{channel}/read"), json!({ "seq": 1 })).await.ok(204);

    let refused = eve.post_message(&channel, json!({ "body": "hi" })).await;
    let wait = refused.body["error"]["wait_seconds"].as_i64().unwrap();
    assert!((590..=601).contains(&wait), "{wait}");
    let why = fails(refused, 403, "new_here");
    assert!(why.starts_with("You are new here. You can write and join calls in 1"), "{why}");
    let reply = json!({ "body": "hi", "thread_root_id": message });
    fails(eve.post_message(&channel, reply).await, 403, "new_here");
    let reaction = json!({ "emoji": "🎉", "reacted": true });
    let reactions = format!("/messages/{message}/reactions");
    fails(eve.put(&reactions, reaction).await, 403, "new_here");
    fails(eve.post(&format!("/channels/{voice}/call"), Value::Null).await, 403, "new_here");
    let vote = format!("/messages/{poll}/vote");
    fails(eve.put(&vote, json!({ "answers": [0] })).await, 403, "new_here");
    fails(eve.post(&format!("/servers/{id}/invites"), json!({})).await, 403, "new_here");
    // They can't end it themselves.
    fails(set(&eve, &id, json!({})).await, 403, "new_here");
    let why = ann.get(&format!("/channels/{channel}/access/{}", eve.id)).await.ok(200);
    for one in why["permissions"].as_array().unwrap() {
        let view = one["permission"] == "view_channel";
        assert_eq!(one["allowed"], view);
        assert_eq!(one["decided_by"], if view { "administrator" } else { "new_here" });
    }

    // A timeout goes first. Then the time is over.
    let timeout = format!("/servers/{id}/timeouts/{}", eve.id);
    ann.put(&timeout, json!({ "minutes": 5 })).await.ok(200);
    let refused = eve.post_message(&channel, json!({ "body": "hi" })).await.ok(403);
    assert_eq!(refused["error"]["code"], "forbidden");
    ann.delete(&timeout).await.ok(204);
    sqlx::query("UPDATE members SET writes_at = now() WHERE writes_at IS NOT NULL")
        .execute(&db)
        .await
        .unwrap();
    eve.say(&channel, "hi").await;
    let details = eve.get(&format!("/servers/{id}")).await.ok(200);
    assert_eq!(details["writes_in_seconds"], Value::Null);

    // Turning it off ends it for everyone at once.
    let cat = server.admin("cat").await;
    use_invite(&cat, &ann.invite(&id).await).await.ok(200);
    cat.post_message(&channel, json!({ "body": "hi" })).await.ok(403);
    let mut live = cat.live(json!({})).await;
    live.next_of("ready").await;
    set(&ann, &id, json!({})).await.ok(204);
    live.next_of("access_changed").await;
    cat.say(&channel, "hi").await;
}

#[sqlx::test]
async fn turning_a_check_off_lets_in_who_waited_for_it(db: PgPool) {
    let Setup { server, ann, eve, id, .. } = setup(db).await;
    let mut all = rules();
    all.as_object_mut().unwrap().extend(approval().as_object().unwrap().clone());
    set(&ann, &id, approval()).await.ok(204);
    come(&ann, &eve, &id).await;
    set(&ann, &id, all.clone()).await.ok(204);
    // One more who has not read the rules, and one who was refused.
    let bob = server.admin("bob").await;
    use_invite(&bob, &ann.invite(&id).await).await.ok(200);
    let settings = ann.get(&format!("/servers/{id}/newcomer-checks")).await.ok(200);
    assert_eq!(settings["waiting"], 1);

    // Not behind the back of a lockdown.
    let lockdown = format!("/servers/{id}/lockdown");
    ann.post(&lockdown, json!({ "minutes": 60 })).await.ok(201);
    set(&ann, &id, rules()).await.ok(409);
    assert_eq!(waiting(&ann, &id).await["count"], 1);
    ann.delete(&lockdown).await.ok(204);

    set(&ann, &id, rules()).await.ok(204);
    assert!(is_member(&eve, &id).await);
    assert_eq!(joining(&eve).await[0]["step"], "in");
    assert!(!is_member(&bob, &id).await);
    set(&ann, &id, json!({})).await.ok(204);
    assert!(is_member(&bob, &id).await);
}

#[sqlx::test]
async fn a_lockdown_stops_the_clock_and_the_door(db: PgPool) {
    let Setup { server, ann, eve, id, .. } = setup(db.clone()).await;
    set(&ann, &id, approval()).await.ok(204);
    come(&ann, &eve, &id).await;
    let bob = server.admin("bob").await;
    use_invite(&bob, &ann.invite(&id).await).await.ok(200);
    let until = async || -> f64 {
        let query = "SELECT extract(epoch FROM max(expires_at) - now())::float8 FROM newcomers";
        sqlx::query_scalar(query).fetch_one(&db).await.unwrap()
    };
    let before = until().await;
    let near = |a: f64, b: f64| (a - b).abs() < 30.0;
    let lockdown = format!("/servers/{id}/lockdown");
    ann.post(&lockdown, json!({ "minutes": 60 })).await.ok(201);
    assert!(near(until().await, before + 3600.0));
    fails(let_in(&ann, &id, &eve).await, 403, "joining_paused");
    let asked = bob.post(&format!("/servers/{id}/joining/request"), json!({})).await;
    fails(asked, 403, "joining_paused");
    // Refusing and giving up are fine.
    bob.delete(&format!("/servers/{id}/joining")).await.ok(204);
    ann.delete(&lockdown).await.ok(204);
    assert!(near(until().await, before));
    let_in(&ann, &id, &eve).await.ok(204);
}

#[sqlx::test]
async fn phones_hear_of_it_once_an_hour(db: PgPool) {
    let Setup { server, ann, eve, id, .. } = setup(db.clone()).await;
    set(&ann, &id, approval()).await.ok(204);
    let mut phone = ann.quiet().await;
    assert_eq!(phone.next().await, json!({ "notices": [] }));
    come(&ann, &eve, &id).await;
    let told = phone.next().await;
    assert_eq!(told["newcomers"][0]["server_id"], json!(id));
    // Nothing about who it is.
    assert!(!told.to_string().contains("eve") && !told.to_string().contains(&eve.id));
    let first = told["newcomers"][0]["told_at"].clone();
    let bob = server.admin("bob").await;
    come(&ann, &bob, &id).await;
    let again = ann.quiet().await.next().await;
    assert_eq!(again["newcomers"][0]["told_at"], first);

    let mut phone = eve.quiet().await;
    assert_eq!(phone.next().await, json!({ "notices": [] }));
    let_in(&ann, &id, &eve).await.ok(204);
    let told = phone.next().await;
    assert_eq!(told["let_in"][0]["server_id"], json!(id));
    eve.post(&format!("/servers/{id}/joining/seen"), Value::Null).await.ok(204);
    assert_eq!(phone.next().await, json!({ "notices": [] }));
    refuse(&ann, &id, &bob).await.ok(204);
    assert_eq!(ann.quiet().await.next().await, json!({ "notices": [] }));
}

#[sqlx::test]
async fn settings_have_limits(db: PgPool) {
    let Setup { server, ann, eve, id, .. } = setup(db).await;
    for wrong in [
        json!({ "has_rules": true, "rules": " " }),
        json!({ "has_rules": true, "rules": "x".repeat(4001) }),
        json!({ "needs_approval": true, "question": "x".repeat(201) }),
        json!({ "wait_minutes": 0 }),
        json!({ "wait_minutes": 1441 }),
    ] {
        set(&ann, &id, wrong).await.ok(400);
    }
    set(&ann, &id, json!({ "has_rules": true, "rules": "é".repeat(4000) })).await.ok(204);
    // What is off is kept, and only for those who can turn it on again.
    set(&ann, &id, json!({ "rules": "a draft" })).await.ok(204);
    let bob = server.join(&ann, &id, "bob").await;
    let path = format!("/servers/{id}/newcomer-checks");
    assert_eq!(ann.get(&path).await.ok(200)["rules"], "a draft");
    let seen = bob.get(&path).await.ok(200);
    assert_eq!((&seen["rules"], seen.get("waiting")), (&json!(""), None));
    set(&bob, &id, json!({})).await.ok(403);

    set(&ann, &id, approval()).await.ok(204);
    use_invite(&eve, &ann.invite(&id).await).await.ok(200);
    let request = format!("/servers/{id}/joining/request");
    eve.post(&request, json!({ "answer": "x".repeat(301) })).await.ok(400);
    // Answering is up to them.
    assert_eq!(ask(&eve, &id, "").await["step"], "waiting");
}

/// Fills the server with this many people on their way in.
async fn crowd(db: &PgPool, id: &str, name: &str, count: i32, asked: bool) {
    sqlx::query(
        "WITH made AS (INSERT INTO users (id, username, display_name, password_hash)
             SELECT gen_random_uuid(), $2 || n, $2 || n, 'x' FROM generate_series(1, $3) n
             RETURNING id)
         INSERT INTO newcomers (server_id, user_id, skips_approval, asked_at, expires_at)
         SELECT $1, id, false, CASE WHEN $4 THEN now() END, now() + interval '1 day' FROM made",
    )
    .bind(id.parse::<uuid::Uuid>().unwrap())
    .bind(name)
    .bind(count)
    .bind(asked)
    .execute(db)
    .await
    .unwrap();
}

#[sqlx::test]
async fn people_who_never_ask_do_not_close_the_door(db: PgPool) {
    let Setup { server, ann, eve, id, .. } = setup(db.clone()).await;
    set(&ann, &id, approval()).await.ok(204);
    crowd(&db, &id, "silent", 1999, false).await;
    // Those whom moderators can't see don't keep out someone who asks.
    come(&ann, &eve, &id).await;
    let silent = server.admin("silent").await;
    use_invite(&silent, &ann.invite(&id).await).await.ok(200);
    let bob = server.admin("bob").await;
    let code = ann.invite(&id).await;
    use_invite(&bob, &code).await.ok(409);
    // They have a day to ask, and then make room.
    pass(&db, 1).await;
    assert_eq!(joining(&silent).await, json!([]));
    assert_eq!(waiting(&ann, &id).await["count"], 1);

    // Too many who ask are in the list, where a moderator can refuse them.
    crowd(&db, &id, "asks", 499, true).await;
    assert_eq!(use_invite(&bob, &code).await.ok(200)["step"], "ask");
    let request = format!("/servers/{id}/joining/request");
    bob.post(&request, json!({})).await.ok(409);
    // An older app would ask at once. Its invite is not used up.
    let dan = server.admin("dan").await;
    let older = json!({ "code": ann.invite(&id).await });
    dan.post("/invites/accept", older.clone()).await.ok(409);
    refuse(&ann, &id, &eve).await.ok(204);
    fails(dan.post("/invites/accept", older).await, 403, "approval_needed");
    bob.post(&request, json!({})).await.ok(409);
    let_in(&ann, &id, &dan).await.ok(204);
    assert_eq!(ask(&bob, &id, "").await["step"], "waiting");
}

#[sqlx::test]
async fn a_deleted_invite_vouches_for_nobody(db: PgPool) {
    let Setup { server, ann, eve, id, .. } = setup(db).await;
    let helper = server.join(&ann, &id, "helper").await;
    ann.give_role(&id, &helper, json!(["create_invites", "let_in_members"])).await;
    let mut all = rules();
    all.as_object_mut().unwrap().extend(approval().as_object().unwrap().clone());
    set(&ann, &id, all).await.ok(204);
    let bob = server.admin("bob").await;
    let invites = format!("/servers/{id}/invites");
    for (maker, who) in [(&ann, &eve), (&helper, &bob)] {
        let made = maker.post(&invites, json!({ "skips_approval": true })).await.ok(201);
        assert_eq!(use_invite(who, &text(&made["code"])).await.ok(200)["step"], "rules");
        if maker.id == ann.id {
            ann.delete(&format!("{invites}/{}", text(&made["id"]))).await.ok(204);
        }
    }
    // Coming back with the same right doesn't bring back the invites.
    helper.delete(&format!("/servers/{id}/members/{}", helper.id)).await.ok(204);
    let vouching = ann.post(&invites, json!({ "skips_approval": true })).await.ok(201);
    use_invite(&helper, &text(&vouching["code"])).await.ok(200);
    let read = joining(&helper).await[0]["rules"]["id"].clone();
    assert_eq!(accept_rules(&helper, &id, &read).await.ok(200)["step"], "in");
    ann.give_role(&id, &helper, json!(["create_invites", "let_in_members"])).await;
    for who in [&eve, &bob] {
        assert_eq!(accept_rules(who, &id, &read).await.ok(200)["step"], "ask");
        assert!(!is_member(who, &id).await);
    }
}

#[sqlx::test]
async fn letting_everyone_in_by_a_setting_takes_the_right_to_let_people_in(db: PgPool) {
    let Setup { server, ann, eve, id, .. } = setup(db).await;
    let editor = server.join(&ann, &id, "editor").await;
    let give = async |permissions: Value| {
        let body = json!({ "name": "R", "permissions": permissions, "knows_parts": true });
        let role = ann.post(&format!("/servers/{id}/roles"), body).await.ok(201);
        let role = text(&role["id"]);
        let held = format!("/servers/{id}/members/{}/roles/{role}", editor.id);
        ann.put(&held, Value::Null).await.ok(204);
    };
    give(json!(["edit_welcome"])).await;
    // Without anyone on the way, that is enough, also to turn it off.
    for on in [approval(), json!({}), approval()] {
        set(&editor, &id, on).await.ok(204);
    }
    // Someone who has not even asked yet would get in too.
    use_invite(&eve, &ann.invite(&id).await).await.ok(200);
    fails(set(&editor, &id, json!({})).await, 403, "forbidden");
    ask(&eve, &id, "").await;
    fails(set(&editor, &id, json!({})).await, 403, "forbidden");
    assert_eq!(waiting(&ann, &id).await["count"], 1);
    assert!(!is_member(&eve, &id).await);
    // What lets nobody in is still theirs to change.
    let other = json!({ "needs_approval": true, "question": "Why?", "wait_minutes": 5 });
    set(&editor, &id, other).await.ok(204);
    give(json!(["let_in_members"])).await;
    set(&editor, &id, json!({})).await.ok(204);
    assert!(is_member(&eve, &id).await);
}
