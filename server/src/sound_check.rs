//! A private room in which someone hears themselves back from this server, to find out why a
//! call sounds bad. Their app encrypts the sound with a key that never leaves the device, so
//! nobody here can listen. The app could be gone at any moment, so this server ends each check.

use std::{
    collections::{HashMap, HashSet},
    sync::{Mutex, MutexGuard},
    time::{Duration, Instant},
};

use axum::{Json, extract::State, http::StatusCode};
use serde::Serialize;
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    auth::Caller,
    calls,
    error::{Error, Result},
    media::Media,
};

/// Channels are only their id, so this can't be the room of a call.
pub const ROOM_PREFIX: &str = "sound-check:";
const LONGEST: Duration = Duration::from_secs(60);
const AT_ONCE: usize = 10;

struct Check {
    room: String,
    started: Instant,
}

/// The checks that go on at this moment, by session. A device has one at most.
#[derive(Default)]
pub struct Running(Mutex<HashMap<Uuid, Check>>);

impl Running {
    fn checks(&self) -> MutexGuard<'_, HashMap<Uuid, Check>> {
        let mut checks = self.0.lock().unwrap_or_else(|e| e.into_inner());
        checks.retain(|_, check| check.started.elapsed() < LONGEST);
        checks
    }

    /// Takes the place of an older one of the same device, whose app may have crashed.
    fn start(&self, session: Uuid) -> Result<String> {
        let mut checks = self.checks();
        if checks.len() >= AT_ONCE && !checks.contains_key(&session) {
            return Err(Error::Unavailable("Others are checking their sound. Try again."));
        }
        let room = format!("{ROOM_PREFIX}{}", Uuid::new_v4().simple());
        checks.insert(session, Check { room: room.clone(), started: Instant::now() });
        Ok(room)
    }

    /// Ends the check of a device and gives its room, which is still open.
    pub fn end(&self, session: Uuid) -> Option<String> {
        self.checks().remove(&session).map(|check| check.room)
    }

    /// Ends this check, unless a newer one of the device has taken its place.
    fn give_up(&self, session: Uuid, room: &str) {
        let mut checks = self.checks();
        if checks.get(&session).is_some_and(|check| check.room == room) {
            checks.remove(&session);
        }
    }

    pub fn is_running(&self, session: Uuid) -> bool {
        self.checks().contains_key(&session)
    }
}

#[derive(Serialize)]
pub struct Started {
    url: String,
    room: String,
    /// May only send a microphone.
    send_token: String,
    /// May only receive. The media server sends nobody their own sound.
    hear_token: String,
    /// How long the check can go on.
    seconds: u64,
}

pub async fn start(State(app): State<App>, caller: Caller) -> Result<Json<Started>> {
    let (Some(config), Some(media)) = (&app.config.calls, &app.media) else {
        return Err(Error::Unavailable("Calls are not set up on this server."));
    };
    app.limits.sound_check(caller.user_id)?;
    let device = (caller.user_id, caller.session_id);
    let room = app.sound_checks.start(device.1)?;
    let opened = async {
        // From now on `calls::find_fixes` keeps it closed.
        calls::close_microphone(media, device).await?;
        media.make_room(&room, 2).await
    };
    if let Err(error) = opened.await {
        app.sound_checks.give_up(device.1, &room);
        tracing::warn!(?error, "could not open a room for a sound check");
        return Err(Error::Unavailable("The media server does not answer. Try again."));
    }
    Ok(Json(Started {
        url: config.public_url.clone(),
        send_token: calls::check_token(config, &room, device, true)?,
        hear_token: calls::check_token(config, &room, device, false)?,
        room,
        seconds: LONGEST.as_secs(),
    }))
}

pub async fn stop(State(app): State<App>, caller: Caller) -> StatusCode {
    if let Some(room) = app.sound_checks.end(caller.session_id)
        && let Some(media) = &app.media
        && let Err(error) = media.delete_room(&room).await
    {
        // The next look around does it.
        tracing::debug!(?error, "could not close the room of a sound check");
    }
    StatusCode::NO_CONTENT
}

/// Closes the rooms in `open` that have no check. Runs every second, so it also closes what an
/// earlier run of this server left behind, and what an old token opened again.
pub async fn tidy(app: &App, media: &Media, open: &[String]) -> Result<()> {
    let sessions: Vec<Uuid> = app.sound_checks.checks().keys().copied().collect();
    if !sessions.is_empty() {
        let mut db = app.db.acquire().await?;
        let signed_in = signed_in(&mut db, &sessions).await?;
        for gone in sessions.iter().filter(|session| !signed_in.contains(session)) {
            app.sound_checks.end(*gone);
        }
    }
    let running: HashSet<String> =
        app.sound_checks.checks().values().map(|check| check.room.clone()).collect();
    for room in open.iter().filter(|room| !running.contains(*room)) {
        media.delete_room(room).await?;
    }
    Ok(())
}

async fn signed_in(db: &mut PgConnection, sessions: &[Uuid]) -> Result<HashSet<Uuid>> {
    let found: Vec<Uuid> =
        sqlx::query_scalar("SELECT id FROM sessions WHERE id = ANY($1) AND expires_at > now()")
            .bind(sessions)
            .fetch_all(db)
            .await?;
    Ok(found.into_iter().collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_check_ends_by_itself() {
        let running = Running::default();
        let device = Uuid::new_v4();
        running.start(device).unwrap();
        assert!(running.is_running(device));
        running.0.lock().unwrap().get_mut(&device).unwrap().started -= LONGEST;
        assert!(!running.is_running(device));
        assert_eq!(running.end(device), None);
    }

    #[test]
    fn only_a_few_run_at_once_and_a_device_can_begin_again() {
        let running = Running::default();
        let devices: Vec<Uuid> = (0..AT_ONCE).map(|_| Uuid::new_v4()).collect();
        let rooms: HashSet<_> = devices.iter().map(|d| running.start(*d).unwrap()).collect();
        assert_eq!(rooms.len(), AT_ONCE);
        assert!(matches!(running.start(Uuid::new_v4()), Err(Error::Unavailable(_))));
        assert!(!rooms.contains(&running.start(devices[0]).unwrap()));
    }

    #[test]
    fn a_check_that_failed_leaves_a_newer_one_alone() {
        let running = Running::default();
        let device = Uuid::new_v4();
        let old = running.start(device).unwrap();
        let new = running.start(device).unwrap();
        running.give_up(device, &old);
        assert_eq!(running.end(device), Some(new));
    }
}
