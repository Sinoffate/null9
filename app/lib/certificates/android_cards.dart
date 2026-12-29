import 'package:flutter/services.dart';

import 'card_order.dart';
import 'card_reader.dart';
import 'certificate.dart';

/// The smart card part of a YubiKey on Android, plugged in or held against the phone.
/// `SmartCardChannel.kt` does the work, with Yubico's kit.
class AndroidCards implements CardReader {
  static const _channel = MethodChannel('null9/smart_cards');

  @override
  bool get hasOwnWindow => false;

  @override
  bool get canTap => true;

  @override
  Future<CardAnswer> ask(
    CardOrder order, {
    String? pin,
    Uint8List? chosen,
  }) async {
    if (pin == null) throw const CardException(CardProblem.pinNeeded);
    CardException? refused;
    try {
      // The key may be held against the phone only once, so the channel asks what to sign
      // while it is there.
      _channel.setMethodCallHandler((call) async {
        final found = <CardCertificate, int>{};
        for (final (i, der) in (call.arguments as List).indexed) {
          try {
            found[CardCertificate.read(der as Uint8List)] = i;
          } on FormatException {
            // Something else can be in its place.
          }
        }
        try {
          final one = order.choose([...found.keys], chosen);
          return {
            'index': found[one],
            'message': order.message(one.publicKey),
            'kind': one.kind!.name,
          };
        } on CardException catch (error) {
          refused = error;
          return null;
        }
      });
      final answer = (await _channel.invokeMapMethod<String, Uint8List>(
        'sign',
        {'pin': pin},
      ))!;
      final certificate = CardCertificate.read(answer['certificate']!);
      final signature = answer['signature']!;
      return CardAnswer(
        certificate.publicKey,
        certificate.kind == CardKeyKind.rsa
            ? signature
            : certificate.kind!.fixed(signature),
      );
    } on PlatformException catch (error) {
      if (refused case final refused?) throw refused;
      throw CardException(
        CardProblem.values.asNameMap()[error.code] ?? CardProblem.failed,
        triesLeft: error.details as int?,
      );
    } on FormatException {
      throw const CardException(CardProblem.failed);
    } finally {
      _channel.setMethodCallHandler(null);
    }
  }

  @override
  void cancel() => _channel.invokeMethod<void>('cancel');
}
