import 'dart:async';

import 'package:null9/call/call_service.dart';
import 'package:null9/call/microphone_test.dart';
import 'package:null9/call/noise_removal.dart';

class FakeTest implements MicrophoneTest {
  var isRunning = false;
  var fails = false;
  AudioDevice? microphone;
  NoiseSuppression? noise;

  /// Holds back stopping until it completes.
  Completer<void>? holdStop;

  @override
  Future<void> start({
    AudioDevice? microphone,
    AudioDevice? speaker,
    NoiseSuppression noise = NoiseSuppression.strong,
  }) async {
    if (fails) throw const CallException('Could not test the microphone.');
    this.microphone = microphone;
    this.noise = noise;
    isRunning = true;
  }

  @override
  Future<void> stop() async {
    isRunning = false;
    await holdStop?.future;
  }

  @override
  Future<double> level() async => isRunning ? 0.4 : 0;
}
