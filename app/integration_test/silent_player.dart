import 'package:null9/sounds/own_sounds.dart';
import 'package:null9/sounds/tone_choice.dart';
import 'package:null9/sounds/tone_player.dart';
import 'package:null9/sounds/tones.dart';

/// Writes down which sounds would play.
class SilentPlayer implements TonePlayer {
  final played = <Tone>[];

  @override
  Future<bool> play(Tone tone, ToneChoice choice, {String? speakerId}) async {
    played.add(tone);
    return true;
  }

  @override
  OwnSounds get own => throw UnimplementedError();
}
