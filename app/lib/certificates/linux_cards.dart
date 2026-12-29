import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import 'card_order.dart';
import 'card_reader.dart';
import 'certificate.dart';

/// Smart cards on Linux, through PKCS #11, which every maker of cards has a part for. None
/// of them is in this app. Where the system has none, the app does without.
class LinuxCards implements CardReader {
  LinuxCards._(this._library, {this._takesSoftware = false});

  /// For a part that keeps its keys in files, in place of a card.
  @visibleForTesting
  LinuxCards.pretend(String library) : this._(library, takesSoftware: true);

  static LinuxCards? find() {
    // The first one knows all the parts that the system has. The second is the usual one,
    // for a system without the first.
    for (final library in const ['p11-kit-proxy.so', 'opensc-pkcs11.so']) {
      try {
        DynamicLibrary.open(library);
        return LinuxCards._(library);
      } on ArgumentError {
        continue;
      }
    }
    return null;
  }

  final String _library;
  final bool _takesSoftware;
  Pointer<Int32>? _isCancelled;

  @override
  bool get hasOwnWindow => false;

  @override
  bool get canTap => false;

  @override
  Future<CardAnswer> ask(
    CardOrder order, {
    String? pin,
    Uint8List? chosen,
  }) async {
    if (_isCancelled != null) throw const CardException(CardProblem.failed);
    final isCancelled = _isCancelled = calloc<Int32>();
    final address = isCancelled.address;
    final library = _library;
    final takesSoftware = _takesSoftware;
    try {
      // Cards are slow, and must not hold up the app meanwhile.
      return await Isolate.run(
        () => _Cards(
          library,
          Pointer.fromAddress(address),
          takesSoftware: takesSoftware,
        ).ask(order, pin, chosen),
      );
    } finally {
      _isCancelled = null;
      calloc.free(isCancelled);
    }
  }

  @override
  void cancel() => _isCancelled?.value = 1;
}

/// CK_ATTRIBUTE
final class CardAttribute extends Struct {
  @UnsignedLong()
  external int type;
  external Pointer<Void> value;
  @UnsignedLong()
  external int length;
}

/// CK_MECHANISM
final class CardMechanism extends Struct {
  @UnsignedLong()
  external int type;
  external Pointer<Void> parameter;
  @UnsignedLong()
  external int length;
}

/// CK_RSA_PKCS_PSS_PARAMS
final class PssParameters extends Struct {
  @UnsignedLong()
  external int hash;
  @UnsignedLong()
  external int mask;
  @UnsignedLong()
  external int saltLength;
}

typedef _Bytes = Pointer<Uint8>;
typedef _Numbers = Pointer<UnsignedLong>;

/// The part of PKCS #11 that is needed here. The names in the comments are those of the
/// standard.
class _Cards {
  _Cards(String library, this._isCancelled, {required this.takesSoftware})
    : _functions = _list(library);

  final Pointer<Int32> _isCancelled;
  final bool takesSoftware;
  final Pointer<Pointer<Void>> _functions;

  static const _patience = Duration(seconds: 60);

  // Tags of what is on a card: CKA_... and CKO_...
  static const _class = 0x00;
  static const _value = 0x11;
  static const _id = 0x102;
  static const _asksEachTime = 0x202; // CKA_ALWAYS_AUTHENTICATE
  static const _certificate = 1;
  static const _privateKey = 3;

  static Pointer<Pointer<Void>> _list(String library) => using((arena) {
    final place = arena<Pointer<Void>>();
    final answer = DynamicLibrary.open(library)
        .lookupFunction<
          UnsignedLong Function(Pointer<Pointer<Void>>),
          int Function(Pointer<Pointer<Void>>)
        >('C_GetFunctionList')(place);
    if (answer != 0) throw const CardException(CardProblem.failed);
    // The list starts with a version, and then has one pointer for each function.
    return (place.value.cast<Pointer<Void>>() + 1);
  });

  Pointer<NativeFunction<F>> _at<F extends Function>(int index) =>
      _functions[index].cast();

  CardAnswer ask(CardOrder order, String? pin, Uint8List? chosen) =>
      using((arena) {
        // CK_C_INITIALIZE_ARGS: four functions that we don't bring, flags, and nothing.
        final options = arena<Uint64>(6);
        for (var i = 0; i < 6; i++) {
          options[i] = 0;
        }
        options[4] = 2; // CKF_OS_LOCKING_OK
        final started = _at<UnsignedLong Function(Pointer<Uint64>)>(0)
            .asFunction<int Function(Pointer<Uint64>)>()(options);
        const alreadyStarted = 0x191;
        if (started != alreadyStarted) _check(started);
        try {
          return _askAny(order, pin, chosen, arena);
        } finally {
          if (started == 0) {
            _at<UnsignedLong Function(Pointer<Void>)>(1)
                .asFunction<int Function(Pointer<Void>)>()(nullptr);
          }
        }
      });

  CardAnswer _askAny(
    CardOrder order,
    String? pin,
    Uint8List? chosen,
    Arena arena,
  ) {
    final waiting = Stopwatch()..start();
    var cards = <int>[];
    while (cards.isEmpty) {
      if (_isCancelled.value != 0) {
        throw const CardException(CardProblem.cancelled);
      }
      if (waiting.elapsed > _patience) {
        throw const CardException(CardProblem.noCard);
      }
      cards = _cards(arena);
      if (cards.isEmpty) sleep(const Duration(milliseconds: 500));
    }
    // Each certificate, with where it is and its CKA_ID.
    final places = <CardCertificate, (int, Uint8List)>{};
    CardException? unread;
    for (final card in cards) {
      try {
        _inSession(card, arena, (session) {
          for (final one in _find(session, _certificate, null, arena)) {
            final der = _read(session, one, _value, arena);
            final id = _read(session, one, _id, arena);
            if (der == null || id == null) continue;
            try {
              places[CardCertificate.read(der)] = (card, id);
            } on FormatException {
              // Cards may hold other things too.
            }
          }
        });
      } on CardException catch (error) {
        // An empty card, for example. Another one may have what is needed.
        unread = error;
      }
    }
    if (places.isEmpty && unread != null) throw unread;
    final one = order.choose([...places.keys], chosen);
    final (card, id) = places[one]!;
    return _inSession(card, arena, (session) {
      final secret = _logIn(card, session, pin, arena);
      try {
        final key = _find(session, _privateKey, id, arena).firstOrNull;
        if (key == null) throw const CardException(CardProblem.unfit);
        final digest = order.digest(one);
        final isRsa = one.kind == CardKeyKind.rsa;
        final signature = _sign(
          card,
          session,
          key,
          digest,
          secret,
          arena,
          isRsa: isRsa,
        );
        return CardAnswer(one.publicKey, signature);
      } finally {
        _forget(secret);
      }
    });
  }

  /// The places that have a card in them.
  List<int> _cards(Arena arena) {
    final list = _at<UnsignedLong Function(Uint8, _Numbers, _Numbers)>(4)
        .asFunction<int Function(int, _Numbers, _Numbers)>();
    final count = arena<UnsignedLong>()..value = 0;
    _check(list(1, nullptr, count));
    if (count.value == 0) return const [];
    final slots = arena<UnsignedLong>(count.value);
    // Another card may have come since.
    if (list(1, slots, count) != 0) return const [];
    return [
      for (var i = 0; i < count.value; i++)
        if (takesSoftware || _isHardware(slots[i], arena)) slots[i],
    ];
  }

  bool _isHardware(int slot, Arena arena) {
    const hardware = 4; // CKF_HW_SLOT
    // C_GetSlotInfo, of a CK_SLOT_INFO
    return _flags(5, slot, 112, arena) & hardware != 0;
  }

  /// Both kinds of info have 96 bytes of text before the flags.
  int _flags(int function, int slot, int size, Arena arena) {
    final info = arena<Uint8>(size);
    _check(
      _at<UnsignedLong Function(UnsignedLong, _Bytes)>(function)
          .asFunction<int Function(int, _Bytes)>()(slot, info),
    );
    return (info + 96).cast<UnsignedLong>().value;
  }

  T _inSession<T>(int slot, Arena arena, T Function(int session) action) {
    final place = arena<UnsignedLong>();
    const readOnly = 4; // CKF_SERIAL_SESSION
    _check(
      _at<
            UnsignedLong Function(
              UnsignedLong,
              UnsignedLong,
              Pointer<Void>,
              Pointer<Void>,
              _Numbers,
            )
          >(12)
          .asFunction<
            int Function(int, int, Pointer<Void>, Pointer<Void>, _Numbers)
          >()(slot, readOnly, nullptr, nullptr, place),
    );
    final session = place.value;
    try {
      return action(session);
    } finally {
      // Closing the last one also logs out.
      _at<UnsignedLong Function(UnsignedLong)>(13)
          .asFunction<int Function(int)>()(session);
    }
  }

  /// Returns the PIN as the card takes it. Empty if the reader has keys of its own for it,
  /// or if the card has none.
  (_Bytes, int) _logIn(int slot, int session, String? pin, Arena arena) {
    // C_GetTokenInfo, of a CK_TOKEN_INFO
    final flags = _flags(6, slot, 208, arena);
    bool has(int flag) => flags & flag != 0;
    if (!has(0x4)) return (nullptr, 0); // CKF_LOGIN_REQUIRED
    if (has(0x40000)) {
      throw const CardException(CardProblem.pinBlocked); // CKF_USER_PIN_LOCKED
    }
    final triesLeft = has(0x20000) ? 1 : null; // CKF_USER_PIN_FINAL_TRY
    if (has(0x100)) {
      // CKF_PROTECTED_AUTHENTICATION_PATH
      _checkLogIn(slot, _enterPin(session, 1, (nullptr, 0)), arena);
      return (nullptr, 0);
    }
    if (pin == null) {
      throw CardException(CardProblem.pinNeeded, triesLeft: triesLeft);
    }
    final text = pin.toNativeUtf8(allocator: arena);
    final secret = (text.cast<Uint8>(), text.length);
    final answer = _enterPin(session, 1, secret); // CKU_USER
    try {
      _checkLogIn(slot, answer, arena);
    } on CardException {
      _forget(secret);
      rethrow;
    }
    return secret;
  }

  /// Freed memory keeps what was in it.
  static void _forget((_Bytes, int) secret) {
    final (start, length) = secret;
    if (length > 0) start.asTypedList(length).fillRange(0, length, 0);
  }

  /// C_Login
  int _enterPin(int session, int who, (_Bytes, int) pin) =>
      _at<
            UnsignedLong Function(
              UnsignedLong,
              UnsignedLong,
              _Bytes,
              UnsignedLong,
            )
          >(18)
          .asFunction<int Function(int, int, _Bytes, int)>()(
        session,
        who,
        pin.$1,
        pin.$2,
      );

  void _checkLogIn(int slot, int answer, Arena arena) {
    const alreadyIn = 0x100;
    if (answer == alreadyIn) return;
    if (linuxCardProblem(answer) == CardProblem.pinWrong) {
      final isLast = _flags(6, slot, 208, arena) & 0x20000 != 0;
      throw CardException(CardProblem.pinWrong, triesLeft: isLast ? 1 : null);
    }
    _check(answer);
  }

  List<int> _find(int session, int kind, Uint8List? id, Arena arena) {
    final wanted = arena<CardAttribute>(2);
    wanted[0]
      ..type = _class
      ..value = (arena<UnsignedLong>()..value = kind).cast()
      ..length = sizeOf<UnsignedLong>();
    if (id != null) {
      wanted[1]
        ..type = _id
        ..value = _copy(id, arena).cast()
        ..length = id.length;
    }
    _check(
      _at<
            UnsignedLong Function(
              UnsignedLong,
              Pointer<CardAttribute>,
              UnsignedLong,
            )
          >(26)
          .asFunction<int Function(int, Pointer<CardAttribute>, int)>()(
        session,
        wanted,
        id == null ? 1 : 2,
      ),
    );
    const most = 64;
    final found = arena<UnsignedLong>(most);
    final count = arena<UnsignedLong>()..value = 0;
    try {
      _check(
        _at<
              UnsignedLong Function(
                UnsignedLong,
                _Numbers,
                UnsignedLong,
                _Numbers,
              )
            >(27)
            .asFunction<int Function(int, _Numbers, int, _Numbers)>()(
          session,
          found,
          most,
          count,
        ),
      );
    } finally {
      _at<UnsignedLong Function(UnsignedLong)>(28)
          .asFunction<int Function(int)>()(session);
    }
    return [for (var i = 0; i < count.value; i++) found[i]];
  }

  /// Null if the card does not have it, or does not tell.
  Uint8List? _read(int session, int object, int type, Arena arena) {
    final read =
        _at<
              UnsignedLong Function(
                UnsignedLong,
                UnsignedLong,
                Pointer<CardAttribute>,
                UnsignedLong,
              )
            >(24)
            .asFunction<int Function(int, int, Pointer<CardAttribute>, int)>();
    final wanted = arena<CardAttribute>();
    wanted.ref
      ..type = type
      ..value = nullptr
      ..length = 0;
    if (read(session, object, wanted, 1) != 0) return null;
    final length = wanted.ref.length;
    if (length <= 0 || length > 64 * 1024) return null;
    final place = arena<Uint8>(length);
    wanted.ref.value = place.cast();
    if (read(session, object, wanted, 1) != 0) return null;
    return Uint8List.fromList(place.asTypedList(wanted.ref.length));
  }

  Uint8List _sign(
    int slot,
    int session,
    int key,
    Uint8List digest,
    (_Bytes, int) secret,
    Arena arena, {
    required bool isRsa,
  }) {
    final how = arena<CardMechanism>();
    how.ref
      ..type = isRsa
          ? 0x0d // CKM_RSA_PKCS_PSS
          : 0x1041 // CKM_ECDSA
      ..parameter = nullptr
      ..length = 0;
    if (isRsa) {
      final pss = arena<PssParameters>();
      pss.ref
        ..hash =
            0x250 // CKM_SHA256
        ..mask =
            2 // CKG_MGF1_SHA256
        ..saltLength = 32;
      how.ref
        ..parameter = pss.cast()
        ..length = sizeOf<PssParameters>();
    }
    _check(
      _at<
            UnsignedLong Function(
              UnsignedLong,
              Pointer<CardMechanism>,
              UnsignedLong,
            )
          >(42)
          .asFunction<int Function(int, Pointer<CardMechanism>, int)>()(
        session,
        how,
        key,
      ),
    );
    final asksEachTime = _read(session, key, _asksEachTime, arena);
    if (asksEachTime != null && asksEachTime.first != 0) {
      const forThisOne = 2; // CKU_CONTEXT_SPECIFIC
      _checkLogIn(slot, _enterPin(session, forThisOne, secret), arena);
    }
    const most = 512;
    final signature = arena<Uint8>(most);
    final length = arena<UnsignedLong>()..value = most;
    _check(
      _at<
            UnsignedLong Function(
              UnsignedLong,
              _Bytes,
              UnsignedLong,
              _Bytes,
              _Numbers,
            )
          >(43)
          .asFunction<int Function(int, _Bytes, int, _Bytes, _Numbers)>()(
        session,
        _copy(digest, arena),
        digest.length,
        signature,
        length,
      ),
    );
    return Uint8List.fromList(signature.asTypedList(length.value));
  }

  static _Bytes _copy(Uint8List bytes, Arena arena) {
    final place = arena<Uint8>(bytes.length);
    place.asTypedList(bytes.length).setAll(0, bytes);
    return place;
  }

  static void _check(int answer) {
    if (answer != 0) throw CardException(linuxCardProblem(answer));
  }
}

/// What an answer of PKCS #11 means here.
CardProblem linuxCardProblem(int answer) => switch (answer) {
  // CKR_PIN_INCORRECT, CKR_PIN_INVALID, CKR_PIN_LEN_RANGE
  0xa0 || 0xa1 || 0xa2 => CardProblem.pinWrong,
  0xa4 => CardProblem.pinBlocked, // CKR_PIN_LOCKED
  0x50 => CardProblem.cancelled, // CKR_FUNCTION_CANCELED
  // CKR_FUNCTION_NOT_SUPPORTED, CKR_KEY_TYPE_INCONSISTENT, CKR_MECHANISM_INVALID,
  // CKR_MECHANISM_PARAM_INVALID, CKR_TOKEN_NOT_RECOGNIZED
  0x54 || 0x63 || 0x70 || 0x71 || 0xe1 => CardProblem.unfit,
  _ => CardProblem.failed,
};
