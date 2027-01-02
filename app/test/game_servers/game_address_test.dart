import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/game_servers/game_address.dart';

void main() {
  Future<Uri?> link(String text, [List<String> found = const []]) async =>
      GameAddress.parse(text)!.steamLink(
        (_) async => [for (final one in found) InternetAddress(one)],
      );

  test('only a host and a port get through', () {
    for (final text in [
      '203.0.113.7:27015',
      '192.168.1.20:25565',
      'play.example.org:25565',
      'games:1',
      '[2001:db8::7]:65535',
    ]) {
      expect(GameAddress.parse(text)?.toString(), text, reason: text);
    }
    for (final text in [
      null,
      '',
      'play.example.org',
      'play.example.org:0',
      'play.example.org:65536',
      'play.example.org:123456',
      '2001:db8::7:25565',
      '[play.example.org]:25565',
      '[fe80::1%eth0]:25565',
      'steam://run/1:2',
      'play.example.org:27015/../../run/1',
      'play.example.org:27015 -insecure',
      'play.example.org:27015\n',
      '-play.example.org:27015',
      'a@b.example.org:27015',
      'play..example.org:27015',
      '"play":27015',
      '${'a' * 64}.org:27015',
    ]) {
      expect(GameAddress.parse(text), isNull, reason: '$text');
    }
  });

  test('nothing leads back to this device', () {
    for (final host in [
      '127.0.0.1',
      '127.9.9.9',
      '0.0.0.0',
      '224.0.0.1',
      '255.255.255.255',
      // Other ways to write 127.0.0.1.
      '127.1',
      '2130706433',
      '0x7f000001',
      '0x7f.1',
      'localhost',
      'LOCALHOST',
      'games.localhost',
      '[::1]',
      '[::]',
      '[::ffff:127.0.0.1]',
      '[::ffff:7f00:1]',
      '[64:ff9b::7f00:1]',
      '[::127.0.0.1]',
      '[ff02::1]',
    ]) {
      expect(GameAddress.parse('$host:27015'), isNull, reason: host);
    }
  });

  test('the link holds a numeric address', () async {
    expect(
      '${await link('203.0.113.7:27015')}',
      'steam://connect/203.0.113.7:27015',
    );
    expect(
      '${await link('play.example.org:27015', ['2001:db8::7', '203.0.113.7'])}',
      'steam://connect/203.0.113.7:27015',
    );
    expect(await link('play.example.org:27015', ['2001:db8::7']), isNull);
    expect(GameAddress.parse('[2001:db8::7]:27015')!.canOpenInSteam, isFalse);
  });

  test('a name that leads nowhere or back here opens nothing', () async {
    for (final found in [
      <String>[],
      ['127.0.0.1'],
      ['203.0.113.7', '127.0.0.1'],
      ['::ffff:127.0.0.1'],
      ['::1'],
    ]) {
      expect(await link('play.example.org:27015', found), isNull);
    }
  });
}
