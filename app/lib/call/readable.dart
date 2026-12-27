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

  bool isReadable(Object track) => !_unreadable.contains(track);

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
        _unreadable.remove(track);
      } else if (now.arrived - before.arrived >= _enough &&
          _isPlaying(before.asked, now.asked)) {
        _unreadable.add(track);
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
    _unreadable.remove(track);
  }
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
