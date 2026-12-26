import 'dart:ffi';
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

const _signed16 = 3;
const _playback = 1;
const _ready = 4;
const _operationRunning = 0;

/// Plays [samples], and returns when they have been heard. PipeWire takes the same calls.
void playOnPulseAudio(Int16List samples, int rate, String? speaker) {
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
          Pointer<Void>,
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
          Pointer<Void>,
          Pointer<Int32>,
        )
      >('pa_simple_new');
  final write = simple
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Void>, Size, Pointer<Int32>),
        int Function(Pointer<Void>, Pointer<Void>, int, Pointer<Int32>)
      >('pa_simple_write');
  final drain = simple
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Int32>),
        int Function(Pointer<Void>, Pointer<Int32>)
      >('pa_simple_drain');
  final free = simple
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('pa_simple_free');
  using((arena) {
    final spec = arena<_SampleSpec>();
    spec.ref
      ..format = _signed16
      ..rate = rate
      ..channels = 1;
    final stream = open(
      nullptr,
      'Null9'.toNativeUtf8(allocator: arena),
      _playback,
      sink?.toNativeUtf8(allocator: arena) ?? nullptr,
      'Mute and unmute'.toNativeUtf8(allocator: arena),
      spec,
      nullptr,
      nullptr,
      nullptr,
    );
    if (stream == nullptr) throw StateError('no sound');
    final data = arena<Int16>(samples.length);
    data.asTypedList(samples.length).setAll(0, samples);
    write(stream, data.cast(), samples.lengthInBytes, nullptr);
    drain(stream, nullptr);
    free(stream);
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
