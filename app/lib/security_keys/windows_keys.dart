import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'key_order.dart';
import 'key_reader.dart';

/// Security keys on Windows, through the system itself. Windows shows its own window, asks
/// for the PIN, and lets no other program talk to a key. From Windows 10 version 1903.
///
/// The names in the comments are those of Microsoft's `webauthn.h`.
class WindowsKeys implements KeyReader {
  WindowsKeys._();

  static WindowsKeys? find() {
    try {
      // Not in older versions of Windows.
      DynamicLibrary.open(_library)
          .lookup('WebAuthNAuthenticatorMakeCredential');
      return WindowsKeys._();
    } on ArgumentError {
      return null;
    }
  }

  static const _library = 'webauthn.dll';

  Pointer<Guid>? _running;

  @override
  bool get hasOwnWindow => true;

  @override
  bool get canTap => false;

  @override
  Future<KeyAnswer> ask(KeyOrder order, {String? pin}) async {
    if (_running != null) throw const KeyException(KeyProblem.failed);
    final id = _running = calloc<Guid>();
    try {
      final lib = DynamicLibrary.open(_library);
      _check(
        lib.lookupFunction<
          Int32 Function(Pointer<Guid>),
          int Function(Pointer<Guid>)
        >('WebAuthNGetCancellationId')(id),
      );
      // Windows shows its window over this one, which the person just clicked in.
      final window = DynamicLibrary.open('user32.dll')
          .lookupFunction<IntPtr Function(), int Function()>(
            'GetForegroundWindow',
          )();
      final address = id.address;
      return await Isolate.run(
        () => order.isNew
            ? _add(order, window, Pointer.fromAddress(address))
            : _sign(order, window, Pointer.fromAddress(address)),
      );
    } finally {
      _running = null;
      calloc.free(id);
    }
  }

  @override
  void cancel() {
    final id = _running;
    if (id == null) return;
    DynamicLibrary.open(_library).lookupFunction<
      Int32 Function(Pointer<Guid>),
      int Function(Pointer<Guid>)
    >('WebAuthNCancelCurrentOperation')(id);
  }

  static const _patience = 120000;
  static const _onlyKeys = 2; // ..._ATTACHMENT_CROSS_PLATFORM
  static const _pinIfThereIsOne =
      2; // ..._USER_VERIFICATION_REQUIREMENT_PREFERRED
  static const _noStatement = 1; // ..._ATTESTATION_CONVEYANCE_PREFERENCE_NONE

  static KeyAnswer _add(KeyOrder order, int window, Pointer<Guid> cancelId) =>
      using((arena) {
        final lib = DynamicLibrary.open(_library);
        Pointer<Utf16> text(String text) =>
            text.toNativeUtf16(allocator: arena);
        final server = arena<RpEntity>();
        server.ref
          ..version = 1
          ..id = text(order.rpId)
          ..name = text('Null9')
          ..icon = nullptr;
        final user = arena<UserEntity>();
        user.ref
          ..version = 1
          ..idLength = order.userId!.length
          ..id = _copy(order.userId!, arena)
          ..name = text(order.userName)
          ..icon = nullptr
          ..displayName = text(order.displayName);
        final kinds = arena<CoseParameter>(order.algorithms.length);
        for (final (i, algorithm) in order.algorithms.indexed) {
          kinds[i]
            ..version = 1
            ..type = text('public-key')
            ..algorithm = algorithm;
        }
        final kindList = arena<Counted>();
        kindList.ref
          ..count = order.algorithms.length
          ..first = kinds.cast();
        final options = arena<MakeOptions>();
        options.ref
          ..version = 3
          ..timeout = _patience
          ..attachment = _onlyKeys
          ..requiresResidentKey = 0
          ..verification = _pinIfThereIsOne
          ..attestation = _noStatement
          ..flags = 0
          ..cancelId = cancelId
          ..excluded = nullptr;
        _fill(options.ref.credentials, order.credentials, arena);
        options.ref.extensions
          ..count = 0
          ..first = nullptr;

        final made = arena<Pointer<Attestation>>();
        _check(
          lib.lookupFunction<
            Int32 Function(
              IntPtr,
              Pointer<RpEntity>,
              Pointer<UserEntity>,
              Pointer<Counted>,
              Pointer<ClientData>,
              Pointer<MakeOptions>,
              Pointer<Pointer<Attestation>>,
            ),
            int Function(
              int,
              Pointer<RpEntity>,
              Pointer<UserEntity>,
              Pointer<Counted>,
              Pointer<ClientData>,
              Pointer<MakeOptions>,
              Pointer<Pointer<Attestation>>,
            )
          >('WebAuthNAuthenticatorMakeCredential')(
            window,
            server,
            user,
            kindList,
            _clientData(order, arena),
            options,
            made,
          ),
          isNew: true,
        );
        if (made.value == nullptr) throw const KeyException(KeyProblem.failed);
        try {
          final answer = made.value.ref;
          return KeyAnswer.added(
            id: _taken(answer.id, answer.idLength),
            attestation: _taken(answer.object, answer.objectLength),
          );
        } finally {
          lib.lookupFunction<
            Void Function(Pointer<Attestation>),
            void Function(Pointer<Attestation>)
          >('WebAuthNFreeCredentialAttestation')(made.value);
        }
      });

  static KeyAnswer _sign(KeyOrder order, int window, Pointer<Guid> cancelId) =>
      using((arena) {
        final lib = DynamicLibrary.open(_library);
        final options = arena<SignOptions>();
        options.ref
          ..version = 3
          ..timeout = _patience
          ..attachment = _onlyKeys
          ..verification = _pinIfThereIsOne
          ..flags = 0
          ..oldId = nullptr
          ..usedOldId = nullptr
          ..cancelId = cancelId;
        _fill(options.ref.credentials, order.credentials, arena);
        options.ref.extensions
          ..count = 0
          ..first = nullptr;

        final signed = arena<Pointer<Assertion>>();
        _check(
          lib.lookupFunction<
            Int32 Function(
              IntPtr,
              Pointer<Utf16>,
              Pointer<ClientData>,
              Pointer<SignOptions>,
              Pointer<Pointer<Assertion>>,
            ),
            int Function(
              int,
              Pointer<Utf16>,
              Pointer<ClientData>,
              Pointer<SignOptions>,
              Pointer<Pointer<Assertion>>,
            )
          >('WebAuthNAuthenticatorGetAssertion')(
            window,
            order.rpId.toNativeUtf16(allocator: arena),
            _clientData(order, arena),
            options,
            signed,
          ),
        );
        if (signed.value == nullptr) {
          throw const KeyException(KeyProblem.failed);
        }
        try {
          final answer = signed.value.ref;
          return KeyAnswer.signed(
            id: _taken(answer.credential.id, answer.credential.idLength),
            authenticatorData: _taken(answer.data, answer.dataLength),
            signature: _taken(answer.signature, answer.signatureLength),
            user: _taken(answer.user, answer.userLength),
          );
        } finally {
          lib.lookupFunction<
            Void Function(Pointer<Assertion>),
            void Function(Pointer<Assertion>)
          >('WebAuthNFreeAssertion')(signed.value);
        }
      });

  static Pointer<ClientData> _clientData(KeyOrder order, Arena arena) {
    final data = arena<ClientData>();
    data.ref
      ..version = 1
      ..length = order.clientData.length
      ..json = _copy(order.clientData, arena)
      ..hash = 'SHA-256'.toNativeUtf16(allocator: arena);
    return data;
  }

  static void _fill(Counted list, List<Uint8List> ids, Arena arena) {
    final credentials = arena<Credential>(ids.isEmpty ? 1 : ids.length);
    for (final (i, id) in ids.indexed) {
      credentials[i]
        ..version = 1
        ..idLength = id.length
        ..id = _copy(id, arena)
        ..type = 'public-key'.toNativeUtf16(allocator: arena);
    }
    list
      ..count = ids.length
      ..first = ids.isEmpty ? nullptr : credentials.cast();
  }

  static Pointer<Uint8> _copy(Uint8List bytes, Arena arena) {
    final place = arena<Uint8>(bytes.length);
    place.asTypedList(bytes.length).setAll(0, bytes);
    return place;
  }

  static Uint8List _taken(Pointer<Uint8> start, int length) => start == nullptr
      ? Uint8List(0)
      : Uint8List.fromList(start.asTypedList(length));

  static void _check(int answer, {bool isNew = false}) {
    if (answer < 0) throw KeyException(windowsProblem(answer, isNew: isNew));
  }
}

/// What an error number of Windows means here.
KeyProblem windowsProblem(int error, {required bool isNew}) =>
    switch (error.toUnsigned(32)) {
      0x8009000f => KeyProblem.alreadyAdded, // NTE_EXISTS
      // ERROR_CANCELLED, NTE_USER_CANCELLED
      0x800704c7 || 0x80090036 => KeyProblem.cancelled,
      0x800705b4 => KeyProblem.tooLate, // ERROR_TIMEOUT
      0x80090011 when !isNew => KeyProblem.unknownKey, // NTE_NOT_FOUND
      // NTE_NOT_SUPPORTED, ERROR_NOT_SUPPORTED, NTE_TOKEN_KEYSET_STORAGE_FULL
      0x80090029 || 0x80070032 || 0x80090023 => KeyProblem.unfit,
      _ => KeyProblem.failed,
    };

final class Guid extends Struct {
  @Array(16)
  external Array<Uint8> bytes;
}

/// WEBAUTHN_RP_ENTITY_INFORMATION
final class RpEntity extends Struct {
  @Uint32()
  external int version;
  external Pointer<Utf16> id;
  external Pointer<Utf16> name;
  external Pointer<Utf16> icon;
}

/// WEBAUTHN_USER_ENTITY_INFORMATION
final class UserEntity extends Struct {
  @Uint32()
  external int version;
  @Uint32()
  external int idLength;
  external Pointer<Uint8> id;
  external Pointer<Utf16> name;
  external Pointer<Utf16> icon;
  external Pointer<Utf16> displayName;
}

/// WEBAUTHN_COSE_CREDENTIAL_PARAMETER
final class CoseParameter extends Struct {
  @Uint32()
  external int version;
  external Pointer<Utf16> type;
  @Int32()
  external int algorithm;
}

/// A number and a pointer: WEBAUTHN_COSE_CREDENTIAL_PARAMETERS, WEBAUTHN_CREDENTIALS and
/// WEBAUTHN_EXTENSIONS.
final class Counted extends Struct {
  @Uint32()
  external int count;
  external Pointer<Void> first;
}

/// WEBAUTHN_CLIENT_DATA
final class ClientData extends Struct {
  @Uint32()
  external int version;
  @Uint32()
  external int length;
  external Pointer<Uint8> json;
  external Pointer<Utf16> hash;
}

/// WEBAUTHN_CREDENTIAL
final class Credential extends Struct {
  @Uint32()
  external int version;
  @Uint32()
  external int idLength;
  external Pointer<Uint8> id;
  external Pointer<Utf16> type;
}

/// WEBAUTHN_AUTHENTICATOR_MAKE_CREDENTIAL_OPTIONS, version 3
final class MakeOptions extends Struct {
  @Uint32()
  external int version;
  @Uint32()
  external int timeout;
  external Counted credentials;
  external Counted extensions;
  @Uint32()
  external int attachment;
  @Int32()
  external int requiresResidentKey;
  @Uint32()
  external int verification;
  @Uint32()
  external int attestation;
  @Uint32()
  external int flags;
  external Pointer<Guid> cancelId;
  external Pointer<Void> excluded;
}

/// WEBAUTHN_AUTHENTICATOR_GET_ASSERTION_OPTIONS, version 3
final class SignOptions extends Struct {
  @Uint32()
  external int version;
  @Uint32()
  external int timeout;
  external Counted credentials;
  external Counted extensions;
  @Uint32()
  external int attachment;
  @Uint32()
  external int verification;
  @Uint32()
  external int flags;
  external Pointer<Utf16> oldId;
  external Pointer<Int32> usedOldId;
  external Pointer<Guid> cancelId;
}

/// The start of WEBAUTHN_CREDENTIAL_ATTESTATION, which later versions only add to.
final class Attestation extends Struct {
  @Uint32()
  external int version;
  external Pointer<Utf16> format;
  @Uint32()
  external int dataLength;
  external Pointer<Uint8> data;
  @Uint32()
  external int statementLength;
  external Pointer<Uint8> statement;
  @Uint32()
  external int decodedKind;
  external Pointer<Void> decoded;
  @Uint32()
  external int objectLength;
  external Pointer<Uint8> object;
  @Uint32()
  external int idLength;
  external Pointer<Uint8> id;
}

/// The start of WEBAUTHN_ASSERTION.
final class Assertion extends Struct {
  @Uint32()
  external int version;
  @Uint32()
  external int dataLength;
  external Pointer<Uint8> data;
  @Uint32()
  external int signatureLength;
  external Pointer<Uint8> signature;
  external Credential credential;
  @Uint32()
  external int userLength;
  external Pointer<Uint8> user;
}
