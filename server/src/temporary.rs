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
    /// Empty for the channel of a team, and once that person has deleted their account.
    made_by: Option<Uuid>,
    /// How many people fit. Empty means no limit.
    max_people: Option<i32>,
    /// For the channel of a team: the one that was split.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub split_from: Option<Uuid>,
}

#[derive(Default, Deserialize)]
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
        require_room(&mut *db, access.server_id).await?;
        let own: i64 = sqlx::query_scalar(
            "SELECT count(*) FROM temporary_channels t JOIN channels c ON c.id = t.channel_id
             WHERE c.server_id = $1 AND t.made_by = $2",
        )
        .bind(access.server_id)
        .bind(access.user_id)
        .fetch_one(db)
        .await?;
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
             VALUES ($1, $2, $3) RETURNING made_by, max_people, NULL::uuid AS split_from",
        )
        .bind(channel_id)
        .bind(made_by)
        .bind(self.max_people)
        .fetch_one(db)
        .await?;
        Ok(temporary)
    }
}

/// Fails when the server can't hold another one.
pub async fn require_room(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    let count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM temporary_channels t JOIN channels c ON c.id = t.channel_id
         WHERE c.server_id = $1",
    )
    .bind(server_id)
    .fetch_one(db)
    .await?;
    if count >= PER_SERVER {
        return Err(Error::Conflict("This server has too many temporary channels."));
    }
    Ok(())
}

pub async fn find(db: &mut PgConnection, channel_id: Uuid) -> Result<Option<Temporary>> {
    Ok(among(db, &[channel_id]).await?.remove(&channel_id))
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
        "SELECT t.channel_id, t.made_by, t.max_people, team.split_from FROM temporary_channels t
         LEFT JOIN teams team ON team.channel_id = t.channel_id
         WHERE t.channel_id = ANY($1)",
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

/// How long the channel of a team stays empty once everyone was brought back.
const TEAM_EMPTY_FOR: Duration = Duration::from_secs(5);

/// One that may have to go.
#[derive(sqlx::FromRow)]
struct Candidate {
    server_id: Uuid,
    channel_id: Uuid,
    /// How long ago someone was last let in.
    seconds: f64,
    split_from: Option<Uuid>,
    is_ending: bool,
}

/// Deletes those that have been empty for long enough. After a restart of either server
/// the wait begins again, because people may have been in them unseen.
///
/// The channels of teams stay until all of them have been empty for that long, so that people can
/// come back to their team. After everyone was brought back, each goes once it is empty. The
/// channel that was split stays for as long as it has teams.
pub async fn delete_empty(app: &App, seen: &Seen, now: Instant) -> Result<()> {
    let due = due(&candidates(&mut *app.db.acquire().await?, None).await?, seen, now);
    let servers: HashSet<Uuid> = due.iter().map(|(server_id, _)| *server_id).collect();
    for server_id in servers {
        let mut tx = app.db.begin().await?;
        events::lock_server(&mut tx, server_id).await?;
        // Someone may have been let in, or have deleted it, since.
        for (_, channel_id) in self::due(&candidates(&mut tx, Some(server_id)).await?, seen, now) {
            channels::remove(&mut tx, server_id, channel_id, None).await?;
        }
        tx.commit().await?;
    }
    Ok(())
}

async fn candidates(db: &mut PgConnection, server_id: Option<Uuid>) -> Result<Vec<Candidate>> {
    let found = sqlx::query_as(
        "SELECT c.server_id, t.channel_id, team.split_from,
             extract(epoch FROM now() - t.last_joined_at)::float8 AS seconds,
             coalesce(team.is_ending, false) AS is_ending
         FROM temporary_channels t JOIN channels c ON c.id = t.channel_id
         LEFT JOIN teams team ON team.channel_id = t.channel_id
         WHERE ($1::uuid IS NULL OR c.server_id = $1)
             AND NOT EXISTS (SELECT FROM teams WHERE split_from = c.id)
         ORDER BY t.channel_id",
    )
    .bind(server_id)
    .fetch_all(db)
    .await?;
    Ok(found)
}

/// The server and channel of those that have to go.
fn due(all: &[Candidate], seen: &Seen, now: Instant) -> Vec<(Uuid, Uuid)> {
    let is_empty = |one: &Candidate, wait: Duration| {
        one.seconds > wait.as_secs_f64() && seen.is_over(now, one.channel_id, wait)
    };
    let in_use: HashSet<Uuid> = all
        .iter()
        .filter(|one| !is_empty(one, EMPTY_FOR))
        .filter_map(|one| one.split_from)
        .collect();
    let is_due = |one: &&Candidate| match one.split_from {
        Some(_) if one.is_ending => is_empty(one, TEAM_EMPTY_FOR),
        Some(split_from) => !in_use.contains(&split_from),
        None => is_empty(one, EMPTY_FOR),
    };
    all.iter().filter(is_due).map(|one| (one.server_id, one.channel_id)).collect()
}

#[cfg(test)]
pub mod tests {
    use sqlx::PgPool;

    use super::*;
    use crate::{
        calls,
        config::{CallConfig, Config},
    };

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
            ai: None,
            steam: None,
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

    #[sqlx::test]
    async fn a_split_channel_counts_as_used(db: PgPool) {
        let (server, user) = (Uuid::now_v7(), Uuid::now_v7());
        let [lounge, team, other] = std::array::from_fn(|_| Uuid::now_v7());
        sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
            "INSERT INTO users (id, username, display_name, password_hash)
                 VALUES ('{user}', 'ann', 'ann', '');
             INSERT INTO servers (id, name, owner_id) VALUES ('{server}', 's', '{user}');
             INSERT INTO roles (id, server_id, name, position, permissions)
                 VALUES (gen_random_uuid(), '{server}', 'everyone', 0, 0);
             INSERT INTO channels (id, server_id, name, topic, position, kind)
                 SELECT id::uuid, '{server}', 'c', '', 0, 'voice'
                 FROM unnest(ARRAY['{lounge}', '{team}', '{other}']) id;
             INSERT INTO temporary_channels (channel_id, last_joined_at) VALUES
                 ('{lounge}', now() - interval '1 hour'), ('{team}', now() - interval '1 hour');
             INSERT INTO teams (channel_id, split_from) VALUES ('{team}', '{lounge}');
             INSERT INTO call_limits (server_id, channel_id, user_id, kind, created_at)
                 SELECT '{server}', id::uuid, '{user}', 'removed', now() - interval '1 hour'
                 FROM unnest(ARRAY['{lounge}', '{team}', '{other}']) id"
        )))
        .execute(&db)
        .await
        .unwrap();
        let app = app_with_calls(db.clone());
        let removed = async || -> Vec<Uuid> {
            let all = "SELECT channel_id FROM call_limits ORDER BY channel_id";
            sqlx::query_scalar(all).fetch_all(&db).await.unwrap()
        };
        let start = Instant::now();
        let at = |seconds| start + Duration::from_secs(seconds);
        let mut seen = Seen::default();

        // Whoever was taken out stays out, although both calls are empty for a long time.
        calls::end_removals(&app, &mut seen, &[], at(0)).await.unwrap();
        calls::end_removals(&app, &mut seen, &[], at(1000)).await.unwrap();
        assert_eq!(removed().await, [lounge, team]);

        // Everyone has time to come back once the teams are gone.
        sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
            "DELETE FROM teams WHERE channel_id = '{team}'"
        )))
        .execute(&db)
        .await
        .unwrap();
        calls::end_removals(&app, &mut seen, &[], at(1029)).await.unwrap();
        assert!(removed().await.contains(&lounge));
        let due_at = async |seconds| {
            let all = candidates(&mut app.db.acquire().await.unwrap(), None).await.unwrap();
            due(&all, &seen, at(seconds)).contains(&(server, lounge))
        };
        assert!(!due_at(1299).await);
        assert!(due_at(1300).await);
        calls::end_removals(&app, &mut seen, &[], at(1030)).await.unwrap();
        assert!(!removed().await.contains(&lounge));
    }

    #[test]
    fn channels_of_teams_go_together() {
        let [server, lounge, one, two] = std::array::from_fn(|_| Uuid::now_v7());
        let team = |channel_id, seconds: f64, is_ending| Candidate {
            server_id: server,
            channel_id,
            seconds,
            split_from: Some(lounge),
            is_ending,
        };
        let start = Instant::now();
        let at = |seconds| start + Duration::from_secs(seconds);
        let mut seen = Seen::default();
        seen.update(at(0), [one, two]);
        seen.update(at(200), [two]);
        // The first one is empty for long enough, but the other team plays on.
        let both = [team(one, 900.0, false), team(two, 900.0, false)];
        assert!(due(&both, &seen, at(400)).is_empty());
        assert_eq!(due(&both, &seen, at(500)), [(server, one), (server, two)]);
        // Someone is on the way to one of them.
        let joining = [team(one, 900.0, false), team(two, 3.0, false)];
        assert!(due(&joining, &seen, at(500)).is_empty());
        // Once everyone was brought back, neither waits for the other.
        let ending = [team(one, 900.0, true), team(two, 900.0, true)];
        assert_eq!(due(&ending, &seen, at(204)), [(server, one)]);
        assert_eq!(due(&ending, &seen, at(205)).len(), 2);
    }
}
