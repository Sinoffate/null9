import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Android's side of `null9/home_link`. It makes real connections, and passes on what goes
/// through them as `HomeLinkChannel.kt` does.
class FakeWifi {
  FakeWifi() {
    _messenger.setMockMethodCallHandler(_channel, _onCall);
    addTearDown(() {
      _messenger.setMockMethodCallHandler(_channel, null);
      for (final one in _made) {
        one.destroy();
      }
    });
  }

  static const _channel = MethodChannel('null9/home_link');
  static TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  bool isThere = true;

  /// What the app asked for, without the places of its sockets.
  final List<String> log = [];

  /// Where the app waited for a connection.
  final List<String> doors = [];
  final List<Socket> _made = [];

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method != 'connect') {
      log.add(call.method);
      return null;
    }
    final order = (call.arguments as Map).cast<String, Object?>();
    final address = InternetAddress.fromRawAddress(
      order['address']! as Uint8List,
    );
    log.add('connect ${address.address}');
    doors.add(order['door']! as String);
    if (!isThere) throw PlatformException(code: 'network');
    final Socket made;
    try {
      made = await Socket.connect(address, order['port']! as int);
    } on SocketException {
      throw PlatformException(code: 'network');
    }
    final door = await Socket.connect(
      InternetAddress(doors.last, type: InternetAddressType.unix),
      0,
    );
    _made.addAll([made, door]);
    made.cast<List<int>>().pipe(door).ignore();
    door.cast<List<int>>().pipe(made).ignore();
    return null;
  }
}
