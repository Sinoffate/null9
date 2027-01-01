import 'package:flutter_test/flutter_test.dart';
import 'package:null9/direct_connection/direct_connection.dart';

void main() {
  test('asks only our own server, and never for a relay', () {
    for (final (server, url) in [
      ('voice.example.org', 'stun:voice.example.org:3478'),
      ('192.0.2.1', 'stun:192.0.2.1:3478'),
      ('2001:db8::1', 'stun:[2001:db8::1]:3478'),
    ]) {
      expect(DirectConnection.settings(server), {
        'iceTransportPolicy': 'all',
        'iceServers': [
          {'urls': url},
        ],
      });
    }
  });
}
