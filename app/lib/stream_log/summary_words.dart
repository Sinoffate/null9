import 'stream_summary.dart';

String _count(int number, String unit) =>
    number == 1 ? '1 $unit' : '$number ${unit}s';

int _minutes(Duration length) => (length.inSeconds / 60).round();

/// Such as "40 seconds", "2 minutes" and "1 hour 30 minutes".
String lengthInWords(Duration length) {
  if (length.inSeconds < 60) return _count(length.inSeconds, 'second');
  final minutes = _minutes(length);
  final (hours, rest) = (minutes ~/ 60, minutes % 60);
  return [
    if (hours > 0) _count(hours, 'hour'),
    if (rest > 0) _count(rest, 'minute'),
  ].join(' ');
}

/// Such as "Smooth for 58 of 60 minutes".
String smoothInWords(PictureSummary picture) {
  final PictureSummary(:sent, :rough) = picture;
  if (rough == Duration.zero) return 'Smooth all the time';
  if (rough >= sent) return 'Not smooth at any time';
  final isShort = sent < const Duration(minutes: 2);
  final all = isShort ? sent.inSeconds : _minutes(sent);
  final good = sent - rough;
  // Rounding must hide neither the trouble nor what went well.
  final smooth = (isShort ? good.inSeconds : _minutes(good)).clamp(1, all - 1);
  return 'Smooth for $smooth of ${_count(all, isShort ? 'second' : 'minute')}';
}

/// When the picture was not smooth, and why. [device] is what this one is called.
String roughTimeInWords(
  RoughTime time, {
  required String Function(DateTime time) timeOf,
  required String device,
}) {
  final what = switch (time.trouble) {
    PictureTrouble.lostConnection => 'your stream was gone',
    PictureTrouble.loss => 'parts of the picture got lost on the way',
    PictureTrouble.slowConnection => 'your connection was too slow',
    PictureTrouble.slowDevice => 'your $device was too slow',
  };
  return 'From ${timeOf(time.from)}, $what for ${lengthInWords(time.length)}.';
}

/// What the person can do next time against all of [troubles].
List<String> whatHelps(Set<PictureTrouble> troubles, {required bool isPhone}) =>
    [
      if (troubles.contains(PictureTrouble.slowConnection))
        isPhone
            ? 'Being closer to your Wi-Fi helps, and so does a lower resolution when '
                  'you start a stream.'
            : 'A cable instead of Wi-Fi helps most. So does a lower resolution when '
                  'you start a stream.'
      else if (troubles.contains(PictureTrouble.loss) ||
          troubles.contains(PictureTrouble.lostConnection))
        isPhone
            ? 'Being closer to your Wi-Fi helps.'
            : 'A cable instead of Wi-Fi helps most.',
      if (troubles.contains(PictureTrouble.slowDevice))
        'A lower resolution or fewer frames per second help, and so does closing other '
            '${isPhone ? 'apps' : 'programs'}.',
    ];

/// Why the page says nothing about the picture.
String whyNoPicture(NoPicture why) => switch (why) {
  NoPicture.obs =>
    'The picture came from OBS, so Null9 has no numbers about it. OBS shows dropped '
        'frames in its own window.',
  NoPicture.wayland || NoPicture.unknown =>
    "Null9 can't measure it on this system yet, so this page can't say whether it "
        'was smooth.',
  NoPicture.graphicsCard =>
    "Null9 can't measure a picture yet that the graphics card encodes, so this page "
        "can't say whether it was smooth.",
};
