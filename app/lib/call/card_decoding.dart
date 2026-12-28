import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../state/settings.dart';
import 'share_sound.dart';

/// Has watched streams decoded on the graphics card, where the app can do that.
///
/// See `native/hw_watch/README.md`. The processor takes over whenever the card can't go on,
/// so there is nothing to report here. The details of a stream say which one it is.
class CardDecoding {
  @visibleForTesting
  CardDecoding(this._allow);

  final void Function(bool isAllowed) _allow;

  /// Null where this build of the app can't.
  static final CardDecoding? here = _find();

  static const _choice = 'streams.decode_on_card';

  static bool isWanted(Settings settings) =>
      settings.choice<bool>(_choice) ?? true;

  static void want(Settings settings, bool isWanted) =>
      settings.setChoice(_choice, isWanted ? null : false);

  /// Does what [settings] say from now on, also for streams that are open. Until this is
  /// called, nothing uses the card.
  void follow(Settings settings) {
    bool? last;
    void apply() {
      final wanted = isWanted(settings);
      if (wanted != last) _allow(last = wanted);
    }

    settings.addListener(apply);
    apply();
  }

  static CardDecoding? _find() {
    if (!Platform.isWindows) return null;
    try {
      final allow =
          DynamicLibrary.open(
            webRtcPath(Platform.operatingSystem, Platform.resolvedExecutable),
          ).lookupFunction<Void Function(Int32), void Function(int)>(
            'null9_decode_on_card',
          );
      return CardDecoding((isAllowed) => allow(isAllowed ? 1 : 0));
    } on ArgumentError {
      // Not in this build.
      return null;
    }
  }
}
