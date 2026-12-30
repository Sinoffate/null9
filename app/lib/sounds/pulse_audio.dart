import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

final class _SampleSpec extends Struct {
  @Int32()
  external int format;
  @Uint32()
  external int rate;
  @Uint8()
  external int channels;
}

/// In bytes, where [_noChoice] leaves it to the system.
final class _BufferSizes extends Struct {
  @Uint32()
  external int maxLength;
  @Uint32()
  external int targetLength;
  @Uint32()
  external int before;
  @Uint32()
  external int minimalRequest;
  @Uint32()
  external int fragment;
}

/// The beginning of `pa_sink_info`. The rest is left out, because only PulseAudio makes
/// these.
final class _SinkInfo extends Struct {
  external Pointer<Utf8> name;
  @Uint32()
  external int index;
  external Pointer<Utf8> description;
}

typedef _SinkCallback = Void Function(
  Pointer<Void>,
  Pointer<_SinkInfo>,
  Int32,
  Pointer<Void>,
);

const _noChoice = 0xffffffff;
const _signed16 = 3;
const _playback = 1;
const _ready = 4;
const _operationRunning = 0;

/// How much of a sound the system gets ahead of time, in seconds. By default it is about
/// two, and stopping would take that long.
const _ahead = 0.2;

/// Plays [samples], and returns when they have been heard or [isStopped] says so. PipeWire
/// takes the same calls. People see [name] beside the volume of it. False if it was not
/// played to its end.
bool playOnPulseAudio(
  Int16List samples,
  int rate,
  String? speaker,
  String name,
  bool Function() isStopped,
) {
  final piece = rate ~/ 20;
  var at = 0;
  return streamToPulseAudio(
    () {
      if (at >= samples.length) return null;
      final start = at;
      at = min(at + piece, samples.length);
      return Int16List.sublistView(samples, start, at);
    },
    piece,
    rate,
    speaker,
    name,
    isStopped,
  );
}

/// The same for sound that comes in pieces of up to [longest] samples, until [next] gives
/// none. The system has at most 0.2 seconds of it ahead of time.
bool streamToPulseAudio(
  Int16List? Function() next,
  int longest,
  int rate,
  String? speaker,
  String name,
  bool Function() isStopped,
) {
  final sink = speaker == null ? null : _findSink(speaker);
  final simple = DynamicLibrary.open('libpulse-simple.so.0');
  final open = simple
      .lookupFunction<
        Pointer<Void> Function(
          Pointer<Utf8>,
          Pointer<Utf8>,
          Int32,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<_SampleSpec>,
          Pointer<Void>,
          Pointer<_BufferSizes>,
          Pointer<Int32>,
        ),
        Pointer<Void> Function(
          Pointer<Utf8>,
          Pointer<Utf8>,
          int,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<_SampleSpec>,
          Pointer<Void>,
          Pointer<_BufferSizes>,
          Pointer<Int32>,
        )
      >('pa_simple_new');
  final write = simple
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Void>, Size, Pointer<Int32>),
        int Function(Pointer<Void>, Pointer<Void>, int, Pointer<Int32>)
      >('pa_simple_write');
  int Function(Pointer<Void>, Pointer<Int32>) finish(String name) =>
      simple.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Int32>),
        int Function(Pointer<Void>, Pointer<Int32>)
      >(name);
  final drain = finish('pa_simple_drain');
  final flush = finish('pa_simple_flush');
  final free = simple
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('pa_simple_free');
  return using((arena) {
    final spec = arena<_SampleSpec>();
    spec.ref
      ..format = _signed16
      ..rate = rate
      ..channels = 1;
    final sizes = arena<_BufferSizes>();
    sizes.ref
      ..maxLength = _noChoice
      ..targetLength = (rate * _ahead).round() * 2
      ..before = _noChoice
      ..minimalRequest = _noChoice
      ..fragment = _noChoice;
    final stream = open(
      nullptr,
      'Null9'.toNativeUtf8(allocator: arena),
      _playback,
      sink?.toNativeUtf8(allocator: arena) ?? nullptr,
      name.toNativeUtf8(allocator: arena),
      spec,
      nullptr,
      sizes,
      nullptr,
    );
    if (stream == nullptr) throw StateError('no sound');
    final data = arena<Int16>(longest);
    try {
      var isFine = true;
      while (isFine && !isStopped()) {
        final piece = next();
        if (piece == null) break;
        data.asTypedList(piece.length).setAll(0, piece);
        // Waits while the system has enough.
        isFine = write(stream, data.cast(), piece.length * 2, nullptr) >= 0;
      }
      final isWhole = isFine && !isStopped();
      final ended = (isWhole ? drain : flush)(stream, nullptr);
      return isWhole && ended >= 0;
    } finally {
      free(stream);
    }
  });
}

/// The name of the output that people know as [description], which is all that the call
/// knows about it. Null if there is none.
String? _findSink(String description) {
  final pulse = DynamicLibrary.open('libpulse.so.0');
  Pointer<Void> Function(Pointer<Void>) get(String name) =>
      pulse.lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >(name);
  void Function(Pointer<Void>) act(String name) =>
      pulse.lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >(name);
  int Function(Pointer<Void>) state(String name) =>
      pulse.lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >(name);
  final newLoop = pulse
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'pa_mainloop_new',
      );
  final iterate = pulse
      .lookupFunction<
        Int32 Function(Pointer<Void>, Int32, Pointer<Int32>),
        int Function(Pointer<Void>, int, Pointer<Int32>)
      >('pa_mainloop_iterate');
  final newContext = pulse
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>),
        Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>)
      >('pa_context_new');
  final connect = pulse
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>, Int32, Pointer<Void>),
        int Function(Pointer<Void>, Pointer<Utf8>, int, Pointer<Void>)
      >('pa_context_connect');
  final listSinks = pulse
      .lookupFunction<
        Pointer<Void> Function(
          Pointer<Void>,
          Pointer<NativeFunction<_SinkCallback>>,
          Pointer<Void>,
        ),
        Pointer<Void> Function(
          Pointer<Void>,
          Pointer<NativeFunction<_SinkCallback>>,
          Pointer<Void>,
        )
      >('pa_context_get_sink_info_list');
  final contextState = state('pa_context_get_state');
  final operationState = state('pa_operation_get_state');

  String? found;
  // Called from inside `iterate` below, so on this thread.
  final onSink = NativeCallable<_SinkCallback>.isolateLocal((
    Pointer<Void> _,
    Pointer<_SinkInfo> sink,
    int end,
    Pointer<Void> _,
  ) {
    if (end == 0 && sink.ref.description.toDartString() == description) {
      found ??= sink.ref.name.toDartString();
    }
  });
  final loop = newLoop();
  final context = using(
    (arena) => newContext(
      get('pa_mainloop_get_api')(loop),
      'Null9'.toNativeUtf8(allocator: arena),
    ),
  );
  try {
    if (connect(context, nullptr, 0, nullptr) < 0) return null;
    // The states after "ready" mean that it failed.
    while (contextState(context) < _ready) {
      if (iterate(loop, 1, nullptr) < 0) return null;
    }
    if (contextState(context) != _ready) return null;
    final operation = listSinks(context, onSink.nativeFunction, nullptr);
    if (operation == nullptr) return null;
    while (operationState(operation) == _operationRunning) {
      if (iterate(loop, 1, nullptr) < 0) break;
    }
    act('pa_operation_unref')(operation);
    return found;
  } finally {
    act('pa_context_disconnect')(context);
    act('pa_context_unref')(context);
    act('pa_mainloop_free')(loop);
    onSink.close();
  }
}
