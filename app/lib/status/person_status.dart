import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// How someone wants to be found.
enum Availability {
  online('online', 'Online'),
  away('away', 'Away'),
  doNotDisturb('do_not_disturb', 'Do not disturb');

  const Availability(this.id, this.title);

  /// As the server calls it.
  final String id;
  final String title;
}

/// What someone says about themselves for now.
@immutable
class PersonStatus {
  const PersonStatus({
    this.availability = Availability.online,
    this.emoji = '',
    this.words = '',
    this.endsAt,
  });

  /// Something that only a newer server knows counts as online.
  PersonStatus.fromJson(Json json)
    : availability = Availability.values.firstWhere(
        (one) => one.id == json['availability'],
        orElse: () => Availability.online,
      ),
      emoji = json['emoji'] as String,
      words = json['words'] as String,
      endsAt = switch (json['ends_at']) {
        final String time => DateTime.parse(time).toLocal(),
        _ => null,
      };

  /// How many characters the server takes.
  static const mostCharacters = 128;

  /// As the server counts them.
  static int charactersIn(String words) => words.trim().runes.length;

  final Availability availability;

  /// Empty without one.
  final String emoji;

  /// Their own words, so as untrusted as a message.
  final String words;

  /// When the emoji and the words go away. The rest stays until the person changes it.
  final DateTime? endsAt;

  /// The emoji and the words, or nothing.
  String get line => [emoji, words].where((part) => part.isNotEmpty).join(' ');

  /// The same words with another choice.
  PersonStatus having(Availability availability) => PersonStatus(
    availability: availability,
    emoji: emoji,
    words: words,
    endsAt: endsAt,
  );

  Json toJson() => {
    'availability': availability.id,
    'emoji': emoji,
    'words': words,
    'ends_at': endsAt?.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is PersonStatus &&
      other.availability == availability &&
      other.emoji == emoji &&
      other.words == words &&
      other.endsAt == endsAt;

  @override
  int get hashCode => Object.hash(availability, emoji, words, endsAt);
}
