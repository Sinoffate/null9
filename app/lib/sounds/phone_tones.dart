import 'dart:typed_data';

import 'package:flutter/services.dart';

const _channel = MethodChannel('null9/tones');

/// Plays one channel of 16-bit samples at `toneRate` on a phone, wherever the call is
/// heard. Ends when the sound does, or when another one begins. False if there was no sound.
Future<bool> playOnPhone(Int16List samples) => _call('play', _bytes(samples));

/// The same, for a sound that nothing may cut short or replace.
Future<bool> playToEndOnPhone(Int16List samples) =>
    _call('playToEnd', _bytes(samples));

/// Ends the sound that is playing, if any and if it can be ended.
Future<void> stopOnPhone() => _call('stop');

Uint8List _bytes(Int16List samples) =>
    samples.buffer.asUint8List(samples.offsetInBytes, samples.lengthInBytes);

Future<bool> _call(String method, [Object? arguments]) async {
  try {
    await _channel.invokeMethod<void>(method, arguments);
    return true;
  } on PlatformException {
    // A missing sound must not break a call.
    return false;
  } on MissingPluginException {
    return false;
  }
}
