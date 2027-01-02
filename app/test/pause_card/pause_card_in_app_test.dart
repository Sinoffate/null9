import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/files/file_picker.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/pause_card/card_design.dart';
import 'package:null9/screens/command_line.dart';
import 'package:null9/screens/streams_page.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../fake_settings_store.dart';
import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

class _Picker implements FilePicker {
  @override
  Future<List<PickedFile>> pick() async => [
    (
      name: 'notes.txt',
      size: 3,
      read: (_) => Stream.value(Uint8List.fromList([1, 2, 3])),
    ),
  ];
}

void main() {
  late OpenApp it;
  late FakeHotkeyWatcher watcher;

  Future<void> open(WidgetTester tester, {bool triesLater = true}) async {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = triesLater;
    final hotkeys = it.hotkeys = Hotkeys(
      voice: it.voice,
      watchers: KeyWatchers(
        talk: FakeWatcher(),
        held: FakeHeldKeysWatcher(),
        hotkeys: watcher = FakeHotkeyWatcher(),
      ),
      save: (_) {},
      choices: const HotkeyChoices().having(
        HotkeyAction.cover,
        const Hotkey(HoldKey.f9),
      ),
    );
    addTearDown(hotkeys.dispose);
    await it.open(tester);
  }

  Future<void> share(WidgetTester tester, {bool isFromObs = false}) async {
    final room = it.session.server!.channels.firstWhere(
      (channel) => channel.id == 'room',
    );
    await it.session.joinCall(room);
    await tester.pumpAndSettle();
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      isStreaming: isFromObs,
      shares: const [
        CallShare(id: 'x', name: 'Ann', isMine: true, isEncrypted: true),
      ],
    );
    it.calls.watching.state.value = const WatchState(
      own: OwnShareState(channelId: 'room'),
    );
    await tester.pumpAndSettle();
  }

  final cover = find.text('Cover');
  final uncover = find.text('Show my screen again');

  /// The real clock has to run while the card is drawn.
  Future<void> tap(WidgetTester tester, Finder button) async {
    await tester.runAsync(() async {
      await tester.tap(button);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  testDesktop('covers a share, and says so only once viewers see the card', (
    tester,
  ) async {
    await open(tester);
    await share(tester);
    await tap(tester, cover);
    expect(it.calls.cards.last?.picture, isNotNull);
    expect(find.text('Covering your screen'), findsOneWidget);
    expect(find.textContaining('Viewers see the pause card'), findsNothing);
    it.calls.showCovering(Covering.shown);
    await tester.pumpAndSettle();
    expect(find.textContaining('Viewers see the pause card'), findsOneWidget);
    await tap(tester, uncover);
    expect(it.calls.cards.last, isNull);
    expect(cover, findsOneWidget);
  });

  testDesktop('says what viewers see where the card can not go', (
    tester,
  ) async {
    await open(tester);
    await share(tester);
    await tap(tester, cover);
    it.calls.showCovering(Covering.stopped);
    await tester.pumpAndSettle();
    expect(find.textContaining('Viewers see "Paused"'), findsOneWidget);
  });

  testDesktop('is not there for OBS, or before it is released', (tester) async {
    await open(tester);
    await share(tester, isFromObs: true);
    expect(find.text('You stream from OBS'), findsOneWidget);
    expect(cover, findsNothing);
  });

  testDesktop('is not there for who does not try it', (tester) async {
    await open(tester, triesLater: false);
    await share(tester);
    expect(find.text('You share your screen'), findsOneWidget);
    expect(cover, findsNothing);
    watcher.press('cover');
    await tester.pumpAndSettle();
    expect(it.calls.cards, isEmpty);
  });

  testDesktop('covers a stream, and its key works without a call', (
    tester,
  ) async {
    await open(tester);
    it.calls.streaming.state.value = const StreamState(
      phase: StreamPhase.live,
      channelId: 'room',
      isEncrypted: true,
    );
    await tester.pumpAndSettle();
    expect(cover, findsOneWidget);
    Future<void> press() => tester.runAsync(() async {
      watcher.press('cover');
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await press();
    await tester.pumpAndSettle();
    expect(it.calls.streaming.cards.last?.picture, isNotNull);
    expect(uncover, findsOneWidget);
    await press();
    await tester.pumpAndSettle();
    expect(it.calls.streaming.cards.last, isNull);
  });

  group('The page', () {
    Future<Settings> show(WidgetTester tester) async {
      final settings = Settings(FakeSettingsStore())
        ..isTestVersion = true
        ..triesLater = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.of(Look.standard).theme,
          home: Scaffold(
            body: StreamsPage(
              settings: settings,
              hasPauseCard: true,
              picker: _Picker(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return settings;
    }

    testDesktop('changes the words and the sound', (tester) async {
      final settings = await show(tester);
      await tester.enterText(find.byType(TextField), 'Lunch');
      await tester.pumpAndSettle();
      expect(CardDesign.of(settings).words, 'Lunch');
      await tester.tap(find.text('Viewers still hear your computer'));
      await tester.pumpAndSettle();
      expect(CardDesign.keepsSound(settings), isTrue);
    });

    testDesktop('says what is wrong with a picture', (tester) async {
      final settings = await show(tester);
      await tester.tap(find.text('Pick a picture'));
      await tester.pumpAndSettle();
      expect(find.textContaining('can not use that file'), findsOneWidget);
      expect(settings.cardPicture, isNull);
    });
  });

  testDesktop('The command line covers what is shared, and shows it again', (
    tester,
  ) async {
    await open(tester);
    it.settings.interface = commandLineInterface.id;
    await tester.pumpAndSettle();
    Future<void> run(String text) async {
      await tester.enterText(
        find.descendant(
          of: find.byType(CommandLine),
          matching: find.byType(TextField),
        ),
        text,
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    await run('/cover');
    expect(find.textContaining('There is no command /cover'), findsOne);
    await share(tester);
    await run('/cover');
    expect(it.calls.cards.last, isNotNull);
    it.calls.showCovering(Covering.shown);
    await tester.pumpAndSettle();
    await run('/uncover');
    expect(it.calls.cards.last, isNull);
  });
}
