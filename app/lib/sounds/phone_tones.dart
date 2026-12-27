import 'package:flutter/services.dart';

import 'tones.dart';

/// Plays a sound on a phone, wherever the call is heard. Ends when the sound does.
Future<void> playOnPhone(Tone tone) async {
  final samples = tone.samples;
  try {
    await const MethodChannel('null9/tones').invokeMethod<void>(
      'play',
      samples.buffer.asUint8List(samples.offsetInBytes, samples.lengthInBytes),
    );
  } on PlatformException {
    // A missing sound must not break a call.
  }
}
