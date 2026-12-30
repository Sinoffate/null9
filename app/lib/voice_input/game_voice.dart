import 'package:flutter/foundation.dart';
import 'package:global_keys/global_keys.dart';

import 'voice_settings.dart';

/// What a person set for one game, in place of some of their microphone choices. Null leaves
/// a choice as it is.
@immutable
class GameVoice {
  const GameVoice({this.mode, this.talkKey, this.joinSounds});

  final VoiceMode? mode;
  final HoldTrigger? talkKey;
  final double? joinSounds;

  /// [normal], with what is set here.
  VoiceSettings over(VoiceSettings normal) {
    var settings = normal;
    if (mode case final mode?) settings = settings.withMode(mode);
    if (talkKey case final key?) settings = settings.withTalkKey(key);
    if (joinSounds case final volume?) {
      settings = settings.withJoinSounds(volume);
    }
    return settings;
  }

  GameVoice withoutKey() => GameVoice(mode: mode, joinSounds: joinSounds);

  /// Without what differs between [before] and [after], because the person chose that anew.
  GameVoice yielding(VoiceSettings before, VoiceSettings after) => GameVoice(
    mode: before.mode == after.mode ? mode : null,
    talkKey: before.talkKey == after.talkKey ? talkKey : null,
    joinSounds: before.joinSounds == after.joinSounds ? joinSounds : null,
  );

  /// [settings], but with the choices of [normal] wherever this hides them.
  VoiceSettings under(VoiceSettings settings, VoiceSettings normal) {
    var own = settings;
    if (mode != null) own = own.withMode(normal.mode);
    if (talkKey != null) own = own.withTalkKey(normal.talkKey);
    if (joinSounds != null) own = own.withJoinSounds(normal.joinSounds);
    return own;
  }

  @override
  bool operator ==(Object other) =>
      other is GameVoice &&
      other.mode == mode &&
      other.talkKey == talkKey &&
      other.joinSounds == joinSounds;

  @override
  int get hashCode => Object.hash(mode, talkKey, joinSounds);
}
