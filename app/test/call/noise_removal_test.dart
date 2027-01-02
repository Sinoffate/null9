import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/microphone_use.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:voice_cleaner/voice_cleaner.dart';

class _FakeCleaner implements VoiceCleaner {
  @override
  bool isSupported = true;

  @override
  CleanerStatus status = CleanerStatus.off;

  @override
  void start() => status = CleanerStatus.starting;

  @override
  void stop() => status = CleanerStatus.off;

  @override
  Duration get slowest => Duration.zero;
}

void main() {
  late _FakeCleaner cleaner;
  late NoiseRemoval removal;
  setUp(() => removal = NoiseRemoval(cleaner = _FakeCleaner()));

  test('uses the strong one alone unless someone chose otherwise', () {
    removal.start();
    expect(cleaner.status, CleanerStatus.starting);
    expect(removal.isBuiltIn, isFalse);
    cleaner.status = CleanerStatus.cleaning;
    expect(removal.isBuiltIn, isFalse);
  });

  test('uses the built-in one where the strong one does not run', () {
    cleaner.isSupported = false;
    removal.start();
    expect(cleaner.status, CleanerStatus.off);
    expect(removal.isBuiltIn, isTrue);
  });

  for (final problem in [CleanerStatus.tooSlow, CleanerStatus.failed]) {
    test('goes over to the built-in one when the strong one is $problem', () {
      removal.start();
      cleaner.status = problem;
      expect(removal.isBuiltIn, isTrue);
    });
  }

  test('changes during a call', () {
    removal
      ..start()
      ..choice = NoiseSuppression.builtIn
      ..start();
    expect(cleaner.status, CleanerStatus.off);
    expect(removal.isBuiltIn, isTrue);

    removal
      ..choice = NoiseSuppression.off
      ..start();
    expect(cleaner.status, CleanerStatus.off);
    expect(removal.isBuiltIn, isFalse);

    removal
      ..choice = NoiseSuppression.strong
      ..start();
    expect(cleaner.status, CleanerStatus.starting);
    expect(removal.isBuiltIn, isFalse);
  });

  test('takes nothing out of music, whatever the person chose', () {
    for (final choice in NoiseSuppression.values) {
      removal
        ..choice = choice
        ..isForMusic = true
        ..start();
      expect(cleaner.status, CleanerStatus.off);
      expect(removal.isBuiltIn, isFalse);
    }
    removal
      ..isForMusic = false
      ..start();
    expect(cleaner.status, CleanerStatus.starting);
  });

  test('takes out less for a soft voice, and keeps the choice', () {
    removal.isForSoftVoice = true;
    for (final (choice, isBuiltIn) in [
      (NoiseSuppression.strong, true),
      (NoiseSuppression.builtIn, true),
      (NoiseSuppression.off, false),
    ]) {
      removal
        ..choice = choice
        ..start();
      expect(cleaner.status, CleanerStatus.off);
      expect(removal.isBuiltIn, isBuiltIn, reason: '$choice');
    }
    removal
      ..isForMusic = true
      ..choice = NoiseSuppression.strong;
    expect(removal.isBuiltIn, isFalse);
    removal
      ..isForMusic = false
      ..isForSoftVoice = false
      ..start();
    expect(cleaner.status, CleanerStatus.starting);
  });

  // It always starts awake, also when it starts again during a call.
  test('goes on resting when it starts again', () {
    final rested = <bool>[];
    final use = MicrophoneUse((rests) {
      expect(cleaner.status, CleanerStatus.starting);
      rested.add(rests);
    });
    removal = NoiseRemoval(cleaner, use: use)..start();
    expect(rested, [true]);
    use.add('call');
    removal.start();
    expect(rested, [true, false, false]);
  });

  test('stops with the call', () {
    removal
      ..start()
      ..stop();
    expect(cleaner.status, CleanerStatus.off);
  });
}
