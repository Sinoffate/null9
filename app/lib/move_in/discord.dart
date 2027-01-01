import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../api/models.dart';
import 'clean_text.dart';
import 'plan.dart';

/// The code in a link to a server template, or a [MoveException] that says what to paste.
String templateCode(String pasted) {
  final match = RegExp(
    r'^(?:(?:https?://)?(?:www\.)?'
    r'(?:discord\.new/|(?:discord|discordapp)\.com/template/))?'
    r'([A-Za-z0-9]{2,64})/?$',
  ).firstMatch(pasted.trim());
  if (match == null) {
    throw const MoveException(
      'Paste the link of a server template, like https://discord.new/abc123.',
    );
  }
  return match[1]!;
}

/// Reads a server template from Discord. It holds no people and no messages, and needs no
/// account. Discord learns the internet address of this device.
class DiscordTemplates {
  DiscordTemplates({Uri? server, this.timeout = const Duration(seconds: 15)})
    : _server = server ?? Uri.https('discord.com');

  final Uri _server;
  final Duration timeout;

  static const _largest = 4 * 1024 * 1024;

  Future<MovePlan> read(String code) async {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..userAgent = 'Null9';
    try {
      return await () async {
        final request = await client.getUrl(
          _server.replace(path: '/api/v10/guilds/templates/$code'),
        );
        request.followRedirects = false;
        final response = await request.close();
        switch (response.statusCode) {
          case HttpStatus.ok:
            break;
          case HttpStatus.notFound:
            throw const MoveException(
              'Discord has no template with that link. Someone may have '
              'deleted it.',
            );
          case HttpStatus.tooManyRequests:
            throw const MoveException(
              'Discord asks to wait. Try again in a few minutes.',
            );
          default:
            throw const MoveException('Discord did not give out the template.');
        }
        final bytes = BytesBuilder(copy: false);
        await for (final part in response) {
          bytes.add(part);
          if (bytes.length > _largest) throw const FormatException();
        }
        return planFromTemplate(jsonDecode(utf8.decode(bytes.takeBytes())));
      }().timeout(timeout);
    } on FormatException {
      throw const MoveException('Discord answered something unexpected.');
    } on TimeoutException {
      throw const MoveException('Discord did not answer.');
    } on IOException {
      throw const MoveException('Discord did not answer.');
    } finally {
      client.close(force: true);
    }
  }
}

/// What a permission of Discord is here: its bit, its name there, and those of Null9.
const _permissions = [
  (0, 'Create Invite', {'create_invites'}),
  (1, 'Kick Members', {'kick_members'}),
  (2, 'Ban Members', {'ban_members', 'view_bans', 'undo_bans'}),
  (
    4,
    'Manage Channels',
    {
      'manage_channels', 'make_channels', 'delete_channels', //
      'arrange_channels', 'change_channel_sound',
    },
  ),
  (
    5,
    'Manage Server',
    {
      'manage_server', 'limit_shares', 'switch_recording', //
      'set_away_channel', 'manage_invites',
    },
  ),
  (6, 'Add Reactions', {'add_reactions'}),
  (7, 'View Audit Log', {'view_log'}),
  (8, 'Priority Speaker', {'priority_speaker'}),
  (9, 'Video', {'share_screen', 'start_streams', 'share_sound', 'use_camera'}),
  (10, 'View Channels', {'view_channel'}),
  (11, 'Send Messages', {'send_messages'}),
  (12, 'Send Text-to-Speech Messages', <String>{}),
  (13, 'Manage Messages', {'manage_messages', 'remove_reactions'}),
  (14, 'Embed Links', <String>{}),
  (15, 'Attach Files', {'attach_files'}),
  (16, 'Read Message History', <String>{}),
  (17, 'Mention Everyone', <String>{}),
  (18, 'Use External Emoji', <String>{}),
  (19, 'View Server Insights', <String>{}),
  (20, 'Connect', {'connect'}),
  (21, 'Speak', {'speak'}),
  (22, 'Mute Members', {'mute_members'}),
  (23, 'Deafen Members', <String>{}),
  (
    24,
    'Move Members',
    {'move_members', 'take_out_members', 'join_full_channels'},
  ),
  (25, 'Use Voice Activity', <String>{}),
  (26, 'Change Nickname', <String>{}),
  (27, 'Manage Nicknames', <String>{}),
  (
    28,
    'Manage Roles',
    {
      'manage_roles',
      'give_roles',
      'change_channel_permissions',
      'explain_access',
    },
  ),
  (29, 'Manage Webhooks', <String>{}),
  (30, 'Manage Expressions', {'manage_emoji'}),
  (31, 'Use Application Commands', <String>{}),
  (32, 'Request to Speak', <String>{}),
  (33, 'Manage Events', <String>{}),
  (34, 'Manage Threads', <String>{}),
  (35, 'Create Public Threads', <String>{}),
  (36, 'Create Private Threads', <String>{}),
  (37, 'Use External Stickers', <String>{}),
  (38, 'Send Messages in Threads', <String>{}),
  (39, 'Use Activities', <String>{}),
  (40, 'Time Out Members', {'time_out_members'}),
  (41, 'View Monetization Insights', <String>{}),
  (42, 'Use Soundboard', <String>{}),
  (43, 'Create Expressions', <String>{}),
  (44, 'Create Events', <String>{}),
  (45, 'Use External Sounds', <String>{}),
  (46, 'Send Voice Messages', <String>{}),
  // Discord took this one away, but its templates still have it.
  (47, 'Use Clyde AI', <String>{}),
  (48, 'Set Voice Channel Status', <String>{}),
  (49, 'Create Polls', <String>{}),
  (50, 'Use External Apps', <String>{}),
  (51, 'Pin Messages', {'pin_messages'}),
  (52, 'Bypass Slowmode', <String>{}),
];

const _administrator = 1 << 3;

final _known = {for (final (_, _, names) in _permissions) ...names};

/// Works out what a template becomes here. Throws a [FormatException] if it isn't one.
MovePlan planFromTemplate(Object? json) {
  try {
    final guild = (json as Json)['serialized_source_guild'] as Json;
    return _Template(guild).plan();
  } on TypeError {
    throw const FormatException('not a template');
  }
}

class _Template {
  _Template(this._guild)
    : _channels = [...(_guild['channels'] as List).cast<Json>()] {
    // The list has them in no particular order, and those in one place can share a number.
    final places = {for (final (at, one) in _channels.indexed) one: at};
    int position(Json one) => one['position'] as int? ?? 0;
    _channels.sort((a, b) {
      final order = position(a).compareTo(position(b));
      return order == 0 ? places[a]!.compareTo(places[b]!) : order;
    });
  }

  final Json _guild;
  final List<Json> _channels;

  /// By the number that the template has for each.
  final Map<String, MovedRole> _roles = {};

  static const _category = 4;
  static const _everyone = '0';

  MovePlan plan() {
    final listed = (_guild['roles'] as List).cast<Json>();
    var everyone = 0;
    for (final role in listed) {
      final bits = _bits(role['permissions']);
      if ('${role['id']}' == _everyone) {
        everyone = bits;
        continue;
      }
      final color = role['color'] as int? ?? 0;
      _roles['${role['id']}'] = MovedRole(
        name: cleanName('${role['name']}', longestRoleName, ifEmpty: 'Role'),
        permissions: _names(bits),
        color: color == 0
            ? null
            : '#${(color & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
        wasAdministrator: bits & _administrator != 0,
        unmatched: _unmatched(bits),
      );
    }
    bool isIn(Json channel, Object? parent) => channel['parent_id'] == parent;
    final categories = [
      for (final one in _channels)
        if (one['type'] == _category) one,
    ];
    final ids = {for (final one in categories) one['id']};
    final skipped = [
      for (final one in _channels)
        if (one['type'] != _category && _kind(one) == null)
          cleanName('${one['name']}', longestChannelName, ifEmpty: 'channel'),
    ];
    return MovePlan(
      source: MoveSource.discord,
      everyoneUnmatched: _unmatched(everyone),
      name: cleanName(
        '${_guild['name']}',
        longestChannelName,
        ifEmpty: 'New server',
      ),
      everyone: everyoneFrom(_names(everyone), known: _known),
      known: _known,
      // It starts with everyone, which is the lowest.
      roles: _roles.values.toList().reversed.toList(),
      rows: [
        for (final one in _channels)
          if (one['type'] != _category && !ids.contains(one['parent_id']))
            ?_channel(one, null),
      ],
      groups: [
        for (final category in categories)
          MovedGroup(
            name: cleanName(
              '${category['name']}',
              longestChannelName,
              ifEmpty: 'Group',
            ),
            access: _access(category),
            notes: _accessNotes(category),
            unmatched: _unmatchedIn(category),
            rows: [
              for (final one in _channels)
                if (isIn(one, category['id'])) ?_channel(one, category),
            ],
          ),
      ],
      notes: [
        if (everyone & _administrator != 0)
          'Everyone was an administrator there. That is not copied.',
        if (skipped.isNotEmpty)
          'Null9 has nothing like these channels: ${skipped.join(', ')}.',
      ],
    );
  }

  static ChannelKind? _kind(Json channel) => switch (channel['type']) {
    // Text, announcements, forums and media.
    0 || 5 || 15 || 16 => ChannelKind.text,
    2 || 13 => ChannelKind.voice,
    _ => null,
  };

  MovedChannel? _channel(Json channel, Json? category) {
    final kind = _kind(channel);
    if (kind == null) return null;
    final type = channel['type'];
    final isStage = type == 13;
    var access = _access(channel);
    if (isStage) {
      // Only who is asked to can speak on a stage.
      final MovedRules(:allow, :deny) = access.everyone;
      access = MovedAccess(
        everyone: MovedRules(
          allow: allow.difference({'speak'}),
          deny: {...deny, 'speak'},
        ),
        roles: access.roles,
      );
    }
    final isLikeCategory =
        category != null && !isStage && _sameRules(channel, category);
    final hasOwn = category != null || !_isEmpty(access);
    return MovedChannel(
      name: cleanName(
        '${channel['name']}',
        longestChannelName,
        ifEmpty: 'channel',
      ),
      kind: kind,
      topic: cleanLine('${channel['topic'] ?? ''}', longestTopic),
      access: hasOwn && !isLikeCategory ? access : null,
      notes: [
        if (type == 5)
          'Was for announcements. It is a normal text channel here.',
        if (type == 15 || type == 16)
          'Was a forum. It is a normal text channel here.',
        if (isStage)
          'Was a stage. Nobody can talk until you allow it for a role.',
        if (channel['nsfw'] == true)
          'Was marked for adults. Null9 has no such mark.',
        if ((channel['rate_limit_per_user'] as int? ?? 0) > 0)
          'Had slow mode, which is not copied.',
        if ((channel['user_limit'] as int? ?? 0) > 0)
          'Had room for ${channel['user_limit']} people. It has no limit here.',
        ..._accessNotes(channel),
      ],
      unmatched: _unmatchedIn(channel),
    );
  }

  static bool _isEmpty(MovedAccess access) =>
      access.everyone.isEmpty && access.roles.values.every((r) => r.isEmpty);

  static List<Json> _overwrites(Json channel) =>
      (channel['permission_overwrites'] as List? ?? const []).cast();

  /// Whether an exception is for a role. The others are for one person.
  static bool _isForRole(Json overwrite) =>
      const {0, '0', 'role', null}.contains(overwrite['type']);

  MovedAccess _access(Json channel) {
    var everyone = const MovedRules();
    final roles = <MovedRole, MovedRules>{};
    for (final one in _overwrites(channel)) {
      if (!_isForRole(one)) continue;
      Set<String> names(String field) =>
          _names(_bits(one[field])).where(fitsPlaces).toSet();
      final rules = MovedRules(allow: names('allow'), deny: names('deny'));
      if ('${one['id']}' == _everyone) {
        everyone = rules;
      } else if (_roles['${one['id']}'] case final role?) {
        if (!rules.isEmpty) roles[role] = rules;
      }
    }
    return MovedAccess(everyone: everyone, roles: roles);
  }

  static List<String> _accessNotes(Json channel) => [
    if (!_overwrites(channel).every(_isForRole))
      'Had exceptions for single people, which are not copied.',
  ];

  static List<String> _unmatchedIn(Json channel) => _unmatched(
    [
      for (final one in _overwrites(channel))
        if (_isForRole(one)) ...[_bits(one['allow']), _bits(one['deny'])],
    ].fold(0, (all, bits) => all | bits),
  );

  /// Discord calls a channel "synced" when it has the same exceptions as its category.
  static bool _sameRules(Json one, Json other) {
    Map<String, (int, int)> rules(Json channel) => {
      for (final o in _overwrites(channel))
        if (_bits(o['allow']) | _bits(o['deny']) != 0)
          '${o['type']} ${o['id']}': (_bits(o['allow']), _bits(o['deny'])),
    };
    final (a, b) = (rules(one), rules(other));
    return a.length == b.length &&
        a.entries.every((entry) => b[entry.key] == entry.value);
  }
}

/// A number, or a text with one, depending on how old the template is.
int _bits(Object? value) => switch (value) {
  final int bits => bits,
  final String text => int.parse(text),
  null => 0,
  _ => throw const FormatException('not a set of permissions'),
};

Set<String> _names(int bits) => {
  for (final (bit, _, names) in _permissions)
    if (bits & (1 << bit) != 0) ...names,
};

/// What Null9 has nothing for, in Discord's words.
List<String> _unmatched(int bits) {
  final known = {
    for (final (bit, _, _) in _permissions) bit,
    3, // Administrator, which the preview asks about.
  };
  return [
    for (final (bit, name, names) in _permissions)
      if (names.isEmpty && bits & (1 << bit) != 0) name,
    for (var bit = 0; bit < 63; bit++)
      if (!known.contains(bit) && bits & (1 << bit) != 0) 'Permission $bit',
  ];
}
