//! Seeing and changing the rules, and what one that is being tried out would have found. Only for
//! people with a permission of its own.

use std::collections::HashSet;

use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use super::{Kind, MOST_MINUTES, Mode, reading::Word};
use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    extract::{Json, Path, Query},
    log::Entry,
    messages::{self, Message},
    overrides,
    permissions::Permissions,
    role_limits::Limit,
    text,
};

type State = axum::extract::State<App>;

const WORDS: usize = 1_000;
/// Of all of them together.
const WORDS_CHARS: usize = 30_000;
/// For the largest request that holds such a list.
pub const BYTES: usize = 512 * 1024;
/// A day.
const MOST_TIMEOUT: i32 = 24 * 60;
const MOST_PEOPLE: i32 = 50;
const MOST_TIMES: i32 = 20;
const MOST_DAYS: i32 = 90;
const PAGE: i64 = 50;

const CHANGED: Error = Error::Conflict("Someone else has just changed this rule.");

#[derive(Serialize, sqlx::FromRow)]
pub struct Shown {
    kind: Kind,
    /// Goes up with each change. 0 for a rule that nobody has set up yet.
    version: i32,
    mode: Mode,
    /// What it does with a message that it finds.
    holds: bool,
    tells: bool,
    timeout_minutes: Option<i32>,
    /// Each of these only for the kind that needs it.
    #[serde(skip_serializing_if = "Option::is_none")]
    words: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    most: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    minutes: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    days: Option<i32>,
    /// Since when it is being tried out.
    #[serde(with = "time::serde::rfc3339::option")]
    trial_since: Option<OffsetDateTime>,
    /// Where it doesn't count, and for whom. Without what the caller can't see.
    #[sqlx(skip)]
    left_out: LeftOut,
}

#[derive(Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct LeftOut {
    #[serde(default)]
    channels: Vec<Uuid>,
    #[serde(default)]
    groups: Vec<Uuid>,
    #[serde(default)]
    roles: Vec<Uuid>,
}

#[derive(Serialize)]
pub struct Rules {
    rules: Vec<Shown>,
}

#[derive(Deserialize)]
pub struct Save {
    /// The one that the caller saw.
    version: i32,
    mode: Mode,
    holds: bool,
    tells: bool,
    timeout_minutes: Option<i32>,
    #[serde(default)]
    words: Vec<String>,
    most: Option<i32>,
    minutes: Option<i32>,
    days: Option<i32>,
    #[serde(default)]
    left_out: LeftOut,
}

impl Shown {
    /// A rule that nobody has set up yet.
    fn new(kind: Kind) -> Self {
        let (most, minutes, days) = match kind {
            Kind::Words => (None, None, None),
            Kind::Links => (None, None, Some(3)),
            Kind::Mentions => (Some(5), None, None),
            Kind::Repeats => (Some(3), Some(5), None),
        };
        Self {
            kind,
            version: 0,
            mode: Mode::Off,
            holds: true,
            tells: false,
            timeout_minutes: None,
            words: (kind == Kind::Words).then(Vec::new),
            most,
            minutes,
            days,
            trial_since: None,
            left_out: LeftOut::default(),
        }
    }
}

/// All four, also those that nobody has set up yet.
pub async fn list(app: State, caller: Caller, Path(server_id): Path<Uuid>) -> Result<Json<Rules>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::SET_MESSAGE_RULES)?;
    let mut rules = Vec::new();
    for kind in Kind::ALL {
        let mut rule = find(&mut db, server_id, kind).await?;
        rule.left_out = left_out(&mut db, server_id, kind).await?.split(&access).0;
        rules.push(rule);
    }
    Ok(Json(Rules { rules }))
}

async fn find(db: &mut PgConnection, server_id: Uuid, kind: Kind) -> Result<Shown> {
    let found = sqlx::query_as(
        "SELECT kind, version, mode, holds, tells, timeout_minutes,
             CASE WHEN kind = 'words' THEN words END AS words, most, minutes, days, trial_since
         FROM message_rules WHERE server_id = $1 AND kind = $2",
    )
    .bind(server_id)
    .bind(kind)
    .fetch_optional(db)
    .await?;
    Ok(found.unwrap_or_else(|| Shown::new(kind)))
}

async fn left_out(db: &mut PgConnection, server_id: Uuid, kind: Kind) -> Result<LeftOut> {
    let rows: Vec<(Option<Uuid>, Option<Uuid>, Option<Uuid>)> = sqlx::query_as(
        "SELECT channel_id, group_id, role_id FROM message_rule_exceptions
         WHERE server_id = $1 AND kind = $2 ORDER BY channel_id, group_id, role_id",
    )
    .bind(server_id)
    .bind(kind)
    .fetch_all(db)
    .await?;
    Ok(LeftOut {
        channels: rows.iter().filter_map(|row| row.0).collect(),
        groups: rows.iter().filter_map(|row| row.1).collect(),
        roles: rows.iter().filter_map(|row| row.2).collect(),
    })
}

impl LeftOut {
    /// What this person can see of it, and what they can't. Everyone sees all roles.
    fn split(self, access: &Access) -> (Self, Self) {
        let sees_group = |id: &Uuid| access.group(*id).contains(Permissions::VIEW_CHANNEL);
        let (channels, hidden_channels) =
            self.channels.into_iter().partition(|id| access.can_view(*id));
        let (groups, hidden_groups) = self.groups.into_iter().partition(sees_group);
        let hidden = Self { channels: hidden_channels, groups: hidden_groups, roles: vec![] };
        (Self { channels, groups, roles: self.roles }, hidden)
    }

    fn sort(&mut self) {
        for ids in [&mut self.channels, &mut self.groups, &mut self.roles] {
            ids.sort_unstable();
            ids.dedup();
        }
    }

    /// Checks that they are all of this server, and that the caller can see them.
    async fn check(&self, db: &mut PgConnection, access: &Access) -> Result<()> {
        let (channels, groups, roles): (Vec<Uuid>, Vec<Uuid>, Vec<Uuid>) = sqlx::query_as(
            "SELECT ARRAY(SELECT id FROM channels WHERE server_id = $1 AND id = ANY($2)),
                 ARRAY(SELECT id FROM channel_groups WHERE server_id = $1 AND id = ANY($3)),
                 ARRAY(SELECT id FROM roles WHERE server_id = $1 AND id = ANY($4)
                       AND position > 0)",
        )
        .bind(access.server_id)
        .bind(&self.channels)
        .bind(&self.groups)
        .bind(&self.roles)
        .fetch_one(db)
        .await?;
        let known = Self { channels, groups, roles };
        let count = |all: &Self| (all.channels.len(), all.groups.len(), all.roles.len());
        if count(&known) != count(self) || known.split(access).1 != Self::default() {
            return Err(Error::Conflict(
                "A channel, group or role that you chose is not there any more.",
            ));
        }
        Ok(())
    }
}

/// Checks everything that needs no database, and leaves only what this kind of rule has.
fn checked(kind: Kind, body: Save) -> Result<Save> {
    if !body.holds && !body.tells && body.timeout_minutes.is_none() {
        return invalid("Choose at least one thing that the rule does.");
    }
    if body.timeout_minutes.is_some_and(|minutes| !(1..=MOST_TIMEOUT).contains(&minutes)) {
        return invalid("A rule can time someone out for 1 minute to 1 day.");
    }
    let number = |name: &str, value: Option<i32>, most: i32| match value {
        Some(value) if (1..=most).contains(&value) => Ok(Some(value)),
        _ => invalid(format!("{name} must be from 1 to {most}.")),
    };
    let none = Save { words: vec![], most: None, minutes: None, days: None, ..body };
    Ok(match kind {
        Kind::Words => Save { words: words(body.words)?, ..none },
        Kind::Links => Save { days: number("days", body.days, MOST_DAYS)?, ..none },
        Kind::Mentions => Save { most: number("most", body.most, MOST_PEOPLE)?, ..none },
        Kind::Repeats => Save {
            most: number("most", body.most, MOST_TIMES)?,
            minutes: number("minutes", body.minutes, MOST_MINUTES)?,
            ..none
        },
    })
}

/// The list as it is stored: without empty lines, and each entry once.
fn words(typed: Vec<String>) -> Result<Vec<String>> {
    let (mut words, mut known) = (Vec::new(), HashSet::new());
    for (number, typed) in typed.iter().enumerate() {
        let typed = typed.trim();
        if typed.is_empty() {
            continue;
        }
        if typed.contains('\0') || typed.contains('\n') {
            return invalid("The list contains characters that are not allowed.");
        }
        match Word::read(typed) {
            Ok(word) if known.insert(word.key()) => words.push(typed.to_owned()),
            Ok(_) => {}
            Err(problem) => return invalid(format!("Line {} {problem}.", number + 1)),
        }
    }
    text::at_most("The number of words", words.len(), WORDS)?;
    let chars = words.iter().map(|word| word.chars().count()).sum();
    text::at_most("The length of all words together", chars, WORDS_CHARS)?;
    Ok(words)
}

/// Saves everything about a rule at once.
pub async fn save(
    app: State,
    caller: Caller,
    Path((server_id, kind)): Path<(Uuid, Kind)>,
    Json(body): Json<Save>,
) -> Result<Json<Shown>> {
    let mut new = checked(kind, body)?;
    let mut tx = app.db.begin().await?;
    // Checked before the lock as well, so that others cannot make members wait.
    let access = Access::load(&mut tx, server_id, caller.user_id).await?;
    access.require(Permissions::SET_MESSAGE_RULES)?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    access.require(Permissions::SET_MESSAGE_RULES)?;
    let old = find(&mut tx, server_id, kind).await?;
    if old.version != new.version {
        return Err(CHANGED);
    }
    // A rule does to others what whoever saves it may do, and no more.
    if let (Mode::On, Some(minutes)) = (new.mode, new.timeout_minutes) {
        access.require(Permissions::TIME_OUT_MEMBERS)?;
        let refusal = "That is longer than your roles let you time someone out.";
        access.limits.require(Limit::TimeoutMinutes, minutes.into(), refusal)?;
    }
    new.left_out.sort();
    new.left_out.check(&mut tx, &access).await?;
    let (old_left_out, hidden) = left_out(&mut tx, server_id, kind).await?.split(&access);

    sqlx::query(
        "INSERT INTO message_rules (server_id, kind, mode, holds, tells, timeout_minutes, words,
             most, minutes, days, version, trial_since, by_owner, rank_role_id)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11,
             CASE WHEN $3 = 'trial' THEN clock_timestamp() END, $12,
             (SELECT id FROM roles WHERE server_id = $1 AND position = $13 AND NOT $12
              LIMIT 1))
         ON CONFLICT (server_id, kind) DO UPDATE SET mode = excluded.mode, holds = excluded.holds,
             tells = excluded.tells, timeout_minutes = excluded.timeout_minutes,
             words = excluded.words, most = excluded.most, minutes = excluded.minutes,
             days = excluded.days, version = excluded.version, trial_since = excluded.trial_since,
             by_owner = excluded.by_owner, rank_role_id = excluded.rank_role_id",
    )
    .bind(server_id)
    .bind(kind)
    .bind(new.mode)
    .bind(new.holds)
    .bind(new.tells)
    .bind(new.timeout_minutes)
    .bind(&new.words)
    .bind(new.most)
    .bind(new.minutes)
    .bind(new.days)
    .bind(new.version + 1)
    .bind(access.is_owner)
    .bind(access.highest_role)
    .execute(&mut *tx)
    .await?;
    // What it found before was by another rule.
    for query in [
        "DELETE FROM message_rule_catches WHERE server_id = $1 AND kind = $2",
        "DELETE FROM message_rule_exceptions WHERE server_id = $1 AND kind = $2",
    ] {
        sqlx::query(query).bind(server_id).bind(kind).execute(&mut *tx).await?;
    }
    sqlx::query(
        "INSERT INTO message_rule_exceptions (server_id, kind, channel_id, group_id, role_id)
         SELECT $1, $2, id, NULL::uuid, NULL::uuid FROM unnest($3::uuid[]) id
         UNION ALL SELECT $1, $2, NULL, id, NULL FROM unnest($4::uuid[]) id
         UNION ALL SELECT $1, $2, NULL, NULL, id FROM unnest($5::uuid[]) id",
    )
    .bind(server_id)
    .bind(kind)
    .bind([&new.left_out.channels[..], &hidden.channels].concat())
    .bind([&new.left_out.groups[..], &hidden.groups].concat())
    .bind(&new.left_out.roles)
    .execute(&mut *tx)
    .await?;
    if let Some(entry) = entry(&old, &new, old_left_out != new.left_out) {
        entry.add(&mut tx, &access).await?;
    }
    let mut saved = find(&mut tx, server_id, kind).await?;
    saved.left_out = new.left_out;
    tx.commit().await?;
    Ok(Json(saved))
}

/// What the log says: never the words, and no channel, because not everyone may see each.
fn entry(old: &Shown, new: &Save, left_out_changed: bool) -> Option<Entry> {
    let old_words: HashSet<&String> = old.words.iter().flatten().collect();
    let new_words: HashSet<&String> = new.words.iter().collect();
    let differ = |one: &HashSet<&String>, other| match one.difference(other).count() {
        0 => None,
        count => Some(count),
    };
    let mut entry = Entry::new("message_rule_changed")
        .change("mode", old.mode, new.mode)
        .change("holds", old.holds, new.holds)
        .change("tells", old.tells, new.tells)
        .change("timeout_minutes", old.timeout_minutes, new.timeout_minutes)
        .change("most", old.most, new.most)
        .change("minutes", old.minutes, new.minutes)
        .change("days", old.days, new.days)
        .detail_if("words_added", differ(&new_words, &old_words))
        .detail_if("words_removed", differ(&old_words, &new_words));
    if left_out_changed {
        entry = entry.detail("left_out_changed", true);
    }
    Some(entry.if_changed()?.detail("rule", old.kind))
}

#[derive(Deserialize)]
pub struct Before {
    /// The `seq` of the last message on the page before.
    before: Option<i64>,
}

#[derive(Serialize)]
pub struct Caught {
    /// The newest first.
    messages: Vec<Message>,
    has_more: bool,
    /// On all pages together.
    count: i64,
}

/// What a rule that is being tried out would have found in the last 7 days. What the caller can't
/// see is left out before anything is counted.
pub async fn caught(
    app: State,
    caller: Caller,
    Path((server_id, kind)): Path<(Uuid, Kind)>,
    Query(page): Query<Before>,
) -> Result<Json<Caught>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::SET_MESSAGE_RULES)?;
    let channels = access.visible_channels(&mut db).await?;
    let found: Vec<(Uuid, i64)> = sqlx::query_as(
        "SELECT m.id, m.seq FROM message_rule_catches c JOIN messages m ON m.id = c.message_id
         WHERE c.server_id = $1 AND c.kind = $2 AND m.channel_id = ANY($3)
             AND m.deleted_at IS NULL AND c.caught_at > now() - interval '7 days'
         ORDER BY m.seq DESC",
    )
    .bind(server_id)
    .bind(kind)
    .bind(channels)
    .fetch_all(&mut *db)
    .await?;
    let count = found.len() as i64;
    let older = found.into_iter().filter(|(_, seq)| page.before.is_none_or(|at| *seq < at));
    let mut ids: Vec<Uuid> = older.map(|(id, _)| id).take(PAGE as usize + 1).collect();
    let has_more = ids.len() as i64 > PAGE;
    ids.truncate(PAGE as usize);
    let mut messages = messages::by_ids(&mut db, &ids, Some(caller.user_id)).await?;
    messages.sort_by_key(|message| std::cmp::Reverse(message.seq));
    Ok(Json(Caught { messages, has_more, count }))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn list(typed: &[&str]) -> Result<Vec<String>> {
        words(typed.iter().map(|word| (*word).to_owned()).collect())
    }

    #[test]
    fn keeps_each_word_once_and_names_the_line_of_a_bad_one() {
        assert_eq!(list(&[" Darn ", "", "dárn", "darn*"]).unwrap(), ["Darn", "darn*"]);
        let refusal = |typed: &[&str]| match list(typed) {
            Err(Error::Invalid(message)) => message,
            _ => panic!("took {typed:?}"),
        };
        assert_eq!(
            refusal(&["fine", "", "ab*"]),
            "Line 3 needs at least 3 letters before the star."
        );
        let many: Vec<String> = (0..=WORDS).map(|n| n.to_string()).collect();
        assert!(words(many[1..].to_vec()).is_ok());
        assert!(words(many).is_err());
        assert!(words((0..400).map(|n| format!("{n}{}", "a".repeat(90))).collect()).is_err());
    }
}
