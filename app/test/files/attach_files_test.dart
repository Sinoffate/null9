import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/files/attach_files.dart';
import 'package:null9/files/file_picker.dart';
import 'package:null9/files/file_settings.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../fake_settings_store.dart';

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
}
