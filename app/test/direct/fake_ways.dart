import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:null9/direct_connection/direct_way.dart';
import 'package:null9/direct_connection/setup_message.dart';

/// Makes direct connections between apps in one test. They find each other through what the
/// server passes on, as real ones do.
class FakeWays implements DirectWays {
  static final _asked = <String, FakeWay>{};
  static var _last = 0;

  /// All that this app made, the newest last.
  final all = <FakeWay>[];

  /// Whether the network of this app allows no direct connection.
  bool isCut = false;

  /// Whether messages go out and never arrive.
  bool losesAll = false;

  /// Which pieces get lost.
  bool Function(Uint8List piece)? drops;

  /// Hears of each piece that this app sends, and that it gets.
  void Function(Uint8List piece)? onSend, onArrive;

  int get open =>
      all.where((one) => one.state.value == DirectState.open).length;

  FakeWay _make() {
    final way = FakeWay(this);
    all.add(way);
    return way;
  }

  @override
  Future<DirectWay> start(void Function(String data) tell) async {
    final way = _make();
    final name = 'offer ${_last++}';
    _asked[name] = way;
    tell(FakeOffer(name).write());
    return way;
  }

  @override
  Future<DirectWay> answer(Offer offer, void Function(String data) tell) async {
    final way = _make();
    final name = offer.description.split('\n').last;
    final other = _asked[name.substring('a='.length)]!;
    if (isCut || other._ways.isCut) return way;
    way._other = other;
    tell(Answer(offer.description).write());
    other
      .._other = way
      .._isAnswered = true;
    way._isAnswered = true;
    way._open();
    return way;
  }
}

/// One that passes the check of [SetupMessage.read].
class FakeOffer extends Offer {
  FakeOffer(String name) : super('m=application 9 x x\na=$name');
}

class FakeWay implements DirectWay {
  FakeWay(this._ways);

  final FakeWays _ways;
  FakeWay? _other;
  bool _isAnswered = false;
  final _received = StreamController<Uint8List>();
  @override
  final ValueNotifier<DirectState> state = ValueNotifier(
    DirectState.connecting,
  );

  /// Everything that this side sent.
  final sent = <Uint8List>[];

  void _open() {
    if (state.value == DirectState.connecting) state.value = DirectState.open;
  }

  @override
  Stream<Uint8List> get received => _received.stream;

  @override
  void hear(SetupMessage message) {
    if (message is Answer && _isAnswered) _open();
  }

  @override
  Future<void> send(Uint8List sealed) async {
    if (state.value != DirectState.open) throw StateError('Not open.');
    sent.add(sealed);
    _ways.onSend?.call(sealed);
    if (_ways.losesAll || (_ways.drops?.call(sealed) ?? false)) return;
    final other = _other!;
    scheduleMicrotask(() {
      if (other._received.isClosed) return;
      other._ways.onArrive?.call(sealed);
      other._received.add(sealed);
    });
  }

  /// The other device sends something of its own.
  void arrive(Uint8List piece) => _received.add(piece);

  @override
  Future<void> close() async {
    if (state.value == DirectState.ended) return;
    state.value = DirectState.ended;
    unawaited(_received.close());
    await _other?.close();
  }
}
