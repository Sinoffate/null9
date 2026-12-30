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
    this.section,
    this._reach,
    this.onServer, {
    String? here,
    this.detail,
  }) : here = here ?? onServer;

  /// What the server calls it.
  final String name;
  final PermissionSection section;
  final _Reach _reach;

  /// For the whole server, and for one channel or group.
  final String onServer;
  final String here;
  final String? detail;
}

const _messages = PermissionSection.messages;
const _calls = PermissionSection.calls;
const _people = PermissionSection.people;
const _server = PermissionSection.server;

/// Every permission that this version of the app has words for.
const allPermissions = [
  PermissionInfo._(
    'view_channel',
    _messages,
    _Reach.both,
    'See channels and read them',
    here: 'See the channel and read it',
  ),
  PermissionInfo._('send_messages', _messages, _Reach.text, 'Write messages'),
  PermissionInfo._('attach_files', _messages, _Reach.text, 'Share files'),
  PermissionInfo._('add_reactions', _messages, _Reach.text, 'Add reactions'),
  PermissionInfo._(
    'manage_messages',
    _messages,
    _Reach.text,
    "Delete other people's messages",
  ),
  PermissionInfo._('connect', _calls, _Reach.voice, 'Join calls'),
  PermissionInfo._('speak', _calls, _Reach.voice, 'Talk in calls'),
  PermissionInfo._('share_screen', _calls, _Reach.voice, 'Share a screen'),
  PermissionInfo._(
    'make_temporary_channels',
    _calls,
    _Reach.group,
    'Make temporary voice channels',
    detail: 'They go away 5 minutes after the last person leaves',
  ),
  PermissionInfo._(
    'priority_speaker',
    _calls,
    _Reach.voice,
    'Be a priority speaker',
    detail: 'While they talk, the others are quieter',
  ),
  PermissionInfo._(
    'mute_members',
    _calls,
    _Reach.voice,
    'Mute people in a call',
  ),
  PermissionInfo._(
    'move_members',
    _calls,
    _Reach.voice,
    'Move people or take them out',
  ),
  PermissionInfo._(
    'poke',
    _people,
    _Reach.serverOnly,
    'Poke people',
    detail: 'Opens a window for them and asks for their attention',
  ),
  PermissionInfo._(
    'create_invites',
    _people,
    _Reach.serverOnly,
    'Invite people',
  ),
  PermissionInfo._(
    'time_out_members',
    _people,
    _Reach.serverOnly,
    'Give and end timeouts',
  ),
  PermissionInfo._('kick_members', _people, _Reach.serverOnly, 'Remove people'),
  PermissionInfo._(
    'ban_members',
    _people,
    _Reach.serverOnly,
    'Ban people and undo bans',
  ),
  PermissionInfo._('view_log', _server, _Reach.serverOnly, 'Read the log'),
  PermissionInfo._(
    'manage_channels',
    _server,
    _Reach.both,
    'Make, change and delete channels',
    here: 'Change this channel',
  ),
  PermissionInfo._(
    'manage_roles',
    _server,
    _Reach.both,
    'Change roles and permissions',
    here: 'Change its permissions',
    detail: 'Only for roles below their own',
  ),
  PermissionInfo._(
    'manage_server',
    _server,
    _Reach.serverOnly,
    'Change server settings and all invites',
  ),
  PermissionInfo._(
    'administrator',
    _server,
    _Reach.serverOnly,
    'Administrator',
    detail: 'Can do everything, in every channel',
  ),
];

/// Those that suit a kind of channel, or every one of them for a group, which
/// can hold both kinds.
Iterable<PermissionInfo> permissionsFor(ChannelKind? kind) =>
    allPermissions.where(
      (permission) => switch (permission._reach) {
        _Reach.serverOnly => false,
        // Such a channel always follows its group.
        _Reach.group => kind == null,
        _Reach.both => true,
        _Reach.text => kind != ChannelKind.voice,
        _Reach.voice => kind != ChannelKind.text,
      },
    );

/// "a, b and c".
String listed(Iterable<String> names) {
  final all = [...names];
  if (all.length < 2) return all.join();
  return '${all.take(all.length - 1).join(', ')} and ${all.last}';
}

String peopleText(int count) => count == 1 ? '1 person' : '$count people';
