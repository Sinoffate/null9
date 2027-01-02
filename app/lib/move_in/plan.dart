import 'dart:convert';

import '../api/models.dart';

/// Where a group comes from. The server knows them by these names.
enum MoveSource {
  discord('Discord'),
  teamspeak('TeamSpeak');

  const MoveSource(this.label);
  final String label;
}

/// Everything found in the old server, in the words of Null9, for the preview.
class MovePlan {
  const MovePlan({
    required this.source,
    required this.name,
    required this.everyone,
    required this.known,
    this.roles = const [],
    this.rows = const [],
    this.groups = const [],
    this.notes = const [],
    this.everyoneUnmatched = const [],
  });

  /// Null for a ready-made server, whose lists are in the app.
  final MoveSource? source;
  final String name;

  /// What everyone could do there. Permissions that the old server has no match for are
  /// those of a new Null9 server.
  final Set<String> everyone;

  /// The permissions that the old server has something like. It says nothing about others.
  final Set<String> known;

  /// The highest first.
  final List<MovedRole> roles;

  /// Outside every group, in order.
  final List<MovedRow> rows;
  final List<MovedGroup> groups;
  final List<String> notes;

  /// What everyone could do there that Null9 has no match for.
  final List<String> everyoneUnmatched;

  /// What the server is asked to make, without what is in [leftOut]: roles, groups and rows of
  /// this plan. With a group go its rows. [names] has other names for some of them.
  ///
  /// [everyoneNow] is what everyone may do on a server that keeps that. If it is more than on
  /// the old one, every place is closed to it, so that nothing opens that was closed there.
  /// Null replaces it with [everyone].
  ///
  /// With [together], everything but the roles goes into one group of that name, with the old
  /// groups inside.
  Json toJson({
    Set<Object> leftOut = const {},
    Set<String>? everyoneNow,
    Map<Object, String> names = const {},
    String? together,
  }) {
    final taken = [
      for (final role in roles)
        if (!leftOut.contains(role)) role,
    ];
    final tooMuch = {
      for (final name in everyoneNow ?? const <String>{})
        if (known.contains(name) &&
            !everyone.contains(name) &&
            fitsPlaces(name))
          name,
    };
    List<Json> overrides(MovedAccess? access) =>
        _overrides(access ?? const MovedAccess(), taken, tooMuch);
    Json row(MovedRow row, {required bool inGroup}) => switch (row) {
      MovedSpacer() => {
        'spacer': {
          'style': row.style.name,
          'kind': 'voice',
          if (row.style == SpacerStyle.heading) ...{
            'text': row.text,
            'align': row.align.name,
          },
        },
      },
      MovedChannel(:final access) => {
        'channel': {
          'name': names[row] ?? row.name,
          'kind': row.kind.name,
          if (row.topic.isNotEmpty) 'topic': row.topic,
          if (row.isMusic) 'sound': {'mode': 'music', 'kbps': 96},
          if (access != null || !inGroup && tooMuch.isNotEmpty)
            'overrides': overrides(access),
        },
      },
    };
    List<Json> list(List<MovedRow> rows, {required bool inGroup}) => [
      for (final one in rows)
        if (!leftOut.contains(one)) row(one, inGroup: inGroup),
    ];
    return {
      'from': source?.name ?? 'ready_made',
      if (everyoneNow == null) 'everyone': _sorted(everyone),
      'roles': [
        for (final role in taken)
          {
            'name': names[role] ?? role.name,
            'permissions': _sorted(role.permissions),
            'color': ?role.color,
          },
      ],
      ..._places(
        rows: list(rows, inGroup: together != null),
        groups: [
          for (final group in groups)
            if (!leftOut.contains(group))
              {
                'name': names[group] ?? group.name,
                'overrides': overrides(group.access),
                'rows': list(group.rows, inGroup: true),
              },
        ],
        together: together,
        open: overrides(null),
      ),
    };
  }

  /// [open] is what a place without rules of its own gets.
  static Json _places({
    required List<Json> rows,
    required List<Json> groups,
    required String? together,
    required List<Json> open,
  }) {
    if (together == null || rows.isEmpty && groups.isEmpty) {
      return {'rows': rows, 'groups': groups};
    }
    final same = jsonEncode(open);
    return {
      'rows': const <Json>[],
      'groups': [
        {
          'name': together,
          'overrides': open,
          'rows': rows,
          'groups': [
            // One with the same rules follows the outer group, also when that changes later.
            for (final group in groups)
              jsonEncode(group['overrides']) == same
                  ? ({...group}..remove('overrides'))
                  : group,
          ],
        },
      ],
    };
  }

  static List<Json> _overrides(
    MovedAccess access,
    List<MovedRole> roles,
    Set<String> tooMuch,
  ) {
    final closed = tooMuch.difference(access.everyone.allow);
    final deniedToSome = {
      for (final rules in access.roles.values) ...rules.deny,
    };
    Json? one(
      Object to,
      MovedRules rules,
      Set<String> allow,
      Set<String> deny,
    ) {
      final json = {
        'to': to,
        if (rules.allow.isNotEmpty || allow.isNotEmpty)
          'allow': _sorted({...rules.allow, ...allow}),
        if (rules.deny.isNotEmpty || deny.isNotEmpty)
          'deny': _sorted({...rules.deny, ...deny}),
      };
      return json.length == 1 ? null : json;
    }

    return [
      ?one('everyone', access.everyone, const {}, closed),
      for (final (index, role) in roles.indexed)
        ?one(
          {'role': index},
          access.roles[role] ?? const MovedRules(),
          // Closing it to everyone also takes it from the roles that have it. A role that
          // denies it would lose against one that allows it, so then it stays closed.
          closed.intersection(role.permissions).difference(deniedToSome),
          const {},
        ),
    ];
  }
}

List<String> _sorted(Set<String> names) => names.toList()..sort();

/// Whether the server takes this for a single channel or group.
bool fitsPlaces(String permission) => _forPlaces.contains(permission);

const _forPlaces = {
  'view_channel', 'send_messages', 'add_reactions', 'attach_files', //
  'manage_messages', 'remove_reactions', 'pin_messages', 'connect', 'speak',
  'whisper', 'priority_speaker', 'record_calls', 'use_camera', 'share_screen',
  'start_streams', 'share_sound', 'mute_members', 'move_members',
  'take_out_members', 'join_full_channels', 'make_temporary_channels',
  'change_channel_permissions', 'explain_access', 'manage_channels',
  'make_channels', 'delete_channels', 'arrange_channels',
  'change_channel_sound',
};

/// What everyone may do on a new Null9 server.
const _onNewServer = {
  'view_channel', 'send_messages', 'add_reactions', 'attach_files', //
  'connect', 'speak', 'whisper', 'use_camera', 'share_screen',
  'start_streams', 'share_sound', 'share_themes', 'record_calls',
  'use_join_sound', 'poke',
};

/// What everyone may do, given what the old server says about the [known] ones.
Set<String> everyoneFrom(Set<String> allowed, {required Set<String> known}) => {
  ...allowed,
  ..._onNewServer.difference(known),
};

class MovedRole {
  const MovedRole({
    required this.name,
    this.permissions = const {},
    this.color,
    this.wasAdministrator = false,
    this.unmatched = const [],
  });

  final String name;
  final Set<String> permissions;

  /// As `#ffd24d`.
  final String? color;

  /// Never copied. The preview asks who becomes an administrator.
  final bool wasAdministrator;

  /// What it could do there that Null9 has no match for, in the words of the old server.
  final List<String> unmatched;
}

class MovedGroup {
  const MovedGroup({
    required this.name,
    this.access = const MovedAccess(),
    this.rows = const [],
    this.notes = const [],
    this.unmatched = const [],
  });

  final String name;
  final MovedAccess access;
  final List<MovedRow> rows;
  final List<String> notes;

  /// What was set for it there that Null9 has no match for.
  final List<String> unmatched;
}

/// Something in the list of channels.
sealed class MovedRow {
  const MovedRow();
}

class MovedChannel extends MovedRow {
  const MovedChannel({
    required this.name,
    required this.kind,
    this.topic = '',
    this.isMusic = false,
    this.access,
    this.notes = const [],
    this.unmatched = const [],
  });

  final String name;
  final ChannelKind kind;
  final String topic;
  final bool isMusic;

  /// Null: that of its group. In no group, what the roles say.
  final MovedAccess? access;

  /// What is different from the old server, in words for the preview.
  final List<String> notes;

  /// What was set for it there that Null9 has no match for.
  final List<String> unmatched;
}

class MovedSpacer extends MovedRow {
  const MovedSpacer(
    this.style, {
    this.text = '',
    this.align = SpacerAlign.left,
  });

  final SpacerStyle style;
  final String text;
  final SpacerAlign align;
}

/// Who may do what in one place, where it differs from the whole server.
class MovedAccess {
  const MovedAccess({
    this.everyone = const MovedRules(),
    this.roles = const {},
  });

  final MovedRules everyone;
  final Map<MovedRole, MovedRules> roles;
}

class MovedRules {
  const MovedRules({this.allow = const {}, this.deny = const {}});

  final Set<String> allow;
  final Set<String> deny;

  bool get isEmpty => allow.isEmpty && deny.isEmpty;
}

/// Something in the way of reading the old server, in words for the person. It never holds
/// a key or an address.
class MoveException implements Exception {
  const MoveException(this.message);
  final String message;

  @override
  String toString() => message;
}
