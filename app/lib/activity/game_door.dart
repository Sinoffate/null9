import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'game_activity.dart';
import 'game_link.dart';
import 'windows_system.dart';

/// Hears what a process says about its game. Null when it takes that back or goes away.
typedef OnDetails = void Function(int process, GameDetails? details);

/// Where games on this computer tell what is going on in them.
abstract interface class GameDoor {
  /// Does nothing while another program, such as Discord, has the place where games look.
  /// Can be called again until it works.
  Future<void> open(OnDetails onDetails);

  Future<void> close();

  /// Null where games have no way to tell.
  static GameDoor? forThisSystem() => switch (Platform.operatingSystem) {
    'windows' => BackgroundGameDoor(WindowsGameDoor.new),
    'linux' => switch (Platform.environment['XDG_RUNTIME_DIR']) {
      final folder? when folder.startsWith('/') => BackgroundGameDoor(
        () => LinuxGameDoor(folder),
      ),
      _ => null,
    },
    _ => null,
  };
}

/// Runs another door in an isolate of its own, so that nothing a game sends can hold up the
/// app. News comes at most once a second.
class BackgroundGameDoor implements GameDoor {
  BackgroundGameDoor(this._make);

  /// Runs in the other isolate.
  final GameDoor Function() _make;

  ReceivePort? _news;
  SendPort? _orders;
  Future<void> _last = Future.value();

  /// One thing after the other, so that nothing opens what was closed.
  Future<void> _inTurn(Future<void> Function() act) =>
      _last = _last.then((_) => act());

  @override
  Future<void> open(OnDetails onDetails) => _inTurn(() async {
    if (_news == null) {
      final news = _news = ReceivePort();
      final isReady = Completer<void>();
      news.listen((message) {
        switch (message) {
          case final SendPort orders:
            _orders = orders;
            isReady.complete();
          case (final int process, final GameDetails? details)
              when _news == news:
            onDetails(process, details);
        }
      });
      await Isolate.spawn(_run, (news.sendPort, _make));
      await isReady.future;
    }
    _orders!.send(null);
  });

  @override
  Future<void> close() => _inTurn(() async {
    final news = _news, orders = _orders;
    if (news == null) return;
    _news = _orders = null;
    final done = ReceivePort();
    orders!.send(done.sendPort);
    await done.first;
    news.close();
  });

  static const _newsEvery = Duration(seconds: 1);

  static void _run((SendPort, GameDoor Function()) start) {
    final (news, make) = start;
    final door = make();
    final changed = <int, GameDetails?>{};
    final clock = Timer.periodic(_newsEvery, (_) {
      for (final MapEntry(:key, :value) in changed.entries) {
        news.send((key, value));
      }
      changed.clear();
    });
    final orders = ReceivePort();
    news.send(orders.sendPort);
    orders.listen((order) async {
      if (order is! SendPort) {
        return door.open((process, details) => changed[process] = details);
      }
      clock.cancel();
      orders.close();
      await door.close();
      order.send(null);
    });
  }
}

/// Games look for this name first.
const _name = 'discord-ipc-0';

/// Far more than anyone plays at once.
const _mostGames = PipeEnd.most;

class LinuxGameDoor implements GameDoor {
  LinuxGameDoor(this._folder);

  final String _folder;
  ServerSocket? _door;
  bool _isOpening = false;
  final _open = <Socket>{};

  String get _path => '$_folder/$_name';

  @override
  Future<void> open(OnDetails onDetails) async {
    if (_door != null || _isOpening) return;
    _isOpening = true;
    try {
      if (!await _isFree()) return;
      final door = await ServerSocket.bind(
        InternetAddress(_path, type: InternetAddressType.unix),
        0,
      );
      // It may have been closed in the meantime.
      if (!_isOpening) return await _remove(door);
      _door = door;
      door.listen((socket) => _onGame(socket, onDetails));
    } on IOException {
      // Another program was quicker, or the folder is gone.
    } finally {
      _isOpening = false;
    }
  }

  /// Takes away what a program left behind when it crashed, but nothing that is in use.
  Future<bool> _isFree() async {
    // Other users of the computer must not be able to reach a game or this.
    const forOthers = 0x3F;
    if ((await FileStat.stat(_folder)).mode & forOthers != 0) return false;
    final kind = await FileSystemEntity.type(_path, followLinks: false);
    if (kind == FileSystemEntityType.notFound) return true;
    if (kind != FileSystemEntityType.unixDomainSock) return false;
    try {
      final other = await Socket.connect(
        InternetAddress(_path, type: InternetAddressType.unix),
        0,
      );
      other.destroy();
      return false;
    } on SocketException catch (error) {
      const refused = 111;
      if (error.osError?.errorCode != refused) return false;
      await File(_path).delete();
      return true;
    }
  }

  void _onGame(Socket socket, OnDetails onDetails) {
    final process = _processOf(socket);
    if (process == null || _open.length >= _mostGames) return socket.destroy();
    _open.add(socket);
    final link = GameLink(
      send: socket.add,
      close: socket.destroy,
      onDetails: (details) => onDetails(process, details),
    );
    void end() {
      if (!_open.remove(socket)) return;
      socket.destroy();
      onDetails(process, null);
    }

    // Writing to a game that is gone.
    socket.done.then((_) => end(), onError: (_) => end());
    socket.listen(link.receive, onDone: end, onError: (_) => end());
  }

  /// The process at the other end, as the system knows it.
  static int? _processOf(Socket socket) {
    const socketLevel = 1, peer = 17, bytes = 12;
    try {
      final answer = socket.getRawOption(
        RawSocketOption(socketLevel, peer, Uint8List(bytes)),
      );
      final process = ByteData.sublistView(answer).getInt32(0, Endian.host);
      return process > 0 ? process : null;
    } on SocketException {
      return null;
    }
  }

  @override
  Future<void> close() async {
    _isOpening = false;
    final door = _door;
    _door = null;
    for (final socket in _open.toList()) {
      socket.destroy();
    }
    if (door != null) await _remove(door);
  }

  Future<void> _remove(ServerSocket door) async {
    await door.close();
    try {
      await File(_path).delete();
    } on FileSystemException {
      // Closing it removed it.
    }
  }
}

class WindowsGameDoor implements GameDoor {
  WindowsGameDoor([this._pipeName = _name]);

  final String _pipeName;
  final _seats = <_Seat>[];
  Timer? _look;

  static const _every = Duration(milliseconds: 250);

  @override
  Future<void> open(OnDetails onDetails) async {
    if (_seats.isNotEmpty) return;
    final first = PipeEnd.open(_pipeName, isFirst: true);
    if (first == null) return;
    _seats.add(_Seat(first, onDetails));
    _look = Timer.periodic(_every, (_) {
      for (final seat in _seats) {
        seat.look();
      }
      // Always one more than there are games.
      if (_seats.length < _mostGames && _seats.every((seat) => seat.isTaken)) {
        if (PipeEnd.open(_pipeName, isFirst: false) case final next?) {
          _seats.add(_Seat(next, onDetails));
        }
      }
    });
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

/// One end of the pipe, and the game that is connected to it, if any.
class _Seat {
  _Seat(this._pipe, this._onDetails);

  final PipeEnd _pipe;
  final OnDetails _onDetails;
  GameLink? _link;
  int? _process;

  bool get isTaken => _link != null;

  void look() {
    final bytes = _pipe.read();
    if (bytes == null) return isTaken ? _free() : _pipe.freeIfLeft();
    if (!isTaken) {
      final process = _process = _pipe.client;
      if (process == null) return _pipe.free();
      _link = GameLink(
        send: _pipe.write,
        close: _free,
        onDetails: (details) => _onDetails(process, details),
      );
    }
    _link?.receive(bytes);
  }

  void _free() {
    _forget();
    _pipe.free();
  }

  void _forget() {
    if (_link == null) return;
    _link = null;
    _onDetails(_process!, null);
  }

  void close() {
    _forget();
    _pipe.close();
  }
}
