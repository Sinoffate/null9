//! Voice channels that go away by themselves. Whoever has `make_temporary_channels` in a
//! group can make one there. It always follows its group, so making one never gives anyone
//! more than they had.

use std::{
    collections::{HashMap, HashSet},
    sync::{Mutex, MutexGuard},
    time::{Duration, Instant},
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    calls::Seen,
    channels,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path, present},
    log::Entry,
    overrides::Place,
    permissions::Permissions,
    role_limits::Limit,
    text,
};

type State = axum::extract::State<App>;

pub const PER_SERVER: i64 = 50;
const MOST_PEOPLE: i32 = 100;

/// How long one stays while nobody is in it. Also the time to join a new one.
pub const EMPTY_FOR: Duration = Duration::from_secs(5 * 60);

const FULL: Error = Error::Conflict("That channel is full.");

/// What an app shows about one.
#[derive(Clone, Serialize, sqlx::FromRow)]
pub struct Temporary {
    /// Empty once that person has deleted their account.
    made_by: Option<Uuid>,
    /// How many people fit. Empty means no limit.
    max_people: Option<i32>,
}

#[derive(Deserialize)]
pub struct Create {
    max_people: Option<i32>,
}

#[derive(Deserialize)]
pub struct Update {
    name: Option<String>,
    /// Left out: no change. Null: no limit.
    #[serde(default, deserialize_with = "present")]
    max_people: Option<Option<i32>>,
}

fn check_people(max_people: Option<i32>) -> Result<()> {
    if max_people.is_some_and(|most| !(1..=MOST_PEOPLE).contains(&most)) {
        return invalid(format!("max_people must be from 1 to {MOST_PEOPLE}."));
    }
    Ok(())
}

impl Create {
    /// Checks everything but the permission. Lock the server first.
    pub async fn check(&self, app: &App, db: &mut PgConnection, access: &Access) -> Result<()> {
        check_people(self.max_people)?;
        if app.media.is_none() {
            // Nobody could join it, and nothing would ever delete it.
            return Err(Error::Unavailable("Calls are not set up on this server."));
        }
        let (count, own): (i64, i64) = sqlx::query_as(
            "SELECT count(*), count(*) FILTER (WHERE t.made_by = $2)
             FROM temporary_channels t JOIN channels c ON c.id = t.channel_id
             WHERE c.server_id = $1",
        )
        .bind(access.server_id)
        .bind(access.user_id)
        .fetch_one(db)
        .await?;
        if count >= PER_SERVER {
            return Err(Error::Conflict("This server has too many temporary channels."));
        }
        let refusal = "You already have as many temporary channels as your roles allow.";
        access.limits.require(Limit::TemporaryChannels, own + 1, refusal)
    }

    pub async fn save(
        &self,
        db: &mut PgConnection,
        channel_id: Uuid,
        made_by: Uuid,
    ) -> Result<Temporary> {
        let temporary = sqlx::query_as(
            "INSERT INTO temporary_channels (channel_id, made_by, max_people)
             VALUES ($1, $2, $3) RETURNING made_by, max_people",
        )
        .bind(channel_id)
        .bind(made_by)
        .bind(self.max_people)
        .fetch_one(db)
        .await?;
        Ok(temporary)
    }
}

pub async fn find(db: &mut PgConnection, channel_id: Uuid) -> Result<Option<Temporary>> {
    let found =
        sqlx::query_as("SELECT made_by, max_people FROM temporary_channels WHERE channel_id = $1")
            .bind(channel_id)
            .fetch_optional(db)
            .await?;
    Ok(found)
}

/// Those among these channels, by id.
pub async fn among(db: &mut PgConnection, channels: &[Uuid]) -> Result<HashMap<Uuid, Temporary>> {
    #[derive(sqlx::FromRow)]
    struct Row {
        channel_id: Uuid,
        #[sqlx(flatten)]
        temporary: Temporary,
    }
    let rows: Vec<Row> = sqlx::query_as(
        "SELECT channel_id, made_by, max_people FROM temporary_channels
         WHERE channel_id = ANY($1)",
    )
    .bind(channels)
    .fetch_all(db)
    .await?;
    Ok(rows.into_iter().map(|row| (row.channel_id, row.temporary)).collect())
}

/// Refuses anything that would give a temporary channel permissions of its own.
pub async fn keep_following(db: &mut PgConnection, channel_id: Uuid) -> Result<()> {
    if find(db, channel_id).await?.is_some() {
        return Err(Error::Conflict("A temporary channel always follows its group."));
    }
    Ok(())
}

/// For the person who made it, while they still may make them, and for whoever manages it.
pub async fn update(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Update>,
) -> Result<StatusCode> {
    // Every app in the server loads its channels again after this.
    app.limits.temporary_channel(caller.user_id)?;
    let name = body.name.map(|n| text::name("The channel name", &n, 60)).transpose()?;
    check_people(body.max_people.flatten())?;
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    let Some(old) = find(&mut tx, channel_id).await? else {
        return Err(Error::Conflict("That is not a temporary channel."));
    };
    let made_it = old.made_by == Some(caller.user_id);
    let may = access.channel(channel_id);
    if !(made_it && may.contains(Permissions::MAKE_TEMPORARY_CHANNELS)) {
        access.require_in(channel_id, Permissions::MANAGE_CHANNELS)?;
    }
    let old_name = channels::name(&mut tx, channel_id).await?;
    let name = name.unwrap_or_else(|| old_name.clone());
    let max_people = body.max_people.unwrap_or(old.max_people);
    sqlx::query("UPDATE channels SET name = $2 WHERE id = $1")
        .bind(channel_id)
        .bind(&name)
        .execute(&mut *tx)
        .await?;
    sqlx::query("UPDATE temporary_channels SET max_people = $2 WHERE channel_id = $1")
        .bind(channel_id)
        .bind(max_people)
        .execute(&mut *tx)
        .await?;
    Entry::new("channel_updated")
        .place(Place::Channel(channel_id))
        .change("name", old_name, name)
        .change("max_people", old.max_people, max_people)
        .add_if_changed(&mut tx, &access)
        .await?;
    events::emit(&mut tx, access.server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Who had a place in each call when the media server last told, so that a full channel
/// takes out whoever came last. Someone who is inside stays when the limit goes down.
#[derive(Default)]
pub struct Seats {
    /// Empty until the media server answers. Everyone found then keeps their place.
    inside: Mutex<Option<HashMap<Uuid, HashSet<Uuid>>>>,
}

/// Someone who may be in a call, if there is room.
pub struct Guest {
    pub channel_id: Uuid,
    pub user_id: Uuid,
    pub max_people: Option<i32>,
    pub permissions: Permissions,
    /// Someone inside let them in for this visit.
    pub is_let_in: bool,
}

impl Seats {
    fn lock(&self) -> MutexGuard<'_, Option<HashMap<Uuid, HashSet<Uuid>>>> {
        self.inside.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// The media server did not answer, so people may come and go unseen.
    pub fn forget(&self) {
        *self.lock() = None;
    }

    /// Notes everyone who is in a call now, and returns those who do not fit. A person
    /// counts once, whatever number of devices they use.
    pub fn assign(&self, guests: &[Guest]) -> HashSet<(Uuid, Uuid)> {
        let mut inside = self.lock();
        let had_seat = |guest: &Guest| match &*inside {
            None => true,
            Some(before) => {
                before.get(&guest.channel_id).is_some_and(|p| p.contains(&guest.user_id))
            }
        };
        let (stay, new): (Vec<_>, Vec<_>) = guests.iter().partition(|guest| had_seat(guest));
        let mut now = HashMap::<Uuid, HashSet<Uuid>>::new();
        for guest in stay {
            now.entry(guest.channel_id).or_default().insert(guest.user_id);
        }
        let mut too_many = HashSet::new();
        for guest in new {
            let people = now.entry(guest.channel_id).or_default();
            if fits(people, guest) {
                people.insert(guest.user_id);
            } else {
                too_many.insert((guest.channel_id, guest.user_id));
            }
        }
        *inside = Some(now);
        too_many
    }

    /// Fails when the channel is full. Two people can both pass at the same moment, and
    /// `assign` then takes one of them out.
    pub fn require(&self, guest: &Guest) -> Result<()> {
        let inside = self.lock();
        let people = inside.as_ref().and_then(|inside| inside.get(&guest.channel_id));
        if people.is_none_or(|people| fits(people, guest)) { Ok(()) } else { Err(FULL) }
    }
}

/// Some may get in anyway, to be able to sort out trouble.
fn fits(people: &HashSet<Uuid>, guest: &Guest) -> bool {
    people.contains(&guest.user_id)
        || guest.max_people.is_none_or(|most| people.len() < most as usize)
        || guest.is_let_in
        || guest.permissions.contains(Permissions::JOIN_FULL_CHANNELS)
}

/// Checks that there is room for someone in a voice channel.
pub async fn require_seat(
    app: &App,
    db: &mut PgConnection,
    person: &Access,
    channel_id: Uuid,
) -> Result<()> {
    require_seat_for(app, db, person.user_id, person.channel(channel_id), channel_id).await
}

/// The same for someone who is not a member. A guest takes a seat like anyone.
pub async fn require_seat_for(
    app: &App,
    db: &mut PgConnection,
    user_id: Uuid,
    permissions: Permissions,
    channel_id: Uuid,
) -> Result<()> {
    let Some(temporary) = find(db, channel_id).await? else { return Ok(()) };
    app.seats.require(&Guest {
        channel_id,
        user_id,
        max_people: temporary.max_people,
        permissions,
        is_let_in: app.knocks.is_visitor(channel_id, user_id),
    })
}

/// Keeps the channel while someone who was just let in connects.
pub async fn note_joining(db: &mut PgConnection, channel_id: Uuid) -> Result<()> {
    sqlx::query("UPDATE temporary_channels SET last_joined_at = now() WHERE channel_id = $1")
        .bind(channel_id)
        .execute(db)
        .await?;
    Ok(())
}

/// Deletes those that have been empty for long enough. After a restart of either server
/// the wait begins again, because people may have been in them unseen.
pub async fn delete_empty(app: &App, seen: &Seen, now: Instant) -> Result<()> {
    const UNUSED: &str = "SELECT c.server_id, c.id FROM temporary_channels t
         JOIN channels c ON c.id = t.channel_id
         WHERE t.last_joined_at < now() - make_interval(secs => $1)
             AND ($2::uuid IS NULL OR c.id = $2)";
    let unused: Vec<(Uuid, Uuid)> = sqlx::query_as(UNUSED)
        .bind(EMPTY_FOR.as_secs_f64())
        .bind(None::<Uuid>)
        .fetch_all(&app.db)
        .await?;
    for (server_id, channel_id) in unused {
        if !seen.is_over(now, channel_id, EMPTY_FOR) {
            continue;
        }
        let mut tx = app.db.begin().await?;
        events::lock_server(&mut tx, server_id).await?;
        // Someone may have been let in, or have deleted it, since.
        let still: Option<(Uuid, Uuid)> = sqlx::query_as(UNUSED)
            .bind(EMPTY_FOR.as_secs_f64())
            .bind(channel_id)
            .fetch_optional(&mut *tx)
            .await?;
        if still.is_some() {
            channels::remove(&mut tx, server_id, channel_id, None).await?;
            tx.commit().await?;
        }
    }
    Ok(())
}

#[cfg(test)]
pub mod tests {
    use sqlx::PgPool;

    use super::*;
    use crate::config::{CallConfig, Config};

    /// Its media server never answers.
    pub fn app_with_calls(db: PgPool) -> App {
        let calls = CallConfig {
            public_url: String::new(),
            url: "http://127.0.0.1:9".into(),
            api_key: String::new(),
            api_secret: String::new(),
            signing_key: None,
        };
        let config = Config {
            listen: ([127, 0, 0, 1], 0).into(),
            trusted_proxies: Vec::new(),
            calls: Some(calls),
            files: None,
            max_emoji_bytes: 0,
            max_gif_bytes: 0,
            about: Default::default(),
            setup_code: None,
            two_factor_key: None,
            update_dir: None,
            games_dir: None,
            domain: None,
            guests: true,
            own_login: None,
            machine: crate::health::Machine::real(None, None, None, None),
            spare: None,
            time_zone: "UTC".into(),
        };
        App::new(db, config)
    }

    fn guest(channel_id: Uuid, user: u128, most: i32) -> Guest {
        let user_id = Uuid::from_u128(user);
        let permissions = Permissions::DEFAULT;
        Guest { channel_id, user_id, max_people: Some(most), permissions, is_let_in: false }
    }

    #[test]
    fn whoever_comes_last_has_no_seat() {
        let id = Uuid::nil();
        let seats = Seats::default();
        // This server has just started, so it cannot tell who came last.
        assert!(seats.assign(&[guest(id, 1, 1), guest(id, 2, 1)]).is_empty());
        // The new one is listed first, and those inside stay although they are too many.
        let too_many = seats.assign(&[guest(id, 3, 2), guest(id, 1, 2), guest(id, 2, 2)]);
        assert_eq!(too_many, [(id, Uuid::from_u128(3))].into());
        // Being there without a seat gives none.
        assert_eq!(seats.assign(&[guest(id, 3, 1), guest(id, 1, 1)]).len(), 1);
        assert!(seats.require(&guest(id, 3, 1)).is_err());
        assert!(seats.require(&guest(id, 1, 1)).is_ok(), "a second device");
        let mut moderator = guest(id, 4, 1);
        moderator.permissions = Permissions::JOIN_FULL_CHANNELS;
        assert!(seats.require(&moderator).is_ok());
        assert!(seats.assign(&[guest(id, 1, 1), moderator]).is_empty());
        // Someone who was let in makes room for nobody else.
        let mut visitor = guest(id, 5, 1);
        visitor.is_let_in = true;
        assert!(seats.require(&visitor).is_ok());
        let too_many = seats.assign(&[guest(id, 1, 1), visitor, guest(id, 6, 1)]);
        assert_eq!(too_many, [(id, Uuid::from_u128(6))].into());
        // One that left a seat has to find a free one again.
        assert!(seats.assign(&[guest(id, 1, 1)]).is_empty());
        assert_eq!(seats.assign(&[guest(id, 1, 1), guest(id, 2, 1)]).len(), 1);
    }

    #[sqlx::test]
    async fn only_empty_ones_are_deleted(db: PgPool) {
        let (server, user) = (Uuid::now_v7(), Uuid::now_v7());
        let [permanent, empty, used, joining] = std::array::from_fn(|_| Uuid::now_v7());
        sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
            "INSERT INTO users (id, username, display_name, password_hash)
                 VALUES ('{user}', 'ann', 'ann', '');
             INSERT INTO servers (id, name, owner_id) VALUES ('{server}', 's', '{user}');
             INSERT INTO roles (id, server_id, name, position, permissions)
                 VALUES (gen_random_uuid(), '{server}', 'everyone', 0, 0);
             INSERT INTO channels (id, server_id, name, topic, position, kind)
                 SELECT id::uuid, '{server}', 'c', '', 0, 'voice'
                 FROM unnest(ARRAY['{permanent}', '{empty}', '{used}', '{joining}']) id;
             INSERT INTO temporary_channels (channel_id, last_joined_at) VALUES
                 ('{empty}', now() - interval '301 seconds'),
                 ('{used}', now() - interval '301 seconds'), ('{joining}', now())"
        )))
        .execute(&db)
        .await
        .unwrap();
        let app = app_with_calls(db.clone());
        let left = async || -> Vec<Uuid> {
            sqlx::query_scalar("SELECT id FROM channels ORDER BY id").fetch_all(&db).await.unwrap()
        };

        // After a restart, a channel may have been in use until a moment ago.
        let start = Instant::now();
        let at = |seconds| start + Duration::from_secs(seconds);
        let mut seen = Seen::default();
        seen.update(at(0), []);
        seen.update(at(200), [used]);
        delete_empty(&app, &seen, at(299)).await.unwrap();
        assert_eq!(left().await.len(), 4);
        delete_empty(&app, &seen, at(300)).await.unwrap();
        assert_eq!(left().await, [permanent, used, joining]);
        delete_empty(&app, &seen, at(499)).await.unwrap();
        assert_eq!(left().await, [permanent, used, joining]);
        // The media server was away, and people may have been in there since.
        seen.lost();
        seen.update(at(510), []);
        delete_empty(&app, &seen, at(520)).await.unwrap();
        assert_eq!(left().await, [permanent, used, joining]);
        delete_empty(&app, &seen, at(810)).await.unwrap();
        assert_eq!(left().await, [permanent, joining]);

        let logged: Vec<(String, bool)> =
            sqlx::query_as("SELECT action, by_server FROM log").fetch_all(&db).await.unwrap();
        assert_eq!(logged, vec![("channel_deleted".to_owned(), true); 2]);
    }
}
