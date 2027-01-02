import 'package:voice_cleaner/voice_cleaner.dart';

class FakeVoiceLift implements VoiceLift {
  @override
  bool isSupported = true;

  /// Whether it can start.
  bool works = true;
  bool isRunning = false;
  bool hasFailed = false;
  int starts = 0;

  @override
  bool start() {
    if (!works) return false;
    starts++;
    return isRunning = true;
  }

  @override
  void stop() => isRunning = hasFailed = false;

  @override
  NightStatus get status => switch (isRunning) {
    _ when hasFailed => NightStatus.failed,
    true => NightStatus.on,
    false => NightStatus.off,
  };

  @override
  bool isRoomLoud = false;
}
