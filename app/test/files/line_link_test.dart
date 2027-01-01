import 'package:flutter_test/flutter_test.dart';
import 'package:null9/files/line_link.dart';

void main() {
  test('reads back what it writes', () {
    const link = LineLink(
      server: 'voice.example.org:8443',
      messageId: 'm1',
      fileId: 'f1',
      line: 1204,
    );
    expect('$link', 'null9://voice.example.org:8443/message/m1/f1#L1204');
    expect(LineLink.parse('$link'), link);
    const private = LineLink(
      server: 'voice.example.org',
      chatId: 'c1',
      messageId: 'm1',
      fileId: 'f1',
      line: 1,
    );
    expect('$private', 'null9://voice.example.org/chat/c1/m1/f1#L1');
    expect(LineLink.parse('$private'), private);
  });

  test('takes nothing that is not exactly one', () {
    for (final other in [
      'https://voice.example.org/message/m1/f1#L1',
      'null9://voice.example.org/message/m1/f1',
      'null9://voice.example.org/message/m1/f1#L0',
      'null9://voice.example.org/message/m1/f1#L12345678',
      'null9://voice.example.org/message/m1/../f1#L1',
      'null9://voice.example.org/message/m1#L1',
      'null9://a@voice.example.org/message/m1/f1#L1',
      'null9://voice.example.org/chat/m1/f1#L1',
      'null9://voice.example.org/invite#abcdefghijklmnopq',
      ' null9://voice.example.org/message/m1/f1#L1',
    ]) {
      expect(LineLink.parse(other), isNull, reason: other);
    }
  });

  test('says the number as people write it', () {
    expect([7, 1204, 1234567].map(lineText), [
      'Line 7',
      'Line 1,204',
      'Line 1,234,567',
    ]);
  });
}
