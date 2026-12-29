import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'src/library.dart' as rust;

/// Why there is no recording. The order is that of `Status` in rust/src/recorder.rs.
enum RecorderProblem {
  diskFull,

  /// The folder is gone, or can't be written to.
  failed,

  /// There is a file with that name.
  alreadyThere,
}

class RecorderException implements Exception {
  const RecorderException(this.problem);

  final RecorderProblem problem;

  @override
  String toString() => 'RecorderException: ${problem.name}';
}

/// Mixes sound from the tracks of a call, and writes it to a FLAC file.
///
/// The app has one, so every one of these is the same. Nothing is in the file before
/// [setVolume] lets it in, and nothing of a track while that is switched off.
class CallRecorder {
  const CallRecorder();

  static bool get isSupported => Platform.isLinux || Platform.isWindows;

  static const _rate = 48000;

  /// The end of a file's name, for the format that this writes.
  static const extension = '.flac';

  /// Where WebRTC has to hand the sound of a track, as app/native/fix_flutter_webrtc.cmake
  /// says.
  static int get address =>
      Native.addressOf<
            NativeFunction<
              Void Function(Uint64, Pointer<Void>, Int32, Size, Size)
            >
          >(rust.take)
          .address;

  /// Starts a new file, which must not exist yet. Throws a [RecorderException] if it can't.
  void start(String path) {
    final status = _withPath(path, rust.start);
    if (status > 1) throw RecorderException(RecorderProblem.values[status - 2]);
  }

  /// Closes the file. It is complete when the future completes, and nothing gets into it
  /// from now on.
  Future<void> stop() => Isolate.run(rust.stop, debugName: 'stopRecorder');

  /// How loud a track is in the file. [source] is a number of the app's own choice, which
  /// it also gives to WebRTC. At 0 the track is left out from now on.
  void setVolume(int source, double volume) => rust.setVolume(source, volume);

  /// Why the recording ended by itself, or null. What was written until then can be played.
  RecorderProblem? get problem {
    final status = rust.progress().status;
    return status > 1 ? RecorderProblem.values[status - 2] : null;
  }

  /// How much is in the file.
  Duration get length =>
      Duration(milliseconds: rust.progress().samples * 1000 ~/ _rate);

  /// The bytes that are free in a folder, or null if nobody knows.
  int? freeSpace(String folder) {
    final free = _withPath(folder, rust.freeSpace);
    return free < 0 ? null : free;
  }

  static int _withPath(String path, int Function(Pointer<Uint8>, int) call) =>
      using((arena) {
        final Uint8List bytes = utf8.encode(path);
        final copy = arena<Uint8>(bytes.length + 1);
        copy.asTypedList(bytes.length).setAll(0, bytes);
        return call(copy, bytes.length);
      });
}
