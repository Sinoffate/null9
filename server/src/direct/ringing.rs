//! Who is called, and by whom. The keys of a call say who is in it, so this works the same for a
//! call that goes directly between two devices.
//!
//! What goes on now is kept in memory. Only calls that someone missed are stored, until their
//! devices know.

use std::{
    collections::{BTreeMap, HashMap, HashSet},
    sync::{Arc, Mutex, MutexGuard},
    time::Duration,
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgPool};
use time::OffsetDateTime;
use tokio::sync::broadcast;
use uuid::Uuid;

use super::{Kind, State, calls::may_call, news};
use crate::{
    App,
    auth::Caller,
    error::{Error, Result},
    extract::{Json, Path},
    keys::Room,
    presence::InCall,
};

const RINGS_FOR: Duration = Duration::from_secs(45);
/// A device that is away for long doesn't need to hear of more.
const MOST_MISSED: i64 = 100;

type People = BTreeMap<Uuid, InCall>;

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Phase {
    Ringing,
    /// Two people or more are or were in it.
    Answered,
    Over,
    /// Nobody answered. Also what the caller is told, and never why.
    Missed,
}

/// A call as one person is told of it.
#[derive(Clone, PartialEq, Serialize)]
#[serde(tag = "type", rename = "direct_call")]
pub struct Shown {
    pub conversation_id: Uuid,
    pub call_id: Uuid,
    pub from: Uuid,
    pub state: Phase,
    #[serde(with = "time::serde::rfc3339")]
    pub called_at: OffsetDateTime,
    /// Only while it rings.
    #[serde(skip_serializing_if = "Option::is_none", with = "time::serde::rfc3339::option")]
    pub ends_at: Option<OffsetDateTime>,
    /// Only once it was answered.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub people: People,
}

/// Goes to the devices of these people.
#[derive(Clone)]
pub struct Told {
    pub to: Vec<Uuid>,
    pub call: Shown,
    /// False if only something about the people in it changed.
    pub is_new: bool,
}

/// What goes on in each conversation with a call.
pub struct Rings {
    calls: Mutex<HashMap<Uuid, Going>>,
    pub told: broadcast::Sender<Arc<Told>>,
}

impl Default for Rings {
    fn default() -> Self {
        Self { calls: Mutex::default(), told: broadcast::Sender::new(256) }
    }
}

struct Going {
    call_id: Uuid,
    from: Uuid,
    called_at: OffsetDateTime,
    stage: Stage,
    /// Those that hear of the call. Not someone who hasn't accepted the conversation yet, or who
    /// blocked the caller.
    audience: HashSet<Uuid>,
    /// Those of them whose devices ring.
    ringing: HashSet<Uuid>,
    declined: HashSet<Uuid>,
    /// How many could answer or decline if all of them heard it ring.
    others: usize,
    people: People,
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Stage {
    /// Until then.
    Ringing(OffsetDateTime),
    /// Only the caller is there, and it doesn't ring.
    Waiting,
    Answered,
}

impl Going {
    fn shown(&self, conversation_id: Uuid, state: Phase) -> Shown {
        let ends_at = match (state, self.stage) {
            (Phase::Ringing, Stage::Ringing(ends_at)) => Some(ends_at),
            _ => None,
        };
        let people = if state == Phase::Answered { self.people.clone() } else { People::default() };
        let (call_id, from, called_at) = (self.call_id, self.from, self.called_at);
        Shown { conversation_id, call_id, from, state, called_at, ends_at, people }
    }

    /// How it stands for one person. `None` if there is nothing that they should hear.
    fn seen_by(&self, id: Uuid, user: Uuid) -> Option<Shown> {
        let state = match self.stage {
            Stage::Ringing(_) if user == self.from || self.ringing.contains(&user) => {
                Phase::Ringing
            }
            Stage::Answered if self.everyone().contains(&user) => Phase::Answered,
            _ => return None,
        };
        Some(self.shown(id, state))
    }

    fn everyone(&self) -> HashSet<Uuid> {
        self.audience.iter().chain(self.people.keys()).chain([&self.from]).copied().collect()
    }

    /// Those who will have missed it if nobody answers.
    fn missing(&self) -> Vec<Uuid> {
        self.audience.iter().filter(|user| !self.declined.contains(user)).copied().collect()
    }
}

/// What has to be stored after a change.
#[derive(Debug, PartialEq)]
enum Keep {
    Nothing,
    /// Nobody missed that call.
    Forget(Uuid),
    /// Those that are left in the table did.
    Missed(Uuid),
}

impl Rings {
    fn all(&self) -> MutexGuard<'_, HashMap<Uuid, Going>> {
        self.calls.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn has(&self, id: Uuid) -> bool {
        self.all().contains_key(&id)
    }

    /// The conversations with a call.
    pub fn conversations(&self) -> Vec<Uuid> {
        self.all().keys().copied().collect()
    }

    /// Send while holding the lock, so that everyone hears of changes in their order.
    fn tell(&self, to: impl IntoIterator<Item = Uuid>, call: Shown, is_new: bool) {
        let to: Vec<Uuid> = to.into_iter().collect();
        if !to.is_empty() {
            // It fails when nobody is connected.
            let _ = self.told.send(Arc::new(Told { to, call, is_new }));
        }
    }

    /// Every call that goes on now, as this person is told of it.
    pub fn seen_by(&self, user: Uuid) -> Vec<Shown> {
        self.all().iter().filter_map(|(id, going)| going.seen_by(*id, user)).collect()
    }

    fn start(&self, id: Uuid, going: Going) {
        let mut all = self.all();
        self.tell(going.ringing.iter().copied(), going.shown(id, Phase::Ringing), true);
        self.tell([going.from], going.shown(id, Phase::Ringing), true);
        all.insert(id, going);
    }

    /// Takes in who is in the call now, by its keys.
    fn follow(&self, id: Uuid, people: &HashSet<Uuid>) -> Keep {
        let mut all = self.all();
        if people.is_empty() {
            let Some(going) = all.remove(&id) else { return Keep::Nothing };
            return match going.stage {
                Stage::Ringing(_) => {
                    self.tell(going.missing(), going.shown(id, Phase::Missed), true);
                    self.tell([going.from], going.shown(id, Phase::Over), true);
                    Keep::Missed(going.call_id)
                }
                Stage::Waiting => Keep::Nothing,
                Stage::Answered => {
                    self.tell(going.everyone(), going.shown(id, Phase::Over), true);
                    Keep::Nothing
                }
            };
        }
        // One from before a restart, which has forgotten who called.
        let going = all.entry(id).or_insert_with(|| Going {
            call_id: Uuid::now_v7(),
            from: people.iter().min().copied().unwrap_or_default(),
            called_at: now(),
            stage: Stage::Waiting,
            audience: HashSet::new(),
            ringing: HashSet::new(),
            declined: HashSet::new(),
            others: 0,
            people: People::default(),
        });
        let before = going.people.len();
        going.people.retain(|user, _| people.contains(user));
        let mut has_changed = going.people.len() != before;
        for user in people {
            has_changed |= !going.people.contains_key(user);
            going.people.entry(*user).or_default();
        }
        let is_answer =
            going.stage != Stage::Answered && people.iter().any(|user| *user != going.from);
        let was_ringing = matches!(going.stage, Stage::Ringing(_));
        if is_answer {
            going.stage = Stage::Answered;
            going.ringing.clear();
        }
        if going.stage == Stage::Answered && has_changed {
            self.tell(going.everyone(), going.shown(id, Phase::Answered), is_answer);
        }
        if is_answer && was_ringing { Keep::Forget(going.call_id) } else { Keep::Nothing }
    }

    /// Someone doesn't want to answer. Gives the call if it did ring.
    fn decline(&self, id: Uuid, user: Uuid) -> Option<Uuid> {
        let mut all = self.all();
        let going = all.get_mut(&id)?;
        if !matches!(going.stage, Stage::Ringing(_)) || !going.ringing.remove(&user) {
            return None;
        }
        going.declined.insert(user);
        self.tell([user], going.shown(id, Phase::Over), true);
        // Not sooner, or the caller would learn that the others don't hear it ring.
        if going.declined.len() >= going.others {
            going.stage = Stage::Waiting;
            self.tell([going.from], going.shown(id, Phase::Over), true);
        }
        Some(going.call_id)
    }

    /// Ends the ringing when its time is up, and takes in who may hear of the call now.
    fn check(&self, id: Uuid, wanted: &Wanted, now: OffsetDateTime) -> (Keep, Vec<Uuid>) {
        let mut all = self.all();
        let Some(going) = all.get_mut(&id) else { return (Keep::Nothing, Vec::new()) };
        let mut audience = wanted.audience(going.from);
        if going.stage != Stage::Answered {
            // Nothing was stored for someone who came in while it rings.
            audience.retain(|user| going.audience.contains(user));
        }
        let gone: Vec<Uuid> = going.audience.difference(&audience).copied().collect();
        let gone: Vec<Uuid> =
            gone.into_iter().filter(|user| !going.people.contains_key(user)).collect();
        let is_told = |user: &Uuid| going.seen_by(id, *user).is_some();
        let hearing: Vec<Uuid> = gone.iter().filter(|user| is_told(user)).copied().collect();
        let others = going.everyone();
        let come: Vec<Uuid> = audience.difference(&others).copied().collect();
        self.tell(hearing, going.shown(id, Phase::Over), true);
        let quiet: Vec<Uuid> = going
            .ringing
            .iter()
            .filter(|user| audience.contains(user) && !wanted.rings_for(**user))
            .copied()
            .collect();
        // They turned on "Do not disturb". The call still counts as missed.
        self.tell(quiet.iter().copied(), going.shown(id, Phase::Over), true);
        going.ringing.retain(|user| audience.contains(user) && !quiet.contains(user));
        going.audience = audience;
        going.others = wanted.others(going.from);
        match going.stage {
            Stage::Ringing(ends_at) if now >= ends_at => {
                going.stage = Stage::Waiting;
                going.ringing.clear();
                let to = going.missing().into_iter().chain([going.from]);
                self.tell(to, going.shown(id, Phase::Missed), true);
                return (Keep::Missed(going.call_id), gone);
            }
            Stage::Answered => self.tell(come, going.shown(id, Phase::Answered), true),
            _ => {}
        }
        (Keep::Nothing, gone)
    }

    /// What the people in a call do in it. Others hear of it if that changed.
    pub fn set_people(&self, id: Uuid, now: People) {
        let mut all = self.all();
        let Some(going) = all.get_mut(&id) else { return };
        let mut has_changed = false;
        // Who is in it comes from `follow`, which is never late.
        for (user, what) in &mut going.people {
            if let Some(now) = now.get(user).filter(|now| *now != what) {
                what.clone_from(now);
                has_changed = true;
            }
        }
        if has_changed && going.stage == Stage::Answered {
            self.tell(going.everyone(), going.shown(id, Phase::Answered), false);
        }
    }
}

/// Everyone in a conversation.
struct Wanted(Vec<Person>);

#[derive(sqlx::FromRow)]
struct Person {
    user_id: Uuid,
    /// They accepted the conversation, and nobody has closed it.
    takes_part: bool,
    /// They want to hear of something new here now.
    may_ring: bool,
    blocked: Vec<Uuid>,
}

impl Wanted {
    async fn find(db: &mut PgConnection, id: Uuid) -> Result<Self> {
        let found = sqlx::query_as(concat!(
            "SELECT p.user_id, p.accepted AND NOT ",
            is_closed!(),
            " AS takes_part, NOT u.do_not_disturb AND p.level = 'all' AS may_ring,
                 ARRAY(SELECT b.blocked_id FROM whisper_blocks b
                     JOIN conversation_people x ON x.user_id = b.blocked_id
                         AND x.conversation_id = c.id
                     WHERE b.user_id = p.user_id) AS blocked
             FROM conversations c JOIN conversation_people p ON p.conversation_id = c.id
             JOIN users u ON u.id = p.user_id
             WHERE c.id = $1 AND NOT p.declined"
        ))
        .bind(id)
        .fetch_all(db)
        .await?;
        Ok(Self(found))
    }

    fn audience(&self, from: Uuid) -> HashSet<Uuid> {
        let hears = |p: &&Person| p.user_id != from && p.takes_part && !p.blocked.contains(&from);
        self.0.iter().filter(hears).map(|p| p.user_id).collect()
    }

    fn rings_for(&self, user: Uuid) -> bool {
        self.0.iter().any(|p| p.user_id == user && p.may_ring)
    }

    fn others(&self, from: Uuid) -> usize {
        self.0.iter().filter(|p| p.user_id != from).count()
    }
}

/// Fails if joining would make others' devices ring too often.
pub fn check_pace(app: &App, user: Uuid, id: Uuid) -> Result<()> {
    if app.rings.has(id) { Ok(()) } else { app.limits.ring(user, id) }
}

/// No finer than the database, so that a call always has the same time.
fn now() -> OffsetDateTime {
    let now = OffsetDateTime::now_utc();
    now.replace_microsecond(now.microsecond()).unwrap_or(now)
}

/// Someone has joined the call of this conversation. If they are the first, it rings.
pub async fn start(app: &App, id: Uuid, from: Uuid) {
    if app.rings.has(id) || app.keys.people_in(id).iter().any(|user| *user != from) {
        return;
    }
    if let Err(error) = try_start(app, id, from).await {
        // The caller is in the call, and others can still join.
        tracing::warn!(?error, "could not make a private call ring");
    }
}

async fn try_start(app: &App, id: Uuid, from: Uuid) -> Result<()> {
    let mut tx = app.db.begin().await?;
    let wanted = Wanted::find(&mut tx, id).await?;
    let called_at = now();
    let audience = wanted.audience(from);
    let going = Going {
        call_id: Uuid::now_v7(),
        from,
        called_at,
        stage: Stage::Ringing(called_at + RINGS_FOR),
        ringing: audience.iter().filter(|user| wanted.rings_for(**user)).copied().collect(),
        audience,
        declined: HashSet::new(),
        others: wanted.others(from),
        people: People::default(),
    };
    // Already now, so that a restart of this server loses no call.
    let sessions: Vec<Uuid> = sqlx::query_scalar(
        "INSERT INTO direct_missed_calls (call_id, session_id, conversation_id, from_id, called_at)
         SELECT $1, m.session_id, $2, $3, $4 FROM direct_members m
         JOIN direct_devices d ON d.session_id = m.session_id
         WHERE m.conversation_id = $2 AND m.user_id = ANY($5)
         RETURNING session_id",
    )
    .bind(going.call_id)
    .bind(id)
    .bind(from)
    .bind(called_at)
    .bind(going.audience.iter().copied().collect::<Vec<_>>())
    .fetch_all(&mut *tx)
    .await?;
    sqlx::query(
        "DELETE FROM direct_missed_calls d USING (
             SELECT call_id, session_id,
                 row_number() OVER (PARTITION BY session_id ORDER BY called_at DESC) AS place
             FROM direct_missed_calls WHERE session_id = ANY($1)) old
         WHERE (d.call_id, d.session_id) = (old.call_id, old.session_id) AND old.place > $2",
    )
    .bind(sessions)
    .bind(MOST_MISSED)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    app.rings.start(id, going);
    Ok(())
}

/// Call this after each change to who is in the call of a conversation.
pub async fn follow(app: &App, id: Uuid, people: &HashSet<Uuid>) {
    let keep = app.rings.follow(id, people);
    if let Err(error) = store(&app.db, keep).await {
        tracing::warn!(?error, "could not store what became of a private call");
    }
}

async fn store(db: &PgPool, keep: Keep) -> Result<()> {
    let (query, call_id) = match keep {
        Keep::Nothing => return Ok(()),
        Keep::Forget(id) => ("DELETE FROM direct_missed_calls WHERE call_id = $1", id),
        Keep::Missed(id) => {
            ("UPDATE direct_missed_calls SET is_over = true WHERE call_id = $1", id)
        }
    };
    sqlx::query(query).bind(call_id).execute(db).await?;
    Ok(())
}

/// Looks once a second whether it has rung for long enough, and for whom it still may.
pub async fn check(app: &App, id: Uuid) -> Result<()> {
    if !app.rings.has(id) {
        return Ok(());
    }
    let mut db = app.db.acquire().await?;
    let wanted = Wanted::find(&mut db, id).await?;
    let (keep, gone) = app.rings.check(id, &wanted, OffsetDateTime::now_utc());
    if !gone.is_empty() {
        sqlx::query(
            "DELETE FROM direct_missed_calls m USING sessions s WHERE s.id = m.session_id
                 AND m.conversation_id = $1 AND NOT m.is_over AND s.user_id = ANY($2)",
        )
        .bind(id)
        .bind(gone)
        .execute(&mut *db)
        .await?;
    }
    drop(db);
    store(&app.db, keep).await
}

/// After a restart, what rang then has been missed.
pub async fn stop_all(db: &PgPool) -> Result<()> {
    sqlx::query("UPDATE direct_missed_calls SET is_over = true WHERE NOT is_over")
        .execute(db)
        .await?;
    Ok(())
}

/// Stops the ringing on all devices of this person. It does no harm if nothing rings.
pub async fn decline(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut db = app.db.acquire().await?;
    if may_call(&mut db, &[(id, caller.session_id)]).await?.is_empty() {
        return Err(Error::NotFound);
    }
    drop(db);
    if !app.rings.has(id) {
        return Ok(StatusCode::NO_CONTENT);
    }
    let work = async {
        let Some(call_id) = app.rings.decline(id, caller.user_id) else { return Ok(()) };
        sqlx::query(
            "DELETE FROM direct_missed_calls m USING sessions s
             WHERE s.id = m.session_id AND m.call_id = $1 AND s.user_id = $2",
        )
        .bind(call_id)
        .bind(caller.user_id)
        .execute(&app.db)
        .await?;
        Ok(())
    };
    let done: Result<()> = app.keys.hold(Room::Conversation(id), work).await;
    done?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
pub struct Have {
    call_id: Uuid,
}

/// This device has stored that this call was missed.
pub async fn have(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Have>,
) -> Result<StatusCode> {
    sqlx::query(
        "DELETE FROM direct_missed_calls
         WHERE (call_id, session_id, conversation_id) = ($1, $2, $3) AND is_over",
    )
    .bind(body.call_id)
    .bind(caller.session_id)
    .bind(id)
    .execute(&app.db)
    .await?;
    Ok(StatusCode::NO_CONTENT)
}

/// The person has opened the conversation, so their phones forget what they missed there.
pub async fn mark_seen(db: &mut PgConnection, user: Uuid, id: Uuid) -> Result<bool> {
    let done = sqlx::query(
        "UPDATE direct_missed_calls m SET seen = true FROM sessions s
         WHERE s.id = m.session_id AND s.user_id = $1 AND m.conversation_id = $2
             AND m.is_over AND NOT m.seen",
    )
    .bind(user)
    .bind(id)
    .execute(db)
    .await?;
    Ok(done.rows_affected() > 0)
}

/// What to tell a device of a call. `None` if it can't take part, or not any more.
pub async fn about(db: &mut PgConnection, caller: Caller, call: &Shown) -> Result<Option<Shown>> {
    let may = match call.state {
        Phase::Ringing | Phase::Answered => {
            !may_call(db, &[(call.conversation_id, caller.session_id)]).await?.is_empty()
        }
        // It has to stop ringing, also if it was just taken out.
        Phase::Over | Phase::Missed => news::takes_part(db, caller).await?,
    };
    Ok(may.then(|| call.clone()))
}

#[derive(sqlx::FromRow)]
struct Missed {
    call_id: Uuid,
    conversation_id: Uuid,
    from_id: Uuid,
    called_at: OffsetDateTime,
}

/// What goes on now, and what this device has to hear of still, for when it connects.
pub async fn standing(app: &App, db: &mut PgConnection, caller: Caller) -> Result<Vec<Shown>> {
    let missed: Vec<Missed> = sqlx::query_as(
        "SELECT call_id, conversation_id, from_id, called_at FROM direct_missed_calls
         WHERE session_id = $1 AND is_over ORDER BY called_at, call_id",
    )
    .bind(caller.session_id)
    .fetch_all(&mut *db)
    .await?;
    let missed = missed.into_iter().map(|call| Shown {
        conversation_id: call.conversation_id,
        call_id: call.call_id,
        from: call.from_id,
        state: Phase::Missed,
        called_at: call.called_at,
        ends_at: None,
        people: People::default(),
    });
    let mut shown: Vec<Shown> = missed.collect();
    for call in app.rings.seen_by(caller.user_id) {
        shown.extend(about(db, caller, &call).await?);
    }
    Ok(shown)
}

/// What a phone in the background shows of a call.
#[derive(Clone, PartialEq, Serialize)]
pub struct Notice {
    conversation_id: Uuid,
    kind: Kind,
    call_id: Uuid,
    from: Uuid,
    from_name: String,
    state: Phase,
    #[serde(with = "time::serde::rfc3339")]
    called_at: OffsetDateTime,
    #[serde(skip_serializing_if = "Option::is_none", with = "time::serde::rfc3339::option")]
    ends_at: Option<OffsetDateTime>,
}

/// The calls that ring now, and those that were missed in the last day. Neither with "Do not
/// disturb" or for a muted conversation.
pub async fn notices(app: &App, db: &mut PgConnection, caller: Caller) -> Result<Vec<Notice>> {
    let ringing = app.rings.seen_by(caller.user_id).into_iter();
    let ringing: Vec<Shown> = ringing
        .filter(|call| call.state == Phase::Ringing && call.from != caller.user_id)
        .collect();
    let mut notices = Vec::new();
    for call in ringing {
        if about(db, caller, &call).await?.is_none() {
            continue;
        }
        let (kind, from_name): (Kind, String) = sqlx::query_as(
            "SELECT c.kind, u.display_name FROM conversations c, users u
             WHERE c.id = $1 AND u.id = $2",
        )
        .bind(call.conversation_id)
        .bind(call.from)
        .fetch_one(&mut *db)
        .await?;
        let Shown { conversation_id, call_id, from, state, called_at, ends_at, .. } = call;
        notices.push(Notice {
            conversation_id,
            kind,
            call_id,
            from,
            from_name,
            state,
            called_at,
            ends_at,
        });
    }
    let missed: Vec<(Uuid, Kind, Uuid, Uuid, String, OffsetDateTime)> = sqlx::query_as(
        "SELECT c.id, c.kind, m.call_id, m.from_id, a.display_name, m.called_at
         FROM direct_missed_calls m JOIN conversations c ON c.id = m.conversation_id
         JOIN conversation_people p ON p.conversation_id = c.id AND p.user_id = $1
         JOIN users u ON u.id = p.user_id AND NOT u.do_not_disturb
         JOIN users a ON a.id = m.from_id
         WHERE m.session_id = $2 AND m.is_over AND NOT m.seen AND NOT p.declined
             AND p.level = 'all' AND m.called_at > now() - interval '1 day'
             AND NOT EXISTS (SELECT FROM whisper_blocks b
                 WHERE b.user_id = $1 AND b.blocked_id = m.from_id)
         ORDER BY m.called_at DESC, m.call_id LIMIT 20",
    )
    .bind(caller.user_id)
    .bind(caller.session_id)
    .fetch_all(db)
    .await?;
    notices.extend(missed.into_iter().map(
        |(conversation_id, kind, call_id, from, from_name, called_at)| Notice {
            conversation_id,
            kind,
            call_id,
            from,
            from_name,
            state: Phase::Missed,
            called_at,
            ends_at: None,
        },
    ));
    Ok(notices)
}

/// Whether a phone in the background has to look at its calls now.
pub fn concerns_phone(told: &Told, user: Uuid) -> bool {
    told.is_new && told.to.contains(&user)
}

#[cfg(test)]
mod tests {
    use super::*;

    const LATER: time::Duration = time::Duration::seconds(45);

    fn person(user_id: Uuid) -> Person {
        Person { user_id, takes_part: true, may_ring: true, blocked: Vec::new() }
    }

    fn call(rings: &Rings, wanted: &Wanted, from: Uuid) -> (Uuid, OffsetDateTime) {
        let (id, called_at) = (Uuid::new_v4(), OffsetDateTime::now_utc());
        let audience = wanted.audience(from);
        let ringing = audience.iter().filter(|user| wanted.rings_for(**user)).copied();
        let going = Going {
            call_id: Uuid::new_v4(),
            from,
            called_at,
            stage: Stage::Ringing(called_at + RINGS_FOR),
            ringing: ringing.collect(),
            audience,
            declined: HashSet::new(),
            others: wanted.others(from),
            people: People::default(),
        };
        rings.start(id, going);
        rings.follow(id, &HashSet::from([from]));
        (id, called_at)
    }

    /// What someone was told last.
    fn last(told: &mut broadcast::Receiver<Arc<Told>>) -> HashMap<Uuid, Phase> {
        let mut last = HashMap::new();
        while let Ok(news) = told.try_recv() {
            last.extend(news.to.iter().map(|user| (*user, news.call.state)));
        }
        last
    }

    #[test]
    fn it_stops_after_a_while_and_the_caller_never_learns_why() {
        let [ann, tess, quiet, stranger, blocker] = [(); 5].map(|()| Uuid::new_v4());
        let mut wanted = Wanted([ann, tess, quiet, stranger, blocker].map(person).into());
        wanted.0[2].may_ring = false;
        wanted.0[3].takes_part = false;
        wanted.0[4].blocked = vec![ann];
        let rings = Rings::default();
        let mut told = rings.told.subscribe();
        let (id, at) = call(&rings, &wanted, ann);
        let ringing = HashMap::from([(ann, Phase::Ringing), (tess, Phase::Ringing)]);
        assert_eq!(last(&mut told), ringing);

        // Those who hear nothing also have nothing to decline.
        assert!(rings.decline(id, quiet).is_none() && rings.decline(id, stranger).is_none());
        // The caller has to wait like everyone whom nobody answers.
        assert!(rings.decline(id, tess).is_some());
        assert_eq!(last(&mut told), HashMap::from([(tess, Phase::Over)]));
        assert_eq!(rings.check(id, &wanted, at + LATER / 2).0, Keep::Nothing);
        assert!(last(&mut told).is_empty());
        assert!(matches!(rings.check(id, &wanted, at + LATER).0, Keep::Missed(_)));
        let missed = HashMap::from([(ann, Phase::Missed), (quiet, Phase::Missed)]);
        assert_eq!(last(&mut told), missed);
        assert!(rings.seen_by(ann).is_empty());

        // Someone can still come while the caller is there.
        assert_eq!(rings.follow(id, &HashSet::from([ann, tess])), Keep::Nothing);
        assert_eq!(last(&mut told)[&quiet], Phase::Answered);
    }

    #[test]
    fn it_stops_for_whoever_may_not_hear_it_any_more() {
        let [ann, tess, bob] = [(); 3].map(|()| Uuid::new_v4());
        let mut wanted = Wanted([ann, tess, bob].map(person).into());
        let rings = Rings::default();
        let mut told = rings.told.subscribe();
        let (id, at) = call(&rings, &wanted, ann);
        last(&mut told);
        wanted.0[1].blocked = vec![ann];
        wanted.0[2].may_ring = false;
        let (keep, gone) = rings.check(id, &wanted, at);
        assert_eq!((keep, gone), (Keep::Nothing, vec![tess]));
        // Someone who comes now hears nothing of it, because nothing was stored for them.
        wanted.0.push(person(Uuid::new_v4()));
        rings.check(id, &wanted, at);
        let over = HashMap::from([(tess, Phase::Over), (bob, Phase::Over)]);
        assert_eq!(last(&mut told), over);
        // Only the one who still wants to hear from Ann has missed it.
        rings.follow(id, &HashSet::new());
        let missed = HashMap::from([(ann, Phase::Over), (bob, Phase::Missed)]);
        assert_eq!(last(&mut told), missed);
    }

    #[test]
    fn whoever_comes_into_a_group_later_hears_of_its_call() {
        let [ann, tess, bob] = [(); 3].map(|()| Uuid::new_v4());
        let mut wanted = Wanted([ann, tess].map(person).into());
        let rings = Rings::default();
        let (id, at) = call(&rings, &wanted, ann);
        assert!(matches!(rings.follow(id, &HashSet::from([ann, tess])), Keep::Forget(_)));
        let mut told = rings.told.subscribe();
        rings.check(id, &wanted, at + LATER);
        assert!(last(&mut told).is_empty());
        wanted.0.push(person(bob));
        rings.check(id, &wanted, at + LATER);
        assert_eq!(last(&mut told), HashMap::from([(bob, Phase::Answered)]));
        assert_eq!(rings.seen_by(bob).len(), 1);
    }
}
