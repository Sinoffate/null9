import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'src/library.dart' as rust;

/// The same order as `Status` in rust/src/cleaner.rs.
enum CleanerStatus {
  off,

  /// Loading. Sound passes unchanged until it is done.
  starting,
  cleaning,

  /// This device can't keep up, so sound passes unchanged again.
  tooSlow,

  /// Something went wrong, so sound passes unchanged.
  failed,
}

/// Takes noise out of the microphone, on this device, before anything is encrypted or
/// sent.
///
/// The app has one microphone, so every [VoiceCleaner] controls the same one.
class VoiceCleaner {
  VoiceCleaner({String? system, this._connect = _connectToWebRtc})
    : _system = system ?? Platform.operatingSystem;

  final String _system;
  final bool Function(Pointer<NativeFunction<rust.ProcessFunction>>) _connect;
  bool _isConnected = false;
  bool _isStarted = false;

  bool get isSupported => _runsOn(_system);

  static bool _runsOn(String system) =>
      system == 'linux' || system == 'windows';

  /// Whether to do as little as possible, and to turn everything into silence meanwhile.
  /// Call this only while nobody hears the microphone. [start] always wakes it.
  static void rest(bool rests, {@visibleForTesting String? system}) {
    if (_runsOn(system ?? Platform.operatingSystem)) rust.rest(rests);
  }

  /// Returns at once. Call this on the main thread, before the microphone opens.
  void start() {
    _isStarted = true;
    _isConnected = _isConnected || _connect(Native.addressOf(rust.process));
    if (_isConnected) rust.start();
  }

  /// Does nothing unless this one was started, because another one may be in use.
  void stop() {
    if (_isStarted && _isConnected) rust.stop();
    _isStarted = false;
  }

  CleanerStatus get status {
    if (!_isStarted) return CleanerStatus.off;
    if (!_isConnected) return CleanerStatus.failed;
    return CleanerStatus.values[rust.status()];
  }

  /// The longest that 10 ms of sound has taken since the start.
  Duration get slowest =>
      _isConnected ? Duration(microseconds: rust.slowest()) : Duration.zero;
}

/// What was heard of the open microphone since the app started, in pieces of 20 ms. The
/// numbers only go up. See `Heard` in rust/src/listener.rs.
typedef Heard = ({int loud, int flat, int voiced});

/// Listens for trouble with the microphone before any noise is taken out. It gives numbers
/// and never a sound, and nothing of them leaves this device.
class TroubleListener {
  TroubleListener({String? system, this._connect = _connectToWebRtc})
    : _system = system ?? Platform.operatingSystem;

  final String _system;
  final bool Function(Pointer<NativeFunction<rust.ProcessFunction>>) _connect;

  bool _isConnected = false;

  /// Call this with true only while the person has the microphone open, and on the main
  /// thread.
  void listen(bool listens) {
    if (!VoiceCleaner._runsOn(_system)) return;
    if (listens) {
      _isConnected = _isConnected || _connect(Native.addressOf(rust.process));
    }
    if (_isConnected) rust.listen(listens);
  }

  /// Null where it can't listen.
  Heard? get heard => _isConnected
      ? (loud: rust.loud(), flat: rust.flat(), voiced: rust.voiced())
      : null;
}

/// The same order as `Status` in rust/src/night.rs.
enum NightStatus {
  off,
  on,

  /// Something went wrong, so the voice passes as it is.
  failed,
}

/// Lifts a soft voice, on this device, after noise was taken out and before anything is
/// encrypted or sent. It works only while [setOpen] says that the microphone is open.
class VoiceLift {
  VoiceLift({String? system, this._connect = _connectToWebRtc})
    : _system = system ?? Platform.operatingSystem;

  final String _system;
  final bool Function(Pointer<NativeFunction<rust.ProcessFunction>>) _connect;
  bool _isConnected = false;

  bool get isSupported => VoiceCleaner._runsOn(_system);

  /// Whether the person has the microphone open. Nothing is noticed about a closed one.
  static void setOpen(bool isOpen, {@visibleForTesting String? system}) {
    if (VoiceCleaner._runsOn(system ?? Platform.operatingSystem)) {
      rust.nightOpen(isOpen);
    }
  }

  /// How many times louder the microphone became lately, at least 1. Divide a measured level
  /// by this, to get that of the microphone itself.
  static double get now =>
      VoiceCleaner._runsOn(Platform.operatingSystem) ? rust.nightLift() : 1;

  /// Call this on the main thread. Answers whether it runs.
  bool start() {
    if (!isSupported) return false;
    _isConnected = _isConnected || _connect(Native.addressOf(rust.process));
    if (_isConnected) rust.night(true);
    return _isConnected;
  }

  void stop() {
    if (_isConnected) rust.night(false);
  }

  NightStatus get status =>
      _isConnected ? NightStatus.values[rust.nightStatus()] : NightStatus.off;

  /// Whether others hear the room, because it is lifted too.
  bool get isRoomLoud => _isConnected && rust.nightRoom();
}

bool _connectToWebRtc(Pointer<NativeFunction<rust.ProcessFunction>> process) {
  try {
    final glue = DynamicLibrary.open(
      gluePath(Platform.operatingSystem, Platform.resolvedExecutable),
    );
    return glue.lookupFunction<
      Bool Function(Pointer<NativeFunction<rust.ProcessFunction>>),
      bool Function(Pointer<NativeFunction<rust.ProcessFunction>>)
    >('voice_cleaner_connect')(process);
  } on ArgumentError {
    return false;
  }
}

/// Where native/voice_cleaner_plugin.cc is, for an app whose program is at [program].
///
/// A whole path, so that nothing in another folder can take its place.
@visibleForTesting
String gluePath(String system, String program) {
  final isWindows = system == 'windows';
  final folder = program.substring(
    0,
    program.lastIndexOf(isWindows ? r'\' : '/'),
  );
  return isWindows
      ? '$folder\\voice_cleaner_plugin.dll'
      : '$folder/lib/libvoice_cleaner_plugin.so';
}
