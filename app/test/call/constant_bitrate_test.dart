// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show RTCSessionDescription;
import 'package:livekit_client/livekit_client.dart' show RoomOptions;
import 'package:livekit_client/src/internal/events.dart';
import 'package:null9/call/constant_bitrate.dart';

void main() {
  const answer =
      'm=audio 9 UDP/TLS/RTP/SAVPF 63 111\r\n'
      'a=rtpmap:63 red/48000/2\r\n'
      'a=fmtp:63 111/111\r\n'
      'a=rtpmap:111 opus/48000/2\r\n'
      'a=fmtp:111 minptime=10;useinbandfec=1\r\n'
      'm=video 9 UDP/TLS/RTP/SAVPF 96\r\n'
      'a=rtpmap:96 VP8/90000\r\n'
      'a=fmtp:96 max-fs=12288\r\n';

  test('asks for a constant bitrate on the Opus line only', () {
    expect(
      withConstantBitrate(answer),
      answer.replaceFirst(
        'minptime=10;useinbandfec=1',
        'minptime=10;useinbandfec=1;cbr=1',
      ),
    );
  });

  test('covers every Opus line, also for others in the call', () {
    final edited = withConstantBitrate('$answer$answer');
    expect('cbr=1'.allMatches(edited), hasLength(2));
  });

  test('replaces what the server says about it', () {
    final edited = withConstantBitrate(
      answer.replaceFirst('minptime=10', 'cbr=0;minptime=10'),
    );
    expect(edited, contains('a=fmtp:111 minptime=10;useinbandfec=1;cbr=1\r\n'));
    expect(withConstantBitrate(edited), edited);
  });

  test('adds the line if the server leaves it out', () {
    final edited = withConstantBitrate(
      answer.replaceFirst('a=fmtp:111 minptime=10;useinbandfec=1\r\n', ''),
    );
    expect(
      edited,
      contains('a=rtpmap:111 opus/48000/2\r\na=fmtp:111 cbr=1\r\n'),
    );
  });

  test('edits an answer before the kit sees it', () async {
    final signals = roomWithConstantBitrate(const RoomOptions())
        .engine
        .signalClient;
    final sent = RTCSessionDescription(answer, 'answer');
    signals.events.emit(SignalAnswerEvent(sd: sent, offerId: 1));
    // Nobody who listens has been told yet.
    expect(sent.sdp, withConstantBitrate(answer));
  });
}
