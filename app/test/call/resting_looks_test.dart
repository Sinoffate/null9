import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/resting_looks.dart';

void main() {
  bool look({
    bool isOffScreen = true,
    bool followsVoices = false,
    bool hasEvenVoices = false,
    bool hasOpenMicrophone = false,
    bool isPlayingSound = false,
    bool hearsWhisper = false,
    bool hasPrioritySpeaker = false,
  }) => mayLookLess(
    isOffScreen: isOffScreen,
    followsVoices: followsVoices,
    hasEvenVoices: hasEvenVoices,
    hasOpenMicrophone: hasOpenMicrophone,
    isPlayingSound: isPlayingSound,
    hearsWhisper: hearsWhisper,
    hasPrioritySpeaker: () => hasPrioritySpeaker,
  );

  test('looks less while nobody sees or needs who is talking', () {
    expect(look(), isTrue);
  });

  test('looks at once while anything needs it', () {
    expect(
      {
        'on the screen': look(isOffScreen: false),
        'reading aloud': look(followsVoices: true),
        'even voices': look(hasEvenVoices: true),
        'an open microphone': look(hasOpenMicrophone: true),
        'a sound': look(isPlayingSound: true),
        'a whisper': look(hearsWhisper: true),
        'a priority speaker': look(hasPrioritySpeaker: true),
      }.entries.where((one) => one.value),
      isEmpty,
    );
  });
}
