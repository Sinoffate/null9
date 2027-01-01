import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/screens/easier_reading.dart';
import 'package:null9/screens/look_page.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/reading.dart';

import '../permissions/open_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(Reading.loadFont);

  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
  });

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tester.scrollUntilVisible(
      settingsPage('Look'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(SettingsList),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tapOn(tester, settingsPage('Look'));
    expect(find.byType(LookPage), findsOneWidget);
  }

  final section = find.byType(EasierReading);

  testDesktop('is not there without the switch for what comes later', (
    tester,
  ) async {
    it.settings.triesLater = false;
    await open(tester);
    expect(section, findsNothing);
  });

  testDesktop('comes first, and starts with everything as usual', (
    tester,
  ) async {
    await open(tester);
    // The rest is below it, out of sight.
    expect(section, findsOneWidget);
    expect(find.text('Interface'), findsNothing);
    expect(button('Back to normal'), findsNothing);
    expect(
      tester.widget<RadioGroup<bool>>(find.byType(RadioGroup<bool>)).groupValue,
      isFalse,
    );
    await tester.scrollUntilVisible(
      find.text('Interface'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(LookPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
  });

  testDesktop('changes at once, also what the preview shows', (tester) async {
    await open(tester);
    TextStyle preview() => tester
        .renderObject<RenderParagraph>(
          find.descendant(
            of: find.textContaining('No gap beats', findRichText: true).first,
            matching: find.byType(RichText),
            matchRoot: true,
          ),
        )
        .text
        .style!;
    final before = preview();
    await tapOn(tester, find.text('Widest'));
    await tapOn(tester, find.text('OpenDyslexic'));
    expect(
      it.settings.reading,
      const Reading(space: TextSpace.widest, hasFont: true),
    );
    expect(preview(), isNot(before));
    await tapOn(tester, find.text('The whole app'));
    expect(it.settings.reading.isWholeApp, isTrue);
    await tapOn(tester, find.text('Atkinson Hyperlegible'));
    expect(it.settings.reading.hasFont, isFalse);
    await tapOn(tester, button('Back to normal'));
    expect(it.settings.reading, Reading.normal);
    expect(button('Back to normal'), findsNothing);
    expect(preview(), before);
  });

  testDesktop('is easy to see', (tester) async {
    it.settings.reading = const Reading(hasFont: true);
    final handle = tester.ensureSemantics();
    await open(tester);
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    handle.dispose();
  });

  testDesktop('stays when the theme changes', (tester) async {
    const chosen = Reading(space: TextSpace.wide);
    it.settings.reading = chosen;
    await open(tester);
    await findOnLook(tester, find.text('Ember'));
    await tapOn(tester, find.text('Ember'));
    expect(it.settings.look.name, 'Ember');
    expect(it.settings.reading, chosen);
  });

  for (final (name, size, platform, scale) in const [
    ('a phone', Size(360, 740), TargetPlatform.android, 1.0),
    ('a phone with large text', Size(360, 740), TargetPlatform.android, 1.5),
    ('a desktop', Size(1280, 720), TargetPlatform.linux, 1.0),
  ]) {
    testWidgets('is whole on $name, with all of it chosen', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final handle = tester.ensureSemantics();
      it.settings
        ..look = Look.standard.copyWith(textSize: TextSize.large)
        ..reading = const Reading(
          space: TextSpace.widest,
          hasFont: true,
          isWholeApp: true,
        );
      await open(tester, size: size);
      expect(tester.takeException(), isNull);
      for (final word in [
        'Normal',
        'Wide',
        'Wider',
        'Widest',
        'OpenDyslexic',
        'Atkinson Hyperlegible',
        'Messages only',
        'The whole app',
        'Back to normal',
      ]) {
        final text = find.descendant(of: section, matching: find.text(word));
        await tester.ensureVisible(text);
        await tester.pumpAndSettle();
        expect(text.hitTestable(), findsOneWidget, reason: word);
        final words = tester.renderObject<RenderParagraph>(
          find.descendant(of: text, matching: find.byType(RichText)),
        );
        expect(words.didExceedMaxLines, isFalse, reason: word);
        // No word is broken in two.
        expect(
          words.getMinIntrinsicWidth(double.infinity),
          lessThanOrEqualTo(words.size.width + 0.01),
          reason: word,
        );
      }
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    }, variant: TargetPlatformVariant.only(platform));
  }
}
