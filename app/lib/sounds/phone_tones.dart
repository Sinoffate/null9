import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Plays one channel of 16-bit samples at `toneRate` on a phone, wherever the call is heard. Ends when the sound does.
Future<void> playOnPhone(Int16List samples) async {
  try {
    await const MethodChannel('null9/tones').invokeMethod<void>(
      'play',
      samples.buffer.asUint8List(samples.offsetInBytes, samples.lengthInBytes),
    );
  } on PlatformException {
    // A missing sound must not break a call.
  }
}
