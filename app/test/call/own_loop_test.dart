import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:null9/call/gated_tracks.dart';
import 'package:null9/call/own_loop.dart';

const _parameters = {
  'transactionId': '',
  'rtcp': {'cname': '', 'reducedSize': false},
  'headerExtensions': <Object>[],
  'encodings': <Object>[],
  'codecs': <Object>[],
};
const _sender = {
  'senderId': 'sender',
  'track': <String, Object>{},
  'rtpParameters': _parameters,
  'ownsTrack': false,
};

class _FakeTrack extends Fake implements rtc.MediaStreamTrack {
  @override
  String get id => 'track';
}

class _FakeStream extends Fake implements rtc.MediaStream {
  @override
  String get id => 'stream';
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const library = MethodChannel('FlutterWebRTC.Method');

  late List<MethodCall> calls;
  late String direction;
  String? failing;
  setUp(() {
    calls = [];
    direction = 'recvonly';
    failing = null;
    var ends = 0;
    messenger.setMockMethodCallHandler(library, (call) async {
      calls.add(call);
      if (call.method == failing) throw PlatformException(code: 'failed');
      switch (call.method) {
        case 'getUserMedia':
          return {
            'streamId': 'stream',
            'audioTracks': [
              {'id': 'track', 'label': '', 'kind': 'audio', 'enabled': true},
            ],
            'videoTracks': <Object>[],
          };
        case 'createPeerConnection':
          return {
            'peerConnectionId': ['from', 'to'][ends++],
          };
        case 'addTrack':
          return _sender;
        case 'createOffer':
          return {'type': 'offer', 'sdp': 'a=sendrecv'};
        case 'getTransceivers':
          return {
            'transceivers': [
              {
                'transceiverId': 'media',
                'direction': direction,
                'mid': '0',
                'sender': _sender,
                'receiver': {
                  'receiverId': 'receiver',
                  'track': <String, Object>{},
                  'rtpParameters': _parameters,
                },
              },
            ],
          };
        case 'rtpTransceiverSetDirection':
          expect((call.arguments as Map)['peerConnectionId'], 'to');
          direction = (call.arguments as Map)['direction'] as String;
        case 'createAnswer':
          return {'type': 'answer', 'sdp': 'a=$direction'};
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(library, null));

  /// What an end was told that it does, or that the other one does.
  Object? told(String method, String end) => calls
      .where((call) => call.method == method)
      .map((call) => call.arguments as Map)
      .where((arguments) => arguments['peerConnectionId'] == end)
      .map((arguments) => (arguments['description'] as Map)['sdp'])
      .single;

  Iterable<Object?> gone() => calls
      .where((call) => call.method == 'peerConnectionDispose')
      .map((call) => (call.arguments as Map)['peerConnectionId']);

  test('what nobody shall hear is sent, but never received', () async {
    final loop = OwnLoop();
    await loop.open(_FakeTrack(), _FakeStream(), isHeard: false);
    expect(told('setLocalDescription', 'to'), 'a=inactive');
    expect(told('setRemoteDescription', 'from'), 'a=recvonly');
    expect(gone(), isEmpty);
    await loop.close();
    expect(gone(), ['from', 'to']);
  });

  test('the microphone test is received', () async {
    final loop = OwnLoop();
    await loop.open(_FakeTrack(), _FakeStream(), isHeard: true);
    expect(told('setLocalDescription', 'to'), 'a=recvonly');
    await loop.close();
  });

  test('it asks no server', () async {
    await OwnLoop().open(_FakeTrack(), _FakeStream(), isHeard: false);
    for (final call in calls.where((c) => c.method == 'createPeerConnection')) {
      expect(
        ((call.arguments as Map)['configuration'] as Map)['iceServers'],
        isEmpty,
      );
    }
  });

  for (final step in ['createPeerConnection', 'rtpTransceiverSetDirection']) {
    test('a microphone that fails at $step closes again', () async {
      failing = step;
      await expectLater(
        GatedMicrophone.openForMessage(() => true, builtInNoiseRemoval: true),
        throwsA(anything),
      );
      expect(calls.map((call) => call.method), contains('trackDispose'));
      expect(gone(), step == 'createPeerConnection' ? isEmpty : hasLength(2));
    });
  }
}
