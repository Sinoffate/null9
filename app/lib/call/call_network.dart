import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _system = MethodChannel('null9/call_network');
String? _kind;
int? receiving;
int? unwritable;

/// Has all open connections send over this kind of network, if they can.
Future<Object?> preferNetwork(String? kind) {
  _kind = kind;
  return preferAgain();
}

/// The kit's new settings for a connection take the preference away.
Future<Object?> preferAgain() async {
  if (defaultTargetPlatform != TargetPlatform.android || _kind == null) {
    return null;
  }
  return _system.invokeMethod('prefer', {
    'kind': _kind,
    'receiving': receiving,
    'unwritable': unwritable,
  });
}
