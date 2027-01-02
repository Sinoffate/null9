import 'package:flutter/foundation.dart';

import '../stream_log/summary_words.dart';

/// How full the phone is at one moment.
@immutable
class BatteryReading {
  const BatteryReading({
    required this.percent,
    required this.isPluggedIn,
    required this.at,
  });

  final int percent;
  final bool isPluggedIn;

  /// The time since the phone started, which goes on while it sleeps.
  final Duration at;
}

/// What the battery of the whole phone lost in a call, without the time on a charger.
@immutable
class BatteryUse {
  const BatteryUse({
    required this.from,
    required this.to,
    required this.lost,
    required this.time,
    required this.wasPluggedIn,
  });

  /// Null if the phone was charged in between, so that one pair of numbers would mislead.
  final int? from;
  final int to;
  final int lost;
  final Duration time;
  final bool wasPluggedIn;

  /// Before that, the numbers mean little.
  static const shortest = Duration(minutes: 10);

  String inWords({required bool isOver}) {
    final name = isOver ? 'Battery' : 'Battery so far';
    final time = lengthInWords(this.time);
    return switch (from) {
      null when lost == 0 => '$name: nothing lost in $time',
      null => '$name: $lost % lost in $time',
      _ when lost == 0 => '$name: still $to % after $time',
      final from => '$name: $from to $to % in $time',
    };
  }

  /// What the numbers hold. It always stands beside them.
  String get meaning =>
      'The whole phone, with other apps and the screen'
      '${wasPluggedIn ? '. Without the time when it was charging.' : ''}';
}

/// Adds up the readings of one call.
class BatteryTally {
  BatteryReading? _last;
  int? _from;
  int _to = 0;
  int _lost = 0;
  Duration _time = Duration.zero;

  /// How often the phone began to live from its battery in this call.
  int _stretches = 0;
  bool _wasPluggedIn = false;

  void add(BatteryReading now) {
    final last = _last;
    _last = now;
    if (last != null && !last.isPluggedIn) {
      _lost += last.percent - now.percent;
      _time += now.at - last.at;
      _to = now.percent;
    }
    if (now.isPluggedIn) {
      _wasPluggedIn = true;
    } else if (last == null || last.isPluggedIn) {
      _stretches++;
      _from = _to = now.percent;
    }
  }

  /// Null while there is too little to say.
  BatteryUse? get use => _time < BatteryUse.shortest
      ? null
      : BatteryUse(
          from: _stretches == 1 ? _from : null,
          to: _to,
          // Android can correct itself upwards.
          lost: _lost < 0 ? 0 : _lost,
          time: _time,
          wasPluggedIn: _wasPluggedIn,
        );
}
