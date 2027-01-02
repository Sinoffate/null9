import 'dart:async';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';

import '../home_network/home_ways.dart';

/// Lets calls start where the system's answer would stop them without a reason.
///
/// LiveKit asks for the network state before it connects. The usual Linux answer comes from
/// NetworkManager. Without it that question fails, and so would the call. Windows only
/// counts networks that lead to the internet, and Android may choose none at all, but a
/// server at home needs no internet.
class TolerantConnectivity extends ConnectivityPlatform {
  TolerantConnectivity(this._system, {HomeWays? ways})
    : _ways = ways ?? homeWays;

  final ConnectivityPlatform _system;
  final HomeWays _ways;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async =>
      _corrected(await _ask() ?? [ConnectivityResult.other]);

  List<ConnectivityResult> _corrected(List<ConnectivityResult> found) =>
      _ways.hasOpen && found.every((one) => one == ConnectivityResult.none)
      ? [ConnectivityResult.other]
      : found;

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged async* {
    final first = await _ask();
    if (first == null) return;
    final changes = StreamController<List<ConnectivityResult>>();
    var last = first;
    var hadOpen = _ways.hasOpen;
    void onWays() {
      if (_ways.hasOpen == hadOpen) return;
      hadOpen = _ways.hasOpen;
      changes.add(_corrected(last));
    }

    final fromSystem = _system.onConnectivityChanged.listen(
      (found) => changes.add(_corrected(last = found)),
      onError: changes.addError,
      onDone: () => unawaited(changes.close()),
    );
    _ways.addListener(onWays);
    try {
      yield* changes.stream;
    } finally {
      _ways.removeListener(onWays);
      await fromSystem.cancel();
    }
  }

  /// Returns null if the system cannot say.
  ///
  /// Without a message bus the question fails a second time in the background,
  /// so this catches everything that goes wrong while asking.
  Future<List<ConnectivityResult>?> _ask() {
    final answer = Completer<List<ConnectivityResult>?>();
    runZonedGuarded(
      () async {
        final result = await _system.checkConnectivity();
        if (!answer.isCompleted) answer.complete(result);
      },
      (_, _) {
        if (!answer.isCompleted) answer.complete(null);
      },
    );
    return answer.future;
  }
}
