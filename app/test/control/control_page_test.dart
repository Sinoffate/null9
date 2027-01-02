import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/control/commands.dart';
import 'package:null9/control/programs.dart';
import 'package:null9/hotkeys/hotkeys.dart';

import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';
import 'fake_program_door.dart';

void main() {
  late OpenApp it;
  late FakeProgramDoor door;
  late Programs programs;
  setUp(() {
    it = OpenApp()
      ..settings.isTestVersion = true
      ..settings.triesLater = true;
    door = FakeProgramDoor();
    programs = it.programs = Programs(it.settings, door: door);
  });

  Future<void> openPage(WidgetTester tester) async {
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, settingsPage('Control pad'));
  }

  const warning = 'This does not protect you from a bad program';
  Finder switchOf(String title) => find.widgetWithText(SwitchListTile, title);

  testDesktop('the page is there only for who tries what comes later', (
    tester,
  ) async {
    it.settings.triesLater = false;
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    expect(settingsPage('Control pad'), findsNothing);
    it.settings.triesLater = true;
    await tester.pumpAndSettle();
    expect(settingsPage('Control pad'), findsOneWidget);
  });

  testDesktop('turning it on shows the warning before there is a program', (
    tester,
  ) async {
    await openPage(tester);
    expect(find.text(warning), findsNothing);
    expect(find.text('Add a program'), findsNothing);
    await tapOn(tester, switchOf('Programs on this computer'));
    expect(programs.isOn, isTrue);
    expect(find.text(warning), findsOneWidget);
    expect(door.openings, 0, reason: 'there is nobody to listen to');
  });

  testDesktop('a program is added with a key that shows once', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    programs.isOn = true;
    await openPage(tester);
    await tapOn(tester, find.text('Add a program'));
    expect(isEnabled(tester, 'Add it'), isFalse);
    await tester.enterText(field('What do you want to call it?'), 'Button box');
    await tester.pump();
    await tapOn(tester, find.text('Add it'));
    expect(find.text('The key of Button box'), findsOneWidget);
    await tapOn(tester, find.text('Copy'));
    expect(find.text(copied!), findsOneWidget);
    expect(await door.ask(copied!, 'state'), 'no-call');
    await tapOn(tester, find.text('Done'));
    expect(find.text(copied!), findsNothing);
    expect(find.text('Button box'), findsOneWidget);
    expect(find.text('It has done nothing yet'), findsOneWidget);
  });

  testDesktop('each program has its own switches', (tester) async {
    programs.isOn = true;
    final (program: box, key: _) = programs.add('Button box');
    programs.add('Evening script');
    await openPage(tester);
    await tapOn(tester, find.byTooltip('What Button box may do'));
    expect(
      {
        for (final permit in Permit.values)
          permit: tester.widget<SwitchListTile>(switchOf(permit.title)).value,
      },
      {
        Permit.close: true,
        Permit.join: true,
        Permit.sounds: false,
        Permit.unmute: false,
        Permit.joinOpen: false,
        Permit.cover: true,
        Permit.uncover: false,
      },
    );
    await tapOn(tester, switchOf('Unmute me'));
    await tapOn(tester, switchOf('Join a channel, muted'));
    expect(programs.all.first.permits, {
      Permit.close,
      Permit.unmute,
      Permit.cover,
    });
    expect(programs.all.last.permits, {
      Permit.close,
      Permit.join,
      Permit.cover,
    });

    final before = programs.all.first.keyHash;
    await tapOn(tester, find.text('Make a new key'));
    await tapOn(tester, find.text('Cancel'));
    expect(programs.all.first.keyHash, before);
    await tapOn(tester, find.text('Make a new key'));
    await tapOn(tester, find.widgetWithText(FilledButton, 'Make a new key'));
    expect(find.text('The key of Button box'), findsOneWidget);
    expect(programs.all.first.keyHash, isNot(before));
    expect(programs.all.first.id, box.id);
  });

  testDesktop('shows what a program did last, and why it was refused', (
    tester,
  ) async {
    programs.isOn = true;
    final (program: _, :key) = programs.add('Button box');
    await openPage(tester);
    unawaited(door.ask(key, 'mute'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(RegExp(r'^Refused today at .+: you are in no call$')),
      findsOneWidget,
    );
    await it.session.joinCall(it.session.server!.channels[1]);
    await tester.pumpAndSettle();
    unawaited(door.ask(key, 'mute'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(RegExp(r'^Muted you today at ')),
      findsOneWidget,
    );
    await tester.pump(const Duration(minutes: 1));
  });

  testDesktop('a program that sent too much can go on', (tester) async {
    programs.isOn = true;
    final (program: _, :key) = programs.add('Button box');
    await openPage(tester);
    for (var i = 0; i < 60; i++) {
      unawaited(door.ask(key, 'state'));
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('because it sent too much'), findsOneWidget);
    await tapOn(tester, find.text('Let it go on'));
    expect(find.textContaining('because it sent too much'), findsNothing);
    expect(await door.ask(key, 'state'), 'no-call');
  });

  testDesktop('taking one out works at once, and can be undone', (
    tester,
  ) async {
    programs.isOn = true;
    final (program: _, :key) = programs.add('Button box');
    programs.add('Evening script');
    await openPage(tester);
    await tapOn(tester, find.byTooltip('Take out Button box'));
    expect(await door.ask(key, 'state'), 'refused');
    expect(
      find.text("Button box can't control Null9 any more"),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Undo'));
    expect(await door.ask(key, 'state'), 'no-call');
    expect(programs.all.first.name, 'Button box');
  });

  testDesktop('the window with the commands has all of them', (tester) async {
    programs.isOn = true;
    await openPage(tester);
    await tapOn(tester, find.text('The commands'));
    for (final command in Command.values) {
      expect(
        find.textContaining(RegExp('^null9 ${command.word}( |\$)')),
        command == Command.sound ? findsNWidgets(2) : findsOneWidget,
        reason: command.word,
      );
    }
  });

  testDesktop('says when something else has the place', (tester) async {
    door.isFree = false;
    programs
      ..isOn = true
      ..add('Button box');
    await openPage(tester);
    expect(
      find.textContaining('Programs do not reach Null9 now.'),
      findsOneWidget,
    );
  });

  testDesktop('the page with the hotkeys leads to it', (tester) async {
    final hotkeys = it.hotkeys = Hotkeys(
      voice: it.voice,
      watchers: KeyWatchers(
        talk: FakeWatcher(),
        held: FakeHeldKeysWatcher(),
        hotkeys: FakeHotkeyWatcher(),
      ),
      save: (_) {},
    );
    addTearDown(hotkeys.dispose);
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, settingsPage('Hotkeys'));
    await tapOn(
      tester,
      find.text('Let a button box or a script press buttons'),
    );
    expect(switchOf('Programs on this computer'), findsOneWidget);
  });

  testWidgets('a phone has no such page', (tester) async {
    it.programs = null;
    programs.dispose();
    await it.open(tester, size: phone);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    expect(settingsPage('Look'), findsOneWidget);
    expect(settingsPage('Control pad'), findsNothing);
  });
}
