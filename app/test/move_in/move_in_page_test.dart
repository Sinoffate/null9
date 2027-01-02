import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/move_in/move_in_page.dart';
import 'package:null9/move_in/plan.dart';
import 'package:null9/move_in/teamspeak.dart';
import 'package:null9/screens/call_places.dart';

import '../permissions/open_app.dart';

const _lead = MovedRole(
  name: 'Lead',
  permissions: {'kick_members'},
  color: '#ffd24d',
  wasAdministrator: true,
);
const _raiders = MovedRole(name: 'Raiders', unmatched: ['Create Polls']);
const _plan = MovePlan(
  source: MoveSource.discord,
  name: 'Friday Raiders',
  everyone: {'view_channel', 'connect'},
  known: {'view_channel', 'connect', 'speak'},
  roles: [_lead, _raiders],
  rows: [MovedChannel(name: 'welcome', kind: ChannelKind.text)],
  groups: [
    MovedGroup(
      name: 'Raids',
      access: MovedAccess(
        everyone: MovedRules(deny: {'view_channel'}),
        roles: {
          _raiders: MovedRules(allow: {'view_channel'}),
        },
      ),
      rows: [
        MovedChannel(
          name: 'Stage',
          kind: ChannelKind.voice,
          notes: ['Was a stage.'],
          unmatched: ['Create Polls', 'Embed Links'],
        ),
      ],
    ),
  ],
  notes: ['Null9 has nothing like these channels: shop.'],
);

/// Reads nothing until it is told to.
class _Reader extends TeamSpeakReader {
  _Reader(super.address);

  final answer = Completer<MovePlan>();
  String? key;
  bool isClosed = false;

  @override
  Future<MovePlan> read(
    String key, {
    required Future<TeamSpeakServer> Function(List<TeamSpeakServer>) choose,
    void Function(int done, int all)? onProgress,
  }) {
    this.key = key;
    onProgress?.call(3, 12);
    return answer.future;
  }

  @override
  void close() => isClosed = true;
}

void main() {
  late OpenApp it;
  late List<String> codes;
  _Reader? reader;
  setUp(() {
    it = OpenApp();
    codes = [];
    reader = null;
  });

  Future<void> open(
    WidgetTester tester, {
    bool toNewServer = true,
    Size size = desktop,
    Future<MovePlan> Function(String code)? readDiscord,
  }) async {
    await it.open(tester, size: size);
    unawaited(
      showMoveIn(
        tester.element(
          find
              .descendant(
                of: find.byType(CallPlaces),
                matching: find.byType(LayoutBuilder),
              )
              .first,
        ),
        it.session,
        toNewServer: toNewServer,
        readDiscord:
            readDiscord ??
            (code) async {
              codes.add(code);
              return _plan;
            },
        readTeamSpeak: (address) => reader = _Reader(address),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> preview(WidgetTester tester) async {
    await tester.enterText(
      field('Link of the template'),
      'https://discord.new/abc123',
    );
    await tapOn(tester, button('Show me what comes over'));
  }

  Finder box(String name) => find.ancestor(
    of: find.text(name),
    matching: find.byType(CheckboxListTile),
  );

  group('The way there', () {
    Future<void> openAdder(WidgetTester tester) async {
      await it.open(tester);
      await tapOn(tester, find.byTooltip('Add a server'));
    }

    final entry = find.text('Move in from Discord or TeamSpeak');

    testDesktop('is hidden without the switch', (tester) async {
      await openAdder(tester);
      expect(entry, findsNothing);
    });

    testDesktop('starts at "Add a server"', (tester) async {
      it.api.account = const Account(
        id: 'ann',
        username: 'ann',
        displayName: 'Ann',
        isAdmin: true,
      );
      it.settings
        ..isTestVersion = true
        ..triesLater = true;
      await openAdder(tester);
      await tapOn(tester, entry);
      expect(find.text('Add a server'), findsNothing);
      expect(find.text('Move in from another app'), findsOneWidget);
    });

    testDesktop('is hidden if the server is too old', (tester) async {
      it.api.account = const Account(
        id: 'ann',
        username: 'ann',
        displayName: 'Ann',
        isAdmin: true,
        knowsMovingIn: false,
      );
      it.settings
        ..isTestVersion = true
        ..triesLater = true;
      await openAdder(tester);
      expect(entry, findsNothing);
    });

    testDesktop('is in the settings of a server', (tester) async {
      it.settings
        ..isTestVersion = true
        ..triesLater = true;
      await it.openSettings(tester, 'Server');
      await tapOn(tester, entry);
      expect(find.text('Move in from another app'), findsOneWidget);
    });
  });

  for (final size in [desktop, phone]) {
    testDesktop('makes a new server from a template, at $size', (tester) async {
      await open(tester, size: size);
      await preview(tester);
      expect(codes, ['abc123']);
      expect(find.text('Friday Raiders moves in'), findsOneWidget);
      expect(find.text('2 channels, 1 group and 2 roles'), findsOneWidget);
      expect(find.text('Only for Raiders.'), findsOneWidget);
      expect(find.text('Was a stage.'), findsOneWidget);
      expect(
        find.text('2 settings have no match. They are under "Left out".'),
        findsOneWidget,
      );

      await tapOn(tester, find.text('Left out'));
      expect(find.text('Raiders. Also set for Stage.'), findsOneWidget);
      expect(find.text('Set for Stage.'), findsOneWidget);
      await tapOn(tester, find.text('Channels').last);

      await tapOn(tester, box('Stage'));
      await tapOn(tester, find.text('Roles').last);
      expect(find.textContaining('Nobody gets full rights'), findsOneWidget);
      expect(find.textContaining('You are the owner here'), findsOneWidget);
      await tapOn(tester, find.text('Left out'));
      expect(find.text('Create Polls'), findsOneWidget);
      expect(find.textContaining('shop'), findsOneWidget);

      await tapOn(tester, button('Move in'));
      expect(it.api.log, contains('create server Friday Raiders'));
      final sent = it.api.movedIn!;
      expect(sent['everyone'], ['connect', 'view_channel']);
      expect(((sent['groups'] as List).single as Json)['rows'], isEmpty);
      expect(find.text('You have moved in'), findsOneWidget);
      await tapOn(tester, button('Open the server'));
      expect(find.text('You have moved in'), findsNothing);
    });
  }

  testDesktop('adds to a server without changing everyone', (tester) async {
    await open(tester, toNewServer: false);
    await preview(tester);
    await tapOn(tester, find.text('Roles').last);
    expect(find.text('Lead 2'), findsOneWidget);
    await tapOn(tester, button('Move in'));
    expect(it.api.log, contains('move in s1'));
    expect(it.api.movedIn, isNot(contains('everyone')));
    expect(find.text('Now bring the people'), findsOneWidget);
  });

  testDesktop('keeps it together in one group', (tester) async {
    await open(tester, toNewServer: false);
    await preview(tester);
    await tester.enterText(field('Name of the group'), 'Old Discord');
    await tester.pumpAndSettle();
    await tapOn(tester, button('Move in'));
    final outer = (it.api.movedIn!['groups'] as List).single as Json;
    expect(outer['name'], 'Old Discord');
    expect((outer['groups'] as List).single, containsPair('name', 'Raids'));
  });

  testDesktop('is not kept together unless that is ticked', (tester) async {
    await open(tester, toNewServer: false);
    await preview(tester);
    await tapOn(tester, find.text('Keep it together in one group'));
    expect(field('Name of the group'), findsNothing);
    await tapOn(tester, button('Move in'));
    final group = (it.api.movedIn!['groups'] as List).single as Json;
    expect(group['name'], 'Raids');
  });

  testDesktop('waits while something is in the way', (tester) async {
    it.api.serverList = [
      serverWith(ownerId: 'mako', held: {'view_channel', 'manage_server'}),
    ];
    await open(tester, toNewServer: false);
    await preview(tester);
    expect(find.textContaining('You can’t make roles here'), findsOneWidget);
    expect(isEnabled(tester, 'Move in'), isFalse);
  });

  testDesktop('keeps the choices if it did not work', (tester) async {
    await open(tester, toNewServer: false);
    await preview(tester);
    await tapOn(tester, box('Stage'));
    it.api.failure = const ApiException(ApiProblem.conflict, 'It is full.');
    await tapOn(tester, button('Move in'));
    expect(find.text('Nothing was made. It is full.'), findsOneWidget);
    it.api.failure = ApiException.offline;
    await tapOn(tester, button('Move in'));
    // The answer may have been lost, and not the request.
    expect(
      find.textContaining('Everything was made, or nothing'),
      findsOneWidget,
    );
    it.api.failure = null;
    expect(tester.widget<CheckboxListTile>(box('Stage')).value, isFalse);
    await tapOn(tester, button('Try again'));
    expect(find.text('You have moved in'), findsOneWidget);
  });

  testDesktop('lets the person look after the connection broke', (
    tester,
  ) async {
    await open(tester, toNewServer: false);
    await preview(tester);
    it.api.failure = ApiException.offline;
    await tapOn(tester, button('Move in'));
    it.api
      ..failure = null
      ..log.clear();
    await tapOn(tester, button('Look at the server'));
    expect(find.text('Friday Raiders moves in'), findsNothing);
    expect(it.api.log, contains('server s1'));
    expect(it.api.log, isNot(contains('move in s1')));
  });

  testDesktop('says that it moved in before the server is loaded', (
    tester,
  ) async {
    await open(tester);
    await preview(tester);
    final hold = it.api.holdServers = Completer();
    await tapOn(tester, button('Move in'));
    expect(find.text('You have moved in'), findsOneWidget);
    // An invite would still be for the server that was open before.
    expect(find.text('Now bring the people'), findsNothing);
    hold.complete();
    await tester.pumpAndSettle();
    expect(it.session.serverId, 's-Friday Raiders');
    expect(find.text('You have moved in'), findsOneWidget);
  });

  testDesktop('is unsure if something between answered', (tester) async {
    await open(tester, toNewServer: false);
    await preview(tester);
    it.api.failure = const ApiException(ApiProblem.notNull9, 'Not Null9.');
    await tapOn(tester, button('Move in'));
    expect(
      find.textContaining('Everything was made, or nothing'),
      findsOneWidget,
    );
  });

  testDesktop('finds a new server whose answer was lost', (tester) async {
    await open(tester);
    await preview(tester);
    it.api.failure = ApiException.offline;
    await tapOn(tester, button('Move in'));
    await tapOn(tester, button('Look at the servers'));
    expect(find.text('Friday Raiders moves in'), findsOneWidget);
    it.api
      ..failure = null
      ..serverList = [
        ...it.api.serverList,
        const ServerDetails(id: 's2', name: 'Friday Raiders', seq: 100),
      ];
    await tapOn(tester, button('Look at the servers'));
    expect(find.text('Friday Raiders moves in'), findsNothing);
    expect(it.session.serverId, 's2');
  });

  testDesktop('says what is wrong with a link', (tester) async {
    await open(
      tester,
      readDiscord: (_) async => throw const MoveException('No template.'),
    );
    await tester.enterText(field('Link of the template'), 'nonsense!');
    await tapOn(tester, button('Show me what comes over'));
    expect(find.textContaining('Paste the link'), findsOneWidget);
    await preview(tester);
    expect(find.text('No template.'), findsOneWidget);
    expect(find.text('Move in from another app'), findsOneWidget);
  });

  group('TeamSpeak', () {
    Future<void> ask(WidgetTester tester, {Size size = desktop}) async {
      await open(tester, size: size);
      await tapOn(tester, find.text('TeamSpeak').last);
      await tester.enterText(
        field('Address of the TeamSpeak server'),
        '192.168.1.20',
      );
      await tester.enterText(field('Key for its web query'), 'not-a-real-key');
      await tapOn(tester, button('Show me what comes over'));
    }

    String key(WidgetTester tester) => tester
        .widget<EditableText>(field('Key for its web query'))
        .controller
        .text;

    for (final size in [desktop, phone]) {
      testDesktop('says where the key comes from, at $size', (tester) async {
        await open(tester, size: size);
        await tapOn(tester, find.text('TeamSpeak').last);
        // People typed the command where it is not known.
        expect(find.textContaining('not in the console'), findsOneWidget);
        expect(find.text('apikeyadd scope=manage lifetime=1'), findsOneWidget);
        expect(find.text('TSSERVER_QUERY_ADMIN_API_KEY'), findsOneWidget);
        expect(find.textContaining('change it once more'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testDesktop('shows how far it is, and forgets the key', (tester) async {
      await ask(tester);
      expect(reader!.key, 'not-a-real-key');
      expect(
        tester.widget<EditableText>(field('Key for its web query')).obscureText,
        isTrue,
      );
      expect(find.textContaining('3 of 12'), findsOneWidget);
      reader!.answer.complete(_plan);
      await tester.pumpAndSettle();
      expect(find.text('Friday Raiders moves in'), findsOneWidget);
      await tapOn(tester, button('Back'));
      expect(key(tester), isEmpty);
    });

    for (final size in [desktop, phone, const Size(844, 390)]) {
      testDesktop('leaves the buttons of a call in reach, at $size', (
        tester,
      ) async {
        await ask(tester, size: size);
        await it.session.joinCall(it.session.channelHere('room')!);
        await tester.pumpAndSettle();
        expect(find.textContaining('3 of 12'), findsOneWidget);
        Finder ofCall(String label) =>
            find.bySemanticsLabel(label).hitTestable();
        await tapOn(tester, ofCall('Mute'));
        expect(ofCall('Unmute'), findsOneWidget);
        await tapOn(tester, ofCall('Leave call'));
        expect(it.calls.leaveCount, 1);
        expect(find.text('Move in from another app'), findsOneWidget);

        // Also beside the preview.
        await it.session.joinCall(it.session.channelHere('room')!);
        reader!.answer.complete(_plan);
        await tester.pumpAndSettle();
        expect(ofCall('Leave call'), findsOneWidget);
        expect(button('Move in').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('leaves them in reach while someone types on a phone', (
      tester,
    ) async {
      await open(tester, size: phone);
      await it.session.joinCall(it.session.channelHere('room')!);
      tester.view.viewInsets = const FakeViewPadding(bottom: 336);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel('Mute').hitTestable(), findsOneWidget);
    });

    testDesktop('stops when the person leaves', (tester) async {
      await ask(tester);
      await tapOn(tester, button('Cancel'));
      expect(reader!.isClosed, isTrue);
      reader!.answer.completeError(const MoveException('Stopped.'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
