import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'src/library.dart' as rust;

/// Samples a second, in every sound here. They have one channel of 16-bit samples.
const voiceRate = 48000;

/// The longest that a message can be. The same as `LONGEST` in rust/src/message.rs.
const longestVoiceMessage = Duration(minutes: 10);

/// The largest file, in bytes. The same as `LARGEST` in rust/src/message.rs.
const largestVoiceMessage = 6000000;

Duration voiceLength(int samples) =>
    Duration(microseconds: samples * 1000000 ~/ voiceRate);

/// Something went wrong inside Opus, or there is not enough memory.
class VoiceException implements Exception {
  const VoiceException();

  @override
  String toString() => 'VoiceException';
}

/// A message that is being recorded. It is only in memory.
///
/// End it with [finish] or [cancel].
class VoiceRecording implements Finalizable {
  VoiceRecording() : _recorder = rust.record() {
    if (_recorder == nullptr) throw const VoiceException();
    _lost.attach(this, _recorder, detach: this);
  }

  static final _lost = NativeFinalizer(Native.addressOf(rust.dropRecording));

  final Pointer<Void> _recorder;
  bool _isOver = false;

  /// How much sound is in it, in samples.
  int get samples => _samples;
  int _samples = 0;

  /// The bytes of the file so far. The newest second of sound can be missing.
  int get size => _size;
  int _size = 0;

  /// Adds [sound], which is little-endian as WebRTC hands it over.
  void add(Uint8List sound) {
    if (_isOver) return;
    final count = sound.length ~/ 2;
    if (count == 0) return;
    final size = using((arena) {
      final copy = arena<Int16>(count);
      copy.cast<Uint8>().asTypedList(count * 2).setRange(0, count * 2, sound);
      return rust.take(_recorder, copy, count);
    });
    if (size < 0) throw const VoiceException();
    _size = size;
    _samples += count;
  }

  /// The file, or null if there is no sound in it.
  Uint8List? finish() {
    if (_isOver) return null;
    _end();
    final file = rust.finish(_recorder);
    if (file.bytes == nullptr) return null;
    final bytes = Uint8List.fromList(file.bytes.asTypedList(file.length));
    rust.freeFile(file.bytes, file.length);
    return bytes;
  }

  void cancel() {
    if (_isOver) return;
    _end();
    rust.dropRecording(_recorder);
  }

  void _end() {
    _isOver = true;
    _lost.detach(this);
  }
}

/// A file that was checked, and can be played.
class VoiceMessage implements Finalizable {
  VoiceMessage._(this._message, int size) : samples = rust.lengthOf(_message) {
    _lost.attach(this, _message, externalSize: size);
  }

  static final _lost = NativeFinalizer(Native.addressOf(rust.close));

  final Pointer<Void> _message;
  final int samples;
  Duration get length => voiceLength(samples);

  /// Checks [file], which can come from anyone. Null if it is no message that Null9 could
  /// have made, or one that is too long.
  static Future<VoiceMessage?> read(Uint8List file) async {
    if (file.isEmpty || file.length > largestVoiceMessage) return null;
    final address = await Isolate.run(() => _open(file));
    return address == 0
        ? null
        : VoiceMessage._(Pointer.fromAddress(address), file.length);
  }

  static int _open(Uint8List file) => using((arena) {
    final copy = arena<Uint8>(file.length);
    copy.asTypedList(file.length).setAll(0, file);
    return rust.open(copy, file.length).address;
  });

  /// Starts playing at the sample with the number [from], at [speed] times the usual one,
  /// from 1 to 3. The voice does not get higher. Whoever gets the address has to
  /// give it to one [VoiceReader], on any isolate.
  int startReading(int from, {double speed = 1}) {
    final player = rust.play(_message, from, (speed * 100).round());
    if (player == nullptr) throw const VoiceException();
    return player.address;
  }
}

/// Reads the sound of a message, piece by piece.
class VoiceReader {
  VoiceReader(int address) : _player = Pointer.fromAddress(address);

  final Pointer<Void> _player;
  final Pointer<Int16> _piece = malloc<Int16>(pieceLength);

  /// 50 ms.
  static const pieceLength = voiceRate ~/ 20;

  /// The next piece, which only counts until the one after it. Null at the end. Throws a
  /// [VoiceException] if the rest is damaged.
  Int16List? next() {
    final count = rust.next(_player, _piece, pieceLength);
    if (count < 0) throw const VoiceException();
    return count == 0 ? null : _piece.asTypedList(count);
  }

  /// How many samples of the message are still to come.
  int get left => rust.left(_player);

  /// Has to be called, once.
  void close() {
    malloc.free(_piece);
    rust.end(_player);
  }
}
