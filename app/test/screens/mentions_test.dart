import 'package:flutter_test/flutter_test.dart';
import 'package:null9/screens/mentions.dart';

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
}
