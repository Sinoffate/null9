import 'package:flutter/services.dart';

import 'key_order.dart';
import 'key_reader.dart';

/// Security keys on Android, plugged in or held against the phone. `SecurityKeyChannel.kt`
/// does the work, with Yubico's kit. Android's own way would make Google fetch a file from
/// the server of each host.
class AndroidKeys implements KeyReader {
  static const _channel = MethodChannel('null9/security_keys');

  @override
  bool get hasOwnWindow => false;

  @override
  bool get canTap => true;

  @override
  Future<KeyAnswer> ask(KeyOrder order, {String? pin}) async {
    try {
      final answer = (await _channel.invokeMapMethod<String, Uint8List>(
        order.isNew ? 'add' : 'sign',
        {
          'rpId': order.rpId,
          'clientData': order.clientData,
          'credentials': order.credentials,
          'algorithms': order.algorithms,
          'userId': order.userId,
          'userName': order.userName,
          'displayName': order.displayName,
          'pin': pin,
        },
      ))!;
      return order.isNew
          ? KeyAnswer.added(
              id: answer['id']!,
              attestation: answer['attestation']!,
            )
          : KeyAnswer.signed(
              id: answer['id']!,
              authenticatorData: answer['data']!,
              signature: answer['signature']!,
              user: answer['user'],
            );
    } on PlatformException catch (error) {
      throw KeyException(
        KeyProblem.values.asNameMap()[error.code] ?? KeyProblem.failed,
        triesLeft: error.details as int?,
      );
    }
  }

  @override
  void cancel() => _channel.invokeMethod<void>('cancel');
}
