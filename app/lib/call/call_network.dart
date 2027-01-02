import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show WebRTC;

import 'network_changes.dart';

/// Has the connections of calls send over the network that this device uses now.
///
/// The media library likes some networks better than others, and would go on sending over
/// one that is gone for more than 3 seconds. The other half is `CallNetwork.kt` on Android,
/// and `null9PreferNetwork` in `native/fix_flutter_webrtc.cmake` on Windows and Linux.
class CallNetwork {
  static const _channel = MethodChannel('null9/call_network');

  /// A way that worked is checked every 2.5 seconds otherwise.
  static const _checkEvery = Duration(milliseconds: 100);
  static const _giveUpAfter = Duration(milliseconds: 500);
  static const _move = Duration(seconds: 10);
  static NetworkKind? _kind;
  static Timer? _calmDown;

  static Future<void> prefer(NetworkKind kind) {
    _kind = kind;
    return preferAgain();
  }

  /// New settings for a connection take the preference away.
  static Future<void> preferAgain() async {
    final kind = _kind;
    if (kind == null) return;
    if (!Platform.isAndroid) {
      // A slow answer would be taken for none, so only while it moves.
      _calmDown?.cancel();
      _calmDown = Timer(_move, () => unawaited(_tell(kind)));
      return _tell(kind, giveUpAfter: _giveUpAfter, checkEvery: _checkEvery);
    }
    try {
      await _channel.invokeMethod<void>('prefer', kind.name);
    } on PlatformException {
      // Then it takes longer, as without this.
    }
  }

  /// [giveUpAfter] is how long a way may go without an answer. With zero, the media library
  /// decides.
  static Future<void> _tell(
    NetworkKind kind, {
    Duration giveUpAfter = Duration.zero,
    Duration checkEvery = Duration.zero,
  }) async {
    try {
      await WebRTC.invokeMethod<void, void>('null9PreferNetwork', {
        'kind': kind.name,
        'giveUpAfter': giveUpAfter.inMilliseconds,
        'checkEvery': checkEvery.inMilliseconds,
      });
    } on PlatformException {
      // Then it takes longer, as without this.
    } on MissingPluginException {
      // Only our own build of the library can do it.
    }
  }
}
