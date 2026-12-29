// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show RTCSessionDescription;
import 'package:livekit_client/livekit_client.dart' show RoomOptions;
import 'package:livekit_client/src/internal/events.dart';
import 'package:null9/call/call_room.dart';
import 'package:null9/call/constant_bitrate.dart';
import 'package:null9/call/incoming_tracks.dart';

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

  const opus = 'a=rtpmap:111 opus/48000/2\r\n';
  final asked = answer.replaceFirst(opus, '${opus}a=fmtp:111 cbr=1\r\n');

  test('asks for a constant bitrate in Opus only', () {
    expect(withConstantBitrate(answer), asked);
  });

  test('covers every Opus line, also for others in the call', () {
    expect(withConstantBitrate('$answer$answer'), '$asked$asked');
  });

  test('replaces what the server says about it', () {
    final server = answer.replaceFirst('minptime=10', 'cbr=0;minptime=10');
    expect(withConstantBitrate(server), asked);
    expect(withConstantBitrate(asked), asked);
  });

  test('leaves silence detection out of music', () {
    final server = answer.replaceFirst('minptime=10', 'usedtx=1');
    expect(
      withConstantBitrate(server, isForMusic: true),
      answer
          .replaceFirst('minptime=10;', '')
          .replaceFirst(opus, '${opus}a=fmtp:111 cbr=1\r\n'),
    );
    // For voice, the server decides.
    expect(withConstantBitrate(server), contains('usedtx=1'));
  });

  group('a server cannot switch it off', () {
    for (final (trick, extra) in [
      ('another spelling of the number', 'a=fmtp:0111 cbr=0\r\n'),
      ('a second line', 'a=fmtp:111 cbr=0\r\n'),
      ('spaces and capitals', 'a=fmtp: 111  CBR = 0 ; cbr =0\r\n'),
      ('a false section', 'a=x\rm=audio 9 x 111\r\na=fmtp:111 cbr=0\r\n'),
      ('an odd line ending', 'a=x\u2028m=audio\na=fmtp:111 cbr=0\n'),
    ]) {
      test('with $trick', () {
        final edited = withConstantBitrate(
          answer.replaceFirst('m=video', '${extra}m=video'),
        );
        expect(edited.toLowerCase(), isNot(contains(RegExp(r'cbr\s*=\s*0'))));
        expect(edited, contains('cbr=1'));
        expect(
          edited.replaceAll('\r\n', ''),
          isNot(contains(RegExp('[\r\n]'))),
        );
      });
    }
  });

  group('stereo', () {
    String part(String mid, String track) =>
        'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
        'a=mid:$mid\r\n'
        'a=msid:stream $track\r\n'
        '$opus';
    final sdp = 'v=0\r\n${part('0', 'voice')}${part('1', 'game')}';

    test('is only in the parts that were asked for', () {
      expect(partsOfTracks(sdp, {'game'}.contains), {'1'});
      expect(withStereo(sdp, {'1'}.contains), '${sdp}a=fmtp:111 stereo=1\r\n');
      expect(withStereo(sdp, {'2'}.contains), sdp);
    });

    test('leaves the constant bitrate as it is', () {
      expect(
        withStereo(withConstantBitrate(sdp), {'1'}.contains),
        allOf(contains('stereo=1'), contains('cbr=1')),
      );
      expect(
        'cbr=1'.allMatches(
          withStereo(withConstantBitrate(sdp), {'0', '1'}.contains),
        ),
        hasLength(2),
      );
    });

    test('needs a name and a number', () {
      expect(partsOfTracks('m=audio 9 x 111\r\n$opus', (_) => true), isEmpty);
    });
  });

  group('pauses', () {
    String part(String mid, String track) =>
        'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
        'a=mid:$mid\r\n'
        'a=msid:stream $track\r\n'
        '$opus';
    final offer = 'v=0\r\n${part('0', 'voice')}${part('1', 'game')}';
    final ours = placesOfTracks(offer, {'game'}.contains);

    test('are taken out for sounds, without making them stereo', () {
      final answer = withOwnSettings(
        'v=0\r\n'
            '${part('0', 'x')}a=fmtp:111 usedtx=1\r\n'
            '${part('1', 'x')}a=fmtp:111 usedtx=1\r\n'
            '${part('2', 'x')}a=fmtp:111 usedtx=1\r\n',
        '$offer${part('2', 'board')}',
        stereo: {'game'},
        steady: {'board'},
      ).split('m=');
      expect(answer[1], contains('usedtx=1'));
      expect(answer[2], isNot(contains('usedtx')));
      expect(answer[3], isNot(contains('usedtx')));
      expect(answer[2], contains('stereo=1'));
      expect(answer[1] + answer[3], isNot(contains('stereo')));
    });

    String answerWith(String extra) => withoutPauses(
      withConstantBitrate(
        'v=0\r\n'
        'm=audio 9 x 111\r\na=mid:0\r\n${opus}a=fmtp:111 usedtx=1\r\n'
        'm=audio 9 x 111\r\na=mid:1\r\n$opus$extra',
      ),
      ours,
    );

    test('are only taken out of the parts that were asked for', () {
      expect(ours, {1});
      final parts = answerWith('a=fmtp:111 usedtx=1;stereo=1\r\n').split('m=');
      expect(parts[1], contains('usedtx=1'));
      expect(parts[2], isNot(contains('usedtx')));
      expect(parts[2], allOf(contains('stereo=1'), contains('cbr=1')));
      expect(withoutPauses(offer, const {}), offer);
    });

    for (final (trick, extra) in [
      ('the name of another part', 'a=mid:0\r\na=fmtp:111 usedtx=1\r\n'),
      ('spaces and capitals', 'a=fmtp: 111  UseDTX = 1 ; usedtx =1\r\n'),
      ('an odd line ending', 'a=x\u2028m=audio\r\na=fmtp:111 usedtx=1\r\n'),
    ]) {
      test('a server can\'t switch them on with $trick', () {
        expect(
          answerWith(extra).split('\r\nm=')[2].toLowerCase(),
          isNot(contains('usedtx')),
        );
      });
    }
  });

  test('edits an answer before the kit sees it', () async {
    final signals = callRoom(
      const RoomOptions(),
      CallConnections(decrypt: (_) async {}, encrypt: (_, _) async {}),
    ).engine.signalClient;
    final sent = RTCSessionDescription(answer, 'answer');
    signals.events.emit(SignalAnswerEvent(sd: sent, offerId: 1));
    // Nobody who listens has been told yet.
    expect(sent.sdp, withConstantBitrate(answer));
  });
}
