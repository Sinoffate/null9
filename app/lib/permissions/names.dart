import '../api/models.dart';

/// Where a permission is shown among those for the whole server.
enum PermissionSection {
  messages('Messages'),
  calls('Calls'),
  people('People'),
  server('Server');

  const PermissionSection(this.title);
  final String title;
}

/// Where a permission can be set besides the whole server.
enum _Reach { serverOnly, group, text, voice, both }

/// The words for one permission.
class PermissionInfo {
  const PermissionInfo._(
    this.name,
    this._reach,
    this.onServer, {
    String? here,
    this.detail,
    this.alsoFor = '',
  }) : here = here ?? onServer;

  /// What the server calls it.
  final String name;
  final _Reach _reach;

  /// For the whole server, and for one channel or group.
  final String onServer;
  final String here;
  final String? detail;

  /// Other words that someone may look for, in lower case.
  final String alsoFor;

  /// Whether it can be set for a [kind] of channel, or for a group, which can hold both.
  bool _fits(ChannelKind? kind) => switch (_reach) {
    _Reach.serverOnly => false,
    // Such a channel always follows its group.
    _Reach.group => kind == null,
    _Reach.both => true,
    _Reach.text => kind != ChannelKind.voice,
    _Reach.voice => kind != ChannelKind.text,
  };

  /// Whether it can be set for some channels or groups at all.
  bool get fitsPlaces => _reach != _Reach.serverOnly;

  bool _matches(String text) =>
      onServer.toLowerCase().contains(text) ||
      here.toLowerCase().contains(text) ||
      alsoFor.contains(text);
}

/// One row in a list of permissions: a permission, or several under one name.
class PermissionGroup {
  const PermissionGroup._(
    this.section,
    this.title,
    this.parts, {
    String? here,
    this.detail,
    this.isHeading = false,
  }) : here = here ?? title;

  PermissionGroup._one(this.section, PermissionInfo permission)
    : title = permission.onServer,
      here = permission.here,
      detail = permission.detail,
      isHeading = false,
      parts = [permission];

  final PermissionSection section;

  /// For the whole server, and for one channel or group.
  final String title;
  final String here;
  final String? detail;

  /// Those under this name. An older server knows only the first, which it calls the same and
  /// which stands for all of them there.
  final List<PermissionInfo> parts;

  /// Whether the parts have nothing to do with each other, so that nobody sets them at once.
  final bool isHeading;

  bool get hasParts => parts.length > 1;

  /// Whether [names] holds all of this, so that its own name says it.
  bool _isAllOf(Set<String> names, {required bool isHere}) {
    final those = isHere ? parts.where((part) => part.fitsPlaces) : parts;
    return !isHeading &&
        those.length > 1 &&
        those.every((part) => names.contains(part.name));
  }

  /// What the permissions in [names] are called that belong to this row, for one place or for
  /// the whole server.
  Iterable<String> wordsFor(Set<String> names, {required bool isHere}) =>
      _isAllOf(names, isHere: isHere)
      ? [isHere ? here : title]
      : [
          for (final part in parts)
            if (names.contains(part.name)) isHere ? part.here : part.onServer,
        ];

  /// This as a server has it where nobody holds a role in one place only.
  PermissionGroup get _withoutPlaceRoles =>
      !parts.any((part) => part.name == _giveRoles)
      ? this
      : PermissionGroup._(
          section,
          title,
          [
            for (final part in parts)
              part.name == _giveRoles
                  ? PermissionInfo._(
                      part.name,
                      _Reach.serverOnly,
                      part.onServer,
                      detail: part.detail,
                      alsoFor: part.alsoFor,
                    )
                  : part,
          ],
          // Without giving roles.
          here: 'Change its permissions',
          detail: detail,
          isHeading: isHeading,
        );

  /// This as a server has it that does not know the parts.
  Iterable<PermissionGroup> get _asBefore {
    if (isHeading) {
      return [
        for (final part in parts)
          if (!_new.contains(part.name)) PermissionGroup._one(section, part),
      ];
    }
    // No server without the parts knows these.
    if (const {
      _poke,
      _camera,
      _guests,
      makeEvents,
      openIncidents,
      restartGameServers,
      giveBadges,
      editShelf,
      _copies,
      handleReports,
      _lockDown,
    }.contains(parts.first.name)) {
      return const [];
    }
    if (!hasParts) return [this];
    final first = parts.first;
    return [
      PermissionGroup._one(
        section,
        PermissionInfo._(
          first.name,
          // It also stands for a part that every place can have.
          parts.any((part) => part._reach == _Reach.both)
              ? _Reach.both
              : first._reach,
          title,
          here: here,
          detail: detail,
          alsoFor: parts.map((part) => part.alsoFor).join(' '),
        ),
      ),
    ];
  }

  /// This with fewer parts. Null without any. The last one stands for itself.
  PermissionGroup? _where(bool Function(PermissionInfo permission) test) {
    final left = [...parts.where(test)];
    if (left.length == parts.length) return this;
    if (left.length < 2) {
      return left.isEmpty ? null : PermissionGroup._one(section, left.single);
    }
    return PermissionGroup._(
      section,
      title,
      left,
      here: here,
      detail: detail,
      isHeading: isHeading,
    );
  }

  /// Those of its parts that someone may mean by [text], which is in lower case. All of them
  /// when it is the row itself.
  List<PermissionInfo> matching(String text) =>
      title.toLowerCase().contains(text) || here.toLowerCase().contains(text)
      ? parts
      : [
          for (final part in parts)
            if (part._matches(text)) part,
        ];
}

/// Permissions that everyone had before there was a name for them.
const _new = {'record_calls', 'use_join_sound'};
const _poke = 'poke';
const giveBadges = 'give_badges';

/// Lets someone change the game shelf, and read all that is on it.
const editShelf = 'edit_shelf';
const _guests = 'invite_guests';
const makeEvents = 'make_events';
const openIncidents = 'open_incidents';
const restartGameServers = 'restart_game_servers';
const _camera = 'use_camera';
const _lockDown = 'lock_down';
const _copies = 'save_copies';

/// Lets someone read what people report.
const handleReports = 'handle_reports';

const _messages = PermissionSection.messages;
const _calls = PermissionSection.calls;
const _people = PermissionSection.people;
const _server = PermissionSection.server;

/// Every permission that this version of the app has words for, in the rows that show them.
const _groups = [
  PermissionGroup._(
    _messages,
    'See channels and read them',
    here: 'See the channel and read it',
    [
      PermissionInfo._(
        'view_channel',
        _Reach.both,
        'See channels and read them',
        here: 'See the channel and read it',
        alsoFor: 'view hide private',
      ),
    ],
  ),
  PermissionGroup._(_messages, 'Write messages', [
    PermissionInfo._(
      'send_messages',
      _Reach.text,
      'Write messages',
      alsoFor: 'send chat post',
    ),
  ]),
  PermissionGroup._(_messages, 'Share files', [
    PermissionInfo._(
      'attach_files',
      _Reach.text,
      'Share files',
      alsoFor: 'attach upload pictures images',
    ),
    PermissionInfo._(
      'share_themes',
      _Reach.serverOnly,
      'Share themes',
      detail: 'With everyone on the server. Also takes Write messages',
    ),
  ]),
  PermissionGroup._(_messages, 'Add reactions', [
    PermissionInfo._(
      'add_reactions',
      _Reach.text,
      'Add reactions',
      alsoFor: 'emoji',
    ),
  ]),
  PermissionGroup._(_messages, "Delete other people's messages", [
    PermissionInfo._(
      'manage_messages',
      _Reach.text,
      'Delete messages',
      detail: 'Those of other people',
      alsoFor: 'remove moderate',
    ),
    PermissionInfo._(
      'remove_reactions',
      _Reach.text,
      'Remove reactions',
      detail: 'Those of other people',
      alsoFor: 'delete emoji',
    ),
    PermissionInfo._(
      'pin_messages',
      _Reach.text,
      'Pin messages',
      detail: 'Also those of other people',
      alsoFor: 'unpin moderate',
    ),
    PermissionInfo._(
      'remove_themes',
      _Reach.serverOnly,
      'Remove themes',
      detail: 'Those that other people shared',
      alsoFor: 'delete',
    ),
    PermissionInfo._(
      'turn_off_banners',
      _Reach.serverOnly,
      "Turn off someone's banner",
      detail: 'The wide picture in their profile',
      alsoFor: 'delete picture',
    ),
  ]),
  PermissionGroup._(_messages, 'Save copies of channels', [
    PermissionInfo._(
      _copies,
      _Reach.text,
      'Save copies of channels',
      here: 'Save copies of the channel',
      detail:
          'For channels that they can read. The channel is told. It is a promise of '
          'the app, not a lock: whoever can read a channel can also copy it by hand.',
      alsoFor: 'export download backup archive',
    ),
  ]),
  PermissionGroup._(_calls, 'Join calls', [
    PermissionInfo._(
      'connect',
      _Reach.voice,
      'Join calls',
      alsoFor: 'connect voice listen watch',
    ),
  ]),
  PermissionGroup._(_calls, 'Talk in calls', [
    PermissionInfo._(
      'speak',
      _Reach.voice,
      'Talk in calls',
      alsoFor: 'speak microphone voice',
    ),
  ]),
  PermissionGroup._(_calls, 'Whisper', [
    PermissionInfo._(
      'whisper',
      _Reach.voice,
      'Whisper',
      detail: 'Talk to some people only, also in other channels',
    ),
  ]),
  PermissionGroup._(_calls, 'Share a screen', [
    PermissionInfo._(
      'share_screen',
      _Reach.voice,
      'Share in the call',
      alsoFor: 'screen window video',
    ),
    PermissionInfo._(
      'start_streams',
      _Reach.voice,
      'Stream without joining the call',
      detail: 'Also takes Share in the call',
      alsoFor: 'screen obs live',
    ),
    PermissionInfo._(
      'share_sound',
      _Reach.voice,
      'Send the sound of a share',
      detail: 'Also takes Talk in calls',
      alsoFor: 'audio screen',
    ),
  ]),
  PermissionGroup._(_calls, 'Use a camera', [
    PermissionInfo._(
      _camera,
      _Reach.voice,
      'Use a camera',
      detail: 'Everyone in the call sees it',
      alsoFor: 'video webcam',
    ),
  ]),
  PermissionGroup._(_calls, 'Mute people in a call', [
    PermissionInfo._(
      'mute_members',
      _Reach.voice,
      'Mute people',
      detail: 'In a call, for everyone',
      alsoFor: 'silence moderate',
    ),
    PermissionInfo._(
      'turn_off_join_sounds',
      _Reach.serverOnly,
      "Turn off someone's join sound",
      alsoFor: 'mute',
    ),
  ]),
  PermissionGroup._(_calls, 'Move people or take them out', [
    PermissionInfo._(
      'move_members',
      _Reach.voice,
      'Move people',
      detail: 'To another call',
      alsoFor: 'drag',
    ),
    PermissionInfo._(
      'take_out_members',
      _Reach.voice,
      'Take people out of a call',
      alsoFor: 'kick remove disconnect',
    ),
    PermissionInfo._(
      'join_full_channels',
      _Reach.voice,
      'Join a full channel',
      detail: 'Temporary channels can have a limit',
      alsoFor: 'limit',
    ),
  ]),
  PermissionGroup._(_calls, 'Extras in calls', isHeading: true, [
    PermissionInfo._(
      'make_temporary_channels',
      _Reach.group,
      'Make temporary voice channels',
      detail: 'They go away 5 minutes after the last person leaves',
      alsoFor: 'create',
    ),
    PermissionInfo._(
      'priority_speaker',
      _Reach.voice,
      'Be a priority speaker',
      detail: 'While they talk, the others are quieter',
    ),
    PermissionInfo._(
      'record_calls',
      _Reach.voice,
      'Record calls',
      detail: 'Everyone in the call sees it. The server can turn this off',
      alsoFor: 'recording save',
    ),
    PermissionInfo._(
      'use_join_sound',
      _Reach.serverOnly,
      'Use a join sound',
      detail: 'Others hear it when they join',
      alsoFor: 'soundboard',
    ),
  ]),
  PermissionGroup._(_people, 'Poke people', [
    PermissionInfo._(
      _poke,
      _Reach.serverOnly,
      'Poke people',
      detail: 'Opens a window for them and asks for their attention',
      alsoFor: 'nudge attention',
    ),
  ]),
  PermissionGroup._(_people, 'Make and give badges', [
    PermissionInfo._(
      giveBadges,
      _Reach.serverOnly,
      'Make and give badges',
      detail: 'They show on the profile of whoever wants theirs',
      alsoFor: 'achievements awards medals emoji',
    ),
  ]),
  PermissionGroup._(_people, 'Plan events', [
    PermissionInfo._(
      makeEvents,
      _Reach.serverOnly,
      'Plan events',
      detail: 'Also change events of others and call them off',
      alsoFor: 'make create game night calendar',
    ),
  ]),
  PermissionGroup._(_people, 'Open channels when something breaks', [
    PermissionInfo._(
      openIncidents,
      _Reach.serverOnly,
      'Open channels when something breaks',
      detail: 'Also take over from others, and say that it works again',
      alsoFor: 'incident outage down broke',
    ),
  ]),
  PermissionGroup._(_people, 'Edit the game shelf', [
    PermissionInfo._(
      editShelf,
      _Reach.serverOnly,
      'Edit the game shelf',
      detail:
          'Also read everything on it, with all addresses and passwords, '
          'whoever it is for',
      alsoFor: 'games servers how to join mods',
    ),
  ]),
  PermissionGroup._(_people, 'Invite people', [
    PermissionInfo._(
      'create_invites',
      _Reach.serverOnly,
      'Invite people',
      alsoFor: 'create link',
    ),
  ]),
  PermissionGroup._(_people, 'Invite guests', [
    PermissionInfo._(
      _guests,
      _Reach.voice,
      'Invite guests',
      detail: 'Into one call, without an account, for a day at most',
      alsoFor: 'guest pass visitor link',
    ),
  ]),
  PermissionGroup._(_people, 'Give and end timeouts', [
    PermissionInfo._(
      'time_out_members',
      _Reach.serverOnly,
      'Give and end timeouts',
      alsoFor: 'time out mute',
    ),
  ]),
  PermissionGroup._(_people, 'Remove people', [
    PermissionInfo._(
      'kick_members',
      _Reach.serverOnly,
      'Remove people',
      alsoFor: 'kick',
    ),
  ]),
  PermissionGroup._(_people, 'Ban people and undo bans', [
    PermissionInfo._('ban_members', _Reach.serverOnly, 'Ban people'),
    PermissionInfo._(
      'view_bans',
      _Reach.serverOnly,
      'See the bans',
      alsoFor: 'view list',
    ),
    PermissionInfo._(
      'undo_bans',
      _Reach.serverOnly,
      'Undo bans',
      detail: 'Also takes See the bans',
      alsoFor: 'unban pardon',
    ),
  ]),
  PermissionGroup._(_server, 'Read the log', [
    PermissionInfo._(
      'view_log',
      _Reach.serverOnly,
      'Read the log',
      alsoFor: 'audit history view',
    ),
  ]),
  PermissionGroup._(_server, 'Restart game servers', [
    PermissionInfo._(
      restartGameServers,
      _Reach.serverOnly,
      'Restart game servers',
      detail: 'They can end a running game for everyone in it',
      alsoFor: 'reboot',
    ),
  ]),
  PermissionGroup._(_server, 'Handle reports', [
    PermissionInfo._(
      handleReports,
      _Reach.serverOnly,
      'Handle reports',
      detail: 'Read what people report, and close it',
      alsoFor: 'moderate complaints abuse',
    ),
  ]),
  PermissionGroup._(_server, 'Start and end a lockdown', [
    PermissionInfo._(
      _lockDown,
      _Reach.serverOnly,
      'Start and end a lockdown',
      detail: 'Stops new people, and writing, for up to 3 days',
      alsoFor: 'raid pause joining read only',
    ),
  ]),
  PermissionGroup._(
    _server,
    'Make, change and delete channels',
    here: 'Change this channel',
    [
      PermissionInfo._(
        'manage_channels',
        _Reach.both,
        'Change channels',
        here: 'Change its name and look',
        detail: 'Name, topic, emoji and color',
        alsoFor: 'rename manage edit',
      ),
      PermissionInfo._(
        'make_channels',
        _Reach.group,
        'Make channels',
        alsoFor: 'create new',
      ),
      PermissionInfo._(
        'delete_channels',
        _Reach.both,
        'Delete channels',
        here: 'Delete it',
        alsoFor: 'remove',
      ),
      PermissionInfo._(
        'arrange_channels',
        _Reach.both,
        'Arrange channels',
        here: 'Arrange it in the list',
        detail: 'With groups and spacers',
        alsoFor: 'order move sort',
      ),
      PermissionInfo._(
        'change_channel_sound',
        _Reach.voice,
        'Change the voice quality',
        alsoFor: 'codec bitrate sound music',
      ),
    ],
  ),
  PermissionGroup._(
    _server,
    'Change roles and permissions',
    here: 'Change its permissions and give roles',
    detail: 'Only for roles below their own',
    [
      PermissionInfo._(
        'manage_roles',
        // A channel could set it too, but it only counts for the whole server.
        _Reach.serverOnly,
        'Make and change roles',
        detail: 'Only roles below their own',
        alsoFor: 'create edit delete manage',
      ),
      PermissionInfo._(
        _giveRoles,
        _Reach.both,
        'Give and take roles',
        here: 'Give and take roles that count only here',
        detail: 'Only roles below their own',
        alsoFor: 'assign',
      ),
      PermissionInfo._(
        'change_channel_permissions',
        _Reach.both,
        'Change the permissions of a channel',
        here: 'Change its permissions',
        detail: 'Only for roles below their own',
        alsoFor: 'overrides exceptions private',
      ),
      PermissionInfo._(
        'explain_access',
        _Reach.both,
        'See why someone can do something',
        detail: 'With the preview as a role or person',
        alsoFor: 'explain preview',
      ),
    ],
  ),
  PermissionGroup._(_server, 'Change server settings and all invites', [
    PermissionInfo._(
      'manage_server',
      _Reach.serverOnly,
      "Change the server's name",
      alsoFor: 'rename manage',
    ),
    PermissionInfo._(
      'limit_shares',
      _Reach.serverOnly,
      'Limits for sharing and viewers',
      alsoFor: 'bandwidth resolution frames speed screen',
    ),
    PermissionInfo._(
      'switch_recording',
      _Reach.serverOnly,
      'Recording switch',
      detail: 'Whether anyone may record calls',
    ),
    PermissionInfo._(
      'set_away_channel',
      _Reach.serverOnly,
      'Away channel',
      alsoFor: 'afk idle',
    ),
    PermissionInfo._(
      'manage_invites',
      _Reach.serverOnly,
      "Everyone's invites",
      detail: 'Also takes Invite people',
      alsoFor: 'delete see manage',
    ),
    PermissionInfo._(
      'manage_emoji',
      _Reach.serverOnly,
      "The server's own emoji and GIFs",
      detail: 'Add, rename and remove them',
      alsoFor: 'emoji gif custom pictures manage',
    ),
    PermissionInfo._(
      'edit_welcome',
      _Reach.serverOnly,
      'Message of the day and welcome page',
      alsoFor: 'announcement news newcomers questions',
    ),
  ]),
  PermissionGroup._(
    _server,
    'Administrator',
    detail: 'Can do everything, in every channel',
    [
      PermissionInfo._(
        'administrator',
        _Reach.serverOnly,
        'Administrator',
        detail: 'Can do everything, in every channel',
        alsoFor: 'admin owner all',
      ),
    ],
  ),
];

/// The names of all of them.
final knownPermissions = {
  for (final group in _groups)
    for (final part in group.parts) part.name,
};

/// Those among [names] that count for someone who holds a role in one place only.
Set<String> forPlaces(Set<String> names) => {
  for (final group in _groups)
    for (final part in group.parts)
      if (part.fitsPlaces && names.contains(part.name)) part.name,
};

const _giveRoles = 'give_roles';

/// The rows for the whole server, as a server that knows the parts has them or not. Without
/// [hasPlaceRoles], roles can be given only in the whole server.
Iterable<PermissionGroup> permissionGroups({
  required bool hasParts,
  bool hasPlaceRoles = true,
}) => !hasParts
    ? _groups.expand((group) => group._asBefore)
    : hasPlaceRoles
    ? _groups
    : _groups.map((group) => group._withoutPlaceRoles);

extension SomePermissions on Iterable<PermissionGroup> {
  /// Those that suit a kind of channel, or every one of them for a group.
  Iterable<PermissionGroup> forPlace(ChannelKind? kind) =>
      thatAre((permission) => permission._fits(kind));

  Iterable<PermissionGroup> thatAre(
    bool Function(PermissionInfo permission) test,
  ) => map((group) => group._where(test)).nonNulls;

  Iterable<PermissionInfo> get each => expand((group) => group.parts);
}

/// What someone may do on an older server that lets them do what is in [held]. There a broad
/// permission still includes what are its parts now, and everyone may do what is new.
Set<String> withParts(Set<String> held) => {
  ...held,
  ..._new,
  for (final group in _groups)
    if (!group.isHeading && held.contains(group.parts.first.name))
      for (final part in group.parts) part.name,
};

/// "a, b and c".
String listed(Iterable<String> names) {
  final all = [...names];
  if (all.length < 2) return all.join();
  return '${all.take(all.length - 1).join(', ')} and ${all.last}';
}

String peopleText(int count) => count == 1 ? '1 person' : '$count people';
