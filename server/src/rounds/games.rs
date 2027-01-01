//! The small games in a call, as kinds of rounds. Their rules are in `four.rs`, `quiz.rs`,
//! `bingo.rs`, `pick_ban.rs` and `buzzer.rs`.

use sqlx::PgConnection;

use super::*;
use crate::{access::Access, bingo::Marks, quiz::Written};

/// Whoever may not write in the channel can only watch.
const NEEDED: Permissions = Permissions::SEND_MESSAGES;

/// In a channel, a round.
type Place = Path<(Uuid, Uuid)>;

#[derive(Deserialize)]
pub struct Piece {
    /// Counts from 0.
    column: usize,
}

#[derive(Deserialize)]
pub struct QuizAnswer {
    /// Counts from 1. An answer that was on its way for too long must not count for the next one.
    question: usize,
    /// Counts from 0.
    answer: usize,
}

pub async fn start_four(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<(StatusCode, Json<Shown>)> {
    start(&app, &caller, channel_id, "four in a row", |_, _| {
        Ok(Kind::FourInARow(Four::ask(caller.user_id)))
    })
    .await
}

pub async fn start_quiz(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(written): Json<Written>,
) -> Result<(StatusCode, Json<Shown>)> {
    start(&app, &caller, channel_id, "a quiz", |people, now| {
        Ok(Kind::Quiz(Quiz::start(caller.user_id, written, people, now)?))
    })
    .await
}

/// `make` gets everyone in the call, and whether they may play.
async fn start(
    app: &App,
    caller: &Caller,
    channel_id: Uuid,
    what: &str,
    make: impl FnOnce(HashMap<Uuid, bool>, Instant) -> Result<Kind>,
) -> Result<(StatusCode, Json<Shown>)> {
    start_beside(app, caller, channel_id, None, what, make).await
}

/// The same, also for the people who watch a stream of this device. With one, nobody has to be
/// in the call.
async fn start_beside(
    app: &App,
    caller: &Caller,
    channel_id: Uuid,
    stream_id: Option<Uuid>,
    what: &str,
    make: impl FnOnce(HashMap<Uuid, bool>, Instant) -> Result<Kind>,
) -> Result<(StatusCode, Json<Shown>)> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    if stream_id.is_none() {
        require_in_call(app, caller, channel_id)?;
    }
    // So that nobody holds two connections to the database.
    drop(db);
    access.require_in(channel_id, NEEDED)?;
    app.limits.round(caller.user_id)?;
    let device = (caller.user_id, caller.session_id);
    if let Some(stream_id) = stream_id
        && !streams::is_running(&app.db, stream_id, device, channel_id).await?
    {
        return Err(Error::Conflict("This device does not stream that here."));
    }
    let mut db = app.db.acquire().await?;
    let name: String = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1")
        .bind(caller.user_id)
        .fetch_one(&mut *db)
        .await?;
    let mut people = people_in(app, &mut db, access.server_id, channel_id).await?;
    let beside = stream_id.map(|_| places::Place {
        server_id: access.server_id,
        channel_id,
        in_call: app.keys.is_in_call(device, channel_id),
        stream_id,
    });
    match beside {
        None => {
            // Again, because they may have left meanwhile.
            require_in_call(app, caller, channel_id)?;
            if people.len() < 2 {
                return Err(Error::Conflict("You are the only one here."));
            }
        }
        // Those in the call have nothing to do with it.
        Some(places::Place { in_call: false, .. }) => people.clear(),
        Some(_) => {}
    }
    let now = Instant::now();
    let text = format!("{name} started {what}. Update Null9 to play.");
    let round = Round { beside, ..Round::game(caller.user_id, text, make(people, now)?, now) };
    let shown = round.seen_by(caller.user_id, now);
    app.rounds.start(channel_id, round)?;
    Ok((StatusCode::CREATED, Json(shown)))
}

async fn enter_to_play(
    app: &App,
    db: &mut PgConnection,
    caller: &Caller,
    channel_id: Uuid,
) -> Result<Access> {
    let access = access::for_channel(db, channel_id, caller.user_id).await?;
    require_in_call(app, caller, channel_id)?;
    access.require_in(channel_id, NEEDED)?;
    Ok(access)
}

/// Everyone in the call but guests, and whether they may play.
async fn people_in(
    app: &App,
    db: &mut PgConnection,
    server_id: Uuid,
    channel_id: Uuid,
) -> Result<HashMap<Uuid, bool>> {
    let people: Vec<Uuid> = app.keys.accounts_in(channel_id).into_iter().collect();
    let all = Access::find_all(db, server_id, &people).await?;
    // Some may have left meanwhile. Whoever came meanwhile is treated as coming later.
    let here = app.keys.accounts_in(channel_id);
    let still_here = all.into_iter().filter(|(person, _)| here.contains(person));
    Ok(still_here
        .map(|(person, access)| (person, access.channel(channel_id).contains(NEEDED)))
        .collect())
}

/// Takes the free place.
pub async fn sit(app: State, caller: Caller, place: Place) -> Result<StatusCode> {
    four(&app, &caller, place, |four, now| four.sit(caller.user_id, now)).await
}

pub async fn drop_piece(
    app: State,
    caller: Caller,
    place: Place,
    Json(Piece { column }): Json<Piece>,
) -> Result<StatusCode> {
    four(&app, &caller, place, |four, _| four.drop(caller.user_id, column)).await
}

pub async fn give_up(app: State, caller: Caller, place: Place) -> Result<StatusCode> {
    four(&app, &caller, place, |four, _| four.give_up(caller.user_id)).await
}

pub async fn again(app: State, caller: Caller, place: Place) -> Result<StatusCode> {
    four(&app, &caller, place, |four, _| four.again(caller.user_id)).await
}

async fn four(
    app: &App,
    caller: &Caller,
    Path(place): Place,
    change: impl FnOnce(&mut Four, Instant) -> Result<()>,
) -> Result<StatusCode> {
    enter_to_play(app, &mut *app.db.acquire().await?, caller, place.0).await?;
    app.limits.round_answer(caller.user_id)?;
    let now = Instant::now();
    app.rounds.play(place, now, |kind| match kind {
        Kind::FourInARow(four) => change(four, now).map(|()| true),
        _ => Err(OVER),
    })?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn answer_quiz(
    app: State,
    caller: Caller,
    Path(place): Place,
    Json(QuizAnswer { question, answer }): Json<QuizAnswer>,
) -> Result<StatusCode> {
    enter_to_play(&app, &mut *app.db.acquire().await?, &caller, place.0).await?;
    app.limits.round_answer(caller.user_id)?;
    let now = Instant::now();
    app.rounds.play(place, now, |kind| match kind {
        Kind::Quiz(quiz) => quiz.answer(caller.user_id, question, answer, now),
        _ => Err(OVER),
    })?;
    Ok(StatusCode::NO_CONTENT)
}

/// The next question, or the points after the last one.
pub async fn next_question(app: State, caller: Caller, Path(place): Place) -> Result<StatusCode> {
    let mut db = app.db.acquire().await?;
    let access = enter_to_play(&app, &mut db, &caller, place.0).await?;
    app.limits.round_answer(caller.user_id)?;
    let people = people_in(&app, &mut db, access.server_id, place.0).await?;
    drop(db);
    let now = Instant::now();
    app.rounds.play(place, now, |kind| match kind {
        Kind::Quiz(quiz) => quiz.next(caller.user_id, people, now).map(|()| true),
        _ => Err(OVER),
    })?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
pub struct Verdict {
    /// Whose line it is about.
    user_id: Uuid,
    counts: bool,
}

#[derive(Deserialize)]
pub struct NewBingo {
    #[serde(flatten)]
    written: bingo::Written,
    /// The person's own stream, if those who watch it can play too.
    stream_id: Option<Uuid>,
}

pub async fn start_bingo(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(NewBingo { written, stream_id }): Json<NewBingo>,
) -> Result<(StatusCode, Json<Shown>)> {
    start_beside(&app, &caller, channel_id, stream_id, "bingo", |people, _| {
        let people = people.into_keys().collect();
        Ok(Kind::Bingo(Bingo::deal(caller.user_id, written, people)?))
    })
    .await
}

pub async fn take_card(app: State, caller: Caller, place: Place) -> Result<StatusCode> {
    bingo(&app, &caller, place, |bingo, _| Ok(bingo.give_card(caller.user_id))).await
}

pub async fn mark_card(
    app: State,
    caller: Caller,
    place: Place,
    Json(marks): Json<Marks>,
) -> Result<StatusCode> {
    bingo(&app, &caller, place, |bingo, _| bingo.mark(caller.user_id, &marks)).await
}

pub async fn call_bingo(app: State, caller: Caller, place: Place) -> Result<StatusCode> {
    bingo(&app, &caller, place, |bingo, _| bingo.call(caller.user_id)).await
}

pub async fn judge_bingo(
    app: State,
    caller: Caller,
    place: Place,
    Json(Verdict { user_id, counts }): Json<Verdict>,
) -> Result<StatusCode> {
    bingo(&app, &caller, place, |bingo, _| bingo.judge(caller.user_id, user_id, counts)).await
}

pub async fn become_judge(app: State, caller: Caller, place: Place) -> Result<StatusCode> {
    bingo(&app, &caller, place, |bingo, now| bingo.take_over(caller.user_id, now)).await
}

pub async fn deal_again(app: State, caller: Caller, place: Place) -> Result<StatusCode> {
    bingo(&app, &caller, place, |bingo, _| bingo.deal_again(caller.user_id)).await
}

async fn bingo(
    app: &App,
    caller: &Caller,
    Path(place): Place,
    change: impl FnOnce(&mut Bingo, Instant) -> Result<bool>,
) -> Result<StatusCode> {
    let access =
        access::for_channel(&mut *app.db.acquire().await?, place.0, caller.user_id).await?;
    match app.rounds.find(place)?.1 {
        Some(beside) if beside.has(app, caller) => {}
        Some(_) => return Err(Error::Conflict("This device does not watch that stream.")),
        None => require_in_call(app, caller, place.0)?,
    }
    access.require_in(place.0, NEEDED)?;
    app.limits.round_answer(caller.user_id)?;
    let now = Instant::now();
    app.rounds.play(place, now, |kind| match kind {
        Kind::Bingo(bingo) => change(bingo, now),
        _ => Err(OVER),
    })?;
    Ok(StatusCode::NO_CONTENT)
}

/// Tosses the coin at once.
pub async fn start_pick_ban(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(new): Json<pick_ban::New>,
) -> Result<(StatusCode, Json<Shown>)> {
    start(&app, &caller, channel_id, "pick and ban", |people, now| {
        Ok(Kind::PickAndBan(PickBan::start(new, &people, pick_ban::toss_coin(), now)?))
    })
    .await
}

/// A name, by its place in the list, for the step that the person had in front of them.
#[derive(Deserialize)]
pub struct Choice<Name> {
    step: usize,
    name: Name,
}

/// Shows the own team what someone is about to choose.
pub async fn look(
    app: State,
    caller: Caller,
    place: Place,
    Json(Choice { step, name }): Json<Choice<Option<usize>>>,
) -> Result<StatusCode> {
    app.limits.round_look(caller.user_id)?;
    pick_ban(&app, &caller, place, |game, now| game.look(caller.user_id, step, name, now)).await
}

pub async fn choose(
    app: State,
    caller: Caller,
    place: Place,
    Json(Choice { step, name }): Json<Choice<usize>>,
) -> Result<StatusCode> {
    app.limits.round_answer(caller.user_id)?;
    pick_ban(&app, &caller, place, |game, now| {
        game.choose(caller.user_id, step, name, now).map(|()| true)
    })
    .await
}

/// Takes over from a teammate who is gone.
pub async fn decide(app: State, caller: Caller, place: Place) -> Result<StatusCode> {
    app.limits.round_answer(caller.user_id)?;
    pick_ban(&app, &caller, place, |game, now| game.decide(caller.user_id, now).map(|()| true))
        .await
}

async fn pick_ban(
    app: &App,
    caller: &Caller,
    Path(place): Place,
    change: impl FnOnce(&mut PickBan, Instant) -> Result<bool>,
) -> Result<StatusCode> {
    enter_to_play(app, &mut *app.db.acquire().await?, caller, place.0).await?;
    let now = Instant::now();
    app.rounds.play(place, now, |kind| match kind {
        Kind::PickAndBan(game) => change(game, now),
        _ => Err(OVER),
    })?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn start_buzzer_quiz(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(new): Json<buzzer::New>,
) -> Result<(StatusCode, Json<Shown>)> {
    start(&app, &caller, channel_id, "a quiz", |people, _| {
        let here = people.into_keys().collect();
        Ok(Kind::BuzzerQuiz(BuzzerQuiz::start(caller.user_id, new, &here)?))
    })
    .await
}

/// The question that the person had in front of them, counted from 1.
#[derive(Deserialize)]
pub struct AtQuestion {
    question: usize,
}

#[derive(Deserialize)]
pub struct QuestionText {
    question: usize,
    text: String,
}

#[derive(Deserialize)]
pub struct Correction {
    user_id: Uuid,
    by: i32,
}

/// The rounds are locked for each press, so there is always one that is first.
pub async fn press(
    app: State,
    caller: Caller,
    place: Place,
    Json(at): Json<AtQuestion>,
) -> Result<StatusCode> {
    buzzer_quiz(&app, &caller, place, |quiz, now| quiz.press(caller.user_id, at.question, now))
        .await
}

pub async fn open_buzzers(
    app: State,
    caller: Caller,
    place: Place,
    Json(at): Json<AtQuestion>,
) -> Result<StatusCode> {
    buzzer_quiz(&app, &caller, place, |quiz, now| quiz.open(caller.user_id, at.question, now)).await
}

pub async fn judge_answer(
    app: State,
    caller: Caller,
    place: Place,
    Json(verdict): Json<buzzer::Verdict>,
) -> Result<StatusCode> {
    buzzer_quiz(&app, &caller, place, |quiz, now| quiz.judge(caller.user_id, &verdict, now)).await
}

pub async fn go_on(
    app: State,
    caller: Caller,
    place: Place,
    Json(at): Json<AtQuestion>,
) -> Result<StatusCode> {
    buzzer_quiz(&app, &caller, place, |quiz, now| quiz.next(caller.user_id, at.question, now)).await
}

pub async fn show_question(
    app: State,
    caller: Caller,
    place: Place,
    Json(QuestionText { question, text }): Json<QuestionText>,
) -> Result<StatusCode> {
    buzzer_quiz(&app, &caller, place, |quiz, now| quiz.show(caller.user_id, question, &text, now))
        .await
}

pub async fn correct_points(
    app: State,
    caller: Caller,
    place: Place,
    Json(Correction { user_id, by }): Json<Correction>,
) -> Result<StatusCode> {
    let here = app.keys.accounts_in(place.0.0);
    buzzer_quiz(&app, &caller, place, |quiz, now| {
        quiz.correct(caller.user_id, user_id, by, &here, now)
    })
    .await
}

async fn buzzer_quiz(
    app: &App,
    caller: &Caller,
    Path(place): Place,
    change: impl FnOnce(&mut BuzzerQuiz, Instant) -> Result<bool>,
) -> Result<StatusCode> {
    enter_to_play(app, &mut *app.db.acquire().await?, caller, place.0).await?;
    app.limits.round_answer(caller.user_id)?;
    let now = Instant::now();
    app.rounds.play(place, now, |kind| match kind {
        Kind::BuzzerQuiz(quiz) => change(quiz, now),
        _ => Err(OVER),
    })?;
    Ok(StatusCode::NO_CONTENT)
}
