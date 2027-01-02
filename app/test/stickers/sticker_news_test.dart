import 'dart:ui' show AppLifecycleState;

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/stickers/sticker_news_card.dart';

import '../permissions/open_app.dart';
import '../profiles/drawings.dart';
import 'stickers_test.dart' show sticker;

void main() {
  late OpenApp it;

  const news = StickerFromYours(
    id: 'st1',
    serverId: 's1',
    name: 'Nope',
    byId: 'mako',
    byName: 'Mako',
  );

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
    it.api
      ..putSticker('Nope', sticker(red), by: 'mako', poster: 'ann')
      ..fromYours = [news];
  });

  const said =
      'Mako made a sticker from your picture. Everyone on nullHybrid can send it.';

  testDesktop('whoever posted the picture can take it back', (tester) async {
    await it.open(tester);
    await letPicturesLoad(tester);
    expect(find.text(said), findsOneWidget);
    await tapOn(tester, find.text('Take it back'));
    expect(it.api.log, contains('remove sticker st1'));
    expect(find.text(said), findsNothing);
    expect(it.api.stickerList!.all, isEmpty);
  });

  testDesktop('fine only closes it', (tester) async {
    await it.open(tester);
    await tapOn(tester, find.text('Fine'));
    expect(it.api.log, contains('saw stickers st1'));
    expect(it.api.stickerList!.all, hasLength(1));
    expect(find.text(said), findsNothing);
  });

  testDesktop('it comes while the app is open, and goes with an answer '
      'elsewhere', (tester) async {
    it.api.fromYours = [];
    await it.open(tester);
    expect(find.text(said), findsNothing);
    it.api.fromYours = [news];
    it.live.push({'type': 'sticker_news'});
    await tester.pumpAndSettle();
    expect(find.text(said), findsOneWidget);
    it.api.fromYours = [];
    it.live.push({'type': 'sticker_news'});
    await tester.pumpAndSettle();
    expect(find.text(said), findsNothing);
  });

  testDesktop('nothing is asked with the switch off', (tester) async {
    it.settings.triesLater = false;
    await it.open(tester);
    expect(it.api.log, isNot(contains('stickers from yours')));
    expect(find.byType(StickerNewsCard), findsOneWidget);
    expect(find.text(said), findsNothing);
  });

  testDesktop('someone in another app gets one notification', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await it.open(tester);
    Iterable<String> titles() =>
        it.notices.visible.values.map((notice) => notice.title);
    expect(titles(), ['Mako made a sticker from your picture']);
    it.live.push({'type': 'sticker_news'});
    await tester.pumpAndSettle();
    expect(titles(), hasLength(1));
    it.api.fromYours = [];
    it.live.push({'type': 'sticker_news'});
    await tester.pumpAndSettle();
    expect(titles(), isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
}
