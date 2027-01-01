import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:null9/call/microphone_trouble.dart';
import 'package:voice_cleaner/voice_cleaner.dart' show Heard;

void main() {
  late TroubleWatch watch;
  late bool? isWanted;
  Heard? heard;
  var energy = 0.0;
  var seconds = 0.0;
  var closings = 0;
  setUp(() {
    closings = 0;
    isWanted = null;
    heard = (loud: 0, flat: 0, voiced: 0);
    energy = seconds = 0;
    watch = TroubleWatch(wants: (wants) => isWanted = wants, heard: () => heard)
      ..start();
  });

  /// One look, 150 ms after the last. The numbers go on also while it is closed.
  void look({
    required double level,
    bool isOpen = true,
    bool isVoice = true,
    bool isFlat = false,
  }) {
    energy += level * level * 0.15;
    seconds += 0.15;
    if (heard case final Heard before when isOpen) {
      heard = (
        loud: before.loud + (level > 0.05 ? 7 : 0),
        flat: before.flat + (isFlat ? 3 : 0),
        voiced: before.voiced + (isVoice ? 5 : 0),
      );
    }
    watch.look([
      StatsReport('s', 'media-source', 0, {
        'kind': 'audio',
        'trackIdentifier': 'mine',
        'totalAudioEnergy': energy,
        'totalSamplesDuration': seconds,
      }),
    ], open: isOpen ? (track: 'mine', closings: closings) : null);
  }

  /// Someone who talks, with a short pause after each second.
  void talk(
    double level, {
    double seconds = 60,
    bool isOpen = true,
    bool isVoice = true,
    bool isFlat = false,
  }) {
    for (var i = 0; i < seconds / 0.15; i++) {
      look(
        level: i % 8 == 7 ? 0.0005 : level,
        isOpen: isOpen,
        isVoice: isVoice,
        isFlat: isFlat,
      );
    }
  }

  test('a normal voice is no trouble', () {
    talk(0.3, seconds: 3600);
    expect(watch.found, isNull);
  });

  test('says that someone is too quiet', () {
    talk(0.03, seconds: 15);
    expect(watch.found, isNull, reason: 'they have hardly said anything');
    talk(0.03, seconds: 15);
    expect(watch.found, MicrophoneTrouble.tooQuiet);
  });

  test('nothing counts when it was closed for less than a look', () {
    for (var i = 0; i < 1000; i++) {
      closings++;
      look(level: i % 8 == 7 ? 0.0005 : 0.03, isFlat: true);
    }
    expect(watch.found, isNull);
  });

  test('a few quiet words of someone with a normal voice are no trouble', () {
    talk(0.3, seconds: 20);
    talk(0.03, seconds: 25);
    expect(watch.found, isNull);
  });

  test('typing and breathing are no quiet voice', () {
    talk(0.03, isVoice: false, seconds: 600);
    expect(watch.found, isNull);
  });

  test('a fan is no quiet voice', () {
    for (var i = 0; i < 1000; i++) {
      look(level: 0.03);
    }
    expect(watch.found, isNull);
  });

  test('judges by the level alone where nothing listens closer', () {
    heard = null;
    talk(0.03);
    expect(watch.found, MicrophoneTrouble.tooQuiet);
  });

  test('says that a voice is distorted', () {
    talk(0.8, isFlat: true, seconds: 8);
    expect(watch.found, isNull);
    talk(0.8, isFlat: true, seconds: 12);
    expect(watch.found, MicrophoneTrouble.distorted);
  });

  test('one shout is no distorted voice', () {
    talk(0.3, seconds: 60);
    talk(0.9, isFlat: true, seconds: 2);
    talk(0.3, seconds: 60);
    expect(watch.found, isNull);
  });

  test('notices trouble that begins late in a call', () {
    talk(0.3, seconds: 3600);
    talk(0.8, isFlat: true, seconds: 60);
    expect(watch.found, MicrophoneTrouble.distorted);
  });

  test(
    'counts nothing of a closed microphone, or of the look that opens it',
    () {
      talk(0.03, isOpen: false, seconds: 600);
      expect(watch.found, isNull);
      for (var word = 0; word < 500; word++) {
        look(level: 0.03, isOpen: false);
        look(level: 0.03);
      }
      expect(watch.found, isNull);
    },
  );

  test('says it once in a call', () {
    talk(0.03);
    expect(watch.found, MicrophoneTrouble.tooQuiet);
    watch.close();
    expect(watch.found, isNull);
    talk(0.03);
    talk(0.9, isFlat: true);
    expect(watch.found, isNull);
    watch.start();
    talk(0.03);
    expect(watch.found, MicrophoneTrouble.tooQuiet);
  });

  test('stays until it is closed', () {
    talk(0.03);
    talk(0.3);
    expect(watch.found, MicrophoneTrouble.tooQuiet);
  });

  test('listens only while there is something to notice', () {
    expect(isWanted, isTrue);
    talk(0.03);
    expect(isWanted, isFalse, reason: 'it was said');
    watch.start();
    expect(isWanted, isTrue);
    watch.isForMusic = true;
    expect(isWanted, isFalse);
    watch.isForMusic = false;
    expect(isWanted, isTrue);
    watch.isOn = false;
    expect(isWanted, isFalse);
    watch.isOn = true;
    expect(isWanted, isTrue);
    watch.stop();
    expect(isWanted, isFalse, reason: 'the call is over');
  });

  test('switched off, it finds nothing and takes back what it said', () {
    watch.isOn = false;
    talk(0.03);
    expect(watch.found, isNull);
    watch.isOn = true;
    talk(0.03);
    expect(watch.found, MicrophoneTrouble.tooQuiet);
    watch.isOn = false;
    expect(watch.found, isNull);
  });

  test('starts over with another microphone', () {
    talk(0.03, seconds: 15);
    watch.startOver();
    talk(0.03, seconds: 15);
    expect(watch.found, isNull);
  });

  test('takes numbers that make no sense for nothing', () {
    for (final (energy, seconds) in [
      (9, 9),
      (1, 1),
      (double.nan, 2),
      (null, null),
    ]) {
      watch.look(
        [
          StatsReport('s', 'media-source', 0, {
            'kind': 'audio',
            'trackIdentifier': 'mine',
            'totalAudioEnergy': ?energy,
            'totalSamplesDuration': ?seconds,
          }),
        ],
        open: (track: 'mine', closings: closings),
      );
    }
    expect(watch.found, isNull);
  });

  test('knows one sentence from a microphone that is set too loud', () {
    const before = (loud: 1000, flat: 900, voiced: 1000);
    bool isDistorted(int loud, int flat) => isSentenceDistorted(before, (
      loud: 1000 + loud,
      flat: 900 + flat,
      voiced: 1000,
    ));
    expect(isDistorted(100, 4), isTrue);
    // The most that a normal sentence had.
    expect(isDistorted(100, 3), isFalse);
    expect(isDistorted(0, 0), isFalse);
    // Too little to say anything.
    expect(isDistorted(49, 49), isFalse);
    expect(isDistorted(50, 2), isTrue);
  });

  test('knows a sentence also when nothing was heard before', () {
    const after = (loud: 100, flat: 50, voiced: 100);
    expect(isSentenceDistorted(null, after), isTrue);
    // A phone can't listen closer.
    expect(isSentenceDistorted(null, null), isFalse);
  });
}
