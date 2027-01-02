import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../call/keys/terminals.dart';
import '../call/watch_agreement.dart';
import 'terminal_screen.dart';
import 'terminal_socket.dart';

/// Someone else's terminal that this device watches. It only ever takes finished rows of
/// characters, and there is no way to send anything to it.
class WatchedTerminal extends ChangeNotifier {
  WatchedTerminal(this._connect);

  /// How long to keep what came before the change of the group that it needs.
  static const _earlyFor = Duration(seconds: 2);

  /// More than come in that time.
  static const _mostEarly = 24;

  /// After this long without one that can be opened, although some come, we join anew.
  static const _joinAfter = Duration(seconds: 10);

  /// After so many wrong ones in a row, the app of the other side is broken or changed.
  static const _mostWrong = 3;

  static const _soon = Duration(milliseconds: 500);
  static const _longestWait = Duration(seconds: 5);

  final Future<TerminalSocket?> Function(String groupId) _connect;

  final screen = TerminalScreen();

  /// Null before the first [use].
  Watch? get watch => _watch;
  Watch? _watch;

  /// The person who shares has made a pause. What is on the screen is from before.
  bool get isPaused => _isPaused;
  bool _isPaused = false;

  /// Whether we stopped, because what came made no sense.
  bool get isBroken => _isBroken;
  bool _isBroken = false;

  TerminalSocket? _socket;
  String? _groupId;
  int? _epoch;
  int _tries = 0;
  Timer? _reconnect;
  Timer? _join;
  int _wrong = 0;
  final _early = Queue<({Uint8List message, Timer timer})>();
  bool _isClosed = false;

  /// Takes the keys from [watch].
  void use(Watch watch) {
    _watch = watch;
    watchChanged();
  }

  /// The group of those who watch changed, or what is known about who shares.
  void watchChanged() {
    final watch = _watch;
    if (watch == null || _isClosed) return;
    if (watch.phase == WatchPhase.ended) {
      close();
      notifyListeners();
      return;
    }
    if (watch.groupId != _groupId) {
      _disconnect();
      _groupId = watch.groupId;
      _tries = 0;
      unawaited(_open());
    }
    final epoch = watch.group?.epoch;
    if (epoch != _epoch) {
      // The keys of a new group can't open what came for the last one.
      if (epoch == null) {
        _forgetEarly();
        _join?.cancel();
        _join = null;
        screen.startAnew();
      }
      _epoch = epoch;
    }
    _openEarly();
    notifyListeners();
  }

  Future<void> _open() async {
    final groupId = _groupId!;
    final socket = await _connect(groupId);
    if (_isClosed || _groupId != groupId) return socket?.close();
    if (socket == null) return _openLater();
    _socket = socket;
    _reconnect = Timer(_longestWait, () => _tries = 0);
    socket.messages.listen(
      (message) {
        if (_socket == socket) _hear(message);
      },
      onError: (_) {},
      onDone: () {
        if (_socket != socket) return;
        _socket = null;
        _openLater();
      },
    );
  }

  void _openLater() {
    final wait = _soon * (1 << min(_tries++, 4));
    _reconnect?.cancel();
    _reconnect = Timer(wait > _longestWait ? _longestWait : wait, () {
      if (!_isClosed) unawaited(_open());
    });
  }

  void _hear(Uint8List message) {
    // In the order in which they came.
    if (_early.isNotEmpty || !_take(message)) _keep(message);
  }

  /// False if it can't be opened yet.
  bool _take(Uint8List message) {
    final news = _watch?.open(message);
    switch (news?.kind) {
      case null || TerminalNewsKind.early:
        return false;
      case TerminalNewsKind.late_ || TerminalNewsKind.unopened:
        _missed();
      case TerminalNewsKind.wrong:
        _opened();
        if (++_wrong >= _mostWrong) _break();
      case TerminalNewsKind.paused:
        _opened();
        _wrong = 0;
        if (_isPaused) return true;
        _isPaused = true;
        notifyListeners();
      case TerminalNewsKind.picture:
        _opened();
        _wrong = 0;
        screen.add(news!.picture!);
        if (!_isPaused) return true;
        _isPaused = false;
        notifyListeners();
    }
    return true;
  }

  void _keep(Uint8List message) {
    late final ({Uint8List message, Timer timer}) one;
    one = (
      message: message,
      timer: Timer(_earlyFor, () {
        _early.remove(one);
        _missed();
        // Those behind it need not wait for it any more.
        _openEarly();
      }),
    );
    _early.add(one);
    if (_early.length > _mostEarly) _early.removeFirst().timer.cancel();
  }

  void _openEarly() {
    while (_early.isNotEmpty && _take(_early.first.message)) {
      // Taking it can end everything.
      if (_early.isEmpty) return;
      _early.removeFirst().timer.cancel();
    }
  }

  void _forgetEarly() {
    for (final one in _early) {
      one.timer.cancel();
    }
    _early.clear();
  }

  /// Something could not be opened. That is no harm, unless it goes on.
  void _missed() {
    if (_epoch == null) return;
    _join ??= Timer(_joinAfter, () {
      _join = null;
      _watch?.joinAnew();
    });
  }

  void _opened() {
    _join?.cancel();
    _join = null;
  }

  void _break() {
    _isBroken = true;
    final watch = _watch;
    close();
    watch?.stop();
    notifyListeners();
  }

  void _disconnect() {
    _reconnect?.cancel();
    final socket = _socket;
    _socket = null;
    socket?.close();
  }

  /// Forgets everything that was on the screen.
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    _join?.cancel();
    _forgetEarly();
    _disconnect();
    screen.clear();
  }
}
