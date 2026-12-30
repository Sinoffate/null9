import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/direct_connection/setup_message.dart';

const _data = 'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n';

void main() {
  SetupMessage? again(SetupMessage message) =>
      SetupMessage.read(message.write());

  test('says the same after the way through the server', () {
    expect((again(const Offer(_data))! as Offer).description, _data);
    expect((again(const Answer(_data))! as Answer).description, _data);
    expect(again(const End()), isA<End>());
    const address = (
      line: 'candidate:1 1 udp 1 192.0.2.1 9',
      part: '0',
      place: 0,
    );
    expect((again(const Addresses([address]))! as Addresses).all, [address]);
  });

  test('takes nothing with sound or pictures', () {
    for (final kind in ['audio', 'video']) {
      final media = 'm=$kind 9 UDP/TLS/RTP/SAVPF 111\r\n';
      expect(again(Offer('$_data$media')), isNull);
      expect(again(Offer('v=0\r\n$media')), isNull);
      expect(again(Answer('$_data$media')), isNull);
      // The media library ends a line here too.
      expect(again(Offer(_data.replaceAll('\r\n', '\n') + media)), isNull);
    }
    expect(again(const Offer('v=0\r\n')), isNull);
  });

  test('ignores what is broken or newer', () {
    for (final data in [
      '',
      'offer',
      '[]',
      '{}',
      '{"v":1}',
      '{"v":2,"end":true}',
      '{"v":1,"offer":5}',
      '{"v":1,"end":false}',
      '{"v":1,"addresses":[5]}',
      '{"v":1,"addresses":[{"line":5,"part":null,"place":null}]}',
    ]) {
      expect(SetupMessage.read(data), isNull, reason: data);
    }
  });

  test('takes no more addresses than a device can have', () {
    Addresses many(int count) => Addresses([
      for (var i = 0; i < count; i++) (line: 'a', part: null, place: null),
    ]);
    expect(again(many(40)), isNotNull);
    expect(again(many(41)), isNull);
  });

  test('takes nothing longer than the server passes on', () {
    final long = jsonEncode({
      'v': 1,
      'end': true,
      'x': 'x' * SetupMessage.longest,
    });
    expect(SetupMessage.read(long), isNull);
  });
}
