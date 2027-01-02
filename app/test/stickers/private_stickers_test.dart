import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/stickers/sticker_chooser.dart';
import 'package:null9/stickers/sticker_view.dart';

import '../direct/chat_view_test.dart' show openChat;
import '../direct/direct_app.dart';
import '../profiles/drawings.dart';
import 'stickers_test.dart' show sticker;

void main() {
  setUp(
    () => imageCache
      ..clear()
      ..clearLiveImages(),
  );

  void prepare(OpenApp it) {
    it.settings.triesLater = true;
    it.api
      ..serverList = [
        serverWith(held: {...all, 'manage_emoji'}, maxFileBytes: 1000000),
      ]
      ..putSticker('Nope', sticker(red), by: 'mako');
  }

  late final tile = find.bySemanticsLabel('Nope, sticker');

  testDesktop('one goes sealed, with a size that says nothing', (tester) async {
    final (it, chat) = await openChat(tester, onApp: prepare);
    await tapOn(tester, find.byTooltip('Add an emoji'));
    await tapOn(tester, find.text('Stickers'));
    await letPicturesLoad(tester);
    // It would put a picture that only two people can see on the server for all.
    expect(find.byTooltip('Make a sticker'), findsNothing);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    final sent = chat.outgoing.single.files.single;
    expect(sent.sticker, (id: 'st1', serverId: 's1'));
    final bytes = await tester.runAsync(
      () => sent.open().expand((part) => part).length,
    );
    expect(bytes, 64 * 1024);
    // The server heard nothing of it.
    expect(it.api.log.where((line) => line.startsWith('share')), isEmpty);
    await tapOn(tester, find.byTooltip('Add an emoji'));
    expect(find.byType(StickerChooser), findsOneWidget);
    expect(find.text('Used last'), findsNothing);
  });

  Future<(OpenApp, FakeChat)> openWith(
    WidgetTester tester,
    StickerOrigin origin,
  ) async {
    final file = SharedFile(
      id: 'f1',
      name: 'Nope.png',
      size: 9,
      sticker: origin,
    );
    final opened = await openChat(
      tester,
      onApp: (it) {
        prepare(it);
        it.direct!.contents['f1'] = sticker(red);
      },
      entries: [
        DirectMessage(
          1,
          at(18, 40),
          id: 'm1',
          authorId: 'tess',
          body: '',
          files: [file],
        ),
      ],
    );
    await letPicturesLoad(tester);
    await tester.pumpAndSettle();
    return opened;
  }

  testDesktop('what was sent can be sent again, without the server', (
    tester,
  ) async {
    final (it, chat) = await openWith(tester, (id: 'st1', serverId: 's1'));
    expect(it.api.log, isNot(contains('read sticker st1')));
    await tester.tap(find.bySemanticsLabel('Sticker: Nope'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send it too'));
    await tester.pumpAndSettle();
    expect(chat.outgoing.single.files.single.sticker, (
      id: 'st1',
      serverId: 's1',
    ));
    expect(it.api.log, isNot(contains('read sticker st1')));
  });

  testDesktop('one of another server can’t be sent', (tester) async {
    await openWith(tester, (id: 'st9', serverId: 'elsewhere'));
    await tester.tap(find.bySemanticsLabel('Sticker: Nope'));
    await tester.pumpAndSettle();
    expect(isEnabled(tester, 'Send it too'), isFalse);
    expect(find.text('It shows me. Take it off'), findsNothing);
    expect(find.byType(StickerInChat), findsOneWidget);
  });
}
