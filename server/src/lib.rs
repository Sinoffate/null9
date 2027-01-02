//! The Null9 server: accounts, servers, channels, roles, messages and call access.
//! The interface it offers to apps is described in `docs/server-api.md`.

use std::{net::SocketAddr, ops::Deref, sync::Arc, time::Duration, time::Instant};

use axum::{
    Router,
    extract::{DefaultBodyLimit, MatchedPath, Request, State},
    http::{HeaderValue, StatusCode, header::CACHE_CONTROL},
    middleware::{self, Next},
    response::Response,
    routing::{delete, get, patch, post, put},
};
use sqlx::{
    PgPool,
    migrate::Migrator,
    postgres::{PgConnectOptions, PgPoolOptions},
};
use tokio::{
    net::TcpListener,
    sync::{Notify, Semaphore, broadcast, watch},
    task::JoinSet,
};
use tower_http::{set_header::SetResponseHeaderLayer, timeout::TimeoutLayer};
use tracing::{Instrument, Level};
use tracing_subscriber::filter::{FilterFn, filter_fn};
use uuid::Uuid;

use reports::handling;

pub mod about;
mod access;
pub mod accounts;
mod activity;
pub mod ai;
pub mod auth;
mod away;
mod backgrounds;
mod badges;
mod batches;
mod bingo;
mod boards;
mod brackets;
mod bulk_delete;
mod buzzer;
mod call_lines;
mod call_signs;
mod calls;
mod cameras;
mod can_help;
mod catch_up;
pub mod celebrations;
mod certificates;
mod challenges;
mod channels;
pub mod clock;
mod clubs;
mod color;
pub mod config;
mod copies;
mod costs;
mod counters;
mod decisions;
pub mod deletion;
mod dice;
mod direct;
mod emoji;
pub mod error;
pub mod events;
mod extract;
mod files;
mod forms;
mod four;
mod free_times;
mod friends;
pub mod game_news;
pub mod game_servers;
mod game_votes;
mod gif;
mod gifs;
mod guests;
pub mod health;
mod history;
mod home_screen;
mod incidents;
mod invites;
mod join_sounds;
mod keys;
mod knocks;
mod later;
mod layers;
mod limits;
mod link_previews;
mod live;
mod lockdown;
mod log;
mod looks;
mod media;
mod members;
mod messages;
mod move_in;
mod names;
mod newcomers;
mod notifications;
mod order;
mod outside;
mod overrides;
pub mod own_login;
mod permissions;
mod pets;
mod phones;
mod pick_ban;
mod picks;
mod picture_words;
mod pins;
mod place_roles;
mod places;
mod planned;
mod players;
mod png;
mod pokes;
mod polls;
mod predictions;
mod presence;
mod previews;
mod priority;
mod profiles;
mod protection;
mod quality;
mod quiz;
mod quotes;
mod reactions;
pub mod reports;
mod role_givers;
mod role_limits;
mod roles;
mod rounds;
mod secret_roles;
mod security_keys;
mod seerr;
mod self_roles;
mod servers;
mod settings;
pub mod setup;
mod shared;
mod shared_games;
mod shelf;
mod slow_mode;
mod sound;
mod sound_check;
mod sound_packs;
mod space;
mod spacers;
pub mod spare;
mod spot_sets;
mod spots;
pub mod stand_ins;
mod stats;
mod statuses;
mod stream_follows;
mod stream_reactions;
mod streams;
mod table;
mod talking;
mod tasks;
mod teams;
mod temporary;
mod terminals;
pub mod text;
mod themes;
mod threads;
mod timeouts;
mod timers;
mod tournaments;
pub mod two_factor;
mod typing;
mod updates;
mod upload_test;
pub mod version;
mod videos;
mod voice;
mod voice_state;
mod waiting;
mod wall;
mod welcome;
mod wheel;
mod whispers;

use rounds::games;

pub static MIGRATOR: Migrator = sqlx::migrate!();

/// Goes on top of what a host asks for in `RUST_LOG`. They may ask for a detailed log of
/// everything, also by the name of one part. The library for WebSockets stays quiet even then,
/// because it would log whole messages.
pub fn without_messages() -> FilterFn {
    filter_fn(|about| {
        let mut parts = about.target().split("::");
        *about.level() <= Level::INFO
            || !matches!(parts.next(), Some("tungstenite" | "tokio_tungstenite"))
    })
}

/// What every request handler shares.
#[derive(Clone)]
pub struct App(Arc<Shared>);

pub struct Shared {
    pub db: PgPool,
    pub config: config::Config,
    files: Option<Arc<files::Store>>,
    limits: limits::Limits,
    keys: keys::Calls,
    password_slots: Arc<Semaphore>,
    /// Comparing can hold several long lists in memory.
    comparing_slots: Arc<Semaphore>,
    changing_games: Arc<Semaphore>,
    connections: live::Connections,
    phones: live::Connections,
    board_viewers: live::Connections,
    boards: boards::Rooms,
    terminals: live::Connections,
    batches: batches::Batches,
    upload_tests: upload_test::Running,
    sound_checks: sound_check::Running,
    wakes: broadcast::Sender<events::Wake>,
    typing: broadcast::Sender<typing::Typing>,
    stream_reactions: stream_reactions::StreamReactions,
    pokes: broadcast::Sender<pokes::Poke>,
    rings: direct::Rings,
    signals: broadcast::Sender<direct::Signal>,
    counters: broadcast::Sender<counters::News>,
    undos: counters::Undos,
    passes: picks::Passes,
    /// Woken when there is a deleted account to erase.
    erase: Notify,
    media: Option<media::Media>,
    seats: temporary::Seats,
    shown_teams: teams::AllShown,
    cameras: cameras::Cameras,
    old_whispers: calls::OldWhispers,
    priority: priority::Speakers,
    wall_undos: wall::Undos,
    rounds: rounds::Rounds,
    predictions: predictions::Predictions,
    tables: table::Tables,
    waiting_lists: waiting::WaitingLists,
    signs: call_signs::Signs,
    lines: call_lines::Lines,
    knocks: knocks::Knocks,
    knock_news: broadcast::Sender<knocks::Told>,
    presence: watch::Sender<Arc<presence::Everywhere>>,
    talking: talking::Talking,
    activities: activity::Said,
    idle: statuses::Idle,
    talkers: watch::Sender<Arc<talking::Everywhere>>,
    voice_states: voice_state::Said,
    videos: videos::Videos,
    said_qualities: quality::Said,
    qualities: watch::Sender<Arc<quality::Everywhere>>,
    security_keys: security_keys::SecurityKeys,
    certificates: certificates::Certificates,
    own_login: own_login::OwnLogin,
    guests: guests::Guests,
    health: health::Health,
    ai: ai::Ai,
    started: Instant,
}

impl Deref for App {
    type Target = Shared;
    fn deref(&self) -> &Shared {
        &self.0
    }
}

impl App {
    pub fn new(db: PgPool, config: config::Config) -> Self {
        Self(Arc::new(Shared {
            db,
            files: config.files.clone().map(files::Store::new).map(Arc::new),
            media: config.calls.clone().map(media::Media::new),
            old_whispers: calls::OldWhispers::default(),
            priority: priority::Speakers::default(),
            wall_undos: wall::Undos::default(),
            rounds: rounds::Rounds::default(),
            predictions: predictions::Predictions::default(),
            tables: table::Tables::default(),
            waiting_lists: waiting::WaitingLists::default(),
            signs: call_signs::Signs::default(),
            lines: call_lines::Lines::default(),
            knocks: knocks::Knocks::default(),
            knock_news: broadcast::Sender::new(256),
            presence: watch::Sender::default(),
            talking: talking::Talking::default(),
            activities: activity::Said::default(),
            idle: statuses::Idle::default(),
            talkers: watch::Sender::default(),
            voice_states: voice_state::Said::default(),
            videos: videos::Videos::default(),
            said_qualities: quality::Said::default(),
            qualities: watch::Sender::default(),
            seats: temporary::Seats::default(),
            shown_teams: teams::AllShown::default(),
            cameras: cameras::Cameras::default(),
            keys: keys::Calls::new(config.calls.as_ref().and_then(|calls| calls.signing_key)),
            security_keys: security_keys::SecurityKeys::new(config.domain.as_deref()),
            certificates: certificates::Certificates::new(config.domain.as_deref()),
            own_login: own_login::OwnLogin::new(config.own_login.clone()),
            health: health::Health::default(),
            ai: ai::Ai::default(),
            config,
            limits: limits::Limits::default(),
            password_slots: Arc::new(Semaphore::new(4)),
            comparing_slots: Arc::new(Semaphore::new(2)),
            changing_games: Arc::new(Semaphore::new(2)),
            connections: live::Connections::default(),
            phones: live::Connections::default(),
            board_viewers: live::Connections::default(),
            boards: boards::Rooms::default(),
            terminals: live::Connections::default(),
            batches: batches::Batches::default(),
            upload_tests: upload_test::Running::default(),
            sound_checks: sound_check::Running::default(),
            wakes: broadcast::Sender::new(1024),
            typing: broadcast::Sender::new(256),
            stream_reactions: stream_reactions::StreamReactions::default(),
            pokes: broadcast::Sender::new(256),
            rings: direct::Rings::default(),
            signals: broadcast::Sender::new(256),
            counters: broadcast::Sender::new(256),
            undos: counters::Undos::default(),
            passes: picks::Passes::default(),
            erase: Notify::new(),
            guests: guests::Guests::default(),
            started: Instant::now(),
        }))
    }

    /// Tells the log what the person who runs this server still has to set up.
    pub async fn announce(&self) -> error::Result<()> {
        if !self.security_keys.are_available() {
            tracing::warn!(
                "people cannot use security keys or certificates: set NULL9_DOMAIN to a domain name"
            );
        }
        if setup::has_no_accounts(&self.db).await? {
            if self.config.setup_code.is_some() {
                tracing::info!("no accounts yet: sign in with the app and give it the setup code");
            } else {
                tracing::warn!("no accounts yet: make the first one with create-admin");
            }
        }
        reports::host::announce_if_waiting(&self.db).await?;
        tracing::info!(listen = %self.config.listen, "ready");
        Ok(())
    }

    /// Call after committing something that may have deleted files.
    fn wake_file_removal(&self) {
        if let Some(store) = &self.files {
            store.removed.notify_one();
        }
    }
}

/// Serves requests until `stop` completes.
pub async fn serve(
    app: App,
    listener: TcpListener,
    stop: impl Future<Output = ()> + Send + 'static,
) -> std::io::Result<()> {
    // Before anyone can ask or read that it is allowed.
    ai::settle(&app).await.map_err(|error| std::io::Error::other(format!("{error:?}")))?;
    // They end with this, also when it is dropped.
    let mut background = JoinSet::new();
    background.spawn(events::listen(app.db.clone(), app.wakes.clone()));
    background.spawn(events::clean_up(app.db.clone()));
    background.spawn(presence::watch(app.clone()));
    background.spawn(talking::watch(app.clone()));
    background.spawn(quality::watch(app.clone()));
    background.spawn(keys::watch(app.clone()));
    background.spawn(deletion::watch(app.clone()));
    background.spawn(streams::watch(app.clone()));
    background.spawn(videos::watch(app.clone()));
    background.spawn(videos::tell(app.clone()));
    background.spawn(direct::watch(app.clone()));
    background.spawn(stats::watch(app.clone()));
    background.spawn(statuses::watch(app.clone()));
    background.spawn(rounds::watch(app.clone()));
    background.spawn(predictions::watch(app.clone()));
    background.spawn(planned::watch(app.clone()));
    background.spawn(players::watch(app.clone()));
    background.spawn(game_votes::watch(app.clone()));
    background.spawn(table::watch(app.clone()));
    background.spawn(waiting::watch(app.clone()));
    background.spawn(counters::watch(app.clone()));
    background.spawn(costs::watch(app.clone()));
    background.spawn(own_login::renewals::watch(app.clone()));
    background.spawn(picks::watch(app.clone()));
    background.spawn(stand_ins::tell_what_started_anew(app.clone()));
    background.spawn(stand_ins::watch(app.clone()));
    background.spawn(celebrations::watch(app.clone()));
    background.spawn(ai::watch(app.clone()));
    background.spawn(game_news::watch(app.clone()));
    background.spawn(shelf::remind(app.db.clone()));
    if let Some(store) = &app.files {
        store.prepare().await?;
        background.spawn(files::remove_deleted(app.db.clone(), Arc::clone(store)));
    }
    // After the folder for files is there.
    background.spawn(health::watch(app.clone()));
    let wakes = app.wakes.clone();
    let service = router(app).into_make_service_with_connect_info::<SocketAddr>();
    axum::serve(listener, service)
        .with_graceful_shutdown(async move {
            stop.await;
            let _ = wakes.send(events::Wake::Stopping);
        })
        .await
}

/// Brings the tables up to date. That may take a while, so it gets no time limit.
pub async fn update_tables(options: PgConnectOptions) -> Result<(), String> {
    let db = PgPoolOptions::new()
        .max_connections(1)
        .connect_with(options)
        .await
        .map_err(|error| format!("Cannot connect to the database: {error}"))?;
    MIGRATOR.run(&db).await.map_err(|e| format!("Cannot update the database: {e}"))?;
    db.close().await;
    Ok(())
}

/// The database, for what requests need.
pub async fn pool(options: PgConnectOptions) -> Result<PgPool, String> {
    PgPoolOptions::new()
        .max_connections(20)
        .acquire_timeout(Duration::from_secs(10))
        // Stops a query whose client has given up. Requests time out after 30 seconds.
        .connect_with(options.options([("statement_timeout", "25s")]))
        .await
        .map_err(|error| format!("Cannot connect to the database: {error}"))
}

fn router(app: App) -> Router {
    let api = Router::new()
        .route("/about", get(about::show))
        .route("/clock", get(timers::clock))
        // A machine that isn't in charge answers these three too: see `spare.rs`.
        .route("/takeover", get(spare::show))
        .route("/takeover/record", post(spare::show_record))
        .route("/takeover/hand-over", post(spare::hand_over))
        .route("/machines", get(spare::machines))
        .route("/machines/last-takeover", get(spare::last))
        .route("/machines/has", get(spare::removals::has))
        .route("/version", get(version::show))
        .route("/version/update", post(updates::start))
        .route("/health", get(health::show))
        .route("/health/history", get(health::history))
        .route("/ai", get(ai::page))
        .route("/ai/test", post(ai::test))
        .route("/setup", post(setup::set_up))
        .route("/register", post(accounts::register))
        .route("/sign-in", post(accounts::sign_in))
        .route("/sign-out", post(accounts::sign_out))
        // The browser comes to the first two, and the login service to the third.
        .route("/own-login/back", get(own_login::came_back))
        .route("/own-login/press", post(own_login::press))
        .route("/own-login/logout", post(own_login::log_out))
        .route("/own-login/attempts", post(own_login::start_sign_in))
        .route("/own-login/sign-in", post(own_login::sign_in))
        .route("/own-login/accounts", get(own_login::list))
        .route("/me/own-login", get(own_login::show_own))
        .route("/me/own-login/attempts", post(own_login::start_signed_in))
        .route("/me/own-login/confirm", post(own_login::confirm))
        .route("/me/own-login/tie", post(own_login::tie))
        .route("/me", get(accounts::me).patch(profiles::update))
        .route("/me/status", put(statuses::set))
        .route("/me/here", post(stand_ins::here))
        .route("/me/stand-ins", get(stand_ins::show))
        .route("/users/{user}", get(profiles::show))
        .route("/pictures/{picture}", get(profiles::picture))
        .route("/join-sounds/{sound}", get(join_sounds::show))
        .route("/me/look", put(looks::set))
        .route("/banners/{banner}", get(looks::banner))
        .route("/me/delete", post(deletion::delete_me))
        .route("/me/password", put(accounts::change_password))
        .route("/me/two-factor", get(two_factor::show).post(two_factor::start))
        .route("/me/two-factor/confirm", post(two_factor::confirm))
        .route("/me/two-factor/recovery-codes", post(two_factor::replace_recovery_codes))
        .route("/me/two-factor/off", post(two_factor::turn_off))
        .route("/me/two-factor/app/remove", post(two_factor::remove_app))
        .route("/me/two-factor/security-keys", post(security_keys::start))
        .route("/me/two-factor/security-keys/confirm", post(security_keys::confirm))
        .route("/me/two-factor/security-keys/{key}/remove", post(security_keys::remove))
        .route("/me/two-factor/certificates", post(certificates::start))
        .route("/me/two-factor/certificates/confirm", post(certificates::confirm))
        .route("/me/two-factor/certificates/{certificate}/remove", post(certificates::remove))
        .route("/me/sessions", get(accounts::sessions))
        .route("/me/sessions/{session}", delete(accounts::delete_session))
        .route("/me/notifications", get(notifications::get))
        .route("/me/notifications/live", get(phones::connect))
        .route("/me/do-not-disturb", put(notifications::set_do_not_disturb))
        .route("/me/pokes", put(pokes::set))
        .route("/me/catch-up", get(catch_up::list))
        .route("/me/catch-up/mentions/{message}", put(catch_up::set_mention))
        .route("/me/catch-up/polls/{message}", put(catch_up::set_poll))
        .route("/me/catch-up/threads/{message}", put(catch_up::set_thread))
        .route("/me/catch-up/servers", put(catch_up::set_servers))
        .route("/me/settings", get(settings::get).patch(settings::change))
        .route("/me/event-reminders", put(planned::set_reminders))
        .route("/me/badges/{badge}", put(badges::answer).delete(badges::give_back))
        .route("/me/friends", get(friends::list))
        .route("/me/friends/{user}", put(friends::add).delete(friends::remove))
        .route(
            "/me/games",
            get(shared_games::list).patch(shared_games::change).delete(shared_games::stop),
        )
        .route("/me/wall", get(wall::news))
        .route("/me/wall/seen", put(wall::see))
        .route("/me/stream-follows/{user}", put(stream_follows::add).delete(stream_follows::remove))
        .route("/me/whispers", get(whispers::get).put(whispers::set))
        // From before there was one list for everything. Older apps still use it.
        .route("/me/whispers/blocked/{user}", put(whispers::block).delete(whispers::unblock))
        .route("/me/blocks", get(whispers::blocks))
        .route("/me/blocks/{user}", put(whispers::block).delete(whispers::unblock))
        .route("/invites/accept", post(invites::accept))
        .route("/me/joining", get(newcomers::joining))
        .route("/servers/{server}/joining", delete(newcomers::take_back))
        .route("/servers/{server}/joining/rules", post(newcomers::accept_rules))
        .route("/servers/{server}/joining/request", post(newcomers::ask))
        .route("/servers/{server}/joining/seen", post(newcomers::seen))
        .route(
            "/servers/{server}/newcomer-checks",
            get(newcomers::settings).put(newcomers::change_settings),
        )
        .route("/servers/{server}/newcomers", get(newcomers::list))
        .route(
            "/servers/{server}/newcomers/{user}",
            put(newcomers::let_in).delete(newcomers::refuse),
        )
        .route(
            "/servers",
            get(servers::list).post(servers::create).layer(DefaultBodyLimit::max(move_in::BYTES)),
        )
        .route(
            "/servers/{server}/move-in",
            post(move_in::create).layer(DefaultBodyLimit::max(move_in::BYTES)),
        )
        .route(
            "/servers/{server}",
            get(servers::get).patch(servers::update).delete(servers::delete_without_proof),
        )
        .route("/servers/{server}/delete", post(servers::delete))
        .route("/servers/{server}/owner", put(servers::change_owner))
        .route("/servers/{server}/stand-in", put(stand_ins::pick).delete(stand_ins::remove))
        .route("/servers/{server}/stand-in/accept", post(stand_ins::accept))
        .route(
            "/servers/{server}/stand-in/step-in",
            post(stand_ins::step_in).delete(stand_ins::stop_stepping_in),
        )
        .route("/servers/{server}/stand-in/seen", post(stand_ins::seen))
        .route("/servers/{server}/take-back", post(stand_ins::take_back))
        .route("/servers/{server}/notifications", put(notifications::set_server))
        .route("/servers/{server}/notifications/mute", put(notifications::mute_server))
        .route("/servers/{server}/search", post(messages::search))
        .route("/servers/{server}/members", get(members::list))
        .route("/servers/{server}/games/compare", post(shared_games::compare))
        .route("/servers/{server}/members/{user}", delete(members::remove))
        .route("/servers/{server}/members/{user}/poke", post(pokes::send))
        .route("/servers/{server}/can-help", get(can_help::list).put(can_help::set))
        .route("/servers/{server}/members/{user}/can-help/{topic}", delete(can_help::remove))
        .route(
            "/servers/{server}/members/{user}/roles/{role}",
            put(roles::give).delete(roles::take),
        )
        .route("/servers/{server}/members/{user}/badges", get(badges::of_member))
        .route(
            "/servers/{server}/members/{user}/badges/{badge}",
            put(badges::give).delete(badges::take),
        )
        .route("/servers/{server}/badges", get(badges::list).post(badges::create))
        .route("/servers/{server}/badges/{badge}", patch(badges::update).delete(badges::delete))
        .route("/servers/{server}/badges/{badge}/people", get(badges::holders))
        .route("/servers/{server}/bans", get(members::bans))
        .route("/servers/{server}/bans/{user}", put(members::ban).delete(members::unban))
        .route("/servers/{server}/log", get(log::list))
        .route("/servers/{server}/history/{user}", get(history::show))
        .route("/space", get(space::on_machine))
        .route("/space/free", post(space::free))
        .route("/servers/{server}/space", get(space::show))
        .route("/servers/{server}/space/files", post(space::find))
        .route("/servers/{server}/space/clearings", post(space::clear))
        .route("/servers/{server}/space/clearings/{clearing}", delete(space::bring_back))
        .route("/servers/{server}/reports", get(handling::list).post(reports::send))
        .route("/servers/{server}/reports/sent", get(reports::list_sent))
        .route("/servers/{server}/reports/readers", get(reports::readers))
        .route(
            "/servers/{server}/reports/{code}/taken",
            put(handling::take).delete(handling::let_go),
        )
        .route(
            "/servers/{server}/reports/{code}/hidden",
            put(handling::hide).delete(handling::show_again),
        )
        .route("/servers/{server}/reports/{code}/pass-on", post(handling::pass_on))
        .route("/servers/{server}/reports/{code}/close", post(handling::close))
        .route("/servers/{server}/reports/{code}/reopen", post(handling::reopen))
        .route("/servers/{server}/themes/{theme}", get(themes::show).delete(themes::remove))
        .route(
            "/servers/{server}/sound-packs/{pack}",
            get(sound_packs::show).delete(sound_packs::remove),
        )
        .route(
            "/servers/{server}/members/{user}/join-sound/off",
            put(join_sounds::turn_off).delete(join_sounds::allow),
        )
        .route("/servers/{server}/welcome", get(welcome::show).put(welcome::set))
        .route("/servers/{server}/welcome/done", put(welcome::done))
        .route("/servers/{server}/welcome/roles", get(self_roles::list).put(self_roles::mark))
        .route("/servers/{server}/welcome/choice", put(self_roles::choose))
        .route(
            "/servers/{server}/daily-message",
            put(welcome::set_message).delete(welcome::remove_message),
        )
        .route("/servers/{server}/daily-message/seen", put(welcome::see_message))
        .route(
            "/servers/{server}/members/{user}/banner/off",
            put(looks::turn_off).delete(looks::allow),
        )
        .route("/servers/{server}/emoji/{emoji}", patch(emoji::rename).delete(emoji::remove))
        .route("/emoji/{emoji}", get(emoji::picture))
        .route("/servers/{server}/gifs/{gif}", patch(gifs::rename).delete(gifs::remove))
        .route("/gifs/{gif}", get(gifs::content))
        .route(
            "/servers/{server}/lockdown",
            post(lockdown::start).patch(lockdown::change).delete(lockdown::end),
        )
        .route("/servers/{server}/joined-lately", get(lockdown::joined_lately))
        .route("/servers/{server}/timeouts", get(timeouts::list))
        .route("/servers/{server}/timeouts/{user}", put(timeouts::give).delete(timeouts::end))
        .route("/ready-made-roles", get(roles::ready_made))
        .route("/servers/{server}/roles", post(roles::create))
        .route("/servers/{server}/roles/{role}", patch(roles::update).delete(roles::delete))
        .route("/servers/{server}/game-servers", get(game_servers::show))
        .route(
            "/servers/{server}/game-servers/{game}/restart",
            post(game_servers::restart::restart),
        )
        .route(
            "/servers/{server}/game-servers/choices",
            get(game_servers::choices).put(game_servers::choose),
        )
        .route("/servers/{server}/invites", get(invites::list).post(invites::create))
        .route("/servers/{server}/invites/{invite}", delete(invites::delete))
        .route("/servers/{server}/groups", post(channels::create_group))
        .route(
            "/servers/{server}/groups/{group}",
            patch(channels::update_group).delete(channels::delete_group),
        )
        .route("/servers/{server}/spacers", post(spacers::create))
        .route("/servers/{server}/spacers/{spacer}", patch(spacers::update).delete(spacers::delete))
        .route("/servers/{server}/channels", post(channels::create))
        .route("/channels/{channel}", patch(channels::update).delete(channels::delete))
        .route("/channels/{channel}/temporary", patch(temporary::update))
        .route(
            "/channels/{channel}/background",
            put(backgrounds::set_scene).delete(backgrounds::remove),
        )
        .route("/channel-backgrounds/{background}", get(backgrounds::picture))
        .route("/channels/{channel}/pet", put(pets::set).delete(pets::remove))
        .route("/servers/{server}/place-roles", get(place_roles::list))
        .route(
            "/channels/{channel}/members/{user}/roles/{role}",
            put(place_roles::give_in_channel).delete(place_roles::take_in_channel),
        )
        .route(
            "/servers/{server}/groups/{group}/members/{user}/roles/{role}",
            put(place_roles::give_in_group).delete(place_roles::take_in_group),
        )
        .route("/channels/{channel}/overrides", get(overrides::list_for_channel))
        .route("/channels/{channel}/overrides/copy", post(overrides::copy_to_channel))
        .route("/channels/{channel}/overrides/{role}", put(overrides::set_channel_role))
        .route("/channels/{channel}/overrides/members/{user}", put(overrides::set_channel_member))
        .route("/servers/{server}/groups/{group}/overrides", get(overrides::list_for_group))
        .route("/servers/{server}/groups/{group}/overrides/copy", post(overrides::copy_to_group))
        .route("/servers/{server}/groups/{group}/overrides/{role}", put(overrides::set_group_role))
        .route(
            "/servers/{server}/groups/{group}/overrides/members/{user}",
            put(overrides::set_group_member),
        )
        .route("/channels/{channel}/people", get(previews::viewers))
        .route("/channels/{channel}/access/{user}", get(previews::explain))
        .route("/servers/{server}/preview", get(previews::see_as))
        .route("/channels/{channel}/messages", get(messages::list).post(messages::create))
        .route("/channels/{channel}/messages/delete", post(bulk_delete::selection))
        .route("/servers/{server}/written/{user}", get(bulk_delete::count))
        .route("/servers/{server}/written/{user}/delete", post(bulk_delete::written))
        .route("/channels/{channel}/read", put(messages::mark_read))
        .route("/channels/{channel}/notifications", put(notifications::set_channel))
        .route("/channels/{channel}/notifications/mute", put(notifications::mute_channel))
        .route("/channels/{channel}/call", post(calls::join))
        .route("/channels/{channel}/whisper", post(calls::whisper))
        .route("/channels/{channel}/share", post(calls::share))
        .route("/channels/{channel}/share-voice", post(calls::share_voice))
        .route("/channels/{channel}/watch", post(calls::watch))
        .route("/channels/{channel}/call/limits", get(voice::list))
        .route("/channels/{channel}/call/priority", put(priority::start).delete(priority::stop))
        .route("/channels/{channel}/round", get(rounds::get))
        .route("/channels/{channel}/round/ready-check", post(rounds::start_ready_check))
        .route("/channels/{channel}/round/wheel", post(rounds::start_wheel))
        .route("/channels/{channel}/round/four-in-a-row", post(games::start_four))
        .route("/channels/{channel}/round/quiz", post(games::start_quiz))
        .route("/channels/{channel}/rounds/{round}", delete(rounds::stop))
        .route("/channels/{channel}/rounds/{round}/four-in-a-row/place", put(games::sit))
        .route("/channels/{channel}/rounds/{round}/four-in-a-row/pieces", post(games::drop_piece))
        .route("/channels/{channel}/rounds/{round}/four-in-a-row/give-up", post(games::give_up))
        .route("/channels/{channel}/rounds/{round}/four-in-a-row/again", post(games::again))
        .route("/channels/{channel}/rounds/{round}/quiz/answer", put(games::answer_quiz))
        .route("/channels/{channel}/rounds/{round}/quiz/next", post(games::next_question))
        .route("/channels/{channel}/round/bingo", post(games::start_bingo))
        .route(
            "/channels/{channel}/rounds/{round}/bingo/card",
            put(games::take_card).patch(games::mark_card),
        )
        .route("/channels/{channel}/rounds/{round}/bingo/call", post(games::call_bingo))
        .route("/channels/{channel}/rounds/{round}/bingo/verdict", post(games::judge_bingo))
        .route("/channels/{channel}/rounds/{round}/bingo/judge", put(games::become_judge))
        .route("/channels/{channel}/rounds/{round}/bingo/deal", post(games::deal_again))
        .route("/channels/{channel}/round/pick-and-ban", post(games::start_pick_ban))
        .route("/channels/{channel}/rounds/{round}/pick-and-ban/look", put(games::look))
        .route("/channels/{channel}/rounds/{round}/pick-and-ban/choice", put(games::choose))
        .route("/channels/{channel}/rounds/{round}/pick-and-ban/decider", put(games::decide))
        .route("/channels/{channel}/round/buzzer-quiz", post(games::start_buzzer_quiz))
        .route("/channels/{channel}/rounds/{round}/buzzer-quiz/press", post(games::press))
        .route("/channels/{channel}/rounds/{round}/buzzer-quiz/open", post(games::open_buzzers))
        .route("/channels/{channel}/rounds/{round}/buzzer-quiz/verdict", post(games::judge_answer))
        .route("/channels/{channel}/rounds/{round}/buzzer-quiz/next", post(games::go_on))
        .route("/channels/{channel}/rounds/{round}/buzzer-quiz/question", put(games::show_question))
        .route("/channels/{channel}/rounds/{round}/buzzer-quiz/points", post(games::correct_points))
        .route("/channels/{channel}/round/secret-roles", post(rounds::start_secret_roles))
        .route("/channels/{channel}/rounds/{round}/roles", put(rounds::change_roles))
        .route("/channels/{channel}/rounds/{round}/deal", post(rounds::deal))
        .route(
            "/channels/{channel}/rounds/{round}/night",
            put(rounds::start_night).delete(rounds::end_night),
        )
        .route("/channels/{channel}/rounds/{round}/pick", put(rounds::pick))
        .route(
            "/channels/{channel}/rounds/{round}/player",
            put(rounds::join_game).delete(rounds::leave_game),
        )
        .route("/channels/{channel}/rounds/{round}/players/{user}", delete(rounds::take_out))
        .route(
            "/channels/{channel}/rounds/{round}/players/{user}/out",
            put(rounds::set_out).delete(rounds::set_in),
        )
        .route("/channels/{channel}/rounds/{round}/spin", post(rounds::spin))
        .route(
            "/channels/{channel}/rounds/{round}/ready",
            put(rounds::say_ready).delete(rounds::take_back),
        )
        .route("/channels/{channel}/predictions", get(predictions::list).post(predictions::ask))
        .route("/channels/{channel}/predictions/{prediction}", delete(predictions::call_off))
        .route("/channels/{channel}/predictions/{prediction}/guess", put(predictions::guess))
        .route("/channels/{channel}/predictions/{prediction}/close", post(predictions::close))
        .route("/channels/{channel}/predictions/{prediction}/result", post(predictions::settle))
        .route("/channels/{channel}/table", get(table::get))
        .route("/channels/{channel}/table/rolls", post(table::roll))
        .route(
            "/channels/{channel}/table/game-master",
            put(table::become_master).delete(table::end_master),
        )
        .route("/channels/{channel}/table/turns", put(table::set_turns))
        .route("/channels/{channel}/table/turns/next", post(table::next_turn))
        .route(
            "/channels/{channel}/waiting-list",
            get(waiting::get).post(waiting::start).patch(waiting::resize).delete(waiting::end),
        )
        .route("/channels/{channel}/waiting-list/me", put(waiting::join).delete(waiting::leave))
        .route(
            "/channels/{channel}/waiting-list/me/sit-out",
            put(waiting::sit_out).delete(waiting::come_back),
        )
        .route("/channels/{channel}/waiting-list/me/in", put(waiting::answer))
        .route("/channels/{channel}/waiting-list/round-over", post(waiting::end_round))
        .route("/channels/{channel}/waiting-list/take-back", post(waiting::take_back))
        .route("/channels/{channel}/waiting-list/people/{user}/replace", post(waiting::replace))
        .route(
            "/channels/{channel}/call/hand",
            put(call_signs::raise_hand).delete(call_signs::lower_hand),
        )
        .route("/channels/{channel}/call/line", put(call_lines::write).delete(call_lines::remove))
        .route(
            "/channels/{channel}/call/knock",
            put(knocks::knock).get(knocks::mine).delete(knocks::take_back),
        )
        .route("/channels/{channel}/call/knocks", get(knocks::list))
        .route("/channels/{channel}/call/knocks/{user}/let-in", post(knocks::let_in))
        .route("/channels/{channel}/call/members/{user}/hand", delete(call_signs::lower_hand_of))
        .route(
            "/channels/{channel}/call/break",
            put(call_signs::start_break).delete(call_signs::stop_break),
        )
        .route(
            "/channels/{channel}/call/members/{user}/mute",
            put(voice::mute).delete(voice::unmute),
        )
        .route(
            "/channels/{channel}/call/members/{user}/camera-stop",
            put(voice::stop_camera).delete(voice::allow_camera),
        )
        .route(
            "/channels/{channel}/call/members/{user}/removal",
            put(voice::take_out).delete(voice::let_in),
        )
        .route("/channels/{channel}/call/members/{user}/move", post(voice::move_to))
        .route("/channels/{channel}/timer", put(timers::start).delete(timers::stop))
        .route("/channels/{channel}/teams", post(teams::split))
        .route("/channels/{channel}/teams/end", post(teams::end))
        .route("/channels/{channel}/teams/answer", post(teams::answer))
        .route("/channels/{channel}/teams/shown", put(teams::show).delete(teams::hide))
        .route("/channels/{channel}/guest-passes", get(guests::list).post(guests::create))
        .route("/channels/{channel}/guest-passes/{pass}", delete(guests::delete))
        // Everything that is open to guests. Each needs a line in `docs/guests.md` and a
        // security review, and a test looks at all the others.
        .route("/guest/look", post(guests::look))
        .route("/guest/join", post(guests::join))
        .route("/guest/leave", post(guests::leave))
        .route("/guest/call", post(calls::join_as_guest))
        .route("/guest/live", get(guests::live::connect))
        .route("/guest/terminals/{group}/live", get(terminals::connect_guest))
        .route("/guest/pictures/{picture}", get(guests::picture))
        .route(
            "/messages/{message}",
            get(messages::show).patch(messages::update).delete(messages::delete),
        )
        .route("/messages/{message}/replies", get(messages::replies))
        .route("/messages/{message}/reactions", get(reactions::list).put(reactions::set))
        .route("/messages/{message}/wall", put(wall::set))
        .route("/channels/{channel}/forms", get(forms::list).post(forms::create))
        .route("/forms/{form}", put(forms::replace).delete(forms::delete))
        .route("/channels/{channel}/pins", get(pins::list))
        .route("/channels/{channel}/shared", post(shared::list))
        .route("/channels/{channel}/shared/people", get(shared::people))
        .route("/messages/{message}/pin", put(pins::pin).delete(pins::unpin))
        .route("/messages/{message}/previews/{preview}", delete(link_previews::remove))
        .route("/link-previews/{preview}", get(link_previews::picture))
        .route("/messages/{message}/vote", put(polls::vote))
        .route("/messages/{message}/votes", get(polls::votes))
        .route("/messages/{message}/poll/end", post(polls::end))
        .route("/messages/{message}/players", put(players::answer))
        .route("/messages/{message}/players/spots", put(players::change_spots))
        .route("/messages/{message}/players/stand-by", put(players::stand_by))
        .route("/messages/{message}/players/start", post(players::start))
        .route("/messages/{message}/players/take-back", post(players::take_back))
        .route("/messages/{message}/game-vote", put(game_votes::choose).get(game_votes::votes))
        .route("/messages/{message}/game-vote/end", post(game_votes::end))
        .route("/messages/{message}/game-vote/decide", post(game_votes::decide))
        .route("/channels/{channel}/copy", get(copies::size).post(copies::announce))
        .route("/messages/{message}/free-times", get(free_times::show).put(free_times::answer))
        .route("/channels/{channel}/decisions", get(decisions::list))
        .route("/messages/{message}/decision", put(decisions::set))
        .route("/decisions/{decision}", delete(decisions::remove))
        .route("/channels/{channel}/tasks", get(tasks::list).post(tasks::create))
        .route("/channels/{channel}/tasks/done", get(tasks::list_done))
        .route("/tasks/{task}", get(tasks::show).patch(tasks::update).delete(tasks::remove))
        .route("/tasks/{task}/seen", put(tasks::mark_seen))
        .route("/me/tasks", get(tasks::mine))
        .route("/channels/{channel}/costs", get(costs::list).post(costs::create))
        .route("/costs/{list}", get(costs::show).patch(costs::rename).delete(costs::delete))
        .route("/costs/{list}/join", put(costs::join))
        .route("/costs/{list}/people/{user}", put(costs::ask).delete(costs::take_off))
        .route("/costs/{list}/let-go", post(costs::let_go))
        .route("/costs/{list}/entries", get(costs::entries).post(costs::add))
        .route("/costs/{list}/entries/{entry}", put(costs::update).delete(costs::remove))
        .route("/costs/{list}/entries/{entry}/objection", put(costs::object).delete(costs::agree))
        .route("/costs/{list}/payments", get(costs::payments).post(costs::pay))
        .route("/costs/{list}/payments/{payment}", delete(costs::remove_payment))
        .route("/costs/{list}/payments/{payment}/received", put(costs::receive))
        .route("/messages/{message}/quote", put(quotes::save))
        .route("/servers/{server}/quotes", get(quotes::list).post(quotes::create))
        .route("/servers/{server}/quotes/random", get(quotes::random))
        .route("/servers/{server}/quotes/seen", put(quotes::mark_seen))
        .route("/servers/{server}/quotes/about-me", put(quotes::set_about_me))
        .route("/servers/{server}/quotes/questions", get(quotes::questions))
        .route("/quotes/{quote}", delete(quotes::remove))
        .route("/quotes/{quote}/answer", put(quotes::answer))
        .route("/servers/{server}/incidents", post(incidents::open))
        .route("/incidents/{incident}", get(incidents::show))
        .route("/incidents/{incident}/seen", put(incidents::mark_seen))
        .route("/incidents/{incident}/entries", post(incidents::add_entry))
        .route("/incidents/{incident}/entries/{entry}", delete(incidents::remove_entry))
        .route("/incidents/{incident}/in-charge", put(incidents::take_over))
        .route("/incidents/{incident}/end", post(incidents::end))
        .route("/incidents/{incident}/open-again", post(incidents::open_again))
        .route("/messages/{message}/follow", put(threads::set_following))
        .route("/messages/{message}/read", put(threads::mark_read))
        .route("/messages/{message}/unread", put(messages::mark_unread))
        .route("/messages/{message}/later", put(later::keep).delete(later::done))
        .route("/me/later", get(later::list))
        .route("/me/later/gone", delete(later::saw_gone))
        .route("/servers/{server}/threads", get(threads::list))
        .route("/servers/{server}/stats", get(stats::show))
        .route("/servers/{server}/stats/me", put(stats::join).delete(stats::leave))
        .route("/servers/{server}/celebrations", get(celebrations::list))
        .route("/servers/{server}/celebrations/days", post(celebrations::add))
        .route("/servers/{server}/celebrations/days/{day}", delete(celebrations::remove))
        .route("/servers/{server}/celebrations/years", put(celebrations::set_years))
        .route("/messages/{message}/celebration", delete(celebrations::leave_message))
        .route("/servers/{server}/wall", get(wall::list))
        .route("/servers/{server}/wall/first", get(wall::first))
        .route("/servers/{server}/streams", get(streams::list))
        .route("/servers/{server}/events", get(planned::list).post(planned::create))
        .route("/events/{event}", put(planned::update).delete(planned::call_off))
        .route("/events/{event}/answer", put(planned::answer))
        .route("/events/{event}/stand-by", put(planned::stand_by))
        .route("/servers/{server}/spot-sets", get(spot_sets::list).post(spot_sets::save))
        .route("/spot-sets/{set}", delete(spot_sets::delete))
        .route("/events/{event}/post", delete(planned::remove_post))
        .route("/events/{event}/reminder", put(planned::set_reminder))
        .route("/channels/{channel}/streams", post(streams::create))
        .route("/streams/{stream}/end", post(streams::end))
        .route("/servers/{server}/clubs", get(clubs::list))
        .route("/channels/{channel}/clubs", post(clubs::create))
        .route("/clubs/{club}", get(clubs::show).put(clubs::update).delete(clubs::end))
        .route("/clubs/{club}/me", put(clubs::join).delete(clubs::leave))
        .route("/club-parts/{part}/finished", put(clubs::finish))
        .route("/messages/{message}/talk", put(clubs::open))
        .route("/channels/{channel}/videos", post(videos::create))
        .route("/videos/{video}", get(videos::show))
        .route("/videos/{video}/playback", put(videos::set_playback))
        .route("/videos/{video}/control", put(videos::set_control))
        .route("/streams/{stream}/round", get(rounds::get_beside))
        .route("/channels/{channel}/tournaments", get(tournaments::list).post(tournaments::create))
        .route("/servers/{server}/tournaments", get(tournaments::list_all))
        .route(
            "/tournaments/{tournament}",
            get(tournaments::show).patch(tournaments::update).delete(tournaments::delete),
        )
        .route("/tournaments/{tournament}/me", delete(tournaments::leave))
        .route("/tournaments/{tournament}/matches/{number}", put(tournaments::set_result))
        .route(
            "/streams/{stream}/counter",
            put(counters::show_on_stream).delete(counters::hide_on_stream),
        )
        .route("/channels/{channel}/counters", get(counters::list).post(counters::create))
        .route("/counters/{counter}", patch(counters::update).delete(counters::delete))
        .route("/counters/{counter}/count", post(counters::count))
        .route("/channels/{channel}/ai", get(ai::show).put(ai::switch))
        .route("/channels/{channel}/ai/answers", post(ai::count_answers))
        .route("/messages/{message}/ask", post(ai::ask_again).delete(ai::stop))
        .route("/messages/{message}/given", get(ai::given))
        .route("/servers/{server}/game-news", get(game_news::list).post(game_news::add))
        .route("/game-news/{game}", patch(game_news::update).delete(game_news::remove))
        .route("/channels/{channel}/picks", get(picks::list))
        .route("/channels/{channel}/picks/me", put(picks::join).delete(picks::leave))
        .route("/channels/{channel}/picks/me/chosen", post(picks::chosen))
        .route("/channels/{channel}/picks/me/pass", put(picks::pass).delete(picks::take_back_pass))
        .route("/channels/{channel}/picks/{user}", delete(picks::take_off))
        .route("/channels/{channel}/files", post(files::announce))
        .route("/channels/{channel}/gifs", post(gifs::choose))
        .route("/files/{file}", get(files::download).delete(files::cancel))
        .route("/channels/{channel}/boards", get(boards::list).post(boards::create))
        .route("/boards/{board}", get(boards::show).patch(boards::update).delete(boards::delete))
        .route(
            "/boards/{board}/background",
            put(boards::set_background).delete(boards::remove_background),
        )
        .route("/boards/{board}/open", post(boards::reopen))
        .route("/boards/{board}/close", post(boards::close))
        .route("/boards/{board}/live", get(boards::connect))
        .route(
            "/files/{file}/words",
            get(picture_words::show).put(picture_words::set).delete(picture_words::remove),
        )
        .route("/files/{file}/have", post(direct::has_file))
        .route("/servers/{server}/shelf", get(shelf::list))
        .route("/servers/{server}/shelf/games", post(shelf::add_game))
        .route("/servers/{server}/shelf/deleted", get(shelf::taken_off))
        .route("/servers/{server}/shelf/files", post(shelf::announce))
        .route("/servers/{server}/shelf/readers", post(shelf::readers))
        .route("/servers/{server}/shelf/search", post(shelf::search))
        .route(
            "/shelf/games/{game}",
            get(shelf::show).patch(shelf::update_game).delete(shelf::take_off_game),
        )
        .route("/shelf/games/{game}/restore", post(shelf::restore_game))
        .route("/shelf/games/{game}/sections", post(shelf::add_section))
        .route("/shelf/pictures/{picture}", get(shelf::picture))
        .route(
            "/shelf/sections/{section}",
            patch(shelf::update_section).delete(shelf::take_off_section),
        )
        .route("/shelf/sections/{section}/place", put(shelf::place))
        .route("/shelf/sections/{section}/restore", post(shelf::restore_section))
        .route("/shelf/sections/{section}/versions", get(shelf::versions))
        .route("/shelf/versions/{version}", get(shelf::version))
        .route("/shelf/games/{game}/worlds", post(shelf::add_world))
        .route(
            "/shelf/worlds/{world}",
            get(shelf::show_world).patch(shelf::update_world).delete(shelf::delete_world),
        )
        .route("/shelf/worlds/{world}/take", post(shelf::take_world))
        .route("/shelf/worlds/{world}/files", post(shelf::announce_save))
        .route("/shelf/worlds/{world}/give-back", post(shelf::give_back_world))
        .route("/shelf/worlds/{world}/copies", post(shelf::keep_copy))
        .route("/shelf/worlds/{world}/release", post(shelf::release_world))
        .route("/shelf/saves/{save}/newest", post(shelf::make_newest))
        .route("/me/world-notices", get(shelf::world_notices))
        .route("/me/world-notices/{world}/seen", put(shelf::saw_world_notice))
        .route("/live", get(live::connect))
        .route("/terminals/{group}/live", get(terminals::connect))
        .route("/me/direct", get(direct::settings).put(direct::change_settings))
        .route("/me/key-packages", put(direct::store_key_packages))
        .route(
            "/me/direct/backup",
            get(direct::show_backup)
                .put(direct::replace_backup)
                .delete(direct::delete_backup)
                .layer(direct::backup_body_limit()),
        )
        .route("/me/direct/backup/parts", post(direct::announce_part))
        .route("/me/direct/ask", post(direct::ask))
        .route("/me/direct/start", post(direct::start).layer(large()))
        .route("/me/direct/devices/{session}/approve", post(direct::approve))
        .route("/conversations", get(direct::list).post(direct::create).layer(large()))
        .route("/conversations/key-packages", post(direct::key_packages_for_new))
        .route("/conversations/{conversation}", get(direct::show))
        .route("/conversations/{conversation}/key-packages", post(direct::key_packages))
        .route("/conversations/{conversation}/group", post(direct::start_group).layer(large()))
        .route("/conversations/{conversation}/accept", post(direct::accept))
        .route("/conversations/{conversation}/decline", post(direct::decline))
        .route("/conversations/{conversation}/leave", post(direct::leave))
        .route("/conversations/{conversation}/read", put(direct::mark_read))
        .route("/conversations/{conversation}/notifications", put(direct::set_level))
        .route("/conversations/{conversation}/entries", get(direct::entries))
        .route("/conversations/{conversation}/welcome", get(direct::welcome))
        .route("/conversations/{conversation}/messages", post(direct::send))
        .route("/conversations/{conversation}/signal", post(direct::send_signal))
        .route("/conversations/{conversation}/entries/{number}/message", put(direct::fill))
        .route("/conversations/{conversation}/commits", post(direct::commit).layer(large()))
        .route("/conversations/{conversation}/have", post(direct::have))
        .route("/conversations/{conversation}/put-back", post(direct::put_back))
        .route("/conversations/{conversation}/files", post(direct::announce_file))
        .route("/conversations/{conversation}/call", post(direct::join_call))
        .route("/conversations/{conversation}/call/decline", post(direct::decline_call))
        .route("/conversations/{conversation}/call/have", post(direct::have_call))
        .route("/conversations/{conversation}/share", post(direct::share_in_call))
        .route("/conversations/{conversation}/share-voice", post(direct::share_voice_in_call))
        .route("/conversations/{conversation}/watch", post(direct::watch_in_call));
    Router::new()
        .route("/healthz", get(health))
        .nest("/api/v1", api)
        .fallback(async || error::Error::NotFound)
        .layer(DefaultBodyLimit::max(64 * 1024))
        .layer(TimeoutLayer::with_status_code(
            StatusCode::SERVICE_UNAVAILABLE,
            Duration::from_secs(30),
        ))
        // Below the two limits above, because these take larger bodies, and a file can take a
        // while. Each has its own checks.
        .route("/api/v1/files/{file}/content", put(files::upload))
        .route(
            "/api/v1/me/direct/backup/parts/{part}/content",
            get(direct::download_part).put(direct::upload_part),
        )
        .route("/api/v1/servers/{server}/themes", get(themes::list).post(themes::share))
        .route(
            "/api/v1/servers/{server}/sound-packs",
            get(sound_packs::list).post(sound_packs::share),
        )
        .route("/api/v1/servers/{server}/emoji", get(emoji::list).post(emoji::add))
        .route("/api/v1/messages/{message}/previews", post(link_previews::add))
        .route("/api/v1/servers/{server}/gifs", get(gifs::list).post(gifs::add))
        .route(
            "/api/v1/shelf/games/{game}/picture",
            put(shelf::set_picture).delete(shelf::remove_picture),
        )
        .route("/api/v1/me/upload-test", post(upload_test::receive))
        .route("/api/v1/me/sound-check", post(sound_check::start).delete(sound_check::stop))
        .route("/api/v1/me/picture", put(profiles::set_picture).delete(profiles::remove_picture))
        .route("/api/v1/channels/{channel}/background/picture", put(backgrounds::set_picture))
        .route("/api/v1/me/banner", put(looks::set_banner).delete(looks::remove_banner))
        .route("/api/v1/me/join-sound", put(join_sounds::set).delete(join_sounds::remove))
        .layer(SetResponseHeaderLayer::overriding(
            CACHE_CONTROL,
            HeaderValue::from_static("no-store"),
        ))
        .layer(middleware::from_fn_with_state(app.clone(), spare::removals::report))
        .layer(middleware::from_fn_with_state(app.clone(), spare::guard))
        .layer(middleware::from_fn(log_request))
        .with_state(app)
}

/// For the requests that bring a commit and a welcome.
fn large() -> DefaultBodyLimit {
    DefaultBodyLimit::max(direct::LARGEST_BODY)
}

async fn health(State(app): State<App>) -> error::Result<&'static str> {
    sqlx::query("SELECT 1").execute(&app.db).await?;
    Ok("ok")
}

/// Logs where the server panicked. The message is left out, because it can hold anything.
pub fn log_panics() {
    std::panic::set_hook(Box::new(|panic| {
        let place = panic.location().map(ToString::to_string);
        tracing::error!(place, "a part of the server crashed");
    }));
}

/// Logs the route's pattern, never the address itself, a header or a body.
///
/// Gives the request a number, which stands on every line about it and goes to the app. One
/// that the app sends is ignored, so that nobody can write into the log.
async fn log_request(request: Request, next: Next) -> Response {
    let id = Uuid::new_v4();
    let method = request.method().clone();
    let route = request.extensions().get::<MatchedPath>().cloned();
    let route = route.as_ref().map_or("unknown", MatchedPath::as_str);
    let started = Instant::now();
    // As an error, so that the number is there however little is logged.
    let span = tracing::error_span!("request", %id);
    let mut response = next.run(request).instrument(span.clone()).await;
    if let Ok(id) = HeaderValue::try_from(id.to_string()) {
        response.headers_mut().insert("x-request-id", id);
    }
    // Something asks every few seconds, and only a "no" is news.
    if route != "/healthz" || !response.status().is_success() {
        let _in_request = span.enter();
        tracing::info!(
            %method,
            route,
            status = response.status().as_u16(),
            ms = started.elapsed().as_millis() as u64,
        );
    }
    response
}
