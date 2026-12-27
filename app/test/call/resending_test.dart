import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/resending.dart';

void main() {
  const offer =
      'v=0\r\n'
      'm=audio 9 UDP/TLS/RTP/SAVPF 111 63\r\n'
      'a=rtpmap:111 opus/48000/2\r\n'
      'a=rtcp-fb:111 transport-cc\r\n'
      'a=rtpmap:63 red/48000/2\r\n'
      'm=video 9 UDP/TLS/RTP/SAVPF 96\r\n'
      'a=rtpmap:96 VP8/90000\r\n'
      'a=rtcp-fb:96 nack pli\r\n';
  const opus = 'a=rtpmap:111 opus/48000/2\r\n';
  final asked = offer.replaceFirst(opus, '${opus}a=rtcp-fb:111 nack\r\n');

  test('offers to send lost voice again, and changes nothing else', () {
    expect(withVoiceResending(offer), asked);
  });

  test('covers every microphone in the offer', () {
    expect(withVoiceResending('$offer$offer'), '$asked$asked');
  });

  test('says it only once', () {
    expect(withVoiceResending(asked), asked);
    // The media library can use one number for the same codec in every part.
    expect(withVoiceResending('$asked$offer'), '$asked$asked');
  });
}
