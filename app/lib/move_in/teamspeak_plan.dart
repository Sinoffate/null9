import '../api/models.dart';
import 'clean_text.dart';
import 'plan.dart';

/// What a TeamSpeak server says about itself, one object for each line of its answers.
class TeamSpeakAnswers {
  const TeamSpeakAnswers({
    required this.server,
    required this.channels,
    required this.groups,
    required this.channelGroups,
    required this.groupPermissions,
    required this.channelPermissions,
  });

  final Json server;
  final List<Json> channels;
  final List<Json> groups;
  final List<Json> channelGroups;

  /// By the number of the group.
  final Map<String, List<Json>> groupPermissions;

  /// By the number of the channel.
  final Map<String, List<Json>> channelPermissions;
}

/// Groups that people can be in. The others are templates and for tools.
bool isForPeople(Json group) => '${group['type']}' == '1';

/// What gives a permission here: every one of [flags], and more [power] than those in the
/// group for everyone need, which [needed] says.
typedef _Match = ({
  Set<String> gives,
  List<String> flags,
  String? power,
  String? needed,
});

_Match _flags(Set<String> gives, List<String> flags) =>
    (gives: gives, flags: flags, power: null, needed: null);

_Match _over(
  Set<String> gives,
  String power, {
  List<String> flags = const [],
  String? needed,
}) => (gives: gives, flags: flags, power: power, needed: needed);

final _matches = [
  _flags({'connect'}, ['b_channel_join_permanent']),
  _flags({'send_messages'}, ['b_client_channel_textmessage_send']),
  _flags({'manage_messages'}, ['b_channel_textmessage_delete']),
  _flags({'create_invites'}, ['b_virtualserver_token_add']),
  _flags({'view_log'}, ['b_virtualserver_log_view']),
  _flags({'manage_server'}, ['b_virtualserver_modify_name']),
  _flags({'priority_speaker'}, ['b_client_is_priority_speaker']),
  _flags({'view_bans'}, ['b_client_ban_list']),
  _flags({'undo_bans'}, ['b_client_ban_delete']),
  _flags({'make_channels'}, ['b_channel_create_permanent']),
  _flags({'make_temporary_channels'}, ['b_channel_create_temporary']),
  _over({'attach_files'}, 'i_ft_file_upload_power'),
  _over(
    {'kick_members'},
    'i_client_kick_from_server_power',
    needed: 'i_client_needed_kick_from_server_power',
  ),
  _over(
    {'ban_members'},
    'i_client_ban_power',
    flags: ['b_client_ban_create'],
    needed: 'i_client_needed_ban_power',
  ),
  _over(
    {'move_members'},
    'i_client_move_power',
    needed: 'i_client_needed_move_power',
  ),
  _over(
    {'take_out_members'},
    'i_client_kick_from_channel_power',
    needed: 'i_client_needed_kick_from_channel_power',
  ),
  _over({'poke'}, 'i_client_poke_power', needed: 'i_client_needed_poke_power'),
  _over(
    {'delete_channels'},
    'i_channel_delete_power',
    flags: ['b_channel_delete_permanent'],
  ),
  _over(
    {'manage_channels'},
    'i_channel_modify_power',
    flags: ['b_channel_modify_name', 'b_channel_modify_topic'],
  ),
  _over(
    {'arrange_channels'},
    'i_channel_modify_power',
    flags: ['b_channel_modify_sortorder'],
  ),
  _over(
    {'change_channel_sound'},
    'i_channel_modify_power',
    flags: ['b_channel_modify_codec'],
  ),
];

/// What a single channel can ask power for, and the power that each group has for it.
const _inPlaces = [
  (
    'connect',
    'i_channel_needed_join_power',
    'channel_needed_join_power',
    'i_channel_join_power',
  ),
  (
    'view_channel',
    'i_channel_needed_subscribe_power',
    'channel_needed_subscribe_power',
    'i_channel_subscribe_power',
  ),
  (
    'speak',
    'i_client_needed_talk_power',
    'channel_needed_talk_power',
    'i_client_talk_power',
  ),
  (
    'attach_files',
    'i_ft_needed_file_upload_power',
    '',
    'i_ft_file_upload_power',
  ),
];

const _whisperPower = 'i_client_whisper_power';
const _neededWhisperPower = 'i_client_needed_whisper_power';

final _known = {
  for (final match in _matches) ...match.gives,
  // Everyone has these there, unless a channel asks for power.
  'view_channel', 'speak', 'whisper',
};

/// These are no rights of a person, but how a group looks, what others need, and limits.
final _isNoRight = RegExp(
  '_needed_|_max_|_quota_|_storage_|_latency_factor_|_temp_delete_delay|^i_icon_id|'
  '^b_group_is_permanent|^i_group_(auto_update|sort|show_name)',
);

/// Works out what a TeamSpeak server becomes here. Throws a [FormatException] if the answers
/// are not those of one.
MovePlan planFromTeamSpeak(TeamSpeakAnswers answers) {
  try {
    return _Reading(answers).plan();
  } on TypeError {
    throw const FormatException('not a TeamSpeak server');
  }
}

/// What the permissions of one group are.
class _Powers {
  _Powers(List<Json> list) {
    for (final one in list) {
      final name = one['permsid'] as String;
      // It takes the permission away from people who have it from another group. Roles here
      // can't do that, so at least it gives nothing.
      if (_number(one['permnegated']) != 0) {
        _takenAway.add('$name (taken away)');
        continue;
      }
      final value = _number(one['permvalue']);
      _values[name] = value < 0 ? _noLimit : value;
    }
  }

  final Map<String, int> _values = {};
  final List<String> _takenAway = [];
  static const _noLimit = 1 << 40;

  int operator [](String name) => _values[name] ?? 0;
  bool has(String name) => this[name] != 0;

  bool gives(_Match match, _Powers everyone) {
    if (!match.flags.every(has)) return false;
    final power = match.power;
    if (power == null) return true;
    final needed = match.needed;
    return has(power) && this[power] >= (needed == null ? 0 : everyone[needed]);
  }

  /// What it has that nothing in [used] stands for.
  List<String> except(Set<String> used) => [
    for (final MapEntry(:key, :value) in _values.entries)
      if (value != 0 && !used.contains(key) && !_isNoRight.hasMatch(key)) key,
    ..._takenAway,
  ]..sort();
}

int _number(Object? value) => switch (value) {
  final int number => number,
  final String text => int.parse(text),
  null => 0,
  _ => throw const FormatException('not a number'),
};

class _Reading {
  _Reading(this._answers)
    : _everyone = _Powers(
        _answers.groupPermissions['${_answers.server[_defaultGroup]}'] ??
            const [],
      );

  static const _defaultGroup = 'virtualserver_default_server_group';

  final TeamSpeakAnswers _answers;
  final _Powers _everyone;
  final Map<MovedRole, _Powers> _roles = {};
  late final Set<String> _forEveryone;

  MovePlan plan() {
    _forEveryone = everyoneFrom({
      'view_channel',
      'speak',
      if (_everyone[_whisperPower] >= _everyone[_neededWhisperPower]) 'whisper',
      for (final match in _matches)
        if (_everyone.gives(match, _everyone)) ...match.gives,
    }, known: _known);
    _readRoles();
    final (rows, groups) = _readChannels();
    final channelGroups = [
      for (final group in _answers.channelGroups)
        if (isForPeople(group))
          cleanName('${group['name']}', longestRoleName, ifEmpty: 'Group'),
    ];
    return MovePlan(
      source: MoveSource.teamspeak,
      everyoneUnmatched: _everyone.except(
        _usedBy(_matches.where((match) => _everyone.gives(match, _everyone))),
      ),
      name: cleanName(
        '${_answers.server['virtualserver_name']}',
        longestChannelName,
        ifEmpty: 'New server',
      ),
      everyone: _forEveryone,
      known: _known,
      roles: _roles.keys.toList(),
      rows: rows,
      groups: groups,
      notes: [
        if (channelGroups.isNotEmpty)
          'Roles for a single channel are not copied: '
              '${channelGroups.join(', ')}.',
      ],
    );
  }

  void _readRoles() {
    final standard = '${_answers.server[_defaultGroup]}';
    final read = [
      for (final group in _answers.groups)
        if (isForPeople(group) && '${group['sgid']}' != standard)
          (group, _Powers(_answers.groupPermissions['${group['sgid']}'] ?? [])),
    ];
    // There, no group is above another. Those with more power come first.
    read.sort((a, b) {
      for (final name in const [
        'i_group_modify_power',
        'i_client_kick_from_server_power',
        'i_channel_join_power',
      ]) {
        final order = b.$2[name].compareTo(a.$2[name]);
        if (order != 0) return order;
      }
      for (final name in const ['sortid', 'sgid']) {
        final order = _number(a.$1[name]).compareTo(_number(b.$1[name]));
        if (order != 0) return order;
      }
      return 0;
    });
    for (final (group, powers) in read) {
      final given = [
        for (final match in _matches)
          if (powers.gives(match, _everyone)) match,
      ];
      final role = MovedRole(
        name: cleanName('${group['name']}', longestRoleName, ifEmpty: 'Role'),
        permissions: {
          for (final match in given) ...match.gives,
          if (!_forEveryone.contains('whisper') &&
              powers[_whisperPower] >= _everyone[_neededWhisperPower])
            'whisper',
        },
        wasAdministrator: powers.has('b_virtualserver_servergroup_create'),
        unmatched: powers.except(_usedBy(given)),
      );
      _roles[role] = powers;
    }
  }

  static Set<String> _usedBy(Iterable<_Match> given) => {
    for (final match in given) ...[...match.flags, ?match.power],
    for (final (_, _, _, power) in _inPlaces) power,
    _whisperPower,
  };

  (List<MovedRow>, List<MovedGroup>) _readChannels() {
    final all = [
      for (final channel in _answers.channels)
        // The others go away by themselves.
        if (_number(channel['channel_flag_permanent']) != 0 ||
            _number(channel['channel_flag_semi_permanent']) != 0)
          channel,
    ];
    final ids = {for (final one in _answers.channels) one['cid'] as String};
    if (ids.length != _answers.channels.length) {
      throw const FormatException('one number for two channels');
    }
    final below = <String, List<Json>>{};
    for (final one in all) {
      final parent = '${one['pid']}';
      (below[ids.contains(parent) ? parent : '0'] ??= []).add(one);
    }
    final seen = <Json>{};
    // Each channel with everything below it, and how deep that is.
    List<(Json, int)> walk(Json channel, int depth) => [
      if (seen.add(channel)) ...[
        (channel, depth),
        for (final one in _inOrder(below['${channel['cid']}'] ?? const []))
          ...walk(one, depth + 1),
      ],
    ];
    final trees = [
      for (final one in _inOrder(below['0'] ?? const [])) walk(one, 0),
      // Those that are below each other, which a real server never says.
      for (final one in all)
        if (!seen.contains(one)) walk(one, 0),
    ];

    final rows = <MovedRow>[];
    final groups = <MovedGroup>[];
    final spacers = <MovedSpacer>[];
    // Channels outside groups come first here, so a spacer goes with the one below it.
    // Without one, it ends what is above it.
    void endWithSpacers() {
      (groups.lastOrNull?.rows ?? rows).addAll(spacers);
      spacers.clear();
    }

    for (final tree in trees) {
      final (top, _) = tree.first;
      if (tree.length > 1) {
        endWithSpacers();
        groups.add(_group(tree));
      } else if (_spacer('${top['channel_name']}') case final spacer?) {
        spacers.add(spacer);
      } else {
        rows
          ..addAll(spacers)
          ..add(_channel(top, _name(top)));
        spacers.clear();
      }
    }
    endWithSpacers();
    return (rows, groups);
  }

  /// Each channel says which one is above it.
  static List<Json> _inOrder(List<Json> channels) {
    final after = {
      for (final one in channels.reversed) '${one['channel_order'] ?? 0}': one,
    };
    final sorted = <Json>{};
    var next = after['0'];
    while (next != null && sorted.add(next)) {
      next = after['${next['cid']}'];
    }
    return [...sorted, ...channels.where((one) => !sorted.contains(one))];
  }

  static String _name(Json channel) => cleanName(
    channel['channel_name'] as String,
    longestChannelName,
    ifEmpty: 'channel',
  );

  static bool _hasNoRoom(Json channel) =>
      channel['channel_maxclients'] != null &&
      _number(channel['channel_maxclients']) == 0;

  /// A channel with others below it. Deeper ones are in the same group.
  MovedGroup _group(List<(Json, int)> tree) {
    final byId = {for (final (one, _) in tree) one['cid']: one};
    final top = _name(tree.first.$1);
    MovedChannel channel(Json one, int depth) {
      final own = _name(one);
      if (depth < 2) return _channel(one, own);
      // Here a group has one level, so the name says where it was.
      final parents = [
        for (
          var above = byId[one['pid']];
          above != null && above != tree.first.$1;
          above = byId[above['pid']]
        )
          _name(above),
      ];
      return _channel(
        one,
        cleanLine('${parents.first}: $own', longestChannelName),
        wasIn: [top, ...parents.reversed].join(', '),
      );
    }

    return MovedGroup(
      name: top,
      rows: [
        for (final (one, depth) in tree)
          // Nobody could be in it: it was only a heading.
          if (depth > 0 || !_hasNoRoom(one)) channel(one, depth),
      ],
    );
  }

  static MovedSpacer? _spacer(String name) {
    final match = RegExp(
      r'^\[([lcr*]?)spacer[^\]]*\](.*)$',
      caseSensitive: false,
    ).firstMatch(name);
    if (match == null) return null;
    final text = cleanLine(match[2]!, longestHeading);
    final isRepeated = match[1] == '*';
    if (text.isEmpty) return const MovedSpacer(SpacerStyle.gap);
    if (isRepeated || !RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(text)) {
      return const MovedSpacer(SpacerStyle.line);
    }
    return MovedSpacer(
      SpacerStyle.heading,
      text: text,
      align: switch (match[1]!.toLowerCase()) {
        'c' => SpacerAlign.center,
        'r' => SpacerAlign.right,
        _ => SpacerAlign.left,
      },
    );
  }

  MovedChannel _channel(Json channel, String name, {String? wasIn}) {
    final own = _Powers(
      _answers.channelPermissions['${channel['cid']}'] ?? const [],
    );
    final hasPassword = _number(channel['channel_flag_password']) != 0;
    final hasNoRoom = _hasNoRoom(channel);
    final closed = <String>{};
    final open = <MovedRole, Set<String>>{};
    for (final (name, needed, field, power) in _inPlaces) {
      final listed = _number(channel[field]);
      final enough = [own[needed], listed].reduce((a, b) => a > b ? a : b);
      final isLocked = name == 'connect' && (hasPassword || hasNoRoom);
      if (!isLocked && _everyone[power] >= enough) continue;
      closed.add(name);
      for (final MapEntry(key: role, value: powers) in _roles.entries) {
        final mayElsewhere =
            _forEveryone.contains(name) || role.permissions.contains(name);
        final passes =
            powers[power] >= enough &&
            (name != 'connect' ||
                (!hasPassword ||
                        powers.has('b_channel_join_ignore_password')) &&
                    (!hasNoRoom ||
                        powers.has('b_channel_join_ignore_maxclients')));
        if (mayElsewhere && passes) (open[role] ??= {}).add(name);
      }
    }
    final codec = _number(channel['channel_codec']);
    return MovedChannel(
      name: name,
      kind: ChannelKind.voice,
      topic: cleanLine('${channel['channel_topic'] ?? ''}', longestTopic),
      // CELT and Opus for music.
      isMusic: codec == 3 || codec == 5,
      access: closed.isEmpty
          ? null
          : MovedAccess(
              everyone: MovedRules(deny: closed),
              roles: {
                for (final MapEntry(:key, :value) in open.entries)
                  key: MovedRules(allow: value),
              },
            ),
      notes: [
        if (wasIn != null) 'Was in $wasIn.',
        if (hasPassword)
          'Had a password, which Null9 does not have. It is closed until you '
              'let a role in.',
        if (hasNoRoom)
          'Had no room for anyone. It is closed until you let a role in.',
      ],
    );
  }
}
