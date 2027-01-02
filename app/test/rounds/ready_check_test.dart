import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/rounds/ready_card.dart';
import 'package:null9/rounds/round.dart';
import 'package:null9/sounds/tones.dart';

import '../fake_null9_api.dart';
import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../interfaces/command_line_test.dart' show run;
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

Map<String, Object?> check(
  Map<String, bool> ready, {
  String id = 'r1',
  String kind = 'ready_check',
  String by = 'mako',
  int seconds = 120,
  String? ended,
  String? endedBy,
}) => {
  'id': id,
  'kind': kind,
  'started_by': by,
  'text': 'Mako asks if everyone is ready. Update Null9 to answer.',
  'seconds_left': seconds,
  'people': [
    for (final MapEntry(key: id, value: isReady) in ready.entries)
      {'user_id': id, 'ready': isReady},
  ],
  'ended': ?ended,
  'ended_by': ?endedBy,
};

const waiting = {'ann': false, 'mako': true, 'tess': false};

void main() {
  late OpenApp it;
  late List<Tone> played;

  setUp(() {
    played = [];
    it = OpenApp()
      ..playRoundSound = played.add
      ..watcher = FakeWatcher();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api.grant = CallGrant(
      url: 'wss://calls.example',
      token: FakeNull9Api.callToken('ann:1'),
      rounds: const {'ready_check'},
    );
  });

  void people(Iterable<String> here) => it.live.push({
    'type': 'presence',
    'server_id': 's1',
    'online': here.toList(),
    'calls': {
      'room': {for (final id in here) id: <String, Object>{}},
    },
  });

  Future<void> join(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    if (it.settings.interface == commandLineInterface.id) {
      await run(tester, '/join staff');
    } else {
      await tapOn(tester, find.text('Staff room').first);
    }
    await tester.pumpAndSettle();
    people(['ann', 'mako', 'tess']);
    await tester.pumpAndSettle();
    it.api.log.clear();
  }

  Future<void> tell(WidgetTester tester, Map<String, Object?> round) async {
    it.live.push({
      'type': 'round_changed',
      'channel_id': 'room',
      'round': round,
    });
    await tester.pump();
    await tester.pump();
  }

  /// Lets the last timers run out.
  Future<void> end(WidgetTester tester) async {
    await tell(tester, check(waiting, ended: 'stopped', endedBy: 'ann'));
    await tester.pumpAndSettle();
  }

  testDesktop('Someone asks, and one press answers', (tester) async {
    await join(tester);
    await tell(tester, check(waiting));
    expect(find.text('Are you ready?'), findsOneWidget);
    expect(find.text('Mako asks. 1 of 3 is ready'), findsOneWidget);
    expect(find.text('2:00'), findsOneWidget);
    expect(played, [Tone.readyCheck]);
    await tester.tap(find.text("I'm ready"));
    await tester.pump();
    expect(it.api.log, ['ready room r1 true']);
    expect(find.text("You're ready"), findsOneWidget);
    expect(find.text('Waiting for Tess'), findsOneWidget);

    await tell(tester, check({...waiting, 'ann': true}, seconds: 100));
    expect(find.text('1:40'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('1:39'), findsOneWidget);
    await tester.tap(find.text("You're ready"));
    await tester.pump();
    expect(it.api.log.last, 'ready room r1 false');
    expect(find.text("I'm ready"), findsOneWidget);
    // It asks once.
    expect(played, [Tone.readyCheck]);
    await end(tester);
  });

  testDesktop('What went wrong is said, and the button is back', (
    tester,
  ) async {
    await join(tester);
    await tell(tester, check(waiting));
    it.api.failure = const ApiException(ApiProblem.offline, 'No connection.');
    await tester.tap(find.text("I'm ready"));
    await tester.pump();
    await tester.pump();
    expect(find.text('No connection.'), findsOneWidget);
    expect(find.text("I'm ready"), findsOneWidget);
    it.api.failure = null;
    await end(tester);
  });

  testDesktop('Everyone is ready: a second sound, and it goes away', (
    tester,
  ) async {
    await join(tester);
    await tell(tester, check(waiting));
    const all = {'ann': true, 'mako': true, 'tess': true};
    await tell(tester, check(all, ended: 'everyone_ready'));
    expect(find.text('Everyone is ready'), findsOneWidget);
    expect(find.text('3 of 3'), findsOneWidget);
    expect(played, [Tone.readyCheck, Tone.everyoneReady]);
    await tester.pump(const Duration(seconds: 11));
    expect(find.byType(ReadyCard), findsNothing);
  });

  testDesktop('After the time it says who was missing, and asks again', (
    tester,
  ) async {
    await join(tester);
    await tell(tester, check(waiting));
    await tell(tester, check({...waiting, 'ann': true}, ended: 'time_up'));
    expect(find.text('Not everyone was ready'), findsOneWidget);
    expect(find.text('Tess did not answer'), findsOneWidget);
    it.api.currentRound = Round.fromJson(
      check({'ann': true, 'mako': false, 'tess': false}, id: 'r2', by: 'ann'),
    );
    await tester.tap(find.text('Ask again'));
    await tester.pump();
    await tester.pump();
    expect(it.api.log.last, 'ready check room');
    expect(find.text('You asked. 1 of 3 is ready'), findsOneWidget);
    // The person who asked is ready already, and hears nothing.
    expect(find.text("I'm ready"), findsNothing);
    expect(played, [Tone.readyCheck]);
    await tester.tap(find.text('End it'));
    await tester.pump();
    expect(it.api.log.last, 'stop round room r2');
    await tell(
      tester,
      check(waiting, id: 'r2', by: 'ann', ended: 'stopped', endedBy: 'ann'),
    );
    expect(find.byType(ReadyCard), findsNothing);
  });

  testDesktop('It says who ended it, and goes away', (tester) async {
    await join(tester);
    await tell(tester, check(waiting));
    await tell(tester, check(waiting, ended: 'stopped', endedBy: 'mako'));
    expect(find.text('Mako ended the ready check'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    expect(find.byType(ReadyCard), findsNothing);
  });

  testDesktop('Only the starter and those who may move people end it', (
    tester,
  ) async {
    it.api.serverList = [
      serverWith(ownerId: 'mako', held: {'view_channel', 'connect', 'speak'}),
    ];
    await join(tester);
    await tell(tester, check(waiting));
    expect(find.text('End it'), findsNothing);
    expect(find.text("I'm ready"), findsOneWidget);
    await end(tester);
  });

  testDesktop('Many people: only those who are missing stand there', (
    tester,
  ) async {
    await join(tester);
    await tell(
      tester,
      check({
        for (var n = 0; n < 12; n++) 'person$n': true,
        'ann': true,
        'mako': false,
      }),
    );
    expect(it.session.rounds.people, hasLength(14));
    expect(find.text('Someone'), findsNothing);
    expect(find.text('Waiting for Mako'), findsOneWidget);
    await end(tester);
  });

  testDesktop('On another page, the panel of the call asks', (tester) async {
    await join(tester);
    await tell(tester, check(waiting));
    expect(find.byType(ReadyQuestion), findsNothing);
    await tapOn(tester, find.text('netcode'));
    expect(find.byType(ReadyCard), findsNothing);
    expect(find.byType(ReadyQuestion), findsOneWidget);
    await tester.tap(find.text("I'm ready"));
    await tester.pump();
    expect(it.api.log, contains('ready room r1 true'));
    expect(find.text('Waiting for Tess'), findsOneWidget);
    await end(tester);
    expect(find.byType(ReadyQuestion), findsNothing);
  });

  testDesktop('The menu starts one, and says why it can not', (tester) async {
    await join(tester);
    it.api.currentRound = Round.fromJson(
      check({'ann': true, 'mako': false}, by: 'ann'),
    );
    await tapOn(tester, find.text('Activities'));
    await tester.tap(find.text('Ready check'));
    await tester.pump();
    await tester.pump();
    expect(it.api.log, contains('ready check room'));
    expect(find.text('Waiting for Mako'), findsOneWidget);
    await tapOn(tester, find.text('Activities'));
    expect(find.text('Your ready check is still open'), findsOneWidget);
    await end(tester);
    people(['ann']);
    await tester.pumpAndSettle();
    expect(find.text('You are the only one here'), findsWidgets);
  });

  testDesktop('Someone who comes later is asked too', (tester) async {
    it.api.currentRound = Round.fromJson(check(waiting, seconds: 30));
    await it.open(tester);
    await tapOn(tester, find.text('Staff room').first);
    await tester.pump();
    expect(find.text('0:30'), findsOneWidget);
    expect(played, [Tone.readyCheck]);
    // The end got lost, so the app asks.
    it.api.currentRound = null;
    await tester.pump(const Duration(seconds: 31));
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(find.byType(ReadyCard), findsNothing);
  });

  testDesktop('A lost connection takes the button away', (tester) async {
    await join(tester);
    await tell(tester, check(waiting));
    it.live.drop();
    await tester.pump();
    await tester.pump();
    expect(find.text("I'm ready"), findsNothing);
    expect(find.text('Reconnecting'), findsWidgets);
    expect(find.byType(ReadyCard), findsOneWidget);
    await tester.pump(const Duration(minutes: 3));
  });

  testDesktop('Leaving the call takes it away', (tester) async {
    await join(tester);
    await tell(tester, check(waiting));
    await tapOn(tester, find.text('Leave'));
    expect(it.session.rounds.round, isNull);
    // The news of another call is not for this device.
    await tell(tester, check(waiting));
    expect(it.session.rounds.round, isNull);
  });

  testDesktop('It is not there without the switch', (tester) async {
    it.settings.triesLater = false;
    await join(tester);
    await tell(tester, check(waiting));
    expect(find.byType(ReadyCard), findsNothing);
    expect(played, isEmpty);
    expect(it.session.rounds.isOffered, isFalse);
    await end(tester);
  });

  testDesktop('A server without rounds is not asked for them', (tester) async {
    it.api.grant = CallGrant(
      url: 'wss://calls.example',
      token: FakeNull9Api.callToken('ann:1'),
    );
    await it.open(tester);
    await tapOn(tester, find.text('Staff room').first);
    expect(it.session.rounds.isOffered, isFalse);
    expect(it.api.log, isNot(contains('round room')));
  });

  testDesktop('A kind from a newer server shows its text', (tester) async {
    await join(tester);
    await tell(tester, check(const {}, kind: 'charades'));
    expect(
      find.text('Mako asks if everyone is ready. Update Null9 to answer.'),
      findsOneWidget,
    );
    expect(find.text("I'm ready"), findsNothing);
    expect(played, isEmpty);
    await end(tester);
  });

  testDesktop('The sounds can be turned off', (tester) async {
    setReadySound(it.settings, isOn: false);
    await join(tester);
    await tell(tester, check(waiting));
    expect(played, isEmpty);
    await end(tester);
  });

  group('With a key', () {
    late FakeHotkeyWatcher watcher;

    void watch(HotkeyChoices choices) {
      final hotkeys = it.hotkeys = Hotkeys(
        voice: it.voice,
        watchers: KeyWatchers(
          talk: it.watcher!,
          held: FakeHeldKeysWatcher(),
          hotkeys: watcher = FakeHotkeyWatcher(),
        ),
        save: (_) {},
        choices: choices,
      );
      addTearDown(hotkeys.dispose);
    }

    testDesktop('it answers, and never takes that back', (tester) async {
      const f9 = Hotkey(HoldKey.f9);
      watch(const HotkeyChoices().having(HotkeyAction.ready, f9));
      await join(tester);
      watcher.press('ready');
      await tester.pump();
      expect(it.api.log, isEmpty);
      await tell(tester, check(waiting));
      expect(find.text('or press F9'), findsOneWidget);
      watcher.press('ready');
      await tester.pump();
      watcher.press('ready');
      await tester.pump();
      expect(it.api.log, ['ready room r1 true']);
      await end(tester);
    });

    testDesktop('the card offers to set one, until that is turned off', (
      tester,
    ) async {
      watch(const HotkeyChoices());
      await join(tester);
      await tell(tester, check(waiting));
      await tester.tap(find.text('Set a hotkey'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Say that you are ready'), findsOneWidget);
      await tester.tap(find.text("Don't offer this again"));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Set a hotkey'), findsNothing);
      await end(tester);
    });
  });

  testDesktop('The command line starts one, and answers', (tester) async {
    it.settings.interface = commandLineInterface.id;
    await join(tester);
    it.api.currentRound = Round.fromJson(
      check({'ann': true, 'mako': false}, by: 'ann'),
    );
    await run(tester, '/ready');
    expect(it.api.log, contains('ready check room'));
    await tell(tester, check(waiting, id: 'r3'));
    await run(tester, '/ready');
    expect(it.api.log, contains('ready room r3 true'));
    await end(tester);
  });

  group('While another app is in front,', () {
    void look({required bool away}) =>
        TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
          away ? AppLifecycleState.inactive : AppLifecycleState.resumed,
        );

    testDesktop('a notice asks, and its button answers', (tester) async {
      await join(tester);
      look(away: true);
      await tell(tester, check(waiting));
      final notice = it.notices.visible.values.single;
      expect(notice.title, 'Are you ready?');
      expect(notice.body, 'Mako asks in Staff room');
      expect(
        (notice.actions.single.label, notice.lockedTitle),
        ("I'm ready", 'Are you ready?'),
      );
      it.api.failure = const ApiException(ApiProblem.offline, 'Offline.');
      it.notices.press(notice.id, notice.actions.single.id);
      await tester.pump();
      await tester.pump();
      // It did not work, so the question comes back.
      expect(it.notices.visible, hasLength(1));
      it.api.failure = null;
      it.notices.press(notice.id, notice.actions.single.id);
      await tester.pump();
      expect(it.api.log.last, 'ready room r1 true');
      expect(it.notices.visible, isEmpty);
      look(away: false);
      await end(tester);
    });

    testDesktop('the notice goes away with the check', (tester) async {
      await join(tester);
      look(away: true);
      await tell(tester, check(waiting));
      expect(it.notices.visible, hasLength(1));
      await tell(tester, check(waiting, ended: 'time_up'));
      expect(it.notices.visible, isEmpty);
      look(away: false);
      await tester.pump(const Duration(minutes: 2));
    });
  });

  for (final (name, size) in [
    ('phone', phone),
    ('phone held sideways', const Size(720, 360)),
  ]) {
    testWidgets('A $name shows it in the call and beside other pages', (
      tester,
    ) async {
      it.watcher = null;
      await join(tester, size: phone);
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      await tell(tester, check(waiting));
      expect(tester.takeException(), isNull);
      if (find.byType(ReadyCard).hitTestable().evaluate().isEmpty &&
          find.text('Staff room').hitTestable().evaluate().isNotEmpty) {
        await tester.tap(find.text('Staff room').hitTestable().first);
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text("I'm ready").hitTestable(), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text("I'm ready").hitTestable(), findsOneWidget);
      expect(find.byType(ReadyCard).hitTestable(), findsNothing);
      expect(tester.takeException(), isNull);
      await end(tester);
    });
  }

  for (final (name, size) in [
    ('phone', phone),
    ('low phone', const Size(360, 520)),
    ('low window', const Size(900, 500)),
  ]) {
    testWidgets(
      'With large text, a timer, a hand and a knock, a $name has room',
      (tester) async {
        it
          ..watcher = null
          ..api.grant = CallGrant(
            url: 'wss://calls.example',
            token: FakeNull9Api.callToken('ann:1'),
            hasSigns: true,
            hasTimer: true,
            rounds: const {'ready_check'},
          );
        final server = it.api.serverList.first;
        it.api.serverList = [
          server.withChannels([
            for (final channel in server.channels)
              if (channel.id == 'room')
                Channel(
                  id: channel.id,
                  name: channel.name,
                  kind: channel.kind,
                  allowsVisitors: true,
                  permissions: channel.permissions,
                )
              else
                channel,
          ]),
        ];
        await join(tester, size: phone);
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        it.live
          ..push({
            'type': 'presence',
            'server_id': 's1',
            'online': ['ann', 'mako', 'tess'],
            'calls': {
              'room': {
                'ann': <String, Object>{},
                'mako': <String, Object>{},
                'tess': {'raised_hand': 1},
              },
            },
            'timers': {
              'room': {
                'by': 'mako',
                'started_at': it.api.clock(),
                'round_seconds': 900,
                'break_seconds': 0,
                'rounds': 1,
                'name': '',
              },
            },
          })
          ..push({
            'type': 'knock',
            'channel_id': 'room',
            'user_id': 'bo',
            'user_name': 'Bo',
            'username': 'bo',
            'message': 'Room for one more?',
            'seconds_left': 100,
          });
        await tell(tester, check(waiting));
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        expect(it.session.timer.timer, isNotNull);
        expect(it.session.signs.hands, hasLength(1));
        expect(it.session.knocks.hasNews, isTrue);
        Future<void> answerIsInReach() async {
          final button = find.text("I'm ready");
          await tester.ensureVisible(button.first);
          await tester.pump(const Duration(seconds: 1));
          expect(button.hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
        }

        await answerIsInReach();
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(seconds: 1));
        await answerIsInReach();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 20));
      },
    );
  }

  testDesktop('Beside a shared screen it is one line', (tester) async {
    await join(tester);
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      people: it.calls.state.value.people,
      shares: const [
        CallShare(id: 'x', name: 'Mako', isMine: false, isEncrypted: true),
      ],
    );
    await tell(tester, check(waiting));
    expect(find.byType(ReadyCard), findsNothing);
    expect(find.byType(ReadyLine), findsOneWidget);
    expect(find.text("I'm ready"), findsOneWidget);
    await end(tester);
  });
}
