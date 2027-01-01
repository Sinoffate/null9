import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../activity/own_socket.dart';
import '../activity/windows_system.dart';
import 'request_desk.dart';

/// Hears one line of a program, and has to call [answer] with one line.
typedef OnLine = void Function(
  String line,
  void Function(String answer) answer,
);

/// Where the `null9` command finds the app. No other user of the computer gets in, and
/// neither does a page in a browser, because it is not on any network.
abstract interface class ControlPlace {
  /// Answers whether it is open now. It isn't while another copy of the app has the place.
  Future<bool> open(OnLine onLine);
  Future<void> close();

  /// The same in the command: app/native/control_command.
  static const name = 'null9-control';
}

/// How long a program has to say what it wants, and then to read the answer.
const _patience = Duration(seconds: 2);

/// Collects what a program sends until the end of its first line. Nothing after that counts.
class _FirstLine {
  final _bytes = BytesBuilder();

  /// Null until the line is complete. Empty if it can't be a request.
  String? add(Uint8List bytes) {
    _bytes.add(bytes);
    final all = _bytes.toBytes();
    final end = all.indexOf(0x0A);
    if (end < 0) return all.length > RequestDesk.longestLine ? '' : null;
    if (end > RequestDesk.longestLine) return '';
    try {
      return utf8.decode(Uint8List.sublistView(all, 0, end));
    } on FormatException {
      return '';
    }
  }
}

class LinuxControlPlace implements ControlPlace {
  LinuxControlPlace(this._folder);

  final String _folder;
  ServerSocket? _door;
  final _open = <Socket>{};

  /// So that whoever connects without end costs next to nothing.
  static const _mostOpen = 16, _mostEachTime = 20;
  static const _rest = Duration(milliseconds: 200);
  int _comings = 0;

  @override
  Future<bool> open(OnLine onLine) async {
    final door = _door = await bindOwnSocket(_folder, ControlPlace.name);
    if (door == null) return false;
    late final StreamSubscription<Socket> comings;
    Timer? rest;
    comings = door.listen((socket) {
      if (++_comings > _mostEachTime) {
        // Whoever comes now waits outside.
        comings.pause();
        rest?.cancel();
        rest = Timer(_rest, () {
          _comings = 0;
          comings.resume();
        });
      } else {
        rest ??= Timer(_rest, () {
          _comings = 0;
          rest = null;
        });
      }
      _onProgram(socket, onLine);
    });
    return true;
  }

  void _onProgram(Socket socket, OnLine onLine) {
    if (peerOf(socket)?.user != ownUser || _open.length >= _mostOpen) {
      return socket.destroy();
    }
    _open.add(socket);
    final first = _FirstLine();
    Timer? late;
    var hasAsked = false;
    void end() {
      late?.cancel();
      _open.remove(socket);
      socket.destroy();
    }

    late = Timer(_patience, end);
    socket.done.then((_) => end(), onError: (_) => end());
    socket.listen(
      (bytes) {
        if (hasAsked) return;
        final line = first.add(bytes);
        if (line == null) return;
        hasAsked = true;
        late?.cancel();
        onLine(line, (answer) {
          if (!_open.contains(socket)) return;
          late = Timer(_patience, end);
          socket.add(ascii.encode('$answer\n'));
          // Ends once it is sent.
          unawaited(socket.close().then((_) {}, onError: (_) {}));
        });
      },
      onDone: () {
        // It may have closed only its own half, and wait for the answer.
        if (!hasAsked) end();
      },
      onError: (_) => end(),
    );
  }

  @override
  Future<void> close() async {
    final door = _door;
    _door = null;
    for (final socket in _open.toList()) {
      socket.destroy();
    }
    _open.clear();
    if (door != null) await closeOwnSocket(door);
  }
}

class WindowsControlPlace implements ControlPlace {
  WindowsControlPlace([String? name]) : _name = name ?? _ownName;

  final String _name;
  final _seats = <_Seat>[];
  Timer? _look;

  /// A person feels no delay, and looking costs next to nothing.
  static const _every = Duration(milliseconds: 25);

  /// Several people can be signed in to one computer.
  static String get _ownName => using((arena) {
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final session = arena<Uint32>();
    kernel32.lookupFunction<
      Int32 Function(Uint32, Pointer<Uint32>),
      int Function(int, Pointer<Uint32>)
    >('ProcessIdToSessionId')(pid, session);
    return '${ControlPlace.name}-${session.value}';
  });

  @override
  Future<bool> open(OnLine onLine) async {
    final first = PipeEnd.open(_name, isFirst: true);
    if (first == null) return false;
    _seats.add(_Seat(first, onLine));
    _look = Timer.periodic(_every, (_) {
      for (final seat in _seats) {
        seat.look();
      }
      // Always one more than there are programs.
      if (_seats.length < PipeEnd.most &&
          _seats.every((seat) => seat.isTaken)) {
        if (PipeEnd.open(_name, isFirst: false) case final next?) {
          _seats.add(_Seat(next, onLine));
        }
      }
    });
    return true;
  }

  @override
  Future<void> close() async {
    _look?.cancel();
    for (final seat in _seats) {
      seat.close();
    }
    _seats.clear();
  }
}

/// One end of the pipe, and the visit of the program that is connected to it, if any.
class _Seat {
  _Seat(this._pipe, this._onLine);

  final PipeEnd _pipe;
  final OnLine _onLine;
  _Visit? _visit;

  bool get isTaken => _visit != null;

  void look() {
    final bytes = _pipe.read();
    if (bytes == null) {
      if (!isTaken) return _pipe.freeIfLeft();
      return _free();
    }
    final visit = _visit ??= _Visit();
    if (visit.isLate) return _free();
    if (visit.hasAsked) return;
    final line = visit.first.add(bytes);
    if (line == null) return;
    visit
      ..hasAsked = true
      ..patience.stop();
    _onLine(line, (answer) {
      if (!identical(visit, _visit)) return;
      _pipe.write(ascii.encode('$answer\n'));
      // Letting go at once would take the answer away again.
      visit.patience
        ..reset()
        ..start();
    });
  }

  void _free() {
    _visit = null;
    _pipe.free();
  }

  void close() {
    _visit = null;
    _pipe.close();
  }
}

class _Visit {
  final first = _FirstLine();
  final patience = Stopwatch()..start();
  bool hasAsked = false;
  bool get isLate => patience.elapsed > _patience;
}
