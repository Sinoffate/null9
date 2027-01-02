import 'package:flutter/foundation.dart';

/// Why the picture of a stream did not get through well from this device to the server.
enum PictureTrouble {
  /// There was no connection for a while.
  lostConnection,

  /// Parts of the picture got lost on the way.
  loss,
  slowConnection,

  /// The computer could not keep up with making the picture.
  slowDevice,
}

/// Why nothing is known about the picture of a stream that someone watched.
enum NoPicture {
  /// It came from OBS, and only passed through Null9.
  obs,

  /// Only in older summaries: a program of its own sent the picture under Wayland, and did
  /// not say how that went.
  wayland,

  /// The same for the encoder of a graphics card.
  graphicsCard,

  /// The system gave no numbers.
  unknown,
}

/// A time in which the picture had one trouble.
@immutable
class RoughTime {
  const RoughTime({
    required this.trouble,
    required this.from,
    required this.length,
  });

  final PictureTrouble trouble;
  final DateTime from;
  final Duration length;
}

/// How the picture did on its way from this device to the server.
@immutable
class PictureSummary {
  const PictureSummary({
    required this.sent,
    required this.rough,
    required this.times,
    this.moreTimes = 0,
  });

  /// How long a picture went out, which is only while someone watches.
  final Duration sent;

  /// The part of [sent] that had any trouble.
  final Duration rough;

  /// The longest times with trouble, in the order in which they came.
  final List<RoughTime> times;

  /// How many shorter ones there were besides.
  final int moreTimes;
}

/// How one stream of this device went. It counts viewers and never says who they were.
@immutable
class StreamSummary {
  const StreamSummary({
    required this.startedAt,
    required this.endedAt,
    required this.mostViewers,
    required this.allViewers,
    this.id,
    this.channelId,
    this.title,
    this.picture,
    this.noPicture,
  });

  /// The id of the stream on the server. Null if the server has none for it.
  final String? id;

  /// Where it was. Null if that was never known.
  final String? channelId;

  /// What the person called it. Null if they gave it no title.
  final String? title;
  final DateTime startedAt;
  final DateTime endedAt;

  /// How many people watched at the same time at most.
  final int mostViewers;

  /// How many people watched at any time.
  final int allViewers;

  /// Null if nobody watched, and if there is a reason in [noPicture].
  final PictureSummary? picture;
  final NoPicture? noPicture;

  Duration get length => endedAt.difference(startedAt);

  Map<String, Object?> toJson() => {
    'id': ?id,
    'channel': ?channelId,
    'title': ?title,
    'from': startedAt.millisecondsSinceEpoch,
    'to': endedAt.millisecondsSinceEpoch,
    'most': mostViewers,
    'all': allViewers,
    'without': ?noPicture?.name,
    if (picture case final picture?)
      'picture': {
        'sent': picture.sent.inSeconds,
        'rough': picture.rough.inSeconds,
        'more': picture.moreTimes,
        'times': [
          for (final time in picture.times)
            {
              'why': time.trouble.name,
              'from': time.from.millisecondsSinceEpoch,
              'seconds': time.length.inSeconds,
            },
        ],
      },
  };

  /// Null if [json] is not one.
  static StreamSummary? fromJson(Object? json) {
    if (json
        case {
          'from': final int from,
          'to': final int to,
          'most': final int most,
          'all': final int all,
        }
        when _isTime(from) && _isTime(to)) {
      final why = json['without'];
      final noPicture = NoPicture.values.asNameMap()[why];
      final picture = _picture(json['picture']);
      if (why != null && noPicture == null) return null;
      if (json['picture'] != null && picture == null) return null;
      return StreamSummary(
        id: switch (json['id']) {
          final String id => id,
          _ => null,
        },
        channelId: switch (json['channel']) {
          final String id => id,
          _ => null,
        },
        title: switch (json['title']) {
          final String title => title,
          _ => null,
        },
        startedAt: DateTime.fromMillisecondsSinceEpoch(from),
        endedAt: DateTime.fromMillisecondsSinceEpoch(to),
        mostViewers: most,
        allViewers: all,
        picture: picture,
        noPicture: noPicture,
      );
    }
    return null;
  }

  static PictureSummary? _picture(Object? json) {
    if (json case {
      'sent': final int sent,
      'rough': final int rough,
      'more': final int more,
      'times': final List<Object?> times,
    }) {
      final read = [for (final time in times) ?_time(time)];
      if (read.length != times.length) return null;
      return PictureSummary(
        sent: Duration(seconds: sent),
        rough: Duration(seconds: rough),
        times: read,
        moreTimes: more,
      );
    }
    return null;
  }

  static RoughTime? _time(Object? json) {
    if (json
        case {
          'why': final String why,
          'from': final int from,
          'seconds': final int seconds,
        }
        when _isTime(from)) {
      final trouble = PictureTrouble.values.asNameMap()[why];
      if (trouble == null) return null;
      return RoughTime(
        trouble: trouble,
        from: DateTime.fromMillisecondsSinceEpoch(from),
        length: Duration(seconds: seconds),
      );
    }
    return null;
  }

  /// Whether a [DateTime] can hold it.
  static bool _isTime(int milliseconds) =>
      milliseconds.abs() <= 8640000000000000;
}
