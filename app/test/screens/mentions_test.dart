import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/screens/mentions.dart';

void main() {
  Member person(String id, String username, [String? name]) =>
      Member(id: id, username: username, displayName: name ?? username);
  final people = [
    person('u-2', 'ben'),
    person('u-3', 'ben.k', 'Big Ben'),
    person('u-4', 'sam_9', 'Zoë'),
    person('u-5', 'kit', 'Alex'),
    person('u-6', 'lee', 'Alex'),
    person('u-7', 'mo', 'Ben Ito'),
    person('u-8', 'fake', 'ben'),
  ];
  String write(String text) => writeMentions(text, people);

  test('turns usernames into mentions', () {
    expect(write('hi @ben, ok?'), 'hi <@u-2>, ok?');
    expect(write('ask @ben.'), 'ask <@u-2>.');
    expect(write('ask @ben.k'), 'ask <@u-3>');
    expect(write('@nobody and a@ben'), '@nobody and a@ben');
  });

  test('takes capitals and display names', () {
    expect(write('hi @Ben and @BEN.K!'), 'hi <@u-2> and <@u-3>!');
    expect(write("@zoë's and @big ben, hi"), "<@u-4>'s and <@u-3>, hi");
    // The longest name is the one that was meant.
    expect(write('@Ben Ito: @Ben It'), '<@u-7>: <@u-2> It');
  });

  test('leaves names alone that are not clear', () {
    expect(write('@Alex @Zoëlle @ben.x @ben-x'), '@Alex @Zoëlle @ben.x @ben-x');
    // Another person's username counts for more than a display name.
    expect(write('@ben'), '<@u-2>');
  });

  test('knows when a mention is being written', () {
    ({int start, String name})? at(String text) =>
        mentionBefore(text, text.length);
    expect(at('hi @'), (start: 3, name: ''));
    expect(at('hi (@Be'), (start: 4, name: 'Be'));
    expect(mentionBefore('@ben you', 2), (start: 0, name: 'b'));
    expect(mentionBefore('@ben', -1), isNull);
    for (final text in ['', 'a@be', '@ben ', '`@be', '```\n@be', '@@']) {
      expect(at(text), isNull, reason: text);
    }
    expect(at('`code` ```\nx\n``` @b')?.name, 'b');
  });

  test('finds people by username and by each word of their name', () {
    List<String> find(String name) => [
      for (final person in peopleCalled(name, people)) person.id,
    ];
    expect(find('ben'), ['u-2', 'u-3', 'u-7', 'u-8']);
    expect(find('ITO'), ['u-7']);
    expect(find('x'), isEmpty);
    expect(find(''), hasLength(people.length));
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
