import 'dart:typed_data';

import 'package:flutter/services.dart';

const _channel = MethodChannel('null9/tones');

/// Plays one channel of 16-bit samples at `toneRate` on a phone, wherever the call is
/// heard. Ends when the sound does, or when another one begins.
Future<void> playOnPhone(Int16List samples) => _call(
  'play',
  samples.buffer.asUint8List(samples.offsetInBytes, samples.lengthInBytes),
);

/// Ends the sound that is playing, if any.
Future<void> stopOnPhone() => _call('stop');

Future<void> _call(String method, [Object? arguments]) async {
  try {
    await _channel.invokeMethod<void>(method, arguments);
  } on PlatformException {
    // A missing sound must not break a call.
  }
}
