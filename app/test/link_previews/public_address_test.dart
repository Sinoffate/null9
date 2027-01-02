import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/link_previews/public_address.dart';

void main() {
  bool isPublic(String address) => isPublicAddress(InternetAddress(address));

  test('knows addresses of the public internet', () {
    for (final fine in [
      '1.1.1.1',
      '9.255.255.255',
      '100.63.255.255',
      '100.128.0.0',
      '172.15.255.255',
      '172.32.0.0',
      '192.0.1.0',
      '198.17.255.255',
      '198.20.0.0',
      '223.255.255.255',
      '2606:4700:4700::1111',
      '2001:200::1',
      '2a00:1450:4001::1',
      // IPv4 for networks that have only IPv6.
      '64:ff9b::101:101',
      '::ffff:1.1.1.1',
    ]) {
      expect(isPublic(fine), isTrue, reason: fine);
    }
  });

  test('refuses everything that is set aside', () {
    for (final bad in [
      '0.0.0.0',
      '10.0.0.1',
      '100.64.0.1',
      '100.127.255.255',
      '127.0.0.1',
      '127.8.8.8',
      '169.254.169.254',
      '172.16.0.1',
      '172.31.255.255',
      '192.0.0.1',
      '192.0.2.1',
      '192.88.99.1',
      '192.168.1.1',
      '198.18.0.1',
      '198.19.255.255',
      '198.51.100.1',
      '203.0.113.1',
      '224.0.0.1',
      '239.255.255.250',
      '240.0.0.1',
      '255.255.255.255',
      '::',
      '::1',
      '::ffff:127.0.0.1',
      '::ffff:192.168.1.1',
      '::127.0.0.1',
      '64:ff9b::7f00:1',
      '64:ff9b::c0a8:101',
      '64:ff9b:1::1',
      '100::1',
      '2001::1',
      '2001:db8::1',
      '2002:7f00:1::1',
      '3fff::1',
      '4000::1',
      'fc00::1',
      'fd12:3456::1',
      'fe80::1',
      'fec0::1',
      'ff02::1',
    ]) {
      expect(isPublic(bad), isFalse, reason: bad);
    }
  });

  test('knows the devices beside this one', () {
    final own = [
      InternetAddress('2a00:1:2:3::10'),
      InternetAddress('81.2.69.142'),
    ];
    bool isBeside(String address) => isNearby(InternetAddress(address), own);
    expect(isBeside('2a00:1:2:3:ffff::1'), isTrue);
    expect(isBeside('2a00:1:2:4::1'), isFalse);
    expect(isBeside('81.2.69.142'), isTrue);
    expect(isBeside('81.2.69.143'), isTrue);
    expect(isBeside('81.2.70.142'), isFalse);
  });
}
