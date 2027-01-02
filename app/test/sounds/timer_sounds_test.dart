import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/sounds/call_sounds.dart';
import 'package:null9/sounds/tone_choice.dart';
import 'package:null9/sounds/tones.dart';

import '../fake_call_service.dart';
import '../fake_voice.dart';
import 'call_sounds_test.dart' show FakePlayer;

void main() {
  void run(void Function(CallSounds sounds, FakeCallService calls) body) =>
      fakeAsync((time) {
        final calls = FakeCallService();
        final voice = voiceFor(calls);
        final sounds = CallSounds(voice: voice, player: FakePlayer());
        body(sounds, calls);
        time.elapse(const Duration(seconds: 1));
        sounds.dispose();
        voice.dispose();
        time.flushMicrotasks();
      });

  List<Tone> played(CallSounds sounds) => [
    for (final (tone, _) in (sounds.player! as FakePlayer).played) tone,
  ];

  test('A timer is heard also by someone without sounds for muting', () {
    run((sounds, _) {
      sounds.voice.change(sounds.voice.settings.withSounds(false));
      sounds.timer(Tone.timeUp);
      expect(played(sounds), [Tone.timeUp]);
    });
  });

  test('Someone who is deafened hears no timer', () {
    run((sounds, calls) {
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        isMuted: true,
        isDeafened: true,
      );
      sounds.timer(Tone.timeUp);
      expect(played(sounds), isNot(contains(Tone.timeUp)));
    });
  });

  test('A phone plays it too, at the usual volume', () {
    final heard = <List<int>>[];
    final voice = voiceFor(FakeCallService());
    final sounds = CallSounds(
      voice: voice,
      player: null,
      playOnPhone: (samples) async {
        heard.add(samples);
        return true;
      },
    )..timer(Tone.breakOver);
    final loudest = Tone.breakOver
        .samples(const ToneChoice().style)
        .reduce((a, b) => a > b ? a : b);
    expect(heard.single.reduce((a, b) => a > b ? a : b), lessThan(loudest));
    sounds.dispose();
    voice.dispose();
  });
}
