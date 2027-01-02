//! What a server can ask of people who join: to accept its rules, to wait until a moderator lets
//! them in, and to only read for a while. Each is off at first.
//!
//! Until someone is in, they are no member. That keeps them out of everything without a check of
//! its own anywhere else. `access` takes care of the time before they can write.

use std::collections::HashMap;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    deletion,
    error::{Error, Result, invalid},
    events::{self, Event, Personal},
    extract::{Json, Path},
    invites, lockdown,
    log::Entry,
    overrides,
    permissions::Permissions,
    roles, text,
};

type State = axum::extract::State<App>;

const RULES_CHARS: usize = 4000;
const RULES_LINES: usize = 200;
const QUESTION_CHARS: usize = 200;
const ANSWER_CHARS: usize = 300;
const ANSWER_LINES: usize = 10;
/// A day.
const MAX_WAIT: i32 = 24 * 60;
/// How long a request stays, and then that someone was refused.
const REQUEST_DAYS: i32 = 14;
/// How long someone who used an invite has to accept the rules and ask.
const SILENT_DAYS: i32 = 1;
const REFUSED_DAYS: i32 = 7;
/// The most people who ask to be let in to one server, and the most who used an invite and did not
/// ask yet. Moderators can't see those, so they never take the place of someone who asks. Letting
/// them all in at once has to work.
const MOST: i64 = 500;
const MOST_SILENT: i64 = 2000;
const PAGE: i64 = 100;

const RULES_NEEDED: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "rules_needed",
    "This server has rules to accept. Update Null9 to join.",
);
const APPROVAL_NEEDED: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "approval_needed",
    "A moderator has to let you in first. Try again later.",
);
const NOT_LET_IN: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "not_let_in",
    "You were not let in. You can ask again in a few days.",
);
const RULES_CHANGED: Error = Error::Refused(
    StatusCode::CONFLICT,
    "rules_changed",
    "The rules have just changed. Read them again.",
);
const FULL: Error =
    Error::Conflict("Too many people are waiting to join this server. Try again later.");

/// What the server asks.
#[derive(Clone, Serialize, sqlx::FromRow)]
pub struct Checks {
    has_rules: bool,
    /// Left out for members who can't change them, while they are off.
    rules: String,
    #[serde(skip)]
    rules_id: Uuid,
    needs_approval: bool,
    question: String,
    /// Null for none.
    wait_minutes: Option<i32>,
}

impl Checks {
    fn none() -> Self {
        Self {
            has_rules: false,
            rules: String::new(),
            rules_id: Uuid::nil(),
            needs_approval: false,
            question: String::new(),
            wait_minutes: None,
        }
    }

    async fn load(db: &mut PgConnection, server_id: Uuid) -> Result<Self> {
        let found = sqlx::query_as(
            "SELECT has_rules, rules, rules_id, needs_approval, question, wait_minutes
             FROM newcomer_checks WHERE server_id = $1",
        )
        .bind(server_id)
        .fetch_optional(db)
        .await?;
        Ok(found.unwrap_or_else(Self::none))
    }
}

/// Which checks are on, for every member.
#[derive(Serialize)]
pub struct Summary {
    has_rules: bool,
    needs_approval: bool,
    wait_minutes: Option<i32>,
}

pub async fn summary(db: &mut PgConnection, server_id: Uuid) -> Result<Summary> {
    let Checks { has_rules, needs_approval, wait_minutes, .. } =
        Checks::load(db, server_id).await?;
    Ok(Summary { has_rules, needs_approval, wait_minutes })
}

/// Where someone is on their way in.
#[derive(Clone, Copy, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Step {
    /// They have to accept the rules.
    Rules,
    /// They can ask to be let in.
    Ask,
    Waiting,
    Refused,
    In,
}

impl Step {
    /// What an app shows that knows nothing of this. `None` for someone who is in.
    fn refusal(self) -> Option<Error> {
        match self {
            Step::Rules => Some(RULES_NEEDED),
            Step::Ask | Step::Waiting => Some(APPROVAL_NEEDED),
            Step::Refused => Some(NOT_LET_IN),
            Step::In => None,
        }
    }
}

/// Someone who used an invite.
#[derive(sqlx::FromRow)]
struct Newcomer {
    user_id: Uuid,
    invite_id: Option<Uuid>,
    invited_by: Option<Uuid>,
    role_id: Option<Uuid>,
    skips_approval: bool,
    rules_accepted_at: Option<OffsetDateTime>,
    asked_at: Option<OffsetDateTime>,
    refused_at: Option<OffsetDateTime>,
    expires_at: OffsetDateTime,
}

impl Newcomer {
    /// `is_vouched` says whether their invite lets them in without a moderator.
    fn step(&self, checks: &Checks, is_vouched: bool) -> Step {
        // Once someone asked, a moderator decides.
        let needs_approval = checks.needs_approval && (self.asked_at.is_some() || !is_vouched);
        if self.refused_at.is_some() {
            Step::Refused
        // Rules from after someone asked don't send them back.
        } else if checks.has_rules && self.rules_accepted_at.is_none() && self.asked_at.is_none() {
            Step::Rules
        } else if !needs_approval {
            Step::In
        } else if self.asked_at.is_some() {
            Step::Waiting
        } else {
            Step::Ask
        }
    }
}

macro_rules! select_newcomers {
    ($rest:literal) => {
        concat!(
            "SELECT user_id, invite_id, invited_by, role_id, skips_approval, rules_accepted_at,
                 asked_at, refused_at, expires_at
             FROM newcomers WHERE server_id = $1 AND expires_at > clock_timestamp()",
            $rest
        )
    };
}

async fn find(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<Option<Newcomer>> {
    Ok(sqlx::query_as(select_newcomers!(" AND user_id = $2"))
        .bind(server_id)
        .bind(user_id)
        .fetch_optional(db)
        .await?)
}

/// Whether whoever made the invite may let people in at this moment.
async fn vouches(db: &mut PgConnection, server_id: Uuid, maker: Option<Uuid>) -> Result<bool> {
    let Some(maker) = maker else { return Ok(false) };
    let access = Access::find(db, server_id, maker).await?;
    Ok(access.is_some_and(|access| access.server.contains(Permissions::LET_IN_MEMBERS)))
}

async fn is_vouched(db: &mut PgConnection, server_id: Uuid, newcomer: &Newcomer) -> Result<bool> {
    Ok(newcomer.skips_approval && vouches(db, server_id, newcomer.invited_by).await?)
}

async fn step_of(
    db: &mut PgConnection,
    server_id: Uuid,
    checks: &Checks,
    newcomer: &Newcomer,
) -> Result<Step> {
    let is_vouched = is_vouched(db, server_id, newcomer).await?;
    Ok(newcomer.step(checks, is_vouched))
}

// Joining.

/// Where an invite led someone.
#[derive(Serialize)]
pub struct Arrived {
    pub server_id: Uuid,
    step: Step,
}

impl Arrived {
    pub fn is_in(server_id: Uuid) -> Self {
        Self { server_id, step: Step::In }
    }

    /// For an app that knows nothing of this. Call it after saving.
    pub fn or_refusal(self) -> Result<Self> {
        self.step.refusal().map_or(Ok(self), Err)
    }
}

/// Uses up the invite for someone who is no member, and lets them in if nothing is asked of them.
/// Lock the server first, and rule out bans and a lockdown. `knows_checks` is false for an app
/// that can't ask to be let in, so this does it.
pub async fn arrive(
    db: &mut PgConnection,
    server_id: Uuid,
    user_id: Uuid,
    code: &str,
    knows_checks: bool,
) -> Result<Arrived> {
    let checks = Checks::load(db, server_id).await?;
    let known = find(db, server_id, user_id).await?;
    let is_known = known.is_some();
    let had_asked = known.as_ref().is_some_and(|known| known.asked_at.is_some());
    let newcomer = match known {
        Some(known) => {
            let step = step_of(db, server_id, &checks, &known).await?;
            // Another invite helps only if it makes the waiting unnecessary.
            let helps = matches!(step, Step::Ask | Step::Waiting)
                && match invites::vouching_maker(db, code).await? {
                    Some(maker) => vouches(db, server_id, Some(maker)).await?,
                    None => false,
                };
            match helps {
                true => use_invite(db, server_id, user_id, code).await?,
                false => known,
            }
        }
        None => {
            // One that has run out is still there for up to an hour.
            forget(db, server_id, user_id).await?;
            let silent: i64 = sqlx::query_scalar(
                "SELECT count(*) FROM newcomers WHERE server_id = $1 AND asked_at IS NULL
                     AND refused_at IS NULL AND expires_at > clock_timestamp()",
            )
            .bind(server_id)
            .fetch_one(&mut *db)
            .await?;
            if silent >= MOST_SILENT {
                return Err(FULL);
            }
            use_invite(db, server_id, user_id, code).await?
        }
    };
    let mut step = step_of(db, server_id, &checks, &newcomer).await?;
    if step == Step::Ask && !knows_checks {
        ask_for(db, server_id, user_id, "", "").await?;
        step = Step::Waiting;
    }
    if step == Step::In {
        enter(db, server_id, newcomer, &checks, false).await?;
    }
    // Joining at once is told in another way.
    if is_known || step != Step::In {
        tell_newcomer(db, server_id, user_id).await?;
    }
    // Another invite made the request unnecessary.
    if had_asked && step != Step::Waiting {
        tell_moderators(db, server_id, false).await?;
    }
    Ok(Arrived { server_id, step })
}

/// Saves what the invite says about them, in place of an earlier one.
async fn use_invite(
    db: &mut PgConnection,
    server_id: Uuid,
    user_id: Uuid,
    code: &str,
) -> Result<Newcomer> {
    let used = invites::use_up(db, code).await?;
    let newcomer = sqlx::query_as(
        "INSERT INTO newcomers
             (server_id, user_id, invite_id, invited_by, role_id, skips_approval, expires_at)
         VALUES ($1, $2, $3, $4, $5, $6, clock_timestamp() + make_interval(days => $7))
         ON CONFLICT (server_id, user_id) DO UPDATE SET invite_id = excluded.invite_id,
             invited_by = excluded.invited_by, role_id = excluded.role_id,
             skips_approval = excluded.skips_approval, expires_at = excluded.expires_at, asked_at = NULL, question = '',
             answer = ''
         RETURNING user_id, invite_id, invited_by, role_id, skips_approval, rules_accepted_at,
             asked_at, refused_at, expires_at",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(used.id)
    .bind(used.created_by)
    .bind(used.role_id)
    .bind(used.skips_approval)
    .bind(SILENT_DAYS)
    .fetch_one(db)
    .await?;
    Ok(newcomer)
}

/// Makes them a member. Lock the server first, and keep their account from being deleted.
/// `had_to_wait` is for someone who is not looking at this moment.
async fn enter(
    db: &mut PgConnection,
    server_id: Uuid,
    newcomer: Newcomer,
    checks: &Checks,
    had_to_wait: bool,
) -> Result<()> {
    let Newcomer { user_id, invite_id, invited_by, role_id, .. } = newcomer;
    forget(db, server_id, user_id).await?;
    let seq = events::emit(db, server_id, Event::MemberJoined(user_id)).await?;
    sqlx::query(
        "INSERT INTO members
             (server_id, user_id, joined_seq, rules_accepted_at, writes_at, let_in_at, welcome_due)
         VALUES ($1, $2, $3, $4, clock_timestamp() + make_interval(mins => $5),
             CASE WHEN $6 THEN now() END,
             EXISTS (SELECT FROM welcome WHERE server_id = $1 AND is_on))",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(seq)
    .bind(newcomer.rules_accepted_at)
    .bind(checks.wait_minutes)
    .bind(had_to_wait)
    .execute(&mut *db)
    .await?;
    let entry = Entry::new("member_joined").person(invited_by).detail("invite_id", invite_id);
    entry.add_by(db, server_id, Some(user_id)).await?;
    if let (Some(role_id), Some(invite_id)) = (role_id, invite_id) {
        let maker = match invited_by {
            Some(id) => Access::find(db, server_id, id).await?,
            None => None,
        };
        roles::give_by_invite(db, server_id, maker.as_ref(), role_id, user_id, invite_id).await?;
    }
    events::wake_user(db, user_id).await
}

/// What the person sees of a server that they are on their way into, and nothing else of it.
#[derive(Serialize)]
pub struct Joining {
    server_id: Uuid,
    server_name: String,
    step: Step,
    /// Only while they have to accept them.
    #[serde(skip_serializing_if = "Option::is_none")]
    rules: Option<Rules>,
    /// What moderators want to know, if anything. Only before they ask.
    #[serde(skip_serializing_if = "String::is_empty")]
    question: String,
    /// Until when this stays. For someone who was refused: when they can ask again.
    #[serde(with = "time::serde::rfc3339::option")]
    until: Option<OffsetDateTime>,
}

#[derive(Serialize)]
struct Rules {
    id: Uuid,
    text: String,
}

async fn shown(
    db: &mut PgConnection,
    server_id: Uuid,
    server_name: String,
    newcomer: &Newcomer,
) -> Result<Joining> {
    let checks = Checks::load(db, server_id).await?;
    let step = match step_of(db, server_id, &checks, newcomer).await? {
        // Whoever made their invite may let people in again. Asking gets them in.
        Step::In => Step::Ask,
        step => step,
    };
    Ok(Joining {
        server_id,
        server_name,
        step,
        rules: (step == Step::Rules).then_some(Rules { id: checks.rules_id, text: checks.rules }),
        question: if step == Step::Ask { checks.question } else { String::new() },
        until: Some(newcomer.expires_at),
    })
}

/// All servers that the caller is on their way into, and those that just let them in.
pub async fn joining(app: State, caller: Caller) -> Result<Json<Vec<Joining>>> {
    let mut db = app.db.acquire().await?;
    let servers: Vec<(Uuid, String)> = sqlx::query_as(
        "SELECT s.id, s.name FROM newcomers n JOIN servers s ON s.id = n.server_id
         WHERE n.user_id = $1 AND n.expires_at > clock_timestamp() ORDER BY s.id",
    )
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    let mut all = Vec::new();
    for (server_id, name) in servers {
        // It may have been decided meanwhile.
        if let Some(newcomer) = find(&mut db, server_id, caller.user_id).await? {
            all.push(shown(&mut db, server_id, name, &newcomer).await?);
        }
    }
    for LetIn { server_id, server_name, .. } in let_in_lately(&mut db, caller.user_id).await? {
        all.push(joined(server_id, server_name));
    }
    Ok(Json(all))
}

fn joined(server_id: Uuid, server_name: String) -> Joining {
    let (rules, question, until) = (None, String::new(), None);
    Joining { server_id, server_name, step: Step::In, rules, question, until }
}

/// Instead of `NotFound`, for someone who is on their way into this server.
pub async fn refusal(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<Error> {
    let Some(newcomer) = find(db, server_id, user_id).await? else { return Ok(Error::NotFound) };
    let checks = Checks::load(db, server_id).await?;
    let step = step_of(db, server_id, &checks, &newcomer).await?;
    Ok(step.refusal().unwrap_or(APPROVAL_NEEDED))
}

/// Locks the server for someone who is on their way into it.
async fn lock_own(
    db: &mut PgConnection,
    server_id: Uuid,
    caller: Caller,
) -> Result<(Newcomer, Checks)> {
    // Checked before the lock as well, so that outsiders can't make members wait.
    find(db, server_id, caller.user_id).await?.ok_or(Error::NotFound)?;
    events::lock_server(db, server_id).await?;
    deletion::hold_off(db, caller.user_id).await?;
    let newcomer = find(db, server_id, caller.user_id).await?.ok_or(Error::NotFound)?;
    Ok((newcomer, Checks::load(db, server_id).await?))
}

/// What the caller's own request led to.
async fn outcome(db: &mut PgConnection, server_id: Uuid, caller: Caller) -> Result<Json<Joining>> {
    let name: String = sqlx::query_scalar("SELECT name FROM servers WHERE id = $1")
        .bind(server_id)
        .fetch_one(&mut *db)
        .await?;
    Ok(Json(match find(db, server_id, caller.user_id).await? {
        Some(newcomer) => shown(db, server_id, name, &newcomer).await?,
        None => joined(server_id, name),
    }))
}

#[derive(Deserialize)]
pub struct Accept {
    /// Which rules the person read.
    rules_id: Uuid,
}

/// Answers where they are now, also when there was nothing to accept any more.
pub async fn accept_rules(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Accept>,
) -> Result<Json<Joining>> {
    let mut tx = app.db.begin().await?;
    let (mut newcomer, checks) = lock_own(&mut tx, server_id, caller).await?;
    if step_of(&mut tx, server_id, &checks, &newcomer).await? == Step::Rules {
        if body.rules_id != checks.rules_id {
            return Err(RULES_CHANGED);
        }
        lockdown::require_open_for_newcomers(&mut tx, server_id).await?;
        newcomer.rules_accepted_at = sqlx::query_scalar(
            "UPDATE newcomers SET rules_accepted_at = now()
             WHERE server_id = $1 AND user_id = $2 RETURNING rules_accepted_at",
        )
        .bind(server_id)
        .bind(caller.user_id)
        .fetch_one(&mut *tx)
        .await?;
        if step_of(&mut tx, server_id, &checks, &newcomer).await? == Step::In {
            enter(&mut tx, server_id, newcomer, &checks, false).await?;
        }
        tell_newcomer(&mut tx, server_id, caller.user_id).await?;
    }
    let now = outcome(&mut tx, server_id, caller).await?;
    tx.commit().await?;
    Ok(now)
}

#[derive(Deserialize)]
pub struct Ask {
    #[serde(default)]
    answer: String,
}

/// Asks to be let in. Answers where they are now, also when they had asked already.
pub async fn ask(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Ask>,
) -> Result<Json<Joining>> {
    let answer = text::lines("The answer", &body.answer, ANSWER_CHARS, ANSWER_LINES)?;
    let mut tx = app.db.begin().await?;
    let (newcomer, checks) = lock_own(&mut tx, server_id, caller).await?;
    let step = step_of(&mut tx, server_id, &checks, &newcomer).await?;
    if step == Step::In {
        lockdown::require_open_for_newcomers(&mut tx, server_id).await?;
        enter(&mut tx, server_id, newcomer, &checks, false).await?;
        tell_newcomer(&mut tx, server_id, caller.user_id).await?;
    } else if step == Step::Ask {
        lockdown::require_open_for_newcomers(&mut tx, server_id).await?;
        // Without a question there is nothing to answer.
        let answer = if checks.question.is_empty() { "" } else { &answer };
        ask_for(&mut tx, server_id, caller.user_id, &checks.question, answer).await?;
        tell_newcomer(&mut tx, server_id, caller.user_id).await?;
    }
    let now = outcome(&mut tx, server_id, caller).await?;
    tx.commit().await?;
    Ok(now)
}

async fn ask_for(
    db: &mut PgConnection,
    server_id: Uuid,
    user_id: Uuid,
    question: &str,
    answer: &str,
) -> Result<()> {
    if waiting(db, server_id).await? >= MOST {
        return Err(FULL);
    }
    sqlx::query(
        "UPDATE newcomers SET asked_at = now(), question = $3, answer = $4,
             expires_at = clock_timestamp() + make_interval(days => $5)
         WHERE server_id = $1 AND user_id = $2",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(question)
    .bind(answer)
    .bind(REQUEST_DAYS)
    .execute(&mut *db)
    .await?;
    // Not for each of them, or a raid would ring every moderator's phone without end.
    let told = sqlx::query(
        "UPDATE newcomer_checks SET told_at = now()
         WHERE server_id = $1 AND (told_at IS NULL OR told_at < now() - interval '1 hour')",
    )
    .bind(server_id)
    .execute(&mut *db)
    .await?;
    tell_moderators(db, server_id, told.rows_affected() > 0).await
}

/// The caller doesn't want to join after all. The invite stays used up.
pub async fn take_back(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (newcomer, _) = lock_own(&mut tx, server_id, caller).await?;
    if newcomer.refused_at.is_some() {
        // Otherwise they could ask again at once.
        return Err(Error::Conflict("That was decided already."));
    }
    forget(&mut tx, server_id, caller.user_id).await?;
    tell_newcomer(&mut tx, server_id, caller.user_id).await?;
    if newcomer.asked_at.is_some() {
        tell_moderators(&mut tx, server_id, false).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// The person knows that they were let in.
pub async fn seen(app: State, caller: Caller, Path(server_id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let changed = sqlx::query(
        "UPDATE members SET let_in_at = NULL
         WHERE server_id = $1 AND user_id = $2 AND let_in_at IS NOT NULL",
    )
    .bind(server_id)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() > 0 {
        tell_newcomer(&mut tx, server_id, caller.user_id).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Returns whether there was anything.
async fn forget(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<bool> {
    let gone = sqlx::query("DELETE FROM newcomers WHERE server_id = $1 AND user_id = $2")
        .bind(server_id)
        .bind(user_id)
        .execute(db)
        .await?;
    Ok(gone.rows_affected() > 0)
}

/// For an invite that was just deleted: whoever used it and is not in yet needs a moderator now.
pub async fn invite_deleted(db: &mut PgConnection, invite_id: Uuid) -> Result<()> {
    sqlx::query("UPDATE newcomers SET skips_approval = false WHERE invite_id = $1")
        .bind(invite_id)
        .execute(db)
        .await?;
    Ok(())
}

/// The same for all invites of someone who left the server.
pub async fn maker_left(db: &mut PgConnection, server_id: Uuid, maker: Uuid) -> Result<()> {
    sqlx::query(
        "UPDATE newcomers SET skips_approval = false WHERE server_id = $1 AND invited_by = $2",
    )
    .bind(server_id)
    .bind(maker)
    .execute(db)
    .await?;
    Ok(())
}

/// For someone who was just banned. Returns whether they were on their way in.
pub async fn banned(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<bool> {
    let was_waiting = forget(db, server_id, user_id).await?;
    if was_waiting {
        tell_newcomer(db, server_id, user_id).await?;
        tell_moderators(db, server_id, false).await?;
    }
    Ok(was_waiting)
}

// Letting people in.

#[derive(Serialize)]
pub struct Waiting {
    /// The oldest first, 100 at most.
    people: Vec<Person>,
    /// How many there are in all.
    count: i64,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Person {
    user_id: Uuid,
    username: String,
    display_name: String,
    picture: Option<Uuid>,
    #[serde(with = "time::serde::rfc3339")]
    asked_at: OffsetDateTime,
    /// When the request is deleted.
    #[serde(with = "time::serde::rfc3339")]
    until: OffsetDateTime,
    question: String,
    answer: String,
    /// The role that comes with the invite.
    role_id: Option<Uuid>,
    /// Both null for someone who can't see the invite.
    invite_id: Option<Uuid>,
    invited_by: Option<Uuid>,
}

/// How many people a moderator has to let in.
async fn waiting(db: &mut PgConnection, server_id: Uuid) -> Result<i64> {
    let count = sqlx::query_scalar(
        "SELECT count(*) FROM newcomers WHERE server_id = $1 AND asked_at IS NOT NULL
             AND refused_at IS NULL AND expires_at > clock_timestamp()",
    )
    .bind(server_id)
    .fetch_one(db)
    .await?;
    Ok(count)
}

pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Waiting>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::LET_IN_MEMBERS)?;
    let people = sqlx::query_as(
        "SELECT n.user_id, u.username, u.display_name, p.id AS picture, n.asked_at,
             n.expires_at AS until, n.question, n.answer, n.role_id,
             CASE WHEN $2 OR n.invited_by = $3 THEN n.invite_id END AS invite_id,
             CASE WHEN $2 OR n.invited_by = $3 THEN n.invited_by END AS invited_by
         FROM newcomers n JOIN users u ON u.id = n.user_id
         LEFT JOIN pictures p ON p.user_id = n.user_id
         WHERE n.server_id = $1 AND n.asked_at IS NOT NULL AND n.refused_at IS NULL
             AND n.expires_at > clock_timestamp()
         ORDER BY n.asked_at, n.user_id LIMIT $4",
    )
    .bind(server_id)
    .bind(access.server.contains(Permissions::MANAGE_INVITES))
    .bind(caller.user_id)
    .bind(PAGE)
    .fetch_all(&mut *db)
    .await?;
    let count = waiting(&mut db, server_id).await?;
    Ok(Json(Waiting { people, count }))
}

/// Whether the caller may see this picture because its owner asks them to be let in.
pub async fn shows_picture(db: &mut PgConnection, picture: Uuid, caller: Caller) -> Result<bool> {
    let servers: Vec<Uuid> = sqlx::query_scalar(
        "SELECT n.server_id FROM pictures p JOIN newcomers n ON n.user_id = p.user_id
         JOIN members m ON m.server_id = n.server_id AND m.user_id = $2
         WHERE p.id = $1 AND n.asked_at IS NOT NULL AND n.refused_at IS NULL
             AND n.expires_at > clock_timestamp()",
    )
    .bind(picture)
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    for server_id in servers {
        if vouches(db, server_id, Some(caller.user_id)).await? {
            return Ok(true);
        }
    }
    Ok(false)
}

/// Locks the server and finds someone who waits. If someone else decided already, this says how.
async fn lock_waiting(
    db: &mut PgConnection,
    server_id: Uuid,
    caller: Caller,
    user_id: Uuid,
) -> Result<(Access, Newcomer)> {
    const LET_IN: Error = Error::Refused(
        StatusCode::CONFLICT,
        "already_let_in",
        "Someone else has just let this person in.",
    );
    const REFUSED: Error = Error::Refused(
        StatusCode::CONFLICT,
        "already_refused",
        "Someone else has just refused this person.",
    );
    let access = overrides::lock(db, server_id, caller).await?;
    access.require(Permissions::LET_IN_MEMBERS)?;
    if Access::find(db, server_id, user_id).await?.is_some() {
        return Err(LET_IN);
    }
    let newcomer = find(db, server_id, user_id).await?.ok_or(Error::NotFound)?;
    if newcomer.refused_at.is_some() {
        return Err(REFUSED);
    }
    // Nobody can know of someone who has not asked yet.
    if newcomer.asked_at.is_none() { Err(Error::NotFound) } else { Ok((access, newcomer)) }
}

pub async fn let_in(
    app: State,
    caller: Caller,
    Path((server_id, user_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (access, newcomer) = lock_waiting(&mut tx, server_id, caller, user_id).await?;
    lockdown::require_open_for_newcomers(&mut tx, server_id).await?;
    hold(&mut tx, user_id).await?;
    Entry::new("newcomer_let_in").person(user_id).add(&mut tx, &access).await?;
    let checks = Checks::load(&mut tx, server_id).await?;
    enter(&mut tx, server_id, newcomer, &checks, true).await?;
    tell_newcomer(&mut tx, server_id, user_id).await?;
    tell_moderators(&mut tx, server_id, false).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Keeps someone else's account from being deleted. Its own error would sign the caller out.
async fn hold(db: &mut PgConnection, user_id: Uuid) -> Result<()> {
    deletion::hold_off(db, user_id).await.map_err(|error| match error {
        Error::Unauthorized(_) => Error::NotFound,
        other => other,
    })
}

/// Only that they were refused stays, and for a while.
pub async fn refuse(
    app: State,
    caller: Caller,
    Path((server_id, user_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (access, _) = lock_waiting(&mut tx, server_id, caller, user_id).await?;
    sqlx::query(
        "UPDATE newcomers SET refused_at = now(), question = '', answer = '', invite_id = NULL,
             invited_by = NULL, role_id = NULL, skips_approval = false, rules_accepted_at = NULL,
             expires_at = clock_timestamp() + make_interval(days => $3)
         WHERE server_id = $1 AND user_id = $2",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(REFUSED_DAYS)
    .execute(&mut *tx)
    .await?;
    Entry::new("newcomer_refused").person(user_id).add(&mut tx, &access).await?;
    tell_newcomer(&mut tx, server_id, user_id).await?;
    tell_moderators(&mut tx, server_id, false).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

// The settings.

#[derive(Serialize)]
pub struct Settings {
    #[serde(flatten)]
    checks: Checks,
    /// How many people turning off the approval would let in. Only for those who may let
    /// people in.
    #[serde(skip_serializing_if = "Option::is_none")]
    waiting: Option<i64>,
}

#[derive(Deserialize)]
pub struct NewSettings {
    has_rules: bool,
    #[serde(default)]
    rules: String,
    needs_approval: bool,
    #[serde(default)]
    question: String,
    wait_minutes: Option<i32>,
}

/// Members can read the rules again later.
pub async fn settings(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Settings>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let mut checks = Checks::load(&mut db, server_id).await?;
    if !access.server.contains(Permissions::EDIT_WELCOME) {
        if !checks.has_rules {
            checks.rules = String::new();
        }
        if !checks.needs_approval {
            checks.question = String::new();
        }
    }
    let waiting = match access.server.contains(Permissions::LET_IN_MEMBERS) {
        true => Some(waiting(&mut db, server_id).await?),
        false => None,
    };
    Ok(Json(Settings { checks, waiting }))
}

/// Replaces them. Whoever waited only for something that is off now gets in.
pub async fn change_settings(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<NewSettings>,
) -> Result<StatusCode> {
    let rules = text::lines("The text of the rules", &body.rules, RULES_CHARS, RULES_LINES)?;
    let question = text::line("The question", &body.question, QUESTION_CHARS)?;
    if body.has_rules && rules.is_empty() {
        return invalid("Write the rules that people have to accept.");
    }
    if body.wait_minutes.is_some_and(|minutes| !(1..=MAX_WAIT).contains(&minutes)) {
        return invalid("The time before writing is from 1 minute to 1 day.");
    }
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    access.require(Permissions::EDIT_WELCOME)?;
    let old = Checks::load(&mut tx, server_id).await?;
    let new = Checks {
        has_rules: body.has_rules,
        rules_id: if old.rules == rules { old.rules_id } else { Uuid::new_v4() },
        rules,
        needs_approval: body.needs_approval,
        question,
        wait_minutes: body.wait_minutes,
    };
    sqlx::query(
        "INSERT INTO newcomer_checks
             (server_id, has_rules, rules, rules_id, needs_approval, question, wait_minutes)
         VALUES ($1, $2, $3, $4, $5, $6, $7)
         ON CONFLICT (server_id) DO UPDATE SET has_rules = excluded.has_rules,
             rules = excluded.rules, rules_id = excluded.rules_id,
             needs_approval = excluded.needs_approval, question = excluded.question,
             wait_minutes = excluded.wait_minutes",
    )
    .bind(server_id)
    .bind(new.has_rules)
    .bind(&new.rules)
    .bind(new.rules_id)
    .bind(new.needs_approval)
    .bind(&new.question)
    .bind(new.wait_minutes)
    .execute(&mut *tx)
    .await?;
    // The log says that the words changed, and not how.
    let changed = |is: bool| is.then_some(true);
    Entry::new("newcomer_checks_updated")
        .change("has_rules", old.has_rules, new.has_rules)
        .detail_if("rules", changed(old.rules != new.rules))
        .change("needs_approval", old.needs_approval, new.needs_approval)
        .detail_if("question", changed(old.question != new.question))
        .change("wait_minutes", old.wait_minutes, new.wait_minutes)
        .add_if_changed(&mut tx, &access)
        .await?;
    if new.wait_minutes.is_none() {
        end_waits(&mut tx, server_id).await?;
    }
    let all: Vec<Newcomer> =
        sqlx::query_as(select_newcomers!(" AND refused_at IS NULL ORDER BY user_id"))
            .bind(server_id)
            .fetch_all(&mut *tx)
            .await?;
    for newcomer in &all {
        tell_newcomer(&mut tx, server_id, newcomer.user_id).await?;
    }
    let mut free = Vec::new();
    let mut makers = HashMap::new();
    for newcomer in all {
        let maker = newcomer.invited_by;
        let is_vouched = newcomer.skips_approval
            && match makers.get(&maker) {
                Some(known) => *known,
                None => {
                    let vouches = vouches(&mut tx, server_id, maker).await?;
                    makers.insert(maker, vouches);
                    vouches
                }
            };
        if newcomer.step(&new, is_vouched) == Step::In {
            free.push(newcomer);
        }
    }
    if !free.is_empty() && !access.server.contains(Permissions::LET_IN_MEMBERS) {
        return Err(Error::Forbidden(
            "That would let people in who are on their way. Only someone who may let people in can do that.",
        ));
    }
    if !free.is_empty() && lockdown::is_on(&mut tx, server_id).await? {
        return Err(Error::Conflict(
            "That would let people in who are waiting. End the lockdown first.",
        ));
    }
    for newcomer in free {
        match hold(&mut tx, newcomer.user_id).await {
            // Their account is just being deleted.
            Err(Error::NotFound) => continue,
            other => other?,
        }
        enter(&mut tx, server_id, newcomer, &new, true).await?;
    }
    tell_moderators(&mut tx, server_id, false).await?;
    events::emit(&mut tx, server_id, Event::ServerUpdated).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

async fn end_waits(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    let ended = sqlx::query(
        "UPDATE members SET writes_at = NULL WHERE server_id = $1 AND writes_at IS NOT NULL",
    )
    .bind(server_id)
    .execute(&mut *db)
    .await?;
    if ended.rows_affected() > 0 {
        events::emit(db, server_id, Event::AccessChanged).await?;
    }
    Ok(())
}

/// Nobody can be let in during a lockdown, so the time of the requests stands still. Call this
/// with how much longer, or shorter, it lasts than was known before.
pub async fn lockdown_lasts(
    db: &mut PgConnection,
    server_id: Uuid,
    longer: time::Duration,
) -> Result<()> {
    sqlx::query(
        "UPDATE newcomers SET expires_at = expires_at + make_interval(secs => $2)
         WHERE server_id = $1 AND refused_at IS NULL AND expires_at > clock_timestamp()",
    )
    .bind(server_id)
    .bind(longer.as_seconds_f64())
    .execute(db)
    .await?;
    Ok(())
}

// Telling people.

/// Has the person's devices load `/me/joining` again.
async fn tell_newcomer(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    events::tell_person(db, user_id, Personal::JoiningChanged { server_id }).await
}

/// Has the apps of everyone who may let people in load the list again.
async fn tell_moderators(db: &mut PgConnection, server_id: Uuid, is_new: bool) -> Result<()> {
    // Whoever has it from a role, also if another role says never. `Access` settles that.
    let candidates: Vec<Uuid> = sqlx::query_scalar(
        "SELECT owner_id FROM servers WHERE id = $1
         UNION
         SELECT m.user_id FROM members m JOIN roles r ON r.server_id = m.server_id
             AND (r.position = 0 OR EXISTS (SELECT FROM member_roles h
                 WHERE h.server_id = m.server_id AND h.user_id = m.user_id AND h.role_id = r.id))
         WHERE m.server_id = $1 AND r.permissions & $2 <> 0",
    )
    .bind(server_id)
    .bind(Permissions::ADMINISTRATOR | Permissions::LET_IN_MEMBERS)
    .fetch_all(&mut *db)
    .await?;
    for (user_id, access) in Access::find_all(db, server_id, &candidates).await? {
        if access.server.contains(Permissions::LET_IN_MEMBERS) {
            let change = Personal::NewcomersChanged { server_id, is_new };
            events::tell_person(db, user_id, change).await?;
        }
    }
    Ok(())
}

/// For the quiet connection of a phone: people wait to be let in. It changes at most once an
/// hour, and says nothing about them.
#[derive(PartialEq, Serialize, sqlx::FromRow)]
pub struct Notice {
    server_id: Uuid,
    server_name: String,
    #[serde(with = "time::serde::rfc3339")]
    told_at: OffsetDateTime,
}

pub async fn notices(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<Notice>> {
    let all: Vec<Notice> = sqlx::query_as(
        "SELECT s.id AS server_id, s.name AS server_name, c.told_at
         FROM newcomer_checks c JOIN servers s ON s.id = c.server_id
         JOIN members m ON m.server_id = s.id AND m.user_id = $1
         WHERE c.told_at > now() - interval '1 day' AND c.needs_approval
         ORDER BY s.id",
    )
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    let mut wanted = Vec::new();
    for notice in all {
        if vouches(db, notice.server_id, Some(user_id)).await?
            && waiting(db, notice.server_id).await? > 0
        {
            wanted.push(notice);
        }
    }
    Ok(wanted)
}

/// A server that let the person in within the last day, until one of their devices says that
/// they know.
#[derive(PartialEq, Serialize, sqlx::FromRow)]
pub struct LetIn {
    server_id: Uuid,
    server_name: String,
}

pub async fn let_in_lately(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<LetIn>> {
    let found = sqlx::query_as(
        "SELECT s.id AS server_id, s.name AS server_name
         FROM members m JOIN servers s ON s.id = m.server_id
         WHERE m.user_id = $1 AND m.let_in_at > now() - interval '1 day' ORDER BY s.id",
    )
    .bind(user_id)
    .fetch_all(db)
    .await?;
    Ok(found)
}
