import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import '../call/steady_recording.dart';
import 'direct_way.dart';
import 'inbox.dart';
import 'setup_message.dart';

export 'direct_way.dart' show DirectState;

/// Direct connections for an app that is connected to the server at [server], which is only a
/// name or an address, without a port.
class DirectConnections implements DirectWays {
  const DirectConnections(this.server);

  final String server;

  @override
  Future<DirectWay> start(void Function(String data) tell) =>
      DirectConnection.start(server: server, tell: tell);

  @override
  Future<DirectWay> answer(Offer offer, void Function(String data) tell) =>
      DirectConnection.answer(offer, server: server, tell: tell);
}

/// A connection straight to a device of someone else, for bytes that are sealed already.
///
/// **Starting or answering one shows our internet address** to the other device. So first
/// check that the person allows it, and that they accepted the other one.
///
/// The connection itself protects nothing: the server introduces the two devices, and could
/// stand in the middle. Send only sealed bytes, and believe what arrives only once it was
/// opened with a key that the server never had.
class DirectConnection implements DirectWay {
  DirectConnection._(this._connection, this._tell, this._isOurs);

  /// How long it may take to connect, or to come back after a break.
  static const patience = Duration(seconds: 5);

  static const largest = DirectWay.largest;

  /// How much may wait in the media library before [send] adds more.
  @visibleForTesting
  static const mostWaiting = 1024 * 1024;

  /// The most addresses that we try until the connection is there, or there again.
  static const _mostTried = 5 * SetupMessage.mostAddresses;

  final rtc.RTCPeerConnection _connection;
  final void Function(String data) _tell;

  /// Whether we asked for it. Only that side offers a new way after a break, so that the two
  /// never offer at once.
  final bool _isOurs;

  late final rtc.RTCDataChannel _channel;
  final _state = ValueNotifier(DirectState.connecting);
  final _inbox = Inbox();
  final _opened = Completer<void>();
  final _early = <Address>[];
  final _found = <Address>[];
  var _knowsOther = false;
  var _otherKnows = false;
  var _tried = 0;
  Timer? _deadline;
  Timer? _telling;
  Future<void> _lastStep = Future.value();
  Future<void> _lastSent = Future.value();

  @override
  ValueListenable<DirectState> get state => _state;

  /// What the other side sent, in order. Untrusted. Listen soon, and only once: the
  /// connection ends when too much of it waits.
  @override
  Stream<Uint8List> get received => _inbox.pieces;

  /// Asks the other device to connect. [tell] passes something to it through the server at
  /// [server], which is also what tells us our own address. That is only its name or
  /// address, without a port.
  static Future<DirectConnection> start({
    required String server,
    required void Function(String data) tell,
  }) => _make(server, tell, isOurs: true, first: (made) => made._offer());

  /// Answers [offer], which came from the other device.
  static Future<DirectConnection> answer(
    Offer offer, {
    required String server,
    required void Function(String data) tell,
  }) => _make(server, tell, isOurs: false, first: (made) => made._take(offer));

  static Future<DirectConnection> _make(
    String server,
    void Function(String data) tell, {
    required bool isOurs,
    required Future<void> Function(DirectConnection made) first,
  }) async {
    final made = DirectConnection._(
      await rtc.createPeerConnection(settings(server)),
      tell,
      isOurs,
    );
    try {
      await made._open();
    } catch (_) {
      await made.close();
      rethrow;
    }
    made._inTurn(() => first(made));
    return made;
  }

  @visibleForTesting
  static Map<String, dynamic> settings(String server) {
    final host = server.contains(':') ? '[$server]' : server;
    return {
      ...anyAddress,
      'iceServers': [
        {'urls': 'stun:$host:3478'},
      ],
    };
  }

  Future<void> _open() async {
    _wait();
    _connection
      ..onIceCandidate = _find
      ..onConnectionState = _follow;
    // Both sides make the same channel, so neither takes one that the other thought up.
    _channel = await _connection.createDataChannel(
      'sealed',
      rtc.RTCDataChannelInit()
        ..negotiated = true
        ..id = 0,
    );
    _channel
      ..onDataChannelState = (state) {
        switch (state) {
          case rtc.RTCDataChannelState.RTCDataChannelOpen:
            _connected();
          case rtc.RTCDataChannelState.RTCDataChannelClosed:
            unawaited(close());
          case _:
        }
      }
      ..onMessage = (message) {
        if (_isOver || !message.isBinary) return;
        final piece = message.binary;
        if (piece.length > largest || !_inbox.add(piece)) unawaited(close());
      };
  }

  bool get _isOver => _state.value == DirectState.ended;

  /// Uses what the other device told us through the server.
  @override
  void hear(SetupMessage message) => _inTurn(() async {
    switch (message) {
      case Offer() when !_isOurs:
        await _take(message);
      case Answer(:final description) when _isOurs:
        await _learn('answer', description);
      case Addresses(:final all):
        _count(all.length);
        _early.addAll(all);
        await _tryAddresses();
      case End():
        await _finish();
      case _:
      // Only a changed app or the server sends it at this point.
    }
  });

  Future<void> _offer({bool isAgain = false}) async {
    _otherKnows = false;
    final offer = await _connection.createOffer({
      if (isAgain) 'mandatory': {'IceRestart': true},
    });
    await _connection.setLocalDescription(offer);
    _say(Offer(offer.sdp!));
    _otherKnows = true;
    _tellAddresses();
  }

  Future<void> _take(Offer offer) async {
    _otherKnows = false;
    await _learn('offer', offer.description);
    final answer = await _connection.createAnswer();
    await _connection.setLocalDescription(answer);
    _say(Answer(answer.sdp!));
    _otherKnows = true;
    _tellAddresses();
  }

  void _count(int addresses) {
    _tried += addresses;
    if (_tried > _mostTried) throw StateError('Too many addresses.');
  }

  Future<void> _learn(String kind, String description) async {
    _count('a=candidate'.allMatches(description).length);
    await _connection.setRemoteDescription(
      rtc.RTCSessionDescription(description, kind),
    );
    _knowsOther = true;
    await _tryAddresses();
  }

  Future<void> _tryAddresses() async {
    if (!_knowsOther) return;
    final all = _early.toList();
    _early.clear();
    for (final one in all) {
      try {
        await _connection.addCandidate(
          rtc.RTCIceCandidate(one.line, one.part, one.place),
        );
      } catch (_) {
        // One that this device can't use. The others may still work.
      }
    }
  }

  /// Collects our addresses for a moment, because each message counts for the server.
  void _find(rtc.RTCIceCandidate found) {
    final line = found.candidate;
    if (_isOver || line == null || line.isEmpty) return;
    _found.add((line: line, part: found.sdpMid, place: found.sdpMLineIndex));
    _telling ??= Timer(const Duration(milliseconds: 50), () {
      _telling = null;
      _tellAddresses();
    });
  }

  /// Not before the other device knows of the connection that they belong to.
  void _tellAddresses() {
    if (!_otherKnows) return;
    while (_found.isNotEmpty) {
      final some = _found.take(SetupMessage.mostAddresses).toList();
      _found.removeRange(0, some.length);
      _say(Addresses(some));
    }
  }

  void _follow(rtc.RTCPeerConnectionState state) {
    if (_isOver) return;
    switch (state) {
      case rtc.RTCPeerConnectionState.RTCPeerConnectionStateConnected:
        _connected();
      case rtc.RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
      case rtc.RTCPeerConnectionState.RTCPeerConnectionStateFailed:
        if (_state.value != DirectState.open) return;
        _state.value = DirectState.connecting;
        _wait();
        if (_isOurs) _inTurn(() => _offer(isAgain: true));
      case _:
    }
  }

  void _connected() {
    if (_isOver ||
        _channel.state != rtc.RTCDataChannelState.RTCDataChannelOpen) {
      return;
    }
    _deadline?.cancel();
    _tried = 0;
    _state.value = DirectState.open;
    if (!_opened.isCompleted) _opened.complete();
  }

  void _wait() {
    _deadline?.cancel();
    _deadline = Timer(patience, () => unawaited(close()));
  }

  /// Sends sealed bytes. It waits for the connection, and while many are on their way
  /// already, and fails once the connection has ended. That it succeeds doesn't mean that they arrived.
  @override
  Future<void> send(Uint8List sealed) {
    if (sealed.length > largest) {
      throw ArgumentError.value(sealed.length, 'sealed', 'Too large');
    }
    final sent = _lastSent.then((_) async {
      await _opened.future;
      // The plain [bufferedAmount] is only kept up to date on Android.
      while (!_isOver && await waiting() > mostWaiting) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      if (_isOver) throw StateError('The connection has ended.');
      await _channel.send(rtc.RTCDataChannelMessage.fromBinary(sealed));
    });
    _lastSent = sent.then((_) {}, onError: (_) {});
    return sent;
  }

  @visibleForTesting
  Future<int> waiting() => _channel.getBufferedAmount();

  void _say(SetupMessage message) {
    if (!_isOver) _tell(message.write());
  }

  /// One step at a time. A step that fails ends the connection, and then everything goes
  /// through the server.
  void _inTurn(Future<void> Function() step) {
    _lastStep = _lastStep.then((_) async {
      if (_isOver) return;
      try {
        await step();
      } catch (_) {
        await close();
      }
    });
  }

  /// Ends it, and tells the other device.
  @override
  Future<void> close() {
    _say(const End());
    return _finish();
  }

  Future<void> _finish() async {
    if (_isOver) return;
    _state.value = DirectState.ended;
    if (!_opened.isCompleted) _opened.complete();
    _deadline?.cancel();
    _telling?.cancel();
    _inbox.close();
    try {
      await _connection.dispose();
    } catch (_) {
      // It is gone already.
    }
  }
}
