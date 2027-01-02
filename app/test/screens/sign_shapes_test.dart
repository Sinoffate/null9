import 'dart:typed_data';
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/files/marked_text.dart';
import 'package:null9/interfaces/interface_picker.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/closed_sign.dart';
import 'package:null9/screens/encryption_sign.dart';
import 'package:null9/screens/look_page.dart';
import 'package:null9/state/closed.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/sign_shapes.dart';

import '../fake_settings_store.dart';
import '../interfaces/scene_app.dart';
import '../permissions/open_app.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    Widget child, {
    bool hasSecond = true,
  }) => tester.pumpWidget(
    SignShapes(
      hasSecond: hasSecond,
      child: MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: Center(child: RepaintBoundary(child: child)),
        ),
      ),
    ),
  );

  /// What someone sees who can't tell colours apart: each sign in the same one.
  Future<Uint8List> inOneColour(
    WidgetTester tester, {
    required bool isMutedByModerator,
    bool hasSecond = true,
    bool isNarrow = false,
  }) async {
    await show(
      tester,
      SizedBox(
        width: 60,
        height: 30,
        child: Row(
          children: closedSigns(
            Closed.microphone,
            isMutedByModerator: isMutedByModerator,
            colour: Colors.white,
            moderatorColour: Colors.white,
            isNarrow: isNarrow,
          ),
        ),
      ),
      hasSecond: hasSecond,
    );
    final box = tester.renderObject<RenderRepaintBoundary>(
      find
          .ancestor(
            of: find.byType(ClosedSign),
            matching: find.byType(RepaintBoundary),
          )
          .first,
    );
    final bytes = await tester.runAsync(() async {
      final image = await box.toImage();
      final data = await image.toByteData(format: ImageByteFormat.rawRgba);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    return bytes!;
  }

  for (final isNarrow in [false, true]) {
    testWidgets('A mute by a moderator has a shape of its own'
        '${isNarrow ? ', also where there is little room' : ''}', (
      tester,
    ) async {
      final own = await inOneColour(
        tester,
        isMutedByModerator: false,
        isNarrow: isNarrow,
      );
      final theirs = await inOneColour(
        tester,
        isMutedByModerator: true,
        isNarrow: isNarrow,
      );
      expect(theirs, isNot(orderedEquals(own)));
    });
  }

  testWidgets('Without the switch, signs stay as they were', (tester) async {
    final own = await inOneColour(
      tester,
      isMutedByModerator: false,
      hasSecond: false,
    );
    final theirs = await inOneColour(
      tester,
      isMutedByModerator: true,
      hasSecond: false,
    );
    expect(theirs, orderedEquals(own));
  });

  testWidgets('The sign for the encryption has an icon for each state', (
    tester,
  ) async {
    final talking = personOf('ann', isMe: true);
    CallPerson silent(String id, {bool isMuted = false}) => CallPerson(
      id: '$id:1',
      name: id,
      isMe: false,
      isMuted: isMuted,
      isSilent: !isMuted,
      isEncrypted: false,
    );
    const code = '01234 56789 01234 56789 01234 56789';
    CallState inCall(
      List<CallPerson> people, {
      Set<String> overdue = const {},
    }) => CallState(
      phase: CallPhase.inCall,
      code: code,
      notPrivate: null,
      people: people,
      overdue: overdue,
    );
    final states = {
      'Reconnecting': const CallState(phase: CallPhase.reconnecting),
      'Test key': const CallState(
        phase: CallPhase.inCall,
        notPrivate: NotPrivate.typedKey,
      ),
      'Problem with your sound': inCall([talking], overdue: {talking.id}),
      'Waiting for sound': inCall([silent('tess')]),
      'Encrypted': inCall([talking]),
    };
    final icons = <IconData?>{};
    for (final MapEntry(key: words, value: state) in states.entries) {
      await show(
        tester,
        EncryptionSign(
          key: ValueKey(words),
          state: state,
          onTap: () {},
          isSmall: true,
        ),
      );
      expect(find.bySemanticsLabel(words), findsOne);
      icons.add(tester.widget<Icon>(find.byType(Icon)).icon);
    }
    expect(icons, hasLength(states.length));
  });

  for (final isTaken in [false, true]) {
    testWidgets(
      'A call button ${isTaken ? 'that a moderator took' : 'that '
                'only waits'} ${isTaken ? 'has a' : 'has no'} filled sign',
      (tester) async {
        await show(
          tester,
          CallButton((
            icon: Icons.videocam_outlined,
            text: 'Camera',
            command: 'camera',
            label: null,
            isOn: false,
            isLeave: false,
            isTaken: isTaken,
            onTap: null,
          )),
        );
        expect(find.byType(TakenIcon), isTaken ? findsOne : findsNothing);
        expect(find.byIcon(Icons.videocam_outlined), findsOne);
      },
    );
  }

  test('A search and a sign that hides text are marked in two ways', () {
    final spans = markedSpans(
      Palette.of(Look.standard),
      'abcdef',
      start: 0,
      end: 6,
      marks: const [(start: 0, end: 1)],
      found: const [
        (start: 2, end: 3, isCurrent: false),
        (start: 4, end: 5, isCurrent: true),
      ],
    );
    TextStyle? styleOf(String text) =>
        spans.singleWhere((span) => span.text == text).style;
    final looks = {
      for (final text in ['a', 'c', 'e'])
        (styleOf(text)?.decoration, styleOf(text)?.decorationStyle),
    };
    expect(looks, hasLength(3));
  });

  testWidgets('The chosen interface has a tick', (tester) async {
    final settings = Settings(FakeSettingsStore());
    await show(
      tester,
      SingleChildScrollView(child: InterfacePicker(settings: settings)),
    );
    expect(find.byIcon(Icons.check), findsOne);
  });

  for (final hasSecond in [true, false]) {
    testWidgets('The chosen theme has ${hasSecond ? 'a' : 'no'} tick', (
      tester,
    ) async {
      final settings = Settings(FakeSettingsStore());
      await show(tester, LookPage(settings: settings), hasSecond: hasSecond);
      final card = find.bySemanticsLabel('${settings.look.name}, theme');
      await findOnLook(tester, card);
      expect(
        find.descendant(of: card, matching: find.byIcon(Icons.check)),
        hasSecond ? findsOne : findsNothing,
      );
    });
  }

  for (final isFolded in [false, true]) {
    testDesktop('People out of sight with a warning have a sign, '
        '${isFolded ? 'folded' : 'open'}', (tester) async {
      final it = SceneApp('edge_bar')
        ..settings.isTestVersion = true
        ..settings.triesLater = true;
      if (isFolded) it.settings.setChoice('edge_bar.folded', true);
      await it.open(tester, size: const Size(1440, 760));
      final all = [for (var n = 0; n < 30; n++) 'p$n'];
      await it.joinWorkshop(tester, {for (final id in all) id: {}});
      final more = RegExp(r'^And \d+ more people');
      final sign = find.descendant(
        of: find.ancestor(
          of: find.bySemanticsLabel(more),
          matching: find.byType(TextButton),
        ),
        matching: find.byIcon(Icons.warning_amber_rounded),
      );
      // A folded bar shows nobody without a warning.
      expect(find.bySemanticsLabel(more), isFolded ? findsNothing : findsOne);
      expect(sign, findsNothing);
      it.connect(
        [for (final id in all) personOf(id, isEncrypted: false)],
        overdue: {for (final id in all) '$id:1'},
      );
      await tester.pumpAndSettle();
      expect(sign, findsOne);
      expect(tester.takeException(), isNull);
    });
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets('The strip of a phone has that sign too, with text at $scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final it = SceneApp('edge_bar')
        ..settings.isTestVersion = true
        ..settings.triesLater = true;
      await it.open(tester, size: phone);
      final all = [for (var n = 0; n < 30; n++) 'p$n'];
      await it.joinWorkshop(tester, {for (final id in all) id: {}});
      final sign = find.descendant(
        of: find.ancestor(
          of: find.bySemanticsLabel(RegExp(r'^And \d+ more people')),
          matching: find.byType(TextButton),
        ),
        matching: find.byIcon(Icons.warning_amber_rounded),
      );
      expect(sign, findsNothing);
      it.connect(
        [for (final id in all) personOf(id, isEncrypted: false)],
        overdue: {for (final id in all) '$id:1'},
      );
      await tester.pumpAndSettle();
      expect(sign, findsOne);
      expect(tester.takeException(), isNull);
    });
  }
}
