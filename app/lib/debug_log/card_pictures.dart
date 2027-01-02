import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import '../call/share_sound.dart';
import 'debug_log.dart';
import 'log_entry.dart';

/// What the graphics card was doing when it refused a picture. `Step` in
/// `native/hw_show/card_failure.h` has the same list.
enum PictureFault {
  opening,
  shaders,
  planes,
  sharedPicture,
  drawing,
  waiting,
  size,
}

/// The graphics card refused to show a picture of someone's video.
class PictureRefused extends LogEntry {
  const PictureRefused(this.fault, {required this.code, required this.times});

  /// Null for one that this list does not have.
  final PictureFault? fault;

  /// Windows' number for it.
  final int code;

  /// How many pictures it refused since the app started, for any reason.
  final int times;

  @override
  String get kind => 'picture refused by the card';

  @override
  Map<String, Object?> get values => {
    'at': fault,
    'code': code,
    'times': times,
  };
}

/// Writes down when the graphics card can't show video. See `native/hw_show/README.md`.
class CardPictures {
  @visibleForTesting
  CardPictures(this._look);

  /// The last refusal, and how many there were.
  final ({int times, int step, int code}) Function() _look;

  /// Null where this build of the app shows video in another way.
  static final CardPictures? here = _find();

  static const _looksEvery = Duration(seconds: 10);

  /// Looks now and then from now on, until the timer is cancelled.
  Timer follow(DebugLog log) {
    var written = (times: 0, step: -1, code: 0);
    return Timer.periodic(_looksEvery, (_) {
      final now = _look();
      if (now.times == written.times) return;
      // A card that refuses one picture often refuses them all.
      final isSame = now.step == written.step && now.code == written.code;
      if (isSame && now.times < written.times * 10) return;
      written = now;
      log.add(
        PictureRefused(
          PictureFault.values.elementAtOrNull(now.step),
          code: now.code,
          times: now.times,
        ),
      );
    });
  }

  static CardPictures? _find() {
    if (!Platform.isWindows) return null;
    try {
      final look =
          DynamicLibrary.open(
            webRtcPath(Platform.operatingSystem, Platform.resolvedExecutable),
          ).lookupFunction<
            Int32 Function(Pointer<Int32>, Pointer<Int32>),
            int Function(Pointer<Int32>, Pointer<Int32>)
          >('null9_show_failures');
      return CardPictures(
        () => using((arena) {
          final step = arena<Int32>();
          final code = arena<Int32>();
          final times = look(step, code);
          return (times: times, step: step.value, code: code.value);
        }),
      );
    } on ArgumentError {
      // Not in this build.
      return null;
    }
  }
}
