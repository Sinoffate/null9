import 'dart:async';

import 'call_access.dart';
import 'call_service.dart';
import 'media_keys.dart';
import 'share_part.dart';

/// One share by a program of its own, from choosing to its end. See "Sharing from a
/// separate part" in `docs/call-keys.md`.
class SeparateShare {
  /// Takes over a program that has just started. [_askForPlace] gives null when the server
  /// has no place for it right now, and throws a [CallException] when this person may not
  /// share. [_onChanged] runs when [isEncrypted] or [height] may have changed.
  SeparateShare({
    required this.name,
    required this._part,
    required this._keys,
    required this._askForPlace,
    required this._onChanged,
  }) {
    _part.reports.listen(_onReport);
    unawaited(_part.ended.then(_onEnd));
  }

  static const _tryAgainAfter = Duration(seconds: 1);

  /// How long to try to connect before the share ends.
  static const _longestBreak = Duration(seconds: 30);

  /// What the media server must call it, and the name of its key.
  final String name;
  final SharePart _part;
  final MediaKeys _keys;
  final Future<SharePlace?> Function() _askForPlace;
  final void Function() _onChanged;

  final _ended = Completer<String?>();
  PartLimits? _limits;
  Timer? _nextTry;
  Timer? _giveUp;
  bool _isStopping = false;
  bool _isSending = false;

  /// Why we stopped it, in words for the person.
  String? _problem;

  /// How many lines the chosen screen or window has. Null until there is one.
  int? get height => _height;
  int? _height;

  /// Whether pictures go out, encrypted. The program has seen that itself.
  bool get isEncrypted => _isSending && _keys.slot != null;

  /// Completes once the program has ended, with what to tell the person. That is null when
  /// they ended it themselves.
  Future<String?> get ended => _ended.future;

  /// Lets the person choose, and connects. Completes once it has a place in the call, or
  /// has ended.
  Future<void> start(PartLimits limits) async {
    _limits = limits;
    final chosen = await _part.choose(name, limits);
    if (chosen == null || _isStopping) return;
    _height = chosen.$2;
    unawaited(_keys.lend(_part, name));
    _onChanged();
    await _connect();
  }

  void limit(PartLimits limits) {
    if (limits == _limits) return;
    _limits = limits;
    unawaited(_part.limit(limits));
  }

  /// Completes once the program has ended.
  Future<void> stop() {
    _isStopping = true;
    _stopTrying();
    unawaited(_part.stop());
    return ended;
  }

  Future<void> _connect() async {
    _giveUp ??= Timer(
      _longestBreak,
      () => _stopFor('Your share ended, because its connection was lost.'),
    );
    final SharePlace? place;
    try {
      place = await _askForPlace();
    } on CallException catch (error) {
      return _stopFor(error.message);
    } on CallAccessException catch (error) {
      return _stopFor(error.message);
    }
    if (_isStopping) return;
    if (place == null) return _tryAgain();
    await _part.connect(address: place.server, token: place.token);
  }

  void _tryAgain() {
    _nextTry?.cancel();
    _nextTry = Timer(_tryAgainAfter, _connect);
  }

  void _stopTrying() {
    _nextTry?.cancel();
    _giveUp?.cancel();
    _giveUp = null;
  }

  void _stopFor(String problem) {
    if (_isStopping) return;
    _problem = problem;
    unawaited(stop());
  }

  void _onReport(ShareReport report) {
    if (_isStopping) return;
    switch (report) {
      case ShareReport.connected:
        _stopTrying();
      case ShareReport.encrypted:
        _isSending = true;
      case ShareReport.lost:
        _isSending = false;
        _tryAgain();
    }
    _onChanged();
  }

  void _onEnd(ShareEnd end) {
    _isStopping = true;
    _isSending = false;
    _stopTrying();
    _keys.takeBack(_part);
    _ended.complete(switch (end) {
      ShareEnd.stopped ||
      ShareEnd.nothingChosen ||
      ShareEnd.captureEnded => _problem,
      ShareEnd.notEncrypted =>
        'Your share ended, because its encryption did not work.',
      ShareEnd.broken || ShareEnd.crashed =>
        _problem ??
            'Your share ended, because the program that captures your screen '
                'stopped working.',
    });
  }
}
