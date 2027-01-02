import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/files/file_list.dart';
import 'package:null9/files/file_names.dart';
import 'package:null9/files/file_saver.dart';
import 'package:null9/files/file_settings.dart';
import 'package:null9/files/shared_picture.dart';
import 'package:null9/picture_words/sent_words.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../fake_null9_api.dart';
import '../fake_settings_store.dart';

/// Saves into a folder of its own, as if the person had picked it.
class _FakeSaver implements FileSaver {
  _FakeSaver() {
    addTearDown(() => folder.deleteSync(recursive: true));
  }

  final folder = Directory.systemTemp.createTempSync('null9-test');
  bool isPicked = true;
  Exception? failure;

  File get saved => File('${folder.path}/saved');

  @override
  Future<bool> save(String name, Future<void> Function(File) download) async {
    if (failure case final failure?) throw failure;
    if (isPicked) await download(saved);
    return isPicked;
  }
}

Uint8List _picture(String name) =>
    File('test/files/pictures/$name').readAsBytesSync();

void main() {
  test('says how large a file is', () {
    expect(
      [1, 999, 1000, 9949, 9950, 999499, 999500, 25000000].map(sizeText),
      [
        '1 byte',
        '999 bytes',
        '1.0 KB',
        '9.9 KB',
        '10 KB',
        '999 KB',
        '1.0 MB',
      ].followedBy(['25 MB']),
    );
  });

  test('counts files', () {
    expect([1, 2, 999, 4912, 1234567].map(filesText), [
      '1 file',
      '2 files',
      '999 files',
      '4,912 files',
      '1,234,567 files',
    ]);
  });

  group('opening a picture', () {
    testWidgets('draws it no larger than asked', (tester) async {
      await tester.runAsync(() async {
        for (final name in ['plain.jpg', 'notes.png', 'lossy.webp']) {
          final codec = await openPicture(_picture(name), maxSide: 24);
          final frame = await codec.getNextFrame();
          expect((frame.image.width, frame.image.height), (24, 16));
          final whole = await openPicture(_picture(name), maxSide: 1000);
          expect((await whole.getNextFrame()).image.width, 48);
        }
      });
    });

    testWidgets('keeps an animation moving', (tester) async {
      await tester.runAsync(() async {
        final codec = await openPicture(_picture('moving.gif'), maxSide: 100);
        expect(codec.frameCount, greaterThan(1));
      });
    });

    testWidgets('refuses what is damaged or something else', (tester) async {
      await tester.runAsync(() async {
        final whole = _picture('notes.png');
        final broken = [
          Uint8List(0),
          Uint8List.fromList('<svg/>'.codeUnits),
          Uint8List.sublistView(whole, 0, 33),
        ];
        for (final bytes in broken) {
          await expectLater(() async {
            final codec = await openPicture(bytes, maxSide: 100);
            await codec.getNextFrame();
          }(), throwsA(isA<Exception>()));
        }
      });
    });
  });

  group('in a message', () {
    late FakeNull9Api api;
    late _FakeSaver saver;
    setUp(() {
      api = FakeNull9Api();
      saver = _FakeSaver();
      imageCache
        ..clear()
        ..clearLiveImages();
    });

    SharedFile file(
      String name, {
      int size = 1200,
      bool hasWords = false,
      PictureShape? spoiler,
    }) => SharedFile(
      id: name,
      name: name,
      size: size,
      hasWords: hasWords,
      spoiler: spoiler,
    );

    Future<void> show(
      WidgetTester tester,
      List<SharedFile> files, {
      bool loadsPictures = true,
      bool isSmall = false,
      bool triesLater = false,
      SentWords? words,
    }) async {
      final settings = Settings(FakeSettingsStore())
        ..isTestVersion = true
        ..triesLater = triesLater;
      if (!loadsPictures) {
        await tester.pumpWidget(
          MaterialApp(
            theme: Palette.of(Look.standard).theme,
            home: Scaffold(body: FilesPage(settings: settings)),
          ),
        );
        await tester.tap(find.text('Load pictures by themselves'));
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.of(Look.standard).theme,
          home: Scaffold(
            body: FileSettings(
              settings: settings,
              child: isSmall
                  ? FileNames(api: api, files: files)
                  : FileList(
                      api: api,
                      files: files,
                      author: 'Tess',
                      saver: saver,
                      words: words,
                    ),
            ),
          ),
        ),
      );
    }

    /// Decoding happens outside of the test's own clock.
    Future<void> settle(WidgetTester tester) async {
      for (var turn = 0; turn < 10; turn++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
    }

    Finder picture(String name) =>
        find.bySemanticsLabel('Picture $name. Open larger');

    testWidgets('names a voice message by its length where room is small', (
      tester,
    ) async {
      await show(tester, [file('voice-message-1m05s.ogg')], isSmall: true);
      expect(find.text('Voice message, 1 minute 5 seconds'), findsOneWidget);
      expect(find.textContaining('.ogg'), findsNothing);
    });

    testWidgets('a hidden picture is not loaded before the press', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final hidden = file('ghost.png', spoiler: (width: 1600, height: 900));
      await show(tester, [hidden], triesLater: true);
      expect(find.text('Spoiler, 1.2 KB'), findsOneWidget);
      expect(find.textContaining('ghost'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('ghost')), findsNothing);
      expect(find.byType(Image), findsNothing);
      expect(api.log.where((what) => what.contains('ghost')), isEmpty);
      expect(
        tester.getSize(
          find
              .ancestor(
                of: find.text('Show the picture'),
                matching: find.byType(Container),
              )
              .first,
        ),
        const Size(400, 225),
      );

      await tester.tap(find.text('Show the picture'));
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.text('Hide'));
      await tester.pump();
      expect(find.byType(Image), findsNothing);
      handle.dispose();
    });

    testWidgets('a hidden picture keeps its shape on a phone', (tester) async {
      tester.view
        ..physicalSize = const Size(320, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await show(tester, [
        file('a.png', spoiler: (width: 1600, height: 800)),
      ], triesLater: true);
      expect(
        tester.getSize(
          find
              .ancestor(
                of: find.text('Show the picture'),
                matching: find.byType(Container),
              )
              .first,
        ),
        const Size(320, 160),
      );
    });

    testWidgets('a wrong shape breaks nothing', (tester) async {
      await show(tester, [
        file('a.png', spoiler: (width: 1, height: 16384)),
        file('b.png', spoiler: (width: 16384, height: 1)),
      ], triesLater: true);
      expect(tester.takeException(), isNull);
      expect(find.text('Show the picture'), findsNWidgets(2));
    });

    testWidgets('without the switch, a hidden picture shows', (tester) async {
      await show(tester, [file('ghost.png', spoiler: (width: 16, height: 9))]);
      expect(find.text('Show the picture'), findsNothing);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('names other files and does not load them', (tester) async {
      await show(tester, [file('notes.pdf'), file('huge.png', size: 30000000)]);
      await settle(tester);
      expect(find.text('notes.pdf'), findsOneWidget);
      expect(find.text('1.2 KB'), findsOneWidget);
      expect(find.text('30 MB'), findsOneWidget);
      expect(api.log, isEmpty);
    });

    testWidgets('shows a picture, and opens it larger by keyboard', (
      tester,
    ) async {
      api.contents['a.PNG'] = _picture('notes.png');
      await show(tester, [file('a.PNG')]);
      await settle(tester);
      expect(picture('a.PNG'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await settle(tester);
      expect(find.bySemanticsLabel('Picture a.PNG'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Close'), findsNothing);
    });

    testWidgets('says until when a file is there, and when it is gone', (
      tester,
    ) async {
      SharedFile film(String name, {DateTime? loadBy, bool isGone = false}) =>
          SharedFile(
            id: name,
            name: name,
            size: 26000000,
            loadBy: loadBy,
            isGone: isGone,
          );
      final past = DateTime.now().subtract(const Duration(days: 1));
      await show(tester, [
        film('new', loadBy: DateTime(2999, 1, 29)),
        film('old', loadBy: past),
        film('gone.png', loadBy: past, isGone: true),
      ]);
      expect(find.textContaining('Save it before 29 January'), findsOneWidget);
      expect(find.textContaining('Another device may have'), findsOneWidget);
      expect(find.text('26 MB. No longer on the server'), findsOneWidget);
      expect(find.byTooltip('Save old'), findsOneWidget);
      expect(find.byTooltip('Save gone.png'), findsNothing);
    });

    testWidgets('saves a file where the person wants it', (tester) async {
      api.contents['notes.pdf'] = [1, 2, 3];
      await show(tester, [file('notes.pdf')]);
      await tester.tap(find.byTooltip('Save notes.pdf'));
      await tester.pumpAndSettle();
      expect(find.text('notes.pdf is saved.'), findsOneWidget);
      expect(saver.saved.readAsBytesSync(), [1, 2, 3]);
    });

    testWidgets('says nothing when the person picks no place', (tester) async {
      saver.isPicked = false;
      await show(tester, [file('notes.pdf')]);
      await tester.tap(find.byTooltip('Save notes.pdf'));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byTooltip('Save notes.pdf'), findsOneWidget);
      expect(api.log, isEmpty);
    });

    testWidgets('says why a file was not saved', (tester) async {
      await show(tester, [file('notes.pdf')]);
      await tester.tap(find.byTooltip('Save notes.pdf'));
      await tester.pumpAndSettle();
      expect(find.textContaining('was not saved. Not found.'), findsOneWidget);

      saver.failure = const FileSystemException('full');
      await tester.tap(find.byTooltip('Save notes.pdf'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.textContaining('could not be saved there'), findsOneWidget);
    });

    group('with words', () {
      SentWords words({bool isOwn = false, Set<String> found = const {}}) =>
          (api: api, isOwn: isOwn, found: found);
      setUp(() {
        api
          ..contents['a.png'] = _picture('notes.png')
          ..words['a.png'] = 'Route test\nhttps://example.com';
      });
      Finder spoken() =>
          find.bySemanticsLabel('Picture a.png, with words. Open larger');

      testWidgets('reads them out from its menu', (tester) async {
        await show(
          tester,
          [file('a.png', hasWords: true)],
          triesLater: true,
          words: words(),
        );
        await settle(tester);
        expect(find.text('Found in a picture'), findsNothing);
        await tester.tap(spoken(), buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        expect(find.text('Save the picture'), findsOneWidget);
        await tester.tap(find.text('Words in this picture'));
        await tester.pumpAndSettle();
        expect(find.text('Route test\nhttps://example.com'), findsOneWidget);
        expect(
          find.text(
            'Null9 on Tess\'s device read them. They can be wrong, so look at '
            'the picture.',
          ),
          findsOneWidget,
        );
        expect(find.text('Take the words out'), findsNothing);
      });

      testWidgets('saves from its menu', (tester) async {
        await show(
          tester,
          [file('a.png', hasWords: true)],
          triesLater: true,
          words: words(),
        );
        await settle(tester);
        await tester.tap(spoken(), buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save the picture'));
        await tester.pumpAndSettle();
        expect(find.text('a.png is saved.'), findsOneWidget);
      });

      testWidgets('lets the sender take them out, by keyboard too', (
        tester,
      ) async {
        await show(
          tester,
          [file('a.png', hasWords: true)],
          triesLater: true,
          words: words(isOwn: true),
        );
        await settle(tester);
        await tester.tap(spoken());
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Words in this picture'));
        await tester.pumpAndSettle();
        api.failure = ApiException.offline;
        await tester.tap(find.text('Take the words out'));
        await tester.pumpAndSettle();
        expect(find.textContaining('did not answer'), findsOneWidget);
        expect(api.words, isNotEmpty);
        api.failure = null;
        await tester.tap(find.text('Take the words out'));
        await tester.pumpAndSettle();
        expect(api.words, isEmpty);
        expect(find.text('Words in this picture'), findsNothing);
      });

      testWidgets('says that the search found it there', (tester) async {
        await show(
          tester,
          [file('a.png', hasWords: true), file('b.pdf')],
          triesLater: true,
          words: words(found: {'a.png'}),
        );
        await settle(tester);
        expect(find.text('Found in a picture'), findsOneWidget);
        expect(spoken(), findsOneWidget);
      });

      testWidgets('shows nothing of it before its time', (tester) async {
        await show(tester, [
          file('a.png', hasWords: true),
        ], words: words(found: {'a.png'}));
        await settle(tester);
        expect(find.text('Found in a picture'), findsNothing);
        expect(picture('a.png'), findsOneWidget);
        await tester.tap(picture('a.png'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Words in this picture'), findsNothing);
      });
    });

    testWidgets('says when something only calls itself a picture', (
      tester,
    ) async {
      api.contents['a.png'] = 'hello'.codeUnits;
      await show(tester, [file('a.png')]);
      await settle(tester);
      expect(find.textContaining('can’t be shown'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('says when a picture is cut off halfway', (tester) async {
      final whole = _picture('notes.png');
      api.contents['a.png'] = whole.sublist(0, whole.length ~/ 2);
      await show(tester, [file('a.png')]);
      await settle(tester);
      expect(picture('a.png'), findsNothing);
      expect(find.textContaining('can’t be shown'), findsOneWidget);
    });

    testWidgets('tries again after a failure', (tester) async {
      api
        ..contents['a.png'] = _picture('notes.png')
        ..failure = ApiException.offline;
      await show(tester, [file('a.png')]);
      await settle(tester);
      expect(find.textContaining('did not answer'), findsOneWidget);

      api.failure = null;
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(picture('a.png'), findsOneWidget);
    });

    testWidgets('waits to be asked when that is what the person wants', (
      tester,
    ) async {
      api.contents['a.png'] = _picture('notes.png');
      await show(tester, [file('a.png')], loadsPictures: false);
      await settle(tester);
      expect(api.log, isEmpty);
      await tester.tap(find.text('Show'));
      await settle(tester);
      expect(picture('a.png'), findsOneWidget);
    });

    testWidgets('shows a small picture, and the names of the rest', (
      tester,
    ) async {
      api.contents['a.png'] = _picture('notes.png');
      api.contents['b.png'] = _picture('notes.png').sublist(0, 60);
      final files = [file('a.png'), file('b.png'), file('notes.pdf')];
      await show(tester, files, isSmall: true);
      await settle(tester);
      final small = find.bySemanticsLabel('Picture a.png');
      expect(small, findsOneWidget);
      expect(tester.getSize(small).longestSide, lessThanOrEqualTo(96));
      expect(find.text('b.png'), findsOneWidget);
      expect(find.text('notes.pdf'), findsOneWidget);
    });

    testWidgets('says that a file was cleared, and loads nothing', (
      tester,
    ) async {
      await show(tester, const [
        SharedFile(id: 'f1', name: 'raid.png', size: 96000000, isCleared: true),
      ]);
      await settle(tester);
      expect(find.text('This file was cleared to save space'), findsOneWidget);
      expect(find.text('raid.png, 96 MB'), findsOneWidget);
      expect(api.log, isEmpty);
    });

    testWidgets('loads no small picture unless the person wants that', (
      tester,
    ) async {
      final files = [file('a.png')];
      await show(tester, files, loadsPictures: false, isSmall: true);
      await settle(tester);
      expect(api.log, isEmpty);
      expect(find.text('a.png'), findsOneWidget);
    });
  });
}
