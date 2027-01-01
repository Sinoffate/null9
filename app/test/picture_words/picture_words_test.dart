import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/picture_words/outgoing_words.dart';
import 'package:null9/picture_words/picture_words.dart';

/// Stands in for the program. It has the request once its input is closed.
class _FakeProgram implements Process {
  _FakeProgram({this.answer = const []}) {
    _input.stream.listen(
      _heard.add,
      onDone: () {
        if (answer case final answer?) {
          _output.add(answer);
          _output.close();
        }
      },
    );
  }

  /// Null for a program that never says anything.
  final List<int>? answer;
  final _input = StreamController<List<int>>();
  final _output = StreamController<List<int>>();
  final _heard = BytesBuilder();
  bool wasKilled = false;
  int starts = 0;

  Uint8List get heard => _heard.toBytes();

  @override
  late final IOSink stdin = IOSink(_input);

  @override
  Stream<List<int>> get stdout => _output.stream;

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  Future<int> get exitCode => Completer<int>().future;

  @override
  int get pid => 1;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) =>
      wasKilled = signal == ProcessSignal.sigkill;
}

List<int> _answer(String words, {int more = 0}) {
  final bytes = utf8.encode(words);
  final size = ByteData(4)..setUint32(0, bytes.length + more, Endian.little);
  return [...size.buffer.asUint8List(), ...bytes];
}

/// A PNG with these colors, given as in [ui.PixelFormat.rgba8888].
Future<Uint8List> _png(int width, int height, Uint8List colors) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(colors);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: width,
    height: height,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final codec = await descriptor.instantiateCodec();
  final image = (await codec.getNextFrame()).image;
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Uint8List small;

  setUpAll(() async {
    // Black, white, green and clear.
    const colors = [
      [0, 0, 0, 255],
      [255, 255, 255, 255],
      [0, 255, 0, 255],
      [0, 0, 0, 0],
    ];
    small = await _png(
      2,
      2,
      Uint8List.fromList([for (final color in colors) ...color]),
    );
  });

  Future<String> read(
    _FakeProgram program,
    Uint8List file, {
    Duration patience = const Duration(seconds: 3),
  }) => PictureWords(
    program: 'words',
    start: (_) async {
      program.starts++;
      return program;
    },
    patience: patience,
  ).read(file, language: const ui.Locale('de', 'AT'));

  test('hands over the language, the size and grey pixels, no more', () async {
    final program = _FakeProgram(answer: _answer('Übung\nmacht'));
    expect(await read(program, small), 'Übung\nmacht');
    expect(program.heard, [
      5, ...ascii.encode('de-AT'), //
      2, 0, 0, 0, 2, 0, 0, 0,
      0, 255, 149, 255,
    ]);
    expect(program.wasKilled, isTrue);
  });

  test('has no words when the program says nothing or nonsense', () async {
    for (final answer in [
      <int>[],
      [1, 0, 0],
      _answer('half', more: 1),
      _answer('more', more: -1),
      [2, 0, 0, 0, 0xC3, 0x28],
      _answer('a' * 40000),
    ]) {
      expect(await read(_FakeProgram(answer: answer), small), '');
    }
  });

  test('ends a program that takes too long', () async {
    final program = _FakeProgram(answer: null);
    const patience = Duration(milliseconds: 100);
    expect(await read(program, small, patience: patience), '');
    expect(program.wasKilled, isTrue);
  });

  test('ends a program that starts too late', () async {
    final program = _FakeProgram();
    final starting = Completer<Process>();
    final words = PictureWords(
      program: 'words',
      start: (_) => starting.future,
      patience: const Duration(milliseconds: 100),
    );
    expect(await words.read(small), '');
    starting.complete(program);
    await pumpEventQueue();
    expect(program.wasKilled, isTrue);
    expect(program.heard, isEmpty);
  });

  test('has no words when the program does not start', () async {
    const words = PictureWords(program: '/does/not/exist/null9-words');
    expect(await words.read(small), '');
  });

  test('starts nothing for a file that is no safe picture', () async {
    final huge = Uint8List.fromList(small);
    ByteData.sublistView(huge)
      ..setUint32(16, 60000)
      ..setUint32(20, 60000);
    for (final file in [Uint8List(0), utf8.encode('hello'), huge]) {
      final program = _FakeProgram(answer: _answer('words'));
      expect(await read(program, Uint8List.fromList(file)), '');
      expect(program.starts, 0);
    }
  });

  test('hands over whole pixels at most for a damaged picture', () async {
    // It says that it is a little larger than it is.
    final liar = Uint8List.fromList(small);
    ByteData.sublistView(liar).setUint32(20, 3);
    final half = Uint8List.sublistView(small, 0, 40);
    for (final file in [liar, Uint8List.fromList(half)]) {
      final program = _FakeProgram(answer: _answer('words'));
      final words = await read(program, file);
      // Flutter refuses both. On Windows it then asks the system's own decoder, which can
      // open a damaged picture. Then the size must still be the one of the pixels.
      if (!Platform.isWindows || program.starts == 0) {
        expect(words, '');
        expect(program.starts, 0);
        continue;
      }
      final heard = program.heard;
      final sizes = ByteData.sublistView(heard, 1 + heard[0]);
      final width = sizes.getUint32(0, Endian.little);
      final height = sizes.getUint32(4, Endian.little);
      expect(width, 2);
      expect(height, inInclusiveRange(1, 3));
      expect(sizes.lengthInBytes, 8 + width * height);
    }
  });

  test('makes a large picture small enough for the program', () async {
    final program = _FakeProgram(answer: _answer(''));
    // More pixels than it takes, on sides that don't divide well.
    const width = 5003, height = 4001;
    final file = await _png(width, height, Uint8List(width * height * 4));
    await read(program, file, patience: const Duration(seconds: 30));
    final sizes = ByteData.sublistView(program.heard, 6);
    final pixels =
        sizes.getUint32(0, Endian.little) * sizes.getUint32(4, Endian.little);
    expect(pixels, lessThanOrEqualTo(1 << 24));
    expect(pixels, greaterThan(16000000));
    expect(program.heard.length, 14 + pixels);
  });

  // app/words_part/README.md says how to build it.
  final real = Platform.environment['NULL9_WORDS_PART'];
  group('with the real program', () {
    /// A picture with three lines of text, or with the middle one covered.
    Future<Uint8List> lines({bool isCovered = false}) {
      final file = File('words_part/tests/pictures/light.pgm');
      final bytes = file.readAsBytesSync();
      final [_, width, height, ...] = ascii
          .decode(Uint8List.sublistView(bytes, 0, 15))
          .split(RegExp(r'\s+'))
          .map((part) => int.tryParse(part) ?? 0)
          .toList();
      final pixels = bytes.sublist(bytes.length - width * height);
      if (isCovered) {
        pixels.fillRange(width * (height ~/ 3), width * (height * 2 ~/ 3), 0);
      }
      return _png(
        width,
        height,
        Uint8List.fromList([
          for (final grey in pixels) ...[grey, grey, grey, 255],
        ]),
      );
    }

    test('reads a picture', () async {
      expect(
        await PictureWords(program: real!).read(await lines()),
        'Raid starts tonight at 20:30\n'
        'Bring healing potions and a torch\n'
        'error 4071: connection refused',
      );
    });

    test('finds nothing of what was covered before sending', () async {
      final picture = await lines(isCovered: true);
      final words = OutgoingWords(
        WordsReader(PictureWords(program: real!).read),
        OutgoingFile(
          name: 'a.png',
          size: picture.length,
          open: () => Stream.value(picture),
        ),
      );
      await words.settled;
      expect(words.toSend, contains('Raid starts tonight'));
      expect(words.toSend, contains('connection refused'));
      for (final covered in ['healing', 'potions', 'torch']) {
        expect(words.toSend, isNot(contains(covered)));
      }
    });
  }, skip: real == null ? 'needs the program' : false);
}
