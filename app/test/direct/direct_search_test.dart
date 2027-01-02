import 'package:flutter_test/flutter_test.dart';
import 'package:null9/message_body/spoiler_covers.dart';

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
      (chat: chat, message: wrote(tess, 'The old map', number: 5)),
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

  testDesktop('what the search finds keeps its spoilers', (tester) async {
    late FakeChat chat;
    final message = wrote(tess, 'It is ||the ghost||');
    final it = await openDirect(
      tester,
      chats: (direct) => [
        chat = FakeChat(others: [tess], direct: direct, entries: [message]),
      ],
    );
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.direct!.found = [(chat: chat, message: message)];
    await tapOn(tester, find.byTooltip('Search'));
    await tapOn(tester, find.text('On this device'));
    await tester.enterText(field('Words to find'), 'ghost');
    await tapOn(tester, find.text('Search').last);
    expect(find.textContaining('in Tess'), findsOneWidget);
    expect(find.byType(SpoilerCover), findsOneWidget);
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
