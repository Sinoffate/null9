import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/card_decoding.dart';
import 'package:null9/finding/find_box.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/screens/streams_page.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../fake_settings_store.dart';
import '../help/no_help.dart';

void main() {
  test('follows the setting, and hears only of changes to it', () {
    final settings = Settings(FakeSettingsStore());
    final heard = <bool>[];
    CardDecoding(heard.add).follow(settings);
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
    CardDecoding(heard.add).follow(settings);
    expect(heard, [false]);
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
              onSelected: (_, [_]) {},
              onClose: () {},
              finding: Finding(),
              help: noHelp,
              settings: Settings(FakeSettingsStore()),
              serverName: null,
              hasHotkeys: false,
              hasSoundboard: false,
              hasWhispers: false,
              hasGames: false,
              hasCardDecoding: has,
              hasTray: false,
              hasStart: false,
              hasDirect: false,
              hasStatuses: false,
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
