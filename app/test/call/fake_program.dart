import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The program at the other end of the pipes.
class FakeProgram implements Process {
  final _input = StreamController<List<int>>();
  final _output = StreamController<List<int>>();
  final _exit = Completer<int>();
  final heard = <Map<String, dynamic>>[];

  /// Whether it confirms what it hears.
  bool answers = true;

  FakeProgram() {
    _input.stream.expand((bytes) => bytes).listen(_hear);
  }

  final _line = <int>[];

  /// The message whose picture arrives now, and how many bytes are still missing.
  Map<String, dynamic>? _drawn;
  int _missing = 0;

  /// The pixels of the newest picture.
  final pixels = <int>[];

  void _hear(int byte) {
    if (_drawn case final message?) {
      pixels.add(byte);
      if (--_missing > 0) return;
      _drawn = null;
      return _take(message);
    }
    if (byte != 0x0a) return _line.add(byte);
    final message = jsonDecode(utf8.decode(_line)) as Map<String, dynamic>;
    _line.clear();
    if (message['do'] case {
      'cover': {
        'picture': {'width': final int width, 'height': final int height},
      },
    }) {
      _drawn = message;
      _missing = width * height * 4;
      pixels.clear();
      return;
    }
    _take(message);
  }

  void _take(Map<String, dynamic> message) {
    heard.add(message);
    if (answers) say({'is': 'done', 'n': message['n']});
  }

  /// What it was told, without the signs of life.
  List<Object?> get commands => [
    for (final message in heard)
      if (message['do'] != 'alive') message['do'],
  ];

  void say(Map<String, Object?> report) => write('${jsonEncode(report)}\n');

  void write(String text) => writeBytes(utf8.encode(text));

  void writeBytes(List<int> bytes) {
    if (!_output.isClosed) _output.add(bytes);
  }

  bool get wasKilled => _exit.isCompleted;

  void end() {
    if (_exit.isCompleted) return;
    _exit.complete(0);
    _output.close();
  }

  @override
  late final IOSink stdin = IOSink(_input);

  @override
  Stream<List<int>> get stdout => _output.stream;

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  Future<int> get exitCode => _exit.future;

  @override
  int get pid => 1;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    expect(signal, ProcessSignal.sigkill);
    end();
    return true;
  }
}
