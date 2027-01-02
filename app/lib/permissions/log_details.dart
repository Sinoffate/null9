import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../reports/models.dart' show ReportOutcome;
import '../state/session.dart';
import 'limits.dart';
import '../streamer_mode/streamer_mode.dart';
import 'log_text.dart';
import 'models.dart';
import 'names.dart';
import 'protection.dart';
import 'ranks.dart';
import 'timeouts.dart';

/// Words for what an entry can hold, in the order to show them.
const _labels = {
  'name': 'Name',
  'game': 'Game',
  'title': 'Section',
  'reason': 'Reason',
  'old_reason': 'Reason before',
  'minutes': 'Minutes',
  'until': 'Until',
  'old_until': 'Until, before',
  'banned_at': 'Banned on',
  'was_member': 'Was on the server',
  'joined_at': 'Joined on',
  'roles': 'Roles they had',
  'invites_deleted': 'Their invites deleted',
  'sent_at': 'Sent on',
  'files': 'Files',
  'size': 'Size in bytes',
  'is_reply': 'Was a reply',
  'emoji': 'Emoji',
  'kind': 'Kind',
  'temporary': 'Temporary',
  'topic': 'Topic',
  'messages': 'Messages deleted with it',
  'color': 'Color',
  'hidden_in_list': 'Hidden in the people list',
  'position': 'Rank',
  'people': 'People who had it',
  'held_in_places': 'Held in one place only',
  'permissions': 'Allows',
  'always': 'Always allows',
  'never': 'Never',
  'own_only': 'Not to give to others',
  'givers': 'Roles that may give it',
  'protection': 'Who can act on them',
  'limits': 'Limits',
  'allow': 'Allowed here',
  'deny': 'Denied here',
  'moved': 'Moved to another group',
  'reordered': 'Moved in the list',
  'follows_group': 'Follows its group',
  'follows_parent': 'Follows the group around it',
  'max_people': 'Most people',
  'sound_mode': 'Sound',
  'sound_kbps': 'Bitrate in kbps',
  'allows_visitors': 'People inside can let others in',
  'slow_mode_seconds': 'Slow mode',
  'form_only': 'New messages need the form',
  'fields': 'Fields',
  'fields_changed': 'Fields changed',
  'style': 'Style',
  'text': 'Text',
  'align': 'Alignment',
  'screen_limits': 'Limits for shared screens',
  'camera_limits': 'Limits for cameras',
  'max_viewers': 'Most people watching from outside a call',
  'recording_allowed': 'People may record calls',
  'link_previews': 'Links have previews',
  'seerr_address': 'Address of Seerr, for films and series',
  'temporary_role_id': 'Role for whoever makes a temporary channel',
  'expires_in_hours': 'Lasts',
  'uses': 'Times used',
  'max_uses': 'Most uses',
  'expires_at': 'Would have ended on',
  'ends_at': 'Ends on',
  'invite_id': 'Invite',
  'message_id': 'Message',
  'code': 'Report',
  'outcome': 'Outcome',
  'message_deleted': 'The message was deleted',
  'is_celebration': "It was about people's days",
  'message_shown': 'The message was shown again',
  'starts_at': 'Start, before',
  'has_rules': 'Rules to accept',
  'rules': 'The rules changed',
  'needs_approval': 'A moderator lets people in',
  'question': 'The question changed',
  'wait_minutes': 'Wait before writing',
  'game_server': 'Game server',
  'game_servers': 'Shown game servers',
};

/// The same for the game shelf, where some of them say something else.
const _shelfLabels = {
  'roles': 'Who can see it',
  'fields': 'Addresses or passwords changed',
  'files': 'Files changed',
  'text': 'Text changed',
  'picture': 'Picture changed',
};

const _times = {
  'until',
  'old_until',
  'banned_at',
  'joined_at',
  'sent_at',
  'expires_at',
  'starts_at',
  'ends_at',
};
const _ofRole = {'permissions', 'always', 'never', 'own_only'};
const _permissionLists = {..._ofRole, 'allow', 'deny'};

/// Everything that is known about [entry], each with a label. What only a newer server knows
/// is there too, in the server's own words.
List<(String, String)> logDetails(
  BuildContext context,
  Session session,
  LogEntry entry,
) {
  final details = entry.details;
  String person(String id, LogPerson? known) {
    final username = session.memberOf(id)?.username ?? known?.username;
    final name = logPersonName(session, id, known);
    return username == null ? name : '$name (@$username)';
  }

  return [
    ('When', _exactly(context, entry.createdAt)),
    (
      'Who did it',
      switch (entry.actorId) {
        final id? => person(id, entry.actor),
        null when entry.isByServer == true => 'The server',
        null when entry.isByServer == false => 'A deleted account',
        null => 'Not known',
      },
    ),
    if (entry.userId case final id?)
      (
        const {'member_joined', 'invite_deleted'}.contains(entry.action)
            ? 'Who made the invite'
            : 'To whom',
        person(id, entry.user),
      ),
    if (entry.roleId case final id?)
      (
        'Role',
        _then(
          entry.roleName ??
              switch (details['name']) {
                final String name => name,
                _ => null,
              },
          session.roleOf(id)?.name,
        ),
      ),
    if (entry.channelId ?? entry.groupId case final id?)
      (
        entry.groupId == null ? 'Channel' : 'Group',
        _then(
          entry.placeName,
          session.channelOf(id)?.name ?? session.groupOf(id)?.name,
        ),
      ),
    for (final name in {..._labels.keys, ...details.keys})
      if (details.containsKey(name))
        ..._detail(context, session, entry, name, details[name]),
    ('Entry', entry.id),
  ];
}

/// The name of that moment, and what became of it.
String _then(String? name, String? now) => switch ((name, now)) {
  (null, null) => 'Not there now',
  (null, final now?) => now,
  (final name?, null) => '$name (not there now)',
  (final name?, final now?) => name == now ? name : '$name (now called $now)',
};

List<(String, String)> _detail(
  BuildContext context,
  Session session,
  LogEntry entry,
  String name,
  Object? value,
) {
  final isOfShelf = entry.action.startsWith('shelf_');
  final label =
      (isOfShelf ? _shelfLabels[name] : null) ?? _labels[name] ?? _plain(name);
  if (isOfShelf && name == 'roles') {
    return switch (value) {
      {'from': final from, 'to': final to} => [
        ('$label, before', _readers(from)),
        ('$label, now', _readers(to)),
      ],
      _ => [(label, _readers(value))],
    };
  }
  if (value case {'from': final from, 'to': final to}) {
    if (_permissionLists.contains(name) && from is List && to is List) {
      return [
        for (final (what, names) in [
          ('added', to.where((name) => !from.contains(name))),
          ('taken away', from.where((name) => !to.contains(name))),
        ])
          if (names.isNotEmpty)
            ('$label, $what', _value(context, session, name, [...names])),
      ];
    }
    // These only say that it happened.
    if (name == 'moved' || name == 'reordered') return [(label, 'Yes')];
    return [
      ('$label, before', _value(context, session, name, from)),
      ('$label, now', _value(context, session, name, to)),
    ];
  }
  return [(label, _value(context, session, name, value))];
}

/// Who can see something on the game shelf.
String _readers(Object? roles) => switch (roles) {
  null => 'Everyone',
  [] => 'Only people who may edit the shelf',
  final List<Object?> names => names.join(', '),
  _ => '$roles',
};

String _value(
  BuildContext context,
  Session session,
  String name,
  Object? value,
) {
  final isHere = !_ofRole.contains(name);
  return switch (value) {
    null || '' || [] => 'None',
    _ when name == 'seerr_address' && StreamerScope.hidesDetails(context) =>
      'Hidden by streamer mode',
    true => 'Yes',
    false => 'No',
    final String text when _times.contains(name) => switch (DateTime.tryParse(
      text,
    )) {
      null => text,
      final time => _exactly(context, time.toLocal()),
    },
    final String outcome when name == 'outcome' =>
      ReportOutcome.read(outcome)?.title ?? outcome,
    final String id when name == 'temporary_role_id' => session.roleName(id),
    0 when name == 'slow_mode_seconds' => 'Off',
    final int minutes when name == 'wait_minutes' => minutesText(minutes),
    final int seconds when name == 'slow_mode_seconds' => secondsText(seconds),
    final int hours when name == 'expires_in_hours' => minutesText(hours * 60),
    final Json limits when name == 'limits' =>
      limits.isEmpty ? 'None' : limitsText(limits).join('; '),
    final Json acts when name == 'protection' =>
      acts.isEmpty ? 'Anyone above' : protectionTexts(acts).join('; '),
    final List<Object?> names when _permissionLists.contains(name) =>
      names
          .map((name) => _permission(session, '$name', isHere: isHere))
          .join('; '),
    final List<Object?> values => values.join(', '),
    final Map<Object?, Object?> parts => [
      for (final MapEntry(:key, :value) in parts.entries)
        '${_parts[key] ?? _plain('$key')}: ${value ?? 'no limit'}',
    ].join(', '),
    _ => '$value',
  };
}

const _parts = {
  'max_cameras': 'cameras',
  'max_height': 'height',
  'max_fps': 'frames per second',
  'max_kbps': 'kbps',
};

String _permission(Session session, String name, {required bool isHere}) {
  final rows = permissionGroups(
    hasParts: session.server?.hasPermissionParts ?? false,
    hasPlaceRoles: session.server?.knowsPlaceRoles ?? false,
  );
  return switch (rows.each.where((p) => p.name == name).firstOrNull) {
    null => name,
    final known => isHere ? known.here : known.onServer,
  };
}

String _plain(String name) {
  final words = name.replaceAll('_', ' ').trim();
  return words.isEmpty ? name : words[0].toUpperCase() + words.substring(1);
}

/// To the second and with the time zone, so that it can be compared with something else.
String _exactly(BuildContext context, DateTime time) {
  String two(int number) => '$number'.padLeft(2, '0');
  final day = MaterialLocalizations.of(context).formatFullDate(time);
  final offset = time.timeZoneOffset;
  final minutes = offset.inMinutes.abs();
  final zone =
      '${offset.isNegative ? '-' : '+'}${two(minutes ~/ 60)}:'
      '${two(minutes % 60)}';
  return '$day, ${two(time.hour)}:${two(time.minute)}:${two(time.second)} '
      '(UTC$zone)';
}
