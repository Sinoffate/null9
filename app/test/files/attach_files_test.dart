import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/files/attach_files.dart';
import 'package:null9/files/file_picker.dart';
import 'package:null9/files/file_settings.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/screenshots/drawing.dart';
import 'package:null9/screenshots/mark_up.dart';
import 'package:null9/picture_words/outgoing_words.dart';
import 'package:null9/picture_words/words_scope.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../fake_settings_store.dart';
import '../screenshots/pictures.dart';

class _FakePicker implements FilePicker {
  List<PickedFile> files = const [];

  @override
  Future<List<PickedFile>> pick() async => files;
}

PickedFile _file(String name, List<int> content, {int? size}) => (
  name: name,
  size: size ?? content.length,
  read: (end) =>
      Stream.value(content.sublist(0, min(end ?? 1 << 40, content.length))),
);

void main() {
  late _FakePicker picker;
  late ValueNotifier<List<OutgoingFile>> files;
  late Settings settings;
  setUp(() {
    picker = _FakePicker();
    files = ValueNotifier(const []);
    settings = Settings(FakeSettingsStore());
  });

  List<String> names() => [for (final file in files.value) file.name];

  Future<void> add(WidgetTester tester, List<PickedFile> picked) async {
    picker.files = picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: FileSettings(
            settings: settings,
            child: Column(
              children: [
                AttachedFiles(files: files),
                AttachButton(
                  files: files,
                  maxFileBytes: 100000,
                  picker: picker,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Add files'));
    await tester.pumpAndSettle();
  }

  final photo = File('test/files/pictures/plain.jpg').readAsBytesSync();
  final phonePhoto = [0, 0, 0, 24, ...'ftypheic'.codeUnits, 0, 0];

  testWidgets('adds files, and takes one out again', (tester) async {
    await add(tester, [
      _file('a.txt', [1]),
      _file('b.txt', [1, 2]),
    ]);
    expect(names(), ['a.txt', 'b.txt']);
    expect(find.text('b.txt, 2 bytes'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove a.txt'));
    await tester.pump();
    expect(names(), ['b.txt']);
    expect(find.textContaining('were taken out'), findsNothing);
  });

  testWidgets('the menu has a time, and what to type for it', (tester) async {
    var added = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: AttachButton(
            files: files,
            maxFileBytes: 100000,
            onAddTime: () => added++,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Add something'));
    await tester.pumpAndSettle();
    expect(find.text('Add files'), findsOneWidget);
    expect(find.text('/time'), findsOneWidget);
    await tester.tap(find.text('Add a time'));
    await tester.pumpAndSettle();
    expect(added, 1);
  });

  testWidgets('says that it took the details out of a photo', (tester) async {
    await add(tester, [_file('a.jpg', photo)]);
    expect(files.value.single.isCleaned, isTrue);
    expect(find.textContaining('were taken out'), findsOneWidget);
    expect(find.textContaining('under a plain name'), findsOneWidget);
    expect(names(), ['photo.jpg']);
    // Which of several photos it is can still be told.
    expect(find.textContaining('a.jpg, '), findsOneWidget);
    expect(find.byTooltip('Remove a.jpg'), findsOneWidget);
  });

  testWidgets('offers no cover for a picture where it can not be said', (
    tester,
  ) async {
    settings
      ..isTestVersion = true
      ..triesLater = true;
    await add(tester, [_file('a.jpg', photo)]);
    expect(find.text('Hide as a spoiler'), findsOneWidget);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: FileSettings(
            settings: settings,
            child: AttachedFiles(files: files, canHide: false),
          ),
        ),
      ),
    );
    expect(find.textContaining('a.jpg, '), findsOneWidget);
    expect(find.text('Hide as a spoiler'), findsNothing);
  });

  group('marking up', () {
    setUp(() {
      settings
        ..isTestVersion = true
        ..triesLater = true;
    });

    testWidgets('puts a new picture in place of the old one', (tester) async {
      await add(tester, [
        _file('a.jpg', photo),
        _file('b.txt', [1]),
      ]);
      expect(find.text('Mark up'), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tester.tap(find.text('Mark up'));
      await settle(tester);
      final page = tester.widget<MarkUp>(find.byType(MarkUp));
      final size = page.drawing.size;
      page.drawing.add(
        Mark(MarkKind.cover, [
          Offset.zero,
          size.bottomRight(Offset.zero),
        ], color: const Color(0xFF000000)),
      );
      await tester.pump();
      await tester.tap(find.text('Done'));
      await settle(tester);
      expect(names(), ['photo.png', 'b.txt']);
      expect(files.value.first.pickedName, 'a.png');
      expect(files.value.first.isCleaned, isTrue);
      final pixels = await tester.runAsync(() async {
        final bytes = await files.value.first.open().expand((b) => b).toList();
        expect(bytes, hasLength(files.value.first.size));
        return readPng(bytes);
      });
      expect(pixels!.isBlack, isTrue);
      expect(pixels.width, size.width);
      // It stays hidden, in the shape it has now.
      expect(files.value.first.isSpoiler, isTrue);
      expect(files.value.first.shape, (
        width: size.width.round(),
        height: size.height.round(),
      ));
    });

    testWidgets('changes nothing if nothing was drawn', (tester) async {
      await add(tester, [_file('a.jpg', photo)]);
      final before = files.value.single;
      for (final way in ['Done', 'Cancel']) {
        await tester.tap(find.text('Mark up'));
        await settle(tester);
        await tester.tap(find.text(way));
        await settle(tester);
        expect(find.byType(MarkUp), findsNothing);
        expect(files.value.single, before);
      }
    });

    testWidgets('says so if it is no picture', (tester) async {
      await add(tester, [
        _file('a.jpg', [0xFF, 0xD8, 1]),
      ]);
      await tester.tap(find.text('Add it anyway'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mark up'));
      await settle(tester);
      expect(find.text("a.jpg can't be marked up."), findsOneWidget);
    });

    testWidgets('is not there while the switch is off', (tester) async {
      settings.triesLater = false;
      await add(tester, [_file('a.jpg', photo)]);
      expect(find.text('Mark up'), findsNothing);
    });
  });

  testWidgets('leaves photos alone when the person chose that', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(body: FilesPage(settings: settings)),
      ),
    );
    await tester.tap(find.text('Take details out of photos you send'));
    await add(tester, [_file('a.jpg', photo), _file('b.heic', phonePhoto)]);
    expect(names(), ['a.jpg', 'b.heic']);
    expect(files.value.first.size, photo.length);
  });

  testWidgets('asks before it adds a photo that it can not clean', (
    tester,
  ) async {
    await add(tester, [
      _file('a.heic', phonePhoto),
      _file('b.txt', [1]),
    ]);
    expect(find.textContaining('details out of a.heic'), findsOneWidget);
    await tester.tap(find.text('Leave it out'));
    await tester.pumpAndSettle();
    expect(names(), ['b.txt']);

    await add(tester, [_file('a.heic', phonePhoto)]);
    await tester.tap(find.text('Add it anyway'));
    await tester.pumpAndSettle();
    expect(names(), ['b.txt', 'a.heic']);
  });

  testWidgets('says why it left files out, and adds the rest', (tester) async {
    await add(tester, [
      _file('empty.txt', []),
      _file('huge.zip', [], size: 100001),
      (
        name: 'gone.txt',
        size: 1,
        read: (_) => Stream.error(const FileSystemException('gone')),
      ),
      for (var n = 0; n < 11; n++) _file('$n.txt', [1]),
    ]);
    expect(names(), hasLength(10));
    expect(
      find.text(
        'empty.txt is empty.\n'
        'huge.zip is too large. This server takes files of up to 100 KB.\n'
        'gone.txt could not be read.\n'
        'A message can hold 10 files.',
      ),
      findsOneWidget,
    );
  });

  group('words in a picture', () {
    late Completer<String> read;
    late List<List<int>> asked;
    setUp(() {
      asked = [];
      settings
        ..isTestVersion = true
        ..triesLater = true;
    });

    OutgoingFile file(String name) =>
        OutgoingFile(name: name, size: 1, open: () => Stream.value([7]));

    Future<void> show(WidgetTester tester, {String? place = 'netcode'}) {
      // Here and not before, because the test has a clock of its own.
      read = Completer();
      return tester.pumpWidget(
        MaterialApp(
          theme: Palette.of(Look.standard).theme,
          home: Scaffold(
            body: FileSettings(
              settings: settings,
              child: WordsScope(
                reader: WordsReader((file) {
                  asked.add(file);
                  return read.future;
                }),
                child: AttachedFiles(files: files, wordsFor: place),
              ),
            ),
          ),
        ),
      );
    }

    /// A ring turns while it reads, so nothing ever settles by itself.
    Future<void> settle(WidgetTester tester) async {
      for (var turn = 0; turn < 5; turn++) {
        await tester.pump();
      }
    }

    testWidgets('shows them, takes them out and puts them back', (
      tester,
    ) async {
      final picture = file('a.png');
      files.value = [picture, file('notes.pdf')];
      await show(tester);
      await settle(tester);
      expect(find.text('Reading'), findsOneWidget);
      expect(asked, [
        [7],
      ]);

      read.complete('Route test\nRetry');
      await settle(tester);
      expect(find.text('Reading'), findsNothing);
      expect(find.text('Words, 3'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Words in this picture, 3. a.png'),
        findsOneWidget,
      );
      // It opens nothing by itself.
      expect(find.text('Route test\nRetry'), findsNothing);

      await tester.tap(find.text('Words, 3'));
      await tester.pump();
      expect(find.text('Words in this picture'), findsOneWidget);
      expect(find.text('Route test\nRetry'), findsOneWidget);
      expect(
        find.text(
          'With them, a search in netcode finds this picture. Your device read '
          'them.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Take the words out'));
      await tester.pump();
      expect(picture.words!.toSend, '');
      expect(find.text('Route test\nRetry'), findsNothing);

      await tester.tap(find.text('Put the words back'));
      await tester.pump();
      expect(picture.words!.toSend, 'Route test\nRetry');
      expect(find.text('Words, 3'), findsOneWidget);
    });

    testWidgets('has no button when there is nothing to read', (tester) async {
      files.value = [file('a.png')];
      await show(tester);
      await settle(tester);
      read.complete('');
      await settle(tester);
      expect(find.textContaining('Words'), findsNothing);
      expect(find.text('Mark up'), findsOneWidget);
      expect(find.text('Reading'), findsNothing);
    });

    testWidgets('reads a changed picture again', (tester) async {
      files.value = [file('a.png')];
      await show(tester);
      await settle(tester);
      read.complete('my password');
      await settle(tester);
      final covered = OutgoingFile(
        name: 'a.png',
        size: 1,
        open: () => Stream.value([8]),
      );
      read = Completer()..complete('covered');
      files.value = [covered];
      await settle(tester);
      expect(asked.last, [8]);
      expect(covered.words!.toSend, 'covered');
    });

    testWidgets('are not read where nobody wants that', (tester) async {
      final picture = file('a.png');
      files.value = [picture];
      // A private chat, whose server can't have them.
      await show(tester, place: null);
      expect(picture.words, isNull);

      settings.triesLater = false;
      await show(tester);
      expect(picture.words, isNull);

      settings
        ..triesLater = true
        ..setChoice('pictures.words', false);
      await tester.pump();
      expect(picture.words, isNull);
      expect(asked, isEmpty);

      settings.setChoice('pictures.words', null);
      await tester.pump();
      expect(picture.words, isNotNull);
      // Turned off again before it is sent.
      settings.setChoice('pictures.words', false);
      await tester.pump();
      expect(picture.words, isNull);
    });

    testWidgets('are not read in a GIF that the server has already', (
      tester,
    ) async {
      final gif = OutgoingFile(
        name: 'wave.gif',
        size: 1,
        gifId: 'g1',
        open: () => Stream.value([7]),
      );
      files.value = [gif];
      await show(tester);
      await settle(tester);
      expect(gif.words, isNull);
      expect(asked, isEmpty);
    });

    testWidgets('have a setting where the app can read', (tester) async {
      Future<void> page({required bool canRead}) => tester.pumpWidget(
        MaterialApp(
          theme: Palette.of(Look.standard).theme,
          home: WordsScope(
            reader: canRead ? WordsReader((_) async => '') : null,
            child: Scaffold(body: FilesPage(settings: settings)),
          ),
        ),
      );
      const title = 'Read the words in pictures that I send';
      await page(canRead: false);
      expect(find.text(title), findsNothing);
      await page(canRead: true);
      await tester.tap(find.text(title));
      await tester.pump();
      expect(settings.choice<bool>('pictures.words'), isFalse);
      settings.triesLater = false;
      await tester.pump();
      expect(find.text(title), findsNothing);
    });
  });
}
