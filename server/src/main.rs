use std::{
    io::{BufRead, IsTerminal, Read, Write},
    net::SocketAddr,
    path::Path,
    process::ExitCode,
    time::Duration,
};

use null9_server::{
    App, MIGRATOR, accounts, auth, config, deletion,
    error::Error,
    game_servers::{
        ask,
        list::{self, Listed},
    },
    own_login::{
        test_run::{self, Pace},
        ties,
    },
    pool,
    reports::host::{self, Action},
    serve,
    spare::{self, OldMachine, OldSays, Verdict},
    stand_ins, text, two_factor, update_tables, version, without_messages,
};
use sqlx::{
    ConnectOptions, Connection, PgConnection, PgPool, migrate::MigrateError,
    postgres::PgConnectOptions,
};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
};
use tracing_subscriber::{EnvFilter, layer::SubscriberExt, util::SubscriberInitExt};

const USAGE: &str = "\
Usage: null9-server [command]

  (no command)                Run the server
  create-admin <username>     Create an account that can create servers
  reset-password <username>   Set a new password and sign out every device
  turn-off-two-factor <username>
                              Let someone who lost their authenticator app sign in with
                              only their password
  delete-account <username> [--give-servers-to <username>]
                              Delete an account and everything the person wrote
  give-server <server> <username>
                              Give a server to another member. The server is its name, or its id
                              if several have that name
  reports                     List the reports that only you can read
  report <code>               Show one of them
  report <code> file <number> Write a copy of a file in it to standard output
  report <code> hide          Take the message away from everyone
  report <code> show-again    Bring the message back
  report <code> close         Mark it as dealt with, and tell whoever sent it
  report <code> keep <days>   Keep it for this many days from now, and erase it then
  reseal-two-factor           Protect the keys of authenticator apps, and what sign-ins are
                              renewed with, with a new key while the server is stopped
  sign-record-again           Sign the record of who is in charge with a new key, while the
                              server is stopped
  test-own-login              Test the login service in the settings with you, and turn it on
  untie-all                   Before another login service: take all accounts off the one until
                              now, and get a code for each person
  take-over [--main-is-off]   On a spare, take the place of the machine in charge
  standing                    What the server on this machine says about its part: the state, its
                              number, the group, the word for the host, and the record
  newest-migration            The newest change to the database that this version knows
  sign-move <number>          Sign that this machine is in charge from now on. It counts once
                              keep-record has it
  keep-record                 Keep a record of a move, while the server is stopped
  arrive <number> <url> <address>
                              Get ready for a server that moves here from that machine, with its
                              record. The address is - if nobody knows it
  who-answers                 What the other machine of a move says: on, off or nobody
  open-door [--word <word> | --old-is-gone]
                              After a move, serve everyone from this machine
  take-back [--new-was-opened]
                              After a move, go back to this machine
  check-game-servers <file>   Ask the game servers in the host's list once, and say what
                              members would see
  list-game-containers <file> List the containers in it that people can restart
  ask-game-servers <file> <folder>
                              Go on asking them, and leave the answers in the folder
  healthcheck                 Exit with 0 if the server on this machine is healthy
  check-backups               Try out each backup that deploy/backup.sh restores for a test

create-admin and reset-password read the password from standard input.
delete-account reads the username from it once more, to confirm, and give-server the name of
the server.
reseal-two-factor and sign-record-again read the new key from it. deploy/spare.sh uses them.
keep-record and arrive read the record from it. deploy/move.sh uses these and the ones around them.
Settings come from the environment. docs/server-api.md lists them.";

#[tokio::main]
async fn main() -> ExitCode {
    tracing_subscriber::fmt()
        .with_env_filter(EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into()))
        .with_ansi(std::io::stderr().is_terminal())
        .with_writer(std::io::stderr)
        .finish()
        .with(without_messages())
        .init();
    null9_server::log_panics();
    let args: Vec<String> = std::env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let result = match args[..] {
        [] => run().await,
        ["create-admin", username] => create_admin(username).await,
        ["reset-password", username] => reset_password(username).await,
        ["turn-off-two-factor", username] => turn_off_two_factor(username).await,
        ["delete-account", username] => delete_account(username, None).await,
        ["delete-account", username, "--give-servers-to", heir] => {
            delete_account(username, Some(heir)).await
        }
        ["give-server", server, username] => give_server(server, username).await,
        ["reports"] => reports().await,
        ["report", code] => read_report(code).await,
        ["report", code, "file", number] => copy_reported_file(code, number).await,
        ["report", code, "hide"] => handle_report(code, Action::Hide).await,
        ["report", code, "show-again"] => handle_report(code, Action::ShowAgain).await,
        ["report", code, "close"] => handle_report(code, Action::Close).await,
        ["report", code, "keep", days] => match days.parse() {
            Ok(days) => handle_report(code, Action::Keep(days)).await,
            Err(_) => Err(USAGE.into()),
        },
        ["reseal-two-factor"] => reseal_two_factor().await,
        ["test-own-login"] => test_own_login().await,
        ["untie-all"] => untie_all().await,
        ["sign-record-again"] => sign_record_again(),
        ["take-over"] => take_over(false).await,
        ["take-over", "--main-is-off"] => take_over(true).await,
        ["standing"] => standing().await,
        ["newest-migration"] => newest_migration(),
        ["sign-move", number] => sign_move(number),
        ["keep-record"] => keep_record(),
        ["arrive", number, url, address] => arrive(number, url, address),
        ["who-answers"] => who_answers().await,
        ["open-door"] => open_door(OldSays::Nothing).await,
        ["open-door", "--word", word] => open_door(OldSays::Word(word.into())).await,
        ["open-door", "--old-is-gone"] => open_door(OldSays::Gone).await,
        ["take-back"] => take_back(false).await,
        ["take-back", "--new-was-opened"] => take_back(true).await,
        ["check-game-servers", list] => check_game_servers(list).await,
        ["list-game-containers", list] => list_game_containers(list),
        ["ask-game-servers", list, folder] => ask_game_servers(list, folder).await,
        ["healthcheck"] => healthcheck().await,
        ["check-backups"] => check_backups().await,
        _ => Err(USAGE.into()),
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(message) => {
            eprintln!("{message}");
            ExitCode::FAILURE
        }
    }
}

async fn run() -> Result<(), String> {
    tracing::info!(version = version::running(), "starting");
    let config = config::Config::from_env()?;
    let listen = config.listen;
    if config.calls.is_none() {
        tracing::warn!(
            "calls are off: set LIVEKIT_PUBLIC_URL, LIVEKIT_API_KEY, LIVEKIT_API_SECRET"
        );
    } else if config.calls.as_ref().is_some_and(|calls| calls.signing_key.is_none()) {
        tracing::warn!("apps cannot agree on call keys: set NULL9_CALL_SIGNING_KEY");
    }
    if config.about.host_name.is_none() || config.about.host_contact.is_none() {
        tracing::warn!("people cannot see who runs this: set NULL9_HOST_NAME, NULL9_HOST_CONTACT");
    }
    if config.two_factor_key.is_none() {
        tracing::warn!("people cannot turn on two-factor sign-in: set NULL9_TWO_FACTOR_KEY");
    }
    let listener =
        TcpListener::bind(listen).await.map_err(|e| format!("Cannot listen on {listen}: {e}"))?;
    if let Some(spare) = config.spare.clone() {
        let listener = listener.into_std().map_err(|e| e.to_string())?;
        spare.run(database_options()?, config, listener, stop_signal()).await?;
        tracing::info!("stopped");
        return Ok(());
    }
    let app = App::new(database().await?, config);
    app.announce().await.map_err(explain)?;
    serve(app, listener, stop_signal()).await.map_err(|e| e.to_string())?;
    tracing::info!("stopped");
    Ok(())
}

async fn stop_signal() {
    let interrupt = async {
        let _ = tokio::signal::ctrl_c().await;
    };
    #[cfg(unix)]
    let terminate = async {
        use tokio::signal::unix::{SignalKind, signal};
        match signal(SignalKind::terminate()) {
            Ok(mut signal) => {
                signal.recv().await;
            }
            Err(_) => std::future::pending().await,
        }
    };
    #[cfg(not(unix))]
    let terminate = std::future::pending::<()>();
    tokio::select! {
        () = interrupt => {}
        () = terminate => {}
    }
}

async fn database() -> Result<PgPool, String> {
    let options = database_options()?;
    update_tables(options.clone()).await?;
    pool(options).await
}

fn database_options() -> Result<PgConnectOptions, String> {
    config::database_url()?
        .parse()
        .map_err(|_| "DATABASE_URL is not a valid PostgreSQL address.".into())
}

/// Waits for `deploy/backup.sh` to restore a backup into a database of its own, and then
/// tries whether this server runs on it. Its container has no network and never sees the
/// real database.
async fn check_backups() -> Result<(), String> {
    let options = database_options()?;
    let check = async {
        loop {
            // Between two tests there is no database at all.
            if let Ok(mut db) = options.connect().await {
                if is_asked(&mut db).await.unwrap_or(false) {
                    let said = try_backup(&mut db, &options).await;
                    tracing::info!(said, "tried a backup");
                    let answer = sqlx::query("INSERT INTO backup_check.answer VALUES ($1)");
                    if let Err(error) = answer.bind(said).execute(&mut db).await {
                        tracing::warn!(%error, "cannot answer");
                    }
                }
                let _ = db.close().await;
            }
            tokio::time::sleep(Duration::from_secs(3)).await;
        }
    };
    tokio::select! {
        () = check => {}
        () = stop_signal() => {}
    }
    Ok(())
}

async fn is_asked(db: &mut PgConnection) -> sqlx::Result<bool> {
    let table = "SELECT to_regclass('backup_check.answer') IS NOT NULL";
    Ok(sqlx::query_scalar(table).fetch_one(&mut *db).await?
        && sqlx::query_scalar("SELECT NOT EXISTS (SELECT FROM backup_check.answer)")
            .fetch_one(db)
            .await?)
}

/// `older` means that the database is from a newer server than this program.
async fn try_backup(db: &mut PgConnection, options: &PgConnectOptions) -> &'static str {
    match MIGRATOR.run(db).await {
        Ok(()) => {}
        Err(MigrateError::VersionMissing(_)) => return "older",
        // The error itself could hold a piece of what people wrote.
        Err(_) => return "failed",
    }
    match start_on(options.clone()).await {
        Ok(()) => "ok",
        Err(_) => "failed",
    }
}

/// Starts the whole server on a database, asks it whether it is well, and stops it.
async fn start_on(options: PgConnectOptions) -> Result<(), String> {
    let db = pool(options).await?;
    let app = App::new(db.clone(), config::Config::from_env()?);
    let listener = TcpListener::bind("127.0.0.1:0").await.map_err(|e| e.to_string())?;
    let address = listener.local_addr().map_err(|e| e.to_string())?;
    let (stop, stopped) = tokio::sync::oneshot::channel::<()>();
    let server = tokio::spawn(serve(app, listener, async {
        let _ = stopped.await;
    }));
    let health = ask_health(address).await;
    drop(stop);
    let _ = server.await;
    db.close().await;
    health
}

async fn create_admin(username: &str) -> Result<(), String> {
    let username = text::username(username).map_err(explain)?;
    let hash = read_password()?;
    let db = database().await?;
    let mut connection = db.acquire().await.map_err(|e| e.to_string())?;
    accounts::insert(&mut connection, &username, &username, &hash, true).await.map_err(explain)?;
    println!("Created {username}.");
    Ok(())
}

async fn reset_password(username: &str) -> Result<(), String> {
    let username = text::username(username).map_err(explain)?;
    let hash = read_password()?;
    let db = database().await?;
    let (id, was_tied) = accounts::reset_password(&db, &username, &hash).await.map_err(explain)?;
    println!("Changed the password for {username}.");
    if was_tied {
        println!("The account is no longer tied to your login service.");
    }
    let mut connection = db.acquire().await.map_err(|e| e.to_string())?;
    if two_factor::is_on(&mut connection, id).await.map_err(explain)? {
        println!(
            "Signing in still takes their security key or authenticator app. If they lost that too, \
             run turn-off-two-factor {username}."
        );
    }
    Ok(())
}

async fn turn_off_two_factor(username: &str) -> Result<(), String> {
    let username = text::username(username).map_err(explain)?;
    let db = database().await?;
    if two_factor::turn_off_for(&db, &username).await.map_err(explain)? {
        println!("{username} can now sign in with only their password.");
    } else {
        println!("Two-factor sign-in was not on for {username}.");
    }
    Ok(())
}

async fn reseal_two_factor() -> Result<(), String> {
    let old = config::two_factor_key()?.ok_or("Set NULL9_TWO_FACTOR_KEY to the key until now.")?;
    let new = new_key()?;
    let (count, renewals) =
        two_factor::reseal(&database().await?, old, new).await.map_err(explain)?;
    println!("Sealed {count} keys of authenticator apps again.");
    if renewals > 0 {
        println!("Sealed what {renewals} sign-ins are renewed with again.");
    }
    Ok(())
}

fn new_key() -> Result<[u8; 32], String> {
    let mut new = String::new();
    std::io::stdin()
        .take(100)
        .read_to_string(&mut new)
        .map_err(|e| format!("Cannot read the new key: {e}"))?;
    config::read_key(new.trim()).ok_or_else(|| "The new key must be 64 hexadecimal digits.".into())
}

fn sign_record_again() -> Result<(), String> {
    let settings = config::spare_settings()?.ok_or("This machine is the only one.")?;
    if spare::sign_again(settings, &new_key()?)? {
        println!("Signed the record again.");
    }
    Ok(())
}

async fn test_own_login() -> Result<(), String> {
    let settings = config::own_login()?.ok_or("Set NULL9_LOGIN_SERVICE first.")?;
    let input = tokio::io::BufReader::new(tokio::io::stdin());
    test_run::run(&database().await?, settings, Pace::default(), input, tokio::io::stdout()).await
}

async fn untie_all() -> Result<(), String> {
    println!(
        "This signs out everyone who is tied to your login service. Each of them needs a code \
         from you to get back in.\nType untie-all again to go on:"
    );
    let mut typed = String::new();
    std::io::stdin()
        .lock()
        .take(100)
        .read_line(&mut typed)
        .map_err(|e| format!("Cannot read what you typed: {e}"))?;
    if typed.trim() != "untie-all" {
        return Err("That is not it. Nothing was changed.".into());
    }
    let codes = ties::untie_all(&database().await?).await.map_err(explain)?;
    if codes.is_empty() {
        println!("No account was tied.");
        return Ok(());
    }
    println!(
        "These codes work once, for 7 days, and are not shown again. Give each person only \
         their own:"
    );
    for (username, code) in codes {
        println!("  {username}  {code}");
    }
    Ok(())
}

async fn delete_account(username: &str, heir: Option<&str>) -> Result<(), String> {
    let username = text::username(username).map_err(explain)?;
    let db = database().await?;
    let account = deletion::look_up(&db, &username).await.map_err(explain)?;
    let heir = match heir {
        None if !account.owns.is_empty() => {
            return Err(format!(
                "{username} owns these servers: {}.\n\
                 Add --give-servers-to and the username of someone who is a member of all of them.",
                account.owns.join(", ")
            ));
        }
        None => None,
        Some(name) => {
            let name = text::username(name).map_err(explain)?;
            let heir = deletion::look_up(&db, &name).await.map_err(explain)?;
            if heir.id == account.id {
                return Err("Give the servers to someone else.".into());
            }
            if !account.owns.is_empty() {
                println!("{name} gets these servers: {}.", account.owns.join(", "));
            }
            Some(heir.id)
        }
    };
    if !account.returns.is_empty() {
        println!(
            "These servers go back to whoever owned them before: {}.",
            account.returns.join(", ")
        );
    }
    println!(
        "This deletes {username}'s account for everyone, with {} messages, {} files and {} \
         reactions. It cannot be undone.\nType the username again to go on:",
        account.messages, account.files, account.reactions
    );
    let mut typed = String::new();
    std::io::stdin()
        .lock()
        .take(100)
        .read_line(&mut typed)
        .map_err(|e| format!("Cannot read the username: {e}"))?;
    if typed.trim() != username {
        return Err("That is not the same username. Nothing was deleted.".into());
    }
    let closed = deletion::close(&db, account.id, &account.password_hash, heir).await;
    closed.map_err(|error| match error {
        Error::NotFound => "The new owner is not a member of all these servers. Nothing was \
                            deleted."
            .into(),
        other => explain(other),
    })?;
    deletion::erase(&db, account.id).await.map_err(|error| {
        format!(
            "{} Nobody can use the account any more. A running server erases the rest.",
            explain(error)
        )
    })?;
    println!(
        "Deleted {username}. A running server removes the files from the disk within minutes."
    );
    Ok(())
}

fn game_servers(file: &str) -> Result<Vec<Listed>, String> {
    let content =
        std::fs::read_to_string(file).map_err(|error| format!("Cannot read {file}: {error}"))?;
    list::read(&content)
}

async fn check_game_servers(file: &str) -> Result<(), String> {
    for shown in ask::once(&game_servers(file)?).await {
        println!("{shown}");
    }
    Ok(())
}

/// For game-servers.sh. An id and a container's name hold no spaces.
fn list_game_containers(file: &str) -> Result<(), String> {
    for listed in game_servers(file)? {
        if let Some(container) = listed.container {
            println!("{} {container}", listed.id);
        }
    }
    Ok(())
}

async fn ask_game_servers(file: &str, folder: &str) -> Result<(), String> {
    let list = game_servers(file)?;
    tokio::select! {
        result = ask::run(list, Path::new(folder)) => result,
        () = stop_signal() => Ok(()),
    }
}

async fn give_server(server: &str, username: &str) -> Result<(), String> {
    let username = text::username(username).map_err(explain)?;
    let db = database().await?;
    let mut looking = db.acquire().await.map_err(|e| e.to_string())?;
    let gift = stand_ins::look_up_gift(&mut looking, server, &username).await.map_err(explain)?;
    drop(looking);
    let name = &gift.server_name;
    println!("{username} gets the server {name}. Until now, {} owns it.", gift.owner);
    if let Some(stand_in) = &gift.stand_in {
        println!("{stand_in} is no longer the stand-in there, or asked to be.");
    }
    if let Some(old) = &gift.way_back {
        println!("{old} can then no longer take the server back.");
    }
    println!(
        "{} stays a member, and everyone there reads that you did this.\n\
         Type the name of the server to go on:",
        gift.owner
    );
    let mut typed = String::new();
    std::io::stdin()
        .lock()
        .take(1000)
        .read_line(&mut typed)
        .map_err(|e| format!("Cannot read the name: {e}"))?;
    if typed.trim() != name {
        return Err("That is not the name of the server. Nothing was changed.".into());
    }
    stand_ins::give(&db, &gift).await.map_err(explain)?;
    println!("{username} owns {name} now.");
    Ok(())
}

async fn reports() -> Result<(), String> {
    print!("{}", host::list(&database().await?).await.map_err(explain)?);
    Ok(())
}

async fn read_report(code: &str) -> Result<(), String> {
    print!("{}", host::read(&database().await?, code).await.map_err(explain)?);
    Ok(())
}

async fn handle_report(code: &str, action: Action) -> Result<(), String> {
    let app = App::new(database().await?, config::Config::from_env()?);
    println!("{}", host::act(&app, code, action).await.map_err(explain)?);
    Ok(())
}

async fn copy_reported_file(code: &str, number: &str) -> Result<(), String> {
    let number = number.parse().map_err(|_| USAGE)?;
    if std::io::stdout().is_terminal() {
        return Err("Add > and a file name, so that the file does not end up on the screen.".into());
    }
    let app = App::new(database().await?, config::Config::from_env()?);
    let file = host::open_file(&app, code, number).await.map_err(explain)?;
    let mut file = file.into_std().await;
    let copied = tokio::task::spawn_blocking(move || {
        let mut out = std::io::stdout().lock();
        std::io::copy(&mut file, &mut out).and_then(|_| out.flush())
    });
    let copied = copied.await.map_err(|e| e.to_string())?;
    copied.map_err(|e| format!("Cannot copy the file: {e}"))
}

fn read_password() -> Result<String, String> {
    let mut password = String::new();
    std::io::stdin()
        .take(4096)
        .read_to_string(&mut password)
        .map_err(|e| format!("Cannot read the password: {e}"))?;
    let password = password.trim_end_matches(['\r', '\n']);
    text::password(password).map_err(explain)?;
    auth::hash_password_now(password).map_err(explain)
}

fn explain(error: Error) -> String {
    match error {
        Error::Invalid(m) | Error::Internal(m) => m,
        Error::Unauthorized(m)
        | Error::Forbidden(m)
        | Error::Blocked { message: m, .. }
        | Error::Conflict(m)
        | Error::Gone(m)
        | Error::Unavailable(m)
        | Error::Refused(_, _, m) => m.into(),
        Error::TwoFactorNeeded(_)
        | Error::TwoFactorWrong
        | Error::SecurityKeyWrong
        | Error::CertificateWrong => "This needs a second step.".into(),
        Error::NotFound => "There is no such account.".into(),
        Error::TooManyRequests
        | Error::SlowMode(_)
        | Error::AskedTooMuch(_)
        | Error::DeletionLimit(_) => "Too many requests.".into(),
        Error::NewHere(_) => "Only for people who can write.".into(),
        Error::FormWrong(_) => "A form is not filled in right.".into(),
    }
}

async fn take_over(main_is_off: bool) -> Result<(), String> {
    spare::take_over(&config::spare_dir()?, main_is_off).await?;
    println!("This machine is in charge now.");
    Ok(())
}

fn machines() -> Result<spare::Settings, String> {
    config::spare_settings()?.ok_or_else(|| "This machine has no number.".into())
}

fn read_record() -> Result<String, String> {
    let mut record = String::new();
    std::io::stdin()
        .take(4096)
        .read_to_string(&mut record)
        .map_err(|e| format!("Cannot read the record: {e}"))?;
    Ok(record.trim().to_owned())
}

/// The address at which the server on this machine reaches itself.
fn own_address() -> Result<SocketAddr, String> {
    let mut address = config::listen_address()?;
    if address.ip().is_unspecified() {
        address.set_ip(std::net::Ipv4Addr::LOCALHOST.into());
    }
    Ok(address)
}

async fn standing() -> Result<(), String> {
    println!("{}", spare::standing_of(machines()?, own_address()?).await?);
    Ok(())
}

fn newest_migration() -> Result<(), String> {
    let newest = MIGRATOR.iter().map(|migration| migration.version).max();
    println!("{}", newest.ok_or("There is none.")?);
    Ok(())
}

fn sign_move(number: &str) -> Result<(), String> {
    let number = number.parse().map_err(|_| USAGE)?;
    println!("{}", spare::sign_move(machines()?, number)?);
    Ok(())
}

fn arrive(number: &str, url: &str, address: &str) -> Result<(), String> {
    let number = number.parse().map_err(|_| USAGE)?;
    let at = match address {
        "-" => None,
        address => Some(address.parse().map_err(|_| USAGE)?),
    };
    let old = OldMachine { number, url: url.into(), at, until: None };
    spare::arrive(machines()?, &read_record()?, old)
}

async fn who_answers() -> Result<(), String> {
    let verdict = spare::who_answers(machines()?).await?;
    println!(
        "{}",
        match verdict {
            Verdict::Nobody => "nobody",
            Verdict::Off => "off",
            Verdict::On => "on",
        }
    );
    Ok(())
}

fn keep_record() -> Result<(), String> {
    spare::keep_record(machines()?, &read_record()?)
}

async fn take_back(new_was_opened: bool) -> Result<(), String> {
    spare::take_back(&config::spare_dir()?, new_was_opened).await
}

async fn open_door(said: OldSays) -> Result<(), String> {
    spare::open_door(&config::spare_dir()?, said).await
}

/// Lets a container check itself without needing curl in the image.
async fn healthcheck() -> Result<(), String> {
    ask_health(own_address()?).await
}

async fn ask_health(address: SocketAddr) -> Result<(), String> {
    let check = async {
        let mut stream = TcpStream::connect(address).await?;
        stream.write_all(b"GET /healthz HTTP/1.0\r\n\r\n").await?;
        let mut reply = String::new();
        stream.take(4096).read_to_string(&mut reply).await?;
        Ok::<_, std::io::Error>(reply)
    };
    let reply = tokio::time::timeout(Duration::from_secs(5), check)
        .await
        .map_err(|_| "The server did not answer in time.")?
        .map_err(|e| format!("Cannot reach the server: {e}"))?;
    if reply.split(' ').nth(1) == Some("200") {
        Ok(())
    } else {
        Err("The server is not healthy.".into())
    }
}
