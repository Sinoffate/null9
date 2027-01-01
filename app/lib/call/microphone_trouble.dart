import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:voice_cleaner/voice_cleaner.dart' show Heard;

/// What can be wrong with the person's own microphone.
enum MicrophoneTrouble { tooQuiet, distorted }

/// The media library's name for the track of the microphone, and how often it was closed.
typedef OpenMicrophone = ({String track, int closings});

/// Notices once in a call that others hear this person badly.
///
/// It only counts, and nothing of it is sent, saved or logged. A closed microphone never
/// counts. The numbers here were tried with recordings, see `docs/voice-settings.md`.
class TroubleWatch {
  TroubleWatch({required this._wants, required this._heard});

  /// Says whether to listen closer for as long as the microphone is open.
  final void Function(bool wants) _wants;

  /// What came of listening closer. Null where the app can't.
  final Heard? Function() _heard;

  /// A voice at about -46 dB in the microphone, 20 dB below a normal one.
  static const _tooQuiet = 0.07;

  /// Quieter sound than this, or a hum that never changes, is no voice.
  static const _sound = 0.004;
  static const _overHum = 3;

  /// Looks to remember the hum for, 9 seconds.
  static const _humLooks = 60;

  /// Seconds with sound before someone can be too quiet.
  static const _enoughSound = 20.0;

  /// The least share of that which has to sound like a voice. Typing has a fifth.
  static const _voiceShare = 0.35;
  static const _pieces = 50;

  /// Loud pieces of 20 ms before a voice can be distorted, 10 seconds.
  static const _enoughLoud = 500.0;

  /// How many of those have cut off tops then. Normal voices stay below 0.003.
  static const _flatShare = 0.02;

  bool _isOn = true;
  bool get isOn => _isOn;

  /// Switching it off also takes back what it said.
  set isOn(bool isOn) {
    if (isOn == _isOn) return;
    _isOn = isOn;
    if (!isOn) _found = null;
    startOver();
  }

  /// Instruments are no voices, and distorted on purpose.
  bool _isForMusic = false;
  bool get isForMusic => _isForMusic;
  set isForMusic(bool isForMusic) {
    if (isForMusic == _isForMusic) return;
    _isForMusic = isForMusic;
    startOver();
  }

  bool _isInCall = false;
  bool _wasSaid = false;

  /// What to tell the person, until [close] or the end of the call.
  MicrophoneTrouble? get found => _found;
  MicrophoneTrouble? _found;

  bool get _isLooking => _isOn && !_isForMusic && _isInCall && !_wasSaid;

  ({OpenMicrophone open, double energy, double seconds, Heard? heard})? _last;
  final _hum = <double>[];
  double _energy = 0;
  double _seconds = 0;
  double _voiced = 0;
  double _loud = 0;
  double _flat = 0;

  /// For a new call.
  void start() {
    _isInCall = true;
    _wasSaid = false;
    _found = null;
    startOver();
  }

  void stop() {
    _isInCall = false;
    _found = null;
    startOver();
  }

  /// Forgets what it heard, because there is another microphone.
  void startOver() {
    _last = null;
    _hum.clear();
    _energy = _seconds = _voiced = _loud = _flat = 0;
    _wants(_isLooking);
  }

  void close() => _found = null;

  /// Takes the newest statistics. [open] is null unless the microphone is open and others
  /// hear it. Call this several times a second.
  void look(List<StatsReport> reports, {required OpenMicrophone? open}) {
    if (!_isLooking) return;
    final last = _last;
    _last = null;
    // The library goes on measuring a closed microphone, so what lies between two looks
    // counts only if it was open all the time.
    if (open == null) return _hum.clear();
    final values = reports
        .where(
          (report) =>
              report.type == 'media-source' &&
              report.values['trackIdentifier'] == open.track,
        )
        .firstOrNull
        ?.values;
    final energy = (values?['totalAudioEnergy'] as num?)?.toDouble();
    final seconds = (values?['totalSamplesDuration'] as num?)?.toDouble();
    if (energy == null || seconds == null) return;
    final heard = _heard();
    _last = (open: open, energy: energy, seconds: seconds, heard: heard);
    if (last == null || last.open != open) return;
    final time = seconds - last.seconds;
    final loudness = (energy - last.energy) / time;
    if (!(time > 0) || !(loudness >= 0)) return;
    _hear(loudness, time);
    if (heard != null && last.heard != null) _hearCloser(last.heard!, heard);
    _judge(isCloser: heard != null);
  }

  void _hear(double loudness, double time) {
    final level = sqrt(loudness);
    _hum.add(level);
    if (_hum.length > _humLooks) _hum.removeAt(0);
    if (level < _sound || level < _overHum * _hum.reduce(min)) return;
    _energy += loudness * time;
    _seconds += time;
    if (_seconds < 2 * _enoughSound) return;
    // What was long ago counts less and less.
    _energy /= 2;
    _seconds /= 2;
    _voiced /= 2;
  }

  void _hearCloser(Heard before, Heard now) {
    _voiced += now.voiced - before.voiced;
    _loud += now.loud - before.loud;
    _flat += now.flat - before.flat;
    if (_loud < 6 * _enoughLoud) return;
    _loud /= 2;
    _flat /= 2;
  }

  void _judge({required bool isCloser}) {
    if (_loud >= _enoughLoud && _flat >= _flatShare * _loud) {
      return _say(MicrophoneTrouble.distorted);
    }
    if (_seconds < _enoughSound) return;
    final isVoice = !isCloser || _voiced >= _voiceShare * _pieces * _seconds;
    if (isVoice && _energy < _tooQuiet * _tooQuiet * _seconds) {
      _say(MicrophoneTrouble.tooQuiet);
    }
  }

  void _say(MicrophoneTrouble trouble) {
    _wasSaid = true;
    startOver();
    _found = trouble;
  }
}

/// Whether the tops of a voice were cut off while it said one sentence. That is too short for
/// [TroubleWatch], so more of it has to be cut off. What was heard [before] it is null if
/// the app had never listened closer, and [after] it also where the app can't.
///
/// The numbers were tried with recordings, see `docs/voice-settings.md`.
bool isSentenceDistorted(Heard? before, Heard? after) {
  if (after == null) return false;
  final loud = after.loud - (before?.loud ?? 0);
  final flat = after.flat - (before?.flat ?? 0);
  // A second of loud sound, in pieces of 20 ms.
  return loud >= 50 && flat >= 0.04 * loud;
}
