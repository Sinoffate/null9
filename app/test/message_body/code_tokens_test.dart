import 'package:flutter_test/flutter_test.dart';
import 'package:null9/message_body/code_tokens.dart';

String _show(String code, String language) => [
  for (final (:text, :kind) in tokenizeCode(code, language))
    kind == CodeTokenKind.plain ? text : '{${kind.name}:$text}',
].join();

void main() {
  test('colours comments, strings, numbers and keywords', () {
    expect(
      _show('final a = "x\\"y"; // 1\nfoo(0x1F, 1.5);', 'Dart'),
      '{keyword:final} a = {string:"x\\"y"}; {comment:// 1}\n'
      'foo({number:0x1F}, {number:1.5});',
    );
    expect(
      _show('# hi\nx = """a\nb""" # c', 'py'),
      '{comment:# hi}\nx = {string:"""a\nb"""} {comment:# c}',
    );
    expect(
      _show("fn f<'a>(x: &'a str)", 'rust'),
      "{keyword:fn} f<'a>(x: &'a {keyword:str})",
    );
    expect(_show('SELECT a -- b', 'sql'), '{keyword:SELECT} a {comment:-- b}');
    expect(_show(r'echo $# "it', 'sh'), r'echo $# {string:"it}');
  });

  test('colours added and removed lines in a diff', () {
    expect(_show('+a\n-b\n c', 'diff'), '{added:+a\n}{removed:-b\n} c');
  });

  test('leaves an unknown language plain', () {
    expect(_show('if "a" // b', 'klingon'), 'if "a" // b');
    expect(tokenizeCode('', ''), hasLength(1));
  });

  test('never loses or changes a character', () {
    const code = '/* " \' `\n */ "é😀\\😀" \'\\\n """ \$ #x 1.2.3 1_000 -- @';
    for (final language in [
      'c',
      'dart',
      'go',
      'lua',
      'py',
      'rs',
      'sql',
      'diff',
    ]) {
      final text = tokenizeCode(code, language).map((t) => t.text).join();
      expect(text, code, reason: language);
    }
  });
}
