import '../sounds/sound_player.dart';
import 'call_service.dart';
import 'check_room.dart';
import 'gated_tracks.dart';

/// What a check for bad sound needs from the calls, which own the microphone.
abstract interface class CheckMicrophone {
  /// Takes the microphone out of the call before the check opens it, so the others hear
  /// nothing of it. Null outside a call.
  ///
  /// [onUnmute] runs when the person unmutes themselves meanwhile. End the pause then.
  CallPause? pause({required void Function() onUnmute});

  /// Asks the system for the microphone. Gives why there is none.
  Future<MicrophoneProblem?> ask();

  /// Opens the page of the system that lets Null9 use the microphone. Throws a
  /// [CallException] where there is none.
  Future<void> openSettings();

  /// Opens the microphone as a call does. It carries silence until [isAllowed] is true.
  /// Unless it [isSent], WebRTC sends it only to this app, which drops it.
  Future<GatedMicrophone> open(
    bool Function() isAllowed, {
    required bool isSent,
    AudioDevice? device,
  });

  /// Call this once that microphone is closed.
  void closed();

  /// For one check.
  CheckRoom makeRoom();

  /// Plays the sentence.
  SoundPlayer get player;

  /// What a voice may use at most where the person is, or would be.
  int get kbps;
}

/// A call whose microphone is closed for a check. See [CallState.isChecking].
abstract interface class CallPause {
  /// Whether the others are silent on this device.
  set isQuiet(bool isQuiet);

  /// With [opensAgain], the microphone is as it was before, unless the person, a moderator
  /// or the app muted them meanwhile. Otherwise they stay muted. It does nothing once the
  /// call is over.
  Future<void> end({required bool opensAgain});
}
