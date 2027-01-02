import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/guests/models.dart';

void main() {
  const code = 'abcdefghijklmnopqrst_-';

  test('reads the link of a pass from a browser and from the app', () {
    for (final text in [
      'https://voice.example.org/guest#$code',
      'null9://voice.example.org/guest#$code',
    ]) {
      final link = GuestLink.read(text)!;
      expect(link.address, ServerAddress.parse('voice.example.org'));
      expect(link.code, code);
      expect(link.link, 'https://voice.example.org/guest#$code');
    }
    expect(
      GuestLink.read('http://127.0.0.1:9000/guest#$code')!.link,
      'http://127.0.0.1:9000/guest#$code',
    );
  });

  test('takes nothing else for one', () {
    for (final text in [
      '',
      'https://voice.example.org/invite#$code',
      'https://voice.example.org/guest',
      'https://voice.example.org/guest#',
      'https://voice.example.org/guest#short',
      'https://voice.example.org/guest#$code/more',
      'https://voice.example.org/guest?x=1#$code',
      'https://me:secret@voice.example.org/guest#$code',
      'ftp://voice.example.org/guest#$code',
      ' https://voice.example.org/guest#$code',
      'https://voice.example.org/guest#${'a' * 65}',
    ]) {
      expect(GuestLink.read(text), isNull, reason: text);
    }
  });

  test('never writes the code by itself', () {
    final link = GuestLink.read('https://voice.example.org/guest#$code')!;
    final pass = GuestPass(
      id: 'p',
      madeBy: 'ann',
      expiresAt: DateTime(2026, 12, 30),
    );
    expect('$link', isNot(contains(code)));
    expect('${NewGuestPass(pass: pass, code: code)}', isNot(contains(code)));
  });
}
