//! Slows down anyone who sends too much. Kept in memory, so it resets on restart.

use std::{collections::HashMap, hash::Hash, net::IpAddr, sync::Mutex, time::Instant};

use uuid::Uuid;

use crate::error::{Error, Result};

/// Allows `burst` uses at once, then `per_second` on average.
struct Bucket<K> {
    burst: f64,
    per_second: f64,
    uses: Mutex<HashMap<K, (f64, Instant)>>,
}

const SWEEP_AT: usize = 10_000;

impl<K: Hash + Eq> Bucket<K> {
    fn new(burst: f64, per_second: f64) -> Self {
        Self { burst, per_second, uses: Mutex::default() }
    }

    fn take(&self, key: K) -> Result<()> {
        self.take_many(key, 1.0)
    }

    /// Takes nothing at all when there is not enough left.
    fn take_many(&self, key: K, amount: f64) -> Result<()> {
        let now = Instant::now();
        let level = |(left, at): (f64, Instant)| {
            (left + now.duration_since(at).as_secs_f64() * self.per_second).min(self.burst)
        };
        let mut uses = self.uses.lock().unwrap_or_else(|e| e.into_inner());
        if uses.len() >= SWEEP_AT {
            uses.retain(|_, entry| level(*entry) < self.burst);
        }
        let entry = uses.entry(key).or_insert((self.burst, now));
        let left = level(*entry);
        if left < amount {
            return Err(Error::TooManyRequests);
        }
        *entry = (left - amount, now);
        Ok(())
    }

    fn give_back(&self, key: &K) {
        let mut uses = self.uses.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(entry) = uses.get_mut(key) {
            entry.0 = (entry.0 + 1.0).min(self.burst);
        }
    }
}

pub struct Limits {
    sign_in_address: Bucket<IpAddr>,
    sign_in_account: Bucket<(IpAddr, String)>,
    register: Bucket<IpAddr>,
    stand_in_questions: Bucket<Uuid>,
    strangers: Bucket<IpAddr>,
    own_login: Bucket<IpAddr>,
    own_login_finish: Bucket<IpAddr>,
    logout_messages: Bucket<IpAddr>,
    password: Bucket<Uuid>,
    take_over: Bucket<String>,
    two_factor: Bucket<Uuid>,
    two_factor_setup: Bucket<Uuid>,
    profiles: Bucket<Uuid>,
    themes: Bucket<Uuid>,
    backgrounds: Bucket<Uuid>,
    settings: Bucket<Uuid>,
    emoji: Bucket<Uuid>,
    shelf: Bucket<Uuid>,
    link_previews: Bucket<Uuid>,
    requests: Bucket<Uuid>,
    messages: Bucket<Uuid>,
    reactions: Bucket<Uuid>,
    tasks: Bucket<Uuid>,
    incidents: Bucket<Uuid>,
    incident_changes: Bucket<Uuid>,
    counters: Bucket<Uuid>,
    costs: Bucket<Uuid>,
    quotes: Bucket<Uuid>,
    typing: Bucket<Uuid>,
    board_changes: Bucket<Uuid>,
    /// Counts points.
    board_drafts: Bucket<Uuid>,
    stream_reactions: Bucket<Uuid>,
    plans: Bucket<Uuid>,
    plan_answers: Bucket<Uuid>,
    clubs: Bucket<Uuid>,
    club_steps: Bucket<Uuid>,
    friends: Bucket<Uuid>,
    games_changes: Bucket<Uuid>,
    games_compared: Bucket<Uuid>,
    badges: Bucket<Uuid>,
    pokes: Bucket<Uuid>,
    dice: Bucket<Uuid>,
    table_changes: Bucket<Uuid>,
    /// From the first person to the second.
    pokes_of_one: Bucket<(Uuid, Uuid)>,
    reports: Bucket<Uuid>,
    /// Apart from the others, so that nothing stands in the way of a serious one.
    host_reports: Bucket<Uuid>,
    activity: Bucket<Uuid>,
    statuses: Bucket<Uuid>,
    /// Counts pictures.
    shows_me: Bucket<Uuid>,
    idle: Bucket<Uuid>,
    searches: Bucket<Uuid>,
    files: Bucket<Uuid>,
    temporary_channels: Bucket<Uuid>,
    teams: Bucket<Uuid>,
    teams_shown: Bucket<Uuid>,
    timers: Bucket<Uuid>,
    move_ins: Bucket<Uuid>,
    call_messages: Bucket<Uuid>,
    call_changes: Bucket<Uuid>,
    whisper_messages: Bucket<Uuid>,
    whisper_changes: Bucket<Uuid>,
    watch_messages: Bucket<Uuid>,
    watch_changes: Bucket<Uuid>,
    watch_points: Bucket<Uuid>,
    video_messages: Bucket<Uuid>,
    video_changes: Bucket<Uuid>,
    rounds: Bucket<Uuid>,
    round_answers: Bucket<Uuid>,
    round_looks: Bucket<Uuid>,
    call_signs: Bucket<Uuid>,
    call_lines: Bucket<Uuid>,
    knocks: Bucket<Uuid>,
    talking: Bucket<Uuid>,
    conversations: Bucket<Uuid>,
    direct_commits: Bucket<Uuid>,
    /// From the first person, for the devices of the second.
    key_packages: Bucket<(Uuid, Uuid)>,
    new_key_packages: Bucket<Uuid>,
    rings: Bucket<Uuid>,
    /// From this person, in this conversation.
    rings_in_one: Bucket<(Uuid, Uuid)>,
    /// A device, and the conversation.
    put_back: Bucket<(Uuid, Uuid)>,
    signals: Bucket<Uuid>,
    backups: Bucket<Uuid>,
    direct_settings: Bucket<Uuid>,
    start_over: Bucket<Uuid>,
    quality: Bucket<Uuid>,
    sound_checks: Bucket<Uuid>,
    /// These three count bytes.
    terminals: Bucket<Uuid>,
    upload_tests: Bucket<Uuid>,
    all_upload_tests: Bucket<()>,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            sign_in_address: Bucket::new(50.0, 0.2),
            sign_in_account: Bucket::new(10.0, 1.0 / 60.0),
            register: Bucket::new(20.0, 1.0 / 60.0),
            strangers: Bucket::new(60.0, 1.0),
            own_login: Bucket::new(20.0, 20.0 / 3600.0),
            own_login_finish: Bucket::new(20.0, 1.0 / 60.0),
            // One for each session that ends, all from the login service.
            logout_messages: Bucket::new(200.0, 2.0),
            password: Bucket::new(5.0, 1.0 / 60.0),
            take_over: Bucket::new(5.0, 5.0 / 3600.0),
            // Three of a million codes are right at any time. At this rate, someone who knows
            // the password has a chance of 1 in 1,000 for each day of trying.
            two_factor: Bucket::new(10.0, 1.0 / 300.0),
            two_factor_setup: Bucket::new(10.0, 1.0 / 60.0),
            profiles: Bucket::new(10.0, 1.0 / 60.0),
            themes: Bucket::new(10.0, 1.0 / 60.0),
            backgrounds: Bucket::new(10.0, 1.0 / 60.0),
            settings: Bucket::new(30.0, 0.5),
            // A new server may get many at once.
            emoji: Bucket::new(50.0, 0.1),
            shelf: Bucket::new(30.0, 0.5),
            link_previews: Bucket::new(20.0, 0.5),
            requests: Bucket::new(200.0, 20.0),
            messages: Bucket::new(20.0, 2.0),
            reactions: Bucket::new(20.0, 1.0),
            tasks: Bucket::new(20.0, 0.5),
            incidents: Bucket::new(3.0, 1.0 / 600.0),
            incident_changes: Bucket::new(20.0, 0.5),
            counters: Bucket::new(20.0, 2.0),
            costs: Bucket::new(30.0, 0.5),
            quotes: Bucket::new(10.0, 1.0 / 20.0),
            typing: Bucket::new(10.0, 1.0),
            // Someone who writes by hand makes three or four strokes in a second.
            board_changes: Bucket::new(100.0, 10.0),
            // A pen gives about 120 points in a second, and an app sends them in 20 messages.
            board_drafts: Bucket::new(3_000.0, 500.0),
            stream_reactions: Bucket::new(5.0, 3.0),
            plans: Bucket::new(10.0, 1.0 / 20.0),
            plan_answers: Bucket::new(20.0, 0.5),
            clubs: Bucket::new(10.0, 1.0 / 20.0),
            // Someone who joins late may mark 30 parts at once.
            club_steps: Bucket::new(40.0, 1.0),
            friends: Bucket::new(30.0, 0.2),
            games_changes: Bucket::new(60.0, 0.5),
            // Slow, because each time says something about what others have.
            games_compared: Bucket::new(10.0, 0.1),
            stand_in_questions: Bucket::new(5.0, 5.0 / 86_400.0),
            badges: Bucket::new(30.0, 0.2),
            pokes: Bucket::new(10.0, 0.2),
            // A game master may roll for a dozen monsters at once.
            dice: Bucket::new(30.0, 1.0),
            table_changes: Bucket::new(30.0, 1.0),
            pokes_of_one: Bucket::new(3.0, 1.0 / 20.0),
            reports: Bucket::new(10.0, 1.0 / 300.0),
            host_reports: Bucket::new(10.0, 1.0 / 300.0),
            activity: Bucket::new(5.0, 0.25),
            statuses: Bucket::new(10.0, 1.0 / 20.0),
            // Nobody has to prove it, so without this one person could empty the wall.
            shows_me: Bucket::new(20.0, 20.0 / 86_400.0),
            idle: Bucket::new(5.0, 0.1),
            searches: Bucket::new(10.0, 1.0),
            files: Bucket::new(50.0, 1.0),
            temporary_channels: Bucket::new(10.0, 1.0 / 60.0),
            teams: Bucket::new(10.0, 1.0 / 20.0),
            teams_shown: Bucket::new(20.0, 0.5),
            timers: Bucket::new(10.0, 0.1),
            // Each can be many changes, with the server locked meanwhile.
            move_ins: Bucket::new(5.0, 1.0 / 60.0),
            call_messages: Bucket::new(60.0, 5.0),
            call_changes: Bucket::new(10.0, 0.1),
            // Someone may have to set up 10 groups at once, or answer 50 invites.
            whisper_messages: Bucket::new(200.0, 5.0),
            whisper_changes: Bucket::new(30.0, 0.2),
            // A sharer may have to let in 99 people at once, one by one.
            watch_messages: Bucket::new(200.0, 5.0),
            watch_changes: Bucket::new(30.0, 0.2),
            // An app sends at most 20 in a second.
            watch_points: Bucket::new(40.0, 25.0),
            // To compare clocks, an app sends a few at once.
            video_messages: Bucket::new(30.0, 1.0),
            video_changes: Bucket::new(20.0, 1.0),
            rounds: Bucket::new(5.0, 1.0 / 20.0),
            round_answers: Bucket::new(20.0, 1.0),
            round_looks: Bucket::new(20.0, 1.0),
            call_signs: Bucket::new(10.0, 0.2),
            call_lines: Bucket::new(5.0, 0.1),
            knocks: Bucket::new(3.0, 1.0 / 60.0),
            // Pauses between words make at most three or four in a second.
            talking: Bucket::new(40.0, 5.0),
            conversations: Bucket::new(20.0, 1.0 / 300.0),
            // A new device may have to be added in every conversation.
            direct_commits: Bucket::new(200.0, 1.0),
            key_packages: Bucket::new(10.0, 1.0 / 3600.0),
            new_key_packages: Bucket::new(20.0, 0.1),
            rings: Bucket::new(10.0, 1.0 / 60.0),
            rings_in_one: Bucket::new(5.0, 1.0 / 60.0),
            put_back: Bucket::new(3.0, 1.0 / 3600.0),
            // Each address that a device finds can be one.
            signals: Bucket::new(60.0, 2.0),
            backups: Bucket::new(10.0, 1.0 / 300.0),
            // Everyone whom this person writes with may be told.
            direct_settings: Bucket::new(20.0, 0.1),
            start_over: Bucket::new(3.0, 3.0 / 86_400.0),
            quality: Bucket::new(5.0, 0.5),
            // The app sends 30 KB a second on average, and fills up small messages.
            terminals: Bucket::new(600_000.0, 50_000.0),
            sound_checks: Bucket::new(10.0, 1.0 / 30.0),
            // One check by the app sends about 3 MB, and at most twice that.
            upload_tests: Bucket::new(12_000_000.0, 50_000.0),
            all_upload_tests: Bucket::new(40_000_000.0, 2_000_000.0),
        }
    }
}

impl Limits {
    /// Counts an attempt before the password is checked, so that many at once
    /// cannot slip through.
    pub fn sign_in(&self, address: IpAddr, username: &str) -> Result<()> {
        let address = network(address);
        self.sign_in_address.take(address)?;
        self.sign_in_account.take((address, username.to_owned()))
    }

    /// Only failures should count towards the limit.
    pub fn sign_in_succeeded(&self, address: IpAddr, username: &str) {
        let address = network(address);
        self.sign_in_address.give_back(&address);
        self.sign_in_account.give_back(&(address, username.to_owned()));
    }

    pub fn register(&self, address: IpAddr) -> Result<()> {
        self.register.take(network(address))
    }

    /// For the code of a guest pass that was right. Only wrong ones count.
    pub fn code_was_right(&self, address: IpAddr) {
        self.register.give_back(&network(address));
    }

    /// For reading what is open to everyone.
    pub fn stranger(&self, address: IpAddr) -> Result<()> {
        self.strangers.take(network(address))
    }

    /// For starting a sign-in in the browser.
    pub fn own_login(&self, address: IpAddr) -> Result<()> {
        self.own_login.take(network(address))
    }

    /// For what an app hands in after it, with codes and names that can be wrong.
    pub fn own_login_finish(&self, address: IpAddr) -> Result<()> {
        self.own_login_finish.take(network(address))
    }

    pub fn own_login_finished(&self, address: IpAddr) {
        self.own_login_finish.give_back(&network(address));
    }

    pub fn logout_message(&self, address: IpAddr) -> Result<()> {
        self.logout_messages.take(network(address))
    }

    pub fn password_change(&self, user: Uuid) -> Result<()> {
        self.password.take(user)
    }

    /// For a right password that has to be sent again with the second step.
    pub fn password_change_unfinished(&self, user: Uuid) {
        self.password.give_back(&user);
    }

    /// For letting a spare take over. By name, so that it says nothing about who has an account.
    pub fn take_over(&self, username: &str) -> Result<()> {
        self.take_over.take(username.to_owned())
    }

    /// Only failures should count.
    pub fn take_over_unfinished(&self, username: &str) {
        self.take_over.give_back(&username.to_owned());
    }

    /// Counts from every address together, because someone who has the password can try from
    /// many.
    pub fn two_factor(&self, user: Uuid) -> Result<()> {
        self.two_factor.take(user)
    }

    /// For the first code from a new authenticator app. Apart from the others, so that typing
    /// mistakes here do not get in the way of signing in.
    pub fn two_factor_setup(&self, user: Uuid) -> Result<()> {
        self.two_factor_setup.take(user)
    }

    /// Only failures should count towards the limit.
    pub fn two_factor_succeeded(&self, user: Uuid) {
        self.two_factor.give_back(&user);
    }

    /// Every app that shares a server with this person hears of a new name or
    /// picture.
    pub fn profile_change(&self, user: Uuid) -> Result<()> {
        self.profiles.take(user)
    }

    /// For a theme or a sound pack.
    pub fn theme(&self, user: Uuid) -> Result<()> {
        self.themes.take(user)
    }

    pub fn background(&self, user: Uuid) -> Result<()> {
        self.backgrounds.take(user)
    }

    /// All of the person's devices load their settings again.
    pub fn settings(&self, user: Uuid) -> Result<()> {
        self.settings.take(user)
    }

    pub fn emoji(&self, user: Uuid) -> Result<()> {
        self.emoji.take(user)
    }

    pub fn shelf(&self, user: Uuid) -> Result<()> {
        self.shelf.take(user)
    }

    pub fn link_preview(&self, user: Uuid) -> Result<()> {
        self.link_previews.take(user)
    }

    pub fn request(&self, user: Uuid) -> Result<()> {
        self.requests.take(user)
    }

    pub fn message(&self, user: Uuid) -> Result<()> {
        self.messages.take(user)
    }

    pub fn reaction(&self, user: Uuid) -> Result<()> {
        self.reactions.take(user)
    }

    /// Making or changing one, which can notify someone.
    pub fn task(&self, user: Uuid) -> Result<()> {
        self.tasks.take(user)
    }

    /// Opening one makes two channels and calls people from everywhere.
    pub fn incident(&self, user: Uuid) -> Result<()> {
        self.incidents.take(user)
    }

    /// Everything else about them: the timeline, taking over, ending and opening again.
    pub fn incident_change(&self, user: Uuid) -> Result<()> {
        self.incident_changes.take(user)
    }

    /// Every app that can see the channel hears of each change.
    pub fn count(&self, user: Uuid) -> Result<()> {
        self.counters.take(user)
    }

    /// Everything about shared costs but reading and leaving.
    pub fn cost(&self, user: Uuid) -> Result<()> {
        self.costs.take(user)
    }

    /// The person quoted is told each time.
    pub fn quote(&self, user: Uuid) -> Result<()> {
        self.quotes.take(user)
    }

    /// For a message of a shared terminal. Small ones count as `LEAST`, because each of them
    /// goes to everyone who watches.
    pub fn terminal(&self, session: Uuid, bytes: usize) -> Result<()> {
        const LEAST: usize = 2000;
        self.terminals.take_many(session, bytes.max(LEAST) as f64)
    }

    pub fn typing(&self, session: Uuid) -> Result<()> {
        self.typing.take(session)
    }

    /// For something that changes a whiteboard for everyone. A large change takes more of these.
    pub fn board_changes(&self, user: Uuid, count: usize) -> Result<()> {
        self.board_changes.take_many(user, count as f64)
    }

    /// For what someone is drawing at this moment. Every message costs something, however
    /// short it is.
    pub fn board_draft(&self, session: Uuid, points: usize) -> Result<()> {
        self.board_drafts.take_many(session, points as f64 + 5.0)
    }

    /// For the emoji that float over a stream.
    pub fn stream_reaction(&self, user: Uuid) -> Result<()> {
        self.stream_reactions.take(user)
    }

    pub fn friend_change(&self, user: Uuid) -> Result<()> {
        self.friends.take(user)
    }

    pub fn games_change(&self, user: Uuid) -> Result<()> {
        self.games_changes.take(user)
    }

    pub fn games_compare(&self, user: Uuid) -> Result<()> {
        self.games_compared.take(user)
    }

    pub fn stand_in_question(&self, user: Uuid) -> Result<()> {
        self.stand_in_questions.take(user)
    }

    pub fn stand_in_question_unasked(&self, user: Uuid) {
        self.stand_in_questions.give_back(&user);
    }

    /// For making, giving, showing and hiding them.
    pub fn badge_change(&self, user: Uuid) -> Result<()> {
        self.badges.take(user)
    }

    pub fn poke(&self, user: Uuid, target: Uuid) -> Result<()> {
        self.pokes_of_one.take((user, target))?;
        self.pokes.take(user)
    }

    pub fn report(&self, user: Uuid, is_for_host: bool) -> Result<()> {
        if is_for_host { self.host_reports.take(user) } else { self.reports.take(user) }
    }

    /// Planning or changing an event, which tells the people who come.
    pub fn plan(&self, user: Uuid) -> Result<()> {
        self.plans.take(user)
    }

    pub fn plan_answer(&self, user: Uuid) -> Result<()> {
        self.plan_answers.take(user)
    }

    /// Starting, changing or ending a game club.
    pub fn club(&self, user: Uuid) -> Result<()> {
        self.clubs.take(user)
    }

    /// Joining one, finishing a part or opening a talk.
    pub fn club_step(&self, user: Uuid) -> Result<()> {
        self.club_steps.take(user)
    }

    /// Every app that shares a server with this person hears of it.
    pub fn activity(&self, session: Uuid) -> Result<()> {
        self.activity.take(session)
    }

    /// Every app that shares a server with this person loads the members again.
    pub fn status(&self, user: Uuid) -> Result<()> {
        self.statuses.take(user)
    }

    pub fn shows_me(&self, user: Uuid, pictures: usize) -> Result<()> {
        self.shows_me.take_many(user, pictures as f64)
    }

    /// For saying that nobody uses a device.
    pub fn idle(&self, session: Uuid) -> Result<()> {
        self.idle.take(session)
    }

    pub fn search(&self, user: Uuid) -> Result<()> {
        self.searches.take(user)
    }

    pub fn file(&self, user: Uuid) -> Result<()> {
        self.files.take(user)
    }

    /// For making or changing one. Every app in the server then loads its channels again.
    pub fn temporary_channel(&self, user: Uuid) -> Result<()> {
        self.temporary_channels.take(user)
    }

    /// For splitting a call into teams or bringing everyone back. Every app in the server may
    /// load its channels again after it.
    pub fn teams(&self, user: Uuid) -> Result<()> {
        self.teams.take(user)
    }

    pub fn teams_shown(&self, user: Uuid) -> Result<()> {
        self.teams_shown.take(user)
    }

    pub fn timer(&self, user: Uuid) -> Result<()> {
        self.timers.take(user)
    }

    /// For a private call, which rings on every device of the others.
    pub fn ring(&self, user: Uuid, conversation: Uuid) -> Result<()> {
        self.rings_in_one.take((user, conversation))?;
        self.rings.take(user)
    }

    pub fn move_in(&self, user: Uuid) -> Result<()> {
        self.move_ins.take(user)
    }

    pub fn call_message(&self, session: Uuid) -> Result<()> {
        self.call_messages.take(session)
    }

    /// For messages that can change the keys of everyone in a call.
    pub fn call_change(&self, session: Uuid) -> Result<()> {
        self.call_changes.take(session)
    }

    pub fn whisper_message(&self, session: Uuid) -> Result<()> {
        self.whisper_messages.take(session)
    }

    pub fn watch_message(&self, session: Uuid) -> Result<()> {
        self.watch_messages.take(session)
    }

    /// For messages that make others in a watch group do work.
    pub fn watch_change(&self, session: Uuid) -> Result<()> {
        self.watch_changes.take(session)
    }

    /// For the dot of someone who points at a shared screen.
    pub fn watch_point(&self, session: Uuid) -> Result<()> {
        self.watch_points.take(session)
    }

    /// For messages that make others in a whisper group do work.
    pub fn whisper_change(&self, session: Uuid) -> Result<()> {
        self.whisper_changes.take(session)
    }

    pub fn video_message(&self, session: Uuid) -> Result<()> {
        self.video_messages.take(session)
    }

    /// For what everyone who watches a video notices.
    pub fn video_change(&self, user: Uuid) -> Result<()> {
        self.video_changes.take(user)
    }

    /// Everyone in the call hears a sound.
    pub fn knock(&self, user: Uuid) -> Result<()> {
        self.knocks.take(user)
    }

    /// For starting something in a call. Everyone there hears a sound.
    pub fn round(&self, user: Uuid) -> Result<()> {
        self.rounds.take(user)
    }

    /// Every app in the call hears of it.
    pub fn round_answer(&self, user: Uuid) -> Result<()> {
        self.round_answers.take(user)
    }

    /// Apart from the answers, so that someone who looks at many names can still choose one.
    pub fn round_look(&self, user: Uuid) -> Result<()> {
        self.round_looks.take(user)
    }

    pub fn dice(&self, user: Uuid) -> Result<()> {
        self.dice.take(user)
    }

    /// For a change to the turns, or becoming the game master.
    pub fn table_change(&self, user: Uuid) -> Result<()> {
        self.table_changes.take(user)
    }

    /// For the line on a voice channel, which everyone who sees the channel gets.
    pub fn call_line(&self, user: Uuid) -> Result<()> {
        self.call_lines.take(user)
    }

    /// For raising a hand or taking a break. Others may hear a sound.
    pub fn call_sign(&self, user: Uuid) -> Result<()> {
        self.call_signs.take(user)
    }

    pub fn talking(&self, session: Uuid) -> Result<()> {
        self.talking.take(session)
    }

    pub fn conversation(&self, user: Uuid) -> Result<()> {
        self.conversations.take(user)
    }

    pub fn direct_commit(&self, session: Uuid) -> Result<()> {
        self.direct_commits.take(session)
    }

    /// For key packages that can be used only once. Without this, someone could use up all
    /// those of a person.
    pub fn key_package(&self, user: Uuid, of: Uuid) -> Result<()> {
        self.key_packages.take((user, of))
    }

    pub fn new_key_packages(&self, session: Uuid) -> Result<()> {
        self.new_key_packages.take(session)
    }

    /// Everyone else in the conversation has to do work for this.
    pub fn put_back(&self, session: Uuid, conversation: Uuid) -> Result<()> {
        self.put_back.take((session, conversation))
    }

    pub fn signal(&self, session: Uuid) -> Result<()> {
        self.signals.take(session)
    }

    /// Everyone whom this person writes with is warned about it.
    pub fn start_over(&self, user: Uuid) -> Result<()> {
        self.start_over.take(user)
    }

    /// Changing or deleting the locked backup.
    pub fn backup(&self, user: Uuid) -> Result<()> {
        self.backups.take(user)
    }

    pub fn direct_settings(&self, user: Uuid) -> Result<()> {
        self.direct_settings.take(user)
    }

    pub fn quality(&self, session: Uuid) -> Result<()> {
        self.quality.take(session)
    }

    pub fn sound_check(&self, user: Uuid) -> Result<()> {
        self.sound_checks.take(user)
    }

    /// Counts the bytes before they arrive, for the person and for the whole server.
    pub fn upload_test(&self, user: Uuid, bytes: u32) -> Result<()> {
        self.upload_tests.take_many(user, bytes.into())?;
        self.all_upload_tests.take_many((), bytes.into())
    }
}

/// One home connection usually owns a whole IPv6 /64, so count that as one address.
fn network(address: IpAddr) -> IpAddr {
    match address.to_canonical() {
        IpAddr::V6(v6) => IpAddr::V6((u128::from(v6) >> 64 << 64).into()),
        v4 => v4,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn five_questions_a_day_and_only_those_that_were_asked() {
        let (limits, ann) = (Limits::default(), Uuid::from_u128(1));
        for _ in 0..5 {
            limits.stand_in_question(ann).unwrap();
        }
        assert!(limits.stand_in_question(ann).is_err());
        limits.stand_in_question_unasked(ann);
        limits.stand_in_question(ann).unwrap();
        assert!(limits.stand_in_question(ann).is_err());
    }

    #[test]
    fn stops_after_the_burst_and_counts_each_key_alone() {
        let bucket = Bucket::new(2.0, 0.0);
        assert!(bucket.take("a").is_ok());
        assert!(bucket.take("a").is_ok());
        assert!(bucket.take("a").is_err());
        assert!(bucket.take("b").is_ok());
        bucket.give_back(&"a");
        assert!(bucket.take("a").is_ok());
    }

    #[test]
    fn upload_tests_are_limited_for_each_person_and_for_everyone() {
        let limits = &Limits::default();
        let full_uses =
            |user| (0..100).take_while(move |_| limits.upload_test(user, 1_000_000).is_ok());
        let mut people = 0;
        let mut total = 0;
        while total < 40 {
            let uses = full_uses(Uuid::new_v4()).count();
            assert!(uses > 0 && uses <= 12, "{uses}");
            total += uses;
            people += 1;
        }
        assert_eq!((people, total), (4, 40));
        assert!(limits.upload_test(Uuid::new_v4(), 1_000_000).is_err());
    }

    #[test]
    fn treats_an_ipv6_network_as_one_address() {
        let a: IpAddr = "2001:db8:1:2::1".parse().unwrap();
        let b: IpAddr = "2001:db8:1:2:ffff::9".parse().unwrap();
        assert_eq!(network(a), network(b));
        let mapped: IpAddr = "::ffff:192.0.2.1".parse().unwrap();
        assert_eq!(network(mapped), "192.0.2.1".parse::<IpAddr>().unwrap());
    }
}
