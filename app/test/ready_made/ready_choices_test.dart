import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/permissions/names.dart';
import 'package:null9/permissions/role_colour.dart';
import 'package:null9/ready_made/patterns.dart';
import 'package:null9/ready_made/ready_choices.dart';
import 'package:null9/theme/theme_file.dart' show readColour;

typedef Json = Map<String, dynamic>;

/// What anyone can do who writes.
const _writes = {'view_channel', 'send_messages', 'add_reactions'};

/// What a member of any server can do, besides.
const _joinsIn = {
  'attach_files', 'connect', 'speak', 'whisper', 'use_camera', //
  'share_screen', 'start_streams', 'share_sound', 'share_themes',
  'record_calls', 'use_join_sound', 'poke',
};
const _deletes = {
  'manage_messages', 'remove_reactions', 'remove_themes', 'pin_messages', //
};
const _makesChannels = {'make_channels', 'manage_channels', 'arrange_channels'};

ReadyChannel _channel(ReadyChoices choices, String name) =>
    choices.channels.firstWhere((one) => one.name == name);
ReadyRole _role(ReadyChoices choices, String name) =>
    choices.pattern.roles.firstWhere((one) => one.name == name);

List<Object?> _names(Json json, String list) => [
  for (final one in json[list] as List)
    list == 'rows' ? one['channel']['name'] : one['name'],
];
Json _row(Json json, String name) => (json['rows'] as List)
    .map((row) => row['channel'] as Json)
    .firstWhere((channel) => channel['name'] == name);

void main() {
  test('each role says what its rights are', () {
    final all = {
      for (final pattern in Pattern.values)
        for (final role in pattern.roles)
          '${pattern.name} ${role.name}': (
            role.permissions,
            ReadyChoices(pattern).says(role),
          ),
    };
    void has(String name, Set<String> permissions, String can, String cannot) {
      final (held, says) = all.remove(name)!;
      expect(held, permissions, reason: name);
      expect(says, (can: can, cannot: cannot), reason: name);
    }

    has(
      'gaming Moderator',
      {
        ..._writes, ..._joinsIn, ..._deletes, 'create_invites', //
        'mute_members', 'move_members', 'take_out_members', 'time_out_members',
      },
      'Invites, mutes, moves and times out people, and deletes messages.',
      'Can’t remove people from the server, or change channels or roles.',
    );
    has(
      'gaming Member',
      {..._writes, ..._joinsIn},
      'Reads, writes, talks, shares a screen and can record calls.',
      'Can’t invite people or change anything of others.',
    );
    has(
      'project Lead',
      {
        ..._writes, ..._joinsIn, ..._deletes, ..._makesChannels, //
        'create_invites',
      },
      'Makes and changes channels, invites people and deletes messages.',
      'Can’t say who sees a channel, delete one, give roles or remove people.',
    );
    has(
      'project Member',
      {..._writes, ..._joinsIn},
      'Reads and writes everywhere, talks, shares a screen and can record '
          'calls.',
      'Can’t invite people or change channels.',
    );
    has(
      'project Visitor',
      _writes,
      'Reads and writes in welcome, chat and questions.',
      'Can’t talk or share files, and doesn’t see the other channels.',
    );
    has(
      'family Parent',
      {
        ..._writes, ..._joinsIn, ..._deletes, ..._makesChannels, //
        'create_invites',
      },
      'Makes and changes channels, invites people and deletes messages.',
      'Can’t say who sees a channel, delete one, give roles or remove people.',
    );
    has(
      'family Child',
      {..._writes, 'attach_files', 'connect', 'speak'},
      'Reads, writes, shares pictures and files, and talks.',
      'Can’t show a screen or camera, make invites or delete messages of '
          'others.',
    );
    expect(all, isEmpty);
  });

  test('uses only permissions and colours that the app knows', () {
    for (final pattern in Pattern.values) {
      for (final role in pattern.roles) {
        expect(knownPermissions, containsAll(role.permissions));
        expect(offeredColours.values, contains(readColour(role.color)));
      }
    }
  });

  test('sends what the server was tried with', () {
    final file = File('../server/tests/api/files/ready_made_from_app.json');
    expect({
      for (final pattern in Pattern.values)
        pattern.name: ReadyChoices(pattern).toJson(),
    }, jsonDecode(file.readAsStringSync()));
  });

  test('leaves out what is unticked, and takes new names', () {
    final choices = ReadyChoices(Pattern.project);
    choices
      ..set(_channel(choices, 'Quiet work'), false)
      ..rename(_channel(choices, 'questions'), ' help ')
      ..rename(_role(choices, 'Lead'), 'Boss');
    expect(choices.button, 'Make 6 channels and 3 roles');
    expect(
      choices.says(_role(choices, 'Visitor')).can,
      'Reads and writes in welcome, chat and help.',
    );
    expect(
      choices.seenBy(_channel(choices, 'decisions')),
      'Only Boss and Member',
    );
    expect(_names(choices.toJson(), 'rows'), [
      'welcome', 'chat', 'help', 'decisions', 'finished work', 'Meetings', //
    ]);
    expect(_names(choices.toJson(), 'roles'), ['Boss', 'Member', 'Visitor']);
  });

  test('keeps a channel closed when a role for it is not made', () {
    final choices = ReadyChoices(Pattern.project);
    final decisions = _channel(choices, 'decisions');
    choices.set(_role(choices, 'Lead'), false);
    expect(choices.seenBy(decisions), 'Only Member, because Lead is not made');
    expect(_row(choices.toJson(), 'decisions')['overrides'], [
      {
        'to': 'everyone',
        'deny': ['view_channel'],
      },
      {
        'to': {'role': 0},
        'allow': ['view_channel'],
      },
    ]);

    choices
      ..set(_role(choices, 'Member'), false)
      ..set(_role(choices, 'Visitor'), false);
    expect(
      choices.seenBy(decisions),
      'Only you, because Lead and Member are not made',
    );
    expect(_row(choices.toJson(), 'decisions')['overrides'], [
      {
        'to': 'everyone',
        'deny': ['view_channel'],
      },
    ]);
  });

  test('says what someone without a role can do', () {
    final choices = ReadyChoices(Pattern.project);
    expect(
      choices.withoutRole,
      'Someone without a role can only read and write, and doesn’t see the '
      'closed channels.',
    );
    expect(choices.toJson()['everyone'], unorderedEquals(_writes));
    for (final channel in choices.channels.where((one) => one.isClosed)) {
      choices.set(channel, false);
    }
    expect(
      choices.withoutRole,
      'Someone without a role can only read and write.',
    );

    // Without roles, nobody could talk in the voice channels otherwise.
    for (final role in choices.pattern.roles) {
      choices.set(role, false);
    }
    expect(
      choices.withoutRole,
      'Without roles, everyone can read, write, talk, share a screen and '
      'record calls.',
    );
    expect(
      choices.toJson()['everyone'],
      unorderedEquals({..._writes, ..._joinsIn}),
    );
  });

  test('the empty one is a plain server until something is changed', () {
    final choices = ReadyChoices(Pattern.empty);
    expect(choices.button, 'Make 2 channels');
    expect(choices.moveIn, isNull);
    choices.rename(_channel(choices, 'general'), 'talk');
    expect(_names(choices.moveIn!, 'rows'), ['talk', 'Lounge']);
    choices.rename(_channel(choices, 'general'), 'general');
    expect(choices.moveIn, isNull);
  });

  test('without any channel it starts with one for text and one for voice', () {
    final choices = ReadyChoices(Pattern.gaming);
    for (final channel in choices.channels) {
      choices.set(channel, false);
    }
    expect(choices.hasNoChannel, isTrue);
    expect(choices.button, 'Make 2 channels and 2 roles');
    expect(_names(choices.moveIn!, 'rows'), ['general', 'Lounge']);
    for (final role in choices.pattern.roles) {
      choices.set(role, false);
    }
    expect(choices.moveIn, isNull);
  });

  test('a name must be there, and only once', () {
    final choices = ReadyChoices(Pattern.project);
    final welcome = _channel(choices, 'welcome');
    final chat = _channel(choices, 'chat');
    expect(choices.isReady, isTrue);
    choices.rename(welcome, ' Chat');
    expect(choices.problemOf(welcome), 'There is a channel "Chat" already.');
    expect(choices.problemOf(chat), isNotNull);
    expect(choices.isReady, isFalse);
    // What isn't made is in nobody's way.
    choices.set(chat, false);
    expect(choices.isReady, isTrue);
    choices.rename(welcome, ' ');
    expect(choices.problemOf(welcome), 'Give the channel a name.');

    choices
      ..rename(welcome, 'welcome')
      ..rename(_role(choices, 'Lead'), 'member');
    expect(
      choices.problemOf(_role(choices, 'Lead')),
      'There is a role "member" already.',
    );
    choices.rename(_role(choices, 'Lead'), 'Everyone');
    expect(
      choices.problemOf(_role(choices, 'Lead')),
      'There is a role "Everyone" already.',
    );
  });

  test('new people get a role that can do no more than the others', () {
    for (final (pattern, name) in [
      (Pattern.gaming, 'Member'),
      (Pattern.project, 'Member'),
      (Pattern.family, 'Child'),
      (Pattern.empty, null),
    ]) {
      final choices = ReadyChoices(pattern);
      expect(choices.forNewPeople, name);
      for (final role in pattern.roles.where((one) => one.isForNewPeople)) {
        choices.set(role, false);
      }
      expect(choices.forNewPeople, isNull);
    }
  });

  test('says in the log that it is ready-made', () {
    expect(ReadyChoices(Pattern.gaming).toJson()['from'], 'ready_made');
  });
}
