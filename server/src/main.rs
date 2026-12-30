use std::{
    io::{BufRead, IsTerminal, Read},
    path::Path,
    process::ExitCode,
    time::Duration,
};

use null9_server::{
    App, MIGRATOR, accounts, auth, config, deletion,
    error::Error,
    games::{
        ask,
        list::{self, Listed},
    },
    serve, setup, text, two_factor,
};
use sqlx::{
    ConnectOptions, Connection, PgPool,
    postgres::{PgConnectOptions, PgPoolOptions},
};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
};
use tracing_subscriber::EnvFilter;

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
  check-game-servers <file>   Ask the game servers in the host's list once, and say what
                              members would see
  ask-game-servers <file> <folder>
                              Go on asking them, and leave the answers in the folder
  healthcheck                 Exit with 0 if the server on this machine is healthy

create-admin and reset-password read the password from standard input.
delete-account reads the username from it once more, to confirm.
Settings come from the environment. docs/server-api.md lists them.";

#[tokio::main]
async fn main() -> ExitCode {
    tracing_subscriber::fmt()
        .with_env_filter(EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into()))
        .with_ansi(std::io::stderr().is_terminal())
        .with_writer(std::io::stderr)
        .init();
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
        ["check-game-servers", list] => check_game_servers(list).await,
        ["ask-game-servers", list, folder] => ask_game_servers(list, folder).await,
        ["healthcheck"] => healthcheck().await,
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
    let db = database().await?;
    let app = App::new(db.clone(), config);
    if !app.has_security_keys() {
        tracing::warn!(
            "people cannot use security keys or certificates: set NULL9_DOMAIN to a domain name"
        );
    }
    if setup::has_no_accounts(&db).await.map_err(explain)? {
        if app.config.setup_code.is_some() {
            tracing::info!("no accounts yet: sign in with the app and give it the setup code");
        } else {
            tracing::warn!("no accounts yet: make the first one with create-admin");
        }
    }
    let listener =
        TcpListener::bind(listen).await.map_err(|e| format!("Cannot listen on {listen}: {e}"))?;
    tracing::info!(%listen, "ready");
    serve(app, listener, stop_signal()).await.map_err(|e| e.to_string())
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
    let options: PgConnectOptions = config::database_url()?
        .parse()
        .map_err(|_| "DATABASE_URL is not a valid PostgreSQL address.")?;
    let unreachable = |e| format!("Cannot connect to the database: {e}");
    // Updating the tables may take a while, so it gets no time limit.
    let mut setup = options.connect().await.map_err(unreachable)?;
    MIGRATOR.run(&mut setup).await.map_err(|e| format!("Cannot update the database: {e}"))?;
    setup.close().await.map_err(unreachable)?;
    PgPoolOptions::new()
        .max_connections(20)
        .acquire_timeout(Duration::from_secs(10))
        // Stops a query whose client has given up. Requests time out after 30 seconds.
        .connect_with(options.options([("statement_timeout", "25s")]))
        .await
        .map_err(unreachable)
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
    let id = accounts::reset_password(&db, &username, &hash).await.map_err(explain)?;
    println!("Changed the password for {username}.");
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

async fn ask_game_servers(file: &str, folder: &str) -> Result<(), String> {
    let list = game_servers(file)?;
    tokio::select! {
        result = ask::run(list, Path::new(folder)) => result,
        () = stop_signal() => Ok(()),
    }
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
        Error::TooManyRequests => "Too many requests.".into(),
    }
}

/// Lets a container check itself without needing curl in the image.
async fn healthcheck() -> Result<(), String> {
    let mut address = config::listen_address()?;
    if address.ip().is_unspecified() {
        address.set_ip(std::net::Ipv4Addr::LOCALHOST.into());
    }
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
