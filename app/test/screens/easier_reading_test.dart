import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/radio/radio_interface.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/message_body/message_body.dart';
import 'package:null9/recording/recording_parts.dart';
import 'package:null9/screens/encryption_sign.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/reading.dart';

import '../interfaces/fake_edge.dart';
import '../interfaces/scene_app.dart';
import '../permissions/open_app.dart';

/// Cuts nothing off with the widest text that a person can choose.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The letters in tests are far wider than any real ones.
  setUpAll(() async {
    await Reading.loadFont();
    for (final (family, file) in const [
      (Palette.textFont, 'AtkinsonHyperlegibleNext'),
      (Palette.codeFont, 'AtkinsonHyperlegibleMono'),
    ]) {
      final bytes = File('fonts/$file.ttf').readAsBytesSync();
      await (FontLoader(
        family,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
    await Future.wait([for (final font in SceneFont.values) font.load()]);
  });
  tearDown(() => SceneFont.standIn = null);

  SceneApp widest({bool isWholeApp = true}) {
    final it = SceneApp('');
    it.settings
      ..interface = null
      ..isTestVersion = true
      ..triesLater = true
      ..look = Look.standard.copyWith(textSize: TextSize.large)
      ..reading = Reading(
        space: TextSpace.widest,
        hasFont: true,
        isWholeApp: isWholeApp,
      );
    return it;
  }

  /// Every word of [finder] is there, inside the window and not under anything.
  void expectWhole(WidgetTester tester, Finder finder) {
    expect(finder.hitTestable(), findsWidgets);
    final text = find.descendant(
      of: finder.first,
      matching: find.byType(RichText),
      matchRoot: true,
    );
    final screen = Offset.zero & tester.view.physicalSize;
    for (final element in text.evaluate()) {
      final paragraph = element.renderObject! as RenderParagraph;
      expect(paragraph.didExceedMaxLines, isFalse);
      final words = paragraph.localToGlobal(Offset.zero) & paragraph.size;
      expect(screen.expandToInclude(words), screen);
    }
  }

  for (final (name, size) in const [
    ('a phone', phone),
    ('a small phone', Size(360, 640)),
    ('a desktop', Size(1024, 640)),
  ]) {
    group('On $name', () {
      void test(String about, Future<void> Function(WidgetTester) body) =>
          testWidgets(
            about,
            body,
            variant: TargetPlatformVariant.only(
              size.width < 600 ? TargetPlatform.android : TargetPlatform.linux,
            ),
          );

      test('the call keeps its controls and its sign', (tester) async {
        final it = widest();
        await it.open(tester, size: size);
        await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
        for (final label in ['Mute', 'Deafen', 'Leave']) {
          expectWhole(tester, find.text(label));
        }
        expectWhole(tester, find.byType(EncryptionSign));
        expect(find.text('Encrypted'), findsOne);
      });

      test('a warning about a call is whole', (tester) async {
        final it = widest();
        await it.open(tester, size: size);
        await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
        it.connect(
          [personOf('mako', isEncrypted: false), personOf('tess')],
          overdue: {'mako:1'},
        );
        await tester.pumpAndSettle();
        expectWhole(tester, find.text("Problem with mako's sound"));
        for (final label in ['Mute', 'Deafen', 'Leave']) {
          expectWhole(tester, find.text(label));
        }
      });

      test('the window about encryption is whole', (tester) async {
        final it = widest();
        await it.open(tester, size: size);
        await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
        await tapOn(tester, find.byType(EncryptionSign));
        expect(find.byType(Dialog), findsOne);
        final buttons = find.descendant(
          of: find.byType(Dialog),
          matching: find.bySubtype<ButtonStyleButton>(),
        );
        await tester.ensureVisible(buttons.last);
        await tester.pumpAndSettle();
        expectWhole(tester, buttons.last);
      });

      test('a recording leaves the controls in view, also with text at twice '
          'the size', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final it = widest();
        await it.open(tester, size: size);
        await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
        it.calls.showRecordings(const [
          RecordingSign(id: 't1', personId: 'tess:1'),
        ]);
        await tester.pumpAndSettle();
        void expectRecording() {
          expect(tester.takeException(), isNull);
          expect(
            find
                .descendant(
                  of: find.byType(RecordingPanel),
                  matching: find.byType(RichText),
                )
                .hitTestable(at: Alignment.topLeft),
            findsWidgets,
          );
          expect(find.byType(EncryptionSign).hitTestable(), findsOne);
        }

        expectRecording();
        for (final label in ['Mute', 'Deafen', 'Leave']) {
          expect(find.text(label).hitTestable(), findsOne);
        }
        if (size.width > 600) return;
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
        expectRecording();
        for (final label in ['Mute', RegExp('^Deafen'), 'Leave call']) {
          expect(find.bySemanticsLabel(label).hitTestable(), findsOne);
        }
      });
    });
  }

  for (final one in interfaces) {
    testDesktop('${one.name} keeps the call in view', (tester) async {
      if (one.isEdgeBar) FakeEdge();
      final it = widest()..settings.interface = one.id;
      await it.open(tester, size: const Size(1440, 900));
      await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
      expect(tester.takeException(), isNull);
      expect(find.byType(EncryptionSign).hitTestable(), findsOne);
    });
  }

  testDesktop('An interface without room for such text gives way to the normal '
      'view', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final it = widest()..settings.interface = radioInterface.id;
    await it.open(tester, size: radioInterface.leastSize);
    final words = find.textContaining('too small for ${radioInterface.name}');
    expect(words, findsOne);
    it.settings.reading = Reading.normal;
    await tester.pumpAndSettle();
    expect(words, findsNothing);
  });

  testWidgets('So does one on a phone', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final it = widest()..settings.interface = radioInterface.id;
    await it.open(tester, size: phone);
    final words = find.textContaining('no room in ${radioInterface.name}');
    expect(words, findsOne);
    it.settings.reading = Reading.normal;
    await tester.pumpAndSettle();
    expect(words, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testDesktop('messages have it in every interface, the rest only if chosen', (
    tester,
  ) async {
    final it = widest(isWholeApp: false);
    it.api.post('netcode', 'some words', by: 'mako');
    await it.open(tester);
    final element = tester.element(find.byType(MessageBody).first);
    expect(ReadingScope.messageStyle(element)!.fontFamily, Reading.font);
    expect(element.palette.font, Palette.textFont);
    expect(SceneFont.standIn, isNull);
    it.settings.reading = const Reading(hasFont: true, isWholeApp: true);
    await tester.pumpAndSettle();
    expect(
      tester.element(find.byType(MessageBody).first).palette.font,
      Reading.font,
    );
    expect(SceneFont.standIn, Reading.font);
    it.settings.reading = Reading.normal;
    await tester.pumpAndSettle();
    expect(SceneFont.standIn, isNull);
  });
}
