import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/message_body/message_controller.dart';
import 'package:null9/message_body/spoiler_covers.dart';
import 'package:null9/message_body/spoilers.dart';
import 'package:null9/screens/pins_view.dart';
import 'package:null9/times/moment.dart';

import '../permissions/open_app.dart';

Finder _says(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is Tooltip && widget.message == tooltip,
);
final _covered = _says('Spoiler. Press to show');
final _shown = _says('Press to cover it again');

void main() {
  late OpenApp opened;
  setUp(() => opened = OpenApp()..settings.isTestVersion = true);

  Future<void> open(WidgetTester tester, {bool tries = true}) async {
    await opened.open(tester);
    opened.settings.triesLater = tries;
    await tester.pumpAndSettle();
  }

  final cover = find.byType(SpoilerCover);
  final box = find.byType(EditableText);
  TextEditingController controller(WidgetTester tester) =>
      tester.widget<EditableText>(box).controller;

  testDesktop('covers only with the switch', (tester) async {
    opened.api.post('netcode', 'It is ||the ghost||', by: 'tess');
    await open(tester, tries: false);
    expect(cover, findsNothing);
    expect(find.textContaining('||the ghost||'), findsOneWidget);
    opened.settings.triesLater = true;
    await tester.pumpAndSettle();
    expect(cover, findsOneWidget);
  });

  testDesktop('leaving the channel covers it again', (tester) async {
    opened.api.post('netcode', 'It is ||the ghost||', by: 'tess');
    await open(tester);
    await tester.tap(cover);
    await tester.pumpAndSettle();
    expect(_shown, findsOneWidget);
    // A new message does not.
    opened.api.post('netcode', 'What?', by: 'tess');
    await tester.pumpAndSettle();
    expect(_shown, findsOneWidget);

    await tapOn(tester, find.text('roadmap'));
    await tapOn(tester, find.text('netcode').first);
    expect(_covered, findsOneWidget);
  });

  testDesktop('the search covers it too', (tester) async {
    opened.api.post('netcode', 'It is ||the ghost||', by: 'tess');
    await open(tester);
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, 'ghost');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(cover, findsWidgets);
    expect(_shown, findsNothing);
  });

  testDesktop('the menu tells no hidden time', (tester) async {
    final moment = writeMoment(DateTime.utc(2019, 3, 3, 20));
    opened.api.post('netcode', '||$moment||', by: 'tess');
    await open(tester);
    await tester.tap(find.byTooltip('Message options'));
    await tester.pumpAndSettle();
    expect(find.text('Copy text'), findsOneWidget);
    expect(find.text('Copy the time'), findsNothing);
  });

  testDesktop('the plus menu hides what is selected', (tester) async {
    await open(tester);
    Future<void> hide() async {
      await tester.tap(find.byTooltip('Add something'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hide as a spoiler'));
      await tester.pumpAndSettle();
    }

    await tester.tap(box);
    await tester.enterText(box, 'I think it is the ghost');
    controller(tester).selection = const TextSelection(
      baseOffset: 14,
      extentOffset: 23,
    );
    await tester.pumpAndSettle();
    await hide();
    expect(controller(tester).text, 'I think it is ||the ghost||');

    await tester.enterText(box, 'So ');
    await tester.pumpAndSettle();
    await hide();
    expect(controller(tester).text, 'So ||||');
    expect(controller(tester).selection.baseOffset, 5);
  });

  testDesktop('it stays readable in the box, on another color', (tester) async {
    await open(tester);
    await tester.tap(box);
    await tester.enterText(box, 'So ||he|| did');
    await tester.pumpAndSettle();
    final context = tester.element(box);
    final backs = <String, Color?>{};
    controller(tester)
        .buildTextSpan(context: context, withComposing: false)
        .visitChildren((span) {
          if (span case TextSpan(:final text?, :final style)) {
            backs[text] = style?.backgroundColor;
          }
          return true;
        });
    expect(backs.keys.join(), 'So ||he|| did');
    expect(backs['||he||'], isNotNull);
    expect(backs['So '], isNull);
  });

  testDesktop('a picture goes out as a spoiler', (tester) async {
    await open(tester);
    final bytes = File('test/files/pictures/notes.png').readAsBytesSync();
    final picture = OutgoingFile(
      name: 'notes.png',
      size: bytes.length,
      open: () => Stream.value(bytes),
      shape: (width: 48, height: 32),
    );
    opened.session.timelineOf(opened.session.channel!).draftFiles.value = [
      picture,
    ];
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final PictureShape? sent = opened.api.posted.last.files.single.spoiler;
    expect(sent, (width: 48, height: 32));
    expect(find.text('Show the picture'), findsOneWidget);
  });

  testDesktop('an older server takes no hidden picture', (tester) async {
    opened.api.serverList = [serverWith(hasSpoilers: false)];
    await open(tester);
    opened.session.timelineOf(opened.session.channel!).draftFiles.value = [
      OutgoingFile(
        name: 'notes.png',
        size: 9,
        open: () => const Stream.empty(),
        shape: (width: 48, height: 32),
      ),
    ];
    await tester.pumpAndSettle();
    expect(find.textContaining('notes.png, '), findsOneWidget);
    expect(find.text('Hide as a spoiler'), findsNothing);
  });

  testDesktop('code that someone selects is hidden on lines of its own', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(box);
    const code = '```\nx || y\n\nz\n```';
    for (final (text, hidden) in [
      (code, '||\n$code\n||'),
      ('See\n$code', '||See\n$code\n||'),
    ]) {
      final writing = controller(tester);
      writing.value = TextEditingValue(
        text: text,
        selection: TextSelection(baseOffset: 0, extentOffset: text.length),
      );
      (writing as MessageController).hide();
      expect(writing.text, hidden);
      expect(withoutSpoilers(hidden), '[Spoiler]');
    }
  });

  testDesktop('a pin tells neither hidden words nor a hidden picture', (
    tester,
  ) async {
    opened.api.serverList = [serverWith(hasPins: true)];
    opened.settings.triesNext = true;
    final pinned = opened.api.post(
      'netcode',
      'It is ||the ghost||',
      by: 'tess',
      files: [
        const SharedFile(
          id: 'f1',
          name: 'the-ghost.png',
          size: 900,
          spoiler: (width: 48, height: 32),
        ),
      ],
    );
    opened.api.setPinned(pinned.id, 'tess', isPinned: true);
    await open(tester);
    await tapOn(tester, find.byTooltip('Kept here'));
    final inPins = find.byType(PinsView);
    expect(find.descendant(of: inPins, matching: cover), findsOneWidget);
    expect(
      find.descendant(of: inPins, matching: find.text('[Spoiler]')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: inPins, matching: find.text('the-ghost.png')),
      findsNothing,
    );
  });
}
