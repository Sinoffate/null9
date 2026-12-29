import 'dart:math';

import 'package:flutter/foundation.dart';

/// What Opus is tuned for. LiveKit's server passes on no other codec that sounds good.
enum SoundMode { voice, music }

/// How everyone in a voice channel sends their voice.
@immutable
class VoiceSound {
  const VoiceSound({this.mode = SoundMode.voice, this.kbps = 96});

  /// A server can send anything, so this takes only what the app knows to work.
  VoiceSound.fromJson(Map<String, Object?> json)
    : mode = json['mode'] == SoundMode.music.name
          ? SoundMode.music
          : SoundMode.voice,
      kbps = min(max(json['kbps'] as int, least), most);

  static const least = 32;
  static const most = 256;

  final SoundMode mode;

  /// For each person who talks, before encryption and packet headers.
  final int kbps;

  bool get isForMusic => mode == SoundMode.music;

  /// What goes over the network for each person who talks. Every one of the 50 packets a
  /// second has about 30 bytes of headers and encryption.
  int get kbpsSent => kbps + 12;

  Map<String, Object?> toJson() => {'mode': mode.name, 'kbps': kbps};

  @override
  bool operator ==(Object other) =>
      other is VoiceSound && other.mode == mode && other.kbps == kbps;

  @override
  int get hashCode => Object.hash(mode, kbps);
}
