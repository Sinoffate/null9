/// A person can have a theme for each.
enum HalfOfDay {
  day,
  night;

  HalfOfDay get other => this == day ? night : day;

  /// Which one it is at [time]. [day] and [night] are when they start, in minutes after
  /// midnight on the clock of the device. The day can start after the night.
  static HalfOfDay at(DateTime time, {required int day, required int night}) {
    final minute = time.hour * 60 + time.minute;
    final isDay = day < night
        ? day <= minute && minute < night
        : day <= minute || minute < night;
    return isDay ? HalfOfDay.day : HalfOfDay.night;
  }
}
