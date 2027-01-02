import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../direct_connection/direct_way.dart';
import '../direct_connection/setup_message.dart';
import '../random_id.dart';

/// The direct connections of one conversation of two people: one to every other device in
/// it. Sealed messages and files go over them, and word of which arrived.
///
/// What comes over them is only believed as far as the server's word would be: a message
/// has to have the hash that its place in the line has, and then has to open with the keys
/// of the conversation. A file has to open with the key that is in its message.
class DirectLinks {
  /// [me] is the session of this device. [signal] passes something to another one through
  /// the server. [look] asks again whether connections are allowed here, and calls [allow].
  /// [onArrived] tells that contents came that the line may wait for. [pieceOf] answers up to
  /// so many sealed bytes of a file from this conversation, or null if it isn't here.
  DirectLinks({
    required this.me,
    required this._ways,
    required this._signal,
    required this._look,
    required this._onArrived,
    required this._pieceOf,
  });

  final String me;
  final DirectWays _ways;
  final Future<void> Function(String to, String connection, String data)
  _signal;
  final Future<void> Function() _look;
  final void Function() _onArrived;
  final Future<Uint8List?> Function(String fileId, int offset, int most)
  _pieceOf;

  /// How long the others have to say that they have a message.
  static const patience = Duration(seconds: 5);

  /// How long connections stay when nothing is written.
  static const _idle = Duration(minutes: 5);

  /// How long to leave a device alone that didn't answer. It doubles each time.
  static const _pause = Duration(seconds: 30);
  static const _longestPause = Duration(minutes: 8);

  static const _message = 1;
  static const _have = 2;
  static const _ask = 3;
  static const _piece = 4;
  static const _haveFile = 5;
  static const _headLength = 9;

  final _links = <String, _Link>{};
  final _pauses = <String, ({DateTime until, Duration last})>{};
  final _deliveries = <int, _Delivery>{};

  /// The sessions of all other devices in the conversation, or empty while nothing may
  /// connect.
  Set<String> _others = const {};
  Timer? _idling;
  bool _isClosed = false;
  Future<void> _lastTurn = Future.value();

  /// Sets with which devices this one may connect now, and ends all other connections.
  void allow(Set<String> others) {
    if (_isClosed) return;
    final before = _others;
    _others = {...others}..remove(me);
    if (before.isEmpty && _mayConnect) _wantedAt = null;
    for (final id in [..._links.keys]) {
      if (!_others.contains(id)) _end(id);
    }
  }

  bool get _mayConnect => _others.isNotEmpty;

  /// Whether every device of both people is connected, so that nobody needs the server to
  /// hold a message.
  bool get isComplete =>
      _mayConnect && _others.every((id) => _links[id]?.isOpen ?? false);

  DateTime? _wantedAt;

  /// The person is here. Connects to those that are not connected yet.
  void want() {
    if (_isClosed) return;
    _use();
    if (isComplete) return;
    // It is called with each letter that the person types.
    final now = DateTime.now();
    if (_wantedAt case final before?
        when now.difference(before) < const Duration(seconds: 10)) {
      return;
    }
    _wantedAt = now;
    _inTurn(() async {
      await _look();
      for (final id in _others) {
        if (_isClosed) return;
        if (_links.containsKey(id)) continue;
        final pause = _pauses[id];
        if (pause != null && DateTime.now().isBefore(pause.until)) continue;
        // It counts as in vain until it is open.
        final last = pause == null ? _pause : pause.last * 2;
        final next = last > _longestPause ? _longestPause : last;
        _pauses[id] = (until: DateTime.now().add(next), last: next);
        _link(id, randomId(), isOurs: true, make: _ways.start);
      }
    });
  }

  /// The server passed on [data] from the device [from], which could be made up.
  void hear(String from, String connection, String data) {
    final message = SetupMessage.read(data);
    if (message == null || _isClosed) return;
    _inTurn(() async {
      final link = _links[from];
      if (link != null && link.connection == connection) {
        return link.hear(message);
      }
      if (message is! Offer) return;
      // It shows them our address, so what was known a while ago is not enough.
      await _look();
      if (_isClosed || !_others.contains(from)) return;
      final old = _links[from];
      // Both asked at once. Both go on with the one of the lower number.
      if (old != null && old.isOurs && !old.isOpen && me.compareTo(from) < 0) {
        return;
      }
      if (old != null) _end(from);
      _use();
      _link(
        from,
        connection,
        isOurs: false,
        make: (tell) => _ways.answer(message, tell),
      );
    });
  }

  void _inTurn(Future<void> Function() step) {
    _lastTurn = _lastTurn.then((_) async {
      if (_isClosed) return;
      try {
        await step();
      } catch (_) {
        // Then it goes through the server.
      }
    });
  }

  void _link(
    String id,
    String connection, {
    required bool isOurs,
    required Future<DirectWay> Function(void Function(String data) tell) make,
  }) {
    late final _Link link;
    Future<void> lastTold = Future.value();
    link = _links[id] = _Link(
      connection,
      isOurs: isOurs,
      onChanged: () {
        if (link.isOpen) {
          _pauses.remove(id);
        } else if (link.isEnded && _links[id] == link) {
          _end(id);
        }
      },
      onPiece: (piece) => _read(id, link, piece),
    );
    link.begin(
      make((data) {
        // In order, because an address is of no use before the offer.
        lastTold = lastTold.then((_) async {
          try {
            await _signal(id, connection, data);
          } on Exception {
            // The other one hears nothing, and gives up by itself.
          }
        });
      }),
    );
  }

  void _end(String id) {
    final link = _links.remove(id);
    if (link == null) return;
    unawaited(link.close());
    for (final delivery in _deliveries.values) {
      if (delivery.missing.contains(id)) delivery.end(false);
    }
    for (final offer in _offers.values) {
      if (offer.missing.contains(id)) offer.end(false);
    }
    for (final fetch in [..._fetches.values]) {
      if (fetch.from == id) fetch.end();
    }
  }

  /// Something was written or read, so the connections stay a while longer.
  void _use() {
    _idling?.cancel();
    _idling = Timer(_idle, () {
      for (final id in [..._links.keys]) {
        _end(id);
      }
    });
  }

  // Messages.

  /// Sends the contents of entry [number] to every device. Answers whether all of them have
  /// it. Otherwise the server has to pass it on.
  Future<bool> deliver(int number, Uint8List sealed) async {
    if (!isComplete || !fits(sealed)) return false;
    _use();
    final delivery = _deliveries[number] = _Delivery({..._others});
    final piece = Uint8List(_headLength + sealed.length)
      ..setAll(0, _head(_message, number))
      ..setAll(_headLength, sealed);
    for (final id in _others) {
      _links[id]!.send(piece).catchError((_) => delivery.end(false));
    }
    final limit = Timer(patience, () => delivery.end(false));
    final hasAll = await delivery.done;
    limit.cancel();
    if (identical(_deliveries[number], delivery)) _deliveries.remove(number);
    return hasAll;
  }

  /// Whether [sealed] is small enough for one piece.
  static bool fits(Uint8List sealed) =>
      sealed.length <= DirectWay.largest - _headLength;

  /// The server said more about entry [number], so nobody has to wait for the others.
  void settle(int number) => _deliveries[number]?.end(false);

  /// The contents of entry [number], if they came from the device [from] that the server
  /// names, and are the ones that it announced.
  Uint8List? contentsOf(
    int number, {
    required String from,
    required Uint8List sha256,
  }) {
    final held = _links[from]?.held[number];
    return held != null && hasHash(held, sha256) ? held : null;
  }

  static bool hasHash(Uint8List contents, Uint8List hash) =>
      listEquals(sha256.convert(contents).bytes, hash);

  /// Everything up to [number] is in the file, so nothing before it is needed any more.
  /// Tells those whose messages are in [stored].
  void read(int number, Map<int, String> stored) {
    stored.forEach((one, from) {
      final link = _links[from];
      if (link == null || !link.held.containsKey(one)) return;
      link.send(_head(_have, one)).ignore();
    });
    _readTo = number;
    for (final link in _links.values) {
      link.held.removeWhere((one, _) => one <= number);
    }
  }

  int _readTo = 0;

  /// The most messages of one device that wait for something before them.
  static const _mostHeld = 64;

  void _read(String from, _Link link, Uint8List piece) {
    if (piece.length < _headLength || _links[from] != link) return;
    final head = ByteData.sublistView(piece, 0, _headLength);
    final number = head.getInt64(1);
    switch (head.getUint8(0)) {
      case _message when number > _readTo && link.held.length < _mostHeld:
        _use();
        link.held[number] = Uint8List.sublistView(piece, _headLength);
        _onArrived();
      case _have:
        _deliveries[number]?.got(from);
      case _ask || _piece || _haveFile when piece.length >= _fileHeadLength:
        final id = _idIn(piece);
        _use();
        switch (head.getUint8(0)) {
          case _ask:
            _answer(link, id, number);
          case _piece:
            final fetch = _fetches[id];
            if (fetch?.from != from) return;
            fetch!.take(number, Uint8List.sublistView(piece, _fileHeadLength));
          case _haveFile:
            // A device can't make this grow without end.
            if (_haveFiles.length > 1000) _haveFiles.clear();
            (_haveFiles[id] ??= {}).add(from);
            _offers[id]?.got(from);
        }
      // Something of a newer app, or too much.
    }
  }

  static Uint8List _head(int kind, int number) {
    final head = ByteData(_headLength)
      ..setUint8(0, kind)
      ..setInt64(1, number);
    return head.buffer.asUint8List();
  }

  // Files.

  static const _fileHeadLength = _headLength + 16;

  /// How much of a file is in one piece.
  static const pieceLength = DirectWay.largest - _fileHeadLength;

  /// How many pieces are asked for before the first of them is here.
  static const _window = 16;

  /// How long to wait for a sign that a file is on its way.
  static const _stall = Duration(seconds: 10);

  /// How long the others have to begin to fetch a file.
  static const _filePatience = Duration(seconds: 30);

  final _fetches = <String, _Fetch>{};
  final _offers = <String, _Delivery>{};
  final _haveFiles = <String, Set<String>>{};

  static Uint8List _fileHead(int kind, int number, String id) {
    final hex = id.replaceAll('-', '');
    return Uint8List(_fileHeadLength)
      ..setAll(0, _head(kind, number))
      ..setAll(_headLength, [
        for (var i = 0; i < 32; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ]);
  }

  static String _idIn(Uint8List piece) =>
      idOf(piece.sublist(_headLength, _fileHeadLength));

  /// Sends what another device asked for. One at a time, so that a file is not read faster
  /// than it goes out.
  void _answer(_Link link, String id, int offset) {
    // A device that asks for more than one of ours would has to ask again.
    if (link.asked >= 2 * _window) return;
    link.asked++;
    link.lastAnswer = link.lastAnswer.then((_) async {
      try {
        if (link.isEnded) return;
        final bytes = await _pieceOf(id, offset, pieceLength);
        await link.send(
          Uint8List(_fileHeadLength + (bytes?.length ?? 0))
            ..setAll(0, _fileHead(_piece, offset, id))
            ..setAll(_fileHeadLength, bytes ?? const []),
        );
        // It is on its way, so nobody has to upload it.
        _offers[id]?.isAlive = true;
      } catch (_) {
        // The other device asks elsewhere.
      } finally {
        link.asked--;
      }
    });
  }

  /// Adds the sealed bytes of a file to [part], until it has [size]. They come from the
  /// device [from], or from another one that is connected. Answers whether all came.
  Future<bool> fetch(
    String id,
    File part,
    int size, {
    required String from,
    void Function(int received)? onProgress,
  }) async {
    for (final other in {from, ..._others}) {
      final link = _links[other];
      if (link == null || !link.isOpen) continue;
      if (_isClosed || _fetches.containsKey(id)) return false;
      final fetch = _Fetch(
        other,
        part,
        size,
        ask: (offset) => link.send(_fileHead(_ask, offset, id)),
        window: _window,
        stall: _stall,
        onProgress: (received) {
          _use();
          onProgress?.call(received);
        },
      );
      _fetches[id] = fetch;
      try {
        if (await fetch.run()) return true;
      } finally {
        _fetches.remove(id);
      }
    }
    return false;
  }

  /// Connects, and waits until it is clear with whom that works.
  Future<void> settled() async {
    // Someone waits for this one, so it looks again at once.
    _wantedAt = null;
    want();
    await _lastTurn;
    final limit = DateTime.now().add(patience);
    while (!_isClosed &&
        _links.values.any((one) => !one.isOpen && !one.isEnded) &&
        DateTime.now().isBefore(limit)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  /// Tells the others that this device has a file, so that nobody uploads it.
  void tellHave(String id) {
    for (final link in _links.values) {
      if (link.isOpen) link.send(_fileHead(_haveFile, 0, id)).ignore();
    }
  }

  /// Waits until every device has fetched a file of this one. Answers false once one of them
  /// can't, or doesn't. Then it has to go through the server.
  Future<bool> isTaken(String id) async {
    if (!isComplete) return false;
    final missing = {..._others}..removeAll(_haveFiles[id] ?? const {});
    if (missing.isEmpty) return true;
    final offer = _offers[id] ??= _Delivery(missing);
    final looking = Timer.periodic(_filePatience, (_) {
      if (!offer.isAlive) offer.end(false);
      offer.isAlive = false;
    });
    final hasAll = await offer.done;
    looking.cancel();
    if (identical(_offers[id], offer)) _offers.remove(id);
    return hasAll;
  }

  void close() {
    if (_isClosed) return;
    _isClosed = true;
    _idling?.cancel();
    for (final id in [..._links.keys]) {
      _end(id);
    }
    for (final one in [..._deliveries.values, ..._offers.values]) {
      one.end(false);
    }
  }
}

/// A message or a file on its way to several devices.
class _Delivery {
  _Delivery(this.missing);

  /// Those that haven't said that they have it.
  final Set<String> missing;

  /// Whether someone fetched some of it lately.
  bool isAlive = false;
  final _done = Completer<bool>();
  Future<bool> get done => _done.future;

  void got(String id) {
    if (missing.remove(id) && missing.isEmpty) end(true);
  }

  void end(bool hasAll) {
    if (!_done.isCompleted) _done.complete(hasAll);
  }
}

/// A file on its way from one device.
class _Fetch {
  _Fetch(
    this.from,
    this._part,
    this._size, {
    required this._ask,
    required this._window,
    required this._stall,
    required this._onProgress,
  });

  final String from;
  final File _part;
  final int _size;
  final Future<void> Function(int offset) _ask;
  final int _window;
  final Duration _stall;
  final void Function(int received) _onProgress;

  final _came = StreamController<Uint8List>();

  /// Where the next piece begins that has to come, and that has to be asked for.
  int _expected = 0, _asked = 0;

  void _askOn() {
    const length = DirectLinks.pieceLength;
    while (_asked < _size && _asked - _expected < _window * length) {
      _ask(_asked).catchError((_) => end());
      _asked += length;
    }
  }

  /// They come in the order in which they were asked for. Anything else is dropped.
  void take(int offset, Uint8List bytes) {
    if (_came.isClosed || offset != _expected) return;
    final isRight =
        bytes.length == min(DirectLinks.pieceLength, _size - _expected);
    // Nothing means that the other device doesn't have it.
    if (!isRight) return end();
    _expected += bytes.length;
    _came.add(bytes);
    if (_expected == _size) end();
  }

  void end() {
    if (!_came.isClosed) unawaited(_came.close());
  }

  Future<bool> run() async {
    var written = _part.existsSync() ? await _part.length() : 0;
    if (written > _size) written = 0;
    _expected = _asked = written;
    if (written == _size) return true;
    final out = await _part.open(
      mode: written == 0 ? FileMode.write : FileMode.append,
    );
    try {
      _askOn();
      await for (final bytes in _came.stream.timeout(
        _stall,
        onTimeout: (_) => end(),
      )) {
        await out.writeFrom(bytes);
        written += bytes.length;
        _onProgress(written);
        // Only now, so that no more waits in memory than was asked for.
        _askOn();
      }
    } finally {
      end();
      await out.close();
    }
    return written == _size;
  }
}

/// The connection to one device.
class _Link {
  _Link(
    this.connection, {
    required this.isOurs,
    required this._onChanged,
    required this._onPiece,
  });

  /// Its id, which both devices use.
  final String connection;

  /// Whether this device asked for it.
  final bool isOurs;
  final void Function() _onChanged;
  final void Function(Uint8List piece) _onPiece;

  /// Contents that came, by the number that they are said to have.
  final held = <int, Uint8List>{};

  /// How many pieces of files the other device waits for.
  int asked = 0;
  Future<void> lastAnswer = Future.value();

  DirectWay? _way;
  final _early = <SetupMessage>[];
  bool _isClosed = false;

  bool get isOpen => _way?.state.value == DirectState.open;
  bool get isEnded => _isClosed || _way?.state.value == DirectState.ended;

  Future<void> begin(Future<DirectWay> making) async {
    final DirectWay way;
    try {
      way = await making;
    } catch (_) {
      // The media library can't make one.
      _isClosed = true;
      return _onChanged();
    }
    if (_isClosed) return way.close();
    _way = way;
    way.state.addListener(_onChanged);
    way.received.listen(_onPiece);
    _early
      ..forEach(way.hear)
      ..clear();
    _onChanged();
  }

  void hear(SetupMessage message) {
    if (_way case final way?) return way.hear(message);
    // The other device decides how many come.
    if (_early.length < 50) _early.add(message);
  }

  Future<void> send(Uint8List piece) =>
      _way?.send(piece) ?? Future.error(StateError('Not connected.'));

  Future<void> close() async {
    _isClosed = true;
    _way?.state.removeListener(_onChanged);
    await _way?.close();
  }
}
