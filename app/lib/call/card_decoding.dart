import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../state/settings.dart';
import 'share_sound.dart';
import 'share_support.dart';

/// Has watched streams decoded on the graphics card, where the app can do that.
///
/// See `native/hw_watch/README.md`. The processor takes over whenever the card can't go on,
/// so there is nothing to report here. The details of a stream say which one it is. Only H.265
/// needs the card, so [ShareFormat.h265Played] says whether that works. It is for those who try
/// what comes after 0.5.0, because virus protection may block the program.
class CardDecoding {
  @visibleForTesting
  CardDecoding(this._allow, this._findH265);

  final void Function(bool isAllowed) _allow;

  /// Whether the card decodes H.265. This starts the program that does it, once.
  final Future<bool> Function() _findH265;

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
    var wantsH265 = false;
    Future<bool>? hasH265;
    void apply() {
      final wanted = isWanted(settings);
      if (wanted != last) _allow(last = wanted);
      if (wantsH265 == (wanted && settings.triesLater)) return;
      wantsH265 = !wantsH265;
      ShareFormat.h265Played.value = false;
      if (!wantsH265) return;
      // Streams that are open already stay as they are. Once it goes off, they ask again.
      unawaited(
        (hasH265 ??= _findH265().onError((_, _) => false)).then((has) {
          ShareFormat.h265Played.value = has && wantsH265;
        }),
      );
    }

    settings.addListener(apply);
    apply();
  }

  static CardDecoding? _find() {
    if (!Platform.isWindows) return null;
    try {
      final path = webRtcPath(
        Platform.operatingSystem,
        Platform.resolvedExecutable,
      );
      final allow = DynamicLibrary.open(path)
          .lookupFunction<Void Function(Int32), void Function(int)>(
            'null9_decode_on_card',
          );
      return CardDecoding(
        (isAllowed) => allow(isAllowed ? 1 : 0),
        () => Isolate.run(() => _startForH265(path)),
      );
    } on ArgumentError {
      // Not in this build.
      return null;
    }
  }

  static bool _startForH265(String path) =>
      DynamicLibrary.open(
        path,
      ).lookupFunction<Int32 Function(), int Function()>('null9_find_h265')() !=
      0;
}
