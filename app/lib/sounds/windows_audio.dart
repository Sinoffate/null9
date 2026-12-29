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
    final data = arena<Int16>(samples.length);
    data.asTypedList(samples.length).setAll(0, samples);
    final header = arena<_WaveHeader>();
    header.ref
      ..data = data.cast()
      ..length = samples.lengthInBytes;
    final size = sizeOf<_WaveHeader>();
    prepare(handle.value, header, size);
    if (write(handle.value, header, size) == 0) {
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
    act('waveOutReset')(handle.value);
    unprepare(handle.value, header, size);
    act('waveOutClose')(handle.value);
    return isWhole;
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
