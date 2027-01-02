import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/card_decoding.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/screens/streams_page.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../fake_settings_store.dart';

void main() {
  test('follows the setting, and hears only of changes to it', () {
    final settings = Settings(FakeSettingsStore());
    final heard = <bool>[];
    CardDecoding(heard.add, () async => false).follow(settings);
    expect(heard, [true]);
    settings.sharesTyping = false;
    expect(heard, [true]);
    CardDecoding.want(settings, false);
    CardDecoding.want(settings, true);
    expect(heard, [true, false, true]);
  });

  test('stays off from the start for someone who turned it off', () {
    final settings = Settings(FakeSettingsStore());
    CardDecoding.want(settings, false);
    final heard = <bool>[];
    CardDecoding(heard.add, () async => false).follow(settings);
    expect(heard, [false]);
  });

  group('H.265', () {
    tearDown(() => ShareFormat.h265Played.value = false);

    Settings trying() => Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;

    test('is only for those who try what comes after 0.5.0', () async {
      final settings = Settings(FakeSettingsStore())..isTestVersion = true;
      final heard = <bool>[];
      var looks = 0;
      CardDecoding(heard.add, () async {
        looks++;
        return true;
      }).follow(settings);
      await pumpEventQueue();
      expect(looks, 0);
      expect(ShareFormat.h265Played.value, isFalse);
      settings.triesLater = true;
      await pumpEventQueue();
      expect(ShareFormat.h265Played.value, isTrue);
      settings.triesLater = false;
      expect(ShareFormat.h265Played.value, isFalse);
      // H.264 stays on the card all the time.
      expect(heard, [true]);
    });

    test(
      'is played only where the card does it, and the switch is on',
      () async {
        final settings = trying();
        var looks = 0;
        CardDecoding((_) {}, () async => ++looks == 1).follow(settings);
        expect(ShareFormat.playedHere, isNot(contains(ShareFormat.h265)));
        await pumpEventQueue();
        expect(ShareFormat.playedHere, contains(ShareFormat.h265));
        CardDecoding.want(settings, false);
        expect(ShareFormat.playedHere, isNot(contains(ShareFormat.h265)));
        CardDecoding.want(settings, true);
        await pumpEventQueue();
        expect(ShareFormat.playedHere, contains(ShareFormat.h265));
        expect(looks, 1);
      },
    );

    test('is not played when the answer comes after the switch', () async {
      final settings = trying();
      final answer = Completer<bool>();
      CardDecoding((_) {}, () => answer.future).follow(settings);
      CardDecoding.want(settings, false);
      answer.complete(true);
      await pumpEventQueue();
      expect(ShareFormat.h265Played.value, isFalse);
    });

    test(
      'is not looked for while the switch is off, or when it fails',
      () async {
        final settings = trying();
        CardDecoding.want(settings, false);
        var looks = 0;
        CardDecoding((_) {}, () async {
          looks++;
          throw StateError('no such function');
        }).follow(settings);
        await pumpEventQueue();
        expect(looks, 0);
        CardDecoding.want(settings, true);
        await pumpEventQueue();
        expect(looks, 1);
        expect(ShareFormat.h265Played.value, isFalse);
      },
    );
  });

  test('is only for Windows for now', () {
    expect(CardDecoding.here, isNull);
  }, testOn: '!windows');

  testWidgets('the page has the switch', (tester) async {
    final settings = Settings(FakeSettingsStore());
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(body: StreamsPage(settings: settings)),
      ),
    );
    await tester.tap(find.text('Decode streams on the graphics card'));
    await tester.pumpAndSettle();
    expect(CardDecoding.isWanted(settings), isFalse);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
  });

  testWidgets('the settings list the page only where it does something', (
    tester,
  ) async {
    for (final has in [true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.of(Look.standard).theme,
          home: Scaffold(
            body: SettingsList(
              onSelected: (_) {},
              hasHotkeys: false,
              hasSoundboard: false,
              hasWhispers: false,
              hasGames: false,
              hasCardDecoding: has,
              hasTray: false,
              hasStart: false,
              hasDirect: false,
              hasStatuses: false,
              hasLooks: false,
              hasControl: false,
              hasShortCommands: false,
            ),
          ),
        ),
      );
      expect(find.text('Streams'), has ? findsOneWidget : findsNothing);
    }
  });
}
