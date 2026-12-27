import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

final _kernel32 = DynamicLibrary.open('kernel32.dll');

final _closeHandle = _kernel32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

/// The path of every program that this person may ask about, by process number.
Map<int, String> windowsPrograms() => using((arena) {
  final list = _kernel32
      .lookupFunction<
        Int32 Function(Pointer<Uint32>, Uint32, Pointer<Uint32>),
        int Function(Pointer<Uint32>, int, Pointer<Uint32>)
      >('K32EnumProcesses');
  final open = _kernel32
      .lookupFunction<
        IntPtr Function(Uint32, Int32, Uint32),
        int Function(int, int, int)
      >('OpenProcess');
  final nameOf = _kernel32
      .lookupFunction<
        Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Uint32>),
        int Function(int, int, Pointer<Utf16>, Pointer<Uint32>)
      >('QueryFullProcessImageNameW');

  const most = 8192;
  final ids = arena<Uint32>(most);
  final used = arena<Uint32>();
  if (list(ids, most * sizeOf<Uint32>(), used) == 0) return const {};

  const pathLength = 4096;
  final path = arena<Uint16>(pathLength).cast<Utf16>();
  final length = arena<Uint32>();
  final programs = <int, String>{};
  for (var i = 0; i < used.value ~/ sizeOf<Uint32>(); i++) {
    // The least that Windows can be asked for. It gives no way into the program.
    const queryLimitedInformation = 0x1000;
    final process = open(queryLimitedInformation, 0, ids[i]);
    if (process == 0) continue;
    length.value = pathLength;
    if (nameOf(process, 0, path, length) != 0) {
      programs[ids[i]] = path.toDartString(length: length.value);
    }
    _closeHandle(process);
  }
  return programs;
});

/// A text that a program keeps for this person in the registry, or null.
String? readUserRegistry(String key, String name) => using((arena) {
  final read = DynamicLibrary.open('advapi32.dll')
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Utf16>,
          Pointer<Utf16>,
          Uint32,
          Pointer<Uint32>,
          Pointer<Void>,
          Pointer<Uint32>,
        ),
        int Function(
          int,
          Pointer<Utf16>,
          Pointer<Utf16>,
          int,
          Pointer<Uint32>,
          Pointer<Void>,
          Pointer<Uint32>,
        )
      >('RegGetValueW');
  // HKEY_CURRENT_USER, as Windows extends it to 64 bits.
  const currentUser = -0x7FFFFFFF;
  const onlyText = 2;
  const mostBytes = 8192;
  final value = arena<Uint8>(mostBytes);
  final size = arena<Uint32>()..value = mostBytes;
  final result = read(
    currentUser,
    key.toNativeUtf16(allocator: arena),
    name.toNativeUtf16(allocator: arena),
    onlyText,
    nullptr,
    value.cast(),
    size,
  );
  return result == 0 ? value.cast<Utf16>().toDartString() : null;
});

final class _SecurityAttributes extends Struct {
  @Uint32()
  external int length;
  external Pointer<Void> descriptor;
  @Int32()
  external int isInherited;
}

/// One end of a named pipe that a program on this computer can connect to. Never waits, so
/// it has to be asked again and again.
class PipeEnd {
  PipeEnd._(this._pipe);

  /// Null if another program has a pipe of this name, when [isFirst], or if Windows refuses.
  static PipeEnd? open(String name, {required bool isFirst}) => using((arena) {
    // Only for whoever runs this. Without it, everyone on the computer could read.
    final rights = arena<Pointer<Void>>();
    final isMade = _makeRights(
      'D:P(A;;GA;;;OW)'.toNativeUtf16(allocator: arena),
      1,
      rights,
      nullptr,
    );
    if (isMade == 0) return null;
    final security = arena<_SecurityAttributes>();
    security.ref
      ..length = sizeOf<_SecurityAttributes>()
      ..descriptor = rights.value
      ..isInherited = 0;
    const inAndOut = 0x3;
    const onlyIfFirst = 0x00080000;
    const doesNotWait = 0x1;
    const refusesOtherComputers = 0x8;
    const invalid = -1;
    final pipe = _create(
      '\\\\.\\pipe\\$name'.toNativeUtf16(allocator: arena),
      inAndOut | (isFirst ? onlyIfFirst : 0),
      doesNotWait | refusesOtherComputers,
      most,
      _bufferBytes,
      _bufferBytes,
      0,
      security,
    );
    _localFree(rights.value);
    if (pipe == invalid) return null;
    _connect(pipe, nullptr);
    return PipeEnd._(pipe);
  });

  /// How many can be open under one name.
  static const most = 8;
  static const _bufferBytes = 64 * 1024;

  static final _makeRights = DynamicLibrary.open('advapi32.dll')
      .lookupFunction<
        Int32 Function(
          Pointer<Utf16>,
          Uint32,
          Pointer<Pointer<Void>>,
          Pointer<Uint32>,
        ),
        int Function(
          Pointer<Utf16>,
          int,
          Pointer<Pointer<Void>>,
          Pointer<Uint32>,
        )
      >('ConvertStringSecurityDescriptorToSecurityDescriptorW');
  static final _localFree = _kernel32
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >('LocalFree');
  static final _create = _kernel32
      .lookupFunction<
        IntPtr Function(
          Pointer<Utf16>,
          Uint32,
          Uint32,
          Uint32,
          Uint32,
          Uint32,
          Uint32,
          Pointer<_SecurityAttributes>,
        ),
        int Function(
          Pointer<Utf16>,
          int,
          int,
          int,
          int,
          int,
          int,
          Pointer<_SecurityAttributes>,
        )
      >('CreateNamedPipeW');
  static final _connect = _kernel32
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Void>),
        int Function(int, Pointer<Void>)
      >('ConnectNamedPipe');
  static final _disconnect = _kernel32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'DisconnectNamedPipe',
      );
  static final _peek = _kernel32
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Void>,
          Uint32,
          Pointer<Uint32>,
          Pointer<Uint32>,
          Pointer<Uint32>,
        ),
        int Function(
          int,
          Pointer<Void>,
          int,
          Pointer<Uint32>,
          Pointer<Uint32>,
          Pointer<Uint32>,
        )
      >('PeekNamedPipe');
  static final _read = _kernel32
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Uint8>,
          Uint32,
          Pointer<Uint32>,
          Pointer<Void>,
        ),
        int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)
      >('ReadFile');
  static final _write = _kernel32
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Uint8>,
          Uint32,
          Pointer<Uint32>,
          Pointer<Void>,
        ),
        int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)
      >('WriteFile');
  static final _clientOf = _kernel32
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Uint32>),
        int Function(int, Pointer<Uint32>)
      >('GetNamedPipeClientProcessId');
  static final _lastError = _kernel32
      .lookupFunction<Uint32 Function(), int Function()>('GetLastError');

  final int _pipe;

  /// What a program sent since the last time, which can be nothing. Null while nobody is
  /// connected.
  Uint8List? read() => using((arena) {
    final waiting = arena<Uint32>();
    if (_peek(_pipe, nullptr, 0, nullptr, waiting, nullptr) == 0) return null;
    if (waiting.value == 0) return Uint8List(0);
    final bytes = arena<Uint8>(waiting.value);
    final got = arena<Uint32>();
    if (_read(_pipe, bytes, waiting.value, got, nullptr) == 0) return null;
    return Uint8List.fromList(bytes.asTypedList(got.value));
  });

  void write(Uint8List bytes) => using((arena) {
    final copy = arena<Uint8>(bytes.length);
    copy.asTypedList(bytes.length).setAll(0, bytes);
    _write(_pipe, copy, bytes.length, arena<Uint32>(), nullptr);
  });

  /// The process at the other end, as Windows knows it.
  int? get client => using((arena) {
    final id = arena<Uint32>();
    return _clientOf(_pipe, id) == 0 ? null : id.value;
  });

  /// Lets go of whoever was connected, so that the next one can.
  void free() {
    _disconnect(_pipe);
    _connect(_pipe, nullptr);
  }

  /// Someone may have come and gone between two looks. The pipe then stays theirs until
  /// this. To call while [read] answers null.
  void freeIfLeft() {
    const noData = 232;
    if (_connect(_pipe, nullptr) == 0 && _lastError() == noData) free();
  }

  void close() {
    _disconnect(_pipe);
    _closeHandle(_pipe);
  }
}
