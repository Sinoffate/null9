import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/host_info.dart';

void main() {
  HostInfo read(String field, Object? value) => HostInfo.read({field: value});

  test('keeps the text exactly', () {
    const contact = r'''a'b"$(id)#\ <x@example.org> 👩‍💻''';
    expect(read('host_contact', contact).contact, contact);
    final longest = '🙂' * 60;
    expect(read('host_name', longest).name, longest);
  });

  test('counts what could mislead as missing, and shortens nothing', () {
    for (final value in [
      '',
      '  ',
      'x' * 61,
      'Ann\nThis is Null9',
      'Ann\u202Enull9',
      'Ann\u200B',
      'Ann\u{E0041}',
      7,
      null,
      ['Ann'],
    ]) {
      expect(read('host_name', value).name, isNull, reason: '$value');
    }
    expect(read('host_contact', 'x' * 201).contact, isNull);
  });

  test('takes only a sensible age, and never makes one up', () {
    expect(read('youngest_age', 1).youngestAge, 1);
    expect(read('youngest_age', 99).youngestAge, 99);
    for (final value in [0, 100, -1, 15.5, 16.0, '16', true, null]) {
      expect(read('youngest_age', value).youngestAge, isNull);
    }
    expect(HostInfo.nothing.youngestAge, isNull);
  });

  test('takes only an honest and protected web address', () {
    const fine = 'https://example.org/privacy?a=b';
    expect('${read('privacy_url', fine).privacy}', fine);
    for (final value in [
      'http://example.org/',
      'example.org',
      'javascript:alert(1)',
      'https://bank.example@evil.example/',
      r'https://a.example\@b.example/',
      // The first letter is Cyrillic.
      'https://\u0435xample.org/',
      'https://example.org/${'x' * 500}',
    ]) {
      expect(read('privacy_url', value).privacy, isNull, reason: value);
    }
  });
}
