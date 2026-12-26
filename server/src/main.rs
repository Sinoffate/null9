use std::{
    io::{IsTerminal, Read},
    process::ExitCode,
    time::Duration,
};

use null9_server::{App, MIGRATOR, accounts, auth, config, error::Error, serve, text};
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
  healthcheck                 Exit with 0 if the server on this machine is healthy

create-admin and reset-password read the password from standard input.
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
    let db = database().await?;
    let listener =
        TcpListener::bind(listen).await.map_err(|e| format!("Cannot listen on {listen}: {e}"))?;
    tracing::info!(%listen, "ready");
    serve(App::new(db, config), listener, stop_signal()).await.map_err(|e| e.to_string())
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
    accounts::reset_password(&database().await?, &username, &hash).await.map_err(explain)?;
    println!("Changed the password for {username}.");
    Ok(())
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
        | Error::Unavailable(m) => m.into(),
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
