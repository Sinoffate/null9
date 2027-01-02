import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/direct/direct_messages.dart';

import '../profiles/drawings.dart';
import 'direct_app.dart';

void main() {
  testDesktop('conversations are searched on this device only', (tester) async {
    late FakeChat chat;
    final it = await openDirect(
      tester,
      chats: (direct) => [
        chat = FakeChat(
          others: [tess],
          direct: direct,
          entries: [
            for (var n = 1; n < 60; n++)
              wrote(tess, n == 5 ? 'The old map' : 'Line $n', number: n),
          ],
        ),
      ],
    );
    it.direct!.found = [
      (
        chat: chat,
        message: wrote(tess, 'The old map', number: 5),
        inPictures: {},
      ),
    ];
    await tapOn(tester, find.byTooltip('Search'));
    it.api.log.clear();
    await tapOn(tester, find.text('On this device'));
    expect(find.textContaining('not sent to the server'), findsOneWidget);
    await tester.enterText(field('Words to find'), 'map');
    await tapOn(tester, find.text('Search').last);
    expect(it.direct!.log, ['search map']);
    expect(it.api.log, isEmpty);
    expect(find.textContaining('in Tess'), findsOneWidget);
    await tapOn(tester, find.text('The old map', findRichText: true));
    expect(it.direct!.log, contains('load to m5'));
    expect(find.text('The old map', findRichText: true), findsOneWidget);
    expect(find.text('Line 59', findRichText: true), findsNothing);
    await tapOn(tester, find.text('To the newest'));
    expect(find.text('Line 59', findRichText: true), findsOneWidget);
  });

  group('a picture', () {
    /// Finds 'Look' by the words in its picture.
    Future<void> search(
      WidgetTester tester, {
      DirectState state = DirectState.open,
      bool triesLater = true,
    }) async {
      final message = DirectMessage(
        5,
        at(18, 40),
        id: 'm5',
        authorId: 'tess',
        body: 'Look',
        files: const [
          SharedFile(id: 'f1', name: 'a.png', size: 1200, hasWords: true),
        ],
        words: const {'f1': 'Error 1204'},
      );
      final it = await openDirect(
        tester,
        before: (it) => it.settings.triesLater = triesLater,
        chats: (direct) => [
          FakeChat(others: [tess], direct: direct, state: state),
        ],
      );
      it.direct!
        ..contents['f1'] = File('test/files/pictures/notes.png')
            .readAsBytesSync()
        ..found = [
          (chat: it.direct!.chats.single, message: message, inPictures: {'f1'}),
        ];
      await tapOn(tester, find.byTooltip('Search'));
      await tapOn(tester, find.text('On this device'));
      await tester.enterText(field('Words to find'), '1204');
      await tapOn(tester, find.text('Search').last);
      await letPicturesLoad(tester);
      expect(find.text('Look', findRichText: true), findsOneWidget);
    }

    Finder picture() =>
        find.bySemanticsLabel('Picture a.png, with words. Open larger');

    testDesktop('is shown where its words were found', (tester) async {
      await search(tester);
      expect(find.text('Found in a picture'), findsOneWidget);
      expect(picture(), findsOneWidget);
    });

    testDesktop('stays closed in a request', (tester) async {
      await search(tester, state: DirectState.request);
      expect(
        find.text('Found in a picture. You can open files once you accept.'),
        findsOneWidget,
      );
      expect(picture(), findsNothing);
    });

    testDesktop('is not shown before its time', (tester) async {
      await search(tester, triesLater: false);
      expect(find.text('Found in a picture'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('a.png')), findsNothing);
    });

    testDesktop('is found only by words that could be read', (tester) async {
      await openDirect(tester, before: (it) => it.settings.triesLater = true);
      await tapOn(tester, find.byTooltip('Search'));
      await tapOn(tester, find.text('On this device'));
      await tester.enterText(field('Words to find'), 'map');
      await tapOn(tester, find.text('Search').last);
      expect(
        find.text('Pictures are found only by words that a device could read.'),
        findsOneWidget,
      );
    });
  });

  testDesktop('nothing changes about search with the switch off', (
    tester,
  ) async {
    final it = OpenApp()..direct = FakeDirect();
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Search'));
    expect(find.text('On this device'), findsNothing);
  });
}
