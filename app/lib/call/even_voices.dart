import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;

/// A voice that is played now. The volume is everything that it is multiplied by, with
/// what [EvenVoices.of] said.
typedef PlayedVoice = ({String person, double volume, bool isTalking});

/// Brings loud and quiet people closer to the same volume, on this device only.
///
/// This only counts. Whoever uses it sets the volumes. It compares people with each other, so
/// it does nothing for one person alone.
class EvenVoices {
  /// Twice as loud, which is also the most that the slider of a person allows.
  static const _most = 6.0;
  static const _least = -6.0;

  /// How much quieter than the usual volume everyone may get for the sake of someone quiet.
  static const _forTheQuiet = 3.0;

  /// Decibels for each second that the person talks. Slow enough not to be noticed.
  static const _speed = 2.0;

  /// Seconds of talking before someone counts, and after which old ones fade.
  static const _enough = 1.0;
  static const _memory = 8.0;

  /// As for talking: quieter sound is background noise.
  static const _loudEnough = 0.02;

  /// Someone without news for longer than this gets no bigger step for it.
  static const _longest = 0.5;

  bool _isOn = false;
  bool get isOn => _isOn;
  set isOn(bool isOn) {
    _isOn = isOn;
    if (!isOn) reset();
  }

  final _people = <String, _Person>{};
  var _tracks = <String, _Measured>{};

  /// What to multiply the volume of [person] by.
  double of(String person) =>
      pow(10, (_people[person]?.change ?? 0) / 20).toDouble();

  /// Takes the newest statistics of the call. [voices] has every voice that is played, by the
  /// media library's name for its track. Call this several times a second.
  void look(List<StatsReport> reports, Map<String?, PlayedVoice> voices) {
    if (!_isOn) return;
    final before = _tracks;
    final talked = <_Person, double>{};
    _tracks = {};
    for (final StatsReport(:type, :values) in reports) {
      final track = values['trackIdentifier'];
      if (type != 'inbound-rtp' || track is! String) continue;
      final voice = voices[track];
      final energy = (values['totalAudioEnergy'] as num?)?.toDouble();
      final seconds = (values['totalSamplesDuration'] as num?)?.toDouble();
      if (voice == null || energy == null || seconds == null) continue;
      final last = before[track];
      _tracks[track] = (energy: energy, seconds: seconds, volume: voice.volume);
      if (last == null || !voice.isTalking || voice.volume <= 0) continue;
      // Right after the person moved a slider, the energy is of both volumes.
      if ((voice.volume / last.volume - 1).abs() > 0.1) continue;
      final time = seconds - last.seconds;
      // The library measures after the volume.
      final loudness =
          (energy - last.energy) / time / (voice.volume * voice.volume);
      // Also when the numbers started again, because the connection was rebuilt.
      if (!(time > 0) || !(loudness >= _loudEnough * _loudEnough)) continue;
      final person = _people.putIfAbsent(voice.person, _Person.new);
      person.hear(loudness, time);
      talked[person] = min(time, _longest);
    }
    final here = {
      for (final voice in voices.values)
        if (voice.volume > 0) ?_people[voice.person],
    };
    final levels = [
      for (final person in here)
        if (person.seconds >= _enough) person.level,
    ]..sort();
    if (levels.isEmpty) return;
    final middle =
        (levels[levels.length ~/ 2] + levels[(levels.length - 1) ~/ 2]) / 2;
    final goal = min(
      levels.last,
      max(levels.first + _most, middle - _forTheQuiet),
    );
    for (final MapEntry(key: person, value: time) in talked.entries) {
      if (person.seconds < _enough) continue;
      final wanted = (goal - person.level).clamp(_least, _most);
      final step = _speed * time;
      person.change += (wanted - person.change).clamp(-step, step);
    }
  }

  /// For a new call.
  void reset() {
    _people.clear();
    _tracks = {};
  }
}

typedef _Measured = ({double energy, double seconds, double volume});

class _Person {
  double _loudness = 0;

  /// How long they have talked.
  double seconds = 0;

  /// In decibels.
  double change = 0;
  double get level => 10 * log(_loudness) / ln10;

  void hear(double loudness, double time) {
    seconds += time;
    _loudness +=
        (loudness - _loudness) *
        min(1, time / min(seconds, EvenVoices._memory));
  }
}
