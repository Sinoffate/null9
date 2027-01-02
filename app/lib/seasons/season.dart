import 'dart:ui';

import '../state/settings.dart';
import '../times/moment.dart' show monthNames;

/// What can fall, or rise, behind the messages. The names are in people's settings, so they
/// stay.
enum Season {
  /// Without colours of its own, it is a shade of the text.
  snow([]),
  leaves([Color(0xFFE0873A), Color(0xFFC0562F), Color(0xFFC9A24A)]),
  petals([Color(0xFFFF9DBD), Color(0xFFE87FA8)]),
  fireworks([Color(0xFFFFC94A), Color(0xFF6FA8FF)]);

  const Season(this.colours);

  /// What it is mixed from. It is drawn much weaker, see `Palette.seasons`.
  final List<Color> colours;
}

/// A day of any year.
class YearDay {
  const YearDay._(this.month, this.day);

  /// Null for a day that no year has.
  static YearDay? of(int month, int day) =>
      month < 1 || month > 12 || day < 1 || day > daysIn(month)
      ? null
      : YearDay._(month, day);

  /// Reads [code]. Null for anything else.
  static YearDay? read(String? code) {
    final match = _code.firstMatch(code ?? '');
    return match == null
        ? null
        : of(int.parse(match[1]!), int.parse(match[2]!));
  }

  static final _code = RegExp(r'^(\d{2})-(\d{2})$');

  /// With 29 February, which most years skip.
  static int daysIn(int month) => DateTime.utc(_leapYear, month + 1, 0).day;
  static const _leapYear = 2024;
  static const inYear = 366;

  final int month, day;

  /// As it is saved, such as "12-31".
  String get code => '${'$month'.padLeft(2, '0')}-${'$day'.padLeft(2, '0')}';

  /// From 0 to 365.
  int get place => DateTime.utc(
    _leapYear,
    month,
    day,
  ).difference(DateTime.utc(_leapYear)).inDays;

  /// Such as "31 December".
  String get words => '$day ${monthNames[month - 1]}';

  /// The day at [place], which starts again after the last one.
  static YearDay at(int place) {
    final date = DateTime.utc(_leapYear, 1, 1 + place % inYear);
    return YearDay._(date.month, date.day);
  }
}

/// The days of a season, with both ends. It can go over the end of a year.
class SeasonDays {
  const SeasonDays(this.from, this.to);

  final YearDay from, to;

  int get count => (to.place - from.place) % YearDay.inYear + 1;

  bool has(YearDay day) => (day.place - from.place) % YearDay.inYear < count;
}

/// What the person chose about the seasons. It stays on this device.
extension SeasonChoices on Settings {
  static String _on(Season season) => 'season.${season.name}.on';
  static String _from(Season season) => 'season.${season.name}.from';
  static String _to(Season season) => 'season.${season.name}.to';

  /// Whether the switch of [season] is on. It may have no days yet.
  bool hasSeason(Season season) =>
      triesLater && (choice<bool>(_on(season)) ?? false);
  void setSeason(Season season, {required bool isOn}) =>
      setChoice(_on(season), isOn ? true : null);

  bool get hasAnySeason => Season.values.any(hasSeason);

  YearDay? firstDayOf(Season season) =>
      YearDay.read(choice<String>(_from(season)));
  void setFirstDayOf(Season season, YearDay day) =>
      setChoice(_from(season), day.code);

  YearDay? lastDayOf(Season season) =>
      YearDay.read(choice<String>(_to(season)));
  void setLastDayOf(Season season, YearDay day) =>
      setChoice(_to(season), day.code);

  /// The days of [season]. Null while it is off, or one of the two is not chosen.
  SeasonDays? daysOf(Season season) {
    if (!hasSeason(season)) return null;
    return switch ((firstDayOf(season), lastDayOf(season))) {
      (final from?, final to?) => SeasonDays(from, to),
      _ => null,
    };
  }

  /// What shows on [day]. Of several, the one with the fewest days, or nobody would ever see
  /// fireworks in winter.
  Season? seasonOn(YearDay day) {
    Season? shown;
    var fewest = YearDay.inYear + 1;
    for (final season in Season.values) {
      final days = daysOf(season);
      if (days != null && days.has(day) && days.count < fewest) {
        shown = season;
        fewest = days.count;
      }
    }
    return shown;
  }

  /// For each season that hides another one, when that is, such as "On 31 December and
  /// 1 January you see the fireworks."
  List<String> get seasonOverlaps {
    final taken = <Season, List<int>>{};
    for (var place = 0; place < YearDay.inYear; place++) {
      final day = YearDay.at(place);
      final there = Season.values.where(
        (season) => daysOf(season)?.has(day) ?? false,
      );
      if (there.length > 1) (taken[seasonOn(day)!] ??= []).add(place);
    }
    return [
      for (final MapEntry(key: season, value: places) in taken.entries)
        '${_when(places)} you see the ${season.name}.',
    ];
  }

  static String _when(List<int> places) {
    if (places.length == YearDay.inYear) return 'On every day';
    final runs = <(int, int)>[];
    for (final place in places) {
      if (runs.lastOrNull case (final from, final to) when to == place - 1) {
        runs.last = (from, place);
      } else {
        runs.add((place, place));
      }
    }
    // One that goes over the end of the year is in two parts.
    if (runs.length > 1 && runs.first.$1 == 0 && runs.last.$2 == 365) {
      runs.first = (runs.removeLast().$1, runs.first.$2);
    }
    final parts = [
      for (final (from, to) in runs)
        if (from == to)
          'on ${YearDay.at(from).words}'
        else
          (to - from) % YearDay.inYear == 1
              ? 'on ${YearDay.at(from).words} and ${YearDay.at(to).words}'
              : 'from ${YearDay.at(from).words} to ${YearDay.at(to).words}',
    ];
    final words = parts.join(', and ');
    return '${words[0].toUpperCase()}${words.substring(1)}';
  }
}
