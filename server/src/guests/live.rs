//! The live connection of a guest. It is not the one that members have, and shares nothing
//! with it but how a connection is opened and closed. Each thing that it passes on is named
//! here, so a new kind of event stays with the members until someone opens it for guests.

use std::{
    collections::{BTreeMap, BTreeSet},
    sync::Arc,
    time::Duration,
};

use axum::{
    extract::{
        WebSocketUpgrade,
        ws::{Message as Frame, WebSocket, rejection::WebSocketUpgradeRejection},
    },
    response::Response,
};
use futures_util::{StreamExt, stream::SplitSink};
use serde::Serialize;
use sqlx::PgConnection;
use time::OffsetDateTime;
use tokio::{
    sync::broadcast::error::RecvError,
    time::{self as clock, MissedTickBehavior},
};
use uuid::Uuid;

use super::{GuestCaller, State};
use crate::{
    App,
    error::{Error, Result},
    events::Wake,
    keys,
    live::{
        self, End, LEFT, MESSAGE_BYTES, PING_EVERY, RESTARTING, SILENCE_LIMIT, SILENT, TRY_AGAIN,
    },
    permissions::Permissions,
    presence::{InCall, Present},
    talking, voice_state,
};

/// Closes the connection, besides the codes that members get too.
const PASS_ENDED: (u16, &str) = (4003, "the guest pass has ended");

/// Everything that a guest is told, besides the messages for keys.
#[derive(Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
enum ToApp {
    /// The first message.
    Ready {
        channel_id: Uuid,
        user_id: Uuid,
        session_id: Uuid,
        /// When the pass ends at the latest.
        #[serde(with = "time::serde::rfc3339")]
        expires_at: OffsetDateTime,
    },
    /// Everyone in the call, replacing what was sent before.
    People {
        /// Whether this guest may speak now.
        may_speak: bool,
        people: BTreeMap<Uuid, Person>,
    },
    /// Everyone who talks in the call, replacing what was sent before.
    Talking { people: BTreeSet<Uuid> },
}

/// Someone in the call, as a guest sees them.
#[derive(PartialEq, Serialize)]
struct Person {
    display_name: String,
    picture: Option<Uuid>,
    is_guest: bool,
    /// Who brought them, if that person is in the call too.
    #[serde(skip_serializing_if = "Option::is_none")]
    guest_of: Option<Uuid>,
    muted: bool,
    self_muted: bool,
    deafened: bool,
    voice_effect: bool,
    sharing_screen: bool,
    has_camera_on: bool,
    being_removed: bool,
    priority: bool,
    recording: bool,
    watch_groups: BTreeSet<Uuid>,
    /// Left out when there is none, as for members.
    #[serde(skip_serializing_if = "BTreeSet::is_empty")]
    terminals: BTreeSet<Uuid>,
}

impl Person {
    /// Names each part, so that a new one is not passed on by itself.
    fn new(display_name: String, picture: Option<Uuid>, signs: &InCall) -> Self {
        Self {
            display_name,
            picture,
            is_guest: false,
            guest_of: None,
            muted: signs.muted,
            self_muted: signs.self_muted,
            deafened: signs.deafened,
            voice_effect: signs.voice_effect,
            sharing_screen: signs.sharing_screen,
            has_camera_on: signs.has_camera_on,
            being_removed: signs.being_removed,
            priority: signs.priority,
            recording: signs.recording,
            watch_groups: signs.watch_groups.clone(),
            terminals: signs.terminals.clone(),
        }
    }
}

/// What is known about the server of a channel with someone in its call.
fn present_around(app: &App, channel_id: Uuid) -> Option<Arc<Present>> {
    let everywhere = app.presence.borrow();
    everywhere.values().find(|present| present.call(channel_id).is_some()).cloned()
}

/// Everyone in the call that this guest is in. Nobody if they are not in it.
pub fn people_with(app: &App, guest: &GuestCaller) -> Vec<Uuid> {
    let present = present_around(app, guest.channel_id);
    let people = present.as_ref().and_then(|present| present.call(guest.channel_id));
    match people {
        Some(people) if people.contains_key(&guest.id) => people.keys().copied().collect(),
        _ => Vec::new(),
    }
}

pub async fn connect(
    app: State,
    guest: GuestCaller,
    upgrade: Result<WebSocketUpgrade, WebSocketUpgradeRejection>,
) -> Result<Response> {
    let app = app.0;
    let slot = app.guests.connections.open(guest.id)?;
    live::accept(upgrade, slot, MESSAGE_BYTES, move |socket| run(app, guest, socket))
}

async fn run(app: App, guest: GuestCaller, socket: WebSocket) {
    let opened = clock::Instant::now();
    let mut wakes = app.wakes.subscribe();
    let mut presence = app.presence.subscribe();
    let mut talkers = app.talkers.subscribe();
    let (sink, mut incoming) = socket.split();
    let (id, session) = (guest.id, guest.session_id);
    let connection = Uuid::new_v4();
    let (mut line, mut calls) = app.keys.connect_guest(id, session);
    let mut feed = Feed { app: app.clone(), guest, sink, people: None, talkers: BTreeSet::new() };
    let work = async {
        feed.start().await?;
        let mut looks = clock::interval(Duration::from_secs(1));
        looks.set_missed_tick_behavior(MissedTickBehavior::Delay);
        let mut ping = clock::interval(PING_EVERY);
        let mut heard = clock::Instant::now();
        loop {
            tokio::select! {
                // Only for this one. What happens in the server is not for guests.
                wake = wakes.recv() => if let Ok(Wake::Stopping) | Err(RecvError::Closed) = wake {
                    return Err(End::Close(RESTARTING));
                },
                _ = looks.tick() => feed.look().await?,
                Ok(()) = presence.changed() => feed.show_people().await?,
                Ok(()) = talkers.changed() => feed.show_talkers().await?,
                frame = incoming.next() => match frame {
                    Some(Ok(Frame::Close(_)) | Err(_)) | None => return Err(LEFT),
                    Some(Ok(frame)) => {
                        heard = clock::Instant::now();
                        if let Frame::Text(text) = frame
                            && !talking::receive(&app, session, &text)
                            && !voice_state::receive(&app, (id, session), connection, &text)
                        {
                            keys::receive_from_guest(&app, &mut line, &text).await;
                        }
                    }
                },
                message = calls.recv() => match message {
                    Some(text) => {
                        live::send_frame(&mut feed.sink, Frame::Text(text.into())).await?;
                    }
                    // Too slow for the call.
                    None => return Err(End::Close(TRY_AGAIN)),
                },
                _ = ping.tick() => {
                    if heard.elapsed() > SILENCE_LIMIT {
                        return Err(SILENT);
                    }
                    // Someone may have a new name or picture.
                    feed.show_people().await?;
                    live::send_frame(&mut feed.sink, Frame::Ping(Default::default())).await?;
                }
            }
        }
    };
    let ended: Result<(), End> = work.await;
    app.talking.forget(session);
    app.voice_states.forget(session, connection);
    keys::disconnect(&app, line).await;
    if let Err(end) = &ended {
        end.log("guest", opened);
    }
    if let Err(End::Close(reason)) = ended {
        live::close(&mut feed.sink, reason).await;
    }
}

/// What the pass of this guest allows now in its channel.
pub async fn require_pass(app: &App, guest: &GuestCaller) -> Result<Permissions, End> {
    let mut db = app.db.acquire().await?;
    let rights = super::rights(app, &mut db, &[guest.session_id]).await?;
    let rights = rights.get(&(guest.id, guest.session_id)).ok_or(End::Close(PASS_ENDED))?;
    Ok(rights.in_channel(guest.channel_id))
}

struct Feed {
    app: App,
    guest: GuestCaller,
    sink: SplitSink<WebSocket, Frame>,
    /// What the app was last told.
    people: Option<(bool, BTreeMap<Uuid, Person>)>,
    talkers: BTreeSet<Uuid>,
}

impl Feed {
    async fn send(&mut self, message: &ToApp) -> Result<(), End> {
        let text = serde_json::to_string(message).map_err(|e| Error::Internal(e.to_string()))?;
        live::send_frame(&mut self.sink, Frame::Text(text.into())).await
    }

    async fn start(&mut self) -> Result<(), End> {
        let expires_at: Option<OffsetDateTime> = sqlx::query_scalar(
            "SELECT p.expires_at FROM guests g JOIN guest_passes p ON p.id = g.pass_id
             WHERE g.id = $1",
        )
        .bind(self.guest.id)
        .fetch_optional(&self.app.db)
        .await?;
        let expires_at = expires_at.ok_or(End::Close(PASS_ENDED))?;
        let GuestCaller { id: user_id, session_id, channel_id, .. } = self.guest;
        self.send(&ToApp::Ready { channel_id, user_id, session_id, expires_at }).await?;
        self.show_people().await?;
        self.show_talkers().await
    }

    /// Ends the connection when the pass is over.
    async fn look(&mut self) -> Result<(), End> {
        let permissions = require_pass(&self.app, &self.guest).await?;
        if permissions != self.guest.permissions {
            self.guest.permissions = permissions;
            self.show_people().await?;
        }
        Ok(())
    }

    async fn show_people(&mut self) -> Result<(), End> {
        let may_speak = self.guest.permissions.contains(Permissions::SPEAK);
        let mut people = BTreeMap::new();
        if let Some(present) = present_around(&self.app, self.guest.channel_id) {
            let mut db = self.app.db.acquire().await?;
            people = find_people(&mut db, &present, &self.guest).await?;
        }
        let now = (may_speak, people);
        if self.people.as_ref() == Some(&now) {
            return Ok(());
        }
        let (may_speak, people) = now;
        let message = ToApp::People { may_speak, people };
        self.send(&message).await?;
        if let ToApp::People { may_speak, people } = message {
            self.people = Some((may_speak, people));
        }
        Ok(())
    }

    async fn show_talkers(&mut self) -> Result<(), End> {
        let channel_id = self.guest.channel_id;
        let talkers = {
            let everywhere = self.app.talkers.borrow();
            everywhere.values().find_map(|channels| channels.get(&channel_id).cloned())
        };
        let mut talkers = talkers.unwrap_or_default();
        if people_with(&self.app, &self.guest).is_empty() {
            talkers.clear();
        }
        if talkers != self.talkers {
            self.talkers.clone_from(&talkers);
            self.send(&ToApp::Talking { people: talkers }).await?;
        }
        Ok(())
    }
}

/// Everyone in the guest's call, with what the guest may know about them. Nobody before the
/// guest is in it.
async fn find_people(
    db: &mut PgConnection,
    present: &Present,
    guest: &GuestCaller,
) -> Result<BTreeMap<Uuid, Person>> {
    let call = present.call(guest.channel_id).filter(|call| call.contains_key(&guest.id));
    let Some(call) = call else { return Ok(BTreeMap::new()) };
    let members: Vec<(Uuid, String, Option<Uuid>)> = sqlx::query_as(
        "SELECT u.id, u.display_name, p.id FROM users u LEFT JOIN pictures p ON p.user_id = u.id
         WHERE u.id = ANY($1)",
    )
    .bind(call.keys().copied().collect::<Vec<_>>())
    .fetch_all(db)
    .await?;
    let mut people = BTreeMap::new();
    for (id, display_name, picture_id) in members {
        if let Some(signs) = call.get(&id) {
            people.insert(id, Person::new(display_name, picture_id, signs));
        }
    }
    for (id, shown) in present.guests_in(guest.channel_id).into_iter().flatten() {
        if let Some(signs) = call.get(id) {
            let mut person = Person::new(shown.name.clone(), None, signs);
            person.is_guest = true;
            // Someone outside the call is none of the guest's business.
            person.guest_of = shown.guest_of.filter(|maker| call.contains_key(maker));
            people.insert(*id, person);
        }
    }
    Ok(people)
}
