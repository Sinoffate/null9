import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;

/// Notices when what we receive cannot be decrypted.
///
/// The media library drops such sound and pictures, but does not report it with the
/// settings in `docs/call-keys.md`. So this compares what arrives with what is decoded.
class Readable {
  /// Fewer packets than this may still be on their way to the decoder.
  static const _enough = 3;

  /// Samples that must have been asked for before missing sound means anything, 1 second.
  static const _asked = 48000;

  final _counts = <Object, ({num arrived, num decoded, num? asked})>{};
  final _unreadable = <Object>{};
  final _stalled = <Object, int>{};

  bool isReadable(Object track) => !_unreadable.contains(track);

  /// How many times in a row something arrived and nothing of it could be read.
  int timesStalled(Object track) => _stalled[track] ?? 0;

  /// Takes the newest statistics of a track. Call this every few seconds.
  void update(
    Object track,
    List<StatsReport> reports, {
    required bool isMuted,
  }) {
    for (final report in reports) {
      if (report.type != 'inbound-rtp') continue;
      final values = report.values;
      final now = (
        arrived: values['packetsReceived'] as num? ?? 0,
        decoded: decodedSoFar([report]),
        asked: values['framesDecoded'] == null
            ? values['totalSamplesReceived'] as num?
            : null,
      );
      final before = _counts[track];
      _counts[track] = now;
      if (before == null || now.arrived < before.arrived) return;
      // The server sends its own silence for a muted person, which is dropped.
      if (isMuted || now.decoded > before.decoded) {
        _forgive(track);
      } else if (now.arrived - before.arrived >= _enough &&
          _isPlaying(before.asked, now.asked)) {
        _unreadable.add(track);
        _stalled[track] = timesStalled(track) + 1;
      }
      return;
    }
  }

  /// Sound is only decoded while something plays it. A speaker that stalls says nothing
  /// about the encryption.
  static bool _isPlaying(num? before, num? now) =>
      before == null || now == null || now - before >= _asked;

  void remove(Object track) {
    _counts.remove(track);
    _forgive(track);
  }

  void _forgive(Object track) {
    _unreadable.remove(track);
    _stalled.remove(track);
  }
}

/// Notices pictures that never start, although they arrive.
///
/// The media library names no codec for them, and their encryption is never seen working, so
/// [Readable] can't tell.
class NeverStarted {
  /// The first picture may take a few seconds, as the sender must be asked for a whole one.
  static const _checks = 3;

  final _silent = <Object, ({num arrived, int times})>{};

  /// Takes the newest statistics of a track that has not started. True once, when it has
  /// taken too long. Call this every few seconds.
  bool update(Object track, List<StatsReport> reports) {
    final arrived =
        reports
                .where((report) => report.type == 'inbound-rtp')
                .firstOrNull
                ?.values['packetsReceived']
            as num? ??
        0;
    final before = _silent[track];
    final hasMore =
        before != null && arrived - before.arrived >= Readable._enough;
    final times = decodedSoFar(reports) > 0
        ? 0
        : (before?.times ?? 0) + (hasMore ? 1 : 0);
    _silent[track] = (arrived: arrived, times: times);
    return hasMore && times == _checks;
  }

  void remove(Object track) => _silent.remove(track);
}

/// How many pictures or sound samples of a received track have been decoded.
num decodedSoFar(List<StatsReport> reports) {
  final values = reports
      .where((report) => report.type == 'inbound-rtp')
      .firstOrNull
      ?.values;
  return (values?['framesDecoded'] ?? values?['jitterBufferEmittedCount'])
          as num? ??
      0;
}
