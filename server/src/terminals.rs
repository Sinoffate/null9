//! Passes the sealed messages of a shared terminal on to those who watch it, as described in
//! `docs/shared-terminal.md`. This server can't read them. It keeps none and logs none, not
//! even in an error. They have connections of their own, so that a program that prints a lot
//! never holds up the keys of a call.

use std::time::Duration;

use axum::{
    body::Bytes,
    extract::{
        WebSocketUpgrade,
        ws::{Message as Frame, WebSocket, rejection::WebSocketUpgradeRejection},
    },
    response::Response,
};
use futures_util::{
    StreamExt,
    stream::{SplitSink, SplitStream},
};
use tokio::{
    sync::{broadcast::error::RecvError, mpsc},
    time,
};
use uuid::Uuid;

use crate::{
    App,
    auth::Caller,
    error::{Error, Result},
    events::Wake,
    extract::Path,
    guests::{self, GuestCaller},
    keys::{Part, sealed_epoch},
    live::{self, End, LEFT, PING_EVERY, RESTARTING, SILENCE_LIMIT, SILENT, Wire},
};

/// What a message shows is at most 60 KB. Sealing adds a signature and a few hundred bytes.
const LARGEST_MESSAGE: usize = 61 * 1024;
/// How soon to look again whether someone who sent too much may go on.
const LOOK_AGAIN: Duration = Duration::from_millis(50);

/// `/live` tells the app why.
const OVER: (u16, &str) = (1000, "no part in this terminal any more");
const NOT_ALLOWED: (u16, &str) = (4004, "not a message that this device may send");

pub async fn connect(
    app: axum::extract::State<App>,
    caller: Caller,
    Path(group_id): Path<Uuid>,
    upgrade: Result<WebSocketUpgrade, WebSocketUpgradeRejection>,
) -> Result<Response> {
    let app = app.0;
    // Counted apart: this does not make anyone online.
    let slot = app.terminals.open(caller.user_id)?;
    let device = (caller.user_id, caller.session_id);
    let (part, messages) = app.keys.open_terminal(device, group_id).ok_or(Error::NotFound)?;
    live::accept(upgrade, slot, LARGEST_MESSAGE, move |socket| {
        let (sink, incoming) = socket.split();
        let to = Way::Member(Wire { db: app.db.clone(), caller, sink });
        run(app, device, group_id, part, messages, to, incoming)
    })
}

/// The same for a guest in the call, who can only watch. The server gives them no seat
/// anywhere else.
pub async fn connect_guest(
    app: axum::extract::State<App>,
    guest: GuestCaller,
    Path(group_id): Path<Uuid>,
    upgrade: Result<WebSocketUpgrade, WebSocketUpgradeRejection>,
) -> Result<Response> {
    let app = app.0;
    let slot = app.terminals.open(guest.id)?;
    let device = (guest.id, guest.session_id);
    let (part, messages) = app.keys.open_terminal(device, group_id).ok_or(Error::NotFound)?;
    live::accept(upgrade, slot, LARGEST_MESSAGE, move |socket| {
        let (sink, incoming) = socket.split();
        let to = Way::Guest { app: app.clone(), guest, sink };
        run(app, device, group_id, part, messages, to, incoming)
    })
}

/// The server's end of the connection, and who is at the other one.
enum Way {
    Member(Wire),
    Guest { app: App, guest: GuestCaller, sink: SplitSink<WebSocket, Frame> },
}

impl Way {
    fn sink(&mut self) -> &mut SplitSink<WebSocket, Frame> {
        match self {
            Self::Member(wire) => &mut wire.sink,
            Self::Guest { sink, .. } => sink,
        }
    }

    /// Whether they are still signed in, or their pass still lasts.
    async fn require_session(&self) -> Result<(), End> {
        match self {
            Self::Member(wire) => wire.require_session().await.map(|_| ()),
            Self::Guest { app, guest, .. } => {
                guests::live::require_pass(app, guest).await.map(|_| ())
            }
        }
    }
}

async fn run(
    app: App,
    device: (Uuid, Uuid),
    group_id: Uuid,
    part: Part,
    mut messages: mpsc::Receiver<Bytes>,
    mut to: Way,
    mut incoming: SplitStream<WebSocket>,
) {
    let opened = time::Instant::now();
    let mut wakes = app.wakes.subscribe();
    let work = async {
        let mut ping = time::interval(PING_EVERY);
        let mut heard = time::Instant::now();
        // Sent faster than allowed. Until it may go on, nothing more is read, so the
        // sharer's connection fills up.
        let mut held: Option<(u64, Bytes)> = None;
        loop {
            if let Some((epoch, message)) = &held
                && app.limits.terminal(device.1, message.len()).is_ok()
            {
                app.keys.pass_on(device, group_id, *epoch, message);
                held = None;
            }
            tokio::select! {
                message = messages.recv() => match message {
                    Some(message) => live::send_frame(to.sink(), Frame::Binary(message)).await?,
                    None => return Err(End::Close(OVER)),
                },
                wake = wakes.recv() => {
                    if let Ok(Wake::Stopping) | Err(RecvError::Closed) = wake {
                        return Err(End::Close(RESTARTING));
                    }
                }
                frame = incoming.next(), if held.is_none() => {
                    heard = time::Instant::now();
                    match frame {
                        Some(Ok(Frame::Close(_)) | Err(_)) | None => return Err(LEFT),
                        Some(Ok(Frame::Ping(_) | Frame::Pong(_))) => {}
                        Some(Ok(Frame::Binary(message))) if part == Part::Sharer => {
                            let epoch = sealed_epoch(group_id, &message, LARGEST_MESSAGE)
                                .map_err(|_| End::Close(NOT_ALLOWED))?;
                            held = Some((epoch, message));
                        }
                        // There is no way back from a viewer to the terminal.
                        Some(Ok(_)) => return Err(End::Close(NOT_ALLOWED)),
                    }
                }
                () = time::sleep(LOOK_AGAIN), if held.is_some() => {}
                _ = ping.tick() => {
                    if heard.elapsed() > SILENCE_LIMIT {
                        return Err(SILENT);
                    }
                    to.require_session().await?;
                    live::send_frame(to.sink(), Frame::Ping(Default::default())).await?;
                }
            }
        }
    };
    let ended: Result<(), End> = work.await;
    if let Err(end) = &ended {
        end.log("terminal", opened);
    }
    if let Err(End::Close(reason)) = ended {
        live::close(to.sink(), reason).await;
    }
}
