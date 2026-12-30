// Connects two devices in one program directly. See ../README.md.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/direct_connection/direct_connection.dart';
import 'package:null9/direct_connection/setup_message.dart';

/// Two devices, and the server that passes on what they tell each other.
class _Pair {
  late final DirectConnection ours;
  final theirs = Completer<DirectConnection>();
  final passedOn = <SetupMessage>[];

  /// What the server changes. With null, it passes nothing on.
  String? Function(String data) server = (data) => data;

  final _early = <SetupMessage>[];
  DirectConnection? _ours;

  Future<void> start() async {
    addTearDown(() async {
      await ours.close();
      if (theirs.isCompleted) await (await theirs.future).close();
    });
    ours = await DirectConnection.start(server: '127.0.0.1', tell: _toThem);
    _ours = ours;
    _early.forEach(ours.hear);
  }

  void _toThem(String data) {
    final message = _pass(data);
    if (message == null) return;
    if (message is Offer && !_isAnswering) {
      _isAnswering = true;
      theirs.complete(
        DirectConnection.answer(message, server: '127.0.0.1', tell: _toUs),
      );
    } else {
      unawaited(theirs.future.then((theirs) => theirs.hear(message)));
    }
  }

  var _isAnswering = false;

  void _toUs(String data) {
    final message = _pass(data);
    if (message == null) return;
    _ours == null ? _early.add(message) : _ours!.hear(message);
  }

  SetupMessage? _pass(String data) {
    final changed = server(data);
    final message = changed == null ? null : SetupMessage.read(changed);
    if (message != null) passedOn.add(message);
    return message;
  }
}

/// Only UDP is cut in these tests. The two would find their way back over TCP.
String? _withoutTcp(String data) => switch (SetupMessage.read(data)) {
  Addresses(:final all) => Addresses([
    for (final one in all)
      if (!one.line.contains(' tcp ')) one,
  ]).write(),
  _ => data,
};

Future<void> _becomes(ValueListenable<DirectState> state, DirectState wanted) {
  final done = Completer<void>();
  void look() {
    if (state.value == wanted && !done.isCompleted) done.complete();
  }

  state.addListener(look);
  look();
  return done.future
      .timeout(const Duration(seconds: 10))
      .whenComplete(() => state.removeListener(look));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('sends both ways, whole and in order', (_) async {
    final pair = _Pair();
    await pair.start();
    final theirs = await pair.theirs.future;
    await _becomes(pair.ours.state, DirectState.open);
    await _becomes(theirs.state, DirectState.open);

    // More than the media library's own queue of 16 MB takes at once.
    const count = 640;
    final arrived = theirs.received.take(count).toList();
    for (var i = 0; i < count; i++) {
      unawaited(
        pair.ours.send(
          Uint8List(DirectConnection.largest)..fillRange(0, 65536, i % 256),
        ),
      );
    }
    final all = await arrived.timeout(const Duration(seconds: 30));
    for (final (i, piece) in all.indexed) {
      expect(piece.length, DirectConnection.largest);
      expect(piece.every((byte) => byte == i % 256), isTrue, reason: '$i');
    }

    final back = pair.ours.received.first;
    await theirs.send(Uint8List.fromList([1, 2, 3]));
    expect(await back.timeout(const Duration(seconds: 5)), [1, 2, 3]);
  });

  testWidgets('ends on both sides when one closes it', (_) async {
    final pair = _Pair();
    await pair.start();
    final theirs = await pair.theirs.future;
    await _becomes(pair.ours.state, DirectState.open);
    await _becomes(theirs.state, DirectState.open);
    await pair.ours.close();
    await _becomes(theirs.state, DirectState.ended);
    await expectLater(pair.ours.send(Uint8List(1)), throwsStateError);
    await expectLater(theirs.send(Uint8List(1)), throwsStateError);
  });

  testWidgets('gives up when nobody answers', (_) async {
    final pair = _Pair()..server = (_) => null;
    await pair.start();
    final clock = Stopwatch()..start();
    await _becomes(pair.ours.state, DirectState.ended);
    expect(clock.elapsed, lessThan(const Duration(seconds: 7)));
  });

  testWidgets('gives up when the two find no way', (_) async {
    final pair = _Pair()
      ..server = (data) => SetupMessage.read(data) is Addresses ? null : data;
    await pair.start();
    final theirs = await pair.theirs.future;
    await _becomes(pair.ours.state, DirectState.ended);
    await _becomes(theirs.state, DirectState.ended);
  });

  testWidgets('ends when the server passes on nonsense', (_) async {
    final pair = _Pair()
      ..server = (data) => SetupMessage.read(data) is Answer
          ? const Answer('m=application 9 x y\r\n').write()
          : data;
    await pair.start();
    await _becomes(pair.ours.state, DirectState.ended);
  });

  final cut = Platform.environment['NULL9_TEST_CUT'];

  Future<void> network({required bool isCut}) async {
    final [program, ...rest] = cut!.split(' ');
    final done = await Process.run(program, [
      ...rest,
      isCut ? 'on' : 'off',
      'direct',
    ]);
    if (done.exitCode != 0) fail('${done.stderr}');
  }

  for (final comesBack in [true, false]) {
    testWidgets(
      comesBack
          ? 'comes back after a short break, and loses nothing'
          : 'gives up when the network stays gone',
      (_) async {
        final pair = _Pair()..server = _withoutTcp;
        await pair.start();
        final theirs = await pair.theirs.future;
        await _becomes(pair.ours.state, DirectState.open);
        await _becomes(theirs.state, DirectState.open);
        // More than the media library's own queue of 16 MB.
        const count = 320;
        final arrived = theirs.received.take(count).toList();

        await network(isCut: true);
        var isCut = true;
        addTearDown(() async {
          if (isCut) await network(isCut: false);
        });
        final clock = Stopwatch()..start();
        for (var i = 0; i < count; i++) {
          pair.ours
              .send(
                Uint8List(DirectConnection.largest)
                  ..fillRange(0, DirectConnection.largest, i % 256),
              )
              .ignore();
        }
        await _becomes(pair.ours.state, DirectState.connecting);
        debugPrint('The break was noticed after ${clock.elapsed}.');
        expect(
          await pair.ours.waiting(),
          lessThanOrEqualTo(
            DirectConnection.mostWaiting + DirectConnection.largest,
          ),
        );
        if (comesBack) {
          await network(isCut: false);
          isCut = false;
          await _becomes(pair.ours.state, DirectState.open);
          final all = await arrived.timeout(const Duration(seconds: 20));
          for (final (i, piece) in all.indexed) {
            expect(piece.length, DirectConnection.largest);
            expect(piece.first, i % 256);
          }
        } else {
          await _becomes(pair.ours.state, DirectState.ended);
          await _becomes(theirs.state, DirectState.ended);
        }
        debugPrint('It was over after ${clock.elapsed}.');
      },
      skip: cut == null,
    );
  }
}
