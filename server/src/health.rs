//! Measures the machine that this server runs on, and warns the people who run it before
//! something runs full. It reads only what any program on the machine can read. The numbers
//! stay here, and none of them is about a person.

use std::{
    collections::{HashSet, VecDeque},
    fs, io,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard},
    time::{Duration, Instant},
};

use serde::Serialize;
use sqlx::PgPool;
use time::OffsetDateTime;
use tokio::{
    sync::watch,
    time::{self as clock, MissedTickBehavior},
};
use uuid::Uuid;

use crate::{
    App, accounts,
    auth::Caller,
    error::{Error, Result},
    extract::Json,
    presence::Everywhere,
};

type State = axum::extract::State<App>;

const EVERY: Duration = Duration::from_secs(60);
/// For how many rounds a number may be missing before its warning ends.
const MISSING: u32 = 10;
/// How many of those make one row of the history.
const ROUNDS_PER_ROW: u32 = 10;

#[derive(Clone, Copy, Debug, PartialEq, PartialOrd, Serialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Level {
    Fine,
    Watch,
    Act,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum About {
    Files,
    /// Its disk, which is often the same one.
    Database,
    Memory,
    Upload,
}

/// Something that the host is warned about once, until it is fine again.
#[derive(Clone, Debug, PartialEq, Serialize, sqlx::FromRow)]
pub struct Warning {
    about: About,
    /// A new one each time, so that an app knows which ones it has shown.
    id: Uuid,
    level: Level,
    #[serde(with = "time::serde::rfc3339")]
    at: OffsetDateTime,
}

/// When something counts as short. All of these are percentages that are left.
#[derive(Clone, Copy)]
struct Limits {
    watch: f64,
    act: f64,
    /// Fine only counts as fine again from here, so that a number that goes up and down
    /// around a limit doesn't warn each time.
    fine: f64,
    /// For how many minutes in a row, because some things are short for a moment every day.
    minutes: usize,
}

const DISK: Limits = Limits { watch: 15.0, act: 5.0, fine: 17.0, minutes: 1 };
const MEMORY: Limits = Limits { watch: 10.0, act: 5.0, fine: 15.0, minutes: 10 };
const PROCESSOR: Limits = Limits { watch: 20.0, act: 5.0, fine: 30.0, minutes: 10 };
const UPLOAD: Limits = Limits { watch: 15.0, act: 5.0, fine: 25.0, minutes: 10 };

/// What was left of one thing lately.
struct Gauge {
    limits: Limits,
    recent: VecDeque<f64>,
    /// For how many rounds the server couldn't tell.
    missing: u32,
}

impl Gauge {
    fn new(limits: Limits) -> Self {
        Self { limits, recent: VecDeque::new(), missing: 0 }
    }

    fn hear(&mut self, left: Option<f64>) -> Level {
        let Some(left) = left else {
            self.missing = self.missing.saturating_add(1);
            return self.level();
        };
        self.missing = 0;
        if self.recent.len() == self.limits.minutes {
            self.recent.pop_front();
        }
        self.recent.push_back(left);
        self.level()
    }

    fn has_all(&self, is: impl Fn(f64) -> bool) -> bool {
        self.recent.len() == self.limits.minutes && self.recent.iter().all(|left| is(*left))
    }

    fn level(&self) -> Level {
        if self.has_all(|left| left <= self.limits.act) {
            Level::Act
        } else if self.has_all(|left| left <= self.limits.watch) {
            Level::Watch
        } else {
            Level::Fine
        }
    }

    /// Adds a warning if this got worse, and takes it away once this is fine again.
    fn update(&self, about: About, warnings: &mut Vec<Warning>) {
        if self.missing >= MISSING {
            // Nobody knows any more, such as after a change to the settings.
            warnings.retain(|warning| warning.about != about);
            return;
        }
        let level = self.level();
        let before = warnings.iter().find(|warning| warning.about == about);
        if level > before.map_or(Level::Fine, |warning| warning.level) {
            tracing::warn!(?about, ?level, "this machine is running short");
            warnings.retain(|warning| warning.about != about);
            // The database keeps no more than this.
            let at = OffsetDateTime::now_utc().truncate_to_microsecond();
            warnings.push(Warning { about, id: Uuid::now_v7(), level, at });
        } else if self.has_all(|left| left >= self.limits.fine) {
            warnings.retain(|warning| warning.about != about);
        }
    }
}

/// In bytes, as `df` and `free` count it.
#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
pub struct Space {
    pub used: u64,
    pub free: u64,
}

impl Space {
    fn left(self) -> f64 {
        percent(self.free, self.used + self.free)
    }
}

fn percent(part: u64, all: u64) -> f64 {
    if all == 0 { 0.0 } else { part as f64 / all as f64 * 100.0 }
}

/// What only ever goes up while the machine runs.
#[derive(Clone, Copy)]
pub struct Counters {
    pub at: Instant,
    pub processor: Option<Ticks>,
    pub network: Option<Bytes>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Ticks {
    pub idle: u64,
    pub all: u64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Bytes {
    pub sent: u64,
    pub received: u64,
}

impl Counters {
    /// In percent since `before`.
    fn processor_used(&self, before: &Self) -> Option<f64> {
        let (now, before) = (self.processor?, before.processor?);
        let all = now.all.checked_sub(before.all).filter(|all| *all > 0)?;
        // The kernel says that the time spent waiting for a disk can also go down.
        Some(100.0 - percent(now.idle.saturating_sub(before.idle).min(all), all))
    }

    /// A second, since `before`.
    fn network(&self, before: &Self) -> Option<Bytes> {
        let (now, then) = (self.network?, before.network?);
        let seconds = self.at.duration_since(before.at).as_secs_f64();
        // Less than before after a network card was taken away.
        let rate = |now: u64, then: u64| Some((now.checked_sub(then)? as f64 / seconds) as u64);
        (seconds > 0.0).then_some(())?;
        Some(Bytes {
            sent: rate(now.sent, then.sent)?,
            received: rate(now.received, then.received)?,
        })
    }
}

/// The machine to look at. Tests use one that is made up, because how full the real one is
/// must not change what they find.
#[derive(Clone)]
pub struct Machine {
    pub look: Arc<dyn Fn() -> Look + Send + Sync>,
    pub every: Duration,
    /// How much its line can send, as its owner says.
    pub upload_mbps: Option<i64>,
}

impl Machine {
    /// This one. `database` is a folder on the disk that holds the database.
    pub fn real(
        files: Option<PathBuf>,
        database: Option<PathBuf>,
        upload_mbps: Option<i64>,
    ) -> Self {
        let look = move || Look::take(files.as_deref(), database.as_deref());
        Self { look: Arc::new(look), every: EVERY, upload_mbps }
    }
}

/// One look at the machine.
#[derive(Clone)]
pub struct Look {
    pub files: Option<Space>,
    pub database: Option<Space>,
    pub same_disk: bool,
    pub memory: Option<Space>,
    pub counters: Counters,
}

impl Look {
    /// Can take a while when a disk sleeps.
    fn take(files: Option<&Path>, database: Option<&Path>) -> Self {
        let read = |path| fs::read_to_string(path).ok();
        let network = || network(&read("/proc/net/route")?, &read("/proc/net/dev")?);
        Self {
            files: files.and_then(|path| disk(path).ok()),
            database: database.and_then(|path| disk(path).ok()),
            same_disk: files.zip(database).is_some_and(|(a, b)| are_on_one_disk(a, b)),
            memory: read("/proc/meminfo").and_then(|text| memory(&text)),
            counters: Counters {
                at: Instant::now(),
                processor: read("/proc/stat").and_then(|text| processor(&text)),
                network: network(),
            },
        }
    }
}

#[cfg(unix)]
fn disk(path: &Path) -> io::Result<Space> {
    let disk = rustix::fs::statvfs(path)?;
    let bytes = |blocks: u64| blocks.saturating_mul(disk.f_frsize);
    // Without what only the system's own user may still fill.
    let used = disk.f_blocks.saturating_sub(disk.f_bfree);
    Ok(Space { used: bytes(used), free: bytes(disk.f_bavail) })
}

#[cfg(not(unix))]
fn disk(_path: &Path) -> io::Result<Space> {
    Err(io::ErrorKind::Unsupported.into())
}

#[cfg(unix)]
fn are_on_one_disk(a: &Path, b: &Path) -> bool {
    use std::os::unix::fs::MetadataExt;
    let device = |path| fs::metadata(path).map(|found| found.dev()).ok();
    device(a).is_some() && device(a) == device(b)
}

#[cfg(not(unix))]
fn are_on_one_disk(_a: &Path, _b: &Path) -> bool {
    false
}

/// Reads `/proc/meminfo`.
fn memory(text: &str) -> Option<Space> {
    let find = |name: &str| {
        let rest = text.lines().find_map(|line| line.strip_prefix(name))?;
        rest.trim().strip_suffix(" kB")?.parse::<u64>().ok()
    };
    let (all, free) = (find("MemTotal:")?, find("MemAvailable:")?);
    Some(Space { used: all.saturating_sub(free) * 1024, free: free * 1024 })
}

/// Reads `/proc/stat`.
fn processor(text: &str) -> Option<Ticks> {
    let numbers = text.lines().find_map(|line| line.strip_prefix("cpu "))?;
    // What comes after these eight is counted in them already.
    let numbers: Vec<u64> =
        numbers.split_whitespace().take(8).map(str::parse).collect::<Result<_, _>>().ok()?;
    let (idle, waiting) = (numbers.get(3)?, numbers.get(4)?);
    Some(Ticks { idle: idle + waiting, all: numbers.iter().sum() })
}

/// Reads `/proc/net/route` and `/proc/net/dev`. Counts only the connection to the internet,
/// because the same data also goes through others inside the machine.
fn network(routes: &str, devices: &str) -> Option<Bytes> {
    let outward: HashSet<&str> = routes
        .lines()
        .skip(1)
        .filter_map(|line| {
            let parts: Vec<&str> = line.split_whitespace().collect();
            let (device, to, mask) = (parts.first()?, parts.get(1)?, parts.get(7)?);
            (*to == "00000000" && *mask == "00000000").then_some(*device)
        })
        .collect();
    let mut found = None;
    for line in devices.lines() {
        let Some((name, numbers)) = line.split_once(':') else { continue };
        if !outward.contains(name.trim()) {
            continue;
        }
        let numbers: Vec<u64> = numbers.split_whitespace().flat_map(str::parse).collect();
        let total: &mut Bytes = found.get_or_insert_default();
        total.received += numbers.first()?;
        total.sent += numbers.get(8)?;
    }
    found
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize)]
struct InCalls {
    people: i32,
    streams: i32,
}

impl InCalls {
    fn count(present: &Everywhere) -> Self {
        let mut found = Self::default();
        for server in present.values() {
            let (people, streams) = server.count_in_calls();
            found.people += people as i32;
            found.streams += streams as i32;
        }
        found
    }
}

#[derive(Clone, Serialize)]
struct Rated<T> {
    #[serde(flatten)]
    amount: T,
    state: Level,
}

#[derive(Clone, Serialize)]
struct Processor {
    /// In percent.
    used: f64,
}

#[derive(Clone, Serialize)]
struct Network {
    /// In bytes a second.
    sent: u64,
    received: u64,
    /// What the host said the line can send.
    most: Option<u64>,
}

/// How the machine does. Something is missing where the server can't tell.
#[derive(Clone, Serialize)]
pub struct Now {
    #[serde(with = "time::serde::rfc3339")]
    at: OffsetDateTime,
    files: Option<Rated<Space>>,
    database: Option<Rated<Space>>,
    same_disk: bool,
    memory: Option<Rated<Space>>,
    processor: Option<Rated<Processor>>,
    network: Option<Rated<Network>>,
    calls: InCalls,
}

#[derive(Serialize)]
pub struct Shown {
    #[serde(flatten)]
    now: Now,
    warnings: Arc<Vec<Warning>>,
}

/// What the rest of the server needs to know about this.
#[derive(Default)]
pub struct Health {
    now: Mutex<Option<Now>>,
    pub warnings: watch::Sender<Arc<Vec<Warning>>>,
}

impl Health {
    fn lock(&self) -> MutexGuard<'_, Option<Now>> {
        self.now.lock().unwrap_or_else(|e| e.into_inner())
    }
}

pub async fn show(app: State, caller: Caller) -> Result<Json<Shown>> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    let now = app.health.lock().clone();
    let now = now.ok_or(Error::Unavailable("The server has only just started. Try again."))?;
    Ok(Json(Shown { now, warnings: Arc::clone(&app.health.warnings.borrow()) }))
}

/// The warnings, if this person runs the machine.
pub async fn warnings_for(app: &App, user_id: Uuid) -> Result<Arc<Vec<Warning>>> {
    let warnings = Arc::clone(&app.health.warnings.borrow());
    if warnings.is_empty() || !accounts::is_admin(&app.db, user_id).await? {
        return Ok(Arc::default());
    }
    Ok(warnings)
}

#[derive(Debug, Serialize, sqlx::FromRow)]
pub struct Row {
    #[serde(with = "time::serde::rfc3339")]
    at: OffsetDateTime,
    files_free: Option<i64>,
    database_free: Option<i64>,
    memory_free: Option<i64>,
    processor_used: Option<f32>,
    sent: Option<i64>,
    received: Option<i64>,
    people: i32,
    streams: i32,
}

pub async fn history(app: State, caller: Caller) -> Result<Json<Vec<Row>>> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    let rows =
        sqlx::query_as("SELECT * FROM health WHERE at > now() - interval '7 days' ORDER BY at")
            .fetch_all(&app.db)
            .await?;
    Ok(Json(rows))
}

/// Looks at the machine again and again, for ever.
pub async fn watch(app: App) {
    let mut has_failed = false;
    let mut ticks = clock::interval(app.config.machine.every);
    ticks.set_missed_tick_behavior(MissedTickBehavior::Delay);
    let mut watcher = loop {
        ticks.tick().await;
        match load(&app.db).await {
            Ok(warnings) => break Watcher::new(app.config.machine.clone(), warnings),
            Err(error) => tracing::warn!(?error, "could not load what the host was warned about"),
        }
    };
    loop {
        let result = watcher.round(&app).await;
        if let (Err(error), false) = (&result, has_failed) {
            tracing::warn!(?error, "could not save how the machine does, trying again");
        }
        has_failed = result.is_err();
        ticks.tick().await;
    }
}

struct Watcher {
    machine: Machine,
    /// In bytes a second.
    most_upload: Option<u64>,
    files: Gauge,
    database: Gauge,
    memory: Gauge,
    processor: Gauge,
    upload: Gauge,
    warnings: Vec<Warning>,
    /// As they are in the database.
    saved: Vec<Warning>,
    last: Option<Counters>,
    /// Since the last row of the history.
    rounds: u32,
    row_from: Option<Counters>,
    most_in_calls: InCalls,
}

impl Watcher {
    fn new(machine: Machine, warnings: Vec<Warning>) -> Self {
        Self {
            most_upload: machine.upload_mbps.map(|mbps| mbps.unsigned_abs() * 1_000_000 / 8),
            machine,
            files: Gauge::new(DISK),
            database: Gauge::new(DISK),
            memory: Gauge::new(MEMORY),
            processor: Gauge::new(PROCESSOR),
            upload: Gauge::new(UPLOAD),
            saved: warnings.clone(),
            warnings,
            last: None,
            rounds: 0,
            row_from: None,
            most_in_calls: InCalls::default(),
        }
    }

    async fn round(&mut self, app: &App) -> Result<()> {
        let look = Arc::clone(&self.machine.look);
        let look = tokio::task::spawn_blocking(move || look())
            .await
            .map_err(|_| Error::Internal("could not look at the machine".into()))?;
        let calls = InCalls::count(&app.presence.borrow());
        *app.health.lock() = Some(self.judge(&look, calls));
        // Before saving anything, which fails when the disk is full.
        app.health.warnings.send_if_modified(|told| {
            let is_new = **told != self.warnings;
            if is_new {
                *told = Arc::new(self.warnings.clone());
            }
            is_new
        });
        if self.saved != self.warnings {
            save(&app.db, &self.warnings).await?;
            self.saved.clone_from(&self.warnings);
        }
        self.keep(&app.db, &look, calls).await
    }

    /// Rates what was found, and updates the warnings.
    fn judge(&mut self, look: &Look, calls: InCalls) -> Now {
        let before = self.last.replace(look.counters);
        let processor = before.and_then(|before| look.counters.processor_used(&before));
        let network = before.and_then(|before| look.counters.network(&before));
        let rate = |gauge: &mut Gauge, space: Option<Space>| {
            let state = gauge.hear(space.map(Space::left));
            space.map(|amount| Rated { amount, state })
        };
        let processor_state = self.processor.hear(processor.map(|used| 100.0 - used));
        let sent = network.zip(self.most_upload);
        let upload_state =
            self.upload.hear(sent.map(|(bytes, most)| 100.0 - percent(bytes.sent, most)));
        let now = Now {
            at: OffsetDateTime::now_utc(),
            files: rate(&mut self.files, look.files),
            database: rate(&mut self.database, look.database),
            same_disk: look.same_disk,
            memory: rate(&mut self.memory, look.memory),
            processor: processor
                .map(|used| Rated { amount: Processor { used }, state: processor_state }),
            network: network.map(|Bytes { sent, received }| Rated {
                amount: Network { sent, received, most: self.most_upload },
                state: upload_state,
            }),
            calls,
        };
        self.database.update(About::Database, &mut self.warnings);
        self.memory.update(About::Memory, &mut self.warnings);
        self.upload.update(About::Upload, &mut self.warnings);
        if look.same_disk {
            // One warning is enough for one disk.
            self.warnings.retain(|warning| warning.about != About::Files);
        } else {
            self.files.update(About::Files, &mut self.warnings);
        }
        now
    }

    /// Writes a row of the history, if it is time for one.
    async fn keep(&mut self, db: &PgPool, look: &Look, calls: InCalls) -> Result<()> {
        self.most_in_calls.people = self.most_in_calls.people.max(calls.people);
        self.most_in_calls.streams = self.most_in_calls.streams.max(calls.streams);
        let from = *self.row_from.get_or_insert(look.counters);
        self.rounds += 1;
        if self.rounds <= ROUNDS_PER_ROW {
            return Ok(());
        }
        let network = look.counters.network(&from);
        let free = |space: Option<Space>| space.map(|space| space.free as i64);
        sqlx::query(
            "WITH old AS (DELETE FROM health WHERE at < now() - interval '7 days')
             INSERT INTO health (files_free, database_free, memory_free, processor_used,
                 sent, received, people, streams)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8)",
        )
        .bind(free(look.files))
        .bind(free(look.database))
        .bind(free(look.memory))
        .bind(look.counters.processor_used(&from).map(|used| used as f32))
        .bind(network.map(|bytes| bytes.sent as i64))
        .bind(network.map(|bytes| bytes.received as i64))
        .bind(self.most_in_calls.people)
        .bind(self.most_in_calls.streams)
        .execute(db)
        .await?;
        self.rounds = 1;
        self.row_from = Some(look.counters);
        self.most_in_calls = InCalls::default();
        Ok(())
    }
}

async fn load(db: &PgPool) -> Result<Vec<Warning>> {
    let query = "SELECT about, id, level, at FROM health_warnings ORDER BY at";
    Ok(sqlx::query_as(query).fetch_all(db).await?)
}

async fn save(db: &PgPool, warnings: &[Warning]) -> Result<()> {
    let mut tx = db.begin().await?;
    sqlx::query("DELETE FROM health_warnings").execute(&mut *tx).await?;
    for warning in warnings {
        sqlx::query("INSERT INTO health_warnings (about, id, level, at) VALUES ($1, $2, $3, $4)")
            .bind(warning.about)
            .bind(warning.id)
            .bind(warning.level)
            .bind(warning.at)
            .execute(&mut *tx)
            .await?;
    }
    tx.commit().await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The level of the warning after each of these, and how many different ones there were.
    fn warned(limits: Limits, left: &[f64]) -> (Vec<Option<Level>>, usize) {
        let (mut gauge, mut warnings, mut ids) = (Gauge::new(limits), Vec::new(), HashSet::new());
        let levels = left
            .iter()
            .map(|left| {
                gauge.hear(Some(*left));
                gauge.update(About::Files, &mut warnings);
                ids.extend(warnings.iter().map(|warning| warning.id));
                assert!(warnings.len() <= 1);
                warnings.first().map(|warning| warning.level)
            })
            .collect();
        (levels, ids.len())
    }

    #[test]
    fn each_warning_comes_once_until_all_was_fine_in_between() {
        let (none, watch, act) = (None, Some(Level::Watch), Some(Level::Act));
        // Up and down around the limit is still the same warning.
        let left = [15.1, 15.0, 14.0, 16.0, 14.0, 17.0, 14.0];
        assert_eq!(warned(DISK, &left), (vec![none, watch, watch, watch, watch, none, watch], 2));
        // Worse is a new one. A little better is not.
        let left = [14.0, 5.0, 6.0, 4.0, 16.0, 20.0];
        assert_eq!(warned(DISK, &left), (vec![watch, act, act, act, act, none], 2));
        // Full all of a sudden.
        assert_eq!(warned(DISK, &[50.0, 1.0]), (vec![none, act], 1));
    }

    #[test]
    fn what_is_short_only_for_a_moment_is_no_reason_to_warn() {
        let mut left = vec![3.0; 9];
        left.push(60.0);
        left.extend([3.0; 9]);
        assert_eq!(warned(MEMORY, &left), (vec![None; 19], 0));
        assert_eq!(warned(MEMORY, &[3.0; 10]).0[8..], [None, Some(Level::Act)]);
        // One good minute doesn't end it either.
        let mut left = vec![9.0; 10];
        left.push(60.0);
        left.extend([9.0; 10]);
        assert_eq!(warned(MEMORY, &left).1, 1);
    }

    #[test]
    fn one_disk_for_everything_gives_one_warning() {
        let full = Some(Space { used: 90, free: 10 });
        let none = Counters { at: Instant::now(), processor: None, network: None };
        let look = |same_disk| Look {
            files: full,
            database: full,
            same_disk,
            memory: None,
            counters: none,
        };
        let about = |same_disk| {
            let mut watcher = Watcher::new(machine(), Vec::new());
            let now = watcher.judge(&look(same_disk), InCalls::default());
            assert_eq!(now.files.unwrap().state, Level::Watch);
            watcher.warnings.iter().map(|warning| warning.about).collect::<Vec<_>>()
        };
        assert_eq!(about(true), [About::Database]);
        assert_eq!(about(false), [About::Database, About::Files]);
    }

    #[test]
    fn a_line_that_stays_nearly_full_gives_a_warning() {
        let start = Instant::now();
        // The line can send 1 MB a second, and sends 900 kB.
        let look = |minute: u64| Look {
            files: None,
            database: None,
            same_disk: false,
            memory: None,
            counters: Counters {
                at: start + EVERY * minute as u32,
                processor: None,
                network: Some(Bytes { sent: minute * 60 * 900_000, received: 0 }),
            },
        };
        let mut watcher = Watcher::new(machine(), Vec::new());
        for minute in 0..10 {
            watcher.judge(&look(minute), InCalls::default());
        }
        assert!(watcher.warnings.is_empty());
        let network = watcher.judge(&look(10), InCalls::default()).network.unwrap();
        assert_eq!((network.amount.sent, network.amount.most), (900_000, Some(1_000_000)));
        assert_eq!(network.state, Level::Watch);
        assert_eq!(watcher.warnings[0].about, About::Upload);
    }

    fn machine() -> Machine {
        Machine::real(None, None, Some(8))
    }

    #[test]
    fn a_warning_ends_when_nobody_can_tell_any_more() {
        let (mut gauge, mut warnings) = (Gauge::new(DISK), Vec::new());
        gauge.hear(Some(10.0));
        let mut left = || {
            gauge.update(About::Files, &mut warnings);
            gauge.hear(None);
            warnings.len()
        };
        // Not when it fails once.
        assert!((0..MISSING).all(|_| left() == 1));
        assert_eq!(left(), 0);
    }

    #[test]
    fn reads_what_linux_says() {
        let text = "MemTotal:       16000 kB\nMemFree:          100 kB\nMemAvailable:    4000 kB\n";
        let found = memory(text).unwrap();
        assert_eq!(found, Space { used: 12000 * 1024, free: 4000 * 1024 });
        assert_eq!(found.left(), 25.0);
        assert_eq!(memory("MemTotal: 16000 kB\n"), None);

        let text = "cpu  10 1 5 70 14 0 0 0 9 9\ncpu0 10 1 5 70 14 0 0 0 9 9\n";
        assert_eq!(processor(text), Some(Ticks { idle: 84, all: 100 }));
        assert_eq!(processor("cpu  a b\n"), None);

        let routes = "Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\tMTU\n\
             br0\t00000000\t0101A8C0\t0003\t0\t0\t0\t00000000\t0\n\
             docker0\t000011AC\t00000000\t0001\t0\t0\t0\t0000FFFF\t0\n";
        let devices = "Inter-|   Receive  |  Transmit\n face |bytes packets|bytes packets\n\
             \x20   lo: 9 9 0 0 0 0 0 0 9 9 0 0 0 0 0 0\n\
             \x20  br0: 700 7 0 0 0 0 0 0 300 3 0 0 0 0 0 0\n\
             docker0: 8 8 0 0 0 0 0 0 8 8 0 0 0 0 0 0\n";
        assert_eq!(network(routes, devices), Some(Bytes { sent: 300, received: 700 }));
        assert_eq!(network("Iface\n", devices), None);
    }

    #[test]
    fn numbers_that_go_backwards_are_not_guessed() {
        let at = Instant::now();
        let counters = |seconds, idle, all, sent| Counters {
            at: at + Duration::from_secs(seconds),
            processor: Some(Ticks { idle, all }),
            network: Some(Bytes { sent, received: 0 }),
        };
        let before = counters(0, 100, 1000, 5000);
        let now = counters(10, 175, 1100, 6000);
        assert_eq!(now.processor_used(&before), Some(25.0));
        assert_eq!(now.network(&before), Some(Bytes { sent: 100, received: 0 }));
        assert_eq!(before.processor_used(&before), None);
        assert_eq!(before.network(&before), None);
        assert_eq!(counters(10, 90, 1100, 10).network(&before), None);
        assert_eq!(counters(10, 90, 1100, 10).processor_used(&before), Some(100.0));
    }
}
