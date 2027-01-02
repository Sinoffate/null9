import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/files/file_list.dart';
import 'package:null9/files/file_picker.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/files/shared_picture.dart';
import 'package:null9/gifs/gif_picture.dart';
import 'package:null9/gifs/gifs_page.dart';
import 'package:null9/permissions/navigation.dart';
import 'package:null9/profiles/make_picture.dart';
import 'package:null9/state/settings.dart';

import '../permissions/open_app.dart';
import '../profiles/drawings.dart';

final _gif = File('test/files/pictures/moving.gif').readAsBytesSync();

class _Picker implements FilePicker {
  List<PickedFile> picked = [];

  @override
  Future<List<PickedFile>> pick() async => picked;
}

void main() {
  late OpenApp it;
  late ServerGif dance;

  setUp(() {
    imageCache
      ..clear()
      ..clearLiveImages();
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    dance = it.api.putGif('Happy dance', _gif, by: 'tess');
    it.api.serverList = [
      serverWith(held: {...all, 'manage_emoji'}, maxFileBytes: 1000000),
    ];
  });

  final dialog = find.byType(AlertDialog);
  final box = find.byType(TextField);
  final tile = find.byKey(const ValueKey('g1'));

  Future<void> openGifs(WidgetTester tester) async {
    await tapOn(tester, find.byTooltip('Add an emoji'));
    await tapOn(tester, find.text('GIFs'));
  }

  void allowMotion(WidgetTester tester, {bool isAllowed = true}) =>
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: !isAllowed);

  group('choosing one', () {
    testDesktop('sends it, and leaves what was written', (tester) async {
      await it.open(tester);
      await tester.enterText(box, 'Not done yet');
      await openGifs(tester);
      await letPicturesLoad(tester);
      expect(
        find.descendant(of: tile, matching: find.byType(RawImage)),
        findsOneWidget,
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(it.api.log, contains('share gif g1 in netcode'));
      // The server has the content, so nothing goes up.
      expect(it.api.log.where((line) => line.startsWith('upload')), isEmpty);
      await letPicturesLoad(tester);
      final files = tester.widget<FileList>(find.byType(FileList)).files;
      expect(files.single.name, 'Happy dance.gif');
      expect(tester.widget<TextField>(box).controller!.text, 'Not done yet');
    });

    testDesktop('works by name, with the keyboard', (tester) async {
      it.api.putGif('Rave', _gif);
      await it.open(tester);
      await openGifs(tester);
      final search = find.descendant(of: dialog, matching: box);
      await tester.enterText(search, 'nothing');
      await tester.pumpAndSettle();
      expect(find.text('Nothing found.'), findsOneWidget);
      await tester.enterText(search, 'DANCE');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(it.api.log, contains('share gif g1 in netcode'));
    });

    testWidgets('works on a phone', (tester) async {
      await it.open(tester, size: phone);
      await tapOn(tester, find.text('netcode').first);
      await letPicturesLoad(tester);
      await openGifs(tester);
      await letPicturesLoad(tester);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(it.api.log, contains('share gif g1 in netcode'));
    });

    testDesktop('says why there are none', (tester) async {
      it.api.gifList = GifList(const [], maxBytes: 100);
      await it.open(tester);
      await openGifs(tester);
      expect(find.textContaining('has no GIFs yet'), findsOneWidget);
      await tapOn(tester, find.text('Cancel'));
      it.api.gifList = null;
      await openGifs(tester);
      expect(find.textContaining('can’t keep GIFs yet'), findsOneWidget);
    });

    testDesktop('is not there with the switch off or without files', (
      tester,
    ) async {
      it.settings.triesNext = false;
      await it.open(tester);
      expect(find.byTooltip('Add an emoji'), findsNothing);
      expect(it.session.mayOpen(const EmojiPlace()), isFalse);
      it.settings.triesNext = true;
      it.api.serverList = [
        serverWith(held: {'view_channel', 'send_messages'}),
      ];
      it.live.event('access_changed', 102);
      await tester.pumpAndSettle();
      await tapOn(tester, find.byTooltip('Add an emoji'));
      expect(find.text('GIFs'), findsNothing);
      expect(it.session.mayOpen(const EmojiPlace()), isFalse);
    });
  });

  group('one in a message', () {
    Future<void> open(WidgetTester tester) async {
      it.api.contents['f1'] = _gif;
      it.api.post(
        'netcode',
        'Look',
        by: 'tess',
        files: [SharedFile(id: 'f1', name: 'a.gif', size: _gif.length)],
      );
      await it.open(tester);
      await letPicturesLoad(tester);
    }

    ImageStreamCompleter stream(WidgetTester tester) {
      final image = tester
          .widget<Image>(
            find.descendant(
              of: find.byType(FileList),
              matching: find.byType(Image),
            ),
          )
          .image;
      return imageCache.putIfAbsent(image, () => throw StateError('gone'))!;
    }

    testDesktop('moves, and holds still when asked', (tester) async {
      await open(tester);
      allowMotion(tester);
      await tester.pump();
      expect(stream(tester).hasListeners, isTrue);
      await tester.tap(find.byTooltip('Hold still'));
      await tester.pump();
      expect(stream(tester).hasListeners, isFalse);
      await tester.tap(find.byTooltip('Let it move'));
      await tester.pump();
      expect(stream(tester).hasListeners, isTrue);
      allowMotion(tester, isAllowed: false);
    });

    testDesktop('waits while the person is in another app', (tester) async {
      await open(tester);
      allowMotion(tester);
      await tester.pump();
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(stream(tester).hasListeners, isFalse);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(stream(tester).hasListeners, isTrue);
      allowMotion(tester, isAllowed: false);
    });

    testDesktop('follows the settings and the system', (tester) async {
      await open(tester);
      // The system of these tests asks for less motion.
      expect(stream(tester).hasListeners, isFalse);
      allowMotion(tester);
      await tester.pump();
      expect(stream(tester).hasListeners, isTrue);
      it.settings.pictureMotion = PictureMotion.never;
      await tester.pump();
      expect(stream(tester).hasListeners, isFalse);
      await tester.tap(find.byTooltip('Let it move'));
      await tester.pump();
      expect(stream(tester).hasListeners, isTrue);
      allowMotion(tester, isAllowed: false);
    });

    testDesktop('plays once after a press where Null9 is kept light', (
      tester,
    ) async {
      it.settings
        ..triesLater = true
        ..pictureMotion = PictureMotion.always
        ..keepsLight = true;
      await open(tester);
      allowMotion(tester);
      await tester.pump();
      expect(stream(tester).hasListeners, isFalse);
      await tester.tap(find.byTooltip('Play it once'));
      await tester.pump();
      expect(stream(tester).hasListeners, isTrue);
      final again = find.byTooltip('Play it once');
      for (var n = 0; n < 40 && again.evaluate().isEmpty; n++) {
        await letPicturesLoad(tester);
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(again, findsOneWidget);
      expect(stream(tester).hasListeners, isFalse);
      // The person's own choice was only set aside.
      it.settings.keepsLight = false;
      await tester.pump();
      expect(stream(tester).hasListeners, isTrue);
      allowMotion(tester, isAllowed: false);
    });

    testDesktop('has the button when it is open larger', (tester) async {
      await open(tester);
      await tester.tap(find.byType(RawImage).last);
      await tester.pump(const Duration(seconds: 1));
      await letPicturesLoad(tester);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      // The small one behind it has its own.
      expect(find.byTooltip('Let it move'), findsNWidgets(2));
    });
  });

  testWidgets('a frame without a time stays for as long as elsewhere', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final fast = Uint8List.fromList(_gif);
      for (var at = 0; at + 8 < fast.length; at++) {
        // The time stands in the part that begins each frame.
        if (fast[at] == 0x21 && fast[at + 1] == 0xF9 && fast[at + 2] == 4) {
          fast[at + 4] = fast[at + 5] = 0;
        }
      }
      final codec = await openPicture(fast, maxSide: 100);
      expect(
        (await codec.getNextFrame()).duration,
        const Duration(milliseconds: 100),
      );
    });
  });

  group('the page', () {
    final picker = _Picker();

    Future<void> openPage(WidgetTester tester) async {
      await it.openSettings(tester, 'Emoji and GIFs');
      await tapOn(tester, find.text('GIFs'));
      final page = tester.element(find.byType(GifsPage));
      Navigator.of(page)
          .push(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                body: SingleChildScrollView(
                  child: GifsPage(session: it.session, picker: picker),
                ),
              ),
            ),
          )
          .ignore();
      await tester.pumpAndSettle();
      await letPicturesLoad(tester);
    }

    PickedFile file(String name, Uint8List bytes) =>
        (name: name, size: bytes.length, read: (_) => Stream.value(bytes));

    testDesktop('loads only some at a time', (tester) async {
      for (var i = 0; i < 40; i++) {
        it.api.putGif('Rave $i', _gif);
      }
      await openPage(tester);
      expect(find.text('Happy dance'), findsNothing);
      await tapOn(tester, find.text('Show more (11 left)'));
      expect(find.text('Happy dance'), findsOneWidget);
      expect(find.textContaining('Show more'), findsNothing);
    });

    testDesktop('loads none for people who turned that off', (tester) async {
      it.settings.setChoice('pictures.load', false);
      await openPage(tester);
      expect(find.text('Happy dance'), findsOneWidget);
      expect(find.byIcon(Icons.gif_box_outlined), findsWidgets);
      expect(
        tester
            .widgetList<Image>(find.byType(Image))
            .where((image) => image.image is GifPicture),
        isEmpty,
      );
    });

    testDesktop('adds one without the notes in its file', (tester) async {
      await openPage(tester);
      expect(find.textContaining('1 GIF, '), findsOneWidget);
      picker.picked = [file('my_best-move.gif', _gif)];
      await tester.tap(find.text('Add a GIF'));
      await letPicturesLoad(tester);
      await tester.pumpAndSettle();
      expect(find.text('my best move'), findsOneWidget);
      await tester.enterText(field('Name'), 'a/b');
      await tester.pumpAndSettle();
      expect(isEnabled(tester, 'Add'), isFalse);
      await tester.enterText(field('Name'), 'Best move');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(it.api.log, contains('add gif Best move to s1'));
      expect(find.text('Best move'), findsOneWidget);
      expect(
        String.fromCharCodes(it.api.gifFiles['g2']!),
        isNot(contains('SECRET')),
      );
    });

    testDesktop('says why a file does not work', (tester) async {
      await openPage(tester);
      final png = File('test/files/pictures/notes.png').readAsBytesSync();
      picker.picked = [file('a.gif', png)];
      await tester.tap(find.text('Add a GIF'));
      await tester.pumpAndSettle();
      expect(find.textContaining('That is not a GIF'), findsOneWidget);
    });

    testDesktop('renames and removes', (tester) async {
      await openPage(tester);
      await tester.tap(find.byTooltip('Rename ${dance.name}'));
      await tester.pumpAndSettle();
      await tester.enterText(field('Name'), 'Rave');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Remove Rave'));
      await tester.pumpAndSettle();
      expect(find.textContaining('also from the messages'), findsOneWidget);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(it.api.gifList!.all, isEmpty);
      expect(find.textContaining('none yet'), findsOneWidget);
    });

    testDesktop('says when there is no room', (tester) async {
      it.api.gifList = GifList([dance], maxBytes: dance.size);
      await openPage(tester);
      expect(find.text('Add a GIF'), findsNothing);
      expect(find.textContaining('no room for more GIFs'), findsOneWidget);
    });
  });

  test('only a clean GIF that fits is taken', () {
    expect(cleanGif(_gif).length, lessThan(_gif.length));
    final cut = Uint8List.sublistView(_gif, 0, _gif.length - 20);
    final huge = Uint8List.fromList(_gif)..setRange(6, 10, [0, 8, 0, 8]);
    for (final bad in [Uint8List(0), cut, huge]) {
      expect(() => cleanGif(bad), throwsA(isA<PictureProblem>()));
    }
    expect(gifNameFromFile('${'x' * 90}.gif'), 'x' * 60);
    expect(problemWithGifName(''), isNotNull);
    expect(problemWithGifName('ok'), isNull);
    expect(maxGifBytes, 8000000);
  });
}
