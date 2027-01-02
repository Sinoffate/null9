import 'package:flutter_test/flutter_test.dart';
import 'package:null9/short_commands/short_commands.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';

void main() {
  late FakeSettingsStore store;
  late Settings settings;
  late ShortCommands commands;

  setUp(() {
    store = FakeSettingsStore();
    settings = Settings(store);
    commands = ShortCommands(settings);
  });

  List<String> words() => [for (final one in commands.all) one.word];

  test('are still there after a restart, by word', () async {
    commands
      ..save(const ShortCommand('rules', 'Be kind.\n\nNo spoilers.'))
      ..save(const ShortCommand('grüße', 'Hello {cursor}!'));
    await pumpEventQueue();

    final again = Settings(store);
    await again.load();
    final all = ShortCommands(again).all;
    expect(all.map((one) => one.word), ['grüße', 'rules']);
    expect(all.last.text, 'Be kind.\n\nNo spoilers.');
  });

  test('each has a setting of its own that a server could take', () {
    commands
      ..save(const ShortCommand('grüße', 'Hello'))
      ..save(const ShortCommand('rules', 'Be kind.'));
    final names = settings.choicesWith('own_command.').toList();
    expect(names, hasLength(2));
    for (final name in names) {
      expect(name, matches(r'^[a-zA-Z0-9._-]{1,100}$'));
    }
  });

  test('a changed word takes the place of the old one', () {
    const rules = ShortCommand('rules', 'Be kind.');
    commands
      ..save(rules)
      ..save(const ShortCommand('house', 'Be very kind.'), insteadOf: rules);
    expect(words(), ['house']);
    commands.delete(commands.all.single);
    expect(words(), isEmpty);
  });

  test('a setting that is no command is left out', () {
    settings
      ..setChoice('own_command.x', 'no-text')
      ..setChoice('own_command.y', 3)
      ..setChoice('own_command.z', '/bad word')
      ..setChoice('own_command.0', 'moved Under another name');
    expect(words(), isEmpty);
  });

  test('says what is wrong with a word', () {
    commands.save(const ShortCommand('rules', 'Be kind.'));
    String? problem(String word) => commands.problemWith(word);
    expect(problem('faq'), isNull);
    expect(problem('größe_2-b'), isNull);
    expect(problem('two words'), contains('letters'));
    expect(problem('a/b'), contains('letters'));
    expect(problem('a' * 33), contains('32'));
    expect(problem('Rules'), 'You have /rules already.');
    expect(problem('mute'), 'Null9 uses /mute. Take another word.');
    expect(commands.problemWith('rules', except: commands.all.single), isNull);
  });

  test('a word that Null9 uses later stays, and needs a new one', () {
    // As an older version could save it.
    commands.save(const ShortCommand('mute', 'Please mute yourselves.'));
    expect(words(), ['mute']);
    expect(commands.all.single.needsNewWord, isTrue);
    expect(const ShortCommand('rules', 'x').needsNewWord, isFalse);
  });

  test('there is room for 50', () {
    for (var i = 0; i < ShortCommands.most; i++) {
      expect(commands.isFull, isFalse);
      commands.save(ShortCommand('w$i', 'x'));
    }
    expect(ShortCommands.most, 50);
    expect(commands.isFull, isTrue);
  });

  test(
    'one from before they were shared stays here until it is saved again',
    () {
      settings.setChoice(
        // The first half of the SHA-256 of "rules".
        'short_command.6c621d1a05138a7888d37d9269a9da8e',
        'rules Be kind.',
      );
      final old = commands.all.single;
      expect((old.word, old.text, old.isHereOnly), ('rules', 'Be kind.', true));
      expect(commands.problemWith('rules', except: old), isNull);

      // Deleted and brought back, it is as before.
      commands
        ..delete(old)
        ..save(old);
      expect(commands.all.single.isHereOnly, isTrue);

      // One with the same word from another device hides nothing.
      const arrived = ShortCommand('rules', 'Be quick.');
      commands.save(arrived);
      expect(words(), ['rules', 'rules']);
      expect(commands.problemWith('rules', except: old), isNotNull);
      commands.delete(arrived);

      commands.save(const ShortCommand('rules', 'Be kind.'), insteadOf: old);
      expect(commands.all.single.isHereOnly, isFalse);
    },
  );

  test('a copy gets a word that is free', () {
    List<String> kept(ShortCommand command) {
      commands.keep(command);
      return words();
    }

    commands.save(const ShortCommand('rules', 'Be kind.'));
    expect(kept(const ShortCommand('rules', 'Be kind.')), ['rules']);
    expect(kept(const ShortCommand('rules', 'Be quiet.')), [
      'rules',
      'rules-2',
    ]);
    expect(kept(const ShortCommand('rules', 'Be quick.')), contains('rules-3'));
    expect(kept(ShortCommand('a' * 32, 'x')), contains('${'a' * 28}-2'));
  });

  test('only what a server and every device can take is shared', () {
    bool fits(String word, String text) =>
        ShortCommands.fits(ShortCommand(word, text));
    expect(fits('rules', 'Be kind.\n'), isTrue);
    expect(fits('größe', '🎲' * 8000), isTrue);
    expect(fits('mute', 'Null9 has this one now'), isTrue);
    expect(fits('rules', '🎲' * 8001), isFalse);
    expect(fits('rules', '\u0001' * 8000), isFalse, reason: 'too many bytes');
    expect(fits('rules', '\ud83c'), isFalse, reason: 'half a character');
    expect(fits('rules', ' {cursor} '), isFalse);
    expect(fits('Rules', 'Be kind.'), isFalse);
    expect(fits('a' * 33, 'Be kind.'), isFalse);
    expect(fits('two words', 'Be kind.'), isFalse);
    expect(ShortCommands.canShare('own_command.0', 'rules Be kind.'), isFalse);
    expect(ShortCommands.canShare('own_command.0', 5), isFalse);
  });

  test('the mark says where the cursor goes, and is not in the text', () {
    ({String text, int cursor}) of(String text) =>
        ShortCommand('w', text).written;
    expect(of('Hello {cursor}!'), (text: 'Hello !', cursor: 6));
    expect(of('Hello'), (text: 'Hello', cursor: 5));
    expect(of('{cursor}'), (text: '', cursor: 0));
    expect(of('a{cursor}b{cursor}c'), (text: 'abc', cursor: 1));
  });

  test('finds those that begin with what was typed, the exact one first', () {
    for (final word in ['rule', 'rules', 'faq', 'r']) {
      commands.save(ShortCommand(word, 'x'));
    }
    List<String> find(String typed) => [
      for (final one in commands.called(typed)) one.word,
    ];
    expect(find(''), ['faq', 'r', 'rule', 'rules']);
    expect(find('RU'), ['rule', 'rules']);
    expect(find('rules'), ['rules']);
    expect(find('rule'), ['rule', 'rules']);
    expect(find('x'), isEmpty);
  });

  test('a short command begins only at the start of a message', () {
    expect(shortCommandBefore('/ru', 3), (start: 0, name: 'ru'));
    expect(shortCommandBefore('/', 1), (start: 0, name: ''));
    expect(shortCommandBefore('/rules', 3), (start: 0, name: 'ru'));
    expect(shortCommandBefore('/rules more', 6), (start: 0, name: 'rules'));
    expect(shortCommandBefore('/rules more', 11), isNull);
    expect(shortCommandBefore('/home/x', 7), isNull);
    expect(shortCommandBefore('a /ru', 5), isNull);
    expect(shortCommandBefore('\n/ru', 4), isNull);
    expect(shortCommandBefore('/ru', 0), isNull);
    expect(shortCommandBefore('/ru', -1), isNull);
  });
}
