import 'dart:math';

import 'stream_summary.dart';

/// Counts during one stream. Who watches is only here, and is gone with this object.
class StreamCount {
  StreamCount(this.startedAt);

  /// How often to [look].
  static const every = Duration(seconds: 2);

  /// Looks that are further apart have a break between them, in which nobody watched or the
  /// computer slept.
  static const _longestStep = Duration(seconds: 6);

  /// A trouble that comes back sooner is still the same one.
  static const _rest = Duration(seconds: 10);

  /// Anything shorter is not worth telling.
  static const _shortest = Duration(seconds: 10);

  /// How long a picture may take to get sharp. The library begins with little data and then
  /// finds out how much gets through, which looks like a slow connection.
  static const _settling = Duration(seconds: 30);

  /// How many times with trouble to keep.
  static const _most = 3;

  final DateTime startedAt;
  final _people = <String>{};
  int _mostViewers = 0;

  Duration _sent = Duration.zero;
  DateTime? _lastLook;

  /// When the picture began to go out, after the last break.
  DateTime? _sentSince;
  final _times = <_Time>[];

  /// Takes in who watches now, by the ids of the people.
  void see(Iterable<String> people) {
    final now = people.toSet();
    _people.addAll(now);
    _mostViewers = max(_mostViewers, now.length);
  }

  /// Says how the picture does [now]. Call it only while one should go out.
  void look(DateTime now, PictureTrouble? trouble) {
    final last = _lastLook;
    final step = last == null ? null : now.difference(last);
    final goesOn = step != null && !step.isNegative && step <= _longestStep;
    final from = goesOn ? last! : now.subtract(every);
    _lastLook = now;
    _sent += now.difference(from);
    if (!goesOn) _sentSince = from;
    if (trouble == null) return;
    final before = _times.where((time) => time.trouble == trouble).lastOrNull;
    if (before != null &&
        before.to.isAfter(_sentSince!) &&
        from.difference(before.to) <= _rest) {
      before.to = now;
    } else {
      final isFirst = from.difference(_sentSince!) < _shortest;
      _times.add(_Time(trouble, from, now, isFirst: isFirst));
    }
  }

  /// What is left of it all. [noPicture] says why nothing can be known about the picture.
  StreamSummary end(
    DateTime now, {
    required String? id,
    required String? channelId,
    required String? title,
    NoPicture? noPicture,
  }) {
    final hasPicture = noPicture == null && _sent > Duration.zero;
    return StreamSummary(
      id: id,
      channelId: channelId,
      title: title,
      startedAt: startedAt,
      endedAt: now.isBefore(startedAt) ? startedAt : now,
      mostViewers: _mostViewers,
      allViewers: _people.length,
      picture: hasPicture ? _picture() : null,
      noPicture: hasPicture || _people.isEmpty && noPicture == null
          ? null
          : noPicture ?? NoPicture.unknown,
    );
  }

  PictureSummary _picture() {
    final times = [
      for (final time in _times)
        if (time.length >= (time.isFirst ? _settling : _shortest)) time,
    ];
    // Two troubles can come at the same time.
    var rough = Duration.zero;
    DateTime? until;
    for (final time in times) {
      final from = until != null && until.isAfter(time.from)
          ? until
          : time.from;
      if (!time.to.isAfter(from)) continue;
      rough += time.to.difference(from);
      until = time.to;
    }
    final longest = ([
      ...times,
    ]..sort((a, b) => b.length.compareTo(a.length))).take(_most).toSet();
    return PictureSummary(
      sent: _sent,
      rough: rough < _sent ? rough : _sent,
      times: [
        for (final time in times)
          if (longest.contains(time))
            RoughTime(
              trouble: time.trouble,
              from: time.from,
              length: time.length,
            ),
      ],
      moreTimes: times.length - longest.length,
    );
  }
}

class _Time {
  _Time(this.trouble, this.from, this.to, {required this.isFirst});

  final PictureTrouble trouble;
  final DateTime from;
  DateTime to;

  /// Whether the picture had just begun to go out.
  final bool isFirst;

  Duration get length => to.difference(from);
}
