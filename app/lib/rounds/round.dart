import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// How a round came to its end.
enum RoundEnd {
  everyoneReady,
  timeUp,
  stopped;

  static RoundEnd _read(String name) => switch (name) {
    'everyone_ready' => everyoneReady,
    'time_up' => timeUp,
    // Also whatever a newer server says.
    _ => stopped,
  };
}

/// Something short that the people in one call do together, as the server describes it.
@immutable
class Round {
  const Round({
    required this.id,
    required this.kind,
    required this.startedBy,
    required this.text,
    required this.secondsLeft,
    this.ready = const {},
    this.end,
    this.endedBy,
    this.json = const {},
  });

  Round.fromJson(this.json)
    : id = json['id'] as String,
      kind = json['kind'] as String,
      startedBy = json['started_by'] as String,
      text = json['text'] as String,
      secondsLeft = json['seconds_left'] as int,
      ready = json['kind'] == readyCheck
          ? {
              for (final person in json['people'] as List)
                (person as Json)['user_id'] as String: person['ready'] as bool,
            }
          : const {},
      end = switch (json['ended']) {
        final String how => RoundEnd._read(how),
        _ => null,
      },
      endedBy = json['ended_by'] as String?;

  /// The one [kind] that this version of the app knows.
  static const readyCheck = 'ready_check';

  /// All that the server said, for the parts that only one [kind] has.
  final Json json;

  final String id;
  final String kind;
  final String startedBy;

  /// Says what it is about, for a [kind] that this version does not know.
  final String text;

  /// When this was said.
  final int secondsLeft;

  /// Everyone who is asked, and whether they are ready.
  final Map<String, bool> ready;

  /// Null while it goes on.
  final RoundEnd? end;

  /// Who stopped it. Null also when too few people were left.
  final String? endedBy;

  bool get isReadyCheck => kind == readyCheck;

  int get readyCount => ready.values.where((isReady) => isReady).length;
}
