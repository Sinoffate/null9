import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/memories/memories.dart';
import 'package:null9/stats/stats_view.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/command_line.dart';
import 'package:null9/screens/timeline_view.dart';
import 'package:null9/times/moment.dart';

import '../permissions/open_app.dart';
import '../tabletop/table_parts.dart';
import '../voice_input/fake_watcher.dart';

final line = find.descendant(
  of: find.byType(CommandLine),
  matching: find.byType(EditableText),
);

String written(WidgetTester tester) =>
    tester.widget<EditableText>(line).controller.text;

Future<void> type(WidgetTester tester, String text) async {
  await tester.enterText(line, text);
  await tester.pump();
}

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Future<void> run(WidgetTester tester, String text) async {
  await type(tester, text);
  await press(tester, LogicalKeyboardKey.enter);
}

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp()
      ..watcher = FakeWatcher()
      ..settings.interface = commandLineInterface.id;
  });

  /// [others] are in the call too, by id.
  Future<void> join(
    WidgetTester tester, [
    List<String> others = const ['tess', 'mako'],
  ]) async {
    await run(tester, '/join staff');
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', ...others],
      'calls': {
        'room': {
          for (final id in ['ann', ...others]) id: <String, Object>{},
        },
      },
    });
    await tester.pumpAndSettle();
  }

  testDesktop('What is typed goes to the open channel', (tester) async {
    await it.open(tester);
    await run(tester, 'hello @mako');
    expect(it.api.posted.single.channelId, 'netcode');
    expect(it.api.posted.single.body, 'hello <@mako>');
    expect(written(tester), isEmpty);
    expect(find.text('Sent to netcode.'), findsOneWidget);
  });

  testDesktop('Dice are rolled in the open channel', (tester) async {
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api.nextRoll = rollOf('2d6+3', [5, 6], total: 14);
    await it.open(tester);
    await run(tester, '/roll 2d6+3 climbing');
    expect(it.api.log, contains('send roll 2d6+3 climbing'));
    expect(written(tester), isEmpty);
    expect(find.text('Rolled in netcode.'), findsOneWidget);
    it.api.failure = const ApiException(ApiProblem.refused, 'Too many dice.');
    await run(tester, '/roll 999d6');
    expect(find.text('Too many dice.'), findsOneWidget);
  });

  testDesktop('A command is never sent, also when there is none like it', (
    tester,
  ) async {
    await it.open(tester);
    await run(tester, '/etc/hosts is wrong');
    expect(it.api.posted, isEmpty);
    expect(find.textContaining('There is no command /etc/hosts'), findsOne);
    expect(written(tester), '/etc/hosts is wrong');
    await run(tester, ' /etc/hosts is wrong');
    expect(it.api.posted.single.body, '/etc/hosts is wrong');
  });

  testDesktop('/time adds a time to what was begun', (tester) async {
    await it.open(tester);
    await run(tester, '/time 18:00');
    expect(find.textContaining('There is no command /time'), findsOne);
    await tester.enterText(line, '');

    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    await tester.pumpAndSettle();
    await type(tester, 'at ');
    await run(tester, '/time 18:00');
    final time = writeMoment(nextAt('18:00', DateTime.now())!);
    expect(written(tester), 'at $time ');
    expect(it.api.posted, isEmpty);
    // Without a time of day, a window asks.
    await run(tester, '/time soon');
    expect(find.text('Add a time'), findsOne);
    await tapOn(tester, find.text('Cancel'));
    expect(written(tester), 'at $time ');
  });

  testDesktop('Each channel keeps what was begun there', (tester) async {
    await it.open(tester);
    await type(tester, 'half a thought');
    it.session.selectChannel('roadmap');
    await tester.pumpAndSettle();
    expect(written(tester), isEmpty);
    await run(tester, 'for roadmap');
    expect(it.api.posted.single.channelId, 'roadmap');
    await run(tester, '/open netcode');
    expect(it.session.channel!.id, 'netcode');
    expect(written(tester), 'half a thought');
    expect(find.text('This is netcode.'), findsOne);
  });

  testDesktop('What was begun comes back once a command is gone', (
    tester,
  ) async {
    await it.open(tester);
    await type(tester, 'half a thought');
    it.session.selectChannel('roadmap');
    await tester.pumpAndSettle();
    await type(tester, '/mu');
    it.session.selectChannel('netcode');
    await tester.pumpAndSettle();
    expect(written(tester), '/mu');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(written(tester), 'half a thought');
    // Emptied by hand, it stays empty.
    await type(tester, '');
    expect(written(tester), isEmpty);
    expect(it.session.timeline!.draft, isEmpty);
  });

  testDesktop('What was begun is still there in the normal view', (
    tester,
  ) async {
    await it.open(tester);
    await type(tester, 'half a thought');
    await tapOn(tester, button('Normal view'));
    expect(it.settings.interface, isNull);
    expect(find.byType(CommandLine), findsNothing);
    expect(find.text('half a thought'), findsOne);
    it.settings.interface = commandLineInterface.id;
    await tester.pumpAndSettle();
    expect(written(tester), 'half a thought');
  });

  testDesktop('/normal brings the normal view back', (tester) async {
    await it.open(tester);
    await run(tester, '/normal');
    expect(it.settings.interface, isNull);
    expect(tester.takeException(), isNull);
  });

  testDesktop('Joining leaves the text channel open', (tester) async {
    await it.open(tester);
    await join(tester);
    expect(it.session.callChannel!.id, 'room');
    expect(it.session.channel!.id, 'netcode');
    expect(find.byType(CallMeters), findsOne);
    expect(find.text('In Staff room'), findsOne);
  });

  testDesktop('Muting and unmuting by command do what they say, twice too', (
    tester,
  ) async {
    await it.open(tester);
    await join(tester);
    CallState state() => it.calls.state.value;
    await run(tester, '/mute');
    expect(state().isMuted, isTrue);
    expect(find.text('/unmute'), findsOne);
    // The other way round would open the microphone of someone who is not sure.
    await run(tester, '/mute');
    expect(state().isMuted, isTrue);
    expect(find.text('You are muted already.'), findsOne);
    await run(tester, '/unmute');
    expect(state().isMuted, isFalse);
    await run(tester, '/deafen');
    expect(state().isDeafened, isTrue);
    await run(tester, '/undeafen');
    expect(state().isDeafened, isFalse);
    await run(tester, '/leave');
    expect(it.session.callChannel, isNull);
  });

  testDesktop('Who a moderator muted stays so, and hears why', (tester) async {
    await it.open(tester);
    await join(tester);
    it.calls.state.value = const CallState(
      phase: CallPhase.inCall,
      isMuted: true,
      maySpeak: false,
    );
    await tester.pumpAndSettle();
    await run(tester, '/unmute');
    expect(it.calls.state.value.isMuted, isTrue);
    expect(find.textContaining('You may not speak here'), findsWidgets);
  });

  testDesktop('Switching interface changes nothing about the call', (
    tester,
  ) async {
    await it.open(tester);
    await join(tester);
    await run(tester, '/mute');
    final before = it.calls.state.value;
    for (final interface in [null, commandLineInterface.id]) {
      it.settings.interface = interface;
      await tester.pumpAndSettle();
      expect(it.calls.state.value, same(before));
      expect(it.calls.leaveCount, 0);
      expect(find.byType(CallBar), findsOne);
    }
  });

  testDesktop('Mute, deafen and leave stay on screen everywhere', (
    tester,
  ) async {
    await it.open(tester);
    await join(tester);
    for (final size in const [desktop, Size(800, 600)]) {
      tester.view.physicalSize = size;
      for (final where in ['/search', '/threads', '/streams', '/call', '/']) {
        where == '/' ? await type(tester, where) : await run(tester, where);
        for (final button in ['/mute', '/deafen', '/leave']) {
          final all = find.descendant(
            of: find.byType(CallBar),
            matching: find.text(button),
          );
          expect(all.hitTestable(), findsOne, reason: '$button in $where');
        }
      }
      await press(tester, LogicalKeyboardKey.escape);
    }
    expect(tester.takeException(), isNull);
  });

  for (final hasWall in [true, false]) {
    final what = hasWall ? 'open by command' : 'have no command without a wall';
    testDesktop('The memories $what', (tester) async {
      it.settings
        ..isTestVersion = true
        ..triesLater = true;
      it.api.serverList = [serverWith(hasWall: hasWall)];
      await it.open(tester);
      await run(tester, '/memories');
      expect(
        find.byType(MemoriesView),
        hasWall ? findsOneWidget : findsNothing,
      );
    });
  }

  for (final hasStats in [true, false]) {
    final what = hasStats ? 'open by command' : 'have no command without them';
    testDesktop('The stats $what', (tester) async {
      it.settings
        ..isTestVersion = true
        ..triesLater = true;
      it.api.serverList = [serverWith(hasWall: true, hasStats: hasStats)];
      await it.open(tester);
      await run(tester, '/stats');
      expect(find.byType(StatsView), hasStats ? findsOneWidget : findsNothing);
    });
  }

  testDesktop('Someone gets louder by command, and by a press on their bar', (
    tester,
  ) async {
    await it.open(tester);
    await join(tester);
    await run(tester, '/volume tess 150');
    expect(it.settings.choice<num>('volume.tess'), 1.5);
    expect(find.text('Tess is at 150% for you.'), findsOne);
    await tapOn(
      tester,
      find.descendant(of: find.byType(CallMeters), matching: find.text('Mako')),
    );
    expect(written(tester), '/volume Mako ');
    await type(tester, '/volume Mako 900');
    await press(tester, LogicalKeyboardKey.enter);
    expect(it.settings.choice<num>('volume.mako'), 2);
  });

  testDesktop('Tab completes, arrows choose and Escape empties', (
    tester,
  ) async {
    await it.open(tester);
    await type(tester, '/op');
    await press(tester, LogicalKeyboardKey.tab);
    expect(written(tester), '/open ');
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.enter);
    expect(it.session.channel!.name, 'roadmap');
    await type(tester, '/op');
    await press(tester, LogicalKeyboardKey.escape);
    expect(written(tester), isEmpty);
  });

  testDesktop('A second channel opens and closes by command', (tester) async {
    await it.open(tester, size: const Size(1700, 900));
    await run(tester, '/split roadmap');
    expect(find.byType(TimelineView), findsNWidgets(2));
    // It must not take the keyboard from the line.
    await run(tester, 'still here');
    expect(it.api.posted.single.channelId, 'netcode');
    await run(tester, '/close');
    expect(find.byType(TimelineView), findsOne);
    await run(tester, '/close');
    expect(find.text('There is no second channel.'), findsOne);
  });

  testDesktop('A message that was refused comes back into the line', (
    tester,
  ) async {
    await it.open(tester);
    it.api.failure = _refused;
    await run(tester, 'no way');
    await tapOn(tester, find.text('Change it'));
    expect(written(tester), 'no way');
  });

  testDesktop('Who may not write can still type commands', (tester) async {
    it.api.serverList = [
      serverWith(ownerId: 'mako', held: {'view_channel', 'connect'}),
    ];
    await it.open(tester);
    expect(find.textContaining('but not write in it'), findsOne);
    await run(tester, 'hello');
    expect(it.api.posted, isEmpty);
    expect(written(tester), 'hello');
    await run(tester, '/open roadmap');
    expect(it.session.channel!.id, 'roadmap');
  });

  testDesktop('Settings look as always, and lead back', (tester) async {
    await it.open(tester);
    await run(tester, '/settings');
    await tapOn(tester, find.text('Look'));
    expect(find.byType(CommandLine), findsNothing);
    await tapOn(tester, find.byTooltip('Close settings'));
    expect(find.byType(CommandLine), findsOne);
    await run(tester, '/settings');
    await tapOn(tester, find.text('Look'));
    await tapOn(tester, find.text('Back to Command line'));
    expect(find.byType(CommandLine), findsOne);
  });

  testDesktop('It fits with large text, in a small window too', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final size in const [desktop, Size(800, 700)]) {
      it = OpenApp()
        ..watcher = FakeWatcher()
        ..settings.interface = commandLineInterface.id;
      it.api.post('netcode', 'hello there', by: 'mako');
      await it.open(tester, size: size);
      await join(tester);
      await type(tester, '/');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$size');
    }
  });

  testWidgets('On a phone it has the list or a channel, and one line', (
    tester,
  ) async {
    await it.open(tester, size: phone);
    expect(find.byType(ChannelList), findsOne);
    // The keyboard stays closed until someone wants to write.
    expect(tester.testTextInput.isVisible, isFalse);
    await tapOn(tester, find.byTooltip('Commands'));
    await tapOn(tester, find.text('/open channel'));
    await tapOn(tester, find.text('/open roadmap'));
    expect(find.byType(ChannelList), findsNothing);
    expect(it.session.channel!.id, 'roadmap');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ChannelList), findsOne);

    // Beside the list nothing says which channel it would go to.
    final line = find.descendant(
      of: find.byType(CommandLine),
      matching: find.byType(EditableText),
    );
    await tester.enterText(line, 'hello from the list');
    await tapOn(tester, find.byTooltip('Send'));
    expect(find.byType(ChannelList), findsOne);
    expect(find.textContaining('Nothing was sent'), findsOne);
    expect(it.api.posted, isEmpty);
    await tapOn(tester, find.text('roadmap').first);
    expect(tester.widget<EditableText>(line).controller.text, isEmpty);

    // What was begun in a channel waits there.
    await tester.enterText(line, 'half a');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(line).controller.text, isEmpty);
    await tapOn(tester, find.text('roadmap').first);
    expect(tester.widget<EditableText>(line).controller.text, 'half a');
    expect(tester.takeException(), isNull);
  });
}

const _refused = ApiException(ApiProblem.refused, 'Not this one.');
