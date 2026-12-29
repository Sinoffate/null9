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
    _input.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final message = jsonDecode(line) as Map<String, dynamic>;
          heard.add(message);
          if (answers) say({'is': 'done', 'n': message['n']});
        });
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
