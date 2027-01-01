import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/direct_connection/setup_message.dart';

const _data = 'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n';

String _line(String address) =>
    'candidate:1 1 udp 2122260223 $address 40000 typ host generation 0';

void main() {
  SetupMessage? again(SetupMessage message) =>
      SetupMessage.read(message.write());

  test('says the same after the way through the server', () {
    expect((again(const Offer(_data))! as Offer).description, _data);
    expect((again(const Answer(_data))! as Answer).description, _data);
    expect(again(const End()), isA<End>());
    const address = (
      line: 'candidate:1 1 udp 1 192.0.2.1 9 typ host',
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
      for (var i = 0; i < count; i++)
        (line: _line('192.0.2.1'), part: null, place: null),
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

  test('takes addresses only in numbers, so that no name is looked up', () {
    for (final (address, isPlain) in [
      ('192.0.2.1', true),
      ('2001:db8::1', true),
      ('example.org', false),
      ('b3f1.local', false),
      ('', false),
    ]) {
      final line = _line(address);
      for (final message in [
        Addresses([(line: line, part: '0', place: 0)]),
        Offer('${_data}a=$line\r\n'),
        Answer('${_data}a=$line\r\n'),
        Offer('${_data}c=IN IP4 $address\r\n'),
      ]) {
        expect(again(message), isPlain ? isNotNull : isNull, reason: address);
      }
    }
    // The address behind the one that others see.
    for (final (behind, isPlain) in [
      (' raddr 192.0.2.1 rport 9', true),
      (' raddr example.org rport 9', false),
      (' raddr 192.0.2.1 rport 9 raddr example.org', false),
      (' raddr', false),
    ]) {
      expect(
        again(
          Addresses([
            (line: '${_line('192.0.2.1')}$behind', part: '0', place: 0),
          ]),
        ),
        isPlain ? isNotNull : isNull,
        reason: behind,
      );
    }
    const hidden = 'candidate:1 1 udp 1 192.0.2.1 9 typ host\r\na=candidate:1';
    expect(
      again(const Addresses([(line: hidden, part: null, place: null)])),
      isNull,
    );
  });
}
