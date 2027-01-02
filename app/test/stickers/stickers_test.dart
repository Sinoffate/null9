import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/gifs/emoji_and_gifs_page.dart';
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/reactions/reaction_dialogs.dart';
import 'package:null9/stickers/cut_area.dart';
import 'package:null9/stickers/sticker_chooser.dart';
import 'package:null9/stickers/sticker_maker.dart';
import 'package:null9/stickers/sticker_picture.dart';
import 'package:null9/stickers/sticker_view.dart';

import '../permissions/open_app.dart';
import '../profiles/drawings.dart';

/// Any shape, as the maker writes it.
Uint8List sticker(List<int> colour, {int width = 120, int height = 80}) =>
    writeSticker(
      [
        (
          pixels: Uint8List.fromList([
            for (var i = 0; i < width * height; i++) ...colour,
          ]),
          milliseconds: 0,
        ),
      ],
      width,
      height,
    );

final _moving = writeSticker(
  [
    (pixels: plain(64, red), milliseconds: 100),
    (pixels: plain(64, blue), milliseconds: 100),
  ],
  64,
  64,
);

void main() {
  late OpenApp it;
  late ServerSticker nope, rave;

  setUp(() {
    imageCache
      ..clear()
      ..clearLiveImages();
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
    rave = it.api.putSticker('Rave', sticker(blue));
    nope = it.api.putSticker('Nope', sticker(red), by: 'mako', poster: 'tess');
    it.api.serverList = [
      serverWith(held: {...all, 'manage_emoji'}, maxFileBytes: 1000000),
    ];
  });

  final box = find.byWidgetPredicate(
    (one) => one is TextField && one.decoration?.hintText == 'Message netcode',
  );
  final chooser = find.byType(StickerChooser);
  final search = find.descendant(of: chooser, matching: find.byType(TextField));
  Finder tile(String name) => find.bySemanticsLabel('$name, sticker');
  Iterable<String> shared() =>
      it.api.log.where((line) => line.startsWith('share sticker'));

  Future<void> openStickers(WidgetTester tester) async {
    await tapOn(tester, find.byTooltip('Add an emoji'));
    if (chooser.evaluate().isEmpty) await tapOn(tester, find.text('Stickers'));
    await letPicturesLoad(tester);
  }

  Message post(
    ServerSticker one, {
    String by = 'tess',
    bool isGone = false,
    String id = 'f1',
  }) {
    it.api.contents[id] = it.api.stickerFiles[one.id]!;
    return it.api.post(
      'netcode',
      '',
      by: by,
      files: [
        SharedFile(
          id: id,
          name: '${one.name}.png',
          size: one.size,
          sticker: (id: one.id, serverId: null),
          isGone: isGone,
        ),
      ],
    );
  }

  group('sending one', () {
    testDesktop('takes two presses, and is offered again', (tester) async {
      await it.open(tester);
      await openStickers(tester);
      expect(find.text('Used last'), findsNothing);
      expect(find.text('A press sends it'), findsOneWidget);
      await tester.tap(tile('Nope'));
      await tester.pumpAndSettle();
      expect(chooser, findsNothing);
      expect(shared(), ['share sticker st2 in netcode']);
      expect(it.api.log.where((line) => line.startsWith('upload')), isEmpty);
      await letPicturesLoad(tester);
      expect(find.byType(StickerInChat), findsOneWidget);
      expect(find.text('Nope.png'), findsNothing);
      // It opens where it was left.
      await tapOn(tester, find.byTooltip('Add an emoji'));
      expect(find.text('Used last'), findsOneWidget);
      expect(tile('Nope'), findsNWidgets(2));
      expect(tile('Rave'), findsOneWidget);
    });

    testDesktop('goes with what someone is writing', (tester) async {
      await it.open(tester);
      await tester.enterText(box, 'Well');
      await openStickers(tester);
      expect(find.text('A press adds it to your message'), findsOneWidget);
      await tester.tap(tile('Nope'));
      await tester.pumpAndSettle();
      expect(shared(), isEmpty);
      expect(find.text('Sticker: Nope'), findsOneWidget);
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(shared(), hasLength(1));
      expect(find.text('Well', findRichText: true), findsOneWidget);
    });

    testDesktop('works with the keyboard alone', (tester) async {
      await it.open(tester);
      await openStickers(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      // The newest is first, and its name stands at the bottom.
      expect(find.text('Nope'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.text('Rave'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN, character: 'n');
      await tester.pump();
      expect(tester.widget<TextField>(search).controller!.text, 'n');
      expect(tile('Rave'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(shared(), ['share sticker st2 in netcode']);
    });

    testDesktop('finds by name', (tester) async {
      await it.open(tester);
      await openStickers(tester);
      await tester.enterText(search, 'dragon');
      await tester.pump();
      expect(find.text('No sticker has "dragon" in its name.'), findsOneWidget);
      await tester.enterText(search, 'RAV');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(shared(), ['share sticker st1 in netcode']);
    });

    testDesktop('works by name without pictures', (tester) async {
      it.settings.setChoice('pictures.load', false);
      await it.open(tester);
      await openStickers(tester);
      expect(
        it.api.log.where((line) => line.startsWith('read sticker')),
        isEmpty,
      );
      expect(button('Rave'), findsOneWidget);
      await tester.tap(find.text('Load these pictures'));
      await letPicturesLoad(tester);
      expect(it.api.log, contains('read sticker st1'));
      await tester.tap(tile('Rave'));
      await tester.pumpAndSettle();
      expect(shared(), hasLength(1));
    });

    testDesktop('says where the first ones come from', (tester) async {
      it.api.stickerList = StickerList(const [], max: 500);
      await it.open(tester);
      await openStickers(tester);
      expect(find.text('No stickers yet'), findsOneWidget);
      expect(button('Make a sticker'), findsOneWidget);
      expect(
        find.textContaining('from a picture in a channel'),
        findsOneWidget,
      );
    });

    testDesktop('offers no making to someone who may not', (tester) async {
      it.api
        ..stickerList = StickerList(const [], max: 500)
        ..serverList = [
          serverWith(
            held: {'view_channel', 'send_messages', 'attach_files'},
            maxFileBytes: 1000000,
          ),
        ];
      await it.open(tester);
      await openStickers(tester);
      expect(button('Make a sticker'), findsNothing);
      expect(find.byTooltip('Make a sticker'), findsNothing);
      expect(
        find.text('People who may add emoji and GIFs can make them.'),
        findsOneWidget,
      );
    });

    testWidgets('works on a phone, where a long press shows it large', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      await tapOn(tester, find.text('netcode').first);
      await openStickers(tester);
      await tester.longPress(tile('Nope'));
      await letPicturesLoad(tester);
      await tester.pumpAndSettle();
      expect(shared(), isEmpty);
      expect(
        tester
            .widgetList<StickerImage>(find.byType(StickerImage))
            .where((one) => one.side == 220),
        hasLength(1),
      );
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.tap(tile('Nope'));
      await tester.pumpAndSettle();
      expect(shared(), hasLength(1));
    });

    for (final (why, change) in <(String, void Function())>[
      ('with the switch off', () => it.settings.triesLater = false),
      ('on an older server', () => it.api.stickerList = null),
    ]) {
      testDesktop('is not there $why', (tester) async {
        change();
        post(nope);
        it.api.post(
          'netcode',
          'Look',
          by: 'tess',
          files: const [SharedFile(id: 'f2', name: 'a.png', size: 9)],
        );
        await it.open(tester);
        await tapOn(tester, find.byTooltip('Add an emoji'));
        expect(find.text('Stickers'), findsNothing);
        expect(find.byType(EmojiChooser), findsOneWidget);
        await tapOn(tester, find.text('Cancel'));
        await tapOn(tester, find.byTooltip('Message options').last);
        if (find.text('Keep').evaluate().isNotEmpty) {
          await tapOn(tester, find.text('Keep'));
        }
        expect(find.text('Make a sticker'), findsNothing);
      });
    }
  });

  group('one in a message', () {
    Future<void> open(WidgetTester tester, {Size size = desktop}) async {
      await it.open(tester, size: size);
      if (size == phone) await tapOn(tester, find.text('netcode').first);
      await letPicturesLoad(tester);
      await tester.pumpAndSettle();
    }

    late final inChat = find.bySemanticsLabel('Sticker: Nope');

    testDesktop('stands alone, in its size, and has a card', (tester) async {
      post(nope);
      await open(tester);
      expect(inChat, findsOneWidget);
      expect(find.text('Nope.png'), findsNothing);
      final size = tester.getSize(
        find.descendant(
          of: find.byType(StickerInChat),
          matching: find.byType(RawImage),
        ),
      );
      expect(size.height, lessThanOrEqualTo(160));
      expect(size.width, lessThanOrEqualTo(160));
      await tester.tap(inChat);
      await tester.pumpAndSettle();
      expect(find.text('Made by Mako from a picture of Tess'), findsOneWidget);
      await tester.tap(find.text('Send it too'));
      await tester.pumpAndSettle();
      expect(shared(), ['share sticker st2 in netcode']);
    });

    testDesktop('is gone for everyone once it shows someone', (tester) async {
      post(nope);
      await open(tester);
      await tester.tap(inChat);
      await tester.pumpAndSettle();
      await tester.tap(find.text('It shows me. Take it off'));
      await tester.pumpAndSettle();
      expect(it.api.log, contains('sticker st2 shows me'));
      expect(find.text('The sticker is gone for everyone.'), findsOneWidget);
      expect(find.text('Nope, a sticker that was taken out'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(it.api.log, contains('sticker st2 is fine'));
      await letPicturesLoad(tester);
      expect(inChat, findsOneWidget);
    });

    testDesktop('says so when it is refused', (tester) async {
      post(nope);
      await open(tester);
      await tester.tap(inChat);
      await tester.pumpAndSettle();
      it.api.failure = const ApiException(
        ApiProblem.refused,
        'You can do that 20 times a day.',
      );
      await tester.tap(find.text('It shows me. Take it off'));
      await tester.pumpAndSettle();
      it.api.failure = null;
      expect(find.textContaining('gone for everyone'), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
    });

    testDesktop('keeps its name after it was taken out', (tester) async {
      post(nope, isGone: true);
      await open(tester);
      expect(find.text('Nope, a sticker that was taken out'), findsOneWidget);
      expect(inChat, findsNothing);
    });

    testDesktop('has its name in place of a picture that waits', (
      tester,
    ) async {
      it.settings.setChoice('pictures.load', false);
      post(nope);
      await open(tester);
      expect(find.text('Sticker: Nope'), findsOneWidget);
      expect(it.api.log, isNot(contains('read sticker st2')));
      await tester.tap(find.text('Show'));
      await letPicturesLoad(tester);
      expect(inChat, findsOneWidget);
    });

    testDesktop('stands still until someone lets it move', (tester) async {
      post(it.api.putSticker('Dance', _moving));
      await open(tester);
      expect(find.byTooltip('Let it move'), findsOneWidget);
    });

    testDesktop('is a picture with the switch off', (tester) async {
      it.settings.triesLater = false;
      post(nope);
      await open(tester);
      expect(find.byType(StickerInChat), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Picture Nope.png')), findsOneWidget);
    });

    testWidgets('has a card on a phone', (tester) async {
      post(nope);
      await open(tester, size: phone);
      await tester.tap(inChat);
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      await tester.tap(find.text('Send it too'));
      await tester.pumpAndSettle();
      expect(shared(), hasLength(1));
    });
  });

  group('making one', () {
    Future<void> openMaker(WidgetTester tester, {Size size = desktop}) async {
      it.api.contents['p1'] = stillPicture;
      it.api.post(
        'netcode',
        'Look at this',
        by: 'tess',
        files: [
          SharedFile(id: 'p1', name: 'tess.png', size: stillPicture.length),
        ],
      );
      await it.open(tester, size: size);
      if (size == phone) await tapOn(tester, find.text('netcode').first);
      await letPicturesLoad(tester);
      await tester.pumpAndSettle();
      await tapOn(tester, find.byTooltip('Message options').last);
      await tapOn(tester, find.text('Keep'));
      await tapOn(tester, find.text('Make a sticker'));
      await letPicturesLoad(tester);
      await tester.pumpAndSettle();
    }

    Future<void> make(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Make it'));
      await tester.tap(find.text('Make it'));
      for (var i = 0; i < 6; i++) {
        await letPicturesLoad(tester);
      }
      await tester.pumpAndSettle();
    }

    testDesktop('needs a name, which the words offer', (tester) async {
      await openMaker(tester);
      expect(
        find.textContaining('Tess posted this picture, is told'),
        findsOneWidget,
      );
      await make(tester);
      expect(it.api.log.where((one) => one.startsWith('add ')), isEmpty);
      await tester.enterText(field('A few words on it'), 'No way');
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(field('Name')).controller.text,
        'No way',
      );
      await make(tester);
      expect(it.api.log, contains('add sticker No way to s1 from p1'));
      expect(find.byType(StickerMaker), findsNothing);
      expect(find.text('The sticker "No way" is made.'), findsOneWidget);
      expect(isStickerPicture(it.api.stickerFiles['st3']!), isTrue);
    });

    testDesktop('refuses a name that is taken', (tester) async {
      await openMaker(tester);
      await tester.enterText(field('Name'), 'nope');
      await tester.pumpAndSettle();
      expect(find.text('There is a sticker "nope" already.'), findsOneWidget);
    });

    testDesktop('cuts along a line, and keeps it by accident', (tester) async {
      await openMaker(tester);
      await tapOn(tester, find.text('Cut by hand'));
      await tester.enterText(field('Name'), 'Cut');
      await make(tester);
      expect(
        find.text('Draw a line around what you want to keep first.'),
        findsOneWidget,
      );
      final middle = tester.getCenter(find.byType(CutArea));
      final line = await tester.startGesture(
        middle + const Offset(-60, -60),
        kind: PointerDeviceKind.mouse,
      );
      for (final at in const [
        Offset(60, -60),
        Offset(60, 60),
        Offset(-60, 60),
        Offset(-60, -58),
      ]) {
        await line.moveTo(middle + at);
        await tester.pump();
      }
      await line.up();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Close without making it?'), findsOneWidget);
      await tapOn(tester, find.text('Go on'));
      await make(tester);
      expect(it.api.log, contains('add sticker Cut to s1 from p1'));
    });

    testDesktop('keeps the cut when the line is down', (tester) async {
      await openMaker(tester);
      await tester.enterText(field('Name'), 'Later');
      it.api.failure = ApiException.offline;
      await make(tester);
      it.api.failure = null;
      expect(find.textContaining('Your cut is still here'), findsOneWidget);
      await tester.ensureVisible(find.text('Try again'));
      await tester.tap(find.text('Try again'));
      for (var i = 0; i < 6; i++) {
        await letPicturesLoad(tester);
      }
      await tester.pumpAndSettle();
      expect(it.api.stickerList!.called('Later'), isNotNull);
    });

    testDesktop('says when the picture was deleted', (tester) async {
      await openMaker(tester);
      await tester.enterText(field('Name'), 'Late');
      it.api.failure = const ApiException(ApiProblem.gone, 'It is gone.');
      await make(tester);
      it.api.failure = null;
      expect(find.textContaining('It was deleted'), findsOneWidget);
    });

    testWidgets('has two pages on a phone', (tester) async {
      await openMaker(tester, size: phone);
      expect(field('Name'), findsNothing);
      await tapOn(tester, find.text('Round'));
      await tapOn(tester, find.text('Next'));
      await tester.enterText(field('Name'), 'Ball');
      await make(tester);
      expect(it.api.log, contains('add sticker Ball to s1 from p1'));
    });

    testDesktop('is not there for a sticker, or without the right', (
      tester,
    ) async {
      post(nope);
      await it.open(tester);
      await letPicturesLoad(tester);
      await tapOn(tester, find.byTooltip('Message options').last);
      if (find.text('Keep').evaluate().isNotEmpty) {
        await tapOn(tester, find.text('Keep'));
      }
      expect(find.text('Make a sticker'), findsNothing);
    });
  });

  group('the settings', () {
    testDesktop('rename and take out', (tester) async {
      await it.open(tester);
      await tapOn(tester, find.text('Server settings'));
      await tapOn(tester, settingsPage('Emoji, GIFs and stickers'));
      await tapOn(tester, find.text('Stickers'));
      await letPicturesLoad(tester);
      await tapOn(tester, find.byTooltip('Rename ${rave.name}'));
      await tester.enterText(field('Name'), 'Party');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      expect(it.api.log, contains('rename sticker st1 Party'));
      await tapOn(tester, find.byTooltip('Take out Party'));
      await tester.tap(find.text('Take it out'));
      await tester.pumpAndSettle();
      expect(it.api.log, contains('remove sticker st1'));
      expect(find.byType(EmojiAndGifsPage), findsOneWidget);
    });
  });
}
