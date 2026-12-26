import 'package:flutter_test/flutter_test.dart';
import 'package:null9/notifications/desktop_notices.dart';
import 'package:null9/notifications/notice_text.dart';

void main() {
  test('is one line without characters that could disguise it', () {
    expect(noticeText('  one\n\ttwo\u0000 '), 'one two');
    expect(noticeText('safe\u202egnp.exe\u2066'), 'safe gnp.exe');
  });

  test('cuts long text without breaking an emoji', () {
    final cut = noticeText('👩‍👩‍👧' * 300);
    expect(cut, '${'👩‍👩‍👧' * 199}…');
    expect(noticeText('a' * 200), 'a' * 200);
  });

  test('keeps other writing systems and joined emoji', () {
    expect(noticeText('שלום 👩‍👩‍👧'), 'שלום 👩‍👩‍👧');
  });

  test('markup from other people shows as typed', () {
    expect(
      escapeMarkup('<a href="x">&amp;</a>'),
      '&lt;a href="x"&gt;&amp;amp;&lt;/a&gt;',
    );
  });
}
