import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'control_place.dart';
import 'request_desk.dart';

/// Lets in the programs that the person chose, and hears what they ask.
abstract interface class ProgramDoor {
  /// Answers whether it is open now. [onRequest] gives the answer for the program, one line
  /// long. [onFlood] hears of a program that sent too much, and gets nothing more until
  /// [forgive]. [onGone] is called if the door closes by itself.
  Future<bool> open({
    required Future<String> Function(ProgramRequest request) onRequest,
    required void Function(String program) onFlood,
    required void Function() onGone,
  });

  /// Which program each key belongs to, by [hashOfKey]. Any other key is refused.
  void allow(Map<String, String> keys);
  void forgive(String program);
  Future<void> close();

  /// What every refusal says, whatever the reason.
  static const refused = 'refused';
  static const done = 'done';

  /// Null where programs can't reach the app.
  static ProgramDoor? forThisSystem() => switch (Platform.operatingSystem) {
    'windows' => FarProgramDoor(WindowsControlPlace.new),
    'linux' => switch (Platform.environment['XDG_RUNTIME_DIR']) {
      final folder? when folder.startsWith('/') => FarProgramDoor(
        () => LinuxControlPlace(folder),
      ),
      _ => null,
    },
    _ => null,
  };
}

/// Keeps the [ControlPlace] in an isolate of its own, so that whatever programs send can't
/// hold up the app. Only valid requests come out of it.
class FarProgramDoor implements ProgramDoor {
  FarProgramDoor(this._make);

  /// Runs in the other isolate.
  final ControlPlace Function() _make;
  Map<String, String> _keys = const {};
  SendPort? _orders;
  ReceivePort? _news;
  Completer<void>? _gone;

  @override
  Future<bool> open({
    required Future<String> Function(ProgramRequest request) onRequest,
    required void Function(String program) onFlood,
    required void Function() onGone,
  }) async {
    await close();
    final news = _news = ReceivePort();
    final gone = _gone = Completer();
    final isOpen = Completer<bool>();
    news.listen((message) async {
      switch (message) {
        case (final SendPort orders, final bool opened):
          _orders = opened ? orders : null;
          _orders?.send(_keys);
          isOpen.complete(opened);
        case (final int visit, final ProgramRequest request):
          final answer = await onRequest(request);
          // It may be closed by now.
          _orders?.send((visit, answer));
        case final String program:
          onFlood(program);
        case null:
          news.close();
          gone.complete();
          final wasOpen = _orders != null;
          if (identical(news, _news)) _orders = _news = null;
          if (!isOpen.isCompleted) {
            isOpen.complete(false);
          } else if (wasOpen) {
            onGone();
          }
      }
    });
    await Isolate.spawn(_run, (news.sendPort, _make), onExit: news.sendPort);
    return isOpen.future;
  }

  @override
  void allow(Map<String, String> keys) => _orders?.send(_keys = keys);

  @override
  void forgive(String program) => _orders?.send(program);

  @override
  Future<void> close() async {
    final orders = _orders;
    _orders = null;
    orders?.send(null);
    await _gone?.future;
  }

  /// The app answers sooner, unless something in it hangs.
  static const _longestWait = Duration(seconds: 25);

  static void _run((SendPort, ControlPlace Function()) start) {
    final (news, make) = start;
    ControlPlace? place;

    /// The place has to be closed first. The system would keep it taken otherwise, also for
    /// the next isolate.
    Future<void> end() async {
      try {
        await place?.close();
      } finally {
        Isolate.exit();
      }
    }

    runZonedGuarded(() async {
      final desk = RequestDesk();
      final visits = <int, void Function(String answer)>{};
      var last = 0;
      final opening = place = make();
      final isOpen = await opening.open((line, answer) {
        final request = desk.read(line, onFlood: news.send);
        if (request == null) return answer(ProgramDoor.refused);
        final visit = ++last;
        final late = Timer(_longestWait, () {
          visits.remove(visit)?.call(ProgramDoor.refused);
        });
        visits[visit] = (text) {
          late.cancel();
          answer(text);
        };
        news.send((visit, request));
      });
      final orders = ReceivePort();
      news.send((orders.sendPort, isOpen));
      if (!isOpen) return unawaited(end());
      orders.listen((message) {
        switch (message) {
          case final Map<String, String> keys:
            desk.keys = keys;
          case final String program:
            desk.forgive(program);
          case (final int visit, final String answer):
            visits.remove(visit)?.call(answer);
          case null:
            unawaited(end());
        }
      });
    }, (_, _) => unawaited(end()));
  }
}
