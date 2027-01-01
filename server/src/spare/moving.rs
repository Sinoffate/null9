//! Moving the whole server to another machine, in a file that `deploy/move.sh` carries. To the
//! machines it is a planned takeover. `docs/move-server.md` has the rules.

use std::{net::SocketAddr, path::Path, sync::Arc, time::Duration};

use futures_util::future::join_all;
use http_body_util::{BodyExt, Empty, Limited};
use hyper::{Request, StatusCode, body::Bytes, client::conn::http1, header};
use hyper_util::rt::TokioIo;
use reqwest::Url;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use time::OffsetDateTime;
use tokio::{
    io::{AsyncRead, AsyncWrite},
    net::TcpStream,
    time::{sleep, timeout},
};
use tokio_rustls::{
    TlsConnector,
    rustls::{
        ClientConfig, RootCertStore,
        crypto::ring,
        pki_types::{CertificateDer, ServerName, pem::PemObject},
    },
};

use super::{
    ASK_EVERY, App, LONGEST_ANSWER, PATIENCE, Phase, Record, Settings, Spare, Status, locked,
    read_group,
    record::Key,
    shelf::{OldMachine, Shelf, Takeover},
    taking_over::{self, Command},
};
use crate::error::{Error, Result};

/// The new server goes on asking the old one for this long after it opened.
const AFTER_OPENING: time::Duration = time::Duration::DAY;

const MOVED: Error = Error::Refused(
    StatusCode::SERVICE_UNAVAILABLE,
    "not_in_charge",
    "This server moved to another machine.",
);

const fn refused(why: &'static str) -> Error {
    Error::Refused(StatusCode::CONFLICT, "not_moved", why)
}
pub(super) const TURNED_ON_AGAIN: Error = refused(
    "The old server was turned on again, so the file of this move is worthless. The door stays \
     shut.",
);
const NO_ANSWER: Error =
    refused("The old server doesn't answer, so nobody can say whether it is off.");
const WRONG_WORD: Error = refused("That is not the word for \"off\". The door stays shut.");
const NEW_ONE_ANSWERS: Error =
    refused("The new server answers at this server's address, so this one stays off.");
const NEVER_MOVED: Error = refused("This server didn't move, so there is nothing to go back to.");

/// What the host says about the old machine, for when it doesn't answer.
#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum OldSays {
    Nothing,
    /// What `move.sh status` showed there.
    Word(String),
    /// It is broken, or doesn't exist any more.
    Gone,
}

/// What the other machines of a move say together.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Verdict {
    /// Also if only this machine itself answers, because the name leads here.
    Nobody,
    /// One is there, and shut by the same record that this machine has.
    Off,
    /// One is in charge, or has a higher record.
    On,
}

impl Spare {
    /// Another machine is in charge because this server moved there.
    pub(super) fn has_moved(&self) -> bool {
        let in_charge = super::in_charge(&locked(&self.known));
        let group = locked(&self.group);
        in_charge != self.machine && group.machines.iter().any(|m| m.number == in_charge && m.moved)
    }

    pub(super) fn refusal(&self) -> Error {
        if self.has_moved() { MOVED } else { super::not_in_charge() }
    }

    /// This server moved here, and the host didn't say yet that the door may open.
    pub(super) fn is_held(&self) -> std::io::Result<bool> {
        Ok(self.shelf.old_machine()?.is_some_and(|old| old.until.is_none()))
    }

    /// For a day after a move, or as long as the door is held. So it also hears of it if the old
    /// server was turned on again at the same moment.
    pub(super) async fn ask_old_machine(&self) {
        let old = match self.shelf.old_machine() {
            Ok(Some(old)) => old,
            Ok(None) => return,
            Err(error) => {
                tracing::error!(%error, "could not read where the old machine is");
                return;
            }
        };
        if old.until.is_some_and(|until| until < OffsetDateTime::now_utc()) {
            if let Err(error) = self.shelf.forget_old_machine() {
                tracing::error!(%error, "could not forget where the old machine is");
            }
            return;
        }
        for status in self.look(&old.url, old.at).await {
            if let Some(token) = &status.record
                && let Err(error) = self.learn(token)
            {
                tracing::error!(?error, "could not take in a record");
            }
        }
    }

    /// Asks at the server's name, and at the other machine itself. Without what this machine
    /// says: the name may lead here already.
    async fn look(&self, url: &str, at: Option<SocketAddr>) -> Vec<Status> {
        let group = locked(&self.group).group;
        let asked = [Some(None), at.map(Some)].into_iter().flatten();
        let asked = asked.map(|at| ask_outside(url, at, self.roots.as_deref()));
        let answers = join_all(asked).await.into_iter().flatten();
        answers.filter(|said| said.group == group && said.machine != self.machine).collect()
    }

    fn judge(&self, answers: &[Status]) -> Verdict {
        let known = locked(&self.known).as_ref().map(|(record, _)| *record);
        let group = locked(&self.group).group;
        let record_of = |said: &Status| self.key.read_record(group, said.record.as_deref()?);
        let is_on = |said: &Status| {
            said.state == Phase::InCharge
                || record_of(said).is_some_and(|record| record.is_higher_than(known.as_ref()))
        };
        if answers.iter().any(is_on) {
            Verdict::On
        } else if answers.iter().any(|said| known.is_some() && record_of(said) == known) {
            Verdict::Off
        } else {
            Verdict::Nobody
        }
    }

    /// Everything is here, and the door stays shut until the host wants it open.
    pub(super) async fn hold(&self, app: &App) {
        let _ = self.shelf.forget_command();
        tracing::warn!("this server moved here. Its door is shut until move.sh opens it");
        let commands = async {
            // An error keeps it shut too.
            while self.is_held().unwrap_or(true) && self.is_in_charge() {
                self.answer_command(app).await;
                sleep(Duration::from_secs(1)).await;
            }
        };
        let asking = async {
            loop {
                self.ask_old_machine().await;
                sleep(ASK_EVERY).await;
            }
        };
        tokio::select! {
            () = commands => {}
            () = asking => {}
        }
    }

    /// After this, nothing is left that takes time before the door opens.
    pub(super) async fn open_held_door(&self, said: OldSays) -> Result<()> {
        let kept = |e| Error::Internal(format!("cannot use what is kept about a move: {e}"));
        let Some(mut old) = self.shelf.old_machine().map_err(kept)? else { return Ok(()) };
        let answers = self.look(&old.url, old.at).await;
        for token in answers.iter().filter_map(|said| said.record.as_deref()) {
            self.learn(token)?;
        }
        if !self.is_in_charge() {
            return Err(TURNED_ON_AGAIN);
        }
        match (self.judge(&answers), said) {
            (Verdict::On, _) => return Err(TURNED_ON_AGAIN),
            (Verdict::Off, _) | (Verdict::Nobody, OldSays::Gone) => {}
            (Verdict::Nobody, OldSays::Nothing) => return Err(NO_ANSWER),
            (Verdict::Nobody, OldSays::Word(word)) => {
                let record = locked(&self.known).as_ref().map(|(record, _)| *record);
                if record.is_none_or(|record| plain(&word) != plain(&word_for(false, &record))) {
                    return Err(WRONG_WORD);
                }
            }
        }
        old.until = Some(OffsetDateTime::now_utc() + AFTER_OPENING);
        self.shelf.keep_old_machine(&old).map_err(kept)?;
        tracing::warn!("this server moved here, and opens its door");
        Ok(())
    }

    /// The host wants the old machine back, which is this one.
    pub(super) async fn return_here(&self, app: &App, new_was_opened: bool) -> Result<()> {
        if !self.has_moved() {
            return Err(NEVER_MOVED);
        }
        let kept = |e| Error::Internal(format!("cannot use what is kept about takeovers: {e}"));
        // The same name for both of them. This one may have come from elsewhere itself.
        let at = self.shelf.old_machine().map_err(kept)?.and_then(|old| old.at);
        if !self.look(&self.own_address()?, at).await.is_empty() {
            return Err(NEW_ONE_ANSWERS);
        }
        let place = "SELECT pg_current_wal_lsn()::text";
        let place = sqlx::query_scalar(place).fetch_one(&app.db).await?;
        // The host decided, so nothing holds this door any more.
        self.shelf.forget_old_machine().map_err(kept)?;
        let mut known = locked(&self.known);
        let signed = self.shelf.signed_term().map_err(kept)?;
        let at = OffsetDateTime::now_utc();
        let takeover = Takeover {
            term: known.as_ref().map_or(0, |(record, _)| record.term).max(signed) + 1,
            at,
            // What was written on the other one is lost, like after a takeover without the main.
            planned: !new_was_opened,
            copied_until: at,
            place,
            ends_sign_ins: new_was_opened,
            user_id: None,
            used: Vec::new(),
            moved: true,
        };
        let token = self.sign(&takeover)?;
        self.shelf.begin(&takeover).map_err(kept)?;
        // From here on, it is finished even after a power cut.
        *known = Some((self.record_of(&takeover), token.clone()));
        if let Err(error) = self.shelf.keep_record(&token) {
            tracing::error!(%error, "could not keep the record");
        }
        tracing::warn!(term = takeover.term, new_was_opened, "the move is taken back");
        Ok(())
    }

    fn own_address(&self) -> Result<String> {
        let group = self.group();
        let own = group.machines.into_iter().find(|machine| machine.number == self.machine);
        own.map(|machine| machine.address)
            .ok_or_else(|| Error::Internal("this machine is not in its own list".into()))
    }
}

/// People type it, so the case and what stands in between don't matter.
fn plain(word: &str) -> String {
    word.chars().filter(char::is_ascii_alphanumeric).collect::<String>().to_ascii_lowercase()
}

/// What `move.sh status` shows for the host to type on the other machine. It fits only this
/// record, and another one stands for "on".
fn word_for(is_on: bool, record: &Record) -> String {
    let Record { group, term, machine, iat } = record;
    let state = if is_on { "on" } else { "off" };
    let hash = Sha256::digest(format!("{state} {group} {term} {machine} {iat}"));
    format!("{:02x}{:02x}-{:02x}{:02x}", hash[0], hash[1], hash[2], hash[3])
}

fn unusable(error: std::io::Error) -> String {
    super::unreadable(error)
}

/// What this machine keeps, for the commands that run while its server is stopped.
struct Kept {
    settings: Settings,
    key: Key,
    shelf: Shelf,
    group: super::Group,
    record: Option<Record>,
}

impl Kept {
    fn read(settings: Settings) -> Result<Self, String> {
        let key = Key::new(&settings.key);
        let group = read_group(&settings.list)?;
        let shelf = Shelf::new(settings.dir.clone());
        let token = shelf.record().map_err(unusable)?;
        let record = token
            .map(|token| {
                let found = super::fitting(&key, group.group, &token);
                found
                    .map(|(record, _)| record)
                    .ok_or("The record of who is in charge was signed with another key.")
            })
            .transpose()?;
        Ok(Self { settings, key, shelf, group, record })
    }

    fn is_in_charge(&self) -> bool {
        self.record.map_or(1, |record| record.machine) == self.settings.machine
    }

    fn is_moved(&self, number: i32) -> bool {
        self.group.machines.iter().any(|machine| machine.number == number && machine.moved)
    }
}

/// `null9-server sign-move <number>`: signs that the new machine is in charge. It doesn't count
/// here before `keep_record` has it.
pub fn sign_move(settings: Settings, number: i32) -> Result<String, String> {
    let kept = Kept::read(settings)?;
    if !kept.is_in_charge() {
        return Err("This machine is not in charge.".into());
    }
    if !kept.is_moved(number) || number == kept.settings.machine {
        return Err(format!("Machine {number} is not one that this server moves to."));
    }
    let signed = kept.shelf.signed_term().map_err(unusable)?;
    let term = kept.record.map_or(0, |record| record.term).max(signed) + 1;
    kept.shelf.use_term(term).map_err(unusable)?;
    let iat = OffsetDateTime::now_utc().unix_timestamp();
    let record = Record { group: kept.group.group, term, machine: number, iat };
    kept.key.sign_record(&record).map_err(|e| format!("{e:?}"))
}

/// `null9-server keep-record`: from now on, the machine in this record is in charge. It is on the
/// disk once this returns.
pub fn keep_record(settings: Settings, token: &str) -> Result<(), String> {
    let kept = Kept::read(settings)?;
    let record = kept.key.read_record(kept.group.group, token);
    let record = record.ok_or("That is no record of this group of machines.")?;
    if Some(record) == kept.record {
        return Ok(());
    }
    if !kept.is_moved(record.machine) || !record.is_higher_than(kept.record.as_ref()) {
        return Err("That record doesn't move this server.".into());
    }
    kept.shelf.keep_record(token).map_err(unusable)
}

/// `null9-server arrive`: prepares the new machine for the server that moves to it. The door
/// stays shut until `open_door`. Doing it twice changes nothing.
pub fn arrive(settings: Settings, token: &str, old: OldMachine) -> Result<(), String> {
    let machine = settings.machine;
    let shelf = Shelf::new(settings.dir.clone());
    let kept = Kept::read(settings)?;
    let record = kept.key.read_record(kept.group.group, token);
    let record = record.filter(|record| record.machine == machine);
    let record = record.ok_or("That record doesn't move a server to this machine.")?;
    if !old.url.starts_with("https://") || !kept.is_moved(old.number) {
        return Err("The old machine is not in the list, or has no address.".into());
    }
    if let Some(known) = kept.record {
        let is_held = shelf.old_machine().map_err(unusable)?.is_some_and(|old| old.until.is_none());
        return match known == record {
            true if is_held => Ok(()),
            true => Err("This server is open already.".into()),
            false => Err("This machine has a record of its own.".into()),
        };
    }
    let at = OffsetDateTime::from_unix_timestamp(record.iat).map_err(|e| e.to_string())?;
    let takeover = Takeover {
        term: record.term,
        at,
        planned: true,
        copied_until: at,
        place: "0/0".into(),
        ends_sign_ins: false,
        user_id: None,
        used: Vec::new(),
        moved: true,
    };
    // First what holds the door, and last what puts this machine in charge.
    let keep = || {
        shelf.keep_old_machine(&OldMachine { until: None, ..old })?;
        shelf.begin(&takeover)?;
        shelf.keep_record(token)
    };
    keep().map_err(unusable)
}

/// `null9-server who-answers`: what the other machine of a move says, or the lack of it.
pub async fn who_answers(settings: Settings) -> Result<Verdict, String> {
    let spare = Spare::open(settings)?;
    let (url, at) = match spare.shelf.old_machine().map_err(unusable)? {
        Some(old) => (old.url, old.at),
        None => (spare.own_address().map_err(|e| format!("{e:?}"))?, None),
    };
    let answers = spare.look(&url, at).await;
    Ok(spare.judge(&answers))
}

/// `null9-server open-door`
pub async fn open_door(dir: &Path, said: OldSays) -> Result<(), String> {
    const WRONG_PART: &str = "The server on this machine doesn't wait for that. Its log says what \
                              it does.";
    taking_over::give(dir, &Command::OpenDoor(said), WRONG_PART).await
}

/// `null9-server take-back`
pub async fn take_back(dir: &Path, new_was_opened: bool) -> Result<(), String> {
    const WRONG_PART: &str = "The server on this machine doesn't run, or never moved. Its log \
                              says what it does.";
    taking_over::give(dir, &Command::TakeBack { new_was_opened }, WRONG_PART).await
}

/// `null9-server standing`: what the server on this machine says about itself. The state, the
/// number of this machine, the id of the group, the word for the host, and the record. `held` is
/// the state of a server that moved here, once nothing is missing but the yes of the host.
pub async fn standing_of(settings: Settings, listen: SocketAddr) -> Result<String, String> {
    let said = ask_outside(&format!("http://{listen}"), None, None).await;
    let said = said.ok_or("The server on this machine doesn't answer.")?;
    let key = Key::new(&settings.key);
    let record = said.record.as_deref().and_then(|token| key.read_record(said.group, token));
    let word = record.map(|record| word_for(record.machine == said.machine, &record));
    let state = serde_json::to_value(said.state).map_err(|e| e.to_string())?;
    let shelf = Shelf::new(settings.dir);
    let is_held = said.state == Phase::Opening
        && shelf.takeover().map_err(unusable)?.is_none()
        && shelf.old_machine().map_err(unusable)?.is_some_and(|old| old.until.is_none());
    Ok([
        if is_held { "held" } else { state.as_str().unwrap_or_default() },
        &said.machine.to_string(),
        &said.group.to_string(),
        word.as_deref().unwrap_or("-"),
        said.record.as_deref().unwrap_or("-"),
    ]
    .join(" "))
}

/// Asks a server how it stands. With `at`, that machine and no other, wherever the name leads.
/// Over HTTPS, its certificate has to be for the name.
async fn ask_outside(url: &str, at: Option<SocketAddr>, roots: Option<&Path>) -> Option<Status> {
    let exchange = async {
        let url = Url::parse(url).ok()?;
        let host = url.host_str()?;
        let port = url.port_or_known_default()?;
        let stream = match at {
            Some(at) => TcpStream::connect(at).await,
            None => TcpStream::connect((host.trim_matches(['[', ']']), port)).await,
        };
        let stream = stream.ok()?;
        let host = url.port().map_or(host.to_owned(), |port| format!("{host}:{port}"));
        if url.scheme() == "http" {
            return get(stream, &host).await;
        }
        let name = ServerName::try_from(url.host_str()?.to_owned()).ok()?;
        get(encryption(roots)?.connect(name, stream).await.ok()?, &host).await
    };
    timeout(PATIENCE, exchange).await.ok()?
}

async fn get(stream: impl AsyncRead + AsyncWrite + Unpin, host: &str) -> Option<Status> {
    let request = Request::get("/api/v1/takeover").header(header::HOST, host);
    let request = request.body(Empty::<Bytes>::new()).ok()?;
    let (mut sender, connection) = http1::handshake(TokioIo::new(stream)).await.ok()?;
    let exchange = async {
        let response = sender.send_request(request).await.ok()?;
        // Also ends a redirect: nothing here follows one.
        if response.status() != StatusCode::OK {
            return None;
        }
        let body = Limited::new(response.into_body(), LONGEST_ANSWER).collect().await.ok()?;
        serde_json::from_slice(&body.to_bytes()).ok()
    };
    tokio::pin!(connection, exchange);
    tokio::select! {
        said = &mut exchange => said,
        // The end of the connection may come together with the end of the answer.
        _ = &mut connection => exchange.await,
    }
}

/// Trusts the certificates that count everywhere, and those of the host's own.
///
/// With `ring`, like the connection to the database. The other choice needs a second library for
/// cryptography, and this one is only marked for not standing up to quantum computers yet.
#[expect(deprecated)]
fn encryption(own: Option<&Path>) -> Option<TlsConnector> {
    let mut roots = RootCertStore { roots: webpki_roots::TLS_SERVER_ROOTS.to_vec() };
    if let Some(own) = own {
        for certificate in CertificateDer::pem_file_iter(own).ok()? {
            roots.add(certificate.ok()?).ok()?;
        }
    }
    let config = ClientConfig::builder_with_provider(Arc::new(ring::default_provider()))
        .with_safe_default_protocol_versions()
        .ok()?
        .with_root_certificates(roots)
        .with_no_client_auth();
    Some(TlsConnector::from(Arc::new(config)))
}

#[cfg(test)]
mod tests {
    use uuid::Uuid;

    use super::*;

    #[test]
    fn the_word_is_different_for_on_and_off_and_for_each_record() {
        let record = |term| Record { group: Uuid::from_u128(1), term, machine: 2, iat: 9 };
        let off = word_for(false, &record(1));
        assert_eq!(off.len(), 9);
        assert_ne!(off, word_for(true, &record(1)));
        assert_ne!(off, word_for(false, &record(2)));
        assert_eq!(plain(&off.to_uppercase().replace('-', " ")), plain(&off));
    }
}
