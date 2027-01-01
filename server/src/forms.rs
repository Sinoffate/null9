//! Forms of a text channel. A filled in form is a message with a list of names and answers,
//! which a later change of the form does not touch.

use std::{
    collections::{BTreeSet, HashMap},
    fmt::Write,
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    channels::Kind,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    log::Entry,
    messages::Message,
    overrides::Place,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

const FORMS_PER_CHANNEL: i64 = 3;
const FIELDS: std::ops::RangeInclusive<usize> = 1..=10;
const CHOICES: std::ops::RangeInclusive<usize> = 2..=20;
/// For the name of a form and of a field.
const NAME_CHARS: usize = 60;
const HINT_CHARS: usize = 200;
const CHOICE_CHARS: usize = 100;
const LINE_CHARS: usize = 300;
const LINES_CHARS: usize = 4_000;

/// Apps that know forms load them again after this.
const CHANGED: Error =
    Error::Refused(StatusCode::CONFLICT, "form_changed", "This form was just changed or removed.");

/// Shown as it is by apps that know no forms.
pub const NEEDED: Error = Error::Refused(
    StatusCode::FORBIDDEN,
    "form_only",
    "New messages in this channel need its form. If you don't see one, update Null9. You can \
     still reply in threads.",
);

#[derive(Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
enum FieldKind {
    Line,
    Lines,
    Choice,
    YesNo,
    File,
}

/// As it is stored, and as everyone who sees the channel gets it.
#[derive(PartialEq, Serialize, Deserialize)]
struct Field {
    id: Uuid,
    kind: FieldKind,
    name: String,
    /// Empty for none.
    hint: String,
    /// Whether it has to be filled in.
    required: bool,
    /// What to choose from. Empty for the other kinds.
    choices: Vec<String>,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Form {
    id: Uuid,
    /// Send it along with a change, and with a filled in form.
    version: i32,
    name: String,
    fields: sqlx::types::Json<Vec<Field>>,
}

/// What the list of channels says about a form.
#[derive(Serialize, Deserialize)]
pub struct Short {
    id: Uuid,
    version: i32,
    name: String,
}

#[derive(Serialize)]
pub struct Forms {
    /// The one that was made first comes first.
    forms: Vec<Form>,
}

#[derive(Deserialize)]
struct NewField {
    /// Of the field that this was until now. Left out for a new one.
    id: Option<Uuid>,
    kind: FieldKind,
    name: String,
    #[serde(default)]
    hint: String,
    #[serde(default)]
    required: bool,
    #[serde(default)]
    choices: Vec<String>,
}

#[derive(Deserialize)]
pub struct Create {
    name: String,
    fields: Vec<NewField>,
}

/// All of the form as it should be.
#[derive(Deserialize)]
pub struct Replace {
    /// The one that the person was looking at.
    version: i32,
    #[serde(flatten)]
    form: Create,
}

impl Create {
    fn check(self) -> Result<(String, Vec<Field>)> {
        let name = text::name("The name of the form", &self.name, NAME_CHARS)?;
        if !FIELDS.contains(&self.fields.len()) {
            return invalid("A form has 1 to 10 fields.");
        }
        let fields = self.fields.into_iter().map(NewField::check).collect::<Result<Vec<_>>>()?;
        if fields.iter().map(|field| &field.name).collect::<BTreeSet<_>>().len() < fields.len() {
            return invalid("Two fields have the same name.");
        }
        if fields.iter().map(|field| field.id).collect::<BTreeSet<_>>().len() < fields.len() {
            return invalid("Two fields have the same id.");
        }
        Ok((name, fields))
    }
}

impl NewField {
    fn check(self) -> Result<Field> {
        let choices = self.choices.iter().map(|c| text::name("A choice", c, CHOICE_CHARS));
        let choices = choices.collect::<Result<Vec<_>>>()?;
        if self.kind == FieldKind::Choice {
            if !CHOICES.contains(&choices.len()) {
                return invalid("A field to choose from has 2 to 20 choices.");
            }
            if choices.iter().collect::<BTreeSet<_>>().len() < choices.len() {
                return invalid("Two choices are the same.");
            }
        } else if !choices.is_empty() {
            return invalid("Only a field to choose from has choices.");
        }
        Ok(Field {
            id: self.id.unwrap_or_else(Uuid::now_v7),
            kind: self.kind,
            name: text::name("The name of a field", &self.name, NAME_CHARS)?,
            hint: text::line("The hint", &self.hint, HINT_CHARS)?,
            required: self.required,
            choices,
        })
    }
}

pub async fn list(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<Json<Forms>> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let forms = sqlx::query_as(
        "SELECT id, version, name, fields FROM forms WHERE channel_id = $1 ORDER BY id",
    )
    .bind(channel_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(Forms { forms }))
}

pub async fn create(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Form>)> {
    if body.fields.iter().any(|field| field.id.is_some()) {
        return invalid("A new form has no fields with an id yet.");
    }
    let (name, fields) = body.check()?;
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::MANAGE_CHANNELS)?;
    let (kind, count): (Kind, i64) = sqlx::query_as(
        "SELECT kind, (SELECT count(*) FROM forms WHERE channel_id = $1) FROM channels
         WHERE id = $1",
    )
    .bind(channel_id)
    .fetch_one(&mut *tx)
    .await?;
    if kind != Kind::Text {
        return Err(Error::Conflict("Only text channels have forms."));
    }
    if count >= FORMS_PER_CHANNEL {
        return Err(Error::Conflict("This channel has 3 forms, which is the most."));
    }
    let form = Form { id: Uuid::now_v7(), version: 1, name, fields: sqlx::types::Json(fields) };
    sqlx::query("INSERT INTO forms (id, channel_id, name, fields) VALUES ($1, $2, $3, $4)")
        .bind(form.id)
        .bind(channel_id)
        .bind(&form.name)
        .bind(&form.fields)
        .execute(&mut *tx)
        .await?;
    let entry = Entry::new("form_created").place(Place::Channel(channel_id));
    entry.detail("name", &form.name).add(&mut tx, &access).await?;
    events::emit(&mut tx, access.server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(form)))
}

/// Changes nothing if anyone changed the form since the caller looked at it.
pub async fn replace(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Replace>,
) -> Result<Json<Form>> {
    let kept: Vec<Uuid> = body.form.fields.iter().filter_map(|field| field.id).collect();
    let (name, fields) = body.form.check()?;
    let mut tx = app.db.begin().await?;
    let (channel_id, access, old) = lock(&mut tx, id, caller).await?;
    if old.version != body.version {
        return Err(CHANGED);
    }
    if kept.iter().any(|id| old.fields.iter().all(|field| field.id != *id)) {
        return invalid("The form has no field with that id.");
    }
    if old.name == name && *old.fields == fields {
        return Ok(Json(old));
    }
    let form = Form { id, version: old.version + 1, name, fields: sqlx::types::Json(fields) };
    sqlx::query("UPDATE forms SET version = $2, name = $3, fields = $4 WHERE id = $1")
        .bind(id)
        .bind(form.version)
        .bind(&form.name)
        .bind(&form.fields)
        .execute(&mut *tx)
        .await?;
    let differ = *old.fields != *form.fields;
    Entry::new("form_updated")
        .place(Place::Channel(channel_id))
        .change("name", &old.name, &form.name)
        .change("fields", old.fields.len(), form.fields.len())
        .detail_if("fields_changed", differ.then_some(true))
        .add(&mut tx, &access)
        .await?;
    events::emit(&mut tx, access.server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    Ok(Json(form))
}

/// Messages that were made with it stay as they are.
pub async fn delete(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (channel_id, access, form) = lock(&mut tx, id, caller).await?;
    let is_needed: bool = sqlx::query_scalar(
        "SELECT form_only AND NOT EXISTS (SELECT FROM forms WHERE channel_id = $1 AND id <> $2)
         FROM channels WHERE id = $1",
    )
    .bind(channel_id)
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    if is_needed {
        return Err(Error::Conflict(
            "New messages in this channel need this form. Turn that off first.",
        ));
    }
    sqlx::query("DELETE FROM forms WHERE id = $1").bind(id).execute(&mut *tx).await?;
    let entry = Entry::new("form_deleted").place(Place::Channel(channel_id));
    entry.detail("name", &form.name).add(&mut tx, &access).await?;
    events::emit(&mut tx, access.server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Finds a form with its channel, for someone who may change it.
async fn lock(db: &mut PgConnection, id: Uuid, caller: Caller) -> Result<(Uuid, Access, Form)> {
    let channel_id: Uuid = sqlx::query_scalar("SELECT channel_id FROM forms WHERE id = $1")
        .bind(id)
        .fetch_one(&mut *db)
        .await?;
    let access = access::lock_for_channel(db, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::MANAGE_CHANNELS)?;
    // Read now that nothing can change.
    let form = find(db, id, channel_id).await?.ok_or(Error::NotFound)?;
    Ok((channel_id, access, form))
}

async fn find(db: &mut PgConnection, id: Uuid, channel_id: Uuid) -> Result<Option<Form>> {
    let form = sqlx::query_as(
        "SELECT id, version, name, fields FROM forms WHERE id = $1 AND channel_id = $2",
    )
    .bind(id)
    .bind(channel_id)
    .fetch_optional(db)
    .await?;
    Ok(form)
}

/// Fails unless the channel has a form. Lock the server first.
pub async fn require_some(db: &mut PgConnection, channel_id: Uuid) -> Result<()> {
    let has_some: bool =
        sqlx::query_scalar("SELECT EXISTS (SELECT FROM forms WHERE channel_id = $1)")
            .bind(channel_id)
            .fetch_one(db)
            .await?;
    if has_some { Ok(()) } else { Err(Error::Conflict("This channel has no form yet.")) }
}

/// A form as an app sends it with a message.
#[derive(Deserialize)]
pub struct Sent {
    id: Uuid,
    version: i32,
    answers: Vec<SentAnswer>,
}

#[derive(Deserialize)]
struct SentAnswer {
    field_id: Uuid,
    value: Value,
}

/// A filled in form, as its message keeps it.
#[derive(Clone, Serialize, Deserialize)]
pub struct Filled {
    name: String,
    /// In the order of the fields, without those that were left empty.
    answers: Vec<Answer>,
}

#[derive(Clone, Serialize, Deserialize)]
struct Answer {
    /// The name that the field had when the form was filled in.
    name: String,
    kind: FieldKind,
    /// A text, true or false, or the id of a file of the message.
    value: Value,
}

/// Why an answer was refused. Apps show it at the field.
#[derive(Debug, Serialize)]
pub struct Wrong {
    field_id: Uuid,
    problem: &'static str,
}

impl Sent {
    /// Checks the answers against the form as it is now. Lock the server first.
    pub async fn check(
        self,
        db: &mut PgConnection,
        access: &Access,
        channel_id: Uuid,
    ) -> Result<Filled> {
        let form = find(db, self.id, channel_id).await?;
        let form = form.filter(|form| form.version == self.version).ok_or(CHANGED)?;
        let count = self.answers.len();
        let mut sent: HashMap<Uuid, Value> =
            self.answers.into_iter().map(|answer| (answer.field_id, answer.value)).collect();
        if sent.len() < count {
            return invalid("A field has two answers.");
        }
        let may_attach = access.channel(channel_id).contains(Permissions::ATTACH_FILES);
        let (mut answers, mut wrong) = (Vec::new(), Vec::new());
        for field in form.fields.0 {
            let value = sent.remove(&field.id).unwrap_or_default();
            match field.answer(value) {
                Ok(Some(value)) => {
                    answers.push(Answer { name: field.name, kind: field.kind, value });
                }
                // Whoever can't attach a file could not send the form otherwise.
                Ok(None) if field.required && (field.kind != FieldKind::File || may_attach) => {
                    wrong.push(Wrong { field_id: field.id, problem: "missing" });
                }
                Ok(None) => {}
                Err(problem) => wrong.push(Wrong { field_id: field.id, problem }),
            }
        }
        if !sent.is_empty() {
            return invalid("The form has no field with that id.");
        }
        if !wrong.is_empty() {
            return Err(Error::FormWrong(wrong));
        }
        if answers.is_empty() {
            return invalid("Fill in something first.");
        }
        Ok(Filled { name: form.name, answers })
    }
}

impl Field {
    /// The answer as it is kept, None for an empty one, or what is wrong with it.
    fn answer(&self, value: Value) -> Result<Option<Value>, &'static str> {
        let value = match (self.kind, value) {
            (_, Value::Null) => return Ok(None),
            (FieldKind::YesNo, Value::Bool(value)) => return Ok(Some(value.into())),
            (FieldKind::YesNo, _) => return Err("wrong"),
            (_, Value::String(value)) => value,
            _ => return Err("wrong"),
        };
        // PostgreSQL can't store it.
        if value.contains('\0') {
            return Err("wrong");
        }
        let (value, most) = match self.kind {
            // Spaces before the first word can matter in code.
            FieldKind::Lines => (value.trim_end().trim_start_matches(['\r', '\n']), LINES_CHARS),
            _ => (value.trim(), LINE_CHARS),
        };
        if value.trim().is_empty() {
            return Ok(None);
        }
        match self.kind {
            FieldKind::Choice if !self.choices.iter().any(|choice| choice == value) => {
                Err("not_a_choice")
            }
            FieldKind::File => match value.parse::<Uuid>() {
                Ok(id) => Ok(Some(id.to_string().into())),
                Err(_) => Err("wrong"),
            },
            FieldKind::Line if value.contains(['\r', '\n']) => Err("wrong"),
            _ if value.chars().count() > most => Err("too_long"),
            _ => Ok(Some(value.into())),
        }
    }
}

impl Filled {
    /// The files that belong to the message.
    pub fn file_ids(&self) -> Vec<Uuid> {
        let files = self.answers.iter().filter(|answer| answer.kind == FieldKind::File);
        files.filter_map(|answer| answer.value.as_str()?.parse().ok()).collect()
    }

    /// The body of the message, for search, notifications and apps that know no forms. Only
    /// what the person typed can mention people.
    pub fn as_text(&self) -> String {
        let plain = |text: &str| text.replace("<@", "< @");
        let mut body = format!("{}\n", plain(&self.name));
        for answer in &self.answers {
            let name = plain(&answer.name);
            let value = answer.value.as_str().unwrap_or_default();
            // Writing to a text cannot fail.
            let _ = match answer.kind {
                FieldKind::Line => write!(body, "\n{name}: {value}"),
                FieldKind::Lines => write!(body, "\n{name}:\n{value}"),
                FieldKind::Choice => write!(body, "\n{name}: {}", plain(value)),
                FieldKind::YesNo if answer.value == true => write!(body, "\n{name}: Yes"),
                FieldKind::YesNo => write!(body, "\n{name}: No"),
                FieldKind::File => write!(body, "\n{name}: see the file"),
            };
        }
        body
    }
}

impl Filled {
    /// Only what the person typed, without the names that whoever made the form chose.
    pub fn typed(&self) -> String {
        let typed = |answer: &&Answer| matches!(answer.kind, FieldKind::Line | FieldKind::Lines);
        let values = self.answers.iter().filter(typed).filter_map(|answer| answer.value.as_str());
        values.collect::<Vec<_>>().join("\n")
    }
}

/// Fails for a message made with a form, whose answers would otherwise go unchecked.
pub fn refuse_edit(message: &Message) -> Result<()> {
    if message.form.is_some() {
        return Err(Error::Conflict("A filled in form can't be changed once it is sent."));
    }
    Ok(())
}
