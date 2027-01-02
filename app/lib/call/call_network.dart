import 'dart:io';

import 'package:flutter/services.dart';

import 'network_changes.dart';

/// Has the connections of calls send over the network that this phone uses now.
///
/// The media library likes Wi-Fi better than mobile data, and would go on sending over a
/// Wi-Fi that is gone for more than 3 seconds. The other half is `CallNetwork.kt`. Windows
/// and Linux don't have this yet.
class CallNetwork {
  static const _channel = MethodChannel('null9/call_network');
  static NetworkKind? _kind;

  static Future<void> prefer(NetworkKind kind) {
    _kind = kind;
    return preferAgain();
  }

  /// New settings for a connection take the preference away.
  static Future<void> preferAgain() async {
    final kind = _kind;
    if (kind == null || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('prefer', kind.name);
    } on PlatformException {
      // Then it takes longer, as without this.
    }
  }
}
