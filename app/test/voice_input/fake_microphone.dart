import 'package:null9/call/call_service.dart';
import 'package:null9/call/microphone_test.dart';

class FakeTest implements MicrophoneTest {
  var isRunning = false;
  var fails = false;
  AudioDevice? microphone;

  @override
  Future<void> start({AudioDevice? microphone, AudioDevice? speaker}) async {
    if (fails) throw const CallException('Could not test the microphone.');
    this.microphone = microphone;
    isRunning = true;
  }

  @override
  Future<void> stop() async => isRunning = false;

  @override
  Future<double> level() async => isRunning ? 0.4 : 0;
}
