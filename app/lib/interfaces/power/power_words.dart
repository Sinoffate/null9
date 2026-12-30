import '../scene_people.dart';

/// Made-up lines for the mood, about a place, the weather or time.
///
/// None may sound like a fact about encryption, being heard, recording or who is here, or as
/// if a button did nothing. Ask for a security review before you add one.
abstract final class PowerWords {
  /// On black, when this person changes to another line.
  static const captions = [
    'You have been here before.',
    'It was warmer here yesterday.',
    'The clock stopped just before you came.',
    'The street was longer last time.',
  ];

  /// Beside the light switch.
  static const whispers = [
    'The rain forgot to land.',
    'The moon is late tonight.',
    'It was yesterday for a moment.',
  ];

  /// The same one for the same [id].
  static String captionOf(String id) =>
      captions[steadyNumber(id) % captions.length];
  static String whisperOf(String id) =>
      whispers[steadyNumber(id) % whispers.length];
}
