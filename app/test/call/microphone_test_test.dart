import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/microphone_test.dart';
import 'package:null9/call/microphone_use.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const library = MethodChannel('FlutterWebRTC.Method');
  tearDown(() => messenger.setMockMethodCallHandler(library, null));

  late bool rests;
  late LoopbackMicrophoneTest loopback;
  late List<String> calls;
  late Completer<void> opening;
  setUp(() {
    rests = true;
    calls = [];
    opening = Completer();
    loopback = LoopbackMicrophoneTest(use: MicrophoneUse((now) => rests = now));
    messenger.setMockMethodCallHandler(library, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'getUserMedia':
          // This microphone is open from the start.
          expect(rests, isFalse);
          await opening.future;
          expect(rests, isFalse);
          return {
            'streamId': 'stream',
            'audioTracks': [
              {'id': 'track', 'label': '', 'kind': 'audio', 'enabled': true},
            ],
            'videoTracks': <Object>[],
          };
        case 'createPeerConnection':
          throw PlatformException(code: 'failed');
        case 'trackDispose' || 'streamDispose':
          expect(rests, isFalse);
      }
      return null;
    });
  });

  test('keeps the noise remover awake until its microphone has gone', () async {
    opening.complete();
    await expectLater(loopback.start(), throwsA(isA<CallException>()));
    expect(calls, containsAll(['getUserMedia', 'streamDispose']));
    expect(rests, isFalse);
    await Future<void>.delayed(MicrophoneUse.delay * 1.2);
    expect(rests, isTrue);
  });

  test('also when it stops while its microphone opens', () async {
    final start = loopback.start();
    await pumpEventQueue();
    expect(calls, contains('getUserMedia'));
    await loopback.stop();
    await Future<void>.delayed(MicrophoneUse.delay * 1.2);
    expect(rests, isFalse);
    opening.complete();
    await start;
    expect(calls, contains('streamDispose'));
    await Future<void>.delayed(MicrophoneUse.delay * 1.2);
    expect(rests, isTrue);
  });
}
