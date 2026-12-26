import 'package:flutter_test/flutter_test.dart';
import 'package:null9/message_body/web_link.dart';

void main() {
  test('accepts plain web addresses', () {
    for (final address in [
      'https://example.org',
      'http://example.org:8080/a_(b)?q=1#top',
      'HTTPS://Example.org/Ä',
      'https://192.0.2.1/',
      'http://[2001:db8::1]/',
      'https://xn--mnchen-3ya.example',
    ]) {
      expect(parseWebLink(address), isNotNull, reason: address);
    }
  });

  test('refuses anything that is not a web address', () {
    for (final address in [
      'javascript:alert(1)',
      'file:///etc/passwd',
      'data:text/html,hi',
      'mailto:a@b.example',
      'null9://join',
      r'\\host\share',
      '//example.org',
      '/settings',
      'example.org',
      'https:',
      'https://',
      'https:///example.org',
      'https:example.org',
      '',
    ]) {
      expect(parseWebLink(address), isNull, reason: address);
    }
  });

  test('refuses addresses that disguise where they go', () {
    for (final address in [
      'https://bank.example@evil.example',
      'https://bank.example:443@evil.example/',
      r'https://evil.example\@bank.example',
      r'https://evil.example\.bank.example',
      'https://b\u0430nk.example', // A Cyrillic "а".
      'https://bank.example\u2044login.evil.example',
      'https://bank.example%2F.evil.example',
      'https://\u202Eelpmaxe.knab',
    ]) {
      expect(parseWebLink(address), isNull, reason: address);
    }
  });
}
