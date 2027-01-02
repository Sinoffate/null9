import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../api/server_address.dart';
import '../security_keys/key_order.dart' show bytesFrom, textFrom;
import '../two_factor/models.dart';
import 'certificate.dart';

/// What a signature is for. The number is part of what the card signs, and
/// `docs/server-api.md` lists them all.
enum CardPurpose {
  signIn(1),
  change(2),
  add(3),
  updateServer(4),
  startOver(5),

  /// A spare server takes over. The app has nothing for it yet.
  takeOver(6),
  deleteAccount(7),
  tie(8),
  giveServer(9),
  deleteServer(10);

  const CardPurpose(this.number);

  final int number;
}

/// What a smart card is asked to sign, for one server only.
///
/// The card signs whatever it gets, so the message says which server it is for. As with a
/// security key, that name always comes from the address that the app is connected to, and
/// never from what the server says. `docs/server-api.md` has the layout. Changing it needs
/// a security engineer's review.
class CardOrder {
  CardOrder._(this.purpose, this.known, this.start, this.end);

  /// Throws a [FormatException] with a message for the person if no card may answer it.
  factory CardOrder(
    ServerAddress server,
    CardChallenge challenge,
    CardPurpose purpose,
  ) {
    final host = server.cardName;
    if (host == null) {
      throw const FormatException(
        'Smart cards work only with a server that has a name and a protected '
        'address, such as voice.example.org.',
      );
    }
    if (challenge.host != host) {
      throw FormatException(
        'This server asked for a signature for another address. Your card was '
        'not used. Check that $server is the address that you were given.',
      );
    }
    final account = _accountId(challenge.accountId);
    final Uint8List random;
    try {
      random = bytesFrom(challenge.challenge);
    } on FormatException {
      throw const FormatException(_notUnderstood);
    }
    if (account == null || random.length != 32) {
      throw const FormatException(_notUnderstood);
    }
    final name = ascii.encode(host);
    final start = BytesBuilder()
      ..add(ascii.encode('Null9 certificate check v1'))
      ..addByte(0)
      ..addByte(purpose.number)
      ..addByte(name.length >> 8)
      ..addByte(name.length & 0xff)
      ..add(name)
      ..add(account);
    return CardOrder._(purpose, challenge.keys, start.takeBytes(), random);
  }

  static const _notUnderstood =
      'The server asked for the smart card in a way that Null9 does not know. '
      'Update Null9.';

  static Uint8List? _accountId(String id) {
    final digits = id.replaceAll('-', '');
    if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(digits)) return null;
    return Uint8List.fromList([
      for (var i = 0; i < 32; i += 2)
        int.parse(digits.substring(i, i + 2), radix: 16),
    ]);
  }

  final CardPurpose purpose;

  /// The hashes of the public keys that the account has already, with their ids there.
  final Map<String, String> known;

  /// What comes before and after the hash of the public key.
  final Uint8List start;
  final Uint8List end;

  bool get isNew => purpose == CardPurpose.add;

  Uint8List message(Uint8List publicKey) =>
      (BytesBuilder()
            ..add(start)
            ..add(sha256.convert(publicKey).bytes)
            ..add(end))
          .takeBytes();

  /// The hash of the message that goes with [certificate].
  Uint8List digest(CardCertificate certificate) {
    final message = this.message(certificate.publicKey);
    final hash = certificate.kind == CardKeyKind.p384 ? sha384 : sha256;
    return Uint8List.fromList(hash.convert(message).bytes);
  }

  String? idOf(Uint8List publicKey) =>
      known[textFrom(Uint8List.fromList(sha256.convert(publicKey).bytes))];

  /// The one of [found] to sign with. Throws a [CardException] if there is none, or if the
  /// person has to choose. [chosen] is the public key that they chose before.
  CardCertificate choose(List<CardCertificate> found, Uint8List? chosen) {
    bool isKnown(CardCertificate one) => idOf(one.publicKey) != null;
    if (!isNew) {
      return found.where(isKnown).firstOrNull ??
          (throw const CardException(CardProblem.unknownCard));
    }
    if (found.isEmpty) throw const CardException(CardProblem.nothingOnIt);
    final usable = [...found.where((one) => one.kind != null)];
    if (usable.isEmpty) throw const CardException(CardProblem.unfit);
    final fresh = [...usable.where((one) => !isKnown(one))];
    if (fresh.isEmpty) throw const CardException(CardProblem.alreadyAdded);
    if (chosen != null) {
      final hash = sha256.convert(chosen);
      return fresh
              .where((one) => sha256.convert(one.publicKey) == hash)
              .firstOrNull ??
          (throw const CardException(CardProblem.unknownCard));
    }
    if (fresh.length > 1) {
      throw CardException(CardProblem.choose, choices: fresh);
    }
    return fresh.single;
  }
}

class CardAnswer {
  const CardAnswer(this.publicKey, this.signature);

  final Uint8List publicKey;
  final Uint8List signature;
}

enum CardProblem {
  cancelled,

  /// Nobody put a card in, in time.
  noCard,

  /// It holds no certificate.
  nothingOnIt,

  /// None of its certificates belongs to the account.
  unknownCard,

  /// The account has it already.
  alreadyAdded,

  /// The card has several, and the person has to choose.
  choose,

  /// It has a PIN, which has to come along.
  pinNeeded,
  pinWrong,

  /// Too many wrong PINs.
  pinBlocked,

  /// The card can't do what is needed.
  unfit,

  /// Anything else, such as a card that was taken out halfway.
  failed,
}

class CardException implements Exception {
  const CardException(this.problem, {this.triesLeft, this.choices = const []});

  final CardProblem problem;

  /// How many wrong PINs the card still takes, if it said so.
  final int? triesLeft;
  final List<CardCertificate> choices;

  /// For the person.
  String get message => switch (problem) {
    CardProblem.cancelled => 'Cancelled.',
    CardProblem.noCard => 'No card was found.',
    CardProblem.nothingOnIt => 'There is no certificate on this card.',
    CardProblem.unknownCard =>
      'No certificate on this card belongs to this account.',
    CardProblem.alreadyAdded => 'You have added this card already.',
    CardProblem.choose => 'This card has several certificates.',
    CardProblem.pinNeeded => 'This card has a PIN.$_left',
    CardProblem.pinWrong => 'That PIN is not right.$_left',
    CardProblem.pinBlocked =>
      'The card is locked, because of too many wrong PINs. Whoever gave you the '
          'card can unlock it, or you can with its PUK and the maker\'s app.',
    CardProblem.unfit =>
      'The certificate on this card is of a kind that does not work here. ECDSA '
          'with P-256 or P-384 works. RSA needs at least 2048 bits, and a card '
          'that can sign with PSS.',
    CardProblem.failed =>
      'The card did not answer. Leave it in until you are done, and try again.',
  };

  String get _left => switch (triesLeft) {
    1 => ' After 1 more wrong one, the card locks.',
    final left? => ' After $left more wrong ones, the card locks.',
    null => '',
  };

  @override
  String toString() => 'CardException(${problem.name})';
}
