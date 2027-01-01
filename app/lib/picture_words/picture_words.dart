import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../files/image_check.dart';
import '../files/shared_picture.dart';

/// Starts a program that belongs to the app.
typedef StartProgram = Future<Process> Function(String program);

/// Reads the words in a picture, on this device, so that people can find it later.
///
/// The app opens the picture itself and hands only grey pixels to a program that can reach
/// nothing. See `app/words_part/README.md`.
class PictureWords {
  const PictureWords({
    required this.program,
    this.start = _start,
    this.patience = const Duration(seconds: 3),
  });

  /// Where the program is, next to the app itself. We never look for it anywhere else. Null
  /// where the app comes without it, as on Android.
  static String? installed() {
    if (!Platform.isLinux && !Platform.isWindows) return null;
    final name = Platform.isWindows ? 'null9-words.exe' : 'null9-words';
    final program = File(
      '${File(Platform.resolvedExecutable).parent.path}/$name',
    );
    return program.existsSync() ? program.path : null;
  }

  final String program;
  final StartProgram start;

  /// How long [read] takes at most.
  final Duration patience;

  /// The most pixels that the program takes, and a few less, because sides are rounded.
  static const mostPixels = 16700000;

  /// The longest side that it takes.
  static const longestSide = 16000;

  /// The most bytes that it answers with: 8,000 characters and their size.
  static const _longestAnswer = 4 + 8000 * 4;

  /// How many pixels turn grey before the app may draw again.
  static const _atOnce = 1 << 18;

  /// The words in [file], line by line, as plain text from a stranger. Empty if there are none,
  /// and also if anything went wrong or took too long. It never says why, and never throws. In a
  /// moving picture, only the first frame is read.
  Future<String> read(Uint8List file, {ui.Locale? language}) async {
    final run = _Run(this);
    try {
      final tag = language ?? ui.PlatformDispatcher.instance.locale;
      return await run.words(file, tag.toLanguageTag()).timeout(patience);
    } on Object {
      return '';
    } finally {
      run.end();
    }
  }

  static Future<Process> _start(String program) => Process.start(
    program,
    const [],
    environment: {
      // Windows can't start and lock the program without them.
      for (final name in const ['LOCALAPPDATA', 'SystemRoot'])
        name: ?Platform.environment[name],
    },
    includeParentEnvironment: false,
  );
}

/// One picture on its way to the program.
class _Run {
  _Run(this._words);

  final PictureWords _words;
  Process? _process;
  bool _isOver = false;

  Future<String> words(Uint8List file, String language) async {
    final image = await _open(file);
    try {
      final pixels = await image.toByteData();
      if (pixels == null) throw const NotAPicture();
      _checkTime();
      final process = await _words.start(_words.program);
      _process = process;
      // The time may have run out while it started.
      if (_isOver) end();
      _checkTime();
      // It can end while we write.
      process.stdin.done.ignore();
      process.stderr.drain<void>().ignore();
      final answer = _read(process.stdout);
      answer.ignore();
      await _send(
        process.stdin,
        language,
        image.width,
        image.height,
        pixels.buffer.asUint8List(),
      );
      return await answer;
    } finally {
      image.dispose();
    }
  }

  /// Ends the program, and with it the locked half.
  void end() {
    _isOver = true;
    _process?.kill(ProcessSignal.sigkill);
  }

  void _checkTime() {
    if (_isOver) throw TimeoutException(null);
  }

  Future<ui.Image> _open(Uint8List file) async {
    final facts = readImageFacts(file);
    if (facts == null || !isSafeToDecode(facts)) throw const NotAPicture();
    final (:width, :height, format: _) = facts;
    final smaller = sqrt(PictureWords.mostPixels / (width * height));
    final codec = await openPicture(
      file,
      maxSide: min(
        PictureWords.longestSide,
        (max(width, height) * smaller).floor(),
      ),
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  Future<void> _send(
    IOSink to,
    String language,
    int width,
    int height,
    Uint8List pixels,
  ) async {
    final tag = ascii.encode(language);
    final sizes = ByteData(8)
      ..setUint32(0, width, Endian.little)
      ..setUint32(4, height, Endian.little);
    to
      ..add([tag.length, ...tag])
      ..add(sizes.buffer.asUint8List());
    final count = width * height;
    for (var from = 0; from < count; from += PictureWords._atOnce) {
      _checkTime();
      to.add(_grey(pixels, from, min(from + PictureWords._atOnce, count)));
      await to.flush();
    }
    await to.close();
  }

  /// As bright as each pixel looks on white paper. The colors of clear pixels are already
  /// darker, which is how Flutter hands them out.
  static Uint8List _grey(Uint8List pixels, int from, int to) {
    final grey = Uint8List(to - from);
    for (var i = 0, at = from * 4; i < grey.length; i++, at += 4) {
      final light =
          77 * pixels[at] + 150 * pixels[at + 1] + 29 * pixels[at + 2];
      grey[i] = min(255, (light >> 8) + 255 - pixels[at + 3]);
    }
    return grey;
  }

  /// The size of the words and the words, and nothing else.
  Future<String> _read(Stream<List<int>> from) async {
    final all = BytesBuilder(copy: false);
    await for (final part in from) {
      all.add(part);
      if (all.length > PictureWords._longestAnswer) {
        throw const FormatException();
      }
    }
    final bytes = all.takeBytes();
    if (bytes.length < 4 ||
        ByteData.sublistView(bytes).getUint32(0, Endian.little) !=
            bytes.length - 4) {
      throw const FormatException();
    }
    return utf8.decode(Uint8List.sublistView(bytes, 4));
  }
}
