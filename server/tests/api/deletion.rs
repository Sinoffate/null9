//! Deleting an account has to reach everything that is about the person.

use std::{collections::BTreeSet, time::Duration};

use null9_server::{celebrations, deletion};
use serde_json::{Value, json};
use sqlx::PgPool;
use time::{Date, Month, OffsetDateTime, format_description::well_known::Rfc3339};
use uuid::Uuid;

use crate::{
    backgrounds::set_picture,
    boards, can_help,
    certificates::add_with_code as add_certificate,
    common::{Client, PASSWORD, TestServer, text},
    direct::{self, Device, accept},
    emoji,
    files::wait_until_empty,
    free_times, gifs,
    keys::Phone,
    looks::banner,
    picks,
    planned::{make, plan},
    profiles::picture,
    security_keys::add_with_code,
    sound_packs,
    stats::{self, this_month},
    themes::{share, theme},
    two_factor::turn_on,
    videos,
};

/// The username of the person who goes, and a word in everything that they write or that
/// is written about them.
const NAME: &str = "zanzibar";

/// Every column that says something about a person, and what deleting an account does to
/// it. **A new column has to be added here or to `OTHERS`,** or the test fails. When it
/// goes here, also give the person something in it in `fill`.
const ABOUT_PEOPLE: &[(&str, &str)] = &[
    ("ai_answers.text", "goes with the row, if the AI was given anything they wrote"),
    ("banners.user_id", "goes with the row, and the banner with it"),
    ("bans.banned_by", "emptied"),
    ("bans.reason", "goes with the ban on them. A reason they gave for someone else stays"),
    ("bans.user_id", "goes with the row"),
    ("board_shapes.author_id", "goes with the row"),
    ("board_shapes.removed_by", "emptied"),
    ("board_shapes.shape", "goes with the row"),
    ("boards.name", "becomes \"Board\" if they chose it"),
    ("boards.named_by", "emptied"),
    ("boards.opened_by", "emptied"),
    ("call_limits.set_by", "emptied"),
    ("call_limits.user_id", "goes with the row"),
    ("channel_backgrounds.set_by", "goes with the row, and the picture with it"),
    ("celebrated_people.user_id", "goes with the row, and the message if it was about nobody else"),
    ("celebration_days.user_id", "goes with the row"),
    ("celebration_days.words", "goes with the row"),
    ("caught_up_mentions.user_id", "goes with the row"),
    ("caught_up_polls.user_id", "goes with the row"),
    ("caught_up_servers.user_id", "goes with the row"),
    ("caught_up_threads.user_id", "goes with the row"),
    ("channel_notify.user_id", "goes with the row"),
    ("channels.ai_allowed_by", "emptied"),
    ("event_notices.user_id", "goes with the row"),
    ("event_people.user_id", "goes with the row"),
    ("cost_entries.paid_by", "goes with the row, because the others only keep the sum"),
    ("cost_entries.what", "emptied if they wrote it"),
    ("cost_entries.written_by", "emptied"),
    ("cost_lists.name", "emptied if they gave it"),
    ("cost_lists.name_by", "emptied"),
    ("cost_objections.user_id", "goes with the row"),
    ("cost_objections.words", "goes with the row"),
    ("cost_payments.from_id", "goes with the row"),
    ("cost_payments.to_id", "goes with the row"),
    ("cost_people.asked_by", "goes with the row"),
    ("cost_people.user_id", "goes with the row"),
    ("cost_shares.user_id", "goes with the row"),
    ("club_marks.user_id", "goes with the row"),
    ("club_opens.user_id", "goes with the row"),
    ("club_parts.name", "emptied if they wrote it"),
    ("club_parts.name_by", "emptied"),
    ("club_people.user_id", "goes with the row"),
    ("clubs.made_by", "emptied"),
    ("clubs.title", "emptied if they wrote it"),
    ("clubs.title_by", "emptied"),
    ("counters.changed_by", "emptied"),
    ("conversation_people.asked_by", "goes with the row, or is emptied in a group"),
    ("conversation_people.user_id", "goes with the row"),
    ("conversations.pair_high", "goes with the row"),
    ("conversations.pair_low", "goes with the row"),
    ("decisions.line", "emptied if they wrote it, or if it came from their message"),
    ("decisions.marked_by", "emptied"),
    ("deletions.by_id", "goes with the row"),
    ("deletions.person_id", "emptied"),
    ("direct_devices.user_id", "goes with the row"),
    ("direct_entries.user_id", "emptied, with everything in a message"),
    ("direct_missed_calls.from_id", "goes with the row"),
    ("direct_members.user_id", "goes with the row, as soon as a member's app has removed it"),
    ("events.subject_id", "emptied when it is a person"),
    ("files.name", "goes with the row"),
    ("certificates.name", "goes with the row"),
    ("certificates.user_id", "goes with the row"),
    ("given_badges.given_by", "emptied"),
    ("owner_changes.new_owner_id", "goes with the row"),
    ("owner_changes.old_owner_id", "goes with the row"),
    ("owner_changes.way_back_id", "goes with the row"),
    ("stand_ins.owner_id", "goes with the row"),
    ("stand_ins.stand_in_id", "goes with the row"),
    ("given_badges.reason", "goes with the badge given to them. What they wrote for others stays"),
    ("given_badges.user_id", "goes with the row"),
    ("free_time_answers.user_id", "goes with the row"),
    ("friend_requests.from_id", "goes with the row"),
    ("friend_requests.to_id", "goes with the row"),
    ("friends.high", "goes with the row"),
    ("friends.low", "goes with the row"),
    ("game_vote_choices.user_id", "goes with the row"),
    ("game_vote_notices.user_id", "goes with the row, as soon as they leave the server"),
    ("game_vote_options.game", "goes with their vote"),
    ("files.uploader_id", "goes with the row, and the file with it"),
    ("game_server_restarts.user_id", "emptied"),
    ("incident_entries.added_by", "emptied"),
    ("incident_entries.person_id", "emptied"),
    ("incident_entries.words", "emptied"),
    ("incident_told.user_id", "goes with the row"),
    ("incidents.in_charge", "emptied"),
    ("incidents.opened_by", "emptied"),
    ("hidden_messages.body", "goes with the row"),
    ("hidden_messages.files", "goes with the row"),
    ("hidden_messages.form", "goes with the row"),
    ("hidden_messages.players", "goes with the row"),
    ("hidden_messages.game_vote", "goes with the row"),
    ("hidden_messages.new_version", "goes with the row"),
    ("hidden_messages.version_lines", "goes with the row"),
    ("hidden_messages.poll", "goes with the row"),
    ("hidden_messages.roll", "goes with the row"),
    ("guest_passes.made_by", "goes with the row"),
    ("help_topics.user_id", "goes with the row"),
    ("help_topics.words", "goes with the row"),
    ("invites.created_by", "goes with the row"),
    ("join_sounds.user_id", "goes with the row, and the sound with it"),
    ("link_previews.description", "goes with the message"),
    ("link_previews.title", "goes with the message"),
    ("link_previews.url", "goes with the message"),
    ("lockdowns.started_by", "emptied"),
    ("locked_backups.user_id", "goes with the row, and every part with it"),
    ("login_ties.subject", "goes with the row"),
    ("login_ties.user_id", "goes with the row"),
    ("log.actor_id", "emptied"),
    ("log.details", "loses the reasons in entries about them"),
    ("log.user_id", "emptied"),
    ("member_roles.user_id", "goes with the row"),
    ("place_roles.user_id", "goes with the row"),
    ("members.user_id", "goes with the row"),
    ("mentions.user_id", "goes with the row"),
    ("messages.author_id", "emptied"),
    ("messages.by_id", "emptied"),
    ("messages.body", "emptied. Other people's messages stay as they are"),
    ("messages.form", "emptied"),
    ("messages.new_version", "emptied"),
    ("messages.roll", "emptied"),
    ("messages.search", "follows the body"),
    ("newcomers.answer", "goes with the row"),
    ("newcomers.invited_by", "emptied"),
    ("newcomers.user_id", "goes with the row"),
    ("overrides.user_id", "goes with the row"),
    ("clearings.cleared_by", "emptied"),
    ("picks.choice", "goes with the row"),
    ("picks.user_id", "goes with the row"),
    ("picture_words.search", "follows the words"),
    ("picture_words.words", "goes with the picture"),
    ("pins.pinned_by", "emptied"),
    ("pictures.user_id", "goes with the row, and the picture with it"),
    ("daily_messages.author_id", "goes with the row"),
    ("daily_messages.body", "goes with the row"),
    ("daily_messages.heading", "goes with the row"),
    ("poll_answers.text", "goes with their poll"),
    ("poll_votes.user_id", "goes with the row"),
    ("player_ask_people.user_id", "goes with the row, as soon as they leave the server"),
    ("emoji.added_by", "goes with the row, and the picture with it"),
    ("spots.name", "goes with their ask or event"),
    ("spot_standbys.user_id", "goes with the row, as soon as they leave the server"),
    ("spot_notices.freed_by", "emptied"),
    ("spot_sets.made_by", "goes with the row"),
    ("spot_sets.game", "goes with the row"),
    ("spot_sets.name", "goes with the row"),
    ("spot_sets.spots", "goes with the row"),
    ("gifs.added_by", "goes with the row, and the picture with it"),
    ("gifs.name", "goes with the row"),
    ("quote_questions.asked_by", "goes with the row"),
    ("quote_questions.body", "goes with the row"),
    ("quote_questions.user_id", "goes with the row"),
    ("quotes.body", "goes with the row, when it is about them"),
    ("quotes.saved_by", "emptied"),
    ("quotes.user_id", "goes with the row"),
    ("recovery_codes.user_id", "goes with the row"),
    ("planned_events.called_off_by", "emptied"),
    ("planned_events.made_by", "goes with the row, and the event for everyone"),
    ("planned_events.streamer_id", "goes with the row, and the planned stream for everyone"),
    ("planned_events.title", "goes with the row"),
    ("planned_events.words", "goes with the row"),
    ("reactions.user_id", "goes with the row"),
    ("read_markers.user_id", "goes with the row"),
    ("report_files.name", "goes with the row, and the file with it"),
    ("report_senders.user_id", "emptied"),
    ("report_senders.words", "emptied, also when someone else wrote it about them"),
    ("reports.body", "emptied"),
    ("reports.closed_by", "emptied"),
    ("reports.excerpt", "emptied"),
    ("reports.note", "emptied"),
    ("reports.passed_on_by", "emptied"),
    ("reports.taken_by", "emptied"),
    ("reports.user_id", "emptied"),
    ("security_keys.name", "goes with the row"),
    ("security_keys.user_id", "goes with the row"),
    ("sessions.device_name", "goes with the row"),
    ("sessions.user_id", "goes with the row"),
    ("settings.name", "goes with the row"),
    ("settings.user_id", "goes with the row"),
    ("settings.value", "goes with the row"),
    ("shared_games.folded", "goes with the row"),
    ("shared_games.name", "goes with the row"),
    ("shared_games.user_id", "goes with the row"),
    ("shelf_games.deleted_by", "emptied"),
    ("shelf_pictures.added_by", "goes with the row, and the picture with it"),
    ("shelf_sections.deleted_by", "emptied"),
    ("shelf_versions.author_id", "goes with the row"),
    ("shelf_versions.body", "goes with the row"),
    ("shelf_versions.fields", "goes with the row"),
    ("shelf_versions.search", "goes with the row"),
    ("world_releases.released_by", "emptied"),
    ("world_releases.user_id", "goes with the row"),
    ("world_saves.made_by", "goes with the row, and the save with it"),
    ("world_saves.words", "goes with the row"),
    ("world_takes.user_id", "goes with the row, and the world is free"),
    ("slow_mode_writes.user_id", "goes with the row"),
    ("sound_packs.file", "goes with the row"),
    ("sound_packs.name", "goes with the row"),
    ("sound_packs.shared_by", "goes with the row"),
    ("stats_people.user_id", "goes with the row, and with it their time and their name on calls"),
    ("statuses.user_id", "goes with the row"),
    ("statuses.words", "goes with the row"),
    ("stream_follows.followed_id", "goes with the row"),
    ("stream_follows.follower_id", "goes with the row"),
    ("takeovers.user_id", "emptied"),
    ("task_changes.changed_by", "emptied"),
    ("task_changes.person_id", "emptied"),
    ("tasks.assigned_to", "emptied"),
    ("tasks.given_by", "emptied"),
    ("tasks.made_by", "emptied"),
    ("tasks.title", "emptied if they wrote it, or if it came from their message"),
    ("tasks.title_by", "emptied"),
    ("team_people.asked_by", "emptied"),
    ("team_people.user_id", "goes with the row"),
    ("temporary_channels.made_by", "emptied"),
    ("themes.file", "goes with the row"),
    ("themes.name", "goes with the row"),
    ("themes.shared_by", "goes with the row"),
    ("thread_follows.user_id", "goes with the row"),
    ("tie_codes.user_id", "goes with the row"),
    ("timeouts.given_by", "emptied"),
    ("timeouts.reason", "goes with the timeout on them"),
    ("timeouts.user_id", "goes with the row"),
    ("timers.name", "goes with the row"),
    ("timers.started_by", "goes with the row"),
    ("timers.stopped_by", "emptied"),
    ("tournament_entrants.name", "goes with the tournament"),
    ("tournament_players.user_id", "goes with the row"),
    ("tournaments.made_by", "goes with the row, and all of the tournament with it"),
    ("tournaments.title", "goes with the row"),
    ("two_factor.user_id", "goes with the row"),
    ("users.about", "goes with the row"),
    ("users.display_name", "goes with the row"),
    ("users.id", "goes with the row"),
    ("users.username", "goes with the row"),
    ("videos.changed_by", "emptied"),
    ("wall.put_by", "emptied. The picture is someone else's"),
    ("whisper_blocks.blocked_id", "goes with the row"),
    ("whisper_blocks.user_id", "goes with the row"),
];

/// Columns that say nothing about a person, or nothing without one from the list above in
/// the same row. `call_groups.state` names the people in a call, in a form that this test
/// cannot search, and so does `direct_call_groups.state`. It has a test of its own in `keys.rs`. So do the groups, entries and key
/// packages of private messages, in `direct.rs`. `servers.owner_id` is never
/// theirs, because someone who owns a server cannot go. `reports.username` is only there in a
/// report to the host, which stays whole until its end date. That has a test in `reports.rs`.
const OTHERS: &str = "
    banners: id image
    badges: id server_id emoji custom_id name created_at
    game_news: id server_id channel_id app_id name only_updates since
    game_news_seen: news_id gid published_at
    game_posts: message_id app_id name title link
    given_badges: server_id badge_id state given_at
    bans: server_id created_at until
    board_changes: board_id id created_at
    board_shapes: board_id id position size removed_at
    boards: id channel_id grid is_open kept last_position created_at opened_at
    call_groups: channel_id state
    channel_backgrounds: id channel_id scene image
    call_limits: server_id channel_id kind created_at
    celebrated_people: message_id place server_id day_id years
    celebration_days: id server_id month day
    celebrations: message_id month day
    caught_up_mentions: message_id at
    caught_up_polls: message_id at
    caught_up_servers: server_id seq at
    caught_up_threads: root_id seq at
    certificates: id public_key created_at last_used_at
    channel_groups: id server_id name position parent_id follows_parent
    channel_notify: channel_id server_id level muted
    channel_pets: channel_id name kind game_nights last_counted_at
    channels: id server_id group_id name topic position created_at kind follows_group
        emoji color sound_mode sound_kbps slow_mode_seconds allows_visitors form_only
        ai_since_seq ai_since
    ai_answers: message_id question_id cut_off
    ai_given: answer_id message_id edited_at
    ai_machine: is_only_row is_on setup setup_id words
    ai_questions: message_id state
    event_notices: event_id id kind old_starts_at told
    event_people: event_id server_id said_at wants_reminder reminded_for spot_id
    cost_entries: id list_id version amount day repeats_on repeat_day was_changed nonce
    cost_lists: id server_id channel_id currency
    cost_objections: entry_id list_id
    cost_payments: id list_id amount day is_received nonce
    cost_people: list_id server_id asked_at joined_at carried
    cost_shares: entry_id list_id amount
    club_marks: part_id club_id
    club_opens: part_id server_id
    club_parts: id club_id position root_id removed
    club_people: club_id server_id shares joined_at
    clubs: id server_id channel_id version made_at ended_at
    counters: id channel_id name number
    conversation_people: conversation_id place accepted declined sent_unasked read level
    conversations: id kind last_number last_message
    daily_messages: server_id id created_at ends_at
    decisions: id channel_id seq message_id is_copied marked_at replaced_by
    deletions: id server_id hours channel_id messages files created_at
    direct_devices: session_id state device_key
    direct_entries: conversation_id number kind group_id epoch session_id nonce sent_at quiet data
        file_ids sha256 size message_before
    direct_groups: conversation_id group_id epoch has_proposals state
    direct_handouts: id session_id conversation_id packages made_at
    direct_key_packages: reference session_id package is_last_resort expires_at
    direct_members: conversation_id session_id joined_at have last_key_change is_going added_at
        welcome welcome_epoch welcome_tag
    direct_call_groups: conversation_id state
    direct_missed_calls: call_id session_id conversation_id called_at is_over seen
    direct_nonces: session_id nonce conversation_id number sent_at
    direct_put_back: conversation_id session_id number
    ended_sessions: token_hash reason ended_at
    events: server_id seq kind channel_id created_at subject_ids
    clearings: id server_id cleared_at files
    files: id channel_id message_id board_id position size uploaded created_at conversation_id sent_direct
        gif_id in_backup shelf_of section_id world_id is_save sha256
        clearing_id cleared_at gone_at version replaced_at
    hidden_messages: message_id report_id emoji free_times wall
    forms: id channel_id name fields version
    file_waits: file_id session_id
    free_time_answers: message_id server_id marks version answered_at
    free_times: message_id starts_at half_hours ends_at event_id
    friend_requests: created_at declined withdrawn
    friends: since
    game_server_restarts: game_id server_id asked_at
    game_servers: server_id game_id
    game_vote_choices: message_id is_time position created_at
    game_vote_notices: message_id server_id id kind made_at told
    game_vote_options: message_id is_time position starts_at
    game_votes: message_id channel_id ends_at state reason decide_by game time event_id
    guest_passes: id code_hash server_id channel_id may_speak max_uses uses created_at expires_at
        alone_since
    guests: id session_id pass_id token_hash name muted joined_at
    help_topics: id server_id taken_off
    health: at files_free database_free memory_free processor_used sent received people streams
    health_warnings: about id level at
    incident_calls: channel_id incident_id last_joined_at
    incident_entries: id incident_id kind at message_id
    incident_told: incident_id
    incident_write_ups: message_id incident_id began_at ended_at
    incidents: id server_id channel_id nonce began_at ended_at
    invites: id code server_id created_at expires_at max_uses uses role_id
        skips_approval
    join_sounds: id samples
    link_previews: id message_id server_id picture width height
    lockdowns: server_id until read_only
    locked_backups: version index updated_at
    login_renewals: session_id sealed_token service_session confirmed_at renewed_at next_at
        server_errors ends_at
    login_services: issuer client_id passed_at
    login_tests: state_hash code expires_at
    login_ties: issuer tied_at
    log: id server_id created_at action role_id channel_id group_id was_open by_server
        report_id role_name place_name rank_role_id deletion_id
    log_messages: log_id message_id
    member_roles: server_id role_id
    members: server_id joined_at joined_seq notify notify_muted join_sound_off quotable banner_off
        welcome_due seen_daily_message celebrates_years no_help_now
        rules_accepted_at writes_at let_in_at
    mentions: message_id channel_id seq
    messages: id channel_id seq thread_root_id nonce created_at edited_at deleted_at saved_copy
        emoji kind is_talk
    newcomer_checks: server_id has_rules rules rules_id needs_approval question wait_minutes
        told_at
    newcomers: server_id invite_id role_id skips_approval rules_accepted_at asked_at question
        refused_at expires_at
    owner_changes: server_id by_host hours old_owner_saw new_owner_saw
    overrides: server_id channel_id group_id role_id allow deny
    picks: channel_id server_id place last_turn
    picture_words: file_id
    pictures: id image
    planned_events: id server_id channel_id nonce starts_at ends_at old_starts_at called_off_at
        posted_in posted_seq stream_id
    emoji: id server_id name image created_at
    gifs: id server_id size created_at
    pins: message_id channel_id seq pinned_at
    player_ask_people: message_id server_id said_at notice notice_id notice_at told
        spot_id
    player_asks: message_id places starts_at is_for_now state started_at makes_channel channel_id
        needs_channel told_of_time
    place_roles: server_id channel_id group_id role_id
    poll_answers: message_id position
    poll_votes: message_id position created_at
    polls: message_id several ends_at
    reactions: message_id emoji created_at custom_id
    quote_questions: id server_id said_at asked_at
    quotes: id server_id message_id said_at saved_at seen
    read_markers: channel_id seq
    recovery_codes: code_hash
    refused_quotes: message_id
    removed_files: id
    report_files: report_id file_id position size kept
    report_openings: report_id opened_at what
    report_senders: report_id reason created_at
    reports: id code server_id for_host kind username rank_role_id channel_id was_open
        message_id file_id sent_at created_at taken_at passed_on_as closed_at outcome handled_at keep_until
    roles: id server_id name position permissions always never color hidden_in_list
        own_only givers protect_remove protect_time_out protect_mute protect_move protect_whisper
        limit_timeout_minutes
        limit_ban_minutes limit_file_bytes limit_all_files_bytes limit_temporary_channels
        limit_invite_uses limit_invite_hours limit_share_height limit_share_fps limit_share_kbps
    security_keys: id credential_id credential counter created_at last_used_at
    servers: id name owner_id last_event created_at screen_max_height screen_max_fps
        screen_max_kbps away_channel_id away_minutes max_viewers recording_allowed
        max_cameras camera_max_height seerr_address link_previews temporary_role_id
        celebrations_channel_id celebrated_on
    sessions: id token_hash created_at last_used_at expires_at resting_until lasts_until says_here
    shared_games: steam_app
    shelf_games: id server_id name role_ids revision deleted_at
    shelf_pictures: id game_id image
    shelf_sections: id game_id position role_ids revision deleted_at
    shelf_versions: id section_id title file_ids created_at replaced_at
    slow_mode_writes: channel_id at
    sound_packs: id server_id created_at
    spacers: id server_id group_id position kind style text align
    settings: change
    spot_notices: standby_id spot_id id told
    spot_sets: id server_id
    spot_standbys: id server_id message_id event_id plan_id spot_id said_at
    spots: id message_id event_id plan_id position places
    stand_ins: server_id phase days hours ended owner_saw stand_in_saw ask_again is_untold
    stats_call_people: call_id person_id
    stats_calls: id channel_id month seconds
    stats_games: server_id month name seconds players
    stats_own: person_id month seconds
    stats_people: id server_id
    stats_players: server_id month name person_id
    steam_asked: app_id asked_at works
    statuses: availability emoji ends_at
    stream_counters: message_id counter_id corner
    stream_follows: told_at told_of
    streams: message_id channel_id session_id ended_at may_be_planned video_from
    takeovers: term machine at planned copied_until place moved
    task_changes: id task_id what changed_at
    tasks: id server_id channel_id version message_id message_deleted is_copied made_at
        given_at due done_at done_seq
    team_people: team_id asked_until
    teams: channel_id split_from is_ending
    temporary_channels: channel_id max_people last_joined_at
    themes: id server_id created_at
    thread_follows: root_id seq
    tie_codes: code_hash expires_at
    timeouts: server_id created_at until
    timers: channel_id started_at round_seconds break_seconds rounds ends_at stopped_at
    tournament_entrants: tournament_id number
    tournament_players: tournament_id server_id number
    tournament_results: tournament_id number version is_decided winner score_first score_second
    tournaments: id channel_id kind players_report created_at
    two_factor: sealed_key is_on last_step
    users: password_hash is_admin created_at do_not_disturb being_deleted accepts_whispers
        accepts_pokes event_reminders who_may_write connect_directly name_effect frame
    videos: message_id youtube_id viewers_control playing position_ms moved_at revision
    wall: file_id for_good put_at stays_off seen
    welcome: server_id is_on words
    welcome_channels: server_id channel_id position
    world_releases: world_id released_at is_seen
    world_saves: id world_id file_id is_copy file_count unpacked_size builds_on made_at newest_since
    world_takes: id world_id session_id base taken_at reminded_at reminder_seen
    worlds: id game_id name role_ids revision state
";

fn others() -> Vec<String> {
    let mut table = "";
    let mut columns = Vec::new();
    for word in OTHERS.split_whitespace() {
        match word.strip_suffix(':') {
            Some(name) => table = name,
            None => columns.push(format!("{table}.{word}")),
        }
    }
    columns
}

/// Every column in the database.
async fn columns(db: &PgPool) -> BTreeSet<String> {
    let query = "SELECT c.relname || '.' || a.attname FROM pg_attribute a
         JOIN pg_class c ON c.oid = a.attrelid
         WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p', 'm')
             AND a.attnum > 0 AND NOT a.attisdropped AND c.relname <> '_sqlx_migrations'";
    sqlx::query_scalar(query).fetch_all(db).await.unwrap().into_iter().collect()
}

/// The columns that hold any of these somewhere.
pub async fn holding(db: &PgPool, wanted: &[&str]) -> BTreeSet<String> {
    let mut found = BTreeSet::new();
    for column in columns(db).await {
        let (table, name) = column.split_once('.').unwrap();
        let query = format!(
            "SELECT EXISTS (SELECT FROM {table} WHERE {name}::text ILIKE ANY(ARRAY(
                 SELECT '%' || word || '%' FROM unnest($1) AS word)))"
        );
        let words: Vec<String> = wanted.iter().map(|&word| word.to_owned()).collect();
        let query = sqlx::query_scalar(sqlx::AssertSqlSafe(query)).bind(words);
        if query.fetch_one(db).await.unwrap() {
            found.insert(column);
        }
    }
    found
}

async fn delete(person: &Client) {
    person.post("/me/delete", json!({ "password": PASSWORD })).await.ok(204);
}

/// Waits until the server has erased everything that they wrote.
pub async fn wait_until_gone(db: &PgPool) {
    // A busy machine can take far longer than the second or so that it usually takes.
    for _ in 0..1_200 {
        let left = "SELECT count(*) FROM users WHERE being_deleted";
        if sqlx::query_scalar::<_, i64>(left).fetch_one(db).await.unwrap() == 0 {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("the account is still there");
}

#[sqlx::test]
async fn every_column_is_on_a_list(db: PgPool) {
    let mut listed: Vec<String> = ABOUT_PEOPLE.iter().map(|(c, _)| c.to_string()).collect();
    listed.extend(others());
    let count = listed.len();
    let listed: BTreeSet<String> = listed.into_iter().collect();
    assert_eq!(listed.len(), count, "a column is listed twice");
    assert_eq!(listed, columns(&db).await, "say what deleting an account does to a new column");
}

fn in_hours(hours: i64) -> String {
    let at = OffsetDateTime::now_utc() + time::Duration::hours(hours);
    at.format(&Rfc3339).unwrap()
}

/// Gives the person something in every column about people.
async fn fill(server: &TestServer, ann: &Client, zan: &Client, id: &str, channel: &str) {
    zan.patch("/me", json!({ "display_name": "Zanzibar", "about": "I am Zanzibar" })).await.ok(200);
    zan.set_picture(picture()).await.ok(200);
    can_help::say(zan, id, &["ask Zanzibar about maps"], false).await;
    zan.put("/me/status", json!({ "availability": "away", "words": "Zanzibar" })).await.ok(200);
    let theme_of_theirs = json!({ "settings": { "theme.zanzibar": "Zanzibar" } });
    zan.patch("/me/settings", theme_of_theirs).await.ok(204);
    zan.set_banner(banner()).await.ok(200);
    zan.set_join_sound(vec![1; 100]).await.ok(200);
    let (_, codes) = turn_on(zan).await;
    add_with_code(zan, "Zanzibar's key", &codes[0]).await;
    add_certificate(zan, "Zanzibar's card", &codes[1]).await;
    share(zan, id, theme("Zanzibar").to_string()).await.ok(201);
    sound_packs::share(zan, id, sound_packs::pack("Zanzibar").to_string()).await.ok(201);
    let everything = json!(["administrator"]);
    let role = ann.give_role(id, zan, everything).await;
    let here = format!("/channels/{channel}/members/{}/roles/{role}", zan.id);
    ann.put(&here, Value::Null).await.ok(204);
    emoji::add(zan, id, "wave").await;
    set_picture(zan, channel, banner()).await.ok(204);
    let daily = json!({ "heading": "Zanzibar's day", "text": "zanzibar says hi" });
    zan.put(&format!("/servers/{id}/daily-message"), daily).await.ok(204);
    let waves = gifs::add(zan, id, "Zanzibar waves").await;
    let sent = text(&gifs::choose(ann, channel, &waves).await.ok(201)["id"]);
    ann.post_message(channel, json!({ "file_ids": [sent] })).await.ok(201);
    crate::shelf::fill(zan, id).await;
    crate::shelf::fill_worlds(ann, zan, id).await;
    let voice = ann.voice_channel(id).await;
    zan.post(&format!("/channels/{voice}/guest-passes"), json!({})).await.ok(201);

    // A board of theirs with a picture, and something that they took away from it.
    let board = boards::open_as(zan, &voice, "Zanzibar's plan").await;
    let map = zan.announce(&voice, "zanzibar.png", boards::PICTURE.len()).await;
    assert_eq!(zan.upload(&map, boards::PICTURE.to_vec()).await, 204);
    let background = json!({ "file_id": map });
    zan.put(&format!("/boards/{board}/background"), background).await.ok(200);
    boards::Viewer::new(ann, &board).await.write("a note").await;
    let mut viewer = boards::Viewer::new(zan, &board).await;
    viewer.write("zanzibar was here").await;
    let all = viewer.ids();
    viewer.make(&boards::on("remove", &[&all[0]])).await;

    let root = text(&zan.say(channel, "zanzibar was here").await["id"]);
    let theirs = text(&ann.say(channel, "a thread").await["id"]);
    let reply = json!({ "body": "zanzibar again", "thread_root_id": theirs });
    zan.post_message(channel, reply).await.ok(201);
    // The name too, because the search index splits some ids into pieces.
    let ask = format!("ask zanzibar, <@{}>", zan.id);
    let mention = json!({ "body": ask, "thread_root_id": root });
    let asked = text(&ann.post_message(channel, mention).await.ok(201)["id"]);
    let tick = format!("/me/catch-up/mentions/{asked}");
    zan.put(&tick, json!({ "seen": true })).await.ok(204);
    zan.put(&format!("/me/catch-up/threads/{root}"), json!({ "seq": 1000 })).await.ok(204);
    let all_seen = json!({ "servers": { id: { "seq": 1 } } });
    zan.put("/me/catch-up/servers", all_seen).await.ok(204);
    for (message, person) in [(&theirs, zan), (&root, ann)] {
        let body = json!({ "emoji": "👍", "reacted": true });
        person.put(&format!("/messages/{message}/reactions"), body).await.ok(200);
    }
    for (maker, voter) in [(zan, ann), (ann, zan)] {
        let answers = json!([format!("yes, {}", maker.id), "no"]);
        let poll = json!({ "answers": answers, "several": false, "minutes": 60 });
        let poll = json!({ "body": "a poll", "poll": poll });
        let poll = text(&maker.post_message(channel, poll).await.ok(201)["id"]);
        let tick = json!({ "seen": true });
        voter.put(&format!("/me/catch-up/polls/{poll}"), tick).await.ok(204);
        let answer = json!({ "answers": [0] });
        voter.put(&format!("/messages/{poll}/vote"), answer).await.ok(200);
        let question = free_times::ask(maker, channel).await;
        let marks = json!(["2222", "0000"]);
        free_times::answer(voter, &question, marks, &Value::Null).await.ok(200);
    }
    // One that they asked for, and one of someone else that they are in for.
    for (asker, player) in [(zan, ann), (ann, zan)] {
        let body = json!({ "body": "a game", "players": { "places": 3, "channel_id": voice } });
        let ask = text(&asker.post_message(channel, body).await.ok(201)["id"]);
        player.put(&format!("/messages/{ask}/players"), json!({ "in": true })).await.ok(200);
    }
    // They named a spot, moved from one that Ann waits for to another, and wait for hers.
    let spots = json!([{ "name": NAME, "places": 2 }]);
    let own = json!({ "spots": spots, "spot": 0, "channel_id": voice });
    zan.post_message(channel, json!({ "body": "a game", "players": own })).await.ok(201);
    let set = json!({ "game": NAME, "name": NAME, "spots": spots });
    zan.post(&format!("/servers/{id}/spot-sets"), set).await.ok(201);
    let kinds = ["Tank", "Healer", "Scout"].map(|name| json!({ "name": name, "places": 1 }));
    let ask = json!({ "spots": kinds, "spot": 0, "channel_id": voice });
    let ask = ann.post_message(channel, json!({ "body": "a raid", "players": ask })).await.ok(201);
    let path = format!("/messages/{}/players", text(&ask["id"]));
    let [tank, healer, scout] = [0, 1, 2].map(|n| ask["players"]["spots"][n]["id"].clone());
    zan.put(&path, json!({ "in": true, "spot_id": healer })).await.ok(200);
    let wait = |spot: &Value| json!({ "on": true, "spot_id": spot });
    ann.put(&format!("{path}/stand-by"), wait(&healer)).await.ok(200);
    zan.put(&path, json!({ "in": true, "spot_id": scout })).await.ok(200);
    zan.put(&format!("{path}/stand-by"), wait(&tank)).await.ok(200);
    // Two votes on a game night. Theirs is a tie that they have to decide.
    for (maker, voter) in [(zan, ann), (ann, zan)] {
        let games = json!([format!("a game of {}", maker.id), "Rust"]);
        let vote = json!({ "games": games, "times": [in_hours(48)], "channel_id": voice,
            "ends_at": in_hours(24) });
        let vote = maker.post_message(channel, json!({ "game_vote": vote })).await.ok(201);
        let vote = text(&vote["id"]);
        let choice = json!({ "games": [0, 1], "times": [] });
        voter.put(&format!("/messages/{vote}/game-vote"), choice).await.ok(200);
    }
    sqlx::query("UPDATE game_votes SET ends_at = now()").execute(&server.db).await.unwrap();
    for _ in 0..100 {
        let left = "SELECT count(*) FROM game_votes WHERE state = 'open'";
        if sqlx::query_scalar::<_, i64>(left).fetch_one(&server.db).await.unwrap() == 0 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    let link = "https://zanzibar.example";
    let linked = text(&zan.say(channel, link).await["id"]);
    let preview = json!({ "url": link, "title": "Zanzibar", "description": "of zanzibar" });
    zan.post(&format!("/messages/{linked}/previews"), preview).await.ok(201);
    let form = json!({ "name": "Report", "fields": [{ "kind": "line", "name": "What" }] });
    let form = ann.post(&format!("/channels/{channel}/forms"), form).await.ok(201);
    let answer = json!({ "field_id": form["fields"][0]["id"], "value": "zanzibar" });
    let form = json!({ "id": form["id"], "version": 1, "answers": [answer] });
    let filled =
        text(&zan.post_message(channel, json!({ "form": form.clone() })).await.ok(201)["id"]);
    zan.post_message(channel, json!({ "form": form })).await.ok(201);
    for message in [&theirs, &root] {
        zan.put(&format!("/messages/{message}/pin"), Value::Null).await.ok(200);
    }
    // One that they marked, and one from their message.
    for (who, message, line) in [(zan, &theirs, "as zanzibar said"), (ann, &root, "zanzibar was")] {
        let body = json!({ "line": line });
        who.put(&format!("/messages/{message}/decision"), body).await.ok(200);
    }
    // One that they wrote, one from their message, one that they have, and one that they did.
    let tasks = format!("/channels/{channel}/tasks");
    let given = json!({ "title": "greet zanzibar", "assigned_to": ann.id });
    zan.post(&tasks, given).await.ok(201);
    let copied = json!({ "title": "zanzibar was here", "message_id": root });
    ann.post(&tasks, copied).await.ok(201);
    for title in ["paint", "sweep"] {
        let body = json!({ "title": title, "assigned_to": zan.id });
        ann.post(&tasks, body).await.ok(201);
    }
    let list = zan.get(&tasks).await.ok(200);
    let sweep = list["tasks"].as_array().unwrap().iter().find(|t| t["title"] == "sweep").unwrap();
    let done = json!({ "version": sweep["version"], "done": true });
    zan.patch(&format!("/tasks/{}", text(&sweep["id"])), done).await.ok(200);
    zan.post(&format!("/channels/{channel}/counters"), json!({ "name": "x" })).await.ok(201);
    zan.put(&format!("/channels/{voice}/picks/me"), Value::Null).await.ok(200);
    picks::choose(zan, &voice, "Zanzibar's film").await.ok(200);
    // What they said, by hand and from a message, and what they saved about someone else.
    let quotes = format!("/servers/{id}/quotes");
    let typed = json!({ "user_id": zan.id, "body": "I am Zanzibar" });
    zan.post(&quotes, typed.clone()).await.ok(201);
    ann.post(&quotes, typed).await.ok(201);
    ann.put(&format!("/messages/{root}/quote"), Value::Null).await.ok(200);
    zan.put(&format!("/messages/{theirs}/quote"), Value::Null).await.ok(200);
    let typed = json!({ "user_id": ann.id, "body": "typed" });
    let question = zan.post(&quotes, typed.clone()).await.ok(201)["question_id"].clone();
    zan.post(&quotes, typed).await.ok(201);
    sqlx::query("UPDATE quote_questions SET asked_at = asked_at - interval '10 seconds'")
        .execute(&server.db)
        .await
        .unwrap();
    ann.put(&format!("/quotes/{}/answer", text(&question)), json!({ "yes": true })).await.ok(204);
    zan.put(&format!("/channels/{channel}/read"), json!({ "seq": 1000 })).await.ok(204);
    let level = json!({ "level": "all" });
    zan.put(&format!("/channels/{channel}/notifications"), level).await.ok(204);

    // A day of theirs, and the message about it.
    ann.patch(&format!("/servers/{id}"), json!({ "celebrations_channel_id": channel }))
        .await
        .ok(204);
    let day = json!({ "month": 5, "day": 4, "words": "Zanzibar" });
    zan.post(&format!("/servers/{id}/celebrations/days"), day).await.ok(201);
    let today = Date::from_calendar_date(2030, Month::May, 4).unwrap();
    celebrations::celebrate(&server.db, "UTC", today).await.unwrap();

    // An answer of the AI that was given what they wrote.
    sqlx::raw_sql(
        "UPDATE channels c SET ai_allowed_by = m.author_id, ai_since = now(), ai_since_seq = 0
         FROM messages m WHERE m.channel_id = c.id AND m.body = 'zanzibar again';
         INSERT INTO messages
                 (id, channel_id, seq, thread_root_id, kind, by_id, body, nonce)
             SELECT gen_random_uuid(), channel_id, 1000000, thread_root_id, 'ai_answer', author_id,
                 'An AI answered.', gen_random_uuid()
             FROM messages WHERE body = 'zanzibar again';
         INSERT INTO ai_answers (message_id, question_id, text, cut_off)
             SELECT a.id, q.id, 'zanzibar asked', false FROM messages a, messages q
             WHERE a.kind = 'ai_answer' AND q.body = 'zanzibar again';
         INSERT INTO ai_given (answer_id, message_id) SELECT message_id, question_id FROM ai_answers",
    )
    .execute(&server.db)
    .await
    .unwrap();
    zan.patch("/me/games", json!({ "add": [{ "name": "Zanzibar" }] })).await.ok(204);

    // One file in a message, and one that was not sent yet.
    let mut files = Vec::new();
    for name in ["zanzibar.txt", "zanzibar 2.txt"] {
        let file = zan.announce(channel, name, 5).await;
        assert_eq!(zan.upload(&file, b"hello".to_vec()).await, 204);
        let words = json!({ "words": "zanzibar in a picture" });
        zan.put(&format!("/files/{file}/words"), words).await.ok(204);
        files.push(file);
    }
    let shared = json!({ "body": "a zanzibar file", "file_ids": [files[0]] });
    let shared = text(&zan.post_message(channel, shared).await.ok(201)["id"]);
    zan.post_message(channel, json!({ "roll": "d6 zanzibar" })).await.ok(201);
    // New versions: one of that file, which is hidden with it later, and two of another. One of
    // the lines about those is hidden by itself.
    let new_version = async |old: &str| {
        let file = zan.announce(channel, "zanzibar 3.txt", 5).await;
        assert_eq!(zan.upload(&file, b"hello".to_vec()).await, 204);
        let body = json!({ "file_id": file, "nonce": Uuid::new_v4() });
        let line = zan.post(&format!("/files/{old}/versions"), body).await.ok(201);
        (file, text(&line["id"]))
    };
    new_version(&files[0]).await;
    let other = zan.announce(channel, "zanzibar 4.txt", 5).await;
    assert_eq!(zan.upload(&other, b"hello".to_vec()).await, 204);
    zan.post_message(channel, json!({ "file_ids": [other] })).await.ok(201);
    let (other, hidden_line) = new_version(&other).await;
    new_version(&other).await;
    // Of one that stays, so that it also has a name of its own.
    let cleared = json!({ "file_ids": [other] });
    zan.post(&format!("/servers/{id}/space/clearings"), cleared).await.ok(200);

    let mut theirs = plan(&voice, "Zanzibar's night", 2);
    theirs["words"] = json!("Zanzibar brings food");
    make(zan, id, theirs).await.ok(201);
    let mut stream = plan(&voice, "Zanzibar streams", 2);
    stream["is_stream"] = json!(true);
    make(zan, id, stream).await.ok(201);
    let event = text(&make(ann, id, plan(&voice, "Raid", 2)).await.ok(201)["id"]);
    zan.put(&format!("/events/{event}/answer"), json!({ "coming": true })).await.ok(200);
    ann.put(&format!("/events/{event}"), plan(&voice, "Raid", 3)).await.ok(200);
    zan.delete(&format!("/events/{event}")).await.ok(204);
    // Two pairs: the older account of the two has the lower id.
    let mut zans = Device::first(zan.clone()).await;
    direct::back_up(&zans).await;
    Device::first(ann.clone()).await;
    let cy = server.join(ann, id, "cy").await;
    let cys = Device::first(cy.clone()).await;
    zans.pair_with(ann).await;
    let pair = zans.pair_with(&cy).await;
    accept(&cys, &pair).await;
    let mut calling = Phone::private(zan, &pair).await;
    calling.join().await;
    calling.hear_of("call_create_group").await;

    // Someone else's video that they paused.
    let video = videos::start(ann, &voice, "").await;
    videos::Viewer::new(zan, &video).await.set(1, false, 5000).await.ok(200);
    // A picture of someone else that they put on the wall, and one of their own.
    for person in [ann, zan] {
        let picture = person.announce(channel, "a.png", 5).await;
        assert_eq!(person.upload(&picture, b"hello".to_vec()).await, 204);
        let sent = person.post_message(channel, json!({ "file_ids": [picture] })).await.ok(201);
        let wall = format!("/messages/{}/wall", text(&sent["id"]));
        zan.put(&wall, json!({ "up": true })).await.ok(200);
    }

    zan.invite(id).await;
    let bob = server.join(ann, id, "bob").await;
    share_costs(ann, zan, &bob, channel).await;

    // A report about them, about a message that is hidden now, one from private messages, and
    // one that they sent and one that they dealt with.
    let reports = format!("/servers/{id}/reports");
    let words = "zanzibar again";
    let body = json!({ "message_id": shared, "reason": "spam", "words": words });
    let code = text(&bob.post(&reports, body).await.ok(201)["code"]);
    let close = json!({ "outcome": "acted", "note": "zanzibar did it" });
    ann.post(&format!("{reports}/{code}/close"), close.clone()).await.ok(204);
    ann.post(&format!("{reports}/{code}/reopen"), json!({})).await.ok(204);
    ann.put(&format!("{reports}/{code}/hidden"), json!({})).await.ok(204);
    let poll = json!({ "answers": ["zanzibar", "home"], "several": false, "minutes": 60 });
    let ask = json!({ "spots": spots, "spot": 0, "channel_id": voice });
    let mut messages = vec![filled, hidden_line];
    let vote = json!({ "games": ["zanzibar", "Rust"], "times": [in_hours(48)],
        "channel_id": voice, "ends_at": in_hours(24) });
    for body in [
        json!({ "roll": "d6 zanzibar" }),
        json!({ "body": "Where to?", "poll": poll }),
        json!({ "game_vote": vote }),
        json!({ "body": "a game", "players": ask }),
    ] {
        messages.push(text(&zan.post_message(channel, body).await.ok(201)["id"]));
    }
    for message in messages {
        let body = json!({ "message_id": message, "reason": "spam" });
        let code = text(&bob.post(&reports, body).await.ok(201)["code"]);
        ann.put(&format!("{reports}/{code}/hidden"), json!({})).await.ok(204);
    }
    let body = json!({ "user_id": zan.id, "reason": "threats", "from_private_messages": true,
        "excerpt": ["zanzibar is coming"] });
    bob.post(&reports, body).await.ok(201);
    let body = json!({ "user_id": bob.id, "reason": "other", "words": "zanzibar saw it" });
    let code = text(&zan.post(&reports, body).await.ok(201)["code"]);
    zan.put(&format!("{reports}/{code}/taken"), json!({})).await.ok(204);
    let close = json!({ "outcome": "acted" });
    zan.post(&format!("{reports}/{code}/close"), close).await.ok(204);
    let body = json!({ "user_id": bob.id, "reason": "other", "words": "something else" });
    let code = text(&ann.post(&reports, body).await.ok(201)["code"]);
    let why = json!({ "reason": "harm_to_child" });
    zan.post(&format!("{reports}/{code}/pass-on"), why).await.ok(204);
    let why = json!({ "minutes": 5, "reason": "spam" });
    zan.put(&format!("/servers/{id}/timeouts/{}", bob.id), why).await.ok(200);
    let mute = format!("/channels/{voice}/call/members/{}/mute", bob.id);
    zan.put(&mute, Value::Null).await.ok(204);
    // Before they block each other, because a badge then counts as refused.
    let badge = json!({ "emoji": "🧭", "name": "Lost again" });
    let badge = text(&ann.post(&format!("/servers/{id}/badges"), badge).await.ok(201)["id"]);
    for (from, to, reason) in [(ann, zan, "zanzibar got lost"), (zan, ann, "for the map")] {
        let path = format!("/servers/{id}/members/{}/badges/{badge}", to.id);
        from.put(&path, json!({ "reason": reason })).await.ok(204);
    }
    for (person, blocked) in [(zan, ann), (ann, zan)] {
        let block = format!("/me/whispers/blocked/{}", blocked.id);
        person.put(&block, Value::Null).await.ok(204);
    }
    // A friend with an older account and one with a newer one, and requests in both directions.
    sqlx::query(
        "INSERT INTO friends (low, high) SELECT least(id, $1), greatest(id, $1) FROM users
         WHERE id <> $1",
    )
    .bind(zan.id.parse::<Uuid>().unwrap())
    .execute(&server.db)
    .await
    .unwrap();
    sqlx::query("INSERT INTO game_server_restarts VALUES ('island', $1, $2)")
        .bind(id.parse::<Uuid>().unwrap())
        .bind(zan.id.parse::<Uuid>().unwrap())
        .execute(&server.db)
        .await
        .unwrap();
    let eve = server.join(ann, id, "eve").await;
    let fay = server.join(ann, id, "fay").await;
    zan.put(&format!("/me/friends/{}", eve.id), Value::Null).await.ok(204);
    fay.put(&format!("/me/friends/{}", zan.id), Value::Null).await.ok(204);
    zan.put(&format!("/me/stream-follows/{}", eve.id), Value::Null).await.ok(204);
    fay.put(&format!("/me/stream-follows/{}", zan.id), Value::Null).await.ok(204);
    let deny = json!({ "deny": ["speak"] });
    let exception = format!("/channels/{voice}/overrides/members/{}", zan.id);
    ann.put(&exception, deny).await.ok(204);
    let group = ann.post(&format!("/servers/{id}/groups"), json!({ "name": "g" })).await.ok(201);
    let made = json!({ "name": "x", "kind": "voice", "group_id": group["id"], "temporary": {} });
    zan.post(&format!("/servers/{id}/channels"), made).await.ok(201);
    // They are in a team, and asked someone else to join it.
    sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
        "INSERT INTO teams (channel_id, split_from)
             SELECT t.channel_id, '{voice}' FROM temporary_channels t;
         INSERT INTO team_people (team_id, user_id) SELECT channel_id, '{0}' FROM teams;
         INSERT INTO team_people SELECT channel_id, '{1}', '{0}', now() FROM teams;
         INSERT INTO timers VALUES ('{voice}', '{0}', 'zanzibar', now(), 60, 0, 1,
             now() + interval '1 hour', '{0}', now())",
        zan.id, eve.id
    )))
    .execute(&server.db)
    .await
    .unwrap();
    let cat = server.join(ann, id, "cat").await;
    zan.put(&format!("/servers/{id}/bans/{}", cat.id), json!({ "reason": "spam" })).await.ok(204);

    for person in [ann, zan] {
        stats::join_in(person, id).await;
        stats::add_own(&server.db, person, this_month(), 60).await;
    }
    stats::add_game(&server.db, id, this_month(), "Trains", 120, &[ann, zan]).await;
    let call = ann.voice_channel(id).await;
    stats::add_call(&server.db, &call, 60, &[ann, zan]).await;

    // One tournament of their own, and one of someone else that they play in.
    for (maker, title) in [(zan, "Zanzibar's cup"), (ann, "Cup")] {
        let team = if maker.id == zan.id { "Zanzibar's team" } else { "Team" };
        let entrants = json!([{ "user_ids": [zan.id] }, { "name": team }]);
        let body = json!({ "title": title, "kind": "knockout", "entrants": entrants });
        maker.post(&format!("/channels/{channel}/tournaments"), body).await.ok(201);
    }
    // Someone they invited waits to be let in, and they wait somewhere else.
    let checks = json!({ "has_rules": false, "needs_approval": true, "question": "Who are you?" });
    ann.put(&format!("/servers/{id}/newcomer-checks"), checks.clone()).await.ok(204);
    let body = json!({ "invite": zan.invite(id).await, "username": "dora", "password": PASSWORD });
    server.anyone().post("/register", body).await.ok(201);
    let (third, _) = ann.create_server().await;
    ann.put(&format!("/servers/{third}/newcomer-checks"), checks).await.ok(204);
    let body = json!({ "code": ann.invite(&third).await, "knows_checks": true });
    zan.post("/invites/accept", body).await.ok(200);
    let body = json!({ "answer": "Zanzibar" });
    zan.post(&format!("/servers/{third}/joining/request"), body).await.ok(200);

    // They keep order, or this would stop the rest of what they do here.
    zan.post(&format!("/servers/{id}/lockdown"), json!({ "minutes": 5 })).await.ok(201);

    // A game club that they started, with a talk that they opened and a part that they finished.
    let parts = json!([{ "name": "Zanzibar's castle" }, {}]);
    let club = json!({ "title": "Zanzibar's game", "parts": parts });
    let club = zan.post(&format!("/channels/{channel}/clubs"), club).await.ok(201);
    let about = json!({ "body": "zanzibar", "club_part_id": club["parts"][0]["id"] });
    let said = zan.post_message(channel, about).await.ok(201);
    let talk = format!("/messages/{}/talk", text(&said["thread_root_id"]));
    zan.put(&talk, json!({ "open": true })).await.ok(204);
    let part = format!("/club-parts/{}/finished", text(&club["parts"][1]["id"]));
    zan.put(&part, json!({ "finished": true })).await.ok(200);
    // Something that they opened and wrote about, and one where they are in charge.
    let role = ann.give_role(id, zan, json!([])).await;
    for (opener, in_charge) in [(zan, ann), (ann, zan)] {
        let body = json!({ "line": "x", "role_id": role, "in_charge": in_charge.id,
            "nonce": Uuid::new_v4() });
        let made = opener.post(&format!("/servers/{id}/incidents"), body).await.ok(201);
        let entries = format!("/incidents/{}/entries", text(&made["id"]));
        zan.post(&entries, json!({ "words": "zanzibar looked" })).await.ok(201);
    }

    // What was done to them, in a server that they are not in any more.
    let (other, slow) = ann.create_server().await;
    let code = ann.invite(&other).await;
    zan.post("/invites/accept", json!({ "code": code })).await.ok(200);
    let slow_mode = json!({ "slow_mode_seconds": 60 });
    ann.patch(&format!("/channels/{slow}"), slow_mode).await.ok(204);
    zan.say(&slow, "zanzibar").await;
    // They deleted what others wrote, and others deleted this.
    for (who, server, whose) in [(zan, id, &bob), (ann, &other, zan)] {
        let path = format!("/servers/{server}/written/{}/delete", whose.id);
        who.post(&path, json!({ "id": Uuid::new_v4(), "hours": 1 })).await.ok(200);
    }
    let voice = ann.voice_channel(&other).await;
    let mute = format!("/channels/{voice}/call/members/{}/mute", zan.id);
    ann.put(&mute, Value::Null).await.ok(204);
    let why = json!({ "minutes": 5, "reason": "zanzibar was rude" });
    ann.put(&format!("/servers/{other}/timeouts/{}", zan.id), why).await.ok(200);
    let why = json!({ "reason": "zanzibar was rude" });
    for _ in 0..2 {
        ann.put(&format!("/servers/{other}/bans/{}", zan.id), why.clone()).await.ok(204);
    }
    sqlx::query(
        "INSERT INTO takeovers (term, machine, at, planned, copied_until, place, user_id)
         VALUES (1, 2, now(), true, now(), '0/1', $1)",
    )
    .bind(zan.id.parse::<Uuid>().unwrap())
    .execute(&server.db)
    .await
    .unwrap();
    // As if the host had untied everyone, and they were not back yet.
    for query in [
        "INSERT INTO login_ties (user_id, issuer, subject)
         VALUES ($1, 'https://login.example.org', 'zanzibar')",
        "INSERT INTO tie_codes (user_id, code_hash, expires_at)
         VALUES ($1, 'x', now() + interval '1 day')",
    ] {
        let query = sqlx::query(query).bind(zan.id.parse::<Uuid>().unwrap());
        query.execute(&server.db).await.unwrap();
    }
    // In one server they stand in and can take it back. In the other one, it is Ann.
    for (server_id, one, two) in [(id, &ann.id, &zan.id), (&other, &zan.id, &ann.id)] {
        for query in [
            "INSERT INTO stand_ins (server_id, owner_id, stand_in_id, phase, days)
             VALUES ($1, $2, $3, 'waiting', 30)",
            "INSERT INTO owner_changes (server_id, new_owner_id, old_owner_id, by_host)
             VALUES ($1, $2, $3, false)",
        ] {
            let mut query = sqlx::query(query);
            for value in [server_id, one, two] {
                query = query.bind(value.parse::<Uuid>().unwrap());
            }
            query.execute(&server.db).await.unwrap();
        }
    }
    sqlx::query("UPDATE sessions SET device_name = 'zanzibar' WHERE user_id = $1")
        .bind(zan.id.parse::<Uuid>().unwrap())
        .execute(&server.db)
        .await
        .unwrap();
}

async fn share_costs(ann: &Client, zan: &Client, bob: &Client, channel: &str) {
    let body = json!({ "name": "Zanzibar's list", "currency": "EUR", "people": [ann.id, bob.id] });
    let list = text(&zan.post(&format!("/channels/{channel}/costs"), body).await.ok(201)["id"]);
    let path = format!("/costs/{list}");
    ann.put(&format!("{path}/join"), Value::Null).await.ok(200);
    let both = json!([{ "user_id": ann.id }, { "user_id": zan.id }]);
    let day = time::OffsetDateTime::now_utc().date().to_string();
    for (who, paid_by, what) in [(zan, ann, "zanzibar's pizza"), (ann, zan, "drinks")] {
        let body = json!({ "what": what, "amount": 1000, "paid_by": paid_by.id,
            "shared_by": both, "day": day });
        let entry = text(&who.post(&format!("{path}/entries"), body).await.ok(201)["id"]);
        if who.id == zan.id {
            let words = json!({ "words": "zanzibar was not there" });
            zan.put(&format!("{path}/entries/{entry}/objection"), words).await.ok(200);
        }
    }
    for (from, to) in [(ann, zan), (zan, ann)] {
        let body = json!({ "from": from.id, "to": to.id, "amount": 5 });
        zan.post(&format!("{path}/payments"), body).await.ok(201);
    }
}

#[sqlx::test]
async fn nothing_about_the_person_is_left(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let zan = server.join(&ann, &id, NAME).await;
    fill(&server, &ann, &zan, &id, &channel).await;

    let traces = [NAME, zan.id.as_str()];
    let about: BTreeSet<String> = ABOUT_PEOPLE.iter().map(|(c, _)| c.to_string()).collect();
    assert_eq!(holding(&db, &traces).await, about, "`fill` has to cover every listed column");

    delete(&zan).await;
    wait_until_gone(&db).await;
    // Only what someone else wrote, and its search index.
    let others_words = ["messages.body", "messages.search"].map(str::to_owned).into();
    assert_eq!(holding(&db, &traces).await, others_words);
    let kept: Vec<String> =
        sqlx::query_scalar("SELECT body FROM messages WHERE body <> '' ORDER BY seq")
            .fetch_all(&db)
            .await
            .unwrap();
    let ask = format!("ask zanzibar, <@{}>", zan.id);
    let anns_vote = format!("a game of {}, Rust", ann.id);
    assert_eq!(
        kept,
        ["a thread", &ask, "a poll", "Finish the last dungeon", "a game", "a raid", &anns_vote]
    );
    // Their vote went with everything in it, and what they chose went from the other one.
    let left: (i64, i64, i64) = sqlx::query_as(
        "SELECT (SELECT count(*) FROM game_votes), (SELECT count(*) FROM game_vote_options),
             (SELECT count(*) FROM game_vote_choices)",
    )
    .fetch_one(&db)
    .await
    .unwrap();
    assert_eq!(left, (1, 3, 0));
    // They are in for nothing any more, and what they asked for went with everyone in it.
    let left: Vec<Uuid> =
        sqlx::query_scalar("SELECT user_id FROM player_ask_people").fetch_all(&db).await.unwrap();
    assert_eq!(left, [ann.id.parse::<Uuid>().unwrap(); 2]);
    // The spot that they had is open again, and only Ann waits for one.
    let left: Vec<(Uuid, Option<Uuid>)> = sqlx::query_as(
        "SELECT b.user_id, n.freed_by FROM spot_standbys b JOIN spot_notices n ON n.standby_id = b.id",
    )
    .fetch_all(&db)
    .await
    .unwrap();
    assert_eq!(left, [(ann.id.parse().unwrap(), None)]);
    // Their poll went with its votes, and their vote went from the other one.
    let left: Vec<(i64, i64)> = sqlx::query_as(
        "SELECT (SELECT count(*) FROM poll_answers), (SELECT count(*) FROM poll_votes)
         FROM polls",
    )
    .fetch_all(&db)
    .await
    .unwrap();
    assert_eq!(left, [(2, 0)]);
    // The same for the two questions about free times.
    let left: Vec<i64> =
        sqlx::query_scalar("SELECT (SELECT count(*) FROM free_time_answers) FROM free_times")
            .fetch_all(&db)
            .await
            .unwrap();
    assert_eq!(left, [0]);
    // Ann's picture is still on the wall. Hers is the only file left, so it goes last.
    let on_wall: Vec<(Option<Uuid>, Uuid)> = sqlx::query_as(
        "SELECT w.put_by, f.message_id FROM wall w JOIN files f ON f.id = w.file_id",
    )
    .fetch_all(&db)
    .await
    .unwrap();
    assert_eq!((on_wall.len(), on_wall[0].0), (1, None));
    ann.delete(&format!("/messages/{}", on_wall[0].1)).await.ok(204);
    wait_until_empty(&server.files).await;
    let page = ann.get(&format!("/servers/{id}/quotes")).await.ok(200);
    let quotes = page["quotes"].as_array().unwrap();
    let left: Vec<&Value> = quotes.iter().map(|quote| &quote["body"]).collect();
    assert_eq!(left, ["typed", "a thread"]);
    for quote in quotes {
        assert_eq!(quote["saved_by"], json!(Uuid::nil()));
        assert_eq!(quote["saved_by_name"], "Deleted account");
    }

    // Ann's time stays, and the total of the game. A call with one name left is gone.
    for (table, left) in [
        ("stats_people", 1),
        ("stats_own", 1),
        ("stats_games", 1),
        ("stats_players", 1),
        ("stats_calls", 0),
        ("stats_call_people", 0),
    ] {
        assert_eq!(stats::count(&db, table).await, left, "{table}");
    }

    // The game club stays for the others, without a name.
    let clubs = ann.get(&format!("/servers/{id}/clubs")).await.ok(200);
    assert_eq!((&clubs[0]["title"], &clubs[0]["people"]), (&json!(""), &json!(0)));

    // Theirs is gone, and the one that they called off stays that way.
    let events = ann.get(&format!("/servers/{id}/events")).await.ok(200);
    assert_eq!(events.as_array().unwrap().len(), 1, "{events}");
    assert_eq!((&events[0]["people"], &events[0]["called_off"]), (&json!([]), &json!(true)));
    assert_eq!(events[0]["called_off_by"], Value::Null);

    // What they did to others still holds, and the log keeps both.
    let limits: i64 =
        sqlx::query_scalar("SELECT (SELECT count(*) FROM bans) + (SELECT count(*) FROM timeouts)")
            .fetch_one(&db)
            .await
            .unwrap();
    assert_eq!(limits, 2);
    // The timelines still say that something was there.
    let words: Vec<String> =
        sqlx::query_scalar("SELECT words FROM incident_entries WHERE kind = 'words'")
            .fetch_all(&db)
            .await
            .unwrap();
    assert_eq!(words, ["", ""]);
    // Their message is not pinned any more. What they pinned of someone else's still is.
    let pins = ann.get(&format!("/channels/{channel}/pins")).await.ok(200);
    assert_eq!(pins["pins"].as_array().unwrap().len(), 1);
    assert_eq!(pins["pins"][0]["message"]["body"], "a thread");
    assert_eq!(pins["pins"][0]["pinned_by"], json!(Uuid::nil()));
    assert_eq!(pins["pins"][0]["pinned_by_name"], "Deleted account");
    let voice = ann.voice_channel(&id).await;
    let boards = ann.get(&format!("/channels/{voice}/boards")).await.ok(200);
    assert_eq!((&boards[0]["name"], &boards[0]["opened_by"]), (&json!("Board"), &Value::Null));
    assert_eq!(boards[0]["background"], Value::Null);
    // The decisions stay too, without what they wrote.
    let list = ann.get(&format!("/channels/{channel}/decisions")).await.ok(200);
    let list = &list["decisions"];
    assert_eq!((&list[0]["line"], &list[0]["message"]), (&json!(""), &Value::Null));
    assert_eq!(list[0]["marked_by"], json!(ann.id));
    assert_eq!((&list[1]["line"], &list[1]["message"]["body"]), (&json!(""), &json!("a thread")));
    assert_eq!(list[1]["marked_by"], json!(Uuid::nil()));
    assert_eq!(list[1]["marked_by_name"], "Deleted account");
    assert_eq!(list[1]["message"]["decision"]["marked_by_name"], "Deleted account");
    // The tasks stay, without them and without what they wrote.
    let open = ann.get(&format!("/channels/{channel}/tasks")).await.ok(200);
    let open: Vec<_> = open["tasks"].as_array().unwrap().iter().collect();
    let titles: Vec<_> = open.iter().map(|task| &task["title"]).collect();
    assert_eq!(titles, ["", "", "paint"]);
    assert_eq!(open[0]["made_by_name"], "Deleted account");
    assert_eq!(open[0]["assigned_to"], json!(ann.id));
    assert_eq!((&open[1]["message_id"], &open[1]["message_deleted"]), (&Value::Null, &json!(true)));
    assert_eq!(open[2]["assigned_to"], Value::Null);
    let done = ann.get(&format!("/channels/{channel}/tasks/done")).await.ok(200);
    assert_eq!(done["tasks"][0]["assigned_to"], Value::Null);
    let log = ann.get(&format!("/servers/{id}/log?action=member_banned")).await.ok(200);
    let entry = &log["entries"][0];
    assert_eq!((&entry["actor_id"], &entry["by_server"]), (&Value::Null, &json!(false)));
    assert_eq!(entry["details"]["reason"], "spam");
}

#[sqlx::test]
async fn the_log_forgets_who_someone_was(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let zan = server.join(&ann, &id, NAME).await;
    ann.give_role(&id, &zan, json!(["create_invites"])).await;
    let bob = server.join(&zan, &id, "bob").await;
    let timeout = format!("/servers/{id}/timeouts/{}", zan.id);
    for _ in 0..2 {
        let why = json!({ "minutes": 5, "reason": "zanzibar was rude" });
        ann.put(&timeout, why).await.ok(200);
    }
    ann.delete(&timeout).await.ok(204);
    let log = format!("/servers/{id}/log");
    let before = ann.get(&log).await.ok(200);
    assert!(before.to_string().contains(NAME));

    delete(&zan).await;
    wait_until_gone(&db).await;
    let after = ann.get(&log).await.ok(200);
    assert!(
        !after.to_string().to_lowercase().contains(NAME) && !after.to_string().contains(&zan.id)
    );
    // Going this way adds nothing, and what was there stays without them.
    let (old, new) = (&before["entries"], &after["entries"]);
    assert_eq!(old.as_array().unwrap().len(), new.as_array().unwrap().len());
    let of = |action: &str, actor: &Value| {
        let found = new.as_array().unwrap().iter().filter(|e| e["action"] == action);
        found.filter(|e| e["actor_id"] == *actor).cloned().collect::<Vec<_>>()
    };
    let joined = of("member_joined", &json!(bob.id));
    assert_eq!((joined.len(), &joined[0]["user_id"]), (1, &Value::Null));
    let gone = of("member_joined", &Value::Null);
    assert_eq!((gone.len(), &gone[0]["by_server"]), (1, &json!(false)));
}

#[sqlx::test]
async fn threads_still_make_sense(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let root = text(&bob.say(&channel, "who comes?").await["id"]);
    bob.say(&channel, "nobody answers this").await;
    let reply = json!({ "body": "me", "thread_root_id": root });
    ann.post_message(&channel, reply).await.ok(201);

    delete(&bob).await;
    wait_until_gone(&db).await;
    let page = ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert_eq!(page["messages"].as_array().unwrap().len(), 1);
    let left = &page["messages"][0];
    assert_eq!(left["deleted"], true);
    assert_eq!(left["author_id"], json!(Uuid::nil()));
    assert_eq!(
        (&left["author_name"], &left["author_username"]),
        (&json!("Deleted account"), &json!(""))
    );
    assert_eq!(left["reply_count"], 1);
    let replies = ann.get(&format!("/messages/{root}/replies")).await.ok(200);
    assert_eq!(replies["messages"][0]["body"], "me");
    let threads = ann.get(&format!("/servers/{id}/threads")).await.ok(200);
    assert_eq!(threads["threads"][0]["root"]["author_name"], "Deleted account");
    ann.delete(&format!("/messages/{root}")).await.ok(204);
}

#[sqlx::test]
async fn deleting_needs_the_password_and_ends_the_account_at_once(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let phone = server.sign_in("bob").await;
    let wrong = json!({ "password": "not the password" });
    bob.post("/me/delete", wrong.clone()).await.ok(403);
    server.anyone().post("/me/delete", json!({ "password": PASSWORD })).await.ok(401);
    bob.get("/me").await.ok(200);

    let mut live = phone.live(json!({})).await;
    live.next_of("ready").await;
    delete(&bob).await;
    for device in [&bob, &phone] {
        device.get("/me").await.ok(401);
    }
    // The other device hears why it was signed out.
    assert_eq!(live.next().await, 4002);
    let old = json!({ "username": "bob", "password": PASSWORD });
    server.anyone().post("/sign-in", old).await.ok(401);

    // Someone else can have the name, and gets nothing with it.
    let another = server.join(&ann, &id, "bob").await;
    assert_ne!(another.id, bob.id);

    // Guessing is cut off.
    for _ in 0..5 {
        another.post("/me/delete", wrong.clone()).await.ok(403);
    }
    another.post("/me/delete", wrong).await.ok(429);
}

#[sqlx::test]
async fn nobody_can_sign_in_while_the_messages_are_being_erased(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    server.join(&ann, &id, "bob").await;
    // Only the first step, as if the server had stopped right after it.
    let account = deletion::look_up(&db, "bob").await.unwrap();
    deletion::close(&db, account.id, &account.password_hash, None).await.unwrap();
    let name: String = sqlx::query_scalar("SELECT username FROM users WHERE being_deleted")
        .fetch_one(&db)
        .await
        .unwrap();
    for username in ["bob", &name] {
        for password in [PASSWORD, ""] {
            let body = json!({ "username": username, "password": password });
            server.anyone().post("/sign-in", body).await.ok(401);
        }
    }
    let invite = ann.invite(&id).await;
    let body = json!({ "invite": invite, "username": name, "password": PASSWORD });
    server.anyone().post("/register", body).await.ok(400);
    // It cannot be started twice.
    assert!(deletion::close(&db, account.id, "", None).await.is_err());

    // A server that starts again finishes the work.
    drop(server);
    let _server = TestServer::start(db.clone()).await;
    wait_until_gone(&db).await;
}

#[sqlx::test]
async fn an_owner_and_the_last_administrator_cannot_go(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let body = json!({ "password": PASSWORD });
    let refused = ann.post("/me/delete", body.clone()).await.ok(409);
    assert!(text(&refused["error"]["message"]).contains("last account"), "{refused}");

    server.admin("cat").await;
    let refused = ann.post("/me/delete", body).await.ok(409);
    assert!(text(&refused["error"]["message"]).contains("you own"), "{refused}");
    ann.get(&format!("/servers/{id}")).await.ok(200);

    ann.give_server(&id, &bob.id).await.ok(204);
    delete(&ann).await;
    assert_eq!(bob.get(&format!("/servers/{id}")).await.ok(200)["owner_id"], json!(bob.id));
}

#[sqlx::test]
async fn the_last_two_administrators_cannot_both_go(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let (ann, bob) = (server.admin("ann").await, server.admin("bob").await);
    let body = json!({ "password": PASSWORD });
    let (a, b) = tokio::join!(ann.post("/me/delete", body.clone()), bob.post("/me/delete", body));
    let mut statuses = [a.status, b.status];
    statuses.sort();
    assert_eq!(statuses, [204, 409]);
}

#[sqlx::test]
async fn others_are_told_to_load_the_server_again(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    bob.say(&channel, "hello").await;
    let seq = ann.get(&format!("/servers/{id}")).await.ok(200)["seq"].clone();
    let mut live = ann.live(json!({ (id.as_str()): seq })).await;
    live.next_of("ready").await;

    delete(&bob).await;
    // Whether "left" still arrives depends on which is faster.
    let told = loop {
        let message = live.next().await;
        if message["type"] == "resync" {
            break message;
        }
        assert_eq!(message["kind"], "member_left", "{message}");
    };
    assert_eq!(told["server_id"], json!(id));
    wait_until_gone(&db).await;
    // An app that was away hears it too, and nobody's id.
    let mut away = ann.live(json!({ (id.as_str()): 0 })).await;
    away.next_of("ready").await;
    let page = ann.get(&format!("/channels/{channel}/messages")).await.ok(200);
    assert_eq!(page["messages"], json!([]));
    let mut told = false;
    while !told {
        let message = away.next().await;
        assert!(!message.to_string().contains(&bob.id), "{message}");
        told = message["type"] == "resync";
    }
}

#[sqlx::test]
async fn years_of_messages_go_in_every_server(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let (other, elsewhere) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let code = ann.invite(&other).await;
    bob.post("/invites/accept", json!({ "code": code })).await.ok(200);
    for channel in [channel, elsewhere] {
        // More than fit in one step. Their place in the order does not matter here.
        sqlx::query(
            "INSERT INTO messages (id, channel_id, seq, author_id, body, nonce)
             SELECT gen_random_uuid(), $1, n, $2, 'hello', gen_random_uuid()
             FROM generate_series(1, 1200) n",
        )
        .bind(channel.parse::<Uuid>().unwrap())
        .bind(bob.id.parse::<Uuid>().unwrap())
        .execute(&db)
        .await
        .unwrap();
    }
    // They have left one of the servers before.
    bob.delete(&format!("/servers/{other}/members/{}", bob.id)).await.ok(204);
    delete(&bob).await;
    wait_until_gone(&db).await;
    let left: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM messages WHERE body <> '' OR author_id IS NOT NULL",
    )
    .fetch_one(&db)
    .await
    .unwrap();
    assert_eq!(left, 0);
}

/// Each of these must be refused, or be erased too.
#[sqlx::test]
async fn nothing_slips_in_at_the_same_moment(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let (other, _) = ann.create_server().await;
    for round in 0..8u64 {
        let bob = server.join(&ann, &id, "bob").await;
        let code = ann.invite(&other).await;
        let say = |n: i32| {
            let (bob, channel) = (bob.clone(), channel.clone());
            async move {
                let body = json!({ "body": format!("hello {n}") });
                let status = bob.post_message(&channel, body).await.status;
                assert!([201, 401, 404].contains(&status), "{status}");
            }
        };
        let share = async {
            let body = json!({ "name": "a.txt", "size": 5 });
            let reply = bob.post(&format!("/channels/{channel}/files"), body).await;
            assert!([201, 401, 404].contains(&reply.status), "{}", reply.status);
            if reply.status == 201 {
                let status = bob.upload(&text(&reply.body["id"]), b"hello".to_vec()).await;
                assert!([204, 401, 404].contains(&status), "{status}");
            }
        };
        let join = async {
            let status = bob.post("/invites/accept", json!({ "code": code })).await.status;
            assert!([200, 401].contains(&status), "{status}");
        };
        let invite = async {
            let status = bob.post(&format!("/servers/{id}/invites"), json!({})).await.status;
            assert!([201, 401, 403, 404].contains(&status), "{status}");
        };
        let go = async {
            tokio::time::sleep(Duration::from_millis(round * 3)).await;
            let body = json!({ "password": PASSWORD });
            let mut status = bob.post("/me/delete", body.clone()).await.status;
            while status == 409 {
                // They joined the other server at that very moment.
                status = bob.post("/me/delete", body.clone()).await.status;
            }
            assert_eq!(status, 204);
        };
        let block = async {
            let path = format!("/me/whispers/blocked/{}", ann.id);
            let status = bob.put(&path, Value::Null).await.status;
            assert!([204, 401].contains(&status), "{status}");
        };
        // A name that comes too late must not replace "Deleted account".
        let rename = async {
            for n in 0..6 {
                let body = json!({ "display_name": format!("Bobby {round} {n}") });
                let status = bob.patch("/me", body).await.status;
                assert!([200, 401, 409, 429].contains(&status), "{status}");
            }
        };
        // Checking the password takes a while, so the others start a little later.
        let rest = async {
            tokio::time::sleep(Duration::from_millis(15)).await;
            tokio::join!(say(1), say(2), say(3), say(4), share, join, invite, rename, block);
        };
        tokio::join!(go, rest);
        wait_until_gone(&db).await;
        assert_eq!(holding(&db, &[&bob.id]).await, BTreeSet::new());
        let left: i64 = sqlx::query_scalar(
            "SELECT (SELECT count(*) FROM messages WHERE body <> '')
                 + (SELECT count(*) FROM files) + (SELECT count(*) FROM members)
                 + (SELECT count(*) FROM invites WHERE created_by IS NULL)",
        )
        .fetch_one(&db)
        .await
        .unwrap();
        // Ann, in both of her servers.
        assert_eq!(left, 2);
    }
    wait_until_empty(&server.files).await;
}

/// The file is announced while the account is there, and saved much later.
#[sqlx::test]
async fn a_slow_file_holds_off_the_deletion(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let mut full = db.begin().await.unwrap();
    sqlx::query("SELECT pg_advisory_xact_lock(hashtext('null9 file space'))")
        .execute(&mut *full)
        .await
        .unwrap();
    let share = async {
        let body = json!({ "name": "a.txt", "size": 5 });
        bob.post(&format!("/channels/{channel}/files"), body).await.ok(201);
    };
    let go = async {
        tokio::time::sleep(Duration::from_millis(200)).await;
        delete(&bob).await;
    };
    let release = async {
        tokio::time::sleep(Duration::from_millis(1500)).await;
        full.commit().await.unwrap();
    };
    tokio::join!(share, go, release);
    wait_until_gone(&db).await;
    assert_eq!(holding(&db, &[&bob.id]).await, BTreeSet::new());
}

#[sqlx::test]
async fn one_that_cannot_be_erased_does_not_hold_up_the_others(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, channel) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    let cat = server.join(&ann, &id, "cat").await;
    for person in [&bob, &cat] {
        person.say(&channel, "hello").await;
    }
    // Bob comes first in the table.
    let refuse = format!(
        "CREATE FUNCTION refuse() RETURNS trigger LANGUAGE plpgsql AS
             $$ BEGIN RAISE EXCEPTION 'no'; END $$;
         CREATE TRIGGER refuse BEFORE DELETE ON users FOR EACH ROW
             WHEN (OLD.id = '{}') EXECUTE FUNCTION refuse()",
        bob.id
    );
    sqlx::raw_sql(sqlx::AssertSqlSafe(refuse)).execute(&db).await.unwrap();
    delete(&bob).await;
    delete(&cat).await;
    let gone = "SELECT NOT EXISTS (SELECT FROM users WHERE id = $1)";
    let cat: Uuid = cat.id.parse().unwrap();
    for _ in 0..100 {
        if sqlx::query_scalar(gone).bind(cat).fetch_one(&db).await.unwrap() {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("the second account is still there");
}

/// Both take rows of the same server, in another order.
#[sqlx::test]
async fn a_server_can_be_deleted_while_an_account_is_erased(db: PgPool) {
    let server = TestServer::start(db.clone()).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let bob = server.join(&ann, &id, "bob").await;
    ann.give_role(&id, &bob, json!([])).await;

    // Keeps the erasing from going on, and with it the deletion of the server.
    let mut hold = db.begin().await.unwrap();
    let held = sqlx::query("SELECT FROM log WHERE user_id = $1::uuid FOR UPDATE")
        .bind(&bob.id)
        .execute(&mut *hold)
        .await
        .unwrap();
    assert!(held.rows_affected() > 0);
    let waiting = async |wanted: i64| {
        let query = "SELECT count(*) FROM pg_stat_activity
             WHERE datname = current_database() AND wait_event_type = 'Lock'";
        while sqlx::query_scalar::<_, i64>(query).fetch_one(&db).await.unwrap() < wanted {
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    };
    delete(&bob).await;
    waiting(1).await;
    let release = async {
        waiting(2).await;
        hold.commit().await.unwrap();
    };
    let (deleted, ()) = tokio::join!(ann.delete_server(&id), release);
    deleted.ok(204);
    wait_until_gone(&db).await;
}
