import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/incoming_tracks.dart';

void main() {
  const offer =
      'v=0\r\n'
      'a=msid-semantic:WMS *\r\n'
      'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
      'a=msid:PA_1|TR_1 TR_1\r\n'
      'a=ssrc-group:FID 1 2\r\n'
      'a=ssrc:1 cname:x\r\n'
      'a=ssrc:2 msid:PA_1|TR_1 TR_1\n'
      'm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n'
      'm=video 9 UDP/TLS/RTP/SAVPF 96\n'
      'a=msid:PA_2|TR_2\n'
      'a=msid:- TR_1 more\r\n'
      'a=ssrc:3 cname:x\r\n';
  const named =
      'v=0\r\n'
      'a=msid-semantic:WMS *\r\n'
      'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
      'a=msid:PA_1|TR_1 here-1\r\n'
      'a=ssrc-group:FID 1 2\r\n'
      'a=ssrc:1 cname:x\r\n'
      'm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n'
      'm=video 9 UDP/TLS/RTP/SAVPF 96\n'
      'a=msid:PA_2|TR_2 here-3\n'
      'a=msid:- here-3\r\n'
      'a=ssrc:3 cname:x\r\n';

  test('names each track itself', () {
    expect(withOwnNames(offer, 'here'), named);
  });

  test('leaves out the stream numbers of new tracks only', () {
    expect(withoutStreamNumbers(named, except: {'here-1', 'here-3'}), named);
    expect(
      withoutStreamNumbers(named, except: {'here-3'}),
      'v=0\r\n'
      'a=msid-semantic:WMS *\r\n'
      'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
      'a=msid:PA_1|TR_1 here-1\r\n'
      'm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n'
      'm=video 9 UDP/TLS/RTP/SAVPF 96\n'
      'a=msid:PA_2|TR_2 here-3\n'
      'a=msid:- here-3\r\n'
      'a=ssrc:3 cname:x\r\n',
    );
    expect(withoutStreamNumbers(named, except: {}), isNot(contains('a=ssrc')));
  });

  test('accepts names that each point to one track', () {
    expect(areNamesSafe([], {'mine'}), isTrue);
    expect(areNamesSafe(['a', 'b'], {'mine'}), isTrue);
  });

  test('refuses names that point to two tracks, our own, or none', () {
    expect(areNamesSafe(['a', 'b', 'a'], {}), isFalse);
    expect(areNamesSafe(['a', 'mine'], {'mine'}), isFalse);
    expect(areNamesSafe(['a', null], {}), isFalse);
    expect(areNamesSafe(['a', ''], {}), isFalse);
  });
}
