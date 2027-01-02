/// Whether nothing needs to know at once who is talking: nobody sees it, and no sound
/// depends on it. Whatever else comes to need it has to be asked about here.
bool mayLookLess({
  required bool isOffScreen,

  /// Something that isn't drawn, such as reading aloud, waits for voices.
  required bool followsVoices,
  required bool hasEvenVoices,
  required bool hasOpenMicrophone,
  required bool isPlayingSound,
  required bool hearsWhisper,

  /// Only asked when nothing else speaks against it.
  required bool Function() hasPrioritySpeaker,
}) =>
    isOffScreen &&
    !followsVoices &&
    !hasEvenVoices &&
    !hasOpenMicrophone &&
    !isPlayingSound &&
    !hearsWhisper &&
    !hasPrioritySpeaker();
