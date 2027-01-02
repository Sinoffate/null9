import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import '../state/settings.dart';
import 'call_service.dart';
import 'share_sound.dart' show webRtcPath;

/// Plays voices from the side where this person put them. `native/placed_voice.h` changes
/// their sound, after decryption and only on this device. On Android, `PlacedVoices.kt` hands
/// it over.
class PlacedTracks {
  PlacedTracks({
    @visibleForTesting this._tell = _tellLibrary,
    @visibleForTesting this._channels = _channelsHere,
  });

  final Future<Object?> Function(String method, Map<String, Object> arguments)
  _tell;
  final Future<int> Function() _channels;

  static bool get isSupported =>
      Platform.isWindows || Platform.isLinux || _isPhoneStereo;

  static const _phone = MethodChannel('null9/places');
  static bool _isPhoneStereo = false;

  /// Has Android play calls in two channels for who tries what comes later. That has to be
  /// said before the app first uses the media library. After that it needs a new start.
  static Future<void> follow(Settings settings) async {
    if (!Platform.isAndroid) return;
    Future<void> look() async {
      if (_isPhoneStereo || !settings.triesLater) return;
      _isPhoneStereo = await _phone.invokeMethod<bool>('playInStereo') ?? false;
    }

    settings.addListener(() => unawaited(look()));
    await look();
  }

  /// Why everyone is heard from the middle although this person placed them.
  final ValueNotifier<PlacingProblem?> problem = ValueNotifier(null);

  /// Where each track was put last, by the media library's name for it. Null for one that
  /// was taken back to the middle.
  final _placed = <String, double?>{};
  bool _isLooking = false;

  /// Puts these tracks where they belong, in degrees from -90 on the left to 90. Those
  /// without a place are heard as they are.
  void place(Map<String, double?> tracks) {
    for (final id in _placed.keys.toList()) {
      if (tracks.containsKey(id)) continue;
      _placed.remove(id);
      _tell('null9ForgetPlace', {'trackId': id}).ignore();
    }
    for (final MapEntry(key: id, value: wanted) in tracks.entries) {
      final degrees = problem.value == null ? wanted : null;
      if (_placed.containsKey(id) ? _placed[id] == degrees : degrees == null) {
        continue;
      }
      _placed[id] = degrees;
      unawaited(_put(id, degrees));
    }
  }

  /// How many channels the voice came with, or 0 while nobody knows.
  Future<int> _put(String id, double? degrees) async {
    try {
      final channels = await _tell('null9PlaceTrack', {
        'trackId': id,
        'degrees': ?degrees,
      });
      return channels is int ? channels : 0;
    } catch (_) {
      // The track is too new, or gone. The next look tries again.
      if (_placed[id] == degrees) _placed.remove(id);
      return 0;
    }
  }

  /// Finds out whether placing works on the speaker that the call plays on now.
  Future<void> look() async {
    if (_isLooking) return;
    _isLooking = true;
    try {
      final speaker = await _channels();
      final voices = await [
        for (final MapEntry(:key, :value) in {..._placed}.entries)
          _put(key, value),
      ].wait;
      problem.value = speaker == 1
          ? PlacingProblem.oneChannel
          : voices.contains(1)
          ? PlacingProblem.failed
          : null;
    } finally {
      _isLooking = false;
    }
  }

  /// How much louder the near ear hears someone, about, as the media library measures it.
  /// Tones above 600 Hz are up to twice as loud there, and lower ones stay as they are.
  double louder(String? track) => switch (_placed[track]) {
    final degrees? => sqrt(
      1.05 + 0.95 * cos((90 - degrees.abs()) * 180 / 150 * pi / 180),
    ),
    null => 1,
  };

  static Future<Object?> _tellLibrary(
    String method,
    Map<String, Object> arguments,
  ) => Platform.isAndroid
      ? _phone.invokeMethod<Object?>(method, arguments)
      : rtc.WebRTC.invokeMethod<Object?, Object?>(method, arguments);

  static Future<int> _channelsHere() async {
    if (!isSupported) return 0;
    if (Platform.isAndroid) {
      return await _phone.invokeMethod<int>('channels') ?? 0;
    }
    final path = webRtcPath(
      Platform.operatingSystem,
      Platform.resolvedExecutable,
    );
    try {
      // It waits for the system, and that must not stop the app.
      return await Isolate.run(
        () => DynamicLibrary.open(path)
            .lookupFunction<Int32 Function(), int Function()>(
              'null9_speaker_channels',
            )(),
      );
    } on ArgumentError {
      return 0;
    }
  }
}
