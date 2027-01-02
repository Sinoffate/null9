import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/emoji/emoji_page.dart';
import 'package:null9/emoji/emoji_picture.dart';
import 'package:null9/files/file_picker.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/permissions/navigation.dart';
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/profiles/profile_pictures.dart';
import 'package:null9/screens/message_tile.dart';
import 'package:null9/state/settings.dart';

import '../permissions/open_app.dart';
import '../profiles/drawings.dart';

final _still = writeStill(plain(movingSide, red), side: movingSide);

class _Picker implements FilePicker {
  List<PickedFile> picked = [];

  @override
  Future<List<PickedFile>> pick() async => picked;
}

void main() {
  late OpenApp it;
  late ServerEmoji raid;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    raid = it.api.putEmoji('raid', _still, by: 'tess');
    it.api.serverList = [
      serverWith(held: {...all, 'add_reactions', 'manage_emoji'}),
    ];
  });

  final tile = find.byType(MessageTile);
  Finder inTile(Finder finder) => find.descendant(of: tile, matching: finder);
  final picture = inTile(find.byType(EmojiPicture));

  Future<void> open(WidgetTester tester) async {
    await it.open(tester);
    await letPicturesLoad(tester);
  }

  Future<void> emojiChanged(WidgetTester tester) async {
    it.live.event('emoji_changed', 101);
    await tester.pumpAndSettle();
    await letPicturesLoad(tester);
  }

  ProfileImage imageIn(WidgetTester tester, Finder place) =>
      tester
              .widget<Image>(
                find.descendant(of: place, matching: find.byType(Image)),
              )
              .image
          as ProfileImage;

  /// The button for one in the window to choose from.
  Finder chooser(ServerEmoji emoji) => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byKey(ValueKey(emoji.id)),
  );

  group('a message', () {
    testDesktop('shows the picture, and says its name', (tester) async {
      final handle = tester.ensureSemantics();
      it.api.post('netcode', 'See you there :Raid: at 10:30:15', by: 'tess');
      await open(tester);
      expect(picture, findsOneWidget);
      expect(
        find.descendant(of: picture, matching: find.byType(RawImage)),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('raid'), findsOneWidget);
      expect(inTile(find.byTooltip(':raid:')), findsOneWidget);
      expect(
        inTile(find.textContaining('at 10:30:15', findRichText: true)),
        findsOneWidget,
      );
      handle.dispose();
    });

    testDesktop('keeps the name with the switch off', (tester) async {
      it.settings.triesNext = false;
      it.api.post('netcode', 'See you there :raid:', by: 'tess');
      await open(tester);
      expect(picture, findsNothing);
      expect(
        inTile(find.text('See you there :raid:', findRichText: true)),
        findsOneWidget,
      );
      expect(find.byTooltip('Add an emoji'), findsNothing);
      // Nothing is even asked for.
      expect(it.api.log.where((line) => line.contains('emoji')), isEmpty);

      it.settings.triesNext = true;
      await tester.pumpAndSettle();
      await letPicturesLoad(tester);
      expect(picture, findsOneWidget);
      expect(find.byTooltip('Add an emoji'), findsOneWidget);

      it.settings.triesNext = false;
      await tester.pumpAndSettle();
      expect(picture, findsNothing);
    });

    testDesktop('keeps the name on a server without emoji', (tester) async {
      it.api.post('netcode', ':raid:', by: 'tess');
      it.api.emojiList = null;
      await open(tester);
      expect(picture, findsNothing);
      expect(inTile(find.text(':raid:', findRichText: true)), findsOneWidget);
      expect(find.byTooltip('Add an emoji'), findsNothing);
      expect(it.session.mayOpen(const EmojiPlace()), isFalse);
    });

    testDesktop('leaves code and links as they are', (tester) async {
      it.api.post(
        'netcode',
        '`:raid:` [:raid:](https://a.example/)',
        by: 'tess',
      );
      await open(tester);
      expect(picture, findsNothing);
      expect(
        inTile(find.textContaining(':raid: :raid:', findRichText: true)),
        findsOneWidget,
      );
    });

    testDesktop('is copied as it was typed', (tester) async {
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
      it.api.post('netcode', 'Ready :raid: to go', by: 'tess');
      await open(tester);
      final text = tester.getRect(
        inTile(find.textContaining('Ready', findRichText: true)),
      );
      // From the middle of the first word to the middle of the last.
      final mouse = await tester.startGesture(
        text.centerLeft + const Offset(20, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(text.centerRight - const Offset(10, 0));
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await tester.pumpAndSettle();
      expect(copied, matches(r'^\w{2,4} :raid: to \w?$'));
    });

    testDesktop(
      'follows a new name, and keeps the old one once it is removed',
      (tester) async {
        it.api.post('netcode', 'Now :raid:', by: 'tess');
        await open(tester);
        await it.api.renameEmoji('s1', raid.id, 'boss');
        await emojiChanged(tester);
        expect(inTile(find.byTooltip(':boss:')), findsOneWidget);
        // Another one with the old name is not what was meant.
        it.api.putEmoji('raid', _still);
        await emojiChanged(tester);
        expect(inTile(find.byTooltip(':boss:')), findsOneWidget);

        await it.api.removeEmoji('s1', raid.id);
        await emojiChanged(tester);
        expect(picture, findsNothing);
        expect(
          inTile(find.text('Now :raid:', findRichText: true)),
          findsOneWidget,
        );
      },
    );

    testDesktop('is larger with up to six emoji and nothing else', (
      tester,
    ) async {
      for (final text in [':raid: 🎉', ':raid: ok', ':raid:' * 7]) {
        it.api.post('netcode', text, by: 'tess');
      }
      await open(tester);
      final sizes = {
        for (final found in tester.widgetList<EmojiPicture>(picture))
          found.size.round(),
      };
      expect(sizes, {46, 22});
    });

    testDesktop('shows the name if the picture is not a safe one', (
      tester,
    ) async {
      it.api.emojiFiles[raid.id] = Uint8List.fromList([1, 2, 3]);
      it.api.post('netcode', 'Now :raid:', by: 'tess');
      await open(tester);
      expect(
        find.descendant(of: picture, matching: find.text(':raid:')),
        findsOneWidget,
      );
    });
  });

  testDesktop('one moves only as the settings and the system allow', (
    tester,
  ) async {
    it.api.emojiFiles[raid.id] = movingPicture;
    it.api.post('netcode', 'Now :raid:', by: 'tess');
    await open(tester);
    void reduce({required bool motion}) =>
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: motion);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    Future<bool> movesUnder(Offset place) async {
      await mouse.moveTo(place);
      await tester.pump();
      return imageIn(tester, picture).isMoving;
    }

    final there = tester.getCenter(picture);
    expect(await movesUnder(there), isFalse);
    reduce(motion: false);
    await tester.pump();
    expect(await movesUnder(there), isTrue);
    expect(await movesUnder(Offset.zero), isFalse);
    it.settings.pictureMotion = PictureMotion.always;
    await tester.pump();
    expect(await movesUnder(Offset.zero), isTrue);
    it.settings.pictureMotion = PictureMotion.never;
    await tester.pump();
    expect(await movesUnder(there), isFalse);
    reduce(motion: true);
  });

  group('a reaction', () {
    Future<void> react(WidgetTester tester, {bool isOn = true}) async {
      it.settings.triesNext = isOn;
      final message = it.api.post('netcode', 'Hello', by: 'tess');
      it.api.customReactions[':raid:'] = raid.id;
      it.api.setReaction(message.id, ':raid:', 'tess', reacted: true);
      await open(tester);
    }

    testDesktop('is a picture, and pressing it joins in', (tester) async {
      await react(tester);
      expect(picture, findsOneWidget);
      expect(find.bySemanticsLabel('raid 1, from Tess'), findsOneWidget);
      await tester.tap(picture);
      await tester.pumpAndSettle();
      expect(it.api.log, contains('react :raid: ${raid.id} own'));
      expect(
        find.bySemanticsLabel('raid 2, from You and Tess'),
        findsOneWidget,
      );
    });

    testDesktop('is its name with the switch off, and still works', (
      tester,
    ) async {
      await react(tester, isOn: false);
      expect(picture, findsNothing);
      await tester.tap(find.text(':raid: 1'));
      await tester.pumpAndSettle();
      expect(find.text(':raid: 2'), findsOneWidget);
    });

    testDesktop('stays as a name once it was removed, for nobody to join', (
      tester,
    ) async {
      await react(tester);
      await it.api.removeEmoji('s1', raid.id);
      await emojiChanged(tester);
      it.api.log.clear();
      await tester.tap(find.text(':raid: 1'));
      await tester.pumpAndSettle();
      expect(it.api.log, isEmpty);
    });

    testDesktop('can be chosen from the emoji of the server', (tester) async {
      await react(tester);
      await tapOn(tester, find.bySemanticsLabel('Add a reaction'));
      expect(find.text('nullHybrid'), findsWidgets);
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'ai',
      );
      await tester.pumpAndSettle();
      await tester.tap(chooser(raid));
      await tester.pumpAndSettle();
      expect(it.api.log, contains('react :raid: ${raid.id} own'));
    });
  });

  group('while writing', () {
    final box = find.byType(TextField);
    TextEditingController writing(WidgetTester tester) =>
        tester.widget<TextField>(box).controller!;

    testDesktop('a colon and two letters offer emoji', (tester) async {
      await open(tester);
      await tester.enterText(box, 'See you :r');
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Emoji to choose'), findsNothing);
      await tester.enterText(box, 'See you :ra');
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Emoji to choose'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(writing(tester).text, 'See you :raid: ');
    });

    testDesktop('nothing is offered with the switch off', (tester) async {
      it.settings.triesNext = false;
      await open(tester);
      await tester.enterText(box, ':ra');
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Emoji to choose'), findsNothing);
    });

    for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
      testWidgets('the search has the focus only with a keyboard', (
        tester,
      ) async {
        await it.open(tester, size: phone);
        await tapOn(tester, find.text('netcode').first);
        await letPicturesLoad(tester);
        await tapOn(tester, find.byTooltip('Add an emoji'));
        final search = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(EditableText),
        );
        expect(
          tester.widget<EditableText>(search).focusNode.hasFocus,
          platform == TargetPlatform.linux,
        );
      }, variant: TargetPlatformVariant.only(platform));
    }

    testDesktop('the button puts one where the cursor is', (tester) async {
      await open(tester);
      await tester.enterText(box, 'ab');
      writing(tester).selection = const TextSelection.collapsed(offset: 1);
      await tester.tap(find.byTooltip('Add an emoji'));
      await tester.pumpAndSettle();
      await tester.tap(chooser(raid));
      await tester.pumpAndSettle();
      expect(writing(tester).text, 'a:raid: b');
    });
  });

  group('the page', () {
    final picker = _Picker();

    PickedFile file(String name, Uint8List bytes) =>
        (name: name, size: bytes.length, read: (_) => Stream.value(bytes));

    /// The page by itself in the open app, with files from [picker].
    Future<void> openPage(WidgetTester tester) async {
      await it.openSettings(tester, 'Emoji and GIFs');
      final page = tester.element(find.byType(EmojiPage));
      Navigator.of(page)
          .push(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                body: ListenableBuilder(
                  listenable: it.session,
                  builder: (_, _) =>
                      EmojiPage(session: it.session, picker: picker),
                ),
              ),
            ),
          )
          .ignore();
      await tester.pumpAndSettle();
    }

    testDesktop('is there only with the switch on and the permission', (
      tester,
    ) async {
      await open(tester);
      expect(it.session.mayOpen(const EmojiPlace()), isTrue);
      it.settings.triesNext = false;
      expect(it.session.mayOpen(const EmojiPlace()), isFalse);
      it.settings.triesNext = true;
      it.api.serverList = [
        serverWith(held: const {'manage_roles'}),
      ];
      it.live.event('access_changed', 102);
      await tester.pumpAndSettle();
      expect(it.session.mayOpen(const EmojiPlace()), isFalse);
    });

    testDesktop('adds one, named after its file', (tester) async {
      await openPage(tester);
      expect(
        find.text('1 emoji, ${raid.size} bytes of 1.0 MB'),
        findsOneWidget,
      );
      picker.picked = [file('My Dance (2).png', _still)];
      await tester.tap(find.text('Add emoji'));
      await letPicturesLoad(tester);
      await tester.pumpAndSettle();
      expect(find.text('People type :my_dance_2: to use it.'), findsOneWidget);
      await tester.enterText(field('Name'), 'raid');
      await tester.pumpAndSettle();
      expect(find.textContaining('already has an emoji'), findsOneWidget);
      expect(isEnabled(tester, 'Add'), isFalse);
      await tester.enterText(field('Name'), 'Dance');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(it.api.log, contains('add emoji dance to s1'));
      expect(find.text(':dance:'), findsWidgets);
      expect(isEmojiPicture(it.api.emojiFiles['e2']!), isTrue);
    });

    testDesktop('says why a file does not work', (tester) async {
      await openPage(tester);
      picker.picked = [
        file('notes.txt', Uint8List.fromList([1, 2, 3])),
      ];
      await tester.tap(find.text('Add emoji'));
      await letPicturesLoad(tester);
      expect(find.textContaining('can not use that file'), findsOneWidget);
    });

    testDesktop('renames and removes', (tester) async {
      await openPage(tester);
      await tester.tap(find.byTooltip('Rename raid'));
      await tester.pumpAndSettle();
      await tester.enterText(field('Name'), 'b');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2 to 32'), findsOneWidget);
      await tester.enterText(field('Name'), 'boss');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      expect(find.text(':boss:'), findsWidgets);
      await tester.tap(find.byTooltip('Remove boss'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(it.api.emojiList!.all, isEmpty);
      expect(find.textContaining('none yet'), findsOneWidget);
    });

    testDesktop('says when there is no room', (tester) async {
      it.api.emojiList = EmojiList([raid], maxBytes: raid.size);
      await openPage(tester);
      expect(find.text('Add emoji'), findsNothing);
      expect(find.textContaining('no room for more emoji'), findsOneWidget);
    });
  });

  test('a name for an emoji can come from its file', () {
    expect(nameFromFile('Party Parrot.gif'), 'party_parrot');
    expect(nameFromFile('.hidden'), '');
    expect(nameFromFile('123.png'), '');
    expect(nameFromFile('ü.png'), '');
    expect(nameFromFile('${'x' * 50}.png'), 'x' * 32);
    expect(problemWithName('10', const []), isNotNull);
    expect(problemWithName('gg', const []), isNull);
  });

  testDesktop('tries again after the emoji could not be loaded', (
    tester,
  ) async {
    it.api.post('netcode', 'Now :raid:', by: 'tess');
    await open(tester);
    it.api.failure = const ApiException(ApiProblem.offline, 'Offline.');
    it.live.event('emoji_changed', 101);
    await tester.pump();
    it.api.failure = null;
    await it.api.renameEmoji('s1', raid.id, 'boss');
    await tester.pump(const Duration(seconds: 11));
    await letPicturesLoad(tester);
    expect(inTile(find.byTooltip(':boss:')), findsOneWidget);
  });
}
