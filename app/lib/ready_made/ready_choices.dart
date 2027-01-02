import 'package:flutter/foundation.dart';

import '../api/models.dart' show Json;
import '../move_in/clean_text.dart';
import '../move_in/plan.dart';
import '../permissions/names.dart' show listed;
import 'patterns.dart';

/// What a person ticks and renames before a server is made from [pattern].
class ReadyChoices extends ChangeNotifier {
  ReadyChoices(this.pattern);

  final Pattern pattern;
  final _leftOut = Set<Object>.identity();
  final _names = Map<Object, String>.identity();

  List<ReadyChannel> get channels => pattern.channels;

  /// Whether a channel or role is made.
  bool has(Object part) => !_leftOut.contains(part);

  void set(Object part, bool isMade) {
    isMade ? _leftOut.remove(part) : _leftOut.add(part);
    notifyListeners();
  }

  /// The name of a channel or role as it was typed.
  String nameOf(Object part) =>
      _names[part] ??
      switch (part) {
        ReadyChannel(:final name) || ReadyRole(:final name) => name,
        _ => throw ArgumentError.value(part),
      };

  void rename(Object part, String name) {
    _names[part] = name;
    notifyListeners();
  }

  String _clean(Object part) => cleanLine(
    nameOf(part),
    part is ReadyRole ? longestRoleName : longestChannelName,
  );

  Iterable<ReadyChannel> get _channels => pattern.channels.where(has);
  Iterable<ReadyRole> get _roles => pattern.roles.where(has);

  /// Whether the server starts with the first two channels of any other one instead.
  bool get hasNoChannel => _channels.isEmpty;

  /// What is wrong with the name of a channel or role that is made.
  String? problemOf(Object part) {
    if (!has(part)) return null;
    final isRole = part is ReadyRole;
    final what = isRole ? 'role' : 'channel';
    final name = _clean(part);
    if (name.isEmpty) return 'Give the $what a name.';
    final others = [
      if (isRole) 'everyone',
      for (final other in isRole ? _roles : _channels)
        if (!identical(other, part)) _clean(other).toLowerCase(),
    ];
    return others.contains(name.toLowerCase())
        ? 'There is a $what "$name" already.'
        : null;
  }

  bool get isReady =>
      [..._channels, ..._roles].every((part) => problemOf(part) == null);

  /// Such as "Make 6 channels and 3 roles".
  String get button {
    String count(int count, String one) =>
        count == 1 ? '1 $one' : '$count ${one}s';
    final channels = hasNoChannel
        ? Pattern.empty.channels.length
        : _channels.length;
    return 'Make ${listed([count(channels, 'channel'), if (_roles.isNotEmpty) count(_roles.length, 'role')])}';
  }

  /// What [role] can do and what not, each in a sentence.
  ({String can, String cannot}) says(ReadyRole role) {
    final open = [
      for (final channel in _channels)
        if (!channel.isClosed) _clean(channel),
    ];
    return (
      can: role.can.replaceFirst(
        ReadyRole.openChannels,
        open.isEmpty ? 'channels that are open for everyone' : listed(open),
      ),
      cannot: role.cannot,
    );
  }

  /// Who sees [channel], in words. Null for everyone.
  String? seenBy(ReadyChannel channel) {
    if (!channel.isClosed) return null;
    final all = pattern.roles.where((role) => role.seesClosed);
    final who = listed(all.where(has).map(_clean));
    final missing = all.where((role) => !has(role)).map(_clean).toList();
    final only = 'Only ${who.isEmpty ? 'you' : who}';
    return missing.isEmpty
        ? only
        : '$only, because ${listed(missing)} '
              '${missing.length == 1 ? 'is' : 'are'} not made';
  }

  /// What someone without a role can do, in a sentence.
  String get withoutRole => _roles.isEmpty
      ? 'Without roles, everyone can read, write, talk, share a screen and '
            'record calls.'
      : _channels.any((channel) => channel.isClosed)
      ? 'Someone without a role can only read and write, and doesn’t see the '
            'closed channels.'
      : 'Someone without a role can only read and write.';

  /// The name of the role that an invite gives at first, if it is made.
  String? get forNewPeople =>
      _roles.where((role) => role.isForNewPeople).map(_clean).firstOrNull;

  /// What the server is asked to make. Null for the plain one that it makes by itself.
  Json? get moveIn {
    final isPlain =
        _roles.isEmpty &&
        (hasNoChannel ||
            pattern == Pattern.empty &&
                channels.every((one) => has(one) && _clean(one) == one.name));
    return isPlain ? null : toJson();
  }

  Json toJson() {
    final roles = {
      for (final role in _roles)
        role: MovedRole(
          name: _clean(role),
          permissions: role.permissions,
          color: role.color,
        ),
    };
    // It stays closed without them too.
    final closed = MovedAccess(
      everyone: const MovedRules(deny: {'view_channel'}),
      roles: {
        for (final MapEntry(key: role, value: moved) in roles.entries)
          if (role.seesClosed) moved: const MovedRules(allow: {'view_channel'}),
      },
    );
    final channels = hasNoChannel ? Pattern.empty.channels : _channels;
    return MovePlan(
      source: null,
      name: '',
      everyone: roles.isEmpty
          ? everyoneFrom(const {}, known: const {})
          : onlyWrites,
      known: const {},
      roles: [...roles.values],
      rows: [
        for (final channel in channels)
          MovedChannel(
            name: hasNoChannel ? channel.name : _clean(channel),
            kind: channel.kind,
            access: channel.isClosed ? closed : null,
          ),
      ],
    ).toJson();
  }
}
