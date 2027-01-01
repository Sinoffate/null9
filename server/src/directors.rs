//! Who directs the streams of a voice channel: one person in the call picks which stream is
//! large for everyone who chose to follow. This server only passes on the choice. Each
//! follower's app still asks to watch by itself, and the server doesn't learn who follows.
//! Nothing is stored or logged, so a restart ends it.

use std::{
    collections::{BTreeMap, HashMap, HashSet},
    sync::{Arc, Mutex, MutexGuard},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize, Serializer};
use tokio::{
    sync::watch::{Receiver, Sender},
    time::{self, MissedTickBehavior},
};
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    error::{Error, Result},
    extract::{Json, Path},
    permissions::Permissions,
};

type State = axum::extract::State<App>;

const LOOK_EVERY: Duration = Duration::from_secs(1);

/// What is directed in the voice channels of one server.
pub type Directed = BTreeMap<Uuid, Shown>;
/// Every server where something is.
pub type Everywhere = HashMap<Uuid, Arc<Directed>>;

/// What everyone who sees the channel is told.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct Shown {
    /// Nobody, once they left. Their last choice stays until the stream ends.
    #[serde(flatten)]
    director: Option<Director>,
    /// The stream to show large.
    #[serde(skip_serializing_if = "Option::is_none")]
    large: Option<Uuid>,
    /// The one that is likely to follow, so that apps can open it before.
    #[serde(skip_serializing_if = "Option::is_none")]
    next: Option<Uuid>,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
struct Director {
    #[serde(rename = "director")]
    user_id: Uuid,
    /// Not sent as a time of day, because the clock of a device can be wrong.
    #[serde(rename = "directing_for_seconds", serialize_with = "seconds_since")]
    since: Instant,
}

fn seconds_since<S: Serializer>(since: &Instant, to: S) -> std::result::Result<S::Ok, S::Error> {
    to.serialize_u64(since.elapsed().as_secs())
}

impl Shown {
    fn is_directed_by(&self, user_id: Uuid) -> bool {
        self.director.is_some_and(|director| director.user_id == user_id)
    }

    /// Nobody switches to the next stream any more.
    fn end(&mut self) {
        self.director = None;
        self.next = None;
    }
}

/// By channel, with its server.
type Places = HashMap<Uuid, (Uuid, Shown)>;

#[derive(Default)]
pub struct Directors {
    places: Mutex<Places>,
    shown: Sender<Arc<Everywhere>>,
}

impl Directors {
    pub fn subscribe(&self) -> Receiver<Arc<Everywhere>> {
        self.shown.subscribe()
    }

    /// How it stands now.
    pub fn now(&self) -> Arc<Everywhere> {
        Arc::clone(&self.shown.borrow())
    }

    fn lock(&self) -> MutexGuard<'_, Places> {
        self.places.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Changes something, and tells everyone if that made a difference.
    fn change<T>(&self, change: impl FnOnce(&mut Places) -> T) -> T {
        // Locked until the end, so that apps hear of changes in their order.
        let mut places = self.lock();
        let done = change(&mut places);
        places.retain(|_, (_, shown)| shown.director.is_some() || shown.large.is_some());
        let mut now = HashMap::<Uuid, Directed>::new();
        for (channel_id, (server_id, shown)) in places.iter() {
            now.entry(*server_id).or_default().insert(*channel_id, shown.clone());
        }
        self.shown.send_if_modified(|before| {
            let is_same = |(id, channels): (&Uuid, &Directed)| {
                before.get(id).is_some_and(|before| **before == *channels)
            };
            if now.len() == before.len() && now.iter().all(is_same) {
                return false;
            }
            // The same `Arc` for a server where nothing changed, as in `presence`.
            let next = now.into_iter().map(|(id, channels)| match before.get(&id) {
                Some(same) if **same == channels => (id, Arc::clone(same)),
                _ => (id, Arc::new(channels)),
            });
            *before = Arc::new(next.collect());
            true
        });
        done
    }

    /// Fails if someone else directs, unless this person may take over.
    fn start(
        &self,
        (server_id, channel_id): (Uuid, Uuid),
        user_id: Uuid,
        may_take_over: bool,
        now: Instant,
    ) -> Result<()> {
        self.change(|places| {
            let (_, shown) =
                places.entry(channel_id).or_insert_with(|| (server_id, Shown::default()));
            if shown.is_directed_by(user_id) {
                return Ok(());
            }
            if shown.director.is_some() && !may_take_over {
                return Err(Error::Forbidden("Someone else directs the streams here."));
            }
            shown.director = Some(Director { user_id, since: now });
            Ok(())
        })
    }

    fn choose(&self, channel_id: Uuid, user_id: Uuid, choice: Choice) -> Result<()> {
        self.change(|places| {
            let shown = places.get_mut(&channel_id).map(|(_, shown)| shown);
            let shown = shown
                .filter(|shown| shown.is_directed_by(user_id))
                .ok_or(Error::Conflict("You don't direct the streams here."))?;
            shown.large = choice.large;
            shown.next = choice.next.filter(|next| choice.large != Some(*next));
            Ok(())
        })
    }

    /// Does nothing if they don't direct there.
    fn stop(&self, channel_id: Uuid, user_id: Uuid) {
        self.change(|places| {
            if let Some((_, shown)) = places.get_mut(&channel_id)
                && shown.is_directed_by(user_id)
            {
                shown.end();
            }
        });
    }

    /// Ends it for someone who left this call. Call this at each change, so that it is over for
    /// someone who leaves and comes straight back.
    pub fn keep_only(&self, channel_id: Uuid, people: &HashSet<Uuid>) {
        let director = self.lock().get(&channel_id).and_then(|(_, shown)| shown.director);
        if let Some(Director { user_id, .. }) = director
            && !people.contains(&user_id)
        {
            self.stop(channel_id, user_id);
        }
    }

    /// Takes out what has ended of these streams. `None` if the channel is gone.
    fn keep_running(&self, channel_id: Uuid, looked_at: &[Uuid], running: Option<&[Uuid]>) {
        self.change(|places| {
            let Some(running) = running else {
                places.remove(&channel_id);
                return;
            };
            let Some((_, shown)) = places.get_mut(&channel_id) else { return };
            // One that was chosen since is not known here.
            let goes_on = |id: &Uuid| running.contains(id) || !looked_at.contains(id);
            shown.large = shown.large.filter(goes_on);
            shown.next = shown.next.filter(goes_on);
        });
    }
}

/// Without the channels that this person cannot see.
pub fn seen_by(channels: &Directed, access: &Access) -> Directed {
    let seen = channels.iter().filter(|(id, _)| access.can_view(**id));
    seen.map(|(id, shown)| (*id, shown.clone())).collect()
}

fn may_take_over(access: &Access, channel_id: Uuid) -> bool {
    access.channel(channel_id).contains(Permissions::TAKE_OUT_MEMBERS)
}

fn may_direct(access: &Access, channel_id: Uuid) -> bool {
    access.channel(channel_id).contains(Permissions::START_STREAMS)
        || may_take_over(access, channel_id)
}

/// Checks that the caller may direct here and that this device is in the call.
async fn enter(app: &App, caller: &Caller, channel_id: Uuid) -> Result<Access> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    drop(db);
    if !may_direct(&access, channel_id) {
        return Err(Error::Forbidden("You may not direct the streams in that channel."));
    }
    if !app.keys.is_in_call((caller.user_id, caller.session_id), channel_id) {
        return Err(Error::Conflict("This device is not in that channel's call."));
    }
    app.limits.directing(caller.user_id)?;
    Ok(access)
}

/// Also takes over from someone else, for whoever may take people out of the call.
pub async fn start(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<StatusCode> {
    let access = enter(&app, &caller, channel_id).await?;
    let place = (access.server_id, channel_id);
    let may_take_over = may_take_over(&access, channel_id);
    app.directors.start(place, caller.user_id, may_take_over, Instant::now())?;
    // They may have left since the look above, and then nothing else would end this.
    app.directors.keep_only(channel_id, &app.keys.people_in(channel_id));
    Ok(StatusCode::NO_CONTENT)
}

/// From any of the person's devices, because everyone sees one person.
pub async fn stop(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> StatusCode {
    app.directors.stop(channel_id, caller.user_id);
    StatusCode::NO_CONTENT
}

/// Both at once. What is left out is no stream.
#[derive(Deserialize)]
pub struct Choice {
    large: Option<Uuid>,
    next: Option<Uuid>,
}

pub async fn choose(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(choice): Json<Choice>,
) -> Result<StatusCode> {
    enter(&app, &caller, channel_id).await?;
    let running = app.keys.running_streams();
    for wanted in [choice.large, choice.next].into_iter().flatten() {
        if !running.iter().any(|(channel, stream, ..)| (*channel, *stream) == (channel_id, wanted))
        {
            return Err(Error::Conflict("That stream is not running in that channel."));
        }
    }
    app.directors.choose(channel_id, caller.user_id, choice)?;
    Ok(StatusCode::NO_CONTENT)
}

/// Ends what may not go on, for ever: streams that are over, deleted channels, and directors
/// who lost the permission. Those have to start again if they get it back.
pub async fn watch(app: App) {
    let mut ticks = time::interval(LOOK_EVERY);
    ticks.set_missed_tick_behavior(MissedTickBehavior::Delay);
    loop {
        ticks.tick().await;
        if let Err(error) = tidy(&app).await {
            tracing::warn!(?error, "could not check who directs streams");
        }
    }
}

async fn tidy(app: &App) -> Result<()> {
    let places = app.directors.lock().clone();
    if places.is_empty() {
        return Ok(());
    }
    let mut db = app.db.acquire().await?;
    for (channel_id, (server_id, shown)) in places {
        let chosen: Vec<Uuid> = [shown.large, shown.next].into_iter().flatten().collect();
        let (is_there, running): (bool, Vec<Uuid>) = sqlx::query_as(
            "SELECT EXISTS (SELECT FROM channels WHERE id = $1),
                 ARRAY(SELECT message_id FROM streams
                       WHERE channel_id = $1 AND message_id = ANY($2) AND ended_at IS NULL)",
        )
        .bind(channel_id)
        .bind(&chosen)
        .fetch_one(&mut *db)
        .await?;
        app.directors.keep_running(channel_id, &chosen, is_there.then_some(&running));
        if let Some(Director { user_id, .. }) = shown.director {
            let access = Access::find(&mut db, server_id, user_id).await?;
            if !access.is_some_and(|access| may_direct(&access, channel_id)) {
                app.directors.stop(channel_id, user_id);
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_choice_made_during_a_look_is_kept() {
        let directors = Directors::default();
        let [server, here, ann, old, new] = [(); 5].map(|()| Uuid::new_v4());
        let choice = |large| Choice { large: Some(large), next: None };
        directors.start((server, here), ann, false, Instant::now()).unwrap();
        directors.choose(here, ann, choice(old)).unwrap();
        // The look found that the old one has ended, and by then she had switched.
        directors.choose(here, ann, choice(new)).unwrap();
        directors.keep_running(here, &[old], Some(&[]));
        assert_eq!(directors.now()[&server][&here].large, Some(new));
        directors.keep_running(here, &[new], Some(&[]));
        assert_eq!(directors.now()[&server][&here].large, None);
        directors.keep_running(here, &[], None);
        assert!(directors.now().is_empty());
    }

    #[test]
    fn only_what_changed_is_told() {
        let directors = Directors::default();
        let [server, other, here, there, ann, bob] = [(); 6].map(|()| Uuid::new_v4());
        let mut news = directors.subscribe();
        directors.start((server, here), ann, false, Instant::now()).unwrap();
        assert!(news.has_changed().unwrap());
        let before = Arc::clone(&news.borrow_and_update());
        directors.start((server, here), ann, false, Instant::now()).unwrap();
        directors.stop(here, bob);
        directors.keep_only(here, &[ann].into());
        assert!(!news.has_changed().unwrap());
        directors.start((other, there), bob, false, Instant::now()).unwrap();
        assert!(Arc::ptr_eq(&before[&server], &news.borrow_and_update()[&server]));
    }
}
