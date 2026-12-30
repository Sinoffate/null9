import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

@Packed(1)
final class _WaveFormat extends Struct {
  @Uint16()
  external int formatTag;
  @Uint16()
  external int channels;
  @Uint32()
  external int samplesPerSecond;
  @Uint32()
  external int bytesPerSecond;
  @Uint16()
  external int blockAlign;
  @Uint16()
  external int bitsPerSample;
  @Uint16()
  external int extraSize;
}

final class _WaveHeader extends Struct {
  external Pointer<Void> data;
  @Uint32()
  external int length;
  @Uint32()
  external int recorded;
  @UintPtr()
  external int user;
  @Uint32()
  external int flags;
  @Uint32()
  external int loops;
  external Pointer<Void> next;
  @UintPtr()
  external int reserved;
}

const _pcm = 1;
const _systemsChoice = 0xffffffff;
const _done = 1;
const _inQueue = 16;
const _ahead = 4;
const _queryInstanceId = 0x0811;
const _queryInstanceIdSize = 0x0812;

typedef _HeaderC = Uint32 Function(IntPtr, Pointer<_WaveHeader>, Uint32);
typedef _Header = int Function(int, Pointer<_WaveHeader>, int);

/// Plays [samples], and returns when they have been heard or [isStopped] says so. [speaker]
/// is the endpoint ID that WebRTC also uses. False if it was not played to its end.
bool playOnWindows(
  Int16List samples,
  int rate,
  String? speaker,
  bool Function() isStopped,
) {
  final winmm = DynamicLibrary.open('winmm.dll');
  final prepare = winmm.lookupFunction<_HeaderC, _Header>(
    'waveOutPrepareHeader',
  );
  final write = winmm.lookupFunction<_HeaderC, _Header>('waveOutWrite');
  final unprepare = winmm.lookupFunction<_HeaderC, _Header>(
    'waveOutUnprepareHeader',
  );
  int Function(int) act(String name) =>
      winmm.lookupFunction<Uint32 Function(IntPtr), int Function(int)>(name);

  final device = speaker == null ? null : _findDevice(winmm, speaker);
  return using((arena) {
    final out = _open(winmm, arena, rate, device);
    final data = arena<Int16>(samples.length);
    data.asTypedList(samples.length).setAll(0, samples);
    final header = arena<_WaveHeader>();
    header.ref
      ..data = data.cast()
      ..length = samples.lengthInBytes;
    final size = sizeOf<_WaveHeader>();
    prepare(out, header, size);
    if (write(out, header, size) == 0) {
      // Twice the length of the sound, in case the speaker is unplugged halfway.
      final limit = Stopwatch()..start();
      final longest = samples.length * 2000 ~/ rate + 1000;
      while (header.ref.flags & _done == 0 &&
          !isStopped() &&
          limit.elapsedMilliseconds < longest) {
        sleep(const Duration(milliseconds: 10));
      }
    }
    // The next call sets the same mark for a sound that it ends.
    final isWhole = header.ref.flags & _done != 0;
    // Windows lets go of the memory only after this.
    act('waveOutReset')(out);
    unprepare(out, header, size);
    act('waveOutClose')(out);
    return isWhole;
  });
}

/// Throws if there is no sound.
int _open(DynamicLibrary winmm, Arena arena, int rate, int? device) {
  final open = winmm
      .lookupFunction<
        Uint32 Function(
          Pointer<IntPtr>,
          Uint32,
          Pointer<_WaveFormat>,
          UintPtr,
          UintPtr,
          Uint32,
        ),
        int Function(Pointer<IntPtr>, int, Pointer<_WaveFormat>, int, int, int)
      >('waveOutOpen');
  final format = arena<_WaveFormat>();
  format.ref
    ..formatTag = _pcm
    ..channels = 1
    ..samplesPerSecond = rate
    ..bytesPerSecond = rate * 2
    ..blockAlign = 2
    ..bitsPerSample = 16
    ..extraSize = 0;
  final handle = arena<IntPtr>();
  if (open(handle, device ?? _systemsChoice, format, 0, 0, 0) != 0) {
    throw StateError('no sound');
  }
  return handle.value;
}

/// Plays sound that comes in pieces of up to [longest] samples, until [next] gives none.
/// Windows has at most [_ahead] pieces ahead of time. False if it was not played to its end.
bool streamToWindows(
  Int16List? Function() next,
  int longest,
  int rate,
  String? speaker,
  bool Function() isStopped,
) {
  final winmm = DynamicLibrary.open('winmm.dll');
  final device = speaker == null ? null : _findDevice(winmm, speaker);
  return using((arena) {
    final out = _open(winmm, arena, rate, device);
    _Header act(String name) => winmm.lookupFunction<_HeaderC, _Header>(name);
    final reset = winmm
        .lookupFunction<Uint32 Function(IntPtr), int Function(int)>(
          'waveOutReset',
        );
    final close = winmm
        .lookupFunction<Uint32 Function(IntPtr), int Function(int)>(
          'waveOutClose',
        );
    final write = act('waveOutWrite');
    final size = sizeOf<_WaveHeader>();
    final headers = [for (var i = 0; i < _ahead; i++) arena<_WaveHeader>()];
    final sounds = [for (var i = 0; i < _ahead; i++) arena<Int16>(longest)];
    for (final (i, header) in headers.indexed) {
      header.ref
        ..data = sounds[i].cast()
        ..length = longest * 2;
      act('waveOutPrepareHeader')(out, header, size);
    }

    // Each piece lasts far less than this, so the speaker is gone when it takes longer.
    bool isFree(Pointer<_WaveHeader> header) {
      final waiting = Stopwatch()..start();
      while (header.ref.flags & _inQueue != 0) {
        if (isStopped() || waiting.elapsedMilliseconds > 2000) return false;
        sleep(const Duration(milliseconds: 5));
      }
      return !isStopped();
    }

    try {
      for (var i = 0; ; i = (i + 1) % _ahead) {
        if (!isFree(headers[i])) return false;
        final piece = next();
        if (piece == null) break;
        sounds[i].asTypedList(piece.length).setAll(0, piece);
        headers[i].ref.length = piece.length * 2;
        if (write(out, headers[i], size) != 0) return false;
      }
      return headers.every(isFree);
    } finally {
      // Windows lets go of the memory only after this.
      reset(out);
      for (final header in headers) {
        act('waveOutUnprepareHeader')(out, header, size);
      }
      close(out);
    }
  });
}

int? _findDevice(DynamicLibrary winmm, String endpoint) {
  final count = winmm.lookupFunction<Uint32 Function(), int Function()>(
    'waveOutGetNumDevs',
  )();
  final ask = winmm
      .lookupFunction<
        Uint32 Function(IntPtr, Uint32, UintPtr, UintPtr),
        int Function(int, int, int, int)
      >('waveOutMessage');
  return using((arena) {
    final size = arena<IntPtr>();
    for (var device = 0; device < count; device++) {
      if (ask(device, _queryInstanceIdSize, size.address, 0) != 0) continue;
      final id = arena<Uint8>(size.value).cast<Utf16>();
      if (ask(device, _queryInstanceId, id.address, size.value) != 0) continue;
      if (id.toDartString() == endpoint) return device;
    }
    return null;
  });
}
