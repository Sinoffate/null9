import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:null9/call/call_encryption.dart';
import 'package:null9/call/share_support.dart';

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

  testWidgets('overwrites every key before it lets go of the library', (
    tester,
  ) async {
    const library = MethodChannel('FlutterWebRTC.Method');
    final calls = <String>[];
    var isBroken = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(library, (
      call,
    ) async {
      if (call.method == 'keyProviderSetKey') {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      calls.add(call.method);
      return switch (call.method) {
        'frameCryptorFactoryCreateKeyProvider' => {'keyProviderId': 'one'},
        'keyProviderSetKey' => {'result': !isBroken},
        _ => null,
      };
    });
    final encryption = await CallEncryption.withKeyForEach('p0');
    var ended = 0;
    encryption
      ..onSendingFailed = (() => ended++)
      ..keys!.load(0, {for (var i = 0; i < 10; i++) 'p$i': Uint8List(32)});
    await tester.pump(const Duration(seconds: 2));
    calls.clear();
    // Failing now must not end the next call.
    isBroken = true;
    final closing = encryption.dispose();
    await tester.pump(const Duration(seconds: 2));
    await closing;
    expect(calls, contains('keyProviderSetKey'));
    expect(calls.last, 'keyProviderDispose');
    expect(calls.where((call) => call == 'keyProviderDispose'), hasLength(1));
    expect(ended, 0);
  });
}
