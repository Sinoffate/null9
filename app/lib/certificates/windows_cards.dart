import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'card_order.dart';
import 'card_reader.dart';
import 'certificate.dart';

/// Smart cards on Windows, through the system itself. Windows copies the certificates of a
/// card to the person's own store, and asks for the PIN in its own window.
///
/// The names in the comments are those of Microsoft's `wincrypt.h` and `ncrypt.h`.
class WindowsCards implements CardReader {
  Completer<CardAnswer>? _running;

  @override
  bool get hasOwnWindow => true;

  @override
  bool get canTap => false;

  @override
  Future<CardAnswer> ask(
    CardOrder order, {
    String? pin,
    Uint8List? chosen,
  }) async {
    // Windows can't be told to close its window, so the last question may still be open.
    if (_isBusy) throw const CardException(CardProblem.failed);
    _isBusy = true;
    final running = _running = Completer();
    // Windows shows its window over this one, which the person just clicked in.
    final window = DynamicLibrary.open('user32.dll')
        .lookupFunction<IntPtr Function(), int Function()>(
          'GetForegroundWindow',
        )();
    unawaited(
      _askElsewhere(order, chosen, window)
          .then(
            (answer) {
              if (!running.isCompleted) running.complete(answer);
            },
            onError: (Object error, StackTrace stack) {
              if (!running.isCompleted) running.completeError(error, stack);
            },
          )
          .whenComplete(() => _isBusy = false),
    );
    return running.future;
  }

  bool _isBusy = false;

  /// On its own, because the other isolate gets a copy of everything around the closure.
  static Future<CardAnswer> _askElsewhere(
    CardOrder order,
    Uint8List? chosen,
    int window,
  ) => Isolate.run(
    () => using((arena) => _Store(arena).ask(order, chosen, window)),
  );

  @override
  void cancel() {
    final running = _running;
    if (running == null || running.isCompleted) return;
    running.completeError(const CardException(CardProblem.cancelled));
  }
}

/// CERT_CONTEXT
final class CertificateContext extends Struct {
  @Uint32()
  external int encoding;
  external Pointer<Uint8> encoded;
  @Uint32()
  external int length;
  external Pointer<Void> info;
  external Pointer<Void> store;
}

/// BCRYPT_PSS_PADDING_INFO
final class PssPadding extends Struct {
  external Pointer<Utf16> hash;
  @Uint32()
  external int saltLength;
}

typedef _Context = Pointer<CertificateContext>;

class _Store {
  _Store(this._arena);

  final Arena _arena;
  final _crypt = DynamicLibrary.open('crypt32.dll');
  final _keys = DynamicLibrary.open('ncrypt.dll');

  CardAnswer ask(CardOrder order, Uint8List? chosen, int window) {
    final store = _crypt
        .lookupFunction<
          Pointer<Void> Function(IntPtr, Pointer<Utf16>),
          Pointer<Void> Function(int, Pointer<Utf16>)
        >('CertOpenSystemStoreW')(0, 'MY'.toNativeUtf16(allocator: _arena));
    if (store == nullptr) throw const CardException(CardProblem.failed);
    final contexts = <CardCertificate, _Context>{};
    try {
      final next = _crypt
          .lookupFunction<
            _Context Function(Pointer<Void>, _Context),
            _Context Function(Pointer<Void>, _Context)
          >('CertEnumCertificatesInStore');
      final copy = _crypt
          .lookupFunction<
            _Context Function(_Context),
            _Context Function(_Context)
          >('CertDuplicateCertificateContext');
      for (
        var one = next(store, nullptr);
        one != nullptr;
        one = next(store, one)
      ) {
        final der = Uint8List.fromList(
          one.ref.encoded.asTypedList(one.ref.length),
        );
        try {
          final certificate = CardCertificate.read(der);
          // The certificates of a card that was taken out stay in the store.
          if (_isOnCard(one)) contexts[certificate] = copy(one);
        } on FormatException {
          // The store may hold other things too.
        }
      }
      if (contexts.isEmpty) throw const CardException(CardProblem.noCard);
      final one = order.choose([...contexts.keys], chosen);
      final signature = _sign(
        contexts[one]!,
        order.digest(one),
        window,
        isRsa: one.kind == CardKeyKind.rsa,
      );
      return CardAnswer(one.publicKey, signature);
    } finally {
      final free = _crypt
          .lookupFunction<Int32 Function(_Context), int Function(_Context)>(
            'CertFreeCertificateContext',
          );
      contexts.values.forEach(free);
      _crypt.lookupFunction<
        Int32 Function(Pointer<Void>, Uint32),
        int Function(Pointer<Void>, int)
      >('CertCloseStore')(store, 0);
    }
  }

  /// Whether the key of [context] is in hardware that is there now.
  bool _isOnCard(_Context context) {
    const silent = 0x40; // CRYPT_ACQUIRE_SILENT_FLAG
    try {
      return _withKey(context, silent, nullptr, (key) {
        final provider = _property(
          key,
          'Provider Handle', // NCRYPT_PROVIDER_HANDLE_PROPERTY
          sizeOf<IntPtr>(),
        ).cast<IntPtr>().value;
        try {
          final kind = _property(
            provider,
            'Impl Type', // NCRYPT_IMPL_TYPE_PROPERTY
            4,
          ).cast<Uint32>().value;
          const hardware = 1; // NCRYPT_IMPL_HARDWARE_FLAG
          return kind & hardware != 0;
        } finally {
          _free(provider);
        }
      });
    } on CardException {
      return false;
    }
  }

  T _withKey<T>(
    _Context context,
    int flags,
    Pointer<Void> window,
    T Function(int key) action,
  ) {
    const onlyNew = 0x40000; // CRYPT_ACQUIRE_ONLY_NCRYPT_KEY_FLAG
    final key = _arena<IntPtr>()..value = 0;
    final spec = _arena<Uint32>();
    final mustFree = _arena<Int32>()..value = 0;
    final got = _crypt
        .lookupFunction<
          Int32 Function(
            _Context,
            Uint32,
            Pointer<Void>,
            Pointer<IntPtr>,
            Pointer<Uint32>,
            Pointer<Int32>,
          ),
          int Function(
            _Context,
            int,
            Pointer<Void>,
            Pointer<IntPtr>,
            Pointer<Uint32>,
            Pointer<Int32>,
          )
        >(
          'CryptAcquireCertificatePrivateKey',
        )(context, onlyNew | flags, window, key, spec, mustFree);
    // The error number is not safe to read from here, and says little.
    if (got == 0) throw const CardException(CardProblem.failed);
    try {
      return action(key.value);
    } finally {
      if (mustFree.value != 0) _free(key.value);
    }
  }

  void _free(int handle) =>
      _keys.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'NCryptFreeObject',
      )(handle);

  Pointer<Uint8> _property(int of, String name, int size) {
    final place = _arena<Uint8>(size);
    final length = _arena<Uint32>();
    _check(
      _keys.lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Utf16>,
          Pointer<Uint8>,
          Uint32,
          Pointer<Uint32>,
          Uint32,
        ),
        int Function(
          int,
          Pointer<Utf16>,
          Pointer<Uint8>,
          int,
          Pointer<Uint32>,
          int,
        )
      >('NCryptGetProperty')(
        of,
        name.toNativeUtf16(allocator: _arena),
        place,
        size,
        length,
        0,
      ),
    );
    return place;
  }

  Uint8List _sign(
    _Context context,
    Uint8List digest,
    int window, {
    required bool isRsa,
  }) {
    const overWindow = 0x80; // CRYPT_ACQUIRE_WINDOW_HANDLE_FLAG
    final place = _arena<IntPtr>()..value = window;
    return _withKey(context, overWindow, place.cast(), (key) {
      final hash = _arena<Uint8>(digest.length);
      hash.asTypedList(digest.length).setAll(0, digest);
      final padding = _arena<PssPadding>();
      padding.ref
        ..hash = 'SHA256'.toNativeUtf16(allocator: _arena)
        ..saltLength = 32;
      const most = 512;
      final signature = _arena<Uint8>(most);
      final length = _arena<Uint32>()..value = 0;
      // ECDSA signatures come as the server takes them.
      _check(
        _keys.lookupFunction<
          Int32 Function(
            IntPtr,
            Pointer<PssPadding>,
            Pointer<Uint8>,
            Uint32,
            Pointer<Uint8>,
            Uint32,
            Pointer<Uint32>,
            Uint32,
          ),
          int Function(
            int,
            Pointer<PssPadding>,
            Pointer<Uint8>,
            int,
            Pointer<Uint8>,
            int,
            Pointer<Uint32>,
            int,
          )
        >('NCryptSignHash')(
          key,
          isRsa ? padding : nullptr,
          hash,
          digest.length,
          signature,
          most,
          length,
          isRsa ? 8 : 0, // BCRYPT_PAD_PSS
        ),
      );
      return Uint8List.fromList(signature.asTypedList(length.value));
    });
  }

  static void _check(int answer) {
    if (answer != 0) throw CardException(windowsCardProblem(answer));
  }
}

/// What an error number of Windows means here.
CardProblem windowsCardProblem(int error) => switch (error.toUnsigned(32)) {
  // NTE_USER_CANCELLED, SCARD_W_CANCELLED_BY_USER, ERROR_CANCELLED, SCARD_E_CANCELLED
  0x80090036 || 0x8010006e || 0x800704c7 || 0x80100002 => CardProblem.cancelled,
  0x8010006b => CardProblem.pinWrong, // SCARD_W_WRONG_CHV
  0x8010006c => CardProblem.pinBlocked, // SCARD_W_CHV_BLOCKED
  // SCARD_E_NO_SMARTCARD, SCARD_W_REMOVED_CARD
  0x8010000c || 0x80100069 => CardProblem.noCard,
  // NTE_NOT_SUPPORTED, NTE_BAD_ALGID, SCARD_E_UNSUPPORTED_FEATURE
  0x80090029 || 0x80090008 || 0x80100022 => CardProblem.unfit,
  _ => CardProblem.failed,
};
