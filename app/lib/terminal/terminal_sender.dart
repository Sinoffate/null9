import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../call/watch_agreement.dart';
import 'terminal_socket.dart';

/// Seals the pictures of our own terminal and sends them to those who watch. It decides when
/// the program makes the next one, so that only the newest state ever goes out.
class TerminalSender {
  TerminalSender({
    required this._share,
    required this._connect,
    required this._askForPicture,
    this._onChanged,
    this._now = DateTime.now,
  }) {
    shareChanged();
  }

  /// At most 10 pictures a second.
  static const _between = Duration(milliseconds: 100);

  /// On average, in bytes a second, and how much may go out at once. The server slows down whoever sends
  /// more than 50 KB a second. Pictures would then wait on the way and come late.
  static const _rate = 30 * 1024;
  static const _atOnce = 150 * 1024;

  /// How long until everyone who missed something gets the whole screen.
  static const _wholeEvery = Duration(seconds: 5);
  static const _soon = Duration(milliseconds: 500);
  static const _longestWait = Duration(seconds: 10);

  final SharedWatch _share;
  final Future<TerminalSocket?> Function(String groupId) _connect;

  /// Has the program make a picture for the call. It comes to [take].
  final void Function({required bool whole}) _askForPicture;
  final DateTime Function() _now;

  /// [isReconnecting] changed.
  final void Function()? _onChanged;

  TerminalSocket? _socket;

  /// Whether a connection was lost and there is no new one yet.
  bool get isReconnecting => _isReconnecting;
  bool _isReconnecting = false;

  /// When something of the terminal last went out.
  DateTime? _shown;

  /// Whether someone got something new of it a moment ago.
  bool get wasJustSeen =>
      _shown != null &&
      _now().difference(_shown!) < const Duration(seconds: 10);

  /// The group that [_socket] is for, or will be.
  String? _groupId;
  int? _epoch;
  bool _maySend = false;
  bool _isLive = false;
  bool _isSending = false;
  Future<void>? _sending;
  bool _isClosed = false;

  /// Whether the program owes us a picture.
  bool _isAsked = false;
  Uint8List? _picture;
  bool _needsWhole = true;
  bool _mustSayPause = false;

  int _room = _atOnce;
  DateTime? _last;
  int _tries = 0;
  Timer? _next;
  Timer? _again;
  Timer? _wholeSoon;
  Timer? _reconnect;

  /// The group changed, or who may see something. Call this before the server hears of it.
  void shareChanged() {
    if (_isClosed) return;
    final group = _share.isStarted ? _share.group : null;
    if (group?.groupId != _groupId) {
      _disconnect();
      _isReconnecting = false;
      _groupId = group?.groupId;
      _tries = 0;
      if (_groupId != null) unawaited(_open());
    }
    final maySend = _share.maySend;
    if (group?.epoch != _epoch || maySend && !_maySend) {
      _epoch = group?.epoch;
      _tellEveryone();
    }
    _maySend = maySend;
    if (!maySend) _drop();
    _go();
  }

  /// Someone may have nothing yet, or miss the first message because the change of the group came
  /// late.
  void _tellEveryone() {
    void now() {
      _needsWhole = true;
      _mustSayPause = !_isLive;
    }

    now();
    _wholeSoon?.cancel();
    _wholeSoon = Timer(_wholeEvery, () {
      now();
      _go();
    });
  }

  /// Whether the call may see the terminal. Nothing that the program makes for the call after a
  /// pause began ever goes out.
  void setLive({required bool isLive}) {
    if (_isLive == isLive) return;
    _isLive = isLive;
    // The first picture after a pause is something new again.
    if (isLive) _shown = null;
    _drop();
    _isAsked = false;
    _tellEveryone();
    _go();
  }

  /// A picture for the call.
  void take(Uint8List picture) {
    _isAsked = false;
    if (_isClosed || !_isLive) return;
    // The first one could hold rows that the second does not.
    if (_picture != null) _needsWhole = true;
    _picture = picture;
    if (!_maySend || _socket == null) _drop();
    _go();
  }

  void _drop() {
    if (_picture != null) _needsWhole = true;
    _picture = null;
  }

  void _go() {
    if (_isClosed || _isSending || !_maySend || _socket == null) return;
    if (!_isLive) {
      if (!_mustSayPause) return;
      final message = _share.sealPause();
      if (message == null) return _tryLater();
      _mustSayPause = false;
      unawaited(_send(message));
      return;
    }
    if (_picture case final picture?) {
      _picture = null;
      final message = _share.sealPicture(picture);
      if (message == null) {
        _needsWhole = true;
        return _tryLater();
      }
      if (!_isWhole(picture) || _shown == null) _shown = _now();
      if (!_isWhole(picture)) _wholeLater();
      unawaited(_send(message));
      return;
    }
    if (_isAsked && !_needsWhole) return;
    if (_next != null || (_again?.isActive ?? false)) return;
    final wait = _wait();
    if (wait > Duration.zero) {
      _next = Timer(wait, () {
        _next = null;
        _go();
      });
      return;
    }
    _isAsked = true;
    _askForPicture(whole: _needsWhole);
    _needsWhole = false;
  }

  /// The group is about to change, or its keys can't be used.
  void _tryLater() {
    _again?.cancel();
    _again = Timer(_soon, _go);
  }

  /// How long until the next picture may be made.
  Duration _wait() {
    final last = _last;
    if (last == null) return Duration.zero;
    final since = _now().difference(last);
    final missing = -(_room + since.inMilliseconds * _rate ~/ 1000);
    final forRoom = Duration(milliseconds: max(0, missing * 1000 ~/ _rate));
    final forTime = _between - since;
    return forRoom > forTime ? forRoom : forTime;
  }

  Future<void> _send(Uint8List message) async {
    final now = _now();
    if (_last case final last?) {
      final gained = now.difference(last).inMilliseconds * _rate ~/ 1000;
      _room = min(_atOnce, _room + max(0, gained));
    }
    _last = now;
    _room -= message.length;
    _isSending = true;
    final socket = _socket!;
    await (_sending = socket.send(message));
    // A new connection doesn't wait for what is stuck in the old one.
    if (_socket != socket) return;
    _isSending = false;
    _go();
  }

  static bool _isWhole(Uint8List picture) => picture[5] == 1;

  /// So while something changes, a whole picture goes out every 5 seconds.
  void _wholeLater() {
    if (_wholeSoon?.isActive ?? false) return;
    _wholeSoon = Timer(_wholeEvery, () {
      _needsWhole = true;
      _go();
    });
  }

  Future<void> _open() async {
    final groupId = _groupId!;
    final socket = await _connect(groupId);
    if (_isClosed || _groupId != groupId) return socket?.close();
    if (socket == null) return _openLater();
    _socket = socket;
    _isSending = false;
    socket.messages.listen(
      null,
      onError: (_) {},
      onDone: () {
        if (_socket != socket) return;
        _socket = null;
        _drop();
        _openLater();
        _setReconnecting(true);
      },
    );
    _setReconnecting(false);
    _tellEveryone();
    _go();
    // A connection that ends at once again must not be opened again and again.
    _reconnect = Timer(_longestWait, () => _tries = 0);
  }

  void _setReconnecting(bool isReconnecting) {
    if (_isReconnecting == isReconnecting) return;
    _isReconnecting = isReconnecting;
    _onChanged?.call();
  }

  void _openLater() {
    final wait = _soon * (1 << min(_tries++, 5));
    _reconnect?.cancel();
    _reconnect = Timer(wait > _longestWait ? _longestWait : wait, () {
      if (_groupId != null) unawaited(_open());
    });
  }

  void _disconnect() {
    _reconnect?.cancel();
    final socket = _socket;
    _socket = null;
    socket?.close();
  }

  /// Completes once the last picture is out, or could not be sent soon.
  Future<void> finish() async {
    // One can be on its way, and the last one waits behind it.
    for (var i = 0; i < 2 && _isSending; i++) {
      await _sending?.timeout(const Duration(seconds: 1), onTimeout: () {});
    }
  }

  void close() {
    _isClosed = true;
    for (final timer in [_next, _again, _wholeSoon]) {
      timer?.cancel();
    }
    _picture = null;
    _disconnect();
  }
}
