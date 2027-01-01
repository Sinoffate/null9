import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/page_look.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/message_body/message_body.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/reading.dart';
import 'package:null9/theme/theme_file.dart';

import '../fake_settings_store.dart';

const _all = Reading(space: TextSpace.widest, hasFont: true, isWholeApp: true);
const _messages = Reading(space: TextSpace.widest, hasFont: true);

/// How [text] is really drawn. What the part with these words does not say itself comes from
/// around it.
TextStyle _drawn(WidgetTester tester, String text) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(
      of: find.textContaining(text, findRichText: true).first,
      matching: find.byType(RichText),
      matchRoot: true,
    ),
  );
  TextStyle? found;
  void look(InlineSpan span, TextStyle around) {
    final style = around.merge(span.style);
    if (span is! TextSpan) return;
    if (span.text?.contains(text) ?? false) found ??= style;
    for (final child in span.children ?? const <InlineSpan>[]) {
      look(child, style);
    }
  }

  look(paragraph.text, const TextStyle());
  final size = found!.fontSize!;
  // The space does not grow with large text by itself.
  final scaled = paragraph.textScaler.scale(size);
  return found!.copyWith(
    letterSpacing: (found!.letterSpacing ?? 0) / scaled,
    wordSpacing: (found!.wordSpacing ?? 0) / scaled,
  );
}

Widget _page(
  Reading reading, {
  double scale = 1,
  Look look = Look.standard,
  Widget? child,
}) => MaterialApp(
  theme: Palette.of(look).withFont(reading.appFont).theme,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: ReadingScope(reading: reading, child: child!),
  ),
  home: Scaffold(
    body: Column(
      children: [
        MessageBody(
          text: 'Plain words, **strong ones** and `some_code()`',
          mentionName: (id) => id,
        ),
        const Text('Label', style: TextStyle(fontSize: 14, height: 1.1)),
        FilledButton(onPressed: () {}, child: const Text('Press')),
        ?child,
      ],
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Settings settings({bool isTest = true}) =>
      Settings(FakeSettingsStore())..isTestVersion = isTest;

  group('The choice', () {
    test('is off at first, and only for messages', () {
      final it = settings()..triesLater = true;
      expect(it.reading, Reading.normal);
      expect(it.reading.isWholeApp, isFalse);
    });

    test('is kept, and can be taken back', () async {
      final store = FakeSettingsStore();
      final before = Settings(store)
        ..isTestVersion = true
        ..triesLater = true
        ..reading = _all;
      await pumpEventQueue();
      final after = Settings(store)..isTestVersion = true;
      await after.load();
      expect(after.reading, _all);
      before.reading = Reading.normal;
      expect(before.choicesWith('reading.'), isEmpty);
    });

    test('does nothing without the switch for what comes later', () {
      expect((settings()..reading = _all).reading, Reading.normal);
      final stable = settings(isTest: false)
        ..triesLater = true
        ..reading = _all;
      expect(stable.reading, Reading.normal);
    });

    test('ignores a step that this version does not have', () {
      final it = settings()
        ..triesLater = true
        ..setChoice('reading.space', 'enormous');
      expect(it.reading, Reading.normal);
    });

    test('is not changed by a theme, a theme file or an interface', () {
      final it = settings()
        ..triesLater = true
        ..reading = _all;
      for (final theme in Look.readyMade) {
        it.look = theme;
        expect(it.reading, _all);
      }
      it.look = it.keepTheme(
        themeFromJson(jsonDecode(jsonEncode(themeToJson(Look.light)))),
      );
      expect(it.reading, _all);
      for (final one in interfaces) {
        it.interface = one.id;
        expect(it.reading, _all);
      }
    });

    test('is not in a theme that someone shares', () {
      final it = settings()
        ..triesLater = true
        ..look = Look.light;
      final before = jsonEncode(themeToJson(it.look));
      it.reading = _all;
      expect(jsonEncode(themeToJson(it.look)), before);
    });
  });

  group('Messages', () {
    for (final scale in [1.0, 1.1875, 2.0]) {
      testWidgets('get the widest space at $scale times the size', (
        tester,
      ) async {
        await tester.pumpWidget(_page(_messages, scale: scale));
        for (final words in ['Plain', 'strong']) {
          final style = _drawn(tester, words);
          expect(style.letterSpacing, moreOrLessEquals(0.12));
          expect(style.wordSpacing, moreOrLessEquals(0.16));
          expect(style.height, greaterThanOrEqualTo(1.5));
          expect(style.fontFamily, Reading.font);
        }
      });
    }

    testWidgets('leave the rest of the app as it is', (tester) async {
      await tester.pumpWidget(_page(Reading.normal));
      final label = _drawn(tester, 'Label');
      final button = _drawn(tester, 'Press');
      final plain = _drawn(tester, 'Plain');
      await tester.pumpWidget(_page(_messages));
      expect(_drawn(tester, 'Label'), label);
      expect(_drawn(tester, 'Press'), button);
      expect(_drawn(tester, 'Plain'), isNot(plain));
    });

    testWidgets('keep the font of code', (tester) async {
      for (final reading in [_messages, _all]) {
        await tester.pumpWidget(_page(reading));
        expect(_drawn(tester, 'some_code').fontFamily, Palette.codeFont);
      }
    });

    testWidgets('keep the letters of code in columns', (tester) async {
      for (final reading in [_messages, _all]) {
        await tester.pumpWidget(_page(reading));
        final code = _drawn(tester, 'some_code');
        expect((code.letterSpacing, code.wordSpacing), (0, 0));
        expect(code.height, 1.5);
        expect(_drawn(tester, 'Plain').letterSpacing, moreOrLessEquals(0.12));
      }
    });

    test('have the space that is drawn', () {
      expect(
        [for (final one in TextSpace.values) (one.letters, one.words)],
        [(0, 0), (0.04, 0.05), (0.08, 0.11), (0.12, 0.16)],
      );
    });

    test('get more space with each step', () {
      for (var n = 1; n < TextSpace.values.length; n++) {
        final TextSpace(:letters, :words) = TextSpace.values[n];
        expect(letters, greaterThan(TextSpace.values[n - 1].letters));
        expect(words, greaterThan(TextSpace.values[n - 1].words));
      }
    });
  });

  group('The whole app', () {
    testWidgets('gets the space and the font', (tester) async {
      await tester.pumpWidget(_page(_all, scale: 1.1875));
      for (final words in ['Label', 'Press']) {
        final style = _drawn(tester, words);
        expect(style.letterSpacing, greaterThanOrEqualTo(0.12 - 1e-9));
        expect(style.wordSpacing, greaterThanOrEqualTo(0.16 - 1e-9));
        expect(style.height, 1.5);
        expect(style.fontFamily, Reading.font);
      }
    });

    testWidgets('gets higher lines with each step', (tester) async {
      for (final (space, lines) in const [
        (TextSpace.wide, 1.4),
        (TextSpace.wider, 1.45),
        (TextSpace.widest, 1.5),
      ]) {
        await tester.pumpWidget(_page(Reading(space: space, isWholeApp: true)));
        expect(_drawn(tester, 'Label').height, lines);
        expect(_drawn(tester, 'Plain').height, 1.5);
      }
    });

    testWidgets('makes the list of channels wider at the widest step only', (
      tester,
    ) async {
      final palette = Palette.of(Look.standard);
      for (final (reading, width) in [
        (Reading.normal, palette.listWidth),
        (_messages, palette.listWidth),
        (
          const Reading(space: TextSpace.wider, isWholeApp: true),
          palette.listWidth,
        ),
        (_all, 320.0),
      ]) {
        await tester.pumpWidget(
          _page(
            reading,
            child: Builder(
              builder: (context) => SizedBox(
                key: const ValueKey('list'),
                width: ReadingScope.listWidth(context),
              ),
            ),
          ),
        );
        expect(tester.getSize(find.byKey(const ValueKey('list'))).width, width);
      }
    });

    testWidgets('can be put back for a part of it', (tester) async {
      await tester.pumpWidget(
        _page(
          _all,
          child: const ReadingScope(
            reading: Reading.normal,
            child: Text('Usual', style: TextStyle(height: 1.2)),
          ),
        ),
      );
      expect(_drawn(tester, 'Usual').letterSpacing, 0);
      expect(_drawn(tester, 'Usual').height, 1.2);
    });

    test('replaces the letters of every interface, and gives them back', () {
      final it = settings();
      addTearDown(() => SceneFont.standIn = null);
      for (final one in interfaces) {
        it.interface = one.id;
        final palette = appPalette(it).withFont(Reading.font);
        final TextTheme(:bodyMedium, :titleLarge) = palette.theme.textTheme;
        expect(bodyMedium!.fontFamily, Reading.font, reason: one.name);
        expect(titleLarge!.fontFamily, Reading.font, reason: one.name);
        expect(palette.withFont(null), same(appPalette(it)));
      }
      SceneFont.standIn = Reading.font;
      for (final font in SceneFont.values) {
        expect(font.family, Reading.font);
      }
    });
  });

  test('The font is the one that its author made', () async {
    // Its licence reserves the name for unchanged files.
    for (final (file, hash) in const [
      (
        'OpenDyslexic-Regular.otf',
        '32f5840fb2bf844bdabafe372591ddfb9286e98117f5b21950aaf54ea856919a',
      ),
      (
        'OpenDyslexic-Bold.otf',
        '5d690ea4c87ccb0d5d5d81487826a395e9b20a6c1d606f1f262c060d2bef4f03',
      ),
    ]) {
      final bytes = await rootBundle.load('fonts/$file');
      expect(sha256.convert(bytes.buffer.asUint8List()).toString(), hash);
    }
  });
}
