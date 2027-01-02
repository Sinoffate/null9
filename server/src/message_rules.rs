//! Rules that a server checks messages with by itself: blocked words, links from new people,
//! too many mentions, and the same message again and again. Everything happens on this server.
//!
//! - Whoever is stopped is told at once, and told when moderators can read what they wrote.
//! - A message that is held back is stored nowhere, unless the rule tells the moderators. Then
//!   their report has a copy.
//! - While a rule is tried out, only the id of what it would have found is stored.
//! - Blocked words and message text never reach the log or the server's own output.
//!
//! Whatever lets people write to a channel asks `check` before it stores the text.

mod reading;
mod recent;
pub mod settings;

use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sqlx::PgConnection;
use time::{Duration, OffsetDateTime, format_description::well_known::Rfc3339};
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    error::{Error, Result},
    permissions::Permissions,
    reports::by_rule,
    timeouts,
};

use reading::{Plain, Words};
pub use recent::Recent;

/// The longest that a rule looks back for the same message.
const MOST_MINUTES: i32 = 60;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Kind {
    Words,
    Links,
    Mentions,
    Repeats,
}

impl Kind {
    /// In the order in which a refusal names them.
    const ALL: [Self; 4] = [Self::Words, Self::Links, Self::Mentions, Self::Repeats];

    pub fn name(self) -> &'static str {
        match self {
            Self::Words => "words",
            Self::Links => "links",
            Self::Mentions => "mentions",
            Self::Repeats => "repeats",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Mode {
    Off,
    /// Finds messages, and does nothing.
    Trial,
    On,
}

/// What someone wants to write.
#[derive(Default)]
pub struct Written<'a> {
    /// Everything that they typed themselves.
    pub text: String,
    /// The people it mentions.
    pub mentions: Vec<Uuid>,
    /// Its files, which are not attached to a message yet.
    pub file_ids: &'a [Uuid],
    /// The message that it changes.
    pub changes: Option<Uuid>,
    /// Only the title of something, for which the numbers of mentions and repeats mean nothing.
    pub is_title: bool,
}

#[derive(sqlx::FromRow)]
struct Rule {
    kind: Kind,
    mode: Mode,
    holds: bool,
    tells: bool,
    timeout_minutes: Option<i32>,
    words: Vec<String>,
    most: Option<i32>,
    minutes: Option<i32>,
    days: Option<i32>,
    /// A timeout only goes to people below this position.
    rank: i32,
}

/// What a rule found.
enum Found {
    Word(String),
    Link { possible_at: OffsetDateTime },
    Mentions { most: i32 },
    Repeats { most: i32, minutes: i32 },
}

/// What the rules say about something that someone wants to write.
pub struct Checked {
    caught: Vec<(Rule, Found)>,
    channel_id: Uuid,
    text: String,
    file_names: Vec<String>,
    changes: Option<Uuid>,
    /// Set if a rule counts messages that are the same.
    print: Option<u64>,
}

/// Lock the server first. Then call `hold_back` if it `is_held`, and otherwise `let_through` once
/// it is stored.
pub async fn check(
    app: &App,
    db: &mut PgConnection,
    access: &Access,
    channel_id: Uuid,
    written: Written<'_>,
) -> Result<Checked> {
    let mut checked = Checked {
        caught: Vec::new(),
        channel_id,
        text: written.text,
        file_names: Vec::new(),
        changes: written.changes,
        print: None,
    };
    let mut rules = in_force(db, access, channel_id).await?;
    if written.is_title {
        rules.retain(|rule| matches!(rule.kind, Kind::Words | Kind::Links));
    }
    if rules.is_empty() {
        return Ok(checked);
    }
    if !written.file_ids.is_empty() {
        // Only their own, so that nobody learns what those of others are called.
        checked.file_names = sqlx::query_scalar(
            "SELECT name FROM files WHERE id = ANY($1) AND channel_id = $2 AND uploader_id = $3
             ORDER BY array_position($1, id)",
        )
        .bind(written.file_ids)
        .bind(channel_id)
        .bind(access.user_id)
        .fetch_all(&mut *db)
        .await?;
    }
    let plain = Plain::new(&checked.text);
    for rule in rules {
        let found = match rule.kind {
            Kind::Words => {
                let words = Words::new(&rule.words);
                let number = words.find(&plain).or_else(|| {
                    checked.file_names.iter().find_map(|name| words.find(&Plain::new(name)))
                });
                number.map(|number| Found::Word(rule.words[number].clone()))
            }
            Kind::Links if plain.has_link() => {
                let possible_at = new_until(db, access, rule.days.unwrap_or(0)).await?;
                possible_at.map(|possible_at| Found::Link { possible_at })
            }
            Kind::Links => None,
            Kind::Mentions => {
                let others = written.mentions.iter().filter(|id| **id != access.user_id).count();
                let most = rule.most.unwrap_or(0);
                is_more(others, most).then_some(Found::Mentions { most })
            }
            Kind::Repeats => {
                let gist = plain.gist();
                // A file without words is no message that people send again and again.
                if gist.is_empty() {
                    None
                } else {
                    let print = app.recent.print(&gist);
                    checked.print = Some(print);
                    let (most, minutes) = (rule.most.unwrap_or(1), rule.minutes.unwrap_or(0));
                    let (server, user) = (access.server_id, access.user_id);
                    let times = app.recent.times(server, user, print, minutes, checked.changes);
                    // This one comes on top.
                    is_more(times + 1, most).then_some(Found::Repeats { most, minutes })
                }
            }
        };
        if let Some(found) = found {
            checked.caught.push((rule, found));
        }
    }
    Ok(checked)
}

fn is_more(count: usize, most: i32) -> bool {
    i32::try_from(count).unwrap_or(i32::MAX) > most
}

/// The rules that count for this person in this channel. Whoever may delete messages there is
/// left out of all of them.
async fn in_force(db: &mut PgConnection, access: &Access, channel_id: Uuid) -> Result<Vec<Rule>> {
    if access.channel(channel_id).contains(Permissions::MANAGE_MESSAGES) {
        return Ok(Vec::new());
    }
    let mut rules: Vec<Rule> = sqlx::query_as(
        "SELECT r.kind, r.mode, r.holds, r.tells, r.timeout_minutes, r.words, r.most, r.minutes,
             r.days,
             -- Once that role is gone, only for people without any.
             CASE WHEN r.by_owner THEN 2147483647 ELSE coalesce(o.position, 1) END AS rank
         FROM message_rules r LEFT JOIN roles o ON o.id = r.rank_role_id
         WHERE r.server_id = $1 AND r.mode <> 'off' AND NOT EXISTS (
             SELECT FROM message_rule_exceptions e
             WHERE e.server_id = r.server_id AND e.kind = r.kind
                 AND (e.channel_id = $2 OR e.role_id = ANY($3) OR e.group_id IN (
                     SELECT unnest(ARRAY[g.id, g.parent_id])
                     FROM channels c JOIN channel_groups g ON g.id = c.group_id
                     WHERE c.id = $2)))",
    )
    .bind(access.server_id)
    .bind(channel_id)
    .bind(access.role_ids_in(Some(channel_id)))
    .fetch_all(db)
    .await?;
    rules.sort_by_key(|rule| Kind::ALL.iter().position(|kind| *kind == rule.kind));
    Ok(rules)
}

/// Until when this person counts as new, if they still do.
async fn new_until(
    db: &mut PgConnection,
    access: &Access,
    days: i32,
) -> Result<Option<OffsetDateTime>> {
    let joined_at: OffsetDateTime =
        sqlx::query_scalar("SELECT joined_at FROM members WHERE server_id = $1 AND user_id = $2")
            .bind(access.server_id)
            .bind(access.user_id)
            .fetch_one(db)
            .await?;
    let until = joined_at.saturating_add(Duration::days(days.into()));
    Ok((until > OffsetDateTime::now_utc()).then_some(until))
}

/// What became of a message besides being held back or not.
struct Acted {
    moderators_told: bool,
    timed_out_until: Option<OffsetDateTime>,
}

impl Checked {
    pub fn is_held(&self) -> bool {
        self.caught.iter().any(|(rule, _)| rule.mode == Mode::On && rule.holds)
    }

    /// What to answer instead of storing it. Commit first: the moderators are told in the same
    /// transaction, and a timeout starts in it.
    pub async fn hold_back(
        self,
        app: &App,
        db: &mut PgConnection,
        access: &Access,
    ) -> Result<Error> {
        let acted = self.act(app, db, access, None).await?;
        let is_change = self.changes.is_some();
        let holding = self.caught.into_iter().find(|(r, _)| r.mode == Mode::On && r.holds);
        let Some((rule, found)) = holding else {
            return Err(Error::Internal("no rule held that message back".into()));
        };
        Ok(Error::HeldBack(Box::new(HeldBack { kind: rule.kind, found, is_change, acted })))
    }

    /// For a message that is stored now.
    pub async fn let_through(
        self,
        app: &App,
        db: &mut PgConnection,
        access: &Access,
        message_id: Uuid,
    ) -> Result<()> {
        self.act(app, db, access, Some(message_id)).await?;
        if self.changes.is_some() {
            sqlx::query("DELETE FROM message_rule_catches WHERE message_id = $1")
                .bind(message_id)
                .execute(&mut *db)
                .await?;
        }
        for (rule, _) in self.caught.iter().filter(|(rule, _)| rule.mode == Mode::Trial) {
            sqlx::query(
                "INSERT INTO message_rule_catches (server_id, kind, message_id)
                 VALUES ($1, $2, $3)",
            )
            .bind(access.server_id)
            .bind(rule.kind)
            .bind(message_id)
            .execute(&mut *db)
            .await?;
        }
        if let Some(print) = self.print {
            app.recent.sent(access.server_id, access.user_id, message_id, print);
        }
        Ok(())
    }

    /// Does what the rules say besides holding it back. Without a message, it was held back.
    async fn act(
        &self,
        app: &App,
        db: &mut PgConnection,
        access: &Access,
        message_id: Option<Uuid>,
    ) -> Result<Acted> {
        let mut acted = Acted { moderators_told: false, timed_out_until: None };
        for (rule, _) in self.caught.iter().filter(|(rule, _)| rule.mode == Mode::On) {
            if rule.tells {
                let found = by_rule::Found {
                    rule: rule.kind,
                    channel_id: self.channel_id,
                    message_id,
                    text: &self.text,
                    files: &self.file_names,
                };
                by_rule::add(db, access, found).await?;
                acted.moderators_told = true;
            }
            if let Some(minutes) = rule.timeout_minutes
                && app.recent.stopped(access.server_id, access.user_id, rule.kind)
            {
                let until =
                    timeouts::give_by_rule(db, access, rule.kind, rule.rank, minutes).await?;
                acted.timed_out_until = acted.timed_out_until.max(until);
            }
        }
        Ok(acted)
    }
}

/// Why someone's message was not sent, or not changed.
pub struct HeldBack {
    kind: Kind,
    found: Found,
    is_change: bool,
    acted: Acted,
}

/// Without the word, because nothing that a rule looks for may end up in the server's output.
impl std::fmt::Debug for HeldBack {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "HeldBack({})", self.kind.name())
    }
}

impl HeldBack {
    /// Shown as it is by apps that don't know the rules, so it says everything.
    pub fn message(&self) -> String {
        let now = OffsetDateTime::now_utc();
        let why = match &self.found {
            Found::Word(word) => format!("“{word}” is a blocked word on this server."),
            Found::Link { possible_at } => {
                format!("New people can't post links yet. You can in {}.", wait(now, *possible_at))
            }
            Found::Mentions { most: 1 } => "You can mention only one person in a message.".into(),
            Found::Mentions { most } => {
                format!("You can mention up to {most} people in a message.")
            }
            Found::Repeats { most: 1, .. } => "You have sent this already.".into(),
            Found::Repeats { most, .. } => format!("You have sent this {most} times already."),
        };
        let what = if self.is_change { "changed" } else { "sent" };
        let mut message = format!("Not {what}. {why}");
        if self.acted.moderators_told {
            message.push_str(" The moderators were told, and can read it.");
        }
        if let Some(until) = self.acted.timed_out_until {
            let wait = wait(now, until);
            message.push_str(&format!(
                " This rule has stopped you several times, so you can't write for {wait}. If that \
                 is wrong, ask a moderator."
            ));
        }
        message
    }

    /// The same for apps that know the rules.
    pub fn fields(&self) -> Value {
        let moment = |at: OffsetDateTime| at.format(&Rfc3339).ok();
        let mut fields = json!({
            "rule": self.kind,
            "moderators_told": self.acted.moderators_told,
            "timed_out_until": self.acted.timed_out_until.and_then(moment),
        });
        match &self.found {
            Found::Word(word) => fields["word"] = json!(word),
            Found::Link { possible_at } => {
                fields["link_possible_at"] = json!(moment(*possible_at));
            }
            Found::Mentions { most } => fields["most"] = json!(most),
            Found::Repeats { most, minutes } => {
                fields["most"] = json!(most);
                fields["minutes"] = json!(minutes);
            }
        }
        fields
    }
}

/// How long it still takes, never too short.
fn wait(now: OffsetDateTime, until: OffsetDateTime) -> String {
    let minutes = (until - now).whole_seconds().max(1).unsigned_abs().div_ceil(60);
    let (count, unit) = match minutes {
        1..=119 => (minutes, "minute"),
        120..=2879 => (minutes.div_ceil(60), "hour"),
        _ => (minutes.div_ceil(24 * 60), "day"),
    };
    format!("{count} {unit}{}", if count == 1 { "" } else { "s" })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn held(found: Found, moderators_told: bool, minutes: Option<i64>) -> HeldBack {
        let until = minutes.map(|m| OffsetDateTime::now_utc() + Duration::minutes(m));
        let acted = Acted { moderators_told, timed_out_until: until };
        HeldBack { kind: Kind::Words, found, is_change: false, acted }
    }

    #[test]
    fn a_refusal_says_everything() {
        let word = held(Found::Word("darn*".into()), true, Some(10));
        assert_eq!(
            word.message(),
            "Not sent. “darn*” is a blocked word on this server. The moderators were told, and can \
             read it. This rule has stopped you several times, so you can't write for 10 minutes. \
             If that is wrong, ask a moderator."
        );
        assert!(!format!("{word:?}").contains("darn"));
        let mut many = held(Found::Mentions { most: 5 }, false, None);
        many.is_change = true;
        assert_eq!(many.message(), "Not changed. You can mention up to 5 people in a message.");
    }

    #[test]
    fn says_how_long_something_takes_and_never_too_little() {
        let now = OffsetDateTime::now_utc();
        for (seconds, expected) in [
            (-5, "1 minute"),
            (61, "2 minutes"),
            (3_600, "60 minutes"),
            (7_201, "3 hours"),
            (3 * 86_400, "3 days"),
            (2 * 86_400 + 1, "3 days"),
        ] {
            assert_eq!(wait(now, now + Duration::seconds(seconds)), expected);
        }
    }
}
