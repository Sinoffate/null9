//! The commands with which whoever runs the machine works through the reports that no app shows.
//! Being able to run them is the proof of who they are.

use std::fmt::Write;

use sqlx::{PgConnection, PgPool};
use time::{OffsetDateTime, format_description::well_known::Rfc3339};
use uuid::Uuid;

use super::{
    handling::{self, HostHid},
    set_kept,
};
use crate::{
    App,
    error::{Error, Result},
    events, files,
};

/// Everything about reports for the host that anyone reads on the server's own output. The rest
/// takes a command.
pub fn announce() {
    tracing::warn!("there is a report that only you can read: run null9-server reports");
}

pub async fn announce_if_waiting(db: &PgPool) -> Result<()> {
    let query = "SELECT EXISTS (SELECT FROM reports WHERE for_host AND closed_at IS NULL)";
    if sqlx::query_scalar(query).fetch_one(db).await? {
        announce();
    }
    Ok(())
}

/// The longest that a report can be kept without extending it again.
pub const MOST_DAYS: i32 = 730;

const NONE: Error = Error::Conflict("There is no such report for you.");

fn day(at: OffsetDateTime) -> String {
    let text = at.format(&Rfc3339).unwrap_or_default();
    // To the minute, in UTC, as everything from the database is.
    format!("{} UTC", text.chars().take(16).collect::<String>().replace('T', " "))
}

/// Text from people, so that nothing in it can control the terminal.
fn plain(text: &str) -> String {
    text.chars()
        .flat_map(|c| if c == '\n' { "\n    ".chars().collect() } else { shown(c) })
        .collect()
}

fn shown(c: char) -> Vec<char> {
    if c.is_control() || matches!(c, '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}') {
        c.escape_default().collect()
    } else {
        vec![c]
    }
}

/// One line for each report, without what it says.
pub async fn list(db: &PgPool) -> Result<String> {
    type Row = (String, OffsetDateTime, OffsetDateTime, Option<OffsetDateTime>, Vec<String>);
    let rows: Vec<Row> = sqlx::query_as(
        "SELECT code, created_at, keep_until, closed_at, array_remove(ARRAY(
             SELECT DISTINCT reason FROM report_senders WHERE report_id = r.id) || passed_on_as,
             NULL)
         FROM reports r WHERE for_host ORDER BY closed_at IS NOT NULL, created_at",
    )
    .fetch_all(db)
    .await?;
    let mut out = String::new();
    for (code, created, until, closed, reasons) in rows {
        let state = if closed.is_some() { "closed" } else { "OPEN" };
        let _ = writeln!(
            out,
            "{code}  {state:6}  came in {}  kept until {}  {}",
            day(created),
            day(until),
            reasons.join(", ")
        );
    }
    if out.is_empty() {
        out.push_str("There are no reports for you.\n");
    }
    Ok(out)
}

#[derive(sqlx::FromRow)]
struct Report {
    id: Uuid,
    server_id: Option<Uuid>,
    server_name: Option<String>,
    kind: String,
    username: Option<String>,
    has_account: bool,
    channel_name: Option<String>,
    message_id: Option<Uuid>,
    file_id: Option<Uuid>,
    body: String,
    sent_at: Option<OffsetDateTime>,
    excerpt: Vec<String>,
    created_at: OffsetDateTime,
    keep_until: OffsetDateTime,
    closed_at: Option<OffsetDateTime>,
    passed_on_as: Option<String>,
    passed_on_by: Option<String>,
    rule: Option<String>,
    times: i32,
    is_there: bool,
    is_hidden: bool,
}

async fn find(db: &mut PgConnection, code: &str) -> Result<Report> {
    let found = sqlx::query_as(
        "SELECT r.id, r.server_id, s.name AS server_name, r.kind, r.username,
             r.user_id IS NOT NULL AS has_account, c.name AS channel_name, r.message_id, r.file_id,
             r.body, r.sent_at, r.excerpt, r.created_at, r.keep_until, r.closed_at, r.passed_on_as,
             r.rule, r.times,
             (SELECT username FROM users u WHERE u.id = r.passed_on_by AND NOT u.being_deleted)
                 AS passed_on_by,
             EXISTS (SELECT FROM messages m WHERE m.id = r.message_id AND m.deleted_at IS NULL)
                 AS is_there,
             EXISTS (SELECT FROM hidden_messages h WHERE h.report_id = r.id) AS is_hidden
         FROM reports r LEFT JOIN servers s ON s.id = r.server_id
         LEFT JOIN channels c ON c.id = r.channel_id
         WHERE r.code = $1 AND r.for_host",
    )
    .bind(code.trim().to_ascii_uppercase())
    .fetch_optional(db)
    .await?;
    found.ok_or(NONE)
}

async fn note(db: &mut PgConnection, report_id: Uuid, what: &str) -> Result<()> {
    sqlx::query("INSERT INTO report_openings (report_id, what) VALUES ($1, $2)")
        .bind(report_id)
        .bind(what)
        .execute(db)
        .await?;
    Ok(())
}

/// Everything about one report, and a note that someone looked at it.
pub async fn read(db: &PgPool, code: &str) -> Result<String> {
    let mut tx = db.begin().await?;
    let report = find(&mut tx, code).await?;
    note(&mut tx, report.id, "read").await?;
    let senders: Vec<(Option<String>, String, String, OffsetDateTime)> = sqlx::query_as(
        "SELECT u.username, s.reason, s.words, s.created_at
         FROM report_senders s LEFT JOIN users u ON u.id = s.user_id AND NOT u.being_deleted
         WHERE s.report_id = $1 ORDER BY s.created_at",
    )
    .bind(report.id)
    .fetch_all(&mut *tx)
    .await?;
    let files: Vec<(Uuid, String, i64, bool)> = sqlx::query_as(
        "SELECT file_id, name, size, kept FROM report_files WHERE report_id = $1 ORDER BY position",
    )
    .bind(report.id)
    .fetch_all(&mut *tx)
    .await?;
    let openings: Vec<(OffsetDateTime, String)> = sqlx::query_as(
        "SELECT opened_at, what FROM report_openings WHERE report_id = $1 ORDER BY opened_at",
    )
    .bind(report.id)
    .fetch_all(&mut *tx)
    .await?;
    let found: Vec<(OffsetDateTime, String, Vec<String>, bool)> = sqlx::query_as(
        "SELECT sent_at, body, files, was_held FROM report_messages
         WHERE report_id = $1 ORDER BY sent_at",
    )
    .bind(report.id)
    .fetch_all(&mut *tx)
    .await?;
    tx.commit().await?;

    let gone = "(deleted)";
    let mut lines = vec![
        format!("Came in:     {}", day(report.created_at)),
        format!("Kept until:  {}", day(report.keep_until)),
        format!("State:       {}", if report.closed_at.is_some() { "closed" } else { "open" }),
        format!("Server:      {}", plain(report.server_name.as_deref().unwrap_or(gone))),
        format!("About:       a {}", report.kind.replace('_', " ")),
        format!(
            "Username:    {}{}",
            plain(report.username.as_deref().unwrap_or(gone)),
            if report.has_account { "" } else { " (deleted their account)" }
        ),
    ];
    if let Some(channel) = &report.channel_name {
        lines.push(format!("Channel:     {}", plain(channel)));
    }
    if let Some(reason) = &report.passed_on_as {
        let who = plain(report.passed_on_by.as_deref().unwrap_or(gone));
        lines.push(format!("Passed on:   by {who}, as {reason}"));
    }
    if let Some(rule) = &report.rule {
        lines.push(format!("Found by:    the rule {rule}, {} times. The newest:", report.times));
        for (at, body, files, was_held) in found {
            let held = if was_held { ", held back" } else { "" };
            lines.push(format!("  {}{held}\n    {}", day(at), plain(&body)));
            lines.extend(files.iter().map(|name| format!("    File: {}", plain(name))));
        }
    } else if let Some(sent_at) = report.sent_at {
        let state = match (report.is_there, report.is_hidden) {
            (true, _) => "everyone in the channel can still see it",
            (false, true) => "hidden",
            (false, false) => "deleted",
        };
        lines.push(format!("Sent:        {}, now {state}", day(sent_at)));
        lines.push(format!("Message as it was reported:\n    {}", plain(&report.body)));
    }
    for (i, (id, name, size, is_kept)) in files.iter().enumerate() {
        let reported = if report.file_id == Some(*id) { ", the one that was reported" } else { "" };
        let kept = match (is_kept, report.is_there) {
            (true, _) => "",
            (false, true) => ", goes with its message unless you hide that: no room for a copy",
            (false, false) => ", not kept: there was no room for it",
        };
        lines.push(format!("File {}: {} ({size} bytes{reported}{kept})", i + 1, plain(name)));
    }
    if !report.excerpt.is_empty() {
        lines.push("Said to be from private messages. The server can't check that:".into());
        lines.extend(report.excerpt.iter().map(|message| format!("    {}", plain(message))));
    }
    if report.rule.is_none() {
        lines.push("Reported by:".into());
    }
    for (username, reason, words, at) in senders {
        let who = username.unwrap_or(gone.into());
        lines.push(format!("  {who}, {}, {reason}", day(at)));
        if !words.is_empty() {
            lines.push(format!("    {}", plain(&words)));
        }
    }
    lines.push("Looked at:".into());
    lines.extend(openings.iter().map(|(at, what)| format!("  {}, {what}", day(*at))));
    Ok(lines.join("\n") + "\n")
}

/// Opens the copy of a file by its number, and notes that.
pub async fn open_file(app: &App, code: &str, number: i64) -> Result<tokio::fs::File> {
    const MISSING: Error = Error::Conflict("The server doesn't have that file.");
    let mut tx = app.db.begin().await?;
    let report = find(&mut tx, code).await?;
    let ids: Option<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT k.file_id, coalesce(f.gif_id, k.file_id)
         FROM report_files k LEFT JOIN files f ON f.id = k.file_id
         WHERE k.report_id = $1 ORDER BY k.position
         OFFSET greatest($2 - 1, 0) LIMIT least($2, 1)",
    )
    .bind(report.id)
    .bind(number.max(0))
    .fetch_optional(&mut *tx)
    .await?;
    let store = app.files.as_ref().ok_or(MISSING)?;
    let (id, content) = ids.ok_or(MISSING)?;
    let file = store.open_kept(id, content).await.map_err(|_| MISSING)?;
    note(&mut tx, report.id, &format!("opened file {number}")).await?;
    tx.commit().await?;
    Ok(file)
}

#[derive(Clone, Copy, PartialEq)]
pub enum Action {
    Hide,
    ShowAgain,
    Close,
    /// Keeps it for this many days from now.
    Keep(i32),
}

pub async fn act(app: &App, code: &str, action: Action) -> Result<String> {
    let mut tx = app.db.begin().await?;
    let mut report = find(&mut tx, code).await?;
    if let Some(server_id) = report.server_id {
        // Everything else locks the server first too.
        match events::lock_server(&mut tx, server_id).await {
            Err(Error::NotFound) => {}
            other => other?,
        }
        report = find(&mut tx, code).await?;
    }
    let (what, answer) = match action {
        Action::Hide => {
            let hidden = match report.server_id {
                // Not in the server's log. The entry could only come from a report to the host.
                Some(id) => {
                    // The space on the machine is theirs to use.
                    set_kept(&mut tx, app, report.id, None).await?;
                    handling::hide_for_host(&mut tx, id, report.id, report.message_id).await?
                }
                None => HostHid::Nothing,
            };
            if matches!(hidden, HostHid::Nothing) {
                return Err(Error::Conflict("There is no message to hide any more."));
            }
            ("hid the message", "Nobody can see the message any more.".into())
        }
        Action::ShowAgain => {
            let (Some(server_id), true) = (report.server_id, report.is_hidden) else {
                return Err(Error::Conflict("The message is not hidden."));
            };
            handling::bring_back(app, &mut tx, server_id, report.id).await?;
            ("showed the message again", "The message is back in its channel.".into())
        }
        Action::Close => {
            if report.closed_at.is_some() {
                return Err(Error::Conflict("That report is already closed."));
            }
            handling::finish(&mut tx, report.id, None).await?;
            let until = day(report.keep_until);
            ("closed it", format!("Closed. It is kept until {until}, with its files."))
        }
        Action::Keep(days) => {
            if !(0..=MOST_DAYS).contains(&days) {
                return Err(Error::Invalid(format!("Give a number of days up to {MOST_DAYS}.")));
            }
            let until: OffsetDateTime = sqlx::query_scalar(
                "UPDATE reports SET keep_until = now() + make_interval(days => $2)
                 WHERE id = $1 RETURNING keep_until",
            )
            .bind(report.id)
            .bind(days)
            .fetch_one(&mut *tx)
            .await?;
            ("changed the end date", format!("It is kept until {}.", day(until)))
        }
    };
    note(&mut tx, report.id, what).await?;
    tx.commit().await?;
    if let Err(error) = files::remove_deleted_now(app).await {
        tracing::warn!(?error, "the server will try again to move the files of a report");
    }
    Ok(answer)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_report_cannot_control_the_terminal() {
        assert_eq!(plain("hi\nyou \u{1b}[2J\u{202E}x"), "hi\n    you \\u{1b}[2J\\u{202e}x");
    }
}
