import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/allowed_codecs.dart';
import 'package:null9/call/share_support.dart';

void main() {
  String lines(List<String> lines) => lines.map((line) => '$line\r\n').join();

  test('leaves a newer format only where one may arrive', () {
    final offer = lines([
      'v=0',
      'm=video 9 UDP/TLS/RTP/SAVPF 96 45 46 49',
      'a=rtpmap:96 VP8/90000',
      'a=rtpmap:45 AV1/90000',
      'a=rtpmap:46 rtx/90000',
      'a=fmtp:46 apt=45',
      'a=rtpmap:49 H265/90000',
    ]);
    expect(
      withAllowedCodecs(offer),
      lines(['v=0', 'm=video 9 UDP/TLS/RTP/SAVPF 96', 'a=rtpmap:96 VP8/90000']),
    );
    expect(
      withAllowedCodecs(offer, newerIn: {1}, newer: {ShareFormat.av1}),
      withAllowedCodecs(offer),
    );
    expect(
      withAllowedCodecs(offer, newerIn: {0}, newer: {ShareFormat.av1}),
      lines([
        'v=0',
        'm=video 9 UDP/TLS/RTP/SAVPF 96 45 46',
        'a=rtpmap:96 VP8/90000',
        'a=rtpmap:45 AV1/90000',
        'a=rtpmap:46 rtx/90000',
        'a=fmtp:46 apt=45',
      ]),
    );
  });

  test('leaves only the codecs that we encrypt, and their resending', () {
    expect(
      withAllowedCodecs(
        lines([
          'v=0',
          'a=group:BUNDLE 0 1 2',
          'm=audio 9 UDP/TLS/RTP/SAVPF 111 63 0 9',
          'a=mid:0',
          'a=rtpmap:111 opus/48000/2',
          'a=rtcp-fb:111 transport-cc',
          'a=fmtp:111 minptime=10;useinbandfec=1',
          'a=rtpmap:63 red/48000/2',
          'a=fmtp:63 111/111',
          'a=rtpmap:0 PCMU/8000',
          'a=rtpmap:9 G722/8000',
          'm=video 9 UDP/TLS/RTP/SAVPF 96 97 98 99 102 103 49 50 114',
          'a=mid:1',
          'a=rtcp-fb:* nack',
          'a=rtpmap:96 VP8/90000',
          'a=rtcp-fb:96 nack pli',
          'a=rtpmap:97 rtx/90000',
          'a=fmtp:97 apt=96',
          'a=rtpmap:98 VP9/90000',
          'a=fmtp:98 profile-id=0',
          'a=rtpmap:99 rtx/90000',
          'a=fmtp:99 apt=98',
          'a=rtpmap:102 H264/90000',
          'a=fmtp:102 packetization-mode=1;profile-level-id=42001f',
          'a=rtpmap:103 rtx/90000',
          'a=fmtp:103 apt=102',
          'a=rtpmap:49 H265/90000',
          'a=rtcp-fb:49 nack pli',
          'a=rtpmap:50 rtx/90000',
          'a=fmtp:50 apt=49',
          'a=rtpmap:114 ulpfec/90000',
          'a=ssrc:1 cname:x',
          'm=application 9 UDP/DTLS/SCTP webrtc-datachannel',
          'a=mid:2',
        ]),
      ),
      lines([
        'v=0',
        'a=group:BUNDLE 0 1 2',
        'm=audio 9 UDP/TLS/RTP/SAVPF 111',
        'a=mid:0',
        'a=rtpmap:111 opus/48000/2',
        'a=rtcp-fb:111 transport-cc',
        'a=fmtp:111 minptime=10;useinbandfec=1',
        'm=video 9 UDP/TLS/RTP/SAVPF 96 97 102 103',
        'a=mid:1',
        'a=rtcp-fb:* nack',
        'a=rtpmap:96 VP8/90000',
        'a=rtcp-fb:96 nack pli',
        'a=rtpmap:97 rtx/90000',
        'a=fmtp:97 apt=96',
        'a=rtpmap:102 H264/90000',
        'a=fmtp:102 packetization-mode=1;profile-level-id=42001f',
        'a=rtpmap:103 rtx/90000',
        'a=fmtp:103 apt=102',
        'a=ssrc:1 cname:x',
        'm=application 9 UDP/DTLS/SCTP webrtc-datachannel',
        'a=mid:2',
      ]),
    );
  });

  test('leaves a part without any of them, with a codec nobody knows', () {
    expect(
      withAllowedCodecs(
        lines([
          'm=video 9 UDP/TLS/RTP/SAVPF 49',
          'a=mid:1',
          'a=rtpmap:49 H265/90000',
          // Refused by the server, so without a name.
          'm=audio 0 UDP/TLS/RTP/SAVPF 0',
          'a=mid:2',
        ]),
      ),
      lines([
        'm=video 9 UDP/TLS/RTP/SAVPF 96',
        'a=rtpmap:96 none/90000',
        'a=mid:1',
        'm=audio 0 UDP/TLS/RTP/SAVPF 96',
        'a=rtpmap:96 none/90000',
        'a=mid:2',
      ]),
    );
  });

  group('drops a codec that is written in an unusual way:', () {
    for (final (name, part) in [
      ('two names', ['a=rtpmap:98 VP8/90000', 'a=rtpmap:98 H265/90000']),
      (
        'a second name with more spaces',
        ['a=rtpmap:98 VP8/90000', 'a=rtpmap: 98  H265/90000'],
      ),
      (
        'a second name after a line end',
        ['a=rtpmap:98 VP8/90000\ra=rtpmap:98 H265/90000'],
      ),
      ('something after the name', ['a=rtpmap:98 H265/90000 VP8/90000']),
      ('no name', ['a=fmtp:98 profile-id=1']),
      ('sound in a picture', ['a=rtpmap:98 opus/48000/2']),
    ]) {
      test(name, () {
        final result = withAllowedCodecs(
          lines(['m=video 9 UDP/TLS/RTP/SAVPF 98', ...part]),
        );
        expect(result, isNot(contains('H265')));
        expect(result, isNot(contains('opus')));
        expect(result, isNot(contains('fmtp')));
        expect(result, startsWith('m=video 9 UDP/TLS/RTP/SAVPF '));
      });
    }

    test('a list without codecs', () {
      expect(
        () => withAllowedCodecs(lines(['m=video 9 UDP/TLS/RTP/SAVPF'])),
        throwsFormatException,
      );
    });
  });
}
