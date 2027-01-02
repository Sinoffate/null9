import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:null9/call/even_voices.dart';
import 'package:null9/call/placed_tracks.dart';

/// Someone who talks into a call, with the numbers that the media library has for them.
class _Voice {
  _Voice(this.name, this.level);

  final String name;

  /// How loud they are before any volume, where 1 is as loud as sound gets.
  double level;
  double chosen = 1;

  /// How much louder their place makes them, and how much louder the app takes them for.
  double atEar = 1;
  double counted = 1;
  bool isTalking = true;
  double energy = 0;
  double seconds = 0;
}

double _decibels(double ratio) => 20 * log(ratio) / ln10;

void main() {
  late EvenVoices even;
  setUp(() => even = EvenVoices()..isOn = true);

  void look(List<_Voice> voices) {
    for (final voice in voices) {
      final played = voice.chosen * even.of(voice.name);
      final level = voice.isTalking ? voice.level : 0.001;
      voice.seconds += 0.15;
      voice.energy += pow(level * played * voice.atEar, 2) * 0.15;
    }
    even.look(
      [
        for (final voice in voices)
          StatsReport('i', 'inbound-rtp', 0, {
            'kind': 'audio',
            'trackIdentifier': 'track of ${voice.name}',
            'totalAudioEnergy': voice.energy,
            'totalSamplesDuration': voice.seconds,
          }),
      ],
      {
        for (final voice in voices)
          'track of ${voice.name}': (
            person: voice.name,
            volume: voice.chosen * even.of(voice.name) * voice.counted,
            isTalking: voice.isTalking,
          ),
      },
    );
  }

  void talk(List<_Voice> voices, {double seconds = 10}) {
    for (var time = 0.0; time < seconds; time += 0.15) {
      look(voices);
    }
  }

  /// How far apart the loudest and the quietest are, in decibels.
  double apart(List<_Voice> voices) {
    final levels = [
      for (final voice in voices) voice.level * even.of(voice.name),
    ];
    return _decibels(levels.reduce(max) / levels.reduce(min));
  }

  final quarter = pow(10, -12 / 20).toDouble();

  test('brings two voices that are 12 dB apart together in 10 seconds', () {
    for (final loud in [0.9, 0.4, 0.12]) {
      even.reset();
      final voices = [_Voice('ann', loud), _Voice('ben', loud * quarter)];
      expect(apart(voices), closeTo(12, 0.1));
      talk(voices);
      expect(apart(voices), lessThan(3));
    }
  });

  test('never makes anyone more than twice as loud', () {
    final voices = [_Voice('ann', 0.9), _Voice('ben', 0.03)];
    talk(voices, seconds: 60);
    expect(even.of('ben'), closeTo(2, 0.01));
    expect(even.of('ben'), lessThanOrEqualTo(2));
    expect(even.of('ann'), closeTo(0.5, 0.01));
    expect(even.of('ann'), greaterThanOrEqualTo(0.5));
  });

  test('leaves people alone who are as loud as each other', () {
    final voices = [_Voice('ann', 0.4), _Voice('ben', 0.38)];
    talk(voices);
    expect(even.of('ann'), closeTo(1, 0.05));
    expect(even.of('ben'), closeTo(1, 0.08));
  });

  test('does nothing for one person alone', () {
    talk([_Voice('ann', 0.05)]);
    expect(even.of('ann'), 1);
  });

  test('one very quiet person hardly makes the others quieter', () {
    final voices = [
      for (final name in ['ann', 'ben', 'cem', 'dee']) _Voice(name, 0.4),
      _Voice('eve', 0.025),
    ];
    talk(voices, seconds: 60);
    expect(even.of('eve'), closeTo(2, 0.01));
    expect(_decibels(even.of('ann')), inInclusiveRange(-3.1, 0));
  });

  test('changes slowly', () {
    final voices = [_Voice('ann', 0.8), _Voice('ben', 0.1)];
    var before = 1.0;
    for (var looks = 0; looks < 70; looks++) {
      look(voices);
      final now = even.of('ben');
      expect(_decibels(now / before).abs(), lessThan(0.4));
      before = now;
    }
  });

  test('changes nobody who is not talking', () {
    final ann = _Voice('ann', 0.8);
    final ben = _Voice('ben', 0.1);
    talk([ann, ben], seconds: 3);
    ben.isTalking = false;
    final before = even.of('ben');
    talk([ann, ben], seconds: 5);
    expect(even.of('ben'), before);
    expect(even.of('ann'), lessThan(1));
  });

  test('the volume that someone chose still counts', () {
    final voices = [
      _Voice('ann', 0.4)..chosen = 0.5,
      _Voice('ben', 0.4 * quarter)..chosen = 1.5,
    ];
    talk(voices, seconds: 20);
    // It evens out what came before that volume.
    expect(apart(voices), lessThan(1.5));
  });

  test('someone heard from the side is not taken for louder or quieter', () {
    final tracks = PlacedTracks(
      tell: (_, _) async => 2,
      channels: () async => 2,
    )..place({'side': 85, 'middle': 0});
    // What recorded speech measured through placed_voice.h: how much louder the near ear hears
    // someone who talks from there.
    final side = _Voice('side', 0.1)
      ..atEar = 1.38
      ..counted = tracks.louder('side');
    talk([side, _Voice('ann', 0.1)]);
    expect(_decibels(even.of('side')).abs(), lessThan(0.5));
    expect(_decibels(even.of('ann')).abs(), lessThan(0.5));
  });

  test('someone who is turned off counts for nothing', () {
    final voices = [_Voice('ann', 0.4), _Voice('ben', 0.1)..chosen = 0];
    talk(voices);
    expect((even.of('ann'), even.of('ben')), (1, 1));
  });

  test('moving a volume does not look like a louder voice', () {
    final ann = _Voice('ann', 0.4);
    final ben = _Voice('ben', 0.4);
    talk([ann, ben], seconds: 5);
    ann.chosen = 0.1;
    // The library measured some of the next look at the old volume.
    ann.energy += 0.4 * 0.4 * 0.1;
    look([ann, ben]);
    talk([ann, ben], seconds: 1);
    expect(apart([ann, ben]), lessThan(1));
  });

  test(
    'stops counting someone who left, and knows them when they are back',
    () {
      final ann = _Voice('ann', 0.4);
      final ben = _Voice('ben', 0.4 * quarter);
      talk([ann, ben]);
      expect(even.of('ann'), lessThan(0.6));
      final known = even.of('ben');
      talk([ann], seconds: 20);
      expect(even.of('ann'), closeTo(1, 0.01));
      expect(even.of('ben'), known);
    },
  );

  test('switched off, everyone is as before at once', () {
    final voices = [_Voice('ann', 0.8), _Voice('ben', 0.1)];
    talk(voices);
    even.isOn = false;
    expect((even.of('ann'), even.of('ben')), (1, 1));
    talk(voices);
    expect(even.of('ann'), 1);
    // Switched on again, it goes on from what it knows by then, not from long ago.
    even.isOn = true;
    expect((even.of('ann'), even.of('ben')), (1, 1));
  });

  test('takes numbers that make no sense for nothing', () {
    final voices = {
      'track of ann': (person: 'ann', volume: 1.0, isTalking: true),
      'track of ben': (person: 'ben', volume: 1.0, isTalking: true),
    };
    StatsReport report(String name, num? energy, num? seconds) =>
        StatsReport('i', 'inbound-rtp', 0, {
          'kind': 'audio',
          'trackIdentifier': 'track of $name',
          'totalAudioEnergy': ?energy,
          'totalSamplesDuration': ?seconds,
        });
    for (final (energy, seconds) in [
      (5, 10),
      (1, 2), // The connection was rebuilt.
      (null, null),
      (double.nan, 3),
      (2, 2),
      (2, 2),
    ]) {
      even.look([
        report('ann', energy, seconds),
        report('ben', energy, seconds),
      ], voices);
    }
    expect((even.of('ann'), even.of('ben')), (1, 1));
  });
}
