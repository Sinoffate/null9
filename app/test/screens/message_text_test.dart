import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/screens/message_text.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

void main() {
  const ids = {'ben': 'u-2', 'ben.k': 'u-3'};
  String write(String text) => writeMentions(text, (name) => ids[name]);

  test('turns usernames into mentions', () {
    expect(write('hi @ben, ok?'), 'hi <@u-2>, ok?');
    expect(write('ask @ben.'), 'ask <@u-2>.');
    expect(write('ask @ben.k'), 'ask <@u-3>');
    expect(write('@nobody and a@ben'), '@nobody and a@ben');
  });

  test('leaves code alone', () {
    expect(write('`@ben` ```\n@ben\n```'), '`@ben` ```\n@ben\n```');
  });

  test('turns mentions back into usernames for editing', () {
    String? name(String id) => {'u-2': 'ben'}[id];
    expect(
      readMentions('hi <@u-2> `<@u-2>` <@x>', name),
      'hi @ben `<@u-2>` <@x>',
    );
  });

  Future<void> show(WidgetTester tester, String text) => tester.pumpWidget(
    MaterialApp(
      theme: Palette.of(Look.standard).theme,
      home: Scaffold(
        body: MessageText(
          text,
          nameOf: (id) => id == 'u-2' ? 'Ben' : 'Someone',
        ),
      ),
    ),
  );

  testWidgets('shows mentions by name', (tester) async {
    await show(tester, 'hi <@u-2> and <@gone>');
    expect(
      find.text('hi @Ben and @Someone', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('sets code apart from the text around it', (tester) async {
    await show(tester, 'before\n```rust\nlet a = 1;\n```\nafter');
    for (final part in ['before', 'let a = 1;', 'after']) {
      expect(find.text(part, findRichText: true), findsOneWidget);
    }
  });

  testWidgets('shows anything else as it was typed', (tester) async {
    const text = '<b>hi</b> ``` ** [x](javascript:y) \$&';
    await show(tester, text);
    expect(find.text(text, findRichText: true), findsOneWidget);
  });
}
