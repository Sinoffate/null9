import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/move_in/choices.dart';
import 'package:null9/move_in/plan.dart';
import 'package:null9/permissions/models.dart';

const _boss = MovedRole(name: 'Lead', wasAdministrator: true);
const _raiders = MovedRole(
  name: 'Raiders',
  permissions: {'connect'},
  unmatched: ['Create Polls'],
);
const _inside = MovedChannel(name: 'Inside', kind: ChannelKind.voice);
const _netcode = MovedChannel(name: 'Netcode', kind: ChannelKind.text);
const _line = MovedSpacer(SpacerStyle.line);
const _group = MovedGroup(name: 'Games', rows: [_inside, _line]);

MovePlan _plan({List<MovedRow> rows = const [_netcode]}) => MovePlan(
  source: MoveSource.discord,
  name: 'Old home',
  everyone: const {'view_channel'},
  everyoneUnmatched: const ['Create Polls', 'Embed Links'],
  known: const {'view_channel', 'connect'},
  roles: const [_boss, _raiders],
  rows: rows,
  groups: const [_group],
);

ServerDetails _server({
  Set<String> held = const {
    'manage_roles', 'make_channels', 'arrange_channels', //
    'change_channel_permissions', 'change_channel_sound',
  },
}) => ServerDetails(
  id: 's1',
  name: 'Here',
  seq: 1,
  permissions: held,
  roles: const [
    Role(id: 'r', name: 'lead', position: 1),
    Role(id: 'e', name: 'everyone', position: 0, permissions: {'connect'}),
  ],
  channels: const [
    Channel(id: 'c', name: 'netcode', kind: ChannelKind.text),
    Channel(id: 'd', name: 'netcode 2', kind: ChannelKind.text),
  ],
);

void main() {
  test('counts what is ticked', () {
    final choices = MoveChoices(_plan());
    expect(choices.inWords, '2 channels, 1 group and 2 roles');
    choices.set(_group, false);
    expect(choices.has(_inside), isFalse, reason: 'its group is not made');
    choices.set(_raiders, false);
    expect(choices.inWords, '1 channel and 1 role');
    choices.set(_group, true);
    expect(choices.has(_inside), isTrue);
  });

  test('nothing ticked can’t move in', () {
    final choices = MoveChoices(_plan());
    for (final one in [_boss, _raiders, _netcode, _group]) {
      choices.set(one, false);
    }
    expect(choices.inWords, 'Nothing');
    expect(choices.problems, isNotEmpty);
  });

  test('a new server gets everything, also for everyone', () {
    final json = MoveChoices(_plan()).toJson();
    expect(json['everyone'], ['view_channel']);
    expect((json['roles'] as List).first, containsPair('name', 'Lead'));
  });

  group('On a server that exists', () {
    test('what everyone may do stays, unless it is ticked', () {
      final choices = MoveChoices(_plan(), server: _server());
      expect(choices.changesEveryone, isFalse);
      expect(choices.toJson(), isNot(contains('everyone')));
      choices.changesEveryone = true;
      expect(choices.toJson()['everyone'], ['view_channel']);
    });

    test('taken names get the next free number', () {
      final choices = MoveChoices(_plan(), server: _server());
      expect(choices.renamed, {_netcode: 'Netcode 3', _boss: 'Lead 2'});
      final json = choices.toJson();
      expect(
        ((json['rows'] as List).single as Json)['channel'],
        containsPair('name', 'Netcode 3'),
      );
      choices.set(_boss, false);
      expect(choices.renamed.keys, [_netcode]);
    });

    test('a long name is cut to make room for the number', () {
      final long = 'x' * 60;
      final row = MovedChannel(name: long, kind: ChannelKind.text);
      final server = ServerDetails(
        id: 's1',
        name: 'Here',
        seq: 1,
        channels: [Channel(id: 'c', name: long, kind: ChannelKind.text)],
      );
      expect(
        MoveChoices(_plan(rows: [row]), server: server).renamed[row],
        '${'x' * 58} 2',
      );
    });

    test('says what the person may not make', () {
      final choices = MoveChoices(_plan(), server: _server(held: const {}));
      expect(
        [for (final one in choices.problems) one.title],
        [
          'You can’t make roles here',
          'You can’t make channels here',
          'You can’t arrange channels here',
          'You can’t change who gets into channels here',
        ],
      );
      expect(MoveChoices(_plan(), server: _server()).problems, isEmpty);
    });
  });

  test('says when there is too much of something', () {
    final choices = MoveChoices(
      _plan(
        rows: [
          for (var i = 0; i < 499; i++)
            MovedChannel(name: 'c$i', kind: ChannelKind.text),
        ],
      ),
      server: _server(),
    );
    expect(choices.problems.single.title, '502 channels are too many');
    expect(choices.problems.single.text, contains('500'));
  });

  group('In one group', () {
    test('is how it moves into a server that exists', () {
      final choices = MoveChoices(
        _plan(),
        server: _server(),
        canBeTogether: true,
      );
      expect(choices.isTogether, isTrue);
      expect(choices.together, 'Discord');
      // It stays apart from what is here, so only roles need other names.
      expect(choices.renamed.keys, [_boss]);
      final groups = choices.toJson()['groups'] as List;
      expect((groups.single as Json)['name'], 'Discord');
      choices.isTogether = false;
      expect(choices.renamed, contains(_netcode));
      expect(choices.toJson()['rows'], isNotEmpty);
    });

    test('is a choice for a new server, and not there on an older one', () {
      final fresh = MoveChoices(_plan(), canBeTogether: true);
      expect(fresh.isTogether, isFalse);
      fresh.isTogether = true;
      expect((fresh.toJson()['groups'] as List), hasLength(1));
      final older = MoveChoices(_plan(), server: _server());
      expect(older.isTogether, isFalse);
    });

    test('needs a name, which gets a number if it is taken', () {
      final choices = MoveChoices(
        _plan(),
        canBeTogether: true,
        server: const ServerDetails(
          id: 's1',
          name: 'Here',
          seq: 1,
          permissions: {'manage_roles', 'make_channels', 'arrange_channels'},
          groups: [Group(id: 'g', name: 'discord')],
        ),
      );
      expect(choices.together, 'Discord 2');
      choices.together = ' My old  home ';
      final groups = choices.toJson()['groups'] as List;
      expect((groups.single as Json)['name'], 'My old home');
      expect(choices.problems, isEmpty);
      choices.together = '  ';
      expect(choices.problems.single.title, 'The group has no name');
    });

    test('counts as a group', () {
      final choices = MoveChoices(
        _plan(),
        canBeTogether: true,
        server: ServerDetails(
          id: 's1',
          name: 'Here',
          seq: 1,
          permissions: const {
            'manage_roles', 'make_channels', 'arrange_channels', //
          },
          groups: [
            for (var i = 0; i < 99; i++) Group(id: '$i', name: 'Group $i'),
          ],
        ),
      );
      expect(choices.problems.single.title, '101 groups are too many');
      choices.isTogether = false;
      expect(choices.problems, isEmpty);
    });
  });

  test('lists what has no match with who had it', () {
    final choices = MoveChoices(_plan());
    expect(choices.unmatched, {
      'Create Polls': ['Everyone', 'Raiders'],
      'Embed Links': ['Everyone'],
    });
    choices.set(_raiders, false);
    expect(choices.unmatched['Create Polls'], ['Everyone']);
  });

  test('lists what has no match in channels and groups', () {
    const rules = MovedChannel(
      name: 'rules',
      kind: ChannelKind.text,
      unmatched: ['Embed Links', 'Manage Threads'],
    );
    final choices = MoveChoices(_plan(rows: [_netcode, rules]));
    expect(choices.unmatched['Embed Links'], ['Everyone']);
    expect(choices.unmatched['Manage Threads'], isEmpty);
    expect(choices.unmatchedPlaces, {
      'Embed Links': ['rules'],
      'Manage Threads': ['rules'],
    });
    choices.set(rules, false);
    expect(choices.unmatchedPlaces, isEmpty);
    expect(choices.unmatched, isNot(contains('Manage Threads')));
  });

  group('Says who a place is closed to', () {
    final choices = MoveChoices(_plan());
    String? said(Set<String> deny, ChannelKind kind, {Set<String>? raiders}) =>
        choices.closedTo(
          MovedAccess(
            everyone: MovedRules(deny: deny),
            roles: {if (raiders != null) _raiders: MovedRules(allow: raiders)},
          ),
          {kind},
        );

    test('that nobody sees', () {
      const all = {'view_channel', 'connect', 'send_messages'};
      expect(said(all, ChannelKind.text), 'Closed to everyone at first.');
      expect(
        said(all, ChannelKind.voice, raiders: {'view_channel'}),
        'Only for Raiders.',
      );
    });

    test('where only some can join or write', () {
      const both = {'connect', 'send_messages'};
      expect(said(both, ChannelKind.voice), 'Nobody can join at first.');
      expect(said(both, ChannelKind.text), 'Nobody can write at first.');
      expect(
        said(both, ChannelKind.text, raiders: {'send_messages'}),
        'Only Raiders can write.',
      );
      expect(
        said(both, ChannelKind.voice, raiders: {'connect'}),
        'Only Raiders can join.',
      );
    });

    test('and nothing about what that kind of channel does not have', () {
      expect(said({'connect'}, ChannelKind.text), isNull);
      expect(said({'speak'}, ChannelKind.voice), isNull);
    });
  });
}
