import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../permissions/names.dart' show listed;
import 'clean_text.dart';
import 'plan.dart';

/// Something in the way of moving in, for a note in the preview.
typedef MoveProblem = ({String title, String text});

/// What a person ticks in the preview of [plan].
class MoveChoices extends ChangeNotifier {
  /// Without a [server], a new one is made.
  MoveChoices(this.plan, {this.server, this.canBeTogether = false});

  final MovePlan plan;
  final ServerDetails? server;

  /// Whether the server can hold groups in groups.
  final bool canBeTogether;

  late bool _isTogether = canBeTogether && server != null;

  /// Whether everything goes into one group, apart from what is here.
  bool get isTogether => _isTogether;
  set isTogether(bool isTogether) {
    _isTogether = isTogether;
    notifyListeners();
  }

  late String _together = _freeName(plan.source?.label ?? plan.name);

  /// The name of that group.
  String get together => _together;
  set together(String name) {
    _together = name;
    notifyListeners();
  }

  String _freeName(String name) {
    final taken = {
      for (final group in server?.groups ?? const <Group>[])
        group.name.toLowerCase(),
    };
    if (!taken.contains(name.toLowerCase())) return name;
    var number = 2;
    while (taken.contains('$name $number'.toLowerCase())) {
      number++;
    }
    return '$name $number';
  }

  bool get _makesOuter =>
      isTogether && (_rows.isNotEmpty || _groups.isNotEmpty);

  final _leftOut = Set<Object>.identity();
  late final _groupOf = Map<Object, MovedGroup>.identity()
    ..addAll({
      for (final group in plan.groups)
        for (final row in group.rows) row: group,
    });

  bool _changesEveryone = false;

  /// Whether what everyone may do on the old server replaces what they may do here. A new
  /// server always gets it.
  bool get changesEveryone => server == null || _changesEveryone;
  set changesEveryone(bool changes) {
    _changesEveryone = changes;
    notifyListeners();
  }

  /// Whether a role, a group or a row is made. A row is only made with its group.
  bool has(Object part) =>
      !_leftOut.contains(part) &&
      (_groupOf[part] == null || !_leftOut.contains(_groupOf[part]));

  /// Whether a row can be ticked, because its group is.
  bool canSet(MovedRow row) =>
      _groupOf[row] == null || !_leftOut.contains(_groupOf[row]);

  void set(Object part, bool isMade) {
    isMade ? _leftOut.remove(part) : _leftOut.add(part);
    notifyListeners();
  }

  Iterable<MovedRow> get _rows =>
      [...plan.rows, for (final group in plan.groups) ...group.rows].where(has);
  Iterable<MovedChannel> get _channels => _rows.whereType<MovedChannel>();
  Iterable<MovedGroup> get _groups => plan.groups.where(has);
  Iterable<MovedRole> get _roles => plan.roles.where(has);

  /// Such as "6 channels, 2 groups and 3 roles".
  String get inWords {
    String? count(int count, String one) => switch (count) {
      0 => null,
      1 => '1 $one',
      _ => '$count ${one}s',
    };
    final words = listed([
      ?count(_channels.length, 'channel'),
      ?count(_groups.length, 'group'),
      ?count(_roles.length, 'role'),
    ]);
    return words.isEmpty ? 'Nothing' : words;
  }

  /// New names for those that are taken here. Both stay.
  Map<Object, String> get renamed {
    final names = Map<Object, String>.identity();
    void look(
      Iterable<(Object, String)> moved,
      Iterable<String> here,
      int longest,
    ) {
      final taken = {for (final name in here) name.toLowerCase()};
      final all = {...taken, for (final (_, name) in moved) name.toLowerCase()};
      for (final (part, name) in moved) {
        if (!taken.contains(name.toLowerCase())) continue;
        for (var number = 2; ; number++) {
          final end = ' $number';
          final other = '${cleanLine(name, longest - end.length)}$end';
          if (!all.add(other.toLowerCase())) continue;
          names[part] = other;
          break;
        }
      }
    }

    final server = this.server;
    if (server == null) return names;
    // In a group of its own, nothing is mixed up with what is here.
    if (!isTogether) {
      look(
        _channels.map((one) => (one, one.name)),
        server.channels.map((one) => one.name),
        longestChannelName,
      );
      look(
        _groups.map((one) => (one, one.name)),
        server.groups.map((one) => one.name),
        longestChannelName,
      );
    }
    look(
      _roles.map((one) => (one, one.name)),
      server.roles.map((one) => one.name),
      longestRoleName,
    );
    return names;
  }

  /// What the server would refuse, as far as the app can tell.
  List<MoveProblem> get problems {
    final server = this.server;
    final json = toJson();
    final spacers = _rows.whereType<MovedSpacer>().length;
    MoveProblem? tooMany(int count, int here, int most, String name) =>
        count > 0 && count + here > most
        ? (
            title: '${count + here} $name are too many',
            text: here == 0
                ? 'A server can have $most. Untick some.'
                : 'A server can have $most, and $here are here already. '
                      'Untick some.',
          )
        : null;
    MoveProblem? mayNot(String permission, bool isNeeded, String what) =>
        isNeeded && server != null && !server.permissions.contains(permission)
        ? (
            title: 'You can’t $what here',
            text: 'Untick them, or ask someone who may.',
          )
        : null;
    return [
      if (inWords == 'Nothing' && spacers == 0)
        (title: 'Nothing is ticked', text: 'Tick what should come over.'),
      if (_makesOuter && cleanLine(together, longestChannelName).isEmpty)
        (
          title: 'The group has no name',
          text: 'Type one, or untick "Keep it together in one group".',
        ),
      ?mayNot(
        'manage_roles',
        _roles.isNotEmpty || changesEveryone,
        'make roles',
      ),
      ?mayNot('make_channels', _channels.isNotEmpty, 'make channels'),
      ?mayNot(
        'arrange_channels',
        _groups.isNotEmpty || spacers > 0,
        'arrange channels',
      ),
      ?mayNot(
        'change_channel_permissions',
        _hasOverrides(json),
        'change who gets into channels',
      ),
      ?mayNot(
        'change_channel_sound',
        _channels.any((one) => one.isMusic),
        'change the voice quality',
      ),
      ?tooMany(_channels.length, server?.channels.length ?? 0, 500, 'channels'),
      ?tooMany(
        _groups.length + (_makesOuter ? 1 : 0),
        server?.groups.length ?? 0,
        100,
        'groups',
      ),
      ?tooMany(spacers, server?.spacers.length ?? 0, 200, 'spacers'),
      ?tooMany(
        _roles.length,
        server?.roles.where((role) => !role.isEveryone).length ?? 0,
        100,
        'roles',
      ),
    ];
  }

  static bool _hasOverrides(Object? json) => switch (json) {
    {'overrides': List(isEmpty: false)} => true,
    final Map<String, dynamic> map => map.values.any(_hasOverrides),
    final List<Object?> list => list.any(_hasOverrides),
    _ => false,
  };

  /// What Null9 has no match for, and who could do it there. Nobody, if it was only set for
  /// some [unmatchedPlaces].
  Map<String, List<String>> get unmatched {
    final all = <String, List<String>>{};
    for (final name in plan.everyoneUnmatched) {
      (all[name] ??= []).add('Everyone');
    }
    for (final role in _roles) {
      for (final name in role.unmatched) {
        (all[name] ??= []).add(role.name);
      }
    }
    for (final name in unmatchedPlaces.keys) {
      all[name] ??= [];
    }
    return all;
  }

  /// What Null9 has no match for, and the groups and channels that had a setting for it.
  Map<String, List<String>> get unmatchedPlaces {
    final all = <String, List<String>>{};
    void add(String place, List<String> unmatched) {
      for (final name in unmatched) {
        (all[name] ??= []).add(place);
      }
    }

    for (final group in _groups) {
      add(group.name, group.unmatched);
    }
    for (final channel in _channels) {
      add(channel.name, channel.unmatched);
    }
    return all;
  }

  /// Who can't see a place, or can't use the [kinds] of channels in it, in words. Null when
  /// it is as open as the rest.
  String? closedTo(MovedAccess? access, Set<ChannelKind> kinds) {
    if (access == null) return null;
    final denied = access.everyone.deny;
    List<String> allowed(String what) => [
      for (final MapEntry(key: role, value: rules) in access.roles.entries)
        if (rules.allow.contains(what) && has(role)) renamed[role] ?? role.name,
    ];
    if (denied.contains('view_channel')) {
      final roles = allowed('view_channel');
      return roles.isEmpty
          ? 'Closed to everyone at first.'
          : 'Only for ${listed(roles)}.';
    }
    for (final (kind, what, word) in const [
      (ChannelKind.text, 'send_messages', 'write'),
      (ChannelKind.voice, 'connect', 'join'),
    ]) {
      if (!kinds.contains(kind) || !denied.contains(what)) continue;
      final roles = allowed(what);
      return roles.isEmpty
          ? 'Nobody can $word at first.'
          : 'Only ${listed(roles)} can $word.';
    }
    return null;
  }

  Json toJson() => plan.toJson(
    leftOut: _leftOut,
    names: renamed,
    together: isTogether ? cleanLine(together, longestChannelName) : null,
    everyoneNow: changesEveryone
        ? null
        : server!.roles
              .where((role) => role.isEveryone)
              .expand((role) => role.permissions)
              .toSet(),
  );
}
