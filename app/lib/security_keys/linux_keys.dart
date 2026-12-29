import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';

import 'key_order.dart';
import 'key_reader.dart';

/// Security keys on Linux, through the system's own libfido2. It is not part of the app.
/// Where it is not installed, the app does without.
class LinuxKeys implements KeyReader {
  LinuxKeys._();

  static LinuxKeys? find() {
    try {
      DynamicLibrary.open(_library);
      return LinuxKeys._();
    } on ArgumentError {
      return null;
    }
  }

  static const _library = 'libfido2.so.1';

  Pointer<_Shared>? _running;

  @override
  bool get hasOwnWindow => false;

  @override
  bool get canTap => false;

  @override
  Future<KeyAnswer> ask(KeyOrder order, {String? pin}) async {
    if (_running != null) throw const KeyException(KeyProblem.failed);
    final shared = _running = calloc<_Shared>();
    final address = shared.address;
    try {
      // It waits for the touch, and must not hold up the app meanwhile.
      return await Isolate.run(() => _Fido(address).ask(order, pin));
    } finally {
      // Here and not where it was used, so that [cancel] never gets a closed one.
      _running = null;
      if (shared.ref.device != nullptr) {
        _Fido(address).close(shared.ref.device);
      }
      calloc.free(shared);
    }
  }

  @override
  void cancel() {
    final shared = _running;
    if (shared == null) return;
    shared.ref.isCancelled = 1;
    if (shared.ref.device != nullptr) {
      _Fido(shared.address).cancel(shared.ref.device);
    }
  }
}

/// What the waiting code and the app's own share.
final class _Shared extends Struct {
  external Pointer<Void> device;

  @Int32()
  external int isCancelled;
}

typedef _Bytes = Pointer<Uint8>;

/// The part of libfido2 that is needed here. Its manual pages say what each does.
class _Fido {
  _Fido(int shared)
    : _shared = Pointer.fromAddress(shared),
      _lib = DynamicLibrary.open(LinuxKeys._library) {
    _lib.lookupFunction<Void Function(Int), void Function(int)>('fido_init')(0);
  }

  final Pointer<_Shared> _shared;
  final DynamicLibrary _lib;

  static const _patience = Duration(seconds: 60);
  static const _mostKeys = 16;
  static const _yes = 2; // FIDO_OPT_TRUE

  late final _new =
      _lib.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>;

  int Function(Pointer<Void>) _number(String name) => _lib
      .lookupFunction<Int Function(Pointer<Void>), int Function(Pointer<Void>)>(
        name,
      );

  bool Function(Pointer<Void>) _isSo(String name) =>
      _lib.lookupFunction<
        Bool Function(Pointer<Void>),
        bool Function(Pointer<Void>)
      >(name);

  int Function(Pointer<Void>, _Bytes, int) _give(String name) =>
      _lib.lookupFunction<
        Int Function(Pointer<Void>, _Bytes, Size),
        int Function(Pointer<Void>, _Bytes, int)
      >(name);

  int Function(Pointer<Void>, int) _set(String name) =>
      _lib.lookupFunction<
        Int Function(Pointer<Void>, Int),
        int Function(Pointer<Void>, int)
      >(name);

  void _free(String name, Pointer<Void> what) => using((arena) {
    final place = arena<Pointer<Void>>()..value = what;
    _lib.lookupFunction<
      Void Function(Pointer<Pointer<Void>>),
      void Function(Pointer<Pointer<Void>>)
    >(name)(place);
  });

  void cancel(Pointer<Void> device) => _number('fido_dev_cancel')(device);

  void close(Pointer<Void> device) {
    _number('fido_dev_close')(device);
    _free('fido_dev_free', device);
  }

  KeyAnswer ask(KeyOrder order, String? pin) => using((arena) {
    final device = _open(_waitForKey(arena), arena);
    if (_isSo('fido_dev_is_winhello')(device)) {
      throw const KeyException(KeyProblem.unfit);
    }
    // The key itself may know the person, such as by a finger.
    final knows = pin == null && _isSo('fido_dev_has_uv')(device);
    if (pin == null && !knows && _isSo('fido_dev_has_pin')(device)) {
      throw const KeyException(KeyProblem.pinNeeded);
    }
    final secret = pin == null ? nullptr : pin.toNativeUtf8(allocator: arena);
    try {
      return order.isNew
          ? _add(device, order, secret, arena, knows: knows)
          : _sign(device, order, secret, arena, knows: knows);
    } finally {
      if (secret != nullptr) {
        // Freed memory keeps what was in it.
        secret
            .cast<Uint8>()
            .asTypedList(secret.length)
            .fillRange(0, secret.length, 0);
      }
    }
  });

  /// The path of the one key that is plugged in.
  Pointer<Utf8> _waitForKey(Arena arena) {
    final list = _lib
        .lookupFunction<
          Pointer<Void> Function(Size),
          Pointer<Void> Function(int)
        >('fido_dev_info_new')(_mostKeys);
    if (list == nullptr) throw const KeyException(KeyProblem.failed);
    // Made now, because the arena gives nothing more once it is being emptied.
    final place = arena<Pointer<Void>>()..value = list;
    arena.onReleaseAll(
      () =>
          _lib.lookupFunction<
            Void Function(Pointer<Pointer<Void>>, Size),
            void Function(Pointer<Pointer<Void>>, int)
          >('fido_dev_info_free')(place, _mostKeys),
    );
    final look = _lib
        .lookupFunction<
          Int Function(Pointer<Void>, Size, Pointer<Size>),
          int Function(Pointer<Void>, int, Pointer<Size>)
        >('fido_dev_info_manifest');
    final found = arena<Size>();
    final waiting = Stopwatch()..start();
    while (true) {
      _stopIfCancelled();
      if (look(list, _mostKeys, found) == 0) {
        if (found.value > 1) throw const KeyException(KeyProblem.several);
        if (found.value == 1) break;
      }
      if (waiting.elapsed > _patience) {
        throw const KeyException(KeyProblem.tooLate);
      }
      sleep(const Duration(milliseconds: 300));
    }
    final first = _lib
        .lookupFunction<
          Pointer<Void> Function(Pointer<Void>, Size),
          Pointer<Void> Function(Pointer<Void>, int)
        >('fido_dev_info_ptr')(list, 0);
    final path = _lib
        .lookupFunction<
          Pointer<Utf8> Function(Pointer<Void>),
          Pointer<Utf8> Function(Pointer<Void>)
        >('fido_dev_info_path')(first);
    if (path == nullptr) throw const KeyException(KeyProblem.failed);
    return path.toDartString().toNativeUtf8(allocator: arena);
  }

  Pointer<Void> _open(Pointer<Utf8> path, Arena arena) {
    final device = _new('fido_dev_new')();
    if (device == nullptr) throw const KeyException(KeyProblem.failed);
    final opened = _lib
        .lookupFunction<
          Int Function(Pointer<Void>, Pointer<Utf8>),
          int Function(Pointer<Void>, Pointer<Utf8>)
        >('fido_dev_open')(device, path);
    if (opened != 0) {
      _free('fido_dev_free', device);
      throw KeyException(
        _mayUse(path.toDartString()) ? KeyProblem.failed : KeyProblem.noAccess,
      );
    }
    // From here on, whoever started this closes it.
    _shared.ref.device = device;
    _stopIfCancelled();
    return device;
  }

  /// libfido2 does not say why it can't open a key.
  static bool _mayUse(String path) {
    try {
      File(path).openSync(mode: FileMode.writeOnlyAppend).closeSync();
      return true;
    } on FileSystemException catch (error) {
      const notPermitted = 1;
      const accessDenied = 13;
      return !const {
        notPermitted,
        accessDenied,
      }.contains(error.osError?.errorCode);
    }
  }

  void _stopIfCancelled() {
    if (_shared.ref.isCancelled != 0) {
      throw const KeyException(KeyProblem.cancelled);
    }
  }

  KeyAnswer _add(
    Pointer<Void> device,
    KeyOrder order,
    Pointer<Utf8> pin,
    Arena arena, {
    required bool knows,
  }) {
    const es256 = -7;
    if (!order.algorithms.contains(es256)) {
      throw const KeyException(KeyProblem.unfit);
    }
    final made = _new('fido_cred_new')();
    if (made == nullptr) throw const KeyException(KeyProblem.failed);
    arena.onReleaseAll(() => _free('fido_cred_free', made));
    Pointer<Utf8> text(String text) => text.toNativeUtf8(allocator: arena);
    final user = order.userId!;
    _check(device, _set('fido_cred_set_type')(made, es256));
    _check(
      device,
      _give('fido_cred_set_clientdata_hash')(
        made,
        _copy(sha256.convert(order.clientData).bytes, arena),
        32,
      ),
    );
    _check(
      device,
      _lib.lookupFunction<
        Int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>),
        int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>)
      >('fido_cred_set_rp')(made, text(order.rpId), text('Null9')),
    );
    _check(
      device,
      _lib.lookupFunction<
        Int Function(
          Pointer<Void>,
          _Bytes,
          Size,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
        ),
        int Function(
          Pointer<Void>,
          _Bytes,
          int,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
        )
      >('fido_cred_set_user')(
        made,
        _copy(user, arena),
        user.length,
        text(order.userName),
        text(order.displayName),
        nullptr,
      ),
    );
    for (final id in order.credentials) {
      _check(
        device,
        _give('fido_cred_exclude')(made, _copy(id, arena), id.length),
      );
    }
    if (knows) _check(device, _set('fido_cred_set_uv')(made, _yes));
    _check(device, _run('fido_dev_make_cred')(device, made, pin));
    return KeyAnswer.added(
      id: _bytes(made, 'fido_cred_id'),
      attestation: attestationFrom(_bytes(made, 'fido_cred_authdata')),
    );
  }

  KeyAnswer _sign(
    Pointer<Void> device,
    KeyOrder order,
    Pointer<Utf8> pin,
    Arena arena, {
    required bool knows,
  }) {
    final signed = _new('fido_assert_new')();
    if (signed == nullptr) throw const KeyException(KeyProblem.failed);
    arena.onReleaseAll(() => _free('fido_assert_free', signed));
    _check(
      device,
      _give('fido_assert_set_clientdata_hash')(
        signed,
        _copy(sha256.convert(order.clientData).bytes, arena),
        32,
      ),
    );
    _check(
      device,
      _lib.lookupFunction<
        Int Function(Pointer<Void>, Pointer<Utf8>),
        int Function(Pointer<Void>, Pointer<Utf8>)
      >('fido_assert_set_rp')(
        signed,
        order.rpId.toNativeUtf8(allocator: arena),
      ),
    );
    for (final id in order.credentials) {
      _check(
        device,
        _give('fido_assert_allow_cred')(signed, _copy(id, arena), id.length),
      );
    }
    if (knows) _check(device, _set('fido_assert_set_uv')(signed, _yes));
    _check(device, _run('fido_dev_get_assert')(device, signed, pin));
    final id = _bytesAt(signed, 'fido_assert_id');
    return KeyAnswer.signed(
      // A key may leave it out if only one was asked for.
      id: id.isEmpty ? order.credentials.single : id,
      authenticatorData: bytesInCbor(_bytesAt(signed, 'fido_assert_authdata')),
      signature: _bytesAt(signed, 'fido_assert_sig'),
      user: _bytesAt(signed, 'fido_assert_user_id'),
    );
  }

  int Function(Pointer<Void>, Pointer<Void>, Pointer<Utf8>) _run(String name) =>
      _lib.lookupFunction<
        Int Function(Pointer<Void>, Pointer<Void>, Pointer<Utf8>),
        int Function(Pointer<Void>, Pointer<Void>, Pointer<Utf8>)
      >(name);

  static _Bytes _copy(List<int> bytes, Arena arena) {
    final place = arena<Uint8>(bytes.length);
    place.asTypedList(bytes.length).setAll(0, bytes);
    return place;
  }

  Uint8List _bytes(Pointer<Void> from, String name) {
    final start = _lib
        .lookupFunction<
          _Bytes Function(Pointer<Void>),
          _Bytes Function(Pointer<Void>)
        >('${name}_ptr')(from);
    final length = _lib
        .lookupFunction<
          Size Function(Pointer<Void>),
          int Function(Pointer<Void>)
        >('${name}_len')(from);
    return _taken(start, length);
  }

  /// The same for the first of several answers.
  Uint8List _bytesAt(Pointer<Void> from, String name) {
    final start = _lib
        .lookupFunction<
          _Bytes Function(Pointer<Void>, Size),
          _Bytes Function(Pointer<Void>, int)
        >('${name}_ptr')(from, 0);
    final length = _lib
        .lookupFunction<
          Size Function(Pointer<Void>, Size),
          int Function(Pointer<Void>, int)
        >('${name}_len')(from, 0);
    return _taken(start, length);
  }

  static Uint8List _taken(_Bytes start, int length) => start == nullptr
      ? Uint8List(0)
      : Uint8List.fromList(start.asTypedList(length));

  void _check(Pointer<Void> device, int answer) {
    if (answer == 0) return;
    // What the key says after it was told to stop differs from key to key.
    _stopIfCancelled();
    final problem = linuxProblem(answer);
    int? left;
    if (problem == KeyProblem.pinWrong) {
      left = using((arena) {
        final count = arena<Int>();
        final asked = _lib
            .lookupFunction<
              Int Function(Pointer<Void>, Pointer<Int>),
              int Function(Pointer<Void>, Pointer<Int>)
            >('fido_dev_get_retry_count')(device, count);
        return asked == 0 ? count.value : null;
      });
    }
    throw KeyException(problem, triesLeft: left);
  }
}

/// What an error number of libfido2 means, from its `fido/err.h`.
KeyProblem linuxProblem(int error) => switch (error) {
  0x19 => KeyProblem.alreadyAdded,
  0x2e || 0x22 => KeyProblem.unknownKey,
  0x31 || 0x33 => KeyProblem.pinWrong,
  0x32 || 0x34 => KeyProblem.pinBlocked,
  // Also when a finger was not known, because the PIN then still works.
  0x36 || 0x3c || 0x3f => KeyProblem.pinNeeded,
  0x05 || 0x2f || 0x3a => KeyProblem.tooLate,
  0x27 || 0x2d => KeyProblem.cancelled,
  0x26 || 0x28 || 0x2b || 0x01 => KeyProblem.unfit,
  _ => KeyProblem.failed,
};

/// The `attestationObject` of WebAuthn, without a statement about the maker and model of
/// the key. The server does not ask for one. Takes the key's words as libfido2 has them, in
/// CBOR.
Uint8List attestationFrom(Uint8List authenticatorData) {
  final data = bytesInCbor(authenticatorData);
  const modelStart = 37;
  const modelEnd = 53;
  // A browser leaves the model out in the same way.
  if (data.length > modelEnd) data.fillRange(modelStart, modelEnd, 0);
  final start = authenticatorData.length - data.length;
  return (BytesBuilder()
        ..addByte(0xa3) // Three pairs.
        ..add(_text('fmt'))
        ..add(_text('none'))
        ..add(_text('attStmt'))
        ..addByte(0xa0) // An empty map.
        ..add(_text('authData'))
        ..add(Uint8List.sublistView(authenticatorData, 0, start))
        ..add(data))
      .takeBytes();
}

Uint8List _text(String short) =>
    Uint8List.fromList([0x60 + short.length, ...short.codeUnits]);

/// What is in a CBOR byte string that is all of [cbor].
Uint8List bytesInCbor(Uint8List cbor) {
  final (start, length) = switch (cbor) {
    [final first && >= 0x40 && < 0x58, ...] => (1, first - 0x40),
    [0x58, final length, ...] => (2, length),
    [0x59, final high, final low, ...] => (3, high << 8 | low),
    _ => throw const KeyException(KeyProblem.failed),
  };
  if (cbor.length != start + length) {
    throw const KeyException(KeyProblem.failed);
  }
  return Uint8List.fromList(Uint8List.sublistView(cbor, start));
}
