import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../files/file_list.dart' show filesText, sizeText;
import '../state/session.dart';
import 'limits.dart';
import 'models.dart';
import 'names.dart';
import 'protection.dart';
import 'ranks.dart';
import 'timeouts.dart';

/// What can be looked for in the log, and the words for it.
const logActions = {
  'member_joined': 'People who joined',
  'member_left': 'People who left',
  'timeout_given': 'Timeouts given',
  'timeout_ended': 'Timeouts ended',
  'member_kicked': 'People removed',
  'member_banned': 'Bans',
  'member_unbanned': 'Bans undone',
  'member_muted': 'People muted in calls',
  'member_unmuted': 'Mutes ended',
  'member_camera_stopped': 'Cameras stopped',
  'member_camera_allowed': 'Cameras allowed again',
  'member_taken_out': 'People taken out of calls',
  'member_let_in': 'People let back into calls',
  'join_sound_turned_off': 'Join sounds turned off',
  'join_sound_allowed': 'Join sounds allowed again',
  'banner_turned_off': 'Banners turned off',
  'banner_allowed': 'Banners allowed again',
  'member_moved_out': 'People moved between calls',
  'message_deleted': 'Messages deleted',
  'message_pinned': 'Messages pinned',
  'message_unpinned': 'Messages unpinned',
  'channel_copied': 'Channels copied',
  'link_preview_removed': 'Previews of links removed',
  'decision_removed': 'Decisions taken off',
  'task_deleted': 'Tasks deleted',
  'incident_opened': 'Channels opened for what broke',
  'incident_taken_over': 'People who took over what broke',
  'incident_ended': 'What works again',
  'incident_reopened': 'What broke again',
  'timeline_entry_removed': 'Entries taken out of timelines',
  'reaction_removed': 'Reactions removed',
  'report_hidden': 'Reported messages hidden',
  'report_shown': 'Reported messages shown again',
  'report_closed': 'Reports closed',
  'report_reopened': 'Reports opened again',
  'files_cleared': 'Files cleared',
  'files_brought_back': 'Cleared files brought back',
  'cleared_files_freed': 'Cleared files gone early',
  'theme_removed': 'Themes taken out',
  'board_cleared': 'Whiteboards cleared',
  'board_deleted': 'Whiteboards deleted',
  'tournament_deleted': 'Tournaments deleted',
  'sound_pack_removed': 'Sound packs taken out',
  'game_news_added': 'Games chosen for news',
  'game_news_changed': 'Game news changed',
  'game_news_removed': 'Games taken off the news',
  'emoji_added': 'Emoji added',
  'emoji_renamed': 'Emoji renamed',
  'emoji_removed': 'Emoji removed',
  'counter_changed': 'Counters changed',
  'counter_removed': 'Counters removed',
  'video_ended': 'Videos ended',
  'badge_given': 'Badges given',
  'badge_taken': 'Badges taken away',
  'badge_created': 'Badges made',
  'badge_updated': 'Badges changed',
  'badge_deleted': 'Badges deleted',
  'shelf_game_added': 'Games put on the shelf',
  'shelf_game_updated': 'Games on the shelf changed',
  'shelf_game_deleted': 'Games taken off the shelf',
  'shelf_game_restored': 'Games brought back to the shelf',
  'shelf_section_added': 'Sections of games added',
  'shelf_section_updated': 'Sections of games changed',
  'shelf_section_deleted': 'Sections of games deleted',
  'shelf_section_restored': 'Sections of games brought back',
  'shelf_section_reverted': 'Sections of games back to an older text',
  'gif_added': 'GIFs added',
  'gif_renamed': 'GIFs renamed',
  'gif_removed': 'GIFs removed',
  'daily_message_set': 'Messages of the day',
  'daily_message_removed': 'Messages of the day taken down',
  'welcome_updated': 'Welcome page',
  'role_given': 'Roles given',
  'role_taken': 'Roles taken',
  'role_withheld': 'Roles an invite could not give',
  'role_created': 'Roles made',
  'role_updated': 'Roles changed',
  'role_deleted': 'Roles deleted',
  'override_changed': 'Permissions in channels',
  'channel_created': 'Channels made',
  'channel_updated': 'Channels changed',
  'channel_deleted': 'Channels deleted',
  'form_created': 'Forms made',
  'form_updated': 'Forms changed',
  'form_deleted': 'Forms deleted',
  'group_created': 'Groups made',
  'group_updated': 'Groups renamed',
  'group_deleted': 'Groups deleted',
  'spacer_created': 'Spacers made',
  'spacer_updated': 'Spacers changed',
  'spacer_deleted': 'Spacers deleted',
  'event_changed': 'Events changed',
  'event_called_off': 'Events called off',
  'event_post_removed': 'Events taken out of a text channel',
  'game_servers_chosen': 'Game servers shown',
  'game_server_restarted': 'Game servers restarted',
  'invite_created': 'Invites made',
  'invite_deleted': 'Invites deleted',
  'owner_changed': 'New owners',
  'server_created': 'Server made',
  'moved_in': 'Moved in, or ready-made',
  'server_updated': 'Server settings',
  'lockdown_started': 'Lockdowns started',
  'lockdown_changed': 'Lockdowns changed',
  'lockdown_ended': 'Lockdowns ended',
  'away_channel_set': 'Away channel set',
  'away_channel_unset': 'Away channel turned off',
  'celebrations_channel_set': 'Channel for celebrations chosen',
  'celebrations_channel_unset': 'Celebrations turned off in a channel',
};

/// What [entry] says happened, to go after the name of who did it. Roles, channels and groups
/// have the name of that moment if the server kept it, and people have the one of now.
String logText(Session session, LogEntry entry) {
  final details = entry.details;
  String? text(String name) => switch (details[name]) {
    final String value => value,
    _ => null,
  };
  final whom = entry.userId == null
      // A server that says who did it also deletes accounts.
      ? (entry.isByServer == null ? 'someone' : 'a deleted account')
      : entry.userId == session.account.id
      ? 'you'
      : logPersonName(session, entry.userId!, entry.user);
  final role =
      text('name') ??
      (entry.roleId == null ? 'a role' : logRoleName(session, entry));
  final badge = [?text('emoji'), ?text('name')].join(' ');
  final game = text('game') ?? 'a game';
  final section = text('title') ?? 'a section';
  final place =
      entry.placeName ??
      session.channelOf(entry.channelId)?.name ??
      session.groupOf(entry.groupId)?.name ??
      (entry.groupId != null ? 'a deleted group' : 'a deleted channel');
  final onlyIn = entry.channelId == null && entry.groupId == null
      ? ''
      : ' only in $place';
  return switch (entry.action) {
    'member_joined' when entry.userId == null => 'joined with an invite',
    'member_joined' when entry.userId == entry.actorId =>
      'joined with their own invite',
    'member_joined' => 'joined with an invite that $whom made',
    'member_left' => 'left the server',
    'server_created' => 'made the server',
    'moved_in' => switch (details['from']) {
      'discord' => 'moved channels and roles in from Discord',
      'teamspeak' => 'moved channels and roles in from TeamSpeak',
      'ready_made' => 'started with ready-made channels and roles',
      _ => 'moved channels and roles in from an old server',
    },
    'timeout_given' => switch (details['minutes']) {
      final int minutes => 'timed out $whom for ${minutesText(minutes)}',
      _ => 'timed out $whom',
    },
    'timeout_ended' => 'ended the timeout of $whom',
    'member_kicked' => 'removed $whom from the server',
    'member_banned' => switch (details['minutes']) {
      final int minutes => 'banned $whom for ${minutesText(minutes)}',
      _ => 'banned $whom',
    },
    'member_unbanned' => 'undid the ban of $whom',
    'member_muted' => 'muted $whom in $place',
    'member_unmuted' => 'ended the mute of $whom in $place',
    'member_camera_stopped' => 'stopped the camera of $whom in $place',
    'member_camera_allowed' => 'allowed the camera of $whom again in $place',
    'member_taken_out' => 'took $whom out of the call in $place',
    'member_let_in' => 'let $whom back into the call in $place',
    'visitor_let_in' =>
      'let $whom into the call in $place for one visit, after a knock',
    'member_moved_out' => 'moved $whom out of the call in $place',
    'member_moved_in' => 'moved $whom into the call in $place',
    'join_sound_turned_off' => 'turned off the join sound of $whom',
    'join_sound_allowed' => 'allowed the join sound of $whom again',
    'banner_turned_off' => 'turned off the banner of $whom',
    'banner_allowed' => 'allowed the banner of $whom again',
    'message_deleted' when details['is_celebration'] == true =>
      "deleted the message about people's days in $place",
    'message_deleted' => 'deleted a message by $whom in $place',
    'message_pinned' => 'pinned a message by $whom in $place',
    'message_unpinned' => 'unpinned a message by $whom in $place',
    'channel_copied' => 'saved a copy of $place',
    'link_preview_removed' =>
      'removed the preview of a link by $whom in $place',
    'task_deleted' => 'deleted a task that $whom made in $place',
    'incident_opened' =>
      'opened channels for something that broke, in $place, told $role and '
          'put $whom in charge',
    // Nobody was in charge, or their account is gone.
    'incident_taken_over' when entry.userId == null => 'took over in $place',
    'incident_taken_over' => 'took over from $whom in $place',
    'incident_ended' => 'said that it works again in $place',
    'incident_reopened' =>
      'opened it again in $place, because it is still broken',
    'timeline_entry_removed' =>
      'took an entry by $whom out of the timeline in $place',
    'decision_removed' => 'took off a decision that $whom marked in $place',
    'reaction_removed' => 'removed a reaction by $whom in $place',
    'gif_added' => 'added a GIF',
    'gif_renamed' => 'renamed a GIF',
    'gif_removed' => 'removed a GIF',
    'report_hidden' =>
      'hid the message in report ${text('code') ?? ''}, by $whom',
    'report_shown' =>
      'showed the message in report ${text('code') ?? ''} again, by $whom',
    'report_closed' => 'closed report ${text('code') ?? ''} about $whom',
    'report_reopened' =>
      'opened report ${text('code') ?? ''} about $whom again',
    'files_cleared' => 'cleared ${_files(details)} to save space',
    'files_brought_back' => 'brought back ${_files(details)}',
    // Whoever runs the machine did it, and the log does not name them.
    'cleared_files_freed' =>
      'freed the space of ${_files(details)} that had been cleared, before the 7 days were over',
    'emoji_added' => 'added the emoji :${text('name') ?? ''}:',
    'emoji_removed' => 'removed the emoji :${text('name') ?? ''}:',
    'emoji_renamed' => switch (_change(details, 'name')) {
      (final from, final to) => 'renamed the emoji :$from: to :$to:',
      null => 'renamed an emoji',
    },
    'counter_changed' => 'changed the name or number of a counter in $place',
    'counter_removed' => 'removed a counter in $place',
    'video_ended' => 'ended a video that $whom had started in $place',
    'badge_created' => 'made the badge $badge',
    'badge_deleted' => 'deleted the badge $badge',
    'badge_given' => 'gave $whom the badge $badge',
    'badge_taken' => 'took the badge $badge from $whom',
    'badge_updated' => switch (_change(details, 'name')) {
      (final from, final to) => 'renamed the badge $from to $to',
      null => 'changed the emoji of a badge',
    },
    'shelf_game_added' => 'put ${text('name') ?? 'a game'} on the game shelf',
    'shelf_game_deleted' =>
      'took ${text('name') ?? 'a game'} off the game shelf',
    'shelf_game_restored' =>
      'brought ${text('name') ?? 'a game'} back to the game shelf',
    'shelf_game_updated' => switch (_change(details, 'name')) {
      (final from, final to) => 'renamed $from on the game shelf to $to',
      null when details.containsKey('roles') =>
        'changed who can see $game on the game shelf',
      null => 'changed the picture of $game on the game shelf',
    },
    'shelf_section_added' => 'added $section to $game on the game shelf',
    'shelf_section_deleted' => 'deleted $section from $game on the game shelf',
    'shelf_section_restored' =>
      'brought $section back to $game on the game shelf',
    'shelf_section_reverted' =>
      'left $section on the game shelf with an older text, because whoever '
          'wrote the newest one deleted their account',
    'shelf_section_updated' => switch (_change(details, 'title')) {
      (final from, final to) =>
        'renamed $from of $game on the game shelf to $to',
      null when details.containsKey('roles') =>
        'changed who can read $section of $game on the game shelf',
      null when details.containsKey('reordered') =>
        'moved $section of $game on the game shelf',
      null => 'changed $section of $game on the game shelf',
    },
    'board_cleared' => 'cleared the whiteboard of $whom in $place',
    'board_deleted' => 'deleted the whiteboard of $whom in $place',
    'daily_message_set' => 'wrote the message of the day',
    'daily_message_removed' => 'took the message of the day down',
    'welcome_updated' => 'changed the welcome page',
    'theme_removed' => 'took out a theme that $whom shared',
    'tournament_deleted' => 'deleted a tournament by $whom in $place',
    'sound_pack_removed' => 'took out a sound pack that $whom shared',
    'game_news_added' =>
      'chose ${text('name') ?? 'a game'} for game news in $place',
    'game_news_changed' => switch (_change(details, 'name')) {
      (_, final name) => 'changed the game news of $name in $place',
      null => 'changed the news of a game in $place',
    },
    'game_news_removed' =>
      'took ${text('name') ?? 'a game'} off the game news in $place',
    'role_given' when details['invite_id'] != null =>
      'gave $whom the role $role, through an invite',
    'role_given' => 'gave $whom the role $role$onlyIn',
    'role_taken' => 'took the role $role from $whom$onlyIn',
    // Nobody did this one, so it starts the sentence itself.
    'role_withheld' =>
      '${entry.userId == null ? _capital(whom) : whom} joined without the role $role, because whoever made the invite '
          'may no longer give it',
    'role_created' => 'made the role $role',
    'role_deleted' => 'deleted the role $role',
    'role_updated' => _roleChange(session, entry),
    'override_changed' => _overrideChange(session, entry, whom, place),
    'channel_created' when details['temporary'] == true =>
      'made the temporary channel ${text('name') ?? place}',
    'channel_created' => 'made the channel ${text('name') ?? place}',
    // It deletes no others by itself.
    'channel_deleted' when entry.isByServer == true =>
      'deleted the temporary channel ${text('name') ?? place}, because nobody '
          'was in it',
    'channel_deleted' => 'deleted the channel ${text('name') ?? place}',
    'channel_updated' => _channelChange(details, place),
    'form_created' => 'made the form ${text('name') ?? ''} in $place',
    'form_deleted' => 'deleted the form ${text('name') ?? ''} in $place',
    'form_updated' => switch (_change(details, 'name')) {
      (final from, final to) => 'renamed the form $from in $place to $to',
      null => 'changed a form in $place',
    },
    'event_changed' => 'changed an event by $whom in $place',
    'event_called_off' => 'called off an event by $whom in $place',
    'game_servers_chosen' => 'chose which game servers the server shows',
    'game_server_restarted' =>
      'restarted ${switch (text('game_server')) {
        final id? => session.gameServers.find(session.serverId, id)?.name ?? 'the game server $id',
        null => 'a game server',
      }}',
    'event_post_removed' =>
      'took an event by $whom in $place out of a text channel',
    'group_created' => 'made the group ${text('name') ?? place}',
    'group_deleted' => 'deleted the group ${text('name') ?? place}',
    'group_updated' => switch (_change(details, 'name')) {
      (final from, final to) => 'renamed the group $from to $to',
      null when details['reordered'] != null =>
        'moved the group $place in the channel list',
      null when details['moved'] != null =>
        'moved the group $place into another group or out of one',
      null when details['follows_parent'] != null =>
        (_change(details, 'follows_parent')?.$2 == true)
            ? 'made the group $place follow the group around it'
            : 'gave the group $place its own settings',
      null => 'changed the group $place',
    },
    'spacer_created' => 'made ${_spacer(details)} in the channel list',
    'spacer_deleted' => 'deleted ${_spacer(details)} from the channel list',
    'spacer_updated' => _spacerChange(details),
    'invite_created' =>
      switch (details['max_uses']) {
            final int uses => 'made an invite for ${peopleText(uses)}',
            _ => 'made an invite',
          } +
          (entry.roleId == null
              ? ''
              : ' that gives the role ${logRoleName(session, entry)}'),
    // An account that was deleted leaves nobody, which says nothing about who
    // made the invite.
    'invite_deleted' when entry.userId == null => 'deleted an invite',
    'invite_deleted' when entry.userId == entry.actorId =>
      'deleted their own invite',
    'invite_deleted' => 'deleted an invite that $whom made',
    'owner_changed' => 'made $whom the owner',
    'server_updated' => _serverChange(details),
    'lockdown_started' =>
      details['read_only'] == true
          ? 'started a lockdown, in which only moderators can write'
          : 'started a lockdown, in which everyone can write',
    'lockdown_changed' => _lockdownChange(details),
    'lockdown_ended' => 'ended the lockdown',
    'celebrations_channel_set' => "chose $place for people's days",
    'celebrations_channel_unset' =>
      "no longer celebrates people's days in $place",
    'away_channel_set' => switch (details['minutes']) {
      final int minutes =>
        'made $place the away channel, after ${minutesText(minutes)}',
      _ => 'made $place the away channel',
    },
    'away_channel_unset' => 'stopped using $place as the away channel',
    _ => 'did something that this version of the app does not know',
  };
}

/// Who did [entry], to go before [logText]. Null if that names someone itself.
String? logActor(Session session, LogEntry entry) => switch (entry.actorId) {
  null when entry.action == 'role_withheld' => null,
  null => switch (entry.isByServer) {
    true => 'The server',
    false => 'Deleted account',
    null => 'Someone',
  },
  final id when id == session.account.id => 'You',
  final id => logPersonName(session, id, entry.actor),
};

/// The name that someone has now. [known] is what the log says about them, for someone who
/// left.
String logPersonName(Session session, String id, LogPerson? known) =>
    session.memberOf(id)?.displayName ??
    known?.displayName ??
    session.nameOfSubject(Subject.person(id));

/// What the role of [entry] was called at that moment, or is called now.
String logRoleName(Session session, LogEntry entry) => switch (entry.roleName) {
  null || 'everyone' => session.roleName(entry.roleId!),
  final name => name,
};

/// The reason that was given, if any.
String? logReason(LogEntry entry) => switch (entry.details['reason']) {
  final String reason when reason.isNotEmpty => reason,
  _ => null,
};

(Object?, Object?)? _change(Json details, String name) =>
    switch (details[name]) {
      {'from': final from, 'to': final to} => (from, to),
      _ => null,
    };

Set<String> _names(Object? json) => {
  if (json is List)
    for (final name in json)
      if (name is String) name,
};

String _words(Session session, Set<String> names, {required bool isHere}) =>
    listed([
      for (final words in session.wordsFor(names, isHere: isHere))
        words.toLowerCase(),
      for (final name in names)
        if (!knownPermissions.contains(name)) name,
    ]);

String _spacer(Json details) => switch (details) {
  {'style': 'heading', 'text': final String text} => 'the heading $text',
  {'style': 'line'} => 'a line',
  _ => 'a gap',
};

String _spacerChange(Json details) {
  if (details['reordered'] != null && details.length == 1) {
    return 'moved a spacer in the channel list';
  }
  if (details['moved'] != null) {
    return 'moved ${_spacer(details)} to another place in the channel list';
  }
  return switch ((_change(details, 'style'), _change(details, 'text'))) {
    (null, (final from, final to)) => 'changed the heading $from to $to',
    (_, (final from, '')) => 'made the heading $from a line or a gap',
    (_, ('', final to)) => 'made a spacer the heading $to',
    _ => 'changed a spacer in the channel list',
  };
}

String _roleChange(Session session, LogEntry entry) {
  final details = entry.details;
  final name = entry.roleId == null ? 'a role' : logRoleName(session, entry);
  final parts = <String>[
    if (_change(details, 'name') case (final from, final to))
      'renamed it from $from to $to',
    if (_change(details, 'position') != null) 'moved it',
    if (_change(details, 'color') case (_, final to))
      to == null ? 'took its color away' : 'gave it the color $to',
    if (_change(details, 'hidden_in_list') case (_, final to))
      to == true ? 'hid it in the people list' : 'showed it in the people list',
  ];
  for (final (list, now, before) in const [
    ('permissions', 'now allows', 'no longer allows'),
    ('always', 'now always allows', 'no longer always allows'),
    ('never', 'now never lets them', 'no longer says never about'),
    (
      'own_only',
      'no longer lets them give to others',
      'now lets them give to others',
    ),
  ]) {
    if (_change(details, list) case (final from, final to)) {
      final old = _names(from), names = _names(to);
      for (final (what, changed) in [
        (now, names.difference(old)),
        (before, old.difference(names)),
      ]) {
        if (changed.isNotEmpty) {
          parts.add('$what: ${_words(session, changed, isHere: false)}');
        }
      }
    }
  }
  if (_change(details, 'limits') case (final Json from, final Json to)) {
    final changed = {
      for (final MapEntry(:key, :value) in to.entries)
        if (from[key] != value) key: value,
    };
    parts.addAll([
      for (final limit in limitsText(changed)) 'set a limit: $limit',
      for (final key in from.keys)
        if (!to.containsKey(key))
          'took away the limit: ${RoleLimit.named(key)?.title ?? key}',
    ]);
  }
  // Names, because those roles may be gone by now.
  if (_change(details, 'givers') case (final from, final to)) {
    final old = _names(from), names = _names(to);
    for (final (what, changed) in [
      ('now lets these roles give it', names.difference(old)),
      ('no longer lets these roles give it', old.difference(names)),
    ]) {
      if (changed.isNotEmpty) parts.add('$what: ${listed(changed)}');
    }
  }
  if (_change(details, 'protection') case (final Json from, final Json to)) {
    final changed = {
      for (final MapEntry(:key, :value) in to.entries)
        if (!setEquals(_names(from[key]), _names(value)) ||
            !from.containsKey(key))
          key: value,
    };
    parts.addAll([
      for (final text in protectionTexts(changed)) 'set who can act: $text',
      for (final key in from.keys)
        if (!to.containsKey(key))
          'lets anyone act again: ${Act.named(key)?.title ?? key}',
    ]);
  }
  return 'changed the role $name${parts.isEmpty ? '' : ': '}'
      '${parts.join('; ')}';
}

String _overrideChange(
  Session session,
  LogEntry entry,
  String person,
  String place,
) {
  final whom = entry.roleId == null
      ? person
      : 'the role ${logRoleName(session, entry)}';
  (Set<String>, Set<String>) sets(String name) {
    final (from, to) = _change(entry.details, name) ?? (null, null);
    return (_names(from), _names(to));
  }

  final (oldAllow, allow) = sets('allow');
  final (oldDeny, deny) = sets('deny');
  final allowed = allow.difference(oldAllow);
  final denied = deny.difference(oldDeny);
  final cleared = oldAllow
      .union(oldDeny)
      .difference(allow)
      .difference(deny)
      .difference(allowed)
      .difference(denied);
  final parts = [
    if (allowed.isNotEmpty)
      'allowed: ${_words(session, allowed, isHere: true)}',
    if (denied.isNotEmpty) 'denied: ${_words(session, denied, isHere: true)}',
    if (cleared.isNotEmpty)
      'no longer set: ${_words(session, cleared, isHere: true)}',
  ];
  return 'changed what $whom can do in $place'
      '${parts.isEmpty ? '' : '. ${_capital(parts.join('; '))}'}';
}

String _files(Map<String, Object?> details) => switch ((
  details['files'],
  details['size'],
)) {
  (final int files, final int size) => '${filesText(files)}, ${sizeText(size)}',
  _ => 'files',
};

String _capital(String text) => text[0].toUpperCase() + text.substring(1);

String _serverChange(Json details) {
  final parts = [
    if (_change(details, 'name') case (final from, final to))
      'renamed the server from $from to $to',
    if (details['screen_limits'] != null)
      'changed the limits for shared screens',
    if (details['camera_limits'] != null) 'changed the limits for cameras',
    if (details['recording_allowed'] != null)
      'changed whether people may record calls',
    if (details['link_previews'] != null) 'changed whether links have previews',
    if (details['max_viewers'] != null)
      'changed how many people outside a call can watch a shared screen',
    if (details['temporary_role_id'] != null)
      'changed the role for whoever makes a temporary channel',
  ];
  return parts.isEmpty ? 'changed the server settings' : listed(parts);
}

String _channelChange(Json details, String place) {
  final parts = [
    if (_change(details, 'name') case (final from, final to))
      'renamed the channel $from to $to',
    if (_change(details, 'topic') != null) 'changed what $place is for',
    if (_change(details, 'max_people') case (final from, final to))
      switch ((from, to)) {
        (_, null) => 'took away the limit on how many people fit in $place',
        (null, final int to) => 'limited $place to ${peopleText(to)}',
        _ => 'changed how many people fit in $place from $from to $to',
      },
    if (_change(details, 'emoji') case (_, final to))
      to == null
          ? 'took the emoji of $place away'
          : 'gave $place the emoji $to',
    if (_change(details, 'color') case (_, final to))
      to == null
          ? 'took the color of $place away'
          : 'gave $place the color $to',
    if (_change(details, 'moved') != null) 'moved $place to another group',
    if (_change(details, 'reordered') != null)
      'moved $place in the channel list',
    if (_change(details, 'follows_group') case (_, final follows))
      follows == true
          ? 'made $place follow its group'
          : 'gave $place its own settings',
    if (_change(details, 'sound_mode') case (_, final mode))
      'set the sound of $place to ${mode == 'music' ? 'music' : 'voice'}',
    if (_change(details, 'sound_kbps') case (_, final kbps))
      'set the bitrate of $place to $kbps kbps',
    if (_change(details, 'slow_mode_seconds') case (_, final int seconds))
      seconds == 0
          ? 'turned slow mode off in $place'
          : 'set slow mode in $place to ${secondsText(seconds)}',
    if (_change(details, 'form_only') case (_, final isOnly))
      isOnly == true
          ? 'let only filled in forms start something new in $place'
          : 'let people write in $place without its form again',
  ];
  return parts.isEmpty ? 'changed the channel $place' : listed(parts);
}

String _lockdownChange(Json details) {
  final parts = [
    if (_change(details, 'until') != null) 'changed when the lockdown ends',
    if (_change(details, 'read_only') case (_, final isReadOnly))
      isReadOnly == true
          ? 'left writing to moderators during the lockdown'
          : 'let everyone write again during the lockdown',
  ];
  return parts.isEmpty ? 'changed the lockdown' : listed(parts);
}
