import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/game_news/game_news.dart';
import 'package:null9/game_news/news_post.dart';
import 'package:null9/interfaces/front_page/front_page_interface.dart';
import 'package:null9/interfaces/front_page/paper.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../permissions/open_app.dart';

const link = 'https://store.steampowered.com/news/app/252490';
const fallback = 'News about a game: $link';

GamePost post({String title = 'January update', String link = link}) =>
    GamePost(appId: 252490, name: 'Rust', title: title, link: link);

void main() {
  setUpAll(() async {
    // It would load while the test goes on otherwise.
    for (final font in [mastheadFont, headlineFont, labelFont]) {
      await font.load();
    }
  });
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.api.serverList = [
      serverWith(held: {...all, 'pin_messages'}, hasGameNews: true),
    ];
    it.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
  });

  Future<void> openMenu(WidgetTester tester) =>
      tapOn(tester, find.byTooltip('Message options').first);

  testDesktop('shows the game, the title and where the button leads', (
    tester,
  ) async {
    it.api.post('netcode', fallback, news: post());
    await it.open(tester);
    expect(find.text('Game news'), findsOneWidget);
    expect(find.byIcon(Icons.newspaper_outlined), findsOneWidget);
    expect(find.text('Rust'), findsOneWidget);
    expect(find.text('January update'), findsOneWidget);
    expect(find.text('Read it on Steam'), findsOneWidget);
    expect(find.text('store.steampowered.com'), findsOneWidget);
    expect(find.textContaining('News about a game'), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp(r'^Game news, Rust, January update, 2:01')),
      findsOneWidget,
    );
  });

  testDesktop('several at once each stand alone', (tester) async {
    for (final title in ['One', 'Two', 'Three']) {
      it.api.post('netcode', fallback, news: post(title: title));
    }
    await it.open(tester);
    expect(find.text('Game news'), findsNWidgets(3));
  });

  testDesktop('the title stays as a stranger wrote it', (tester) async {
    const title = '**Free** <@tess> :party: [here](https://b.example)';
    it.api.post('netcode', fallback, news: post(title: title));
    await it.open(tester);
    expect(find.text(title), findsOneWidget);
  });

  testDesktop('another address is only text', (tester) async {
    const other = 'http://store.steampowered.com.example/news';
    it.api.post('netcode', fallback, news: post(link: other));
    await it.open(tester);
    expect(find.text(other), findsOneWidget);
    expect(find.text('Read it on Steam'), findsNothing);
    await openMenu(tester);
    expect(find.text('Copy the address'), findsNothing);
  });

  testDesktop('is a text with an address without the switch', (tester) async {
    it.settings.triesLater = false;
    it.api.post('netcode', fallback, news: post());
    await it.open(tester);
    expect(
      find.textContaining('News about a game', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Read it on Steam'), findsNothing);
  });

  testDesktop('can be answered, deleted and changed, and nothing else', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    it.api.post('netcode', fallback, news: post());
    await it.open(tester);
    await openMenu(tester);
    for (final (text, count) in [
      ('Reply in a thread', 1),
      ('Copy the address', 1),
      ('Change game news…', 1),
      ('Delete', 1),
      ('Copy text', 0),
      ('Edit', 0),
      ('Pin to this channel', 0),
    ]) {
      expect(find.text(text), findsNWidgets(count), reason: text);
    }
    await tapOn(tester, find.text('Copy the address'));
    expect(copied, link);
    await openMenu(tester);
    await tapOn(tester, find.text('Change game news…'));
    expect(find.text('No games yet'), findsOneWidget);
  });

  testDesktop('the menu of someone else has neither', (tester) async {
    it.api.serverList = [
      serverWith(held: {'view_channel', 'send_messages'}, hasGameNews: true),
    ];
    it.api.post('netcode', fallback, news: post());
    await it.open(tester);
    await openMenu(tester);
    expect(find.text('Copy the address'), findsOneWidget);
    expect(find.text('Change game news…'), findsNothing);
    expect(find.text('Delete'), findsNothing);
  });

  testDesktop('looks the same above its thread', (tester) async {
    final message = it.api.post('netcode', fallback, news: post());
    it.api.post('netcode', 'Finally', by: 'tess', root: message.id);
    await it.open(tester);
    await tapOn(tester, find.textContaining('1 reply', findRichText: true));
    expect(find.text('Read it on Steam'), findsNWidgets(2));
  });

  testDesktop('looks and reads the same when the search finds it', (
    tester,
  ) async {
    it.api.post('roadmap', fallback, news: post());
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Search'));
    await tester.enterText(find.byType(TextField).last, 'News');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('Read it on Steam'), findsOneWidget);
    expect(find.byIcon(Icons.newspaper_outlined), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(r'Game news, Rust, January update, 2:01')),
      findsOneWidget,
    );
  });

  testDesktop('is in the interfaces too', (tester) async {
    it.api.post('netcode', fallback, news: post(title: 'An **odd** one'));
    it.settings.interface = frontPageInterface.id;
    await it.open(tester);
    expect(find.text('Rust: An **odd** one'), findsWidgets);
    expect(find.text('Read it on Steam'), findsOneWidget);
  });

  testWidgets('the button opens the page, and says if it can not', (
    tester,
  ) async {
    final opened = <Uri>[];
    var works = true;
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: NewsPost(
            post(),
            openLink: (address) async {
              opened.add(address);
              return works;
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Read it on Steam'));
    await tester.pump();
    expect(opened, [Uri.parse(link)]);
    expect(find.byType(SnackBar), findsNothing);
    works = false;
    await tester.tap(find.text('Read it on Steam'));
    await tester.pump();
    expect(
      find.text('Could not open a browser. The address is $link'),
      findsOneWidget,
    );
  });
}
