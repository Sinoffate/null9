import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../api/null9_api.dart';
import 'sound_player.dart';
import 'tones.dart';

/// The longest join sound, in seconds.
const maxJoinSoundSeconds = 10;

/// What the server takes and sends: one channel of 16-bit samples at [toneRate], the low
/// byte first, and nothing around them.
const maxJoinSoundBytes = maxJoinSoundSeconds * toneRate * 2;

Uint8List joinSoundToBytes(Int16List samples) {
  final bytes = ByteData(samples.lengthInBytes);
  for (var i = 0; i < samples.length; i++) {
    bytes.setInt16(i * 2, samples[i], Endian.little);
  }
  return bytes.buffer.asUint8List();
}

/// Null if that is no join sound. A server may not have checked it.
Int16List? joinSoundFromBytes(Uint8List bytes) {
  if (bytes.isEmpty || bytes.length.isOdd || bytes.length > maxJoinSoundBytes) {
    return null;
  }
  final data = ByteData.sublistView(bytes);
  final samples = Int16List(bytes.length ~/ 2);
  for (var i = 0; i < samples.length; i++) {
    samples[i] = data.getInt16(i * 2, Endian.little);
  }
  return samples;
}

/// How strong the loudest moment of a join sound can be, as a part of the most possible.
/// Speech in a call is about this loud.
const _loudestMoment = 0.2;

/// Makes [samples] quieter if they are louder than people should be able to make others
/// listen to. Never makes them louder.
Int16List tamed(Int16List samples) {
  const moment = toneRate ~/ 10;
  var loudest = 0.0;
  for (var start = 0; start < samples.length; start += moment) {
    final end = min(start + moment, samples.length);
    var sum = 0.0;
    for (var i = start; i < end; i++) {
      sum += samples[i] * samples[i];
    }
    // By the whole moment, so that a short click at the end counts for little.
    loudest = max(loudest, sqrt(sum / moment) / 32768);
  }
  // Rounding can leave a sound a hair louder than that. Doing it again would change it.
  return loudest <= _loudestMoment * 1.001
      ? samples
      : louder(samples, _loudestMoment / loudest);
}

Int16List louder(Int16List samples, double times) => Int16List.fromList([
  for (final sample in samples) (sample * times).round().clamp(-32768, 32767),
]);

/// Loads join sounds from a server and keeps those used last.
class LoadedJoinSounds {
  LoadedJoinSounds(this._api);

  final Null9Api _api;

  /// By id, the one used last at the end.
  final Map<String, Future<Int16List>> _known = {};
  static const _mostKept = 12;

  Future<Int16List> load(String id) {
    final sound = _known.remove(id) ?? _load(id);
    _known[id] = sound;
    if (_known.length > _mostKept) unawaited(_known.remove(_known.keys.first));
    return sound;
  }

  Future<Int16List> _load(String id) async {
    try {
      final samples = joinSoundFromBytes(await _api.readJoinSound(id));
      if (samples == null) {
        throw const ApiException(ApiProblem.refused, 'That is not a sound.');
      }
      return tamed(samples);
    } on Object {
      // Let the next one who asks start over.
      unawaited(_known.remove(id));
      rethrow;
    }
  }
}

/// Loads the sound of someone in the call.
typedef LoadJoinSound = Future<Int16List> Function();

/// Plays the sounds that people chose for joining a call. Every app in the call plays them
/// for itself, so nothing goes through the call.
class JoinSounds {
  JoinSounds({required this.player, required this.soundOf});

  final SoundPlayer player;

  /// Null for someone without a sound of their own.
  final LoadJoinSound? Function(String userId) soundOf;

  /// How long to wait for a sound. Later, it would no longer tell who joined.
  static const patience = Duration(seconds: 3);

  _Playing? _now;

  /// Begins the sound of someone who joined, and answers whether it did. One plays at a
  /// time, so that several people can't add up to a noise. Calls [onFailed] if it turns
  /// out that the sound can't be loaded.
  bool play(
    String personId, {
    required double volume,
    required void Function() onFailed,
    String? speakerId,
  }) {
    if (volume <= 0 || _now != null) return false;
    final load = soundOf(personId.split(':').first);
    if (load == null) return false;
    final playing = _now = _Playing(personId);
    unawaited(_run(playing, load, volume, speakerId, onFailed));
    return true;
  }

  Future<void> _run(
    _Playing playing,
    LoadJoinSound load,
    double volume,
    String? speakerId,
    void Function() onFailed,
  ) async {
    try {
      final samples = await load().timeout(patience);
      if (!identical(_now, playing)) return;
      playing.playback = player.start(
        louder(samples, min(volume, 1)),
        name: 'Join sounds',
        speakerId: speakerId,
      );
      await playing.playback!.done;
      if (identical(_now, playing)) _now = null;
    } on Exception {
      if (!identical(_now, playing)) return;
      _now = null;
      onFailed();
    }
  }

  /// Ends the sound that plays now, or only if it belongs to one of [people].
  void stop([Set<String>? people]) {
    final playing = _now;
    if (playing == null || !(people?.contains(playing.personId) ?? true)) {
      return;
    }
    _now = null;
    playing.playback?.stop();
  }
}

class _Playing {
  _Playing(this.personId);

  final String personId;
  SoundPlayback? playback;
}
