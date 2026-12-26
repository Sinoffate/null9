import 'dart:async';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';

/// Lets calls start on Linux systems without NetworkManager.
///
/// LiveKit asks for the network state before it connects, and the usual Linux
/// answer comes from NetworkManager. Without it that question fails, and so
/// would the call.
class TolerantConnectivity extends ConnectivityPlatform {
  TolerantConnectivity(this._system);

  final ConnectivityPlatform _system;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async =>
      await _ask() ?? [ConnectivityResult.other];

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged async* {
    if (await _ask() != null) yield* _system.onConnectivityChanged;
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
