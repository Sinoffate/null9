use std::{env, fs, net::IpAddr, net::SocketAddr};

type Result<T> = std::result::Result<T, String>;

#[derive(Clone)]
pub struct Config {
    pub listen: SocketAddr,
    pub trusted_proxies: Vec<IpAddr>,
    pub calls: Option<CallConfig>,
}

#[derive(Clone)]
pub struct CallConfig {
    /// The address apps use to reach the media server.
    pub public_url: String,
    pub api_key: String,
    pub api_secret: String,
}

impl Config {
    pub fn from_env() -> Result<Self> {
        let listen = listen_address()?;
        let trusted_proxies = setting("NULL9_TRUSTED_PROXIES")?
            .unwrap_or_default()
            .split(',')
            .map(str::trim)
            .filter(|part| !part.is_empty())
            .map(|part| {
                part.parse()
                    .map_err(|_| format!("NULL9_TRUSTED_PROXIES: {part} is not an IP address"))
            })
            .collect::<Result<_>>()?;
        let calls = match (
            setting("LIVEKIT_PUBLIC_URL")?,
            setting("LIVEKIT_API_KEY")?,
            setting("LIVEKIT_API_SECRET")?,
        ) {
            (Some(public_url), Some(api_key), Some(api_secret)) => {
                if api_secret.len() < 32 {
                    return Err("LIVEKIT_API_SECRET must be at least 32 characters".into());
                }
                Some(CallConfig { public_url, api_key, api_secret })
            }
            (None, None, None) => None,
            _ => {
                return Err("Set all or none of LIVEKIT_PUBLIC_URL, LIVEKIT_API_KEY and \
                            LIVEKIT_API_SECRET"
                    .into());
            }
        };
        Ok(Self { listen, trusted_proxies, calls })
    }
}

pub fn listen_address() -> Result<SocketAddr> {
    setting("NULL9_LISTEN")?
        .unwrap_or_else(|| "127.0.0.1:8080".into())
        .parse()
        .map_err(|_| "NULL9_LISTEN must look like 127.0.0.1:8080".into())
}

pub fn database_url() -> Result<String> {
    setting("DATABASE_URL")?.ok_or_else(|| "Set DATABASE_URL or DATABASE_URL_FILE".into())
}

/// Reads NAME, or the file named by NAME_FILE, which keeps secrets out of the
/// environment.
fn setting(name: &str) -> Result<Option<String>> {
    let file_name = format!("{name}_FILE");
    let value = match (env::var(name).ok(), env::var(&file_name).ok()) {
        (Some(_), Some(_)) => return Err(format!("Set {name} or {file_name}, not both")),
        (Some(value), None) => value,
        (None, Some(path)) => fs::read_to_string(&path)
            .map_err(|e| format!("{file_name}: cannot read {path}: {e}"))?,
        (None, None) => return Ok(None),
    };
    let value = value.trim();
    Ok((!value.is_empty()).then(|| value.to_owned()))
}
