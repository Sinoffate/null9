import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;

/// Notices when what we receive cannot be decrypted.
///
/// The media library drops such sound and pictures, but does not report it with the
/// settings in `docs/call-keys.md`. So this compares what arrives with what is decoded.
class Readable {
  /// Fewer packets than this may still be on their way to the decoder.
  static const _enough = 3;

  final _counts = <String, ({num arrived, num decoded})>{};
  final _unreadable = <String>{};

  bool isReadable(String track) => !_unreadable.contains(track);

  /// Takes the newest statistics of a track. Call this every few seconds.
  void update(
    String track,
    List<StatsReport> reports, {
    required bool isMuted,
  }) {
    for (final report in reports) {
      if (report.type != 'inbound-rtp') continue;
      final values = report.values;
      final now = (
        arrived: values['packetsReceived'] as num? ?? 0,
        decoded:
            (values['framesDecoded'] ?? values['jitterBufferEmittedCount'])
                as num? ??
            0,
      );
      final before = _counts[track];
      _counts[track] = now;
      if (before == null || now.arrived < before.arrived) return;
      // The server sends its own silence for a muted person, which is dropped.
      if (isMuted || now.decoded > before.decoded) {
        _unreadable.remove(track);
      } else if (now.arrived - before.arrived >= _enough) {
        _unreadable.add(track);
      }
      return;
    }
  }

  void remove(String track) {
    _counts.remove(track);
    _unreadable.remove(track);
  }
}
