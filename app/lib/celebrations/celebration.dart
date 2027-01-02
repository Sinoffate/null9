import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// How many days a month can have. February has its 29th, because nobody says which year.
int daysIn(int month) => switch (month) {
  2 => 29,
  4 || 6 || 9 || 11 => 30,
  _ => 31,
};

/// Whether any year has this day.
bool isDay(int month, int day) =>
    month >= 1 && month <= 12 && day >= 1 && day <= daysIn(month);

/// Why someone is in a [Celebration]: for a day of their own, or for their years as a member.
@immutable
class CelebratedPerson {
  const CelebratedPerson({
    required this.userId,
    required this.name,
    this.words,
    this.years,
  });

  CelebratedPerson.fromJson(Json json)
    : userId = json['user_id'] as String,
      name = json['name'] as String,
      words = json['words'] as String?,
      years = json['years'] as int?;

  final String userId;
  final String name;

  /// What they wrote about their day. Show it as it is, without links or formatting.
  final String? words;

  /// How long they have been a member. Null for a day of their own.
  final int? years;
}

/// What a message about people's days says. Nobody ever says which year a day is from.
@immutable
class Celebration {
  const Celebration({
    required this.month,
    required this.day,
    required this.people,
  });

  /// Null for what is none, or is about a day that no year has.
  static Celebration? read(Object? json) => switch (json) {
    {
      'month': final int month,
      'day': final int day,
      'people': final Object people,
    }
        when isDay(month, day) =>
      Celebration(
        month: month,
        day: day,
        people: listOf(people, CelebratedPerson.fromJson),
      ),
    _ => null,
  };

  final int month;
  final int day;
  final List<CelebratedPerson> people;

  bool isAbout(String userId) => people.any((one) => one.userId == userId);
}

/// A day that this person wants celebrated.
@immutable
class OwnDay {
  const OwnDay({
    required this.id,
    required this.month,
    required this.day,
    required this.words,
  });

  OwnDay.fromJson(Json json)
    : id = json['id'] as String,
      month = json['month'] as int,
      day = json['day'] as int,
      words = json['words'] as String;

  final String id;
  final int month;
  final int day;
  final String words;
}

/// What this person has celebrated in one server. Nobody else can see it.
@immutable
class OwnCelebrations {
  const OwnCelebrations({
    this.days = const [],
    this.celebratesYears = false,
    this.isOn = false,
    this.channelId,
  });

  OwnCelebrations.fromJson(Json json)
    : days = [
        for (final day in listOf(json['days'], OwnDay.fromJson))
          if (isDay(day.month, day.day)) day,
      ],
      celebratesYears = json['celebrates_years'] as bool,
      isOn = json['is_on'] as bool,
      channelId = json['channel_id'] as String?;

  /// As on the server.
  static const mostDays = 5;

  final List<OwnDay> days;
  final bool celebratesYears;

  /// Whether the server has a channel for it.
  final bool isOn;

  /// That channel. Null if there is none, or this person can't see it.
  final String? channelId;
}
