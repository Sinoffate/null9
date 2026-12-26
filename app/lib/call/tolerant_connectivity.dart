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
  Future<List<ConnectivityResult>> checkConnectivity() async {
    try {
      return await _system.checkConnectivity();
    } catch (_) {
      return [ConnectivityResult.other];
    }
  }

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged async* {
    try {
      await _system.checkConnectivity();
    } catch (_) {
      return;
    }
    yield* _system.onConnectivityChanged;
  }
}
