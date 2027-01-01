import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What came from a headset, as far as the system says it.
sealed class HeadsetSign {
  const HeadsetSign();
}

/// Its button, without saying what for.
class HeadsetPress extends HeadsetSign {
  const HeadsetPress({required this.isPlay});

  /// Whether it was the play button, and not the one for calls.
  final bool isPlay;
}

/// It asks to be muted, or not to be any more. Windows keeps count by itself.
class HeadsetMute extends HeadsetSign {
  const HeadsetMute({required this.isMuted});

  final bool isMuted;
}

/// The part of the system that knows the buttons of headsets.
abstract interface class HeadsetSystem {
  /// Null where Null9 can't ask for them.
  static HeadsetSystem? forThisSystem() => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.windows => _ChannelSystem(),
    _ => null,
  };

  /// Whether the play button only works in place of the call button.
  bool get playIsInstead;

  /// Called with everything that comes in. The system waits for the answer.
  set onSign(Future<void> Function(HeadsetSign sign)? listener);

  /// Asks for the buttons, in place of what was asked for before.
  Future<void> start({required bool usesPlay, required bool isMuted});
  Future<void> stop();

  /// Tells the system about muting in the app, so that its own count stays right.
  Future<void> tellMuted(bool isMuted);
}

/// The other halves are `HeadsetButtons.kt` and `headset_buttons.cpp`.
class _ChannelSystem implements HeadsetSystem {
  _ChannelSystem() {
    _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('null9/headset');

  Future<void> Function(HeadsetSign sign)? _listener;

  @override
  set onSign(Future<void> Function(HeadsetSign sign)? listener) =>
      _listener = listener;

  @override
  bool get playIsInstead => defaultTargetPlatform == TargetPlatform.android;

  Future<void> _onCall(MethodCall call) async {
    final sign = switch ((call.method, call.arguments)) {
      ('press', 'call') => const HeadsetPress(isPlay: false),
      ('press', 'play') => const HeadsetPress(isPlay: true),
      ('mute', final bool isMuted) => HeadsetMute(isMuted: isMuted),
      _ => null,
    };
    if (sign != null) await _listener?.call(sign);
  }

  @override
  Future<void> start({required bool usesPlay, required bool isMuted}) async {
    await _tell('start', usesPlay);
    await tellMuted(isMuted);
  }

  @override
  Future<void> stop() => _tell('stop');

  @override
  Future<void> tellMuted(bool isMuted) => _tell('muted', isMuted);

  /// Without the buttons, the call goes on.
  Future<void> _tell(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // The system refused.
    } on MissingPluginException {
      // Android keeps no count.
    }
  }
}
