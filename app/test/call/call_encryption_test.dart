import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:null9/call/call_encryption.dart';
import 'package:null9/call/livekit_call_service.dart';

void main() {
  final codecs = [
    StatsReport('c1', 'codec', 0, {'mimeType': 'audio/opus'}),
    StatsReport('c2', 'codec', 0, {'mimeType': 'video/AV1'}),
  ];

  test('reads the codec of this track, not another one', () {
    final reports = [
      ...codecs,
      StatsReport('s', 'outbound-rtp', 0, {'codecId': 'c2'}),
    ];
    expect(codecFromReports(reports), 'video/AV1');
  });

  test('knows no codec before anything is sent or received', () {
    expect(codecFromReports(codecs), isNull);
    expect(
      codecFromReports([...codecs, StatsReport('s', 'inbound-rtp', 0, {})]),
      isNull,
    );
  });

  test('gives a share more data at higher frame rates, within limits', () {
    expect(shareBitrate(5), 4000000);
    expect(shareBitrate(30), 8000000);
    expect(shareBitrate(60), 16000000);
    expect(shareBitrate(500), 40000000);
  });
}
