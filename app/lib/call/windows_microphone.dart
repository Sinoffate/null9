import 'dart:ffi';

import 'package:ffi/ffi.dart';

import 'call_service.dart';

final class _Guid extends Struct {
  @Uint32()
  external int first;
  @Uint16()
  external int second;
  @Uint16()
  external int third;
  @Array(8)
  external Array<Uint8> rest;
}

typedef _Object = Pointer<Pointer<Pointer<Void>>>;

const _accessDenied = 0x80070005;
const _notFound = 0x80070490;

const _console = 0;
const _communications = 2;

/// Tries to open the system's microphone without recording, because only that tells
/// whether Windows allows it. The switches in its settings keep changing.
MicrophoneProblem? findWindowsProblem() =>
    _withDefault(_console, (result) => _problem(result), _tryToOpen);

/// The endpoint ID of the microphone that Windows uses for calls, which WebRTC also uses.
/// Null if there is none.
String? findWindowsDefault() => _withDefault(_communications, (_) => null, (
  device,
  tools,
) {
  final id = tools.arena<Pointer<Utf16>>();
  // GetId
  final result = _method(device, 5)
      .cast<NativeFunction<Int32 Function(_Object, Pointer<Pointer<Utf16>>)>>()
      .asFunction<int Function(_Object, Pointer<Pointer<Utf16>>)>()(device, id);
  if (result < 0) return null;
  final text = id.value.toDartString();
  tools.free(id.value.cast());
  return text;
});

MicrophoneProblem? _problem(int result) => switch (result.toUnsigned(32)) {
  _accessDenied => MicrophoneProblem.blocked,
  _notFound => MicrophoneProblem.missing,
  // Another app can hold it alone, for example. Then nothing is known.
  _ => null,
};

/// What [_withDefault] lends. [objects] are let go of afterwards.
typedef _Tools = ({
  Arena arena,
  List<_Object> objects,
  Pointer<_Guid> Function(int, int, int, List<int>) guid,
  void Function(Pointer<Void>) free,
});

/// Runs [use] with the microphone that Windows uses for [role], or [fail] with the reason
/// why there is none.
T? _withDefault<T>(
  int role,
  T? Function(int result) fail,
  T? Function(_Object device, _Tools tools) use,
) => using((arena) {
  final ole = DynamicLibrary.open('ole32.dll');
  final start = ole
      .lookupFunction<
        Int32 Function(Pointer<Void>, Uint32),
        int Function(Pointer<Void>, int)
      >('CoInitializeEx');
  final end = ole.lookupFunction<Void Function(), void Function()>(
    'CoUninitialize',
  );
  final free = ole
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('CoTaskMemFree');
  final create = ole
      .lookupFunction<
        Int32 Function(
          Pointer<_Guid>,
          Pointer<Void>,
          Uint32,
          Pointer<_Guid>,
          Pointer<_Object>,
        ),
        int Function(
          Pointer<_Guid>,
          Pointer<Void>,
          int,
          Pointer<_Guid>,
          Pointer<_Object>,
        )
      >('CoCreateInstance');

  Pointer<_Guid> guid(int first, int second, int third, List<int> rest) {
    final made = arena<_Guid>();
    made.ref
      ..first = first
      ..second = second
      ..third = third;
    for (final (index, byte) in rest.indexed) {
      made.ref.rest[index] = byte;
    }
    return made;
  }

  final objects = <_Object>[];
  final isStarted = start(nullptr, 0) >= 0;
  try {
    final made = arena<_Object>();
    // MMDeviceEnumerator, IMMDeviceEnumerator, in this process.
    if (create(
          guid(0xBCDE0395, 0xE52F, 0x467C, [
            0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E, //
          ]),
          nullptr,
          1,
          guid(0xA95664D2, 0x9614, 0x4F35, [
            0xA7, 0x46, 0xDE, 0x8D, 0xB6, 0x36, 0x17, 0xE6, //
          ]),
          made,
        ) <
        0) {
      return null;
    }
    final devices = made.value;
    objects.add(devices);

    // GetDefaultAudioEndpoint(eCapture, role)
    final result =
        _method(devices, 4)
            .cast<
              NativeFunction<
                Int32 Function(_Object, Uint32, Uint32, Pointer<_Object>)
              >
            >()
            .asFunction<int Function(_Object, int, int, Pointer<_Object>)>()(
          devices,
          1,
          role,
          made,
        );
    if (result < 0) return fail(result);
    final device = made.value;
    objects.add(device);

    return use(device, (
      arena: arena,
      objects: objects,
      guid: guid,
      free: free,
    ));
  } finally {
    for (final object in objects.reversed) {
      _method(object, 2)
          .cast<NativeFunction<Uint32 Function(_Object)>>()
          .asFunction<int Function(_Object)>()(object);
    }
    if (isStarted) end();
  }
});

MicrophoneProblem? _tryToOpen(_Object device, _Tools tools) {
  final made = tools.arena<_Object>();
  // Activate(IAudioClient)
  var result =
      _method(device, 3)
          .cast<
            NativeFunction<
              Int32 Function(
                _Object,
                Pointer<_Guid>,
                Uint32,
                Pointer<Void>,
                Pointer<_Object>,
              )
            >
          >()
          .asFunction<
            int Function(
              _Object,
              Pointer<_Guid>,
              int,
              Pointer<Void>,
              Pointer<_Object>,
            )
          >()(
        device,
        tools.guid(0x1CB9AD4C, 0xDBFA, 0x4C32, [
          0xB1, 0x78, 0xC2, 0xF5, 0x68, 0xA7, 0x03, 0xB2, //
        ]),
        1,
        nullptr,
        made,
      );
  if (result < 0) return _problem(result);
  final client = made.value;
  tools.objects.add(client);

  // GetMixFormat
  final format = tools.arena<Pointer<Void>>();
  result = _method(client, 8)
      .cast<NativeFunction<Int32 Function(_Object, Pointer<Pointer<Void>>)>>()
      .asFunction<
        int Function(_Object, Pointer<Pointer<Void>>)
      >()(client, format);
  if (result < 0) return _problem(result);

  // Initialize(AUDCLNT_SHAREMODE_SHARED), without Start.
  result = _method(client, 3)
      .cast<
        NativeFunction<
          Int32 Function(
            _Object,
            Uint32,
            Uint32,
            Int64,
            Int64,
            Pointer<Void>,
            Pointer<Void>,
          )
        >
      >()
      .asFunction<
        int Function(_Object, int, int, int, int, Pointer<Void>, Pointer<Void>)
      >()(client, 0, 0, 0, 0, format.value, nullptr);
  tools.free(format.value);
  return result < 0 ? _problem(result) : null;
}

/// A method of a COM object, by its place in the interface.
Pointer<Void> _method(_Object object, int index) => object.value[index];
