import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import 'src/library.dart' as rust;

/// Samples a second, in every sound here. They have one channel of 16-bit samples.
const soundRate = 48000;

/// The longest that a sound can be, in seconds. The same as `LONGEST` in
/// rust/src/reader.rs.
const longestSound = 15;

Duration lengthOf(Int16List sound) =>
    Duration(microseconds: sound.length * 1000000 ~/ soundRate);

/// Why a file can't be used. The order is that of `Reading` in rust/src/lib.rs.
enum SoundProblem {
  /// It is damaged, or no kind of sound file that Null9 knows.
  unreadable,
  tooLong,

  /// There is nothing to hear in it.
  silent,
}

class SoundException implements Exception {
  const SoundException(this.problem, {this.length});

  final SoundProblem problem;

  /// How long the file says that it is, if it is too long and says so. Nobody checked it.
  final Duration? length;

  @override
  String toString() => 'SoundException: ${problem.name}';
}

/// Turns a WAV, OGG Vorbis or MP3 file into a sound that is no louder than a voice.
///
/// The file may be damaged or made to do harm. Throws a [SoundException] if it can't be
/// used. This works on another thread.
Future<Int16List> readSound(Uint8List file) =>
    Isolate.run(() => _read(file), debugName: 'readSound');

Int16List _read(Uint8List file) => using((arena) {
  final copy = arena<Uint8>(file.length);
  copy.asTypedList(file.length).setAll(0, file);
  final reading = rust.read(copy, file.length);
  if (reading.status != 0) {
    throw SoundException(
      SoundProblem.values[reading.status - 1],
      length: reading.seconds == 0
          ? null
          : Duration(milliseconds: (reading.seconds * 1000).round()),
    );
  }
  final sound = Int16List.fromList(reading.sound.asTypedList(reading.length));
  rust.free(reading.sound, reading.length);
  return sound;
});

/// Hands sounds to WebRTC, which sends them on a track without a microphone.
///
/// The app has one place to hand them to, so every one of these is the same.
class SoundboardOutput {
  const SoundboardOutput({@visibleForTesting this._system});

  final String? _system;

  static bool get isSupported => _runsOn(Platform.operatingSystem);

  static bool _runsOn(String system) =>
      system == 'linux' || system == 'windows';

  /// What to ask WebRTC for in place of a microphone. See
  /// app/native/fix_flutter_webrtc.cmake.
  static const deviceId = 'null9-soundboard';

  static final rust.Capture _capture = DynamicLibrary.open(
    webRtcPath(Platform.operatingSystem, Platform.resolvedExecutable),
  ).lookup('null9_soundboard_capture');

  /// Sends silence for 5 seconds, or until [play]. Before any sound, a call has to see
  /// encryption work.
  void prepare() => rust.prepare(_capture);

  /// Plays [sound] at [volume], from 0 to 1. A sound that plays already stops first.
  void play(Int16List sound, {double volume = 1}) => using((arena) {
    final copy = arena<Int16>(sound.length);
    final samples = copy.asTypedList(sound.length);
    for (var i = 0; i < sound.length; i++) {
      samples[i] = (sound[i] * volume.clamp(0, 1)).round();
    }
    rust.play(copy, sound.length, _capture);
  });

  /// Does nothing where [isSupported] is false, because leaving a call always does this.
  void stop() {
    if (_runsOn(_system ?? Platform.operatingSystem)) rust.stop();
  }

  /// How much of the sound was sent, or null when none plays.
  Duration? get position {
    final position = rust.position();
    return position < 0
        ? null
        : Duration(microseconds: position * 1000000 ~/ soundRate);
  }
}

/// Where flutter_webrtc's own library is, for an app whose program is at [program].
///
/// A whole path, so that nothing in another folder can take its place.
String webRtcPath(String system, String program) {
  final isWindows = system == 'windows';
  final folder = program.substring(
    0,
    program.lastIndexOf(isWindows ? r'\' : '/'),
  );
  return isWindows
      ? '$folder\\flutter_webrtc_plugin.dll'
      : '$folder/lib/libflutter_webrtc_plugin.so';
}
