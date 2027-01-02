import 'dart:ui' show PlatformDispatcher;

import 'moment.dart';

/// [text] with its times as plain words, for where no sign of a time can stand: as they are on
/// this device with [isLocal], and otherwise in UTC.
String readMoments(String text, {required bool isLocal}) => isLocal
    ? withLocalMoments(
        text,
        now: DateTime.now(),
        has24Hours: PlatformDispatcher.instance.alwaysUse24HourFormat,
      )
    : withoutMomentMarks(text);
