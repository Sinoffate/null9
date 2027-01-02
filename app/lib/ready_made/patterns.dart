import 'package:material_ui/material_ui.dart';

import '../api/models.dart' show ChannelKind;

/// A channel of a ready-made server.
class ReadyChannel {
  const ReadyChannel(this.name, this.kind, {this.isClosed = false, this.about});

  final String name;
  final ChannelKind kind;

  /// Whether only the roles with [ReadyRole.seesClosed] see it.
  final bool isClosed;
  final String? about;
}

/// A role of a ready-made server.
class ReadyRole {
  const ReadyRole(
    this.name, {
    required this.color,
    required this.permissions,
    required this.can,
    required this.cannot,
    this.seesClosed = false,
    this.isForNewPeople = false,
  });

  final String name;

  /// One of `offeredColours`.
  final String color;
  final Set<String> permissions;

  /// What it can do and what not, each in a sentence. Change them with [permissions].
  /// [openChannels] stands for the names of the channels that everyone sees.
  final String can;
  final String cannot;
  final bool seesClosed;

  /// Whether an invite gives it unless someone picks another.
  final bool isForNewPeople;

  static const openChannels = '{open channels}';
}

const _blue = '#6fa8ff';
const _green = '#7cd992';
const _violet = '#b99aff';

/// All that someone without a role can do where there are roles.
const onlyWrites = {'view_channel', 'send_messages', 'add_reactions'};

/// What everyone can do on a server that someone just made.
const _joinsIn = {
  ...onlyWrites, 'attach_files', 'connect', 'speak', 'whisper', //
  'use_camera', 'share_screen', 'start_streams', 'share_sound', 'share_themes',
  'record_calls', 'use_join_sound', 'poke',
};
const _invitesAndDeletes = {
  'create_invites', 'manage_messages', 'remove_reactions', 'remove_themes', //
  'pin_messages',
};

/// Runs things without deciding who may do what.
const _makesChannels = {
  ..._joinsIn, ..._invitesAndDeletes, 'make_channels', 'manage_channels', //
  'arrange_channels',
};
const _canMakeChannels =
    'Makes and changes channels, invites people and deletes messages.';
const _cannotGiveRoles =
    'Can’t say who sees a channel, delete one, give roles or remove people.';

/// What a new server can be for. No role is ever an administrator.
enum Pattern {
  gaming(
    'Gaming',
    'Chat, looking for players, clips, voice',
    Icons.sports_esports_outlined,
    channels: [
      ReadyChannel('welcome', ChannelKind.text),
      ReadyChannel('chat', ChannelKind.text),
      ReadyChannel('looking for players', ChannelKind.text),
      ReadyChannel('clips', ChannelKind.text),
      ReadyChannel('Play 1', ChannelKind.voice),
      ReadyChannel('Play 2', ChannelKind.voice),
      ReadyChannel(
        'Away',
        ChannelKind.voice,
        about:
            'For people who are away. Null9 can move them there, once you '
            'choose it in the settings of the server.',
      ),
    ],
    roles: [
      ReadyRole(
        'Moderator',
        color: _violet,
        permissions: {
          ..._joinsIn, ..._invitesAndDeletes, 'mute_members', //
          'move_members', 'take_out_members', 'time_out_members',
        },
        can:
            'Invites, mutes, moves and times out people, and deletes messages.',
        cannot:
            'Can’t remove people from the server, or change channels or roles.',
      ),
      ReadyRole(
        'Member',
        color: _blue,
        permissions: _joinsIn,
        can: 'Reads, writes, talks, shares a screen and can record calls.',
        cannot: 'Can’t invite people or change anything of others.',
        isForNewPeople: true,
      ),
    ],
  ),
  project(
    'A project',
    'Questions, decisions, finished work, meetings',
    Icons.check_box_outlined,
    channels: [
      ReadyChannel('welcome', ChannelKind.text),
      ReadyChannel('chat', ChannelKind.text),
      ReadyChannel('questions', ChannelKind.text),
      ReadyChannel('decisions', ChannelKind.text, isClosed: true),
      ReadyChannel('finished work', ChannelKind.text, isClosed: true),
      ReadyChannel('Meetings', ChannelKind.voice, isClosed: true),
      ReadyChannel('Quiet work', ChannelKind.voice, isClosed: true),
    ],
    roles: [
      ReadyRole(
        'Lead',
        color: _violet,
        permissions: _makesChannels,
        can: _canMakeChannels,
        cannot: _cannotGiveRoles,
        seesClosed: true,
      ),
      ReadyRole(
        'Member',
        color: _blue,
        permissions: _joinsIn,
        can:
            'Reads and writes everywhere, talks, shares a screen and can '
            'record calls.',
        cannot: 'Can’t invite people or change channels.',
        seesClosed: true,
        isForNewPeople: true,
      ),
      ReadyRole(
        'Visitor',
        color: _green,
        permissions: onlyWrites,
        can: 'Reads and writes in ${ReadyRole.openChannels}.',
        cannot:
            'Can’t talk or share files, and doesn’t see the other channels.',
      ),
    ],
  ),
  family(
    'A family',
    'Chat, photos, shopping, one voice channel',
    Icons.home_outlined,
    channels: [
      ReadyChannel('chat', ChannelKind.text),
      ReadyChannel('photos', ChannelKind.text),
      ReadyChannel('shopping', ChannelKind.text),
      ReadyChannel('Living room', ChannelKind.voice),
    ],
    roles: [
      ReadyRole(
        'Parent',
        color: _violet,
        permissions: _makesChannels,
        can: _canMakeChannels,
        cannot: _cannotGiveRoles,
      ),
      ReadyRole(
        'Child',
        color: _blue,
        permissions: {...onlyWrites, 'attach_files', 'connect', 'speak'},
        can: 'Reads, writes, shares pictures and files, and talks.',
        cannot:
            'Can’t show a screen or camera, make invites or delete messages '
            'of others.',
        isForNewPeople: true,
      ),
    ],
  ),

  /// The channels are those that the server makes by itself.
  empty(
    'Empty',
    'One channel for text and one for voice',
    Icons.add,
    channels: [
      ReadyChannel('general', ChannelKind.text),
      ReadyChannel('Lounge', ChannelKind.voice),
    ],
    roles: [],
  );

  const Pattern(
    this.title,
    this.about,
    this.icon, {
    required this.channels,
    required this.roles,
  });

  final String title;
  final String about;
  final IconData icon;
  final List<ReadyChannel> channels;

  /// The highest first.
  final List<ReadyRole> roles;
}
