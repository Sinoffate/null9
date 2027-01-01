//! Several machines with one group's data: one is in charge, and the others wait with a copy
//! until the host lets one of them take over. `docs/spare-server.md` has the rules.

use std::{
    collections::HashMap,
    fs,
    net::{SocketAddr, TcpListener},
    path::PathBuf,
    sync::{Arc, Mutex, MutexGuard, OnceLock},
    time::{Duration, Instant},
};

use axum::{
    Router,
    extract::{DefaultBodyLimit, Request, State},
    http::StatusCode,
    middleware::Next,
    response::{IntoResponse, Response},
    routing::{get, post},
};
use futures_util::future::join_all;
use reqwest::{Client, redirect};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use sqlx::{
    PgPool,
    postgres::{PgConnectOptions, PgPoolOptions},
};
use time::OffsetDateTime;
use tokio::{
    sync::{self, Notify, watch},
    time::{sleep, timeout},
};
use uuid::Uuid;

use crate::{
    App, about,
    auth::ClientAddress,
    config::Config,
    error::{Error, Result},
    extract::Json,
    pool, serve,
    two_factor::Used,
    update_tables,
};

mod moving;
mod opening;
mod record;
pub mod removals;
mod shelf;
mod shown;
mod taking_over;

pub use moving::{
    OldSays, Verdict, arrive, keep_record, open_door, sign_move, standing_of, take_back,
    who_answers,
};
use record::{HandOver, Key, Record};
pub use shelf::OldMachine;
use shelf::Shelf;
pub use taking_over::HandedOver;

pub use shown::{last, machines};
pub use taking_over::command as take_over;

/// How often a machine asks the others whether one has a higher record.
const ASK_EVERY: Duration = Duration::from_secs(10);
/// A main that starts waits this long for the others to answer. After that it serves, or a
/// broken spare would keep the group out.
const WAIT_FOR_OTHERS: Duration = Duration::from_secs(30);
const PATIENCE: Duration = Duration::from_secs(3);
/// What still runs when another machine took over gets this long.
const LAST_REQUESTS: Duration = Duration::from_secs(3);
/// The button works only with a copy that is not older, and an older one ends all sign-ins.
const FRESH: Duration = Duration::from_secs(60 * 60);
/// A sign of life from further in the future says nothing about the age of a copy.
const CLOCKS_DIFFER: Duration = Duration::from_secs(5 * 60);
const LONGEST_ANSWER: usize = 16 * 1024;

const NO_SPARE: Error = Error::Refused(
    StatusCode::NOT_FOUND,
    "no_spare",
    "This server has no spare. The person who runs it can add one on the machine.",
);

pub struct Settings {
    pub machine: i32,
    /// The same on all machines of the group.
    pub key: [u8; 32],
    /// Has to be on the disk of this machine, outside the database.
    pub dir: PathBuf,
    /// The list of machines. Only the host changes it.
    pub list: PathBuf,
    /// The database that `deploy/spare.sh` makes for the machines.
    pub database: String,
    /// Certificates to trust besides the usual ones, when a server that moved asks the old one.
    pub roots: Option<PathBuf>,
}

#[derive(Clone, Deserialize)]
struct Group {
    group: Uuid,
    machines: Vec<Machine>,
}

#[derive(Clone, Deserialize)]
struct Machine {
    number: i32,
    /// Where apps find it.
    address: String,
    /// Where this machine reaches it, through the tunnel between the two. It takes only plain
    /// HTTP, because the tunnel encrypts it.
    #[serde(default)]
    ask: Option<String>,
    /// The server moved away from it, or to it, with `deploy/move.sh`. Its records count, and
    /// nothing else.
    #[serde(default)]
    moved: bool,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
enum Phase {
    /// Asking the others before it opens the door.
    Starting,
    InCharge,
    Waiting,
    /// It took over, and does what comes before the door opens.
    Opening,
    /// Another machine is in charge, or is about to be.
    Closed,
}

/// What any machine tells anyone.
#[derive(Clone, Deserialize, Serialize)]
pub struct Status {
    group: Uuid,
    machine: i32,
    state: Phase,
    /// The highest that this machine knows.
    record: Option<String>,
    /// On a spare: the last sign of life of the main in its copy.
    #[serde(default, with = "time::serde::rfc3339::option")]
    copied_until: Option<OffsetDateTime>,
    /// On a spare: whether it follows the main right now.
    #[serde(default)]
    follows: Option<bool>,
    /// On the main: what a spare has to sign to ask it to stop.
    #[serde(default)]
    nonce: Option<Uuid>,
}

struct LastCopy {
    until: OffsetDateTime,
    follows: bool,
}

impl LastCopy {
    /// `None` if nobody can say.
    fn age(&self) -> Option<Duration> {
        let now = OffsetDateTime::now_utc();
        // Below zero, it does not fit.
        (self.until <= now + CLOCKS_DIFFER)
            .then(|| (now - self.until).try_into().unwrap_or_default())
    }

    fn is_fresh(&self) -> bool {
        self.age().is_some_and(|age| age <= FRESH)
    }
}

pub struct Spare {
    machine: i32,
    key: Key,
    shelf: Shelf,
    list: PathBuf,
    /// Is read again each time, and this one counts while the file can't be read.
    group: Mutex<Group>,
    database: String,
    roots: Option<PathBuf>,
    machines_db: OnceLock<PgPool>,
    client: Client,
    phase: Mutex<Phase>,
    /// The highest record.
    known: Mutex<Option<(Record, String)>>,
    /// The door must be shut: another machine has a higher record, or asked to take over.
    shut: watch::Sender<bool>,
    nonce: Mutex<Uuid>,
    /// Up to where a spare has to copy, once this machine has stopped for it.
    place: Mutex<Option<String>>,
    /// Second steps that were used for the button.
    used: Mutex<Vec<Used>>,
    /// One try to take over at a time.
    busy: sync::Mutex<()>,
    took_over: Notify,
    /// What the others said last.
    heard: Mutex<HashMap<i32, (Status, Instant)>>,
}

fn locked<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|e| e.into_inner())
}

fn read_group(list: &PathBuf) -> Result<Group, String> {
    let explain = |e: &dyn std::fmt::Display| format!("cannot read {}: {e}", list.display());
    let found = fs::read(list).map_err(|e| explain(&e))?;
    let group: Group = serde_json::from_slice(&found).map_err(|e| explain(&e))?;
    let is_right = |machine: &Machine| {
        let ask = machine.ask.as_deref();
        machine.number > 0
            && machine.address.starts_with("https://")
            && ask.is_none_or(|ask| ask.starts_with("http://"))
    };
    if group.machines.iter().all(is_right) {
        Ok(group)
    } else {
        Err(explain(&"a machine in it has no number, or a wrong address"))
    }
}

/// Whether a machine keeps a record of who is in charge in this folder.
pub fn has_record(dir: PathBuf) -> Result<bool, String> {
    let found = Shelf::new(dir).record();
    found.map(|record| record.is_some()).map_err(unreadable)
}

fn unreadable(error: std::io::Error) -> String {
    format!("cannot read what this machine keeps about takeovers: {error}")
}

/// The record that this machine keeps, signed with this key. There are two lines if `sign_again`
/// was the last to write it, and then either key fits.
fn fitting(key: &Key, group: Uuid, kept: &str) -> Option<(Record, String)> {
    kept.lines().find_map(|token| Some((key.read_record(group, token)?, token.to_owned())))
}

/// Signs the record that this machine keeps with a new key. Doing it twice changes nothing, so
/// it can be done again after a power cut. Returns whether there is a record.
///
/// The one with the old key stays below it. So the server still starts if the power goes out
/// before the new key is in its place.
pub fn sign_again(settings: Settings, new: &[u8; 32]) -> Result<bool, String> {
    let group = read_group(&settings.list)?.group;
    let shelf = Shelf::new(settings.dir);
    let failed = |e| format!("cannot use what this machine keeps about takeovers: {e}");
    let Some(kept) = shelf.record().map_err(failed)? else { return Ok(false) };
    let new = Key::new(new);
    if fitting(&new, group, &kept).is_some() {
        return Ok(true);
    }
    let (record, old) = fitting(&Key::new(&settings.key), group, &kept)
        .ok_or("The record of who is in charge was signed with another key.")?;
    let token = new.sign_record(&record).map_err(|e| format!("{e:?}"))?;
    shelf.keep_record(&format!("{token}\n{old}")).map_err(failed)?;
    Ok(true)
}

impl Spare {
    pub fn open(settings: Settings) -> Result<Self, String> {
        let key = Key::new(&settings.key);
        let group = read_group(&settings.list)?;
        let shelf = Shelf::new(settings.dir);
        let known = shelf.record().map_err(unreadable)?;
        // Without the right one, it might open the door though another machine is in charge.
        let known = known
            .map(|kept| {
                fitting(&key, group.group, &kept).ok_or(
                    "The record of who is in charge is not from this group of machines. Its key \
                     or its list of machines was changed.",
                )
            })
            .transpose()?;
        Ok(Self {
            machine: settings.machine,
            key,
            shelf,
            list: settings.list,
            group: Mutex::new(group),
            database: settings.database,
            roots: settings.roots,
            machines_db: OnceLock::new(),
            client: Client::builder()
                .no_proxy()
                .redirect(redirect::Policy::none())
                .timeout(PATIENCE)
                .build()
                .expect("the HTTP client has no settings that can fail"),
            phase: Mutex::new(Phase::Starting),
            known: Mutex::new(known),
            shut: watch::Sender::new(false),
            nonce: Mutex::new(Uuid::new_v4()),
            place: Mutex::default(),
            used: Mutex::default(),
            busy: sync::Mutex::default(),
            took_over: Notify::new(),
            heard: Mutex::default(),
        })
    }

    fn group(&self) -> Group {
        let mut last = locked(&self.group);
        match read_group(&self.list) {
            // The group itself never changes while the server runs.
            Ok(group) if group.group == last.group => *last = group,
            Ok(_) => tracing::warn!("the list of machines is from another group"),
            Err(error) => tracing::warn!(error, "using the list of machines from before"),
        }
        last.clone()
    }

    fn others(&self) -> Vec<Machine> {
        let mut machines = self.group().machines;
        machines.retain(|machine| machine.number != self.machine && !machine.moved);
        machines
    }

    /// How many other machines hold a copy.
    pub fn count(&self) -> usize {
        self.others().len()
    }

    fn machines_db(&self, app: &App) -> &PgPool {
        self.machines_db.get_or_init(|| {
            let options = app.db.connect_options().as_ref().clone().database(&self.database);
            PgPoolOptions::new()
                .max_connections(3)
                .acquire_timeout(PATIENCE)
                .connect_lazy_with(options.options([("statement_timeout", "25s")]))
        })
    }

    fn phase(&self) -> Phase {
        *locked(&self.phase)
    }

    pub fn is_shut(&self) -> bool {
        *self.shut.borrow()
    }

    /// Whether the highest record, or the lack of one, puts this machine in charge. Before the
    /// first takeover that is the first machine.
    fn is_in_charge(&self) -> bool {
        in_charge(&locked(&self.known)) == self.machine
    }

    /// The term of the machine in charge, which is 0 before the first takeover.
    fn term(&self) -> i64 {
        locked(&self.known).as_ref().map_or(0, |(record, _)| record.term)
    }

    fn open_door(&self) -> bool {
        // Holds up `learn`, so that nothing it finds out gets lost here.
        let known = locked(&self.known);
        let may_open = in_charge(&known) == self.machine;
        self.shut.send_replace(!may_open);
        may_open
    }

    /// Takes in a record from anyone. False if no machine of this group signed it.
    fn learn(&self, token: &str) -> Result<bool> {
        let group = self.group();
        let record = self.key.read_record(group.group, token);
        let is_listed = |record: &Record| group.machines.iter().any(|m| m.number == record.machine);
        let Some(record) = record.filter(is_listed) else { return Ok(false) };
        let mut known = locked(&self.known);
        if !record.is_higher_than(known.as_ref().map(|(record, _)| record)) {
            return Ok(true);
        }
        *known = Some((record, token.to_owned()));
        if record.machine != self.machine {
            // Before anything that could fail.
            self.shut.send_replace(true);
            tracing::warn!(term = record.term, machine = record.machine, "another is in charge");
        }
        self.shelf.keep_record(token).map_err(|error| {
            Error::Internal(format!("could not keep the record of who is in charge: {error}"))
        })?;
        Ok(true)
    }

    async fn copy(&self, app: &App) -> Result<LastCopy> {
        let query = "SELECT at, follows() FROM sign_of_life";
        let (until, follows) = sqlx::query_as(query).fetch_one(self.machines_db(app)).await?;
        Ok(LastCopy { until, follows })
    }

    async fn status(&self, app: &App) -> Status {
        let state = self.phase();
        let copy = if state == Phase::Waiting { self.copy(app).await.ok() } else { None };
        Status {
            group: locked(&self.group).group,
            machine: self.machine,
            state,
            record: locked(&self.known).as_ref().map(|(_, token)| token.clone()),
            copied_until: copy.as_ref().map(|copy| copy.until),
            follows: copy.map(|copy| copy.follows),
            nonce: (state == Phase::InCharge).then(|| *locked(&self.nonce)),
        }
    }

    /// Asks another machine for something. `None` if it can't be reached.
    async fn ask<T: DeserializeOwned>(
        &self,
        machine: &Machine,
        path: &str,
        body: Option<serde_json::Value>,
    ) -> Option<T> {
        let url =
            format!("{}/api/v1/takeover{path}", machine.ask.as_deref()?.trim_end_matches('/'));
        let request = match body {
            None => self.client.get(url),
            Some(body) => self.client.post(url).json(&body),
        };
        let mut reply = request.send().await.ok()?.error_for_status().ok()?;
        let mut answer = Vec::new();
        while let Some(part) = reply.chunk().await.ok()? {
            answer.extend_from_slice(&part);
            if answer.len() > LONGEST_ANSWER {
                return None;
            }
        }
        serde_json::from_slice(&answer).ok()
    }

    /// Asks all other machines, and takes in their records. Returns what each one said that
    /// answered, and whether that was all of them.
    async fn ask_others(&self) -> (Vec<(Machine, Status)>, bool) {
        let others = self.others();
        let group = locked(&self.group).group;
        let count = others.len();
        let answers = join_all(others.into_iter().map(async |machine| {
            let status: Option<Status> = self.ask(&machine, "", None).await;
            let is_right = |s: &Status| s.group == group && s.machine == machine.number;
            status.filter(is_right).map(|status| (machine, status))
        }));
        let answers: Vec<_> = answers.await.into_iter().flatten().collect();
        for (machine, status) in &answers {
            if let Some(token) = &status.record
                && let Err(error) = self.learn(token)
            {
                tracing::error!(?error, "could not take in a record");
            }
            locked(&self.heard).insert(machine.number, (status.clone(), Instant::now()));
        }
        self.ask_old_machine().await;
        let all = answers.len() == count;
        (answers, all)
    }

    async fn keep_asking(&self) {
        loop {
            sleep(ASK_EVERY).await;
            self.ask_others().await;
        }
    }

    /// Asks the others whether one took over while this machine was off. Returns whether this
    /// one is still in charge.
    async fn before_the_door_opens(&self, longest: Duration) -> bool {
        let started = Instant::now();
        loop {
            let (_, all_answered) = self.ask_others().await;
            if !self.is_in_charge() || all_answered || started.elapsed() >= longest {
                return self.open_door();
            }
            sleep(Duration::from_secs(1)).await;
        }
    }

    /// What this machine has to do now, going by what it keeps and by its database.
    async fn standing(&self, db: &PgPool) -> Result<Phase, String> {
        let kept = |e| format!("Cannot read what this machine keeps about takeovers: {e}");
        if self.shelf.takeover().map_err(kept)?.is_some() {
            return Ok(Phase::Opening);
        }
        let is_copy: bool = sqlx::query_scalar("SELECT pg_is_in_recovery()")
            .fetch_one(db)
            .await
            .map_err(|e| format!("Cannot ask the database: {e}"))?;
        if is_copy {
            return Ok(Phase::Waiting);
        }
        let hands_over = self.shelf.still_handing_over().map_err(kept)?.is_some();
        if hands_over || !self.is_in_charge() {
            return Ok(Phase::Closed);
        }
        Ok(if self.is_held().map_err(kept)? { Phase::Opening } else { Phase::Starting })
    }

    /// Runs the server in whatever part this machine has, until `stop` completes.
    pub async fn run(
        self: Arc<Self>,
        options: PgConnectOptions,
        config: Config,
        listener: TcpListener,
        stop: impl Future<Output = ()> + Send + 'static,
    ) -> Result<(), String> {
        let (stopping, stopped) = watch::channel(false);
        tokio::spawn(async move {
            stop.await;
            let _ = stopping.send(true);
        });
        listener.set_nonblocking(true).map_err(|e| e.to_string())?;
        // Nobody else can be in charge right after a takeover without having told this machine.
        let mut just_took_over = false;
        while !*stopped.borrow() {
            let db = pool(options.clone()).await?;
            let app = App::new(db.clone(), config.clone());
            let phase = self.standing(&db).await?;
            *locked(&self.phase) = phase;
            tracing::info!(?phase, machine = self.machine, "spare server");
            // Ends the connections of this part once it is over. A proxy would go on using them.
            let (part, is_over) = watch::channel(());
            let door = while_shut(&app, &listener, stopped.clone(), is_over);
            let work = async {
                match phase {
                    Phase::Opening if self.is_held().unwrap_or(false) => {
                        // What takes long comes before the last question to the old machine.
                        if self.finish_takeover(&app, &options).await {
                            self.hold(&app).await;
                        }
                        false
                    }
                    Phase::Opening => {
                        just_took_over = self.finish_takeover(&app, &options).await;
                        false
                    }
                    Phase::Waiting => {
                        self.wait(&app).await;
                        false
                    }
                    Phase::Closed => {
                        self.stay_closed(&app, &options).await;
                        false
                    }
                    Phase::Starting | Phase::InCharge => {
                        let is_new = std::mem::take(&mut just_took_over);
                        let longest = if is_new { Duration::ZERO } else { WAIT_FOR_OTHERS };
                        self.before_the_door_opens(longest).await
                    }
                }
            };
            let may_open = tokio::select! {
                result = door => {
                    result.map_err(|e| e.to_string())?;
                    false
                }
                may_open = work => may_open,
            };
            drop(part);
            if may_open {
                update_tables(options.clone()).await?;
                self.serve(app, &listener, stopped.clone()).await?;
            }
            // Waits for the last queries, and nothing new gets a connection.
            if timeout(LAST_REQUESTS, db.close()).await.is_err() {
                tracing::warn!("some requests were cut off");
            }
        }
        Ok(())
    }

    /// Serves everyone, until this machine stops or is not in charge any more.
    async fn serve(
        &self,
        app: App,
        listener: &TcpListener,
        mut stopped: watch::Receiver<bool>,
    ) -> Result<(), String> {
        *locked(&self.phase) = Phase::InCharge;
        app.announce().await.map_err(|e| format!("{e:?}"))?;
        let mut shut = self.shut.subscribe();
        let stop = async move {
            tokio::select! {
                _ = stopped.wait_for(|stopped| *stopped) => {}
                _ = shut.wait_for(|shut| *shut) => {}
            }
        };
        let mut shut = self.shut.subscribe();
        let cut = async {
            let _ = shut.wait_for(|shut| *shut).await;
            // The middleware already refuses everything new.
            *locked(&self.phase) = Phase::Closed;
            sleep(LAST_REQUESTS).await;
        };
        let listener = again(listener).map_err(|e| e.to_string())?;
        tokio::select! {
            result = serve(app, listener, stop) => result.map_err(|e| e.to_string()),
            () = cut => Ok(()),
            () = self.keep_asking() => Ok(()),
        }
    }

    /// Waits with a copy, until this machine took over or the database is no copy any more.
    async fn wait(&self, app: &App) {
        // One that stopped with a command unanswered. Whoever gave it has seen that.
        let _ = self.shelf.forget_command();
        let commands = async {
            loop {
                self.answer_command(app).await;
                sleep(Duration::from_secs(1)).await;
            }
        };
        let promoted = async {
            loop {
                sleep(ASK_EVERY).await;
                let query = sqlx::query_scalar("SELECT pg_is_in_recovery()");
                if let Ok(false) = query.fetch_one(&app.db).await {
                    break;
                }
            }
        };
        tokio::select! {
            () = commands => {}
            () = self.keep_asking() => {}
            () = promoted => {}
            () = self.took_over.notified() => {}
        }
    }
}

fn in_charge(known: &Option<(Record, String)>) -> i32 {
    known.as_ref().map_or(1, |(record, _)| record.machine)
}

/// Another handle to the same open port, so that it is never closed in between.
fn again(listener: &TcpListener) -> std::io::Result<tokio::net::TcpListener> {
    tokio::net::TcpListener::from_std(listener.try_clone()?)
}

/// Answers the few questions that a machine answers while it isn't in charge, until the server
/// stops or the other end of `is_over` is gone.
async fn while_shut(
    app: &App,
    listener: &TcpListener,
    mut stopped: watch::Receiver<bool>,
    mut is_over: watch::Receiver<()>,
) -> std::io::Result<()> {
    let service = shut_router(app.clone()).into_make_service_with_connect_info::<SocketAddr>();
    axum::serve(again(listener)?, service)
        .with_graceful_shutdown(async move {
            tokio::select! {
                _ = stopped.wait_for(|stopped| *stopped) => {}
                _ = is_over.changed() => {}
            }
        })
        .await
}

fn shut_router(app: App) -> Router {
    Router::new()
        // The program runs, which is all that Docker has to know.
        .route("/healthz", get(async || "ok"))
        .route("/api/v1/about", get(about::show))
        .route("/api/v1/takeover", get(show))
        .route("/api/v1/takeover/record", post(show_record))
        .route("/api/v1/takeover/hand-over", post(hand_over))
        .route("/api/v1/takeover/start", post(taking_over::start))
        .fallback(async |app: FromApp| of(&app).map_or(NO_SPARE, |spare| spare.refusal()))
        .layer(DefaultBodyLimit::max(64 * 1024))
        .layer(axum::middleware::from_fn(crate::log_request))
        .with_state(app)
}

fn not_in_charge() -> Error {
    Error::Refused(
        StatusCode::SERVICE_UNAVAILABLE,
        "not_in_charge",
        "Another machine is in charge of this server now, or is about to be.",
    )
}

/// Refuses everything from the moment on when this machine is not in charge any more.
pub async fn guard(State(app): State<App>, request: Request, next: Next) -> Response {
    let is_shut = app.config.spare.as_ref().is_some_and(|spare| spare.is_shut());
    let is_open_to_all = request.uri().path().starts_with("/api/v1/takeover");
    if is_shut && !is_open_to_all {
        return not_in_charge().into_response();
    }
    next.run(request).await
}

type FromApp = State<App>;

fn of(app: &App) -> Result<&Arc<Spare>> {
    app.config.spare.as_ref().ok_or(NO_SPARE)
}

/// Who is in charge, and how the copy is.
pub async fn show(app: FromApp, ClientAddress(address): ClientAddress) -> Result<Json<Status>> {
    app.limits.stranger(address)?;
    Ok(Json(of(&app)?.status(&app).await))
}

#[derive(Deserialize)]
pub struct ShowRecord {
    record: String,
}

/// Someone shows this machine a record. A right one that is higher shuts it, so nobody has to
/// be signed in for it.
pub async fn show_record(
    app: FromApp,
    ClientAddress(address): ClientAddress,
    Json(body): Json<ShowRecord>,
) -> Result<Json<Status>> {
    app.limits.stranger(address)?;
    let spare = of(&app)?;
    if !spare.learn(&body.record)? {
        return Err(Error::Invalid("That is no record of this group of machines.".into()));
    }
    Ok(Json(spare.status(&app).await))
}

#[derive(Deserialize)]
pub struct AskToHandOver {
    request: String,
}

/// A spare asks this main to stop, and then again until it says up to where the copy has to go.
pub async fn hand_over(
    app: FromApp,
    ClientAddress(address): ClientAddress,
    Json(body): Json<AskToHandOver>,
) -> Result<Json<HandedOver>> {
    app.limits.stranger(address)?;
    let spare = of(&app)?;
    Ok(Json(spare.stop_for(&body.request)?))
}
