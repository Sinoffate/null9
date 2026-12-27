// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show RTCIceCandidate;
import 'package:livekit_client/livekit_client.dart' show RoomOptions;
import 'package:livekit_client/src/core/transport.dart';
import 'package:null9/call/call_room.dart';
import 'package:null9/call/incoming_tracks.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  test(
    'uses a new address of the server at once after a network cut',
    () async {
      final asked = <String>[];
      messenger.setMockMethodCallHandler(
        const MethodChannel('FlutterWebRTC.Method'),
        (call) async {
          asked.add(call.method);
          return switch (call.method) {
            'createPeerConnection' => {'peerConnectionId': 'one'},
            'getRemoteDescription' => {'sdp': 'v=0\r\n', 'type': 'offer'},
            _ => null,
          };
        },
      );
      final connections = CallConnections(
        decrypt: (_) async {},
        encrypt: (_, _) async {},
      );
      final engine = callRoom(const RoomOptions(), connections).engine;
      final receiving = engine.subscriber = await Transport.create(
        connections.connect,
        connectOptions: callConnection,
      );
      // The kit can set this too late, and then nothing would ever clear it.
      receiving.restartingIce = true;
      await receiving.addIceCandidate(RTCIceCandidate('candidate:1', '0', 0));
      expect(asked, contains('addCandidate'));
    },
  );
}
