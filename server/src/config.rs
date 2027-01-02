use std::{env, fs, net::IpAddr, net::SocketAddr, path::PathBuf, sync::Arc};

use crate::{
    about::About,
    ai,
    game_news::Steam,
    health::Machine,
    own_login::service::Settings,
    setup::Code,
    spare::{self, Spare},
};

type Result<T> = std::result::Result<T, String>;

#[derive(Clone)]
pub struct Config {
    pub listen: SocketAddr,
    pub trusted_proxies: Vec<IpAddr>,
    pub calls: Option<CallConfig>,
    pub files: Option<FileConfig>,
    /// For the emoji of each server together.
    pub max_emoji_bytes: i64,
    /// The same for GIFs.
    pub max_gif_bytes: i64,
    pub about: About,
    /// Lets its owner make the first account in the app.
    pub setup_code: Option<Code>,
    /// Encrypts the keys of people's authenticator apps in the database.
    pub two_factor_key: Option<[u8; 32]>,
    /// The folder that the helper for updates shares with this server.
    pub update_dir: Option<PathBuf>,
    /// The folder that the program for game servers shares with this server.
    pub games_dir: Option<PathBuf>,
    /// Where apps find this server. People's security keys and certificates are bound to it.
    pub domain: Option<String>,
    /// Whether members can let in people without an account.
    pub guests: bool,
    /// The host's own login service. It stays off until it went through a test.
    pub own_login: Option<Settings>,
    pub machine: Machine,
    /// The host's own AI. Empty without a model.
    pub ai: Option<ai::Setup>,
    /// Asks Steam for the news of games. Empty unless the host turned that on.
    pub steam: Option<Steam>,
    /// The other machines with a copy, or that this one has a copy of.
    pub spare: Option<Arc<Spare>>,
    /// Whose clock says when a day begins, as PostgreSQL knows it.
    pub time_zone: String,
}

#[derive(Clone)]
pub struct FileConfig {
    pub dir: PathBuf,
    pub max_file_bytes: i64,
    /// For everyone together, and for each person.
    pub max_total_bytes: i64,
    pub max_person_bytes: i64,
}

#[derive(Clone)]
pub struct CallConfig {
    /// The address apps use to reach the media server.
    pub public_url: String,
    /// The address this server uses to reach it.
    pub url: String,
    pub api_key: String,
    pub api_secret: String,
    /// Signs what this server asks of the people in a call. It cannot decrypt anything.
    pub signing_key: Option<[u8; 32]>,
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
                let url = setting("LIVEKIT_URL")?.unwrap_or("http://127.0.0.1:7880".into());
                if !url.starts_with("http://") {
                    return Err("LIVEKIT_URL must start with http://".into());
                }
                let url = url.trim_end_matches('/').to_owned();
                let signing_key = key("NULL9_CALL_SIGNING_KEY")?;
                Some(CallConfig { public_url, url, api_key, api_secret, signing_key })
            }
            (None, None, None) => None,
            _ => {
                return Err("Set all or none of LIVEKIT_PUBLIC_URL, LIVEKIT_API_KEY and \
                            LIVEKIT_API_SECRET"
                    .into());
            }
        };
        let files = match setting("NULL9_FILES_DIR")? {
            Some(dir) => Some(FileConfig {
                dir: dir.into(),
                max_file_bytes: amount("NULL9_MAX_FILE_MB", 100)? * 1_000_000,
                max_total_bytes: amount("NULL9_MAX_FILES_GB", 10)? * 1_000_000_000,
                max_person_bytes: amount("NULL9_MAX_PERSON_FILES_GB", 2)? * 1_000_000_000,
            }),
            None => None,
        };
        let max_emoji_bytes = amount("NULL9_MAX_EMOJI_MB", 50)? * 1_000_000;
        let max_gif_bytes = amount("NULL9_MAX_GIFS_MB", 500)? * 1_000_000;
        let setup_code = setting("NULL9_SETUP_CODE")?
            .map(|code| {
                Code::choose(&code).ok_or("NULL9_SETUP_CODE must be at least 16 characters")
            })
            .transpose()?;
        let about = About::read(setting)?;
        let two_factor_key = two_factor_key()?;
        let update_dir = setting("NULL9_UPDATE_DIR")?.map(PathBuf::from);
        let games_dir = setting("NULL9_GAMES_DIR")?.map(PathBuf::from);
        let domain = setting("NULL9_DOMAIN")?;
        let guests = match setting("NULL9_GUESTS")?.as_deref() {
            None | Some("on") => true,
            Some("off") => false,
            Some(_) => return Err("NULL9_GUESTS must be on or off".into()),
        };
        let own_login = own_login()?;
        let database_disk = setting("NULL9_DATABASE_DISK")?.map(PathBuf::from);
        let backups = setting("NULL9_BACKUP_STATUS")?.map(PathBuf::from);
        let upload_mbps = match setting("NULL9_UPLOAD_MBPS")? {
            Some(_) => Some(amount("NULL9_UPLOAD_MBPS", 1)?),
            None => None,
        };
        let files_dir = files.as_ref().map(|files| files.dir.clone());
        let machine = Machine::real(files_dir, database_disk, backups, upload_mbps);
        let spare = spare()?;
        Ok(Self {
            listen,
            trusted_proxies,
            calls,
            files,
            max_emoji_bytes,
            max_gif_bytes,
            about,
            setup_code,
            two_factor_key,
            update_dir,
            games_dir,
            domain,
            guests,
            own_login,
            machine,
            ai: ai_setup()?,
            steam: steam()?,
            spare,
            time_zone: setting("NULL9_TIME_ZONE")?.unwrap_or_else(|| "UTC".into()),
        })
    }
}

fn ai_setup() -> Result<Option<ai::Setup>> {
    let is_on = match setting("NULL9_AI")?.as_deref() {
        None | Some("on") => true,
        Some("off") => false,
        Some(_) => return Err("NULL9_AI must be on or off".into()),
    };
    let (words, key) = (setting("NULL9_AI_NAME")?, setting("NULL9_AI_KEY")?);
    match (setting("NULL9_AI_URL")?, setting("NULL9_AI_MODEL")?) {
        (Some(url), Some(model)) => ai::Setup::new(&url, &model, words, key, is_on).map(Some),
        (None, None) => Ok(None),
        _ => Err("Set both or none of NULL9_AI_URL and NULL9_AI_MODEL".into()),
    }
}

/// Only whether to ask. Where Steam is, is fixed in the program.
fn steam() -> Result<Option<Steam>> {
    match setting("NULL9_GAME_NEWS")?.as_deref() {
        None | Some("off") => Ok(None),
        Some("on") => Ok(Some(Steam::real())),
        Some(_) => Err("NULL9_GAME_NEWS must be on or off".into()),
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

fn spare() -> Result<Option<Arc<Spare>>> {
    let settings = spare_settings()?;
    settings.map(|settings| Spare::open(settings).map(Arc::new)).transpose()
}

/// `None` if this machine is the only one.
pub fn spare_settings() -> Result<Option<spare::Settings>> {
    let Some(machine) = setting("NULL9_MACHINE_NUMBER")? else {
        let dir = setting("NULL9_SPARE_DIR")?.map(PathBuf::from);
        return match dir.map(spare::has_record).transpose()? {
            // Another machine may be in charge, so a lost setting must not open the door.
            Some(true) => Err("This machine keeps a record of who is in charge, and can't tell \
                               whether that is this one. Set NULL9_MACHINE_NUMBER"
                .into()),
            _ => Ok(None),
        };
    };
    let machine = machine.parse().ok().filter(|number| *number > 0);
    let machine = machine.ok_or("NULL9_MACHINE_NUMBER must be a whole number from 1")?;
    let key = key("NULL9_SPARE_KEY")?.ok_or("Set NULL9_SPARE_KEY too, or its file")?;
    let list = setting("NULL9_MACHINES")?.ok_or("Set NULL9_MACHINES too")?.into();
    let database = "spares".into();
    let roots = setting("NULL9_MOVE_ROOTS")?.map(PathBuf::from);
    Ok(Some(spare::Settings { machine, key, dir: spare_dir()?, list, database, roots }))
}

/// Where a machine keeps who is in charge.
pub fn spare_dir() -> Result<PathBuf> {
    let dir = setting("NULL9_SPARE_DIR")?;
    dir.map(PathBuf::from).ok_or_else(|| "Set NULL9_SPARE_DIR too".into())
}

/// Protects the keys of authenticator apps in the database.
pub fn two_factor_key() -> Result<Option<[u8; 32]>> {
    key("NULL9_TWO_FACTOR_KEY")
}

pub fn own_login() -> Result<Option<Settings>> {
    let Some(issuer) = setting("NULL9_LOGIN_SERVICE")? else { return Ok(None) };
    let needed = |name: &str| {
        setting(name)?.ok_or_else(|| format!("Set {name} too, or take out NULL9_LOGIN_SERVICE"))
    };
    let client_id = needed("NULL9_LOGIN_CLIENT_ID")?;
    let client_secret = needed("NULL9_LOGIN_CLIENT_SECRET")?;
    let address = needed("NULL9_ADDRESS")?;
    needed("NULL9_TWO_FACTOR_KEY")?;
    let is_open = match setting("NULL9_LOGIN_NEW_PEOPLE")?.as_deref() {
        None | Some("invited") => false,
        Some("everyone") => true,
        Some(_) => return Err("NULL9_LOGIN_NEW_PEOPLE must be invited or everyone".into()),
    };
    let authority = setting("NULL9_LOGIN_CA")?;
    let authority = authority.as_deref().map(str::as_bytes);
    Settings::new(&issuer, &client_id, &client_secret, &address, authority, is_open).map(Some)
}

fn key(name: &str) -> Result<Option<[u8; 32]>> {
    let Some(value) = setting(name)? else { return Ok(None) };
    let key = read_key(&value);
    key.map(Some).ok_or_else(|| format!("{name} must be 64 hexadecimal digits"))
}

/// A key as 64 hexadecimal digits.
pub fn read_key(value: &str) -> Option<[u8; 32]> {
    let digits = value.as_bytes().chunks(2).map(|pair| {
        let pair = str::from_utf8(pair).ok().filter(|_| pair.iter().all(u8::is_ascii_hexdigit))?;
        u8::from_str_radix(pair, 16).ok()
    });
    let key = digits.collect::<Option<Vec<u8>>>().filter(|_| value.len() == 64);
    key?.try_into().ok()
}

fn amount(name: &str, default: i64) -> Result<i64> {
    let Some(value) = setting(name)? else { return Ok(default) };
    let value = value.parse().ok().filter(|value| (1..=1_000_000).contains(value));
    value.ok_or_else(|| format!("{name} must be a whole number from 1 to 1000000"))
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
