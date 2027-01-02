import 'celebration.dart';

/// What a server keeps about the days that people want celebrated. Each person only ever
/// sees and changes what is their own.
abstract interface class CelebrationApi {
  Future<OwnCelebrations> of(String serverId);

  /// Adds a day of this person. There is no way to say a year.
  Future<void> addDay(
    String serverId, {
    required int month,
    required int day,
    required String words,
  });

  /// Removes it for good, also from the messages about it.
  Future<void> removeDay(String serverId, String dayId);

  /// Says whether the years of this person as a member are celebrated.
  Future<void> celebrateYears(String serverId, {required bool isOn});

  /// Takes this person out of one message. Their days stay for next year.
  Future<void> takeOut(String messageId);
}
