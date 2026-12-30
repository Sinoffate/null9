//! The games that people let others compare with their own, and which of them a group has
//! in common.

use std::collections::{BTreeMap, BTreeSet, HashMap};

use axum::{extract::Request, http::StatusCode};
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use tokio::task::spawn_blocking;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    deletion,
    error::{Error, Result, invalid},
    extract::{Json, Path, Upload},
    text,
};

type State = axum::extract::State<App>;

const MOST_GAMES: i64 = 5_000;
/// In one request.
const MOST_CHANGES: usize = 1_000;
const LARGEST_CHANGE: usize = 1024 * 1024;
const MOST_CHARS: usize = 128;
const MOST_PEOPLE: usize = 50;
/// In one answer. The games that most of the people have come first.
const MOST_COMMON: usize = 1_000;

#[derive(Clone, Serialize, Deserialize, sqlx::FromRow)]
pub struct Game {
    name: String,
    /// Steam's number for it.
    steam_app: Option<i64>,
}

#[derive(Serialize)]
pub struct Games {
    games: Vec<Game>,
}

#[derive(Deserialize)]
pub struct Changes {
    #[serde(default)]
    add: Vec<Game>,
    /// Their names.
    #[serde(default)]
    remove: Vec<String>,
}

/// What the caller shares.
pub async fn list(app: State, caller: Caller) -> Result<Json<Games>> {
    let games = sqlx::query_as(
        "SELECT name, steam_app FROM shared_games WHERE user_id = $1 ORDER BY folded",
    )
    .bind(caller.user_id)
    .fetch_all(&app.db)
    .await?;
    Ok(Json(Games { games }))
}

/// Shares some games, and takes others out. Several devices can each do so with the games
/// they know.
pub async fn change(app: State, caller: Caller, request: Request) -> Result<StatusCode> {
    let upload = Upload::new(request, "change to your games", LARGEST_CHANGE)?;
    app.limits.games_change(caller.user_id)?;
    let Ok(changes) = serde_json::from_slice::<Changes>(&upload.read().await?) else {
        return invalid("The change to your games can't be read.");
    };
    if changes.add.len() + changes.remove.len() > MOST_CHANGES {
        return invalid(format!("Change at most {MOST_CHANGES} games at once."));
    }
    let removed: Vec<String> = changes.remove.iter().map(|name| folded(name)).collect();
    let mut added = BTreeMap::<String, Game>::new();
    for game in changes.add {
        let name = text::name("The name of a game", &game.name, MOST_CHARS)?;
        if game.steam_app.is_some_and(|number| u32::try_from(number).is_err()) {
            return invalid("That is no number of a game on Steam.");
        }
        let steam_app = game.steam_app;
        let same = added.entry(folded(&name)).or_insert(Game { name, steam_app });
        same.steam_app = same.steam_app.or(steam_app);
    }

    // Many changes at once would otherwise each hold a connection while they wait for the lock.
    let _slot = app.changing_games.acquire().await.expect("never closed");
    let mut tx = app.db.begin().await?;
    // Two changes at once could go over the limit together.
    lock(&mut tx, caller.user_id).await?;
    deletion::hold_off(&mut tx, caller.user_id).await?;
    sqlx::query("DELETE FROM shared_games WHERE user_id = $1 AND folded = ANY($2)")
        .bind(caller.user_id)
        .bind(removed)
        .execute(&mut *tx)
        .await?;
    let mut columns = (Vec::new(), Vec::new(), Vec::new());
    for (folded, game) in added {
        columns.0.push(folded);
        columns.1.push(game.name);
        columns.2.push(game.steam_app);
    }
    sqlx::query(
        "INSERT INTO shared_games AS old (user_id, folded, name, steam_app)
         SELECT $1, * FROM unnest($2::text[], $3::text[], $4::bigint[])
         ON CONFLICT (user_id, folded) DO UPDATE SET name = excluded.name,
             steam_app = coalesce(excluded.steam_app, old.steam_app)",
    )
    .bind(caller.user_id)
    .bind(columns.0)
    .bind(columns.1)
    .bind(columns.2)
    .execute(&mut *tx)
    .await?;
    let games: i64 = sqlx::query_scalar("SELECT count(*) FROM shared_games WHERE user_id = $1")
        .bind(caller.user_id)
        .fetch_one(&mut *tx)
        .await?;
    if games > MOST_GAMES {
        return invalid(format!("You can share at most {MOST_GAMES} games."));
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Stops sharing. The server forgets the whole list.
pub async fn stop(app: State, caller: Caller) -> Result<StatusCode> {
    let _slot = app.changing_games.acquire().await.expect("never closed");
    let mut tx = app.db.begin().await?;
    // A change under way would otherwise share games again after this.
    lock(&mut tx, caller.user_id).await?;
    sqlx::query("DELETE FROM shared_games WHERE user_id = $1")
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Lets one request at a time change someone's list, until its transaction ends.
async fn lock(db: &mut PgConnection, user_id: Uuid) -> Result<()> {
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))")
        .bind(format!("null9 games {user_id}"))
        .execute(db)
        .await?;
    Ok(())
}

#[derive(Deserialize)]
pub struct People {
    user_ids: BTreeSet<Uuid>,
}

#[derive(Serialize)]
pub struct Comparison {
    games: Vec<Common>,
    /// Those of the people whose games can't be compared, for whatever reason.
    not_sharing: Vec<Uuid>,
}

#[derive(Debug, PartialEq, Serialize)]
struct Common {
    name: String,
    /// Not told, because the app promises not to show who has a game on Steam.
    #[serde(skip)]
    steam_app: Option<i64>,
    /// Who has it: two people or more.
    user_ids: BTreeSet<Uuid>,
}

/// The games that at least two of the caller and the people they picked have.
pub async fn compare(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<People>,
) -> Result<Json<Comparison>> {
    let mut people = body.user_ids;
    people.insert(caller.user_id);
    if people.len() > MOST_PEOPLE {
        return invalid(format!("Compare the games of at most {MOST_PEOPLE} people."));
    }
    let mut db = app.db.acquire().await?;
    Access::load(&mut db, server_id, caller.user_id).await?;
    app.limits.games_compare(caller.user_id)?;
    // Whoever waits holds no connection to the database.
    drop(db);
    let slot = app.comparing_slots.clone().acquire_owned().await.expect("never closed");
    let mut db = app.db.acquire().await?;
    let found = shared_by(&mut db, server_id, caller.user_id, &people).await?;
    drop(db);
    let sharing: BTreeSet<Uuid> = found.iter().map(|row| row.user_id).collect();
    if !sharing.contains(&caller.user_id) {
        return Err(Error::Conflict("Share your own games first."));
    }
    let not_sharing = people.difference(&sharing).copied().collect();
    let games = spawn_blocking(move || {
        let _slot = slot;
        in_common(found, caller.user_id)
    })
    .await
    .expect("comparing does not panic");
    Ok(Json(Comparison { games, not_sharing }))
}

#[derive(sqlx::FromRow)]
struct Shared {
    user_id: Uuid,
    folded: String,
    #[sqlx(flatten)]
    game: Game,
}

/// The games of those people who are in the server. Someone who blocked the caller, or whom
/// the caller blocked, looks like someone who shares nothing.
async fn shared_by(
    db: &mut PgConnection,
    server_id: Uuid,
    caller: Uuid,
    people: &BTreeSet<Uuid>,
) -> Result<Vec<Shared>> {
    let rows = sqlx::query_as(
        "SELECT g.user_id, g.folded, g.name, g.steam_app
         FROM shared_games g JOIN members m ON m.user_id = g.user_id AND m.server_id = $1
         WHERE g.user_id = ANY($3) AND NOT EXISTS (
             SELECT FROM whisper_blocks b
             WHERE (b.user_id, b.blocked_id) IN (($2, g.user_id), (g.user_id, $2)))
         ORDER BY g.user_id, g.folded",
    )
    .bind(server_id)
    .bind(caller)
    .bind(people.iter().copied().collect::<Vec<_>>())
    .fetch_all(db)
    .await?;
    Ok(rows)
}

/// What makes entries one game.
#[derive(PartialEq, Eq, Hash)]
enum Same {
    Number(i64),
    Name(String),
}

/// Entries with a number from Steam are the same game if it is the same. One without a number
/// joins the game that has its name, and most people if there are several.
///
/// So nobody can make two games of others into one, whatever names and numbers they send.
/// Games are named as `me` has them, if they do.
fn in_common(shared: Vec<Shared>, me: Uuid) -> Vec<Common> {
    let mut with_name = HashMap::<String, BTreeMap<i64, usize>>::new();
    for entry in &shared {
        if let Some(number) = entry.game.steam_app {
            *with_name.entry(entry.folded.clone()).or_default().entry(number).or_default() += 1;
        }
    }
    let number_of: HashMap<String, i64> = with_name
        .into_iter()
        .filter_map(|(name, numbers)| {
            let most = numbers.into_iter().max_by_key(|&(number, people)| (people, -number));
            most.map(|(number, _)| (name, number))
        })
        .collect();
    let mut games = HashMap::<Same, Common>::new();
    for Shared { user_id, folded, game } in shared {
        let steam_app = game.steam_app.or_else(|| number_of.get(&folded).copied());
        let same = steam_app.map_or(Same::Name(folded), Same::Number);
        let common = games.entry(same).or_insert_with(|| Common {
            name: game.name.clone(),
            steam_app,
            user_ids: BTreeSet::new(),
        });
        if user_id == me {
            common.name = game.name;
        }
        common.user_ids.insert(user_id);
    }
    let mut games: Vec<Common> =
        games.into_values().filter(|game| game.user_ids.len() > 1).collect();
    games.sort_by_cached_key(|game| {
        (usize::MAX - game.user_ids.len(), folded(&game.name), game.steam_app)
    });
    games.truncate(MOST_COMMON);
    games
}

/// The name without what stores write differently: capitals, spaces, punctuation and signs.
fn folded(name: &str) -> String {
    let letters: String =
        name.chars().filter(|c| c.is_alphanumeric()).flat_map(char::to_lowercase).collect();
    // Some names are only signs.
    if letters.is_empty() { name.trim().to_lowercase() } else { letters }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_that_stores_write_differently_are_the_same() {
        assert_eq!(folded("Tom Clancy's Rainbow Six® Siege"), "tomclancysrainbowsixsiege");
        assert_eq!(folded("ROCKET-LEAGUE™"), folded("Rocket League"));
        assert_ne!(folded("Portal"), folded("Portal 2"));
        assert_eq!(folded(" ??? "), "???");
    }

    fn entry(user_id: Uuid, name: &str, steam_app: Option<i64>) -> Shared {
        Shared { user_id, folded: folded(name), game: Game { name: name.into(), steam_app } }
    }

    fn game(name: &str, steam_app: Option<i64>, people: &[Uuid]) -> Common {
        Common { name: name.into(), steam_app, user_ids: people.iter().copied().collect() }
    }

    #[test]
    fn a_number_or_else_a_name_makes_it_the_same_game() {
        let [ann, bob, cy, dan] = [1, 2, 3, 4].map(Uuid::from_u128);
        let common = in_common(
            vec![
                entry(ann, "Old Name", Some(7)),
                entry(ann, "Alone", None),
                entry(ann, "Kart", None),
                entry(bob, "Zoo", None),
                entry(bob, "new name", None),
                entry(bob, "KART", None),
                entry(cy, "New name™", Some(7)),
                entry(cy, "zoo", Some(9)),
                // The same person twice is still one person.
                entry(dan, "Deluxe", Some(3)),
                entry(dan, "Plain", Some(3)),
            ],
            cy,
        );
        assert_eq!(
            common,
            [
                game("New name™", Some(7), &[ann, bob, cy]),
                game("Kart", None, &[ann, bob]),
                game("zoo", Some(9), &[bob, cy]),
            ]
        );
    }

    #[test]
    fn nobody_can_make_the_games_of_others_into_one() {
        let [ann, bob, eve] = [1, 2, 3].map(Uuid::from_u128);
        let mut shared = Vec::new();
        for person in [ann, bob] {
            shared.push(entry(person, "Hills", Some(1)));
            shared.push(entry(person, "Trains", Some(2)));
            shared.push(entry(person, "Kart", None));
        }
        // Wrong numbers for names that others have, and many names with one number.
        for (name, number) in [("Hills", 2), ("Trains", 1), ("Zoo", 1), ("Moon", 1)] {
            shared.push(entry(eve, name, Some(number)));
        }
        assert_eq!(
            in_common(shared, ann),
            [
                game("Hills", Some(1), &[ann, bob, eve]),
                game("Trains", Some(2), &[ann, bob, eve]),
                game("Kart", None, &[ann, bob]),
            ]
        );
    }
}
