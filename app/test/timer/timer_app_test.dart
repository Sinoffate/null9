import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/sign_row.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:null9/timer/server_clock.dart';
import 'package:null9/timer/start_timer.dart';
import 'package:null9/timer/timer_sign.dart';
import 'package:null9/voice_input/sound_settings.dart';

import '../fake_null9_api.dart';
import '../interfaces/command_line_test.dart' show run;
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

const start = 1767000000000;

CallGrant grant({required bool hasTimer}) => CallGrant(
  url: 'wss://calls.example',
  token: FakeNull9Api.callToken('ann:1'),
  hasTimer: hasTimer,
  hasTeams: true,
);

void main() {
  late OpenApp it;
  late List<Tone> played;

  setUp(() {
    played = [];
    it = OpenApp()..playTimerSound = played.add;
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api.grant = grant(hasTimer: true);
  });

  Map<String, Object?> timer({
    String by = 'mako',
    int startedAt = start,
    int minutes = 15,
    int pause = 0,
    int rounds = 1,
    String? stoppedBy,
    String name = '',
  }) => {
    'by': by,
    'started_at': startedAt,
    'round_seconds': minutes * 60,
    'break_seconds': pause * 60,
    'rounds': rounds,
    'name': name,
    if (stoppedBy != null) ...{'stopped': true, 'stopped_by': stoppedBy},
  };

  Future<void> tell(
    WidgetTester tester,
    Map<String, Object?>? timer, {
    Map<String, Object?> splits = const {},
  }) async {
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'mako'],
      'calls': {
        'room': {'ann': <String, Object>{}, 'mako': <String, Object>{}},
      },
      if (timer != null) 'timers': {'room': timer},
      'splits': splits,
    });
    await tester.pump();
    await tester.pump();
    await tester.pump();
  }

  Future<void> join(WidgetTester tester, {Size size = desktop}) async {
    // The clock of the test, which pump moves.
    it.api.clock = () =>
        start + tester.binding.clock.now().difference(_began).inMilliseconds;
    _began = tester.binding.clock.now();
    final before = ServerClock.elapsedHere;
    ServerClock.elapsedHere = () =>
        tester.binding.clock.now().difference(_began);
    addTearDown(() => ServerClock.elapsedHere = before);
    await it.open(tester, size: size);
    if (it.settings.interface == commandLineInterface.id) {
      await run(tester, '/join staff');
    } else {
      await tapOn(tester, find.text('Staff room').first);
    }
    await tester.pumpAndSettle();
  }

  testDesktop('Everyone in the call sees it count down', (tester) async {
    await join(tester);
    await tell(tester, timer());
    expect(find.byType(TimerSign), findsOneWidget);
    expect(find.byType(TimerLine), findsOneWidget);
    expect(it.session.timer.starter, 'Mako');
    expect(it.session.timer.moment.value!.seconds, closeTo(900, 1));
    await tester.tap(find.byType(CallSign));
    await tester.pump();
    expect(find.textContaining('Mako started it.'), findsOneWidget);
    expect(find.text('Sound at the end'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Sound at the end'), findsNothing);
    await tell(tester, null);
    expect(find.byType(TimerSign), findsNothing);
  });

  testDesktop('Someone who comes later sees the right time, and hears '
      'nothing of the start', (tester) async {
    await join(tester);
    await tell(tester, timer(startedAt: start - 10 * 60 * 1000));
    expect(it.session.timer.moment.value!.seconds, closeTo(300, 1));
  });

  testDesktop('Only the starter and those who may move people stop it', (
    tester,
  ) async {
    it.api.serverList = [
      serverWith(ownerId: 'mako', held: {'view_channel', 'connect', 'speak'}),
    ];
    await join(tester);
    await tell(tester, timer());
    expect(it.session.timer.mayStop, isFalse);
    await tester.tap(find.byType(CallSign));
    await tester.pump();
    expect(find.text('Stop the timer'), findsNothing);
    await tell(tester, timer(by: 'ann', startedAt: start + 1));
    expect(it.session.timer.mayStop, isTrue);
    await tester.tap(find.text('Stop the timer'));
    await tester.pump();
    expect(it.api.log, contains('stop timer room'));
  });

  testDesktop('Others read who stopped it', (tester) async {
    await join(tester);
    await tell(tester, timer(by: 'ann'));
    await tell(tester, timer(by: 'ann', stoppedBy: 'mako'));
    expect(find.text('Mako stopped the timer'), findsWidgets);
    expect(played, isEmpty);
  });

  testDesktop('A sound tells of the end, and another of the end of a break', (
    tester,
  ) async {
    await join(tester);
    await tell(tester, timer(minutes: 1, pause: 1, rounds: 2));
    for (var second = 0; second < 61; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(played, [Tone.timeUp]);
    for (var second = 0; second < 60; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(played, [Tone.timeUp, Tone.breakOver]);
    for (var second = 0; second < 60; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(played, [Tone.timeUp, Tone.breakOver, Tone.timeUp]);
    expect(find.text('Time is up'), findsWidgets);
    for (var second = 0; second < 61; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(TimerSign), findsNothing);
  });

  testDesktop('Each person can turn the sound off', (tester) async {
    await join(tester);
    await tell(tester, timer(minutes: 1));
    await tester.tap(find.byType(CallSign));
    await tester.pump();
    await tester.tap(find.text('Sound at the end'));
    await tester.pump();
    expect(playsTimerSound(it.settings), isFalse);
    for (var second = 0; second < 61; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(played, isEmpty);
    expect(find.text('Time is up'), findsWidgets);
  });

  testDesktop('It goes on while the server is not there', (tester) async {
    await join(tester);
    await tell(tester, timer());
    it.live.drop();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Reconnecting'), findsWidgets);
    final before = it.session.timer.moment.value!.seconds;
    await tester.pump(const Duration(seconds: 1));
    expect(it.session.timer.moment.value!.seconds, before - 1);
  });

  testDesktop('It waits longer each time that the server does not tell its '
      'time, and not at all without a timer', (tester) async {
    await join(tester);
    var asked = 0;
    var isDown = true;
    final works = it.api.clock;
    it.api.clock = () {
      asked++;
      return isDown
          ? throw const ApiException(ApiProblem.offline, 'No answer.')
          : works();
    };
    await tell(tester, timer(minutes: 60));
    expect(asked, 1);
    // Whatever else happens in the call is no reason to ask.
    for (var n = 0; n < 5; n++) {
      await tell(tester, timer(minutes: 60));
    }
    expect(asked, 1);
    Future<void> wait(int seconds) async {
      await tester.pump(Duration(seconds: seconds));
      await tester.pump();
    }

    await wait(6);
    expect(asked, 2);
    await wait(6);
    expect(asked, 2);
    await wait(5);
    expect(asked, 3);

    await tell(tester, null);
    await wait(600);
    expect(asked, 3);

    isDown = false;
    await tell(tester, timer(startedAt: works(), minutes: 60));
    await tester.pump();
    expect(find.byType(TimerSign), findsOneWidget);
    expect(it.session.timer.moment.value!.seconds, closeTo(3600, 2));
    await tell(tester, null);
  });

  testDesktop('Streamer mode hides an invite in its name', (tester) async {
    final handle = tester.ensureSemantics();
    const name = 'null9.example/#abcdef';
    await join(tester);
    await tell(tester, timer(name: name, rounds: 3, pause: 1, minutes: 1));
    expect(find.textContaining('abcdef'), findsWidgets);
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await tester.pump();
    void expectHidden() {
      expect(find.textContaining('(invite hidden)'), findsWidgets);
      expect(find.textContaining('abcdef'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('abcdef')), findsNothing);
    }

    expectHidden();
    await tester.tap(find.byType(CallSign));
    await tester.pump();
    expectHidden();
    tester.takeAnnouncements();
    for (var n = 0; n < 125; n++) {
      await tester.pump(const Duration(seconds: 1));
      if (n == 65) expectHidden();
    }
    final said = [for (final one in tester.takeAnnouncements()) one.message];
    expect(said, contains('(invite hidden) 2 of 3'));
    expect(said.join(), isNot(contains('abcdef')));
    await tell(tester, null);
    handle.dispose();
  });

  testDesktop('It is not there without the switch', (tester) async {
    it.settings.triesLater = false;
    await join(tester);
    await tell(tester, timer());
    expect(find.byType(TimerSign), findsNothing);
    expect(it.session.timer.isOffered, isFalse);
    it.settings.triesLater = true;
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.byType(TimerSign), findsOneWidget);
    it.settings.triesLater = false;
    await tester.pump();
    expect(find.byType(TimerSign), findsNothing);
  });

  testDesktop('A server without timers offers none', (tester) async {
    it.api.grant = grant(hasTimer: false);
    await join(tester);
    expect(it.session.timer.isOffered, isFalse);
  });

  Future<void> openWindow(WidgetTester tester) async {
    await tapOn(tester, find.text('Activities'));
    await tapOn(tester, find.text('Start a timer'));
  }

  testDesktop('While one runs, the menu says whose it is', (tester) async {
    await join(tester);
    await tell(tester, timer());
    await tapOn(tester, find.text('Activities'));
    expect(find.text("Mako's timer is still running"), findsOneWidget);
    await tester.tap(find.text('Start a timer'));
    await tester.pumpAndSettle();
    expect(find.text('How long'), findsNothing);
  });

  testDesktop('In a team, it says that it runs for all teams', (tester) async {
    await join(tester);
    await tell(
      tester,
      timer(),
      splits: {
        'room': {
          'teams': ['netcode'],
          'is_ending': false,
        },
      },
    );
    await tester.tap(find.byType(CallSign));
    await tester.pump();
    expect(
      find.textContaining('Mako started it for all teams.'),
      findsOneWidget,
    );
  });

  testDesktop('It is in the same group as the teams', (tester) async {
    await join(tester);
    await tapOn(tester, find.text('Activities'));
    expect(find.text('For the evening'), findsOneWidget);
    expect(find.text('Start a timer'), findsOneWidget);
    expect(find.text('Split into teams'), findsOneWidget);
  });

  testDesktop('Starting one remembers how long it was', (tester) async {
    await join(tester);
    await openWindow(tester);
    expect(find.text('Start a timer'), findsOneWidget);
    await tester.tap(find.textContaining('25').first);
    await tester.pumpAndSettle();
    await tester.tap(button('Start'));
    await tester.pumpAndSettle();
    expect(
      it.api.log.where((one) => one.startsWith('timer room')).single,
      contains('round_seconds: 1500'),
    );
    expect(find.text('How long'), findsNothing);
    expect(lastPlan(it.settings).round, const Duration(minutes: 25));
  });

  testDesktop('A timer over several days names the day that it ends on', (
    tester,
  ) async {
    await join(tester);
    await tell(tester, timer(minutes: 240, rounds: 20));
    await tester.tap(find.byType(CallSign));
    await tester.pump();
    final day = RegExp(r'ends on \w+, \w+ \d+ at \d+:\d+ [AP]M\.');
    expect(find.textContaining(day), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tell(tester, null);

    it.settings
      ..setChoice('timer.minutes', 240)
      ..setChoice('timer.rounds', 20);
    await openWindow(tester);
    expect(find.textContaining(day), findsOneWidget);
  });

  testDesktop('What went wrong stays in the window', (tester) async {
    await join(tester);
    await openWindow(tester);
    it.api.failure = const ApiException(
      ApiProblem.conflict,
      'A timer is running already.',
    );
    await tester.tap(button('Start'));
    await tester.pumpAndSettle();
    expect(find.text('A timer is running already.'), findsOneWidget);
  });

  testDesktop('The command line starts one at once', (tester) async {
    it
      ..watcher = FakeWatcher()
      ..settings.interface = commandLineInterface.id;
    await join(tester);
    await run(tester, '/timer 500');
    await run(tester, '/timer x');
    expect(it.api.log.where((one) => one.startsWith('timer')), isEmpty);
    await run(tester, '/timer 15');
    expect(
      it.api.log.where((one) => one.startsWith('timer room')).single,
      contains('round_seconds: 900'),
    );
  });

  testWidgets('A phone shows it in the call and beside other pages', (
    tester,
  ) async {
    await join(tester, size: phone);
    await tell(tester, timer());
    final list = find.text('netcode').hitTestable();
    if (list.evaluate().isNotEmpty) {
      await tester.tap(find.text('Staff room').hitTestable().first);
      await tester.pumpAndSettle();
    }
    // The page of the call has the sign, so the panel does not say it again.
    expect(find.byType(TimerSign).hitTestable(), findsOneWidget);
    expect(find.byType(TimerLine), findsNothing);
    await tester.tap(find.byType(CallSign));
    await tester.pumpAndSettle();
    expect(find.text('Stop the timer').hitTestable(), findsOneWidget);
    expect(find.text('Leave').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Stop the timer'));
    await tester.pumpAndSettle();
    expect(it.api.log, contains('stop timer room'));
    expect(find.text('Stop the timer'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TimerSign).hitTestable(), findsNothing);
    expect(find.byType(TimerLine).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testDesktop('A notice says it only when Null9 is not in front', (
    tester,
  ) async {
    await join(tester);
    await tell(tester, timer(minutes: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    for (var second = 0; second < 61; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(
      it.notices.visible.values.map((one) => one.title),
      contains('Time is up'),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testDesktop('The settings have the sound too, with the switch', (
    tester,
  ) async {
    await it.open(tester);
    await tapOn(tester, find.text('Settings'));
    await tapOn(tester, find.text('Voice and sound'));
    expect(
      find.descendant(
        of: find.byType(SoundSettings),
        matching: find.text('Play a sound when a timer ends'),
      ),
      findsOneWidget,
    );
  });
}

late DateTime _began;
