import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/screens/call_places.dart';
import 'package:null9/teams/split_window.dart';
import 'package:null9/teams/team_models.dart';

import '../permissions/open_app.dart';

const _held = {'view_channel', 'connect', 'speak', 'move_members'};
const _team = Temporary(splitFrom: 'workshop');

void main() {
  late OpenApp it;

  Channel voice(
    String id,
    String name, {
    Set<String>? may,
    bool isTeam = false,
  }) => Channel(
    id: id,
    name: name,
    kind: ChannelKind.voice,
    temporary: isTeam ? _team : null,
    permissions: may ?? _held,
  );

  void serve({bool isSplit = false, Set<String>? may, String owner = 'ann'}) =>
      it.api.serverList = [
        ServerDetails(
          id: 's1',
          name: 'nullHybrid',
          seq: 100,
          ownerId: owner,
          hasPermissionParts: true,
          roles: roles,
          permissions: may ?? _held,
          channels: [
            voice('workshop', 'Workshop', may: may),
            if (isSplit) ...[
              voice('t1', 'Team 1', may: may, isTeam: true),
              voice('t2', 'Team 2', may: may, isTeam: true),
            ],
            voice('lounge', 'Lounge', may: may),
          ],
        ),
      ];

  setUp(() {
    it = OpenApp();
    it.settings.isTestVersion = true;
    it.settings.triesLater = true;
    it.api.grant = CallGrant(
      url: it.api.grant.url,
      token: it.api.grant.token,
      hasTeams: true,
    );
    serve();
  });

  Future<void> presence(
    WidgetTester tester,
    Map<String, List<String>> calls, {
    Set<String> sharing = const {},
    Map<String, Object?>? split,
    Map<String, Object?>? shown,
    Map<String, String> guests = const {},
  }) async {
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': <String>[],
      'calls': {
        for (final MapEntry(:key, :value) in calls.entries)
          key: {
            for (final id in value)
              id: {'sharing_screen': sharing.contains(id), 'muted': false},
          },
      },
      if (split != null)
        'splits': {
          'workshop': {
            'teams': ['t1', 't2'],
            'is_ending': false,
            ...split,
          },
        },
      if (shown != null) 'shown_teams': {it.session.callChannel!.id: shown},
      if (guests.isNotEmpty)
        'guests': {
          'workshop': {
            for (final MapEntry(key: id, value: name) in guests.entries)
              id: {'name': name, 'guest_of': 'ann', 'may_speak': true},
          },
        },
    });
    await tester.pumpAndSettle();
  }

  Future<void> join(
    WidgetTester tester, {
    String channel = 'workshop',
    List<String> with_ = const ['tess', 'mako', 'vee'],
    Set<String> sharing = const {},
    Size size = desktop,
  }) async {
    await it.open(tester, size: size);
    await it.session.joinCall(
      it.session.server!.channels.firstWhere((one) => one.id == channel),
    );
    it.session.showCall();
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      people: [
        for (final id in ['ann', ...with_])
          CallPerson(
            id: '$id:1',
            name: id,
            isMe: id == 'ann',
            isMuted: false,
            isEncrypted: true,
          ),
      ],
    );
    await presence(tester, {
      channel: ['ann', ...with_],
    }, sharing: sharing);
    it.api.log.clear();
  }

  Future<void> openWindow(WidgetTester tester) async {
    await tapOn(tester, button('Activities'));
    expect(find.text('For the evening'), findsOneWidget);
    await tapOn(tester, find.text('Split into teams'));
  }

  final window = find.byType(SplitWindow);
  Finder inTeam(String title, String name) => find.descendant(
    of: find.byWidgetPredicate(
      (one) => one is TeamColumn && one.title == title,
    ),
    matching: find.text(name),
  );
  String teamOf(String name) => [
    for (final title in ['Team 1', 'Team 2', 'Stays in Workshop'])
      if (inTeam(title, name).evaluate().isNotEmpty) title,
  ].single;
  String other(String team) => team == 'Team 1' ? 'Team 2' : 'Team 1';

  group('Activities', () {
    testDesktop('are not there without the switch', (tester) async {
      it.settings.triesLater = false;
      await join(tester);
      expect(find.text('Activities'), findsNothing);
    });

    testDesktop('have no teams on an older server', (tester) async {
      it.api.grant = CallGrant(
        url: it.api.grant.url,
        token: it.api.grant.token,
      );
      await join(tester);
      // The run timer needs nothing from the server.
      await tapOn(tester, button('Activities'));
      expect(find.text('Run timer'), findsOneWidget);
      expect(find.text('Split into teams'), findsNothing);
    });

    testDesktop('say why someone who is alone can make no teams', (
      tester,
    ) async {
      await join(tester, with_: []);
      await tapOn(tester, button('Activities'));
      expect(find.text('You are the only one here'), findsOneWidget);
      await tester.tap(find.text('Split into teams'));
      await tester.pumpAndSettle();
      expect(window, findsNothing);
    });

    testWidgets('stand behind "More" on a phone, above the call', (
      tester,
    ) async {
      await join(tester, size: phone);
      expect(find.text('Activities'), findsNothing);
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Activities'));
      expect(find.text('For the evening'), findsOneWidget);
      // The one in the sheet can be reached.
      expect(find.text('Mute').hitTestable(), findsOneWidget);
      expect(find.text('Leave').hitTestable(), findsOneWidget);
      await tapOn(tester, find.text('Split into teams'));
      expect(window, findsOneWidget);
      expect(find.text('Leave').hitTestable(), findsOneWidget);
    });
  });

  testDesktop('/teams opens the window in the command line', (tester) async {
    it.settings.interface = 'command_line';
    await join(tester);
    Future<void> type(String line) async {
      await tester.enterText(find.byType(EditableText).last, line);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    await type('/teams');
    expect(window, findsOneWidget);
    await tapOn(tester, find.byTooltip('Close'));
    await presence(tester, {
      'workshop': ['ann'],
    });
    await type('/teams');
    expect(window, findsNothing);
    expect(find.textContaining('You are the only one here'), findsOneWidget);
  });

  group('Guests', () {
    testDesktop('are in no team, and the window says that they stay', (
      tester,
    ) async {
      await join(tester);
      await presence(
        tester,
        {
          'workshop': ['ann', 'tess', 'mako', 'vee', 'gus'],
        },
        guests: {'gus': 'Gus'},
      );
      await openWindow(tester);
      expect(find.byType(TeamPerson), findsNWidgets(4));
      expect(
        find.textContaining('Gus is a guest and stays in Workshop.'),
        findsOneWidget,
      );
      await tapOn(tester, button('Split up'));
      final sent = it.api.log.singleWhere((one) => one.startsWith('split'));
      expect(sent, isNot(contains('gus')));
    });

    testDesktop('who come while the window is open are left out too', (
      tester,
    ) async {
      await join(tester);
      await openWindow(tester);
      await presence(
        tester,
        {
          'workshop': ['ann', 'tess', 'mako', 'vee', 'gus', 'ida'],
        },
        guests: {'gus': 'Gus', 'ida': 'Ida'},
      );
      expect(find.byType(TeamPerson), findsNWidgets(4));
      expect(
        find.textContaining('Gus and Ida are guests and stay in Workshop.'),
        findsOneWidget,
      );
    });

    testDesktop('are not enough to make teams with', (tester) async {
      await join(tester, with_: []);
      await presence(
        tester,
        {
          'workshop': ['ann', 'gus'],
        },
        guests: {'gus': 'Gus'},
      );
      await tapOn(tester, button('Activities'));
      expect(find.text('Guests can be in no team'), findsOneWidget);
      await tester.tap(find.text('Split into teams'));
      await tester.pumpAndSettle();
      expect(window, findsNothing);
    });
  });

  group('The window', () {
    testDesktop('opens with everyone shuffled, and moves nobody', (
      tester,
    ) async {
      await join(tester);
      await openWindow(tester);
      for (final name in ['Ann (you)', 'Tess', 'Mako', 'Vee']) {
        expect(teamOf(name), startsWith('Team'));
      }
      expect(find.text('Stays in Workshop'), findsOneWidget);
      expect(it.api.log, isEmpty);
    });

    testDesktop('leaves the buttons of the call in reach', (tester) async {
      await join(tester);
      await openWindow(tester);
      for (final name in ['Mute', 'Deafen', 'Leave']) {
        expect(find.text(name).hitTestable(), findsOneWidget, reason: name);
      }
    });

    testDesktop('splits the call as it stands there', (tester) async {
      await join(tester);
      await openWindow(tester);
      await tapOn(tester, button('Split up'));
      final sent = it.api.log.singleWhere((one) => one.startsWith('split'));
      expect(sent, startsWith('split workshop Team 1: '));
      for (final id in ['ann', 'tess', 'mako', 'vee']) {
        expect(sent, contains(id));
      }
      expect(window, findsNothing);
    });

    testDesktop('moves someone by dragging', (tester) async {
      await join(tester);
      await openWindow(tester);
      final target = other(teamOf('Tess'));
      final from = tester.getCenter(inTeam(teamOf('Tess'), 'Tess'));
      final to = tester.getCenter(find.text(target));
      final mouse = await tester.startGesture(from);
      await mouse.moveTo(Offset.lerp(from, to, 0.5)!);
      await tester.pump();
      await mouse.moveTo(to);
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();
      expect(teamOf('Tess'), target);
    });

    testDesktop('moves someone with the arrow keys, who stays selected', (
      tester,
    ) async {
      await join(tester);
      await openWindow(tester);
      final row = find.ancestor(
        of: inTeam(teamOf('Tess'), 'Tess'),
        matching: find.byType(TeamPerson),
      );
      Focus.of(
        tester.element(find.descendant(of: row, matching: find.text('Tess'))),
      ).requestFocus();
      await tester.pumpAndSettle();
      final seen = <String>{};
      for (var n = 0; n < 3; n++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        seen.add(teamOf('Tess'));
      }
      // It ends at the last one.
      expect(teamOf('Tess'), 'Stays in Workshop');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(teamOf('Tess'), 'Team 2');
    });

    testWidgets('moves someone from a menu on a phone', (tester) async {
      await join(tester, size: phone);
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Activities'));
      await tapOn(tester, find.text('Split into teams'));
      final target = other(teamOf('Tess'));
      await tapOn(tester, inTeam(teamOf('Tess'), 'Tess'));
      expect(find.text('Move to ${teamOf('Tess')}'), findsNothing);
      await tapOn(tester, find.text('Move to $target'));
      expect(teamOf('Tess'), target);
      await tapOn(tester, inTeam(target, 'Tess'));
      await tapOn(tester, find.text('Stay in Workshop'));
      expect(teamOf('Tess'), 'Stays in Workshop');
    });

    testDesktop('has as many teams as people, and says who shares', (
      tester,
    ) async {
      await join(tester, sharing: {'tess'});
      await openWindow(tester);
      expect(
        find.textContaining('Tess shares a screen and is asked first'),
        findsOneWidget,
      );
      await tapOn(tester, find.byTooltip('More teams'));
      await tapOn(tester, find.byTooltip('More teams'));
      expect(find.text('Team 4'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byIcon(Icons.add),
                matching: find.byWidgetPredicate(
                  (one) => one is IconButton && one.tooltip == 'More teams',
                ),
              ),
            )
            .onPressed,
        isNull,
      );
      final semantics = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel(
          RegExp(r'^Tess, Team \d, 1 of 1, shares a screen'),
        ),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testDesktop('says who ranks too high to be moved without asking', (
      tester,
    ) async {
      serve(owner: 'mako');
      await join(tester);
      await openWindow(tester);
      // Vee has no role, just like Ann.
      expect(
        find.textContaining(
          'are asked first, because you do not rank above them.',
        ),
        findsOneWidget,
      );
    });

    testDesktop('has someone who joins stay, and lets go of who leaves', (
      tester,
    ) async {
      await join(tester, with_: ['tess', 'mako']);
      await openWindow(tester);
      await presence(tester, {
        'workshop': ['ann', 'mako', 'vee'],
      });
      expect(teamOf('Vee'), 'Stays in Workshop');
      expect(
        find.descendant(of: window, matching: find.text('Tess')),
        findsNothing,
      );
      await presence(tester, {
        'workshop': ['ann'],
      });
      expect(find.textContaining('You are the only one in'), findsOneWidget);
      await tapOn(tester, button('Close'));
      expect(window, findsNothing);
    });

    testDesktop('shows the teams to everyone, and moves nobody', (
      tester,
    ) async {
      await join(tester);
      await openWindow(tester);
      await tapOn(tester, button('Show everyone'));
      expect(it.api.log.single, startsWith('show teams workshop Team 1: '));
      expect(window, findsNothing);
    });

    testDesktop('stays open and says why it did not work', (tester) async {
      await join(tester);
      await openWindow(tester);
      it.api.failure = const ApiException(
        ApiProblem.offline,
        'The call could not be reached. Try again.',
      );
      await tapOn(tester, button('Split up'));
      expect(window, findsOneWidget);
      expect(find.textContaining('could not be reached'), findsOneWidget);
      it.api.failure = null;
    });

    testDesktop('only shows teams for someone who may not move people', (
      tester,
    ) async {
      serve(may: {'view_channel', 'connect', 'speak'}, owner: 'mako');
      await join(tester);
      await openWindow(tester);
      expect(find.text('Split up'), findsNothing);
      expect(find.textContaining("You can't move people here"), findsOneWidget);
      await tapOn(tester, button('Show everyone'));
      expect(it.api.log.single, startsWith('show teams workshop'));
    });

    testDesktop('closes when the call is over', (tester) async {
      await join(tester);
      await openWindow(tester);
      await it.session.leaveCall();
      await tester.pumpAndSettle();
      expect(window, findsNothing);
    });

    testDesktop('starts from the teams that are there', (tester) async {
      serve(isSplit: true);
      await join(tester, channel: 't1', with_: ['tess']);
      await presence(tester, {
        'workshop': ['vee'],
        't1': ['ann', 'tess'],
        't2': ['mako'],
      }, split: {});
      await tapOn(tester, button('Activities'));
      await tapOn(tester, find.text('Split into teams'));
      expect(teamOf('Tess'), 'Team 1');
      expect(teamOf('Mako'), 'Team 2');
      expect(teamOf('Vee'), 'Stays in Workshop');
      expect(find.text('Show everyone'), findsNothing);
      await tapOn(tester, button('Split up'));
      expect(
        it.api.log.single,
        'split workshop Team 1: ann, tess; Team 2: mako',
      );
    });
  });

  group('Teams that someone shows', () {
    const shown = {
      'by': 'vee',
      'teams': [
        {
          'name': 'Team 1',
          'people': ['mako', 'ann'],
        },
        {
          'name': 'Team 2',
          'people': ['tess'],
        },
      ],
    };

    testDesktop('can be closed, and come back when they change', (
      tester,
    ) async {
      await join(tester);
      final calls = {
        'workshop': ['ann', 'tess', 'mako', 'vee'],
      };
      await presence(tester, calls, shown: shown);
      expect(find.text('Teams from Vee'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Close the teams'));
      expect(find.text('Teams from Vee'), findsNothing);
      // The same again, with other news.
      await presence(tester, calls, shown: shown, sharing: {'tess'});
      expect(find.text('Teams from Vee'), findsNothing);
      // News from another server says nothing about this call.
      it.session.teams.hear('s2', const {}, const {});
      expect(it.session.teams.shown, isNull);
      expect(it.api.log, isEmpty);
      await presence(tester, calls, shown: {...shown, 'by': 'mako'});
      expect(find.text('Teams from Mako'), findsOneWidget);
    });

    testDesktop('are taken away for all by whoever shows them', (tester) async {
      await join(tester);
      await presence(
        tester,
        {
          'workshop': ['ann', 'tess'],
        },
        shown: {...shown, 'by': 'ann'},
      );
      expect(find.text('Teams from you'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Close the teams for everyone'));
      expect(it.api.log, ['hide teams workshop']);
    });
  });

  group('A split call', () {
    Future<void> joinTeam(WidgetTester tester, {Set<String>? may}) async {
      serve(isSplit: true, may: may, owner: may == null ? 'ann' : 'mako');
      await join(tester, channel: 't1', with_: ['mako']);
      await presence(
        tester,
        {
          'workshop': ['vee', 'tess'],
          't1': ['ann', 'mako'],
          't2': <String>[],
        },
        split: {
          'waiting': ['tess'],
        },
      );
    }

    testDesktop('says who is missing, and brings everyone back', (
      tester,
    ) async {
      await joinTeam(tester);
      expect(find.text('Workshop is split into 2 teams'), findsOneWidget);
      expect(
        find.text('Tess has not answered yet. Vee stays in Workshop.'),
        findsOneWidget,
      );
      it.api.moveResults = {
        'ann': MoveResult.moved,
        'mako': MoveResult.moved,
        'dax': MoveResult.elsewhere,
        'vee': MoveResult.refused,
      };
      await tapOn(tester, button('Bring everyone back'));
      expect(it.api.log, contains('end teams workshop'));
      expect(find.text('2 people are back in Workshop'), findsOneWidget);
      expect(find.textContaining('Vee could not be moved'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Close this message'));
      expect(find.text('2 people are back in Workshop'), findsNothing);
    });

    testDesktop('has no such button for others', (tester) async {
      await joinTeam(tester, may: {'view_channel', 'connect', 'speak'});
      expect(find.text('Bring everyone back'), findsNothing);
      await tapOn(tester, button('Activities'));
      expect(find.text('Bring everyone back'), findsNothing);
    });

    testDesktop('is in the list with its teams below it', (tester) async {
      await joinTeam(tester);
      final semantics = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel(RegExp('^Team 2, a team of Workshop')),
        findsOneWidget,
      );
      semantics.dispose();
      final first = tester.getTopLeft(find.text('Workshop').first);
      final team = tester.getTopLeft(find.text('Team 2').first);
      expect(team.dx, greaterThan(first.dx));
      expect(team.dy, greaterThan(first.dy));
      expect(find.textContaining('Temporary'), findsNothing);
    });

    testDesktop('has the button on the page of the first channel too', (
      tester,
    ) async {
      await joinTeam(tester);
      it.session.selectChannel('workshop');
      await tester.pumpAndSettle();
      expect(button('Bring everyone back'), findsOneWidget);
    });
  });

  group('Someone who shares', () {
    Future<void> ask(
      WidgetTester tester, {
      Object? question = const {'to_channel_id': 't2', 'by': 'mako'},
      Set<String> sharing = const {'ann'},
    }) => presence(
      tester,
      {
        for (final id in ['workshop', 't1'])
          id: id == it.session.callChannel!.id ? ['ann', 'tess'] : ['mako'],
      },
      sharing: sharing,
      split: {'question': ?question},
    );
    final title = find.text('Stop sharing and move to Team 2?');

    testDesktop('is asked, and stays', (tester) async {
      serve(isSplit: true);
      await join(tester);
      await ask(tester);
      expect(title, findsOneWidget);
      expect(
        find.textContaining('Mako split the call into teams.'),
        findsOneWidget,
      );
      await tapOn(tester, button('Stay here'));
      expect(it.api.log, ['answer teams workshop false']);
      expect(title, findsNothing);
      // Until the server has heard it.
      await ask(tester, sharing: {'ann', 'tess'});
      expect(title, findsNothing);
      await ask(tester, question: null);
      await ask(tester);
      expect(title, findsOneWidget);
    });

    testDesktop('is asked, and goes', (tester) async {
      serve(isSplit: true);
      await join(tester);
      await ask(tester);
      await tapOn(tester, button('Move'));
      expect(it.api.log, ['answer teams workshop true']);
    });

    testDesktop('is not asked any more once the time is over', (tester) async {
      serve(isSplit: true);
      await join(tester);
      await ask(tester);
      await ask(tester, question: null);
      expect(title, findsNothing);
      expect(it.api.log, isEmpty);
    });

    testDesktop('is asked anew when it is about another team', (tester) async {
      serve(isSplit: true);
      await join(tester);
      await ask(tester);
      final old = tester.element(find.byType(CallWindow));
      await ask(tester, question: {'to_channel_id': 't1', 'by': 'mako'});
      expect(title, findsNothing);
      expect(find.text('Stop sharing and move to Team 1?'), findsOneWidget);
      // Another window, so that no press meant for the first one counts.
      expect(old.mounted, isFalse);
      // Closing the first one was no answer.
      expect(it.api.log, isEmpty);
      await tapOn(tester, button('Move'));
      expect(it.api.log, ['answer teams workshop true']);
    });

    testDesktop('is asked about moving alone when nothing is shared', (
      tester,
    ) async {
      serve(isSplit: true);
      await join(tester);
      await ask(tester, sharing: {});
      expect(find.text('Move to Team 2?'), findsOneWidget);
      expect(find.textContaining('watches'), findsNothing);
    });

    testDesktop('is asked to come back', (tester) async {
      serve(isSplit: true);
      await join(tester, channel: 't1');
      await ask(tester, question: {'to_channel_id': 'workshop', 'by': 'mako'});
      expect(find.text('Stop sharing and move to Workshop?'), findsOneWidget);
      expect(find.textContaining('Mako brings everyone back.'), findsOneWidget);
    });
  });

  group('Whoever is moved', () {
    Future<void> move(
      WidgetTester tester,
      String from,
      String to,
      String by,
    ) async {
      it.live.push({
        'type': 'call_moved',
        'channel_id': from,
        'to_channel_id': to,
        'by': by,
      });
      await tester.pumpAndSettle();
    }

    testDesktop('arrives muted, is told why, and can unmute', (tester) async {
      await join(tester);
      serve(isSplit: true);
      await move(tester, 'workshop', 't1', 'mako');
      expect(it.session.callChannel!.id, 't1');
      expect(it.calls.state.value.isMuted, isTrue);
      expect(
        find.text(
          'Mako split the call into teams. You are in Team 1, and muted until '
          'you unmute.',
        ),
        findsOneWidget,
      );
      it.calls.state.value = const CallState(
        phase: CallPhase.inCall,
        isMuted: true,
      );
      await tester.pumpAndSettle();
      await tapOn(tester, find.widgetWithText(FilledButton, 'Unmute').last);
      expect(it.calls.state.value.isMuted, isFalse);
      expect(find.textContaining('split the call into teams'), findsNothing);
    });

    testDesktop('is told who brought everyone back', (tester) async {
      serve(isSplit: true);
      await join(tester, channel: 't1');
      await move(tester, 't1', 'workshop', 'ann');
      expect(
        find.text(
          'You brought everyone back. You are in Workshop, and muted until '
          'you unmute.',
        ),
        findsOneWidget,
      );
    });
  });
}
