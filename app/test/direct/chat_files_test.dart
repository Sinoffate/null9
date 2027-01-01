import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/screens/timeline_view.dart';

import 'chat_view_test.dart' show openChat;
import 'direct_app.dart';

DirectMessage _with(
  int number,
  String file, {
  String by = 'tess',
  String body = '',
}) => DirectMessage(
  number,
  DateTime(DateTime.now().year, 12, 3, 18, number % 60),
  id: 'm$number',
  authorId: by,
  body: body,
  files: [SharedFile(id: 'f$number', name: file, size: 2000)],
);

DirectMessage _text(int number) => DirectMessage(
  number,
  DateTime(DateTime.now().year, 12, 4, 18),
  id: 'm$number',
  authorId: 'tess',
  body: 'Line $number',
);

Future<void> _openFiles(WidgetTester tester) async {
  await tapOn(tester, find.byTooltip('Details'));
  await tapOn(tester, find.text('Files'));
}

void main() {
  for (final size in [desktop, phone]) {
    testWidgets(
      'the details list the files, newest first, at ${size.width}',
      (tester) async {
        await openChat(
          tester,
          size: size,
          entries: [
            _with(1, 'map.pdf'),
            _with(2, 'notes.txt', by: 'ann'),
            _text(3),
          ],
        );
        await _openFiles(tester);
        final list = find.byKey(const ValueKey('chat-files'));
        Finder inFiles(Finder one) => find.descendant(of: list, matching: one);
        expect(
          tester.getTopLeft(inFiles(find.text('notes.txt'))).dy,
          lessThan(tester.getTopLeft(inFiles(find.text('map.pdf'))).dy),
        );
        expect(inFiles(find.text('You, 3 December')), findsOneWidget);
        expect(inFiles(find.text('Tess, 3 December')), findsOneWidget);
        expect(inFiles(find.byTooltip('Save map.pdf')), findsOneWidget);

        await tapOn(tester, find.byTooltip('Back').last);
        expect(list, findsNothing);
        expect(find.text('Empty it on this device'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(
        size == phone ? TargetPlatform.android : TargetPlatform.linux,
      ),
    );

    testWidgets(
      'who sent a file leads to its message, at ${size.width}',
      (tester) async {
        await openChat(
          tester,
          size: size,
          entries: [
            _with(1, 'map.pdf', body: 'The first line'),
            for (var n = 2; n < 60; n++) _text(n),
          ],
        );
        expect(find.byType(FoundMessage), findsNothing);
        await _openFiles(tester);
        await tapOn(tester, find.text('Tess, 3 December'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(FoundMessage),
            matching: find.text('The first line', findRichText: true),
          ),
          findsOneWidget,
        );
      },
      variant: TargetPlatformVariant.only(
        size == phone ? TargetPlatform.android : TargetPlatform.linux,
      ),
    );
  }

  testDesktop('older files come while scrolling', (tester) async {
    await openChat(
      tester,
      entries: [for (var n = 1; n <= 120; n++) _with(n, 'file $n.txt')],
    );
    await _openFiles(tester);
    await tester.scrollUntilVisible(
      find.text('file 1.txt'),
      600,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('chat-files')),
            matching: find.byType(Scrollable),
          )
          .first,
      maxScrolls: 200,
    );
    expect(find.text('file 1.txt'), findsWidgets);
  });

  testDesktop('a file that comes or goes does so in the list', (tester) async {
    final (_, chat) = await openChat(tester);
    await _openFiles(tester);
    expect(find.textContaining('No files here yet'), findsOneWidget);
    chat.change(() => chat.entries = [_with(1, 'map.pdf')]);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    final list = find.byKey(const ValueKey('chat-files'));
    Finder map() => find.descendant(of: list, matching: find.text('map.pdf'));
    expect(map(), findsOneWidget);
    chat.change(() => chat.entries = []);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(map(), findsNothing);
  });

  testDesktop('many changes at once read the files once', (tester) async {
    final (_, chat) = await openChat(tester, entries: [_with(1, 'map.pdf')]);
    await _openFiles(tester);
    final before = chat.fileReads;
    for (var n = 0; n < 20; n++) {
      chat.change(() {});
      await tester.pump(const Duration(milliseconds: 10));
    }
    await tester.pump(const Duration(milliseconds: 300));
    // One page, and the empty one after it.
    expect(chat.fileReads - before, lessThanOrEqualTo(2));
    expect(chat.fileReads, greaterThan(before));
  });

  testDesktop('files of a blocked person stay out', (tester) async {
    final (it, _) = await openChat(
      tester,
      isGroup: true,
      others: [mako, tess],
      entries: [
        _with(1, 'map.pdf'),
        _with(2, 'notes.txt', by: 'mako'),
      ],
    );
    await it.session.setWhispersBlocked('mako', blocked: true);
    await tester.pumpAndSettle();
    await _openFiles(tester);
    final list = find.byKey(const ValueKey('chat-files'));
    expect(
      find.descendant(of: list, matching: find.text('map.pdf')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: list, matching: find.text('notes.txt')),
      findsNothing,
    );
  });

  testDesktop('a request does not list files', (tester) async {
    await openChat(
      tester,
      state: DirectState.request,
      entries: [_with(1, 'map.pdf')],
    );
    await tapOn(tester, find.byTooltip('Details'));
    expect(find.text('Files'), findsNothing);
  });

  testWidgets('the back button goes from the files to the details', (
    tester,
  ) async {
    await openChat(tester, size: phone);
    await _openFiles(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Empty it on this device'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(composer('Tess'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
