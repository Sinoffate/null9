import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/server_address.dart';

void main() {
  test('a bare name means HTTPS', () {
    final address = ServerAddress.parse(' voice.example.org ');
    expect(
      address.api('/me').toString(),
      'https://voice.example.org/api/v1/me',
    );
    expect(address.live.toString(), 'wss://voice.example.org/api/v1/live');
    expect(address.toString(), 'voice.example.org');
  });

  test('keeps a port', () {
    final address = ServerAddress.parse('https://voice.example.org:8443/');
    expect(address.live.toString(), 'wss://voice.example.org:8443/api/v1/live');
    expect(address.toString(), 'voice.example.org:8443');
  });

  test('allows plain HTTP only on this machine', () {
    final local = ServerAddress.parse('http://127.0.0.1:8080');
    expect(local.live.toString(), 'ws://127.0.0.1:8080/api/v1/live');
    expect(local.toString(), 'http://127.0.0.1:8080');
    expect(
      () => ServerAddress.parse('http://voice.example.org'),
      throwsFormatException,
    );
  });

  test('survives being saved', () {
    for (final typed in ['voice.example.org:8443', 'http://localhost:8080']) {
      final address = ServerAddress.parse(typed);
      expect(ServerAddress.parse('$address'), address);
    }
  });

  for (final typed in [
    '',
    '   ',
    'ftp://voice.example.org',
    'https://ann:secret@voice.example.org',
    'https://voice.example.org/somewhere',
    'https://voice.example.org?x=1',
    'voice.example.org:99999',
    'voice.example.org:0',
    'voice example org',
  ]) {
    test('refuses "$typed"', () {
      expect(() => ServerAddress.parse(typed), throwsFormatException);
    });
  }

  group('an invite', () {
    test('carries the address and the code', () {
      final invite = Invitation(
        ServerAddress.parse('voice.example.org'),
        'aB-1',
      );
      expect('$invite', 'voice.example.org#aB-1');
      final read = Invitation.parse(' voice.example.org#aB-1\n');
      expect(read.address, invite.address);
      expect(read.code, 'aB-1');
    });

    test('can be the whole address of its page', () {
      final read = Invitation.parse(
        'https://voice.example.org:8443/invite#aB-1',
      );
      expect('$read', 'voice.example.org:8443#aB-1');
      for (final typed in [
        'http://voice.example.org/invite#aB-1',
        'https://voice.example.org/invite/x#aB-1',
        'https://voice.example.org/invite?x=1#aB-1',
        'https://ann:secret@voice.example.org/invite#aB-1',
      ]) {
        expect(() => Invitation.parse(typed), throwsFormatException);
      }
    });

    test('is refused without a code', () {
      expect(
        () => Invitation.parse('voice.example.org'),
        throwsFormatException,
      );
      expect(
        () => Invitation.parse('voice.example.org#'),
        throwsFormatException,
      );
    });
  });
}
